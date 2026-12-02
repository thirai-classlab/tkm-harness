#!/usr/bin/env bash
# onboard-orca.sh [プラグインの root] -> 「Orca を実際に使えるか」と「プラグインが入っていない人への見張り」の検査。
# 不備を 1 行ずつ出す。無ければ何も出さず exit 0。tests/smoke.sh の case 10 と scripts/orca-onboard.sh --selftest が呼ぶ。
# 本物の orca は呼ばない（PATH は使い捨ての bin だけ）。HOME も使い捨て。
set -uo pipefail
ROOT="${1:-$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && builtin pwd -P)}"
# 呼ぶ側の会話の値を持ち込まない
unset CLAUDECODE CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT CLAUDE_CONFIG_DIR ORCA_WORKTREE_ID HC_TASKS HC_WORKTREE HC_NOTIFY \
  TKM_HARNESS_TASKS TKM_HARNESS_WORKTREE TKM_HARNESS_NOTIFY HC_PR TKM_HARNESS_PR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR

T="$(mktemp -d)" && T="$(CDPATH= builtin cd -- "$T" && builtin pwd -P)" || exit 1
trap 'rm -rf "$T"' EXIT
BAD=0
bad() { printf '%s\n' "$*"; BAD=1; }
has() { grep -qF -- "$2" <<<"$1" || bad "[$3] 「$2」が出ない: $(tr '\n' '|' <<<"$1")"; }
hasnt() { ! grep -qF -- "$2" <<<"$1" || bad "[$3] 「$2」が出る: $(tr '\n' '|' <<<"$1")"; }

# --- 使い捨ての PATH（本物の orca・hirai-notify が混ざらないように、要る道具だけを張る） ---
mkdir -p "$T/tools" "$T/fake" "$T/notify" "$T/home"
for c in bash sh git cat sed awk grep head tail tr dirname basename mktemp rm cp mv mkdir chmod ls date sort uniq wc cut env sleep ln find cmp; do
  p="$(command -v "$c")" && ln -s "$p" "$T/tools/$c"
done
ln -s "$(python3 -c 'import sys; print(sys.executable)')" "$T/tools/python3"
cat > "$T/fake/orca" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"
case "${FAKE_MODE:-ok}" in
  fail) echo "runtime is not running" >&2; exit 1 ;;
  hang) sleep 30; exit 0 ;;
esac
cat "$FAKE_JSON"
EOF
cat > "$T/notify/hirai-notify" <<'EOF'
#!/bin/sh
exit "${NOTIFY_RC:-0}"
EOF
chmod +x "$T/fake/orca" "$T/notify/hirai-notify"
BASE_PATH="$T/tools"
export FAKE_LOG="$T/orca.log"

# --- 使い捨てのリポ: 本体 R・Orca の作業ツリー W1・自分で切った W2・W1 の入れ子・.tmp の下 ---
g() { git -C "$1" -c user.email=t@example.invalid -c user.name=t -c commit.gpgsign=false "${@:2}"; }
git init -q "$T/R"
mkdir -p "$T/R/.claude"; echo x > "$T/R/f"
printf '.tmp/\n.claude/worktrees/\n' > "$T/R/.gitignore"
g "$T/R" add -A; g "$T/R" commit -qm init
g "$T/R" worktree add -q "$T/W1" -b w1
g "$T/R" worktree add -q "$T/W2 手" -b w2
g "$T/R" worktree add -q "$T/W1/.claude/worktrees/agent-1" -b a1
g "$T/R" worktree add -q "$T/R/.tmp/scratch" -b s1
g "$T/R" worktree add -q "$T/R/.claude/worktrees/agent-main" -b a2
g "$T/R" worktree add -q "$T/GONE" -b gone; rm -rf "$T/GONE"   # 消えた dir（prunable）は数えない
git init -q "$T/OTHER"; g "$T/OTHER" commit -qm init --allow-empty

cfg() { printf '{"env":{"TKM_HARNESS_WORKTREE":"%s","TKM_HARNESS_NOTIFY":"%s"}}\n' "$1" "$2" > "$T/R/.claude/settings.json"
  local d; for d in "$T/W1" "$T/W2 手" "$T/W1/.claude/worktrees/agent-1"; do mkdir -p "$d/.claude"; cp "$T/R/.claude/settings.json" "$d/.claude/settings.json"; done; }
