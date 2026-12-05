"""agents.py - which harness and model a role of the ticket loop runs on.

    python3 agents.py <role> [<prompt-name>]

role is impl, review or orchestrator. Prints four lines:
  the harness: claude, codex or opencode
  the model, or "-" for the harness's own default
  1 when a Claude agent keeps its advisor, else 0
  the token count at which a Claude agent's context is summarized, or "off"

Read from agents.toml beside this file, or from the file RUN_TICKETS_CONFIG names
(.toml, or .json of the same shape). Python before 3.11 has no TOML reader, so
there a small one reads the file: tables, "quoted" strings without a backslash,
true, false, whole numbers and comments, and nothing else. With no file every role is claude on
claude-opus-5-5. The environment wins over the file; agents.toml lists the names.
A model in the file belongs to the harness in the file, so it is dropped when the
environment picks another harness.

Exit 2, with a line on stderr, for a file that cannot be read or a value that is
not allowed.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
HARNESSES = ("claude", "codex", "opencode")
ROLES = {"impl": "implementer", "review": "reviewer", "orchestrator": "orchestrator"}
TAGS = {"impl": "IMPL", "review": "REVIEW"}
CLAUDE_MODEL = "claude-opus-5-5"


def die(msg):
    print("agents: " + msg, file=sys.stderr)
    sys.exit(2)


def small_toml(text, path):
    cfg = {}
    here = cfg
    for n, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue

        def bad(why):
            raise ValueError("line %d: %s (Python before 3.11 reads only simple TOML; use a .json file for more)" % (n, why))

        if line.startswith("["):
            head, close, rest = line.partition("]")
            if not close or (rest.strip() and not rest.strip().startswith("#")):
                bad("a table name that does not end, or text after it")
            here = cfg
            for part in head[1:].split("."):
                part = part.strip()
                if not part or not all(c.isalnum() or c in "-_" for c in part):
                    bad("a table name that is not plain words")
                here = here.setdefault(part, {})
                if not isinstance(here, dict):
                    bad("%s is already a value" % part)
            continue
        key, eq, value = line.partition("=")
        key, value = key.strip(), value.strip()
        if not eq or not key or not all(c.isalnum() or c in "-_" for c in key):
            bad("not a key = value line")
        if key in here:
            bad("%s is set twice" % key)
        if value.startswith('"'):
            body, quote, rest = value[1:].partition('"')
            if not quote or "\\" in body or (rest.strip() and not rest.strip().startswith("#")):
                bad("a string this reader cannot take")
            here[key] = body
            continue
        value = value.split("#", 1)[0].strip()
        if value in ("true", "false"):
            here[key] = value == "true"
        elif value.isdigit():
            here[key] = int(value)
        else:
            bad("a value that is not a string, true, false or a whole number")
    return cfg


def load():
    named = os.environ.get("RUN_TICKETS_CONFIG")
    path = named or os.path.join(HERE, "agents.toml")
    if not os.path.exists(path):
        if named:
            die("no config file %s" % path)
        return {}
    try:
        if path.endswith(".json"):
            with open(path) as f:
                cfg = json.load(f)
        else:
            try:
                import tomllib
            except ImportError:
                tomllib = None
            if tomllib:
                with open(path, "rb") as f:
                    cfg = tomllib.load(f)
            else:
                with open(path) as f:
                    cfg = small_toml(f.read(), path)
    except (ValueError, OSError) as e:
        die("cannot read %s: %s" % (path, e))
    if not isinstance(cfg, dict):
        die("%s does not hold a table" % path)
    return cfg


def table(parent, key):
    value = parent.get(key)
    if value is None:
        return {}
    if not isinstance(value, dict):
        die("%s is not a table" % key)
    return value


def main(argv):
    if len(argv) not in (2, 3) or argv[1] not in ROLES:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    role = argv[1]
    prompt = argv[2] if len(argv) == 3 else ""
    cfg = load()
    roles = table(cfg, "roles")
    entry = dict(table(roles, ROLES[role]))
    if prompt:
        entry.update(table(roles, prompt))
    env = os.environ.get
    tag = TAGS.get(role)
    in_file = entry.get("harness") or "claude"
    harness = (tag and env("RUN_TICKETS_%s_HARNESS" % tag)) or in_file
    if harness not in HARNESSES:
        die("harness \"%s\" for %s is not one of %s" % (harness, ROLES[role], ", ".join(HARNESSES)))
    model = (tag and env("RUN_TICKETS_%s_MODEL" % tag)) or ""
    if not model and tag and harness == "claude":
        model = env("RUN_TICKETS_MODEL") or ""
    if not model and harness == in_file:
        model = entry.get("model") or ""
    if not model and harness == "claude":
        model = CLAUDE_MODEL
    if not isinstance(model, str) or len(model.split()) > 1 or model.startswith("-"):
        die("model for %s is not one word: %r" % (ROLES[role], model))
    claude = table(table(cfg, "harness"), "claude")
    advisor = env("RUN_TICKETS_ADVISOR")
    if advisor not in ("0", "1"):
        if not isinstance(claude.get("advisor", False), bool):
            die("advisor is true or false")
        advisor = "1" if claude.get("advisor", False) else "0"
    compact = env("RUN_TICKETS_COMPACT_AT") or claude.get("compact_at", 200000)
    if compact is False or compact == "off":
        compact = "off"
    else:
        if isinstance(compact, bool) or not str(compact).isdigit() or int(compact) < 100000:
            die("the compact size is a token count of 100000 or more, or off, not \"%s\"" % compact)
        compact = str(int(compact))
    print("\n".join([harness, model or "-", advisor, compact]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
