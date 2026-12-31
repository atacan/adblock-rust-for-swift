// SPDX-License-Identifier: Apache-2.0
//! Conversion of filter lists to WebKit content-blocking rule lists.
//!
//! Network rules use the upstream conversion. Cosmetic rules do not: upstream turns an exception
//! such as `site.com#@#.ad` into "hide `.ad` everywhere except on site.com", even when no list
//! hides `.ad`, and it drops `$generichide`. Here exceptions only ever narrow existing hide rules.

use adblock::content_blocking::{CbAction, CbRule, CbTrigger, CbType};
use adblock::filters::cosmetic::{CosmeticFilter, CosmeticFilterMask};
use adblock::lists::{parse_filters, FilterSet, ParseOptions, RuleTypes};
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// Rules in evaluation order. WebKit applies `exceptions` only to rules before them in the same
/// list, so every list made from `rules` needs its own copy of them, at the end.
pub struct RuleGroup {
    rules: Vec<CbRule>,
    exceptions: Vec<CbRule>,
}

impl RuleGroup {
    /// Serializes to JSON lists of at most `max_rules` rules each, or none if nothing is blocked.
    pub fn into_json_lists(self, max_rules: usize) -> Result<Vec<String>, String> {
        if self.rules.is_empty() {
            return Ok(vec![]);
        }
        self.rules
            .chunks(self.room_for_rules(max_rules)?)
            .map(|chunk| self.to_json(chunk))
            .collect()
    }

    /// Serializes to one JSON list. The flag is true if rules were dropped to fit `max_rules`;
    /// exceptions are always kept, because losing one breaks a site.
    pub fn into_truncated_json(self, max_rules: usize) -> Result<(String, bool), String> {
        if self.rules.len() + self.exceptions.len() <= max_rules {
            return Ok((self.to_json(&self.rules)?, false));
        }
        let room = self.room_for_rules(max_rules)?.min(self.rules.len());
        Ok((self.to_json(&self.rules[..room])?, true))
    }

    fn room_for_rules(&self, max_rules: usize) -> Result<usize, String> {
        match max_rules.checked_sub(self.exceptions.len()) {
            Some(room) if room > 0 => Ok(room),
            _ => Err(format!(
                "a list of {max_rules} rules has no room besides the {} exceptions it needs",
                self.exceptions.len()
            )),
        }
    }

    fn to_json(&self, rules: &[CbRule]) -> Result<String, String> {
        let list: Vec<&CbRule> = rules.iter().chain(&self.exceptions).collect();
        serde_json::to_string(&list).map_err(|error| error.to_string())
    }
}

pub fn network_rules(text: &str) -> Result<RuleGroup, String> {
    let mut filter_set = FilterSet::new(true);
    filter_set.add_filter_list(
        text.to_string(),
        ParseOptions {
            rule_types: RuleTypes::NetworkOnly,
            ..Default::default()
        },
    );
    let (rules, _) = filter_set
        .into_content_blocking()
        .map_err(|()| "failed to convert rules to content blockers".to_string())?;
    let (exceptions, rules) = rules
        .into_iter()
        .partition(|rule| rule.action.typ == CbType::IgnorePreviousRules);
    Ok(RuleGroup { rules, exceptions })
}

/// Returns the generic hide rules and the site-specific ones. They are separate groups because
/// `$generichide` must switch off only the first.
pub fn cosmetic_rules(text: &str) -> [RuleGroup; 2] {
    let options = ParseOptions {
        rule_types: RuleTypes::CosmeticOnly,
        ..Default::default()
    };
    let (_, filters) = parse_filters(text.lines(), false, options);
    let (unhide, hide): (Vec<_>, Vec<_>) = filters
        .iter()
        .filter_map(|filter| Some((filter, css_selector(filter)?)))
        .partition(|(filter, _)| filter.mask.contains(CosmeticFilterMask::UNHIDE));

    let mut excepted: HashMap<&str, BTreeSet<&str>> = HashMap::new();
    for (filter, selector) in unhide {
        // `google.*#@#.ad` has no WebKit equivalent; its plain hostnames, if any, still count.
        excepted
            .entry(selector)
            .or_default()
            .extend(domains(&filter.hostnames));
    }

    // Keyed by selector so that rules repeated across lists are merged.
    let mut generic: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    let mut specific: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    for (filter, selector) in hide {
        let mut excluded: BTreeSet<&str> = domains(&filter.not_hostnames).collect();
        excluded.extend(excepted.get(selector).into_iter().flatten());

        if filter.hostnames.is_some() {
            // WebKit cannot combine if-domain and unless-domain, so an exception for part of a
            // domain gives up the rule on that whole domain.
            let included = domains(&filter.hostnames)
                .filter(|domain| !excluded.iter().any(|other| overlaps(domain, other)));
            specific.entry(selector).or_default().extend(included);
        } else if filter.entities.is_none() && filter.not_entities.is_none() {
            generic
                .entry(selector)
                .and_modify(|current| *current = current.intersection(&excluded).copied().collect())
                .or_insert(excluded);
        }
    }

    let generic_hide_sites = generic_hide_exceptions(text);
    [
        RuleGroup {
            rules: generic
                .into_iter()
                .map(|(selector, domains)| hide_rule(selector, None, webkit_domains(domains)))
                .collect(),
            exceptions: webkit_domains(generic_hide_sites)
                .map(|sites| CbRule {
                    action: CbAction {
                        typ: CbType::IgnorePreviousRules,
                        selector: None,
                    },
                    trigger: CbTrigger {
                        url_filter: ".*".to_string(),
                        if_domain: Some(sites),
                        ..Default::default()
                    },
                })
                .into_iter()
                .collect(),
        },
        RuleGroup {
            rules: specific
                .into_iter()
                .filter_map(|(selector, domains)| {
                    Some(hide_rule(selector, Some(webkit_domains(domains)?), None))
                })
                .collect(),
            exceptions: vec![],
        },
    ]
}

