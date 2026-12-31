// SPDX-License-Identifier: Apache-2.0
use adblock::lists::{FilterSet, ParseOptions};
use adblock::request::Request;
use adblock::Engine;
use std::ffi::{c_char, CStr, CString};
use std::ptr;
use std::slice;

mod content_blocking;

const MAX_IOS_CONTENT_BLOCKER_RULES: usize = 150_000;

#[repr(C)]
pub struct AbrByteBuffer {
    data: *mut u8,
    len: usize,
    capacity: usize,
}

#[repr(C)]
pub struct AbrMatchResult {
    matched: bool,
    important: bool,
    has_exception: bool,
    redirect: *mut c_char,
    rewritten_url: *mut c_char,
}

#[repr(C)]
pub struct AbrContentBlockingRulesResult {
    ok: bool,
    rules_json: *mut c_char,
    truncated: bool,
    error_message: *mut c_char,
}

#[repr(C)]
pub struct AbrContentBlockingRuleListsResult {
    ok: bool,
    rule_lists: *mut *mut c_char,
    rule_lists_len: usize,
    error_message: *mut c_char,
}

pub struct AbrEngine {
    engine: Engine,
}

fn string_to_c(value: String) -> *mut c_char {
    CString::new(value)
        .unwrap_or_else(|_| CString::default())
        .into_raw()
}

unsafe fn c_str<'a>(value: *const c_char) -> Option<&'a str> {
    if value.is_null() {
        return None;
    }
    CStr::from_ptr(value).to_str().ok()
}

unsafe fn bytes<'a>(data: *const u8, len: usize) -> Option<&'a [u8]> {
    if data.is_null() && len != 0 {
        return None;
    }
    Some(slice::from_raw_parts(data, len))
}

fn request_type_str(value: u32) -> Option<&'static str> {
    match value {
        0 => Some("document"),
        1 => Some("subdocument"),
        2 => Some("script"),
        3 => Some("image"),
        4 => Some("stylesheet"),
        5 => Some("xmlhttprequest"),
        6 => Some("media"),
        7 => Some("font"),
        8 => Some("other"),
        _ => None,
    }
}

fn engine_from_rules(rules: &str) -> Engine {
    let mut filter_set = FilterSet::new(false);
    filter_set.add_filter_list(rules.to_string(), ParseOptions::default());
    Engine::new_with_filter_set(filter_set)
}

#[no_mangle]
pub extern "C" fn abr_engine_new() -> *mut AbrEngine {
    Box::into_raw(Box::new(AbrEngine {
        engine: Engine::default(),
    }))
}

#[no_mangle]
pub unsafe extern "C" fn abr_engine_from_rules(
    rules: *const u8,
    rules_len: usize,
    error_message: *mut *mut c_char,
) -> *mut AbrEngine {
    let Some(rules) = bytes(rules, rules_len) else {
        if !error_message.is_null() {
            *error_message = string_to_c("rules pointer was null".to_string());
        }
        return ptr::null_mut();
    };

    let Ok(rules) = std::str::from_utf8(rules) else {
        if !error_message.is_null() {
            *error_message = string_to_c("rules were not valid UTF-8".to_string());
        }
        return ptr::null_mut();
    };

    Box::into_raw(Box::new(AbrEngine {
        engine: engine_from_rules(rules),
    }))
}

