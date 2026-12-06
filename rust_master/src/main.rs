use std::collections::HashMap;
use std::env;
use std::io::{Read, Write};
use std::net::{IpAddr, TcpListener, TcpStream, UdpSocket};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const DEFAULT_HTTP_PORT: u16 = 8787;
const DEFAULT_PING_PORT: u16 = 8788;
const DEFAULT_MAX_ROOMS: usize = 4;
const HEARTBEAT_TTL_SECS: u64 = 18;
const MAX_CONCURRENT_HTTP: usize = 32;
const MAX_HTTP_HEADER_BYTES: usize = 8 * 1024;
const MAX_HTTP_BODY_BYTES: usize = 16 * 1024;
const MAX_UDP_PING_BYTES: usize = 64;
const MASTER_SECRET_ENV: &str = "PLAY_SECTOR_X_MASTER_SECRET";

#[derive(Clone, Debug)]
struct ServerEntry {
    id: String,
    name: String,
    map_id: String,
    map_name: String,
    map_path: String,
    mode: String,
    players: u32,
    max_players: u32,
    address: String,
    port: u16,
    ping_port: u16,
    last_seen: Instant,
}

impl ServerEntry {
    fn to_json(&self) -> String {
        format!(
            "{{\"id\":\"{}\",\"name\":\"{}\",\"map_id\":\"{}\",\"map_name\":\"{}\",\"map_path\":\"{}\",\"mode\":\"{}\",\"players\":{},\"max_players\":{},\"address\":\"{}\",\"port\":{},\"ping_port\":{},\"is_local_solo\":false,\"protected\":false}}",
            escape_json(&self.id),
            escape_json(&self.name),
            escape_json(&self.map_id),
            escape_json(&self.map_name),
            escape_json(&self.map_path),
            escape_json(&self.mode),
            self.players,
            self.max_players,
            escape_json(&self.address),
            self.port,
            self.ping_port
        )
    }
}

struct ManagedChild {
    child: Child,
    port: u16,
}

struct MasterState {
    servers: HashMap<String, ServerEntry>,
    children: Vec<ManagedChild>,
    next_port: u16,
}

impl Drop for MasterState {
    fn drop(&mut self) {
        self.terminate_all_children();
    }
}

impl MasterState {
    fn new(base_game_port: u16) -> Self {
        Self {
            servers: HashMap::new(),
            children: Vec::new(),
            next_port: base_game_port.max(1024),
        }
    }

    fn prune_stale(&mut self) {
        let now = Instant::now();
        self.servers
            .retain(|_, v| now.duration_since(v.last_seen).as_secs() < HEARTBEAT_TTL_SECS);
    }

    fn reap_children(&mut self) {
        self.children.retain_mut(|mc| match mc.child.try_wait() {
            Ok(Some(status)) => {
                println!(
                    "[rust_master] Instancia en puerto {} finalizó (status={status}).",
                    mc.port
                );
                false
            }
            Ok(None) => true,
            Err(_) => false,
        });
    }

    fn terminate_all_children(&mut self) {
        for mc in &mut self.children {
            let _ = mc.child.kill();
            let _ = mc.child.wait();
        }
        self.children.clear();
    }

    fn allocate_port(&mut self, requested: Option<u16>) -> Result<u16, String> {
        if let Some(p) = requested {
            if p < 1024 {
                return Err("Puerto debe ser >= 1024".to_string());
            }
            if self.children.iter().any(|c| c.port == p) {
                return Err(format!("El puerto {p} ya está en uso por otra sala"));
            }
            if p >= self.next_port {
                self.next_port = p.saturating_add(1);
            }
            return Ok(p);
        }

        let mut candidate = self.next_port.max(1024);
        for _ in 0..256 {
            if !self.children.iter().any(|c| c.port == candidate) {
                self.next_port = candidate.saturating_add(1);
                return Ok(candidate);
            }
            candidate = candidate.saturating_add(1);
            if candidate == u16::MAX {
                break;
            }
        }
        Err("No hay puertos disponibles para nuevas salas".to_string())
    }

