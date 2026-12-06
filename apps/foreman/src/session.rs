use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, channel};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

#[derive(Clone, Debug, Default)]
pub struct Env {
    pub board_owner: String,
    pub board_owner_kind: String,
    pub board_number: String,
    pub board_repo: String,
    pub run_tickets_flags: String,
    pub rex_session: Option<String>,
    pub rex_block: Option<String>,
    pub rex_server: Option<String>,
    pub tmux: Option<String>,
    pub tmpdir: PathBuf,
    pub parent: HashMap<String, String>,
}

impl Env {
    pub fn from_process() -> Env {
        let parent: HashMap<String, String> = std::env::vars().collect();
        let var = |name: &str| parent.get(name).cloned().unwrap_or_default();
        let set = |name: &str| parent.get(name).cloned().filter(|s| !s.is_empty());
        Env {
            board_owner: var("BOARD_OWNER"),
            board_owner_kind: var("BOARD_OWNER_KIND"),
            board_number: var("BOARD_NUMBER"),
            board_repo: var("FOREMAN_BOARD_REPO"),
            run_tickets_flags: var("RUN_TICKETS_FLAGS"),
            rex_session: set("REX_SESSION"),
            rex_block: set("REX_BLOCK"),
            rex_server: set("REX_SERVER"),
            tmux: set("TMUX"),
            tmpdir: PathBuf::from(if var("TMPDIR").is_empty() { "/tmp".into() } else { var("TMPDIR") }),
            parent,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Terminal {
    Rex { server: Option<String>, session: String },
    Tmux { socket: String },
}

#[derive(Clone, Debug)]
pub struct Launch {
    pub project: String,
    pub terminal: Terminal,
    pub pane: String,
    pub pid: u32,
    pub start_time: String,
    pub config_source: String,
    pub ours_seen: bool,
}

#[derive(Clone, Debug)]
pub struct StartFailure {
    pub project: String,
    pub held: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DriverState {
    Starting,
    Ours(u32),
    Other(u32),
    OpenNoDriver,
    OpenDriverEnded,
    OpenUnconfirmed,
    OrchestratorExited,
    Ended,
    NoDriver,
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Opened {
    Pane(String),
    Refused(String),
    Unknown(String),
}

pub type PaneResult = (Opened, Instant);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Presence {
    Here(Option<u32>),
    Exited(u32),
    Gone,
    Unknown,
}

pub trait Sys: Send + Sync {
    fn find_terminal(&self, env: &Env) -> Option<Terminal>;
    fn open_tab(&self, terminal: &Terminal, name: &str, dir: &Path, script: &str, env: &HashMap<String, String>, token: &str) -> Result<Receiver<PaneResult>, String>;
    fn pane(&self, terminal: &Terminal, pane: &str) -> Presence;
    fn close_pane(&self, terminal: &Terminal, pane: &str, expect: Option<u32>) -> Result<(), String>;
    fn start_time(&self, pid: u32) -> Option<String>;
    fn parent(&self, pid: u32) -> Option<u32>;
    fn loop_pids(&self) -> Vec<u32>;
    fn cwd(&self, pid: u32) -> Option<PathBuf>;
    fn handoff_ms(&self) -> u64;
    fn stop_ms(&self) -> u64;
    fn open_url(&self, url: &str) -> Result<(), String>;
    fn github(&self, path: &str, jq: &str) -> Option<String>;
}

pub fn block_of(v: &serde_json::Value) -> Option<String> {
    match v {
        serde_json::Value::Object(map) => {
            if let Some(id) = map.get("block_ids").and_then(|b| b.as_array()).and_then(|a| a.first()).and_then(|b| b.as_str()) {
                return Some(id.to_string());
            }
            for key in ["focused_block_id", "block_id"] {
                if let Some(id) = map.get(key).and_then(|b| b.as_str()) {
                    return Some(id.to_string());
                }
            }
            map.values().find_map(block_of)
        }
        serde_json::Value::Array(items) => items.iter().find_map(block_of),
        _ => None,
    }
}

pub fn refused_before_creation(rex: bool, err: &str) -> bool {
    if rex {
        err.contains("no Rex server is running at")
    } else {
        err.starts_with("error connecting to ") || err.contains("no server running on")
    }
}

fn python_options_end(words: &[&str]) -> Option<usize> {
    let mut i = 0;
    while let Some(w) = words.get(i) {
        if *w == "-" {
            return None;
        }
        if *w == "--" {
            return Some(i + 1);
        }
        if w.starts_with("--") {
            i += 1;
            continue;
        }
        let Some(flags) = w.strip_prefix('-').filter(|f| !f.is_empty()) else { return Some(i) };
        let mut skip = 1;
        for (k, c) in flags.char_indices() {
            match c {
                'c' | 'm' => return None,
                'W' | 'X' => {
                    if k + 1 == flags.len() {
                        skip = 2;
                    }
                    break;
                }
                _ => {}
            }
        }
        i += skip;
    }
    None
}

pub fn repo_driver(sys: &dyn Sys, repo: &Path) -> Option<u32> {
    let want = [std::path::absolute(repo).ok(), repo.canonicalize().ok()];
    sys.loop_pids().into_iter().find(|pid| sys.cwd(*pid).is_some_and(|cwd| want.iter().flatten().any(|w| *w == cwd)))
}

pub fn runs_loop(args: &str, cwd: Option<&Path>) -> bool {
    let words: Vec<&str> = args.split(' ').filter(|w| !w.is_empty()).collect();
    let Some((exe, rest)) = words.split_first() else { return false };
    let name = Path::new(exe).file_name().map(|n| n.to_string_lossy().to_lowercase()).unwrap_or_default();
    if !name.starts_with("python") {
        return false;
    }
    let Some(at) = python_options_end(rest) else { return false };
    (at..rest.len()).any(|end| {
        let script = rest[at..=end].join(" ");
        if script != "run-tickets/loop.py" && !script.ends_with("/run-tickets/loop.py") {
            return false;
        }
        let path = Path::new(&script);
        let full = if path.is_absolute() { Some(path.to_path_buf()) } else { cwd.map(|c| c.join(path)) };
        full.is_some_and(|f| f.is_file())
    })
}

pub fn listed_blocks(json: &str) -> Option<Vec<String>> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    let blocks = v.get("blocks")?.as_array()?;
    Some(blocks.iter().filter_map(|b| b.get("block_id")?.as_str().map(str::to_string)).collect())
}

pub fn tmux_socket(value: &str) -> Option<String> {
    value.split(',').next().filter(|s| !s.is_empty()).map(str::to_string)
}

static TOKEN: AtomicU64 = AtomicU64::new(0);

pub fn token() -> String {
    let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or_default();
    format!("{}-{nanos}-{}", std::process::id(), TOKEN.fetch_add(1, Ordering::Relaxed))
}

pub fn reserve(dir: &Path, mut make: impl FnMut() -> String) -> std::io::Result<(String, PathBuf)> {
    std::fs::create_dir_all(dir)?;
    for _ in 0..16 {
        let token = make();
        let path = dir.join(format!("{token}.pid"));
        match std::fs::OpenOptions::new().write(true).create_new(true).open(&path) {
            Ok(_) => return Ok((token, path)),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e),
        }
    }
    Err(std::io::Error::new(std::io::ErrorKind::AlreadyExists, "no free handoff file"))
}

fn which(name: &str) -> Option<PathBuf> {
    let path = std::env::var("PATH").ok()?;
    path.split(':').filter(|d| !d.is_empty()).map(|d| Path::new(d).join(name)).find(|p| p.is_file())
}

fn fixed(name: &str, fallback: &str) -> PathBuf {
    which(name).unwrap_or_else(|| PathBuf::from(fallback))
}

fn strings(args: &[&str]) -> Vec<String> {
    args.iter().map(|a| a.to_string()).collect()
}

fn rex_args(server: &Option<String>, rest: &[&str]) -> Vec<String> {
    let mut args = Vec::new();
    if let Some(server) = server {
        args.push("-S".to_string());
        args.push(server.clone());
    }
    args.extend(strings(rest));
    args
}

fn tmux_args(socket: &str, rest: &[&str]) -> Vec<String> {
    let mut args = vec!["-S".to_string(), socket.to_string()];
    args.extend(strings(rest));
    args
}

struct Ran {
    ok: bool,
    out: String,
    err: String,
}

pub struct RealSys {
    rex: Option<PathBuf>,
    tmux: Option<PathBuf>,
    ps: PathBuf,
    pgrep: PathBuf,
    lsof: PathBuf,
    gh: PathBuf,
    opener: PathBuf,
    handoff_ms: u64,
    stop_ms: u64,
}

impl RealSys {
    pub fn new() -> RealSys {
        RealSys {
            rex: which("rex"),
            tmux: which("tmux"),
            ps: fixed("ps", "/bin/ps"),
            pgrep: fixed("pgrep", "/usr/bin/pgrep"),
            lsof: fixed("lsof", "/usr/sbin/lsof"),
            gh: fixed("gh", "gh"),
            opener: if cfg!(target_os = "macos") { fixed("open", "/usr/bin/open") } else { which("xdg-open").unwrap_or_else(|| "xdg-open".into()) },
            handoff_ms: 10_000,
            stop_ms: 10_000,
        }
    }

    fn exec(&self, program: &Path, args: &[String]) -> Option<Ran> {
        let out = Command::new(program).args(args).stdin(Stdio::null()).output().ok()?;
        Some(Ran { ok: out.status.success(), out: String::from_utf8_lossy(&out.stdout).trim().to_string(), err: String::from_utf8_lossy(&out.stderr).trim().to_string() })
    }

    fn capture(&self, program: &Path, args: &[String]) -> Option<String> {
        self.exec(program, args).filter(|r| r.ok).map(|r| r.out)
    }

    fn refused(ran: Option<Ran>) -> Result<(), String> {
        match ran {
            Some(r) if r.ok => Ok(()),
            Some(r) if !r.err.is_empty() => Err(r.err),
            Some(_) => Err("the terminal refused".into()),
            None => Err("the terminal did not run".into()),
        }
    }
}

impl Default for RealSys {
    fn default() -> RealSys {
        RealSys::new()
    }
}

impl Sys for RealSys {
    fn find_terminal(&self, env: &Env) -> Option<Terminal> {
        if let Some(rex) = &self.rex {
            let server = env.rex_server.clone();
            let session = env.rex_session.clone().or_else(|| {
                let block = env.rex_block.as_ref()?;
                let out = self.capture(rex, &rex_args(&server, &["block", "inspect", block, "--json"]))?;
                serde_json::from_str::<serde_json::Value>(&out).ok()?.get("session_id")?.as_str().map(str::to_string)
            });
            if let Some(session) = session {
                return Some(Terminal::Rex { server, session });
            }
        }
        if self.tmux.is_some()
            && let Some(socket) = env.tmux.as_deref().and_then(tmux_socket)
        {
            return Some(Terminal::Tmux { socket });
        }
        None
    }

    fn open_tab(&self, terminal: &Terminal, name: &str, dir: &Path, script: &str, env: &HashMap<String, String>, _token: &str) -> Result<Receiver<PaneResult>, String> {
        let dir = dir.to_string_lossy();
        let mut cmd = match terminal {
            Terminal::Rex { server, session } => {
                let mut cmd = Command::new(self.rex.as_ref().ok_or("no rex")?);
                cmd.args(rex_args(server, &["window", "new", "-s", session, name, "-c", &dir, "--focus=false", "--json", "--", "bash", "-c", script]));
                cmd
            }
            Terminal::Tmux { socket } => {
                let mut cmd = Command::new(self.tmux.as_ref().ok_or("no tmux")?);
                cmd.args(tmux_args(socket, &["new-window", "-d", "-n", name, "-c", &dir, "-P", "-F", "#{pane_id}", "bash", "-c", script]));
                cmd
            }
        };
        cmd.env_clear();
        for (k, v) in env {
            cmd.env(k, v);
        }
        cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped());
        let child = cmd.spawn().map_err(|e| e.to_string())?;
        let rex = matches!(terminal, Terminal::Rex { .. });
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            let result = match child.wait_with_output() {
                Ok(out) if out.status.success() => {
                    let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
                    let id = if rex {
                        serde_json::from_str::<serde_json::Value>(&text).ok().and_then(|v| block_of(&v))
                    } else {
                        text.lines().map(str::trim).find(|l| l.starts_with('%')).map(str::to_string)
                    };
                    match id {
                        Some(id) => Opened::Pane(id),
                        None => Opened::Unknown(format!("the terminal named no pane: {text}")),
                    }
                }
                Ok(out) => {
                    let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
                    if refused_before_creation(rex, &err) {
                        Opened::Refused(err)
                    } else {
                        Opened::Unknown(if err.is_empty() { format!("the terminal ended with {}", out.status) } else { err })
                    }
                }
                Err(e) => Opened::Unknown(e.to_string()),
            };
            let _ = tx.send((result, Instant::now()));
        });
        Ok(rx)
    }

