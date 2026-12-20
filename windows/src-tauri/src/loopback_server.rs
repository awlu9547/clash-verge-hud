use crate::contracts::RouteLane;
use std::collections::HashMap;
use std::net::{Ipv4Addr, SocketAddr};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::watch;

pub const DEFAULT_LOOPBACK_PORT: u16 = 17899;

const EMPTY_YAML_PAYLOAD: &[u8] = b"payload: []\n";
const RETRY_DELAYS_SECS: [u64; 3] = [2, 5, 15];

type StateCallback = Arc<dyn Fn(bool, Option<String>) + Send + Sync>;

struct LoopbackState {
    configured_port: u16,
    bound_port: u16,
    generation: u64,
    payloads: HashMap<RouteLane, Vec<u8>>,
    legacy_proxy_alias_path: Option<String>,
    is_listening: bool,
    last_error: Option<String>,
    shutdown_tx: Option<watch::Sender<bool>>,
    on_state_changed: Option<StateCallback>,
}

impl LoopbackState {
    fn new(port: u16) -> Self {
        let mut payloads = HashMap::new();
        for lane in RouteLane::ALL {
            payloads.insert(lane, EMPTY_YAML_PAYLOAD.to_vec());
        }
        Self {
            configured_port: port,
            bound_port: port,
            generation: 0,
            payloads,
            legacy_proxy_alias_path: None,
            is_listening: false,
            last_error: None,
            shutdown_tx: None,
            on_state_changed: None,
        }
    }
}

/// Strictly local loopback (`127.0.0.1:17899`) read-only HTTP server serving Mihomo
/// classical rule-provider YAML files without triggering Windows Firewall prompts.
#[derive(Clone)]
pub struct LoopbackRuleServer {
    state: Arc<Mutex<LoopbackState>>,
}

impl Default for LoopbackRuleServer {
    fn default() -> Self {
        Self::new(DEFAULT_LOOPBACK_PORT)
    }
}

impl LoopbackRuleServer {
    pub fn new(port: u16) -> Self {
        Self {
            state: Arc::new(Mutex::new(LoopbackState::new(port))),
        }
    }

    pub fn port(&self) -> u16 {
        self.state
            .lock()
            .map(|s| if s.bound_port != 0 { s.bound_port } else { s.configured_port })
            .unwrap_or(DEFAULT_LOOPBACK_PORT)
    }

    pub fn configured_port(&self) -> u16 {
        self.state
            .lock()
            .map(|s| s.configured_port)
            .unwrap_or(DEFAULT_LOOPBACK_PORT)
    }

    pub fn is_listening(&self) -> bool {
        self.state.lock().map(|s| s.is_listening).unwrap_or(false)
    }

    pub fn last_error(&self) -> Option<String> {
        self.state.lock().ok().and_then(|s| s.last_error.clone())
    }

    pub fn set_on_state_changed<F>(&self, callback: F)
    where
        F: Fn(bool, Option<String>) + Send + Sync + 'static,
    {
        if let Ok(mut guard) = self.state.lock() {
            guard.on_state_changed = Some(Arc::new(callback));
        }
    }

    pub fn set_legacy_proxy_alias_path(&self, path: Option<String>) {
        if let Ok(mut guard) = self.state.lock() {
            guard.legacy_proxy_alias_path = path;
        }
    }

    pub fn update_payloads(&self, yaml_by_lane: HashMap<RouteLane, String>) {
        if let Ok(mut guard) = self.state.lock() {
            for (lane, yaml) in yaml_by_lane {
                guard.payloads.insert(lane, yaml.into_bytes());
            }
        }
    }

    pub fn payload_data(&self, lane: RouteLane) -> Vec<u8> {
        self.state
            .lock()
            .ok()
            .and_then(|s| s.payloads.get(&lane).cloned())
            .unwrap_or_else(|| EMPTY_YAML_PAYLOAD.to_vec())
    }

    pub fn ensure_listening(&self) {
        if !self.is_listening() {
            self.start();
        }
    }

    /// Starts the loopback listener on the current Tokio runtime if available, or on a
    /// dedicated lightweight background Tokio runtime otherwise.
    pub fn start(&self) {
        let handle = tokio::runtime::Handle::try_current()
            .unwrap_or_else(|_| loopback_runtime().handle().clone());
        self.start_on_handle(&handle);
    }