    fn upsert_heartbeat(&mut self, mut entry: ServerEntry) {
        entry.last_seen = Instant::now();
        self.servers.insert(entry.id.clone(), entry);
    }

    fn to_servers_json(&mut self) -> String {
        self.prune_stale();
        let mut items: Vec<&ServerEntry> = self.servers.values().collect();
        items.sort_by(|a, b| a.port.cmp(&b.port).then_with(|| a.name.cmp(&b.name)));
        let list: Vec<String> = items.iter().map(|s| s.to_json()).collect();
        format!("{{\"servers\":[{}]}}", list.join(","))
    }
}

struct Config {
    http_port: u16,
    ping_port: u16,
    godot_bin: String,
    project_path: String,
    spawn_default_room: bool,
    default_room_name: String,
    default_game_port: u16,
    default_map_id: String,
    public_ip: String,
    master_secret: String,
    max_rooms: usize,
}

fn parse_config() -> Config {
    let mut cfg = Config {
        http_port: DEFAULT_HTTP_PORT,
        ping_port: DEFAULT_PING_PORT,
        godot_bin: String::new(),
        project_path: ".".to_string(),
        spawn_default_room: false,
        default_room_name: "Servidor Oficial #1".to_string(),
        default_game_port: 8910,
        default_map_id: "caspian_frontier_1km".to_string(),
        public_ip: env::var("PUBLIC_IP").unwrap_or_default().trim().to_string(),
        master_secret: env::var(MASTER_SECRET_ENV)
            .or_else(|_| env::var("MASTER_SECRET"))
            .unwrap_or_default()
            .trim()
            .to_string(),
        max_rooms: DEFAULT_MAX_ROOMS,
    };
    for arg in env::args().skip(1) {
        if let Some(v) = arg.strip_prefix("--http-port=") {
            if let Ok(p) = v.parse() {
                cfg.http_port = p;
            }
        } else if let Some(v) = arg.strip_prefix("--ping-port=") {
            if let Ok(p) = v.parse() {
                cfg.ping_port = p;
            }
        } else if let Some(v) = arg.strip_prefix("--godot=") {
            cfg.godot_bin = v.to_string();
        } else if let Some(v) = arg.strip_prefix("--project=") {
            cfg.project_path = v.to_string();
        } else if arg == "--spawn-default" {
            cfg.spawn_default_room = true;
        } else if let Some(v) = arg.strip_prefix("--name=") {
            cfg.default_room_name = sanitize_label(v, 48, "Servidor Oficial #1");
        } else if let Some(v) = arg.strip_prefix("--game-port=") {
            if let Ok(p) = v.parse() {
                cfg.default_game_port = p;
            }
        } else if let Some(v) = arg.strip_prefix("--map=") {
            if let Some(clean) = sanitize_map_id(v) {
                cfg.default_map_id = clean;
            }
        } else if let Some(v) = arg.strip_prefix("--public-ip=") {
            cfg.public_ip = sanitize_host(v).unwrap_or_default();
        } else if let Some(v) = arg.strip_prefix("--secret=") {
            cfg.master_secret = v.trim().to_string();
        } else if let Some(v) = arg.strip_prefix("--max-rooms=") {
            if let Ok(n) = v.parse::<usize>() {
                cfg.max_rooms = n.clamp(1, 32);
            }
        }
    }
    cfg
}

