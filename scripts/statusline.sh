#!/usr/bin/env bash
# statusLine (2 行)。1 行目 = いまの状態 / 2 行目 = 次にできる操作。
#   1 行目: <model> | ctx <N>% ・5h <N>% ・7d <N>% | mode: <進め方> | <branch> | やること <N>
#   2 行目: 設定を確認・変更 → /tkm-harness:config [    <お知らせ>]
# 進め方は「正式名（短い解説）」で出す (normal（確認あり）/ loop（自動で進む）)。正式名だけでは
# 意味が伝わらず、解説だけでは設定ファイル (mode.yml) の中身と結び付かないため両方を出す。
# 2 行目の設定リンクは**常時**出す。お知らせはその後ろに最大 1 件だけ (優先: 更新あり >
# context 使用率が閾値以上)。どちらでもなければお知らせは出さず、リンクだけが残る。
# HC_STATUSLINE_NOTICE=off でお知らせを止める (リンクは残る)。
# GitHub の形 (tasks: github-project) で導入の残りがあるときは、お知らせとは別に「導入 残り N: 項目 → /tkm-harness:onboard」を
# 2 行目の末尾に足す (控えを読むだけ。残りが無ければ出さない。HC_STATUSLINE_NOTICE=off で一緒に止まる)。
# notify が orca のときは、受けた JSON をそのまま Orca の画面下の道具 (~/.orca/agent-hooks/claude-statusline.sh) にも渡す
# (Claude Code が使う statusLine は 1 つだけで、プロジェクトの設定がユーザーの設定を隠すため。背景で・出力を捨てて・
# この表示と exit code に影響しない)。
# stdin は Claude Code の session JSON。jq 不在 / JSON 破損 / 台帳不在 / git 外でも
# 必ず 2 行返して exit 0 (fail-open)。NO_COLOR が非空なら色を落とす。
#
# **色は補助でしかない。** 色覚特性や配色設定で色が伝わらない環境があるため、色を落としても
# 意味が読み取れる文面にする (数値には %、進め方には normal（確認あり）/ loop（自動で進む）、リンクにはコマンド名を
# 必ず文字として出す)。色だけで区別する要素を作らない。
#
# **この scripts は通信しない。** 画面下部は何度も描き直されるため、更新の有無は
# SessionStart 側 (scripts/update-check.sh の harness_update_flag_sync) が置いたフラグ 1 ファイルの
# 有無を見るだけにする。取得も版の比較もここでは行わない。
# フラグのパスは CLAUDE_PROJECT_DIR の cksum で鍵を作る。update-check.sh の
# harness_update_flag_file と同じ式 — この scripts はプラグインの置き場所を知れず
# update-check.sh を source できない (導入先に複製されるのは statusline.sh 自身だけで、
# update-check.sh は複製の対象外) ため、鍵の式だけをここにも書く (2 か所とも変えること)。
set -uo pipefail

here="$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && builtin pwd -P)" || here="."
root="${CLAUDE_PROJECT_DIR:-$PWD}"
input="$(cat 2>/dev/null || true)"

# 色: モデル名 / branch / やること = グレー、使用率 = 緑→黄→赤、進め方 = normal/loop で別色、
# 設定リンク = 控えめなシアン、お知らせ = 黄。NO_COLOR が非空なら全て空にする。
E=$'\033'; R="${E}[0m"; DIM="${E}[2m"; GRN="${E}[32m"; YEL="${E}[33m"; RED="${E}[31m"
MAG="${E}[35m"; LNK="${E}[2;36m"
if [ -n "${NO_COLOR:-}" ]; then R=""; DIM=""; GRN=""; YEL=""; RED=""; MAG=""; LNK=""; fi
SEP="${DIM} | ${R}"

jqf() {  # JSON から 1 フィールド。jq 不在なら空。
  command -v jq >/dev/null 2>&1 || return 0
  printf '%s' "$input" | jq -r "$1 // empty" 2>/dev/null || true
}