    fn pane(&self, terminal: &Terminal, pane: &str) -> Presence {
        match terminal {
            Terminal::Rex { server, session } => {
                let Some(rex) = &self.rex else { return Presence::Unknown };
                match self.exec(rex, &rex_args(server, &["block", "ls", "-s", session, "--json"])) {
                    Some(r) if r.ok => match listed_blocks(&r.out) {
                        Some(ids) if ids.iter().any(|id| id == pane) => Presence::Here(None),
                        Some(_) => Presence::Gone,
                        None => Presence::Unknown,
                    },
                    _ => Presence::Unknown,
                }
            }
            Terminal::Tmux { socket } => {
                let Some(tmux) = &self.tmux else { return Presence::Unknown };
                match self.exec(tmux, &tmux_args(socket, &["list-panes", "-a", "-F", "#{pane_id} #{pane_pid} #{pane_dead}"])) {
                    Some(r) if r.ok => {
                        let row = r.out.lines().map(|l| l.split_whitespace().collect::<Vec<_>>()).find(|f| f.first() == Some(&pane));
                        match row {
                            Some(f) => match (f.get(1).and_then(|p| p.parse().ok()), f.get(2)) {
                                (Some(pid), Some(&"1")) => Presence::Exited(pid),
                                (Some(pid), Some(&"0")) => Presence::Here(Some(pid)),
                                _ => Presence::Unknown,
                            },
                            None => Presence::Gone,
                        }
                    }
                    _ => Presence::Unknown,
                }
            }
        }
    }

