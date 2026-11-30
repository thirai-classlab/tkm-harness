#!/usr/bin/env bash
# orca-onboard.sh [--selftest] — このリポで Orca を実際に使えるかを調べる（/tkm-harness:onboard の項目 12）。
# 読むだけ（何も書かない・作らない・消さない。orca は `worktree list` しか打たない）。調べる場所は打った dir。
# 出力: `<済|残り|対象外|未確認> <項目>: <詳細>` と、字下げの案内の行。最後に `結果: <済|残り|対象外|未確認>`。常に exit 0。
# 対象は TKM_HARNESS_NOTIFY=orca か TKM_HARNESS_WORKTREE が warn・block のリポだけ（それ以外は「対象外」）。
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX 2>/dev/null
here="$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && builtin pwd -P)"
case "${1:-}" in
  '') ;;
  --selftest) bash "$here/../tests/onboard-orca.sh" "$here/.." && echo "PASS"; exit ;;
  *) echo "usage: orca-onboard.sh [--selftest]" >&2; exit 2 ;;
esac
LIST_TIMEOUT_SEC=5     # `orca worktree list` を待つ上限
LIST_LIMIT=2000        # 一覧の行の上限（超えて切れたら数を言わない）
SHOW_MAX=20            # 出す path の上限

if ! . "$here/tasks-path.sh" 2>/dev/null || ! . "$here/orca-worktree.sh" 2>/dev/null; then
  echo "未確認 Orca: 判定の道具（scripts/）を読めない"; echo "結果: 未確認"; exit 0
fi
root="$(harness_root "$PWD")"
wt="$(harness_worktree "$root")"
notify="$(harness_notify "$root")"
if [ "$notify" != orca ] && [ "$wt" = off ]; then
  echo "対象外 Orca: notify: orca でも worktree: warn・block でもないリポ"
  echo "結果: 対象外"; exit 0
fi

has_left=0; has_unknown=0
say() { # say <状態> <文>
  case "$1" in 残り) has_left=1 ;; 未確認) has_unknown=1 ;; esac
  printf '%s %s\n' "$1" "$2"
}

# 1. CLI
has_orca=0
if command -v orca >/dev/null 2>&1; then
  has_orca=1; say 済 "orca の CLI: $(command -v orca)"
else
  say 残り "orca の CLI: Orca が入っていない"
  echo "  入れ方: https://github.com/stablyai/orca の案内で Orca の app を入れ、端末で orca が打てる状態にする（command -v orca で確かめる）"
  echo "  入れたら orca worktree create --name <名前> で作業ツリーを作って作業する"
fi

top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""