list_json() { # list_json <truncated> <path>...
  python3 -I -c 'import json,sys
print(json.dumps({"ok": True, "result": {"worktrees": [{"path": p} for p in sys.argv[2:]], "truncated": sys.argv[1] == "true"}}))' "$@" > "$T/list.json"; }
export FAKE_JSON="$T/list.json"
list_json false "$T/R" "$T/W1"

# oc <打つ dir> <PATH の頭> [env...] -> orca-onboard.sh の出力（末尾に rc=N）
oc() { local d="$1" pre="$2" out rc; shift 2
  out="$(cd "$d" && env HOME="$T/home" PATH="${pre:+$pre:}$BASE_PATH" "$@" bash "$ROOT/scripts/orca-onboard.sh" 2>&1)"; rc=$?
  printf '%s\nrc=%s\n' "$out" "$rc"; }
FN="$T/fake:$T/notify"
# 最初の姿（読むだけの確かめに使う）
files() { find "$T/R" "$T/W1" "$T/W2 手" "$T/home" -type f ! -path '*/.git/*' ! -name '.git' ! -name settings.json -print | sort; g "$T/R" worktree list; }
FILES0="$(files)"

# 対象外: off のリポでは orca を呼ばない
cfg off off; : > "$FAKE_LOG"
o="$(oc "$T/R" "$FN")"
has "$o" '結果: 対象外' off; has "$o" 'rc=0' off
[ ! -s "$FAKE_LOG" ] || bad "[off] 対象外なのに orca を呼んだ"

# orca の CLI が無い
cfg block off
o="$(oc "$T/R" "")"
has "$o" '残り orca の CLI: Orca が入っていない' no-cli; has "$o" 'https://github.com/stablyai/orca' no-cli
has "$o" '結果: 残り' no-cli; has "$o" 'rc=0' no-cli; has "$o" '未確認 Orca の外で切った作業ツリー' no-cli

# 一覧が引けない・固まる
o="$(oc "$T/R" "$FN" FAKE_MODE=fail)"
has "$o" '残り Orca の一覧: Orca の app が動いていない・つながっていない' list-fail; has "$o" 'rc=0' list-fail
if [ "${ONBOARD_ORCA_NO_HANG:-}" != 1 ]; then   # 壊した写しの確かめでは、時間切れを見る回のほかは飛ばす
  s="$(date +%s)"; o="$(oc "$T/R" "$FN" FAKE_MODE=hang)"; e=$(( $(date +%s) - s ))
  has "$o" '残り Orca の一覧' list-hang
  [ "$e" -le 12 ] || bad "[list-hang] 固まった orca を ${e} 秒待った"
fi

# 本体の checkout は残りにしない。自分で切った作業ツリー 1 本（空白と日本語の path）。入れ子と .tmp の下は数えない
: > "$FAKE_LOG"
o="$(oc "$T/R" "$FN")"
has "$o" '済 orca の CLI' main; has "$o" '済 Orca の一覧' main
has "$o" '対象外 いまの会話: 本体の checkout（コーディネーター用）' main
has "$o" '残り Orca の外で切った作業ツリー: 1 本' manual; has "$o" "$T/W2 手" manual
hasnt "$o" 'agent-1' manual; hasnt "$o" 'scratch' manual; hasnt "$o" 'agent-main' manual-main-nested; hasnt "$o" 'GONE' manual-gone
has "$o" '編集と git commit が止まります' manual-block; has "$o" 'orca worktree create --name' manual-block
has "$o" 'hirai-worktrees list' manual
hasnt "$o" 'worktree remove' manual; hasnt "$o" 'worktree rm' manual
has "$o" '対象外 hirai-notify' notify-off
grep -qv '^worktree list ' "$FAKE_LOG" && bad "[read-only] 一覧のほかの orca を呼んだ: $(cat "$FAKE_LOG")"

# warn では「止まります」と言わない
cfg warn off; o="$(oc "$T/R" "$FN")"
has "$o" '残り Orca の外で切った作業ツリー: 1 本' manual-warn; hasnt "$o" '止まります' manual-warn

# 全部 Orca の一覧に在る
cfg block off; list_json false "$T/R" "$T/W1" "$T/W2 手"
o="$(oc "$T/R" "$FN")"
has "$o" '済 Orca の外で切った作業ツリー: 0 本' all-listed; has "$o" '結果: 済' all-listed

# 一覧が途中で切れている・読めない -> 数を言わない
list_json true "$T/R"; o="$(oc "$T/R" "$FN")"
has "$o" '未確認 Orca の外で切った作業ツリー' truncated; has "$o" '結果: 未確認' truncated
echo 'not json' > "$T/list.json"; o="$(oc "$T/R" "$FN")"
has "$o" '未確認 Orca の外で切った作業ツリー' bad-json; has "$o" 'rc=0' bad-json
list_json false "$T/R" "$T/W1"

# exit 0 でも応答が読めない・ok でない（別の道具の orca など）は「引けた」にしない
for resp in 'screen reader started' '{"ok":false,"error":{"message":"x"}}' '{"ok":true,"result":{}}' '{"ok":false,"result":{"worktrees":[]}}'; do
  printf '%s\n' "$resp" > "$T/list.json"; o="$(oc "$T/R" "$FN")"
  has "$o" '残り Orca の一覧: Orca の app が動いていない' "bad-response:$resp"; hasnt "$o" '結果: 済' "bad-response:$resp"
done
# 本体の checkout が一覧に無い = このリポ（この clone）が Orca に登録されていない
list_json false "$T/W1"; o="$(oc "$T/R" "$FN")"; has "$o" '残り Orca の一覧: このリポ' unregistered
list_json false "$T/R" "$T/W1"

# いまの会話: Orca の作業ツリー・入れ子・自分で切った作業ツリー・git でない dir
o="$(oc "$T/W1" "$FN" ORCA_WORKTREE_ID="repo::$T/W1")"
has "$o" '済 いまの会話: Orca の作業ツリー' in-orca
o="$(oc "$T/W1/.claude/worktrees/agent-1" "$FN" ORCA_WORKTREE_ID="repo::$T/W1")"
has "$o" '済 いまの会話: Orca の作業ツリー' in-orca-nested
o="$(oc "$T/W2 手" "$FN")"
has "$o" '残り いまの会話: Orca の作業ツリーではない' not-orca
o="$(oc "$T/W2 手" "$FN" ORCA_WORKTREE_ID="repo::$T/W1")"
has "$o" '残り いまの会話' other-id
mkdir -p "$T/plain/.claude"; printf '{"env":{"TKM_HARNESS_WORKTREE":"block"}}\n' > "$T/plain/.claude/settings.json"
o="$(oc "$T/plain" "$FN" GIT_CEILING_DIRECTORIES="$T")"
has "$o" 'rc=0' no-git; has "$o" '対象外' no-git

# notify: orca -> hirai-notify
cfg off orca; list_json false "$T/R" "$T/W1" "$T/W2 手"
o="$(oc "$T/R" "$FN")"; has "$o" '済 hirai-notify' notify-ok; has "$o" '結果: 済' notify-ok
o="$(oc "$T/R" "$T/fake")"; has "$o" '残り hirai-notify: PATH に無い' notify-missing
o="$(oc "$T/R" "$FN" NOTIFY_RC=2)"; has "$o" '残り hirai-notify' notify-rc
env PATH="$BASE_PATH" bash "$ROOT/bin/hirai-notify" --help >/dev/null 2>&1 || bad "[notify-help] bin/hirai-notify --help が exit 0 でない"
env PATH="$BASE_PATH" bash "$ROOT/bin/hirai-notify" >/dev/null 2>&1; [ "$?" = 2 ] || bad "[notify-help] 引数なしが exit 2 でない"

# 読むだけ: ここまで何度打っても、ファイルも作業ツリーも増えていない
cfg block orca
content() { files; find "$T/R" "$T/home" -type f ! -path '*/.git/*' -exec cat {} +; g "$T/R" status --porcelain; }
before="$(content)"; oc "$T/R" "$FN" >/dev/null
[ "$FILES0" = "$(files)" ] && [ "$before" = "$(content)" ] || bad "[read-only] リポか HOME が変わった"

# 判定の関数のファイルが読めないとき: guard は通し（止めない）、開始時の行は「止まりません」と言う
mkdir -p "$T/nolib"; cp -R "$ROOT/hooks" "$ROOT/scripts" "$T/nolib/"; rm "$T/nolib/scripts/orca-worktree.sh"
ev="$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$T/R" "$T/R/f")"
o="$(printf '%s' "$ev" | env HOME="$T/home" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/R" bash "$T/nolib/hooks/worktree-guard.sh" 2>&1; echo "rc=$?")"
[ "$o" = 'rc=0' ] || bad "[nolib-guard] 関数が読めないのに通さない: $o"
o="$(env HOME="$T/home" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/R" bash "$T/nolib/scripts/orca-context.sh" 2>&1)"
has "$o" '止まりません' nolib-context
o="$(printf '%s' "$ev" | env HOME="$T/home" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/R" bash "$ROOT/hooks/worktree-guard.sh" 2>&1)"
has "$o" '"deny"' lib-guard

