#!/usr/bin/env bash
# plugin-check-sync.sh [--check] [--source <owner/repo か git の URL>]
# 「プラグインが入っていない人への見張り」（templates/plugin-check.sh）を、いまのリポの toplevel の .claude/hooks/tkm-harness-check.sh に写し、
# .claude/settings.json の SessionStart に登録する。打つのは承認を取ってから（/tkm-harness:onboard の手順 7b・/init・/update）。
#   --check  : 何も書かない。`済 見張り: …` か `残り 見張り: …` を出す
#   --source : 案内の 1 行に入れる配布元。省くと、いまの写しの値 → known_marketplaces.json の tkm-harness の source の順
#              （写しの値を先にするのは、機械ごとの配布元の違いで commit が揺れないようにするため）
# 出力: `placed`・`updated`・`registered`・`ok …`・`対象外 …`・`warn …`。書けないときは exit 1（何も書かない）。
set -u
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX 2>/dev/null
here="$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && builtin pwd -P)"
command -v python3 >/dev/null 2>&1 || { echo "未確認 見張り: python3 が無い"; exit 1; }
python3 -I - "$here/../templates/plugin-check.sh" "$@" <<'PY'
import json, os, re, subprocess, sys

COPY_REL = ".claude/hooks/tkm-harness-check.sh"
SETTINGS_REL = ".claude/settings.json"
# 写しがまだ無い checkout（取り込み前の branch）でエラーにしない
COMMAND = 'f="${CLAUDE_PROJECT_DIR:-.}/%s"; [ ! -f "$f" ] || bash "$f"' % COPY_REL
HOOK_TIMEOUT_SEC = 5
MARKETPLACE = "tkm-harness"
# 配布元は teammate の機械で動くファイル（git に入る）と案内の 1 行（AI の context）に入るので、使える字と形を絞る。
# 認証情報の入る形（https の user@、ssh の user:password@）は受けない
NAME = r"[A-Za-z0-9][A-Za-z0-9._-]*"
SOURCE_RE = re.compile(
    rf"{NAME}/{NAME}"                                              # owner/repo
    rf"|https://{NAME}(?::[0-9]+)?/[A-Za-z0-9._/~-]+"              # https（userinfo なし）
    rf"|ssh://(?:git@)?{NAME}(?::[0-9]+)?/[A-Za-z0-9._/~-]+"       # ssh
    rf"|git@{NAME}:[A-Za-z0-9._/~-]+")                             # scp の形

def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)

def parse(args):
    check, source = False, None
    while args:
        arg = args.pop(0)
        if arg == "--check":
            check = True
        elif arg == "--source" and args:
            source = args.pop(0)
        else:
            fail("usage: plugin-check-sync.sh [--check] [--source <owner/repo か git の URL>]")
    if source is not None and not SOURCE_RE.fullmatch(source):
        fail("--source は owner/repo か、認証情報の入らない git の URL だけ（何も書いていない）")
    return check, source

def git(top, *args):
    return subprocess.run(["git", "-C", top, *args], capture_output=True, text=True, timeout=10)

def toplevel():
    out = git(os.getcwd(), "rev-parse", "--show-toplevel")
    if out.returncode != 0 or not out.stdout.strip():
        return None, "git のリポではない"
    top = os.path.realpath(out.stdout.strip())
    home = os.path.realpath(os.environ["HOME"]) if os.environ.get("HOME") else ""
    if not home or (home + os.sep).startswith(top.rstrip(os.sep) + os.sep):
        return None, "git の toplevel がホームかその上"
    return top, None

def read_text(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        return None

def marketplace_source():
    config = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.environ.get("HOME", ""), ".claude")
    try:
        with open(os.path.join(config, "plugins", "known_marketplaces.json"), encoding="utf-8") as f:
            source = json.load(f)[MARKETPLACE]["source"]
        value = source["repo"] if source["source"] == "github" else source["url"] if source["source"] == "git" else ""
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return value if isinstance(value, str) and SOURCE_RE.fullmatch(value) else None

def source_of(copy):
    found = re.search(r"^SOURCE='([^'\n]*)'$", copy or "", re.M)
    return found.group(1) if found and SOURCE_RE.fullmatch(found.group(1)) else None

def load_settings(text):
    """(settings, SessionStart の行)。形が違えば例外。"""
    data = json.loads(text) if text is not None else {}
    hooks = data.get("hooks", {}) if isinstance(data, dict) else None
    entries = hooks.get("SessionStart", []) if isinstance(hooks, dict) else None
    if not isinstance(entries, list):
        raise ValueError("shape")
    return data, entries