    fn close_pane(&self, terminal: &Terminal, pane: &str, expect: Option<u32>) -> Result<(), String> {
        match terminal {
            Terminal::Rex { server, session } => {
                let rex = self.rex.as_ref().ok_or("no rex")?;
                RealSys::refused(self.exec(rex, &rex_args(server, &["block", "close", "-s", session, pane])))
            }
            Terminal::Tmux { socket } => {
                let tmux = self.tmux.as_ref().ok_or("no tmux")?;
                let args = match expect {
                    Some(pid) => tmux_args(socket, &["if-shell", "-F", "-t", pane, &format!("#{{==:#{{pane_pid}},{pid}}}"), &format!("kill-pane -t {pane}")]),
                    None => tmux_args(socket, &["kill-pane", "-t", pane]),
                };
                RealSys::refused(self.exec(tmux, &args))
            }
        }
    }

    fn start_time(&self, pid: u32) -> Option<String> {
        self.capture(&self.ps, &strings(&["-o", "lstart=", "-p", &pid.to_string()])).filter(|s| !s.is_empty())
    }

    fn parent(&self, pid: u32) -> Option<u32> {
        self.capture(&self.ps, &strings(&["-o", "ppid=", "-p", &pid.to_string()]))?.trim().parse().ok()
    }

    fn loop_pids(&self) -> Vec<u32> {
        let pids: Vec<u32> = self.capture(&self.pgrep, &strings(&["-f", "run-tickets/loop.py"])).map(|s| s.lines().filter_map(|l| l.trim().parse().ok()).collect()).unwrap_or_default();
        pids.into_iter().filter(|pid| self.capture(&self.ps, &strings(&["-o", "args=", "-p", &pid.to_string()])).is_some_and(|args| runs_loop(&args, self.cwd(*pid).as_deref()))).collect()
    }

    fn cwd(&self, pid: u32) -> Option<PathBuf> {
        self.capture(&self.lsof, &strings(&["-a", "-d", "cwd", "-p", &pid.to_string(), "-Fn"])).and_then(|s| s.lines().find_map(|l| l.strip_prefix('n').map(PathBuf::from)))
    }

    fn handoff_ms(&self) -> u64 {
        self.handoff_ms
    }

    fn stop_ms(&self) -> u64 {
        self.stop_ms
    }

    fn open_url(&self, url: &str) -> Result<(), String> {
        match self.exec(&self.opener, &[url.to_string()]) {
            Some(r) if r.ok => Ok(()),
            Some(r) if !r.err.is_empty() => Err(r.err),
            Some(_) => Err("the opener failed".into()),
            None => Err("the opener did not run".into()),
        }
    }

    fn github(&self, path: &str, jq: &str) -> Option<String> {
        self.capture(&self.gh, &["api".into(), path.into(), "--jq".into(), jq.into()])
    }
}

#[cfg(test)]
pub struct FakeProc {
    pub parent: Option<u32>,
    pub start: String,
    pub cwd: Option<PathBuf>,
    pub loop_pid: bool,
}