#[no_mangle]
pub unsafe extern "C" fn abr_engine_from_serialized(
    data: *const u8,
    data_len: usize,
    error_message: *mut *mut c_char,
) -> *mut AbrEngine {
    let Some(data) = bytes(data, data_len) else {
        if !error_message.is_null() {
            *error_message = string_to_c("serialized data pointer was null".to_string());
        }
        return ptr::null_mut();
    };

    let mut engine = Engine::default();
    match engine.deserialize(data) {
        Ok(()) => Box::into_raw(Box::new(AbrEngine { engine })),
        Err(error) => {
            if !error_message.is_null() {
                *error_message = string_to_c(format!("{error:?}"));
            }
            ptr::null_mut()
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_engine_destroy(engine: *mut AbrEngine) {
    if !engine.is_null() {
        drop(Box::from_raw(engine));
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_engine_matches(
    engine: *const AbrEngine,
    url: *const c_char,
    hostname: *const c_char,
    source_hostname: *const c_char,
    request_type: u32,
    third_party_request: bool,
    previously_matched_rule: bool,
    force_check_exceptions: bool,
) -> AbrMatchResult {
    const NO_MATCH: AbrMatchResult = AbrMatchResult {
        matched: false,
        important: false,
        has_exception: false,
        redirect: ptr::null_mut(),
        rewritten_url: ptr::null_mut(),
    };

    if engine.is_null() {
        return NO_MATCH;
    }

    let Some(url) = c_str(url) else {
        return NO_MATCH;
    };
    let Some(hostname) = c_str(hostname) else {
        return NO_MATCH;
    };
    let Some(source_hostname) = c_str(source_hostname) else {
        return NO_MATCH;
    };
    let Some(request_type) = request_type_str(request_type) else {
        return NO_MATCH;
    };

    let result = (*engine).engine.check_network_request_subset(
        &Request::new_preparsed(
            url,
            hostname,
            source_hostname,
            request_type,
            third_party_request,
            // The C API does not carry the HTTP method; empty means unknown.
            "",
        ),
        previously_matched_rule,
        force_check_exceptions,
    );

    AbrMatchResult {
        matched: result.should_block(),
        important: result.important,
        has_exception: result.exception.is_some(),
        redirect: result.redirect.map(string_to_c).unwrap_or(ptr::null_mut()),
        rewritten_url: result
            .rewritten_url
            .map(string_to_c)
            .unwrap_or(ptr::null_mut()),
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_engine_serialize(engine: *const AbrEngine) -> AbrByteBuffer {
    if engine.is_null() {
        return AbrByteBuffer {
            data: ptr::null_mut(),
            len: 0,
            capacity: 0,
        };
    }

    let mut data = (*engine).engine.serialize();
    let buffer = AbrByteBuffer {
        data: data.as_mut_ptr(),
        len: data.len(),
        capacity: data.capacity(),
    };
    std::mem::forget(data);
    buffer
}

#[no_mangle]
pub unsafe extern "C" fn abr_free_byte_buffer(buffer: AbrByteBuffer) {
    if !buffer.data.is_null() {
        drop(Vec::from_raw_parts(
            buffer.data,
            buffer.len,
            buffer.capacity,
        ));
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_free_string(value: *mut c_char) {
    if !value.is_null() {
        drop(CString::from_raw(value));
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_match_result_destroy(result: AbrMatchResult) {
    abr_free_string(result.redirect);
    abr_free_string(result.rewritten_url);
}

#[no_mangle]
pub unsafe extern "C" fn abr_content_blocking_rules_from_filter_set(
    rules: *const u8,
    rules_len: usize,
) -> AbrContentBlockingRulesResult {
    let Some(rules) = bytes(rules, rules_len) else {
        return AbrContentBlockingRulesResult {
            ok: false,
            rules_json: ptr::null_mut(),
            truncated: false,
            error_message: string_to_c("rules pointer was null".to_string()),
        };
    };

    let Ok(rules) = std::str::from_utf8(rules) else {
        return AbrContentBlockingRulesResult {
            ok: false,
            rules_json: ptr::null_mut(),
            truncated: false,
            error_message: string_to_c("rules were not valid UTF-8".to_string()),
        };
    };

    let converted = content_blocking::network_rules(rules)
        .and_then(|group| group.into_truncated_json(MAX_IOS_CONTENT_BLOCKER_RULES));
    match converted {
        Ok((rules_json, truncated)) => AbrContentBlockingRulesResult {
            ok: true,
            rules_json: string_to_c(rules_json),
            truncated,
            error_message: ptr::null_mut(),
        },
        Err(error) => AbrContentBlockingRulesResult {
            ok: false,
            rules_json: ptr::null_mut(),
            truncated: false,
            error_message: string_to_c(error),
        },
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_content_blocking_rules_result_destroy(
    result: AbrContentBlockingRulesResult,
) {
    abr_free_string(result.rules_json);
    abr_free_string(result.error_message);
}

fn content_blocking_rule_lists(
    rules: &str,
    include_cosmetic_rules: bool,
    max_rules_per_list: usize,
) -> Result<Vec<String>, String> {
    let mut lists = content_blocking::network_rules(rules)?.into_json_lists(max_rules_per_list)?;
    if include_cosmetic_rules {
        for group in content_blocking::cosmetic_rules(rules) {
            lists.extend(group.into_json_lists(max_rules_per_list)?);
        }
    }
    Ok(lists)
}

#[no_mangle]
pub unsafe extern "C" fn abr_content_blocking_rule_lists_from_filter_set(
    rules: *const u8,
    rules_len: usize,
    include_cosmetic_rules: bool,
    max_rules_per_list: usize,
) -> AbrContentBlockingRuleListsResult {
    let lists = bytes(rules, rules_len)
        .ok_or_else(|| "rules pointer was null".to_string())
        .and_then(|rules| {
            std::str::from_utf8(rules).map_err(|_| "rules were not valid UTF-8".to_string())
        })
        .and_then(|rules| {
            content_blocking_rule_lists(rules, include_cosmetic_rules, max_rules_per_list)
        });

    match lists {
        Ok(lists) => {
            let lists: Box<[*mut c_char]> = lists.into_iter().map(string_to_c).collect();
            AbrContentBlockingRuleListsResult {
                ok: true,
                rule_lists_len: lists.len(),
                rule_lists: Box::into_raw(lists).cast(),
                error_message: ptr::null_mut(),
            }
        }
        Err(error) => AbrContentBlockingRuleListsResult {
            ok: false,
            rule_lists: ptr::null_mut(),
            rule_lists_len: 0,
            error_message: string_to_c(error),
        },
    }
}

#[no_mangle]
pub unsafe extern "C" fn abr_content_blocking_rule_lists_result_destroy(
    result: AbrContentBlockingRuleListsResult,
) {
    if !result.rule_lists.is_null() {
        let lists = ptr::slice_from_raw_parts_mut(result.rule_lists, result.rule_lists_len);
        for list in Box::from_raw(lists) {
            abr_free_string(list);
        }
    }
    abr_free_string(result.error_message);
}
