use crate::config_reader::ClashConfigReader;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fmt;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpStream;

pub const DEFAULT_WINDOWS_PIPE: &str = r"\\.\pipe\verge-mihomo";

// MARK: - Mihomo REST API Models

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoConnectionsResponse {
    pub download_total: Option<i64>,
    pub upload_total: Option<i64>,
    pub connections: Option<Vec<MihomoConnection>>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoConnection {
    pub id: String,
    pub metadata: MihomoMetadata,
    pub upload: Option<i64>,
    pub download: Option<i64>,
    pub chains: Option<Vec<String>>,
    pub rule: Option<String>,
    pub rule_payload: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoMetadata {
    pub network: Option<String>,
    #[serde(rename = "type")]
    pub conn_type: Option<String>,
    #[serde(rename = "destinationIP")]
    pub destination_ip: Option<String>,
    pub destination_port: Option<String>,
    pub inbound_port: Option<String>,
    pub inbound_name: Option<String>,
    pub host: Option<String>,
    pub process: Option<String>,
    pub process_path: Option<String>,
    pub sniff_host: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoProxiesResponse {
    pub proxies: Option<HashMap<String, MihomoProxyEntry>>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoProxyHistoryEntry {
    pub time: Option<String>,
    pub delay: Option<u32>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoProxyEntry {
    pub name: Option<String>,
    #[serde(rename = "type")]
    pub proxy_type: Option<String>,
    pub now: Option<String>,
    pub all: Option<Vec<String>>,
    pub history: Option<Vec<MihomoProxyHistoryEntry>>,
}

impl MihomoProxyEntry {
    pub fn latest_valid_delay_ms(&self) -> Option<u32> {
        let last = self.history.as_ref()?.last()?.delay?;
        (last > 0).then_some(last)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoProxyDelayResponse {
    pub delay: Option<u32>,
    pub message: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoRuleProvidersResponse {
    pub providers: Option<HashMap<String, MihomoRuleProvider>>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoRuleProvider {
    pub name: Option<String>,
    #[serde(rename = "type")]
    pub provider_type: Option<String>,
    pub vehicle_type: Option<String>,
    pub behavior: Option<String>,
    pub rule_count: Option<usize>,
    pub updated_at: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoRulesResponse {
    pub rules: Option<Vec<MihomoRuleEntry>>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoRuleExtra {
    pub disabled: Option<bool>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoRuleEntry {
    pub index: Option<usize>,
    #[serde(rename = "type")]
    pub rule_type: Option<String>,
    pub payload: Option<String>,
    pub proxy: Option<String>,
    pub extra: Option<MihomoRuleExtra>,
}

// MARK: - Transport & Error Types

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HttpResponse {
    pub status_code: u16,
    pub headers: HashMap<String, String>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    pub fn is_success(&self) -> bool {
        (200..300).contains(&self.status_code)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TransportError {
    ConnectFailed(String),
    Timeout,
    SendFailed(String),
    ReadFailed(String),
    MalformedResponse,
    UnsupportedPlatform(String),
}

impl fmt::Display for TransportError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ConnectFailed(msg) => write!(f, "Cannot connect to Clash Verge core: {msg}"),
            Self::Timeout => write!(f, "Request to Clash Verge core timed out"),
            Self::SendFailed(msg) => write!(f, "Failed sending request to Clash core: {msg}"),
            Self::ReadFailed(msg) => write!(f, "Failed reading response from Clash core: {msg}"),
            Self::MalformedResponse => write!(f, "Malformed HTTP response from Clash core"),
            Self::UnsupportedPlatform(msg) => write!(f, "Transport unsupported on platform: {msg}"),
        }
    }
}

impl std::error::Error for TransportError {}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MihomoClientError {
    Transport(TransportError),
    HttpStatus(u16, String),
    DecodeFailed(String),
}

impl fmt::Display for MihomoClientError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Transport(err) => write!(f, "{err}"),
            Self::HttpStatus(code, detail) if detail.is_empty() => {
                write!(f, "Clash core returned HTTP {code}")
            }
            Self::HttpStatus(code, detail) => write!(f, "Clash core HTTP {code}: {detail}"),
            Self::DecodeFailed(msg) => write!(f, "Failed to decode JSON from Clash core: {msg}"),
        }
    }
}

impl std::error::Error for MihomoClientError {}

#[derive(Clone, PartialEq, Eq)]
pub enum MihomoEndpoint {
    NamedPipe {
        path: String,
        secret: Option<String>,
    },
    Tcp {
        addr: String,
        secret: Option<String>,
    },
}

impl fmt::Debug for MihomoEndpoint {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NamedPipe { path, secret } => f
                .debug_struct("NamedPipe")
                .field("path", path)
                .field("secret", &secret.as_ref().map(|_| "<redacted>"))
                .finish(),
            Self::Tcp { addr, secret } => f
                .debug_struct("Tcp")
                .field("addr", addr)
                .field("secret", &secret.as_ref().map(|_| "<redacted>"))
                .finish(),
        }
    }
}

// MARK: - Traits for Rule & Proxy Operations (Mockable in Unit Tests)

pub trait MihomoRuleApi: Send + Sync {
    fn fetch_rule_providers(&self) -> Result<HashMap<String, MihomoRuleProvider>, MihomoClientError>;
    fn reload_rule_provider(&self, name: &str) -> Result<(), MihomoClientError>;
    fn close_connection(&self, id: &str) -> Result<(), MihomoClientError>;
    fn fetch_active_connections(&self) -> Option<Vec<MihomoConnection>> {
        None
    }
}

pub trait MihomoProxyApi: Send + Sync {
    fn fetch_proxies_result(&self) -> Result<HashMap<String, MihomoProxyEntry>, MihomoClientError>;
    fn select_proxy(&self, group: &str, node_name: &str) -> Result<(), MihomoClientError>;
    fn test_proxy_delay(
        &self,
        node_name: &str,
        test_url: &str,
        timeout_ms: u32,
    ) -> Result<u32, MihomoClientError>;
}

// MARK: - HTTP/1.1 Wire Framing & Chunked Decoder

pub fn build_http_request(
    method: &str,
    endpoint: &str,
    json_body: Option<&[u8]>,
    secret: Option<&str>,
) -> Vec<u8> {
    let mut lines = vec![
        format!("{method} {endpoint} HTTP/1.1"),
        "Host: localhost".to_string(),
        "Connection: close".to_string(),
    ];
    if let Some(sec) = secret {
        let trimmed = sec.trim();
        if !trimmed.is_empty() {
            lines.push(format!("Authorization: Bearer {trimmed}"));
        }
    }
    if let Some(body) = json_body {
        lines.push("Content-Type: application/json".to_string());
        lines.push(format!("Content-Length: {}", body.len()));
    } else if method == "PUT" || method == "POST" {
        lines.push("Content-Length: 0".to_string());
    }
    let header_block = format!("{}\r\n\r\n", lines.join("\r\n"));
    let mut payload = header_block.into_bytes();
    if let Some(body) = json_body {
        payload.extend_from_slice(body);
    }
    payload
}

pub fn parse_http_response(raw: &[u8]) -> Result<HttpResponse, TransportError> {
    let header_end = find_subsequence(raw, b"\r\n\r\n").ok_or(TransportError::MalformedResponse)?;
    let header_bytes = &raw[..header_end];
    let raw_body = &raw[header_end + 4..];

    let header_text = std::str::from_utf8(header_bytes).map_err(|_| TransportError::MalformedResponse)?;
    let mut lines = header_text.split("\r\n");
    let status_line = lines.next().ok_or(TransportError::MalformedResponse)?;
    let mut status_parts = status_line.splitn(3, ' ');
    let _http_ver = status_parts.next().ok_or(TransportError::MalformedResponse)?;
    let status_code = status_parts
        .next()
        .and_then(|s| s.parse::<u16>().ok())
        .ok_or(TransportError::MalformedResponse)?;

    let mut headers = HashMap::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_string());
        }
    }

    let is_chunked = headers
        .get("transfer-encoding")
        .is_some_and(|v| v.to_ascii_lowercase().contains("chunked"));

    let body = if status_code == 204 || status_code == 304 {
        Vec::new()
    } else if is_chunked {
        decode_chunked(raw_body)
    } else if let Some(cl) = headers
        .get("content-length")
        .and_then(|v| v.parse::<usize>().ok())
    {
        raw_body[..raw_body.len().min(cl)].to_vec()
    } else {
        raw_body.to_vec()
    };

    Ok(HttpResponse {
        status_code,
        headers,
        body,
    })
}

pub fn decode_chunked(data: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut cursor: usize = 0;

    while cursor < data.len() {
        let Some(rel_end) = find_subsequence(&data[cursor..], b"\r\n") else {
            break;
        };
        let size_line = &data[cursor..cursor + rel_end];
        let size_str = std::str::from_utf8(size_line)
            .ok()
            .and_then(|s| s.split(';').next())
            .map(str::trim)
            .unwrap_or("");
        let Ok(chunk_size) = usize::from_str_radix(size_str, 16) else {
            break;
        };
        if chunk_size == 0 {
            break;
        }
        let chunk_start = cursor + rel_end + 2;
        let chunk_end = chunk_start.saturating_add(chunk_size).min(data.len());
        out.extend_from_slice(&data[chunk_start..chunk_end]);
        cursor = chunk_end.saturating_add(2).min(data.len());
    }

    out
}

fn is_chunked_body_complete(data: &[u8]) -> bool {
    let mut cursor: usize = 0;
    while cursor < data.len() {
        let Some(rel_end) = find_subsequence(&data[cursor..], b"\r\n") else {
            return false;
        };
        let size_line = &data[cursor..cursor + rel_end];
        let size_str = std::str::from_utf8(size_line)
            .ok()
            .and_then(|s| s.split(';').next())
            .map(str::trim)
            .unwrap_or("");
        let Ok(chunk_size) = usize::from_str_radix(size_str, 16) else {
            return false;
        };
        let after_size = cursor + rel_end + 2;
        if chunk_size == 0 {
            // Terminal chunk ends with trailing CRLF (or trailer headers followed by CRLFCRLF)
            return data[after_size..].starts_with(b"\r\n")
                || find_subsequence(&data[after_size..], b"\r\n\r\n").is_some();
        }
        let next_cursor = match after_size.checked_add(chunk_size).and_then(|v| v.checked_add(2)) {
            Some(v) if v <= data.len() => v,
            _ => return false,
        };
        cursor = next_cursor;
    }
    false
}

fn is_http_response_complete(buf: &[u8]) -> bool {
    let Some(header_end) = find_subsequence(buf, b"\r\n\r\n") else {
        return false;
    };
    let Ok(header_text) = std::str::from_utf8(&buf[..header_end]) else {
        return false;
    };
    let mut lines = header_text.split("\r\n");
    let status_code = lines
        .next()
        .and_then(|l| l.split_whitespace().nth(1))
        .and_then(|s| s.parse::<u16>().ok());

    if let Some(code) = status_code {
        if code == 204 || code == 304 || (100..200).contains(&code) {
            return true;
        }
    }

    let raw_body = &buf[header_end + 4..];
    let mut content_length: Option<usize> = None;
    let mut is_chunked = false;

    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            let key = k.trim();
            let val = v.trim();
            if key.eq_ignore_ascii_case("content-length") {
                content_length = val.parse::<usize>().ok();
            } else if key.eq_ignore_ascii_case("transfer-encoding")
                && val.to_ascii_lowercase().contains("chunked")
            {
                is_chunked = true;
            }
        }
    }

    if is_chunked {
        return is_chunked_body_complete(raw_body);
    }
    if let Some(cl) = content_length {
        return raw_body.len() >= cl;
    }
    false
}

pub fn encode_uri_component(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for byte in raw.as_bytes() {
        let is_unreserved = byte.is_ascii_alphanumeric()
            || matches!(*byte, b'-' | b'.' | b'_' | b'~');
        if is_unreserved {
            out.push(*byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

pub fn normalize_pipe_name(raw: &str) -> String {
    let trimmed = raw.trim();
    let lower = trimmed.to_ascii_lowercase();
    if lower.starts_with(r"\\.\pipe\") || lower.starts_with(r"\\?\pipe\") {
        trimmed.to_string()
    } else {
        format!(r"\\.\pipe\{}", trimmed.trim_start_matches('\\'))
    }
}

pub fn normalize_tcp_addr(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let no_scheme = trimmed
        .strip_prefix("http://")
        .or_else(|| trimmed.strip_prefix("https://"))
        .unwrap_or(trimmed);
    let authority = no_scheme.split('/').next().unwrap_or("").trim();
    if authority.is_empty() {
        return None;
    }
    if let Some(port_only) = authority.strip_prefix(':') {
        let port: u16 = port_only.parse().ok()?;
        return (port > 0).then(|| format!("127.0.0.1:{port}"));
    }
    if let Some(rest) = authority.strip_prefix("0.0.0.0:") {
        let port: u16 = rest.parse().ok()?;
        return (port > 0).then(|| format!("127.0.0.1:{port}"));
    }
    if let Some(rest) = authority.strip_prefix("[::]:") {
        let port: u16 = rest.parse().ok()?;
        return (port > 0).then(|| format!("127.0.0.1:{port}"));
    }
    let (host, port_str) = authority.rsplit_once(':')?;
    let port: u16 = port_str.parse().ok()?;
    if host.trim().is_empty() || port == 0 {
        return None;
    }
    Some(format!("{}:{port}", host.trim()))
}

pub fn parse_custom_endpoint(raw: &str, secret: Option<String>) -> Option<MihomoEndpoint> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if trimmed.starts_with(r"\\") || trimmed.to_ascii_lowercase().contains(r"\pipe\") {
        return Some(MihomoEndpoint::NamedPipe {
            path: normalize_pipe_name(trimmed),
            secret,
        });
    }
    if trimmed.starts_with("http://")
        || trimmed.starts_with("https://")
        || trimmed.contains(':')
    {
        if let Some(addr) = normalize_tcp_addr(trimmed) {
            return Some(MihomoEndpoint::Tcp { addr, secret });
        }
    }
    Some(MihomoEndpoint::NamedPipe {
        path: normalize_pipe_name(trimmed),
        secret,
    })
}

/// Resolves ordered candidate endpoints for Clash Verge Rev on Windows:
/// 1. User custom override (if provided)
/// 2. `external-controller-pipe` dynamically read from `clash-verge.yaml`
/// 3. Fallback default pipe `\\.\pipe\verge-mihomo`
/// 4. Optional TCP `external-controller` + `secret` fallback from `clash-verge.yaml`
pub fn candidate_endpoints(custom_override: &str, clash_base_dir: &Path) -> Vec<MihomoEndpoint> {
    let cfg = ClashConfigReader::new(clash_base_dir.to_path_buf()).read_controller_config();
    let mut candidates: Vec<MihomoEndpoint> = Vec::new();

    if let Some(custom) = parse_custom_endpoint(custom_override, cfg.secret.clone()) {
        push_unique_endpoint(&mut candidates, custom);
    }
    if let Some(pipe) = cfg.pipe_name.as_deref() {
        if !pipe.trim().is_empty() {
            push_unique_endpoint(
                &mut candidates,
                MihomoEndpoint::NamedPipe {
                    path: normalize_pipe_name(pipe),
                    secret: cfg.secret.clone(),
                },
            );
        }
    }
    push_unique_endpoint(
        &mut candidates,
        MihomoEndpoint::NamedPipe {
            path: DEFAULT_WINDOWS_PIPE.to_string(),
            secret: cfg.secret.clone(),
        },
    );
    if let Some(tcp_raw) = cfg.tcp_addr.as_deref() {
        if let Some(addr) = normalize_tcp_addr(tcp_raw) {
            push_unique_endpoint(
                &mut candidates,
                MihomoEndpoint::Tcp {
                    addr,
                    secret: cfg.secret,
                },
            );
        }
    }

    candidates
}

fn push_unique_endpoint(list: &mut Vec<MihomoEndpoint>, item: MihomoEndpoint) {
    if !list.iter().any(|existing| existing == &item) {
        list.push(item);
    }
}

pub async fn exchange_over_stream<S>(
    stream: &mut S,
    request_bytes: &[u8],
) -> Result<HttpResponse, TransportError>
where
    S: AsyncRead + AsyncWrite + Unpin,
{
    stream
        .write_all(request_bytes)
        .await
        .map_err(|e| TransportError::SendFailed(e.to_string()))?;
    stream
        .flush()
        .await
        .map_err(|e| TransportError::SendFailed(e.to_string()))?;

    let mut response_buf: Vec<u8> = Vec::with_capacity(4096);
    let mut chunk = [0u8; 16384];
    loop {
        let n = stream
            .read(&mut chunk)
            .await
            .map_err(|e| TransportError::ReadFailed(e.to_string()))?;
        if n == 0 {
            break;
        }
        response_buf.extend_from_slice(&chunk[..n]);
        if is_http_response_complete(&response_buf) {
            break;
        }
    }

    parse_http_response(&response_buf)
}

#[cfg(windows)]
async fn connect_named_pipe(
    pipe_path: &str,
    timeout: Duration,
) -> Result<tokio::net::windows::named_pipe::NamedPipeClient, TransportError> {
    use tokio::net::windows::named_pipe::ClientOptions;

    const ERROR_PIPE_BUSY: i32 = 231;

    tokio::time::timeout(timeout, async {
        loop {
            match ClientOptions::new().open(pipe_path) {
                Ok(client) => return Ok(client),
                Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY) => {
                    tokio::time::sleep(Duration::from_millis(25)).await;
                }
                Err(e) => return Err(TransportError::ConnectFailed(e.to_string())),
            }
        }
    })
    .await
    .map_err(|_| TransportError::Timeout)?
}

async fn request_single_endpoint(
    endpoint: &MihomoEndpoint,
    method: &str,
    path: &str,
    json_body: Option<&[u8]>,
    timeout: Duration,
) -> Result<HttpResponse, TransportError> {
    match endpoint {
        MihomoEndpoint::NamedPipe {
            path: pipe_path,
            secret,
        } => {
            #[cfg(windows)]
            {
                let req_bytes = build_http_request(method, path, json_body, secret.as_deref());
                let mut client = connect_named_pipe(pipe_path, timeout).await?;
                tokio::time::timeout(timeout, exchange_over_stream(&mut client, &req_bytes))
                    .await
                    .map_err(|_| TransportError::Timeout)?
            }
            #[cfg(not(windows))]
            {
                let _ = (pipe_path, secret, method, path, json_body, timeout);
                Err(TransportError::UnsupportedPlatform(
                    "Windows Named Pipe is only available on Windows".to_string(),
                ))
            }
        }
        MihomoEndpoint::Tcp { addr, secret } => {
            let req_bytes = build_http_request(method, path, json_body, secret.as_deref());
            let mut stream = tokio::time::timeout(timeout, TcpStream::connect(addr))
                .await
                .map_err(|_| TransportError::Timeout)?
                .map_err(|e| TransportError::ConnectFailed(e.to_string()))?;
            tokio::time::timeout(timeout, exchange_over_stream(&mut stream, &req_bytes))
                .await
                .map_err(|_| TransportError::Timeout)?
        }
    }
}

fn blocking_io_runtime() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("cvh-mihomo-io")
            .enable_all()
            .build()
            .expect("build mihomo IO runtime")
    })
}

