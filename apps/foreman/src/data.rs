use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use toml_edit::{DocumentMut, Item, Table, value};

pub const HARNESSES: [&str; 3] = ["claude", "codex", "opencode"];
pub const ROLES: [&str; 3] = ["orchestrator", "implementer", "reviewer"];
pub const SKILL: &str = ".agents/skills/run-tickets";
pub const OLD_SKILL: &str = ".claude/skills/run-tickets";

pub fn skill_dir(repo: &Path) -> PathBuf {
    let new = repo.join(SKILL);
    if new.exists() || !repo.join(OLD_SKILL).exists() { new } else { repo.join(OLD_SKILL) }
}
pub const NEW_FILE: &str = "# Which harness and model each role of the ticket loop runs on.\n# harness is claude, codex or opencode. Leave model out for the harness's default.\n";

#[derive(Clone, Debug, PartialEq)]
pub enum Phase {
    Implementing,
    Review(u32),
    Respond(u32),
    Approved,
    OwnerMerge,
    NeedHuman,
    Merged,
    Other(String),
}

impl Phase {
    pub fn label(&self) -> String {
        match self {
            Phase::Implementing => "implementing".into(),
            Phase::Review(n) => format!("review round {n}"),
            Phase::Respond(n) => format!("answering round {n}"),
            Phase::Approved => "approved, merging".into(),
            Phase::OwnerMerge => "waits for your merge".into(),
            Phase::NeedHuman => "needs you".into(),
            Phase::Merged => "merged".into(),
            Phase::Other(s) => s.clone(),
        }
    }
}

#[derive(Clone, Debug)]
pub struct Ticket {
    pub id: String,
    pub issue: String,
    pub branch: String,
    pub pr: String,
    pub phase: Phase,
    pub stalled: bool,
    pub why: String,
    pub last: String,
    pub history: Vec<String>,
}

impl Ticket {
    pub fn github_key(&self) -> Option<String> {
        if !self.pr.is_empty() {
            Some(self.pr.clone())
        } else if !self.issue.is_empty() {
            Some(format!("i{}", self.issue))
        } else if self.only_waits() {
            Some(self.id.clone())
        } else {
            None
        }
    }

    pub fn only_waits(&self) -> bool {
        !self.history.is_empty() && self.history.iter().all(|l| l.split_whitespace().nth(1) == Some("WAIT"))
    }

    pub fn needs_owner(&self) -> bool {
        matches!(self.phase, Phase::OwnerMerge | Phase::NeedHuman) || (self.stalled && self.phase != Phase::Merged)
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Role {
    pub name: String,
    pub harness: String,
    pub model: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Config {
    pub roles: Vec<Role>,
    pub advisor: bool,
    pub compact_at: String,
}

impl Default for Config {
    fn default() -> Config {
        Config { roles: ROLES.iter().map(|n| Role { name: n.to_string(), harness: "claude".into(), model: String::new() }).collect(), advisor: false, compact_at: "200000".into() }
    }
}

pub fn compact_ok(v: &str) -> bool {
    v == "off" || (v.chars().all(|c| c.is_ascii_digit()) && v.parse::<u64>().is_ok_and(|n| n >= 100000))
}

impl Config {
    pub fn check(&self) -> Result<(), String> {
        for r in &self.roles {
            if !HARNESSES.contains(&r.harness.as_str()) {
                return Err(format!("{} has the harness {}, which is not claude, codex or opencode", r.name, r.harness));
            }
            if r.name == "orchestrator" && r.harness != "claude" {
                return Err("the orchestrator runs on claude only".into());
            }
            if r.model.contains(['"', '\n']) {
                return Err(format!("the model of {} has a quote or a line break in it", r.name));
            }
        }
        if !compact_ok(&self.compact_at) {
            return Err(format!("the compact size is a token count of 100000 or more, or off, not {}", self.compact_at));
        }
        Ok(())
    }
}

#[derive(Default)]
pub struct Project {
    pub name: String,
    pub state_dir: PathBuf,
    pub repo: Option<PathBuf>,
    pub slug: Option<String>,
    pub github: Option<String>,
    pub log: Vec<String>,
    pub tickets: Vec<Ticket>,
    pub in_handles: Vec<String>,
    pub config: Option<Config>,
    pub editable: bool,
    pub config_note: String,
    pub config_root: PathBuf,
    pub config_mine: bool,
    pub driver_pid: Option<u32>,
    pub done: bool,
}

pub fn is_ticket_id(word: &str) -> bool {
    let w = word.trim_end_matches(':');
    match w.rsplit_once('-') {
        Some((head, tail)) => {
            !head.is_empty()
                && head.chars().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit())
                && head.chars().next().is_some_and(|c| c.is_ascii_uppercase())
                && !tail.is_empty()
                && tail.chars().all(|c| c.is_ascii_digit())
        }
        None => false,
    }
}

fn after<'a>(words: &[&'a str], key: &str) -> Option<&'a str> {
    words.iter().position(|w| *w == key).and_then(|i| words.get(i + 1)).copied()
}