#[cfg(test)]
pub struct FakeConfig {
    pub terminal: Option<Terminal>,
    pub pane: Option<String>,
    pub pane_delay: std::time::Duration,
    pub pid: Option<u32>,
    pub pid_delay: std::time::Duration,
    pub run_script: bool,
    pub server_env: HashMap<String, String>,
    pub open_err: Option<String>,
    pub reply: Option<String>,
    pub refuse: Option<String>,
    pub start_known: bool,
    pub close_fails: bool,
    pub open_url_fails: bool,
    pub presence: Option<Presence>,
    pub replace_on_close: Option<u32>,
    pub presence_after_close: Option<Presence>,
    pub exited: bool,
    pub ps_down: bool,
}

#[cfg(test)]
pub struct Call {
    pub name: String,
    pub dir: PathBuf,
    pub script: String,
    pub env: HashMap<String, String>,
    pub token: String,
}

#[cfg(test)]
pub struct FakeSys {
    pub cfg: std::sync::Mutex<FakeConfig>,
    pub procs: std::sync::Mutex<HashMap<u32, FakeProc>>,
    pub panes: std::sync::Mutex<HashMap<String, u32>>,
    pub calls: std::sync::Mutex<Vec<Call>>,
    pub closed: std::sync::Mutex<Vec<String>>,
    pub opened: std::sync::Mutex<Vec<String>>,
    pub github: std::sync::Mutex<HashMap<String, String>>,
    pub asked: std::sync::Mutex<Vec<String>>,
    pub handoff: std::sync::Mutex<std::time::Duration>,
    pub stop: std::sync::Mutex<std::time::Duration>,
}

#[cfg(test)]
impl FakeSys {
    pub fn new(terminal: Option<Terminal>) -> FakeSys {
        FakeSys {
            cfg: std::sync::Mutex::new(FakeConfig {
                terminal,
                pane: Some("block:1".into()),
                pane_delay: std::time::Duration::ZERO,
                pid: Some(4242),
                pid_delay: std::time::Duration::ZERO,
                run_script: false,
                server_env: HashMap::new(),
                open_err: None,
                reply: None,
                refuse: None,
                start_known: true,
                close_fails: false,
                open_url_fails: false,
                presence: None,
                replace_on_close: None,
                presence_after_close: None,
                exited: false,
                ps_down: false,
            }),
            procs: std::sync::Mutex::new(HashMap::new()),
            panes: std::sync::Mutex::new(HashMap::new()),
            calls: std::sync::Mutex::new(Vec::new()),
            closed: std::sync::Mutex::new(Vec::new()),
            opened: std::sync::Mutex::new(Vec::new()),
            github: std::sync::Mutex::new(HashMap::new()),
            asked: std::sync::Mutex::new(Vec::new()),
            handoff: std::sync::Mutex::new(std::time::Duration::from_millis(150)),
            stop: std::sync::Mutex::new(std::time::Duration::from_millis(150)),
        }
    }

    pub fn add_proc(&self, pid: u32, parent: Option<u32>, start: &str, cwd: Option<PathBuf>, loop_pid: bool) {
        self.procs.lock().unwrap().insert(pid, FakeProc { parent, start: start.into(), cwd, loop_pid });
    }
}

#[cfg(test)]
impl Sys for FakeSys {
    fn find_terminal(&self, _env: &Env) -> Option<Terminal> {
        self.cfg.lock().unwrap().terminal.clone()
    }