/// Executes an async IO future on the dedicated IO runtime via channel handoff so synchronous
/// callers never panic with "Cannot start a runtime from within a runtime".
fn run_on_io_runtime<F, T>(fut: F) -> T
where
    F: Future<Output = T> + Send + 'static,
    T: Send + 'static,
{
    let (tx, rx) = std::sync::mpsc::sync_channel(1);
    blocking_io_runtime().spawn(async move {
        let result = fut.await;
        let _ = tx.send(result);
    });
    rx.recv().expect("mihomo IO runtime task dropped")
}

// MARK: - Live Mihomo Client (Named Pipe Primary + Optional TCP/Secret Fallback)

#[derive(Debug)]
pub struct MihomoClient {
    clash_base_dir: PathBuf,
    fixed_endpoints: Option<Vec<MihomoEndpoint>>,
    custom_override: Mutex<String>,
}

impl Default for MihomoClient {
    fn default() -> Self {
        Self::new(crate::config_reader::default_clash_base_dir())
    }
}

impl MihomoClient {
    pub fn new(clash_base_dir: PathBuf) -> Self {
        Self {
            clash_base_dir,
            fixed_endpoints: None,
            custom_override: Mutex::new(String::new()),
        }
    }

    pub fn with_fixed_endpoint(endpoint: MihomoEndpoint) -> Self {
        Self {
            clash_base_dir: PathBuf::new(),
            fixed_endpoints: Some(vec![endpoint]),
            custom_override: Mutex::new(String::new()),
        }
    }