# --- 会話の始まりの 1 行 ---
ss() { env HOME="$T/home" PATH="${1:+$1:}$BASE_PATH" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$T/R" HARNESS_UPDATE_CHECK=off \
  bash "$ROOT/hooks/session-start.sh" 2>&1 </dev/null; }
: > "$FAKE_LOG"
cfg off orca; o="$(ss "$FN" | head -1)"; has "$o" 'notify: orca・pr: feature・Orca: 使える' line-notify
cfg warn off; o="$(ss "$FN" | head -1)"; has "$o" 'Orca: 使える' line-warn
cfg block off; o="$(ss "" | head -1)"
has "$o" 'Orca: 見つからない（orca の CLI が無い。/tkm-harness:onboard）' line-missing
cfg off off; o="$(ss "$FN")"; hasnt "$o" 'Orca:' line-off
[ ! -s "$FAKE_LOG" ] || bad "[line] session-start が orca を打った: $(cat "$FAKE_LOG")"

# --- 見張り（プラグインなしで動く） ---
H="$T/ph"; mkdir -p "$H/.claude/plugins"
IP="$H/.claude/plugins/installed_plugins.json"
CHK="$T/check.sh"
git init -q "$T/render"
(cd "$T/render" && env HOME="$T/home" PATH="$BASE_PATH" bash "$ROOT/scripts/plugin-check-sync.sh" --source ex-org/ex-harness) >/dev/null 2>&1
cp "$T/render/.claude/hooks/tkm-harness-check.sh" "$CHK" 2>/dev/null || bad "[check] 見張りの写しを作れない"
ip() { # ip <scope> <projectPath> [key] [version]
  python3 -I -c 'import json,sys
scope, path, key, ver = sys.argv[1:5]
row = {"scope": scope, "version": ver, "installPath": "/nowhere"}
if path: row["projectPath"] = path
print(json.dumps({"version": 2, "plugins": {key: [row]}}))' "$1" "$2" "${3:-tkm-harness@tkm-harness}" "${4:-4.5.2}" > "$IP"; }
pc() { env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$1" bash "$CHK" 2>&1 </dev/null; echo "rc=$?"; }
silent() { local o d; for d in "$T/R" "$T/W2 手"; do o="$(pc "$d")"; [ "$o" = 'rc=0' ] || bad "[check:$1] ${d##*/} で何か出る: $o"; done; }
speaks() { local o d; for d in "$T/R" "$T/W2 手"; do o="$(pc "$d")"
  printf '%s\n' "$o" | sed '$d' | python3 -I -c 'import json,sys
d = json.load(sys.stdin)["hookSpecificOutput"]
assert d["hookEventName"] == "SessionStart"
t = d["additionalContext"]
for w in ("claude plugin install tkm-harness --marketplace ex-org/ex-harness --scope project", "開き直", "最初の返事"):
    assert w in t, w' >/dev/null 2>&1 && grep -qx 'rc=0' <<<"$o" || bad "[check:$1] ${d##*/} で案内が出ない: $o"; done; }
ip project "$T/R"; silent installed-project
ip project "$T/W1"; silent installed-from-worktree
ip local "$T/R"; silent installed-local
ip user ""; silent installed-user
ip project "$T/R" tkm-harness@tkm-harness 4.0.0; silent old-version
ip project "$T/R" tkm-harness@my-fork; silent fork
printf '{"version":2,"plugins":{}}\n' > "$IP"; speaks not-installed
rm -f "$IP"; speaks no-file
ip project "$T/OTHER"; speaks other-repo
ip project "$T/gone"; speaks gone-path
ip user "" hirai-lite-v2@hirai-lite 2.9.0; speaks old-plugin-only
for broken in 'not json' '[]' '{"version":2}' '{"plugins":[]}' '{"plugins":{"tkm-harness@tkm-harness":"x"}}' '{"plugins":{"tkm-harness@tkm-harness":[{"v":1}]}}' ''; do
  printf '%s' "$broken" > "$IP"; silent "unreadable:$broken"
done
printf '{"plugins":{}}\n' > "$IP"
o="$(env HOME="$H" PATH="$T/nopy" CLAUDE_PROJECT_DIR="$T/R" "$T/tools/bash" "$CHK" 2>&1 </dev/null; echo "rc=$?")"
[ "$o" = 'rc=0' ] || bad "[check:no-python] 黙って終わらない: $o"
mkdir -p "$T/cfgdir/plugins"; printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"user"}]}}\n' > "$T/cfgdir/plugins/installed_plugins.json"
o="$(env HOME="$H" PATH="$BASE_PATH" CLAUDE_CONFIG_DIR="$T/cfgdir" CLAUDE_PROJECT_DIR="$T/R" bash "$CHK" 2>&1 </dev/null)"
[ -z "$o" ] || bad "[check:config-dir] CLAUDE_CONFIG_DIR の入っている行を読まない: $o"
python3 -I -c 'import json,sys; print(json.dumps({"plugins": {"tkm-harness@tkm-harness": [{"scope": "project", "projectPath": sys.argv[1]}] * 500}}))' "$T/OTHER" > "$IP"
python3 -I -c 'import subprocess,sys,time
s = time.time(); subprocess.run(sys.argv[1:], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL); sys.exit(0 if time.time() - s < 1.0 else 1)' \
  env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/R" bash "$CHK" || bad "[check:time] 500 行で 1 秒を超える"