fn spawn_dedicated_instance(
    state: &Arc<Mutex<MasterState>>,
    cfg: &Config,
    room_name: &str,
    map_id: &str,
    requested_port: Option<u16>,
) -> Result<u16, String> {
    if cfg.godot_bin.is_empty() {
        return Err("Falta ruta --godot=<ejecutable> para lanzar instancias".to_string());
    }
    let clean_map = sanitize_map_id(map_id)
        .ok_or_else(|| "map_id inválido (solo alfanumérico, '_' y '-')".to_string())?;
    let clean_name = sanitize_label(room_name, 48, "Sala Pública");

    let mut guard = state.lock().map_err(|_| "lock poisoned".to_string())?;
    guard.reap_children();
    if guard.children.len() >= cfg.max_rooms {
        return Err(format!(
            "Límite máximo de salas alcanzado ({}/{})",
            guard.children.len(),
            cfg.max_rooms
        ));
    }

    let port = guard.allocate_port(requested_port)?;
    let master_url = format!("http://127.0.0.1:{}", cfg.http_port);

    let mut cmd = Command::new(&cfg.godot_bin);
    cmd.args([
        "--headless",
        "--path",
        &cfg.project_path,
        "res://scenes/sector_match.tscn",
        "--",
        "--server",
        &format!("--port={port}"),
        &format!("--name={clean_name}"),
        &format!("--map={clean_map}"),
        &format!("--master-url={master_url}"),
    ]);
    if !cfg.public_ip.is_empty() {
        cmd.arg(format!("--public-ip={}", cfg.public_ip));
    }
    if !cfg.master_secret.is_empty() {
        // Se pasa por variable de entorno para no exponer el secreto en `ps aux`
        cmd.env(MASTER_SECRET_ENV, &cfg.master_secret);
    }

    let child = cmd
        .stdin(Stdio::null())
        .stdout(Stdio::inherit())
        .stderr(Stdio::inherit())
        .spawn()
        .map_err(|e| format!("Error al lanzar Godot server: {e}"))?;

    guard.children.push(ManagedChild { child, port });
    Ok(port)
}

fn is_valid_udp_ping(payload: &[u8]) -> bool {
    if payload.len() < 7 || payload.len() > MAX_UDP_PING_BYTES {
        return false;
    }
    if !payload.starts_with(b"PING:") {
        return false;
    }
    payload.iter().all(|&b| (0x20..=0x7e).contains(&b))
}

fn run_udp_ping_responder(ping_port: u16) {
    let Ok(sock) = UdpSocket::bind(("0.0.0.0", ping_port)) else {
        eprintln!("[rust_master] No se pudo abrir UDP :{ping_port} para ping");
        return;
    };
    println!("[rust_master] Ping UDP activo en 0.0.0.0:{ping_port} (solo prefijo PING:)");
    let mut buf = [0u8; 128];
    loop {
        if let Ok((len, src)) = sock.recv_from(&mut buf) {
            let slice = &buf[..len];
            if is_valid_udp_ping(slice) {
                let _ = sock.send_to(slice, src);
            }
        }
    }
}

struct HttpRequest {
    method: String,
    path: String,
    headers: HashMap<String, String>,
    body: String,
}

fn read_http_request(stream: &mut TcpStream) -> Result<HttpRequest, (&'static str, &'static str)> {
    let mut buf: Vec<u8> = Vec::with_capacity(1024);
    let mut tmp = [0u8; 2048];
    let header_end: usize;

    loop {
        if let Some(pos) = find_subsequence(&buf, b"\r\n\r\n") {
            header_end = pos;
            break;
        }
        if buf.len() >= MAX_HTTP_HEADER_BYTES {
            return Err(("431 Request Header Fields Too Large", "headers_too_large"));
        }
        match stream.read(&mut tmp) {
            Ok(0) => return Err(("400 Bad Request", "empty_request")),
            Ok(n) => buf.extend_from_slice(&tmp[..n]),
            Err(_) => return Err(("408 Request Timeout", "read_timeout")),
        }
    }

    let header_text = String::from_utf8_lossy(&buf[..header_end]);
    let mut lines = header_text.split("\r\n");
    let first_line = lines.next().unwrap_or("");
    let mut parts = first_line.split_whitespace();
    let method = parts.next().unwrap_or("").to_uppercase();
    let raw_path = parts.next().unwrap_or("/");
    let path = raw_path.split('?').next().unwrap_or("/").to_string();

    let mut headers = HashMap::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_string());
        }
    }

    let content_len = headers
        .get("content-length")
        .and_then(|v| v.parse::<usize>().ok())
        .unwrap_or(0);
    if content_len > MAX_HTTP_BODY_BYTES {
        return Err(("413 Payload Too Large", "body_too_large"));
    }

    let body_start = header_end + 4;
    let total_needed = body_start + content_len;
    while buf.len() < total_needed {
        let to_read = (total_needed - buf.len()).min(tmp.len());
        match stream.read(&mut tmp[..to_read]) {
            Ok(0) => break,
            Ok(n) => buf.extend_from_slice(&tmp[..n]),
            Err(_) => return Err(("408 Request Timeout", "body_timeout")),
        }
    }

    let body_end = total_needed.min(buf.len());
    let body = String::from_utf8_lossy(&buf[body_start..body_end]).to_string();

    Ok(HttpRequest {
        method,
        path,
        headers,
        body,
    })
}