def is_registered(entries):
    return any(COPY_REL in str(hook.get("command", ""))
               for entry in entries if isinstance(entry, dict) and isinstance(entry.get("hooks"), list)
               for hook in entry["hooks"] if isinstance(hook, dict))

def write(path, data, mode):
    tmp = "%s.tmp.%d" % (path, os.getpid())
    try:
        with open(tmp, "xb") as f:
            f.write(data)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)

def is_committed(top, wanted):
    """HEAD に、最新の写しと SessionStart の登録の両方が入っているか。"""
    copy = git(top, "show", "HEAD:" + COPY_REL)
    settings = git(top, "show", "HEAD:" + SETTINGS_REL)
    if copy.returncode != 0 or settings.returncode != 0 or copy.stdout != wanted:
        return False
    try:
        return is_registered(load_settings(settings.stdout)[1])
    except ValueError:
        return False

def main():
    template_path, args = sys.argv[1], sys.argv[2:]
    check, source = parse(list(args))
    top, why = toplevel()
    if top is None:
        print("対象外 見張り: " + why)
        return
    copy_path, settings_path = os.path.join(top, COPY_REL), os.path.join(top, SETTINGS_REL)
    for path in (os.path.join(top, ".claude"), os.path.dirname(copy_path), copy_path, settings_path):
        if os.path.islink(path):
            fail("未確認 見張り: %s が symlink なので扱わない（何も書いていない）" % path)
    template = read_text(template_path)
    if template is None:
        fail("未確認 見張り: 雛形が無い（プラグインが壊れている）")
    copy = read_text(copy_path)
    source = source or source_of(copy) or marketplace_source()
    # 見張りはプラグインの無い機械で動くので、判定の関数は写すときに中身ごと埋める（手で写さない）
    funcs = read_text(os.path.join(os.path.dirname(template_path), "..", "scripts", "orca-worktree.sh"))
    if funcs is None:
        fail("未確認 見張り: scripts/orca-worktree.sh が無い（プラグインが壊れている）")
    funcs = funcs.split("\n", 1)[1] if funcs.startswith("#!") else funcs
    wanted = template.replace("__TKM_SOURCE__", source).replace("__TKM_ORCA_WORKTREE__\n", funcs) if source else None
    settings_text = read_text(settings_path)
    try:
        settings, entries = load_settings(settings_text)
    except ValueError:
        fail("未確認 見張り: %s の JSON か hooks の形が読めない（何も書いていない）" % SETTINGS_REL)
    registered = is_registered(entries)
    ignored = [rel for rel in (COPY_REL, SETTINGS_REL) if git(top, "check-ignore", "-q", "--", rel).returncode == 0]
    ignored_note = "%s が .gitignore などで無視されていて git に入らない（ほかの人に届かない）" % "・".join(ignored)

    if check:
        left = []
        if not registered:
            left.append("SessionStart に登録が無い")
        if copy is None:
            left.append("写しが無い")
        elif copy != wanted:
            left.append("写しが古い（か手で直されている）")
        if ignored:
            left.append(ignored_note)
        if left:
            print("残り 見張り: " + "・".join(left))
            return
        print("済 見張り: 登録済みで写しが最新")
        if not is_committed(top, wanted):
            print("  まだ commit していない。写しと %s を commit して既定の branch に入れると、ほかの人に届く" % SETTINGS_REL)
        return

    if wanted is None:
        fail("配布元が分からない（何も書いていない）。--source <owner/repo か git の URL> を付けて打つ")
    if ignored:
        fail(ignored_note + "。.gitignore を直してから打ち直す（何も書いていない）")
    entry = {"hooks": [{"type": "command", "command": COMMAND, "timeout": HOOK_TIMEOUT_SEC}]}
    updated = {**settings, "hooks": {**settings.get("hooks", {}), "SessionStart": [*entries, entry]}}
    # 書く中身を先に全部作る（途中で落ちて半分だけ置かない）
    try:
        copy_data = wanted.encode("utf-8")
        settings_data = (json.dumps(updated, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    except UnicodeError:
        fail("%s に書き戻せない字がある（何も書いていない）" % SETTINGS_REL)
    os.makedirs(os.path.dirname(copy_path), exist_ok=True)
    if copy != wanted:
        write(copy_path, copy_data, 0o755)
        print(("placed " if copy is None else "updated ") + COPY_REL)
    if not registered:
        mode = os.stat(settings_path).st_mode & 0o777 if settings_text is not None else 0o644
        write(settings_path, settings_data, mode)
        print("registered %s の SessionStart" % SETTINGS_REL)
    if copy == wanted and registered:
        print("ok 見張りは登録済みで最新")

main()
PY