# 前身（hirai-lite・hirai-lite-v2）だけの機械: tkm-harness を入れてから外す順を言う
ctx() { env HOME="$H" PATH="${3:+$3:}$BASE_PATH" CLAUDE_PROJECT_DIR="$1" ${2:+ORCA_WORKTREE_ID=repo::$2} bash "$CHK" 2>/dev/null </dev/null \
  | python3 -I -c 'import json,sys
raw = sys.stdin.read()
print(json.loads(raw)["hookSpecificOutput"]["additionalContext"] if raw.strip() else "")'; }
rm -f "$T/R/.claude/settings.json" "$T/W1/.claude/settings.json" "$T/W2 手/.claude/settings.json"
for key in hirai-lite@hirai-lite hirai-lite-v2@hirai-lite; do
  for row in "project $T/R" "user "; do
    ip "${row%% *}" "${row#* }" "$key" 3.0.0
    o="$(ctx "$T/W2 手")"; has "$o" "前身のプラグイン $key" "predecessor:$key"; has "$o" '前身は先に外さない' "predecessor:$key"
    has "$o" '/tkm-harness:onboard' "predecessor:$key"
    has "$o" 'claude plugin install tkm-harness --marketplace ex-org/ex-harness --scope project' "predecessor:$key"
  done
done
ip project "$T/OTHER" hirai-lite@hirai-lite; hasnt "$(ctx "$T/R")" '前身' predecessor-other-repo
printf '{"plugins":{}}\n' > "$IP"; hasnt "$(ctx "$T/R")" '前身' no-predecessor

# worktree: warn・block で Orca の作業ツリーでない会話: 作り方を言う（止めない）
git clone -q "$T/R" "$T/CLONE" 2>/dev/null
wtset() { mkdir -p "$1/.claude"; printf '{"env":{"TKM_HARNESS_WORKTREE":"%s"}}\n' "$2" > "$1/.claude/settings.json"; }
printf '{"plugins":{}}\n' > "$IP"
for v in block warn; do
  for d in "$T/R" "$T/W2 手" "$T/CLONE"; do
    wtset "$d" "$v"; o="$(ctx "$d")"
    has "$o" '編集と commit は Orca の作業ツリーで' "wt-outside:$v:${d##*/}"
    has "$o" 'orca worktree create --name <名前>' "wt-outside:$v:${d##*/}"
    has "$o" 'claude plugin install' "wt-outside:$v:${d##*/}"
  done
done
wtset "$T/W1" block; o="$(ctx "$T/W1" "$T/W1")"; hasnt "$o" 'orca worktree create' wt-inside; has "$o" 'claude plugin install' wt-inside
o="$(ctx "$T/R")"; has "$o" 'この機械では orca が打てません' wt-no-cli
o="$(ctx "$T/R" "" "$T/fake")"; hasnt "$o" 'orca が打てません' wt-has-cli
wtset "$T/R" off; hasnt "$(ctx "$T/R")" 'orca worktree create' wt-off
rm -f "$T/R/.claude/settings.json"; hasnt "$(ctx "$T/R")" 'orca worktree create' wt-unset
printf 'worktree: block\n' > "$T/R/.claude/mode.yml"; has "$(ctx "$T/R")" 'orca worktree create' wt-mode-yml
wtset "$T/R" off; hasnt "$(ctx "$T/R")" 'orca worktree create' wt-settings-win; rm -f "$T/R/.claude/mode.yml"
wtset "$T/R" block; ip user ""; [ -z "$(ctx "$T/R")" ] || bad "[wt-installed] 入っているのに何か出る"
ip managed ""; [ -z "$(ctx "$T/R")" ] || bad "[wt-managed] managed の行で何か出る"
printf '{"plugins":{}}\n' > "$IP"
o="$(ctx "$T/W2 手")"; has "$o" "本体の checkout（${T}/R）" install-where
# worktree の値の順: 環境変数 > settings.local.json > settings.json
wtset "$T/R" off
o="$(env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/R" TKM_HARNESS_WORKTREE=block bash "$CHK" </dev/null)"; has "$o" 'orca worktree create' wt-env
o="$(env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/R" HC_WORKTREE=warn bash "$CHK" </dev/null)"; has "$o" 'orca worktree create' wt-hc
printf '{"env":{"TKM_HARNESS_WORKTREE":"block"}}\n' > "$T/R/.claude/settings.local.json"
has "$(ctx "$T/R")" 'orca worktree create' wt-local; rm -f "$T/R/.claude/settings.local.json"
# 環境の GIT_DIR に引きずられない・HOME が git でも HOME には言わない
o="$(env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/W1" ORCA_WORKTREE_ID="repo::$T/W1" GIT_DIR="$T/R/.git" TKM_HARNESS_WORKTREE=block bash "$CHK" </dev/null)"
hasnt "$o" 'orca worktree create' wt-git-dir
git init -q "$T/ghome"; mkdir -p "$T/ghome/.claude/plugins"; printf '{"plugins":{}}\n' > "$T/ghome/.claude/plugins/installed_plugins.json"
o="$(env HOME="$T/ghome" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/ghome" TKM_HARNESS_WORKTREE=block bash "$CHK" </dev/null)"
hasnt "$o" 'orca worktree create' wt-home
# 読めない別のリポの行があっても、ほかの行の判定は変わらない
mkdir -p "$T/locked"; echo 'gitdir: x' > "$T/locked/.git"; chmod 000 "$T/locked/.git"
ip project "$T/locked" hirai-lite@hirai-lite; has "$(ctx "$T/R")" 'claude plugin install' locked-other-row; chmod 644 "$T/locked/.git"
printf '{"plugins":{}}\n' > "$IP"