pub fn parse_log(lines: &[String]) -> (Vec<Ticket>, bool) {
    let mut order: Vec<String> = Vec::new();
    let mut map: HashMap<String, Ticket> = HashMap::new();
    let mut done = false;
    for line in lines {
        let Some((time, rest)) = line.split_once(' ') else { continue };
        let words: Vec<&str> = rest.split_whitespace().collect();
        if rest.starts_with("LOOP DONE") {
            done = true;
            continue;
        }
        let Some(idx) = words.iter().position(|w| is_ticket_id(w)) else { continue };
        done = false;
        let id = words[idx].trim_end_matches(':').to_string();
        let t = map.entry(id.clone()).or_insert_with(|| {
            order.push(id.clone());
            Ticket { id: id.clone(), issue: String::new(), branch: String::new(), pr: String::new(), phase: Phase::Other("seen".into()), stalled: false, why: String::new(), last: String::new(), history: Vec::new() }
        });
        t.last = time.to_string();
        t.history.push(line.clone());
        if let Some(pr) = after(&words, "pr").or_else(|| words.iter().find_map(|w| w.strip_prefix("(pr")).filter(|s| !s.is_empty())) {
            let pr = pr.trim_matches(|c: char| !c.is_ascii_digit());
            if !pr.is_empty() {
                t.pr = pr.to_string();
            }
        }
        if let Some(i) = words.iter().position(|w| *w == "(pr") {
            if let Some(n) = words.get(i + 1) {
                let n = n.trim_matches(|c: char| !c.is_ascii_digit());
                if !n.is_empty() {
                    t.pr = n.to_string();
                }
            }
        }
        let head = words[..idx].join(" ");
        let tail: Vec<&str> = words[idx + 1..].to_vec();
        match head.as_str() {
            "started" => {
                t.phase = Phase::Implementing;
                t.stalled = false;
                t.why.clear();
                t.pr.clear();
                if let Some(n) = tail.first().and_then(|w| w.strip_prefix('#')) {
                    t.issue = n.to_string();
                }
                if let Some(b) = after(&tail, "on") {
                    t.branch = b.to_string();
                }
            }
            "MERGED" => {
                t.phase = Phase::Merged;
                t.stalled = false;
            }
            "OWNER MERGE" => {
                t.phase = Phase::OwnerMerge;
                t.why = rest.split_once('(').map(|(_, w)| w.trim_end_matches(')').to_string()).unwrap_or_default();
            }
            "NEED HUMAN" => {
                t.phase = Phase::NeedHuman;
                t.why = rest.split_once(": ").map(|(_, w)| w.to_string()).unwrap_or_default();
            }
            "STALL" => {
                t.stalled = true;
                t.why = rest.split_once(": ").map(|(_, w)| w.to_string()).unwrap_or_default();
            }
            "" => match tail.first().copied() {
                Some("wait-impl") => t.phase = Phase::Implementing,
                Some("review") => t.phase = Phase::Review(tail.get(1).and_then(|n| n.parse().ok()).unwrap_or(1)),
                Some("respond") => t.phase = Phase::Respond(tail.get(1).and_then(|n| n.parse().ok()).unwrap_or(1)),
                Some("resolved") | Some("merge") => {
                    if !matches!(t.phase, Phase::OwnerMerge | Phase::NeedHuman | Phase::Merged) {
                        t.phase = Phase::Approved
                    }
                }
                Some(other) if !matches!(t.phase, Phase::OwnerMerge | Phase::NeedHuman | Phase::Merged) => {
                    t.phase = Phase::Other(other.trim_end_matches(':').to_string())
                }
                _ => {}
            },
            _ => {}
        }
    }
    let tickets = order.into_iter().filter_map(|id| map.remove(&id)).collect();
    (tickets, done)
}

