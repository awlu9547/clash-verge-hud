use serde::{Deserialize, Serialize};
use std::net::IpAddr;
use std::time::Duration;

pub const DEFAULT_PROBE_ENDPOINTS: &[&str] = &[
    "https://api.ipify.org",
    "https://ifconfig.me/ip",
    "https://icanhazip.com",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ProxyEndpointScheme {
    Http,
    Socks5,
}

impl ProxyEndpointScheme {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Http => "http",
            Self::Socks5 => "socks5",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedProxyEndpoint {
    pub scheme: ProxyEndpointScheme,
    pub host: String,
    pub port: u16,
}

impl ParsedProxyEndpoint {
    pub fn display_string(&self) -> String {
        if self.host.contains(':') {
            format!("{}://[{}]:{}", self.scheme.as_str(), self.host, self.port)
        } else {
            format!("{}://{}:{}", self.scheme.as_str(), self.host, self.port)
        }
    }

    /// Formats the proxy URL for `reqwest::Proxy::all`, using `socks5h://` for SOCKS5 so DNS
    /// resolution happens on the proxy side rather than leaking locally.
    pub fn reqwest_proxy_url(&self) -> String {
        let scheme = match self.scheme {
            ProxyEndpointScheme::Http => "http",
            ProxyEndpointScheme::Socks5 => "socks5h",
        };
        if self.host.contains(':') {
            format!("{scheme}://[{}]:{}", self.host, self.port)
        } else {
            format!("{scheme}://{}:{}", self.host, self.port)
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "verdict", rename_all = "camelCase")]
pub enum ExitIpDriftVerdict {
    Unconfigured,
    ProbeFailed,
    Matched { ip: String },
    Drifted { expected: String, actual: String },
}

impl ExitIpDriftVerdict {
    pub fn is_drifted(&self) -> bool {
        matches!(self, Self::Drifted { .. })
    }
}

/// Parses user-configured proxy strings such as `http://127.0.0.1:17897`,
/// `socks5://127.0.0.1:17897`, or bare `127.0.0.1:17897`.
pub fn parse_proxy_endpoint(raw: &str) -> Option<ParsedProxyEndpoint> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.chars().any(char::is_whitespace) {
        return None;
    }

    let (raw_scheme, rest) = match trimmed.split_once("://") {
        Some((s, r)) => (s.to_ascii_lowercase(), r),
        None => ("http".to_string(), trimmed),
    };

    let scheme = match raw_scheme.as_str() {
        "http" | "https" => ProxyEndpointScheme::Http,
        "socks5" | "socks5h" | "socks" => ProxyEndpointScheme::Socks5,
        _ => return None,
    };

    let authority = rest.strip_suffix('/').unwrap_or(rest);
    if authority.is_empty()
        || authority.contains('@')
        || authority.contains('/')
        || authority.contains('?')
        || authority.contains('#')
    {
        return None;
    }

    let (host, port_str) = if let Some(inner) = authority.strip_prefix('[') {
        let (ipv6_host, after_bracket) = inner.split_once(']')?;
        let port_str = after_bracket.strip_prefix(':')?;
        (ipv6_host, port_str)
    } else {
        let (h, p) = authority.rsplit_once(':')?;
        if h.contains(':') {
            return None;
        }
        (h, p)
    };

    let host = host.trim();
    if host.is_empty() {
        return None;
    }

    let port: u16 = port_str.parse().ok()?;
    if port == 0 {
        return None;
    }

    Some(ParsedProxyEndpoint {
        scheme,
        host: host.to_string(),
        port,
    })
}

/// Validates and canonicalizes an IPv4 or IPv6 literal.
/// Rejects empty text, HTML error pages, hostnames, CIDR notation, or multi-line responses.
pub fn normalize_valid_ip(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.len() > 64
        || trimmed.chars().any(|c| c.is_whitespace() || c == '/')
    {
        return None;
    }
    trimmed.parse::<IpAddr>().ok().map(|ip| ip.to_string())
}

pub fn evaluate(expected_raw: &str, detected_raw: Option<&str>) -> ExitIpDriftVerdict {
    let Some(expected) = normalize_valid_ip(expected_raw) else {
        return ExitIpDriftVerdict::Unconfigured;
    };
    let Some(actual) = detected_raw.and_then(normalize_valid_ip) else {
        return ExitIpDriftVerdict::ProbeFailed;
    };
    if actual == expected {
        ExitIpDriftVerdict::Matched { ip: actual }
    } else {
        ExitIpDriftVerdict::Drifted { expected, actual }
    }
}

/// Queries lightweight plain-text IP echo endpoints through the configured local proxy.
/// Returns a validated canonical IP string, or `None` if all endpoints fail or time out.
pub async fn probe_exit_ip(
    proxy: &ParsedProxyEndpoint,
    endpoints: &[&str],
    timeout: Duration,
) -> Option<String> {
    let proxy_cfg = reqwest::Proxy::all(proxy.reqwest_proxy_url()).ok()?;
    let client = reqwest::Client::builder()
        .proxy(proxy_cfg)
        .timeout(timeout)
        .build()
        .ok()?;

    let targets = if endpoints.is_empty() {
        DEFAULT_PROBE_ENDPOINTS
    } else {
        endpoints
    };

    for endpoint in targets {
        let resp = match client
            .get(*endpoint)
            .header(reqwest::header::USER_AGENT, "ClashVergeHUD/1.0")
            .header(reqwest::header::ACCEPT, "text/plain")
            .send()
            .await
        {
            Ok(r) => r,
            Err(_) => continue,
        };

        if !resp.status().is_success() {
            continue;
        }
        let Ok(bytes) = resp.bytes().await else {
            continue;
        };
        if bytes.len() > 256 {
            continue;
        }
        let Ok(body) = std::str::from_utf8(&bytes) else {
            continue;
        };
        if let Some(valid_ip) = normalize_valid_ip(body) {
            return Some(valid_ip);
        }
    }

    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::Path;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct SharedExitIpFixtures {
        proxy_endpoint_cases: Vec<ProxyEndpointCase>,
        #[serde(rename = "normalizeIPCases")]
        normalize_ip_cases: Vec<NormalizeIpCase>,
        verdict_cases: Vec<VerdictCase>,
    }

    #[derive(Deserialize)]
    struct ProxyEndpointCase {
        raw: String,
        expected: Option<ParsedProxyEndpoint>,
    }

    #[derive(Deserialize)]
    struct NormalizeIpCase {
        raw: String,
        expected: Option<String>,
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct VerdictCase {
        expected_raw: String,
        detected_raw: Option<String>,
        verdict: String,
        #[serde(rename = "expectedIP")]
        expected_ip: Option<String>,
        #[serde(rename = "actualIP")]
        actual_ip: Option<String>,
        is_drifted: bool,
    }

    #[test]
    fn shared_exit_ip_drift_fixtures_all_pass() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join("..")
            .join("shared")
            .join("schemas")
            .join("fixtures")
            .join("exit-ip-drift-cases.json");
        let raw = fs::read_to_string(&path).expect("read exit-ip-drift-cases.json");
        let fixtures: SharedExitIpFixtures =
            serde_json::from_str(&raw).expect("parse exit-ip-drift-cases.json");

        for case in &fixtures.proxy_endpoint_cases {
            assert_eq!(
                parse_proxy_endpoint(&case.raw),
                case.expected,
                "proxy endpoint case failed for {:?}",
                case.raw
            );
        }

        for case in &fixtures.normalize_ip_cases {
            assert_eq!(
                normalize_valid_ip(&case.raw),
                case.expected,
                "normalize_valid_ip case failed for {:?}",
                case.raw
            );
        }

        for case in &fixtures.verdict_cases {
            let verdict = evaluate(&case.expected_raw, case.detected_raw.as_deref());
            assert_eq!(verdict.is_drifted(), case.is_drifted);
            match case.verdict.as_str() {
                "matched" => {
                    assert_eq!(
                        verdict,
                        ExitIpDriftVerdict::Matched {
                            ip: case.actual_ip.clone().expect("actualIP present"),
                        }
                    );
                }
                "drifted" => {
                    assert_eq!(
                        verdict,
                        ExitIpDriftVerdict::Drifted {
                            expected: case.expected_ip.clone().expect("expectedIP present"),
                            actual: case.actual_ip.clone().expect("actualIP present"),
                        }
                    );
                }
                "probeFailed" => assert_eq!(verdict, ExitIpDriftVerdict::ProbeFailed),
                "unconfigured" => assert_eq!(verdict, ExitIpDriftVerdict::Unconfigured),
                other => panic!("unexpected verdict fixture value: {other}"),
            }
        }
    }

    #[tokio::test]
    async fn probe_exit_ip_reads_canonical_ip_via_local_http_proxy() {
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind local mock proxy");
        let port = listener.local_addr().expect("local addr").port();

        let server_task = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.expect("accept proxy client");
            let mut buf = [0u8; 2048];
            let _ = socket.read(&mut buf).await;
            let body = "203.0.113.10\n";
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                body.len(),
                body
            );
            socket.write_all(resp.as_bytes()).await.expect("write resp");
        });

        let endpoint = ParsedProxyEndpoint {
            scheme: ProxyEndpointScheme::Http,
            host: "127.0.0.1".to_string(),
            port,
        };
        let detected = probe_exit_ip(
            &endpoint,
            &["http://ip-echo.example/"],
            Duration::from_secs(3),
        )
        .await;
        server_task.await.expect("mock proxy task");

        assert_eq!(detected.as_deref(), Some("203.0.113.10"));
    }
}