fn is_authorized_admin(req: &HttpRequest, peer_ip: IpAddr, secret: &str) -> Result<(), &'static str> {
    if secret.is_empty() {
        // Sin secreto configurado: solo se aceptan llamadas locales (bloquea abuso remoto en AWS)
        if peer_ip.is_loopback() {
            return Ok(());
        }
        return Err("403 Forbidden");
    }

    let provided = req
        .headers
        .get("x-master-secret")
        .map(String::as_str)
        .or_else(|| {
            req.headers
                .get("authorization")
                .and_then(|h| h.strip_prefix("Bearer ").or_else(|| h.strip_prefix("bearer ")))
        })
        .unwrap_or("");

    if constant_time_eq(provided.as_bytes(), secret.as_bytes()) {
        Ok(())
    } else {
        Err("401 Unauthorized")
    }
}

fn resolve_advertised_address(
    claimed_addr: Option<&str>,
    peer_ip: IpAddr,
    public_ip: &str,
) -> String {
    if let Some(clean) = claimed_addr.and_then(sanitize_host) {
        if clean != "127.0.0.1" && clean != "localhost" && clean != "::1" {
            return clean;
        }
    }
    if !public_ip.is_empty() && peer_ip.is_loopback() {
        return public_ip.to_string();
    }
    peer_ip.to_string()
}

