#!/usr/bin/env bash
# このリポは tkm-harness（Claude Code のプラグイン）を使う。この機械に入っていないときだけ、会話の始まりに入れ方を context に足す。
# 前身のプラグインだけの機械では移る順を、worktree: warn・block のリポで Orca の作業ツリーでない会話では作り方も足す。
# 何も止めない。プラグインが入っていなくても動くように、リポの .claude/ に置く（/tkm-harness:onboard が写して SessionStart に登録する）。
# 手で直さない（次の同期で配布版に置き換わる）。python3 が無い・入っているか読めないときは何も出さない。常に exit 0。
SOURCE='__TKM_SOURCE__'
command -v python3 >/dev/null 2>&1 || exit 0
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX 2>/dev/null

# --- ここから写すときに埋める（プラグインの scripts/orca-worktree.sh。guard と同じ判定） ---
__TKM_ORCA_WORKTREE__
# --- ここまで ---

project="${CLAUDE_PROJECT_DIR:-$PWD}"
top="$(git -C "$project" rev-parse --show-toplevel 2>/dev/null)" || top=""
outside=0
if [ -n "$top" ] && ! in_orca_wt "$top"; then outside=1; fi

python3 -I - "$project" "${CLAUDE_CONFIG_DIR:-${HOME:+$HOME/.claude}}" "$SOURCE" "$outside" "$top" 2>/dev/null <<'PY'
import json, os, re, shutil, sys

PREDECESSORS = ("hirai-lite", "hirai-lite-v2")

def common_dir(path):
    """path を含むリポの git の共通 dir（本体の checkout と worktree で同じ値）。git でなければ空。速さのため git は起こさない。"""
    cur = os.path.realpath(path)
    while True:
        dot = os.path.join(cur, ".git")
        if os.path.isdir(dot):
            return os.path.realpath(dot)
        if os.path.isfile(dot):
            with open(dot, encoding="utf-8") as f:
                line = f.readline().strip()
            if not line.startswith("gitdir:"):
                return ""
            git_dir = os.path.join(cur, line[len("gitdir:"):].strip())
            try:
                with open(os.path.join(git_dir, "commondir"), encoding="utf-8") as f:
                    git_dir = os.path.join(git_dir, f.readline().strip())
            except FileNotFoundError:
                pass
            return os.path.realpath(git_dir)
        parent = os.path.dirname(cur)
        if parent == cur:
            return ""
        cur = parent

def installed_keys(listing, project):
    """このリポに効くプラグイン（本体と前身）の行の「名前@配布元」。形が読めなければ例外（呼ぶ側が黙る）。"""
    try:
        with open(listing, encoding="utf-8") as f:
            plugins = json.load(f)["plugins"]
    except FileNotFoundError:
        return []  # プラグインを 1 つも入れたことが無い機械
    if not isinstance(plugins, dict):
        raise ValueError("plugins")
    here, real, seen, keys = common_dir(project), os.path.realpath(project), {}, []
    for key, value in plugins.items():
        if key.split("@", 1)[0] not in ("tkm-harness",) + PREDECESSORS:
            continue
        for row in value if isinstance(value, list) else [value]:
            if row["scope"] in ("user", "managed"):
                keys.append(key)
                break
            path = row.get("projectPath")
            if not path:
                continue
            if path not in seen:
                try:
                    seen[path] = os.path.isdir(path) and (common_dir(path) == here if here else os.path.realpath(path) == real)
                except (OSError, ValueError):
                    seen[path] = False  # 読めない別の場所の行は、このリポの行ではないとして飛ばす
            if seen[path]:
                keys.append(key)
                break
    return keys

def worktree_mode(top):
    """このリポの worktree の値。順はプラグインと同じ（環境変数 > settings の env > mode.yml）で、読む file はこのリポのものだけ
    （ユーザーの settings の env は Claude Code が環境変数に入れる。ホームの mode.yml は読まない）。"""
    for name in ("HC_WORKTREE", "TKM_HARNESS_WORKTREE"):
        if os.environ.get(name, "").strip():
            return os.environ[name].strip()
    common = common_dir(top)
    main_checkout = os.path.dirname(common) if os.path.basename(common) == ".git" else top
    for base, name in ((main_checkout, "settings.local.json"), (top, "settings.local.json"), (top, "settings.json")):
        try:
            with open(os.path.join(base, ".claude", name), encoding="utf-8") as f:
                value = str(json.load(f)["env"]["TKM_HARNESS_WORKTREE"]).strip()
        except (OSError, ValueError, KeyError, TypeError):
            continue
        if value:
            return value
    try:
        with open(os.path.join(top, ".claude", "mode.yml"), encoding="utf-8") as f:
            found = re.search(r"^\s*worktree:\s*[\"']?(\w+)", f.read(), re.M)
    except (OSError, ValueError):
        return ""
    return found.group(1) if found else ""

def main_checkout_of(project):
    """本体の checkout の path。分からなければ空。"""
    common = common_dir(project)
    return os.path.dirname(common) if os.path.basename(common) == ".git" else ""

def needs_orca_note(outside, top):
    if outside != "1" or os.path.realpath(top) == os.path.realpath(os.environ.get("HOME") or os.sep):
        return False
    return worktree_mode(top) in ("warn", "block")

def main():
    project, config, source, outside, top = sys.argv[1:6]
    if not config:
        return
    keys = installed_keys(os.path.join(config, "plugins", "installed_plugins.json"), project)
    if any(key.split("@", 1)[0] == "tkm-harness" for key in keys):
        return
    where = main_checkout_of(project)
    lines = [
        "[harness] このリポは tkm-harness（Claude Code のプラグイン）を使いますが、この機械のこのリポには入っていません。",
        "このリポの決まりの自動処理とコマンド（/tkm-harness:…）は動いていません。",
        "最初の返事で、利用者に次の内容をそのまま伝えてください（この知らせは何も止めません）。",
        "1. 本体の checkout" + ("（" + where + "）" if where else "") + "の端末で打つ（git worktree で作ったフォルダでは打たない）: claude plugin install tkm-harness --marketplace " + source + " --scope project",
        "2. 入れたら Claude Code を開き直す。",
    ]
    if keys:
        lines += [
            "前身のプラグイン " + "・".join(sorted(keys)) + " が入っています。tkm-harness とは別物です。",
            "順は「tkm-harness を入れる → 開き直す → 前身を外す」。前身は先に外さない（引き継ぐ設定が消えることがあります）。",
            "外し方は、開き直したあとに /tkm-harness:onboard を打つと順に案内します。",
        ]
    if needs_orca_note(outside, top):
        lines += [
            "このリポの作業は Orca の作業ツリーで行います。この会話は Orca の作業ツリーではありません。",
            "編集と commit は Orca の作業ツリーで行ってください。作り方: orca worktree create --name <名前>",
            "やりかけの変更は先に自分の端末で commit してから作業ツリーを作ります。",
            "（本体の checkout をコーディネーター用に使う会話は、そのままで構いません。）",
        ]
        if not shutil.which("orca"):
            lines.append("この機械では orca が打てません。先に Orca を入れます（https://github.com/stablyai/orca）。")
    out = {"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": "\n".join(lines)}}
    sys.stdout.buffer.write((json.dumps(out, ensure_ascii=False) + "\n").encode("utf-8"))

try:
    main()
except Exception:
    pass  # 読めないときは何も出さない（誤って騒がない）
PY
exit 0