    /// Starts the loopback listener on a specific Tokio runtime handle with `[2s, 5s, 15s]`
    /// retry backoff if binding fails.
    pub fn start_on_handle(&self, handle: &tokio::runtime::Handle) {
        self.stop_internal();

        let (tx, mut rx) = watch::channel(false);
        let (configured_port, my_gen) = {
            let Ok(mut guard) = self.state.lock() else {
                return;
            };
            guard.generation = guard.generation.wrapping_add(1);
            guard.shutdown_tx = Some(tx);
            (guard.configured_port, guard.generation)
        };

        let server = self.clone();
        handle.spawn(async move {
            let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, configured_port));
            let mut attempt: usize = 0;

            loop {
                if *rx.borrow() {
                    break;
                }
                match TcpListener::bind(addr).await {
                    Ok(listener) => {
                        let actual_port = listener
                            .local_addr()
                            .map(|a| a.port())
                            .unwrap_or(configured_port);
                        if let Ok(mut guard) = server.state.lock() {
                            if guard.generation == my_gen {
                                guard.bound_port = actual_port;
                            }
                        }
                        server.update_state_if_current(my_gen, true, None);
                        attempt = 0;

                        loop {
                            tokio::select! {
                                changed = rx.changed() => {
                                    match changed {
                                        Ok(()) if *rx.borrow() => break,
                                        Err(_) => break,
                                        Ok(()) => continue,
                                    }
                                }
                                accepted = listener.accept() => {
                                    match accepted {
                                        Ok((stream, _peer)) => {
                                            let srv = server.clone();
                                            tokio::spawn(async move {
                                                handle_connection(srv, stream).await;
                                            });
                                        }
                                        Err(err) => {
                                            server.update_state_if_current(
                                                my_gen,
                                                false,
                                                Some(format!(
                                                    "Loopback 127.0.0.1:{actual_port} accept error: {err}"
                                                )),
                                            );
                                            break;
                                        }
                                    }
                                }
                            }
                        }

                        if *rx.borrow() {
                            break;
                        }
                    }
                    Err(err) => {
                        server.update_state_if_current(
                            my_gen,
                            false,
                            Some(format!(
                                "Unable to bind 127.0.0.1:{configured_port}: {err}"
                            )),
                        );
                    }
                }

                if attempt >= RETRY_DELAYS_SECS.len() {
                    break;
                }
                let delay = Duration::from_secs(RETRY_DELAYS_SECS[attempt]);
                attempt += 1;

                tokio::select! {
                    _ = tokio::time::sleep(delay) => {}
                    changed = rx.changed() => {
                        match changed {
                            Ok(()) if *rx.borrow() => break,
                            Err(_) => break,
                            Ok(()) => {}
                        }
                    }
                }
            }

            server.update_state_if_current(my_gen, false, None);
        });
    }

    /// Starts the loopback listener and awaits until it is bound and ready to accept traffic.
    pub async fn start_and_wait_ready(&self) -> Result<u16, String> {
        self.stop_internal();

        let configured_port = self.configured_port();
        let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, configured_port));
        let listener = TcpListener::bind(addr).await.map_err(|err| {
            let msg = format!("Unable to bind 127.0.0.1:{configured_port}: {err}");
            self.update_state(false, Some(msg.clone()));
            msg
        })?;

        let actual_port = listener
            .local_addr()
            .map(|a| a.port())
            .unwrap_or(configured_port);
        let (tx, mut rx) = watch::channel(false);
        let my_gen = {
            let mut guard = self.state.lock().map_err(|_| "lock poisoned".to_string())?;
            guard.generation = guard.generation.wrapping_add(1);
            guard.bound_port = actual_port;
            guard.shutdown_tx = Some(tx);
            guard.generation
        };
        self.update_state_if_current(my_gen, true, None);

        let server = self.clone();
        tokio::spawn(async move {
            loop {
                tokio::select! {
                    changed = rx.changed() => {
                        match changed {
                            Ok(()) if *rx.borrow() => break,
                            Err(_) => break,
                            Ok(()) => continue,
                        }
                    }
                    accepted = listener.accept() => {
                        match accepted {
                            Ok((stream, _peer)) => {
                                let srv = server.clone();
                                tokio::spawn(async move {
                                    handle_connection(srv, stream).await;
                                });
                            }
                            Err(_) => break,
                        }
                    }
                }
            }
            server.update_state_if_current(my_gen, false, None);
        });

        Ok(actual_port)
    }

    pub fn stop(&self) {
        self.stop_internal();
        self.update_state(false, None);
    }

    fn stop_internal(&self) {
        if let Ok(mut guard) = self.state.lock() {
            guard.generation = guard.generation.wrapping_add(1);
            if let Some(tx) = guard.shutdown_tx.take() {
                let _ = tx.send(true);
            }
            guard.is_listening = false;
        }
    }

    fn update_state(&self, listening: bool, error: Option<String>) {
        let cb = {
            let Ok(mut guard) = self.state.lock() else {
                return;
            };
            guard.is_listening = listening;
            guard.last_error = error.clone();
            guard.on_state_changed.clone()
        };
        if let Some(callback) = cb {
            callback(listening, error);
        }
    }

    fn update_state_if_current(&self, expected_gen: u64, listening: bool, error: Option<String>) {
        let cb = {
            let Ok(mut guard) = self.state.lock() else {
                return;
            };
            if guard.generation != expected_gen {
                return;
            }
            guard.is_listening = listening;
            guard.last_error = error.clone();
            guard.on_state_changed.clone()
        };
        if let Some(callback) = cb {
            callback(listening, error);
        }
    }

    pub fn build_http_response(&self, request_data: &[u8]) -> Vec<u8> {
        let Ok(text) = std::str::from_utf8(request_data) else {
            return make_http_response(
                "400 Bad Request",
                "text/plain; charset=utf-8",
                b"Bad Request\n",
                false,
            );
        };
        let Some(first_line) = text.lines().next() else {
            return make_http_response(
                "400 Bad Request",
                "text/plain; charset=utf-8",
                b"Bad Request\n",
                false,
            );
        };

        let mut parts = first_line.split_whitespace();
        let (Some(method_raw), Some(raw_path)) = (parts.next(), parts.next()) else {
            return make_http_response(
                "400 Bad Request",
                "text/plain; charset=utf-8",
                b"Bad Request\n",
                false,
            );
        };

        let method = method_raw.to_ascii_uppercase();
        if method != "GET" && method != "HEAD" {
            return make_http_response(
                "405 Method Not Allowed",
                "text/plain; charset=utf-8",
                b"Method Not Allowed\n",
                false,
            );
        }

        let head_only = method == "HEAD";
        let path = raw_path.split('?').next().unwrap_or(raw_path);
        let legacy_proxy_path = self
            .state
            .lock()
            .ok()
            .and_then(|s| s.legacy_proxy_alias_path.clone());

        match path {
            "/rules/dedicated.yaml" | "/rules/static.yaml" => {
                let body = self.payload_data(RouteLane::Dedicated);
                make_http_response("200 OK", "text/yaml; charset=utf-8", &body, head_only)
            }
            "/rules/direct.yaml" => {
                let body = self.payload_data(RouteLane::Direct);
                make_http_response("200 OK", "text/yaml; charset=utf-8", &body, head_only)
            }
            "/rules/proxy.yaml" => {
                let body = self.payload_data(RouteLane::Proxy);
                make_http_response("200 OK", "text/yaml; charset=utf-8", &body, head_only)
            }
            p if legacy_proxy_path.as_deref() == Some(p) => {
                let body = self.payload_data(RouteLane::Proxy);
                make_http_response("200 OK", "text/yaml; charset=utf-8", &body, head_only)
            }
            "/health" => {
                make_http_response("200 OK", "text/plain; charset=utf-8", b"ok\n", head_only)
            }
            _ => make_http_response(
                "404 Not Found",
                "text/plain; charset=utf-8",
                b"Not Found\n",
                head_only,
            ),
        }
    }
}

