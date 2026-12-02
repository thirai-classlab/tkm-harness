#!/usr/bin/env bash
# onboard-second.sh [プラグインの root] -> あとから入る人の道・版の比べ・block のリポ・Orca が無いとき・写しの判定・入っていない人の画面下の検査。
# 不備を 1 行ずつ出す。無ければ何も出さず exit 0。tests/smoke.sh の case 10 が呼ぶ。本物の orca は呼ばない。HOME は使い捨て。
set -uo pipefail
ROOT="${1:-$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && builtin pwd -P)}"
unset CLAUDECODE CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT CLAUDE_CONFIG_DIR ORCA_WORKTREE_ID HC_TASKS HC_WORKTREE HC_NOTIFY \
  TKM_HARNESS_TASKS TKM_HARNESS_WORKTREE TKM_HARNESS_NOTIFY TKM_HARNESS_PROJECT HC_PR TKM_HARNESS_PR \
  HARNESS_UPDATE_CHECK HARNESS_UPDATE_URL HARNESS_UPDATE_INTERVAL HARNESS_MARKETPLACE_NAME HC_STATUSLINE_NOTICE GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR

T="$(mktemp -d)" && T="$(CDPATH= builtin cd -- "$T" && builtin pwd -P)" || exit 1
trap 'rm -rf "$T"' EXIT
BAD=0
bad() { printf '%s\n' "$*"; BAD=1; }
has() { grep -qF -- "$2" <<<"$1" || bad "[$3] 「$2」が出ない: $(tr '\n' '|' <<<"$1" | cut -c1-400)"; }
hasnt() { ! grep -qF -- "$2" <<<"$1" || bad "[$3] 「$2」が出る: $(tr '\n' '|' <<<"$1" | cut -c1-400)"; }

mkdir -p "$T/tools" "$T/fake" "$T/ghp"
for c in bash sh git cat sed awk grep head tail tr dirname basename mktemp rm cp mv mkdir chmod ls date sort uniq wc cut env sleep ln find cmp cksum jq; do
  p="$(command -v "$c")" && ln -s "$p" "$T/tools/$c"
done
ln -s "$(python3 -c 'import sys; print(sys.executable)')" "$T/tools/python3"
printf '#!/bin/sh\necho "{}"\n' > "$T/fake/orca"
printf '#!/bin/sh\ncase "$1" in setup) echo "{\\"steps\\": []}" ;; *) echo ok ;; esac\n' > "$T/ghp/hirai-task"
chmod +x "$T/fake/orca" "$T/ghp/hirai-task"
BASE="$T/tools"
g() { git -C "$1" -c user.email=t@example.invalid -c user.name=t -c commit.gpgsign=false "${@:2}"; }