lbl() { printf '%s%s%s' "$DIM" "$1" "$R"; }

pct() {  # 使用率を整数 % + 色に。非数は "—"。0-100 に clamp。
  local v="${1%%.*}" col="$GRN"
  case "$v" in ''|null|*[!0-9-]*) printf '%s—%s' "$DIM" "$R"; return 0 ;; esac
  if [ "$v" -lt 0 ] 2>/dev/null; then v=0; elif [ "$v" -gt 100 ] 2>/dev/null; then v=100; fi
  if [ "$v" -ge 80 ] 2>/dev/null; then col="$RED"; elif [ "$v" -ge 50 ] 2>/dev/null; then col="$YEL"; fi
  printf '%s%s%%%s' "$col" "$v" "$R"
}

# 共通ライブラリ (同じディレクトリ) を先に読み、root を harness_root に解く (自分の .claude を持たないサブディレクトリで開いても
# mode.yml・台帳・更新の鍵が toplevel と同じ値になり、自分の .claude を持つパッケージではそこを読む)。解くのはここ 1 回だけ (毎回動くので git を二重に打たない)。
# tasks-path.sh と statusline.sh はどちらもプラグイン所有で、/init と /update が対で入れ替える。
[ -f "$here/tasks-path.sh" ] && . "$here/tasks-path.sh" 2>/dev/null || true
opened="$root"   # 開いた dir (台帳は「開いた dir → root」の順で引く)
if command -v harness_root >/dev/null 2>&1; then
  root="$(harness_root "$root")"
fi

# notify: orca のとき、同じ JSON を Orca の道具へ渡す。Claude Code は statusLine を 1 つしか使わず、プロジェクトの設定がユーザーの
# 設定を隠すので、ここで渡さないと Orca に使用量が届かない。背景 + 出力は全部捨てる (標準出力を引き継ぐと、Claude Code が閉じるのを待つ)。
# notify: off・道具が無い・実行できないときは何もしない。失敗してもこの表示と exit code は変わらない。
orca_statusline="${HOME:-}/.orca/agent-hooks/claude-statusline.sh"
# 安い検査を先にする (道具が無い人は、notify を読む python3 を起こさない)
if [ -n "${HOME:-}" ] && [ -f "$orca_statusline" ] && [ -x "$orca_statusline" ] \
  && command -v harness_notify >/dev/null 2>&1 && [ "$(harness_notify "$root" 2>/dev/null || true)" = "orca" ]; then
  { printf '%s' "$input" | "$orca_statusline"; } >/dev/null 2>&1 &
fi

model="$(jqf '.model.display_name')"; [ -n "$model" ] || model="Claude"

# --- context 使用率 ---------------------------------------------------------
# 計算は scripts/context-usage.sh に集約している (自動処理 hooks/context-budget.sh も同じ関数を通す)。
# ここで独自に割り算しない。v1.9.0 までは画面下部が Claude Code の済みの百分率をそのまま出し、
# hook は 200,000 固定で割っていたため、窓が 1,000,000 の会話で 17% と 83% が同時に出た。
#
# 窓サイズ (context_window_size) は**画面下部の入力 JSON にしか無い**。hook 側の入力にも
# transcript にも環境変数にも無いので、ここで観測して控えへ書き、hook はそれを読む。
[ -f "$here/context-usage.sh" ] && . "$here/context-usage.sh" 2>/dev/null || true

ctx_pct=""
if command -v harness_ctx_percent >/dev/null 2>&1; then
  ctx_session="$(harness_ctx_json_string "$input" session_id || true)"
  ctx_win_seen="$(harness_ctx_window_from_json "$input" || true)"
  [ -n "$ctx_win_seen" ] && harness_ctx_window_remember "$ctx_session" "$ctx_win_seen"
  ctx_tokens="$(harness_ctx_tokens_from_json "$input" || true)"
  if [ -n "$ctx_tokens" ] && ! harness_ctx_window_unknown "$ctx_tokens" "$ctx_session"; then
    ctx_pct="$(harness_ctx_percent "$ctx_tokens" "$(harness_ctx_window "$ctx_tokens" "$ctx_session")")"
  fi
