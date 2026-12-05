use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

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
        } else {
            None
        }
    }

    pub fn needs_owner(&self) -> bool {
        matches!(self.phase, Phase::OwnerMerge | Phase::NeedHuman) || (self.stalled && self.phase != Phase::Merged)
    }
}

#[derive(Clone, Debug, Default)]
pub struct Role {
    pub name: String,
    pub harness: String,
    pub model: String,
}

#[derive(Default)]
pub struct Project {
    pub name: String,
    pub state_dir: PathBuf,
    pub repo: Option<PathBuf>,
    pub slug: Option<String>,
    pub log: Vec<String>,
    pub tickets: Vec<Ticket>,
    pub in_handles: Vec<String>,
    pub roles: Vec<Role>,
    pub claude_limits: String,
    pub config_note: String,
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

pub fn parse_roles(text: &str) -> Result<(Vec<Role>, String), String> {
    let value: toml::Value = text.parse().map_err(|e: toml::de::Error| e.message().to_string())?;
    let mut roles = Vec::new();
    if let Some(table) = value.get("roles").and_then(|r| r.as_table()) {
        for (name, entry) in table {
            roles.push(Role {
                name: name.clone(),
                harness: entry.get("harness").and_then(|v| v.as_str()).unwrap_or("claude").to_string(),
                model: entry.get("model").and_then(|v| v.as_str()).unwrap_or("the harness's default").to_string(),
            });
        }
    }
    let order = ["orchestrator", "implementer", "reviewer"];
    roles.sort_by_key(|r| (order.iter().position(|o| *o == r.name).unwrap_or(9), r.name.clone()));
    let claude = value.get("harness").and_then(|h| h.get("claude"));
    let advisor = claude.and_then(|c| c.get("advisor")).and_then(|v| v.as_bool()).unwrap_or(false);
    let compact = claude.and_then(|c| c.get("compact_at")).map(|v| v.to_string().trim_matches('"').to_string()).unwrap_or_else(|| "200000".into());
    Ok((roles, format!("advisor {} · context summarized at {}", if advisor { "on" } else { "off" }, compact)))
}

fn run(cmd: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(cmd).args(args).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

fn slug_of(repo: &Path) -> Option<String> {
    let url = run("git", &["-C", &repo.to_string_lossy(), "remote", "get-url", "origin"])?;
    let tail = url.trim_end_matches(".git").rsplit(['/', ':']).take(2).collect::<Vec<_>>();
    (tail.len() == 2).then(|| format!("{}/{}", tail[1], tail[0]))
}

fn driver_for(repo: &Path) -> Option<u32> {
    let pids = run("pgrep", &["-f", "run-tickets/loop.py"])?;
    let want = format!("n{}", repo.to_string_lossy());
    pids.lines().filter_map(|p| p.trim().parse::<u32>().ok()).find(|pid| {
        let pid = pid.to_string();
        run("ps", &["-o", "comm=", "-p", &pid]).is_some_and(|c| c.to_lowercase().contains("python"))
            && run("lsof", &["-a", "-d", "cwd", "-p", &pid, "-Fn"]).is_some_and(|o| o.lines().any(|l| l == want))
    })
}

impl Project {
    pub fn load(state_dir: &Path, projects: &Path) -> Project {
        let dir_name = state_dir.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
        let name = dir_name.trim_end_matches("-loop").to_string();
        let repo = Some(projects.join(&name)).filter(|p| p.join(".git").exists());
        let mut p = Project { name, state_dir: state_dir.to_path_buf(), slug: repo.as_deref().and_then(slug_of), repo, ..Default::default() };
        p.refresh();
        p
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
            .and_then(|v| v.as_object().map(|o| o.values().filter_map(|e| e.get("vk").and_then(|x| x.as_str()).map(str::to_string)).collect()))
            .unwrap_or_default();
        self.roles.clear();
        self.claude_limits.clear();
        self.config_note = match &self.repo {
            None => "no repo found for this state folder, so its config is not shown".into(),
            Some(repo) => match fs::read_to_string(repo.join(".claude/skills/run-tickets/agents.toml")) {
                Err(_) => "no agents.toml in this repo's main checkout: every role runs on the loop's built-in default".into(),
                Ok(text) => match parse_roles(&text) {
                    Ok((roles, limits)) => {
                        self.roles = roles;
                        self.claude_limits = limits;
                        String::new()
                    }
                    Err(e) => format!("agents.toml does not parse: {e}"),
                },
            },
        };
        self.driver_pid = self.repo.as_deref().and_then(driver_for);
    }

    pub fn check_open(slug: &str, keys: &[String]) -> HashMap<String, String> {
        let mut found = HashMap::new();
        for key in keys {
            let path = match key.strip_prefix('i') {
                Some(issue) => format!("repos/{slug}/issues/{issue}"),
                None => format!("repos/{slug}/pulls/{key}"),
            };
            if let Some(out) = run("gh", &["api", &path, "--jq", "if .merged then \"merged\" else .state end"]) {
                found.insert(key.clone(), out);
            }
        }
        found
    }
}

pub fn discover(state_root: &Path, projects: &Path) -> Vec<Project> {
    let mut dirs: Vec<PathBuf> = fs::read_dir(state_root)
        .map(|rd| rd.filter_map(|e| e.ok().map(|e| e.path())).filter(|p| p.file_name().is_some_and(|n| n.to_string_lossy().ends_with("-loop")) && p.join("loop.log").exists()).collect())
        .unwrap_or_default();
    dirs.sort();
    dirs.iter().map(|d| Project::load(d, projects)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lines(s: &str) -> Vec<String> {
        s.lines().map(|l| l.trim().to_string()).filter(|l| !l.is_empty()).collect()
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

    #[test]
    fn roles_from_the_config_file() {
        let (roles, limits) = parse_roles(
            "[roles.reviewer]\nharness = \"codex\"\nmodel = \"gpt-6.2-sol\"\n[roles.orchestrator]\nmodel = \"claude-opus-5-5\"\n[roles.implementer]\nharness = \"opencode\"\n[harness.claude]\nadvisor = false\ncompact_at = 200000\n",
        )
        .unwrap();
        let got: Vec<(&str, &str)> = roles.iter().map(|r| (r.name.as_str(), r.harness.as_str())).collect();
        assert_eq!(got, [("orchestrator", "claude"), ("implementer", "opencode"), ("reviewer", "codex")]);
        assert_eq!(limits, "advisor off · context summarized at 200000");
        assert!(parse_roles("[roles").is_err());
    }
}