H="$T/home"; PD="$H/.claude/plugins"; mkdir -p "$PD/marketplaces/tkm-harness"
R="$T/R"; git init -q "$R"; mkdir -p "$R/.claude"
settings() { printf '{"enabledPlugins":{"tkm-harness@tkm-harness":true},"env":{"TKM_HARNESS_TASKS":"github-project","TKM_HARNESS_PROJECT":"7"%s}}\n' "$1" > "$R/.claude/settings.json"; }
settings ',"TKM_HARNESS_WORKTREE":"block"'
# 古い写し（tkm の目印はあるが中身が違う）・.gitignore なし
{ sed -n '1,2p' "$ROOT/scripts/statusline.sh"; echo 'echo old'; } > "$R/.claude/statusline.sh"
g "$R" add -A; g "$R" commit -qm init
g "$R" worktree add -q "$T/W" -b w
rows() { python3 -I -c 'import json,sys
print(json.dumps({"plugins": {"tkm-harness@tkm-harness": [{"scope": "project", "projectPath": sys.argv[1], "version": sys.argv[2], "installPath": "/nowhere"}]}}))' "$1" "$2" > "$PD/installed_plugins.json"; }
mv_() { echo "$1" > "$PD/marketplaces/tkm-harness/VERSION"; }
st() { local d="$1" pre="$2" out rc; shift 2
  out="$(cd "$d" && env HOME="$H" PATH="${pre:+$pre:}$BASE" bash "$ROOT/scripts/onboard-state.sh" "$@" 2>&1)"; rc=$?
  printf '%s\nrc=%s\n' "$out" "$rc"; }

# --- 版 ---
rows "$R" 4.4.0; mv_ 4.5.1
o="$(st "$R" "$T/fake")"; has "$o" '版 古い 4.4.0 → 4.5.1' ver-old; has "$o" 'claude plugin update tkm-harness@tkm-harness --scope project' ver-old
has "$(st "$T/W" "$T/fake")" '版 古い 4.4.0 → 4.5.1' ver-old-from-worktree
rows "$R" 4.5.1; has "$(st "$R" "$T/fake")" '版 最新 4.5.1' ver-new
rows "$R" 4.10.0; mv_ 4.9.0; has "$(st "$R" "$T/fake")" '版 最新 4.10.0' ver-numeric
# ほかの作業ツリーに残った古い行は数えない
python3 -I -c 'import json,sys
rows = [{"scope": "project", "projectPath": sys.argv[1], "version": "4.5.1"}, {"scope": "local", "projectPath": sys.argv[2], "version": "4.4.0"}]
print(json.dumps({"plugins": {"tkm-harness@tkm-harness": rows}}))' "$R" "$T/W" > "$PD/installed_plugins.json"; mv_ 4.5.1
has "$(st "$R" "$T/fake")" '版 最新 4.5.1' ver-other-worktree-row
has "$(st "$T/W" "$T/fake")" '版 古い 4.4.0' ver-this-worktree-row
rows "$T/elsewhere" 4.4.0; mv_ 4.5.1; has "$(st "$R" "$T/fake")" '版 未確認' ver-other-repo
rows "$R" 4.4.0; rm "$PD/marketplaces/tkm-harness/VERSION"; has "$(st "$R" "$T/fake")" '版 未確認' ver-no-market
mv_ 4.5.1

# --- 導入済みのリポの見分け ---
has "$(st "$R" "$T/fake")" '導入 済' imported
has "$(st "$R" "$T/fake")" '1 回だけ聞く' imported-ask
for drop in enabledPlugins TKM_HARNESS_TASKS TKM_HARNESS_PROJECT; do
  git init -q "$T/N-$drop"; mkdir -p "$T/N-$drop/.claude"
  sed "s/$drop/x$drop/" "$R/.claude/settings.json" > "$T/N-$drop/.claude/settings.json"; g "$T/N-$drop" add -A; g "$T/N-$drop" commit -qm i
  has "$(st "$T/N-$drop" "$T/fake")" '導入 まだ' "not-imported:$drop"
done
git init -q "$T/U"; mkdir -p "$T/U/.claude"; cp "$R/.claude/settings.json" "$T/U/.claude/"; g "$T/U" commit -qm e --allow-empty
has "$(st "$T/U" "$T/fake")" '導入 まだ' uncommitted

# --- 受け持たない人: 書き込みと commit の提案が 0 件 ---
o="$(st "$R" "$T/fake" --not-owner)"
has "$o" '持ち主の作業（あなたは書かない）: 項目 3・4・5・6・8・9・11・13' not-owner
has "$o" '見るのは項目 1・2・7・10・12 と gh の scope' not-owner
has "$(st "$R" "" --not-owner)" 'Orca が無い' not-owner-no-orca; hasnt "$(st "$R" "" --not-owner)" '項目 9 残り' not-owner-no-orca
for w in commit '写し 違う' '書き込み' '--untrack' 'gitignore-sync' 'plugin-check-sync' '手順 3' '手順 8' 'rc=1'; do hasnt "$o" "$w" "not-owner:$w"; done
o="$(st "$R" "$T/fake")"; has "$o" '写し 違う .claude/statusline.sh' owner-sees-copy; hasnt "$o" '持ち主の作業' owner

# --- block のリポ: 本体では書き始めない ---
has "$o" '書き込み ここでは始めない' block-main
has "$o" 'origin の既定の branch' block-main
hasnt "$(cd "$T/W" && env HOME="$H" PATH="$T/fake:$BASE" ORCA_WORKTREE_ID="r::$T/W" bash "$ROOT/scripts/onboard-state.sh")" '書き込み ここでは始めない' block-orca-wt
has "$(st "$T/W" "$T/fake")" '書き込み ここでは始めない' block-manual-wt
o="$(st "$R" "")"; has "$o" '項目 9 残り（Orca が無い）' block-no-orca; has "$o" 'orca worktree create --name <名前>' block-no-orca
hasnt "$(st "$R" "$T/fake")" '項目 9 残り' block-with-orca
settings ',"TKM_HARNESS_WORKTREE":"warn"'; o="$(st "$R" "")"; hasnt "$o" '書き込み ここでは始めない' warn; hasnt "$o" '項目 9 残り' warn
settings ',"TKM_HARNESS_WORKTREE":"block"'

# 手順 0 の bash を block のリポの本体で逐語に走らせても、git status が増えない
awk '/^```bash/ {f=1; n++; next} f && /^```/ {f=0} f && n == 1' "$ROOT/commands/onboard.md" > "$T/step0.sh"
before="$(g "$R" status --porcelain)"
o="$(cd "$R" && env -i PATH="$T/ghp:$T/fake:$BASE" HOME="$H" CLAUDE_PLUGIN_ROOT="$ROOT" bash "$T/step0.sh" 2>&1)"
[ "$before" = "$(g "$R" status --porcelain)" ] || bad "[step0-readonly] 手順 0 が作業ツリーを変えた"
has "$o" '版 古い' step0-runs-state; has "$o" '書き込み ここでは始めない' step0-runs-state
o="$(cd "$R" && env -i PATH="$BASE" HOME="$H" CLAUDE_PLUGIN_ROOT="$ROOT" bash "$T/step0.sh" 2>&1)"
has "$o" 'hirai-task が見つからない' step0-stop; hasnt "$o" '版 ' step0-stop; hasnt "$o" 'command not found' step0-stop
# 前身の行は件数だけ（このリポと全体の行は出す）
awk "/<<'PY'/ {f=1; next} /^PY\$/ {f=0} f" "$ROOT/commands/onboard.md" > "$T/step0.py"
python3 -I -c 'import json,sys
rows = [{"scope": "local", "projectPath": sys.argv[1] + "/gone%d" % i} for i in range(30)] + [{"scope": "local", "projectPath": sys.argv[1] + "/R"}]
print(json.dumps({"plugins": {"hirai-lite@hirai-lite": rows}}))' "$T" > "$T/lite.json"
o="$(cd "$R" && python3 -I - "$T/lite.json" "$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)" < "$T/step0.py" 2>&1)"
has "$o" '[このリポ]' lite-count; has "$o" 'ほかの場所の行 30 件' lite-count
[ "$(grep -c . <<<"$o")" -le 3 ] || bad "[lite-count] 前身の行を件数にしていない"

