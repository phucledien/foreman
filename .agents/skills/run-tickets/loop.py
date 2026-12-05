"""loop.py - the ticket loop driver for the run-tickets skill.

    python3 .agents/skills/run-tickets/loop.py          run passes until no branch is in flight
    python3 .agents/skills/run-tickets/loop.py --once   run one pass and exit
    python3 .agents/skills/run-tickets/loop.py --sweep  close the agents of finished tickets and exit
    python3 .agents/skills/run-tickets/loop.py --help

Run it from the main checkout; it finds the repo root from its own path. Each pass reads
every branch it started (state.sh), starts reviewers, passes rounds on through agent.sh,
merges approved PRs with scripts/pr-merge.sh, hands tickets to the owner, then fills free
slots from Ready (scripts/board.sh). It starts, talks to and closes agents only through
agent.sh.

After a merge (and its follow-up issue, if one is owed) it closes the ticket's implementer
and reviewer and logs "closed <id> tabs". A merged branch stays in loop-handles.json,
marked merged, until its agents are closed. A ticket handed to the owner (OWNER MERGE,
NEED HUMAN) keeps its agents, because the owner may want to talk to them; its branch stays
in loop-handles.json, marked owner, and takes no slot. Every pass, every start and
--sweep close the agents of each branch marked merged, and of each branch marked owner
once GitHub says the ticket is over: its issue is closed, or every PR on its branch is
merged or closed. A read that fails closes nothing. A merged ticket whose follow-up issue
could not be made ("kept <id> tabs") waits for its issue to close. A ticket in review whose
PR was merged or closed by hand is closed the same way ("ENDED <id>") and frees its slot.

When such a ticket ended in a merge and its agents are closed, the driver also removes
its worktree (never with --force: a worktree with changes is kept and logged) and deletes
its local branch when that branch is at the merged head.

A ticket may list the paths it changes under a "Touches" heading in its issue. A Ready
ticket whose paths overlap those of a ticket that is still open (in flight, or waiting
for the owner) is not started; the log says "WAIT <id>" once and the next pass looks
again. A ticket with no Touches list starts as before.

Working files live in RUN_TICKETS_STATE_DIR (default ${TMPDIR}/ticket-loop):
loop-handles.json (the agent handles and merge marks per branch; a restart reads it and
carries on), loop.log, state-pr.json and state-issue.json.

Settings, from the environment:
  RUN_TICKETS_MAX_ACTIVE   most tickets in flight at once (default 3)
  RUN_TICKETS_MAX_LOAD     no ticket past the third starts while the 1 minute load is at or
                           above this (default 14)
  RUN_TICKETS_STOP_AFTER   stop starting tickets once this many needed the owner (default 5)
  RUN_TICKETS_SIMS         comma separated simulator names, one per slot (default: none;
                           only an iOS project needs one)
  RUN_TICKETS_MERGE_SIM    simulator booted for pr-merge's local checks (default: none)
  RUN_TICKETS_POLL_SECS    seconds between passes (default 240)
  RUN_TICKETS_FLAGS, RUN_TICKETS_DEVICE, RUN_TICKETS_MODEL, RUN_TICKETS_TOOL
                           passed on to agent.sh (its --help)
  RUN_TICKETS_KEEP_TABS    1 closes no agent, on any pass, start or sweep (default: close them)
  RUN_TICKETS_NOW          epoch seconds to use as the time (the test's clock)

Log lines that need the owner: OWNER MERGE, NEED HUMAN, STALL.
"""
import json, os, re, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
STATE_DIR = os.environ.get("RUN_TICKETS_STATE_DIR") or os.path.join(os.environ.get("TMPDIR") or "/tmp", "ticket-loop")
HANDLES = os.path.join(STATE_DIR, "loop-handles.json")
LOG = os.path.join(STATE_DIR, "loop.log")
PR_JSON = os.path.join(STATE_DIR, "state-pr.json")
ISSUE_JSON = os.path.join(STATE_DIR, "state-issue.json")
MAX_ACTIVE = int(os.environ.get("RUN_TICKETS_MAX_ACTIVE") or 3)
MAX_LOAD = float(os.environ.get("RUN_TICKETS_MAX_LOAD") or 14)
STOP_AFTER = int(os.environ.get("RUN_TICKETS_STOP_AFTER") or 5)
POLL_SECS = float(os.environ.get("RUN_TICKETS_POLL_SECS") or 240)
KEEP_TABS = os.environ.get("RUN_TICKETS_KEEP_TABS") == "1"
FOLLOWUP_FAILED = "could not open the follow-up issue"
OWNER_PATHS = ("docs/specs/", "scripts/", ".github/", ".githooks/", "AGENTS.md", ".claude/settings.json")
REFUSAL_PAUSE = 1800
STALL_SECS = 2700
REPO = "repos/{owner}/{repo}"