pub fn parse_config(text: &str) -> Result<Config, String> {
    let doc: DocumentMut = text.parse().map_err(|e: toml_edit::TomlError| e.message().to_string())?;
    let mut roles = Vec::new();
    if let Some(table) = doc.get("roles").and_then(|r| r.as_table_like()) {
        for (name, entry) in table.iter() {
            roles.push(Role {
                name: name.to_string(),
                harness: entry.get("harness").and_then(|v| v.as_str()).unwrap_or("claude").to_string(),
                model: entry.get("model").and_then(|v| v.as_str()).unwrap_or("").to_string(),
            });
        }
    }
    for name in ROLES {
        if !roles.iter().any(|r| r.name == name) {
            roles.push(Role { name: name.to_string(), harness: "claude".into(), model: String::new() });
        }
    }
    roles.sort_by_key(|r| (ROLES.iter().position(|o| *o == r.name).unwrap_or(9), r.name.clone()));
    let claude = doc.get("harness").and_then(|h| h.get("claude"));
    let advisor = claude.and_then(|c| c.get("advisor")).and_then(|v| v.as_bool()).unwrap_or(false);
    let compact_at = match claude.and_then(|c| c.get("compact_at")) {
        None => "200000".to_string(),
        Some(v) => match (v.as_integer(), v.as_str(), v.as_bool()) {
            (Some(n), _, _) => n.to_string(),
            (_, Some(s), _) => s.to_string(),
            (_, _, Some(false)) => "off".to_string(),
            _ => v.to_string().trim().to_string(),
        },
    };
    Ok(Config { roles, advisor, compact_at })
}

fn table_in<'a>(parent: &'a mut Table, key: &str, implicit: bool) -> Result<&'a mut Table, String> {
    let item = parent.entry(key).or_insert_with(|| {
        let mut t = Table::new();
        t.set_implicit(implicit);
        Item::Table(t)
    });
    item.as_table_mut().ok_or_else(|| format!("{key} is not a table in this file, so it is left alone"))
}

pub fn new_file(cfg: &Config) -> Result<String, String> {
    Ok(format!("{NEW_FILE}\n{}", apply_config("", cfg)?))
}

pub fn apply_config(text: &str, cfg: &Config) -> Result<String, String> {
    cfg.check()?;
    let mut doc: DocumentMut = text.parse().map_err(|e: toml_edit::TomlError| e.message().to_string())?;
    let was = parse_config(text)?;
    for r in &cfg.roles {
        let old = was.roles.iter().find(|o| o.name == r.name);
        let listed = doc.get("roles").and_then(|x| x.get(&r.name)).is_some();
        if old == Some(r) || (!listed && r.harness == "claude" && r.model.is_empty()) {
            continue;
        }
        let roles = table_in(doc.as_table_mut(), "roles", true)?;
        let entry = table_in(roles, &r.name, false)?;
        if old.is_none_or(|o| o.harness != r.harness) || !entry.contains_key("harness") && r.harness != "claude" {
            entry.insert("harness", value(r.harness.as_str()));
        }
        if r.model.is_empty() {
            entry.remove("model");
        } else if old.is_none_or(|o| o.model != r.model) {
            entry.insert("model", value(r.model.as_str()));
        }
    }
    if was.advisor != cfg.advisor || was.compact_at != cfg.compact_at {
        let harness = table_in(doc.as_table_mut(), "harness", true)?;
        let claude = table_in(harness, "claude", false)?;
        if was.advisor != cfg.advisor {
            claude.insert("advisor", value(cfg.advisor));
        }
        if was.compact_at != cfg.compact_at {
            match cfg.compact_at.parse::<i64>() {
                Ok(n) => claude.insert("compact_at", value(n)),
                Err(_) => claude.insert("compact_at", value("off")),
            };
        }
    }
    Ok(doc.to_string())
}