    pub fn set_custom_socket_path(&self, raw: &str) {
        if let Ok(mut guard) = self.custom_override.lock() {
            *guard = raw.trim().to_string();
        }
    }

    pub fn resolved_endpoints(&self) -> Vec<MihomoEndpoint> {
        if let Some(ref fixed) = self.fixed_endpoints {
            return fixed.clone();
        }
        let custom = self
            .custom_override
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default();
        candidate_endpoints(&custom, &self.clash_base_dir)
    }

    pub async fn request_async(
        &self,
        method: &str,
        endpoint: &str,
        json_body: Option<&[u8]>,
        timeout: Duration,
    ) -> Result<HttpResponse, TransportError> {
        let candidates = self.resolved_endpoints();
        let mut last_err = TransportError::ConnectFailed("no controller endpoints configured".to_string());
        for candidate in &candidates {
            match request_single_endpoint(candidate, method, endpoint, json_body, timeout).await {
                Ok(resp) => return Ok(resp),
                Err(err) => last_err = err,
            }
        }
        Err(last_err)
    }

    pub async fn fetch_connections_async(&self) -> Option<MihomoConnectionsResponse> {
        let resp = self
            .request_async("GET", "/connections", None, Duration::from_secs(2))
            .await
            .ok()?;
        if !resp.is_success() {
            return None;
        }
        serde_json::from_slice(&resp.body).ok()
    }