fn write_json_response(stream: &mut TcpStream, status: &str, body: &str) {
    let http_resp = format!(
        "HTTP/1.1 {status}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(http_resp.as_bytes());
}

fn handle_http_client(
    mut stream: TcpStream,
    peer_ip: IpAddr,
    state: Arc<Mutex<MasterState>>,
    cfg: Arc<Config>,
) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));

    let req = match read_http_request(&mut stream) {
        Ok(r) => r,
        Err((status, code)) => {
            write_json_response(&mut stream, status, &format!("{{\"error\":\"{code}\"}}"));
            return;
        }
    };

    let (status, resp_body) = match (req.method.as_str(), req.path.as_str()) {
        ("GET", "/health") => {
            let active = state
                .lock()
                .map(|mut s| {
                    s.reap_children();
                    s.prune_stale();
                    s.servers.len()
                })
                .unwrap_or(0);
            (
                "200 OK",
                format!(
                    "{{\"status\":\"ok\",\"service\":\"play_sector_x_master\",\"version\":\"0.2.0\",\"rooms\":{active}}}"
                ),
            )
        }
        ("GET", "/api/servers") => {
            if let Ok(mut st) = state.lock() {
                ("200 OK", st.to_servers_json())
            } else {
                (
                    "500 Internal Server Error",
                    "{\"error\":\"lock\"}".to_string(),
                )
            }
        }
        ("POST", "/api/servers/heartbeat") => {
            if let Err(code) = is_authorized_admin(&req, peer_ip, &cfg.master_secret) {
                (code, "{\"ok\":false,\"error\":\"unauthorized\"}".to_string())
            } else {
                let fields = parse_json_object(&req.body);
                let port_raw = fields
                    .get("port")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(8910);
                let port = port_raw.clamp(1024, 65535) as u16;
                let map_id = fields
                    .get("map_id")
                    .and_then(|v| v.as_str())
                    .and_then(sanitize_map_id)
                    .unwrap_or_else(|| "caspian_frontier_1km".to_string());
                let max_players = fields
                    .get("max_players")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(32)
                    .clamp(1, 64) as u32;
                let players = (fields
                    .get("players")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(0) as u32)
                    .min(max_players);
                let id_default = format!("srv_{port}");
                let id = fields
                    .get("id")
                    .and_then(|v| v.as_str())
                    .and_then(sanitize_map_id)
                    .unwrap_or(id_default);
                let address = resolve_advertised_address(
                    fields.get("address").and_then(|v| v.as_str()),
                    peer_ip,
                    &cfg.public_ip,
                );
                let entry = ServerEntry {
                    id,
                    name: sanitize_label(
                        fields
                            .get("name")
                            .and_then(|v| v.as_str())
                            .unwrap_or("Play Sector X"),
                        48,
                        "Play Sector X",
                    ),
                    map_name: sanitize_label(
                        fields
                            .get("map_name")
                            .and_then(|v| v.as_str())
                            .unwrap_or(&map_id),
                        48,
                        &map_id,
                    ),
                    map_path: format!("res://world/sector_forge/maps/{map_id}.json"),
                    map_id,
                    mode: sanitize_label(
                        fields
                            .get("mode")
                            .and_then(|v| v.as_str())
                            .unwrap_or("Conquista"),
                        24,
                        "Conquista",
                    ),
                    players,
                    max_players,
                    address,
                    port,
                    ping_port: cfg.ping_port,
                    last_seen: Instant::now(),
                };
                if let Ok(mut st) = state.lock() {
                    st.upsert_heartbeat(entry);
                }
                ("200 OK", "{\"ok\":true}".to_string())
            }
        }
        ("POST", "/api/servers/launch") => {
            if let Err(code) = is_authorized_admin(&req, peer_ip, &cfg.master_secret) {
                (code, "{\"ok\":false,\"error\":\"unauthorized\"}".to_string())
            } else {
                let fields = parse_json_object(&req.body);
                let rname = fields
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or("Sala Pública");
                let map_id = fields
                    .get("map_id")
                    .and_then(|v| v.as_str())
                    .unwrap_or("caspian_frontier_1km");
                let req_port = fields
                    .get("port")
                    .and_then(|v| v.as_u64())
                    .and_then(|p| u16::try_from(p).ok());
                match spawn_dedicated_instance(&state, &cfg, rname, map_id, req_port) {
                    Ok(p) => ("200 OK", format!("{{\"ok\":true,\"port\":{p}}}")),
                    Err(e) => (
                        "400 Bad Request",
                        format!("{{\"ok\":false,\"error\":\"{}\"}}", escape_json(&e)),
                    ),
                }
            }
        }
        _ => ("404 Not Found", "{\"error\":\"not_found\"}".to_string()),
    };

    write_json_response(&mut stream, status, &resp_body);
}

struct ActiveGuard(Arc<AtomicUsize>);
impl Drop for ActiveGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::AcqRel);
    }
}

