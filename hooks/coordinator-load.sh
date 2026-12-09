#!/usr/bin/env bash
# PostToolUse(Bash)・UserPromptSubmit の hook。コーディネーターの会話にだけ、次を足す（1 回に JSON は 1 つ。両方に当たれば表のほう）。
#  1. 振り出し（orca orchestration worker-start・orca agent launch・orca worktree set --issue・hirai-task / gh-task.sh の assign・start）、
#     完了（hirai-task / gh-task.sh の done・after-merge）、取り込み（gh pr merge）・Ready（gh pr ready）・Approve（gh pr review --approve）のあと
#     （区切った各部分を語に分け、コマンドの位置の語で決める。引用の中の文・閉じない引用では出ない）: 必ず 1 回、systemMessage（人の画面に出る。F7）と
#     additionalContext（AI に入る。F8）の両方に出す。段・担当・順番が hook の前回から動いていれば全体のサマリー（セクション〔wave〕の表を含む）+ 作業中の詳細、
#     動いていなければ全体のサマリーだけ。振り出しのあとは、同じ feature の開いた PR・作業ツリーの知らせを表の前に置く（止めない）。
#     「前回」は hook だけが進める印（load-hook.json）。assign・start・done が自分の出力に出した表は人の画面に出ないので、数えない。
#  2. `orca orchestration check` で担当からの知らせを受けたとき（コマンドで当てる。出力に "messages":[] が読め id が無ければ黙る）:
#     動いていれば表を両方に出し、動いていなければ「hirai-task load --changed を打つ」の 1 行を additionalContext に足す。
#  3. TL が ! で打った gh pr merge・ready など（! は PostToolUse も UserPromptSubmit も起こさない。Claude Code 2.1.330 で実測）:
#     次の UserPromptSubmit で transcript を前回の印から読み、当たれば 1 と同じ表を出す。
# 表は作り直さない: `hirai-task load` が控えを書くときに一緒に書いた表の文（load-render.json）を読むだけ（scripts/hirai_hook_table.py）。
# そのため orca の振り出し（worker-start・agent launch）の直後の表には新しい作業ツリーがまだ入らない（続く hirai-task assign・start が描き直す）。
# 負荷の高い Mac で表の取り出しが打ち切られて黙った（heyapro-app #2506。load average 88 で 3.74 秒）ので、hook の中では表を組まない。
# 黙らない: 表を出す場面で表の文が無い・読めないときは「hirai-task load を打って、出力を切らずに本文へ貼る」の 1 行を両方に出す。
# 止めない: 操作の可否を変えず、常に exit 0（_meta.md 条 5 の context を注ぐだけの hook）。GitHub を叩かない。各欄は 10,000 字の内に収める。
# コーディネーターか（親がいない会話か・tasks が github-project か）の判定は `hirai-task is-coordinator` が持つ。担当の会話・判定できない会話・台帳のリポでは出ない。
# 失効: Claude Code が hook の出力を人の画面と AI の両方へ出す口を別に持ち、表を会話の外で見せられるようになったとき。
set -uo pipefail

# 入力は先に読み切る（読まずに終わると、呼ぶ側の書き込みが途中で切れる）。そのあとで安い分かれ道を見る
input="$(cat 2>/dev/null)" || exit 0
case "$input" in
  *UserPromptSubmit*) ;;   # transcript の ! の行は python が前回の印から読む
  *orchestration*|*worktree*|*hirai-task*|*gh-task*|*merge*|*ready*|*review*|*agent*) ;;
  *) exit 0 ;;   # python も hirai-task も起こさない
esac
command -v python3 >/dev/null 2>&1 || exit 0
root="${CLAUDE_PLUGIN_ROOT:-$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && builtin pwd -P)}"

# 1 行目 = table / notice / 0、2 行目 = cwd、3 行目 = 振り出しの番号（launch 12）、4 行目 = event、5 行目 = ! で打った操作
hit="$(printf '%s' "$input" | python3 -I "$root/scripts/hirai_hook_kind.py" 2>/dev/null)" || exit 0
{ IFS= read -r kind; IFS= read -r cwd; IFS= read -r launch; IFS= read -r event; IFS= read -r said; } <<< "$hit"
case "${kind:-}" in table|notice) ;; *) exit 0 ;; esac
[ -n "${cwd:-}" ] && [ -d "$cwd" ] && CDPATH= builtin cd -- "$cwd" >/dev/null 2>&1

task="$root/bin/hirai-task"
[ -x "$task" ] || exit 0
"$task" is-coordinator >/dev/null 2>&1 || exit 0
python3 -I "$root/scripts/hirai_hook_table.py" "$kind" "${event:-PostToolUse}" "${launch:-}" "${said:-}" 2>/dev/null || true
exit 0