    fn open_tab(&self, _terminal: &Terminal, name: &str, dir: &Path, script: &str, env: &HashMap<String, String>, token: &str) -> Result<Receiver<PaneResult>, String> {
        let cfg = self.cfg.lock().unwrap();
        self.calls.lock().unwrap().push(Call { name: name.into(), dir: dir.to_path_buf(), script: script.into(), env: env.clone(), token: token.into() });
        if let Some(e) = cfg.open_err.clone() {
            return Err(e);
        }
        if cfg.run_script {
            let mut cmd = Command::new("bash");
            cmd.arg("-c").arg(script).env_clear();
            for (k, v) in &cfg.server_env {
                cmd.env(k, v);
            }
            cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
            let child = cmd.spawn().map_err(|e| e.to_string())?;
            self.procs.lock().unwrap().insert(child.id(), FakeProc { parent: None, start: "Mon Jan  1 00:00:00 2026".into(), cwd: None, loop_pid: false });
            if let Some(pane) = cfg.pane.clone() {
                self.panes.lock().unwrap().insert(pane, child.id());
            }
        } else if let Some(pid) = cfg.pid {
            let path = PathBuf::from(env.get("TMPDIR").cloned().unwrap_or_default()).join("foreman").join(format!("{token}.pid"));
            let delay = cfg.pid_delay;
            std::thread::spawn(move || {
                std::thread::sleep(delay);
                let _ = std::fs::write(path, format!("{pid}\n"));
            });
        }
        if let Some(pane) = cfg.pane.clone()
            && !cfg.run_script
        {
            self.panes.lock().unwrap().insert(pane, cfg.pid.unwrap_or_default());
        }
        if let Some(pid) = cfg.pid
            && cfg.start_known
            && !cfg.run_script
        {
            self.procs.lock().unwrap().entry(pid).or_insert(FakeProc { parent: None, start: "Mon Jan  1 00:00:00 2026".into(), cwd: None, loop_pid: false });
        }
        let result = match (&cfg.refuse, &cfg.reply, &cfg.pane) {
            (Some(r), _, _) => Opened::Refused(r.clone()),
            (None, Some(r), _) => Opened::Unknown(r.clone()),
            (None, None, Some(p)) => Opened::Pane(p.clone()),
            (None, None, None) => Opened::Unknown("the terminal named no pane".into()),
        };
        let delay = cfg.pane_delay;
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            std::thread::sleep(delay);
            let _ = tx.send((result, Instant::now()));
        });
        Ok(rx)
    }

    fn pane(&self, _terminal: &Terminal, pane: &str) -> Presence {
        let cfg = self.cfg.lock().unwrap();
        if let Some(p) = cfg.presence {
            return p;
        }
        match self.panes.lock().unwrap().get(pane) {
            Some(pid) if cfg.exited => Presence::Exited(*pid),
            Some(pid) => Presence::Here(Some(*pid)),
            None => Presence::Gone,
        }
    }

    fn close_pane(&self, _terminal: &Terminal, pane: &str, expect: Option<u32>) -> Result<(), String> {
        let mut cfg = self.cfg.lock().unwrap();
        if cfg.close_fails {
            return Err("the terminal refused".into());
        }
        let mut panes = self.panes.lock().unwrap();
        if let Some(new) = cfg.replace_on_close.take() {
            panes.insert(pane.into(), new);
        }
        if let Some(want) = expect
            && panes.get(pane) != Some(&want)
        {
            return Ok(());
        }
        panes.remove(pane);
        if matches!(cfg.presence, Some(Presence::Exited(_))) {
            cfg.presence = None;
        }
        if let Some(after) = cfg.presence_after_close.take() {
            cfg.presence = Some(after);
        }
        self.closed.lock().unwrap().push(pane.into());
        Ok(())
    }

    fn start_time(&self, pid: u32) -> Option<String> {
        if self.cfg.lock().unwrap().ps_down {
            return None;
        }
        if pid == std::process::id() {
            return Some("Mon Jan  1 00:00:00 2026".into());
        }
        self.procs.lock().unwrap().get(&pid).map(|p| p.start.clone())
    }

    fn parent(&self, pid: u32) -> Option<u32> {
        self.procs.lock().unwrap().get(&pid).and_then(|p| p.parent)
    }

    fn loop_pids(&self) -> Vec<u32> {
        self.procs.lock().unwrap().iter().filter(|(_, p)| p.loop_pid).map(|(pid, _)| *pid).collect()
    }

    fn cwd(&self, pid: u32) -> Option<PathBuf> {
        self.procs.lock().unwrap().get(&pid).and_then(|p| p.cwd.clone())
    }

    fn handoff_ms(&self) -> u64 {
        self.handoff.lock().unwrap().as_millis() as u64
    }

    fn stop_ms(&self) -> u64 {
        self.stop.lock().unwrap().as_millis() as u64
    }

    fn open_url(&self, url: &str) -> Result<(), String> {
        self.opened.lock().unwrap().push(url.into());
        if self.cfg.lock().unwrap().open_url_fails {
            return Err("the opener failed".into());
        }
        Ok(())
    }

    fn github(&self, path: &str, _jq: &str) -> Option<String> {
        self.asked.lock().unwrap().push(path.into());
        self.github.lock().unwrap().get(path).cloned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("foreman-sess-{}-{tag}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn executable(path: &Path, text: &str) -> PathBuf {
        use std::os::unix::fs::PermissionsExt;
        std::fs::write(path, text).unwrap();
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).unwrap();
        path.to_path_buf()
    }

    fn with(dir: &Path) -> RealSys {
        RealSys { rex: None, tmux: None, ps: dir.join("ps"), pgrep: dir.join("pgrep"), lsof: dir.join("lsof"), gh: dir.join("gh"), opener: dir.join("open"), handoff_ms: 100, stop_ms: 100 }
    }

    #[test]
    fn the_kit_rex_reply_names_its_block() {
        let v: serde_json::Value = serde_json::from_str(r#"{"block_ids":["block:7","block:8"]}"#).unwrap();
        assert_eq!(block_of(&v).as_deref(), Some("block:7"));
    }

    #[test]
    fn rex_is_found_from_the_pane_and_targets_its_server() {
        let dir = temp("rex");
        let log = dir.join("rex.log");
        let rex = executable(
            &dir.join("rex"),
            &format!(
                r#"#!/bin/bash
printf '%s\n' "$*" >> {log}
args=" $* "
case "$args" in
  *" block inspect block:me --json "*) echo '{{"session_id":"session:1","block":{{"block_id":"block:me"}}}}' ;;
  *" window new "*) echo '{{"block_ids":["block:7"]}}' ;;
  *" block ls -s session:1 --json "*) echo '{{"blocks":[{{"block_id":"block:x"}},{{"block_id":"block:7"}}]}}' ;;
  *" block ls -s session:2 --json "*) echo 'Error: session target "session:2" not found' >&2; exit 3 ;;
  *" block ls "*) echo 'not json' ;;
  *" block close "*) exit 0 ;;
  *) exit 9 ;;