fn main() {
    let cfg = Arc::new(parse_config());
    let state = Arc::new(Mutex::new(MasterState::new(cfg.default_game_port)));

    let ping_port = cfg.ping_port;
    thread::spawn(move || run_udp_ping_responder(ping_port));

    // Watchdog ligero: recoge hijos Godot terminados y purga heartbeats vencidos
    let wd_state = Arc::clone(&state);
    thread::spawn(move || loop {
        thread::sleep(Duration::from_secs(5));
        if let Ok(mut st) = wd_state.lock() {
            st.reap_children();
            st.prune_stale();
        }
    });

    if cfg.spawn_default_room {
        match spawn_dedicated_instance(
            &state,
            &cfg,
            &cfg.default_room_name,
            &cfg.default_map_id,
            Some(cfg.default_game_port),
        ) {
            Ok(p) => println!("[rust_master] Instancia dedicada lanzada en puerto {p}"),
            Err(e) => eprintln!("[rust_master] Aviso: {e}"),
        }
    }

    let listener = TcpListener::bind(("0.0.0.0", cfg.http_port))
        .expect("No se pudo abrir el puerto HTTP del Master Server");
    let auth_mode = if cfg.master_secret.is_empty() {
        "solo localhost (127.0.0.1)"
    } else {
        "token secreto activo (X-Master-Secret / Bearer)"
    };
    let pub_info = if cfg.public_ip.is_empty() {
        "(auto / peer_ip)".to_string()
    } else {
        cfg.public_ip.clone()
    };
    println!(
        "[rust_master] Master Server escuchando en 0.0.0.0:{} | public_ip={} | admin={} | max_rooms={}",
        cfg.http_port, pub_info, auth_mode, cfg.max_rooms
    );

    let active_workers = Arc::new(AtomicUsize::new(0));
    for mut stream in listener.incoming().flatten() {
        let cur = active_workers.fetch_add(1, Ordering::AcqRel);
        if cur >= MAX_CONCURRENT_HTTP {
            active_workers.fetch_sub(1, Ordering::AcqRel);
            write_json_response(
                &mut stream,
                "503 Service Unavailable",
                "{\"error\":\"busy\"}",
            );
            continue;
        }
        let peer_ip = stream
            .peer_addr()
            .map(|a| a.ip())
            .unwrap_or_else(|_| IpAddr::from([127, 0, 0, 1]));
        let st = Arc::clone(&state);
        let c = Arc::clone(&cfg);
        let guard = ActiveGuard(Arc::clone(&active_workers));
        thread::spawn(move || {
            let _g = guard;
            handle_http_client(stream, peer_ip, st, c);
        });
    }
}

fn find_subsequence(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.is_empty() || haystack.len() < needle.len() {
        return None;
    }
    haystack.windows(needle.len()).position(|w| w == needle)
}

fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    let max_len = a.len().max(b.len());
    let mut diff: u8 = if a.len() == b.len() { 0 } else { 1 };
    for i in 0..max_len {
        let ba = a.get(i).copied().unwrap_or(0);
        let bb = b.get(i).copied().unwrap_or(0);
        diff |= ba ^ bb;
    }
    diff == 0 && !a.is_empty()
}

fn sanitize_map_id(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 64 {
        return None;
    }
    if trimmed
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
    {
        Some(trimmed.to_string())
    } else {
        None
    }
}

fn sanitize_host(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 128 {
        return None;
    }
    if trimmed
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'-' || b == b':')
    {
        Some(trimmed.to_string())
    } else {
        None
    }
}

fn sanitize_label(raw: &str, max_chars: usize, fallback: &str) -> String {
    let cleaned: String = raw
        .chars()
        .filter(|c| !c.is_control())
        .take(max_chars)
        .collect();
    let trimmed = cleaned.trim();
    if trimmed.is_empty() {
        fallback.to_string()
    } else {
        trimmed.to_string()
    }
}

fn escape_json(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c.is_control() => {}
            _ => out.push(ch),
        }
    }
    out
}

#[derive(Debug, PartialEq, Eq)]
enum JsonVal {
    Str(String),
    U64(u64),
    Other,
}

impl JsonVal {
    fn as_str(&self) -> Option<&str> {
        match self {
            JsonVal::Str(s) => Some(s.as_str()),
            _ => None,
        }
    }

    fn as_u64(&self) -> Option<u64> {
        match self {
            JsonVal::U64(n) => Some(*n),
            _ => None,
        }
    }
}

