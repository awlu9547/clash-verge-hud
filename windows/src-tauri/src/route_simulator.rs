use crate::config_reader::{is_ipv4_in_any_cidr, is_loopback_host, BypassSummary};
use crate::contracts::{OverrideMatchType, RouteLane, RuleOverride};
use crate::mihomo_client::{MihomoProxyEntry, MihomoRuleEntry};
use crate::rule_override::RuleMountStatus;
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::net::{Ipv4Addr, Ipv6Addr};
use std::sync::OnceLock;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RouteSimulationResult {
    pub queried_host: String,
    pub predicted_lane: Option<RouteLane>,
    pub is_rejected: bool,
    pub exit_display: String,
    pub proxy_chain: Vec<String>,
    pub matched_rule_text: String,
    pub rule_source_label: String,
    pub notes: Vec<String>,
    pub existing_override: Option<RuleOverride>,
    pub can_preset_rule: bool,
    pub cannot_preset_reason: Option<String>,
}

/// Extracts and validates a domain name or IPv4/IPv6 literal from user search input.
/// Returns `None` for plain app-name queries (e.g. "Chrome") or incomplete fragments (e.g. "api.").
pub fn extract_queryable_host(raw_input: &str) -> Option<String> {
    let trimmed = raw_input.trim();
    if trimmed.is_empty() || trimmed.chars().any(char::is_whitespace) {
        return None;
    }

    let mut working = trimmed;
    if let Some((prefix, rest)) = working.split_once("://") {
        if !prefix.is_empty()
            && prefix
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.'))
        {
            working = rest;
        }
    }
    if let Some(cut) = working.find(['/', '?', '#']) {
        working = &working[..cut];
    }
    if let Some(at) = working.rfind('@') {
        working = &working[at + 1..];
    }

    if let Some(rest) = working.strip_prefix('[') {
        if let Some(close) = rest.find(']') {
            working = &rest[..close];
        }
    } else if working.matches(':').count() == 1 {
        if let Some((host_part, port_part)) = working.split_once(':') {
            if !port_part.is_empty() && port_part.chars().all(|c| c.is_ascii_digit()) {
                working = host_part;
            }
        }
    }

    let host = working.trim_end_matches('.').to_ascii_lowercase();
    if host.is_empty() {
        return None;
    }

    if host == "localhost" || is_ipv4_address(&host) || is_ipv6_address(&host) {
        return Some(host);
    }

    if !host.contains('.') || host.contains("..") {
        return None;
    }
    let labels: Vec<&str> = host.split('.').collect();
    if labels.len() < 2 {
        return None;
    }
    for label in &labels {
        if label.is_empty()
            || label.starts_with('-')
            || label.ends_with('-')
            || !label
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
        {
            return None;
        }
    }
    let tld = labels.last()?;
    if tld.len() < 2 || !tld.chars().any(|c| c.is_ascii_alphabetic()) {
        return None;
    }
    Some(host)
}