async fn handle_connection(server: LoopbackRuleServer, mut stream: TcpStream) {
    let mut buf = [0u8; 8192];
    let read_result = tokio::time::timeout(Duration::from_secs(5), stream.read(&mut buf)).await;
    let Ok(Ok(n)) = read_result else {
        return;
    };
    if n == 0 {
        return;
    }
    let response = server.build_http_response(&buf[..n]);
    let _ = tokio::time::timeout(Duration::from_secs(5), stream.write_all(&response)).await;
    let _ = stream.shutdown().await;
}

fn make_http_response(status: &str, content_type: &str, body: &[u8], head_only: bool) -> Vec<u8> {
    let header = format!(
        "HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let mut out = header.into_bytes();
    if !head_only {
        out.extend_from_slice(body);
    }
    out
}

fn loopback_runtime() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(1)
            .thread_name("cvh-loopback")
            .enable_all()
            .build()
            .expect("build loopback runtime")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loopback_http_routing_legacy_aliases_and_method_restrictions() {
        let server = LoopbackRuleServer::new(DEFAULT_LOOPBACK_PORT);
        let mut map = HashMap::new();
        map.insert(RouteLane::Direct, "payload:\n  - 'DOMAIN,example.com'\n".to_string());
        map.insert(
            RouteLane::Dedicated,
            "payload:\n  - 'DOMAIN,api.openai.com'\n".to_string(),
        );
        map.insert(
            RouteLane::Proxy,
            "payload:\n  - 'DOMAIN,example.org'\n".to_string(),
        );
        server.update_payloads(map);

        let direct = String::from_utf8(
            server.build_http_response(b"GET /rules/direct.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
        )
        .unwrap();
        assert!(direct.starts_with("HTTP/1.1 200 OK"));
        assert!(direct.contains("DOMAIN,example.com"));

        // Legacy /rules/static.yaml alias resolves to dedicated payload
        let static_alias = String::from_utf8(
            server.build_http_response(b"GET /rules/static.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
        )
        .unwrap();
        assert!(static_alias.starts_with("HTTP/1.1 200 OK"));
        assert!(static_alias.contains("DOMAIN,api.openai.com"));

        // Dynamic pre-v1.0 legacy proxy alias
        server.set_legacy_proxy_alias_path(Some("/rules/legacyproxy.yaml".to_string()));
        let legacy_proxy = String::from_utf8(
            server.build_http_response(
                b"GET /rules/legacyproxy.yaml?t=1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n",
            ),
        )
        .unwrap();
        assert!(legacy_proxy.starts_with("HTTP/1.1 200 OK"));
        assert!(legacy_proxy.contains("DOMAIN,example.org"));

        // HEAD returns headers with real Content-Length and empty body
        let head_resp = String::from_utf8(
            server.build_http_response(b"HEAD /rules/proxy.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
        )
        .unwrap();
        assert!(head_resp.starts_with("HTTP/1.1 200 OK"));
        assert!(head_resp.ends_with("\r\n\r\n"));

        // Health endpoint
        let health = String::from_utf8(
            server.build_http_response(b"GET /health HTTP/1.1\r\n\r\n"),
        )
        .unwrap();
        assert!(health.starts_with("HTTP/1.1 200 OK"));
        assert!(health.ends_with("\r\n\r\nok\n"));

        // Method restriction & 404
        let post_denied = String::from_utf8(
            server.build_http_response(b"POST /rules/direct.yaml HTTP/1.1\r\n\r\n"),
        )
        .unwrap();
        assert!(post_denied.starts_with("HTTP/1.1 405 Method Not Allowed"));

        let not_found = String::from_utf8(
            server.build_http_response(b"GET /secret HTTP/1.1\r\n\r\n"),
        )
        .unwrap();
        assert!(not_found.starts_with("HTTP/1.1 404 Not Found"));
    }

    #[tokio::test]
    async fn loopback_binds_strictly_localhost_and_serves_yaml_over_tcp() {
        let server = LoopbackRuleServer::new(0);
        let mut map = HashMap::new();
        map.insert(RouteLane::Direct, "payload:\n  - 'DOMAIN,example.com'\n".to_string());
        server.update_payloads(map);

        let port = server.start_and_wait_ready().await.expect("bind 127.0.0.1:0");
        assert!(port > 0);
        assert!(server.is_listening());

        let mut stream = TcpStream::connect((Ipv4Addr::LOCALHOST, port))
            .await
            .expect("connect localhost");
        stream
            .write_all(b"GET /rules/direct.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
            .await
            .expect("send GET");

        let mut buf = Vec::new();
        stream.read_to_end(&mut buf).await.expect("read resp");
        let text = String::from_utf8(buf).expect("utf8 resp");
        assert!(text.starts_with("HTTP/1.1 200 OK"));
        assert!(text.contains("DOMAIN,example.com"));

        server.stop();
    }
}