# --- 写し: tkm の写しでないものは、判定にも入れ替えにも入れない ---
UH="$T/uh"; mkdir -p "$UH/.claude" "$T/proj"; printf '#!/bin/sh\necho my-own-statusline\n' > "$UH/.claude/statusline.sh"
o="$(cd "$T/proj" && env HOME="$UH" PATH="$BASE" GIT_CEILING_DIRECTORIES="$T" bash "$ROOT/scripts/onboard-state.sh")"
has "$o" '写し 対象外' own-copy; hasnt "$o" '写し 違う' own-copy; hasnt "$o" '写し 無い' own-copy
sync_f() { env HOME="$UH" PATH="$BASE" bash -c '. "$1/scripts/update-check.sh"; harness_sync_owned_scripts "$1" "$2" force' _ "$ROOT" "$1" 2>&1; }
sync_f "$T/proj" >/dev/null
[ "$(sed -n 2p "$UH/.claude/statusline.sh")" = 'echo my-own-statusline' ] && [ -z "$(find "$UH/.claude" -name '*.bak')" ] && [ ! -e "$UH/.claude/context-usage.sh" ] \
  || bad "[own-copy] 自分で作った statusline.sh を入れ替えた: $(ls "$UH/.claude")"
mkdir -p "$T/proj2/.claude"; { sed -n '1,2p' "$ROOT/scripts/statusline.sh"; echo old; } > "$T/proj2/.claude/statusline.sh"
o="$(cd "$T/proj2" && env HOME="$T/emptyhome" PATH="$BASE" GIT_CEILING_DIRECTORIES="$T" bash "$ROOT/scripts/onboard-state.sh")"
has "$o" '写し 違う .claude/statusline.sh' tkm-copy; has "$o" '写し 無い .claude/tasks-path.sh（/update は置かない。残りに数えない）' tkm-copy
has "$o" '写し 無い .claude/context-usage.sh（/update が置く）' tkm-copy
sync_f "$T/proj2" >/dev/null; cmp -s "$ROOT/scripts/statusline.sh" "$T/proj2/.claude/statusline.sh" || bad "[tkm-copy] tkm の写しを入れ替えない"