#[allow(clippy::too_many_arguments)]
pub fn simulate_route(
    raw_query: &str,
    managed_overrides: &[RuleOverride],
    mount_status: RuleMountStatus,
    mihomo_rules: &[MihomoRuleEntry],
    proxies: &HashMap<String, MihomoProxyEntry>,
    dedicated_proxy_names: &HashSet<String>,
    primary_dedicated_proxy: Option<&str>,
    block_dedicated_udp: bool,
    bypass_summary: &BypassSummary,
    active_node: &str,
    main_selector_group_name: &str,
) -> Option<RouteSimulationResult> {
    let host = extract_queryable_host(raw_query)?;
    let resolved_main_group = if main_selector_group_name.trim().is_empty() {
        "Proxy"
    } else {
        main_selector_group_name.trim()
    };
    let is_ipv4 = is_ipv4_address(&host);
    let is_ipv6 = is_ipv6_address(&host);
    let mut notes: Vec<String> = Vec::new();

    if matches_system_bypass(&host, &bypass_summary.system_bypass_domains) {
        notes.push("Matched system_proxy_bypass (verge.yaml)".to_string());
    }

    let exact_override = managed_overrides
        .iter()
        .find(|rule| override_matches_host(rule, &host, is_ipv4))
        .cloned();

    // 1) Localhost / Loopback always stays local direct
    if is_loopback_host(&host) {
        return Some(RouteSimulationResult {
            queried_host: host,
            predicted_lane: Some(RouteLane::Direct),
            is_rejected: false,
            exit_display: "DIRECT".to_string(),
            proxy_chain: vec!["DIRECT".to_string()],
            matched_rule_text: "Loopback Address".to_string(),
            rule_source_label: "Kernel Loopback Direct".to_string(),
            notes,
            existing_override: exact_override,
            can_preset_rule: false,
            cannot_preset_reason: Some(
                "Loopback addresses always bypass Clash rules.".to_string(),
            ),
        });
    }

    // 2) Kernel-level TUN route-exclude-address
    if is_ipv4 {
        if let Some(matched_cidr) = first_matching_cidr(&host, &bypass_summary.tun_excluded_raw_cidrs)
        {
            return Some(RouteSimulationResult {
                queried_host: host,
                predicted_lane: Some(RouteLane::Direct),
                is_rejected: false,
                exit_display: "DIRECT".to_string(),
                proxy_chain: vec!["DIRECT".to_string()],
                matched_rule_text: format!("TUN route-exclude ({matched_cidr})"),
                rule_source_label: "TUN Route Exclude (Bypasses Clash)".to_string(),
                notes,
                existing_override: exact_override,
                can_preset_rule: false,
                cannot_preset_reason: Some(
                    "Excluded from TUN routing; bypasses Clash rules.".to_string(),
                ),
            });
        }
    }

    // 3) ClashVergeHUD Top Prepend Rule Providers (only when mounted & active)
    if mount_status == RuleMountStatus::Ready {
        for lane in [RouteLane::Dedicated, RouteLane::Direct, RouteLane::Proxy] {
            if let Some(hit) = managed_overrides
                .iter()
                .find(|r| r.lane == lane && override_matches_host(r, &host, is_ipv4))
            {
                let mut override_notes = notes;
                let resolved = match lane {
                    RouteLane::Dedicated => {
                        if block_dedicated_udp {
                            override_notes.insert(
                                0,
                                "UDP blocked (prevents QUIC IP leaks)".to_string(),
                            );
                        }
                        let mut sorted_ded: Vec<&String> = dedicated_proxy_names.iter().collect();
                        sorted_ded.sort();
                        let preferred = primary_dedicated_proxy
                            .filter(|s| !s.is_empty())
                            .or_else(|| sorted_ded.first().map(|s| s.as_str()));
                        let initial = match preferred {
                            Some(p)
                                if dedicated_proxy_names.contains(p)
                                    || proxies.contains_key(p) =>
                            {
                                p
                            }
                            _ => resolved_main_group,
                        };
                        resolve_proxy_chain(
                            initial,
                            proxies,
                            dedicated_proxy_names,
                            active_node,
                            resolved_main_group,
                        )
                    }
                    RouteLane::Direct => (
                        Some(RouteLane::Direct),
                        false,
                        "DIRECT".to_string(),
                        vec!["DIRECT".to_string()],
                    ),
                    RouteLane::Proxy => resolve_proxy_chain(
                        resolved_main_group,
                        proxies,
                        dedicated_proxy_names,
                        active_node,
                        resolved_main_group,
                    ),
                };

                return Some(RouteSimulationResult {
                    queried_host: host,
                    predicted_lane: resolved.0,
                    is_rejected: resolved.1,
                    exit_display: resolved.2,
                    proxy_chain: resolved.3,
                    matched_rule_text: hit.mihomo_rule_line(),
                    rule_source_label: format!(
                        "ClashVergeHUD Top Rule ({})",
                        lane.provider_name()
                    ),
                    notes: override_notes,
                    existing_override: Some(hit.clone()),
                    can_preset_rule: true,
                    cannot_preset_reason: None,
                });
            }
        }
    }

    // 4) Live Mihomo /rules top-to-bottom evaluation
    let mut saw_geoip_cn_before_hit = false;
    let mut udp_blocked_by_and = false;

    for (offset, entry) in mihomo_rules.iter().enumerate() {
        if entry.extra.as_ref().and_then(|e| e.disabled) == Some(true) {
            continue;
        }
        let raw_type = entry.rule_type.as_deref().unwrap_or("").trim();
        let upper_type = raw_type.to_ascii_uppercase();
        let payload = entry.payload.as_deref().unwrap_or("").trim();
        let proxy = entry.proxy.as_deref().unwrap_or("").trim();
        if upper_type.is_empty() || proxy.is_empty() {
            continue;
        }

        if upper_type == "GEOIP"
            && payload.eq_ignore_ascii_case("cn")
            && !is_ipv4
            && !is_ipv6
        {
            saw_geoip_cn_before_hit = true;
            continue;
        }

        if upper_type == "AND" && and_rule_targets_udp_only(payload) {
            if and_rule_matches_host(payload, &host)
                && proxy.to_ascii_uppercase().starts_with("REJECT")
            {
                udp_blocked_by_and = true;
            }
            continue;
        }

        if mihomo_rule_matches(&upper_type, payload, &host, is_ipv4, is_ipv6) {
            let resolved = resolve_proxy_chain(
                proxy,
                proxies,
                dedicated_proxy_names,
                active_node,
                resolved_main_group,
            );
            let mut rule_notes = notes;
            if udp_blocked_by_and {
                rule_notes.insert(0, "UDP blocked (prevents QUIC IP leaks)".to_string());
            }
            let is_catch_all = upper_type == "MATCH"
                || upper_type == "FINAL"
                || ((upper_type == "DOMAINKEYWORD" || upper_type == "DOMAIN-KEYWORD")
                    && payload == ".");
            if is_catch_all && saw_geoip_cn_before_hit && resolved.0 == Some(RouteLane::Proxy) {
                rule_notes.push(
                    "Resolves to DIRECT if DNS returns a CN IP (GeoIP CN)".to_string(),
                );
            }

            let idx_number = entry.index.unwrap_or(offset) + 1;
            let formatted_rule = if payload.is_empty() {
                raw_type.to_string()
            } else {
                format!("{raw_type}, {payload}")
            };
            let source_text = if is_catch_all {
                format!("Clash Fallback Rule (#{idx_number})")
            } else {
                format!("Live Mihomo Rules (#{idx_number})")
            };

            return Some(RouteSimulationResult {
                queried_host: host,
                predicted_lane: resolved.0,
                is_rejected: resolved.1,
                exit_display: resolved.2,
                proxy_chain: resolved.3,
                matched_rule_text: formatted_rule,
                rule_source_label: source_text,
                notes: rule_notes,
                existing_override: exact_override,
                can_preset_rule: true,
                cannot_preset_reason: None,
            });
        }
    }

    // 5) Offline fallback
    if matches_system_bypass(&host, &bypass_summary.system_bypass_domains) {
        return Some(RouteSimulationResult {
            queried_host: host,
            predicted_lane: Some(RouteLane::Direct),
            is_rejected: false,
            exit_display: "DIRECT".to_string(),
            proxy_chain: vec!["DIRECT".to_string()],
            matched_rule_text: "system_proxy_bypass".to_string(),
            rule_source_label: "System Proxy Bypass (verge.yaml)".to_string(),
            notes: Vec::new(),
            existing_override: exact_override,
            can_preset_rule: true,
            cannot_preset_reason: None,
        });
    }

    let fallback_exit = if !active_node.is_empty()
        && active_node != "…"
        && active_node != "Loading…"
        && active_node != "读取中…"
    {
        active_node.to_string()
    } else {
        resolved_main_group.to_string()
    };

    let mut chain = vec![resolved_main_group.to_string()];
    if fallback_exit != resolved_main_group {
        chain.push(fallback_exit.clone());
    }

    Some(RouteSimulationResult {
        queried_host: host,
        predicted_lane: Some(RouteLane::Proxy),
        is_rejected: false,
        exit_display: fallback_exit,
        proxy_chain: chain,
        matched_rule_text: "MATCH".to_string(),
        rule_source_label: "Default Fallback Estimate".to_string(),
        notes,
        existing_override: exact_override,
        can_preset_rule: true,
        cannot_preset_reason: None,
    })
}