# --- 見張りを写して登録する道具 ---
KM="$T/home/.claude/plugins"; mkdir -p "$KM"
km() { printf '{"tkm-harness":{"source":%s}}\n' "$1" > "$KM/known_marketplaces.json"; }
km '{"source":"github","repo":"ex-org/ex-harness"}'
sync() { local d="$1" out rc; shift
  out="$(cd "$d" && env HOME="$T/home" PATH="$BASE_PATH" bash "$ROOT/scripts/plugin-check-sync.sh" "$@" 2>&1)"; rc=$?
  printf '%s\nrc=%s\n' "$out" "$rc"; }
new_repo() { rm -rf "$T/S"; git init -q "$T/S"; mkdir -p "$T/S/.claude" "$T/S/sub"; }
S_SET="$T/S/.claude/settings.json"; S_COPY="$T/S/.claude/hooks/tkm-harness-check.sh"
registered() { python3 -I -c 'import json,sys
d = json.load(open(sys.argv[1]))
print(sum("tkm-harness-check.sh" in h.get("command", "") for e in d.get("hooks", {}).get("SessionStart", []) for h in e.get("hooks", [])))' "$S_SET" 2>/dev/null; }

new_repo
printf '{\n  "env": {"A": "日本語"},\n  "hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "echo keep"}]}], "Stop": []}\n}\n' > "$S_SET"
before="$(cat "$S_SET")"; o="$(sync "$T/S" --check)"; has "$o" '残り 見張り' sync-check-before
[ ! -e "$S_COPY" ] && [ "$before" = "$(cat "$S_SET")" ] || bad "[sync] --check が書いた"
o="$(sync "$T/S/sub")"; has "$o" 'rc=0' sync-apply
[ "$(registered)" = 1 ] || bad "[sync] 登録が 1 件でない: $o"
for w in 'echo keep' '"A": "日本語"' '"Stop"'; do grep -qF -- "$w" "$S_SET" || bad "[sync] 既存の ${w} が消えた"; done
grep -qF "ex-org/ex-harness" "$S_COPY" && ! grep -qF '__TKM_SOURCE__' "$S_COPY" || bad "[sync] 写しに配布元が入らない"
printf '{"plugins":{}}\n' > "$IP"
o="$(env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/S" bash -c "$(python3 -I -c 'import json,sys
print([h["command"] for e in json.load(open(sys.argv[1]))["hooks"]["SessionStart"] for h in e["hooks"] if "tkm-harness-check" in h["command"]][0])' "$S_SET" 2>/dev/null)" 2>&1 </dev/null)"
has "$o" '--marketplace ex-org/ex-harness' sync-registered-command
reg_cmd="$(python3 -I -c 'import json,sys
h = [h for e in json.load(open(sys.argv[1]))["hooks"]["SessionStart"] for h in e["hooks"] if "tkm-harness-check" in h["command"]][0]
assert 0 < h["timeout"] <= 10
print(h["command"])' "$S_SET")" || bad "[sync] 登録の timeout が無いか長すぎる"
# 写しが無い checkout（まだ取り込んでいない branch）では、黙って exit 0
o="$(env PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/nowhere" bash -c "$reg_cmd" 2>&1 </dev/null; echo "rc=$?")"
[ "$o" = 'rc=0' ] || bad "[sync-missing-copy] 写しが無いと失敗する: $o"
o="$(sync "$T/S" --check)"; has "$o" 'まだ commit していない' sync-uncommitted
g "$T/S" add -A; g "$T/S" commit -qm c; o="$(sync "$T/S" --check)"; hasnt "$o" 'まだ commit していない' sync-committed
g "$T/S" reset -q --soft HEAD~1 2>/dev/null || g "$T/S" update-ref -d HEAD
printf '{"plugins":{}}\n' > "$IP"
o="$(env HOME="$H" PATH="$BASE_PATH" CLAUDE_PROJECT_DIR="$T/S" bash "$S_COPY" 2>&1 </dev/null)"; has "$o" '--marketplace ex-org/ex-harness' sync-copy-runs
o="$(sync "$T/S" --check)"; has "$o" '済 見張り' sync-check-after
sum1="$(cat "$S_SET" "$S_COPY")"; o="$(sync "$T/S")"; [ "$sum1" = "$(cat "$S_SET" "$S_COPY")" ] || bad "[sync] 2 回目が書き換えた"
# 別の機械の配布元が違っても、写しの配布元は変えない（commit が揺れない）
km '{"source":"directory","path":"/somewhere/local"}'
o="$(sync "$T/S" --check)"; has "$o" '済 見張り' sync-keep-source
echo '# old' >> "$S_COPY"; o="$(sync "$T/S" --check)"; has "$o" '残り 見張り' sync-stale
sync "$T/S" >/dev/null; ! grep -qx '# old' "$S_COPY" || bad "[sync] 古い写しを入れ替えない"
# 配布元が決まらない・使えない字
new_repo; o="$(sync "$T/S")"; has "$o" '--source' sync-no-source; has "$o" 'rc=1' sync-no-source
[ ! -e "$S_COPY" ] && [ ! -e "$S_SET" ] || bad "[sync] 配布元が無いのに書いた"
o="$(sync "$T/S" --source "a/b'; touch $T/pwned; '")"; has "$o" 'rc=1' sync-inject
[ ! -e "$S_COPY" ] || bad "[sync] 使えない配布元を写しに入れた"
o="$(sync "$T/S" --source ex-org/ex-harness)"; has "$o" 'rc=0' sync-source; [ "$(registered)" = 1 ] || bad "[sync] settings.json が無いリポに登録しない"
km '{"source":"git","url":"https://github.com/ex-org/ex-harness.git"}'
new_repo; o="$(sync "$T/S")"; has "$o" 'rc=0' sync-git-url
km '{"source":"git","url":"git@github.com:ex-org/ex-harness.git"}'
new_repo; o="$(sync "$T/S")"; has "$o" 'rc=0' sync-ssh-url
# 認証情報入りの URL・使えない字は、どこから来ても写さない・値を出さない
for url in 'https://x-access-token:DUMMYSECRET@github.com/o/r.git' 'https://DUMMYSECRET@github.com/o/r.git' 'ssh://u:DUMMYSECRET@github.com/o/r.git' "https://h/'DUMMYSECRET"; do
  km "{\"source\":\"git\",\"url\":\"$url\"}"; new_repo
  o="$(sync "$T/S")"; has "$o" 'rc=1' "sync-secret-marketplace:$url"; hasnt "$o" 'DUMMYSECRET' sync-secret-echo
  o="$(sync "$T/S" --source "$url")"; has "$o" 'rc=1' "sync-secret-arg:$url"; hasnt "$o" 'DUMMYSECRET' sync-secret-echo
  [ ! -e "$S_COPY" ] || bad "[sync-secret] 写しに入れた: $url"