/// The selector of a plain hide or unhide rule; `None` for rules WebKit cannot express.
fn css_selector(filter: &CosmeticFilter) -> Option<&str> {
    if filter.action.is_some() || filter.mask.contains(CosmeticFilterMask::SCRIPT_INJECT) {
        return None;
    }
    // Content-blocking JSON must be ASCII.
    filter.plain_css_selector().filter(|css| css.is_ascii())
}

fn domains(hostnames: &Option<Vec<String>>) -> impl Iterator<Item = &str> {
    hostnames.iter().flatten().map(String::as_str)
}

fn overlaps(a: &str, b: &str) -> bool {
    let is_within = |inner: &str, outer: &str| {
        inner
            .strip_suffix(outer)
            .is_some_and(|rest| rest.is_empty() || rest.ends_with('.'))
    };
    is_within(a, b) || is_within(b, a)
}

/// WebKit's form for "this domain and its subdomains", or `None` if there are none.
fn webkit_domains(domains: BTreeSet<&str>) -> Option<Vec<String>> {
    (!domains.is_empty()).then(|| domains.iter().map(|domain| format!("*{domain}")).collect())
}

fn hide_rule(
    selector: &str,
    if_domain: Option<Vec<String>>,
    unless_domain: Option<Vec<String>>,
) -> CbRule {
    CbRule {
        action: CbAction {
            typ: CbType::CssDisplayNone,
            selector: Some(selector.to_string()),
        },
        trigger: CbTrigger {
            url_filter: ".*".to_string(),
            if_domain,
            unless_domain,
            ..Default::default()
        },
    }
}

/// Sites that `@@...$generichide` rules exempt from generic hiding. A rule for only part of a site
/// exempts the whole site. Rules for wildcard hosts are skipped.
fn generic_hide_exceptions(text: &str) -> BTreeSet<&str> {
    let mut sites = BTreeSet::new();
    for line in text.lines() {
        let Some((pattern, options)) = line
            .trim()
            .strip_prefix("@@")
            .and_then(|rule| rule.rsplit_once('$'))
        else {
            continue;
        };
        if !options
            .split(',')
            .any(|o| o == "generichide" || o == "ghide")
        {
            continue;
        }
        if let Some(rest) = pattern.strip_prefix("||") {
            let end = rest.find(['/', '^', ':', '?']).unwrap_or(rest.len());
            sites.extend(Some(&rest[..end]).filter(|host| is_plain_host(host)));
        } else if pattern.is_empty() || pattern == "*" {
            let listed = options
                .split(',')
                .filter_map(|o| o.strip_prefix("domain=").or(o.strip_prefix("from=")))
                .flat_map(|list| list.split('|'));
            sites.extend(listed.filter(|host| is_plain_host(host)));
        }
    }
    sites
}