pub fn resolve_proxy_chain(
    initial_proxy: &str,
    proxies: &HashMap<String, MihomoProxyEntry>,
    dedicated_proxy_names: &HashSet<String>,
    active_node: &str,
    main_selector_group_name: &str,
) -> (Option<RouteLane>, bool, String, Vec<String>) {
    let mut chain: Vec<String> = vec![initial_proxy.to_string()];
    let mut current = initial_proxy.to_string();
    let mut visited: HashSet<String> = HashSet::new();
    visited.insert(current.clone());

    while chain.len() < 8 {
        let Some(next) = proxies
            .get(&current)
            .and_then(|p| p.now.as_deref())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            break;
        };
        if !visited.insert(next.to_string()) {
            break;
        }
        chain.push(next.to_string());
        current = next.to_string();
    }

    if current == main_selector_group_name
        && proxies.get(&current).and_then(|p| p.now.as_ref()).is_none()
        && !active_node.is_empty()
        && active_node != "…"
        && active_node != "Loading…"
        && active_node != "读取中…"
        && !visited.contains(active_node)
    {
        chain.push(active_node.to_string());
        current = active_node.to_string();
    }

    if chain
        .iter()
        .any(|c| c.to_ascii_uppercase().starts_with("REJECT"))
    {
        return (None, true, "REJECT".to_string(), chain);
    }
    if !dedicated_proxy_names.is_empty() && chain.iter().any(|c| dedicated_proxy_names.contains(c))
    {
        return (Some(RouteLane::Dedicated), false, current, chain);
    }
    if current.eq_ignore_ascii_case("DIRECT") {
        return (Some(RouteLane::Direct), false, "DIRECT".to_string(), chain);
    }
    (Some(RouteLane::Proxy), false, current, chain)
}

