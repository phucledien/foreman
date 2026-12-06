use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, channel};

#[derive(Clone, Debug, Default)]
pub struct Env {
    pub board_owner: String,
    pub board_owner_kind: String,
    pub board_number: String,
    pub board_repo: String,
    pub run_tickets_flags: String,
    pub rex_session: Option<String>,
    pub tmux: Option<String>,
    pub tmpdir: PathBuf,
    pub parent: HashMap<String, String>,
}

impl Env {
    pub fn from_process() -> Env {
        let parent: HashMap<String, String> = std::env::vars().collect();
        let var = |name: &str| parent.get(name).cloned().unwrap_or_default();
        Env {
            board_owner: var("BOARD_OWNER"),
            board_owner_kind: var("BOARD_OWNER_KIND"),
            board_number: var("BOARD_NUMBER"),
            board_repo: var("FOREMAN_BOARD_REPO"),
            run_tickets_flags: var("RUN_TICKETS_FLAGS"),
            rex_session: parent.get("REX_SESSION").cloned().filter(|s| !s.is_empty()),
            tmux: parent.get("TMUX").cloned().filter(|s| !s.is_empty()),
            tmpdir: PathBuf::from(if var("TMPDIR").is_empty() { "/tmp".into() } else { var("TMPDIR") }),
            parent,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Terminal {
    Rex { session: String },
    Tmux,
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
    Ended,
    NoDriver,
    Unknown,
}

pub type PaneResult = Result<Option<String>, String>;

pub trait Sys: Send + Sync {
    fn find_terminal(&self, env: &Env) -> Option<Terminal>;
    fn open_tab(&self, terminal: &Terminal, name: &str, dir: &Path, script: &str, env: &HashMap<String, String>, token: &str) -> Result<Receiver<PaneResult>, String>;
    fn pane_pid(&self, terminal: &Terminal, pane: &str) -> Option<u32>;
    fn pane_exists(&self, terminal: &Terminal, pane: &str) -> bool;
    fn close_pane(&self, terminal: &Terminal, pane: &str) -> Result<(), String>;
    fn start_time(&self, pid: u32) -> Option<String>;
    fn parent(&self, pid: u32) -> Option<u32>;
    fn loop_pids(&self) -> Vec<u32>;
    fn cwd(&self, pid: u32) -> Option<PathBuf>;
    fn handoff_ms(&self) -> u64;
    fn stop_ms(&self) -> u64;
}

pub fn block_of(v: &serde_json::Value) -> Option<String> {
    match v {
        serde_json::Value::Object(map) => {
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

static TOKEN: AtomicU64 = AtomicU64::new(0);

pub fn token() -> String {
    format!("{}-{}", std::process::id(), TOKEN.fetch_add(1, Ordering::Relaxed))
}

fn which(name: &str) -> Option<PathBuf> {
    let path = std::env::var("PATH").ok()?;
    path.split(':').filter(|d| !d.is_empty()).map(|d| Path::new(d).join(name)).find(|p| p.is_file())
}

fn fixed(name: &str, fallback: &str) -> PathBuf {
    which(name).unwrap_or_else(|| PathBuf::from(fallback))
}

pub struct RealSys {
    rex: Option<PathBuf>,
    tmux: Option<PathBuf>,
    ps: PathBuf,
    pgrep: PathBuf,
    lsof: PathBuf,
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
            handoff_ms: 10_000,
            stop_ms: 10_000,
        }
    }

    fn capture(&self, program: &Path, args: &[String], env: Option<&HashMap<String, String>>) -> Option<String> {
        let mut cmd = Command::new(program);
        cmd.args(args);
        if let Some(env) = env {
            cmd.env_clear();
            for (k, v) in env {
                cmd.env(k, v);
            }
        }
        let out = cmd.output().ok()?;
        out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
    }
}

impl Sys for RealSys {
    fn find_terminal(&self, env: &Env) -> Option<Terminal> {
        if let Some(session) = env.rex_session.clone() && self.rex.is_some() {
            return Some(Terminal::Rex { session });
        }
        if env.tmux.is_some() && self.tmux.is_some() {
            return Some(Terminal::Tmux);
        }
        None
    }

    fn open_tab(&self, terminal: &Terminal, name: &str, dir: &Path, script: &str, env: &HashMap<String, String>, _token: &str) -> Result<Receiver<PaneResult>, String> {
        let mut cmd;
        match terminal {
            Terminal::Rex { session } => {
                let rex = self.rex.as_ref().ok_or("no rex")?;
                cmd = Command::new(rex);
                cmd.args(["window", "new", "-s", session, name, "-c", &dir.to_string_lossy(), "--focus=false", "--json", "--", "bash", "-c", script]);
            }
            Terminal::Tmux => {
                let tmux = self.tmux.as_ref().ok_or("no tmux")?;
                cmd = Command::new(tmux);
                cmd.args(["new-window", "-d", "-n", name, "-c", &dir.to_string_lossy(), "-P", "-F", "#{pane_id}", "bash", "-c", script]);
            }
        }
        cmd.env_clear();
        for (k, v) in env {
            cmd.env(k, v);
        }
        cmd.stdin(std::process::Stdio::null()).stdout(std::process::Stdio::piped()).stderr(std::process::Stdio::piped());
        let child = cmd.spawn().map_err(|e| e.to_string())?;
        let rex = matches!(terminal, Terminal::Rex { .. });
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            let out = child.wait_with_output();
            let result = match out {
                Ok(out) if out.status.success() => {
                    let text = String::from_utf8_lossy(&out.stdout);
                    let id = if rex {
                        serde_json::from_str::<serde_json::Value>(&text).ok().and_then(|v| block_of(&v))
                    } else {
                        text.lines().find(|l| !l.trim().is_empty()).map(|l| l.trim().to_string())
                    };
                    Ok(id)
                }
                Ok(out) => Err(String::from_utf8_lossy(&out.stderr).trim().to_string()),
                Err(e) => Err(e.to_string()),
            };
            let _ = tx.send(result);
        });
        Ok(rx)
    }

    fn pane_pid(&self, terminal: &Terminal, pane: &str) -> Option<u32> {
        match terminal {
            Terminal::Rex { .. } => None,
            Terminal::Tmux => {
                let tmux = self.tmux.as_ref()?;
                let out = self.capture(tmux, &["display-message".into(), "-p".into(), "-t".into(), pane.into(), "#{pane_pid}".into()], None)?;
                out.trim().parse().ok()
            }
        }
    }

    fn pane_exists(&self, terminal: &Terminal, pane: &str) -> bool {
        match terminal {
            Terminal::Rex { session } => self.rex.as_ref().is_some_and(|rex| {
                self.capture(rex, &["block".into(), "inspect".into(), "-s".into(), session.clone(), pane.into(), "--json".into()], None).is_some()
            }),
            Terminal::Tmux => self.pane_pid(terminal, pane).is_some(),
        }
    }

    fn close_pane(&self, terminal: &Terminal, pane: &str) -> Result<(), String> {
        match terminal {
            Terminal::Rex { session } => {
                let rex = self.rex.as_ref().ok_or("no rex")?;
                let mut cmd = Command::new(rex);
                cmd.args(["block", "close", "-s", session, pane]);
                let out = cmd.output().map_err(|e| e.to_string())?;
                if out.status.success() { Ok(()) } else { Err(String::from_utf8_lossy(&out.stderr).trim().to_string()) }
            }
            Terminal::Tmux => {
                let tmux = self.tmux.as_ref().ok_or("no tmux")?;
                let mut cmd = Command::new(tmux);
                cmd.args(["kill-pane", "-t", pane]);
                let out = cmd.output().map_err(|e| e.to_string())?;
                if out.status.success() { Ok(()) } else { Err(String::from_utf8_lossy(&out.stderr).trim().to_string()) }
            }
        }
    }

    fn start_time(&self, pid: u32) -> Option<String> {
        self.capture(&self.ps, &["-o".into(), "lstart=".into(), "-p".into(), pid.to_string()], None).filter(|s| !s.is_empty())
    }

    fn parent(&self, pid: u32) -> Option<u32> {
        self.capture(&self.ps, &["-o".into(), "ppid=".into(), "-p".into(), pid.to_string()], None)?.trim().parse().ok()
    }

    fn loop_pids(&self) -> Vec<u32> {
        self.capture(&self.pgrep, &["-f".into(), "run-tickets/loop.py".into()], None)
            .map(|s| s.lines().filter_map(|l| l.trim().parse().ok()).collect())
            .unwrap_or_default()
    }

    fn cwd(&self, pid: u32) -> Option<PathBuf> {
        self.capture(&self.lsof, &["-a".into(), "-d".into(), "cwd".into(), "-p".into(), pid.to_string(), "-Fn".into()], None)
            .and_then(|s| s.lines().find_map(|l| l.strip_prefix('n').map(PathBuf::from)))
    }

    fn handoff_ms(&self) -> u64 {
        self.handoff_ms
    }

    fn stop_ms(&self) -> u64 {
        self.stop_ms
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
    pub close_fails: bool,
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
    pub handoff: std::sync::Mutex<std::time::Duration>,
    pub stop: std::sync::Mutex<std::time::Duration>,
}

#[cfg(test)]
impl FakeSys {
    pub fn new(terminal: Option<Terminal>) -> FakeSys {
        FakeSys {
            cfg: std::sync::Mutex::new(FakeConfig { terminal, pane: Some("block:1".into()), pane_delay: std::time::Duration::ZERO, pid: Some(4242), pid_delay: std::time::Duration::ZERO, run_script: false, server_env: HashMap::new(), open_err: None, close_fails: false }),
            procs: std::sync::Mutex::new(HashMap::new()),
            panes: std::sync::Mutex::new(HashMap::new()),
            calls: std::sync::Mutex::new(Vec::new()),
            closed: std::sync::Mutex::new(Vec::new()),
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
            let (tx, rx) = channel();
            let _ = tx.send(Err(e));
            return Ok(rx);
        }
        if cfg.run_script {
            let mut cmd = Command::new("bash");
            cmd.arg("-c").arg(script).env_clear();
            for (k, v) in &cfg.server_env {
                cmd.env(k, v);
            }
            cmd.stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
            cmd.spawn().map_err(|e| e.to_string())?;
        } else {
            if let Some(pid) = cfg.pid {
                let path = PathBuf::from(env.get("TMPDIR").cloned().unwrap_or_default()).join("foreman").join(format!("{token}.pid"));
                let delay = cfg.pid_delay;
                std::thread::spawn(move || {
                    std::thread::sleep(delay);
                    if let Some(dir) = path.parent() {
                        let _ = std::fs::create_dir_all(dir);
                    }
                    let _ = std::fs::write(path, format!("{pid}\n"));
                });
            }
        }
        if let (Some(pane), Some(pid)) = (cfg.pane.clone(), cfg.pid) {
            self.panes.lock().unwrap().insert(pane, pid);
        }
        let result = Ok(cfg.pane.clone());
        let delay = cfg.pane_delay;
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            std::thread::sleep(delay);
            let _ = tx.send(result);
        });
        Ok(rx)
    }

    fn pane_pid(&self, _terminal: &Terminal, pane: &str) -> Option<u32> {
        self.panes.lock().unwrap().get(pane).copied()
    }

    fn pane_exists(&self, _terminal: &Terminal, pane: &str) -> bool {
        self.panes.lock().unwrap().contains_key(pane)
    }

    fn close_pane(&self, _terminal: &Terminal, pane: &str) -> Result<(), String> {
        if self.cfg.lock().unwrap().close_fails {
            return Err("the terminal refused".into());
        }
        self.panes.lock().unwrap().remove(pane);
        self.closed.lock().unwrap().push(pane.into());
        Ok(())
    }

    fn start_time(&self, pid: u32) -> Option<String> {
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
}