    pub async fn fetch_proxies_result_async(
        &self,
    ) -> Result<HashMap<String, MihomoProxyEntry>, MihomoClientError> {
        let resp = self
            .request_async("GET", "/proxies", None, Duration::from_secs(3))
            .await
            .map_err(MihomoClientError::Transport)?;
        if !resp.is_success() {
            return Err(MihomoClientError::HttpStatus(
                resp.status_code,
                extract_error_message(&resp.body),
            ));
        }
        let decoded: MihomoProxiesResponse = serde_json::from_slice(&resp.body)
            .map_err(|e| MihomoClientError::DecodeFailed(e.to_string()))?;
        Ok(decoded.proxies.unwrap_or_default())
    }

    pub async fn select_proxy_async(
        &self,
        group: &str,
        node_name: &str,
    ) -> Result<(), MihomoClientError> {
        let encoded_group = encode_uri_component(group);
        let body = serde_json::to_vec(&serde_json::json!({ "name": node_name }))
            .map_err(|e| MihomoClientError::DecodeFailed(e.to_string()))?;
        let resp = self
            .request_async(
                "PUT",
                &format!("/proxies/{encoded_group}"),
                Some(&body),
                Duration::from_secs(3),
            )
            .await
            .map_err(MihomoClientError::Transport)?;
        if !resp.is_success() {
            return Err(MihomoClientError::HttpStatus(
                resp.status_code,
                extract_error_message(&resp.body),
            ));
        }
        Ok(())
    }

