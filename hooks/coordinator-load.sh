#!/usr/bin/env bash
# PostToolUse(Bash) の hook。コーディネーターの会話にだけ、次の 2 つを足す（どちらか 1 回に JSON は 1 つ。両方に当たれば表のほう）。
#  1. 振り出し（orca orchestration worker-start・orca worktree set --issue・hirai-task / gh-task.sh の assign・start）か
#     完了（hirai-task / gh-task.sh の done・after-merge・gh pr merge）のあと
#     （区切った各部分を語に分け、コマンドの位置の語で決める。引用の中の文・閉じない引用では出ない）: 必ず 1 回、systemMessage（人の画面に出る。F7）と
#     additionalContext（AI に入る。F8）の両方に出す。段・担当・順番が hook の前回から動いていれば全体のサマリー（`--summary`。セクション〔wave〕の表を含む）+ 作業中の詳細
#     （`load --cached --changed --detail --hook`）、動いていなければ（exit 3）全体のサマリーだけ。
#     「前回」は hook だけが進める印（load-hook.json）。assign・start・done が自分の出力に出した表は人の画面に出ないので、数えない。
#  2. `orca orchestration check` で担当からの知らせを受けたとき（コマンドで当てる。出力に "messages":[] が読め id が無ければ黙る）:
#     動いていれば表を両方に出し、動いていなければ「hirai-task load --changed を打つ」の 1 行を additionalContext に足す。
# 止めない: 操作の可否を変えず、常に exit 0。対象外・load の失敗・空・時間切れ（8 秒）は 1 バイトも出さない（_meta.md 条 5 の context を注ぐだけの hook）。
# GitHub を叩かない: 表は控え（--cached）から。各欄は 10,000 字の内に収め、超えたら末尾を切って「（続きは hirai-task load）」の 1 行にする。
# コーディネーターか（親がいない会話か・tasks が github-project か）の判定は `hirai-task is-coordinator` が持つ。担当の会話・判定できない会話・台帳のリポでは出ない。
# 失効: Claude Code が hook の出力を人の画面と AI の両方へ出す口を別に持ち、表を会話の外で見せられるようになったとき。
set -uo pipefail

# 入力は先に読み切る（読まずに終わると、呼ぶ側の書き込みが途中で切れる）。そのあとで安い分かれ道を見る
input="$(cat 2>/dev/null)" || exit 0
case "$input" in *orchestration*|*worktree*|*hirai-task*|*gh-task*|*merge*) ;; *) exit 0 ;; esac   # python も hirai-task も起こさない
command -v python3 >/dev/null 2>&1 || exit 0
root="${CLAUDE_PLUGIN_ROOT:-$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && builtin pwd -P)}"

# 1 行目 = table（振り出し・完了）/ notice（知らせを受けた）/ 0、2 行目 = cwd
hit="$(printf '%s' "$input" | python3 -I "$root/scripts/hirai_hook_kind.py" 2>/dev/null)" || exit 0
kind="${hit%%$'\n'*}"
case "$kind" in table|notice) ;; *) exit 0 ;; esac
cwd="${hit#*$'\n'}"
[ -n "$cwd" ] && [ -d "$cwd" ] && CDPATH= builtin cd -- "$cwd" >/dev/null 2>&1

task="$root/bin/hirai-task"
[ -x "$task" ] || exit 0
"$task" is-coordinator >/dev/null 2>&1 || exit 0
python3 -I -c '
import json, subprocess, sys
kind, task = sys.argv[1], sys.argv[2]
LIMIT, TAIL = 10000, "（続きは hirai-task load）"
def emit(ctx, message=None):
    out = {"systemMessage": message} if message else {}
    out["hookSpecificOutput"] = {"hookEventName": "PostToolUse", "additionalContext": ctx}
    print(json.dumps(out, ensure_ascii=False))
def cut(text):
    return text if len(text) <= LIMIT else text[: LIMIT - len(TAIL) - 1].rstrip() + "\n" + TAIL
NOTICE = "担当からの知らせを受けました。"
def quiet():  # 表を出せないとき: 知らせなら案内の 1 行だけ、振り出し・完了なら何も出さない
    if kind == "notice":
        emit(NOTICE + "`hirai-task load --changed` を打ち、出力があればそのまま貼ります（段・担当・順番が動いていなければ何も出ません）。")
    sys.exit(0)
try:
    r = subprocess.run([task, "load", "--cached", "--changed", "--detail", "--hook"], capture_output=True, text=True, timeout=8)
except Exception:
    quiet()
detail = r.stdout.strip() if r.returncode == 0 else ""
if not detail and (kind == "notice" or r.returncode != 3):
    quiet()
try:  # 作業中の詳細の前に全体のサマリー（全体の 1 行・残りの内訳・セクション〔wave〕の表・あなたの番）を置く。
    # 会話の最初の表は AI の context に入るだけで人の画面には出ないので、人が wave の表を見るのはここ（4.4.0 で 1 行に絞って消えていたのを戻した）
    summary = subprocess.run([task, "load", "--cached", "--summary"], capture_output=True, text=True, timeout=2).stdout.strip()
except Exception:
    summary = ""
table = "\n\n".join(x for x in (summary, detail) if x)
if not table:  # 控えが無い（--cached が読めない）
    quiet()
head = "この表は人の画面にも出ています（hook）。同じ表を貼り直さず、必要なら要点だけ述べます。\n"
if kind == "notice":
    head = NOTICE + head
emit(cut(head + table), cut(table))
' "$kind" "$task" 2>/dev/null || true
exit 0