fn override_matches_host(rule: &RuleOverride, host: &str, is_ipv4: bool) -> bool {
    let val = rule.value.to_ascii_lowercase();
    match rule.match_type {
        OverrideMatchType::Domain => host == val,
        OverrideMatchType::DomainSuffix => {
            let clean = val.trim_matches('.');
            !clean.is_empty() && (host == clean || host.ends_with(&format!(".{clean}")))
        }
        OverrideMatchType::IpCidr => {
            let bare = val.split('/').next().unwrap_or(&val);
            if host == bare {
                return true;
            }
            is_ipv4 && is_ipv4_in_any_cidr(host, std::slice::from_ref(&rule.value))
        }
        OverrideMatchType::ProcessPathRegex | OverrideMatchType::ProcessName => false,
    }
}

fn mihomo_rule_matches(
    upper_type: &str,
    payload: &str,
    host: &str,
    is_ipv4: bool,
    is_ipv6: bool,
) -> bool {
    let is_ip_literal = is_ipv4 || is_ipv6;
    let lower_payload = payload.to_ascii_lowercase();
    match upper_type {
        "DOMAIN" => !is_ip_literal && host == lower_payload,
        "DOMAINSUFFIX" | "DOMAIN-SUFFIX" => {
            if is_ip_literal {
                return false;
            }
            let suffix = lower_payload.trim_matches('.');
            !suffix.is_empty() && (host == suffix || host.ends_with(&format!(".{suffix}")))
        }
        "DOMAINKEYWORD" | "DOMAIN-KEYWORD" => {
            !is_ip_literal && !lower_payload.is_empty() && host.contains(&lower_payload)
        }
        "DOMAINREGEX" | "DOMAIN-REGEX" => {
            if is_ip_literal || payload.is_empty() {
                return false;
            }
            RegexBuilder::new(payload)
                .case_insensitive(true)
                .build()
                .is_ok_and(|re| re.is_match(host))
        }
        "IPCIDR" | "IP-CIDR" => {
            if !is_ipv4 {
                return false;
            }
            let cidr = payload.split(',').next().unwrap_or(payload).trim().to_string();
            is_ipv4_in_any_cidr(host, &[cidr])
        }
        "IPCIDR6" | "IP-CIDR6" => {
            let cidr = lower_payload.split(',').next().unwrap_or(&lower_payload);
            let bare = cidr.split('/').next().unwrap_or(cidr);
            host == bare
        }
        "MATCH" | "FINAL" => true,
        _ => false,
    }
}

fn and_rule_targets_udp_only(payload: &str) -> bool {
    let compact: String = payload
        .chars()
        .filter(|c| !c.is_whitespace())
        .map(|c| c.to_ascii_lowercase())
        .collect();
    compact.contains("(network,udp)")
}

fn and_rule_matches_host(payload: &str, host: &str) -> bool {
    static SUFFIX_RE: OnceLock<Regex> = OnceLock::new();
    static DOMAIN_RE: OnceLock<Regex> = OnceLock::new();
    let lower = payload.to_ascii_lowercase();

    let suffix_re = SUFFIX_RE.get_or_init(|| {
        Regex::new(r"\(domainsuffix,([^)]+)\)").expect("valid domainsuffix regex")
    });
    for cap in suffix_re.captures_iter(&lower) {
        if let Some(m) = cap.get(1) {
            let suffix = m.as_str().trim().trim_matches('.');
            if !suffix.is_empty() && (host == suffix || host.ends_with(&format!(".{suffix}"))) {
                return true;
            }
        }
    }

    let domain_re = DOMAIN_RE
        .get_or_init(|| Regex::new(r"\(domain,([^)]+)\)").expect("valid domain regex"));
    for cap in domain_re.captures_iter(&lower) {
        if let Some(m) = cap.get(1) {
            if host == m.as_str().trim() {
                return true;
            }
        }
    }
    false
}