    pub async fn test_proxy_delay_async(
        &self,
        node_name: &str,
        test_url: &str,
        timeout_ms: u32,
    ) -> Result<u32, MihomoClientError> {
        let encoded_node = encode_uri_component(node_name);
        let encoded_url = encode_uri_component(test_url);
        let clamped_timeout = timeout_ms.clamp(1000, 10_000);
        let transport_secs = u64::from((clamped_timeout / 1000) + 2).max(2);
        let endpoint =
            format!("/proxies/{encoded_node}/delay?url={encoded_url}&timeout={clamped_timeout}");

        let resp = self
            .request_async("GET", &endpoint, None, Duration::from_secs(transport_secs))
            .await
            .map_err(MihomoClientError::Transport)?;
        if !resp.is_success() {
            return Err(MihomoClientError::HttpStatus(
                resp.status_code,
                extract_error_message(&resp.body),
            ));
        }
        let decoded: MihomoProxyDelayResponse = serde_json::from_slice(&resp.body)
            .map_err(|_| MihomoClientError::HttpStatus(504, "Timeout".to_string()))?;
        match decoded.delay {
            Some(delay) if delay > 0 => Ok(delay),
            _ => Err(MihomoClientError::HttpStatus(504, "Timeout".to_string())),
        }
    }