# --- Orca が無いときの拒否の文と開始時の文 ---
ev="$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$R" "$R/new")"
deny() { printf '%s' "$ev" | env HOME="$H" PATH="${1:+$1:}$BASE" CLAUDE_PROJECT_DIR="$R" bash "$ROOT/hooks/worktree-guard.sh" 2>&1; }
ctx() { env HOME="$H" PATH="${1:+$1:}$BASE" CLAUDE_PROJECT_DIR="$R" bash "$ROOT/scripts/orca-context.sh" 2>&1; }
for fn in deny ctx; do
  o="$($fn "")"; has "$o" '先に Orca を入れて' "no-orca:$fn"; has "$o" 'https://github.com/stablyai/orca' "no-orca:$fn"
  has "$o" 'やりかけの変更は先に自分の端末で commit' "no-orca:$fn"
  o="$($fn "$T/fake")"; hasnt "$o" '先に Orca を入れて' "with-orca:$fn"; has "$o" 'やりかけの変更は先に自分の端末で commit' "with-orca:$fn"
done
has "$(deny "")" '"deny"' deny-still-denies

# --- 入っていない人の画面下 ---
S="$T/S"; git init -q "$S"; mkdir -p "$S/.claude/hooks"
printf '{"env":{"TKM_HARNESS_TASKS":"github-project"}}\n' > "$S/.claude/settings.json"
cp "$ROOT/scripts/statusline.sh" "$ROOT/scripts/tasks-path.sh" "$ROOT/scripts/context-usage.sh" "$S/.claude/"
mkdir -p "$T/noplug"
sl() { (cd "$S" && env -i HOME="$T/noplug" PATH="$BASE" CLAUDE_PROJECT_DIR="$S" NO_COLOR=1 TMPDIR="$T/tmp" bash .claude/statusline.sh </dev/null 2>&1; echo "rc=$?"); }
o="$(sl)"; has "$o" 'tkm-harness が入っていない（か壊れている）' sl-missing
has "$o" 'claude plugin marketplace add <配布元>' sl-missing; has "$o" 'claude plugin install tkm-harness@tkm-harness --scope project' sl-missing
hasnt "$o" '/tkm-harness:' sl-missing; has "$o" 'rc=0' sl-missing
printf "SOURCE='ex-org/ex-harness'\n" > "$S/.claude/hooks/tkm-harness-check.sh"
has "$(sl)" 'claude plugin marketplace add ex-org/ex-harness' sl-source
printf "SOURCE='x; echo pwned'\n" > "$S/.claude/hooks/tkm-harness-check.sh"; hasnt "$(sl)" 'pwned' sl-source-checked
printf '{"env":{"TKM_HARNESS_TASKS":"ledger"}}\n' > "$S/.claude/settings.json"; has "$(sl)" '/tkm-harness:config' sl-ledger