fn is_plain_host(host: &str) -> bool {
    host.contains('.')
        && !host.ends_with('.')
        && host
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'.' || b == b'-')
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    const MAX: usize = 1000;

    fn lists(group: RuleGroup, max: usize) -> Vec<Value> {
        let lists = group.into_json_lists(max).unwrap();
        lists
            .iter()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect()
    }

    fn cosmetic(text: &str) -> Vec<Value> {
        cosmetic_rules(text)
            .into_iter()
            .flat_map(|g| lists(g, MAX))
            .collect()
    }

    fn hide(selector: &str, domain_key: Option<(&str, &[&str])>) -> Value {
        let mut trigger = json!({"url-filter": ".*"});
        if let Some((key, domains)) = domain_key {
            trigger[key] = json!(domains);
        }
        json!({"action": {"type": "css-display-none", "selector": selector}, "trigger": trigger})
    }

    #[test]
    fn unhide_never_creates_a_hide_rule() {
        assert!(cosmetic("shop.example#@#.container").is_empty());
    }

    #[test]
    fn unhide_narrows_the_generic_rule() {
        assert_eq!(
            cosmetic("##.ad\nok.example#@#.ad"),
            [json!([hide(
                ".ad",
                Some(("unless-domain", &["*ok.example"]))
            )])]
        );
    }

    #[test]
    fn unhide_removes_domains_from_the_specific_rule() {
        assert_eq!(
            cosmetic("a.example,b.example##.ad\nb.example#@#.ad"),
            [json!([hide(".ad", Some(("if-domain", &["*a.example"])))])]
        );
        assert!(cosmetic("b.example##.ad\nsub.b.example#@#.ad").is_empty());
        // A shared suffix is not a shared domain.
        assert_eq!(cosmetic("notb.example##.ad\nb.example#@#.ad").len(), 1);
    }

    #[test]
    fn repeated_generic_rules_keep_only_common_exclusions() {
        assert_eq!(
            cosmetic("~a.example,~b.example##.ad\n~b.example##.ad"),
            [json!([hide(
                ".ad",
                Some(("unless-domain", &["*b.example"]))
            )])]
        );
    }

    #[test]
    fn entity_rules_do_not_become_generic() {
        assert!(cosmetic("google.*,~maps.google.com##.x\n~google.*##.y").is_empty());
    }

    #[test]
    fn unsupported_cosmetic_rules_are_skipped() {
        assert!(cosmetic("a.example##+js(noop)\na.example##.x:style(top: 0)").is_empty());
        assert!(cosmetic("a.example##.x:has-text(ad)").is_empty());
    }

    #[test]
    fn generichide_exempts_only_generic_rules() {
        let text = "##.ad\nplain.example##.own\n\
            @@||plain.example^$generichide\n@@||path.example/x?$ghide\n\
            @@$generichide,domain=listed.example|wild.*\n@@||wild.*^$ghide";
        let exempt = json!({
            "action": {"type": "ignore-previous-rules"},
            "trigger": {
                "url-filter": ".*",
                "if-domain": ["*listed.example", "*path.example", "*plain.example"]
            }
        });
        assert_eq!(
            cosmetic(text),
            [
                json!([hide(".ad", None), exempt]),
                json!([hide(".own", Some(("if-domain", &["*plain.example"])))])
            ]
        );
    }

    fn network(blocks: usize) -> RuleGroup {
        let blocks: Vec<_> = (0..blocks).map(|i| format!("||ad{i}.example^")).collect();
        network_rules(&format!("{}\n@@||ok.example^", blocks.join("\n"))).unwrap()
    }

    #[test]
    fn splitting_keeps_every_rule_and_repeats_the_exceptions() {
        // Upstream adds one exception of its own, for first-party documents.
        let lists = lists(network(5), 4);
        assert_eq!(lists.len(), 3);
        let mut blocks = 0;
        for list in &lists {
            let list = list.as_array().unwrap();
            assert!(list.len() <= 4);
            let (rules, exceptions) = list.split_at(list.len() - 2);
            assert!(rules.iter().all(|r| r["action"]["type"] == "block"));
            assert!(exceptions
                .iter()
                .all(|r| r["action"]["type"] == "ignore-previous-rules"));
            blocks += rules.len();
        }
        assert_eq!(blocks, 5);
    }

    #[test]
    fn a_limit_with_no_room_for_rules_is_an_error() {
        assert!(network(5).into_json_lists(2).is_err());
        assert!(network(5).into_json_lists(0).is_err());
    }

    #[test]
    fn truncation_keeps_the_exceptions() {
        let (json, truncated) = network(5).into_truncated_json(4).unwrap();
        let list: Vec<Value> = serde_json::from_str(&json).unwrap();
        let kinds: Vec<_> = list
            .iter()
            .map(|r| r["action"]["type"].as_str().unwrap())
            .collect();
        assert!(truncated);
        let ignore = "ignore-previous-rules";
        assert_eq!(kinds, ["block", "block", ignore, ignore]);
        assert!(!network(5).into_truncated_json(7).unwrap().1);
    }
}