fi
# トークン数が取れない Claude Code (旧版) では、渡された済みの百分率をそのまま使う。
[ -n "$ctx_pct" ] || ctx_pct="$(jqf '.context_window.used_percentage')"

ctx="$(pct "$ctx_pct")"
h5="$(pct "$(jqf '.rate_limits.five_hour.used_percentage')")"
d7="$(pct "$(jqf '.rate_limits.seven_day.used_percentage')")"

branch="$(jqf '.workspace.repo.branch')"
[ -n "$branch" ] || branch="$(git -C "$root" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
[ -n "$branch" ] || branch="-"


# mode: 解決順は harness_mode (HC_MODE > env TKM_HARNESS_MODE > settings の file の env > mode.yml [予備。プロジェクト > ホーム] > normal)。
# SessionStart (hooks/session-start.sh) と /config も同じ関数を通す。ここで独自に解決しない。
# 表示は「正式名（解説）」に整える (未知の値はそのまま出す)。色は補助で、文字だけでも区別できる。
if command -v harness_mode >/dev/null 2>&1; then
  mode="$(harness_mode "$root")"
else
  mode="${HC_MODE:-normal}"
fi
[ -n "$mode" ] || mode="normal"
case "$mode" in
  normal) mode_label="normal（確認あり）";   mode_col="$GRN" ;;
  loop)   mode_label="loop（自動で進む）";    mode_col="$MAG" ;;
  *)      mode_label="$mode";                mode_col="$DIM" ;;
esac

# 未完了タスク: tasks (settings.json の env TKM_HARNESS_TASKS。harness_tasks_form が決める) が決める。ledger は台帳の件数、unset (設定が無い) は件数を出さず「tasks 未設定」、github-project は
# `hirai-task line` (控えを読むだけ。--refresh を付けないので gh を叩かない。HIRAI_TASK_ROOT で会話のリポを渡す。
# 取り直しは session-start.sh が起こす)。github-project のときだけ見出し語を「あなたの番」に替える —
# 「やること 6（承認…」だと 6 を Project 番号のように読めるため。
# この複製は古い tasks-path.sh と組になることがある (harness_tasks_form が無い) — その場合は昔どおり ledger。
todo="—"
todo_label="やること"
tasks_form="ledger"
plugin_missing=0
if command -v harness_tasks_form >/dev/null 2>&1; then
  tasks_form="$(harness_tasks_form "$root" 2>/dev/null || echo ledger)"
fi
if [ "$tasks_form" = "github-project" ]; then
  todo_label="あなたの番"
  # 画面下の PATH にプラグインの bin/ は入らない。harness_pm_task_bin で絶対 path を引く
  # (古い tasks-path.sh の複製には無いので、その場合だけ PATH の hirai-task に頼る)。
  pm_task=""
  if command -v harness_pm_task_bin >/dev/null 2>&1; then
    pm_task="$(harness_pm_task_bin "$root" 2>/dev/null || true)"
  elif command -v hirai-task >/dev/null 2>&1; then
    pm_task="$(command -v hirai-task)"
  fi
  if [ -n "$pm_task" ]; then
    # 会話のリポ (root) で引く (cwd がリポの中の別リポでも、会話のリポの件数を出す)
    # --age: 件数の控えが 10 分より古いときだけ「（N 分前）」を添える (GHP-R7.5。古い hirai-task は --age を断って空になるので、そのときは昔の形で引き直す)
    todo_ghp="$(HIRAI_TASK_ROOT="$root" "$pm_task" line --age 2>/dev/null || true)"
    [ -n "$todo_ghp" ] || todo_ghp="$(HIRAI_TASK_ROOT="$root" "$pm_task" line 2>/dev/null || true)"
    [ -n "$todo_ghp" ] && todo="$todo_ghp"
  else
    todo="tkm-harness が入っていない（か壊れている）"
    plugin_missing=1
  fi
