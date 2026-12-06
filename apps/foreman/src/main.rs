mod data;
mod session;
mod theme;
mod ui;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::mpsc::{Receiver, Sender, TryRecvError, channel};
use std::time::{Duration, Instant};

use ratatui::DefaultTerminal;
use ratatui::crossterm::event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers};

use data::Project;
use session::{DriverState, Env, Launch, Opened, Presence, StartFailure, Sys, Terminal};

pub const VIEWS: [&str; 4] = ["Overview", "Tickets", "Log", "Config"];

pub struct Starting {
    pub project: String,
    pub terminal: Terminal,
    pub reply: Option<session::PaneResult>,
    pub pid: Option<u32>,
    pub pid_path: PathBuf,
    pub token: String,
    pub config_source: String,
    pub rx: Receiver<session::PaneResult>,
    pub deadline: Instant,
    pub written_by: std::time::SystemTime,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Live {
    Open,
    Exited,
    Ended,
    Unknown,
}

pub struct App {
    pub projects: Vec<Project>,
    pub project: usize,
    pub view: usize,
    pub row: usize,
    pub log_up: usize,
    pub help: bool,
    pub message: String,
    pub draft: Option<data::Config>,
    pub input: Option<String>,
    pub pr_state: HashMap<String, HashMap<String, String>>,
    asked: HashMap<String, Vec<String>>,
    pub asking: HashMap<String, usize>,
    pub env: Env,
    pub sys: Arc<dyn Sys>,
    pub launch: Option<Launch>,
    pub start_failed: Option<StartFailure>,
    pub starting: Option<Starting>,
    pub pending_stop: bool,
    pub ours: Option<u32>,
    pub matched: Option<u32>,
    pub recorded: Option<Launch>,
    pub live: Option<Live>,
    tx: Sender<(String, HashMap<String, String>)>,
    rx: Receiver<(String, HashMap<String, String>)>,
}

pub fn settled(known: Option<&HashMap<String, String>>, t: &data::Ticket) -> bool {
    t.github_key().and_then(|k| known.and_then(|m| m.get(&k))).is_some_and(|s| s != "open")
}

pub fn settled_as(known: Option<&HashMap<String, String>>, t: &data::Ticket) -> Option<&'static str> {
    if t.phase == data::Phase::Merged || !settled(known, t) {
        return None;
    }
    let merged = t.github_key().and_then(|k| known.and_then(|m| m.get(&k))).is_some_and(|s| s == "merged");
    Some(if merged { "merged" } else { "closed" })
}

fn shell_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

fn dropped(key: &str) -> bool {
    key.starts_with("RUN_TICKETS_") || key.starts_with("BOARD_")
}

pub fn launch_script(pid_path: &Path, orchestrator: &Path, vars: &HashMap<String, String>) -> String {
    let mut keys: Vec<&String> = vars.keys().collect();
    keys.sort();
    let exports: String = keys.iter().map(|k| format!("export {k}={}; ", shell_quote(&vars[*k]))).collect();
    format!(
        "for v in $(compgen -e); do case $v in RUN_TICKETS_*|BOARD_*) unset \"$v\";; esac; done; {exports}printf '%s\\n' \"$$\" > {}; exec bash {} /run-tickets",
        shell_quote(&pid_path.to_string_lossy()),
        shell_quote(&orchestrator.to_string_lossy())
    )
}

fn absolute(path: &Path) -> PathBuf {
    std::path::absolute(path).unwrap_or_else(|_| path.to_path_buf())
}

fn read_pid(path: &Path, by: std::time::SystemTime) -> Option<u32> {
    use std::io::Read;
    let mut file = std::fs::File::open(path).ok()?;
    let mut text = String::new();
    file.read_to_string(&mut text).ok()?;
    if file.metadata().ok()?.modified().ok()? > by {
        return None;
    }
    let pid = text.trim().parse().ok()?;
    let _ = std::fs::remove_file(path);
    Some(pid)
}

fn holds(here: Presence, pid: u32) -> bool {
    here == Presence::Here(None) || here == Presence::Here(Some(pid))
}

fn config_source(repo: &Path, p: &Project) -> String {
    if let Some(own) = p.own_config() && own.exists() {
        return data::for_eyes(&own);
    }
    let kit = data::skill_dir(repo).join("agents.toml");
    if kit.exists() {
        return data::for_eyes(&kit);
    }
    "built-in defaults".into()
}

impl App {
    pub fn new(projects: Vec<Project>) -> App {
        App::with(projects, Env::from_process(), Arc::new(session::RealSys::new()))
    }

    pub fn with(projects: Vec<Project>, env: Env, sys: Arc<dyn Sys>) -> App {
        let (tx, rx) = channel();
        App {
            projects,
            project: 0,
            view: 0,
            row: 0,
            log_up: 0,
            help: false,
            message: String::new(),
            draft: None,
            input: None,
            pr_state: HashMap::new(),
            asked: HashMap::new(),
            asking: HashMap::new(),
            env,
            sys,
            launch: None,
            start_failed: None,
            starting: None,
            pending_stop: false,
            ours: None,
            matched: None,
            recorded: None,
            live: None,
            tx,
            rx,
        }
    }

    pub fn current(&self) -> Option<&Project> {
        self.projects.get(self.project)
    }

    pub fn waiting(&self) -> Vec<&data::Ticket> {
        let Some(p) = self.current() else { return Vec::new() };
        let known = self.pr_state.get(&p.name);
        p.tickets.iter().filter(|t| t.needs_owner() && !settled(known, t)).collect()
    }

    pub fn in_flight(&self) -> Vec<&data::Ticket> {
        let Some(p) = self.current() else { return Vec::new() };
        p.tickets.iter().filter(|t| t.phase != data::Phase::Merged && !t.needs_owner() && p.in_handles.contains(&t.id)).collect()
    }

    pub fn config(&self) -> Option<data::Config> {
        self.draft.clone().or_else(|| self.current().and_then(|p| p.config.clone()))
    }

    pub fn unsaved(&self) -> bool {
        self.draft.is_some() && self.draft != self.current().and_then(|p| p.config.clone())
    }

    pub fn driver_state(&self, p: &Project) -> DriverState {
        if self.starting.as_ref().is_some_and(|s| s.project == p.name) {
            return DriverState::Starting;
        }
        if let Some(l) = &self.launch && l.project == p.name {
            if let Some(pid) = self.ours {
                return DriverState::Ours(pid);
            }
            if let Some(pid) = p.driver_pid {
                return DriverState::Other(pid);
            }
            if self.live == Some(Live::Exited) {
                return DriverState::OrchestratorExited;
            }
            if self.live != Some(Live::Open) {
                return DriverState::OpenUnconfirmed;
            }
            return if l.ours_seen { DriverState::OpenDriverEnded } else { DriverState::OpenNoDriver };
        }
        if let Some(pid) = p.driver_pid {
            return DriverState::Other(pid);
        }
        if p.done {
            DriverState::Ended
        } else if p.repo.is_some() {
            DriverState::NoDriver
        } else {
            DriverState::Unknown
        }
    }

    pub fn config_line(&self, p: &Project) -> Option<String> {
        if let Some(l) = self.launch.as_ref().or(self.recorded.as_ref())
            && l.project == p.name
            && self.matched.is_some()
        {
            return Some(format!("The running loop reads: {}", l.config_source));
        }
        if self.starting.as_ref().is_some_and(|s| s.project == p.name) && p.driver_pid.is_some() {
            return Some("which file this driver reads is not known".into());
        }
        match self.driver_state(p) {
            DriverState::Ours(_) => self.launch.as_ref().map(|l| format!("The running loop reads: {}", l.config_source)),
            DriverState::Other(_) => Some("which file this driver reads is not known".into()),
            DriverState::OpenNoDriver => Some("starting: no driver yet".into()),
            DriverState::OpenDriverEnded => Some("the loop started here has ended".into()),
            _ => None,
        }
    }

    pub fn ours_driver(&self, l: &Launch) -> Option<u32> {
        if self.sys.start_time(l.pid).as_deref() != Some(l.start_time.as_str()) {
            return None;
        }
        for pid in self.sys.loop_pids() {
            let mut cur = Some(pid);
            for _ in 0..64 {
                let Some(at) = cur else { break };
                if at == l.pid {
                    return Some(pid);
                }
                cur = self.sys.parent(at);
            }
        }
        None
    }

    pub fn start_loop(&mut self) {
        if self.view != 0 {
            self.message = "S starts a loop from the Overview".into();
            return;
        }
        if self.current().is_none() {
            self.message = "no project to start".into();
            return;
        }
        self.retire();
        let Some(p) = self.current() else { return };
        let name = p.name.clone();
        let busy = self.starting.as_ref().map(|s| s.project.clone()).or_else(|| self.launch.as_ref().filter(|_| self.live != Some(Live::Exited)).map(|l| l.project.clone()));
        if let Some(other) = busy {
            self.message = if other == name { "the project is starting or open in this run".into() } else { format!("{other} is starting or open in this run, on the same board") };
            return;
        }
        if let Some(f) = &self.start_failed && f.held {
            self.message = if f.project == name { "start failed: cannot confirm the tab is gone".into() } else { format!("start failed for {}: cannot confirm the tab is gone", f.project) };
            return;
        }
        if let Some(pid) = p.repo.as_deref().and_then(|r| self.repo_driver(r)) {
            self.message = format!("a driver runs for this repo (pid {pid})");
            return;
        }
        if self.unsaved() {
            self.message = "the config is not saved: s saves it, u drops it".into();
            return;
        }
        let Some(repo) = p.repo.as_deref().map(absolute) else {
            self.message = "no repo found for this project, so no loop can start".into();
            return;
        };
        let orch = data::skill_dir(&repo).join("orchestrator.sh");
        if !orch.exists() {
            self.message = "no orchestrator.sh in this repo, so no loop can start".into();
            return;
        }
        let Some(terminal) = self.sys.find_terminal(&self.env) else {
            self.message = "no Rex and no tmux, so there is no tab to open".into();
            return;
        };
        if self.env.board_owner.is_empty() || self.env.board_owner == "your-login" {
            self.message = "the board is not set: BOARD_OWNER is empty or your-login".into();
            return;
        }
        let Some(slug) = p.github.clone() else {
            self.message = "no GitHub repo known for this project, so it is not the board's repo".into();
            return;
        };
        if slug != self.env.board_repo {
            self.message = format!("{slug} is not the board's repo (FOREMAN_BOARD_REPO)");
            return;
        }
        let (token, pid_path) = match session::reserve(&absolute(&self.env.tmpdir).join("foreman"), session::token) {
            Ok(r) => r,
            Err(e) => {
                self.start_failed = Some(StartFailure { project: name, held: false });
                self.message = format!("start failed: {e}");
                return;
            }
        };
        let vars = self.loop_vars(p, &terminal);
        let script = launch_script(&pid_path, &orch, &vars);
        let config_source = config_source(&repo, p);
        let child_env = self.child_env(&vars);
        let name_for_tab = format!("{name} orchestrator");
        let rx = match self.sys.open_tab(&terminal, &name_for_tab, &repo, &script, &child_env, &token) {
            Ok(rx) => rx,
            Err(e) => {
                let _ = std::fs::remove_file(&pid_path);
                self.start_failed = Some(StartFailure { project: name, held: false });
                self.message = format!("start failed: {e}");
                return;
            }
        };
        self.start_failed = None;
        let wait = Duration::from_millis(self.sys.handoff_ms());
        self.starting = Some(Starting {
            project: name,
            terminal,
            reply: None,
            pid: None,
            pid_path,
            token,
            config_source,
            rx,
            deadline: Instant::now() + wait,
            written_by: std::time::SystemTime::now() + wait,
        });
        self.message = "orchestrator starting".into();
    }

    pub fn poll_start(&mut self) {
        let sys = self.sys.clone();
        let Some(s) = self.starting.as_mut() else { return };
        if s.reply.is_none() {
            match s.rx.try_recv() {
                Ok(r) => s.reply = Some(r),
                Err(TryRecvError::Empty) => {}
                Err(TryRecvError::Disconnected) => s.reply = Some((Opened::Unknown("the terminal gave no reply".into()), Instant::now())),
            }
        }
        if s.pid.is_none() {
            s.pid = read_pid(&s.pid_path, s.written_by);
        }
        let now = Instant::now();
        let in_time = s.reply.as_ref().filter(|(_, at)| *at <= s.deadline).map(|(o, _)| o.clone());
        let verified = match (&in_time, s.pid) {
            (Some(Opened::Pane(pane)), Some(pid)) => sys.start_time(pid).filter(|t| !t.is_empty()).filter(|_| holds(sys.pane(&s.terminal, pane), pid)),
            _ => None,
        };
        let ready = verified.is_some() || matches!(in_time, Some(Opened::Unknown(_) | Opened::Refused(_)));
        if !ready && now < s.deadline {
            return;
        }
        let s = self.starting.take().unwrap();
        let _ = std::fs::remove_file(&s.pid_path);
        if let (Some(Opened::Pane(pane)), Some(pid), Some(start_time)) = (&in_time, s.pid, verified) {
            self.recorded = None;
            self.launch = Some(Launch { project: s.project.clone(), terminal: s.terminal, pane: pane.clone(), pid, start_time, config_source: s.config_source, ours_seen: false });
            self.message = format!("started the loop for {}", s.project);
            self.observe();
            return;
        }
        if let Some(Opened::Refused(e)) = &in_time {
            self.start_failed = Some(StartFailure { project: s.project.clone(), held: false });
            self.message = format!("start failed: {e}");
            return;
        }
        let held = match &in_time {
            Some(Opened::Pane(id)) => {
                let expect = s.pid.filter(|_| matches!(s.terminal, Terminal::Tmux { .. }));
                sys.close_pane(&s.terminal, id, expect).is_err() || self.settle(&s.terminal, id) != Presence::Gone
            }
            _ => true,
        };
        self.start_failed = Some(StartFailure { project: s.project.clone(), held });
        self.message = if held {
            "start failed: cannot confirm the tab is gone".into()
        } else if s.pid.is_none() {
            "start failed: no pid within 10 s, the tab is closed".into()
        } else {
            "start failed: no process confirmed, the tab is closed".into()
        };
    }