# --- 古い版の知らせ: 通信の控えが古くても、入手先の手元の版が新しければ出る ---
OLD="$PD/cache/tkm-harness/tkm-harness/4.4.0"; mkdir -p "$OLD"; echo 4.4.0 > "$OLD/VERSION"
flag() { env HOME="$H" PATH="$BASE" TMPDIR="$T/tmp" bash -c '. "$1/scripts/update-check.sh"; harness_update_flag_sync "$2" "$3"; cat "$(harness_update_flag_file "$3")" 2>/dev/null; echo; harness_update_notice "$2" "$3"' _ "$ROOT" "$1" "$S" 2>&1; }
mv_ 4.5.1; o="$(flag "$OLD")"; has "$o" '4.4.0 4.5.1' notice-market; has "$o" '更新あり v4.4.0 → v4.5.1' notice-market
mv_ 4.4.0; hasnt "$(flag "$OLD")" '4.4.0 4.' notice-same
mv_ 9.9.9; mkdir -p "$T/devroot"; echo 4.4.0 > "$T/devroot/VERSION"; hasnt "$(flag "$T/devroot")" '9.9.9' notice-not-installed
mv_ 4.5.1

# --- 版を上げても古いまま残る写しは、会話の始まりに 1 行で言う（書き換えない） ---
C="$T/C"; git init -q "$C"; mkdir -p "$C/.claude"
{ sed -n "1,2p" "$ROOT/scripts/statusline.sh"; echo old; } > "$C/.claude/statusline.sh"
cp "$ROOT/scripts/tasks-path.sh" "$C/.claude/"
ssn() { env HOME="$H" PATH="$BASE" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$C" TMPDIR="$T/tmp" HARNESS_UPDATE_URL="file:///nonexistent" "$@" bash "$ROOT/hooks/session-start.sh" 2>&1 </dev/null; }
o="$(ssn X=1)"; has "$o" "写しがこのプラグインと違います: .claude/statusline.sh（" stale-copy; hasnt "$o" "tasks-path.sh" stale-copy
[ "$(grep -c . <<<"$o")" -le 5 ] || bad "[stale-copy] 開始時の表示が 5 行を超える"
[ "$(sed -n 3p "$C/.claude/statusline.sh")" = old ] || bad "[stale-copy] 写しを書き換えた"
hasnt "$(ssn HARNESS_UPDATE_CHECK=off)" "写しがこのプラグインと違います" stale-off
printf "#!/bin/sh\necho own\n" > "$C/.claude/statusline.sh"; hasnt "$(ssn X=1)" "写しがこのプラグインと違います" stale-own
cp "$ROOT/scripts/statusline.sh" "$C/.claude/"; hasnt "$(ssn X=1)" "写しがこのプラグインと違います" stale-same
(cd "$C" && env HOME="$H" PATH="$BASE" bash "$ROOT/scripts/plugin-check-sync.sh" --source ex-org/ex-harness) >/dev/null 2>&1
hasnt "$(ssn X=1)" "写しがこのプラグインと違います" stale-watch-same
echo "# old" >> "$C/.claude/hooks/tkm-harness-check.sh"; has "$(ssn X=1)" ".claude/hooks/tkm-harness-check.sh" stale-watch

# --- 前の版が配った写しは、どれも tkm の写し ---
if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  for n in statusline.sh tasks-path.sh context-usage.sh; do
    for rev in $(git -C "$ROOT" log --format=%h -- "scripts/$n"); do
      git -C "$ROOT" show "$rev:scripts/$n" > "$T/old.sh" 2>/dev/null || continue
      bash -c '. "$1/scripts/update-check.sh"; harness_is_owned_copy "$2" "$3"' _ "$ROOT" "$T/old.sh" "$n" || { bad "[old-copy] ${rev} の ${n} を tkm の写しと読まない: $(sed -n 2p "$T/old.sh")"; break; }
    done
  done
fi
for mark in '# statusLine (1 行): <model> | x' ; do
  printf '#!/usr/bin/env bash\n%s\n' "$mark" > "$T/old.sh"
  bash -c '. "$1/scripts/update-check.sh"; harness_is_owned_copy "$2" statusline.sh' _ "$ROOT" "$T/old.sh" || bad "[old-copy] 1 行の版の statusline を読まない"
done
printf '#!/usr/bin/env bash\n# 台帳 (タスク一覧) のパス解決\n' > "$T/old.sh"
bash -c '. "$1/scripts/update-check.sh"; harness_is_owned_copy "$2" tasks-path.sh' _ "$ROOT" "$T/old.sh" || bad "[old-copy] 最初の版の tasks-path を読まない"

# --- 控えを読めないとき: 会話の始まりが背景で load-repair を打つ（読めるとき・担当の会話では打たない） ---
FP="$T/fakeplug"; mkdir -p "$FP/bin"; cp -R "$ROOT/hooks" "$ROOT/scripts" "$ROOT/templates" "$FP/"; cp "$ROOT/VERSION" "$FP/"
cat > "$FP/bin/hirai-task" <<'FAKE'
#!/usr/bin/env bash
echo "$@" >> "$FAKE_LOG"
case "$1" in
  is-coordinator) exit "${FAKE_COORD:-0}" ;;
  load) exit "${FAKE_LOAD_RC:-3}" ;;
  load-repair) sleep 3; echo done >> "$FAKE_LOG" ;;