fn run(cmd: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(cmd).args(args).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn slug_from_url(url: &str) -> Option<String> {
    let url = url.trim().trim_end_matches(".git");
    let rest = url.strip_prefix("https://github.com/").or_else(|| url.strip_prefix("git@github.com:"))?;
    let parts: Vec<&str> = rest.split('/').collect();
    (parts.len() == 2 && parts.iter().all(|p| !p.is_empty())).then(|| format!("{}/{}", parts[0], parts[1]))
}

fn origin_of(repo: &Path) -> Option<String> {
    run("git", &["-C", &repo.to_string_lossy(), "remote", "get-url", "origin"])
}

fn slug_of(url: &str) -> Option<String> {
    let tail = url.trim_end_matches(".git").rsplit(['/', ':']).take(2).collect::<Vec<_>>();
    (tail.len() == 2).then(|| format!("{}/{}", tail[1], tail[0]))
}

pub fn driver_for(repo: &Path) -> Option<u32> {
    crate::session::repo_driver(&crate::session::RealSys::new(), repo)
}

impl Project {
    pub fn load(state_dir: &Path, projects: &Path, config_root: &Path) -> Project {
        let dir_name = state_dir.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
        let name = dir_name.trim_end_matches("-loop").to_string();
        let repo = Some(projects.join(&name)).filter(|p| p.join(".git").exists());
        let origin = repo.as_deref().and_then(origin_of);
        let mut p = Project { name, state_dir: state_dir.to_path_buf(), slug: origin.as_deref().and_then(slug_of), github: origin.as_deref().and_then(slug_from_url), repo, config_root: config_root.to_path_buf(), ..Default::default() };
        p.refresh();
        p
    }

    pub fn github_now(&self) -> Option<String> {
        self.repo.as_deref().filter(|r| r.join(".git").exists()).and_then(origin_of).as_deref().and_then(slug_from_url)
    }

    pub fn refresh(&mut self) {
        let text = fs::read_to_string(self.state_dir.join("loop.log")).unwrap_or_default();
        self.log = text.lines().map(str::to_string).collect();
        let (tickets, done) = parse_log(&self.log);
        self.tickets = tickets;
        self.done = done;
        self.in_handles = fs::read_to_string(self.state_dir.join("loop-handles.json"))
            .ok()
            .and_then(|t| serde_json::from_str::<serde_json::Value>(&t).ok())
            .and_then(|v| v.as_object().map(|o| o.values().filter_map(|e| e.get("tid").and_then(|x| x.as_str()).map(str::to_string)).collect()))
            .unwrap_or_default();
        self.config = None;
        self.editable = false;
        self.config_mine = false;
        let own = self.own_config();
        self.config_note = match &self.repo {
            None => "no repo found for this state folder, so its config is not shown".into(),
            Some(repo) => {
                let skill = skill_dir(repo);
                self.editable = skill.join("agents.py").exists();
                self.config_mine = own.as_ref().is_some_and(|o| o.exists());
                let path = own.filter(|_| self.config_mine).unwrap_or_else(|| skill.join("agents.toml"));
                match fs::read_to_string(&path) {
                    Err(_) if self.editable => {
                        self.config = Some(Config::default());
                        "no agents.toml yet: these are the loop's defaults, and s writes your own file".into()
                    }
                    Err(_) => "this repo's loop does not read an agents.toml (no agents.py beside agent.sh), so there is nothing to set here".into(),
                    Ok(text) => match parse_config(&text) {
                        Ok(cfg) => {
                            self.config = Some(cfg);
                            if self.editable { String::new() } else { "this repo's loop has no agents.py to read the file, so it is shown and not changed".into() }
                        }
                        Err(e) => {
                            self.editable = false;
                            format!("{} does not parse, fix it by hand: {e}", path.display())
                        }
                    },
                }
            }
        };
        self.driver_pid = self.repo.as_deref().and_then(driver_for);
    }

    pub fn check_open(sys: &dyn crate::session::Sys, slug: &str, keys: &[String]) -> HashMap<String, String> {
        let mut found = HashMap::new();
        for key in keys {
            let (path, jq) = if let Some(issue) = key.strip_prefix('i') {
                (format!("repos/{slug}/issues/{issue}"), ".state".to_string())
            } else if key.chars().all(|c| c.is_ascii_digit()) {
                (format!("repos/{slug}/pulls/{key}"), "if .merged then \"merged\" else .state end".to_string())
            } else {
                (format!("search/issues?q=repo:{slug}+is:issue+in:title+{key}"), format!("[.items[] | select((.title | split(\" \")[0] | rtrimstr(\":\")) == \"{key}\")][0].state // empty"))
            };
            if let Some(out) = sys.github(&path, &jq).filter(|s| !s.is_empty()) {
                found.insert(key.clone(), out);
            }
        }
        found
    }
}

pub fn discover(state_root: &Path, projects: &Path, config_root: &Path) -> Vec<Project> {
    let mut dirs: Vec<PathBuf> = fs::read_dir(state_root)
        .map(|rd| rd.filter_map(|e| e.ok().map(|e| e.path())).filter(|p| p.file_name().is_some_and(|n| n.to_string_lossy().ends_with("-loop")) && p.join("loop.log").exists()).collect())
        .unwrap_or_default();
    dirs.sort();
    dirs.iter().map(|d| Project::load(d, projects, config_root)).collect()
}

pub fn default_config_root() -> PathBuf {
    let base = std::env::var("XDG_CONFIG_HOME").ok().filter(|v| !v.is_empty()).map(PathBuf::from);
    base.unwrap_or_else(|| PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".config")).join("foreman")
}