done
km '{"source":"github","repo":"ex-org/ex-harness"}'; new_repo; sync "$T/S" >/dev/null
sed 's#^SOURCE=.*#SOURCE='"'"'https://DUMMYSECRET@h/o/r'"'"'#' "$S_COPY" > "$S_COPY.new" && mv "$S_COPY.new" "$S_COPY"
sync "$T/S" >/dev/null; ! grep -qF DUMMYSECRET "$S_COPY" || bad "[sync-secret] 既存の写しの値を引き継いだ"
new_repo; mkdir -p "$T/outclaude"; rm -rf "$T/S/.claude"; ln -s "$T/outclaude" "$T/S/.claude"; o="$(sync "$T/S")"
has "$o" 'rc=1' sync-symlink-claude; [ -z "$(ls -A "$T/outclaude")" ] || bad "[sync] symlink の .claude の先に書いた"
new_repo; mkdir -p "$T/S/.claude/hooks"; echo keep > "$T/outfile"; ln -s "$T/outfile" "$S_COPY"; o="$(sync "$T/S")"
has "$o" 'rc=1' sync-symlink-copy; [ "$(cat "$T/outfile")" = keep ] || bad "[sync] symlink の写しの先に書いた"
new_repo; printf '{"hooks":{"SessionStart":[{"hooks":null}]}}' > "$S_SET"; o="$(sync "$T/S")"; hasnt "$o" 'Traceback' sync-null-hooks
new_repo; printf '{"env":{"A":"\\ud800"}}' > "$S_SET"; o="$(sync "$T/S")"; has "$o" 'rc=1' sync-surrogate
[ ! -e "$S_COPY" ] && [ -z "$(ls "$T/S/.claude" | grep tmp)" ] || bad "[sync-surrogate] 中途半端に書いた"
# 壊れた settings.json・形の違う hooks・symlink には書かない
for broken in '{ broken' '[]' '{"hooks": []}' '{"hooks": {"SessionStart": {}}}'; do
  new_repo; printf '%s' "$broken" > "$S_SET"; o="$(sync "$T/S")"
  has "$o" 'rc=1' "sync-broken:$broken"
  [ "$(cat "$S_SET")" = "$broken" ] && [ ! -e "$S_COPY" ] || bad "[sync:$broken] 書き換えた"