fn first_matching_cidr<'a>(ip: &str, cidrs: &'a [String]) -> Option<&'a str> {
    cidrs
        .iter()
        .find(|cidr| is_ipv4_in_any_cidr(ip, std::slice::from_ref(*cidr)))
        .map(String::as_str)
}

pub fn matches_system_bypass(host: &str, patterns: &[String]) -> bool {
    for raw in patterns {
        let p = raw.trim().to_ascii_lowercase();
        if p.is_empty() {
            continue;
        }
        if p == host {
            return true;
        }
        if let Some(suffix) = p.strip_prefix("*.") {
            if host == suffix || host.ends_with(&format!(".{suffix}")) {
                return true;
            }
        } else if let Some(prefix) = p.strip_suffix('*') {
            if host.starts_with(prefix) {
                return true;
            }
        } else if p.contains('/') && is_ipv4_address(host) && is_ipv4_in_any_cidr(host, &[p]) {
            return true;
        }
    }
    false
}

fn is_ipv4_address(s: &str) -> bool {
    s.parse::<Ipv4Addr>().is_ok()
}

fn is_ipv6_address(s: &str) -> bool {
    s.contains(':') && s.parse::<Ipv6Addr>().is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_valid_hosts_and_rejects_app_names() {
        assert_eq!(
            extract_queryable_host("https://API.Perplexity.ai:443/v1?x=1"),
            Some("api.perplexity.ai".to_string())
        );
        assert_eq!(
            extract_queryable_host("203.0.113.10"),
            Some("203.0.113.10".to_string())
        );
        assert_eq!(
            extract_queryable_host("[2001:db8::1]:443"),
            Some("2001:db8::1".to_string())
        );
        assert_eq!(extract_queryable_host("Chrome"), None);
        assert_eq!(extract_queryable_host("api."), None);
        assert_eq!(extract_queryable_host("two words.com"), None);
    }

    #[test]
    fn simulates_hud_override_loopback_and_mihomo_rules() {
        let mut proxies = HashMap::new();
        proxies.insert(
            "Proxy".to_string(),
            MihomoProxyEntry {
                name: Some("Proxy".to_string()),
                proxy_type: Some("Selector".to_string()),
                now: Some("Tokyo IEPL-01".to_string()),
                all: Some(vec!["Tokyo IEPL-01".to_string()]),
                history: None,
            },
        );
        let dedicated: HashSet<String> = ["Residential-JP".to_string()].into_iter().collect();
        let rules = vec![
            MihomoRuleEntry {
                index: Some(0),
                rule_type: Some("DomainSuffix".to_string()),
                payload: Some("perplexity.ai".to_string()),
                proxy: Some("Proxy".to_string()),
                extra: None,
            },
            MihomoRuleEntry {
                index: Some(1),
                rule_type: Some("GeoIP".to_string()),
                payload: Some("CN".to_string()),
                proxy: Some("DIRECT".to_string()),
                extra: None,
            },
            MihomoRuleEntry {
                index: Some(2),
                rule_type: Some("Match".to_string()),
                payload: Some(String::new()),
                proxy: Some("Proxy".to_string()),
                extra: None,
            },
        ];

        let sim = simulate_route(
            "api.perplexity.ai",
            &[],
            RuleMountStatus::Ready,
            &rules,
            &proxies,
            &dedicated,
            Some("Residential-JP"),
            true,
            &BypassSummary::default(),
            "Tokyo IEPL-01",
            "Proxy",
        )
        .expect("should simulate perplexity");
        assert_eq!(sim.predicted_lane, Some(RouteLane::Proxy));
        assert_eq!(sim.proxy_chain, vec!["Proxy", "Tokyo IEPL-01"]);
        assert!(sim.can_preset_rule);

        let loopback = simulate_route(
            "127.0.0.1",
            &[],
            RuleMountStatus::Ready,
            &rules,
            &proxies,
            &dedicated,
            Some("Residential-JP"),
            true,
            &BypassSummary::default(),
            "Tokyo IEPL-01",
            "Proxy",
        )
        .expect("should simulate loopback");
        assert_eq!(loopback.predicted_lane, Some(RouteLane::Direct));
        assert!(!loopback.can_preset_rule);

        let fallback = simulate_route(
            "unknown.example.org",
            &[],
            RuleMountStatus::Ready,
            &rules,
            &proxies,
            &dedicated,
            Some("Residential-JP"),
            true,
            &BypassSummary::default(),
            "Tokyo IEPL-01",
            "Proxy",
        )
        .expect("should simulate fallback");
        assert!(fallback
            .notes
            .iter()
            .any(|n| n.contains("GeoIP CN")));
    }
}