esac
"#,
                log = log.display()
            ),
        );
        let sys = RealSys { rex: Some(rex), ..with(&dir) };
        let env = Env { rex_block: Some("block:me".into()), rex_server: Some("unix:///srv.sock".into()), ..Env::default() };
        let terminal = sys.find_terminal(&env).expect("a rex terminal");
        assert_eq!(terminal, Terminal::Rex { server: Some("unix:///srv.sock".into()), session: "session:1".into() });
        let rx = sys.open_tab(&terminal, "demo orchestrator", &dir, "true", &HashMap::new(), "t").unwrap();
        assert_eq!(rx.recv().unwrap().0, Opened::Pane("block:7".into()));
        assert_eq!(sys.pane(&terminal, "block:7"), Presence::Here(None));
        assert_eq!(sys.pane(&terminal, "block:gone"), Presence::Gone);
        let elsewhere = Terminal::Rex { server: Some("unix:///srv.sock".into()), session: "session:2".into() };
        assert_eq!(sys.pane(&elsewhere, "block:7"), Presence::Unknown);
        let odd = Terminal::Rex { server: Some("unix:///srv.sock".into()), session: "session:3".into() };
        assert_eq!(sys.pane(&odd, "block:7"), Presence::Unknown);
        assert!(sys.close_pane(&terminal, "block:7", None).is_ok());
        let calls = std::fs::read_to_string(&log).unwrap();
        assert!(calls.lines().all(|l| l.starts_with("-S unix:///srv.sock ")), "{calls}");
        assert!(calls.contains("window new -s session:1 demo orchestrator"), "{calls}");
        assert!(calls.contains("block close -s session:1 block:7"), "{calls}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_unparsed_rex_reply_is_not_a_refusal() {
        let dir = temp("rex-odd");
        let rex = executable(&dir.join("rex"), "#!/bin/bash\necho 'opened'\n");
        let sys = RealSys { rex: Some(rex), ..with(&dir) };
        let terminal = Terminal::Rex { server: None, session: "s".into() };
        let rx = sys.open_tab(&terminal, "demo orchestrator", &dir, "true", &HashMap::new(), "t").unwrap();
        assert!(matches!(rx.recv().unwrap().0, Opened::Unknown(_)));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_python_running_the_loop_script_counts_as_a_driver() {
        let dir = temp("python");
        let repo = dir.join("repo");
        for f in [".agents/skills/run-tickets/loop.py", "run-tickets/loop.py", "other.py"] {
            std::fs::create_dir_all(repo.join(f).parent().unwrap()).unwrap();
            std::fs::write(repo.join(f), "").unwrap();
        }
        let framework = "/opt/homebrew/Frameworks/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python";
        let rows = [
            (11, "bash .agents/skills/run-tickets/loop.py".to_string()),
            (12, format!("{framework} .agents/skills/run-tickets/loop.py")),
            (13, "python3 -c import time; time.sleep(5) run-tickets/loop.py".to_string()),
            (14, "python3 other.py run-tickets/loop.py".to_string()),
            (15, format!("python3 -u {}/.agents/skills/run-tickets/loop.py --once", repo.display())),
            (16, "python3 missing/run-tickets/loop.py".to_string()),
            (17, "python3.12 -X dev run-tickets/loop.py".to_string()),
            (18, "python3 -m run-tickets/loop.py".to_string()),
            (19, "python3 -W ignore other.py ./run-tickets/loop.py".to_string()),
            (20, "python3 -- .agents/skills/run-tickets/loop.py".to_string()),
            (21, "python3 - run-tickets/loop.py".to_string()),
            (22, "python3 -u -- run-tickets/loop.py".to_string()),
        ];
        let pids: Vec<String> = rows.iter().map(|(p, _)| p.to_string()).collect();
        executable(&dir.join("pgrep"), &format!("#!/bin/bash\nprintf '%s\\n' {}\n", pids.join(" ")));
        let cases: String = rows.iter().map(|(p, a)| format!("  *\"-p {p}\") printf '%s\\n' {} ;;\n", shell_quote(a))).collect();
        executable(&dir.join("ps"), &format!("#!/bin/bash\ncase \"$*\" in\n{cases}esac\n"));
        executable(&dir.join("lsof"), &format!("#!/bin/bash\nprintf 'p1\\nfcwd\\nn%s\\n' {}\n", shell_quote(&repo.to_string_lossy())));
        let sys = with(&dir);
        let mut found = sys.loop_pids();
        found.sort();
        assert_eq!(found, vec![12, 15, 17, 20, 22]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn shell_quote(s: &str) -> String {
        format!("'{}'", s.replace('\'', "'\\''"))
    }

    #[test]
    fn a_terminal_that_refused_before_creating_anything_is_told_apart() {
        let dir = temp("refusals");
        let tmux = executable(
            &dir.join("tmux"),
            r#"#!/bin/bash
case "$*" in
  *"-S /nosock new-window"*) echo 'error connecting to /nosock (No such file or directory)' >&2; exit 1 ;;
  *"-S /dying new-window"*) echo 'server exited unexpectedly' >&2; exit 1 ;;
  *"-S /live list-panes"*) printf '%%1 101 1
%%2 102 0
%%3 x 0
' ;;
  *"-S /moved list-panes"*) echo 'error connecting to /moved (No such file or directory)' >&2; exit 1 ;;
  *"-S /dead list-panes"*) echo 'no server running on /dead' >&2; exit 1 ;;
  *"-S /odd list-panes"*) echo 'lost server' >&2; exit 1 ;;
esac
"#,
        );
        let rex = executable(
            &dir.join("rex"),
            r#"#!/bin/bash
case "$*" in
  *"-S unix:///none window new"*) echo 'Error: no Rex server is running at /none.' >&2; exit 4 ;;
  *"window new"*) echo 'Error: request timed out' >&2; exit 1 ;;