done
new_repo; echo '{}' > "$T/outside.json"; ln -s "$T/outside.json" "$S_SET"; o="$(sync "$T/S")"
has "$o" 'rc=1' sync-symlink; [ "$(cat "$T/outside.json")" = '{}' ] || bad "[sync] symlink の先を書き換えた"
new_repo; mkdir -p "$T/outdir"; ln -s "$T/outdir" "$T/S/.claude/hooks"; o="$(sync "$T/S")"
has "$o" 'rc=1' sync-symlink-dir; [ -z "$(ls "$T/outdir")" ] || bad "[sync] symlink の dir の先に書いた"
# git に入らない場所なら「済」と言わない
new_repo; printf '.claude/hooks/\n' > "$T/S/.gitignore"; o="$(sync "$T/S")"; has "$o" 'rc=1' sync-ignored-apply
[ ! -e "$S_COPY" ] && [ ! -e "$S_SET" ] || bad "[sync-ignored] git に入らないのに書いた"
o="$(sync "$T/S" --check)"
has "$o" '残り 見張り' sync-ignored; has "$o" '.gitignore' sync-ignored
# HOME と git の外には書かない
git init -q "$T/home"; o="$(sync "$T/home")"; [ ! -e "$T/home/.claude/hooks" ] || bad "[sync] HOME に書いた"; rm -rf "$T/home/.git"
mkdir -p "$T/nogit"; o="$(cd "$T/nogit" && env HOME="$T/home" PATH="$BASE_PATH" GIT_CEILING_DIRECTORIES="$T" bash "$ROOT/scripts/plugin-check-sync.sh" 2>&1)"
[ ! -e "$T/nogit/.claude" ] || bad "[sync] git の外に書いた"

# --- 手順書 ---
on="$ROOT/commands/onboard.md"
for w in 'scripts/orca-onboard.sh' 'plugin-check-sync.sh" --check' '| 12 | Orca |' '| 13 | 見張り |' '13 項目' '前身だけの機械' '前身を先に外さない' '旧名の前身を外す' '本体の checkout には書かない'; do
  grep -qF -- "$w" "$on" || bad "[docs] onboard.md に「${w}」が無い"
done
for f in init.md update.md; do
  grep -F 'plugin-check-sync.sh' "$ROOT/commands/$f" | grep -qF '承認' || bad "[docs] ${f} に承認を取って見張りを置く段が無い"
  grep -F 'plugin-check-sync.sh' "$ROOT/commands/$f" | grep -qF '本体の checkout には書かない' || bad "[docs] ${f} に block の本体に書かない、が無い"
done
exit "$BAD"