/// Scanner JSON plano estricto (sin dependencias externas): respeta comillas, escapes y
/// anidamiento para que un valor string nunca falsifique otra clave del objeto raíz.
fn parse_json_object(input: &str) -> HashMap<String, JsonVal> {
    let mut out = HashMap::new();
    let bytes = input.as_bytes();
    let mut i = 0usize;
    skip_ws(bytes, &mut i);
    if bytes.get(i) != Some(&b'{') {
        return out;
    }
    i += 1;

    loop {
        skip_ws(bytes, &mut i);
        match bytes.get(i) {
            Some(&b'}') | None => break,
            Some(&b',') => {
                i += 1;
                continue;
            }
            Some(&b'"') => {}
            _ => break,
        }
        let Some(key) = parse_json_string(input, &mut i) else {
            break;
        };
        skip_ws(bytes, &mut i);
        if bytes.get(i) != Some(&b':') {
            break;
        }
        i += 1;
        skip_ws(bytes, &mut i);
        let Some(val) = parse_json_value(input, &mut i) else {
            break;
        };
        out.insert(key, val);
    }
    out
}

fn skip_ws(b: &[u8], i: &mut usize) {
    while let Some(&c) = b.get(*i) {
        if c.is_ascii_whitespace() {
            *i += 1;
        } else {
            break;
        }
    }
}

fn parse_json_string(input: &str, i: &mut usize) -> Option<String> {
    let bytes = input.as_bytes();
    if bytes.get(*i) != Some(&b'"') {
        return None;
    }
    *i += 1;
    let mut out = String::new();
    let mut chars = input[*i..].char_indices();
    while let Some((rel, ch)) = chars.next() {
        if ch == '\\' {
            let (_, esc) = chars.next()?;
            match esc {
                '"' => out.push('"'),
                '\\' => out.push('\\'),
                '/' => out.push('/'),
                'n' => out.push('\n'),
                'r' => out.push('\r'),
                't' => out.push('\t'),
                'u' => {
                    let mut hex = String::with_capacity(4);
                    for _ in 0..4 {
                        hex.push(chars.next()?.1);
                    }
                    if let Ok(code) = u32::from_str_radix(&hex, 16) {
                        if let Some(uc) = char::from_u32(code) {
                            out.push(uc);
                        }
                    }
                }
                other => out.push(other),
            }
        } else if ch == '"' {
            *i += rel + 1;
            return Some(out);
        } else {
            out.push(ch);
        }
    }
    None
}