def now():
    fixed = os.environ.get("RUN_TICKETS_NOW")
    return float(fixed) if fixed else time.time()


def pause(secs):
    if not os.environ.get("RUN_TICKETS_NOW"):
        time.sleep(secs)


def text_of(b):
    return b.decode("utf-8", "replace") if isinstance(b, bytes) else (b or "")


def sh(cmd, env=None, timeout=None):
    try:
        return subprocess.run(cmd, cwd=ROOT, env=env or os.environ, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired as e:
        return subprocess.CompletedProcess(cmd, 124, text_of(e.stdout), text_of(e.stderr))


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ", time.localtime(now())) + msg + "\n")


def load():
    if not os.path.exists(HANDLES):
        return {}
    with open(HANDLES) as f:
        return json.load(f)


def save(h):
    with open(HANDLES + ".tmp", "w") as f:
        json.dump(h, f, indent=1)
    os.replace(HANDLES + ".tmp", HANDLES)


def rest(path):
    r = sh(["gh", "api", "--paginate", path])
    if r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def post(path, fields, method="POST"):
    cmd = ["gh", "api", "-X", method, path]
    for k, v in fields:
        cmd += ["-f", "%s=%s" % (k, v)]
    r = sh(cmd)
    if r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout or "{}")
    except ValueError:
        return {}


def comment(n, body):
    return post("%s/issues/%s/comments" % (REPO, n), [("body", body)])


def label(n, name):
    return post("%s/issues/%s/labels" % (REPO, n), [("labels[]", name)])


def board(*args):
    return sh(["bash", os.path.join(ROOT, "scripts", "board.sh")] + list(args))


def agent(*args):
    return sh(["bash", os.path.join(HERE, "agent.sh")] + list(args))


def iphones():
    out = sh(["xcrun", "simctl", "list", "devices", "available"]).stdout
    names = []
    for line in out.splitlines():
        m = re.match(r"\s*(iPhone[^(]*?)\s*\(", line)
        if m and m.group(1) not in names:
            names.append(m.group(1))
    return names


def sims():
    given = [s.strip() for s in (os.environ.get("RUN_TICKETS_SIMS") or "").split(",") if s.strip()]
    return given


def merge_sim():
    given = os.environ.get("RUN_TICKETS_MERGE_SIM") or ""
    if given == "none":
        return ""
    return given


def ready_tickets():
    out = board("list").stdout
    m = re.search(r"^Ready \(\d+\)\n((?:  #.*\n?)*)", out, re.M)
    res = []
    for line in (m.group(1).splitlines() if m else []):
        t = re.match(r"\s+#(\d+)\s+(TK-\d+) (.*?)(?:\s+\[SPEC-\d+\])?$", line)
        if t:
            res.append((int(t.group(1)), t.group(2), t.group(3)))
    return sorted(res)