pub fn for_eyes(path: &Path) -> String {
    let text = path.to_string_lossy().to_string();
    match std::env::var("HOME").ok().filter(|h| !h.is_empty()).and_then(|h| text.strip_prefix(&h).map(str::to_string)) {
        Some(rest) if rest.starts_with('/') => format!("~{rest}"),
        _ => text,
    }
}

pub fn for_shell(path: &Path) -> String {
    let text = path.to_string_lossy().to_string();
    match std::env::var("HOME").ok().filter(|h| !h.is_empty()).and_then(|h| text.strip_prefix(&h).map(str::to_string)) {
        Some(rest) if rest.starts_with('/') => format!("\"$HOME{rest}\""),
        _ => format!("\"{text}\""),
    }
}

impl Project {
    pub fn own_config(&self) -> Option<PathBuf> {
        if self.config_root.as_os_str().is_empty() || self.name.is_empty() {
            return None;
        }
        Some(self.config_root.join(&self.name).join("agents.toml"))
    }

    pub fn save_config(&self, cfg: &Config) -> Result<PathBuf, String> {
        let repo = self.repo.as_ref().ok_or("no repo found for this project")?;
        if !self.editable {
            return Err("this repo's loop does not read an agents.toml".into());
        }
        let path = self.own_config().ok_or("no folder to keep your config in")?;
        let seed = fs::read_to_string(&path).or_else(|_| fs::read_to_string(skill_dir(repo).join("agents.toml")));
        let new = match seed {
            Ok(old) => apply_config(&old, cfg)?,
            Err(_) => new_file(cfg)?,
        };
        if let Some(dir) = path.parent() {
            fs::create_dir_all(dir).map_err(|e| format!("could not make {}: {e}", dir.display()))?;
        }
        let tmp = path.with_extension("toml.tmp");
        fs::write(&tmp, new).and_then(|_| fs::rename(&tmp, &path)).map_err(|e| format!("could not write {}: {e}", path.display()))?;
        Ok(path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lines(s: &str) -> Vec<String> {
        s.lines().map(|l| l.trim().to_string()).filter(|l| !l.is_empty()).collect()
    }

    #[test]
    fn the_tickets_the_driver_holds_come_from_its_handles_file() {
        let dir = std::env::temp_dir().join(format!("foreman-test-{}-handles", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("loop.log"), "09:00:00 started TK-2 #12 on feat/x (plain:1)\n").unwrap();
        fs::write(dir.join("loop-handles.json"), r#"{"feat/x": {"tid": "TK-2", "issue": "12", "impl": "plain:1", "review": ""}, "feat/y": {"issue": "13"}}"#).unwrap();
        let mut p = Project { name: "demo".into(), state_dir: dir.clone(), ..Default::default() };
        p.refresh();
        assert_eq!(p.in_handles, vec!["TK-2".to_string()]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_repo_with_its_skills_in_the_old_folder_is_still_read() {
        let dir = std::env::temp_dir().join(format!("foreman-test-{}-old", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let skill = dir.join(OLD_SKILL);
        fs::create_dir_all(&skill).unwrap();
        fs::write(skill.join("agents.py"), "").unwrap();
        fs::write(skill.join("agents.toml"), "[roles.reviewer]\nharness = \"codex\"\n").unwrap();
        let mut p = Project { name: "demo".into(), repo: Some(dir.clone()), ..Default::default() };
        p.refresh();
        assert!(p.editable);
        assert_eq!(p.config.as_ref().unwrap().roles.iter().find(|r| r.name == "reviewer").unwrap().harness, "codex");
        fs::create_dir_all(dir.join(SKILL)).unwrap();
        fs::write(dir.join(SKILL).join("agents.toml"), "[roles.reviewer]\nharness = \"opencode\"\n").unwrap();
        p.refresh();
        assert!(!p.editable);
        assert_eq!(p.config.as_ref().unwrap().roles.iter().find(|r| r.name == "reviewer").unwrap().harness, "opencode");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_path_under_home_is_shown_short() {
        let home = std::env::var("HOME").unwrap();
        assert_eq!(for_eyes(&Path::new(&home).join("Projects/demo")), "~/Projects/demo");
        assert_eq!(for_eyes(Path::new("/opt/demo")), "/opt/demo");
    }

    #[test]
    fn ids() {
        assert!(is_ticket_id("TK-131"));
        assert!(is_ticket_id("AB-2:"));
        assert!(!is_ticket_id("wait-impl"));
        assert!(!is_ticket_id("FOLLOW-UP"));
        assert!(!is_ticket_id("pr-9x"));
    }

    #[test]
    fn a_ticket_from_start_to_merge() {
        let (t, done) = parse_log(&lines(
            "22:50:58 started TK-132 #363 on feat/paywall (rex:block:1)
             22:55:00 TK-132 wait-impl (pr -)
             01:28:40 TK-132 review 1 (pr 365)
             01:40:00 TK-132 respond 1 (pr 365)
             01:45:00 TK-132 review 2 (pr 365)
             01:49:40 MERGED TK-132 pr 365
             01:49:50 closed TK-132 tabs
             01:50:00 LOOP DONE",
        ));
        assert_eq!(t.len(), 1);
        assert_eq!((t[0].issue.as_str(), t[0].branch.as_str(), t[0].pr.as_str()), ("363", "feat/paywall", "365"));
        assert_eq!(t[0].phase, Phase::Merged);
        assert!(!t[0].needs_owner());
        assert!(done);
        assert_eq!(t[0].history.len(), 7);
    }

    #[test]
    fn what_waits_on_the_owner() {
        let (t, done) = parse_log(&lines(
            "01:49:40 OWNER MERGE TK-1 pr 5 (docs/specs/SPEC-016.md)
             02:00:00 NEED HUMAN TK-2 pr 6: three review rounds
             02:10:00 TK-3 review 1 (pr 7)
             03:00:00 STALL TK-4 pr 8: approved 45 min ago and still not merged
             03:10:00 FOLLOW-UP TK-9: TK-9 #1 closed, follow-up #2",
        ));
        let waiting: Vec<&str> = t.iter().filter(|x| x.needs_owner()).map(|x| x.id.as_str()).collect();
        assert_eq!(waiting, ["TK-1", "TK-2", "TK-4"]);
        assert_eq!(t[0].why, "docs/specs/SPEC-016.md");
        assert_eq!(t[1].why, "three review rounds");
        assert_eq!(t[2].phase, Phase::Review(1));
        assert!(!done);
    }

    #[test]
    fn a_restart_clears_the_old_state() {
        let (t, _) = parse_log(&lines(
            "02:00:00 NEED HUMAN TK-2 pr 6: blocked
             09:00:00 started TK-2 #40 on fix/x (rex:block:2)",
        ));
        assert_eq!(t[0].phase, Phase::Implementing);
        assert!(!t[0].needs_owner());
        assert_eq!(t[0].pr, "");
    }

    const FILE: &str = "# who runs what\n[roles.reviewer]\nharness = \"codex\"\nmodel = \"gpt-6.2-sol\"\n\n# the lead\n[roles.orchestrator]\nmodel = \"claude-opus-5-5\"\n\n[harness.claude]\nadvisor = false\ncompact_at = 200000\n";

    #[test]
    fn roles_from_the_config_file() {
        let cfg = parse_config(FILE).unwrap();
        let got: Vec<(&str, &str, &str)> = cfg.roles.iter().map(|r| (r.name.as_str(), r.harness.as_str(), r.model.as_str())).collect();
        assert_eq!(got, [("orchestrator", "claude", "claude-opus-5-5"), ("implementer", "claude", ""), ("reviewer", "codex", "gpt-6.2-sol")]);
        assert_eq!((cfg.advisor, cfg.compact_at.as_str()), (false, "200000"));
        assert!(parse_config("[roles").is_err());
        assert_eq!(parse_config("").unwrap(), Config::default());
    }

    #[test]
    fn a_change_is_written_and_the_rest_of_the_file_stays() {
        let mut cfg = parse_config(FILE).unwrap();
        assert_eq!(apply_config(FILE, &cfg).unwrap(), FILE);
        cfg.roles[1].harness = "opencode".into();
        cfg.roles[1].model = "opencode/deepseek-v4.1-flash".into();
        cfg.roles[2].harness = "claude".into();
        cfg.roles[2].model.clear();
        cfg.advisor = true;
        cfg.compact_at = "off".into();
        let out = apply_config(FILE, &cfg).unwrap();
        assert!(out.contains("# who runs what") && out.contains("# the lead"), "{out}");
        assert!(out.contains("[roles.implementer]\nharness = \"opencode\"\nmodel = \"opencode/deepseek-v4.1-flash\""), "{out}");
        assert!(out.contains("[roles.reviewer]\nharness = \"claude\"\n\n"), "{out}");
        assert!(out.contains("advisor = true\ncompact_at = \"off\""), "{out}");
        assert_eq!(parse_config(&out).unwrap(), cfg);
        let odd = "[roles.reviewer]\nharness=\"codex\"   # trying it\nmodel = \"gpt-6.2-sol\"\n[harness.claude]\ncompact_at = 200000  # tokens\n";
        let mut cfg = parse_config(odd).unwrap();
        assert_eq!(apply_config(odd, &cfg).unwrap(), odd);
        cfg.roles[2].model = "other".into();
        let out = apply_config(odd, &cfg).unwrap();
        assert!(out.contains("harness=\"codex\"   # trying it") && out.contains("compact_at = 200000  # tokens") && out.contains("model = \"other\""), "{out}");
        let fresh = new_file(&Config::default()).unwrap();
        assert_eq!(fresh, format!("{NEW_FILE}\n"));
        let fresh = new_file(&Config { advisor: true, ..Config::default() }).unwrap();
        assert!(fresh.starts_with(NEW_FILE) && fresh.contains("[harness.claude]\nadvisor = true") && !fresh.contains("[roles"), "{fresh}");
    }

    #[test]
    fn a_bad_value_is_refused() {
        let mut cfg = Config::default();
        cfg.roles[0].harness = "codex".into();
        assert!(apply_config("", &cfg).unwrap_err().contains("orchestrator"));
        let mut cfg = Config::default();
        cfg.roles[1].harness = "cursor".into();
        assert!(apply_config("", &cfg).is_err());
        for bad in ["5000", "lots", ""] {
            let cfg = Config { compact_at: bad.into(), ..Config::default() };
            assert!(apply_config("", &cfg).is_err(), "{bad}");
        }
        assert!(apply_config("roles = 3\n", &Config { roles: vec![Role { name: "reviewer".into(), harness: "codex".into(), model: String::new() }], ..Config::default() }).is_err());
    }
}