    pub async fn fetch_rules_async(&self) -> Option<Vec<MihomoRuleEntry>> {
        let resp = self
            .request_async("GET", "/rules", None, Duration::from_secs(4))
            .await
            .ok()?;
        if !resp.is_success() {
            return None;
        }
        let decoded: MihomoRulesResponse = serde_json::from_slice(&resp.body).ok()?;
        decoded.rules
    }

    pub async fn fetch_rule_providers_async(
        &self,
    ) -> Result<HashMap<String, MihomoRuleProvider>, MihomoClientError> {
        let resp = self
            .request_async("GET", "/providers/rules", None, Duration::from_secs(3))
            .await
            .map_err(MihomoClientError::Transport)?;
        if !resp.is_success() {
            return Err(MihomoClientError::HttpStatus(
                resp.status_code,
                extract_error_message(&resp.body),
            ));
        }
        let decoded: MihomoRuleProvidersResponse = serde_json::from_slice(&resp.body)
            .map_err(|e| MihomoClientError::DecodeFailed(e.to_string()))?;
        Ok(decoded.providers.unwrap_or_default())
    }

    pub async fn reload_rule_provider_async(&self, name: &str) -> Result<(), MihomoClientError> {
        let encoded = encode_uri_component(name);
        let resp = self
            .request_async(
                "PUT",
                &format!("/providers/rules/{encoded}"),
                None,
                Duration::from_secs(5),
            )
            .await
            .map_err(MihomoClientError::Transport)?;
        if !resp.is_success() {
            return Err(MihomoClientError::HttpStatus(
                resp.status_code,
                extract_error_message(&resp.body),
            ));
        }
        Ok(())
    }

    pub async fn close_connection_async(&self, id: &str) -> Result<(), MihomoClientError> {
        let encoded = encode_uri_component(id);
        let resp = self
            .request_async(
                "DELETE",
                &format!("/connections/{encoded}"),
                None,
                Duration::from_secs(2),
            )
            .await
            .map_err(MihomoClientError::Transport)?;
        // 404 means the connection already ended naturally — treat as idempotent success.
        if resp.is_success() || resp.status_code == 404 {
            return Ok(());
        }
        Err(MihomoClientError::HttpStatus(
            resp.status_code,
            extract_error_message(&resp.body),
        ))
    }

    fn clone_for_io(&self) -> Self {
        let custom = self
            .custom_override
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default();
        Self {
            clash_base_dir: self.clash_base_dir.clone(),
            fixed_endpoints: self.fixed_endpoints.clone(),
            custom_override: Mutex::new(custom),
        }
    }
}