esac
exit 0
FAKE
chmod +x "$FP/bin/hirai-task"
LR="$T/LR"; git init -q "$LR"; mkdir -p "$LR/.claude"; printf '{"env":{"TKM_HARNESS_TASKS":"github-project"}}\n' > "$LR/.claude/settings.json"
lr() { : > "$T/lr.log"; env HOME="$H" PATH="$BASE" CLAUDE_PLUGIN_ROOT="$FP" CLAUDE_PROJECT_DIR="$LR" TMPDIR="$T/tmp" HARNESS_UPDATE_CHECK=off FAKE_LOG="$T/lr.log" "$@" bash "$FP/hooks/session-start.sh" 2>&1 </dev/null; }
called() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do grep -qx load-repair "$T/lr.log" && return 0; sleep 0.2; done; return 1; }
s0="$(date +%s)"; o="$(lr X=1)"; e=$(( $(date +%s) - s0 ))
has "$o" '背景で取り直しています' repair-line; called || bad "[repair-call] load-repair を打たない: $(tr '\n' '|' < "$T/lr.log")"
[ "$e" -le 2 ] || bad "[repair-wait] 会話の始まりが取り直しを ${e} 秒待った"
lr FAKE_LOAD_RC=0 >/dev/null; sleep 0.5; ! grep -qx load-repair "$T/lr.log" || bad "[repair-readable] 控えが読めるのに取り直す"
lr FAKE_COORD=1 >/dev/null; sleep 0.5; ! grep -qx load-repair "$T/lr.log" || bad "[repair-worker] 担当の会話で取り直す"

# --- 手順書と README ---
on="$ROOT/commands/onboard.md"
for w in 'onboard-state.sh' '導入を受け持つ人' '持ち主の作業（あなたは書かない）' '本体の checkout では始めない' \
  'claude plugin update tkm-harness@tkm-harness --scope project' '版が最新' 'gh auth refresh -s project' 'claude plugin list' 'Orca が無い' '写し 違う' '共有の `.claude/settings.json` は書き換えない'; do
  grep -qF -- "$w" "$on" || bad "[docs] onboard.md に「${w}」が無い"
done
grep -F 'claude plugin install tkm-harness --marketplace' "$ROOT/README.md" >/dev/null && grep -qF 'GitHub Project で使うリポは `--scope project`' "$ROOT/README.md" \
  || bad "[docs] README の 1 行の install に project の範囲の案内が無い"
exit "$BAD"