# 2 と 4. 一覧が引けるか・一覧に無い作業ツリー。1 行目が一覧（ok|fail|unregistered|none）、2 行目が本体のほかの作業ツリーの数、
# 3 行目が一覧に無い数（分からなければ -）、続きがその path
probe() {
  python3 -I - "$has_orca" "$LIST_TIMEOUT_SEC" "$LIST_LIMIT" "${top:-}" <<'PY'
import json, os, signal, subprocess, sys
has_orca, timeout, limit, top = sys.argv[1] == "1", float(sys.argv[2]), sys.argv[3], sys.argv[4]

def orca_list():
    """(状態, 一覧の path)。exit 0 でも応答が Orca の形でなければ fail。一覧が途中で切れているときは path を None にする。"""
    if not has_orca:
        return "none", None
    try:
        p = subprocess.Popen(["orca", "worktree", "list", "--limit", limit, "--json"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError:
        return "fail", None
    try:
        out, _ = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            pass
        p.communicate()
        return "fail", None
    if p.returncode != 0:
        return "fail", None
    try:
        reply = json.loads(out)
        if reply["ok"] is not True:
            return "fail", None
        result = reply["result"]
        paths = [row["path"] for row in result["worktrees"]]
        return "ok", None if result.get("truncated") else paths
    except (ValueError, KeyError, TypeError, AttributeError):
        return "fail", None

def git_worktrees():
    """[(path, 無視する行か)]。先頭は本体の checkout。"""
    if not top:
        return []
    p = subprocess.run(["git", "-C", top, "worktree", "list", "--porcelain"], capture_output=True, text=True, timeout=10)
    rows = []
    for line in p.stdout.splitlines():
        key, _, value = line.partition(" ")
        if key == "worktree":
            rows.append([value, False])
        elif rows and key in ("bare", "prunable"):
            rows[-1][1] = True
    return rows

def key_of(path):
    try:
        s = os.stat(path)
        return s.st_dev, s.st_ino
    except (OSError, TypeError):
        return None

def is_scratch(path, every):
    # ほかの作業ツリーの .tmp/・.claude/state/ の下（使い捨ての写し。guard も止めない）
    return any(path.startswith(os.path.join(w, d) + os.sep) for w in every if w != path for d in (".tmp", os.path.join(".claude", "state")))

def is_nested(path, parents):
    # Orca が知っている作業ツリー（本体を含む）が作った入れ子（subagent・Workflow）。guard は Orca の会話なら通す
    return any(path.startswith(os.path.join(w, ".claude", "worktrees") + os.sep) for w in parents if w != path)

def main():
    state, listed = orca_list()
    rows = git_worktrees()
    linked = [os.path.realpath(p) for p, skip in rows[1:] if not skip and os.path.isdir(p)]
    if listed is None:
        return [state, str(len(linked)), "-"]
    keys = {key_of(p) for p in listed} - {None}
    every = [os.path.realpath(p) for p, _ in rows]
    parents = [p for p in every if key_of(p) in keys]
    # 本体の checkout が一覧に無い = このリポ（この clone）を Orca が知らない
    if rows and not rows[0][1] and key_of(rows[0][0]) not in keys:
        state = "unregistered"
    outside = [p for p in linked if key_of(p) not in keys and not is_scratch(p, every) and not is_nested(p, parents)]
    return [state, str(len(linked)), str(len(outside)), *outside]

print("\n".join(main()))
PY
}
state=""; linked=""; outside=""; paths=""
if command -v python3 >/dev/null 2>&1 && out="$(probe 2>/dev/null)"; then
  { IFS= read -r state; IFS= read -r linked; IFS= read -r outside; paths="$(cat)"; } <<<"$out"
fi

# 2. 一覧
if [ "$has_orca" -eq 1 ]; then
  case "$state" in
    ok) say 済 "Orca の一覧: orca worktree list が引ける" ;;
    unregistered) say 残り "Orca の一覧: このリポ（この clone）が Orca に登録されていない（Orca の app で、本体の checkout のフォルダを追加する）" ;;
    fail) say 残り "Orca の一覧: Orca の app が動いていない・つながっていない（orca worktree list --json が ${LIST_TIMEOUT_SEC} 秒以内に成功しない）" ;;
    *) say 未確認 "Orca の一覧: python3 で確かめられない" ;;
  esac
fi

# 3. いまの会話
if [ -z "$top" ]; then
  say 対象外 "いまの会話: git のリポではない"
else
  gd="$(git -C "$top" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
  gc="$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  if [ -n "$gd" ] && [ "$gd" -ef "$gc" ]; then
    say 対象外 "いまの会話: 本体の checkout（コーディネーター用）"
  elif in_orca_wt "$top"; then
    say 済 "いまの会話: Orca の作業ツリー"
  else
    say 残り "いまの会話: Orca の作業ツリーではない（${top}）"
  fi
fi

# 4. Orca の外で切った作業ツリー
if [ -z "$top" ]; then
  say 対象外 "Orca の外で切った作業ツリー: git のリポではない"
elif [ "$linked" = 0 ] || [ "$outside" = 0 ]; then
  say 済 "Orca の外で切った作業ツリー: 0 本"
elif [ -z "$outside" ] || [ "$outside" = - ]; then
  say 未確認 "Orca の外で切った作業ツリー: Orca の一覧を読み切れないので判定できない（本体のほかの作業ツリー ${linked:-?} 本。中身は hirai-worktrees list）"
else
  say 残り "Orca の外で切った作業ツリー: ${outside} 本"
  printf '%s\n' "$paths" | head -n "$SHOW_MAX" | sed 's/^/  /'
  [ "$outside" -le "$SHOW_MAX" ] || echo "  ほか $((outside - SHOW_MAX)) 本"
  [ "$wt" != block ] || echo "  このリポは worktree: block なので、上の作業ツリーで開いた会話では、git に入るファイルの編集と git commit が止まります"
  echo "  これからの作業ツリーは Orca で作る: orca worktree create --name <名前> --base-branch <基の branch>"
  echo "  上の作業ツリーは消さない。中身は hirai-worktrees list で確かめる"
fi

# 5. hirai-notify
if [ "$notify" != orca ]; then
  say 対象外 "hirai-notify: notify: orca でないリポ"
elif ! command -v hirai-notify >/dev/null 2>&1; then
  say 残り "hirai-notify: PATH に無い（プラグインの導入を確かめ、Claude Code を開き直す）"
elif hirai-notify --help </dev/null >/dev/null 2>&1; then
  say 済 "hirai-notify: 打てる"
else
  say 残り "hirai-notify: --help が失敗する（古い版か壊れている。/tkm-harness:update）"
fi

if [ "$has_left" -eq 1 ]; then echo "結果: 残り"
elif [ "$has_unknown" -eq 1 ]; then echo "結果: 未確認"
else echo "結果: 済"; fi
exit 0