fn parse_json_value(input: &str, i: &mut usize) -> Option<JsonVal> {
    let bytes = input.as_bytes();
    let &first = bytes.get(*i)?;
    match first {
        b'"' => parse_json_string(input, i).map(JsonVal::Str),
        b'0'..=b'9' => {
            let start = *i;
            while let Some(&c) = bytes.get(*i) {
                if c.is_ascii_digit() {
                    *i += 1;
                } else {
                    break;
                }
            }
            if matches!(bytes.get(*i), Some(&b'.') | Some(&b'e') | Some(&b'E')) {
                while let Some(&c) = bytes.get(*i) {
                    if !matches!(c, b',' | b'}' | b']') && !c.is_ascii_whitespace() {
                        *i += 1;
                    } else {
                        break;
                    }
                }
                return Some(JsonVal::Other);
            }
            input[start..*i].parse::<u64>().ok().map(JsonVal::U64)
        }
        b'{' | b'[' => {
            let mut depth = 0usize;
            while let Some(&c) = bytes.get(*i) {
                if c == b'"' {
                    parse_json_string(input, i)?;
                    continue;
                }
                if c == b'{' || c == b'[' {
                    depth += 1;
                } else if c == b'}' || c == b']' {
                    depth -= 1;
                    *i += 1;
                    if depth == 0 {
                        return Some(JsonVal::Other);
                    }
                    continue;
                }
                *i += 1;
            }
            None
        }
        _ => {
            while let Some(&c) = bytes.get(*i) {
                if matches!(c, b',' | b'}' | b']') || c.is_ascii_whitespace() {
                    break;
                }
                *i += 1;
            }
            Some(JsonVal::Other)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strict_json_parser_ignores_fake_keys_inside_strings() {
        let payload = r#"{"name":"fake \"port\":9999 test","id":"dedicated_8910","players":12,"max_players":32,"port":8910}"#;
        let map = parse_json_object(payload);
        assert_eq!(map.get("id").and_then(|v| v.as_str()), Some("dedicated_8910"));
        assert_eq!(map.get("port").and_then(|v| v.as_u64()), Some(8910));
        assert_eq!(map.get("players").and_then(|v| v.as_u64()), Some(12));
        assert_eq!(
            map.get("name").and_then(|v| v.as_str()),
            Some("fake \"port\":9999 test")
        );
    }

    #[test]
    fn sanitize_map_id_blocks_path_traversal() {
        assert_eq!(
            sanitize_map_id("caspian_frontier_1km").as_deref(),
            Some("caspian_frontier_1km")
        );
        assert!(sanitize_map_id("../secrets").is_none());
        assert!(sanitize_map_id("dir/map").is_none());
        assert!(sanitize_map_id("map\\evil").is_none());
        assert!(sanitize_map_id("").is_none());
    }

    #[test]
    fn admin_auth_enforces_secret_or_loopback() {
        let mut req = HttpRequest {
            method: "POST".to_string(),
            path: "/api/servers/launch".to_string(),
            headers: HashMap::new(),
            body: String::new(),
        };
        let local: IpAddr = "127.0.0.1".parse().unwrap();
        let remote: IpAddr = "203.0.113.42".parse().unwrap();

        // Sin secreto: solo loopback permitido
        assert!(is_authorized_admin(&req, local, "").is_ok());
        assert_eq!(is_authorized_admin(&req, remote, ""), Err("403 Forbidden"));

        // Con secreto: requiere header exacto incluso en loopback
        assert_eq!(
            is_authorized_admin(&req, local, "s3cr3t"),
            Err("401 Unauthorized")
        );
        req.headers
            .insert("x-master-secret".to_string(), "wrong".to_string());
        assert_eq!(
            is_authorized_admin(&req, remote, "s3cr3t"),
            Err("401 Unauthorized")
        );
        req.headers
            .insert("x-master-secret".to_string(), "s3cr3t".to_string());
        assert!(is_authorized_admin(&req, remote, "s3cr3t").is_ok());
    }

    #[test]
    fn port_allocation_advances_after_requested_default() {
        let mut st = MasterState::new(8910);
        let p0 = st.allocate_port(Some(8910)).unwrap();
        assert_eq!(p0, 8910);
        let p1 = st.allocate_port(None).unwrap();
        assert_eq!(p1, 8911);
    }

    #[test]
    fn public_ip_replaces_loopback_heartbeat() {
        let local: IpAddr = "127.0.0.1".parse().unwrap();
        assert_eq!(
            resolve_advertised_address(None, local, "54.12.34.56"),
            "54.12.34.56"
        );
        assert_eq!(
            resolve_advertised_address(Some("127.0.0.1"), local, "54.12.34.56"),
            "54.12.34.56"
        );
        assert_eq!(
            resolve_advertised_address(Some("play.example.com"), local, "54.12.34.56"),
            "play.example.com"
        );
    }

    #[test]
    fn udp_ping_validation_blocks_arbitrary_echo() {
        assert!(is_valid_udp_ping(b"PING:srv_8910:123456"));
        assert!(!is_valid_udp_ping(b"HELLO WORLD AMPLIFY"));
        assert!(!is_valid_udp_ping(b"PING:1"));
        assert!(!is_valid_udp_ping(&[b'P'; 80]));
    }
}