impl MihomoRuleApi for MihomoClient {
    fn fetch_rule_providers(&self) -> Result<HashMap<String, MihomoRuleProvider>, MihomoClientError> {
        let client = self.clone_for_io();
        run_on_io_runtime(async move { client.fetch_rule_providers_async().await })
    }

    fn reload_rule_provider(&self, name: &str) -> Result<(), MihomoClientError> {
        let client = self.clone_for_io();
        let owned = name.to_string();
        run_on_io_runtime(async move { client.reload_rule_provider_async(&owned).await })
    }

    fn close_connection(&self, id: &str) -> Result<(), MihomoClientError> {
        let client = self.clone_for_io();
        let owned = id.to_string();
        run_on_io_runtime(async move { client.close_connection_async(&owned).await })
    }

    fn fetch_active_connections(&self) -> Option<Vec<MihomoConnection>> {
        let client = self.clone_for_io();
        run_on_io_runtime(async move {
            client
                .fetch_connections_async()
                .await
                .and_then(|resp| resp.connections)
        })
    }
}

impl MihomoProxyApi for MihomoClient {
    fn fetch_proxies_result(&self) -> Result<HashMap<String, MihomoProxyEntry>, MihomoClientError> {
        let client = self.clone_for_io();
        run_on_io_runtime(async move { client.fetch_proxies_result_async().await })
    }

    fn select_proxy(&self, group: &str, node_name: &str) -> Result<(), MihomoClientError> {
        let client = self.clone_for_io();
        let owned_group = group.to_string();
        let owned_node = node_name.to_string();
        run_on_io_runtime(async move { client.select_proxy_async(&owned_group, &owned_node).await })
    }

    fn test_proxy_delay(
        &self,
        node_name: &str,
        test_url: &str,
        timeout_ms: u32,
    ) -> Result<u32, MihomoClientError> {
        let client = self.clone_for_io();
        let owned_node = node_name.to_string();
        let owned_url = test_url.to_string();
        run_on_io_runtime(async move {
            client
                .test_proxy_delay_async(&owned_node, &owned_url, timeout_ms)
                .await
        })
    }
}

fn find_subsequence(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.is_empty() || needle.len() > haystack.len() {
        return None;
    }
    haystack.windows(needle.len()).position(|w| w == needle)
}

