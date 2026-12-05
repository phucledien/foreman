mod data;
mod theme;
mod ui;

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::{Duration, Instant};

use ratatui::DefaultTerminal;
use ratatui::crossterm::event::{self, Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers};

use data::Project;

pub const VIEWS: [&str; 4] = ["Overview", "Tickets", "Log", "Config"];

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
    tx: Sender<(String, HashMap<String, String>)>,
    rx: Receiver<(String, HashMap<String, String>)>,
}

pub fn settled(known: Option<&HashMap<String, String>>, t: &data::Ticket) -> bool {
    t.github_key().and_then(|k| known.and_then(|m| m.get(&k))).is_some_and(|s| s != "open")
}

impl App {
    pub fn new(projects: Vec<Project>) -> App {
        let (tx, rx) = channel();
        App { projects, project: 0, view: 0, row: 0, log_up: 0, help: false, message: String::new(), draft: None, input: None, pr_state: HashMap::new(), asked: HashMap::new(), asking: HashMap::new(), tx, rx }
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
        self.ask_github(false);
    }

    fn ask_github(&mut self, force: bool) {
        for p in &self.projects {
            let Some(slug) = p.slug.clone() else { continue };
            let keys: Vec<String> = p.tickets.iter().filter(|t| t.needs_owner()).filter_map(|t| t.github_key()).collect();
            if keys.is_empty() || (!force && self.asked.get(&p.name) == Some(&keys)) {
                continue;
            }
            self.asked.insert(p.name.clone(), keys.clone());
            for part in keys.chunks(keys.len().div_ceil(6)) {
                let (tx, name, slug, part) = (self.tx.clone(), p.name.clone(), slug.clone(), part.to_vec());
                *self.asking.entry(p.name.clone()).or_default() += 1;
                std::thread::spawn(move || {
                    let _ = tx.send((name, Project::check_open(&slug, &part)));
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
            self.message = "the config has changes that are not saved: s saves them, u drops them".into();
            return true;
        }
        match key.code {
            KeyCode::Char('q') => return false,
            KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => return false,
            KeyCode::Char('?') => self.help = true,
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
                self.message = "read again, asking GitHub about the waiting PRs".into();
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
            "--state-root" => state_root = args.next().map(PathBuf::from).unwrap_or(state_root),
            "--projects" => projects = args.next().map(PathBuf::from).unwrap_or(projects),
            "--config-root" => config_root = args.next().map(PathBuf::from).unwrap_or(config_root),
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
        let known = p.slug.as_deref().map(|slug| Project::check_open(slug, &keys));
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
}