def branch_for(info, issue, title):
    labels = [l.get("name") for l in info.get("labels") or []]
    typ = "feat"
    for k, v in (("type:fix", "fix"), ("type:chore", "chore"), ("type:docs", "docs"), ("type:spike", "docs"), ("type:feat", "feat")):
        if k in labels:
            typ = v
            break
    words = [w for w in re.findall(r"[a-z0-9]+", title.lower()) if w not in ("the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "plus", "each")]
    return "%s/%s" % (typ, "-".join(words[:4]) or "ticket-%d" % issue)


def conv(comments):
    return [{"author": {"login": (c.get("user") or {}).get("login")}, "body": c.get("body")} for c in comments or []]


LOGIN = []


def state(branch, issue):
    if not LOGIN:
        me = rest("user")
        if not me:
            return None, ""
        LOGIN.append(me["login"])
    prs = rest("%s/pulls?state=open&head={owner}:%s" % (REPO, branch))
    ic = rest("%s/issues/%s/comments?per_page=100" % (REPO, issue))
    if prs is None or ic is None:
        return None, ""
    out = []
    for pr in prs[:1]:
        pc = rest("%s/issues/%s/comments?per_page=100" % (REPO, pr["number"]))
        if pc is None:
            return None, ""
        out.append({"number": pr["number"], "comments": conv(pc)})
    with open(PR_JSON, "w") as f:
        json.dump(out, f)
    with open(ISSUE_JSON, "w") as f:
        json.dump({"comments": conv(ic)}, f)
    r = sh(["bash", os.path.join(HERE, "state.sh"), branch, str(issue)], env=dict(os.environ, STATE_JSON=PR_JSON, STATE_ISSUE_JSON=ISSUE_JSON, STATE_LOGIN=LOGIN[0]))
    if r.returncode != 0:
        return None, ""
    lines = r.stdout.strip().split("\n")
    return lines[0], (lines[1][3:] if len(lines) > 1 else "")


def start(issue, tid, title, slot, h, info, touches):
    branch = branch_for(info, issue, title)
    slug = branch.split("/", 1)[1]
    sh(["git", "fetch", "-q", "origin", "main"])
    r = sh(["git", "worktree", "add", "-q", ".claude/worktrees/" + slug, "-b", branch, "origin/main"])
    if r.returncode != 0:
        log("worktree failed for %s: %s" % (tid, r.stderr.strip()))
        return False
    board("set", str(issue), "In progress")
    names = sims()
    env = dict(os.environ, RUN_TICKETS_SIM=names[slot % len(names)] if names else "")
    r = sh(["bash", os.path.join(HERE, "agent.sh"), "start", "impl", tid, str(issue), branch, "implementer"], env=env)
    handle = (r.stdout.strip().split("\n") or [""])[-1]
    if ":" not in handle:
        log("start failed for %s: %s %s" % (tid, r.stdout.strip(), r.stderr.strip()))
        return False
    h[branch] = {"tid": tid, "issue": issue, "impl": handle, "review": "", "acted": "", "merge_tries": 0, "slot": slot, "touches": touches}
    save(h)
    log("started %s #%d on %s (%s)" % (tid, issue, branch, handle))
    return True


def tell(handle, msg):
    return agent("tell", handle, msg).returncode


def active(h):
    return {b: t for b, t in h.items() if not t.get("merged") and not t.get("owner")}


def close_tabs(branch, t, h):
    if KEEP_TABS:
        return
    ok = True
    for role in ("impl", "review"):
        handle = t.get(role) or ""
        if not handle:
            continue
        r = agent("close", handle)
        if r.returncode != 0:
            ok = False
            log("close failed %s %s %s: %s" % (t["tid"], role, handle, (r.stderr.strip() or r.stdout.strip() or "exit %s" % r.returncode)[:300]))
    if ok:
        log("closed %s tabs" % t["tid"])
        del h[branch]
    save(h)


def ended(branch, t):
    issue = rest("%s/issues/%s" % (REPO, t["issue"]))
    closed = bool(issue) and issue.get("state") == "closed"
    if not closed and t.get("wait_issue"):
        return ""
    prs = rest("%s/pulls?state=all&head={owner}:%s" % (REPO, branch))
    settled = bool(prs) and all(p.get("state") == "closed" for p in prs)
    if not closed and not settled:
        return ""
    heads = [(p.get("head") or {}).get("sha") or "" for p in prs or [] if p.get("merged_at")]
    return "merged:" + heads[0] if settled and heads else "closed"


def tidy(branch, tid, verdict):
    if not verdict.startswith("merged:"):
        return
    path = ".claude/worktrees/" + branch.split("/", 1)[-1]
    if os.path.isdir(os.path.join(ROOT, path)):
        r = sh(["git", "worktree", "remove", path])
        if r.returncode != 0:
            log("kept %s worktree %s: %s" % (tid, path, (r.stderr.strip() or "git worktree remove refused it")[:200]))
            return
    local = sh(["git", "rev-parse", "--verify", "--quiet", "refs/heads/" + branch]).stdout.strip()
    if not local:
        log("removed %s worktree" % tid)
    elif local == verdict[7:]:
        sh(["git", "branch", "-D", branch])
        log("removed %s worktree and branch %s" % (tid, branch))
    else:
        log("removed %s worktree; kept branch %s, which is not at the merged head" % (tid, branch))


def sweep(h):
    for branch, t in list(h.items()):
        verdict = t.get("ended") or ""
        if not t.get("merged"):
            if not t.get("owner") or KEEP_TABS:
                continue
            verdict = ended(branch, t)
            if not verdict:
                continue
        close_tabs(branch, t, h)
        if branch not in h:
            tidy(branch, t["tid"], verdict)


def touches_of(body):
    m = re.search(r"^#{2,3}[ \t]*Touches[ \t]*\r?\n(.*?)(?=^#{2,3}[ \t]|\Z)", body or "", re.M | re.S)
    out = []
    for raw in re.split(r"[\s,]+", m.group(1) if m else ""):
        p = raw.strip("`").rstrip("*")
        while p.startswith("./"):
            p = p[2:]
        if re.match(r"^[A-Za-z0-9_.@-][A-Za-z0-9_.@/-]*$", p) and ("/" in p or "." in p) and p not in out:
            out.append(p)
    return out


def overlap(a, b):
    x = [s for s in a.split("/") if s]
    y = [s for s in b.split("/") if s]
    n = min(len(x), len(y))
    return x[:n] == y[:n]


def add_to_board(issue_id):
    if not issue_id:
        return False
    path = "%s/%s/projectsV2/%s/items" % (os.environ.get("BOARD_OWNER_KIND") or "users", os.environ.get("BOARD_OWNER") or "your-login", os.environ.get("BOARD_NUMBER") or "1")
    return sh(["gh", "api", "-X", "POST", path, "-f", "type=Issue", "-F", "id=%s" % issue_id]).returncode == 0


def need_human(t, pr, why):
    if pr:
        label(pr, "need-human")
    label(t["issue"], "need-human")
    board("set", str(t["issue"]), "Need human")
    log("NEED HUMAN %s pr %s: %s" % (t["tid"], pr or "-", why))


def followup(t, pr, info):
    issue = t["issue"]
    body = info.get("body") or ""
    at = body.find("Needs a human")
    steps = "\n".join(body[at:].splitlines()[:60]) if at >= 0 else "(the PR body names no human step)"
    m = re.search(r"SPEC-\d{3}", (rest("%s/issues/%s" % (REPO, issue)) or {}).get("body") or "")
    spec = m.group(0) if m else "none"
    what = "the human step left in PR #%s" % pr
    text = ("### Spec\n\n%s\n\n### Goal\n\nThe human check left by %s (PR #%s, merged): %s.\n\n"
            "### Done when\n\nThe owner has run the check below and recorded the result in the proof file of PR #%s; a failed check opens a fix ticket.\n\n"
            "### Depends on\n\nnone\n\n### Scope\n\nNo code. From PR #%s:\n\n%s\n\n"
            "### Notes\n\nOpened under the owner's rule: a ticket whose code is merged closes as Done so the work behind it can start, and its human check becomes a follow-up here.\n"
            % (spec, t["tid"], pr, what, pr, pr, steps))
    made = post("%s/issues" % REPO, [("title", "Check %s: %s" % (t["tid"], what)), ("body", text), ("labels[]", "type:chore"), ("labels[]", "need-human")])
    num = (made or {}).get("number")
    if not num:
        return FOLLOWUP_FAILED
    moved = added = False
    for wait in (0, 20, 60):
        pause(wait)
        r = board("set", str(num), "Need human", "--fresh")
        if r.returncode != 0 and not added and "is not on the board" in r.stderr:
            added = True
            if add_to_board((made or {}).get("id")):
                r = board("set", str(num), "Need human", "--fresh")
        if r.returncode == 0:
            moved = True
            break
    if not moved:
        log("NEED HUMAN %s: follow-up #%s is not in Need human on the board; move it there by hand before anything promotes it" % (t["tid"], num))
    sh(["gh", "api", "-X", "DELETE", "%s/issues/%s/labels/need-human" % (REPO, issue)])
    comment(issue, "Closed as Done: the code is merged in PR #%s. The human check that was left is now #%s, so the tickets behind this one can start." % (pr, num))
    post("%s/issues/%s" % (REPO, issue), [("state", "closed"), ("state_reason", "completed")], method="PATCH")
    board("set", str(issue), "Done")
    return "%s #%s closed, follow-up #%s%s" % (t["tid"], issue, num, "" if moved else " (not moved on the board)")


def resolve(branch, t, pr, rounds):
    listed = rest("%s/pulls/%s/files?per_page=100" % (REPO, pr))
    if not listed:
        return "retry"
    files = [f["filename"] for f in listed]
    info = rest("%s/pulls/%s" % (REPO, pr))
    if not info:
        return "retry"
    owner = [p for p in files if p.startswith(OWNER_PATHS) or p in OWNER_PATHS]
    if owner:
        comment(pr, "TK-LOOP resolved round=%s\n\nThe reviewer approved. This PR changes %s, which the owner reviews and merges." % (rounds, ", ".join(owner[:4])))
        board("set", str(t["issue"]), "In review")
        log("OWNER MERGE %s pr %s (%s)" % (t["tid"], pr, ", ".join(owner[:3])))
        return "owner"
    head = (info.get("head") or {}).get("sha") or ""
    if t.get("refused_head") == head and now() - t.get("refused_at", 0) < REFUSAL_PAUSE:
        return "retry"
    sim = merge_sim()
    if sim:
        sh(["xcrun", "simctl", "boot", sim])
        sh(["xcrun", "simctl", "bootstatus", sim], timeout=300)
    r = sh(["bash", os.path.join(ROOT, "scripts", "pr-merge.sh"), "--refresh", "--wait", "--timeout", "1800", str(pr)], timeout=5400)
    if sim:
        sh(["xcrun", "simctl", "shutdown", sim])
    after = rest("%s/pulls/%s" % (REPO, pr))
    merged = bool(after.get("merged")) if after is not None else r.returncode == 0
    text = r.stdout + r.stderr
    if not merged and "another pr-merge" in text:
        holder = re.search(r"another pr-merge \(pid (\d+)\)", text)
        log("merge waits %s pr %s: another pr-merge%s holds the checks" % (t["tid"], pr, " (pid %s)" % holder.group(1) if holder else ""))
        return "retry"
    if not merged and r.returncode == 4:
        log("merge waits %s pr %s: GitHub rate limit (pr-merge exit 4)" % (t["tid"], pr))
        return "retry"
    if not merged:
        t["merge_tries"] = t.get("merge_tries", 0) + 1
        t["refused_at"] = now()
        t["refused_head"] = ((after or info).get("head") or {}).get("sha") or head
        why = " | ".join(l for l in text.splitlines() if "refused" in l or l.startswith("FAIL"))[:600] or "exit %s" % r.returncode
        log("merge refused %s pr %s (try %d): %s" % (t["tid"], pr, t["merge_tries"], why))
        if t["merge_tries"] >= 3:
            comment(pr, "TK-LOOP escalated\n\nThe reviewer approved in round %s, but scripts/pr-merge.sh refused the merge three times:\n\n%s" % (rounds, why))
            need_human(t, pr, "merge refused 3 times")
            return "escalated"
        told = "%s %s" % (t["refused_head"], why)
        if t.get("told") != told:
            if tell(t["impl"], "The reviewer approved PR #%s, but scripts/pr-merge.sh refused to merge it: %s. Fix it on your branch (for a conflict or a stale branch, merge origin/main into it), run bash scripts/check.sh --all, push, then stop and wait. Do not post a new marker." % (pr, why)) == 0:
                t["told"] = told
        return "retry"
    comment(pr, "TK-LOOP resolved round=%s\n\nThe reviewer approved and scripts/pr-merge.sh merged it after the local checks passed." % rounds)
    log("MERGED %s pr %s" % (t["tid"], pr))
    t["merged"] = now()
    if not re.search(r"(?i)\b(closes|fixes|resolves) #%d\b" % t["issue"], info.get("body") or ""):
        made = followup(t, pr, info)
        log("FOLLOW-UP %s: %s" % (t["tid"], made))
        if made == FOLLOWUP_FAILED:
            del t["merged"]
            log("kept %s tabs: the follow-up issue was not made, so the ticket is still open" % t["tid"])
    sh(["git", "worktree", "remove", "--force", ".claude/worktrees/" + branch.split("/", 1)[1]])
    sh(["git", "branch", "-D", branch])
    sh(["git", "pull", "-q", "--ff-only", "origin", "main"])
    board("promote", "--fresh")
    return "merged"


def step(branch, t, h, run):
    st, pr = state(branch, t["issue"])
    if st is None:
        return
    if st.startswith("done"):
        run["finished"][t["tid"]] = st
        t["owner"] = now()
        save(h)
        return
    verdict = ended(branch, t) if st == "wait-impl" and not pr and t.get("acted", "").startswith(("review", "respond")) else ""
    if verdict:
        log("ENDED %s: its PR was merged or closed outside the loop" % t["tid"])
        run["finished"][t["tid"]] = "ended"
        t["merged"] = now()
        t["ended"] = verdict
        close_tabs(branch, t, h)
        if branch not in h:
            tidy(branch, t["tid"], verdict)
        return
    if st in ("escalate", "blocked"):
        if st == "escalate":
            comment(pr, "TK-LOOP escalated\n\nThree review rounds ended with changes still requested. The reviewer's round 3 comment lists what is open; the owner decides.")
        need_human(t, pr, st)
        run["finished"][t["tid"]] = st
        run["owner_stops"] += 1
        t["owner"] = now()
        save(h)
        return
    if st.startswith("resolved"):
        t.setdefault("resolved_since", now())
        if now() - t["resolved_since"] > STALL_SECS and now() - t.get("stall_at", 0) > STALL_SECS:
            t["stall_at"] = now()
            log("STALL %s pr %s: approved %d min ago and still not merged" % (t["tid"], pr, (now() - t["resolved_since"]) / 60))
        save(h)
        if agent("busy", t["impl"]).returncode == 0:
            return
        out = resolve(branch, t, pr, st.split()[1])
        save(h)
        if out == "merged":
            run["finished"][t["tid"]] = out
            if t.get("merged"):
                close_tabs(branch, t, h)
            else:
                t["owner"] = now()
                t["wait_issue"] = True
                save(h)
        elif out in ("owner", "escalated"):
            run["finished"][t["tid"]] = out
            run["owner_stops"] += 1
            t["owner"] = now()
            save(h)
        return
    if t["acted"] == st:
        return
    ok = False
    if st == "wait-impl":
        ok = True
    elif st == "review 1":
        if not t["review"]:
            r = agent("start", "review", t["tid"], str(t["issue"]), branch, "reviewer", "--beside", t["impl"])
            t["review"] = (r.stdout.strip().split("\n") or [""])[-1]
        ok = ":" in t["review"]
    elif st.startswith("respond "):
        n = st.split()[1]
        ok = tell(t["impl"], 'Review round %s was posted on PR #%s with verdict CHANGES. Handle it as your instructions say, post "TK-RESPONSE round=%s", then stop and wait.' % (n, pr, n)) == 0
    elif st.startswith("review "):
        n = int(st.split()[1])
        ok = tell(t["review"], 'The author posted "TK-RESPONSE round=%d" on PR #%s. Re-review as your instructions say and post "TK-REVIEW round=%d verdict=...", then stop and wait.' % (n - 1, pr, n)) == 0
    if ok:
        t["acted"] = st
        save(h)
        log("%s %s (pr %s)" % (t["tid"], st, pr or "-"))


def room(h):
    n = len(active(h))
    return n < MAX_ACTIVE and (n < 3 or os.getloadavg()[0] < MAX_LOAD)


def one_pass(h, run):
    sweep(h)
    for branch in list(active(h)):
        step(branch, h[branch], h, run)
    if run["owner_stops"] < STOP_AFTER and room(h):
        used = {t.get("slot", 0) for t in active(h).values()}
        for issue, tid, title in ready_tickets():
            if not room(h):
                break
            if tid in run["tried"] or any(t["tid"] == tid for t in active(h).values()):
                continue
            info = rest("%s/issues/%s" % (REPO, issue))
            if info is None:
                continue
            mine = touches_of(info.get("body"))
            clash = next(((t["tid"], p) for t in h.values() if not t.get("merged") for p in mine if any(overlap(p, q) for q in t.get("touches") or [])), None)
            if clash:
                if (tid, clash[0]) not in run["waits"]:
                    run["waits"].add((tid, clash[0]))
                    log("WAIT %s: it touches %s, and so does %s, which is still open" % (tid, clash[1], clash[0]))
                continue
            run["tried"].add(tid)
            free = set(range(MAX_ACTIVE)) - used
            slot = min(free) if free else 0
            if start(issue, tid, title, slot, h, info, mine):
                used.add(slot)


def main(argv):
    if argv[1:2] in (["-h"], ["--help"]):
        print(__doc__.strip())
        return 0
    if argv[1:] not in ([], ["--once"], ["--sweep"]):
        sys.stderr.write("loop: unknown arguments %s (use --once, --sweep or --help)\n" % " ".join(argv[1:]))
        return 2
    os.makedirs(STATE_DIR, exist_ok=True)
    h = load()
    if argv[1:] == ["--sweep"]:
        sweep(h)
        return 0
    run = {"finished": {}, "owner_stops": 0, "tried": set(), "waits": set()}
    while True:
        one_pass(h, run)
        if argv[1:] == ["--once"]:
            return 0
        if not active(h):
            break
        time.sleep(POLL_SECS)
    print("LOOP DONE" + (" (stopped early: %d tickets needed the owner)" % run["owner_stops"] if run["owner_stops"] >= STOP_AFTER else ""))
    for tid, st in run["finished"].items():
        print(tid, st)
    print("Ready now:", ", ".join(v for _, v, _ in ready_tickets()) or "nothing")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