fn extract_error_message(body: &[u8]) -> String {
    if body.is_empty() {
        return String::new();
    }
    if let Ok(json) = serde_json::from_slice::<serde_json::Value>(body) {
        if let Some(msg) = json.get("message").and_then(|v| v.as_str()) {
            return msg.to_string();
        }
    }
    let slice = &body[..body.len().min(160)];
    String::from_utf8_lossy(slice).trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::sync::atomic::{AtomicU64, Ordering};
    use tokio::net::TcpListener;

    static TEST_COUNTER: AtomicU64 = AtomicU64::new(0);

    #[test]
    fn chunked_decoding_multi_chunk_and_extensions() {
        let raw_chunked = b"5;ext=1\r\nHello\r\n7\r\n, World\r\n0\r\n\r\n";
        let decoded = decode_chunked(raw_chunked);
        assert_eq!(std::str::from_utf8(&decoded).unwrap(), "Hello, World");
    }

    #[test]
    fn parse_http_response_chunked_and_no_content() {
        let valid_chunked = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: application/json\r\n\r\nb\r\n{\"ok\":true}\r\n0\r\n\r\n";
        let resp = parse_http_response(valid_chunked).expect("parse chunked response");
        assert_eq!(resp.status_code, 200);
        assert!(resp.is_success());
        assert_eq!(std::str::from_utf8(&resp.body).unwrap(), "{\"ok\":true}");

        let no_content = b"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n";
        let resp_204 = parse_http_response(no_content).expect("parse 204 response");
        assert_eq!(resp_204.status_code, 204);
        assert!(resp_204.is_success());
        assert!(resp_204.body.is_empty());
    }

    #[test]
    fn candidate_endpoints_prefer_yaml_pipe_and_fallback_to_tcp_secret() {
        let n = TEST_COUNTER.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("cvh-mihomo-{}-{n}", std::process::id()));
        fs::create_dir_all(&dir).expect("create temp dir");
        fs::write(
            dir.join("clash-verge.yaml"),
            "external-controller-pipe: '\\\\.\\pipe\\custom-mihomo'\nexternal-controller: ':9097'\nsecret: 'top-secret'\n",
        )
        .expect("write clash-verge.yaml");

        let endpoints = candidate_endpoints("", &dir);
        let _ = fs::remove_dir_all(&dir);

        assert_eq!(
            endpoints,
            vec![
                MihomoEndpoint::NamedPipe {
                    path: r"\\.\pipe\custom-mihomo".to_string(),
                    secret: Some("top-secret".to_string()),
                },
                MihomoEndpoint::NamedPipe {
                    path: DEFAULT_WINDOWS_PIPE.to_string(),
                    secret: Some("top-secret".to_string()),
                },
                MihomoEndpoint::Tcp {
                    addr: "127.0.0.1:9097".to_string(),
                    secret: Some("top-secret".to_string()),
                },
            ]
        );
    }

    #[tokio::test]
    async fn client_select_proxy_test_delay_and_404_idempotent_close_over_tcp() {
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind mock mihomo tcp");
        let addr = listener.local_addr().expect("local addr").to_string();

        let server_task = tokio::spawn(async move {
            let mut request_lines: Vec<String> = Vec::new();
            let mut auth_headers: Vec<String> = Vec::new();
            let mut bodies: Vec<String> = Vec::new();

            for idx in 0..3 {
                let (mut socket, _) = listener.accept().await.expect("accept client");
                let mut buf = [0u8; 4096];
                let n = socket.read(&mut buf).await.expect("read req");
                let raw = String::from_utf8_lossy(&buf[..n]).into_owned();
                let mut parts = raw.splitn(2, "\r\n\r\n");
                let head = parts.next().unwrap_or("");
                let body = parts.next().unwrap_or("").to_string();
                let mut lines = head.split("\r\n");
                request_lines.push(lines.next().unwrap_or("").to_string());
                let auth = lines
                    .find(|l| l.to_ascii_lowercase().starts_with("authorization:"))
                    .unwrap_or("")
                    .to_string();
                auth_headers.push(auth);
                bodies.push(body);

                let resp = match idx {
                    0 => "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n",
                    1 => "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: application/json\r\n\r\nd\r\n{\"delay\":148}\r\n0\r\n\r\n",
                    _ => "HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\nContent-Length: 23\r\nConnection: close\r\n\r\n{\"message\":\"not found\"}",
                };
                socket.write_all(resp.as_bytes()).await.expect("write resp");
            }
            (request_lines, auth_headers, bodies)
        });

        let client = MihomoClient::with_fixed_endpoint(MihomoEndpoint::Tcp {
            addr,
            secret: Some("demo-token".to_string()),
        });

        client
            .select_proxy_async("Proxy", "🇯🇵 Tokyo-01")
            .await
            .expect("select proxy 204");
        let delay = client
            .test_proxy_delay_async(
                "🇯🇵 Tokyo-01",
                "https://www.gstatic.com/generate_204",
                3000,
            )
            .await
            .expect("delay test chunked");
        assert_eq!(delay, 148);

        // 404 on DELETE /connections/{id} is treated as idempotent success
        client
            .close_connection_async("already-gone-conn")
            .await
            .expect("404 close connection is idempotent");

        let (lines, auths, bodies) = server_task.await.expect("server task");
        assert!(lines[0].starts_with("PUT /proxies/Proxy HTTP/1.1"));
        assert!(bodies[0].contains("Tokyo-01"));
        assert_eq!(auths[0], "Authorization: Bearer demo-token");
        assert!(lines[1].starts_with("GET /proxies/%F0%9F%87%AF%F0%9F%87%B5%20"));
        assert!(lines[1].contains("/delay?url="));
        assert!(lines[2].starts_with("DELETE /connections/already-gone-conn HTTP/1.1"));
    }

    #[tokio::test]
    async fn exchange_over_stream_completes_without_eof_on_keepalive_pipe() {
        let (mut client_side, mut server_side) = tokio::io::duplex(4096);

        let server = tokio::spawn(async move {
            let mut req_buf = [0u8; 512];
            let _ = server_side.read(&mut req_buf).await;
            let resp = b"HTTP/1.1 200 OK\r\nContent-Length: 13\r\n\r\n{\"delay\":210}";
            server_side.write_all(resp).await.expect("write resp");
            // Intentionally keep `server_side` alive without EOF for a moment to prove
            // `exchange_over_stream` stops as soon as Content-Length is satisfied.
            tokio::time::sleep(Duration::from_secs(2)).await;
        });

        let req = build_http_request("GET", "/proxies/Test/delay", None, None);
        let resp = tokio::time::timeout(
            Duration::from_millis(500),
            exchange_over_stream(&mut client_side, &req),
        )
        .await
        .expect("must not wait for EOF")
        .expect("valid http response");

        assert_eq!(resp.status_code, 200);
        assert_eq!(std::str::from_utf8(&resp.body).unwrap(), "{\"delay\":210}");
        server.abort();
    }
}