esac
"#,
        );
        let sys = RealSys { rex: Some(rex), tmux: Some(tmux), ..with(&dir) };
        let open = |t: &Terminal| sys.open_tab(t, "demo orchestrator", &dir, "true", &HashMap::new(), "t").unwrap().recv().unwrap().0;
        let tmux_at = |s: &str| Terminal::Tmux { socket: s.into() };
        let rex_at = |s: &str| Terminal::Rex { server: Some(s.into()), session: "session:1".into() };
        assert_eq!(open(&tmux_at("/nosock")), Opened::Refused("error connecting to /nosock (No such file or directory)".into()));
        assert_eq!(open(&tmux_at("/dying")), Opened::Unknown("server exited unexpectedly".into()));
        assert_eq!(open(&rex_at("unix:///none")), Opened::Refused("Error: no Rex server is running at /none.".into()));
        assert_eq!(open(&rex_at("unix:///slow")), Opened::Unknown("Error: request timed out".into()));
        let live = tmux_at("/live");
        assert_eq!(sys.pane(&live, "%1"), Presence::Exited(101));
        assert_eq!(sys.pane(&live, "%2"), Presence::Here(Some(102)));
        assert_eq!(sys.pane(&live, "%3"), Presence::Unknown);
        assert_eq!(sys.pane(&live, "%9"), Presence::Gone);
        assert_eq!(sys.pane(&tmux_at("/moved"), "%1"), Presence::Unknown);
        assert_eq!(sys.pane(&tmux_at("/dead"), "%1"), Presence::Unknown);
        assert_eq!(sys.pane(&tmux_at("/odd"), "%1"), Presence::Unknown);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_shared_driver_check_matches_the_repo_and_skips_decoys() {
        let dir = temp("shared-driver");
        let repo = dir.join("repo");
        let other = dir.join("other");
        for r in [&repo, &other] {
            std::fs::create_dir_all(r.join(".agents/skills/run-tickets")).unwrap();
            std::fs::write(r.join(".agents/skills/run-tickets/loop.py"), "").unwrap();
        }
        executable(&dir.join("pgrep"), "#!/bin/bash\nprintf '31\\n32\\n33\\n'\n");
        executable(&dir.join("ps"), "#!/bin/bash\ncase \"$*\" in\n  *\"-p 31\"*) echo 'python3 -c import time run-tickets/loop.py' ;;\n  *\"-p 32\"*) echo 'python3 .agents/skills/run-tickets/loop.py' ;;\n  *\"-p 33\"*) echo 'python3 -- .agents/skills/run-tickets/loop.py' ;;\nesac\n");
        executable(&dir.join("lsof"), &format!("#!/bin/bash\ncase \"$*\" in\n  *\"-p 32\"*) printf 'n%s\\n' {} ;;\n  *) printf 'n%s\\n' {} ;;\nesac\n", shell_quote(&other.to_string_lossy()), shell_quote(&repo.to_string_lossy())));
        let sys = with(&dir);
        assert_eq!(repo_driver(&sys, &repo), Some(33));
        assert_eq!(repo_driver(&sys, &other), Some(32));
        assert_eq!(repo_driver(&sys, &dir), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    #[ignore]
    fn real_processes_count_only_when_python_runs_the_loop_script() {
        let dir = temp("real-python");
        let repo = dir.join("repo");
        std::fs::create_dir_all(repo.join(".agents/skills/run-tickets")).unwrap();
        std::fs::write(repo.join(".agents/skills/run-tickets/loop.py"), "import time\ntime.sleep(30)\n").unwrap();
        let spawn = |args: &[&str]| Command::new("python3").args(args).current_dir(&repo).stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap();
        let pause = || std::thread::sleep(std::time::Duration::from_millis(500));
        let mut decoy = spawn(&["-c", "import time; time.sleep(30)", "run-tickets/loop.py"]);
        let mut other = spawn(&["-c", "import sys, time; time.sleep(30)", ".agents/skills/run-tickets/loop.py"]);
        pause();
        let overview_with_decoys = crate::data::driver_for(&repo);
        let mut dashed = spawn(&["--", ".agents/skills/run-tickets/loop.py"]);
        pause();
        let overview_with_dashed = crate::data::driver_for(&repo);
        let mut real = spawn(&[".agents/skills/run-tickets/loop.py"]);
        pause();
        let found = RealSys::new().loop_pids();
        for c in [&mut real, &mut decoy, &mut other, &mut dashed] {
            let _ = c.kill();
            let _ = c.wait();
        }
        println!("loop {} dashed {} decoy {} other {} found {found:?}\noverview with decoys only: {overview_with_decoys:?}\noverview with the -- form: {overview_with_dashed:?}", real.id(), dashed.id(), decoy.id(), other.id());
        assert!(found.contains(&real.id()) && found.contains(&dashed.id()));
        assert!(!found.contains(&decoy.id()) && !found.contains(&other.id()));
        assert_eq!(overview_with_decoys, None);
        assert_eq!(overview_with_dashed, Some(dashed.id()));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_opener_gets_the_url_and_its_failure_is_reported() {
        let dir = temp("opener");
        let log = dir.join("open.log");
        executable(&dir.join("open"), &format!("#!/bin/bash\nprintf '%s\\n' \"$*\" >> {}\ncase \"$1\" in *fail*) echo 'no app for it' >&2; exit 1 ;; esac\n", shell_quote(&log.to_string_lossy())));
        let sys = with(&dir);
        assert_eq!(sys.open_url("https://github.com/acme/demo/pull/365"), Ok(()));
        assert_eq!(sys.open_url("https://github.com/acme/fail/issues/7"), Err("no app for it".into()));
        assert_eq!(std::fs::read_to_string(&log).unwrap(), "https://github.com/acme/demo/pull/365\nhttps://github.com/acme/fail/issues/7\n");
        let gone = RealSys { opener: dir.join("missing"), ..with(&dir) };
        assert_eq!(gone.open_url("https://github.com/acme/demo/pull/1"), Err("the opener did not run".into()));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_github_lookup_hands_gh_the_path_and_the_filter() {
        let dir = temp("gh");
        let log = dir.join("gh.log");
        executable(&dir.join("gh"), &format!("#!/bin/bash\nprintf '%s|' \"$@\" >> {}\ncase \"$2\" in *fail*) exit 1 ;; esac\necho merged\n", shell_quote(&log.to_string_lossy())));
        let sys = with(&dir);
        assert_eq!(sys.github("repos/acme/demo/pulls/18", ".state"), Some("merged".into()));
        assert_eq!(sys.github("repos/acme/fail/pulls/1", ".state"), None);
        assert_eq!(std::fs::read_to_string(&log).unwrap(), "api|repos/acme/demo/pulls/18|--jq|.state|api|repos/acme/fail/pulls/1|--jq|.state|");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_handoff_file_already_there_is_never_reused() {
        let dir = temp("reserve");
        std::fs::write(dir.join("same.pid"), "999\n").unwrap();
        let mut names = vec!["fresh".to_string(), "same".to_string()];
        let (token, path) = reserve(&dir, || names.pop().unwrap()).unwrap();
        assert_eq!(token, "fresh");
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "");
        assert_eq!(std::fs::read_to_string(dir.join("same.pid")).unwrap(), "999\n");
        assert_ne!(super::token(), super::token());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    #[ignore]
    fn real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid() {
        let dir = temp("tmux-guard");
        let socket = dir.join("t.sock");
        let tmux = |args: &[&str]| Command::new("tmux").arg("-S").arg(&socket).args(args).output().unwrap();
        assert!(tmux(&["new-session", "-d", "-s", "base", "-x", "80", "-y", "20"]).status.success());
        let pane = String::from_utf8_lossy(&tmux(&["new-window", "-d", "-n", "w", "-P", "-F", "#{pane_id}", "sleep 300"]).stdout).trim().to_string();
        let sys = RealSys::new();
        let terminal = Terminal::Tmux { socket: socket.to_string_lossy().into() };
        let Presence::Here(Some(first)) = sys.pane(&terminal, &pane) else { panic!("no pane {pane}") };
        assert!(tmux(&["respawn-pane", "-k", "-t", &pane, "sleep 301"]).status.success());
        let Presence::Here(Some(second)) = sys.pane(&terminal, &pane) else { panic!("no pane after respawn") };
        assert_ne!(first, second);
        assert!(sys.close_pane(&terminal, &pane, Some(first)).is_ok());
        let kept = sys.pane(&terminal, &pane);
        assert!(sys.close_pane(&terminal, &pane, Some(second)).is_ok());
        let closed = sys.pane(&terminal, &pane);
        let windows = tmux(&["list-windows", "-a", "-F", "#{session_name}:#{window_name}"]);
        tmux(&["kill-server"]);
        let after = sys.pane(&terminal, &pane);
        println!("pane {pane} pid {first} respawned as {second}\nclose expecting {first}: {kept:?}\nclose expecting {second}: {closed:?}\nwindows: {}\nno server: {after:?}", String::from_utf8_lossy(&windows.stdout).trim());
        assert_eq!(kept, Presence::Here(Some(second)));
        assert_eq!(closed, Presence::Gone);
        assert!(windows.status.success());
        let listed = String::from_utf8_lossy(&windows.stdout).to_string();
        assert_eq!(listed.lines().count(), 1, "{listed}");
        assert!(listed.starts_with("base:"), "{listed}");
        assert_eq!(after, Presence::Unknown);
        let _ = std::fs::remove_dir_all(&dir);
    }
    #[test]
    #[ignore]
    fn real_tmux_refusal_and_an_exited_pane_are_told_apart() {
        let dir = temp("tmux-states");
        let socket = dir.join("t.sock");
        let aside = dir.join("aside.sock");
        let sys = RealSys::new();
        let missing = Terminal::Tmux { socket: dir.join("none.sock").to_string_lossy().into() };
        let refused = sys.open_tab(&missing, "demo orchestrator", &dir, "sleep 300", &HashMap::new(), "t").unwrap().recv().unwrap().0;
        let tmux = |args: &[&str]| Command::new("tmux").arg("-S").arg(&socket).args(args).output().unwrap();
        assert!(tmux(&["new-session", "-d", "-s", "base", "-x", "80", "-y", "20"]).status.success());
        assert!(tmux(&["set-option", "-g", "remain-on-exit", "on"]).status.success());
        let pane = String::from_utf8_lossy(&tmux(&["new-window", "-d", "-n", "w", "-P", "-F", "#{pane_id}", "sleep 1"]).stdout).trim().to_string();
        let terminal = Terminal::Tmux { socket: socket.to_string_lossy().into() };
        let running = sys.pane(&terminal, &pane);
        std::fs::rename(&socket, &aside).unwrap();
        let moved = sys.pane(&terminal, &pane);
        let stale = std::os::unix::net::UnixListener::bind(&socket).unwrap();
        drop(stale);
        let stale_socket = sys.pane(&terminal, &pane);
        let stale_err = String::from_utf8_lossy(&tmux(&["list-panes", "-a"]).stderr).trim().to_string();
        let live_aside = sys.pane(&Terminal::Tmux { socket: aside.to_string_lossy().into() }, &pane);
        std::fs::remove_file(&socket).unwrap();
        std::fs::rename(&aside, &socket).unwrap();
        let restored = sys.pane(&terminal, &pane);
        std::thread::sleep(std::time::Duration::from_millis(1500));
        let exited = sys.pane(&terminal, &pane);
        let Presence::Here(Some(pid)) = running else { panic!("no pane {pane}: {running:?}") };
        let wrong = sys.close_pane(&terminal, &pane, Some(pid + 1)).map(|_| sys.pane(&terminal, &pane));
        let closed = sys.close_pane(&terminal, &pane, Some(pid)).map(|_| sys.pane(&terminal, &pane));
        let server: u32 = String::from_utf8_lossy(&tmux(&["display-message", "-p", "#{pid}"]).stdout).trim().parse().unwrap();
        let _ = Command::new("kill").args(["-9", &server.to_string()]).status();
        std::thread::sleep(std::time::Duration::from_millis(300));
        let killed = sys.pane(&terminal, &pane);
        let _ = std::fs::remove_file(&socket);
        let removed = sys.pane(&terminal, &pane);
        println!("missing socket: {refused:?}\npane {pane} running: {running:?}\nsocket moved aside: {moved:?}\nstale socket at the path: {stale_socket:?} ({stale_err})\nthe live server on the moved socket: {live_aside:?}\nsocket put back: {restored:?}\nafter its command exited: {exited:?}\nclosed against pid {}: {wrong:?}\nclosed against pid {pid}: {closed:?}\nserver killed, socket left: {killed:?}\nsocket removed: {removed:?}", pid + 1);
        assert!(matches!(refused, Opened::Refused(ref e) if e.starts_with("error connecting to ")), "{refused:?}");
        assert_eq!(moved, Presence::Unknown);
        assert!(stale_err.starts_with("no server running on"), "{stale_err}");
        assert_eq!(stale_socket, Presence::Unknown);
        assert_eq!(live_aside, Presence::Here(Some(pid)));
        assert_eq!(restored, Presence::Here(Some(pid)));
        assert_eq!(exited, Presence::Exited(pid));
        assert_eq!(wrong, Ok(Presence::Exited(pid)));
        assert_eq!(closed, Ok(Presence::Gone));
        assert_eq!(killed, Presence::Unknown);
        assert_eq!(removed, Presence::Unknown);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