    fn settle(&self, terminal: &Terminal, pane: &str) -> Presence {
        let mut here = self.sys.pane(terminal, pane);
        for _ in 0..40 {
            if !matches!(here, Presence::Here(_) | Presence::Exited(_)) {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
            here = self.sys.pane(terminal, pane);
        }
        here
    }

    pub fn open_row(&mut self) {
        if self.view != 0 {
            self.message = "o opens a row from the Overview".into();
            return;
        }
        let Some(p) = self.current() else {
            self.message = "no project to open".into();
            return;
        };
        let waiting = self.waiting();
        let Some(t) = waiting.get(self.row) else {
            self.message = "o opens a row of Needs you".into();
            return;
        };
        let number = |n: &str| !n.is_empty() && n.chars().all(|c| c.is_ascii_digit());
        let path = if number(&t.pr) {
            format!("pull/{}", t.pr)
        } else if number(&t.issue) {
            format!("issues/{}", t.issue)
        } else {
            self.message = format!("no PR or issue known for {}", t.id);
            return;
        };
        let Some(slug) = p.github_now() else {
            self.message = format!("no GitHub repo known for {}", p.name);
            return;
        };
        let url = format!("https://github.com/{slug}/{path}");
        self.message = match self.sys.open_url(&url) {
            Ok(()) => format!("opened {url}"),
            Err(_) => format!("could not open {url}"),
        };
    }

    pub fn start_and_wait(&mut self) {
        self.start_loop();
        while self.starting.is_some() {
            self.poll_start();
            if self.starting.is_some() {
                std::thread::sleep(Duration::from_millis(10));
            }
        }
    }

    pub fn stop_requested(&mut self) {
        if self.view != 0 {
            self.message = "X stops a loop from the Overview".into();
            return;
        }
        let Some(p) = self.current() else {
            self.message = "no project to stop".into();
            return;
        };
        let name = p.name.clone();
        let Some(l) = &self.launch else {
            self.message = "cannot confirm the tab this app started: nothing stopped".into();
            return;
        };
        if l.project != name {
            self.message = "cannot confirm the tab this app started: nothing stopped".into();
            return;
        }
        self.pending_stop = true;
    }

    pub fn stop_confirmed(&mut self) {
        self.pending_stop = false;
        let Some(l) = self.launch.clone() else {
            self.message = "cannot confirm the tab this app started: nothing stopped".into();
            return;
        };
        match self.launch_state(&l) {
            Live::Open | Live::Exited => {}
            live => {
                if live == Live::Ended {
                    self.retire_launch();
                    self.ours = None;
                    self.matched = None;
                }
                self.message = "cannot confirm the tab this app started: nothing stopped".into();
                return;
            }
        }
        let noted = self.ours_driver(&l).map(|pid| (pid, self.sys.start_time(pid)));
        let tmux = matches!(l.terminal, Terminal::Tmux { .. });
        if let Err(e) = self.sys.close_pane(&l.terminal, &l.pane, tmux.then_some(l.pid)) {
            self.message = format!("could not close the tab: {e}");
            return;
        }
        let mut after = self.sys.pane(&l.terminal, &l.pane);
        for _ in 0..40 {
            let ours = match after {
                Presence::Here(None) => !tmux,
                Presence::Here(Some(pid)) | Presence::Exited(pid) => pid == l.pid,
                _ => false,
            };
            if !ours {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
            after = self.sys.pane(&l.terminal, &l.pane);
        }
        match after {
            Presence::Gone => {}
            Presence::Here(Some(pid)) | Presence::Exited(pid) if tmux && pid != l.pid => {
                self.retire_launch();
                self.ours = None;
                self.matched = None;
                self.message = "cannot confirm the tab this app started: nothing stopped".into();
                return;
            }
            Presence::Here(_) | Presence::Exited(_) => {
                self.message = "could not close the tab: it is still open".into();
                return;
            }
            Presence::Unknown => {
                self.message = "could not close the tab: the terminal did not say it is gone".into();
                return;
            }
        }
        self.retire_launch();
        self.ours = None;
        self.matched = None;
        if let Some((pid, Some(started))) = noted {
            let deadline = Instant::now() + Duration::from_millis(self.sys.stop_ms());
            loop {
                if self.sys.start_time(pid).as_deref() != Some(started.as_str()) {
                    break;
                }
                if Instant::now() >= deadline {
                    self.message = format!("driver pid {pid} still runs: stop it from a terminal");
                    return;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            self.message = "tab closed".into();
            return;
        }
        self.message = "tab closed; no driver of ours was seen".into();
    }

    pub fn launch_state(&self, l: &Launch) -> Live {
        let here = self.sys.pane(&l.terminal, &l.pane);
        match (&l.terminal, here) {
            (_, Presence::Gone) => Live::Ended,
            (Terminal::Tmux { .. }, Presence::Here(Some(pid)) | Presence::Exited(pid)) if pid != l.pid => Live::Ended,
            (Terminal::Tmux { .. }, Presence::Exited(_)) => Live::Exited,
            (_, Presence::Here(_)) if self.sys.start_time(l.pid).as_deref() == Some(l.start_time.as_str()) => Live::Open,
            (Terminal::Tmux { .. }, Presence::Unknown) if self.orchestrator_gone(l) => Live::Ended,
            _ => Live::Unknown,
        }
    }

    fn orchestrator_gone(&self, l: &Launch) -> bool {
        match self.sys.start_time(l.pid) {
            Some(t) => t != l.start_time,
            None => self.sys.start_time(std::process::id()).is_some(),
        }
    }

    pub fn retire(&mut self) {
        self.live = self.launch.as_ref().map(|l| self.launch_state(l));
        if self.live == Some(Live::Ended) {
            self.retire_launch();
            self.ours = None;
            self.matched = None;
            self.live = None;
        }
    }

    fn retire_launch(&mut self) {
        if let Some(l) = self.launch.take() {
            self.recorded = Some(l);
        }
    }

    pub fn observe(&mut self) {
        self.retire();
        self.matched = self.launch.as_ref().or(self.recorded.as_ref()).and_then(|l| self.ours_driver(l));
        self.ours = self.matched.filter(|_| self.live == Some(Live::Open));
        if self.matched.is_some()
            && let Some(l) = &mut self.launch
        {
            l.ours_seen = true;
        }
    }

    fn repo_driver(&self, repo: &Path) -> Option<u32> {
        session::repo_driver(&*self.sys, repo)
    }

    fn loop_vars(&self, p: &Project, terminal: &Terminal) -> HashMap<String, String> {
        let mut vars = HashMap::new();
        vars.insert("RUN_TICKETS_STATE_DIR".into(), absolute(&p.state_dir).to_string_lossy().into());
        if let Some(own) = p.own_config() && own.exists() {
            vars.insert("RUN_TICKETS_CONFIG".into(), absolute(&own).to_string_lossy().into());
        }
        for (key, value) in [("RUN_TICKETS_FLAGS", &self.env.run_tickets_flags), ("BOARD_OWNER", &self.env.board_owner), ("BOARD_OWNER_KIND", &self.env.board_owner_kind), ("BOARD_NUMBER", &self.env.board_number)] {
            if !value.is_empty() {
                vars.insert(key.into(), value.clone());
            }
        }
        if let Terminal::Rex { session, .. } = terminal {
            vars.insert("REX_SESSION".into(), session.clone());
        }
        vars
    }

    fn child_env(&self, vars: &HashMap<String, String>) -> HashMap<String, String> {
        let mut env: HashMap<String, String> = self.env.parent.iter().filter(|(k, _)| !dropped(k)).map(|(k, v)| (k.clone(), v.clone())).collect();
        env.insert("TMPDIR".into(), self.env.tmpdir.to_string_lossy().into());
        env.extend(vars.iter().map(|(k, v)| (k.clone(), v.clone())));
        env
    }

    fn on_input(&mut self, key: KeyEvent) {
        let Some(text) = self.input.as_mut() else { return };
        match key.code {
            KeyCode::Esc => self.input = None,
            KeyCode::Backspace => {
                text.pop();
            }
            KeyCode::Char(c) => text.push(c),
            KeyCode::Enter => {
                let typed = self.input.take().unwrap_or_default().trim().to_string();
                let Some(mut cfg) = self.config() else { return };
                if let Some(role) = cfg.roles.get_mut(self.row) {
                    role.model = typed;
                } else if data::compact_ok(&typed) {
                    cfg.compact_at = typed;
                } else {
                    self.message = format!("not taken: a token count of 100000 or more, or off, not {typed}");
                    return;
                }
                self.draft = Some(cfg);
            }
            _ => {}
        }
    }

    fn on_config_key(&mut self, key: KeyEvent) -> bool {
        if !matches!(key.code, KeyCode::Enter | KeyCode::Char(' ' | 'e' | 's' | 'u')) {
            return false;
        }
        let Some(mut cfg) = self.config().filter(|_| self.current().is_some_and(|p| p.editable)) else {
            self.message = "nothing to change here: this repo's loop does not read an agents.toml".into();
            return true;
        };
        let roles = cfg.roles.len();
        match key.code {
            KeyCode::Char('u') => {
                self.draft = None;
                self.message = "changes dropped".into();
            }
            KeyCode::Char('s') => match self.current().map(|p| p.save_config(&cfg)) {
                Some(Ok(path)) => {
                    self.draft = None;
                    if let Some(p) = self.projects.get_mut(self.project) {
                        p.refresh();
                    }
                    self.message = format!("saved your copy for {}; the repo is untouched", path.parent().and_then(|d| d.file_name()).map(|n| n.to_string_lossy().to_string()).unwrap_or_default());
                }
                Some(Err(e)) => self.message = format!("not saved: {e}"),
                None => {}
            },
            KeyCode::Char('e') if self.row < roles => self.input = Some(cfg.roles[self.row].model.clone()),
            KeyCode::Char('e') if self.row == roles + 1 => self.input = Some(cfg.compact_at.clone()),
            KeyCode::Enter | KeyCode::Char(' ') if self.row < roles => {
                let role = &mut cfg.roles[self.row];
                if role.name == "orchestrator" {
                    self.message = "the orchestrator runs on claude only".into();
                } else {
                    let at = data::HARNESSES.iter().position(|h| *h == role.harness).unwrap_or(0);
                    role.harness = data::HARNESSES[(at + 1) % data::HARNESSES.len()].to_string();
                    role.model.clear();
                    self.draft = Some(cfg);
                    self.message = "the model was cleared: each harness has its own model names, e sets one".into();
                }
            }
            KeyCode::Enter | KeyCode::Char(' ') if self.row == roles => {
                cfg.advisor = !cfg.advisor;
                self.draft = Some(cfg);
            }
            KeyCode::Enter | KeyCode::Char(' ') => {
                cfg.compact_at = if cfg.compact_at == "off" { "200000".into() } else { "off".into() };
                self.draft = Some(cfg);
            }
            _ => {}
        }
        true
    }

    fn refresh(&mut self) {
        for p in &mut self.projects {
            p.refresh();
        }
        self.observe();
        self.ask_github(false);
    }

    fn ask_github(&mut self, force: bool) {
        for p in &self.projects {
            let Some(slug) = p.slug.clone() else { continue };
            let known = self.pr_state.get(&p.name);
            let live: Vec<&data::Ticket> = p.tickets.iter().filter(|t| t.phase != data::Phase::Merged).collect();
            let all: Vec<String> = live.iter().filter_map(|t| t.github_key()).collect();
            if all.is_empty() || (!force && self.asked.get(&p.name) == Some(&all)) {
                continue;
            }
            self.asked.insert(p.name.clone(), all);
            let keys: Vec<String> = live.iter().filter_map(|t| t.github_key()).filter(|k| known.and_then(|m| m.get(k)).is_none_or(|s| s != "merged")).collect();
            if keys.is_empty() {
                continue;
            }
            for part in keys.chunks(keys.len().div_ceil(6)) {
                let (tx, sys, name, slug, part) = (self.tx.clone(), self.sys.clone(), p.name.clone(), slug.clone(), part.to_vec());
                *self.asking.entry(p.name.clone()).or_default() += 1;
                std::thread::spawn(move || {
                    let _ = tx.send((name, Project::check_open(sys.as_ref(), &slug, &part)));
                });
            }
        }
    }

    fn take_answers(&mut self) {
        while let Ok((name, found)) = self.rx.try_recv() {
            if let Some(n) = self.asking.get_mut(&name) {
                *n = n.saturating_sub(1);
            }
            self.pr_state.entry(name).or_default().extend(found);
        }
    }

    fn rows(&self) -> usize {
        match self.view {
            0 => self.waiting().len() + self.in_flight().len(),
            1 => self.current().map_or(0, |p| p.tickets.len()),
            3 => self.config().map_or(0, |c| c.roles.len() + 2),
            _ => 0,
        }
    }

    pub fn on_key(&mut self, key: KeyEvent) -> bool {
        if self.help {
            self.help = false;
            return true;
        }
        if self.pending_stop {
            match key.code {
                KeyCode::Char('y' | 'Y') => self.stop_confirmed(),
                KeyCode::Char('n' | 'N') | KeyCode::Esc => {
                    self.pending_stop = false;
                    self.message = "nothing stopped".into();
                }
                _ => {}
            }
            return true;
        }
        self.message.clear();
        if self.input.is_some() {
            self.on_input(key);
            return true;
        }
        if self.view == 3 && self.on_config_key(key) {
            return true;
        }
        if self.unsaved() && matches!(key.code, KeyCode::Char('q' | 'p') | KeyCode::Tab) {
            self.view = 3;
            self.message = "the config is not saved: s saves it, u drops it".into();
            return true;
        }
        match key.code {
            KeyCode::Char('q') => return false,
            KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => return false,
            KeyCode::Char('?') => self.help = true,
            KeyCode::Char('S') => self.start_loop(),
            KeyCode::Char('X') => self.stop_requested(),
            KeyCode::Char('o') => self.open_row(),
            KeyCode::Char(c @ '1'..='4') => self.set_view(c as usize - '1' as usize),
            KeyCode::Char('l') | KeyCode::Right => self.set_view((self.view + 1) % VIEWS.len()),
            KeyCode::Char('h') | KeyCode::Left => self.set_view((self.view + VIEWS.len() - 1) % VIEWS.len()),
            KeyCode::Tab | KeyCode::Char('p') if !self.projects.is_empty() => {
                self.project = (self.project + 1) % self.projects.len();
                self.row = 0;
                self.log_up = 0;
            }
            KeyCode::Char('j') | KeyCode::Down => {
                if self.view == 2 {
                    self.log_up = self.log_up.saturating_sub(1);
                } else if self.row + 1 < self.rows() {
                    self.row += 1;
                }
            }
            KeyCode::Char('k') | KeyCode::Up => {
                if self.view == 2 {
                    self.log_up += 1;
                } else {
                    self.row = self.row.saturating_sub(1);
                }
            }
            KeyCode::Char('g') => {
                if self.view == 2 {
                    self.log_up = usize::MAX / 2;
                } else {
                    self.row = 0;
                }
            }
            KeyCode::Char('G') => {
                if self.view == 2 {
                    self.log_up = 0;
                } else {
                    self.row = self.rows().saturating_sub(1);
                }
            }
            KeyCode::Char('r') => {
                self.refresh();
                self.ask_github(true);
                self.message = "read again, asking GitHub about the open PRs and issues".into();
            }
            _ => {}
        }
        true
    }

    fn set_view(&mut self, view: usize) {
        self.view = view;
        self.row = 0;
    }
}

fn main() {
    let mut state_root = PathBuf::from(std::env::var("TMPDIR").unwrap_or_else(|_| "/tmp".into()));
    let mut projects = PathBuf::from(std::env::var("HOME").unwrap_or_default()).join("Projects");
    let mut config_root = data::default_config_root();
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--state-root" => state_root = args.next().map(|a| absolute(Path::new(&a))).unwrap_or(state_root),
            "--projects" => projects = args.next().map(|a| absolute(Path::new(&a))).unwrap_or(projects),
            "--config-root" => config_root = args.next().map(|a| absolute(Path::new(&a))).unwrap_or(config_root),
            "--status" => {
                print_status(&data::discover(&state_root, &projects, &config_root));
                return;
            }
            "-h" | "--help" => {
                println!(
                    "foreman [--status] [--state-root DIR] [--projects DIR] [--config-root DIR]\n\n--status prints the overview as text and exits. Give it after the others.\n\nA view over the ticket loop. It lists every <name>-loop folder under --state-root\n(default $TMPDIR) that holds a loop.log, and pairs it with the repo\n--projects/<name> (default ~/Projects). It writes one file, and only when you save\nin the Config view: --config-root/<name>/agents.toml (default\n~/.config/foreman), your own copy of the repo's agents.toml. No repo is written.\nThe loop reads that copy when RUN_TICKETS_CONFIG names it. Press ? inside for the\nkeys."
                );
                return;
            }
            other => {
                eprintln!("foreman: unknown argument {other}");
                std::process::exit(2);
            }
        }
    }
    let mut app = App::new(data::discover(&state_root, &projects, &config_root));
    app.ask_github(true);
    let mut terminal = ratatui::init();
    let result = run(&mut terminal, &mut app);
    ratatui::restore();
    if let Err(e) = result {
        eprintln!("foreman: {e}");
        std::process::exit(1);
    }
}

fn print_status(projects: &[Project]) {
    for p in projects {
        let keys: Vec<String> = p.tickets.iter().filter(|t| t.needs_owner()).filter_map(|t| t.github_key()).collect();
        let known = p.slug.as_deref().map(|slug| Project::check_open(&session::RealSys::new(), slug, &keys));
        let waiting: Vec<&data::Ticket> = p.tickets.iter().filter(|t| t.needs_owner() && !settled(known.as_ref(), t)).collect();
        let flying = p.tickets.iter().filter(|t| t.phase != data::Phase::Merged && !t.needs_owner() && p.in_handles.contains(&t.id)).count();
        let driver = p.driver_pid.map_or("no driver".to_string(), |pid| format!("driver pid {pid}"));
        println!("{}: {} need you, {} in flight, {}{}", p.name, waiting.len(), flying, driver, if known.is_none() { " (not checked against GitHub)" } else { "" });
        for t in waiting {
            let pr = if t.pr.is_empty() { "-".to_string() } else { format!("#{}", t.pr) };
            println!("  {} pr {} {}: {}", t.id, pr, t.phase.label(), t.why);
        }
    }
}

fn run(terminal: &mut DefaultTerminal, app: &mut App) -> std::io::Result<()> {
    let mut read_at = Instant::now();
    let mut asked_at = Instant::now();
    loop {
        app.poll_start();
        app.take_answers();
        terminal.draw(|f| ui::draw(f, app))?;
        if event::poll(Duration::from_millis(400))? {
            if let Event::Key(key) = event::read()? {
                if key.kind == KeyEventKind::Press && !app.on_key(key) {
                    return Ok(());
                }
            }
        }
        if read_at.elapsed() > Duration::from_secs(3) {
            app.refresh();
            read_at = Instant::now();
        }
        if asked_at.elapsed() > Duration::from_secs(90) {
            app.ask_github(true);
            asked_at = Instant::now();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{FakeSys, Terminal as Term};

    fn rex() -> Term {
        Term::Rex { server: None, session: "s".into() }
    }

    fn tmux_term() -> Term {
        Term::Tmux { socket: "/tmp/foreman-test.sock".into() }
    }

    fn starting_for(dir: &Path) -> Starting {
        Starting { project: "demo".into(), terminal: rex(), reply: None, pid: None, pid_path: dir.join("tmp/x.pid"), token: "x".into(), config_source: "built-in defaults".into(), rx: channel().1, deadline: Instant::now(), written_by: std::time::SystemTime::now() }
    }
    use ratatui::Terminal;
    use ratatui::backend::TestBackend;

    fn sample() -> App {
        let log = "22:50:58 started TK-132 #363 on feat/paywall (rex:block:1)
01:28:40 TK-132 review 1 (pr 365)
01:49:40 OWNER MERGE TK-132 pr 365 (docs/specs/SPEC-016.md)
02:00:00 started TK-140 #370 on fix/deck (rex:block:2)
02:30:00 TK-140 review 2 (pr 371)
02:40:00 MERGED TK-139 pr 369";
        let lines: Vec<String> = log.lines().map(str::to_string).collect();
        let (tickets, done) = data::parse_log(&lines);
        let config = data::parse_config("[roles.reviewer]\nharness = \"codex\"\nmodel = \"gpt-6.2-sol\"\n").ok();
        let p = Project { name: "demo".into(), log: lines, tickets, done, in_handles: vec!["TK-140".into()], config, ..Default::default() };
        App::new(vec![p])
    }

    fn screen(app: &mut App) -> String {
        let mut t = Terminal::new(TestBackend::new(110, 30)).unwrap();
        t.draw(|f| ui::draw(f, app)).unwrap();
        let b = t.backend().buffer().clone();
        (0..b.area.height).map(|y| (0..b.area.width).map(|x| b[(x, y)].symbol().to_string()).collect::<String>()).collect::<Vec<_>>().join("\n")
    }

    #[test]
    fn overview_leads_with_what_waits_on_the_owner() {
        let mut app = sample();
        let s = screen(&mut app);
        assert!(s.contains("Needs you (1)"), "{s}");
        assert!(s.contains("TK-132") && s.contains("waits for your merge"));
        assert!(s.contains("In flight (1)") && s.contains("review round 2"));
        assert!(s.contains("demo"));
    }

    #[test]
    fn a_pr_github_says_is_merged_stops_waiting() {
        let mut app = sample();
        app.pr_state.entry("demo".into()).or_default().insert("365".into(), "merged".into());
        assert!(app.waiting().is_empty());
        assert!(screen(&mut app).contains("Needs you (0)"));
    }

    #[test]
    fn every_view_draws_and_keys_move() {
        let mut app = sample();
        for (key, want) in [('2', "TK-139"), ('3', "OWNER MERGE TK-132"), ('4', "gpt-6.2-sol")] {
            assert!(app.on_key(KeyEvent::new(KeyCode::Char(key), KeyModifiers::NONE)));
            let s = screen(&mut app);
            assert!(s.contains(want), "view {key} lacks {want}:\n{s}");
        }
        app.on_key(KeyEvent::new(KeyCode::Char('?'), KeyModifiers::NONE));
        assert!(screen(&mut app).contains("Keys"));
        app.on_key(KeyEvent::new(KeyCode::Esc, KeyModifiers::NONE));
        assert!(!app.on_key(KeyEvent::new(KeyCode::Char('q'), KeyModifiers::NONE)));
    }

    fn press(app: &mut App, keys: &str) {
        for c in keys.chars() {
            let code = match c {
                '\n' => KeyCode::Enter,
                '<' => KeyCode::Backspace,
                c => KeyCode::Char(c),
            };
            assert!(app.on_key(KeyEvent::new(code, KeyModifiers::NONE)));
        }
    }

    fn repo(tag: &str, loader: bool) -> (std::path::PathBuf, App) {
        let dir = std::env::temp_dir().join(format!("foreman-test-{}-{tag}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let skill = dir.join(data::SKILL);
        std::fs::create_dir_all(&skill).unwrap();
        if loader {
            std::fs::write(skill.join("agents.py"), "").unwrap();
        }
        std::fs::write(skill.join("agents.toml"), "# mine\n[roles.reviewer]\nharness = \"claude\"\nmodel = \"claude-opus-5-5\"\n").unwrap();
        let mut p = Project { name: "demo".into(), repo: Some(dir.clone()), config_root: dir.join("mine"), ..Default::default() };
        p.refresh();
        (dir, App::new(vec![p]))
    }

    #[test]
    fn the_config_view_changes_a_role_and_saves_it() {
        let (dir, mut app) = repo("save", true);
        let in_repo = dir.join(data::SKILL).join("agents.toml");
        let before = std::fs::read_to_string(&in_repo).unwrap();
        let file = dir.join("mine").join("demo").join("agents.toml");
        press(&mut app, "4 ");
        assert!(screen(&mut app).contains("the repo's agents.toml"));
        assert!(app.message.contains("orchestrator") && !app.unsaved());
        press(&mut app, "jj  ");
        assert!(app.unsaved());
        let s = screen(&mut app);
        assert!(s.contains("opencode") && s.contains("not saved"), "{s}");
        press(&mut app, "eqx<\n");
        assert_eq!(app.config().unwrap().roles[2].model, "q");
        press(&mut app, "q");
        assert!(app.message.contains("not saved"));
        press(&mut app, "jjeoff\n");
        assert_eq!(app.config().unwrap().compact_at, "200000");
        assert!(app.message.contains("not taken"));
        press(&mut app, "e<<<<<<120000\nk s");
        assert!(app.message.starts_with("saved"), "{}", app.message);
        assert!(!app.unsaved());
        let text = std::fs::read_to_string(&file).unwrap();
        assert!(text.starts_with("# mine\n[roles.reviewer]\nharness = \"opencode\"\nmodel = \"q\"\n"), "{text}");
        assert!(text.contains("advisor = true\ncompact_at = 120000"), "{text}");
        assert_eq!(std::fs::read_to_string(&in_repo).unwrap(), before);
        assert_eq!(app.config().unwrap().roles[2].harness, "opencode");
        let s = screen(&mut app);
        assert!(s.contains("your own file") && s.contains("RUN_TICKETS_CONFIG="), "{s}");
        press(&mut app, "k s");
        let text = std::fs::read_to_string(&file).unwrap();
        assert!(text.starts_with("# mine\n[roles.reviewer]\nharness = \"claude\"\n"), "{text}");
        assert!(text.contains("advisor = true\ncompact_at = 120000"), "{text}");
        assert_eq!(std::fs::read_to_string(&in_repo).unwrap(), before);
        press(&mut app, "kk u");
        assert!(!app.unsaved());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_repo_whose_loop_reads_no_config_is_not_written() {
        let (dir, mut app) = repo("ro", false);
        let file = dir.join(data::SKILL).join("agents.toml");
        let before = std::fs::read_to_string(&file).unwrap();
        press(&mut app, "4jj s");
        assert!(app.message.contains("nothing to change"), "{}", app.message);
        assert!(!app.unsaved());
        assert_eq!(std::fs::read_to_string(&file).unwrap(), before);
        assert!(!dir.join("mine").exists());
        assert!(screen(&mut app).contains("no agents.py"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn no_project_is_said_plainly() {
        let mut app = App::new(Vec::new());
        assert!(screen(&mut app).contains("No ticket loop has run"));
    }

    fn temp(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("foreman-tk1-{}-{tag}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn test_env(dir: &Path) -> session::Env {
        session::Env {
            board_owner: "acme".into(),
            board_owner_kind: "users".into(),
            board_number: "1".into(),
            board_repo: "acme/demo".into(),
            run_tickets_flags: "--flag-a".into(),
            rex_session: Some("s".into()),
            rex_block: None,
            rex_server: None,
            tmux: None,
            tmpdir: dir.join("tmp"),
            parent: HashMap::from([
                ("PATH".to_string(), std::env::var("PATH").unwrap_or_default()),
                ("HOME".to_string(), dir.join("home").to_string_lossy().into()),
                ("BOARD_JSON".to_string(), "stale.json".to_string()),
                ("RUN_TICKETS_CONFIG".to_string(), "/stale/agents.toml".to_string()),
                ("RUN_TICKETS_MODEL".to_string(), "stale-model".to_string()),
            ]),
        }
    }

    fn repo_project(dir: &Path, name: &str) -> Project {
        let repo = dir.join("projects").join(name);
        let skill = repo.join(data::SKILL);
        std::fs::create_dir_all(&skill).unwrap();
        std::fs::write(skill.join("orchestrator.sh"), "#!/bin/bash\nexit 0\n").unwrap();
        let state = dir.join("tmp").join(format!("{name}-loop"));
        std::fs::create_dir_all(&state).unwrap();
        std::fs::write(state.join("loop.log"), "").unwrap();
        Project { name: name.into(), state_dir: state, repo: Some(repo), slug: Some("acme/demo".into()), github: Some("acme/demo".into()), config_root: dir.join("config"), ..Default::default() }
    }

    fn scenario(tag: &str) -> (PathBuf, Project, session::Env, Arc<FakeSys>) {
        let dir = temp(tag);
        let p = repo_project(&dir, "demo");
        let env = test_env(&dir);
        let sys = Arc::new(FakeSys::new(Some(rex())));
        (dir, p, env, sys)
    }

    fn launch_for(p: &Project) -> session::Launch {
        session::Launch { project: p.name.clone(), terminal: rex(), pane: "block:1".into(), pid: 4242, start_time: "Mon Jan  1 00:00:00 2026".into(), config_source: "built-in defaults".into(), ours_seen: false }
    }

    fn press_key(app: &mut App, code: KeyCode) {
        assert!(app.on_key(KeyEvent::new(code, KeyModifiers::NONE)));
    }

    #[test]
    fn start_opens_one_tab_with_only_the_allowed_environment() {
        let (dir, p, env, sys) = scenario("start-env");
        let state = p.state_dir.to_string_lossy().to_string();
        let repo = p.repo.clone().unwrap();
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.launch.is_some(), "{}", app.message);
        let calls = sys.calls.lock().unwrap();
        assert_eq!(calls.len(), 1);
        assert_eq!(calls[0].name, "demo orchestrator");
        assert_eq!(calls[0].dir, repo);
        let e = &calls[0].env;
        assert_eq!(e.get("RUN_TICKETS_STATE_DIR").map(String::as_str), Some(state.as_str()));
        assert_eq!(e.get("BOARD_OWNER").map(String::as_str), Some("acme"));
        assert_eq!(e.get("BOARD_OWNER_KIND").map(String::as_str), Some("users"));
        assert_eq!(e.get("BOARD_NUMBER").map(String::as_str), Some("1"));
        assert_eq!(e.get("REX_SESSION").map(String::as_str), Some("s"));
        assert_eq!(e.get("RUN_TICKETS_FLAGS").map(String::as_str), Some("--flag-a"));
        assert!(!e.contains_key("RUN_TICKETS_CONFIG"));
        assert!(!e.contains_key("RUN_TICKETS_MODEL"));
        assert!(!e.contains_key("BOARD_JSON"));
        assert_eq!(e.get("HOME"), app.env.parent.get("HOME"));
        let script = &calls[0].script;
        assert!(script.contains("RUN_TICKETS_*|BOARD_*) unset"), "{script}");
        assert!(script.contains("export BOARD_OWNER='acme'; ") && script.contains("export REX_SESSION='s'; "), "{script}");
        assert!(!script.contains("stale"), "{script}");
        for key in e.keys() {
            if key.starts_with("RUN_TICKETS_") {
                assert!(matches!(key.as_str(), "RUN_TICKETS_STATE_DIR" | "RUN_TICKETS_FLAGS"), "leaked {key}");
            }
        }
        assert!(calls[0].script.contains("exec bash") && calls[0].script.contains("/run-tickets"));
        assert!(calls[0].script.contains(&format!("{}.pid", calls[0].token)));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn start_passes_the_owner_copy_only_when_it_exists() {
        let (dir, p, env, sys) = scenario("start-copy");
        let own = p.own_config().unwrap();
        std::fs::create_dir_all(own.parent().unwrap()).unwrap();
        std::fs::write(&own, "[roles.orchestrator]\nharness = \"claude\"\nmodel = \"copy-model\"\n").unwrap();
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        let calls = sys.calls.lock().unwrap();
        assert_eq!(calls[0].env.get("RUN_TICKETS_CONFIG").map(String::as_str), Some(own.to_string_lossy().as_ref()));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn start_passes_an_organization_board_kind() {
        let (dir, p, mut env, sys) = scenario("start-orgs");
        env.board_owner_kind = "orgs".into();
        env.board_owner = "acme".into();
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        let calls = sys.calls.lock().unwrap();
        assert_eq!(calls[0].env.get("BOARD_OWNER_KIND").map(String::as_str), Some("orgs"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    type Mutate = Box<dyn Fn(&mut Project, &mut session::Env, &mut App, &Arc<FakeSys>)>;

    fn refusal_cases() -> Vec<(&'static str, Mutate, &'static str)> {
        vec![
            ("open", Box::new(|p, _, app, sys| {
                app.launch = Some(launch_for(p));
                sys.panes.lock().unwrap().insert("block:1".into(), 4242);
            }), "starting or open"),
            ("driver", Box::new(|p, _, _, sys| sys.add_proc(9, None, "x", p.repo.clone(), true)), "driver runs"),
            ("unsaved", Box::new(|_, _, app, _| app.draft = Some(data::Config { compact_at: "off".into(), ..data::Config::default() })), "not saved"),
            ("no-repo", Box::new(|p, _, _, _| p.repo = None), "no repo"),
            ("no-orchestrator", Box::new(|p, _, _, _| { std::fs::remove_file(p.repo.as_ref().unwrap().join(data::SKILL).join("orchestrator.sh")).unwrap(); }), "no orchestrator.sh"),
            ("no-terminal", Box::new(|_, _, _, sys| sys.cfg.lock().unwrap().terminal = None), "no Rex and no tmux"),
            ("board-empty", Box::new(|_, env, _, _| env.board_owner.clear()), "board is not set"),
            ("board-placeholder", Box::new(|_, env, _, _| env.board_owner = "your-login".into()), "board is not set"),
            ("not-bound", Box::new(|_, env, _, _| env.board_repo = "acme/other".into()), "not the board's repo"),
            ("no-slug", Box::new(|p, _, _, _| p.github = None), "no GitHub repo known"),
        ]
    }

    #[test]
    fn start_refuses_each_condition_and_opens_nothing() {
        for (tag, mutate, want) in refusal_cases() {
            let (dir, mut p, mut env, sys) = scenario(&format!("refuse-{tag}"));
            let mut app = App::with(Vec::new(), env.clone(), sys.clone());
            mutate(&mut p, &mut env, &mut app, &sys);
            app.projects.push(p);
            app.env = env;
            app.start_loop();
            assert!(app.message.contains(want), "{tag}: {} lacks {want}", app.message);
            assert!(sys.calls.lock().unwrap().is_empty(), "{tag} opened a tab");
            assert!(app.starting.is_none(), "{tag} reserved");
            let _ = std::fs::remove_dir_all(&dir);
        }
    }

    #[test]
    fn a_second_start_before_handoff_is_refused() {
        let (dir, p, env, sys) = scenario("second-start");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pane_delay = Duration::from_millis(40);
            cfg.pid_delay = Duration::from_millis(40);
        }
        *sys.handoff.lock().unwrap() = Duration::from_millis(400);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_loop();
        assert!(app.starting.is_some());
        app.start_loop();
        assert!(app.message.contains("starting or open"), "{}", app.message);
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        while app.starting.is_some() {
            app.poll_start();
        }
        assert!(app.launch.is_some(), "{}", app.message);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_pid_file_is_read_once_and_the_start_time_is_kept() {
        let (dir, p, env, sys) = scenario("pid-once");
        sys.add_proc(4242, None, "Mon Jan  1 00:00:00 2026", None, false);
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pid_delay = Duration::from_millis(20);
        }
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        let launch = app.launch.as_ref().unwrap();
        assert_eq!(launch.pid, 4242);
        assert_eq!(launch.start_time, "Mon Jan  1 00:00:00 2026");
        let token = sys.calls.lock().unwrap()[0].token.clone();
        assert!(!dir.join("tmp/foreman").join(format!("{token}.pid")).exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_the_terminal_refused_is_allowed_again() {
        let (dir, p, env, sys) = scenario("retry-no-pane");
        sys.cfg.lock().unwrap().open_err = Some("no such session".into());
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.start_failed.as_ref().is_some_and(|f| !f.held), "{}", app.message);
        assert_eq!(app.message, "start failed: no such session");
        assert!(sys.closed.lock().unwrap().is_empty());
        sys.cfg.lock().unwrap().open_err = None;
        sys.cfg.lock().unwrap().pane = Some("block:2".into());
        app.start_and_wait();
        assert_eq!(sys.calls.lock().unwrap().len(), 2);
        assert!(app.launch.is_some(), "{}", app.message);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_whose_pane_the_app_closed_is_allowed_again() {
        let (dir, p, env, sys) = scenario("retry-pane-gone");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pane = Some("block:9".into());
            cfg.pid = None;
        }
        sys.panes.lock().unwrap().insert("block:9".into(), 0);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.start_failed.as_ref().is_some_and(|f| !f.held), "{}", app.message);
        assert_eq!(sys.closed.lock().unwrap().as_slice(), ["block:9"]);
        assert!(!sys.panes.lock().unwrap().contains_key("block:9"));
        sys.cfg.lock().unwrap().pane = Some("block:2".into());
        sys.cfg.lock().unwrap().pid = Some(7);
        app.start_and_wait();
        assert_eq!(sys.calls.lock().unwrap().len(), 2);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_with_no_pane_id_is_held() {
        let (dir, p, env, sys) = scenario("retry-no-pane-id");
        sys.cfg.lock().unwrap().pane = None;
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        app.start_loop();
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_failed_cleanup_holds_the_reservation() {
        let (dir, p, env, sys) = scenario("retry-pane-stays");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pane = Some("block:9".into());
            cfg.pid = None;
            cfg.close_fails = true;
        }
        sys.panes.lock().unwrap().insert("block:9".into(), 0);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        app.start_loop();
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_late_pane_id_holds_the_reservation() {
        let (dir, p, env, sys) = scenario("late-pane");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pane_delay = Duration::from_millis(500);
            cfg.pid = None;
        }
        *sys.handoff.lock().unwrap() = Duration::from_millis(80);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        app.start_loop();
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_old_token_file_is_not_read() {
        let (dir, p, env, sys) = scenario("old-token");
        let stale = dir.join("tmp/foreman/1-0.pid");
        std::fs::create_dir_all(stale.parent().unwrap()).unwrap();
        std::fs::write(&stale, "999\n").unwrap();
        sys.add_proc(4242, None, "Mon Jan  1 00:00:00 2026", None, false);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert_eq!(app.launch.as_ref().map(|l| l.pid), Some(4242), "{}", app.message);
        assert!(stale.exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_inconclusive_reply_holds_the_reservation() {
        let (dir, p, env, sys) = scenario("reply-unknown");
        sys.cfg.lock().unwrap().reply = Some("the terminal ended with exit status: 1".into());
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert!(sys.closed.lock().unwrap().is_empty());
        app.start_loop();
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_inconclusive_cleanup_query_holds_the_reservation() {
        let (dir, p, env, sys) = scenario("cleanup-unknown");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pane = Some("block:9".into());
            cfg.pid = None;
            cfg.presence = Some(Presence::Unknown);
        }
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert_eq!(sys.closed.lock().unwrap().as_slice(), ["block:9"]);
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        app.start_loop();
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_late_pane_id_queued_before_the_next_poll_holds_the_reservation() {
        let (dir, p, env, sys) = scenario("late-queued");
        sys.cfg.lock().unwrap().pane_delay = Duration::from_millis(80);
        *sys.handoff.lock().unwrap() = Duration::from_millis(30);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_loop();
        std::thread::sleep(Duration::from_millis(250));
        app.poll_start();
        assert!(app.starting.is_none());
        assert!(app.launch.is_none(), "a late pane id was taken");
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        assert!(sys.closed.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_pid_written_after_the_deadline_is_not_taken() {
        let (dir, p, env, sys) = scenario("late-pid");
        sys.cfg.lock().unwrap().pid_delay = Duration::from_millis(120);
        *sys.handoff.lock().unwrap() = Duration::from_millis(40);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_loop();
        std::thread::sleep(Duration::from_millis(300));
        app.poll_start();
        assert!(app.launch.is_none(), "a late pid was taken");
        assert_eq!(app.message, "start failed: no pid within 10 s, the tab is closed");
        assert!(app.start_failed.as_ref().is_some_and(|f| !f.held));
        assert_eq!(sys.closed.lock().unwrap().as_slice(), ["block:1"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_does_not_close_a_pane_replaced_after_the_check() {
        let (dir, mut app, sys) = stop_app("stop-replaced-late", tmux_term());
        sys.cfg.lock().unwrap().replace_on_close = Some(9999);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(sys.closed.lock().unwrap().is_empty());
        assert_eq!(sys.panes.lock().unwrap().get("%1"), Some(&9999));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_tab_closed_by_hand_is_retired_and_start_runs_again() {
        let (dir, mut app, sys) = stop_app("closed-by-hand", rex());
        sys.panes.lock().unwrap().remove("block:1");
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "orchestrator starting");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_loop_whose_process_ended_is_retired_on_refresh() {
        let (dir, mut app, sys) = stop_app("process-ended", tmux_term());
        sys.panes.lock().unwrap().remove("%1");
        sys.procs.lock().unwrap().remove(&4242);
        press_key(&mut app, KeyCode::Char('r'));
        assert!(app.launch.is_none());
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::NoDriver);
        press_key(&mut app, KeyCode::Char('X'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_launch_the_terminal_cannot_place_stays_held() {
        let (dir, mut app, sys) = stop_app("place-unknown", rex());
        sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "the project is starting or open in this run");
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(app.launch.is_some());
        assert!(sys.calls.lock().unwrap().is_empty() && sys.closed.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn start_checks_the_repo_driver_now_and_not_the_last_refresh() {
        let (dir, mut p, env, sys) = scenario("fresh-driver");
        p.driver_pid = Some(77);
        sys.add_proc(10, None, "x", Some(dir.join("elsewhere")), true);
        let repo = p.repo.clone().unwrap();
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_loop();
        assert_eq!(app.message, "orchestrator starting");
        app.starting = None;
        sys.add_proc(11, None, "x", Some(repo), true);
        app.start_loop();
        assert_eq!(app.message, "a driver runs for this repo (pid 11)");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_driver_seen_by_a_refresh_is_recorded() {
        let (dir, mut app, sys) = stop_app("seen", rex());
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        press_key(&mut app, KeyCode::Char('r'));
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Ours(5000));
        assert!(app.launch.as_ref().unwrap().ours_seen);
        sys.procs.lock().unwrap().remove(&5000);
        press_key(&mut app, KeyCode::Char('r'));
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::OpenDriverEnded);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn start_resolves_relative_roots_against_the_working_directory() {
        let (dir, mut p, env, sys) = scenario("relative");
        let cwd = std::env::current_dir().unwrap();
        let up = "../".repeat(cwd.components().count() - 1);
        let rel = |path: &Path| PathBuf::from(format!("{up}{}", path.to_string_lossy().trim_start_matches('/')));
        let repo = p.repo.clone().unwrap();
        p.repo = Some(rel(&repo));
        p.state_dir = rel(&p.state_dir);
        p.config_root = rel(&p.config_root);
        let own = p.own_config().unwrap();
        std::fs::create_dir_all(own.parent().unwrap()).unwrap();
        std::fs::write(&own, "").unwrap();
        assert!(p.repo.as_ref().unwrap().is_relative());
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        let calls = sys.calls.lock().unwrap();
        assert!(calls[0].dir.is_absolute(), "{}", calls[0].dir.display());
        assert_eq!(calls[0].dir.canonicalize().unwrap(), repo.canonicalize().unwrap());
        for key in ["RUN_TICKETS_STATE_DIR", "RUN_TICKETS_CONFIG"] {
            assert!(calls[0].env.get(key).is_some_and(|v| v.starts_with('/')), "{key}: {:?}", calls[0].env.get(key));
        }
        assert!(calls[0].script.contains(&format!("exec bash '{}/", calls[0].dir.display())), "{}", calls[0].script);
        drop(calls);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_second_project_on_the_same_board_cannot_take_the_slot() {
        let (dir, p, env, sys) = scenario("same-board");
        let twin = repo_project(&dir, "twin");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.pane_delay = Duration::from_millis(40);
        }
        *sys.handoff.lock().unwrap() = Duration::from_millis(400);
        let mut app = App::with(vec![p, twin], env, sys.clone());
        press_key(&mut app, KeyCode::Char('S'));
        assert!(app.starting.is_some());
        press_key(&mut app, KeyCode::Tab);
        assert_eq!(app.current().unwrap().name, "twin");
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "demo is starting or open in this run, on the same board");
        while app.starting.is_some() {
            app.poll_start();
        }
        assert_eq!(app.launch.as_ref().map(|l| l.project.as_str()), Some("demo"));
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "demo is starting or open in this run, on the same board");
        assert_eq!(app.launch.as_ref().map(|l| l.project.as_str()), Some("demo"));
        app.launch = None;
        app.start_failed = Some(StartFailure { project: "demo".into(), held: true });
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "start failed for demo: cannot confirm the tab is gone");
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn two_repos_with_the_same_issue_number_keep_apart() {
        let dir = temp("same-number");
        let lines: Vec<String> = ["22:50:58 started TK-7 #7 on feat/x (rex:block:1)", "01:49:40 OWNER MERGE TK-7 pr 9 (docs/specs/x.md)"].iter().map(|l| l.to_string()).collect();
        let (tickets, _) = data::parse_log(&lines);
        let mut one = repo_project(&dir, "one");
        let mut two = repo_project(&dir, "two");
        for (p, slug) in [(&mut one, "acme/one"), (&mut two, "acme/two")] {
            p.slug = Some(slug.into());
            p.github = Some(slug.into());
            p.log = lines.clone();
            p.tickets = tickets.clone();
        }
        let sys = Arc::new(FakeSys::new(Some(rex())));
        let mut env = test_env(&dir);
        env.board_repo = "acme/one".into();
        let mut app = App::with(vec![one, two], env, sys.clone());
        app.pr_state.entry("one".into()).or_default().insert("9".into(), "merged".into());
        app.pr_state.entry("two".into()).or_default().insert("9".into(), "open".into());
        assert!(app.waiting().is_empty());
        press_key(&mut app, KeyCode::Tab);
        assert_eq!(app.waiting().len(), 1);
        assert!(screen(&mut app).contains("Needs you (1)"));
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "acme/two is not the board's repo (FOREMAN_BOARD_REPO)");
        press_key(&mut app, KeyCode::Tab);
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "orchestrator starting");
        assert_eq!(sys.calls.lock().unwrap()[0].name, "one orchestrator");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_the_terminal_refused_before_creating_anything_is_allowed_again() {
        let (dir, p, env, sys) = scenario("refused-early");
        sys.cfg.lock().unwrap().refuse = Some("error connecting to /tmp/t.sock (No such file or directory)".into());
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert_eq!(app.message, "start failed: error connecting to /tmp/t.sock (No such file or directory)");
        assert!(app.start_failed.as_ref().is_some_and(|f| !f.held));
        assert!(app.launch.is_none() && sys.closed.lock().unwrap().is_empty());
        sys.cfg.lock().unwrap().refuse = None;
        app.start_and_wait();
        assert_eq!(sys.calls.lock().unwrap().len(), 2);
        assert!(app.launch.is_some(), "{}", app.message);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_whose_process_cannot_be_looked_up_is_not_published() {
        let (dir, p, env, sys) = scenario("no-start-time");
        sys.cfg.lock().unwrap().start_known = false;
        *sys.handoff.lock().unwrap() = Duration::from_millis(60);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.launch.is_none(), "an unconfirmed launch was published");
        assert_eq!(app.message, "start failed: no process confirmed, the tab is closed");
        assert!(app.start_failed.as_ref().is_some_and(|f| !f.held));
        assert_eq!(sys.closed.lock().unwrap().as_slice(), ["block:1"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_whose_process_and_pane_cannot_be_settled_stays_held() {
        let (dir, p, env, sys) = scenario("no-start-time-held");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.start_known = false;
            cfg.close_fails = true;
        }
        *sys.handoff.lock().unwrap() = Duration::from_millis(60);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.launch.is_none());
        assert_eq!(app.message, "start failed: cannot confirm the tab is gone");
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held));
        app.start_loop();
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_process_seen_before_the_deadline_is_published_with_its_start_time() {
        let (dir, p, env, sys) = scenario("start-time-late");
        sys.cfg.lock().unwrap().start_known = false;
        *sys.handoff.lock().unwrap() = Duration::from_millis(500);
        let later = sys.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(60));
            later.add_proc(4242, None, "Mon Jan  1 00:00:09 2026", None, false);
        });
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        let launch = app.launch.as_ref().expect("published once the process was seen");
        assert_eq!(launch.start_time, "Mon Jan  1 00:00:09 2026");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_whose_pane_is_not_listed_is_not_published() {
        let (dir, p, env, sys) = scenario("pane-unlisted");
        sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
        *sys.handoff.lock().unwrap() = Duration::from_millis(60);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.launch.is_none());
        assert!(app.start_failed.as_ref().is_some_and(|f| f.held), "{}", app.message);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_pid_file_filled_after_the_deadline_is_not_read() {
        let dir = temp("pid-fill");
        let path = dir.join("x.pid");
        std::fs::write(&path, "").unwrap();
        let by = std::time::SystemTime::now();
        assert_eq!(read_pid(&path, by + Duration::from_secs(5)), None);
        std::thread::sleep(Duration::from_millis(30));
        std::fs::write(&path, "123\n").unwrap();
        assert_eq!(read_pid(&path, by), None);
        assert!(path.exists());
        assert_eq!(read_pid(&path, std::time::SystemTime::now() + Duration::from_secs(5)), Some(123));
        assert!(!path.exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn exited_app(tag: &str) -> (PathBuf, App, Arc<FakeSys>) {
        let (dir, mut app, sys) = stop_app(tag, tmux_term());
        sys.procs.lock().unwrap().remove(&4242);
        sys.cfg.lock().unwrap().exited = true;
        press_key(&mut app, KeyCode::Char('r'));
        (dir, app, sys)
    }

    #[test]
    fn an_exited_orchestrator_shows_as_ended_and_x_closes_its_retained_pane() {
        let (dir, mut app, sys) = exited_app("exited-pane");
        assert!(app.launch.is_some(), "a retained pane is not a missing one");
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::OrchestratorExited);
        let shown = screen(&mut app);
        assert!(shown.contains("orchestrator ended, tab left open"), "{shown}");
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "tab closed; no driver of ours was seen");
        assert_eq!(sys.closed.lock().unwrap().as_slice(), ["%1"]);
        assert!(app.launch.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn x_leaves_a_retained_pane_that_no_longer_holds_the_recorded_pid() {
        let (dir, mut app, sys) = exited_app("exited-replaced");
        sys.cfg.lock().unwrap().replace_on_close = Some(9999);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert!(sys.closed.lock().unwrap().is_empty());
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(app.launch.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn start_treats_an_exited_orchestrator_as_ended() {
        let (dir, mut app, sys) = exited_app("exited-start");
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.exited = false;
            cfg.pane = Some("%2".into());
            cfg.pid = Some(4343);
        }
        sys.panes.lock().unwrap().remove("%1");
        sys.cfg.lock().unwrap().presence = Some(Presence::Exited(4242));
        app.start_loop();
        assert_ne!(app.message, "the project is starting or open in this run");
        assert_eq!(sys.calls.lock().unwrap().len(), 1, "{}", app.message);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_start_whose_handoffs_arrived_in_time_is_published_after_a_late_poll() {
        let (dir, p, env, sys) = scenario("late-poll");
        *sys.handoff.lock().unwrap() = Duration::from_millis(80);
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_loop();
        let path = app.starting.as_ref().unwrap().pid_path.clone();
        for _ in 0..50 {
            if std::fs::read_to_string(&path).is_ok_and(|t| !t.is_empty()) {
                break;
            }
            std::thread::sleep(Duration::from_millis(2));
        }
        std::thread::sleep(Duration::from_millis(150));
        app.poll_start();
        assert!(app.starting.is_none());
        assert!(app.launch.is_some(), "{}", app.message);
        assert_eq!(app.message, "started the loop for demo");
        assert!(sys.closed.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_unreachable_tmux_server_keeps_a_launch_whose_orchestrator_still_runs() {
        let (dir, mut app, sys) = stop_app("unreachable-live", tmux_term());
        sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
        press_key(&mut app, KeyCode::Char('r'));
        assert!(app.launch.is_some());
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::OpenUnconfirmed);
        app.start_loop();
        assert_eq!(app.message, "the project is starting or open in this run");
        assert!(sys.calls.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_unreachable_tmux_server_with_no_answer_from_ps_keeps_the_launch() {
        let (dir, mut app, sys) = stop_app("unreachable-no-ps", tmux_term());
        sys.procs.lock().unwrap().remove(&4242);
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.presence = Some(Presence::Unknown);
            cfg.ps_down = true;
        }
        press_key(&mut app, KeyCode::Char('r'));
        assert!(app.launch.is_some());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_unreachable_tmux_server_retires_a_launch_whose_orchestrator_is_gone() {
        for (tag, reused) in [("unreachable-gone", false), ("unreachable-reused", true)] {
            let (dir, mut app, sys) = stop_app(tag, tmux_term());
            sys.procs.lock().unwrap().remove(&4242);
            if reused {
                sys.add_proc(4242, None, "Tue Jan  2 00:00:00 2026", None, false);
            }
            sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
            press_key(&mut app, KeyCode::Char('r'));
            assert!(app.launch.is_none(), "{tag}");
            let _ = std::fs::remove_dir_all(&dir);
        }
    }

    #[test]
    fn an_exited_tmux_pane_with_another_pid_is_retired() {
        let (dir, mut app, sys) = stop_app("exited-other", tmux_term());
        sys.cfg.lock().unwrap().presence = Some(Presence::Exited(9999));
        press_key(&mut app, KeyCode::Char('r'));
        assert!(app.launch.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn executable(path: &Path, text: &str) {
        use std::os::unix::fs::PermissionsExt;
        std::fs::write(path, text).unwrap();
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).unwrap();
    }

    #[test]
    fn an_organization_board_reaches_the_loop_as_orgs() {
        let (dir, p, mut env, sys) = scenario("orgs-path");
        env.board_owner_kind = "orgs".into();
        env.board_number = "7".into();
        let skill = p.repo.as_ref().unwrap().join(data::SKILL);
        let real = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..").join(data::SKILL);
        std::fs::copy(real.join("loop.py"), skill.join("loop.py")).unwrap();
        std::fs::write(skill.join("orchestrator.sh"), "#!/bin/bash
here=\"$(cd \"$(dirname \"$0\")\" && pwd)\"\nexec python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import loop; loop.add_to_board(\"I_1\")' \"$here\"\n").unwrap();
        let bin = dir.join("bin");
        std::fs::create_dir_all(&bin).unwrap();
        let record = dir.join("gh.args");
        executable(&bin.join("gh"), &format!("#!/bin/bash\nprintf '%s\\n' \"$@\" > {}\n", record.display()));
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.run_script = true;
            cfg.pid = None;
            cfg.server_env = env.parent.clone();
            cfg.server_env.insert("PATH".into(), format!("{}:{}", bin.display(), std::env::var("PATH").unwrap_or_default()));
            cfg.server_env.insert("BOARD_OWNER_KIND".into(), "users".into());
            cfg.server_env.insert("BOARD_OWNER".into(), "someone-else".into());
        }
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        let mut text = String::new();
        for _ in 0..200 {
            text = std::fs::read_to_string(&record).unwrap_or_default();
            if !text.is_empty() {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(text.lines().any(|l| l == "orgs/acme/projectsV2/7/items"), "gh got: {text}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_non_github_origin_at_the_bound_path_has_no_start() {
        let dir = temp("gitlab");
        let projects = dir.join("projects");
        let repo = projects.join("demo");
        std::fs::create_dir_all(repo.join(data::SKILL)).unwrap();
        std::fs::write(repo.join(data::SKILL).join("orchestrator.sh"), "#!/bin/bash\n").unwrap();
        let git = |args: &[&str]| assert!(std::process::Command::new("git").arg("-C").arg(&repo).args(args).output().unwrap().status.success());
        git(&["init", "-q"]);
        git(&["remote", "add", "origin", "https://gitlab.com/acme/demo.git"]);
        let state = dir.join("tmp").join("demo-loop");
        std::fs::create_dir_all(&state).unwrap();
        std::fs::write(state.join("loop.log"), "").unwrap();
        let p = Project::load(&state, &projects, &dir.join("config"));
        assert_eq!(p.repo.as_deref(), Some(repo.as_path()));
        assert_eq!(p.slug.as_deref(), Some("acme/demo"));
        assert_eq!(p.github, None);
        let sys = Arc::new(FakeSys::new(Some(rex())));
        let mut app = App::with(vec![p], test_env(&dir), sys.clone());
        app.start_loop();
        assert!(app.message.contains("no GitHub repo known"), "{}", app.message);
        assert!(sys.calls.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_after_a_restart_calls_nothing() {
        let (dir, mut app, sys) = stop_app("stop-restart", rex());
        let projects = std::mem::take(&mut app.projects);
        let mut again = App::with(projects, app.env.clone(), sys.clone());
        press_key(&mut again, KeyCode::Char('X'));
        assert_eq!(again.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(!again.pending_stop);
        assert!(sys.closed.lock().unwrap().is_empty());
        assert!(sys.panes.lock().unwrap().contains_key("block:1"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_open_orchestrator_with_another_live_driver_shows_that_driver() {
        let (dir, mut app, sys) = stop_app("open-other", rex());
        sys.add_proc(6000, Some(1), "Mon Jan  1 00:00:02 2026", None, true);
        app.projects[0].driver_pid = Some(6000);
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Other(6000));
        assert!(screen(&mut app).contains("driver running (pid 6000)"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    #[ignore]
    fn real_tmux_starts_and_stops_a_loop_on_a_private_server() {
        let dir = temp("real-tmux");
        let p = repo_project(&dir, "demo");
        let skill = p.repo.as_ref().unwrap().join(data::SKILL);
        std::fs::write(skill.join("loop.py"), "import time\ntime.sleep(120)\n").unwrap();
        std::fs::write(skill.join("orchestrator.sh"), "#!/bin/bash\nenv > \"$RUN_TICKETS_STATE_DIR/env.txt\"\npython3 \"$(dirname \"$0\")/loop.py\"\n").unwrap();
        let socket = dir.join("tmux.sock");
        let tmux = |args: &[&str]| std::process::Command::new("tmux").arg("-S").arg(&socket).args(args).env_remove("TMUX").output().unwrap();
        assert!(tmux(&["new-session", "-d", "-s", "base", "-x", "80", "-y", "20"]).status.success());
        tmux(&["set-environment", "-g", "BOARD_JSON", "stale.json"]);
        tmux(&["set-environment", "-g", "RUN_TICKETS_MODEL", "stale-model"]);
        let mut env = test_env(&dir);
        env.rex_session = None;
        env.tmux = Some(format!("{},0,0", socket.display()));
        env.parent.insert("PATH".into(), std::env::var("PATH").unwrap_or_default());
        let mut app = App::with(vec![p], env, Arc::new(session::RealSys::new()));
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "orchestrator starting");
        while app.starting.is_some() {
            app.poll_start();
            std::thread::sleep(Duration::from_millis(10));
        }
        let launch = app.launch.clone();
        assert!(launch.is_some(), "{}", app.message);
        for _ in 0..100 {
            app.observe();
            if app.ours.is_some() {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        let ours = app.ours;
        let state = app.current().unwrap().state_dir.clone();
        let seen = std::fs::read_to_string(state.join("env.txt")).unwrap_or_default();
        let line = screen(&mut app);
        let before = tmux(&["list-windows", "-a", "-F", "#{session_name}:#{window_name}"]);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        let after = tmux(&["list-windows", "-a", "-F", "#{session_name}:#{window_name}"]);
        tmux(&["kill-server"]);
        let windows_before = String::from_utf8_lossy(&before.stdout).to_string();
        let windows = String::from_utf8_lossy(&after.stdout).to_string();
        println!("launch {launch:?}\nours {ours:?}\nstop: {}\nwindows before stop:\n{windows_before}windows after stop:\n{windows}", app.message);
        assert!(ours.is_some(), "no driver of ours seen");
        assert!(line.contains(&format!("orchestrator open, driver pid {}", ours.unwrap())), "{line}");
        assert!(seen.contains("BOARD_OWNER=acme") && seen.contains("RUN_TICKETS_STATE_DIR="), "{seen}");
        assert!(!seen.contains("BOARD_JSON") && !seen.contains("stale-model"), "{seen}");
        assert!(windows_before.contains("base:demo orchestrator"), "{windows_before}");
        assert_eq!(app.message, "tab closed");
        assert!(after.status.success(), "{}", String::from_utf8_lossy(&after.stderr));
        assert_eq!(windows.lines().count(), 1, "{windows}");
        assert!(windows.starts_with("base:") && !windows.contains("demo orchestrator"), "{windows}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn rex_json_names_the_new_block() {
        let v: serde_json::Value = serde_json::from_str(r#"{"window_id":"window:1","label":"demo orchestrator","focused_block_id":"block:7","layers":[{"blocks":[{"block_id":"block:7"}]}]}"#).unwrap();
        assert_eq!(session::block_of(&v).as_deref(), Some("block:7"));
        let v: serde_json::Value = serde_json::from_str(r#"{"window":{"layers":[{"blocks":[{"block_id":"block:8"}]}]}}"#).unwrap();
        assert_eq!(session::block_of(&v).as_deref(), Some("block:8"));
    }

    fn stop_app(tag: &str, terminal: Term) -> (PathBuf, App, Arc<FakeSys>) {
        let dir = temp(tag);
        let p = repo_project(&dir, "demo");
        let env = test_env(&dir);
        let sys = Arc::new(FakeSys::new(Some(terminal.clone())));
        let pane = match terminal {
            Term::Rex { .. } => "block:1",
            Term::Tmux { .. } => "%1",
        };
        sys.panes.lock().unwrap().insert(pane.into(), 4242);
        sys.add_proc(4242, None, "Mon Jan  1 00:00:00 2026", None, false);
        let mut app = App::with(vec![p], env, sys.clone());
        app.launch = Some(session::Launch { pane: pane.into(), terminal, ..launch_for(app.current().unwrap()) });
        app.observe();
        (dir, app, sys)
    }

    #[test]
    fn stop_with_no_record_says_so_and_calls_nothing() {
        let dir = temp("stop-nothing");
        let p = repo_project(&dir, "demo");
        let sys = Arc::new(FakeSys::new(Some(rex())));
        let mut app = App::with(vec![p], test_env(&dir), sys.clone());
        press_key(&mut app, KeyCode::Char('X'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(sys.closed.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_asks_first_and_n_leaves_the_tab_open() {
        let (dir, mut app, sys) = stop_app("stop-cancel", rex());
        press_key(&mut app, KeyCode::Char('X'));
        assert!(app.pending_stop);
        assert!(screen(&mut app).contains("stop the loop of demo? y/n"));
        press_key(&mut app, KeyCode::Char('n'));
        assert!(!app.pending_stop);
        assert_eq!(app.message, "nothing stopped");
        assert!(sys.closed.lock().unwrap().is_empty());
        assert!(app.launch.is_some());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_closes_only_that_pane_and_leaves_a_sibling() {
        let (dir, mut app, sys) = stop_app("stop-sibling", rex());
        sys.panes.lock().unwrap().insert("block:2".into(), 777);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "tab closed; no driver of ours was seen");
        assert_eq!(sys.closed.lock().unwrap().as_slice(), ["block:1"]);
        assert!(sys.panes.lock().unwrap().contains_key("block:2"));
        assert!(app.launch.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_refuses_a_replaced_pane() {
        let (dir, mut app, sys) = stop_app("stop-replaced", tmux_term());
        sys.panes.lock().unwrap().insert("%1".into(), 9999);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(sys.closed.lock().unwrap().is_empty());
        assert!(app.launch.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_reports_a_close_that_fails() {
        let (dir, mut app, sys) = stop_app("stop-close-fails", rex());
        sys.cfg.lock().unwrap().close_fails = true;
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "could not close the tab: the terminal refused");
        assert!(app.launch.is_some());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_says_when_the_driver_still_runs() {
        let (dir, mut app, sys) = stop_app("stop-driver-stays", rex());
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        *sys.stop.lock().unwrap() = Duration::from_millis(60);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "driver pid 5000 still runs: stop it from a terminal");
        assert!(sys.closed.lock().unwrap().as_slice() == ["block:1"]);
        assert!(app.launch.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_waits_out_a_driver_that_ends() {
        let (dir, mut app, sys) = stop_app("stop-driver-ends", rex());
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        *sys.stop.lock().unwrap() = Duration::from_millis(400);
        let procs = sys.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(30));
            procs.procs.lock().unwrap().remove(&5000);
        });
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "tab closed");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stop_does_not_mistake_a_reused_driver_pid_for_ours() {
        let (dir, mut app, sys) = stop_app("stop-pid-reused", rex());
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        *sys.stop.lock().unwrap() = Duration::from_millis(400);
        let procs = sys.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(30));
            if let Some(p) = procs.procs.lock().unwrap().get_mut(&5000) {
                p.start = "Tue Jan  2 00:00:00 2026".into();
            }
        });
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "tab closed");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn driver_line_names_ours_the_other_and_the_open_states() {
        let (dir, mut app, sys) = stop_app("driver-line", rex());
        let p = app.current().unwrap();
        assert_eq!(app.driver_state(p), DriverState::OpenNoDriver);
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        app.observe();
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Ours(5000));
        assert!(screen(&mut app).contains("orchestrator open, driver pid 5000"));
        sys.procs.lock().unwrap().remove(&5000);
        app.observe();
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::OpenDriverEnded);
        assert!(screen(&mut app).contains("orchestrator open, driver ended"));
        sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
        app.observe();
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::OpenUnconfirmed);
        let shown = screen(&mut app);
        assert!(shown.contains("orchestrator unconfirmed: no reply"), "{shown}");
        sys.cfg.lock().unwrap().presence = None;
        app.launch = None;
        app.projects[0].driver_pid = Some(777);
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Other(777));
        assert!(screen(&mut app).contains("driver running (pid 777)"));
        app.projects[0].driver_pid = None;
        app.projects[0].done = true;
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Ended);
        assert!(screen(&mut app).contains("driver ended: LOOP DONE"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_driver_line_shows_a_start_in_progress() {
        let (dir, p, env, sys) = scenario("driver-starting");
        let mut app = App::with(vec![p], env, sys);
        app.starting = Some(starting_for(&dir));
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Starting);
        assert!(screen(&mut app).contains("orchestrator starting"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn config_source_is_the_copy_then_the_kit_file_then_defaults() {
        let dir = temp("config-source");
        let mut p = repo_project(&dir, "demo");
        assert_eq!(config_source(p.repo.as_ref().unwrap(), &p), "built-in defaults");
        let kit = p.repo.as_ref().unwrap().join(data::SKILL).join("agents.toml");
        std::fs::write(&kit, "").unwrap();
        assert_eq!(config_source(p.repo.as_ref().unwrap(), &p), data::for_eyes(&kit));
        let own = p.own_config().unwrap();
        std::fs::create_dir_all(own.parent().unwrap()).unwrap();
        std::fs::write(&own, "").unwrap();
        assert_eq!(config_source(p.repo.as_ref().unwrap(), &p), data::for_eyes(&own));
        let _ = std::fs::remove_dir_all(&dir);
        let _ = &mut p;
    }

    #[test]
    fn only_a_github_origin_counts_and_two_repos_keep_their_own_slug() {
        assert_eq!(data::slug_from_url("https://github.com/acme/demo.git").as_deref(), Some("acme/demo"));
        assert_eq!(data::slug_from_url("git@github.com:acme/demo").as_deref(), Some("acme/demo"));
        assert_eq!(data::slug_from_url("https://gitlab.com/acme/demo"), None);
        assert_eq!(data::slug_from_url("https://github.com/acme/one").as_deref(), Some("acme/one"));
        assert_eq!(data::slug_from_url("https://github.com/acme/two").as_deref(), Some("acme/two"));
    }

    #[test]
    fn start_uses_the_owner_copy_for_the_orchestrator_model() {
        let dir = temp("negative-control");
        let p = repo_project(&dir, "demo");
        let repo = p.repo.clone().unwrap();
        let real = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
        let skill = repo.join(data::SKILL);
        std::fs::copy(real.join(data::SKILL).join("orchestrator.sh"), skill.join("orchestrator.sh")).unwrap();
        std::fs::copy(real.join(data::SKILL).join("agents.py"), skill.join("agents.py")).unwrap();
        std::fs::write(skill.join("agents.toml"), "[roles.orchestrator]\nharness = \"claude\"\nmodel = \"repo-model\"\n").unwrap();
        let own = p.own_config().unwrap();
        std::fs::create_dir_all(own.parent().unwrap()).unwrap();
        std::fs::write(&own, "[roles.orchestrator]\nharness = \"claude\"\nmodel = \"copy-model\"\n").unwrap();
        let bin = dir.join("bin");
        std::fs::create_dir_all(&bin).unwrap();
        let log = dir.join("claude.log");
        std::fs::write(bin.join("claude"), format!("#!/bin/bash\nprintf '%s\\n' \"$@\" > {}\nsleep 1\n", log.display())).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(bin.join("claude"), std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        let env = test_env(&dir);
        let sys = Arc::new(FakeSys::new(Some(rex())));
        {
            let mut cfg = sys.cfg.lock().unwrap();
            cfg.run_script = true;
            cfg.pid = None;
            cfg.server_env = env.parent.clone();
            cfg.server_env.insert("PATH".into(), format!("{}:{}", bin.display(), std::env::var("PATH").unwrap_or_default()));        }
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.launch.is_some(), "{}", app.message);
        let mut text = String::new();
        for _ in 0..100 {
            text = std::fs::read_to_string(&log).unwrap_or_default();
            if !text.is_empty() {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(text.contains("copy-model"), "claude got: {text}");
        assert!(!text.contains("repo-model"), "claude got: {text}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn svg(app: &mut App) -> String {
        svg_at(app, 110)
    }

    fn svg_at(app: &mut App, width: u16) -> String {
        use ratatui::style::{Color, Modifier};
        let mut t = Terminal::new(TestBackend::new(width, 30)).unwrap();
        t.draw(|f| ui::draw(f, app)).unwrap();
        let b = t.backend().buffer().clone();
        let hex = |c: Color, fallback: &str| match c {
            Color::Rgb(r, g, b) => format!("#{r:02x}{g:02x}{b:02x}"),
            _ => fallback.to_string(),
        };
        let (w, h) = (8.4_f64, 18.0_f64);
        let mut out = format!("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{}\" height=\"{}\" font-family=\"Menlo, monospace\" font-size=\"14\"><rect width=\"100%\" height=\"100%\" fill=\"#191724\"/>", w * b.area.width as f64, h * b.area.height as f64);
        for y in 0..b.area.height {
            for x in 0..b.area.width {
                let c = &b[(x, y)];
                let bg = hex(c.bg, "#191724");
                if bg != "#191724" {
                    out.push_str(&format!("<rect x=\"{:.1}\" y=\"{:.1}\" width=\"{:.1}\" height=\"{h}\" fill=\"{bg}\"/>", w * x as f64, h * y as f64, w + 0.3));
                }
                let sym = c.symbol();
                if sym.trim().is_empty() {
                    continue;
                }
                let text = sym.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
                let weight = if c.modifier.contains(Modifier::BOLD) { " font-weight=\"bold\"" } else { "" };
                out.push_str(&format!("<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\"{weight}>{text}</text>", w * x as f64, h * y as f64 + 13.5, hex(c.fg, "#e0def4")));
            }
        }
        out.push_str("</svg>\n");
        out
    }

    fn git(repo: &Path, args: &[&str]) {
        let ok = std::process::Command::new("git").arg("-C").arg(repo).args(args).output().unwrap().status.success();
        assert!(ok, "git {args:?}");
    }

    const OPEN_LOG: &str = "01:00:00 started TK-132 #363 on feat/paywall (rex:block:1)
01:28:40 OWNER MERGE TK-132 pr 365 (docs/specs/SPEC-016.md)
02:00:00 started TK-7 #12 on fix/deck (rex:block:2)
02:10:00 STALL TK-7: no PR after 2h
02:20:00 NEED HUMAN TK-9: hands needed
02:30:00 started TK-140 #370 on fix/flight (rex:block:3)
";

    fn loaded(dir: &Path, name: &str, origin: &str) -> Project {
        let repo = dir.join("projects").join(name);
        std::fs::create_dir_all(&repo).unwrap();
        git(&repo, &["init", "-q"]);
        git(&repo, &["remote", "add", "origin", origin]);
        let state = dir.join("tmp").join(format!("{name}-loop"));
        std::fs::create_dir_all(&state).unwrap();
        std::fs::write(state.join("loop.log"), OPEN_LOG).unwrap();
        std::fs::write(state.join("loop-handles.json"), r#"{"h1":{"tid":"TK-140"}}"#).unwrap();
        Project::load(&state, &dir.join("projects"), &dir.join("config"))
    }

    fn open_app(tag: &str) -> (PathBuf, App, Arc<FakeSys>) {
        let dir = temp(tag);
        let sys = Arc::new(FakeSys::new(Some(rex())));
        let p = loaded(&dir, "demo", "https://github.com/acme/demo.git");
        let app = App::with(vec![p], test_env(&dir), sys.clone());
        (dir, app, sys)
    }

    fn opened(sys: &FakeSys) -> Vec<String> {
        sys.opened.lock().unwrap().clone()
    }

    #[test]
    fn o_opens_the_pr_of_a_waiting_row_else_its_issue() {
        let (dir, mut app, sys) = open_app("open-pr-issue");
        let ids: Vec<String> = app.waiting().iter().map(|t| t.id.clone()).collect();
        assert_eq!(ids, ["TK-132", "TK-7", "TK-9"]);
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(app.message, "opened https://github.com/acme/demo/pull/365");
        press_key(&mut app, KeyCode::Char('j'));
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(app.message, "opened https://github.com/acme/demo/issues/12");
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365", "https://github.com/acme/demo/issues/12"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_on_a_row_with_no_number_calls_no_browser() {
        let (dir, mut app, sys) = open_app("open-no-number");
        app.row = 2;
        press_key(&mut app, KeyCode::Char('o'));
        assert!(opened(&sys).is_empty());
        assert_eq!(app.message, "no PR or issue known for TK-9");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_with_a_non_github_origin_calls_no_browser() {
        let dir = temp("open-no-slug");
        let sys = Arc::new(FakeSys::new(Some(rex())));
        let p = loaded(&dir, "demo", "https://gitlab.com/acme/demo.git");
        assert_eq!(p.slug.as_deref(), Some("acme/demo"));
        assert_eq!(p.github, None);
        let mut app = App::with(vec![p], test_env(&dir), sys.clone());
        press_key(&mut app, KeyCode::Char('o'));
        app.row = 1;
        press_key(&mut app, KeyCode::Char('o'));
        assert!(opened(&sys).is_empty());
        assert_eq!(app.message, "no GitHub repo known for demo");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_follows_an_origin_changed_after_start() {
        let (dir, mut app, sys) = open_app("open-origin-changed");
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365"]);
        let repo = app.projects[0].repo.clone().unwrap();
        git(&repo, &["remote", "set-url", "origin", "https://gitlab.com/acme/demo.git"]);
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365"]);
        assert_eq!(app.message, "no GitHub repo known for demo");
        app.projects[0].refresh();
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365"]);
        assert_eq!(app.message, "no GitHub repo known for demo");
        git(&repo, &["remote", "set-url", "origin", "git@github.com:acme/moved.git"]);
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365", "https://github.com/acme/moved/pull/365"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_reports_a_failed_open() {
        let (dir, mut app, sys) = open_app("open-fails");
        sys.cfg.lock().unwrap().open_url_fails = true;
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(app.message, "could not open https://github.com/acme/demo/pull/365");
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_on_an_in_flight_row_calls_no_browser() {
        let (dir, mut app, sys) = open_app("open-in-flight");
        assert_eq!(app.in_flight().iter().map(|t| t.id.clone()).collect::<Vec<_>>(), ["TK-140"]);
        press_key(&mut app, KeyCode::Char('G'));
        assert_eq!(app.row, 3);
        press_key(&mut app, KeyCode::Char('o'));
        assert!(opened(&sys).is_empty());
        assert_eq!(app.message, "o opens a row of Needs you");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_outside_the_overview_or_with_nothing_waiting_calls_no_browser() {
        let (dir, mut app, sys) = open_app("open-elsewhere");
        press_key(&mut app, KeyCode::Char('2'));
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(app.message, "o opens a row from the Overview");
        press_key(&mut app, KeyCode::Char('1'));
        app.projects[0].tickets.retain(|t| !t.needs_owner());
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(app.message, "o opens a row of Needs you");
        let mut none = App::with(Vec::new(), app.env.clone(), sys.clone());
        press_key(&mut none, KeyCode::Char('o'));
        assert_eq!(none.message, "no project to open");
        assert!(opened(&sys).is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn o_opens_each_repo_with_its_own_slug_for_the_same_number() {
        let (dir, mut app, sys) = open_app("open-two-repos");
        app.projects.push(loaded(&dir, "two", "https://github.com/acme/two"));
        press_key(&mut app, KeyCode::Char('o'));
        press_key(&mut app, KeyCode::Tab);
        press_key(&mut app, KeyCode::Char('o'));
        assert_eq!(opened(&sys), ["https://github.com/acme/demo/pull/365", "https://github.com/acme/two/pull/365"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn screen_at(app: &mut App, width: u16) -> String {
        screen_sized(app, width, 30)
    }

    fn screen_sized(app: &mut App, width: u16, height: u16) -> String {
        let mut t = Terminal::new(TestBackend::new(width, height)).unwrap();
        t.draw(|f| ui::draw(f, app)).unwrap();
        let b = t.backend().buffer().clone();
        (0..b.area.height).map(|y| (0..b.area.width).map(|x| b[(x, y)].symbol().to_string()).collect::<String>()).collect::<Vec<_>>().join("\n")
    }

    #[test]
    fn the_open_lines_fit_at_80_columns() {
        let (dir, mut app, sys) = open_app("open-80");
        sys.cfg.lock().unwrap().open_url_fails = true;
        press_key(&mut app, KeyCode::Char('o'));
        let s = screen_at(&mut app, 80);
        let bottom = s.lines().last().unwrap().to_string();
        assert!(bottom.contains("could not open https://github.com/acme/demo/pull/365"), "{bottom}");
        assert!(bottom.contains("1 Overview") && !bottom.contains("2 Tickets"), "{bottom}");
        app.message.clear();
        let bottom = screen_at(&mut app, 80).lines().last().unwrap().to_string();
        assert!(bottom.contains("1 Overview") && bottom.contains("4 Config"), "{bottom}");
        let long = "could not open https://github.com/an-organization-name/a-rather-long-repository/pull/12345";
        app.message = long.into();
        let bottom = screen_at(&mut app, 100).lines().last().unwrap().to_string();
        assert!(bottom.contains(long) && !bottom.contains("1 Overview"), "{bottom}");
        let s = screen_at(&mut app, 80);
        let rows: Vec<&str> = s.lines().collect();
        let joined: String = rows[rows.len() - 2..].concat();
        assert!(joined.contains(long), "{joined}");
        assert!(!joined.contains("1 Overview"), "{joined}");
        assert!(rows[0].contains("foreman"), "{s}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_failed_open_stays_visible_in_a_short_overview() {
        let (dir, mut app, _sys) = open_app("open-80x8");
        let long = "could not open https://github.com/an-organization-name/a-rather-long-repository/pull/12345";
        app.message = long.into();
        let s = screen_sized(&mut app, 80, 8);
        let rows: Vec<&str> = s.lines().collect();
        assert_eq!(rows.len(), 8);
        let joined: String = rows[6..].concat();
        assert!(joined.contains(long), "{s}");
        assert!(s.contains("Needs you"), "{s}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn screens_for_open() {
        let shots = std::env::var("FOREMAN_OPEN_SHOTS").ok().map(PathBuf::from);
        let keep = |name: &str, want: &str, width: u16, app: &mut App| {
            let s = screen_at(app, width);
            assert!(s.contains(want), "{name} lacks {want}:\n{s}");
            if let Some(dir) = &shots {
                std::fs::create_dir_all(dir).unwrap();
                std::fs::write(dir.join(format!("{name}.svg")), svg_at(app, width)).unwrap();
            }
        };
        let (dir, mut app, sys) = open_app("shot-open");
        press_key(&mut app, KeyCode::Char('o'));
        keep("1-opened-pr", "opened https://github.com/acme/demo/pull/365", 110, &mut app);
        press_key(&mut app, KeyCode::Char('j'));
        press_key(&mut app, KeyCode::Char('o'));
        keep("2-opened-issue", "opened https://github.com/acme/demo/issues/12", 110, &mut app);
        press_key(&mut app, KeyCode::Char('j'));
        press_key(&mut app, KeyCode::Char('o'));
        keep("3-no-number", "no PR or issue known for TK-9", 110, &mut app);
        press_key(&mut app, KeyCode::Char('j'));
        press_key(&mut app, KeyCode::Char('o'));
        keep("4-in-flight-row", "o opens a row of Needs you", 110, &mut app);
        press_key(&mut app, KeyCode::Char('g'));
        sys.cfg.lock().unwrap().open_url_fails = true;
        press_key(&mut app, KeyCode::Char('o'));
        keep("5-could-not-open", "could not open https://github.com/acme/demo/pull/365", 110, &mut app);
        keep("8-could-not-open-80-columns", "could not open https://github.com/acme/demo/pull/365", 80, &mut app);
        let saved = app.message.clone();
        app.message = "could not open https://github.com/an-organization-name/a-rather-long-repository/pull/12345".into();
        keep("11-long-url-80-columns", "y/pull/12345", 80, &mut app);
        app.message = saved;
        git(app.projects[0].repo.as_deref().unwrap(), &["remote", "set-url", "origin", "https://gitlab.com/acme/demo.git"]);
        press_key(&mut app, KeyCode::Char('o'));
        keep("6-no-github-repo", "no GitHub repo known for demo", 110, &mut app);
        press_key(&mut app, KeyCode::Char('?'));
        keep("7-keys", "open a waiting row's PR, else its issue", 110, &mut app);
        press_key(&mut app, KeyCode::Esc);
        press_key(&mut app, KeyCode::Char('2'));
        press_key(&mut app, KeyCode::Char('o'));
        keep("9-outside-overview", "o opens a row from the Overview", 110, &mut app);
        let mut none = App::with(Vec::new(), app.env.clone(), sys.clone());
        press_key(&mut none, KeyCode::Char('o'));
        keep("10-no-project", "no project to open", 110, &mut none);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn screens_for_the_pr() {
        let shots = std::env::var("FOREMAN_SHOTS").ok().map(PathBuf::from);
        let keep = |name: &str, want: &str, app: &mut App| {
            let s = screen(app);
            assert!(s.contains(want), "{name} lacks {want}:\n{s}");
            if let Some(dir) = &shots {
                std::fs::create_dir_all(dir).unwrap();
                std::fs::write(dir.join(format!("{name}.svg")), svg(app)).unwrap();
            }
        };
        let (dir, mut app, sys) = stop_app("screens", rex());
        let lines: Vec<String> = ["22:50:58 started TK-132 #363 on feat/paywall (rex:block:1)", "01:28:40 TK-132 review 1 (pr 365)", "02:00:00 started TK-140 #370 on fix/deck (rex:block:2)", "02:40:00 MERGED TK-139 pr 369"].iter().map(|l| l.to_string()).collect();
        let (tickets, _) = data::parse_log(&lines);
        app.projects[0].log = lines;
        app.projects[0].tickets = tickets;
        let launch = app.launch.take();
        app.starting = Some(starting_for(&dir));
        app.message = "orchestrator starting".into();
        keep("1-starting", "orchestrator starting", &mut app);
        app.starting = None;
        app.launch = launch;
        app.message = "started the loop for demo".into();
        keep("2-open-no-driver", "orchestrator open, no driver yet", &mut app);
        app.message.clear();
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        app.observe();
        keep("3-open-driver-pid", "orchestrator open, driver pid 5000", &mut app);
        sys.procs.lock().unwrap().remove(&5000);
        app.observe();
        keep("4-open-driver-ended", "orchestrator open, driver ended", &mut app);
        app.projects[0].driver_pid = Some(6000);
        keep("5-open-other-driver", "driver running (pid 6000)", &mut app);
        app.projects[0].driver_pid = None;
        press_key(&mut app, KeyCode::Char('X'));
        keep("6-stop-prompt", "stop the loop of demo? y/n", &mut app);
        press_key(&mut app, KeyCode::Char('y'));
        keep("7-stop-tab-closed", "tab closed; no driver of ours was seen", &mut app);
        app.message = "driver pid 5000 still runs: stop it from a terminal".into();
        keep("8-stop-driver-still-runs", "driver pid 5000 still runs", &mut app);
        app.start_failed = Some(StartFailure { project: "demo".into(), held: true });
        press_key(&mut app, KeyCode::Char('S'));
        keep("9-start-held", "start failed: cannot confirm the tab is gone", &mut app);
        app.start_failed = None;
        app.env.board_repo = "acme/other".into();
        press_key(&mut app, KeyCode::Char('S'));
        keep("10-start-not-bound", "acme/demo is not the board's repo (FOREMAN_BOARD_REPO)", &mut app);
        press_key(&mut app, KeyCode::Char('?'));
        keep("11-keys", "start a loop, or stop one started here", &mut app);
        press_key(&mut app, KeyCode::Esc);
        app.env.board_repo = "acme/demo".into();
        app.message.clear();
        press_key(&mut app, KeyCode::Char('X'));
        keep("12-stop-no-record", "cannot confirm the tab this app started: nothing stopped", &mut app);
        app.launch = Some(session::Launch { pane: "block:1".into(), ..launch_for(app.current().unwrap()) });
        sys.panes.lock().unwrap().insert("block:1".into(), 4242);
        sys.add_proc(4242, None, "Mon Jan  1 00:00:00 2026", None, false);
        app.observe();
        sys.cfg.lock().unwrap().close_fails = true;
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        keep("13-stop-close-fails", "could not close the tab: the terminal refused", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let mut n = 14;
        let mut next = |name: &str| {
            let tag = format!("{n}-{name}");
            n += 1;
            tag
        };
        for (tag, mutate, want) in refusal_cases() {
            if tag == "not-bound" {
                continue;
            }
            let (dir, mut p, mut env, sys) = scenario(&format!("shot-refuse-{tag}"));
            let mut app = App::with(Vec::new(), env.clone(), sys.clone());
            mutate(&mut p, &mut env, &mut app, &sys);
            app.projects.push(p);
            app.env = env;
            app.observe();
            press_key(&mut app, KeyCode::Char('S'));
            keep(&next(&format!("start-refused-{tag}")), want, &mut app);
            let _ = std::fs::remove_dir_all(&dir);
        }
        let started = |tag: &str, set: &dyn Fn(&Arc<FakeSys>)| {
            let (dir, p, env, sys) = scenario(tag);
            *sys.handoff.lock().unwrap() = Duration::from_millis(60);
            set(&sys);
            let mut app = App::with(vec![p], env, sys.clone());
            app.start_and_wait();
            (dir, app, sys)
        };
        let (dir, mut app, _) = started("shot-started", &|_| {});
        keep(&next("started"), "started the loop for demo", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = started("shot-no-pid", &|sys| sys.cfg.lock().unwrap().pid = None);
        keep(&next("start-no-pid-tab-closed"), "start failed: no pid within 10 s, the tab is closed", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = started("shot-unconfirmed", &|sys| sys.cfg.lock().unwrap().start_known = false);
        keep(&next("start-process-unconfirmed"), "start failed: no process confirmed, the tab is closed", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = started("shot-refused", &|sys| sys.cfg.lock().unwrap().refuse = Some("error connecting to /tmp/t (No such file or directory)".into()));
        keep(&next("start-terminal-refused"), "start failed: error connecting to /tmp/t (No such file or directory)", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = started("shot-reply-unknown", &|sys| sys.cfg.lock().unwrap().reply = Some("Error: request timed out".into()));
        keep(&next("start-reply-unknown-held"), "start failed: cannot confirm the tab is gone", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let two = |tag: &str| {
            let (dir, p, env, sys) = scenario(tag);
            let twin = repo_project(&dir, "twin");
            let app = App::with(vec![p, twin], env, sys.clone());
            (dir, app, sys)
        };
        let (dir, mut app, _) = two("shot-same-board");
        app.start_and_wait();
        press_key(&mut app, KeyCode::Tab);
        press_key(&mut app, KeyCode::Char('S'));
        keep(&next("start-other-project-open"), "demo is starting or open in this run, on the same board", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = two("shot-held-other");
        app.start_failed = Some(StartFailure { project: "demo".into(), held: true });
        press_key(&mut app, KeyCode::Tab);
        press_key(&mut app, KeyCode::Char('S'));
        keep(&next("start-other-project-held"), "start failed for demo: cannot confirm the tab is gone", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = stop_app("shot-views", rex());
        press_key(&mut app, KeyCode::Char('2'));
        press_key(&mut app, KeyCode::Char('S'));
        keep(&next("start-outside-overview"), "S starts a loop from the Overview", &mut app);
        press_key(&mut app, KeyCode::Char('X'));
        keep(&next("stop-outside-overview"), "X stops a loop from the Overview", &mut app);
        press_key(&mut app, KeyCode::Char('1'));
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('n'));
        keep(&next("stop-answered-no"), "nothing stopped", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let none = temp("shot-none");
        let mut app = App::with(Vec::new(), test_env(&none), Arc::new(FakeSys::new(Some(rex()))));
        press_key(&mut app, KeyCode::Char('S'));
        keep(&next("start-no-project"), "no project to start", &mut app);
        press_key(&mut app, KeyCode::Char('X'));
        keep(&next("stop-no-project"), "no project to stop", &mut app);
        let _ = std::fs::remove_dir_all(&none);
        let (dir, mut app, sys) = stop_app("shot-ended", rex());
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        app.observe();
        let gone = sys.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(40));
            gone.procs.lock().unwrap().remove(&5000);
        });
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        keep(&next("stop-tab-closed-driver-ended"), "tab closed", &mut app);
        assert_eq!(app.message, "tab closed");
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, sys) = stop_app("shot-still-open", tmux_term());
        sys.cfg.lock().unwrap().presence = Some(Presence::Here(Some(4242)));
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        keep(&next("stop-still-open"), "could not close the tab: it is still open", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, sys) = stop_app("shot-no-answer", rex());
        sys.cfg.lock().unwrap().presence_after_close = Some(Presence::Unknown);
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        keep(&next("stop-no-answer"), "could not close the tab: the terminal did not say it is gone", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, sys) = stop_app("shot-unconfirmed-line", rex());
        sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
        app.observe();
        keep(&next("open-unconfirmed"), "orchestrator unconfirmed: no reply", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _sys) = exited_app("shot-exited");
        keep(&next("orchestrator-ended-tab-left-open"), "orchestrator ended, tab left open", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn config_app(tag: &str, setup: &dyn Fn(&Project)) -> (PathBuf, App, Arc<FakeSys>) {
        let (dir, mut p, env, sys) = scenario(tag);
        setup(&p);
        p.refresh();
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_and_wait();
        assert!(app.launch.is_some(), "{}", app.message);
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        app.observe();
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Ours(5000));
        (dir, app, sys)
    }

    fn kit_file(p: &Project) -> PathBuf {
        p.repo.as_ref().unwrap().join(data::SKILL).join("agents.toml")
    }

    fn write_file(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }

    fn shows(screen: &str, want: &str) -> bool {
        let squash = |t: &str| t.chars().filter(|c| !c.is_whitespace()).collect::<String>();
        let rows: Vec<&str> = screen.lines().collect();
        let Some(at) = rows.iter().position(|r| r.contains("Config: who runs each role")) else { return false };
        let block: String = rows.iter().skip(at + 2).take_while(|r| !r.trim().is_empty()).copied().collect();
        squash(&block) == squash(want)
    }

    fn config_screen(app: &mut App) -> String {
        press_key(app, KeyCode::Char('4'));
        let s = screen(app);
        press_key(app, KeyCode::Char('1'));
        s
    }

    #[test]
    fn config_names_each_of_the_three_sources_of_a_loop_started_here() {
        let (dir, mut app, _) = config_app("cfg-defaults", &|_| {});
        let p = app.current().unwrap();
        assert_eq!(app.config_line(p).as_deref(), Some("The running loop reads: built-in defaults"));
        assert!(shows(&config_screen(&mut app), "The running loop reads: built-in defaults"));
        let _ = std::fs::remove_dir_all(&dir);

        let (dir, mut app, _) = config_app("cfg-kit", &|p| write_file(&kit_file(p), "[roles.reviewer]\nharness = \"codex\"\n"));
        let p = app.current().unwrap();
        let want = format!("The running loop reads: {}", data::for_eyes(&kit_file(p)));
        assert_eq!(app.config_line(p).as_deref(), Some(want.as_str()));
        let s = config_screen(&mut app);
        assert!(shows(&s, &want), "{want}\n{s}");
        let _ = std::fs::remove_dir_all(&dir);

        let (dir, mut app, sys) = config_app("cfg-own", &|p| {
            write_file(&kit_file(p), "[roles.reviewer]\nharness = \"codex\"\n");
            write_file(&p.own_config().unwrap(), "[roles.reviewer]\nharness = \"claude\"\n");
        });
        let p = app.current().unwrap();
        let own = p.own_config().unwrap();
        let want = format!("The running loop reads: {}", data::for_eyes(&own));
        assert_eq!(app.config_line(p).as_deref(), Some(want.as_str()));
        assert_eq!(sys.calls.lock().unwrap()[0].env.get("RUN_TICKETS_CONFIG").map(PathBuf::from), Some(own));
        let s = config_screen(&mut app);
        assert!(shows(&s, &want), "{want}\n{s}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_save_after_start_does_not_change_the_file_the_loop_reads() {
        let (dir, mut app, _) = config_app("cfg-save", &|p| {
            write_file(&p.repo.as_ref().unwrap().join(data::SKILL).join("agents.py"), "");
            write_file(&kit_file(p), "[roles.reviewer]\nharness = \"codex\"\nmodel = \"repo-model\"\n");
        });
        let kit = kit_file(app.current().unwrap());
        let own = app.current().unwrap().own_config().unwrap();
        let want = format!("The running loop reads: {}", data::for_eyes(&kit));
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some(want.as_str()));
        press(&mut app, "4ecopy-model\ns");
        assert!(app.message.starts_with("saved"), "{}", app.message);
        assert!(std::fs::read_to_string(&own).unwrap().contains("copy-model"));
        assert!(app.current().unwrap().config_mine);
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some(want.as_str()));
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some(want.as_str()));
        let s = screen(&mut app);
        assert!(shows(&s, &want) && s.contains("On screen: your own file"), "{want}\n{s}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_open_orchestrator_beside_another_live_driver_says_not_known() {
        let (dir, mut app, sys) = stop_app("cfg-other", rex());
        app.projects[0].driver_pid = Some(6000);
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Other(6000));
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("which file this driver reads is not known"));
        let s = config_screen(&mut app);
        assert!(s.contains(" which file this driver reads is not known") && !s.contains("The running loop reads"), "{s}");
        app.launch = None;
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("which file this driver reads is not known"));
        app.launch = Some(launch_for(app.current().unwrap()));
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("The running loop reads: built-in defaults"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn config_follows_the_open_orchestrator_with_no_driver_and_after_it_ends() {
        let (dir, mut app, sys) = stop_app("cfg-open", rex());
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("starting: no driver yet"));
        assert!(config_screen(&mut app).contains(" starting: no driver yet"));
        sys.add_proc(5000, Some(4242), "Mon Jan  1 00:00:01 2026", None, true);
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("The running loop reads: built-in defaults"));
        sys.procs.lock().unwrap().remove(&5000);
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("the loop started here has ended"));
        assert!(config_screen(&mut app).contains(" the loop started here has ended"));
        let launch = app.launch.take();
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()), None);
        let s = config_screen(&mut app);
        for line in ["The running loop reads", "is not known", "no driver yet", "has ended"] {
            assert!(!s.contains(line), "{line}:\n{s}");
        }
        app.starting = Some(starting_for(&dir));
        assert_eq!(app.config_line(app.current().unwrap()), None);
        app.starting = None;
        app.launch = launch;
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_pending_start_beside_another_live_driver_says_not_known_and_keeps_the_reservation() {
        let (dir, p, env, sys) = scenario("cfg-pending-other");
        *sys.handoff.lock().unwrap() = Duration::from_secs(10);
        sys.cfg.lock().unwrap().pid = None;
        let mut app = App::with(vec![p], env, sys.clone());
        app.start_loop();
        assert!(app.starting.is_some(), "{}", app.message);
        assert_eq!(app.config_line(app.current().unwrap()), None);
        app.projects[0].driver_pid = Some(6000);
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Starting);
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("which file this driver reads is not known"));
        let s = config_screen(&mut app);
        assert!(shows(&s, "which file this driver reads is not known"), "{s}");
        press_key(&mut app, KeyCode::Char('S'));
        assert_eq!(app.message, "the project is starting or open in this run");
        assert!(app.starting.is_some());
        assert_eq!(sys.calls.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_driver_of_ours_names_its_file_while_the_pane_is_unconfirmed() {
        let (dir, mut app, sys) = config_app("cfg-pane-unknown", &|p| write_file(&kit_file(p), "[roles.reviewer]\nharness = \"codex\"\n"));
        let want = format!("The running loop reads: {}", data::for_eyes(&kit_file(app.current().unwrap())));
        sys.cfg.lock().unwrap().presence = Some(Presence::Unknown);
        app.projects[0].driver_pid = Some(5000);
        app.observe();
        assert_eq!(app.live, Some(Live::Unknown));
        assert_eq!(app.ours, None);
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some(want.as_str()));
        let s = config_screen(&mut app);
        assert!(shows(&s, &want) && !s.contains("is not known"), "{want}\n{s}");
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert!(sys.closed.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_driver_of_ours_that_outlives_stop_still_names_its_file() {
        let (dir, mut app, sys) = config_app("cfg-after-stop", &|p| write_file(&kit_file(p), "[roles.reviewer]\nharness = \"codex\"\n"));
        let want = format!("The running loop reads: {}", data::for_eyes(&kit_file(app.current().unwrap())));
        press_key(&mut app, KeyCode::Char('X'));
        press_key(&mut app, KeyCode::Char('y'));
        assert_eq!(app.message, "driver pid 5000 still runs: stop it from a terminal");
        assert!(app.launch.is_none());
        app.projects[0].driver_pid = Some(5000);
        app.observe();
        assert_eq!(app.driver_state(app.current().unwrap()), DriverState::Other(5000));
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some(want.as_str()));
        let s = config_screen(&mut app);
        assert!(shows(&s, &want), "{want}\n{s}");
        press_key(&mut app, KeyCode::Char('X'));
        assert_eq!(app.message, "cannot confirm the tab this app started: nothing stopped");
        assert_eq!(sys.closed.lock().unwrap().len(), 1);
        sys.add_proc(4242, None, "Mon Jan  1 00:00:09 2026", None, false);
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some("which file this driver reads is not known"));
        sys.add_proc(4242, None, "Mon Jan  1 00:00:00 2026", None, false);
        sys.procs.lock().unwrap().remove(&5000);
        app.projects[0].driver_pid = None;
        app.observe();
        assert_eq!(app.config_line(app.current().unwrap()), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn screens_for_config() {
        let shots = std::env::var("FOREMAN_SHOTS").ok().map(PathBuf::from);
        let keep = |name: &str, want: &str, app: &mut App| {
            assert_eq!(app.config_line(app.current().unwrap()).as_deref(), Some(want).filter(|w| !w.is_empty()), "{name}");
            press_key(app, KeyCode::Char('4'));
            let s = screen(app);
            if want.is_empty() {
                assert!(!s.contains("The running loop reads") && !s.contains("is not known") && !s.contains("no driver yet") && !s.contains("has ended"), "{name}:\n{s}");
            } else {
                assert!(shows(&s, want), "{name} lacks {want}:\n{s}");
            }
            if let Some(dir) = &shots {
                std::fs::create_dir_all(dir).unwrap();
                std::fs::write(dir.join(format!("{name}.svg")), svg(app)).unwrap();
            }
            press_key(app, KeyCode::Char('1'));
        };
        let loader = |p: &Project| write_file(&p.repo.as_ref().unwrap().join(data::SKILL).join("agents.py"), "");
        let kit = |p: &Project| write_file(&kit_file(p), "[roles.reviewer]\nharness = \"codex\"\nmodel = \"repo-model\"\n");
        let (dir, mut app, _) = config_app("cfg-shot-own", &|p| {
            loader(p);
            kit(p);
            write_file(&p.own_config().unwrap(), "[roles.reviewer]\nharness = \"claude\"\nmodel = \"copy-model\"\n");
        });
        let want = format!("The running loop reads: {}", data::for_eyes(&app.current().unwrap().own_config().unwrap()));
        keep("1-reads-own-copy", &want, &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, _) = config_app("cfg-shot-kit", &|p| {
            loader(p);
            kit(p);
        });
        let want = format!("The running loop reads: {}", data::for_eyes(&kit_file(app.current().unwrap())));
        keep("2-reads-kit-file", &want, &mut app);
        press(&mut app, "4jje<<<<<<<<<<copy-model\ns");
        assert!(app.message.starts_with("saved"), "{}", app.message);
        press(&mut app, "1");
        keep("3-saved-after-start-still-kit-file", &want, &mut app);
        let _ = std::fs::remove_dir_all(&dir);
        let (dir, mut app, sys) = config_app("cfg-shot-defaults", &loader);
        keep("4-reads-defaults", "The running loop reads: built-in defaults", &mut app);
        sys.procs.lock().unwrap().remove(&5000);
        app.projects[0].driver_pid = Some(6000);
        app.observe();
        keep("5-other-driver-not-known", "which file this driver reads is not known", &mut app);
        app.projects[0].driver_pid = None;
        app.launch.as_mut().unwrap().ours_seen = false;
        keep("6-open-no-driver", "starting: no driver yet", &mut app);
        app.launch.as_mut().unwrap().ours_seen = true;
        keep("7-loop-ended", "the loop started here has ended", &mut app);
        app.launch = None;
        app.observe();
        keep("8-no-loop-started-here", "", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
    }
    const SETTLED_LOG: &str = "00:01:00 started TK-7 #17 on feat/open-tab (rex:block:1)
00:30:00 TK-7 review 1 (pr 18)
01:00:00 OWNER MERGE TK-7 pr 18 (scripts/ change)
02:00:00 started TK-1 #20 on feat/start-stop (rex:block:2)
02:30:00 NEED HUMAN TK-1 pr 25: three rounds
03:00:00 started TK-9 #27 on fix/board-env (rex:block:3)
03:20:00 TK-9 review 1 (pr 28)
03:40:00 WAIT TK-3: it touches apps/foreman/, and so does TK-1, which is still open
03:41:00 WAIT TK-10: it touches apps/foreman/, and so does TK-1, which is still open
04:00:00 started TK-12 #33 on fix/thing (rex:block:4)
04:10:00 TK-12 review 2 (pr 34)
04:20:00 MERGED TK-6 pr 22
";

    fn settled_app(tag: &str) -> (PathBuf, App, Arc<FakeSys>) {
        let dir = temp(tag);
        let sys = Arc::new(FakeSys::new(Some(rex())));
        let lines: Vec<String> = SETTLED_LOG.lines().map(str::to_string).collect();
        let (tickets, done) = data::parse_log(&lines);
        let p = Project { name: "demo".into(), slug: Some("acme/demo".into()), log: lines, tickets, done, in_handles: vec!["TK-12".into()], ..Default::default() };
        let app = App::with(vec![p], test_env(&dir), sys.clone());
        (dir, app, sys)
    }

    fn answer(sys: &FakeSys) {
        let mut gh = sys.github.lock().unwrap();
        gh.insert("repos/acme/demo/pulls/18".into(), "merged".into());
        gh.insert("repos/acme/demo/pulls/25".into(), "closed".into());
        gh.insert("repos/acme/demo/pulls/28".into(), "merged".into());
        gh.insert("search/issues?q=repo:acme/demo+is:issue+in:title+TK-3".into(), "closed".into());
        gh.insert("search/issues?q=repo:acme/demo+is:issue+in:title+TK-10".into(), "open".into());
    }

    fn ask_and_wait(app: &mut App) {
        app.ask_github(true);
        let until = Instant::now() + Duration::from_secs(5);
        while app.asking.get("demo").is_some_and(|n| *n > 0) && Instant::now() < until {
            std::thread::sleep(Duration::from_millis(10));
            app.take_answers();
        }
        assert_eq!(app.asking.get("demo"), Some(&0));
    }

    fn row<'a>(s: &'a str, id: &str) -> &'a str {
        let want = format!(" {id:<8}");
        s.lines().find(|l| l.starts_with(&want)).unwrap_or_else(|| panic!("no row for {id}:\n{s}"))
    }

    fn row_color(app: &mut App, id: &str) -> ratatui::style::Color {
        let mut t = Terminal::new(TestBackend::new(110, 30)).unwrap();
        t.draw(|f| ui::draw(f, app)).unwrap();
        let b = t.backend().buffer().clone();
        let want = format!(" {id:<8}");
        let y = (0..b.area.height).find(|y| (0..9).map(|x| b[(x, *y)].symbol().to_string()).collect::<String>() == want).unwrap();
        b[(1, y)].fg
    }

    #[test]
    fn the_tickets_view_shows_what_github_says_of_each_pr_and_issue() {
        let (dir, mut app, sys) = settled_app("settled");
        press_key(&mut app, KeyCode::Char('2'));
        let before = screen(&mut app);
        assert!(row(&before, "TK-7").contains("waits for your merge"), "{before}");
        assert!(row(&before, "TK-1").contains("needs you"), "{before}");
        assert!(row(&before, "TK-9").contains("review round 1"), "{before}");
        answer(&sys);
        ask_and_wait(&mut app);
        let s = screen(&mut app);
        assert!(row(&s, "TK-7").contains("#18    merged "), "{s}");
        assert!(row(&s, "TK-1").contains("#25    closed "), "{s}");
        assert!(row(&s, "TK-9").contains("#28    merged "), "{s}");
        assert!(row(&s, "TK-3").contains("closed "), "{s}");
        assert!(row(&s, "TK-10").contains("seen "), "{s}");
        assert!(row(&s, "TK-12").contains("review round 2"), "{s}");
        assert!(row(&s, "TK-6").contains("merged "), "{s}");
        assert_eq!(row_color(&mut app, "TK-3"), crate::theme::DIM);
        assert_eq!(row_color(&mut app, "TK-10"), crate::theme::TEXT);
        let mut asked = sys.asked.lock().unwrap().clone();
        asked.sort();
        assert_eq!(
            asked,
            [
                "repos/acme/demo/pulls/18",
                "repos/acme/demo/pulls/25",
                "repos/acme/demo/pulls/28",
                "repos/acme/demo/pulls/34",
                "search/issues?q=repo:acme/demo+is:issue+in:title+TK-10",
                "search/issues?q=repo:acme/demo+is:issue+in:title+TK-3",
            ]
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_overview_and_the_tickets_view_agree_on_what_is_settled() {
        let (dir, mut app, sys) = settled_app("settled-agree");
        answer(&sys);
        ask_and_wait(&mut app);
        let known = app.pr_state.get("demo").cloned();
        for t in &app.projects[0].tickets {
            assert_eq!(settled(known.as_ref(), t), settled_as(known.as_ref(), t).is_some(), "{}", t.id);
        }
        assert!(app.waiting().is_empty());
        assert!(screen(&mut app).contains("Needs you (0)"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_merged_answer_is_not_asked_again_and_a_closed_or_missing_one_is() {
        let (dir, mut app, sys) = settled_app("settled-again");
        answer(&sys);
        ask_and_wait(&mut app);
        sys.asked.lock().unwrap().clear();
        ask_and_wait(&mut app);
        let mut asked = sys.asked.lock().unwrap().clone();
        asked.sort();
        assert_eq!(
            asked,
            [
                "repos/acme/demo/pulls/25",
                "repos/acme/demo/pulls/34",
                "search/issues?q=repo:acme/demo+is:issue+in:title+TK-10",
                "search/issues?q=repo:acme/demo+is:issue+in:title+TK-3",
            ]
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_reopened_pr_or_issue_goes_back_to_its_log_state() {
        let (dir, mut app, sys) = settled_app("settled-reopen");
        answer(&sys);
        ask_and_wait(&mut app);
        press_key(&mut app, KeyCode::Char('2'));
        let s = screen(&mut app);
        assert!(row(&s, "TK-1").contains("#25    closed "), "{s}");
        assert!(row(&s, "TK-3").contains("closed "), "{s}");
        {
            let mut gh = sys.github.lock().unwrap();
            gh.insert("repos/acme/demo/pulls/25".into(), "open".into());
            gh.insert("search/issues?q=repo:acme/demo+is:issue+in:title+TK-3".into(), "open".into());
        }
        ask_and_wait(&mut app);
        let s = screen(&mut app);
        assert!(row(&s, "TK-1").contains("#25    needs you "), "{s}");
        assert!(row(&s, "TK-3").contains("seen "), "{s}");
        assert_eq!(row_color(&mut app, "TK-3"), crate::theme::TEXT);
        let ids: Vec<String> = app.waiting().iter().map(|t| t.id.clone()).collect();
        assert_eq!(ids, ["TK-1"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_merged_line_in_the_log_wins_over_an_older_closed_answer() {
        let (dir, mut app, sys) = settled_app("settled-log-merge");
        answer(&sys);
        ask_and_wait(&mut app);
        press_key(&mut app, KeyCode::Char('2'));
        assert!(row(&screen(&mut app), "TK-1").contains("#25    closed "));
        let p = &mut app.projects[0];
        p.log.push("05:00:00 MERGED TK-1 pr 25".into());
        let (tickets, _) = data::parse_log(&p.log);
        p.tickets = tickets;
        let s = screen(&mut app);
        assert!(row(&s, "TK-1").contains("#25    merged ") && row(&s, "TK-1").contains("05:00:00"), "{s}");
        assert_eq!(row_color(&mut app, "TK-1"), crate::theme::TEXT);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_overview_in_flight_rows_keep_the_driver_label() {
        let (dir, mut app, sys) = settled_app("settled-flight");
        answer(&sys);
        sys.github.lock().unwrap().insert("repos/acme/demo/pulls/34".into(), "merged".into());
        ask_and_wait(&mut app);
        let s = screen(&mut app);
        assert!(s.contains("In flight (1)"), "{s}");
        assert!(row(&s, "TK-12").contains("review round 2"), "{s}");
        press_key(&mut app, KeyCode::Char('2'));
        assert!(row(&screen(&mut app), "TK-12").contains("#34    merged "));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_a_ticket_with_nothing_but_wait_lines_is_looked_up_by_its_title() {
        let lines: Vec<String> = SETTLED_LOG.lines().map(str::to_string).collect();
        let (tickets, _) = data::parse_log(&lines);
        let keys: Vec<(String, Option<String>)> = tickets.iter().map(|t| (t.id.clone(), t.github_key())).collect();
        let want = |id: &str, k: Option<&str>| (id.to_string(), k.map(str::to_string));
        assert_eq!(keys, [want("TK-7", Some("18")), want("TK-1", Some("25")), want("TK-9", Some("28")), want("TK-3", Some("TK-3")), want("TK-10", Some("TK-10")), want("TK-12", Some("34")), want("TK-6", Some("22"))]);
        let later: Vec<String> = ["01:00:00 WAIT TK-3: it touches apps/foreman/", "02:00:00 started TK-3 #29 on feat/open (rex:block:1)"].iter().map(|l| l.to_string()).collect();
        let (tickets, _) = data::parse_log(&later);
        assert_eq!(tickets[0].github_key(), Some("i29".into()));
    }

    #[test]
    fn screens_for_settled_rows() {
        let shots = std::env::var("FOREMAN_SETTLED_SHOTS").ok().map(PathBuf::from);
        let keep = |name: &str, want: &str, app: &mut App| {
            let s = screen(app);
            assert!(s.contains(want), "{name} lacks {want}:\n{s}");
            if let Some(dir) = &shots {
                std::fs::create_dir_all(dir).unwrap();
                std::fs::write(dir.join(format!("{name}.svg")), svg(app)).unwrap();
            }
        };
        let (dir, mut app, sys) = settled_app("shot-settled");
        press_key(&mut app, KeyCode::Char('2'));
        keep("1-tickets-before", "waits for your merge", &mut app);
        answer(&sys);
        ask_and_wait(&mut app);
        keep("2-tickets-after", "#25    closed", &mut app);
        press_key(&mut app, KeyCode::Char('1'));
        keep("3-overview-after", "Needs you (0)", &mut app);
        {
            let mut gh = sys.github.lock().unwrap();
            gh.insert("repos/acme/demo/pulls/25".into(), "open".into());
            gh.insert("search/issues?q=repo:acme/demo+is:issue+in:title+TK-3".into(), "open".into());
        }
        ask_and_wait(&mut app);
        press_key(&mut app, KeyCode::Char('2'));
        keep("4-tickets-reopened", "#25    needs you", &mut app);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