elif [ "$tasks_form" = "unset" ]; then
  todo_label="tasks"; todo="未設定"
elif command -v harness_tasks_file >/dev/null 2>&1; then
  list="$(harness_tasks_file "$opened" 2>/dev/null || true)"
  if [ -n "$list" ] && [ -f "$list" ]; then todo="$(harness_open_tasks "$list")"; fi
fi

# --- お知らせ (2 行目の後段): 上から順に 1 つだけ、どれにも当たらなければ何も出さない ---
#   1. 更新あり  … SessionStart が置いたフラグの有無だけを見る (通信しない)
#   2. context 高 … 使用率が HC_CONTEXT_THRESHOLD 以上
notice=""
if [ "${HC_STATUSLINE_NOTICE:-on}" != "off" ]; then
  update_flag_key="$(printf '%s' "$root" | cksum 2>/dev/null | awk '{print $1}')"
  [ -n "$update_flag_key" ] || update_flag_key="default"
  if [ "${HARNESS_UPDATE_CHECK:-on}" != "off" ] \
    && [ -s "${TMPDIR:-/tmp}/claude-harness-lite/update-available-${update_flag_key}" ]; then
    notice="更新あり → /tkm-harness:update"
  elif command -v harness_ctx_over_threshold >/dev/null 2>&1 \
    && harness_ctx_over_threshold "${ctx_pct%%.*}"; then
    notice="きりの良いところで /tkm-harness:state save"
  fi
fi

# --- 導入の残り (2 行目の末尾): GitHub の形のときだけ。控えを読むだけ (gh を呼ばない)。残りが無い・控えが無いなら出さない ---
onboard=""
if [ "$tasks_form" = "github-project" ] && [ "${HC_STATUSLINE_NOTICE:-on}" != "off" ] \
  && command -v harness_onboard_remaining >/dev/null 2>&1; then
  onboard_left="$(harness_onboard_remaining "$root" 2>/dev/null || true)"
  [ -n "$onboard_left" ] && onboard="導入 残り ${onboard_left} → /tkm-harness:onboard"
fi

# 1 行目 = いまの状態 (モデル名 / 残り容量 / 進め方 / ブランチ / やること)
line1="${DIM}${model}${R}${SEP}$(lbl ctx) ${ctx} ${DIM}・${R}$(lbl 5h) ${h5} ${DIM}・${R}$(lbl 7d) ${d7}"
line1="${line1}${SEP}$(lbl 'mode:') ${mode_col}${mode_label}${R}"
line1="${line1}${SEP}${DIM}${branch}${R}"
line1="${line1}${SEP}$(lbl "$todo_label") ${DIM}${todo}${R}"

# 2 行目 = 次にできる操作。設定リンクは常時、お知らせはその後ろに 1 件だけ。
line2="${LNK}設定を確認・変更 → /tkm-harness:config${R}"
[ -n "$notice" ] && line2="${line2}    ${YEL}${notice}${R}"
[ -n "$onboard" ] && line2="${line2}    ${YEL}${onboard}${R}"

# プラグインが無いと /tkm-harness: のコマンドは打てないので、2 行目は入れる 2 行に替える。配布元の名前はここに書かず、
# リポに置いた見張り (.claude/hooks/tkm-harness-check.sh) の値を使う (使える字の形だけ。無ければ <配布元>)
if [ "$plugin_missing" -eq 1 ]; then
  src="$(sed -n "s/^SOURCE='\([A-Za-z0-9._/:-]*\)'$/\1/p" "$root/.claude/hooks/tkm-harness-check.sh" 2>/dev/null | head -1)"
  line2="${YEL}本体の checkout で打つ: claude plugin marketplace add ${src:-<配布元>}${R}
${YEL}claude plugin install tkm-harness@tkm-harness --scope project（打ったら開き直す）${R}"
fi

printf '%s\n%s\n' "$line1" "$line2"
exit 0
