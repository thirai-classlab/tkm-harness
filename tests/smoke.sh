#!/usr/bin/env bash
# ハーネス自己検証 smoke (10 case)。1 件でも FAIL なら exit 1。
# 予算監査 (case 4-6) は不可逆操作ではないため hook にせず本 smoke で担保する (設計 §4.7)。
#
# 走らせる場所はプラグインのリポジトリ直下。
#   ROOT = $CLAUDE_PLUGIN_ROOT > このスクリプトの 1 つ上 ($BASH_SOURCE 起点)
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${CLAUDE_PLUGIN_ROOT:-}"
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then ROOT="$(cd "$here/.." && pwd)"; fi
HOOKS="$ROOT/hooks"
FAILED=0
# 機能の切り替えは環境変数でも決まる (HM-R2)。Claude Code の中から回しても、外の端末・CI と同じ結果になるよう、開始時に全部消す
# (CLAUDECODE=1 だと settings の file を読まない。必要な検査は env で付け直す)
unset CLAUDE_PLUGIN_ROOT CLAUDECODE HC_TASKS HC_WORKTREE HC_NOTIFY TKM_HARNESS_TASKS TKM_HARNESS_WORKTREE TKM_HARNESS_NOTIFY \
  HC_MODE HC_AUTO_SYNC TKM_HARNESS_MODE TKM_HARNESS_AUTO_SYNC TKM_HARNESS_PROJECT TKM_HARNESS_REPO TKM_HARNESS_LOAD_DEADLINE TKM_HARNESS_LOAD_DEADLINE_LABEL \
  TKM_HARNESS_LOAD_MAINLINE TKM_HARNESS_LOAD_MAINLINE_LABEL TKM_HARNESS_NIGHTLY_CI HIRAI_TASK_PROJECT HIRAI_TASK_REPO HC_PR TKM_HARNESS_PR HC_TL TKM_HARNESS_TL
R6_SKIP_FILE="$(mktemp)"   # HARNESS_SMOKE_QUICK=1 で飛ばした壊した複製の本数（r6_suite は $( ) の中で動くのでファイルに足す）

# mkt -> 実体の path (pwd -P) にした使い捨ての dir。macOS の /var → /private/var の違いで、実体を返す script の出力と期待値が食い違わない
mkt() { local d; d="$(mktemp -d)" && CDPATH= builtin cd -- "$d" >/dev/null 2>&1 && builtin pwd -P; }
# bare_plugin_root <dir> -> bin/hirai-task だけを欠いたプラグインの写し (hooks・scripts・templates・commands・bin のほか)。
#   hook・画面下は CLAUDE_PLUGIN_ROOT の bin/hirai-task を先に採るので、偽の hirai-task を installed_plugins.json か PATH に置く確かめは
#   この写しを CLAUDE_PLUGIN_ROOT に渡す (壊れた導入 = bin/hirai-task が無い、の確かめにも使う)
bare_plugin_root() {
  mkdir -p "$1/bin"
  cp -R "$ROOT/hooks" "$ROOT/scripts" "$ROOT/templates" "$ROOT/commands" "$1/"
  cp -R "$ROOT/bin/." "$1/bin/"; rm -f "$1/bin/hirai-task"
  cp "$ROOT/VERSION" "$1/VERSION"
}

# fake_orca <path> -> 実物の Orca (1.4.229) の断り方のうち、hirai-notify が当たる所を写した偽の orca を置く。受けた send だけを $FAKE_LOG に、worker-show の問い合わせは $FAKE_LOG.show に書く。
#   差出人の端末に動いている Dispatch があるときは FAKE_DISPATCH=<id>（実物は差出人の pane から引く）
#   宛先 … --to も --dispatch-id も FAKE_DISPATCH も無いと断る ／ worker_done … --task-id・--dispatch-id が無い、Dispatch の task と合わないと断る
#   escalation … --dispatch-id も FAKE_DISPATCH も無いと断る ／ question・status は（宛先があれば）断らない
#   worker-show --dispatch <id> --json … task_<id> を返す。--json が無ければ 1 行の文。ctx_gone* は dispatch_not_found で exit 1（実物と同じく、失敗も JSON は標準出力）・
#   ctx_notask* は task の id の無い答え・ctx_down* は --json の 1 回だけ runtime_unavailable・ctx_slow* は 8 秒黙る
#   断った send も含めて、試みた send を全部 $FAKE_LOG.try に書く（「送らずに exit 1」を見るため）
fake_orca() {
  cat > "$1" <<'FAKEORCA'
#!/usr/bin/env bash
val() { local k="$1"; shift; while [ $# -gt 0 ]; do if [ "$1" = "$k" ]; then printf '%s' "${2:-}"; return 0; fi; shift; done; }
if [ "${1:-} ${2:-}" = "orchestration worker-show" ]; then
  printf '%s\n' "$*" >> "$FAKE_LOG.show"
  d="$(val --dispatch "$@")"
  case "$d" in ctx_slow*) exec sleep 8 ;; esac
  case " $* " in
    *" --json "*) ;;
    *) case "$d" in ctx_gone*) echo "Worker Dispatch $d was not found." >&2; exit 1 ;; esac; echo "$d task=task_$d [running] stage=running"; exit 0 ;;
  esac
  case "$d" in
    ctx_down*) printf '{\n  "ok": false,\n  "error": {\n    "code": "runtime_unavailable",\n    "message": "Orca runtime is unavailable."\n  }\n}\n'; exit 1 ;;
    ctx_gone*) printf '{\n  "ok": false,\n  "error": {\n    "code": "dispatch_not_found",\n    "message": "Worker Dispatch %s was not found."\n  }\n}\n' "$d"; exit 1 ;;
    ctx_notask*) printf '{\n  "ok": true,\n  "result": {\n    "dispatch": {\n      "id": "%s"\n    }\n  }\n}\n' "$d"; exit 0 ;;
  esac
  printf '{\n  "ok": true,\n  "result": {\n    "dispatch": {\n      "id": "%s",\n      "taskId": "task_%s",\n      "task_id": "task_%s"\n    }\n  }\n}\n' "$d" "$d" "$d"
  exit 0
fi
[ "${1:-} ${2:-}" = "orchestration send" ] || exit 0
printf '%s\n' "$*" >> "$FAKE_LOG.try"
t="$(val --type "$@")"; d="$(val --dispatch-id "$@")"; k="$(val --task-id "$@")"; to="$(val --to "$@")"
own="${d:-${FAKE_DISPATCH:-}}"
if [ -z "$to" ] && [ -z "$own" ]; then echo "No recipient or active Dispatch Run could be resolved. No effects were applied." >&2; exit 1; fi
if [ "$t" = worker_done ]; then
  [ -n "$k" ] || { echo "worker_done requires taskId." >&2; exit 1; }
  [ -n "$d" ] || { echo "worker_done requires dispatchId." >&2; exit 1; }
  [ "$k" = "task_$d" ] || { echo "worker_done dispatch $d belongs to task_$d, not $k." >&2; exit 1; }
fi
if [ "$t" = escalation ] && [ -z "$own" ]; then echo "No active Dispatch belongs to this message sender." >&2; exit 1; fi
printf '%s\n' "$*" >> "$FAKE_LOG"
FAKEORCA
  chmod +x "$1"
}

# T0 (常時ロード = frontmatter に paths: を持たない rule) に居てよいファイルの許可リスト。
# 層を変える (T0 昇格 / T1 降格) ときはここを更新する。
T0_ALLOWLIST="_meta.md core.md"
T0_MAX=3

# T0 予算は 2 段階。WARN を超えたら PASS のまま警告を出し (余裕があるうちに降格を決める)、
# MAX を超えたら FAIL にして追加を止める。上限を上げても「既定は入れない」原則は変えない
# (_meta.md 条 2: 新規は T1 が既定、T0 にするには立証が要る)。
T0_BUDGET_WARN=6000
T0_BUDGET_MAX=10000

# 承認を求めるときに本文へ出す承認カードの語 (v2.8.0。それまでの「判断材料 5 項目」を置き換えた)。
# SSoT は T2 の docs/rules-reference/approval-template.md (T0 rules/core.md にはカードの名前と
# 1 行目の形だけを置く)。承認はルール追加に限らず、タスク・設計・設定変更・元に戻せない操作にも
# 効く汎用規範なので、本体は skill ではなく T2 に置いてある。語を変えると「どれが欠けているか」を
# 数えられなくなるので、この語のまま検査する。
APPROVAL_ITEMS='決めること 推奨 目的 位置 承認すると しないと 注意'
APPROVAL_TEMPLATE='docs/rules-reference/approval-template.md'
# 承認を求める箇所 (commands/ を全部 grep して洗い出した)。ここに載るコマンドは T2 の型を
# 参照していなければならない。テンプレートは丸写ししない (2 か所に書くと片方が陳腐化する)。
#   init.md は手順 5 の settings.json 差分承認が該当する。v1.14.0 は行数の都合で対象外にし、
#   その除外理由に「手順 8」と書いていた (実際の差分承認は手順 5、手順 8 は二重ロード検査)。
#   v1.14.2 で誤記ごと解消し、検査対象に入れた。
#   update.md / new-task.md は承認を求める箇所を持たない (報告して止まるだけ)。
APPROVAL_SITES='init.md update.md onboard.md add-rule.md state.md config.md new-draft.md start-task.md finish-task.md commit.md rules-audit.md verify.md'

# smoke 自体は外部通信しない。更新検知を要する case 7/8 だけが個別に on を渡す。
export HARNESS_UPDATE_CHECK=off
# 親の会話の環境（coordinator・Orca の端末）が smoke の中の hook・bin に漏れて宛先や判定を変えないよう、頭で外す。個々の確かめは必要な変数を自分で渡す
unset HIRAI_COORDINATOR HIRAI_DISPATCH_ID ORCA_WORKTREE_ID ORCA_TERMINAL_HANDLE

pass() { echo "PASS  case $1: $2"; }
fail() { echo "FAIL  case $1: $2 -- $3"; FAILED=1; }

# frontmatter (先頭 --- から次の --- まで) の中に paths: キーがあれば exit 0、無ければ exit 1。
# 「1 行目が --- か」ではなくキーの有無で判定するため、--- fence だけ残して paths: を消した
# ケースも T0 として検出できる。
has_paths_key() {
  awk '
    NR == 1 { if ($0 != "---") exit; next }
    /^---[[:space:]]*$/ { exit }
    /^paths:/ { found = 1; exit }
    END { exit(found ? 0 : 1) }
  ' "$1" 2>/dev/null
}

# 画面下部は 2 行構成。1 行目 = いまの状態 / 2 行目 = 次にできる操作 (設定リンクは常時表示)。
SL_LINK='設定を確認・変更 → /tkm-harness:config'

# update_flag_path <tmpdir> <project_root> -> 更新ありのフラグのパスを stdout。
# scripts/update-check.sh の harness_update_flag_file と同じ式 (cksum の鍵) を、
# source せずに再現する — case 1/8 はプラグインを source しない生の TMPDIR 操作で
# フラグを仕込む/読むので、鍵の式がここと 2 か所 (update-check.sh・statusline.sh) の
# 計 3 か所でずれると、この smoke 自体が壊れた式を検出できずに緑になる。
update_flag_path() {
  local td="$1" root="$2" key
  key="$(printf '%s' "$root" | cksum 2>/dev/null | awk '{print $1}')"
  [ -n "$key" ] || key="default"
  printf '%s/claude-harness-lite/update-available-%s' "$td" "$key"
}

# sl_shape <画面下部の出力> -> 2 行かつ 2 行目が設定リンクで始まれば rc 0、違えば理由を stdout
sl_shape() {
  local out="$1" n l2
  n="$(printf '%s\n' "$out" | grep -c . || true)"
  if [ "${n:-0}" -ne 2 ]; then printf '2 行ではない (%s 行): %s' "$n" "$out"; return 1; fi
  l2="$(printf '%s\n' "$out" | sed -n '2p')"
  case "$l2" in
    "$SL_LINK"*) return 0 ;;
    *) printf '2 行目が設定リンクで始まっていない: %s' "$l2"; return 1 ;;
  esac
}

# ---------- 6 巡目の確かめ (既存の case から呼ぶ。case は増やさない) ----------
# 各 r6_* は「直した形」を使い捨ての複製で確かめ、外れたものを 1 行ずつ「FAIL <名前> ...」で標準出力に返す (無ければ空)。
# 引数に <相対 path> <sed 式> を渡すと、その複製の 1 か所を直す前の形に壊してから確かめる (壊したら FAIL が出るはず)。
# r6_must_fail <tag> <出力> -> 出力に tag を含む FAIL が無ければ rc 1 (その確かめが壊れても FAIL にならない = 確かめが空振り)。

# r6_scratch <dir> [<相対 path> <sed 式>] -> hooks・scripts・bin の複製 (VERSION は 0.1.0)。壊す式が効かなければ rc 1
r6_scratch() {
  local d="$1" rel="${2:-}" ex="${3:-}"
  mkdir -p "$d/hooks" "$d/scripts" "$d/bin" "$d/commands" "$d/templates"
  cp -R "$ROOT/hooks/." "$d/hooks/"; cp -R "$ROOT/scripts/." "$d/scripts/"; cp -R "$ROOT/bin/." "$d/bin/"; cp -R "$ROOT/commands/." "$d/commands/"; cp -R "$ROOT/templates/." "$d/templates/"
  printf '0.1.0\n' > "$d/VERSION"
  [ -n "$rel" ] || return 0
  cp "$d/$rel" "$d/$rel.orig" && sed -i.bak "$ex" "$d/$rel" && rm -f "$d/$rel.bak"
  if cmp -s "$d/$rel" "$d/$rel.orig"; then rm -f "$d/$rel.orig"; return 1; fi
  rm -f "$d/$rel.orig"
}

r6_must_fail() {
  case "$2" in *"FAIL $1"*) return 0 ;; esac
  return 1
}

# r6_update_checks [<rel> <sed>] -> 足すプラグインの行の絞り・更新の知らせ・開始時と画面下 (u 巡目)
#   A 本体の checkout・別の worktree・別のリポから harness_pm_task_bin が自分のリポの行だけを採る
#   C 更新の知らせは 1 行・coordinator があっても前回の続きは latest.md
#   D cwd が CLAUDE_PROJECT_DIR と違っても、画面下が会話のリポで hirai-task line を引く
r6_update_checks() {
  local s h td M W1 W2 O X o c tb
  s="$(mkt)"; r6_scratch "$s" "$@" || { echo "FAIL 壊す式が効かない: $1"; rm -rf "$s"; return; }
  h="$s/home"; td="$s/td"; M="$s/M"; W1="$s/W1"; W2="$s/W2"; O="$s/O"; X="$s/X"
  mkdir -p "$h/.claude/plugins" "$td" "$M"
  local r
  for r in M O X; do
    mkdir -p "$s/$r"; git init -q "$s/$r" 2>/dev/null
    git -C "$s/$r" -c user.email=a@b -c user.name=a commit -q --allow-empty -m i 2>/dev/null
  done
  git -C "$M" worktree add -q "$W1" -b w1 2>/dev/null; git -C "$M" worktree add -q "$W2" -b w2 2>/dev/null
  for r in pm100:1.0.0 pm101:1.0.1; do
    mkdir -p "$s/${r%%:*}/bin"; printf '%s\n' "${r##*:}" > "$s/${r%%:*}/VERSION"
    printf '#!/usr/bin/env bash\n[ "$1" = line ] && echo "ROOT=${HIRAI_TASK_ROOT:-none}"\nexit 0\n' > "$s/${r%%:*}/bin/hirai-task"
    chmod +x "$s/${r%%:*}/bin/hirai-task"
  done
  # W1 (worktree) で入れた project の行 (pm 1.0.0) と、別のリポ O の行 (pm 1.0.1)
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"project","projectPath":"%s","version":"1.0.0","installPath":"%s/pm100"},{"scope":"project","projectPath":"%s","version":"1.0.1","installPath":"%s/pm101"}]}}\n' \
    "$W1" "$s" "$O" "$s" > "$h/.claude/plugins/installed_plugins.json"
  local want="$s/pm100/bin/hirai-task"
  for r in "$M" "$W1" "$W2"; do
    o="$(HOME="$h" PATH=/usr/bin:/bin /bin/bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_task_bin \"$r\"" 2>/dev/null)"
    [ "$o" = "$want" ] || echo "FAIL A-worktree-row worktree で入れた行が $r から当たらない (期待 $want): [$o]"
  done
  o="$(HOME="$h" PATH=/usr/bin:/bin /bin/bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_task_bin \"$O\"" 2>/dev/null)"
  [ "$o" = "$s/pm101/bin/hirai-task" ] || echo "FAIL A-other-repo 別のリポの行を採らない: [$o]"
  o="$(HOME="$h" PATH=/usr/bin:/bin /bin/bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_task_bin \"$X\"" 2>/dev/null)"
  [ -z "$o" ] || echo "FAIL A-no-row 行の無いリポが他のリポの行を採った: [$o]"
  # 更新の知らせ。0.1.0 → 0.2.0 (1 つのプラグインなので知らせは 1 本。足すプラグイン向けの知らせは無い)
  c="$(TMPDIR="$td" bash -c ". \"$s/scripts/update-check.sh\"; harness_update_cache_dir \"$s\"")"
  mkdir -p "$c"; printf '0.2.0' > "$c/latest"; printf '1.0.2' > "$c/latest-pm"; date +%s > "$c/stamp"
  # 開始時 (更新がある・coordinator が latest.md より新しい。古い latest-pm が残っていても別の知らせは出ない)
  mkdir -p "$M/.claude/state"; printf 'x\n' > "$M/.claude/state/latest.md"; sleep 1; printf 'run:C\n' > "$M/.claude/state/coordinator"
  o="$(cd "$M" && env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$M" HARNESS_UPDATE_CHECK=on \
        HARNESS_UPDATE_URL="http://127.0.0.1:9/VERSION" bash "$s/hooks/session-start.sh" 2>&1 </dev/null)"
  [ "$(printf '%s\n' "$o" | grep -c '更新あり' || true)" = 1 ] || echo "FAIL C-one-line 更新の知らせが 1 行でない: $o"
  printf '%s' "$o" | grep -qF '足すプラグイン' && echo "FAIL C-no-pm-notice 足すプラグインの知らせが出た (1 つのプラグインになった): $o"
  [ "$(printf '%s\n' "$o" | grep -c . || true)" -le 5 ] || echo "FAIL C-five-lines 5 行を超えた: $o"
  printf '%s' "$o" | grep -qF '前回の続き: .claude/state/latest.md' || echo "FAIL C-coordinator-not-resume coordinator が前回の続きに出た: $o"
  # 画面下 (cwd=/tmp・CLAUDE_PROJECT_DIR=本体)
  printf 'tasks: github-project\n' > "$M/.claude/mode.yml"
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"user","version":"1.0.0","installPath":"%s/pm100"}]}}\n' "$s" > "$h/.claude/plugins/installed_plugins.json"
  o="$(cd /tmp && printf '{"context_window":{"used_percentage":12}}' | env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" NO_COLOR=1 \
        CLAUDE_PROJECT_DIR="$M" HARNESS_UPDATE_CHECK=off bash "$s/scripts/statusline.sh" 2>&1)"
  printf '%s' "$o" | grep -qF "ROOT=$M" || echo "FAIL D-statusline-root cwd が違う画面下が会話のリポ (CLAUDE_PROJECT_DIR) で引かない: $o"
  # E サブディレクトリの cwd でも mode.yml は git の toplevel のものを読む (tasks:・worktree:)・開始時の 1 行目も同じ
  mkdir -p "$M/apps/api"; printf 'tasks: github-project\nworktree: block\n' > "$M/.claude/mode.yml"
  o="$(cd "$M/apps/api" && env -u HC_TASKS -u CLAUDE_PROJECT_DIR bash -c ". \"$s/scripts/tasks-path.sh\"; harness_tasks_form \"\$PWD\"" 2>/dev/null)"
  [ "$o" = github-project ] || echo "FAIL E-subdir-tasks サブディレクトリの cwd で tasks: が本体の mode.yml から読めない: [$o]"
  o="$(cd "$M/apps/api" && env -u HC_WORKTREE -u CLAUDE_PROJECT_DIR bash -c ". \"$s/scripts/tasks-path.sh\"; harness_yml_value \"\$PWD\" worktree" 2>/dev/null)"
  [ "$o" = block ] || echo "FAIL E-subdir-yml サブディレクトリの cwd で worktree: が読めない: [$o]"
  o="$(cd "$M/apps/api" && env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$M/apps/api" HARNESS_UPDATE_CHECK=off \
        bash "$s/hooks/session-start.sh" 2>&1 </dev/null | head -1)"
  case "$o" in *'tasks: github-project'*'worktree: block'*) : ;; *) echo "FAIL E-subdir-tasks-line1 サブディレクトリで開いた開始時の 1 行目に tasks:・worktree: が出ない: [$o]" ;; esac
  # TKP-2: 開始時の 1 行目に pr: (設定なしは feature・台帳の形の 2 本は断り付き)。行は増えない
  case "$o" in *'worktree: block'*'pr: feature'*) : ;; *) echo "FAIL E-pr-line1 開始時の 1 行目に pr: feature が出ない: [$o]" ;; esac
  printf '{"env":{"TKM_HARNESS_PR":"design-and-feature"}}\n' > "$M/.claude/settings.json"
  o="$(cd "$M" && env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$M" HARNESS_UPDATE_CHECK=off \
        bash "$s/hooks/session-start.sh" 2>&1 </dev/null)"
  case "$(printf '%s\n' "$o" | head -1)" in *'pr: design-and-feature'*) : ;; *) echo "FAIL E-pr-design github-project で design-and-feature が 1 行目に出ない: [$o]" ;; esac
  [ "$(printf '%s\n' "$o" | grep -c . || true)" -le 5 ] || echo "FAIL E-pr-five-lines pr を足して 5 行を超えた: $o"
  # 台帳の形 (tasks: ledger を書いた) の design-and-feature は断り付きの feature
  printf '{"env":{"TKM_HARNESS_PR":"design-and-feature","TKM_HARNESS_TASKS":"ledger"}}\n' > "$M/.claude/settings.json"
  printf 'worktree: block\n' > "$M/.claude/mode.yml"
  o="$(cd "$M" && env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$M" HARNESS_UPDATE_CHECK=off \
        bash "$s/hooks/session-start.sh" 2>&1 </dev/null | head -1)"
  case "$o" in *'pr: feature（台帳の形では 2 本の形を使わない）'*) : ;; *) echo "FAIL E-pr-ledger 台帳の形の design-and-feature の断りが 1 行目に出ない: [$o]" ;; esac
  # tasks 未設定は別の断り
  printf '{"env":{"TKM_HARNESS_PR":"design-and-feature"}}\n' > "$M/.claude/settings.json"
  o="$(cd "$M" && env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$M" HARNESS_UPDATE_CHECK=off \
        bash "$s/hooks/session-start.sh" 2>&1 </dev/null | head -1)"
  case "$o" in *'pr: feature（tasks が未設定のあいだは 2 本の形を使わない）'*) : ;; *) echo "FAIL E-pr-unset tasks 未設定の design-and-feature の断りが 1 行目に出ない: [$o]" ;; esac
  # 開始時の 1 行目: pr が feature と未知の値のときは、どちらも「pr: feature」(断りも元の値も付かない)
  for pv in feature weird; do
    printf '{"env":{"TKM_HARNESS_PR":"%s"}}\n' "$pv" > "$M/.claude/settings.json"
    o="$(cd "$M" && env -i HOME="$h" PATH=/usr/bin:/bin TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$M" HARNESS_UPDATE_CHECK=off \
          bash "$s/hooks/session-start.sh" 2>&1 </dev/null | head -1)"
    case "$o" in *'pr: feature'*) : ;; *) echo "FAIL E-pr-line1-$pv pr=$pv の開始時の 1 行目に pr: feature が出ない: [$o]" ;; esac
    case "$o" in *'pr: feature（'*|*'design-and-feature'*|*weird*) echo "FAIL E-pr-line1-$pv-clean pr=$pv の 1 行目に断りや元の値が出た: [$o]" ;; esac
  done
  # 「merge で承認」の文が、手順・雛形・規範に残っていない (TKP-12)
  o="$(cd "$s" && grep -rnE 'merge を承認とみなす|merge で承認|merge で受け' commands templates skills rules docs/rules-reference 2>/dev/null || true)"
  [ -z "$o" ] || echo "FAIL E-no-merge-approval 「merge で承認」の文が残っている: $o"
  # コメント「承認」で承認する決まりと「設計を TL に渡す」の書き出しが、手順・雛形・規範・番の数えに残っていない (2026-12-02。承認は PR の Approve)
  o="$(cd "$s" && grep -rnE '設計を TL に渡す|コメント「承認」|「承認」で始め' commands templates skills rules docs/rules-reference scripts/hirai_load.py scripts/hirai_board.py scripts/ghp-path.sh bin/hirai-task 2>/dev/null || true)"
  [ -z "$o" ] || echo "FAIL E-no-comment-approval コメントで承認する決まりが残っている: $o"
  rm -f "$M/.claude/settings.json"; printf 'tasks: github-project\nworktree: block\n' > "$M/.claude/mode.yml"
  # E2 root の解き方 (fix8): 自分の .claude を持つパッケージはそこ・持たないサブディレクトリは toplevel・HOME が git のときは dir のまま
  #     worktree: は toplevel の mode.yml だけ・台帳と state もそこの root を見る
  mkdir -p "$M/packages/app/.claude/rules" "$M/packages/app/.claude/state" "$M/packages/app/src" "$M/apps/api/src"
  printf 'mode: loop\nworktree: off\n' > "$M/packages/app/.claude/mode.yml"; printf 'x\n' > "$M/packages/app/.claude/state/latest.md"
  printf 'mode: normal\nworktree: block\n' > "$M/.claude/mode.yml"
  rr() { ( cd "$1" && env -u HC_MODE -u HC_WORKTREE -u CLAUDE_PROJECT_DIR HOME="${3:-$h}" bash -c ". \"$s/scripts/tasks-path.sh\"; $2" 2>/dev/null ); }
  o="$(rr "$M/packages/app/src" 'harness_root "$PWD"')"
  [ "$o" = "$M/packages/app" ] || echo "FAIL E-subdir-first 自分の .claude を持つパッケージの下で root がそのパッケージにならない: [$o]"
  o="$(rr "$M/packages/app/src" 'harness_mode "$PWD"')"
  [ "$o" = loop ] || echo "FAIL E-subdir-first-mode パッケージの mode.yml を読まない: [$o]"
  o="$(rr "$M/packages/app/src" 'harness_state_dir "$PWD"')"
  [ "$o" = "$M/packages/app/.claude/state" ] || echo "FAIL E-subdir-state-pkg パッケージの下の state が root の .claude/state にならない: [$o]"
  mkdir -p "$M/apps/api/.claude/state"; printf 'x\n' > "$M/apps/api/.claude/state/latest.md"   # marker でない state だけを持つサブディレクトリ
  o="$(rr "$M/apps/api" 'harness_state_dir "$PWD"')"
  [ "$o" = "$M/apps/api/.claude/state" ] || echo "FAIL E-subdir-state 渡された dir に在る .claude/state を先に採らない: [$o]"
  o="$(rr "$M/apps/api/src" 'harness_root "$PWD"; echo; harness_state_dir "$PWD"')"
  [ "$o" = "$M"$'\n'"$M/.claude/state" ] || echo "FAIL E-subdir-nomarker .claude の無いサブディレクトリが toplevel の root・state にならない: [$o]"
  mkdir -p "$X/apps/api/src"   # toplevel にも自分の .claude が無いリポ: root は toplevel のまま
  o="$(rr "$X/apps/api/src" 'harness_root "$PWD"; echo; harness_state_dir "$PWD"')"
  [ "$o" = "$X"$'\n'"$X/.claude/state" ] || echo "FAIL E-subdir-nomarker .claude がどこにも無いリポのサブディレクトリが toplevel の root・state にならない: [$o]"
  o="$(rr "$M/packages/app/src" 'harness_yml_value "$PWD" worktree')"
  [ "$o" = block ] || echo "FAIL E-top-worktree worktree: がパッケージの mode.yml (off) を読んだ。toplevel の block のはず: [$o]"
  local h2; mkdir -p "$s/h2/proj/sub"; h2="$(cd "$s/h2" && pwd -P)"; git init -q "$h2" 2>/dev/null   # HOME 自身が git（手順 0 の判定行は pwd -P の toplevel と比べるので実体の path）
  o="$(rr "$h2/proj/sub" 'harness_root "$PWD"; echo; harness_top "$PWD"' "$h2")"
  [ "$o" = "$h2/proj/sub"$'\n'"$h2/proj/sub" ] || echo "FAIL E-home-git HOME が git のとき root・top が dir のままでない: [$o]"
  # E3 (fix9) mode:・tasks:・auto_sync: は「パッケージ (mode.yml を持つ dir) → toplevel → ホーム」を項目ごとに引く。settings.json だけ・rules だけの dir は toplevel の値
  mkdir -p "$M/apps/web/.claude" "$M/apps/rules/.claude/rules"; printf '{}\n' > "$M/apps/web/.claude/settings.json"
  printf 'mode: loop\ntasks: github-project\nworktree: block\n' > "$M/.claude/mode.yml"
  local sd
  for sd in apps/web apps/rules; do
    o="$(rr "$M/$sd" 'unset HC_TASKS; harness_mode "$PWD"; echo; harness_tasks_form "$PWD"')"
    [ "$o" = loop$'\n'github-project ] || echo "FAIL E-subdir-settings-only $sd (settings.json だけ・rules だけ) で mode・tasks が toplevel の値 (loop・github-project) にならない: [$o]"
  done
  # E3b 項目の無い mode.yml を持つパッケージは、その項目だけ toplevel の値になる・台帳は toplevel のものを引く
  mkdir -p "$M/packages/part/.claude" "$M/docs/tasks"; printf 'mode: normal\n' > "$M/packages/part/.claude/mode.yml"; printf '# 台帳\n' > "$M/docs/tasks/list.md"
  printf 'mode: loop\ntasks: github-project\nauto_sync: on\nworktree: block\n' > "$M/.claude/mode.yml"
  o="$(rr "$M/packages/part" 'unset HC_TASKS HC_AUTO_SYNC; harness_mode "$PWD"; echo; harness_tasks_form "$PWD"; echo; harness_auto_sync "$PWD"')"
  [ "$o" = normal$'\n'github-project$'\n'on ] || echo "FAIL E-package-fallback 項目の無いパッケージの mode.yml で、tasks・auto_sync が toplevel の値にならない: [$o]"
  o="$(rr "$M/apps/web" 'harness_tasks_file "$PWD"')"
  [ "$o" = "$M/docs/tasks/list.md" ] || echo "FAIL E-ledger-toplevel settings.json だけのパッケージで、台帳が toplevel のものにならない: [$o]"
  o="$( cd "$M/apps/api" && env -u HOME -u HC_TASKS -u CLAUDE_PROJECT_DIR bash -c ". \"$s/scripts/tasks-path.sh\"; harness_tasks_form \"\$PWD\"" 2>/dev/null )"
  [ "$o" = github-project ] || echo "FAIL E-home-unset HOME が無いとき、サブディレクトリで toplevel の値が読まれない: [$o]"
  rm -f "$M/docs/tasks/list.md"
  printf 'mode: normal\nworktree: block\n' > "$M/.claude/mode.yml"
  # E4 zsh の chpwd が標準出力に書いても、path を返す関数 (harness_mode_write_file) の出力が崩れない
  if command -v zsh >/dev/null 2>&1; then
    local zp zc
    zp="$(cd "$M/apps/api" && env HOME="$h" zsh -c ". \"$s/scripts/tasks-path.sh\"; harness_mode_write_file \"\$PWD\"" 2>&1)"
    zc="$(cd "$M/apps/api" && env HOME="$h" zsh -c "chpwd() { echo JUNK; }; . \"$s/scripts/tasks-path.sh\"; harness_mode_write_file \"\$PWD\"" 2>&1)"
    { [ -n "$zp" ] && [ "$zp" = "$zc" ]; } || echo "FAIL E-chpwd zsh の chpwd が標準出力に書くと harness_mode_write_file の path が崩れる: 通常 [$zp]・chpwd 付き [$zc]"
  fi
  # E5 HOME が symlink で、実体の HOME が git のとき、root は HOME に解けず dir のまま
  local hl="$s/hl"; mkdir -p "$hl/real/work/bare"; git init -q "$hl/real" 2>/dev/null; ln -s "$hl/real" "$hl/link" 2>/dev/null
  hl="$(cd "$hl" && pwd -P)"
  o="$(rr "$hl/link/work/bare" 'harness_root "$PWD"' "$hl/link")"
  [ "$o" = "$hl/real/work/bare" ] || echo "FAIL E-home-symlink HOME が symlink のとき root が HOME (実体) に解けた。dir のままのはず (期待 $hl/real/work/bare): [$o]"
  # 手順 0 の判定行 (commands/init.md・update.md): サブディレクトリと .claude/state/ だけの dir でだけ「ここはリポのサブディレクトリ」と出る
  local cmdf st0 where hh
  mkdir -p "$M/docs/pp/.claude/state"   # .claude/state/ だけを持つ dir
  for cmdf in init update; do
    st0="$(grep -m1 '^\. "\$P/scripts/tasks-path.sh"' "$s/commands/$cmdf.md" | sed 's/\(echo "ここはリポのサブディレクトリ[^"]*"\).*$/\1/')"
    [ -n "$st0" ] || { echo "FAIL E-step0-line $cmdf.md に手順 0 の判定行が無い"; continue; }
    for where in "$M/apps/api/src:出る" "$M/docs/pp:出る" "$M/packages/app:出ない" "$M:出ない" "$h2/proj/sub:出ない"; do
      hh="$h"; case "$where" in "$h2"/*) hh="$h2" ;; esac
      o="$(cd "${where%%:*}" && env HOME="$hh" P="$s" bash -c "$st0" 2>/dev/null)"
      case "${where##*:}:$o" in 出る:*サブディレクトリ*|出ない:) : ;; *) echo "FAIL E-step0-line $cmdf.md の判定行が ${where%%:*} で ${where##*:} のはずが [$o]" ;; esac
    done
  done
  # F 版の接尾 (-<commit>) を落としてから比べる: 3.0.2-8713c5b11005 は 3.0.1 より新しい・3.0.0-52ce73979469 は 3.0.1 より古い
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"version":"3.0.1","installPath":"/a"},{"version":"3.0.2-8713c5b11005","installPath":"/b"},{"version":"3.0.0-52ce73979469","installPath":"/c"}]}}\n' > "$h/.claude/plugins/installed_plugins.json"
  o="$(HOME="$h" bash -c ". \"$s/scripts/update-check.sh\"; harness_plugin_root_from_installed tkm-harness" 2>/dev/null)"
  [ "$o" = /b ] || echo "FAIL F-suffix-update-check 版の接尾を落とさず並べ替えた (期待 /b): [$o]"
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"user","version":"1.0.0","installPath":"%s/pm100"},{"scope":"user","version":"1.0.1","installPath":"/pmx"},{"scope":"user","version":"1.0.2-8713c5b11005","installPath":"%s/pm101"}]}}\n' "$s" "$s" > "$h/.claude/plugins/installed_plugins.json"
  o="$(HOME="$h" bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_install_dir \"$M\"" 2>/dev/null)"
  [ "$o" = "$s/pm101" ] || echo "FAIL F-suffix-tasks-path 足すプラグインの行の並べ替えが接尾を落とさない (期待 $s/pm101): [$o]"
  # G auto_sync: 同じ版の本体を使う 2 リポのどちらも入れ替わる (控えの鍵に project_root を足してある)
  local R1="$s/R1" R2="$s/R2"
  for r in "$R1" "$R2"; do
    mkdir -p "$r/.claude"; printf 'auto_sync: on\n' > "$r/.claude/mode.yml"; printf '#!/bin/sh\n# statusLine (2 行)\necho OLD\n' > "$r/.claude/statusline.sh"
  done
  for r in "$R1" "$R2"; do
    HOME="$h" TMPDIR="$td" bash -c ". \"$s/scripts/tasks-path.sh\"; . \"$s/scripts/update-check.sh\"; harness_sync_owned_scripts \"$s\" \"$r\"" >/dev/null 2>&1
    cmp -s "$s/scripts/statusline.sh" "$r/.claude/statusline.sh" || echo "FAIL G-auto-sync-two-repos 同じ版の 2 つ目のリポ ($r) が入れ替わらない"
  done
  # H enabledPlugins が false なら「無い」とみなす (local → project → user の順で最初の値が決める)
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"user","version":"1.0.0","installPath":"%s/pm100"}]}}\n' "$s" > "$h/.claude/plugins/installed_plugins.json"
  printf '{"enabledPlugins":{"tkm-harness@tkm-harness":false}}\n' > "$M/.claude/settings.local.json"
  o="$(HOME="$h" bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_install_dir \"$M\"" 2>/dev/null)"
  [ -z "$o" ] || echo "FAIL H-disabled-local settings.local.json で false の足すプラグインを「ある」とみなした: [$o]"
  printf '{"enabledPlugins":{"tkm-harness@tkm-harness":true}}\n' > "$M/.claude/settings.local.json"
  printf '{"enabledPlugins":{"tkm-harness@tkm-harness":false}}\n' > "$M/.claude/settings.json"
  o="$(HOME="$h" bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_install_dir \"$M\"" 2>/dev/null)"
  [ "$o" = "$s/pm100" ] || echo "FAIL H-enabled-local-wins local の true が project の false に勝たない: [$o]"
  rm -f "$M/.claude/settings.local.json"
  o="$(HOME="$h" bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_install_dir \"$M\"" 2>/dev/null)"
  [ -z "$o" ] || echo "FAIL H-disabled-project settings.json で false の足すプラグインを「ある」とみなした: [$o]"
  # worktree (W1) からも、本体の checkout の settings.local.json の false が効く (Claude Code は本体のを使う)
  rm -f "$M/.claude/settings.json"; printf '{"enabledPlugins":{"tkm-harness@tkm-harness":false}}\n' > "$M/.claude/settings.local.json"
  o="$(HOME="$h" bash -c ". \"$s/scripts/tasks-path.sh\"; harness_pm_install_dir \"$W1\"" 2>/dev/null)"
  [ -z "$o" ] || echo "FAIL H-disabled-main-local worktree から見て本体の settings.local.json の false を無視した: [$o]"
  rm -f "$M/.claude/settings.local.json"
  rm -rf "$s"
}

# r6_guard_checks [<rel> <sed>] -> worktree-guard.sh (入れ子・heredoc・日本語・大小・別 worktree)・orca-context.sh (サブディレクトリ表示・guard と同じ判定)
r6_guard_checks() {
  local s; s="$(mkt)"; r6_scratch "$s" "$@" || { echo "FAIL 壊す式が効かない: $1"; rm -rf "$s"; return; }
  cat > "$s/guard-test.sh" <<'R6GUARD'
G="$1"
W0="$(cd "$(dirname "$0")" && pwd -P)"
rm -rf "$W0/t"; mkdir "$W0/t"; T="$W0/t"
cd "$T" || exit 9
git init -q P && cd P && git config user.email a@b && git config user.name a
mkdir -p .claude sub && printf 'worktree: block\n' > .claude/mode.yml && echo x > sub/f.txt
git add -A && git commit -qm i
git worktree add -q ../W -b w
git worktree add -q .claude/worktrees/agent-1 -b a1
git worktree add -q ../W/.claude/worktrees/agent-2 -b a2
git worktree add -q ../W3 -b w3
cd "$T"
fail=0
ed() { printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$T" "$1"; }
bs() { python3 -c 'import json,sys;print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$1" "$2"; }
chk() {
  local want="$1" name="$2" out got; shift 2
  out="$(cat | env "$@" bash "$G" 2>/dev/null)"
  [ -n "$out" ] && got=DENY || got=ALLOW
  if [ "$got" = "$want" ]; then echo "ok   $name ($got)"; else echo "FAIL guard-$name (want $want got $got)"; fail=1; fi
}
ed "$T/P/sub/f.txt" | chk DENY main-edit X=1
ed "$T/W/sub/f.txt" | chk ALLOW worktree-edit ORCA_WORKTREE_ID=repo::$T/W
ed "$T/P/.claude/worktrees/agent-1/sub/f.txt" | chk ALLOW nested-under-P ORCA_WORKTREE_ID=repo::$T/W
ed "$T/W/.claude/worktrees/agent-2/sub/f.txt" | chk ALLOW nested-under-W ORCA_WORKTREE_ID=repo::$T/W
bs "$T/P/.claude/worktrees/agent-1" "git commit -am x" | chk ALLOW nested-commit ORCA_WORKTREE_ID=repo::$T/W
ed "$T/W3/sub/f.txt" | chk DENY other-worktree-with-id ORCA_WORKTREE_ID=repo::$T/W
ed "$T/p/sub/f.txt" | chk DENY case-differing-path X=1
ed "$T/p/sub/new/n.txt" | chk DENY case-differing-new X=1
ed "$T/W/sub/f.txt" | chk ALLOW case-differing-id ORCA_WORKTREE_ID=repo::$T/w
ed "$T/P/.tmp/x" | chk ALLOW tmp X=1
ed "$T/P/.claude/state/coordinator" | chk ALLOW state X=1
bs "$T/P" 'echo "a
b"; cat > .tmp/spec.md <<'"'EOF'"'
git commit -m x
EOF' | chk ALLOW multiline-quote-then-heredoc X=1
bs "$T/P" 'gh issue comment 1 --body "$(cat <<'"'EOF'"'
画面は 5.5" まで
git commit -m x
EOF
)"' | chk ALLOW dq-subst-heredoc X=1
bs "$T/P" 'gh x --body "$(cat <<'"'EOF'"'
hi
EOF
)" && git commit -m x' | chk DENY commit-after-dq-subst X=1
bs "$T/P" 'git commit -m x' | chk DENY plain-commit X=1
bs "$T/P" 'cat <<EOF >x
a
EOF
git commit -m y' | chk DENY commit-after-heredoc X=1
bs "$T/P" 'x=$((1<<2)); git commit -m y' | chk DENY arith-shift X=1
bs "$T/P" 'SIZE="$((1<<20))"
git commit -m y' | chk DENY arith-in-dq X=1
bs "$T/P" '(( n = 1 << 3 ))
git commit -m y' | chk DENY arith-command X=1
bs "$T/P" 'x=$((1<<2))
git commit -m y' | chk DENY arith-shift-nl X=1
bs "$T/P" 'echo "$((1 << SHIFT))" && git add -A
git commit -m y' | chk DENY arith-spaced X=1
bs "$T/P" 'x="$(
# it'"'"'s
echo a
)" && git commit -m y' | chk DENY comment-apostrophe-in-subst X=1
bs "$T/P" 'out="$(git commit -m y)"' | chk DENY commit-in-dq-subst X=1
bs "$T/P" "echo \$'it\\'s' && git commit -m y" | chk DENY ansi-quote-escape X=1
bs "$T/P" 'echo "$((1<<2))" && git status' | chk ALLOW arith-no-commit X=1
bs "$T/P" 'git log --oneline | head -3' | chk ALLOW log-readonly X=1
bs "$T/P" 'x="$(cat <<'"'EOF'"'
git commit -m z
EOF
)"; echo done' | chk ALLOW heredoc-body-in-subst X=1
# -C の起点は cwd（CLAUDE_PROJECT_DIR は -C 等が全く無いときだけ）
mkdir -p "$T/plain"
bs "$T/plain" 'git -C . commit -m y' | chk ALLOW dash-C-base-is-cwd CLAUDE_PROJECT_DIR="$T/P"
bs "$T" "git -C $T/P commit -m y" | chk DENY dash-C-absolute CLAUDE_PROJECT_DIR="$T/non"
# 外側のリポが無視する場所（.tmp/）の下の clone は止めない。無視されない場所の clone は止める
for cl in P/.tmp/clone P/nested-clone; do
  git init -q "$T/$cl"; mkdir -p "$T/$cl/.claude" "$T/$cl/src"; printf 'worktree: block\n' > "$T/$cl/.claude/mode.yml"; echo a > "$T/$cl/src/a.txt"
done
ed "$T/P/.tmp/clone/src/a.txt" | chk ALLOW tmp-clone-edit X=1
bs "$T/P" "git -C $T/P/.tmp/clone commit -am x" | chk ALLOW tmp-clone-commit X=1
ed "$T/P/nested-clone/src/a.txt" | chk DENY nested-clone-edit X=1
bs "$T/P" "git -C $T/P/nested-clone commit -am x" | chk DENY nested-clone-commit X=1
# 算術の読み飛ばし: 閉じない "((" は括弧として読み直す・for (( も文頭の算術として読む・算術の中の引用符と $( ) は読む
bs "$T/P" '((git add -A && git commit -m x) 2>&1 | tail -3)' | chk DENY arith-paren-subshell X=1
bs "$T/P" 'for ((i=1;i<100;i<<=1)); do
git commit -m x
done' | chk DENY for-arith-commit X=1
bs "$T/P" 'echo $((1<<2)); echo commit' | chk ALLOW arith-shift-word-commit X=1
bs "$T/P" 'for ((i=0;i<2;i++)); do echo commit; done' | chk ALLOW for-arith-word-commit X=1
bs "$T/P" 'git commit --dry-run -m x' | chk ALLOW commit-dry-run X=1
# 400 個の $( ) をつないでも 1 秒以内（commit の字が無い $( ) は調べない）
big="$(python3 -c 'print("; ".join("a%d=\"$(echo b%d)\"" % (i, i) for i in range(400)) + "; git commit -m x")')"
t0=$(python3 -c 'import time;print(time.time())')
bs "$T/P" "$big" | chk DENY many-subst-deny X=1
t1=$(python3 -c 'import time;print(time.time())')
python3 -c 'import sys; sys.exit(0 if float(sys.argv[2]) - float(sys.argv[1]) < 1.0 else 1)' "$t0" "$t1" || { echo "FAIL guard-many-subst-slow 400 個の \$( ) で 1 秒を超えた ($t0 → $t1)"; fail=1; }
# 外側のリポは .tmp/ と .claude/state/ の下だけ止めない（外側の .gitignore に当たる場所でも、block のリポは止める）
printf '.claude/worktrees/\n' > "$T/P/.gitignore"
ed "$T/P/.claude/worktrees/agent-1/sub/f.txt" | chk DENY outer-gitignored-edit X=1
bs "$T/P/.claude/worktrees/agent-1" 'git commit -am x' | chk DENY outer-gitignored-commit X=1
git init -q "$T/OUT"; printf '*\n' > "$T/OUT/.gitignore"
git init -q "$T/OUT/blk"; mkdir -p "$T/OUT/blk/.claude" "$T/OUT/blk/src"; printf 'worktree: block\n' > "$T/OUT/blk/.claude/mode.yml"; echo a > "$T/OUT/blk/src/a.txt"
ed "$T/OUT/blk/src/a.txt" | chk DENY outer-ignores-all-edit X=1
bs "$T/OUT" "git -C $T/OUT/blk commit -am x" | chk DENY outer-ignores-all-commit X=1
for l in en_US.UTF-8 ja_JP.UTF-8; do
  bs "$T/P" 'git commit -m "$(cat <<'"'EOF'"'
fix: 引用符の外の << を heredoc と読む
EOF
)"' | chk DENY "utf8-subst-commit-$l" LANG=$l LC_ALL=$l
  bs "$T/P" 'cat <<'"'終'"' > .tmp/x
本文
終
git commit -m x' | chk DENY "utf8-delim-$l" LANG=$l LC_ALL=$l
  bs "$T/P" 'git add -A && git commit -m "fix: 見出し

- <<重要>> の印を外す"' | chk DENY "utf8-dq-$l" LANG=$l LC_ALL=$l
done
# ~/.claude が git・HOME が git・.tmp の clone の中の worktree は止めない (HC_WORKTREE=block でも)
mkdir -p "$T/hm/.claude/projects/x" "$T/hm/Desktop"; git init -q "$T/hm/.claude"; git init -q "$T/hm"
ed "$T/hm/.claude/projects/x/m.md" | chk ALLOW home-claude-git-edit HC_WORKTREE=block HOME="$T/hm"
bs "$T/hm" "git -C $T/hm/.claude commit -am x" | chk ALLOW home-claude-git-commit HC_WORKTREE=block HOME="$T/hm"
ed "$T/hm/Desktop/x.md" | chk ALLOW home-git-edit HC_WORKTREE=block HOME="$T/hm"
ed "$T/P/sub/f.txt" | chk DENY block-control-with-home HC_WORKTREE=block HOME="$T/hm"
CL="$T/P/.tmp/clone"; git -C "$CL" -c user.email=a@b -c user.name=a commit -q --allow-empty -m i; mkdir -p "$CL/.claude/worktrees"
git -C "$CL" worktree add -q "$CL/.claude/worktrees/agent-z" -b z
ed "$CL/.claude/worktrees/agent-z/b.txt" | chk ALLOW tmp-clone-worktree-edit HC_WORKTREE=block
bs "$T/P" "git -C $CL/.claude/worktrees/agent-z commit -am x" | chk ALLOW tmp-clone-worktree-commit HC_WORKTREE=block
# 絶対 path の GIT_DIR がある環境でも、hook の上限 (30 秒) よりずっと早く終わって止める
o="$(ed "$T/P/sub/f.txt" | env GIT_DIR="$T/P/.git" python3 -I -c 'import subprocess,sys
try: sys.stdout.write(subprocess.run(["bash",sys.argv[1]],stdin=sys.stdin,capture_output=True,text=True,timeout=4).stdout)
except subprocess.TimeoutExpired: print("TIMEOUT")' "$G")"
case "$o" in *deny*) echo "ok   git-dir-env" ;; *) echo "FAIL guard-git-dir-env 絶対 path の GIT_DIR で終わらないか通した: [$o]"; fail=1 ;; esac
# ~/.claude が git のリポの中への symlink でも、記憶の置き場は止めない
mkdir -p "$T/hs/dotfiles/claude/projects"; git init -q "$T/hs/dotfiles"; ln -s "$T/hs/dotfiles/claude" "$T/hs/.claude"
ed "$T/hs/.claude/projects/m.md" | chk ALLOW home-claude-symlink HC_WORKTREE=block HOME="$T/hs"
# 早い exit: 環境変数・ホーム・対象の mode.yml のどこにも block が無ければ、git も走査 (awk) も呼ばずに抜ける
Q="$T/Q"; git init -q "$Q"; mkdir -p "$Q/sub" "$T/spy" "$T/h0" "$T/hb/.claude"; echo x > "$Q/sub/f.txt"; printf 'worktree: block\n' > "$T/hb/.claude/mode.yml"
for c in git awk; do printf '#!/bin/sh\necho %s >> "%s/spy.log"\nexec "%s" "$@"\n' "$c" "$T" "$(command -v "$c")" > "$T/spy/$c"; chmod +x "$T/spy/$c"; done
# spy <名前> <呼んでよい道具 (無ければ -)> [VAR=値 ...]: 無出力で通り、git・awk のうち呼んだものが <呼んでよい道具> と同じ
spy() {
  local name="$1" want="$2" got; shift 2
  : > "$T/spy.log"
  got="$(cat | env PATH="$T/spy:$PATH" HOME="$T/h0" "$@" bash "$G" 2>&1)"
  [ -z "$got" ] || { echo "FAIL guard-$name 通すのに出力がある: $got"; fail=1; return; }
  got="$(sort -u "$T/spy.log" | tr '\n' ' ')"; got="${got% }"; got="${got:--}"
  if [ "$got" = "$want" ]; then echo "ok   $name ($got)"; else echo "FAIL guard-$name 呼んだ道具 (want $want got $got)"; fail=1; fi
}
bs "$T/P" 'git commit -m x' | env PATH="$T/spy:$PATH" HOME="$T/h0" bash "$G" >/dev/null 2>&1
[ "$(sort -u "$T/spy.log" 2>/dev/null | tr '\n' ' ')" = "awk git " ] || { echo "FAIL guard-early-spy-control block のリポの commit で git と awk を呼んだ記録が無い (見る仕組みが空振り)"; fail=1; }
for m in '' 'mode: normal\n' 'worktree: off   # off / warn / block\n' '# worktree: block にすると止まる\nworktree: warn\n'; do
  rm -f "$Q/.claude/mode.yml"; [ -z "$m" ] || { mkdir -p "$Q/.claude"; printf "$m" > "$Q/.claude/mode.yml"; }
  ed "$Q/sub/f.txt" | spy early-edit - X=1
  ed "$Q/new/dir/n.txt" | spy early-edit-new - X=1
  bs "$Q/sub" 'git add -A && git commit -m "Co-Authored-By: x"' | spy early-commit - CLAUDE_PROJECT_DIR="$Q"
  bs "$Q" "git -C $Q/sub commit -m x" | spy early-dash-C-off awk CLAUDE_PROJECT_DIR="$Q"
done
for m in off warn; do
  ed "$T/P/sub/f.txt" | spy early-env-off - HC_WORKTREE=$m
  bs "$T/P" "git -C $T/P commit -m x" | spy early-env-off - HC_WORKTREE=$m
done
# 早い exit で block を漏らさない: 環境変数・ホーム・祖先・CLAUDE_PROJECT_DIR・-C などの先・symlink の先・mode.yml の書き方
off() { chk "$@" HOME="$T/h0" CLAUDE_PROJECT_DIR="$Q"; }
rm -f "$Q/.claude/mode.yml"
ed "$Q/sub/f.txt" | chk DENY early-home-block HOME="$T/hb"
bs "$Q" 'git commit -m x' | chk DENY early-home-block-commit HOME="$T/hb" CLAUDE_PROJECT_DIR="$Q"
ed "$Q/sub/f.txt" | off DENY early-env-block HC_WORKTREE=block
bs "$Q" 'git commit -m x' | off DENY early-env-block-commit HC_WORKTREE=block
ed "$T/P/sub/f.txt" | off DENY early-env-empty HC_WORKTREE=
ed "$T/P/sub/new/dir/n.txt" | off DENY early-ancestor X=1
bs "$T/P/sub" 'git commit -m x' | off DENY early-ancestor-commit X=1
bs "$T/plain" 'git commit -m x' | chk DENY early-project-dir HOME="$T/h0" CLAUDE_PROJECT_DIR="$T/P/sub"
bs "$Q" "git -C $T/P commit -m x" | off DENY early-other-repo X=1
bs "$Q" "bash -c 'git -C $T/P commit -m x'" | off DENY early-other-repo-sub X=1
bs "$Q" "git --git-dir=$T/P/.git commit -m x" | off DENY early-git-dir X=1
bs "$Q" "git --work-tree $T/P commit -m x" | off DENY early-work-tree X=1
for c in "git -\"C\" $T/P commit -m x" "git -\\C $T/P commit -m x" "git -\\
C $T/P commit -m x" "git --git-\"dir\"=$T/P/.git commit -m x"; do bs "$Q" "$c" | off DENY early-quoted-flag X=1; done
ln -s "$T/P/sub" "$T/lnksub"
ed "$T/P/README.md" | off DENY early-root-edit X=1
bs "$Q" "git -'C' $T/P commit -m x" | off DENY early-single-quote X=1
bs "$Q" "$(printf 'git\t-C\t%s\tcommit -m x' "$T/P")" | off DENY early-tab-flag X=1
bs "$T/lnksub" 'git commit -m x' | chk DENY early-symlink-cwd HOME="$T/h0" CLAUDE_PROJECT_DIR="$Q"
bs "$T/plain" 'git commit -m x' | chk DENY early-symlink-proj HOME="$T/h0" CLAUDE_PROJECT_DIR="$T/lnksub"
git init -q "$T/ML"; mkdir -p "$T/ML/.claude" "$T/shared"; printf 'worktree: block\n' > "$T/shared/mode.yml"; ln -s "$T/shared/mode.yml" "$T/ML/.claude/mode.yml"
ed "$T/ML/a.txt" | off DENY early-mode-symlink X=1
ed "$Q/sub/f.txt" | off DENY early-env-newline "HC_WORKTREE=block
"
# locale で読めないバイトがあっても、-C などの字を探す前に切れない (その locale が無い機械では飛ばす)
for l in ja_JP.eucJP zh_CN.GB18030; do
  locale -a 2>/dev/null | grep -qx "$l" || continue
  bs "$Q" "git commit -m 'あ'; git -C $T/P commit -m x" | off DENY early-locale LC_ALL=$l
done
ed "$T/lnksub/f.txt" | off DENY early-symlink-edit X=1
bs "$Q" "git -C $T/lnksub/.. commit -m x" | off DENY early-symlink-dotdot X=1
mkdir -p "$Q/.claude"
for m in 'worktree:block' 'mode: loop\r\nworktree: "block"\r\n' "# c\n  worktree: 'block' # c"; do
  printf "$m" > "$Q/.claude/mode.yml"
  ed "$Q/sub/f.txt" | off DENY early-mode-forms X=1
done
exit $fail
R6GUARD
  cat > "$s/ctx-test.sh" <<'R6CTX'
C="$1"
T="$(cd "$(dirname "$0")" && pwd -P)/t"
[ -d "$T/P" ] || { echo "FAIL ctx-setup guard-test が先"; exit 9; }
fail=0
mkdir -p "$T/P/apps/api"
chk() { local name="$1" want="$2" out; shift 2; out="$(env -u CLAUDE_PROJECT_DIR "$@" bash "$C" 2>&1 </dev/null)"
  if printf '%s' "$out" | grep -q -- "$want"; then echo "ok   $name"; else echo "FAIL ctx-$name (want /$want/): $out"; fail=1; fi; }
chk subdir-shows-block 'worktree: block' CLAUDE_PROJECT_DIR="$T/P/apps/api"
chk main-warns 'worktree: block' CLAUDE_PROJECT_DIR="$T/P"
out="$(env CLAUDE_PROJECT_DIR="$T/W" ORCA_WORKTREE_ID=repo::$T/W bash "$C")"; [ -z "$out" ] && echo "ok   worktree silent" || { echo "FAIL ctx-worktree-silent: $out"; fail=1; }
out="$(env CLAUDE_PROJECT_DIR="$T/P/.claude/worktrees/agent-1" ORCA_WORKTREE_ID=repo::$T/W bash "$C")"; [ -z "$out" ] && echo "ok   nested silent" || { echo "FAIL ctx-nested-silent (guard と判定が違う): $out"; fail=1; }
out="$(env CLAUDE_PROJECT_DIR="$T/W3" ORCA_WORKTREE_ID=repo::$T/W bash "$C")"; [ -n "$out" ] && echo "ok   other worktree warns" || { echo "FAIL ctx-other-worktree-warns"; fail=1; }
# guard が止めない場所 (.tmp の clone・HOME が git) では「止まります」と言わない
out="$(env CLAUDE_PROJECT_DIR="$T/P/.tmp/clone" HC_WORKTREE=block bash "$C" 2>&1 </dev/null)"; [ -z "$out" ] && echo "ok   tmp-clone silent" || { echo "FAIL ctx-tmp-clone-silent (guard と判定が違う): $out"; fail=1; }
out="$(env CLAUDE_PROJECT_DIR="$T/hm/Desktop" HOME="$T/hm" HC_WORKTREE=block bash "$C" 2>&1 </dev/null)"; [ -z "$out" ] && echo "ok   home-git silent" || { echo "FAIL ctx-home-git-silent (guard と判定が違う): $out"; fail=1; }
mkdir -p "$T/nh/.claude" "$T/nh/work"; printf 'worktree: block\n' > "$T/nh/.claude/mode.yml"
chk nonrepo-home-block 'worktree: block' CLAUDE_PROJECT_DIR="$T/nh/work" HOME="$T/nh"
exit $fail
R6CTX
  ( cd "$s" && env -u CLAUDE_PROJECT_DIR -u ORCA_WORKTREE_ID bash guard-test.sh "$s/hooks/worktree-guard.sh" 2>&1 | grep '^FAIL' )
  ( cd "$s" && env -u CLAUDE_PROJECT_DIR -u ORCA_WORKTREE_ID bash ctx-test.sh "$s/scripts/orca-context.sh" 2>&1 | grep '^FAIL' )
  rm -rf "$s"
}

# r6_notify_checks [<rel> <sed>] -> notify-attention.sh の秘密の伏せ (代入・コマンド置換・括弧)・hirai-notify の coordinator の期限と done で消える
r6_notify_checks() {
  local s; s="$(mkt)"; r6_scratch "$s" "$@" || { echo "FAIL 壊す式が効かない: $1"; rm -rf "$s"; return; }
  fake_orca "$s/strict-orca"
  cat > "$s/notify-test.sh" <<'R6NOTIFY'
H="$1"; N="$2"
T="$(cd "$(dirname "$0")" && pwd -P)/nt"
rm -rf "$T"; mkdir -p "$T/bin" "$T/R/.claude/state"
cat > "$T/bin/orca" <<'X'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
exit "${FAKE_RC:-0}"
X
chmod +x "$T/bin/orca"
cd "$T/R" && git init -q . && printf 'notify: orca\n' > .claude/mode.yml
pd() { python3 -c 'import json,sys;print(json.dumps({"hook_event_name":"PermissionDenied","tool_name":"Bash","cwd":sys.argv[1],"session_id":sys.argv[3],"reason":"blocked","tool_input":{"command":sys.argv[2]}}))' "$T/R" "$1" "$2"; }
hook() { n=$(cat "$T/n" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$T/n"; : > "$T/log"; pd "$1" "s$n" | env PATH="$T/bin:$PATH" FAKE_LOG="$T/log" HIRAI_COORDINATOR=run:C CLAUDE_PLUGIN_DATA="$T/data$n" bash "$H" >/dev/null 2>&1; cat "$T/log"; }
chk() {
  local out; out="$(hook "$2")"
  if [ -z "$out" ]; then echo "FAIL notify-$1 (送られていない)"; return; fi
  if printf '%s' "$out" | grep -Eq "$3"; then echo "FAIL notify-$1 (秘密が出た): $out"; return; fi
  printf '%s' "$out" | grep -Eq "$4" || echo "FAIL notify-$1 (期待の本文が無い): $out"
}
S='S3cretPass|sk-live|ABCDEF0123|base64|printf|hunter2|secretpw'
chk subst-assign 'AUTH=$(printf '"'"'admin:S3cretPass'"'"' | base64); curl -H "Authorization: Basic $AUTH" x' "$S" 'Bash｜'
chk backtick 'TOKEN=`echo sk-live-ABCDEF0123456789` curl x' "$S" 'Bash｜'
chk paren '(API_TOKEN=sk-live-ABCDEF0123456789SECRET node x.js)' "$S" 'Bash｜'
chk plain-assign 'API_TOKEN=sk-live-ABCDEF0123456789SECRET node x.js' "$S" 'Bash API_TOKEN=… node｜'
chk quoted-subst 'A="x $(echo S3cretPass)" node' "$S" 'Bash｜'
chk path-name '/usr/bin/curl -H sk-live-ABCDEF0123 x' "$S" 'Bash curl｜'
chk assign-and 'TOKEN=x&&echo hunter2' "$S" 'Bash｜'
chk assign-semi 'A=1;echo sk-live-ABCDEF0123456789' "$S" 'Bash｜'
chk assign-escaped-space 'TOKEN=my\ secretpw node x' "$S" 'Bash｜'
chk assign-dollar-quote "A=\$'a secretpw b' node x" "$S" 'Bash｜'
chk assign-dq-escaped 'A="a \" secretpw b" node x' "$S" 'Bash｜'
cd "$T/R"
echo run:OLD > .claude/state/coordinator
: > "$T/log"; env PATH="$T/bin:$PATH" FAKE_LOG="$T/log" ORCA_TERMINAL_HANDLE=h bash "$N" waiting x >/dev/null 2>&1
grep -q -- '--to run:OLD' "$T/log" || echo "FAIL notify-fresh-coordinator 新しい控えを使わない"
touch -t 202001010000 .claude/state/coordinator
: > "$T/log"; env PATH="$T/bin:$PATH" FAKE_LOG="$T/log" ORCA_TERMINAL_HANDLE=h bash "$N" waiting x >/dev/null 2>&1
{ [ -s "$T/log" ] && ! grep -q -- 'run:OLD' "$T/log"; } || echo "FAIL notify-stale-coordinator 24 時間を過ぎた控えを使った: $(cat "$T/log")"
echo run:C > .claude/state/coordinator; echo r > rep.md
: > "$T/log"; env PATH="$T/bin:$PATH" FAKE_LOG="$T/log" bash "$N" question rep.md q >/dev/null 2>&1
[ -f .claude/state/coordinator ] || echo "FAIL notify-question-keeps question が控えを消した"
env PATH="$T/bin:$PATH" FAKE_LOG="$T/log" FAKE_RC=1 bash "$N" done rep.md d >/dev/null 2>&1
[ -f .claude/state/coordinator ] || echo "FAIL notify-done-failed-keeps 送れなかった done が控えを消した"
env PATH="$T/bin:$PATH" FAKE_LOG="$T/log" bash "$N" done rep.md d >/dev/null 2>&1; rc=$?
{ [ ! -f .claude/state/coordinator ] && [ "$rc" -eq 0 ]; } || echo "FAIL notify-done-removes done が成功したのに控えが残った rc=$rc"
# 入れ子 (cwd の toplevel に控えが無く CLAUDE_PROJECT_DIR の toplevel にある) でも届き、done で使った控えが消える
git init -q "$T/NST"; echo run:NEST > "$T/R/.claude/state/coordinator"; echo r > "$T/NST/rep.md"
: > "$T/log"; ( cd "$T/NST" && env -u ORCA_TERMINAL_HANDLE HC_NOTIFY=orca CLAUDE_PROJECT_DIR="$T/R" PATH="$T/bin:$PATH" FAKE_LOG="$T/log" bash "$N" waiting x >/dev/null 2>&1 )
grep -q -- '--to run:NEST' "$T/log" || echo "FAIL notify-nested-coordinator 入れ子の worktree から CLAUDE_PROJECT_DIR の控えへ届かない: $(cat "$T/log")"
( cd "$T/NST" && env HC_NOTIFY=orca CLAUDE_PROJECT_DIR="$T/R" PATH="$T/bin:$PATH" FAKE_LOG="$T/log" bash "$N" done "$T/NST/rep.md" d >/dev/null 2>&1 )
[ ! -f "$T/R/.claude/state/coordinator" ] || echo "FAIL notify-nested-done-removes 入れ子から done を送っても使った控えが残った"
# 要約・ファイルの位置に -- 始まりが来たら送らず exit 2
: > "$T/log"; env HC_NOTIFY=orca PATH="$T/bin:$PATH" FAKE_LOG="$T/log" HIRAI_COORDINATOR=run:C bash "$N" question rep.md --dispatch-id >/dev/null 2>&1; rc=$?
{ [ "$rc" -eq 2 ] && [ ! -s "$T/log" ]; } || echo "FAIL notify-dashdash-summary -- 始まりの要約を送った rc=$rc log=$(cat "$T/log")"
# done の本文に「worktree の残り」(push 済みで clean なら なし・それ以外は「未コミット N 件・未 push M 件」。未 push は origin のどの branch にも無い commit の数)
git init -q --bare "$T/O.git"; git clone -q "$T/O.git" "$T/C" 2>/dev/null
( cd "$T/C" && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m i && git push -q -u origin HEAD 2>/dev/null )
echo r > "$T/rep2.md"
rest() { : > "$T/log"; ( cd "$1" && env HC_NOTIFY=orca PATH="$T/bin:$PATH" FAKE_LOG="$T/log" HIRAI_COORDINATOR=run:C bash "$N" done "$T/rep2.md" d >/dev/null 2>&1 ); cat "$T/log"; }
rest "$T/C" | grep -q 'worktree の残り: なし' || echo "FAIL notify-rest-none clean で push 済みなのに「worktree の残り: なし」が出ない"
echo x > "$T/C/new.txt"
rest "$T/C" | grep -q 'worktree の残り: 未コミット 1 件・未 push 0 件' || echo "FAIL notify-rest-dirty 未コミット 1 件が出ない"
# 未 push は origin のどの branch にも無い commit の数（upstream の有無によらない）
git clone -q "$T/O.git" "$T/N1" 2>/dev/null; git -C "$T/N1" config user.email a@b; git -C "$T/N1" config user.name a
git -C "$T/N1" checkout -q -b feat; git -C "$T/N1" commit -q --allow-empty -m f
rest "$T/N1" | grep -q 'worktree の残り: 未コミット 0 件・未 push 1 件' || echo "FAIL notify-rest-no-upstream upstream が無い branch の未 push 1 件が出ない: $(rest "$T/N1")"
git clone -q "$T/O.git" "$T/N2" 2>/dev/null; git -C "$T/N2" config user.email a@b; git -C "$T/N2" config user.name a
git -C "$T/N2" commit -q --allow-empty -m g; git -C "$T/N2" push -q origin HEAD:refs/heads/other 2>/dev/null
rest "$T/N2" | grep -q 'worktree の残り: なし' || echo "FAIL notify-rest-pushed-elsewhere 別名で push 済み（upstream は origin/main のまま）なのに未 push と出た: $(rest "$T/N2")"
echo n > "$T/N2/new.txt"; git -C "$T/N2" config status.showUntrackedFiles no
rest "$T/N2" | grep -q 'worktree の残り: 未コミット 1 件・未 push 0 件' || echo "FAIL notify-rest-untracked-normal showUntrackedFiles=no でも未追跡を数えるはず: $(rest "$T/N2")"
# 未コミットの数に .tmp/・.claude/state/ の行を入れない（報告と控えは作業の成果ではない）
mkdir -p "$T/N2/.tmp" "$T/N2/.claude/state"; echo r > "$T/N2/.tmp/rr.md"; echo run:C > "$T/N2/.claude/state/coordinator"
rest "$T/N2" | grep -q 'worktree の残り: 未コミット 1 件・未 push 0 件' || echo "FAIL notify-rest-excludes-tmp .tmp/・.claude/state/ の行まで未コミットに数えた: $(rest "$T/N2")"
# CDPATH が相対 path に当たる環境でも、本文は 1 行で絶対 path (cd が dir を標準出力に書かない)
: > "$T/log"; ( cd "$T/N2" && env HC_NOTIFY=orca PATH="$T/bin:$PATH" FAKE_LOG="$T/log" HIRAI_COORDINATOR=run:C CDPATH=. bash "$N" done .tmp/rr.md d >/dev/null 2>&1 )
{ [ "$(grep -c -- '--body' "$T/log")" = 1 ] && grep -qF -- "--body $T/N2/.tmp/rr.md｜" "$T/log"; } || echo "FAIL notify-cdpath-relative-file CDPATH=. で本文が 1 行の絶対 path にならない: $(cat "$T/log")"
# python3 は -I で呼ぶ（cwd の json.py を読み込まない）
mkdir -p "$T/pyc"; printf 'open(%s, "w").write("x")\n' "\"$T/pymark\"" > "$T/pyc/json.py"; rm -f "$T/pymark"; echo run:C > "$T/N2/.claude/state/coordinator"
( cd "$T/pyc" && env HC_NOTIFY=orca PATH="$T/bin:$PATH" FAKE_LOG="$T/log" HIRAI_COORDINATOR=run:C bash "$N" done "$T/N2/.tmp/rr.md" d >/dev/null 2>&1 )
[ ! -e "$T/pymark" ] || echo "FAIL notify-python-isolated 作業ディレクトリの json.py を python3 が読み込んだ (-I が無い)"
# HOME が git のとき、git でない dir の控えへ送り、HOME の控えは使わない・消さない
mkdir -p "$T/hg/.claude/state" "$T/hg/work/nogit/.claude/state" "$T/hg/work/nogit/.tmp"; git init -q "$T/hg"
printf 'notify: orca\n' > "$T/hg/work/nogit/.claude/mode.yml"; echo r > "$T/hg/work/nogit/.tmp/r.md"
echo run:HOMEOLD > "$T/hg/.claude/state/coordinator"; echo run:FOLDER > "$T/hg/work/nogit/.claude/state/coordinator"
: > "$T/log"; ( cd "$T/hg/work/nogit" && env -u HIRAI_COORDINATOR -u HIRAI_DISPATCH_ID -u CLAUDE_PROJECT_DIR HOME="$T/hg" PATH="$T/bin:$PATH" FAKE_LOG="$T/log" bash "$N" done .tmp/r.md d >/dev/null 2>&1 )
{ grep -q -- '--to run:FOLDER' "$T/log" && [ -f "$T/hg/.claude/state/coordinator" ] && [ ! -f "$T/hg/work/nogit/.claude/state/coordinator" ]; } || echo "FAIL notify-home-coordinator HOME が git のとき、別の会話の控えへ送ったか消した: $(cat "$T/log") home=$(ls "$T/hg/.claude/state") folder=$(ls "$T/hg/work/nogit/.claude/state")"
# 実物の Orca と同じ所を断る偽物で: done・stopped は Dispatch の task の id を添える・引けなければ送らず exit 1・--task-id が先・Dispatch の無い waiting は question
mkdir -p "$T/strict" "$T/nojq" "$T/nopy"; cp "$T/../strict-orca" "$T/strict/orca"; chmod +x "$T/strict/orca"
# 偽物が先に見つからないと本物の Orca に送ってしまう。見つからなければ、ここで止める
[ "$(PATH="$T/strict:$PATH" command -v orca)" = "$T/strict/orca" ] || { echo "FAIL notify-fake-orca 偽の orca を置けていない"; exit 0; }
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/nojq/jq"; cp "$T/nojq/jq" "$T/nopy/python3"; chmod +x "$T/nojq/jq" "$T/nopy/python3"
# 要る道具だけの PATH（only … python3 はあるが jq は見えない／none … どちらも見えない）
mkdir -p "$T/only" "$T/none"
for t in bash sh env cat sed awk head git dirname basename tr cut wc rm find touch mktemp grep sleep ls uname python3; do
  command -v "$t" >/dev/null 2>&1 || continue
  ln -sf "$(command -v "$t")" "$T/only/$t"; [ "$t" = python3 ] || ln -sf "$(command -v "$t")" "$T/none/$t"
done
cp "$T/strict/orca" "$T/only/orca"; cp "$T/strict/orca" "$T/none/orca"
# sn <前に置く dir か -> <環境変数 か -> <引数...>
sn() {
  local pre="" ev="NOP=1"; [ "$1" = - ] || pre="$1:"; [ "$2" = - ] || ev="$2"; shift 2
  : > "$T/log"; : > "$T/log.show"; : > "$T/log.try"
  ( cd "${SNDIR:-$T/R}" && env -u HIRAI_COORDINATOR -u HIRAI_DISPATCH_ID -u ORCA_TERMINAL_HANDLE HC_NOTIFY=orca $ev PATH="${pre}$T/strict:$PATH" FAKE_LOG="$T/log" "$BASH" "${SNBIN:-$N}" "$@" >"$T/out" 2>"$T/err" )
}
# sp <PATH> <引数...> -> PATH をそのまま使う（道具を見えなくする）
sp() {
  local p="$1"; shift
  : > "$T/log"; : > "$T/log.show"; : > "$T/log.try"
  ( cd "$T/R" && env -i HOME="$T/hm9" HC_NOTIFY=orca PATH="$p" FAKE_LOG="$T/log" "$BASH" "$N" "$@" >"$T/out" 2>"$T/err" )
}
echo r > "$T/R/rep.md"
got() { grep -qF -- "$1" "$T/log"; }
sn - - done rep.md d --dispatch-id ctx_1; rc=$?
{ [ "$rc" -eq 0 ] && got '--type worker_done' && got '--outcome succeeded' && got '--task-id task_ctx_1' && got '--dispatch-id ctx_1' && got "--report-path $T/R/rep.md"; } || echo "FAIL notify-task-id done に Dispatch の task の id を添えない rc=$rc log=$(cat "$T/log") err=$(cat "$T/err")"
sn - - stopped rep.md d --dispatch-id ctx_2; rc=$?
{ [ "$rc" -eq 0 ] && got '--outcome failed' && got '--task-id task_ctx_2'; } || echo "FAIL notify-task-id stopped に Dispatch の task の id を添えない rc=$rc err=$(cat "$T/err")"
sn - HIRAI_DISPATCH_ID=ctx_3 done rep.md d; rc=$?
{ [ "$rc" -eq 0 ] && got '--task-id task_ctx_3'; } || echo "FAIL notify-task-id 環境変数の Dispatch で task の id を添えない rc=$rc err=$(cat "$T/err")"
sn "$T/nojq" - done rep.md d --dispatch-id ctx_4; rc=$?
{ [ "$rc" -eq 0 ] && got '--task-id task_ctx_4'; } || echo "FAIL notify-task-python jq が読めないときに python3 で引かない rc=$rc err=$(cat "$T/err")"
if command -v jq >/dev/null 2>&1; then
  sn "$T/nopy" - stopped rep.md d --dispatch-id ctx_5; rc=$?
  { [ "$rc" -eq 0 ] && got '--task-id task_ctx_5'; } || echo "FAIL notify-task-jq python3 が動かないときに jq で引かない rc=$rc err=$(cat "$T/err")"
fi
sp "$T/only" done rep.md d --dispatch-id ctx_4b; rc=$?
{ [ "$rc" -eq 0 ] && got '--task-id task_ctx_4b'; } || echo "FAIL notify-task-nojq jq の無い機械で python3 で引かない rc=$rc err=$(cat "$T/err")"
sp "$T/none" stopped rep.md d --dispatch-id ctx_4c; rc=$?
{ [ "$rc" -eq 1 ] && [ ! -s "$T/log.try" ] && grep -qF 'jq も python3 も無い' "$T/err"; } || echo "FAIL notify-task-notool jq も python3 も無いことを言って送らずに exit 1 にならない rc=$rc try=$(cat "$T/log.try") err=$(cat "$T/err")"
SNDIR="$T/pyc"; rm -f "$T/pymark"; sn "$T/nojq" - done "$T/R/rep.md" d --dispatch-id ctx_4d; SNDIR=""
[ ! -e "$T/pymark" ] || echo "FAIL notify-task-isolated task の id を引く python3 が作業ディレクトリの json.py を読み込んだ"
for d in ctx_gone1 ctx_notask1 ctx_down1; do
  sn - - done rep.md d --dispatch-id "$d"; rc=$?
  case "$d" in ctx_gone1) why='was not found' ;; ctx_down1) why='Orca runtime is unavailable.' ;; *) why="$d" ;; esac
  grep -qF "$why" "$T/err" || echo "FAIL notify-task-why 引けない理由（${d}・${why}）が文に無い err=$(cat "$T/err")"
  grep -qF "task=task_" "$T/err" && echo "FAIL notify-task-why 引けなかったと言いながら task の id を出した（${d}） err=$(cat "$T/err")"
  [ "$(grep -c . "$T/log.show")" = 1 ] || echo "FAIL notify-task-once Orca に 2 回聞いた（${d}） show=$(cat "$T/log.show")"
  { [ "$rc" -eq 1 ] && [ ! -s "$T/log.try" ] && [ "$(grep -c . "$T/err")" = 1 ] && grep -qF -- '--task-id' "$T/err" && grep -qF "$d" "$T/err"; } || echo "FAIL notify-task-missing 引けない Dispatch（${d}）で、足りないものを言って exit 1 にならない rc=$rc try=$(cat "$T/log.try") err=$(cat "$T/err")"
done
# Orca が黙ったとき、上限の秒で「返らない」と言って送らずに exit 1（上限の値は文字で確かめ、止まり方は 1 秒に縮めた複製で測る）
grep -q '^TASK_LIMIT_SEC=15$' "$N" || echo "FAIL notify-task-limit-15 TASK_LIMIT_SEC が 15 秒でない"
mkdir -p "$(dirname "$N")/../bin9"; SNBIN="$(dirname "$N")/../bin9/hirai-notify"; sed 's/^TASK_LIMIT_SEC=.*$/TASK_LIMIT_SEC=1/' "$N" > "$SNBIN"
t0=$SECONDS; sn - - done rep.md d --dispatch-id ctx_slow1; rc=$?; t0=$((SECONDS - t0)); SNBIN=""
{ [ "$rc" -eq 1 ] && [ "$t0" -lt 6 ] && [ ! -s "$T/log.try" ] && grep -qF '1 秒で返らない' "$T/err" && [ "$(grep -c . "$T/err")" = 1 ]; } || echo "FAIL notify-task-limit Orca が黙っても上限で止まらない rc=$rc ${t0} 秒 try=$(cat "$T/log.try") err=$(cat "$T/err")"
sn - - stopped rep.md d --dispatch-id ctx_gone3 --task-id task_ctx_gone3; rc=$?
{ [ "$rc" -eq 0 ] && got '--task-id task_ctx_gone3' && [ ! -s "$T/log.show" ]; } || echo "FAIL notify-task-arg-stopped stopped が渡した --task-id を使わない rc=$rc err=$(cat "$T/err")"
sn - HIRAI_DISPATCH_ID=ctx_gone4 done rep.md d --task-id task_ctx_gone4; rc=$?
{ [ "$rc" -eq 0 ] && got '--task-id task_ctx_gone4' && got '--dispatch-id ctx_gone4'; } || echo "FAIL notify-task-arg-env 環境変数の Dispatch と --task-id の組を使えない rc=$rc err=$(cat "$T/err")"
sn - - done rep.md d --dispatch-id ctx_gone2 --task-id task_ctx_gone2; rc=$?
{ [ "$rc" -eq 0 ] && got '--task-id task_ctx_gone2' && [ ! -s "$T/log.show" ]; } || echo "FAIL notify-task-arg 渡した --task-id を使わないか、Orca に聞いた rc=$rc show=$(cat "$T/log.show") err=$(cat "$T/err")"
sn - - question rep.md q --dispatch-id ctx_6; rc=$?
{ [ "$rc" -eq 0 ] && got '--type question' && [ ! -s "$T/log.show" ]; } || echo "FAIL notify-question-no-lookup question で task を聞いたか送れない rc=$rc show=$(cat "$T/log.show")"
for a in "question rep.md q --task-id task_x --dispatch-id ctx_7" "waiting w --task-id task_x --dispatch-id ctx_7" "done rep.md d --to run:R --task-id task_x" "done rep.md d --task-id task_x" "done rep.md d --dispatch-id ctx_7 --task-id"; do
  sn - ORCA_TERMINAL_HANDLE=h\ FAKE_DISPATCH=ctx_7 $a; rc=$?
  { [ "$rc" -eq 2 ] && [ ! -s "$T/log.try" ]; } || echo "FAIL notify-task-usage 使えない --task-id（${a}）を exit 2 にしない rc=$rc log=$(cat "$T/log")"
done
sn - - waiting w --to run:R; rc=$?
{ [ "$rc" -eq 0 ] && got '--type question' && got '--to run:R'; } || echo "FAIL notify-waiting-question Dispatch の無い waiting を Orca が受ける種類で送らない rc=$rc log=$(cat "$T/log") err=$(cat "$T/err")"
echo run:F > "$T/R/.claude/state/coordinator"; sn - - waiting w; rc=$?; rm -f "$T/R/.claude/state/coordinator"
{ [ "$rc" -eq 0 ] && got '--type question' && got '--to run:F'; } || echo "FAIL notify-waiting-file 控え（.claude/state/coordinator）へ送る waiting を question で送らない rc=$rc log=$(cat "$T/log") err=$(cat "$T/err")"
sn - HIRAI_DISPATCH_ID=ctx_8 waiting w; rc=$?
{ [ "$rc" -eq 0 ] && got '--type escalation' && got '--dispatch-id ctx_8'; } || echo "FAIL notify-waiting-env 環境変数の Dispatch の waiting が escalation でない rc=$rc log=$(cat "$T/log") err=$(cat "$T/err")"
sn - - waiting w --dispatch-id ctx_gone5; rc=$?
{ [ "$rc" -eq 0 ] && [ ! -s "$T/log.show" ]; } || echo "FAIL notify-waiting-no-lookup waiting で task の id を聞いた rc=$rc show=$(cat "$T/log.show") err=$(cat "$T/err")"
sn - - stopped rep.md d --to run:R; rc=$?
{ [ "$rc" -eq 0 ] && got '--type status' && got '--to run:R'; } || echo "FAIL notify-stopped-to 宛先へ送る stopped が status でない rc=$rc log=$(cat "$T/log")"
env -u ORCA_WORKTREE_ID HC_NOTIFY=orca CLAUDE_PROJECT_DIR="$T/R" bash "$(dirname "$N")/../scripts/orca-context.sh" 2>/dev/null | grep -qF 'Task の id も --task-id で渡す' || echo "FAIL notify-ctx-task-id 開始の 1 行に --task-id が無い"
sn - "ORCA_TERMINAL_HANDLE=h FAKE_DISPATCH=ctx_9" waiting w; rc=$?
{ [ "$rc" -eq 0 ] && got '--type escalation' && ! got '--to'; } || echo "FAIL notify-waiting-escalation 宛先を省く waiting（差出人の端末に Dispatch がある）を escalation で送らない rc=$rc log=$(cat "$T/log") err=$(cat "$T/err")"
sn - ORCA_TERMINAL_HANDLE=h waiting w; rc=$?
{ [ "$rc" -eq 1 ] && [ ! -s "$T/log" ]; } || echo "FAIL notify-waiting-nowhere 宛先も Dispatch も無い waiting を送ったことにした rc=$rc log=$(cat "$T/log")"
sn - - waiting w --dispatch-id ctx_8; rc=$?
{ [ "$rc" -eq 0 ] && got '--type escalation' && got '--dispatch-id ctx_8'; } || echo "FAIL notify-waiting-escalation Dispatch の id を渡した waiting が escalation でない rc=$rc err=$(cat "$T/err")"
: > "$T/log"; pd 'ls' sq2 | env -u HIRAI_DISPATCH_ID -u HIRAI_COORDINATOR ORCA_TERMINAL_HANDLE=h FAKE_DISPATCH=ctx_9 PATH="$T/strict:$PATH" FAKE_LOG="$T/log" CLAUDE_PLUGIN_DATA="$T/dataq" bash "$H" >/dev/null 2>"$T/err"
{ got '--type escalation' && [ ! -s "$T/err" ]; } || echo "FAIL notify-waiting-escalation 担当の hook（宛先なし）の知らせが escalation でない log=$(cat "$T/log") err=$(cat "$T/err")"
: > "$T/log"; pd 'ls' sq1 | env -u HIRAI_DISPATCH_ID PATH="$T/strict:$PATH" FAKE_LOG="$T/log" HIRAI_COORDINATOR=run:C CLAUDE_PLUGIN_DATA="$T/dataq" bash "$H" >/dev/null 2>"$T/err"
{ got '--type question' && [ ! -s "$T/err" ]; } || echo "FAIL notify-waiting-question hook の知らせが Orca に断られる log=$(cat "$T/log") err=$(cat "$T/err")"
exit 0
R6NOTIFY
  ( cd "$s" && bash notify-test.sh "$s/hooks/notify-attention.sh" "$s/bin/hirai-notify" 2>&1 | grep '^FAIL' )
  rm -rf "$s"
}

# r6_worktrees_checks [<rel> <sed>] -> bin/hirai-worktrees・bin/hirai-watch。使い捨てのリポ・偽の orca・偽の gh。
# 「消してよい」は 8 条件（作業なし・入れ子なし・プロセスなし・端末なし・外側が使用中でない・branch あり・取り込み済み・origin にある）が
# 全部そろったものだけ。欠けるもの・読めないものは理由つきで「残す」。消す操作は持たない。
r6_worktrees_checks() {
  local s; s="$(mkt)"; r6_scratch "$s" "$@" || { echo "FAIL 壊す式が効かない: $1"; rm -rf "$s"; return; }
  local fb="$s/fakebin" M="$s/main" g="git -C" o b rc pth lsofp procpid
  pth="$fb:/usr/bin:/bin"; lsofp="$(command -v lsof 2>/dev/null)"; [ -z "$lsofp" ] || pth="$pth:$(dirname "$lsofp")"
  mkdir -p "$fb"
  # 偽の gh: $FAKE_PRS の行「<sha> <head の sha か same>」にある commit だけ MERGED の PR を返す。FAKE_GH_FAIL=1 なら失敗
  cat > "$fb/gh" <<'GHX'
#!/usr/bin/env bash
printf '%s\n' "$PWD" >> "$(dirname "$0")/../gh.log"
[ "${FAKE_GH_FAIL:-}" = 1 ] && exit 1
case "$*" in *"/commits/"*"/pulls"*) ;; *) exit 1 ;; esac
all="$*"; sha="${all##*/commits/}"; sha="${sha%%/*}"
h="$(awk -v s="$sha" '$1==s{print $2}' "${FAKE_PRS:-/dev/null}" 2>/dev/null)"
[ -n "$h" ] || { echo '[]'; exit 0; }
[ "$h" = same ] && h="$sha"
printf '[{"merged_at":"2026-01-01T00:00:00Z","head":{"sha":"%s"}}]\n' "$h"
GHX
  # 偽の orca: send は引数を send.log へ、それ以外は $FAKE_ORCA の中身を返す
  cat > "$fb/orca" <<'ORX'
#!/usr/bin/env bash
case "$*" in *send*) printf '%s\n' "$@" > "$(dirname "$0")/../send.log" ;; *) cat "$FAKE_ORCA" ;; esac
ORX
  chmod +x "$fb/gh" "$fb/orca"
  git init -q --bare "$s/origin.git" 2>/dev/null; git -C "$s/origin.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$s/origin.git" "$M" 2>/dev/null
  $g "$M" config user.email a@b; $g "$M" config user.name a
  $g "$M" checkout -q -b main 2>/dev/null; echo a > "$M/a"; $g "$M" add -A; $g "$M" commit -qm i; $g "$M" push -q -u origin main 2>/dev/null
  $g "$M" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  printf '.tmp\nnode_modules\nメモ/\n*.local\n' >> "$M/.git/info/exclude"
  for b in ok dirty unpushed unmerged term termid locked fresh prw prx outer proc jp outb unt own; do $g "$M" worktree add -q "$s/$b" -b "b-$b" 2>/dev/null; done
  $g "$M" worktree add -q --detach "$s/det" 2>/dev/null
  $g "$M" worktree add -q "$s/track" -b b-track origin/main 2>/dev/null   # 追う形の作りたて（upstream = origin/main）
  $g "$M" worktree add -q "$s/outert" -b b-outert 2>/dev/null
  mkdir -p "$s/outer/.tmp" "$s/outert/.tmp"
  $g "$M" worktree add -q "$s/outer/.tmp/inner" -b b-inner 2>/dev/null
  $g "$M" worktree add -q "$s/outert/.tmp/inner2" -b b-inner2 2>/dev/null
  for b in ok dirty unpushed unmerged term termid outer outert proc jp outb unt own; do $g "$s/$b" push -q -u origin "b-$b" 2>/dev/null; done
  $g "$s/outer/.tmp/inner" push -q -u origin b-inner 2>/dev/null; $g "$s/outert/.tmp/inner2" push -q -u origin b-inner2 2>/dev/null
  mkdir -p "$s/ok/.tmp" "$s/ok/node_modules"; echo 1 > "$s/ok/.tmp/a"; echo 2 > "$s/ok/.tmp/b"; echo 3 > "$s/ok/node_modules/x"
  echo d > "$s/dirty/new.txt"
  # jp: 日本語・空白の名前の無視ファイル・outb: .tmp/out と .tmp/x/build（歩くときに out・build を除かない）・unt: showUntrackedFiles=no の未追跡
  mkdir -p "$s/jp/メモ"; echo a > "$s/jp/メモ/a.md"; echo a > "$s/jp/env copy.local"
  mkdir -p "$s/outb/.tmp/out" "$s/outb/.tmp/x/build" "$s/outb/.tmp/node_modules/z"; echo a > "$s/outb/.tmp/out/report.md"; echo p > "$s/outb/.tmp/x/build/plan.md"; echo q > "$s/outb/.tmp/node_modules/z/q"
  echo n > "$s/unt/new-work.txt"
  # unpushed: 中身は既定の branch に入っている（同じ変更を main に cherry-pick）が、upstream より進んでいる
  echo u > "$s/unpushed/u"; $g "$s/unpushed" add -A; $g "$s/unpushed" commit -qm u
  # unmerged: push 済みだが既定の branch に入っていない
  echo m > "$s/unmerged/m"; $g "$s/unmerged" add -A; $g "$s/unmerged" commit -qm m; $g "$s/unmerged" push -q 2>/dev/null
  $g "$M" cherry-pick "$($g "$s/unpushed" rev-parse HEAD)" >/dev/null 2>&1; $g "$M" push -q origin main 2>/dev/null
  # prw: upstream が無いが HEAD の commit を head に持つ PR が MERGED・prx: PR の head が違う・det: detached だが PR が MERGED
  for b in prw prx; do echo "$b" > "$s/$b/f"; $g "$s/$b" add -A; $g "$s/$b" commit -qm "$b"; done
  $g "$s/det" commit -q --allow-empty -m det
  printf '%s same\n%s deadbeef\n%s same\n' "$($g "$s/prw" rev-parse HEAD)" "$($g "$s/prx" rev-parse HEAD)" "$($g "$s/det" rev-parse HEAD)" > "$s/prs"
  $g "$M" worktree lock "$s/locked" 2>/dev/null
  printf '{"result":{"terminals":[{"worktreePath":"%s/term"},{"worktreePath":"","worktreeId":"repo::%s/termid"},{"worktreePath":"%s/outert"}]}}' "$s" "$s" "$s" > "$s/orca.json"
  ( cd "$s/proc" && exec sleep 120 ) >/dev/null 2>&1 & procpid=$!
  $g "$M" config status.showUntrackedFiles no
  sleep 1
  o="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" python3 "$s/bin/hirai-worktrees" list --json 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || echo "FAIL wt-exit list が exit $rc: $o"
  printf '%s' "$o" | python3 -c '
import json, sys, os
try:
    rows = json.load(sys.stdin)
except Exception as e:
    print("FAIL wt-json JSON を読めない: %s" % e); sys.exit()
ok, keep = "消してよい", "残す"
want = {"main": keep, "ok": ok, "dirty": keep, "unpushed": keep, "unmerged": keep, "term": keep, "termid": keep, "locked": keep,
        "fresh": keep, "prw": ok, "prx": keep, "det": keep, "outer": keep, "inner": ok, "outert": keep, "inner2": keep, "proc": keep,
        "track": keep, "jp": ok, "outb": ok, "unt": keep, "own": ok}
got = {os.path.basename(r["path"]): r for r in rows}
for k, v in want.items():
    if k not in got or got[k]["verdict"] != v:
        print("FAIL wt-%s %s のはずが %s: %s" % (k, v, got.get(k, {}).get("verdict"), "／".join(got.get(k, {}).get("reasons", []))))
ev = got.get("ok", {}).get("evacuate")
if ev != [{"dir": ".tmp", "count": 2}]:
    print("FAIL wt-evac ok の退避は .tmp 2 件だけ（node_modules は作り直せる）のはずが %s" % ev)
jp = sorted((str(e.get("dir")).rstrip("/"), e.get("count")) for e in (got.get("jp", {}).get("evacuate") or []))
if jp != [("env copy.local", 1), ("メモ", 1)]:
    print("FAIL wt-jp 日本語・空白の名前の退避は「env copy.local 1 件」「メモ 1 件」のはずが %s" % jp)
if got.get("outb", {}).get("evacuate") != [{"dir": ".tmp", "count": 2}]:
    print("FAIL wt-outb .tmp/out と .tmp/x/build の 2 件を退避に数えるはず（node_modules は数えない）が %s" % got.get("outb", {}).get("evacuate"))
if any(got.get(k, {}).get("evacuate") for k in ("inner", "prw")):
    print("FAIL wt-evac-empty 無視ファイルが無い worktree に退避が出た")
def has(k, word):
    return any(word in x for x in got.get(k, {}).get("reasons", []))
for k, word in (("fresh", "upstream が無い"), ("track", "upstream が無い"), ("unt", "作業がある"), ("outer", "入れ子の worktree がある"), ("inner2", "外側の worktree が使用中"), ("det", "detached"), ("proc", "プロセス")):
    if not has(k, word):
        print("FAIL wt-reason-%s 「残す」の理由に「%s」が無い: %s" % (k, word, got.get(k, {}).get("reasons")))
' 2>&1
  # 安い条件で残す worktree には gh を打たない（呼び出しの記録は偽の gh が cwd を残す）。全部通る worktree (prw) には打つ
  local gl; gl="$(cat "$s/gh.log" 2>/dev/null)"
  for b in dirty term termid proc det outer unt outert/.tmp/inner2; do
    printf '%s\n' "$gl" | grep -qxF "$s/$b" && echo "FAIL wt-gh-cheap 安い条件で残す worktree ($b) に gh を打った"
  done
  printf '%s\n' "$gl" | grep -qxF "$s/prw" || echo "FAIL wt-gh-cheap 安い条件が全部通る worktree (prw) に gh を打っていない（記録: $(printf '%s' "$gl" | tr '\n' ' ')）"
  # 打った会話自身の worktree（親のプロセスの cwd がある worktree）は、別の dir から打っても「今いる worktree」で対象外
  o="$(cd "$s/own" && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" bash -c "cd '$M' && python3 '$s/bin/hirai-worktrees' list --json; :" 2>&1)"
  printf '%s' "$o" | python3 -c '
import json, sys, os
rows = {os.path.basename(r["path"]): r for r in json.load(sys.stdin)}
r = rows.get("own", {})
if r.get("verdict") == "消してよい" or "今いる worktree" not in str(r):
    print("FAIL wt-own 親のプロセスの cwd がある worktree を「今いる worktree」で対象外にしない: %s" % r)
' 2>&1
  # 文言（README と一致）: 持ち主の会話・退避・末尾の消し方
  o="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" python3 "$s/bin/hirai-worktrees" list 2>&1)"
  printf '%s' "$o" | grep -q '消してよい（退避が要る: .tmp 2 件）' || printf '%s' "$o" | grep -q '退避が要る: .tmp 2 件' || echo "FAIL wt-text-evac 「退避が要る: .tmp 2 件」が出ない"
  printf '%s' "$o" | grep -q '持ち主の会話: 未確認（コーディネーターが確かめる）' || echo "FAIL wt-text-owner 「持ち主の会話: 未確認（コーディネーターが確かめる）」が出ない"
  printf '%s' "$o" | tail -1 | grep -q '^消し方: `git worktree remove <path>`（branch は残る）' || echo "FAIL wt-text-howto 末尾に消し方の 1 行が出ない: $(printf '%s' "$o" | tail -1)"
  # gh が失敗しても list は exit 0 で、gh に頼る prw は「残す」
  o="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" FAKE_GH_FAIL=1 python3 "$s/bin/hirai-worktrees" list --json 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || echo "FAIL wt-gh-fail gh が失敗する環境で list が exit $rc"
  printf '%s' "$o" | python3 -c '
import json, sys, os
rows = {os.path.basename(r["path"]): r["verdict"] for r in json.load(sys.stdin)}
if rows.get("prw") != "残す" or rows.get("ok") != "消してよい":
    print("FAIL wt-gh-fail gh が失敗するとき prw は残す・ok は消してよいのはずが %s" % rows)
' 2>&1
  # 端末の一覧が読めない（orca 無し・truncated・path の無い端末）ときは「消してよい」に数えない
  o="$(cd "$M" && PATH="/usr/bin:/bin" python3 "$s/bin/hirai-worktrees" list --json 2>&1)"
  printf '%s' "$o" | grep -q '"verdict": "消してよい"' && echo "FAIL wt-orca-unknown orca が無いのに「消してよい」が出た"
  printf '{"result":{"terminals":[],"truncated":true}}' > "$s/orca-trunc.json"
  o="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca-trunc.json" FAKE_PRS="$s/prs" python3 "$s/bin/hirai-worktrees" list --json 2>&1)"
  printf '%s' "$o" | grep -q '"verdict": "消してよい"' && echo "FAIL wt-truncated 端末の一覧が truncated なのに「消してよい」が出た"
  printf '{"result":{"terminals":[{"worktreePath":"","worktreeId":""}]}}' > "$s/orca-nopath.json"
  o="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca-nopath.json" FAKE_PRS="$s/prs" python3 "$s/bin/hirai-worktrees" list --json 2>&1)"
  printf '%s' "$o" | grep -q '"verdict": "消してよい"' && echo "FAIL wt-term-nopath path の無い端末があるのに「消してよい」が出た"
  # --orca は orca が無ければ exit 2・git の外も exit 2
  ( cd "$M" && PATH="/usr/bin:/bin" python3 "$s/bin/hirai-worktrees" list --orca >/dev/null 2>&1 ); [ $? -eq 2 ] || echo "FAIL wt-orca-flag --orca が orca 無しで exit 2 にならない"
  ( cd / && PATH="$pth" python3 "$s/bin/hirai-worktrees" list >/dev/null 2>&1 ); [ $? -eq 2 ] || echo "FAIL wt-not-git git の外で exit 2 にならない"
  [ "$(grep -v '^ *#' "$s/bin/hirai-worktrees" | grep -c '"remove"')" = 0 ] || echo "FAIL wt-no-remove 消す操作 (git worktree remove) を持っている"
  kill "$procpid" 2>/dev/null; wait "$procpid" 2>/dev/null
  # 終わりの知らせ (hirai-notify done) に、消してよい worktree の数と退避が要る数が添えられる。worktree の残りは今いる worktree で数える。
  # 1 行は gh も使う（環境に HIRAI_WORKTREES_NO_GH=1 があっても外す）: gh ありの数が gh 無しの数より多い構成で、send の数が gh ありに一致する
  local ngh nno
  ngh="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" python3 "$s/bin/hirai-worktrees" list --json 2>/dev/null | python3 -c 'import json,sys; print(sum(1 for r in json.load(sys.stdin) if r.get("verdict") == "消してよい"))')"
  nno="$(cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" HIRAI_WORKTREES_NO_GH=1 python3 "$s/bin/hirai-worktrees" list --json 2>/dev/null | python3 -c 'import json,sys; print(sum(1 for r in json.load(sys.stdin) if r.get("verdict") == "消してよい"))')"
  [ "${ngh:-0}" -gt "${nno:-0}" ] 2>/dev/null || echo "FAIL wt-notify-setup gh ありの数 ($ngh) が gh 無し ($nno) より多い構成になっていない"
  ( cd "$M" && mkdir -p .claude && printf 'notify: orca\n' > .claude/mode.yml && echo r > "$s/rep.md" \
    && env PATH="$pth" FAKE_ORCA="$s/orca.json" FAKE_PRS="$s/prs" HIRAI_WORKTREES_NO_GH=1 HIRAI_COORDINATOR=run:x bash "$s/bin/hirai-notify" done "$s/rep.md" "終わり" ) >/dev/null 2>&1
  grep -Eq "消してよい worktree: ${ngh} 本（うち退避が要る [1-9][0-9]* 本" "$s/send.log" 2>/dev/null || echo "FAIL wt-notify-note hirai-notify done に gh も使った「消してよい worktree: ${ngh} 本（うち退避が要る M 本」が出ない: $(tr '\n' ' ' < "$s/send.log" 2>/dev/null)"
  # 全体で 15 秒の上限（超えたら 1 行を出さず、送信は止めない）。上限の値は文字で確かめ、止まり方は 2 秒に縮めた複製で測る
  grep -q '^NOTE_LIMIT_SEC=15$' "$s/bin/hirai-notify" || echo "FAIL wt-notify-limit-15 NOTE_LIMIT_SEC が 15 秒でない"
  if [ -z "${1:-}" ] || [ "$1" = bin/hirai-notify ]; then
    mkdir -p "$s/bin2"; sed 's/^NOTE_LIMIT_SEC=15$/NOTE_LIMIT_SEC=2/' "$s/bin/hirai-notify" > "$s/bin2/hirai-notify"
    printf 'import time\ntime.sleep(8)\n' > "$s/bin2/hirai-worktrees"; rm -f "$s/send.log"
    local t0=$SECONDS
    ( cd "$M" && env PATH="$pth" FAKE_ORCA="$s/orca.json" HIRAI_COORDINATOR=run:x bash "$s/bin2/hirai-notify" done "$s/rep.md" "終わり" ) >/dev/null 2>&1; rc=$?
    { [ $((SECONDS - t0)) -lt 6 ] && [ "$rc" -eq 0 ] && [ -s "$s/send.log" ] && grep -qF '消してよい worktree: 数えられなかった（hirai-worktrees list で見る）' "$s/send.log" && ! grep -q '消してよい worktree: [0-9]' "$s/send.log"; } || echo "FAIL wt-notify-limit 上限を超えても止まらない・「数えられなかった」が出ない・送信が止まった (${rc}・$((SECONDS - t0)) 秒): $(tr '\n' ' ' < "$s/send.log" 2>/dev/null)"
  fi
  r6_watch_checks "$s"
  rm -rf "$s"
}

# r6_watch_checks <作業 dir> -> bin/hirai-watch。偽の CLAUDE_CONFIG_DIR に、worktree ごとの会話の記録（jsonl）を作る。
# 待ち（end_turn で終わり --wait-hours より前・問いの Bash か「承認」）= exit 3、止まり = exit 1、両方 = exit 1、普通の end_turn = 0
r6_watch_checks() {
  local s="$1" w="$1/watch" rc out
  mkdir -p "$w/cfg/projects"
  python3 - "$w" <<'WPY'
import json, os, re, sys, time
w = sys.argv[1]
def rec(name, rows, hours):
    d = os.path.join(w, name); os.makedirs(d, exist_ok=True)
    pd = os.path.join(w, "cfg", "projects", re.sub(r"[^A-Za-z0-9]", "-", os.path.realpath(d))); os.makedirs(pd, exist_ok=True)
    fp = os.path.join(pd, "s.jsonl")
    with open(fp, "w") as f:
        for r in rows: f.write(json.dumps(r, ensure_ascii=False) + "\n")
    t = time.time() - hours * 3600; os.utime(fp, (t, t))
def asst(text=None, cmd=None, stop="end_turn"):
    c = []
    if cmd: c.append({"type": "tool_use", "name": "Bash", "input": {"command": cmd}})
    if text is not None: c.append({"type": "text", "text": text})
    return {"type": "assistant", "message": {"role": "assistant", "stop_reason": stop, "content": c}}
user = {"type": "user", "message": {"role": "user", "content": "続けて"}}
rec("wa", [user, asst("承認をお願いします")], 7)
rec("wb", [user, asst(cmd="orca orchestration send --to run:x --type question --subject s", stop="tool_use"), asst("送りました")], 7)
rec("wc", [user, asst("完了しました")], 7)
rec("wd", [user, {"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "content": "x"}]}}], 7)
rec("we", [user, asst("承認をお願いします")], 1)
WPY
  wr() { ( cd "$w" && env CLAUDE_CONFIG_DIR="$w/cfg" python3 "$s/bin/hirai-watch" "$@" 2>&1 ); }
  out="$(wr "$w/wa")"; rc=$?
  { [ "$rc" -eq 3 ] && printf '%s' "$out" | grep -q '待ち（7 時間）'; } || echo "FAIL watch-wait-exit 本文に「承認」の end_turn（7 時間前）が「待ち（7 時間）」・exit 3 にならない rc=$rc: $out"
  out="$(wr "$w/wb")"; rc=$?
  { [ "$rc" -eq 3 ] && printf '%s' "$out" | grep -q '待ち'; } || echo "FAIL watch-ask-command orca orchestration send --type question の手番が待ちにならない rc=$rc: $out"
  out="$(wr "$w/wc")"; rc=$?
  { [ "$rc" -eq 0 ] && [ -z "$out" ]; } || echo "FAIL watch-plain-end-turn 普通の end_turn を待ちと出した rc=$rc: $out"
  out="$(wr "$w/we")"; rc=$?
  { [ "$rc" -eq 0 ] && [ -z "$out" ]; } || echo "FAIL watch-wait-hours --wait-hours より新しい end_turn を待ちと出した rc=$rc: $out"
  out="$(wr --wait-hours 100 "$w/wa")"; rc=$?
  [ "$rc" -eq 0 ] || echo "FAIL watch-wait-hours --wait-hours 100 でも待ちが出た rc=$rc: $out"
  out="$(wr "$w/wd")"; rc=$?
  [ "$rc" -eq 1 ] || echo "FAIL watch-stall-exit 止まりが exit 1 にならない rc=$rc: $out"
  out="$(wr "$w/wa" "$w/wd")"; rc=$?
  { [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -q '待ち' && printf '%s' "$out" | grep -q '止まっている'; } || echo "FAIL watch-stall-priority 待ちと止まりが両方あるとき exit 1 で両方出ない rc=$rc: $out"
}

# r6_hm_checks [<rel> <sed>] -> 機能の切り替え (tasks・worktree・notify) を settings.json の env で読む (HM-R2)
#   優先 5 段 (HC_* > TKM_HARNESS_* > settings の file > mode.yml > 既定)・CLAUDECODE=1 では file を読まない・本体の checkout の settings.local.json・
#   worktree-guard (settings の env だけで block・別のリポの対象はそのリポの settings で決まる・どこにも block が無ければ python3・git を起こさない)・
#   開始時の移行の 1 行・harness_settings_set / migrate が他のキーを壊さない・雛形から 3 項目が消えている。
#   検査の名前は壊した複製の名前と同じ (r6_must_fail が「FAIL <名前>」を探す)
r6_hm_checks() {
  local s; s="$(mkt)"; r6_scratch "$s" "$@" || { echo "FAIL 壊す式が効かない: $1"; rm -rf "$s"; return; }
  cat > "$s/hm-test.sh" <<'R6HM'
S="$1"
W0="$(cd "$(dirname "$0")" && pwd -P)"
rm -rf "$W0/t"; mkdir "$W0/t"; T="$W0/t"
mkdir -p "$T/home/.claude" "$T/spy" "$T/nopy"
fail=0
REALPY="$(command -v python3)"; REALGIT="$(command -v git)"
# 値は終端の改行まで含めて比べる必要が無いので $( ) で受ける。env -i で CLAUDECODE・HC_*・TKM_HARNESS_* を消す
run_in() { local d="$1"; shift; ( cd "$d" && env -i PATH="$PATH" HOME="$T/home" "$@" ); }
fn() { # fn <dir> <env...> -- <関数と引数> -> 関数の出力
  local d="$1"; shift; local e=(); while [ "$1" != "--" ]; do e+=("$1"); shift; done; shift
  run_in "$d" "${e[@]}" bash -c '. "$0/scripts/tasks-path.sh"; "$@"' "$S" "$@"
}
chk() { # chk <名前> <期待> <実測>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want [$2] got [$3])"; fail=1; fi
}
J() { printf '{"env":{"%s":"%s"}}\n' "$1" "$2"; }
git init -q "$T/P"; git -C "$T/P" -c user.name=a -c user.email=a@b commit -q --allow-empty -m i; mkdir -p "$T/P/.claude"
P="$T/P"
rm_cfg() { rm -f "$P/.claude/mode.yml" "$P/.claude/settings.json" "$P/.claude/settings.local.json" "$T/home/.claude/settings.json" "$T/home/.claude/mode.yml"; }

# --- 優先 5 段 (tasks で見る。worktree・notify も同じ関数を通る) ---
rm_cfg
chk hm-default "unset/off/off" "$(fn "$P" -- harness_tasks_form "$P")/$(fn "$P" -- harness_worktree "$P")/$(fn "$P" -- harness_notify "$P")"
printf 'tasks: github-project\nworktree: block\nnotify: orca\n' > "$P/.claude/mode.yml"
chk hm-yml "github-project/block/orca" "$(fn "$P" -- harness_tasks_form "$P")/$(fn "$P" -- harness_worktree "$P")/$(fn "$P" -- harness_notify "$P")"
printf '{"env":{"TKM_HARNESS_TASKS":"ledger","TKM_HARNESS_WORKTREE":"warn","TKM_HARNESS_NOTIFY":"off"}}\n' > "$P/.claude/settings.json"
chk hm-file "ledger/warn/off" "$(fn "$P" -- harness_tasks_form "$P")/$(fn "$P" -- harness_worktree "$P")/$(fn "$P" -- harness_notify "$P")"
J TKM_HARNESS_TASKS github-project > "$P/.claude/settings.local.json"
chk hm-file-local "github-project" "$(fn "$P" -- harness_tasks_form "$P")"
rm -f "$P/.claude/settings.local.json" "$P/.claude/mode.yml"
J TKM_HARNESS_TASKS github-project > "$T/home/.claude/settings.json"
chk hm-file-home-last "ledger" "$(fn "$P" -- harness_tasks_form "$P")"
rm -f "$P/.claude/settings.json"
chk hm-file-home "github-project" "$(fn "$P" -- harness_tasks_form "$P")"
rm_cfg
# 2: 環境変数 TKM_HARNESS_* は mode.yml・file より先。1: HC_* はそれより先
printf 'tasks: ledger\n' > "$P/.claude/mode.yml"
chk hm-env "github-project" "$(fn "$P" TKM_HARNESS_TASKS=github-project -- harness_tasks_form "$P")"
J TKM_HARNESS_TASKS ledger > "$P/.claude/settings.json"
chk hm-env-over-file "github-project" "$(fn "$P" TKM_HARNESS_TASKS=github-project -- harness_tasks_form "$P")"
chk hm-hc "github-project" "$(fn "$P" HC_TASKS=github-project TKM_HARNESS_TASKS=ledger -- harness_tasks_form "$P")"
# 値の前後の空白（タブ含む）は外す（file 読み・hirai-task と同じ。"block " が off に倒れない）
chk hm-env-space "github-project/block" "$(fn "$P" "TKM_HARNESS_TASKS= github-project " -- harness_tasks_form "$P")/$(fn "$P" "TKM_HARNESS_WORKTREE=block	" -- harness_worktree "$P")"
# Claude Code の中 (CLAUDECODE=1) でも環境変数が空なら file を読む (移す前に開いた会話が既定に戻らない)。環境変数があればそれが先
J TKM_HARNESS_TASKS github-project > "$P/.claude/settings.json"
chk hm-claudecode "github-project/ledger" "$(fn "$P" CLAUDECODE=1 -- harness_tasks_form "$P")/$(fn "$P" CLAUDECODE=1 TKM_HARNESS_TASKS=ledger -- harness_tasks_form "$P")"
chk hm-ledger-env "ledger" "$(fn "$P" TKM_HARNESS_TASKS=ledger -- harness_tasks_form "$P")"
chk hm-claudecode-off "github-project" "$(fn "$P" -- harness_tasks_form "$P")"
# 未知の値は既定に倒す（tasks は台帳でなく unset。R8）
printf '{"env":{"TKM_HARNESS_TASKS":"zzz","TKM_HARNESS_WORKTREE":"zzz","TKM_HARNESS_NOTIFY":"zzz"}}\n' > "$P/.claude/settings.json"; rm -f "$P/.claude/mode.yml"
chk hm-unknown "unset/off/off" "$(fn "$P" -- harness_tasks_form "$P")/$(fn "$P" -- harness_worktree "$P")/$(fn "$P" -- harness_notify "$P")"
# python3 が無いとき (file 読みを飛ばす): 落ちず、mode.yml の値を使う
for c in git sed head awk grep tr cat dirname basename uname mkdir; do ln -sf "$(command -v $c)" "$T/nopy/$c"; done
J TKM_HARNESS_TASKS ledger > "$P/.claude/settings.json"; printf 'tasks: github-project\n' > "$P/.claude/mode.yml"
chk hm-nopython "github-project" "$(run_in "$P" PATH="$T/nopy" /bin/bash -c '. "$0/scripts/tasks-path.sh"; harness_tasks_form "$PWD"' "$S")"
# 本体の checkout の settings.local.json が worktree の自分のものより先
rm_cfg; git -C "$P" -c user.name=a -c user.email=a@b worktree add -q "$T/W" -b w 2>/dev/null; mkdir -p "$T/W/.claude"
J TKM_HARNESS_TASKS github-project > "$P/.claude/settings.local.json"; J TKM_HARNESS_TASKS ledger > "$T/W/.claude/settings.local.json"
chk hm-main-local "github-project" "$(fn "$T/W" -- harness_tasks_form "$T/W")"
rm -f "$P/.claude/settings.local.json" "$T/W/.claude/settings.local.json"

# --- worktree-guard ---
rm_cfg; echo x > "$P/f.txt"
git init -q "$T/Q"; mkdir -p "$T/Q/.claude"; echo x > "$T/Q/f.txt"
ed() { printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$P" "$1"; }
g() { # g <名前> <DENY|ALLOW> <file> <env...>
  local name="$1" want="$2" f="$3" out got; shift 3
  out="$(ed "$f" | env -i PATH="$PATH" HOME="$T/home" "$@" bash "$S/hooks/worktree-guard.sh" 2>/dev/null)"
  [ -n "$out" ] && got=DENY || got=ALLOW
  chk "$name" "$want" "$got"
}
printf '{\n  "env": {\n    "TKM_HARNESS_WORKTREE": "block"\n  }\n}\n' > "$P/.claude/settings.json"
g hm-guard-json DENY "$P/f.txt" CLAUDE_PROJECT_DIR="$P"
rm -f "$P/.claude/settings.json"; printf '{"env":{"TKM_HARNESS_WORKTREE":"block"}}\n' > "$P/.claude/settings.local.json"
g hm-guard-json-local DENY "$P/f.txt" CLAUDE_PROJECT_DIR="$P"
rm -f "$P/.claude/settings.local.json"
g hm-guard-envgate DENY "$P/f.txt" CLAUDE_PROJECT_DIR="$P" CLAUDECODE=1 TKM_HARNESS_WORKTREE=block
J TKM_HARNESS_WORKTREE block > "$P/.claude/settings.json"
g hm-guard-claudecode-env ALLOW "$P/f.txt" CLAUDE_PROJECT_DIR="$P" CLAUDECODE=1 TKM_HARNESS_WORKTREE=off
g hm-guard-hc ALLOW "$P/f.txt" CLAUDE_PROJECT_DIR="$P" HC_WORKTREE=off
rm -f "$P/.claude/settings.json"
g hm-guard-hc-block DENY "$P/f.txt" CLAUDE_PROJECT_DIR="$P" HC_WORKTREE=block
# 別のリポの対象は、会話の環境変数でなく、そのリポの settings の file と mode.yml で決める
g hm-guard-other-repo ALLOW "$T/Q/f.txt" CLAUDE_PROJECT_DIR="$P" CLAUDECODE=1 TKM_HARNESS_WORKTREE=block
J TKM_HARNESS_WORKTREE block > "$T/Q/.claude/settings.json"
g hm-guard-other-repo-file DENY "$T/Q/f.txt" CLAUDE_PROJECT_DIR="$P" CLAUDECODE=1 TKM_HARNESS_WORKTREE=off
rm -f "$T/Q/.claude/settings.json"; printf 'worktree: block\n' > "$T/Q/.claude/mode.yml"
g hm-guard-other-repo-yml DENY "$T/Q/f.txt" CLAUDE_PROJECT_DIR="$P" CLAUDECODE=1 TKM_HARNESS_WORKTREE=off
rm -f "$T/Q/.claude/mode.yml"
# 本体の checkout の settings.local.json だけにある block は、本体の外の linked worktree を別のリポの会話から編集するときも効く
rm_cfg; git -C "$P" -c user.name=a -c user.email=a@b worktree add -q "$T/LW" -b lw 2>/dev/null; echo x > "$T/LW/f.txt"
printf '{"env":{"TKM_HARNESS_WORKTREE":"block"}}\n' > "$P/.claude/settings.local.json"
g hm-guard-linked-main DENY "$T/LW/f.txt" CLAUDE_PROJECT_DIR="$T/Q" CLAUDECODE=1
rm -f "$P/.claude/settings.local.json"
g hm-guard-linked-main-none ALLOW "$T/LW/f.txt" CLAUDE_PROJECT_DIR="$T/Q" CLAUDECODE=1
# どこにも block が無いとき python3・git を起こさない (偽の python3・git を PATH の先頭に置き、呼ばれた数を見る)
for c in python3 git; do printf '#!/bin/bash\necho %s >> "$SPYLOG"\nexec %s "$@"\n' "$c" "$(command -v $c)" > "$T/spy/$c"; chmod +x "$T/spy/$c"; done
printf '{"env":{"TKM_HARNESS_WORKTREE":"warn","TKM_HARNESS_TASKS":"ledger"}}\n' > "$P/.claude/settings.json"; printf 'mode: normal\n' > "$P/.claude/mode.yml"
: > "$T/spylog"
ed "$P/f.txt" | env -i PATH="$T/spy:$PATH" SPYLOG="$T/spylog" HOME="$T/home" CLAUDE_PROJECT_DIR="$P" bash "$S/hooks/worktree-guard.sh" >/dev/null 2>&1
printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"git commit -m x"}}' "$P" | env -i PATH="$T/spy:$PATH" SPYLOG="$T/spylog" HOME="$T/home" CLAUDE_PROJECT_DIR="$P" bash "$S/hooks/worktree-guard.sh" >/dev/null 2>&1
chk hm-guard-fast "0" "$(grep -c . "$T/spylog")"
rm_cfg

# hirai-notify: settings の env が orca なら orca を探しに行く (PATH に無いので exit 1)、off なら黙って exit 0
J TKM_HARNESS_NOTIFY orca > "$P/.claude/settings.json"
( cd "$P" && env -i PATH=/usr/bin:/bin HOME="$T/home" bash "$S/bin/hirai-notify" done /tmp/x.md 要約 >/dev/null 2>&1 ); rc=$?
chk hm-notify-bin "1" "$rc"
J TKM_HARNESS_NOTIFY off > "$P/.claude/settings.json"
( cd "$P" && env -i PATH=/usr/bin:/bin HOME="$T/home" bash "$S/bin/hirai-notify" done /tmp/x.md 要約 >/dev/null 2>&1 ); rc=$?
chk hm-notify-bin-off "0" "$rc"
rm_cfg

# --- 開始時の 1 行と移行の案内 (HM-R2.4) ---
ss() { env -i PATH="$PATH" HOME="$T/home" CLAUDE_PLUGIN_ROOT="$S" CLAUDE_PROJECT_DIR="$P" "$@" bash "$S/hooks/session-start.sh" 2>&1 </dev/null; }
printf 'worktree: warn\n' > "$P/.claude/mode.yml"
o="$(ss)"
case "$o" in *'settings の env（TKM_HARNESS_MODE'*'/tkm-harness:update'*) echo "ok   hm-notice" ;; *) echo "FAIL hm-notice mode.yml にだけ在るのに移行の 1 行が出ない: $o"; fail=1 ;; esac
case "$(printf '%s\n' "$o" | head -1)" in *'worktree: warn'*) echo "ok   hm-line-yml" ;; *) echo "FAIL hm-line-yml 1 行目が mode.yml の値を出さない: $o"; fail=1 ;; esac
[ "$(printf '%s\n' "$o" | grep -c .)" -le 5 ] && echo "ok   hm-notice-lines" || { echo "FAIL hm-notice-lines 5 行を超えた: $o"; fail=1; }
J TKM_HARNESS_WORKTREE block > "$P/.claude/settings.json"
o="$(ss)"
case "$o" in *'TKM_HARNESS_TASKS'*) echo "FAIL hm-notice-gone settings に在るのに移行の 1 行が出る: $o"; fail=1 ;; *) echo "ok   hm-notice-gone" ;; esac
case "$(printf '%s\n' "$o" | head -1)" in *'worktree: block'*) echo "ok   hm-line-file" ;; *) echo "FAIL hm-line-file 1 行目が settings の env の値を出さない: $o"; fail=1 ;; esac
rm_cfg

# --- 書く側 ---
M="$T/M"; git init -q "$M"; mkdir -p "$M/.claude"
printf '{\n  "permissions": {"deny": ["Bash(rm -rf:*)"]},\n  "note": "日本語",\n  "env": {"OTHER": "1"}\n}\n' > "$M/.claude/settings.json"
printf 'mode: loop\ntasks: github-project\nworktree: block   # c\nnotify: weird\nauto_sync: off\n' > "$M/.claude/mode.yml"
mo="$(fn "$M" -- harness_settings_migrate "$M")"
chk hm-migrate-env "github-project/block/1" "$(python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["env"];print(e.get("TKM_HARNESS_TASKS"),e.get("TKM_HARNESS_WORKTREE"),e.get("OTHER"),sep="/")' "$M/.claude/settings.json")"
chk hm-set-keep "Bash(rm -rf:*)/日本語" "$(python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["permissions"]["deny"][0],d["note"],sep="/")' "$M/.claude/settings.json")"
grep -q '日本語' "$M/.claude/settings.json" && echo "ok   hm-set-utf8" || { echo "FAIL hm-set-utf8 ensure_ascii が効いて日本語が \\u に変わった"; fail=1; }
chk hm-unset "mode: loop|tasks: github-project|notify: weird|auto_sync: off" "$(paste -sd'|' "$M/.claude/mode.yml")"
chk hm-yml-only "notify" "$(fn "$M" -- harness_setting_from_yml_only "$M")"
# tasks・notify の行は hirai-task が読むので消さない (worktree だけ消える)。2 度目は tasks について何も言わない
chk hm-migrate-keep-tasks "1/0" "$(grep -c '^tasks:' "$M/.claude/mode.yml")/$(grep -c '^worktree:' "$M/.claude/mode.yml")"
chk hm-migrate-idempotent "0" "$(fn "$M" -- harness_settings_migrate "$M" | grep -c '^tasks:')"
# env に値が在るとき (2 度目以降・ホームの settings は数えない): 行の値をそろえる / ホームの値では行を消さない
printf 'tasks: ledger\nworktree: warn\n' > "$M/.claude/mode.yml"
fn "$M" -- harness_settings_migrate "$M" >/dev/null
chk hm-migrate-sync "tasks: github-project/0" "$(grep '^tasks:' "$M/.claude/mode.yml")/$(grep -c '^worktree:' "$M/.claude/mode.yml")"
printf 'worktree: warn\n' > "$M/.claude/mode.yml"; J TKM_HARNESS_WORKTREE block > "$T/home/.claude/settings.json"; rm -f "$M/.claude/settings.json"
fn "$M" -- harness_settings_migrate "$M" >/dev/null
chk hm-migrate-nohome "warn" "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"]["TKM_HARNESS_WORKTREE"])' "$M/.claude/settings.json" 2>/dev/null)"
rm -f "$T/home/.claude/settings.json"
# パッケージ (自分の .claude を持つサブディレクトリ) の tasks: は toplevel の env へ上げない
K="$T/K"; git init -q "$K"; mkdir -p "$K/.claude" "$K/apps/api/.claude"
printf 'tasks: ledger\n' > "$K/.claude/mode.yml"; printf 'tasks: github-project\n' > "$K/apps/api/.claude/mode.yml"
fn "$K/apps/api" -- harness_settings_migrate "$K/apps/api" >/dev/null
chk hm-migrate-package "github-project/ledger" "$(fn "$K/apps/api" -- harness_tasks_form "$K/apps/api")/$(fn "$K" -- harness_tasks_form "$K")"
# 移さないパッケージの tasks: は、開始時の移行の案内にも数えない（案内が消えなくならない）
chk hm-yml-only-package "" "$(fn "$K/apps/api" -- harness_setting_from_yml_only "$K/apps/api")"
# 設定を書いたあとも tasks: は mode.yml と env が同じ値になる
chk hm-set-sync "ledger" "$(fn "$K/apps/api" -- harness_settings_set tasks ledger "$K/apps/api" >/dev/null 2>&1; fn "$K/apps/api" -- harness_yml_file_value "$K/apps/api/.claude/mode.yml" tasks)"
# orca-context は settings の env だけの worktree: warn を言う
printf '{"env":{"TKM_HARNESS_WORKTREE":"warn"}}\n' > "$M/.claude/settings.json"; rm -f "$M/.claude/mode.yml"
chk hm-orca-context "1" "$(run_in "$M" CLAUDE_PROJECT_DIR="$M" bash "$S/scripts/orca-context.sh" 2>&1 | grep -c 'warn')"
case "$mo" in *'notify: weird を移せませんでした'*) echo "ok   hm-migrate-skip" ;; *) echo "FAIL hm-migrate-skip 許さない値を言わない: $mo"; fail=1 ;; esac
# 読めない JSON は上書きしない・local は settings.local.json に書き mode.yml の行は残す
printf '{ broken\n' > "$T/M/.claude/settings.local.json"; cp "$M/.claude/settings.local.json" "$T/broken.orig"
fn "$M" -- harness_settings_set notify orca "$M" local >/dev/null 2>&1; rc=$?
{ [ "$rc" -eq 1 ] && cmp -s "$M/.claude/settings.local.json" "$T/broken.orig"; } && echo "ok   hm-set-broken" || { echo "FAIL hm-set-broken 読めない JSON を上書きした rc=$rc"; fail=1; }
rm -f "$M/.claude/settings.local.json"; printf 'notify: off\n' > "$M/.claude/mode.yml"
fn "$M" -- harness_settings_set notify orca "$M" local >/dev/null 2>&1
chk hm-set-local "orca/notify: off" "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"]["TKM_HARNESS_NOTIFY"])' "$M/.claude/settings.local.json")/$(grep '^notify:' "$M/.claude/mode.yml")"
chk hm-set-bad "2" "$(fn "$M" -- harness_settings_set worktree zzz "$M" >/dev/null 2>&1; echo $?)"

# --- TKS (4.1.0): mode・auto_sync・project・repo・期限と本線・前夜の CI を settings の env で読む・書く ---
mkdir -p "$T/tmp"
# 読む側 4 本 (開始時・画面下・毎ターンの reminder・/config の読み取り) が同じ値になる。出力は 開始時/画面下/reminder の loop の字の有無/読み取り
tks_modes() { # tks_modes <dir> [env...]
  local d="$1"; shift
  local a b c e
  a="$(env -i PATH="$PATH" HOME="$T/home" CLAUDE_PLUGIN_ROOT="$S" CLAUDE_PROJECT_DIR="$d" "$@" bash "$S/hooks/session-start.sh" 2>&1 </dev/null | sed -n '1s/.*進め方: \([a-z]*\).*/\1/p')"
  b="$(printf '{}' | env -i PATH="$PATH" HOME="$T/home" TMPDIR="$T/tmp" NO_COLOR=1 CLAUDE_PROJECT_DIR="$d" "$@" bash "$S/scripts/statusline.sh" 2>/dev/null | sed -n 's/.*mode: \([a-z]*\).*/\1/p')"
  c="$(env -i PATH="$PATH" HOME="$T/home" CLAUDE_PLUGIN_ROOT="$S" CLAUDE_PROJECT_DIR="$d" "$@" bash "$S/hooks/loop-reminder.sh" 2>&1 </dev/null | grep -c '進め方: loop')"
  e="$(fn "$d" "$@" -- harness_mode "$d")"
  printf '%s/%s/%s/%s' "$a" "$b" "$c" "$e"
}
rm_cfg
chk tks-mode-default "normal/normal/0/normal" "$(tks_modes "$P")"
chk tks-mode-env "loop/loop/1/loop" "$(tks_modes "$P" TKM_HARNESS_MODE=loop)"
J TKM_HARNESS_MODE loop > "$P/.claude/settings.local.json"
chk tks-mode-local "loop/loop/1/loop" "$(tks_modes "$P")"
J TKM_HARNESS_MODE loop > "$P/.claude/settings.json"; J TKM_HARNESS_MODE normal > "$P/.claude/settings.local.json"
chk tks-mode-local-over-json "normal/normal/0/normal" "$(tks_modes "$P")"
J TKM_HARNESS_MODE normal > "$P/.claude/settings.json"; J TKM_HARNESS_MODE loop > "$P/.claude/settings.local.json"
chk tks-mode-local-over-json2 "loop/loop/1/loop" "$(tks_modes "$P")"
# 本体の checkout の settings.local.json は worktree からも効く (本体の local ＞ worktree の local)
rm_cfg; git -C "$P" -c user.name=a -c user.email=a@b worktree add -q "$T/PW" -b pw 2>/dev/null; mkdir -p "$T/PW/.claude"
J TKM_HARNESS_MODE loop > "$P/.claude/settings.local.json"
chk tks-mode-main-local "loop/loop/1/loop" "$(tks_modes "$T/PW")"
J TKM_HARNESS_MODE normal > "$T/PW/.claude/settings.local.json"
chk tks-mode-main-local-first "loop/loop/1/loop" "$(tks_modes "$T/PW")"
rm -f "$T/PW/.claude/settings.local.json"
# mode.yml は予備 (settings が先・無ければ効く)
rm_cfg; printf 'mode: loop\n' > "$P/.claude/mode.yml"
chk tks-mode-yml "loop/loop/1/loop" "$(tks_modes "$P")"
J TKM_HARNESS_MODE normal > "$P/.claude/settings.local.json"
chk tks-mode-yml-behind "normal/normal/0/normal" "$(tks_modes "$P")"
# 一時の上書き HC_MODE は env・file より先
chk tks-mode-hc "loop/loop/1/loop" "$(tks_modes "$P" HC_MODE=loop TKM_HARNESS_MODE=normal)"
printf 'mode: normal\n' > "$P/.claude/mode.yml"; J TKM_HARNESS_MODE normal > "$P/.claude/settings.local.json"
chk tks-mode-hc-file "loop" "$(fn "$P" HC_MODE=loop -- harness_mode "$P")"
# 知らない値はそのまま見せる (空白は外す)
chk tks-mode-unknown "weird" "$(fn "$P" "TKM_HARNESS_MODE= weird " -- harness_mode "$P")"
rm_cfg
# auto_sync: 同じ順で読む。update-check の入れ替えまで通る
chk tks-as-default "off" "$(fn "$P" -- harness_auto_sync "$P")"
chk tks-as-env "on" "$(fn "$P" TKM_HARNESS_AUTO_SYNC=on -- harness_auto_sync "$P")"
J TKM_HARNESS_AUTO_SYNC on > "$P/.claude/settings.json"
chk tks-as-file "on" "$(fn "$P" -- harness_auto_sync "$P")"
J TKM_HARNESS_AUTO_SYNC off > "$P/.claude/settings.local.json"
chk tks-as-local "off" "$(fn "$P" -- harness_auto_sync "$P")"
chk tks-as-hc "off" "$(fn "$P" HC_AUTO_SYNC=off TKM_HARNESS_AUTO_SYNC=on -- harness_auto_sync "$P")"
rm_cfg; printf 'auto_sync: on\n' > "$P/.claude/mode.yml"
chk tks-as-yml "on" "$(fn "$P" -- harness_auto_sync "$P")"
tks_sync() { # tks_sync [env...] -> 入れ替わったら 1・そのままなら 0 (写しの statusline.sh を古い中身にして、入れ替え関数を 1 回回す)
  local r td; r="$T/SYNC"; td="$(mktemp -d "$T/tmp/sy.XXXXXX")"
  mkdir -p "$r/.claude"; printf '#!/bin/sh\n# statusLine (2 行)\necho OLD\n' > "$r/.claude/statusline.sh"
  ( cd "$r" && env -i PATH="$PATH" HOME="$T/home" TMPDIR="$td" CLAUDE_PROJECT_DIR="$r" "$@" bash -c '. "$0/scripts/tasks-path.sh"; . "$0/scripts/update-check.sh"; harness_sync_owned_scripts "$0" "$1"' "$S" "$r" >/dev/null 2>&1 )
  cmp -s "$S/scripts/statusline.sh" "$r/.claude/statusline.sh" && printf 1 || printf 0
}
rm -rf "$T/SYNC"; git init -q "$T/SYNC"; mkdir -p "$T/SYNC/.claude"
chk tks-as-sync-off "0" "$(tks_sync)"
chk tks-as-sync-env "1" "$(tks_sync TKM_HARNESS_AUTO_SYNC=on)"
J TKM_HARNESS_AUTO_SYNC on > "$T/SYNC/.claude/settings.local.json"
chk tks-as-sync-local "1" "$(tks_sync)"
chk tks-as-sync-hc "0" "$(tks_sync HC_AUTO_SYNC=off)"
rm -f "$T/SYNC/.claude/settings.local.json"; printf 'auto_sync: on\n' > "$T/SYNC/.claude/mode.yml"
chk tks-as-sync-yml "1" "$(tks_sync)"
rm_cfg
# project・repo: HIRAI_TASK_* > TKM_HARNESS_* > settings の file。mode.yml には無い (書いてあっても読まない)
chk tks-pr-default "/" "$(fn "$P" -- harness_setting project "$P")/$(fn "$P" -- harness_setting repo "$P")"
# 4 種 (project・repo・load_*・nightly_ci) は会話のリポの環境変数を読まない (TKS-R1.3)。file の無いリポでは空
chk tks-pr-env "/" "$(fn "$P" TKM_HARNESS_PROJECT=7 TKM_HARNESS_REPO=o/r -- harness_setting project "$P")/$(fn "$P" TKM_HARNESS_PROJECT=7 TKM_HARNESS_REPO=o/r -- harness_setting repo "$P")"
chk tks-4-env-ignored "///" "$(fn "$P" TKM_HARNESS_LOAD_DEADLINE=2028-01-01 TKM_HARNESS_LOAD_MAINLINE=x -- harness_setting load_deadline "$P")/$(fn "$P" TKM_HARNESS_LOAD_MAINLINE=x -- harness_setting load_mainline "$P")/$(fn "$P" TKM_HARNESS_NIGHTLY_CI=n.yml -- harness_setting nightly_ci "$P")/$(fn "$P" TKM_HARNESS_LOAD_DEADLINE_LABEL=l -- harness_setting load_deadline_label "$P")"
# 4 種の全項目 (7 つ): 環境変数 (会話のリポの値) があっても打ったリポの file を読む。1 項目でも一覧から外れると、その項目だけ env を読んで落ちる
bad=""
for it in project repo load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci; do
  up="$(printf '%s' "$it" | tr 'a-z' 'A-Z')"; J "TKM_HARNESS_$up" file > "$P/.claude/settings.json"
  [ "$(fn "$P" "TKM_HARNESS_$up=env" -- harness_setting "$it" "$P")" = file ] || bad="$bad $it"
done
rm -f "$P/.claude/settings.json"
chk tks-4-all-env-ignored "" "$bad"
# 4 種は env があっても mode.yml にだけ値が在るものとして案内に数える (mode は env が先なので数えない)
printf 'mode: loop\nload_deadline: 2026-12-15\nload_deadline_label: 期限\nload_mainline: 営業\nload_mainline_label: 本線\nnightly_ci: ci.yml\n' > "$P/.claude/mode.yml"
chk tks-yml-only-4env "load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci" "$(fn "$P" TKM_HARNESS_MODE=loop TKM_HARNESS_LOAD_DEADLINE=e TKM_HARNESS_LOAD_DEADLINE_LABEL=e TKM_HARNESS_LOAD_MAINLINE=e TKM_HARNESS_LOAD_MAINLINE_LABEL=e TKM_HARNESS_NIGHTLY_CI=e -- harness_setting_from_yml_only "$P")"
rm -f "$P/.claude/mode.yml"
# 値が 7.0・true・[7] の file は読めない値として飛ばし、標準エラーに 1 行出す
printf '{"env":{"TKM_HARNESS_PROJECT":7.0}}\n' > "$P/.claude/settings.json"
be="$(fn "$P" -- harness_setting project "$P" 2>&1 >/dev/null)"; bo="$(fn "$P" -- harness_setting project "$P" 2>/dev/null)"
chk tks-badtype-warn "1/" "$(printf '%s\n' "$be" | grep -c '文字列か整数')/$bo"
rm -f "$P/.claude/settings.json"
# 一覧は tasks-path.sh と bin/hirai-task の 2 か所にある: 同じ 8 項目（tl を含む）であること
chk tks-4-lists-same "load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci project repo tl/same" "$(python3 -I - "$S/bin/hirai-task" "$S/scripts/tasks-path.sh" <<'PYL'
import re, sys
b = open(sys.argv[1], encoding="utf-8").read(); t = open(sys.argv[2], encoding="utf-8").read()
pk = set(re.findall(r"'([a-z_]+)'", re.search(r"_FILE_FIRST_KEYS = \(([^)]*)\)", b).group(1)))
bk = set(re.search(r'_harness_item_file_first\(\) \{\n  case "\$\{1:-\}" in\n    ([^)]*)\) return 0', t).group(1).split("|"))
print(" ".join(sorted(pk)) + ("/same" if pk == bk else "/differ"))
PYL
)"
# 別のリポ: 会話のリポの env (7) があっても、打ったリポの file (9) か自動 (空) になる。同じリポでは変わらない・env が古くても file に従う
git init -q "$T/Q4"; mkdir -p "$T/Q4/.claude"; git init -q "$T/R4"; mkdir -p "$T/R4/.claude"
J TKM_HARNESS_PROJECT 9 > "$T/Q4/.claude/settings.json"; J TKM_HARNESS_PROJECT 7 > "$P/.claude/settings.json"
chk tks-4-other-repo "9//7/7" "$(fn "$T/Q4" TKM_HARNESS_PROJECT=7 -- harness_setting project "$T/Q4")/$(fn "$T/R4" TKM_HARNESS_PROJECT=7 -- harness_setting project "$T/R4")/$(fn "$P" TKM_HARNESS_PROJECT=7 -- harness_setting project "$P")/$(fn "$P" -- harness_setting project "$P")"
printf '{"env":{"OTHER":"1"}}\n' > "$P/.claude/settings.json"
chk tks-4-key-removed "" "$(fn "$P" TKM_HARNESS_PROJECT=7 -- harness_setting project "$P")"
J TKM_HARNESS_PROJECT 7 > "$P/.claude/settings.json"
chk tks-4-hc-first "9" "$(fn "$P" HIRAI_TASK_PROJECT=9 TKM_HARNESS_PROJECT=5 -- harness_setting project "$P")"
# mode は env が file より先のまま (TKS-R1.1)
J TKM_HARNESS_MODE normal > "$P/.claude/settings.json"
chk tks-mode-env-over-file "loop" "$(fn "$P" TKM_HARNESS_MODE=loop -- harness_setting mode "$P")"
# 値が整数 (引用符なし) の file も読む・bool は読まない (TKS-R1.2)
printf '{"env":{"TKM_HARNESS_PROJECT":7,"TKM_HARNESS_LOAD_DEADLINE":true}}\n' > "$P/.claude/settings.json"
chk tks-int-value "7/" "$(fn "$P" -- harness_setting project "$P")/$(fn "$P" -- harness_setting load_deadline "$P")"
# python3 が無く file を読めないときだけ 4 種も env を読む
chk tks-4-nopython-env "7" "$(run_in "$P" PATH="$T/nopy" TKM_HARNESS_PROJECT=7 /bin/bash -c '. "$0/scripts/tasks-path.sh"; harness_setting project "$PWD"' "$S")"
rm_cfg
chk tks-pr-hc "9" "$(fn "$P" HIRAI_TASK_PROJECT=9 TKM_HARNESS_PROJECT=7 -- harness_setting project "$P")"
chk tks-pr-hc-repo "x/y" "$(fn "$P" HIRAI_TASK_REPO=x/y TKM_HARNESS_REPO=o/r -- harness_setting repo "$P")"
printf '{"env":{"TKM_HARNESS_PROJECT":"7","TKM_HARNESS_REPO":"o/r"}}\n' > "$P/.claude/settings.json"
chk tks-pr-file "7/o/r" "$(fn "$P" -- harness_setting project "$P")/$(fn "$P" -- harness_setting repo "$P")"
rm_cfg; printf 'project: 5\nrepo: a/b\n' > "$P/.claude/mode.yml"
chk tks-pr-no-yml "/" "$(fn "$P" -- harness_setting project "$P")/$(fn "$P" -- harness_setting repo "$P")"
# 期限と本線・前夜の CI: env > file > mode.yml。load_* はホームの mode.yml を読まない・nightly_ci は toplevel → ホーム
rm_cfg
printf 'load_deadline: 2026-12-15\nload_mainline_label: 本線X\nnightly_ci: ci.yml\n' > "$P/.claude/mode.yml"
chk tks-load-yml "2026-12-15/本線X/ci.yml" "$(fn "$P" -- harness_setting load_deadline "$P")/$(fn "$P" -- harness_setting load_mainline_label "$P")/$(fn "$P" -- harness_setting nightly_ci "$P")"
printf '{"env":{"TKM_HARNESS_LOAD_DEADLINE":"2027-01-15","TKM_HARNESS_LOAD_DEADLINE_LABEL":"期限","TKM_HARNESS_LOAD_MAINLINE":"営業","TKM_HARNESS_NIGHTLY_CI":"n.yml"}}\n' > "$P/.claude/settings.json"
chk tks-load-file "2027-01-15/期限/営業/n.yml" "$(fn "$P" -- harness_setting load_deadline "$P")/$(fn "$P" -- harness_setting load_deadline_label "$P")/$(fn "$P" -- harness_setting load_mainline "$P")/$(fn "$P" -- harness_setting nightly_ci "$P")"
chk tks-load-env "2027-01-15" "$(fn "$P" TKM_HARNESS_LOAD_DEADLINE=2028-01-01 -- harness_setting load_deadline "$P")"
rm_cfg; printf 'load_deadline: 2026-12-15\nload_mainline: 営業\nnightly_ci: h.yml\nauto_sync: on\n' > "$T/home/.claude/mode.yml"
chk tks-load-nohome "//h.yml/on" "$(fn "$P" -- harness_setting load_deadline "$P")/$(fn "$P" -- harness_setting load_mainline "$P")/$(fn "$P" -- harness_setting nightly_ci "$P")/$(fn "$P" -- harness_auto_sync "$P")"
rm_cfg
# 書く側: mode は settings.local.json (worktree なら本体の checkout の)・ほかは settings.json。許さない値は rc 2・ほかのキーと mode.yml の行は触らない
printf '{"permissions":{"deny":["X"]},"env":{"OTHER":"1"}}\n' > "$P/.claude/settings.local.json"; printf 'mode: normal\n' > "$P/.claude/mode.yml"
p1="$(fn "$P" -- harness_settings_set mode loop "$P")"
chk tks-set-mode "$P/.claude/settings.local.json/loop/X/1/mode: normal" "$p1/$(fn "$P" -- harness_mode "$P")/$(python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["permissions"]["deny"][0],d["env"]["OTHER"],sep="/")' "$P/.claude/settings.local.json")/$(grep '^mode:' "$P/.claude/mode.yml")" 
rm_cfg
p1="$(fn "$T/PW" -- harness_settings_set mode loop "$T/PW")"
chk tks-set-mode-main "$P/.claude/settings.local.json/loop/0" "$p1/$(fn "$P" -- harness_mode "$P")/$(ls "$T/PW/.claude/settings.local.json" 2>/dev/null | grep -c .)"
chk tks-set-mode-path "$P/.claude/settings.local.json" "$(fn "$T/PW" -- harness_mode_write_file "$T/PW")"
rm_cfg
p1="$(fn "$P" -- harness_settings_set auto_sync on "$P")"
chk tks-set-auto-sync "$P/.claude/settings.json/on" "$p1/$(fn "$P" -- harness_auto_sync "$P")"
fn "$P" -- harness_settings_set project 7 "$P" >/dev/null; fn "$P" -- harness_settings_set repo o/r.x-y_z "$P" >/dev/null
chk tks-set-project-repo "7/o/r.x-y_z" "$(fn "$P" -- harness_setting project "$P")/$(fn "$P" -- harness_setting repo "$P")"
bad=""
for kv in "mode weird" "mode " "auto_sync yes" "project 0" "project 07" "project abc" "project -1" "project 1.5" "repo a" "repo a/b/c" "repo a/b?c" "repo /b" "repo a/" "load_deadline 2026-12-15" "zzz x"; do
  fn "$P" -- harness_settings_set ${kv} "$P" >/dev/null 2>&1; [ "$?" -eq 2 ] || bad="$bad [$kv]"
done
chk tks-set-bad "" "$bad"
chk tks-set-bad-nowrite "7/o/r.x-y_z" "$(fn "$P" -- harness_setting project "$P")/$(fn "$P" -- harness_setting repo "$P")"
# --- TKP (4.7.0): 設定 pr (PR の形)。設定なし・feature・design-and-feature・未知・台帳の形の 5 通りと、書く側の受け付けと拒否 ---
rm_cfg
chk tkp-pr-none "feature" "$(fn "$P" -- harness_pr_form "$P")"
J TKM_HARNESS_PR feature > "$P/.claude/settings.json"
chk tkp-pr-feature "feature" "$(fn "$P" -- harness_pr_form "$P")"
printf '{"env":{"TKM_HARNESS_PR":"design-and-feature","TKM_HARNESS_TASKS":"github-project"}}\n' > "$P/.claude/settings.json"
chk tkp-pr-design "design-and-feature" "$(fn "$P" -- harness_pr_form "$P")"
chk tkp-pr-hc "feature" "$(fn "$P" HC_PR=feature -- harness_pr_form "$P")"
chk tkp-pr-env "feature" "$(fn "$P" TKM_HARNESS_PR=feature -- harness_pr_form "$P")"
J TKM_HARNESS_PR weird > "$P/.claude/settings.json"
chk tkp-pr-unknown "feature" "$(fn "$P" -- harness_pr_form "$P")"
printf '{"env":{"TKM_HARNESS_PR":"design-and-feature","TKM_HARNESS_TASKS":"ledger"}}\n' > "$P/.claude/settings.json"
chk tkp-pr-ledger "feature" "$(fn "$P" -- harness_pr_form "$P")"
printf '{"env":{"TKM_HARNESS_PR":"design-and-feature"}}\n' > "$P/.claude/settings.json"
chk tkp-pr-unset "feature" "$(fn "$P" -- harness_pr_form "$P")"
rm_cfg
fn "$P" -- harness_settings_set pr design-and-feature "$P" >/dev/null 2>&1; rc1=$?
chk tkp-set-pr "0/design-and-feature" "$rc1/$(fn "$P" -- harness_setting pr "$P")"
fn "$P" -- harness_settings_set pr feature "$P" >/dev/null 2>&1
chk tkp-set-pr-feature "feature" "$(fn "$P" -- harness_setting pr "$P")"
chk tkp-set-pr-bad "2/2/feature" "$(fn "$P" -- harness_settings_set pr weird "$P" >/dev/null 2>&1; echo $?)/$(fn "$P" -- harness_settings_set pr "" "$P" >/dev/null 2>&1; echo $?)/$(fn "$P" -- harness_setting pr "$P")"
# --- TKP (4.7.0): 設定 tl (TL の GitHub の login)。設定なし・settings の file・一時の上書き・環境変数と、書く側の受け付けと拒否 ---
rm_cfg
chk tkp-tl-none "" "$(fn "$P" -- harness_tl "$P")"
J TKM_HARNESS_TL tech-lead > "$P/.claude/settings.json"
chk tkp-tl-file "tech-lead" "$(fn "$P" -- harness_tl "$P")"
chk tkp-tl-hc "other-tl" "$(fn "$P" HC_TL=other-tl -- harness_tl "$P")"
chk tkp-tl-env "tech-lead" "$(fn "$P" TKM_HARNESS_TL=env-tl -- harness_tl "$P")"   # tl は project・repo と同じく file が先（会話のリポの環境変数を持ち込まない）
rm_cfg
fn "$P" -- harness_settings_set tl Tech-Lead-1 "$P" >/dev/null 2>&1; rc1=$?
chk tkp-set-tl "0/Tech-Lead-1" "$rc1/$(fn "$P" -- harness_tl "$P")"
bad=""
for v in "" "a b" "-lead" "lead_x" "a/b" "$(printf 'a%.0s' $(seq 1 40))"; do
  fn "$P" -- harness_settings_set tl "$v" "$P" >/dev/null 2>&1; [ "$?" -eq 2 ] || bad="$bad [$v]"
done
chk tkp-set-tl-bad "" "$bad"
chk tkp-set-tl-nowrite "Tech-Lead-1" "$(fn "$P" -- harness_tl "$P")"
rm_cfg
rm_cfg
# 移行: mode.yml の mode・auto_sync・load_*・nightly_ci を settings へ写す (mode は settings.local.json・ほかは settings.json)。写し先に値が在れば写さない。mode.yml の行は消さない
printf 'mode: loop\nauto_sync: on\nload_deadline: 2026-12-15\nload_deadline_label: 期限\nload_mainline: 営業\nload_mainline_label: 本線\nnightly_ci: ci.yml\n' > "$P/.claude/mode.yml"
chk tks-yml-only "mode auto_sync load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci" "$(fn "$P" -- harness_setting_from_yml_only "$P")"
chk tks-yml-only-env "auto_sync load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci" "$(fn "$P" TKM_HARNESS_MODE=loop -- harness_setting_from_yml_only "$P")"
chk tks-yml-only-hc "mode load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci" "$(fn "$P" HC_AUTO_SYNC=off -- harness_setting_from_yml_only "$P")"
mo2="$(fn "$P" -- harness_settings_migrate "$P")"
chk tks-migrate-lines "7" "$(printf '%s\n' "$mo2" | grep -c .)"
chk tks-migrate-split "loop/-/-" "$(python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["env"];print(e.get("TKM_HARNESS_MODE"),e.get("TKM_HARNESS_AUTO_SYNC","-"),e.get("TKM_HARNESS_NIGHTLY_CI","-"),sep="/")' "$P/.claude/settings.local.json" 2>/dev/null)"
chk tks-migrate-json "on/ci.yml/2026-12-15/期限/営業/本線/-" "$(python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["env"];print(e["TKM_HARNESS_AUTO_SYNC"],e["TKM_HARNESS_NIGHTLY_CI"],e["TKM_HARNESS_LOAD_DEADLINE"],e["TKM_HARNESS_LOAD_DEADLINE_LABEL"],e["TKM_HARNESS_LOAD_MAINLINE"],e["TKM_HARNESS_LOAD_MAINLINE_LABEL"],e.get("TKM_HARNESS_MODE","-"),sep="/")' "$P/.claude/settings.json" 2>/dev/null)"
chk tks-migrate-keep-yml "7" "$(grep -c : "$P/.claude/mode.yml")"
chk tks-migrate-idempotent "0" "$(fn "$P" -- harness_settings_migrate "$P" | grep -c .)"
chk tks-yml-only-gone "" "$(fn "$P" -- harness_setting_from_yml_only "$P")"
# 写し先に値が在れば写さない (settings の値のまま。言う 1 行は出る)
rm_cfg
printf 'mode: loop\nauto_sync: on\n' > "$P/.claude/mode.yml"; J TKM_HARNESS_MODE normal > "$P/.claude/settings.local.json"; J TKM_HARNESS_AUTO_SYNC off > "$P/.claude/settings.json"
fn "$P" -- harness_settings_migrate "$P" >/dev/null
chk tks-migrate-existing "normal/off" "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"]["TKM_HARNESS_MODE"])' "$P/.claude/settings.local.json")/$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"]["TKM_HARNESS_AUTO_SYNC"])' "$P/.claude/settings.json")"
# worktree の会話から移すと、mode は本体の checkout の settings.local.json に入る
rm_cfg; printf 'mode: loop\n' > "$T/PW/.claude/mode.yml"
fn "$T/PW" -- harness_settings_migrate "$T/PW" >/dev/null
chk tks-migrate-main "loop/0" "$(fn "$P" -- harness_mode "$P")/$(ls "$T/PW/.claude/settings.local.json" 2>/dev/null | grep -c .)"
rm -f "$T/PW/.claude/mode.yml"
# 開始時の移行の案内は mode・auto_sync も言い、mode は settings.local.json・ほかは settings.json と案内する
rm_cfg; printf 'mode: loop\nauto_sync: on\n' > "$P/.claude/mode.yml"
o="$(ss)"
case "$o" in *'mode・auto_sync'*'settings.local.json'*'settings.json'*) echo "ok   tks-notice" ;; *) echo "FAIL tks-notice mode.yml にだけ在る mode・auto_sync の移行の 1 行が出ない: $o"; fail=1 ;; esac
rm_cfg
# ホームの ~/.claude/mode.yml にだけ在る値は移せない (移行はプロジェクトの mode.yml だけを読む) ので、消せない案内を毎回出さない
printf 'mode: loop\nauto_sync: on\n' > "$T/home/.claude/mode.yml"
chk tks-yml-only-home "" "$(fn "$P" -- harness_setting_from_yml_only "$P")"
o="$(ss)"
case "$o" in *'mode.yml にだけある設定'*) echo "FAIL tks-notice-home ホームの mode.yml だけで移行の 1 行が出る: $o" ; fail=1 ;; *) echo "ok   tks-notice-home" ;; esac
# (c) ホームにだけ mode: loop → migrate はプロジェクトへ写さない
fn "$P" -- harness_settings_migrate "$P" >/dev/null
chk tks-migrate-home "0" "$(ls "$P/.claude/settings.local.json" "$P/.claude/settings.json" 2>/dev/null | grep -c .)"
rm_cfg
# (b) 知らない値 (mode: weird) は settings.local.json に書かない
printf 'mode: weird\n' > "$P/.claude/mode.yml"
mo3="$(fn "$P" -- harness_settings_migrate "$P")"
chk tks-migrate-weird "0" "$(ls "$P/.claude/settings.local.json" 2>/dev/null | grep -c .)"
case "$mo3" in *'weird は知らない値'*) echo "ok   tks-migrate-weird-say" ;; *) echo "FAIL tks-migrate-weird-say 知らない値だと言わない: $mo3"; fail=1 ;; esac
rm_cfg
# zsh (Claude Code の Bash ツール) で source して打つ。local path (PATH と結び付く)・${!名前} (bash だけ) が無い
if [ -x /bin/zsh ]; then
  ze="$T/zerr"
  zr() { # zr <env...> -- <関数と引数> -> zsh で source して打った出力 (stderr は $ze へ)
    local e=(); while [ "$1" != "--" ]; do e+=("$1"); shift; done; shift
    run_in "$P" "${e[@]}" /bin/zsh -c '. "$0/scripts/tasks-path.sh"; "$@"' "$S" "$@" 2>"$ze"
  }
  zo="$(zr HC_MODE=normal TKM_HARNESS_MODE=loop -- harness_mode "$P")"
  chk tks-zsh-mode "normal/0" "$zo/$(wc -c < "$ze" | tr -d ' ')"
  J TKM_HARNESS_PROJECT 7 > "$P/.claude/settings.json"
  zo="$(zr TKM_HARNESS_MODE=loop -- harness_setting mode "$P")/$(zr -- harness_setting project "$P")"
  chk tks-zsh-setting "loop/7/0" "$zo/$(wc -c < "$ze" | tr -d ' ')"
  rm_cfg; printf 'mode: loop\nauto_sync: on\n' > "$P/.claude/mode.yml"
  zr -- harness_settings_migrate "$P" >/dev/null
  chk tks-zsh-migrate "loop/on/0" "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"]["TKM_HARNESS_MODE"])' "$P/.claude/settings.local.json" 2>/dev/null)/$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"]["TKM_HARNESS_AUTO_SYNC"])' "$P/.claude/settings.json" 2>/dev/null)/$(wc -c < "$ze" | tr -d ' ')"
  rm_cfg
  # /config の 1・7-b・8 が zsh で打つ harness_settings_set（local path を足すと zsh では PATH が空になり書けない）
  zo="$(zr -- harness_settings_set worktree warn "$P")"; zrc=$?
  zo2="$(zr -- harness_settings_set mode loop "$P")"; zrc2=$?
  chk tks-zsh-set "0/0/1/1/0" "$zrc/$zrc2/$(grep -c '"TKM_HARNESS_WORKTREE": "warn"' "$P/.claude/settings.json" 2>/dev/null)/$(grep -c '"TKM_HARNESS_MODE": "loop"' "$P/.claude/settings.local.json" 2>/dev/null)/$(wc -c < "$ze" | tr -d ' ')"
  rm_cfg
fi

# /config の 1（mode）の塊（commands/config.md）は、画面下の写しが新しい・古い・無いのどれでも exit 0 で終わる
# （最後の行が && の連鎖の偽で終わると、書けているのに Bash ツールが失敗と返す）。塊は config.md から取り出して回す
python3 -I - "$ROOT_T/commands/config.md" > "$T/cfg-mode-block.sh" <<'PYX'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"### 1\. mode.*?```bash\n(.*?)```", s, re.S)
print(m.group(1) if m else "exit 99")
PYX
mkdir -p "$T/cfgd-new" "$T/cfgd-old" "$T/cfgd-none"
cp "$S/scripts/tasks-path.sh" "$T/cfgd-new/tasks-path.sh"; grep -v '_harness_item_up' "$S/scripts/tasks-path.sh" > "$T/cfgd-old/tasks-path.sh"
cfg_block() { # cfg_block <写しを置いた dir> <shell> -> exit code と出力の行数
  local out rc; rm -f "$P/.claude/settings.local.json"
  out="$(run_in "$P" CLAUDE_PLUGIN_ROOT="$S" HARNESS_RULES_DIR="$1/rules" TKM_HARNESS_MODE= "$2" -c 'eval "$(cat "$0")"' "$T/cfg-mode-block.sh" 2>&1)"; rc=$?
  printf '%s/%s' "$rc" "$(printf '%s\n' "$out" | grep -c '古い値')"
}
rm_cfg
chk tks-config-exit "0/0 0/1 0/0" "$(cfg_block "$T/cfgd-new" bash) $(cfg_block "$T/cfgd-old" bash) $(cfg_block "$T/cfgd-none" bash)"
if [ -x /bin/zsh ]; then chk tks-config-exit-zsh "0/0 0/1 0/0" "$(cfg_block "$T/cfgd-new" /bin/zsh) $(cfg_block "$T/cfgd-old" /bin/zsh) $(cfg_block "$T/cfgd-none" /bin/zsh)"; fi
rm_cfg

# --- 雛形 ---
chk hm-template "0/1" "$(grep -cE '^(tasks|worktree|notify):' "$ROOT_T/templates/mode.yml" 2>/dev/null || true)/$([ "$(grep -c 'TKM_HARNESS_TASKS' "$ROOT_T/templates/mode.yml")" -ge 1 ] && echo 1 || echo 0)"
exit $fail
R6HM
  ( cd "$s" && ROOT_T="$s" env -u CLAUDE_PROJECT_DIR -u ORCA_WORKTREE_ID -u CLAUDECODE bash hm-test.sh "$s" 2>&1 | grep '^FAIL' )
  rm -rf "$s"
}

# r6_state_checks [<rel> <sed>] -> /state の索引（<控え>/index.md・scripts/state-index.sh）と、開始時の「前回の続き」(4.6.0)
#   state-append      1 回分を「## 日付 時刻」の見出しつきで足す。索引も dir も無ければ作る（bash・zsh）
#   state-append-only 2 回目は、それまでの中身（手で足した行も）を 1 バイトも変えずに末尾へ足す
#   state-secret      鍵の形（ghp_・github_pat_・xox・AKIA・sk- ほか）が本文にあれば 1 バイトも書かずに止め、値を出さない
#   state-secret-near 似ているだけの語（task-ledger・harness_ghp_line・desk-…・「ghp_ の形」）では止めない
#   state-secret-closed grep が動かない（exit 2）ときは、鍵が無いことにせず書かない側に倒す
#   state-body        空の本文・見出しの行（# と空白で始まる）を持つ本文は書かずに止める。#2205 で始まる行は止めない
#   state-tail        末尾の 3 回分（HARNESS_STATE_INDEX_TAIL）だけを古い順で出す・回数を渡せる・索引が無ければ空・dir が無ければ rc 2
#   state-start       開始時の「前回の続き」は、索引のほうが新しくても latest.md を指す
#   state-shared      作業ツリー（Orca の担当）から足しても本体の作業ツリーの 1 本に足し、どの作業ツリーの resume も同じ 1 本を読む
#   state-name        見出しに作業ツリーの名前（branch。無ければ dir の名前）を付ける
#   state-keep        作業ツリーを消しても、そこから足した回は索引に残る
#   state-pkg         自分の .claude を持つパッケージの控えは、本体の同じ位置に足す
#   state-size        上限（HARNESS_STATE_INDEX_MAX_BYTES）を超える本文は書かずに止める
#   state-parallel    2 つの作業ツリーから同時に足しても、頭書きは 1 つ・1 回分の行は混ざらない
# 鍵の値はここで組み立てる（本物の形の文字列をリポに置かない。GitHub の push の検査に当たらない）。
r6_state_checks() {
  local s R S o rc sh v k a36 k16
  s="$(mkt)"; r6_scratch "$s" "$@" || { echo "FAIL 壊す式が効かない: $1"; rm -rf "$s"; return; }
  R="$s/R"; S="$R/.claude/state"; mkdir -p "$R" "$s/home"
  # st_ap <shell> -> 標準入力の本文で harness_state_index_append "$S" を打つ（rc を返す。標準エラーは $s/err）
  st_ap() { "$1" -c '. "$0/scripts/state-index.sh"; harness_state_index_append "$1" >/dev/null' "$s" "$S" 2>"$s/err"; }
  # st_tl [回数] -> harness_state_index_tail "$S" [回数] の出力
  st_tl() { /bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_tail "$@"' "$s" "$S" "$@" 2>&1; }
  local b1='- AI が確認なしで本番の terraform apply を打てた穴をふさいだ
- 学び: 止める行を * で始めると grep の文字にも当たる
成果物:
- PR #2205 確認で止める設定を 38 行足した（取り込み済み）'
  for sh in /bin/bash /bin/zsh; do
    [ -x "$sh" ] || continue
    rm -rf "$R/.claude"
    printf '%s\n' "$b1" | st_ap "$sh"; rc=$?
    o="$(cat "$S/index.md" 2>/dev/null)"
    { [ "$rc" -eq 0 ] && [ "$(printf '%s\n' "$o" | grep -cE '^## [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$')" = 1 ] \
      && [ "$(printf '%s\n' "$o" | grep -A1 -E '^## ' | sed -n 2p)" = '- AI が確認なしで本番の terraform apply を打てた穴をふさいだ' ] \
      && printf '%s\n' "$o" | grep -qxF -- '- PR #2205 確認で止める設定を 38 行足した（取り込み済み）'; } \
      || echo "FAIL state-append (${sh}) 1 回分を見出しつきで足して索引を作らない rc=${rc} err=$(cat "$s/err") 索引=[${o}]"
  done
  # 追記のみ: 手で足した行も含めて、それまでの中身が新しい中身の頭に 1 バイトも変わらず残る
  printf '手で足した行\n' >> "$S/index.md"; cp "$S/index.md" "$s/before.md"
  printf -- '- 2 回目のしたこと\n成果物: なし\n' | st_ap /bin/bash; rc=$?
  { [ "$rc" -eq 0 ] && head -c "$(wc -c < "$s/before.md" | tr -d ' ')" "$S/index.md" | cmp -s - "$s/before.md" \
    && [ "$(grep -c '^## ' "$S/index.md")" = 2 ] && tail -n 2 "$S/index.md" | grep -qF '2 回目のしたこと'; } \
    || echo "FAIL state-append-only 2 回目でそれまでの中身を変えたか、末尾に足さない rc=${rc} 索引=[$(cat "$S/index.md")]"
  # 鍵の形: 書かずに止め（rc 2・索引が 1 バイトも変わらない）、本文の何行目かを言い、値を出さない
  a36="$(printf 'a1B2c3D4e5%.0s' 1 2 3 4)"; k16="Q7W3E9R2T5Y8U4I6"
  cp "$S/index.md" "$s/before.md"
  for v in "ghp_${a36}" "gho_${a36}" "github_pat_11${a36}_${a36}" "xoxb-12345-${a36}" "AK""IA${k16}" "AS""IA${k16}" \
           "sk-ant-api03-${a36}" "token=sk-proj-${a36}" "AI""za${a36}" "-----BEGIN RSA PRIV""ATE KEY-----"; do
    printf -- '- 鍵を貼った\n- 学び: %s を貼ってしまった\n成果物: なし\n' "$v" | st_ap /bin/bash; rc=$?
    { [ "$rc" -eq 2 ] && cmp -s "$S/index.md" "$s/before.md" && ! grep -qF -- "$v" "$s/err" && grep -qF '2 行目' "$s/err"; } \
      || echo "FAIL state-secret 鍵の形（${v:0:6}…）で止めないか、書いたか、値か行を言わない rc=${rc} err=$(cut -c1-160 "$s/err")"
  done
  # 似ているだけの語では止めない（この機能そのものを書いた回の索引には「ghp_ の形」が出る）
  printf -- '- task-ledger と harness_ghp_line を直した（ghp_ の形・sk- の形・AKIA の形・xoxb- の形を止める検査を足した）\n- 学び: desk-top-abcdefghijklmnopqrstuvwxyz は語の一部\n成果物: なし\n' | st_ap /bin/bash; rc=$?
  [ "$rc" -eq 0 ] || echo "FAIL state-secret-near 似ているだけの語で止めた rc=${rc} err=$(cat "$s/err")"
  # grep が動かない（exit 2）ときは、鍵が無いことにせず書かない側に倒す
  mkdir -p "$s/fakebin"; cp "$S/index.md" "$s/before.md"
  printf '#!/bin/bash\ncase " $* " in *" -nE "*) exit 2 ;; esac\nexec /usr/bin/grep "$@"\n' > "$s/fakebin/grep"; chmod +x "$s/fakebin/grep"
  printf -- '- したこと\n成果物: なし\n' | env PATH="$s/fakebin:/usr/bin:/bin" /bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_append "$1" >/dev/null' "$s" "$S" 2>"$s/err"; rc=$?
  { [ "$rc" -eq 2 ] && cmp -s "$S/index.md" "$s/before.md" && grep -qF '検査できない' "$s/err"; } \
    || echo "FAIL state-secret-closed grep が動かないのに書いたか、検査できないと言わない rc=${rc} err=$(cat "$s/err")"
  # 本文の形: 空・見出しの行は書かずに止める。#2205 で始まる行（番号）は見出しではない
  cp "$S/index.md" "$s/before.md"
  printf '  \n\n' | st_ap /bin/bash; rc=$?
  { [ "$rc" -eq 2 ] && cmp -s "$S/index.md" "$s/before.md"; } || echo "FAIL state-body 空の本文で止めない rc=${rc}"
  printf -- '- したこと\n## 見出し\n' | st_ap /bin/bash; rc=$?
  { [ "$rc" -eq 2 ] && cmp -s "$S/index.md" "$s/before.md" && grep -qF '2 行目' "$s/err"; } || echo "FAIL state-body 見出しの行で止めない rc=${rc} err=$(cat "$s/err")"
  printf -- '#2205 を取り込んだ\n成果物: なし\n' | st_ap /bin/bash; rc=$?
  [ "$rc" -eq 0 ] || echo "FAIL state-body #2205 で始まる行を見出しとして止めた rc=${rc} err=$(cat "$s/err")"
  # 末尾の回数: 索引が無ければ空・既定は 3 回分を古い順・回数を渡せる
  rm -rf "$R/.claude"
  o="$(st_tl)"; [ -z "$o" ] || echo "FAIL state-tail 索引が無いのに何か出した: [${o}]"
  for k in 1 2 3 4 5; do printf -- '- 回 %s のしたこと\n成果物: なし\n' "$k" | st_ap /bin/bash; done
  o="$(st_tl)"
  { [ "$(printf '%s\n' "$o" | grep -c '^## ')" = 3 ] && [ "$(printf '%s\n' "$o" | sed -n 's/^- 回 \([0-9]\) .*/\1/p' | tr -d '\n')" = 345 ] \
    && [ "$(printf '%s\n' "$o" | head -n 1 | cut -c1-3)" = '## ' ]; } || echo "FAIL state-tail 末尾の 3 回分を古い順で出さない: [${o}]"
  o="$(st_tl 1)"
  { [ "$(printf '%s\n' "$o" | grep -c '^## ')" = 1 ] && printf '%s' "$o" | grep -qF '回 5 の'; } || echo "FAIL state-tail 回数 1 で末尾の 1 回分にならない: [${o}]"
  /bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_tail' "$s" >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 2 ] || echo "FAIL state-tail dir を渡さないのに黙って空を返した rc=${rc}"
  # 本体の作業ツリーの 1 本（テックリード 2026-12-01）: 作業ツリー（Orca の担当）で save しても、索引は本体の作業ツリーの
  # 同じ位置（<本体>/.claude/state/index.md）に足し、見出しに作業ツリーの名前を付ける。resume もそこを読む
  local M W1 W2 W3 I rc2 n
  M="$s/M"; W1="$s/W1"; W2="$s/W2"; W3="$s/W3"; I="$M/.claude/state/index.md"
  git init -q "$M" 2>/dev/null; git -C "$M" -c user.email=a@b -c user.name=a commit -q --allow-empty -m i 2>/dev/null
  for n in 1 2 3; do git -C "$M" worktree add -q "$s/W$n" -b "w$n" >/dev/null 2>&1; done
  # st_apd <控えの dir> -> 標準入力の本文で harness_state_index_append <dir> を打つ（標準出力は $s/out・標準エラーは $s/err）
  st_apd() { /bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_append "$1"' "$s" "$1" >"$s/out" 2>"$s/err"; }
  st_tld() { /bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_tail "$@"' "$s" "$@" 2>&1; }
  printf -- '- W1 でしたこと\n成果物: なし\n' | st_apd "$W1/.claude/state"; rc=$?
  printf -- '- W2 でしたこと\n成果物: なし\n' | st_apd "$W2/.claude/state"; rc2=$?
  { [ "$rc" -eq 0 ] && [ "$rc2" -eq 0 ] && [ -f "$I" ] && [ "$(grep -c '^## ' "$I")" = 2 ] && [ "$(cat "$s/out")" = "$I" ] \
    && [ ! -e "$W1/.claude/state/index.md" ] && [ ! -e "$W2/.claude/state/index.md" ]; } \
    || echo "FAIL state-shared 2 つの作業ツリーから続けて足すと、本体の 1 本に 2 回分にならない rc=${rc}/${rc2} out=$(cat "$s/out") err=$(cat "$s/err") W1=$(ls "$W1/.claude/state" 2>&1)"
  o="$(grep '^## ' "$I" 2>/dev/null | sed -E 's/^## [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} //' | tr '\n' ' ')"
  [ "$o" = "w1 w2 " ] || echo "FAIL state-name 見出しに作業ツリーの名前（branch）が古い順に付かない: [${o}]"
  for o in "$W2/.claude/state" "$M/.claude/state" "$W3/.claude/state"; do
    v="$(st_tld "$o")"
    { printf '%s' "$v" | grep -qF 'W1 でしたこと' && printf '%s' "$v" | grep -qF 'W2 でしたこと'; } \
      || echo "FAIL state-shared ${o#"$s"/} から読む末尾が本体の 1 本でない: [${v}]"
  done
  v="$(/bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_file "$1"' "$s" "$W3/.claude/state" 2>&1)"
  [ "$v" = "$I" ] || echo "FAIL state-shared 作業ツリーの控えから引いた索引の path が本体の 1 本でない: [${v}]"
  # 作業ツリーを消しても索引は残る
  git -C "$M" worktree remove --force "$W1" >/dev/null 2>&1
  { [ ! -d "$W1" ] && grep -qF 'W1 でしたこと' "$I" 2>/dev/null; } || echo "FAIL state-keep 作業ツリーを消したら W1 の回が索引から消えた（W1 が残っている: $([ -d "$W1" ] && echo yes || echo no)）"
  # branch の無い作業ツリー（detached）は dir の名前
  git -C "$W2" checkout -q --detach 2>/dev/null
  printf -- '- W2 を detached でしたこと\n成果物: なし\n' | st_apd "$W2/.claude/state"
  o="$(grep '^## ' "$I" 2>/dev/null | tail -n 1)"
  case "$o" in *' W2') ;; *) echo "FAIL state-name branch の無い作業ツリーで dir の名前が付かない: [${o}]" ;; esac
  # 自分の .claude を持つパッケージの控え（W3/pkg/.claude/state）は、本体の同じ位置（M/pkg/.claude/state）
  mkdir -p "$W3/pkg/.claude/state"
  printf -- '- pkg でしたこと\n成果物: なし\n' | st_apd "$W3/pkg/.claude/state"; rc=$?
  { [ "$rc" -eq 0 ] && grep -qF 'pkg でしたこと' "$M/pkg/.claude/state/index.md" 2>/dev/null && ! grep -qF 'pkg でしたこと' "$I"; } \
    || echo "FAIL state-pkg パッケージの控えが本体の同じ位置に足されない rc=${rc} out=$(cat "$s/out")"
  # 大きすぎる本文（長い中身は書かずに指す）は書かずに止める。1 回分を 1 回の書き込みに収めるための上限でもある
  cp "$I" "$s/before.md"
  { printf -- '- 長い\n'; for n in $(seq 1 120); do printf -- '- 調査の生の結果の行 %s をそのまま貼った\n' "$n"; done; } | st_apd "$W3/.claude/state"; rc=$?
  { [ "$rc" -eq 2 ] && cmp -s "$I" "$s/before.md" && grep -qF 'バイト' "$s/err"; } || echo "FAIL state-size 上限を超える本文を書いたか、止めた理由を言わない rc=${rc} err=$(cat "$s/err")"
  # 並行: 2 つの作業ツリーから 6 回分ずつ同時に足しても、頭書きは 1 つ・1 回分の行は混ざらない（索引が無い所から始める）。
  # 混ざるかは時の運なので 6 巡回す（行ごとに書き出す形〔printf の >>〕は 1 巡で 7 割ほど崩れ、6 巡で取りこぼすのは 0.1% 未満。
  # 1 回分を 1 回の書き込みにした形は 60 巡で一度も崩れていない）。崩れたらその巡で止める
  for k in 1 2 3 4 5 6; do
    rm -f "$I"
    for n in 1 2 3 4 5 6; do
      for o in W2 W3; do
        printf -- '- id-%s-%s 1 行目のしたこと\n- 学び: id-%s-%s 2 行目\n成果物: id-%s-%s 3 行目\n' "$o" "$n" "$o" "$n" "$o" "$n" \
          | /bin/bash -c '. "$0/scripts/state-index.sh"; harness_state_index_append "$1" >/dev/null' "$s" "$s/$o/.claude/state" 2>/dev/null &
      done
    done
    wait
    o="$(awk '/^## / { if (n && n != 3) bad = 1; n = 0; id = ""; e++; next }
              e && NF { n++; if (!match($0, /id-W[0-9]-[0-9]+/)) { bad = 1; next } x = substr($0, RSTART, RLENGTH); if (id == "") id = x; else if (x != id) bad = 1 }
              END { if (n != 3) bad = 1; print e + 0, bad + 0 }' "$I" 2>/dev/null)"
    { [ "$o" = "12 0" ] && [ "$(grep -c '^# 作業の索引' "$I" 2>/dev/null)" = 1 ] && [ "$(head -n 1 "$I" 2>/dev/null)" = '# 作業の索引' ]; } && continue
    echo "FAIL state-parallel ${k} 巡目に、同時に足すと回の数・行の並び・頭書きが崩れた (回の数 崩れ=${o}): $(head -c 600 "$I" 2>/dev/null)"
    break
  done
  # 開始時: 索引（save の最後に足すので latest.md より新しい）を「前回の続き」に出さない
  git init -q "$R" 2>/dev/null
  mkdir -p "$S"; printf '# session state — x\n' > "$S/latest.md"; touch -t 202001010000 "$S/latest.md"; touch "$S/index.md"
  o="$(cd "$R" && env -i HOME="$s/home" PATH=/usr/bin:/bin CLAUDE_PLUGIN_ROOT="$s" CLAUDE_PROJECT_DIR="$R" HARNESS_UPDATE_CHECK=off \
        bash "$s/hooks/session-start.sh" 2>&1 </dev/null)"
  printf '%s' "$o" | grep -qF '前回の続き: .claude/state/latest.md' || echo "FAIL state-start 索引が前回の続きに出た: ${o}"
  rm -rf "$s"
}

# r6_mutants <update|guard|notify|worktrees|hm|state> -> 直す前の形にする壊し方を「名前|相対 path|sed 式」で 1 行ずつ
r6_mutants() {
  case "$1" in
    update)
      cat <<'X'
A-worktree-row|scripts/tasks-path.sh|s/if g and common:/if False:/
A-no-row|scripts/tasks-path.sh|s/return g == common/return True/
C-coordinator-not-resume|hooks/session-start.sh|s/ | grep -v .^coordinator.//
D-statusline-root|scripts/statusline.sh|s/HIRAI_TASK_ROOT="\$root" //
E-subdir-tasks|scripts/tasks-path.sh|s/if \[ -e "\$cur\/.git" \]; then _HR_TOP/if false; then _HR_TOP/
E-subdir-first|scripts/tasks-path.sh|s/if \[ -z "\$_HR_FIRST" \] \&\& {/if false \&\& {/
E-subdir-first-mode|scripts/tasks-path.sh|s/^  \[ -z "\$pkg" \] || _HY_PKG=.*$/  :/
E-subdir-state|scripts/tasks-path.sh|s/for p in "\$d\/.claude\/state" "\$r\/.claude\/state"; do/for p in "$r\/.claude\/state"; do/
E-subdir-nomarker|scripts/tasks-path.sh|s/elif \[ -n "\$_HR_TOP" \]; then printf/elif false; then printf/
E-subdir-state-pkg|scripts/tasks-path.sh|s/^  r="\$(harness_root "\$d")"$/  r="$d"/
E-top-worktree|scripts/tasks-path.sh|s/worktree|notify|nightly_ci) pkg=""/zzz) pkg=""/
E-home-git|scripts/tasks-path.sh|s/^      _HR_TOP=""$/      :/
E-step0-line|commands/init.md|s/\[ "\$R" != "\$(builtin pwd -P)" \]/[ "$R" != "$(builtin pwd -P)" ] \&\& [ ! -d "$PWD\/.claude" ]/
E-step0-line|commands/update.md|s/\[ "\$R" != "\$(builtin pwd -P)" \]/[ "$R" != "$(builtin pwd -P)" ] \&\& [ ! -d "$PWD\/.claude" ]/
E-subdir-settings-only|scripts/tasks-path.sh|s/^  pkg="\$_HR_PKG"$/  pkg="$_HR_FIRST"/;s/^  \[ "\$top" = "\$pkg" \] || _HY_TOP=/  [ -n "$pkg" ] || _HY_TOP=/
E-package-fallback|scripts/tasks-path.sh|s/^  \[ "\$top" = "\$pkg" \] || _HY_TOP=/  [ -n "$pkg" ] || _HY_TOP=/
E-ledger-toplevel|scripts/tasks-path.sh|s/ "\$t\/docs\/tasks\/list.md" "\$t\/.claude\/tasks\/list.md"//
E-home-unset|scripts/tasks-path.sh|s/\[ -z "\$h" \] || h="\$(_harness_phys/h="$(_harness_phys/
E-chpwd|scripts/tasks-path.sh|s/CDPATH= builtin cd -- "\$1" >\/dev\/null 2>&1 \&\& builtin pwd -P/cd "$1" \&\& pwd/
E-home-symlink|scripts/tasks-path.sh|s/h="\$(_harness_phys "\$h" 2>\/dev\/null || printf .%s. "\$h")"; //
H-disabled-main-local|scripts/tasks-path.sh|s/ if main else \[\]) +/ if False else []) +/
F-suffix-update-check|scripts/update-check.sh|s/\.split("-", 1)\[0\]//
F-suffix-tasks-path|scripts/tasks-path.sh|s/\.split("-", 1)\[0\]//
G-auto-sync-two-repos|scripts/update-check.sh|s/harness_update_flag_key "\${2:-\${CLAUDE_PROJECT_DIR:-\$PWD}}"/harness_update_flag_key ""/
H-disabled-local|scripts/tasks-path.sh|s/if disabled() else \[x/if False else [x/
X
      ;;
    guard)
      cat <<'X'
guard-nested-under|scripts/orca-worktree.sh|/\*\/\.claude\/worktrees\/\*) return 0/d
guard-multiline-quote-then-heredoc|hooks/worktree-guard.sh|s/\(substr(buf, p + 1, 1) == "<"\)/\1 \&\& 0/
guard-case-differing-id|scripts/orca-worktree.sh|s/\[ "\$top" -ef "\$idpath" \]/[ "$top" = "$idpath" ]/
guard-arith-shift-nl|hooks/worktree-guard.sh|s/if (skip_arith()) { word = word "0"; inword = 1 }/{ word = word "0"; inword = 1 }/
guard-arith-in-dq|hooks/worktree-guard.sh|s/if (skip_arith()) { lastsub = ""; return }/if (1) { }/
guard-arith-command|hooks/worktree-guard.sh|s/{ st = p; if (!skip_arith()) p = st; end_seg() }/{ end_seg() }/
guard-commit-in-dq-subst|hooks/worktree-guard.sh|s/skip_subst(); emit_sub(lastsub) }/skip_subst() }/
guard-comment-apostrophe|hooks/worktree-guard.sh|/if (c == "#") {$/,/^      }$/d
guard-ansi-quote-escape|hooks/worktree-guard.sh|s/if (d == "\\\\") { p++; continue }/ /
guard-dash-C-base|hooks/worktree-guard.sh|s/\[ -n "\$cdl" \] \&\& \[ "\$dirset" -eq 0 \] \&\& dir="\$base"/:/
guard-arith-paren-subshell|hooks/worktree-guard.sh|/function skip_arith/,/^  }/s/^        else break$/        else { p++; return 1 }/
guard-for-arith|hooks/worktree-guard.sh|s/|until|for|then|do/|until|then|do/
guard-many-subst-slow|hooks/worktree-guard.sh|s/case "\$a" in \*commit\*) ;; \*) continue ;; esac//
guard-outer-gitignored|hooks/worktree-guard.sh|/^outer_ignored()/,/^}/s/^    cur="\$otop"$/    git -C "$otop" check-ignore -q -- "$rel" 2>\/dev\/null \&\& return 0; cur="$otop"/
guard-tmp-clone-commit|hooks/worktree-guard.sh|s/outer_ignored "\$top" \&\& return 0/:/
guard-tmp-clone-edit|hooks/worktree-guard.sh|s/outer_ignored "\$top" "\$rel" \&\& exit 0/:/
ctx-subdir-shows-block|scripts/orca-context.sh|s/rev-parse --show-toplevel/rev-parse --show-cdup/
ctx-tmp-clone-silent|scripts/orca-context.sh|s/ || { \[ "\$in_repo" -eq 1 \] \&\& outer_ignored "\$root"; }//
ctx-nonrepo-home-block|scripts/orca-context.sh|s/^in_repo=2$/in_repo=0/
guard-git-dir-env|hooks/worktree-guard.sh|/^unset GIT_DIR/d;s/while \[ "\$cur" != \/ \]; do/while :; do/;s/ \&\& \[ "\$otop" != "\$cur" \]//
guard-home-claude-symlink|hooks/worktree-guard.sh|s/^  h="\$(phys "\$h")"   # ~\/.claude が symlink のとき$/  :/
guard-home-claude-git-edit|hooks/worktree-guard.sh|s/under_home_claude "\$abs" \&\& exit 0/:/
guard-home-claude-git-commit|hooks/worktree-guard.sh|s/under_home_claude "\$(phys "\$dir")" \&\& return 0/:/
guard-home-git-edit|hooks/worktree-guard.sh|s/home_scope "\$top" \&\& exit 0/:/
guard-tmp-clone-worktree-edit|hooks/worktree-guard.sh|s/^    cur="\$otop"$/    return 1/
guard-early-edit|hooks/worktree-guard.sh|s/^    could_block "\$fdir" || exit 0$/    :/
guard-early-commit|hooks/worktree-guard.sh|s/ \*-C\*|\*git-dir\*|\*work-tree\*) ;; \*) exit 0 ;; esac/ *) ;; esac/
guard-early-dash-C-off|hooks/worktree-guard.sh|s/^  could_block "\$(phys "\$dir")" || return 0$/  :/
guard-early-env-off|hooks/worktree-guard.sh|s/^  \[ "\$HC_WORKTREE" = block \] || exit 0$/  :/
guard-early-env-newline|hooks/worktree-guard.sh|/^  HC_WORKTREE="\$(printf /d
guard-early-edit|hooks/worktree-guard.sh|s/case "\${l%%#\*}" in/case "$l" in/
guard-early-home-block|hooks/worktree-guard.sh|/^  may_block_dir "\${HOME:-/d
guard-early-env-block|hooks/worktree-guard.sh|/^  \[ "\${HC_WORKTREE:-}" = block \] \&\& return 0$/d
guard-early-ancestor|hooks/worktree-guard.sh|s/case "\$d" in \*\/\*) d="\${d%\/\*}" ;; \*) break ;; esac/break/
guard-early-project-dir|hooks/worktree-guard.sh|s/if could_block "\$(phys "\$cwd")" .*; then$/if could_block "$(phys "$cwd")"; then/
guard-early-other-repo|hooks/worktree-guard.sh|s/ \*-C\*|\*git-dir\*|\*work-tree\*) ;;/ *git-dir*|*work-tree*) ;;/
guard-early-git-dir|hooks/worktree-guard.sh|s/ \*-C\*|\*git-dir\*|\*work-tree\*) ;;/ *-C*|*work-tree*) ;;/
guard-early-work-tree|hooks/worktree-guard.sh|s/ \*-C\*|\*git-dir\*|\*work-tree\*) ;;/ *-C*|*git-dir*) ;;/
guard-early-quoted-flag|hooks/worktree-guard.sh|s/case "\$(printf .%s. "\$cmd" | LC_ALL=C tr -d .*)" in \*-C/case "$cmd" in *-C/
guard-early-root-edit|hooks/worktree-guard.sh|s/^    could_block "\$fdir" || exit 0$/    could_block "${fdir%\/*}" || exit 0/
guard-early-single-quote|hooks/worktree-guard.sh|s/tr -d '"\\047/tr -d '"/
guard-early-tab-flag|hooks/worktree-guard.sh|s/ in \*-C\*|/ in *" -C "*|/
guard-early-symlink-cwd|hooks/worktree-guard.sh|s/if could_block "\$(phys "\$cwd")"/if could_block "$cwd"/
guard-early-symlink-proj|hooks/worktree-guard.sh|s/"\$(phys "\${CLAUDE_PROJECT_DIR:-\$cwd}")"; then$/"${CLAUDE_PROJECT_DIR:-$cwd}"; then/
guard-early-mode-symlink|hooks/worktree-guard.sh|s/^  \[ -f "\$1" \] \&\& \[ -r "\$1" \] || return 1$/  [ -f "$1" ] \&\& [ -r "$1" ] \&\& [ ! -L "$1" ] || return 1/
guard-early-locale|hooks/worktree-guard.sh|s/| LC_ALL=C tr -d/| tr -d/
guard-early-symlink-dotdot|hooks/worktree-guard.sh|s/builtin cd -P -- "\$d"/builtin cd -- "$d"/
guard-early-mode-forms|hooks/worktree-guard.sh|s/ || \[ -n "\$l" \]; do/; do/
X
      ;;
    notify)
      cat <<'X'
notify-stale-coordinator|bin/hirai-notify|s/ -mmin "-\$COORDINATOR_TTL_MIN"//
notify-done-removes|bin/hirai-notify|/rm -f "\$coordinator_file"/d;/rm -f "\$croot_done/d
notify-nested-coordinator|bin/hirai-notify|s/for cdir in "\$PWD" "\${CLAUDE_PROJECT_DIR:-}"; do/for cdir in "$PWD"; do/
notify-nested-done-removes|bin/hirai-notify|/rm -f "\$coordinator_file"/d
notify-dashdash-summary|bin/hirai-notify|s/case "\$summary" in --\*) usage; exit 2 ;; esac/:/
notify-rest-none|bin/hirai-notify|s/worktree の残り: なし/worktree の残り: X/
notify-rest-no-upstream|bin/hirai-notify|s/rev-list --count HEAD --not --remotes=origin/rev-list --count @{u}..HEAD/
notify-rest-pushed-elsewhere|bin/hirai-notify|s/rev-list --count HEAD --not --remotes=origin/rev-list --count @{u}..HEAD/
notify-rest-untracked-normal|bin/hirai-notify|s/status --porcelain --untracked-files=all/status --porcelain/
notify-assign|hooks/notify-attention.sh|s/if (!safe_value(v)) exit/if (0) exit/
notify-rest-excludes-tmp|bin/hirai-notify|s# | grep -vE '[^']*'##
notify-cdpath-relative-file|bin/hirai-notify|s/CDPATH= builtin cd -- "\$(dirname "\$file")" >\/dev\/null 2>&1 \&\& builtin pwd -P/cd "$(dirname "$file")" \&\& pwd -P/
notify-python-isolated|bin/hirai-notify|s/python3 -I -c/python3 -c/
notify-home-coordinator|bin/hirai-notify|s/\[ ! -f "\$lib" \] || t=/false \&\& t=/
notify-task-id|bin/hirai-notify|s/--task-id "\$task" //
notify-task-id|bin/hirai-notify|s/worker-show --dispatch/worker-show --nope/
notify-task-python|bin/hirai-notify|s/^  \[ -n "\$pair" \] || pair=/  : || pair=/
notify-task-missing|bin/hirai-notify|s/^  task="\$(task_of_dispatch "\$dispatch")" || exit 1$/  task="$(task_of_dispatch "$dispatch" 2>\/dev\/null)" || task=task_unknown/
notify-task-missing|bin/hirai-notify|s/^  task="\$(task_of_dispatch "\$dispatch")" || exit 1$/  task="$(task_of_dispatch "$dispatch")" || true/
notify-task-id|bin/hirai-notify|s/worker-show --dispatch "\$1" --json/worker-show --dispatch "$1"/
notify-task-why|bin/hirai-notify|s/\.error\.message/.error.nope/;s/get("message")/get("nope")/
notify-task-limit-15|bin/hirai-notify|s/^TASK_LIMIT_SEC=15$/TASK_LIMIT_SEC=600/
notify-task-limit|bin/hirai-notify|s/\[ "\$SECONDS" -lt "\$end" \]/true/
notify-task-notool|bin/hirai-notify|s/jq も python3 も無い/答えが読めない/
notify-task-isolated|bin/hirai-notify|s/python3 -I -c/python3 -c/
notify-task-arg-stopped|bin/hirai-notify|s/ \&\& \[ -n "\$dispatch" \] \&\& \[ -z "\$task" \]; then/ \&\& [ -n "$dispatch" ] \&\& { [ -z "$task" ] || [ "$kind" = stopped ]; }; then/
notify-task-arg-env|bin/hirai-notify|s/^if \[ -n "\$arg_task" \] \&\& { \[ -z "\$dispatch" \]/if [ -n "$arg_task" ] \&\& { [ -z "$arg_dispatch" ]/
notify-waiting-no-lookup|bin/hirai-notify|s/^if { \[ "\$kind" = "done" \] || \[ "\$kind" = "stopped" \]; } \&\& \[ -n/if [ "$kind" != question ] \&\& [ -n/
notify-waiting-file|bin/hirai-notify|s/^wtype=escalation; \[ -z "\$to" \]/wtype=escalation; [ -z "$to" ] || [ -n "$coordinator_file" ]/
notify-waiting-env|bin/hirai-notify|s/^wtype=escalation; \[ -z "\$to" \]/wtype=escalation; { [ -z "$to" ] \&\& [ -z "${HIRAI_DISPATCH_ID:-}" ]; }/
notify-stopped-to|bin/hirai-notify|s/stopped)  args=(--type status/stopped)  args=(--type escalation/
notify-ctx-task-id|scripts/orca-context.sh|s/ も --task-id で渡す//
notify-task-arg|bin/hirai-notify|s/ \&\& \[ -n "\$dispatch" \] \&\& \[ -z "\$task" \]; then/ \&\& [ -n "$dispatch" ]; then/
notify-question-no-lookup|bin/hirai-notify|s/^if { \[ "\$kind" = "done" \] || \[ "\$kind" = "stopped" \]; } \&\& \[ -n/if [ -n/
notify-task-usage|bin/hirai-notify|s/^if \[ -n "\$arg_task" \] \&\& .*; then$/if false; then/
notify-task-jq|bin/hirai-notify|s/command -v jq >\/dev\/null 2>\&1 \&\& pair=/false \&\& pair=/
notify-task-nojq|bin/hirai-notify|s/^  \[ -n "\$pair" \] || pair=/  : || pair=/
notify-waiting-question|bin/hirai-notify|s/|| wtype=question$/|| wtype=escalation/
notify-waiting-escalation|bin/hirai-notify|s/^wtype=escalation; /wtype=question; /
X
      ;;
    hm)
      cat <<'X'
hm-env|scripts/tasks-path.sh|s/if \[ -z "\$v" \] \&\& \[ "\$first" = 0 \] \&\& \[ "\${3:-}" != "files" \]; then/if false; then/
hm-file|scripts/tasks-path.sh|s/^    v="\$(_harness_file_setting "\$item" "\$root")"$/    v=""/
hm-claudecode|scripts/tasks-path.sh|s/^  if \[ -z "\$v" \]; then   # Claude Code の中でも.*$/  if [ -z "$v" ] \&\& [ "${CLAUDECODE:-}" != "1" ]; then/
hm-nopython|scripts/tasks-path.sh|s/^  command -v python3 >\/dev\/null 2>\&1 || return 0$/  command -v python3 >\/dev\/null 2>\&1 || { printf zzz; return 0; }/
hm-migrate-keep-tasks|scripts/tasks-path.sh|s/^      tasks|notify)$/      zzz)/
hm-migrate-package|scripts/tasks-path.sh|s/if \[ "\$item" = tasks \] \&\& \[ -n "\$v" \] \&\& .*; then/if false; then/
hm-yml-only-package|scripts/tasks-path.sh|s/^    if \[ "\$item" = tasks \]; then   # パッケージの tasks:/    if false; then   # パッケージの tasks:/
hm-guard-linked-main|hooks/worktree-guard.sh|s/^      linked_main_blocks "\$d" \&\& return 0$/      :/
hm-orca-context|scripts/orca-context.sh|s/^if \[ -f "\$here\/tasks-path.sh" \]/if false \&\& [ -f "$here\/tasks-path.sh" ]/
hm-main-local|scripts/tasks-path.sh|s/^  \[ "\${common##\*\/}" = ".git" \] \&\& printf .*$/  :/
hm-file-home|scripts/tasks-path.sh|s/^  \[ "\${2:-}" = "nohome" \] || \[ -z "\${HOME:-}" \] || printf .*$/  :/
hm-hc|scripts/tasks-path.sh|s/^  \[ -z "\$hc" \] || v="\$(_harness_trim .*$/  :/
hm-yml|scripts/tasks-path.sh|s/\*) \[ -n "\$v" \] || v="\$(harness_yml_value "\$root" "\$item")" ;; esac/*) : ;; esac/
hm-unknown|scripts/tasks-path.sh|s/^    \*) printf 'off' ;;$/    *) printf 'block' ;;/
hm-guard-json|hooks/worktree-guard.sh|s/^  case "\$c" in \*TKM_HARNESS_WORKTREE\*block\*) return 0 ;; esac$/  :/
hm-guard-json-local|hooks/worktree-guard.sh|s/ || may_block_json "\$1\/.claude\/settings.local.json"//
hm-guard-envgate|hooks/worktree-guard.sh|s/^  \[ "\${TKM_HARNESS_WORKTREE:-}" = block \] \&\& return 0$/  :/
hm-guard-other-repo|hooks/worktree-guard.sh|s/\[ "\$(phys "\$conv")" = "\$(phys "\$1")" \] || files="files"/:/
hm-guard-fast|hooks/worktree-guard.sh|s/^  \[ "\${HC_WORKTREE:-}" = block \] \&\& return 0$/  return 0/
hm-notice|hooks/session-start.sh|s/if command -v harness_setting_from_yml_only >\/dev\/null 2>&1 \&\& \[ -n/if false \&\& [ -n/
hm-line-file|hooks/session-start.sh|s/^  cfg_worktree="\$(harness_worktree "\$root" 2>\/dev\/null || true)"$/  cfg_worktree="${HC_WORKTREE:-}"/
hm-set-keep|scripts/tasks-path.sh|s/^d\["env"\] = env$/d = {"env": env}/
hm-set-utf8|scripts/tasks-path.sh|s/ensure_ascii=False/ensure_ascii=True/
hm-set-broken|scripts/tasks-path.sh|s/^        d = json.loads(raw)$/        d = {}/
hm-set-local|scripts/tasks-path.sh|s/if \[ "\${4:-}" != "local" \]; then /if true; then /
hm-set-bad|scripts/tasks-path.sh|s/worktree) up=WORKTREE; case "\$val" in off|warn|block) ;; \*) return 2 ;; esac ;;/worktree) up=WORKTREE ;;/
hm-unset|scripts/tasks-path.sh|s/^  grep -Eq "\^\[\[:space:\]\]\*\${k}:" "\$f" 2>\/dev\/null || return 0$/  return 0/
hm-migrate-env|scripts/tasks-path.sh|s/^    if wrote_to="\$(harness_settings_set "\$item" "\$v" "\$top")"; then$/    if false; then/
hm-migrate-skip|scripts/tasks-path.sh|s/notify) up=NOTIFY; case "\$val" in off|orca) ;; \*) return 2 ;; esac ;;/notify) up=NOTIFY ;;/
hm-notify-bin|bin/hirai-notify|s/harness_notify "\$PWD"/harness_yml_value "$PWD" notify/
hm-template|templates/mode.yml|s/^# 機能の切り替え（tasks \/ worktree \/ notify） — このファイルには書かない$/tasks: ledger/
tks-set-mode-path|scripts/tasks-path.sh|s/^  printf '%s' "\${main:-\$top}\/.claude\/settings.local.json"$/  printf '%s' "$top\/.claude\/settings.json"/
tks-set-mode-main|scripts/tasks-path.sh|s/^  printf '%s' "\${main:-\$top}\/.claude\/settings.local.json"$/  printf '%s' "$top\/.claude\/settings.local.json"/
tks-mode-yml|scripts/tasks-path.sh|s/project|repo) ;; \*) \[ -n "\$v" \] || v=/project|repo|mode) ;; *) [ -n "$v" ] || v=/
tks-pr-no-yml|scripts/tasks-path.sh|s/case "\$item" in project|repo) ;; \*)/case "$item" in zzz) ;; *)/
tks-set-bad|scripts/tasks-path.sh|s/^    project) up=PROJECT; .*$/    project) up=PROJECT ;;/
tks-set-mode|scripts/tasks-path.sh|s/^    f="\$(harness_mode_write_file "\$root")"$/    f="$top\/.claude\/settings.json"/
tks-yml-only|scripts/tasks-path.sh|s/for item in mode auto_sync tasks worktree notify load_deadline/for item in tasks worktree notify load_deadline/
tks-load-nohome|scripts/tasks-path.sh|s/^  case "\${2:-}" in load_\*) _HY_HOME="" ;; esac.*$/  :/
tks-migrate-existing|scripts/tasks-path.sh|s/^  if \[ -n "\$cur" \]; then$/  if false; then/
tks-notice|hooks/session-start.sh|s/\$(harness_setting_from_yml_only "\$root" 2>\/dev\/null | sed .s\/ \/・\/g.)/zzz/
tks-4-other-repo|scripts/tasks-path.sh|s/_harness_item_file_first "\$item" || first=0/first=0/
tks-4-all-env-ignored|scripts/tasks-path.sh|s/project|repo|tl|load_deadline|load_deadline_label|load_mainline|load_mainline_label|nightly_ci) return 0/project|repo|tl|load_deadline|load_deadline_label|load_mainline|nightly_ci) return 0/
tks-4-lists-same|bin/hirai-task|s/^_FILE_FIRST_KEYS = ('project', 'repo', 'tl', 'load_deadline', /_FILE_FIRST_KEYS = ('project', 'repo', 'tl', /
tkp-tl-env|scripts/tasks-path.sh|s/project|repo|tl|load_deadline|load_deadline_label/project|repo|load_deadline|load_deadline_label/
tks-badtype-warn|scripts/tasks-path.sh|s/^        print("tkm-harness: " + n + .*$/        pass/
tks-yml-only-4env|scripts/tasks-path.sh|s/if _harness_item_file_first "\$item" \&\& command -v python3 >\/dev\/null 2>\&1; then :; else/if false; then :; else/
tks-mode-env-over-file|scripts/tasks-path.sh|s/_harness_item_file_first "\$item" || first=0/first=1/
tks-4-nopython-env|scripts/tasks-path.sh|s/ \&\& ! command -v python3 >\/dev\/null 2>\&1; then v=/ \&\& false; then v=/
tks-int-value|scripts/tasks-path.sh|s/not isinstance(v, (str, int))/not isinstance(v, str)/
tks-yml-only-home|scripts/tasks-path.sh|s/\[ -z "\$(_harness_yml_project_value "\$root" "\$item")" \] || out=/[ -z "$(harness_yml_value "$root" "$item")" ] || out=/
tks-notice-home|scripts/tasks-path.sh|s/\[ -z "\$(_harness_yml_project_value "\$root" "\$item")" \] || out=/[ -z "$(harness_yml_value "$root" "$item")" ] || out=/
tks-migrate-home|scripts/tasks-path.sh|s/^  \[ -n "\$v" \] || { \[ -z "\$_HY_TOP" \].*$/  [ -n "$v" ] || v="$(harness_yml_file_value "$_HY_HOME" "${2:-}")"/
tks-migrate-weird|scripts/tasks-path.sh|s/mode) case "\$v" in normal|loop) ;; \*) printf/mode) case "$v" in normal|loop|weird) ;; *) printf/
tks-yml-only|scripts/tasks-path.sh|s/notify load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci; do/notify load_deadline load_mainline_label nightly_ci; do/
tks-migrate-lines|scripts/tasks-path.sh|s/for item in mode auto_sync load_deadline load_deadline_label load_mainline load_mainline_label nightly_ci; do/for item in mode auto_sync load_deadline load_mainline_label nightly_ci; do/
tks-zsh-mode|scripts/tasks-path.sh|s/v="\$(_harness_trim "\$(_harness_getenv "\$hc")")"/v="$(_harness_trim "${!hc:-}")"/
tks-zsh-setting|scripts/tasks-path.sh|s/then v="\$(_harness_trim "\$(_harness_getenv "\$env")")"; fi$/then v="${!env}"; fi/
tks-zsh-migrate|scripts/tasks-path.sh|s/wrote_to/path/g
tks-zsh-set|scripts/tasks-path.sh|s/^  local item="\${1:-}" val="\${2:-}" root top up f$/  local item="${1:-}" val="${2:-}" root top up f path/
tks-config-exit|commands/config.md|/^D=/{s/; if \[ -f "\$D\/tasks-path.sh" \] \&\& ! grep -q '_harness_item_up' "\$D\/tasks-path.sh"; then echo /; [ -f "$D\/tasks-path.sh" ] \&\& ! grep -q '_harness_item_up' "$D\/tasks-path.sh" \&\& echo /;s/; fi$//;}
X
      ;;
    worktrees)
      cat <<'X'
wt-dirty|bin/hirai-worktrees|s/conds\["clean"\] = not dirty/conds["clean"] = True/
wt-term|bin/hirai-worktrees|s/conds\["terminal"\] = n == 0/conds["terminal"] = True/
wt-truncated|bin/hirai-worktrees|s/if data.get("truncated") is True or res.get("truncated") is True:/if False:/
wt-outer|bin/hirai-worktrees|s/conds\["no_nested"\] = not nested/conds["no_nested"] = True/
wt-inner2|bin/hirai-worktrees|s/conds\["outer_idle"\] = not outer_used/conds["outer_idle"] = True/
wt-det|bin/hirai-worktrees|s/conds\["branch"\] = bool(row\["branch"\])/conds["branch"] = True/
wt-fresh|bin/hirai-worktrees|s/conds\["pushed"\] = g is True/conds["pushed"] = True/
wt-unmerged|bin/hirai-worktrees|s/conds\["merged"\] = g is True/conds["merged"] = True/
wt-proc|bin/hirai-worktrees|s/conds\["process"\] = n == 0/conds["process"] = True/
wt-prx|bin/hirai-worktrees|s/(p.get("head") or {}).get("sha") == head/True/
wt-evac|bin/hirai-worktrees|s/if base in REGENERABLE_DIRS or is_regenerable_file(base):/if False:/
wt-text-owner|bin/hirai-worktrees|s/^OWNER_NOTE = .*/OWNER_NOTE = "X"/
wt-notify-note|bin/hirai-notify|s/消してよい worktree:/X:/
wt-notify-note|bin/hirai-notify|s/env -u HIRAI_WORKTREES_NO_GH python3/env HIRAI_WORKTREES_NO_GH=1 python3/
wt-notify-limit-15|bin/hirai-notify|s/^NOTE_LIMIT_SEC=15$/NOTE_LIMIT_SEC=600/
wt-notify-limit|bin/hirai-notify|s/timeout=int(sys.argv\[2\])/timeout=None/
wt-gh-cheap|bin/hirai-worktrees|s/^    cheap_ok = all(.*$/    cheap_ok = True/
wt-track|bin/hirai-worktrees|s/if has_up and default is not None and up.strip() == default:/if False:/
wt-jp|bin/hirai-worktrees|s/"--ignored", "-z",/"--ignored",/
wt-outb|bin/hirai-worktrees|s/if d not in WALK_SKIP_DIRS and/if d not in REGENERABLE_DIRS and/
wt-unt|bin/hirai-worktrees|s/"-c", "status.showUntrackedFiles=normal", //;s/"--untracked-files=normal"//
wt-own|bin/hirai-worktrees|s/ or real(wt) in own_wts:/:/
watch-wait-exit|bin/hirai-watch|s/sys.exit(1 if stalled else 3 if waiting else 0)/sys.exit(1 if stalled else 0)/
watch-stall-priority|bin/hirai-watch|s/sys.exit(1 if stalled else 3 if waiting else 0)/sys.exit(3 if waiting else 1 if stalled else 0)/
watch-ask-command|bin/hirai-watch|s/orca\\s+orchestration\\s+send\\b.\*--type\\s+question|/NOPE|/
watch-plain-end-turn|bin/hirai-watch|s/and ended_turn(conv) and asks_for_answer(conv)/and ended_turn(conv)/
watch-wait-hours|bin/hirai-watch|s/age >= wait_hours \* 60/age >= 0/
X
      ;;
    state)
      cat <<'X'
state-append|scripts/state-index.sh|s/"## \$(date/"$(date/
state-append-only|scripts/state-index.sh|s/command cat "\$tmp" >> "\$f"/command cat "$tmp" > "$f"/
state-secret|scripts/state-index.sh|s/if hits="\$(printf/if false \&\& hits="$(printf/
state-secret|scripts/state-index.sh|s/'(AKIA|ASIA)\[0-9A-Z\]{16}'/'(AKIA)[0-9A-Z]{16}'/
state-secret-near|scripts/state-index.sh|s/'(^|\[^A-Za-z0-9_-\])sk-/'sk-/
state-secret-closed|scripts/state-index.sh|s/^      \*) printf .*$/      *) ;;/
state-tail|scripts/state-index.sh|s/^  if \[ -z "\${1:-}" \]; then echo/  if false; then echo/
state-secret-near|scripts/state-index.sh|s/'gh\[pousr\]_\[A-Za-z0-9\]{20,}'/'gh[pousr]_'/
state-body|scripts/state-index.sh|s/^  if ! printf '%s' "\$body" | LC_ALL=C command grep -q/  if false \&\& printf '%s' "$body" | LC_ALL=C command grep -q/
state-body|scripts/state-index.sh|s/^  if \[ -n "\$heading_at" \]; then$/  if false; then/
state-body|scripts/state-index.sh|s/'^#{1,6}(\[\[:space:\]\]|\$)'/'^#'/
state-tail|scripts/state-index.sh|s/i > 0 && i > c - n/i > 0/
state-tail|scripts/state-index.sh|s/^HARNESS_STATE_INDEX_TAIL=3$/HARNESS_STATE_INDEX_TAIL=4/
state-start|hooks/session-start.sh|s/ | grep -vx 'index\\.md'//
state-shared|scripts/state-index.sh|s/main="\${common%\/.git}"/main=""/
state-keep|scripts/state-index.sh|s/main="\${common%\/.git}"/main=""/
state-name|scripts/state-index.sh|s/\${name:+ \$name}//
state-name|scripts/state-index.sh|s/command git symbolic-ref -q --short HEAD/command git rev-parse --abbrev-ref HEAD/
state-pkg|scripts/state-index.sh|s/\${e#"\$top"}\$suf/\/.claude\/state/
state-size|scripts/state-index.sh|s/^HARNESS_STATE_INDEX_MAX_BYTES=3000$/HARNESS_STATE_INDEX_MAX_BYTES=999999/
state-parallel|scripts/state-index.sh|s/^  if ! { printf '%s' "\$out" > "\$tmp" && command cat "\$tmp" >> "\$f"; }; then$/  if ! printf '%s' "$out" >> "$f"; then/
X
      ;;
  esac
}

# r6_skip_reason <壊し方の名前> -> この機械では確かめようがない理由 (無ければ空)
# 数で見る: `locale -a | grep -q` は、pipefail の下で locale -a が SIGPIPE (141) で落ち、locale が在っても「無い」になる
r6_skip_reason() {
  case "$1" in
    # jq の道の壊し方は、jq の無い機械では確かめようがない (python3 の道だけが動く)
    notify-task-jq) command -v jq >/dev/null 2>&1 || echo "jq が無い" ;;
    # locale の壊し方は、その locale の無い機械では確かめようがない
    guard-early-locale) [ "$(locale -a 2>/dev/null | grep -cxE 'ja_JP\.eucJP|zh_CN\.GB18030')" -gt 0 ] || echo "ja_JP.eucJP・zh_CN.GB18030 が無い" ;;
  esac
}

# r6_suite <update|guard|notify|worktrees|hm|state> -> 直した形で外れが 0 件、壊した複製で必ず FAIL が出ることを確かめ、問題を 1 行ずつ返す (無ければ空)
r6_suite() {
  local fn="r6_$1_checks" out tag rel ex why
  out="$($fn 2>&1)"; [ -z "$out" ] || printf '%s\n' "$out"
  # HARNESS_SMOKE_QUICK=1 は壊した複製の確かめを飛ばす（直した形の確かめは回す）。飛ばした本数は最後に 1 行出す
  if [ "${HARNESS_SMOKE_QUICK:-}" = 1 ]; then r6_mutants "$1" | grep -c . >> "$R6_SKIP_FILE"; return 0; fi
  while IFS='|' read -r tag rel ex; do
    [ -n "$tag" ] || continue
    why="$(r6_skip_reason "$tag")"
    if [ -n "$why" ]; then echo "SKIP 壊した複製 ${tag}（${why}）" >&2; continue; fi
    out="$($fn "$rel" "$ex" 2>&1)"
    r6_must_fail "$tag" "$out" || printf 'NOFAIL 壊した複製 (%s) で %s が FAIL しない (確かめが空振り): %s\n' "$rel" "$tag" "$(printf '%s' "$out" | head -1)"
  done < <(r6_mutants "$1")
}

# ---------- case 1: session-start.sh は対象ファイル不在でも exit 0 ----------
case_1() {
  local tmp out rc
  tmp="$(mkt)"; mkdir -p "$tmp/hooks"
  cp "$HOOKS/session-start.sh" "$tmp/hooks/" 2>/dev/null
  out="$(CLAUDE_PLUGIN_ROOT="$tmp" CLAUDE_PROJECT_DIR="$tmp" bash "$tmp/hooks/session-start.sh" 2>&1)"; rc=$?
  local lines; lines="$(printf '%s\n' "$out" | grep -c . || true)"
  rm -rf "$tmp"
  if [ "$rc" -ne 0 ]; then fail 1 "session-start exit 0 (対象ファイル不在)" "exit=$rc"; return; fi
  if [ "${lines:-0}" -lt 1 ]; then fail 1 "session-start は 1 行以上出力" "0 行 (無出力)"; return; fi
  if [ "${lines:-0}" -gt 5 ]; then fail 1 "session-start 出力 5 行以内" "${lines} 行"; return; fi
  if ! printf '%s\n' "$out" | grep -q '\[harness\]'; then
    fail 1 "session-start 出力に [harness] prefix" "prefix 不在: $out"; return
  fi

  # statusline.sh も同じ fail-open。空 stdin / 壊れた JSON / お知らせの控えが不在・空・壊れ、
  # いずれでも 2 行 + exit 0 を返し、2 行目の設定リンクは常時出る
  # (画面下部が消えたり行数が崩れたり、設定の入口が見えなくなったりしない)。
  local sl="$ROOT/scripts/statusline.sh" std sout src why
  if [ ! -f "$sl" ]; then fail 1 "statusline.sh が存在する" "$sl が無い"; return; fi
  std="$(mkt)"
  for src in '' '{"model":' 'zzz' '{"model":{"display_name":"X"},"context_window":{"used_percentage":12}}'; do
    sout="$(printf '%s' "$src" | TMPDIR="$std" NO_COLOR=1 CLAUDE_PROJECT_DIR="$std" \
          HARNESS_UPDATE_CHECK=on bash "$sl" 2>&1)"; rc=$?
    why="$(sl_shape "$sout")" || true
    if [ "$rc" -ne 0 ] || [ -n "$why" ]; then
      rm -rf "$std"
      fail 1 "statusline は常に 2 行 + 設定リンク常時 + exit 0" "入力[${src}] exit=${rc} ${why}"; return
    fi
  done
  # 色を落としても意味が読み取れる (NO_COLOR 指定時に制御文字を 1 つも出さない)
  sout="$(printf '{"model":{"display_name":"X"},"context_window":{"used_percentage":85}}' \
        | TMPDIR="$std" NO_COLOR=1 CLAUDE_PROJECT_DIR="$std" bash "$sl" 2>&1)"
  if printf '%s' "$sout" | grep -q $'\033'; then
    rm -rf "$std"; fail 1 "NO_COLOR で色を出さない" "制御文字が残っている"; return
  fi
  # 色ありでも行数と語は変わらない (色は補助であって情報を持たない)
  sout="$(printf '{"model":{"display_name":"X"},"context_window":{"used_percentage":85}}' \
        | TMPDIR="$std" CLAUDE_PROJECT_DIR="$std" bash "$sl" 2>&1)"; rc=$?
  if ! printf '%s' "$sout" | grep -q $'\033'; then
    rm -rf "$std"; fail 1 "色ありでは色を出す" "制御文字が無い"; return
  fi
  why="$(sl_shape "$(printf '%s' "$sout" | sed $'s/\033\\[[0-9;]*m//g')")" || true
  if [ "$rc" -ne 0 ] || [ -n "$why" ]; then
    rm -rf "$std"; fail 1 "色を落としても 2 行 + 設定リンク" "exit=${rc} ${why}"; return
  fi
  # 空の控え = 更新なし扱い (中身が消し損ねの空ファイルでも嘘の通知を出さない)
  # フラグの鍵は CLAUDE_PROJECT_DIR ($std) の cksum。
  local flag1; flag1="$(update_flag_path "$std" "$std")"
  mkdir -p "$(dirname "$flag1")" && : > "$flag1"
  sout="$(printf '{"context_window":{"used_percentage":12}}' \
        | TMPDIR="$std" NO_COLOR=1 CLAUDE_PROJECT_DIR="$std" HARNESS_UPDATE_CHECK=on bash "$sl" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ] || printf '%s' "$sout" | grep -q '更新あり'; then
    rm -rf "$std"; fail 1 "空の控えでは更新を知らせない" "exit=${rc}: $sout"; return
  fi
  # 壊れた控え + 壊れた JSON の同時発生でも 2 行 + exit 0
  printf '\001garbage\002' > "$flag1"
  sout="$(printf 'not json' | TMPDIR="$std" NO_COLOR=1 CLAUDE_PROJECT_DIR="$std" bash "$sl" 2>&1)"; rc=$?
  why="$(sl_shape "$sout")" || true
  rm -rf "$std"
  if [ "$rc" -ne 0 ] || [ -n "$why" ]; then
    fail 1 "壊れた控え + 壊れた JSON でも 2 行 + exit 0" "exit=${rc} ${why}"; return
  fi

  # 導入の残り (2 行目の末尾) と、notify: orca のときの Orca の道具への転送 (v4.5.0)。
  #   残り: GitHub の形のとき、控え (hirai-task onboarding が書く) を読むだけで「導入 残り N: 項目 → /tkm-harness:onboard」を出し、
  #         残りが無い・台帳の形・HC_STATUSLINE_NOTICE=off では出さない。どの場合も 2 行 + exit 0。
  #   転送: notify が orca で ~/.orca/agent-hooks/claude-statusline.sh が実行できるときだけ、受けた JSON をそのまま背景で渡す。
  #         off・道具なし・実行権なしでは渡さない。道具が遅い・失敗・大量に出力しても、この表示の 2 行・exit 0・速さは変わらない。
  local ob ob_h ob_r ob_f ob_out ob_bad="" ob_i ob_t0 ob_dt
  ob="$(mkt)"; ob_h="$ob/h"; ob_r="$ob/r"
  ob_f="$ob_h/.claude/plugins/data/tkm-harness-tkm-harness/onboard-ex-org-ex-repo.json"
  mkdir -p "$ob_r/.claude" "$ob_h/.orca/agent-hooks" "$(dirname "$ob_f")"
  git -C "$ob_r" init -q 2>/dev/null; git -C "$ob_r" remote add origin https://github.com/ex-org/ex-repo.git 2>/dev/null
  ob_settings() { printf '{"env":{"TKM_HARNESS_TASKS":"%s","TKM_HARNESS_NOTIFY":"%s"}}\n' "$1" "$2" > "$ob_r/.claude/settings.json"; }
  ob_default='{"rate_limits":{"five_hour":{"used_percentage":3}}}'
  ob_run() { printf '%s' "${OB_INPUT:-$ob_default}" \
      | env -i PATH="$PATH" HOME="$ob_h" NO_COLOR=1 CLAUDE_PROJECT_DIR="$ob_r" CLAUDE_PLUGIN_ROOT="$ROOT" "$@" bash "$sl" 2>&1; }
  printf '{\n  "remaining": "自動化・階層表示",\n  "remaining_count": 2\n}\n' > "$ob_f"
  ob_settings github-project off
  ob_out="$(ob_run)"; rc=$?
  [ "$rc" -eq 0 ] && [ -z "$(sl_shape "$ob_out")" ] && printf '%s' "$ob_out" | sed -n 2p | grep -qF '導入 残り 2: 自動化・階層表示 → /tkm-harness:onboard' \
    || ob_bad="$ob_bad [残りがあるのに出ない/2 行でない: $ob_out]"
  ob_out="$(ob_run HC_STATUSLINE_NOTICE=off)"
  printf '%s' "$ob_out" | grep -qF '導入 残り' && ob_bad="$ob_bad [HC_STATUSLINE_NOTICE=off でも出る]"
  ob_settings ledger off
  ob_out="$(ob_run)"
  printf '%s' "$ob_out" | grep -qF '導入 残り' && ob_bad="$ob_bad [台帳の形でも出る]"
  ob_settings github-project off
  printf '{\n  "remaining": "",\n  "remaining_count": 0\n}\n' > "$ob_f"
  ob_out="$(ob_run)"
  printf '%s' "$ob_out" | grep -qF '導入 残り' && ob_bad="$ob_bad [残りが空でも出る]"
  rm -f "$ob_f"
  ob_out="$(ob_run)"; rc=$?
  { [ "$rc" -eq 0 ] && [ -z "$(sl_shape "$ob_out")" ] && ! printf '%s' "$ob_out" | grep -qF '導入 残り'; } || ob_bad="$ob_bad [控えが無いとき 2 行・出さない・exit 0 にならない]"
  # 転送
  printf '#!/bin/sh\ncat > "%s/got.json"\n' "$ob" > "$ob_h/.orca/agent-hooks/claude-statusline.sh"; chmod +x "$ob_h/.orca/agent-hooks/claude-statusline.sh"
  ob_settings github-project orca
  ob_out="$(OB_INPUT='{"rate_limits":{"five_hour":{"used_percentage":7}},"x":"payload-1"}' ob_run)"; rc=$?
  for ob_i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$ob/got.json" ] && break; sleep 0.3; done
  { [ "$rc" -eq 0 ] && [ -z "$(sl_shape "$ob_out")" ]; } || ob_bad="$ob_bad [orca 転送時に 2 行 + exit 0 でない: $ob_out]"
  [ "$(cat "$ob/got.json" 2>/dev/null)" = '{"rate_limits":{"five_hour":{"used_percentage":7}},"x":"payload-1"}' ] || ob_bad="$ob_bad [notify: orca で受けた JSON が Orca の道具に届かない: $(cat "$ob/got.json" 2>/dev/null)]"
  rm -f "$ob/got.json"; ob_settings github-project off
  ob_out="$(ob_run)"; sleep 1
  [ ! -e "$ob/got.json" ] || ob_bad="$ob_bad [notify: off なのに転送した]"
  ob_settings github-project orca; chmod -x "$ob_h/.orca/agent-hooks/claude-statusline.sh"
  ob_out="$(ob_run)"; rc=$?; sleep 1
  { [ ! -e "$ob/got.json" ] && [ "$rc" -eq 0 ] && [ -z "$(sl_shape "$ob_out")" ]; } || ob_bad="$ob_bad [実行権が無い道具へ転送した/表示が崩れた]"
  rm -f "$ob_h/.orca/agent-hooks/claude-statusline.sh"
  ob_out="$(ob_run)"; rc=$?
  { [ "$rc" -eq 0 ] && [ -z "$(sl_shape "$ob_out")" ]; } || ob_bad="$ob_bad [Orca の道具が無いとき表示が崩れた]"
  # 遅い・失敗・大量出力の道具でも、表示は 2 行・exit 0 で速く返り (道具の sleep 4 を待たない)、出力を引き継がない
  printf '#!/bin/sh\nsleep 4\nyes noise | head -c 200000\nexit 3\n' > "$ob_h/.orca/agent-hooks/claude-statusline.sh"; chmod +x "$ob_h/.orca/agent-hooks/claude-statusline.sh"
  ob_t0="$(date +%s)"; ob_out="$(ob_run)"; rc=$?; ob_dt=$(( $(date +%s) - ob_t0 ))
  { [ "$rc" -eq 0 ] && [ -z "$(sl_shape "$ob_out")" ] && [ "$ob_dt" -lt 4 ] && ! grep -q noise <<<"$ob_out"; } \
    || ob_bad="$ob_bad [遅い・失敗・大量出力の道具で表示が待たされた/崩れた: ${ob_dt} 秒 exit=${rc}]"
  rm -rf "$ob"
  if [ -n "$ob_bad" ]; then fail 1 "statusline の導入の残りと notify: orca の転送" "$ob_bad"; return; fi

  # 進め方 (mode) の一致検査。セッション冒頭 (session-start.sh) と画面下部 (statusline.sh) が
  # 別々に mode.yml を探すと、片方だけホーム側を見て「冒頭は normal・下部は loop」と食い違う
  # (v1.0.0 の実害)。両者を scripts/tasks-path.sh の harness_mode 1 本に通したことを、
  # 置き場 4 通り (ホームのみ / プロジェクトのみ / 両方 / どちらも無し) で確かめる。
  # 期待値は「正式名（解説）」の表記 (v1.6.0) — 解説だけ / 正式名だけに戻すと FAIL する。
  local mw mhome mproj want got_s got_l where
  mw="$(mkt)"; mkdir -p "$mw/home/.claude" "$mw/proj/.claude" "$mw/plug"
  cp -R "$ROOT/scripts" "$mw/plug/" 2>/dev/null
  mkdir -p "$mw/plug/hooks" && cp "$HOOKS/session-start.sh" "$mw/plug/hooks/" 2>/dev/null
  # <ホーム側> <プロジェクト側> <期待する進め方> ("-" は mode.yml を置かない)
  while read -r mhome mproj want where; do
    [ -n "$mhome" ] || continue
    rm -f "$mw/home/.claude/mode.yml" "$mw/proj/.claude/mode.yml"
    [ "$mhome" = "-" ] || printf 'mode: %s\n' "$mhome" > "$mw/home/.claude/mode.yml"
    [ "$mproj" = "-" ] || printf 'mode: %s\n' "$mproj" > "$mw/proj/.claude/mode.yml"
    got_s="$(HOME="$mw/home" CLAUDE_PLUGIN_ROOT="$mw/plug" CLAUDE_PROJECT_DIR="$mw/proj" \
             bash "$mw/plug/hooks/session-start.sh" 2>/dev/null | sed -n '1s/.*進め方: \([^ ]*\).*/\1/p')"
    got_l="$(printf '%s' '{"context_window":{"used_percentage":12}}' \
             | HOME="$mw/home" NO_COLOR=1 TMPDIR="$mw/tmp" CLAUDE_PROJECT_DIR="$mw/proj" \
               bash "$mw/plug/scripts/statusline.sh" 2>/dev/null | sed -n 's/.*mode: \([^ |]*\).*/\1/p')"
    if [ "$got_s" != "$want" ] || [ "$got_l" != "$want" ]; then
      rm -rf "$mw"
      fail 1 "進め方は冒頭と画面下部で一致 (${where})" \
        "期待=${want} 冒頭=${got_s:-無} 画面下部=${got_l:-無}"; return
    fi
  done <<'EOF'
loop   -      loop（自動で進む）   ホームのみ
-      loop   loop（自動で進む）   プロジェクトのみ
normal loop   loop（自動で進む）   両方あればプロジェクト側
loop   normal normal（確認あり）   両方あればプロジェクト側
-      -      normal（確認あり）   どちらも無し
EOF
  # /config の mode の書き込み先 (TKS-R2.4): ホーム側に mode.yml が在っても、各自の .claude/settings.local.json (プロジェクト側) に書く。mode.yml は触らない
  rm -f "$mw/home/.claude/mode.yml" "$mw/proj/.claude/mode.yml"
  printf 'mode: normal\n' > "$mw/home/.claude/mode.yml"
  local wf
  wf="$(HOME="$mw/home" bash -c '. "$1/scripts/tasks-path.sh"; harness_mode_write_file "$2"' _ "$mw/plug" "$mw/proj" 2>/dev/null)"
  if [ "$wf" != "$mw/proj/.claude/settings.local.json" ]; then
    rm -rf "$mw"; fail 1 "/config は mode を settings.local.json に書く" "書き込み先=${wf:-無} (期待: $mw/proj/.claude/settings.local.json)"; return
  fi
  rm -rf "$mw"

  # 書類の置き場は常に docs/。v1.7.0 までに導入した環境は .claude/ の下にあるので
  # /update の手順 2 が docs/ へ移す。その手順書 (commands/update.md の 2-2) の bash を
  # **逐語に取り出して**実行し、(a) 移した中身が 1 バイトも変わらない (b) 移動先に同名が在れば
  # 上書きせず両方残す (c) 空になった置き場だけ消える (d) 移行後にセッション冒頭と画面下部が
  # 移した先 (docs/) の台帳を読む、を確かめる。手順書そのものを走らせるので、
  # 文書と実挙動が離れた時点でここが落ちる。
  local mg blk out2 rc2 bad2="" f2
  blk="$(awk '/^### 2-2\./ {f=1} f && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' "$ROOT/commands/update.md")"
  if ! printf '%s' "$blk" | grep -q '^mvdir .claude/tasks'; then
    fail 1 "/update 手順 2-2 の移行手順を取り出せる" "commands/update.md から取り出せない"; return
  fi
  mg="$(mkt)"
  mkdir -p "$mg/proj/.claude/tasks" "$mg/proj/.claude/draft" "$mg/proj/.claude/rules-reference" \
           "$mg/proj/docs/draft" "$mg/home/.claude"
  printf '# タスク台帳\n\n| # | status | タスク |\n|---|---|---|\n| 1 | 進行中 | ログイン API |\n| 2 | 完了 | 初期設定 |\n' \
    > "$mg/proj/.claude/tasks/list.md"
  printf '# 保留タスク\n\n| 1 | 保留 | 後回しの件 |\n' > "$mg/proj/.claude/tasks/parking-lot.md"
  printf '# task-1 ログイン API\n\nゴール: ログインできる\n' > "$mg/proj/.claude/tasks/task-1-login.md"
  printf '# 設計メモ\n\napproved_at: 2026-08-28\n' > "$mg/proj/.claude/draft/foo.md"
  : > "$mg/proj/.claude/draft/.gitkeep"
  printf '# 事故記録\n\n- 2026-08-28 台帳を消した / 対処: git restore\n' > "$mg/proj/.claude/rules-reference/incidents.md"
  printf 'docs 側に先からあった中身\n' > "$mg/proj/docs/draft/foo.md"   # わざと同名衝突を作る
  printf '{"env":{"TKM_HARNESS_TASKS":"ledger"}}\n' > "$mg/proj/.claude/settings.json"   # 台帳の形は ledger を書いたリポだけ（R8）
  cp -R "$mg/proj/.claude" "$mg/orig"
  out2="$(cd "$mg/proj" && HOME="$mg/home" CLAUDE_PLUGIN_ROOT="$ROOT" bash -c "$blk" 2>&1)"; rc2=$?
  [ "$rc2" -eq 0 ] || bad2="exit=$rc2"
  for f2 in tasks/list.md tasks/parking-lot.md tasks/task-1-login.md rules-reference/incidents.md; do
    cmp -s "$mg/orig/$f2" "$mg/proj/docs/$f2" || bad2="$bad2 ${f2}:移っていない/中身が変わった"
  done
  cmp -s "$mg/orig/draft/foo.md" "$mg/proj/.claude/draft/foo.md" || bad2="$bad2 draft/foo.md:元が消えた"
  grep -q 'docs 側に先からあった中身' "$mg/proj/docs/draft/foo.md" 2>/dev/null \
    || bad2="$bad2 docs/draft/foo.md:上書きされた"
  printf '%s' "$out2" | grep -q '移さなかった' || bad2="$bad2 出力に 移さなかった が無い"
  [ -d "$mg/proj/.claude/tasks" ] && bad2="$bad2 .claude/tasks:空なのに残った"
  [ -d "$mg/proj/.claude/rules-reference" ] && bad2="$bad2 .claude/rules-reference:空なのに残った"
  [ -d "$mg/proj/.claude/draft" ] || bad2="$bad2 .claude/draft:中身が残っているのに消えた"
  if [ -n "$bad2" ]; then rm -rf "$mg"; fail 1 "/update の移行は中身を保ち上書きしない" "$bad2"; return; fi
  # 2 回目は移す対象が無いので何も動かさない (冪等)
  out2="$(cd "$mg/proj" && HOME="$mg/home" CLAUDE_PLUGIN_ROOT="$ROOT" bash -c "$blk" 2>&1)"
  if ! printf '%s' "$out2" | grep -q '移した:'; then rm -rf "$mg"; fail 1 "移行は 2 回目も走る" "$out2"; return; fi
  local ss2 sl3
  ss2="$(HOME="$mg/home" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$mg/proj" \
         bash "$HOOKS/session-start.sh" 2>/dev/null)"
  sl3="$(printf '%s' '{"context_window":{"used_percentage":12}}' \
         | HOME="$mg/home" NO_COLOR=1 TMPDIR="$mg/tmp" CLAUDE_PROJECT_DIR="$mg/proj" \
           bash "$ROOT/scripts/statusline.sh" 2>/dev/null | sed -n '1p')"
  rm -rf "$mg"
  if ! printf '%s' "$ss2" | grep -qF 'やること: 1 件 (docs/tasks/list.md)'; then
    fail 1 "移行後はセッション冒頭が docs/ の台帳を読む" "${ss2}"; return
  fi
  case "$sl3" in
    *"やること 1"*) ;;
    *) fail 1 "移行後は画面下部が docs/ の台帳を読む" "$sl3"; return ;;
  esac

  # /init 第 2 段階 (案件ヒアリング) の並び。v1.11.0 は grilling に**観点だけ**を渡し、事実も
  # 対象範囲も渡していなかったため、実使用で「弁護士費用パッケージの一括発注 (予算枠の確保)」という
  # このリポジトリの開発と無関係な質問が出た (調達・法務へ枝が伸びた)。ここでは
  # (a) 並びが 事実収集 → 範囲提示 → grilling 呼び出し であること (b) その事実収集の bash が
  # **中身のあるリポジトリでも空のリポジトリでも動く**こと (c) grilling へ渡す指示に範囲の制約が
  # 入っていること、を手順書から逐語に取り出して確かめる。文書と実挙動が離れた時点でここが落ちる。
  local im="$ROOT/commands/init.md" p_f p_s p_g iblk iinst iw iout irc bad4="" f4
  if [ ! -f "$im" ]; then fail 1 "commands/init.md が存在する" "$im が無い"; return; fi
  p_f="$(grep -n '== 設定ファイル ==' "$im" | head -1 | cut -d: -f1)"
  p_s="$(grep -n 'ここから伺うのは' "$im" | head -1 | cut -d: -f1)"
  p_g="$(grep -n 'ツールで `grilling` を呼び' "$im" | head -1 | cut -d: -f1)"
  if [ -z "$p_f" ] || [ -z "$p_s" ] || [ -z "$p_g" ]; then
    fail 1 "第 2 段階は 事実収集 → 範囲提示 → grilling 呼び出し の順" \
      "見つからない (事実収集=${p_f:-無} 範囲提示=${p_s:-無} grilling=${p_g:-無})"; return
  fi
  if [ "$p_f" -ge "$p_s" ] || [ "$p_s" -ge "$p_g" ]; then
    fail 1 "第 2 段階は 事実収集 → 範囲提示 → grilling 呼び出し の順" \
      "並びが違う (事実収集=${p_f} 範囲提示=${p_s} grilling=${p_g})"; return
  fi
  # grilling へ渡す指示 (呼び出し行の直後の囲み) に範囲の制約が入っている
  iinst="$(awk -v s="$p_g" 'NR >= s && /^```$/ { c++; next } c == 1 { print }' "$im")"
  for f4 in '調達' '法務' '踏み込まない' 'その質問は不要' '自分で調べる'; do
    printf '%s' "$iinst" | grep -qF "$f4" || bad4="$bad4 grilling へ渡す指示に[${f4}]が無い"
  done
  # 事実収集の bash を逐語に取り出す (見出し番号ではなく中身で選ぶ)
  iblk="$(awk '/^```bash$/ { b = ""; c = 1; next }
               c && /^```$/ { if (b ~ /== 設定ファイル ==/) { printf "%s", b; exit } c = 0; next }
               c { b = b $0 "\n" }' "$im")"
  if [ -z "$iblk" ]; then fail 1 "事実収集の bash を取り出せる" "commands/init.md に無い"; return; fi
  iw="$(mkt)"; mkdir -p "$iw/full/src" "$iw/full/docs" "$iw/empty"
  printf '# demo-app\n\n買い物かごの API。\n' > "$iw/full/README.md"
  printf '{"name":"demo-app","scripts":{"dev":"next dev"},"dependencies":{"next":"^15"}}\n' \
    > "$iw/full/package.json"
  printf '# 概要\n' > "$iw/full/docs/overview.md"
  # (a) 中身のあるプロジェクト: README / 設定ファイル / 構成 / 既存の書類 が実際に出る
  iout="$(cd "$iw/full" && bash -c "$iblk" 2>&1)"; irc=$?
  [ "$irc" -eq 0 ] || bad4="$bad4 [中身あり] exit=${irc}"
  for f4 in 'demo-app' '買い物かごの API' 'あり package.json' 'scripts: dev' 'deps: next' 'src/' 'docs/overview.md'; do
    printf '%s' "$iout" | grep -qF "$f4" || bad4="$bad4 [中身あり] ${f4} が出ない"
  done
  # (b) 空のプロジェクト: 材料がゼロでもエラーにせず最後まで進む (set -e 付きでも落ちない)
  iout="$(cd "$iw/empty" && bash -c "$(printf 'set -e\n%s' "$iblk")" 2>&1)"; irc=$?
  rm -rf "$iw"
  [ "$irc" -eq 0 ] || bad4="$bad4 [空] exit=${irc}: ${iout}"
  printf '%s' "$iout" | grep -qF '== 以上 ==' || bad4="$bad4 [空] 最後まで進まない: ${iout}"
  if [ -n "$bad4" ]; then fail 1 "第 2 段階は事実を集めてから範囲を区切って伺う" "$bad4"; return; fi

  # --- タスク管理の形: tasks: (mode.yml) が決める。自動では見分けない ---
  # 台帳の形 5 場合 (remote 無し・GitHub 以外・gh が失敗・Project 0 件・tasks: github-project で
  # hirai-task 無し) で、session-start と statusline が尋ねず・止まらず・GraphQL を打たない。
  # gh は偽物 (PATH の先頭) で、呼ばれたら引数を記録する。台帳の形では 1 回も呼ばれてはならない。
  local gw gwbin gwlog gwhome bad5="" sc scr sc_out sc_rc sc_sl sc_lines
  gw="$(mkt)"; gwbin="$gw/bin"; gwlog="$gw/gh.log"; gwhome="$gw/home"
  mkdir -p "$gwbin" "$gwhome"; : > "$gwlog"
  # <名前> <remote の URL か -> <gh の挙動: fail|empty|ok> <mode.yml の中身か ->
  while read -r sc scr sc_gh sc_yml; do
    [ -n "$sc" ] || continue
    local srepo="$gw/$sc"
    mkdir -p "$srepo/.claude"; git -C "$srepo" init -q 2>/dev/null
    [ "$scr" = "-" ] || git -C "$srepo" remote add origin "$scr" 2>/dev/null
    [ "$sc_yml" = "-" ] || printf 'tasks: %s\n' "$sc_yml" > "$srepo/.claude/mode.yml"
    case "$sc_gh" in
      fail)  printf '#!/usr/bin/env bash\necho "$*" >> "%s"\nexit 1\n' "$gwlog" > "$gwbin/gh" ;;
      empty) printf '#!/usr/bin/env bash\necho "$*" >> "%s"\nexit 0\n' "$gwlog" > "$gwbin/gh" ;;
      *)     printf '#!/usr/bin/env bash\necho "$*" >> "%s"\nprintf "PVT_x\\t1\\n"\n' "$gwlog" > "$gwbin/gh" ;;
    esac
    chmod +x "$gwbin/gh"; : > "$gwlog"
    # no-hirai-task は bin/hirai-task の無いプラグインの写し (壊れた導入) で引く。それ以外は実物
    sc_root="$ROOT"
    if [ "$sc" = "no-hirai-task" ]; then
      sc_root="$gw/broken-plugin"; bare_plugin_root "$sc_root"
    fi
    sc_out="$(PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" CLAUDE_PLUGIN_ROOT="$sc_root" CLAUDE_PROJECT_DIR="$srepo" \
              bash "$HOOKS/session-start.sh" 2>&1 </dev/null)"; sc_rc=$?
    sc_sl="$(printf '{"context_window":{"used_percentage":12}}' \
             | PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" TMPDIR="$gw" NO_COLOR=1 CLAUDE_PROJECT_DIR="$srepo" \
               bash "$ROOT/scripts/statusline.sh" 2>&1)"
    sc_lines="$(printf '%s\n' "$sc_out" | grep -c . || true)"
    [ "$sc_rc" -eq 0 ] || bad5="$bad5 [${sc}] session-start exit=${sc_rc}"
    [ "${sc_lines:-0}" -ge 1 ] && [ "${sc_lines:-0}" -le 5 ] || bad5="$bad5 [${sc}] session-start が ${sc_lines} 行"
    [ -s "$gwlog" ] && bad5="$bad5 [${sc}] gh が呼ばれた (GraphQL を打たない形のはず): $(head -c 200 "$gwlog")"
    if [ "$sc" = "no-hirai-task" ]; then
      # tasks: github-project で hirai-task が見つからない (プラグインが壊れている): 台帳へ落とさず、入れ直しを 1 行で示す
      printf '%s' "$sc_out" | grep -qF '/plugin install tkm-harness@tkm-harness' \
        || bad5="$bad5 [${sc}] 入れ方の 1 行が出ない: $sc_out"
      printf '%s' "$sc_out" | grep -qF 'やること一覧はまだありません' \
        && bad5="$bad5 [${sc}] github-project なのに台帳の形へ落ちた"
      { printf '%s' "$sc_sl" | grep -qF 'tkm-harness が入っていない（か壊れている）' && printf '%s' "$sc_sl" | grep -qF 'claude plugin install tkm-harness@tkm-harness --scope project' \
        && ! printf '%s' "$sc_sl" | grep -qF '/tkm-harness:'; } || bad5="$bad5 [${sc}] statusline が未導入を示さない: $sc_sl"
    else
      printf '%s' "$sc_out" | grep -qF 'やること一覧はまだありません' \
        || bad5="$bad5 [${sc}] 台帳の形の やること が出ない: $sc_out"
      printf '%s' "$sc_out" | grep -qF 'tasks: ledger' || bad5="$bad5 [${sc}] 設定行に tasks: ledger が無い"
      printf '%s' "$sc_sl" | grep -qF 'やること' || bad5="$bad5 [${sc}] statusline が台帳の形でない: $sc_sl"
    fi
    [ "$sc" = no-hirai-task ] || why="$(sl_shape "$sc_sl")" || bad5="$bad5 [${sc}] statusline 2 行 + 設定リンク: $why"
  done <<'EOF5'
no-remote      -                                        fail  ledger
not-github     git@gitlab.com:acme/widgets.git          fail  ledger
gh-fails       https://github.com/acme/widgets.git      fail  ledger
project-zero   https://github.com/acme/widgets.git      empty ledger
no-hirai-task  https://github.com/acme/widgets.git      ok    github-project
EOF5
  # tasks: が無い・未知の値は台帳の形に落ちず「tasks: 未設定」と出す（R8.1・R8.4。尋ねて止まらない）
  local trepo="$gw/typo" tout tsl
  mkdir -p "$trepo/.claude"; git -C "$trepo" init -q 2>/dev/null
  printf 'tasks: gh\n' > "$trepo/.claude/mode.yml"
  tout="$(PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$trepo" \
          bash "$HOOKS/session-start.sh" 2>&1 </dev/null)"
  printf '%s' "$tout" | grep -qF 'tasks: 未設定（/tkm-harness:config tasks ledger か github-project を選ぶ）' || bad5="$bad5 [typo] 未知の tasks: が「tasks: 未設定」にならない: $tout"
  printf '%s' "$tout" | grep -qF 'やること一覧はまだありません' && bad5="$bad5 [typo] 未知の tasks: が台帳の形へ落ちた: $tout"
  tsl="$(printf '{"context_window":{"used_percentage":12}}' | PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" TMPDIR="$gw" NO_COLOR=1 CLAUDE_PROJECT_DIR="$trepo" bash "$ROOT/scripts/statusline.sh" 2>&1)"
  printf '%s' "$tsl" | grep -qF 'tasks 未設定' || bad5="$bad5 [typo] statusline が「tasks 未設定」を出さない: $tsl"
  printf '%s' "$tsl" | grep -qF 'やること' && bad5="$bad5 [typo] statusline がやることの件数を出した: $tsl"
  rm -f "$trepo/.claude/mode.yml"
  tout="$(PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$trepo" \
          bash "$HOOKS/session-start.sh" 2>&1 </dev/null)"
  printf '%s' "$tout" | grep -qF 'tasks: 未設定（/tkm-harness:config tasks ledger か github-project を選ぶ）' || bad5="$bad5 [設定なし] 「tasks: 未設定」が出ない: $tout"
  # P1-5: 未設定のとき 1 行目に「台帳の形では…」の断りを出さない（同じ行の tasks: 未設定と食い違う）。pr: design-and-feature はそのまま feature として読む
  printf '{"env":{"TKM_HARNESS_PR":"design-and-feature"}}\n' > "$trepo/.claude/settings.json"
  tout="$(PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$trepo" \
          bash "$HOOKS/session-start.sh" 2>&1 </dev/null)"
  printf '%s' "$tout" | head -1 | grep -qF 'tasks: 未設定' || bad5="$bad5 [P1-5] 未設定の 1 行目に tasks: 未設定が無い: $tout"
  printf '%s' "$tout" | grep -F '進め方' | head -1 | grep -qF '台帳の形' && bad5="$bad5 [P1-5] 未設定なのに 1 行目に「台帳の形では…」が出た: $tout"
  printf '%s' "$tout" | grep -F '進め方' | head -1 | grep -qF 'pr: feature（tasks が未設定のあいだは 2 本の形を使わない）' || bad5="$bad5 [P1-5] 未設定の pr の断りが出ない: $tout"
  rm -f "$trepo/.claude/settings.json"
  # ledger を書けば今までどおり台帳の形（R8.3）
  printf '{"env":{"TKM_HARNESS_TASKS":"ledger"}}\n' > "$trepo/.claude/settings.json"
  tout="$(PATH="$gwbin:/usr/bin:/bin" HOME="$gwhome" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$trepo" \
          bash "$HOOKS/session-start.sh" 2>&1 </dev/null)"
  printf '%s' "$tout" | grep -qF 'やること一覧はまだありません' || bad5="$bad5 [ledger] 台帳の形に戻らない: $tout"
  printf '%s' "$tout" | grep -qF '未設定' && bad5="$bad5 [ledger] 未設定と出た: $tout"

  # tasks: github-project + 偽の hirai-task: line を読み、取り直し (--refresh) を待たない。
  # statusline は --refresh を付けない (gh を打たない)。
  local grepo="$gw/ghp" ghpbin="$gw/ghpbin" ghplog="$gw/hirai-task.log" gout gstart gelapsed gsl
  mkdir -p "$grepo/.claude" "$ghpbin"; git -C "$grepo" init -q 2>/dev/null
  printf 'tasks: github-project\n' > "$grepo/.claude/mode.yml"
  cat > "$ghpbin/hirai-task" <<EOF6
#!/usr/bin/env bash
echo "\$*" >> "$ghplog"
# is-coordinator は exit 1（担当の道＝平文）にして、開始時の行を平文で数える（0 だと JSON 1 行になり行数の検査が空振りする）
[ "\$1" = is-coordinator ] && exit 1
if [ "\$1" = line ] && [ "\${2:-}" = --refresh ]; then sleep 20; exit 0; fi
[ "\$1" = line ] && echo "6（承認 3・裁定 1・取り込み 2）／進行中 5／待ち解け —"
exit 0
EOF6
  chmod +x "$ghpbin/hirai-task"; : > "$ghplog"
  gstart="$(date +%s)"
  bare_plugin_root "$gw/bare"
  gout="$(PATH="$ghpbin:/usr/bin:/bin" HOME="$gwhome" CLAUDE_PLUGIN_ROOT="$gw/bare" CLAUDE_PROJECT_DIR="$grepo" \
          bash "$HOOKS/session-start.sh" 2>&1 </dev/null | cat)"
  gelapsed=$(( $(date +%s) - gstart ))
  printf '%s' "$gout" | grep -qF 'Project: あなたの番 6（承認 3・裁定 1・取り込み 2）／進行中 5／待ち解け —' \
    || bad5="$bad5 [ghp] session-start が Project の行を出さない: $gout"
  # 取り直し (--refresh) は 20 秒眠る偽物。待てば 20 秒かかる。機械の負荷で揺れないよう 8 秒以下を合格にする
  [ "$gelapsed" -le 8 ] || bad5="$bad5 [ghp] session-start が取り直しを ${gelapsed} 秒待った"
  [ "$(printf '%s\n' "$gout" | grep -c . || true)" -le 5 ] || bad5="$bad5 [ghp] session-start が 5 行を超えた"
  printf '%s' "$gout" | grep -qF 'tasks: github-project' || bad5="$bad5 [ghp] 設定行に tasks: github-project が無い"
  : > "$ghplog"
  gsl="$(printf '{"context_window":{"used_percentage":12}}' \
         | PATH="$ghpbin:/usr/bin:/bin" HOME="$gwhome" TMPDIR="$gw" NO_COLOR=1 CLAUDE_PROJECT_DIR="$grepo" \
           bash "$ROOT/scripts/statusline.sh" 2>&1)"
  printf '%s' "$gsl" | grep -qF 'あなたの番 6（承認 3・裁定 1・取り込み 2）' || bad5="$bad5 [ghp] statusline が あなたの番 を出さない: $gsl"
  printf '%s' "$gsl" | grep -q 'やること' && bad5="$bad5 [ghp] statusline に旧見出し やること が残った"
  grep -qF -- '--refresh' "$ghplog" && bad5="$bad5 [ghp] statusline が --refresh を付けた (gh を打つ)"
  why="$(sl_shape "$gsl")" || bad5="$bad5 [ghp] statusline 2 行 + 設定リンク: $why"
  rm -rf "$gw"
  if [ -n "$bad5" ]; then fail 1 "tasks: の形で やること が出る (台帳の形 5 場合は尋ねず・GraphQL を打たない)" "$bad5"; return; fi

  # --- 足すプラグインの道具の場所・mode.yml の読み方・2.x からの移行・台帳の作り分け (1 巡目の直し) ---
  # hook と画面下では足すプラグインの bin/ は PATH に入らない。PATH に hirai-task が無くても、
  # installed_plugins.json の版が最大の行 (先頭でも末尾でもない並びで置く) から見つけること。
  # 値の引用符・行末コメント・ホームとプロジェクトの順・末尾 / の remote は /bin/bash (3.2) で見る。
  local mw mhome mpm mrepo mout msl mbad="" mblk mu mo zsplit
  mw="$(mkt)"; mhome="$mw/home"; mpm="$mw/pm/1.0.0"; mrepo="$mw/repo"
  mkdir -p "$mhome/.claude/plugins" "$mpm/bin" "$mrepo/.claude"; git -C "$mrepo" init -q 2>/dev/null
  printf '#!/usr/bin/env bash\n[ "$1" = is-coordinator ] && exit 1\n[ "$1" = line ] && echo "7（承認 3・裁定 1・取り込み 3）／進行中 2／待ち解け —"\nexit 0\n' > "$mpm/bin/hirai-task"
  chmod +x "$mpm/bin/hirai-task"
  # M-5: 別のリポの project 行 (版が最大・projectPath が違う) は採らない。scope user の行だけ・このリポの project 行だけを見る
  mkdir -p "$mw/other/bin"; printf '#!/usr/bin/env bash\n[ "$1" = line ] && echo "99（別のリポの行）"\nexit 0\n' > "$mw/other/bin/hirai-task"; chmod +x "$mw/other/bin/hirai-task"
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"user","version":"0.9.0","installPath":"%s/n1"},{"scope":"user","version":"1.0.0","installPath":"%s"},{"scope":"project","projectPath":"/elsewhere/other","version":"9.0.0","installPath":"%s/other"},{"scope":"user","version":"0.1.0","installPath":"%s/n2"}]}}\n' \
    "$mw" "$mw/pm/1.0.0" "$mw" "$mw" > "$mhome/.claude/plugins/installed_plugins.json"
  printf 'tasks: "github-project"  # c\nnotify: '"'orca'"'\nworktree: "block" # x\n' > "$mrepo/.claude/mode.yml"
  bare_plugin_root "$mw/bare"
  mout="$(env -i HOME="$mhome" PATH=/usr/bin:/bin CLAUDE_PLUGIN_ROOT="$mw/bare" CLAUDE_PROJECT_DIR="$mrepo" /bin/bash "$HOOKS/session-start.sh" 2>&1 </dev/null)"
  printf '%s' "$mout" | grep -qF 'Project: あなたの番 7' || mbad="$mbad [PATH に hirai-task 無し] 開始時が足すプラグインを見つけない: $mout"
  printf '%s' "$mout" | grep -qF '別のリポの行' && mbad="$mbad [M-5] 別のリポの projectPath の行 (版が最大) を採った: $mout"
  printf '%s' "$mout" | grep -qF 'tasks: github-project' || mbad="$mbad [引用符・行末コメント] tasks: が読めない: $mout"
  [ "$(printf '%s\n' "$mout" | grep -c . || true)" -le 5 ] || mbad="$mbad [notify: orca] 開始時が 5 行を超えた"
  printf '%s' "$mout" | grep -qF 'notify: orca' || mbad="$mbad [notify: 'orca'] 引用符つきの値が読めない"
  msl="$(printf '{"context_window":{"used_percentage":12}}' | env -i HOME="$mhome" PATH=/usr/bin:/bin TMPDIR="$mw" NO_COLOR=1 \
         CLAUDE_PROJECT_DIR="$mrepo" /bin/bash "$ROOT/scripts/statusline.sh" 2>&1)"
  printf '%s' "$msl" | grep -qF 'あなたの番 7' || mbad="$mbad [PATH に hirai-task 無し] 画面下が足すプラグインを見つけない: $msl"
  # M-5: uninstall 後 (installed に行が無く cache だけ残る) は空・rc 1。cache への逃げ道は installed_plugins.json が無いときだけ
  mkdir -p "$mhome/.claude/plugins/cache/some-fork/tkm-harness/1.0.0/bin"
  cp "$mpm/bin/hirai-task" "$mhome/.claude/plugins/cache/some-fork/tkm-harness/1.0.0/bin/hirai-task"
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"user","version":"3.0.0","installPath":"/x"}]}}\n' > "$mhome/.claude/plugins/installed_plugins.json"
  mu="$(cd "$mrepo" && HOME="$mhome" PATH=/usr/bin:/bin /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_pm_task_bin \"\$PWD\"; echo \"rc=\$?\"")"
  [ "$mu" = "rc=1" ] || mbad="$mbad [M-5] uninstall 後に cache の残りを採った (期待 空・rc=1): ${mu}"
  # M-5b: installed_plugins.json が無いときだけ cache の最大版 (配布元の段は fork の名前でも当たる)。CLAUDE_PLUGIN_ROOT の bin/hirai-task はそれらより先
  mv "$mhome/.claude/plugins/installed_plugins.json" "$mhome/.claude/plugins/installed_plugins.json.off"
  mu="$(cd "$mrepo" && HOME="$mhome" PATH=/usr/bin:/bin /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_pm_task_bin \"\$PWD\"")"
  [ "$mu" = "$mhome/.claude/plugins/cache/some-fork/tkm-harness/1.0.0/bin/hirai-task" ] || mbad="$mbad [M-5b] installed 無しで cache (配布元の段 some-fork) の最大版を採らない: ${mu}"
  mu="$(cd "$mrepo" && HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" PATH=/usr/bin:/bin /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_pm_task_bin \"\$PWD\"")"
  [ "$mu" = "$ROOT/bin/hirai-task" ] || mbad="$mbad [M-5b] CLAUDE_PLUGIN_ROOT の bin/hirai-task を先に採らない: ${mu}"
  mv "$mhome/.claude/plugins/installed_plugins.json.off" "$mhome/.claude/plugins/installed_plugins.json"
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"project","projectPath":"/elsewhere/other","version":"1.0.0","installPath":"%s"}]}}\n' "$mw/other" > "$mhome/.claude/plugins/installed_plugins.json"
  mu="$(cd "$mrepo" && HOME="$mhome" PATH=/usr/bin:/bin /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_pm_task_bin \"\$PWD\"; echo \"rc=\$?\"")"
  [ "$mu" = "rc=1" ] || mbad="$mbad [M-5] 別のリポの project 行だけのとき採った: ${mu}"
  printf '{"plugins":{"tkm-harness@tkm-harness":[{"scope":"project","projectPath":"%s","version":"1.0.0","installPath":"%s"}]}}\n' "$mrepo" "$mw/pm/1.0.0" > "$mhome/.claude/plugins/installed_plugins.json"
  mu="$(cd "$mrepo" && HOME="$mhome" PATH=/usr/bin:/bin /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_pm_task_bin \"\$PWD\"")"
  [ "$mu" = "$mw/pm/1.0.0/bin/hirai-task" ] || mbad="$mbad [M-5] このリポの project 行を採らない: ${mu}"
  # ホームとプロジェクトの順: 項目ごとにプロジェクト > ホーム。プロジェクトに無い項目はホームを読む
  printf 'tasks: github-project\nnotify: orca\n' > "$mhome/.claude/mode.yml"
  rm -f "$mrepo/.claude/mode.yml"
  mu="$(cd "$mrepo" && HOME="$mhome" /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_tasks_form \"\$PWD\"")"
  [ "$mu" = github-project ] || mbad="$mbad [ホームだけ] tasks: がホームから読めない: ${mu}"
  printf 'tasks: ledger\nworktree: block\n' > "$mrepo/.claude/mode.yml"
  mu="$(cd "$mrepo" && HOME="$mhome" /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_tasks_form \"\$PWD\"")"
  [ "$mu" = ledger ] || mbad="$mbad [両方] プロジェクトの tasks: がホームに負けた: ${mu}"
  mo="$(cd "$mrepo" && HOME="$mhome" /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_yml_value \"\$PWD\" notify")"
  [ "$mo" = orca ] || mbad="$mbad [項目ごと] プロジェクトに無い notify: をホームから読まない: ${mo}"
  # /update 手順 2b を逐語に取り出して実行する。2.x の控え (末尾 / の remote) があれば github-project を書き、
  # 痕跡が無ければ推定で書かず、どちらもホームの mode.yml は作らない。
  mblk="$(awk '/^## 手順 2b/ {s=1} s && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' "$ROOT/commands/update.md")"
  if [ -z "$mblk" ]; then mbad="$mbad [2b] update.md から手順 2b の bash を取り出せない"; else
    rm -rf "$mhome/.claude/mode.yml" "$mrepo/.claude/mode.yml"
    git -C "$mrepo" remote add origin https://github.com/acme/widgets/ 2>/dev/null
    mout="$(cd "$mrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    printf '%s' "$mout" | grep -qF 'tasks: 書きませんでした' || mbad="$mbad [2b] 2.x の控えが無いのに「tasks: 書きませんでした」を出さない: $mout"
    { [ -e "$mrepo/.claude/mode.yml" ] || [ -e "$mrepo/.claude/settings.json" ]; } && mbad="$mbad [2b] 2.x の痕跡が無いのに tasks を書いた"
    mkdir -p "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite"
    printf '{"form": "ghp"}\n' > "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-acme-widgets.json"
    mout="$(cd "$mrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    [ "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get("TKM_HARNESS_TASKS"))' "$mrepo/.claude/settings.json" 2>/dev/null)" = github-project ] \
      || mbad="$mbad [2b] 末尾 / の remote で 2.x の控えを見つけて settings.json の env に github-project を書かない: $mout"
    [ -e "$mrepo/.claude/mode.yml" ] && mbad="$mbad [2b] settings.json の env に書くのに mode.yml も作った"
    [ -e "$mhome/.claude/mode.yml" ] && mbad="$mbad [2b] ホームの mode.yml を作った"
    # M-3: 控えが ledger 相当 (none) なら、settings.json も mode.yml も無くても ledger を書く（tasks の既定は無くなった。GHP-R8.5）。
    rm -f "$mrepo/.claude/mode.yml" "$mrepo/.claude/settings.json"
    printf '{"form": "none"}\n' > "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-acme-widgets.json"
    mout="$(cd "$mrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    [ "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get("TKM_HARNESS_TASKS"))' "$mrepo/.claude/settings.json" 2>/dev/null)" = ledger ] || mbad="$mbad [2b] 控えが none で settings.json も mode.yml も無いとき ledger を書かない: $mout"
    printf '%s' "$mout" | grep -qF '書きませんでした' && mbad="$mbad [2b] 控えが none で ledger を書いたのに「書きませんでした」と出た: $mout"
    rm -f "$mrepo/.claude/settings.json"
    printf 'mode: loop\n' > "$mrepo/.claude/mode.yml"
    mout="$(cd "$mrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    [ "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get("TKM_HARNESS_TASKS"))' "$mrepo/.claude/settings.json" 2>/dev/null)" = ledger ] || mbad="$mbad [2b] 控えが none で mode.yml が在るのに settings.json の env に ledger を足さない: $mout"
    # HM-R2: mode.yml の 3 項目は settings.json の env へ移り、mode.yml の行は消える (ほかの行は残る)。2 回目は何も起きない
    rm -f "$mrepo/.claude/settings.json" "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-acme-widgets.json"
    printf 'mode: loop\ntasks: github-project\nworktree: block\nnotify: orca\n' > "$mrepo/.claude/mode.yml"
    mout="$(cd "$mrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    [ "$(python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["env"];print(e.get("TKM_HARNESS_TASKS"),e.get("TKM_HARNESS_WORKTREE"),e.get("TKM_HARNESS_NOTIFY"))' "$mrepo/.claude/settings.json" 2>/dev/null)" = "github-project block orca" ] \
      || mbad="$mbad [2b] mode.yml の 3 項目を settings.json の env へ移さない: $mout"
    [ "$(paste -sd'|' "$mrepo/.claude/mode.yml")" = "mode: loop|tasks: github-project|notify: orca" ] || mbad="$mbad [2b] 移したあとの mode.yml が mode: だけでない: $(paste -sd'|' "$mrepo/.claude/mode.yml")"
    printf '%s' "$mout" | grep -qF 'tasks: github-project / worktree: block / notify: orca' || mbad="$mbad [2b] 移したあとの 1 行 (tasks・worktree・notify の実測値) が出ない: $mout"
    # 別のリポの控えだけのとき (このリポの slug の控えが無い) は書かない
    rm -f "$mrepo/.claude/mode.yml" "$mrepo/.claude/settings.json" "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-acme-widgets.json"
    printf '{"form": "ghp"}\n' > "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-other-repo.json"
    mout="$(cd "$mrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    { [ -e "$mrepo/.claude/mode.yml" ] || [ -e "$mrepo/.claude/settings.json" ]; } && mbad="$mbad [2b] 別のリポの控えで書いた: $mout"
  fi
  # H-2: /update 手順 4 の bash を zsh (Bash ツールの既定) で逐語に回し、3 本とも入れ替わる。block に変数の単語分割に頼る形 (for x in $VAR・set -- $a・V2=) が無い
  mblk="$(awk '/^## 手順 4/ {s=1} s && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' "$ROOT/commands/update.md")"
  if [ -z "$mblk" ]; then mbad="$mbad [update 4] update.md から手順 4 の bash を取り出せない"
  elif command -v zsh >/dev/null 2>&1; then
    local zrepo="$mw/z" zf
    mkdir -p "$zrepo/.claude"
    for zf in statusline.sh tasks-path.sh context-usage.sh; do { sed -n '1,2p' "$ROOT/scripts/$zf"; echo old; } > "$zrepo/.claude/$zf"; done
    mout="$(cd "$zrepo" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" zsh -c "$mblk" 2>&1)"
    [ "$(printf '%s\n' "$mout" | grep -c 'updated')" -ge 3 ] || mbad="$mbad [update 4] zsh で 3 本とも入れ替わらない: $mout"
  fi
  zsplit="$(grep -nE '(^|[;[:space:]])for [a-zA-Z_]+ in \$[A-Za-z_{]|set -- \$|^V2=' "$ROOT/commands/update.md" "$ROOT/scripts/update-check.sh" | grep -vE ':[0-9]+:[[:space:]]*#' | head -2)"
  [ -z "$zsplit" ] || mbad="$mbad [update] 変数の単語分割に頼る形が残る: ${zsplit}"
  # /init 手順 7: tasks: github-project のリポには台帳 (list.md・parking-lot.md) を作らず、ledger では作る
  mblk="$(awk '/^## 7\. / {s=1} s && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' "$ROOT/commands/init.md")"
  if [ -z "$mblk" ]; then mbad="$mbad [init 7] init.md から手順 7 の bash を取り出せない"; else
    mkdir -p "$mw/g/.claude" "$mw/l"
    printf 'tasks: github-project\n' > "$mw/g/.claude/mode.yml"
    (cd "$mw/g" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk") >/dev/null 2>&1
    { [ -e "$mw/g/docs/tasks/list.md" ] || [ -e "$mw/g/docs/tasks/parking-lot.md" ]; } && mbad="$mbad [init 7] github-project のリポに台帳を作った"
    [ -e "$mw/g/docs/rules-reference/incidents.md" ] || mbad="$mbad [init 7] github-project のリポに事故記録が無い"
    rm -f "$mhome/.claude/mode.yml"
    (cd "$mw/l" && env HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk") >/dev/null 2>&1
    { [ -e "$mw/l/docs/tasks/list.md" ] && [ -e "$mw/l/docs/tasks/parking-lot.md" ]; } || mbad="$mbad [init 7] ledger のリポに台帳を作らない"
    # P1-14: ledger は settings.json の env に書く。settings.local.json とホームの settings には書かない
    [ "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get("TKM_HARNESS_TASKS"))' "$mw/l/.claude/settings.json" 2>/dev/null)" = ledger ] \
      || mbad="$mbad [P1-14 init 7] ledger を .claude/settings.json の env に書かない"
    [ -e "$mw/l/.claude/settings.local.json" ] && mbad="$mbad [P1-14 init 7] ledger を settings.local.json に書いた"
    { [ -e "$mhome/.claude/settings.json" ] || [ -e "$mhome/.claude/settings.local.json" ]; } && mbad="$mbad [P1-14 init 7] ledger をホームの settings に書いた"
  fi
  # P1-1・P1-2・P1-10: tasks の書き誤りは黙って ledger に上書きしない・モノレポのパッケージの tasks: を ledger に変えない・書けなかったことを言う
  local m2b mi mt
  m2b="$(awk '/^## 手順 2b/ {s=1} s && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' "$ROOT/commands/update.md")"
  if [ -n "$mblk" ] && [ -n "$m2b" ]; then
    mt="$mw/t1"; mkdir -p "$mt/.claude"; git -C "$mt" init -q 2>/dev/null
    printf '{"env":{"TKM_HARNESS_TASKS":"gh"}}\n' > "$mt/.claude/settings.json"
    mi="$(cd "$mt" && env -u TKM_HARNESS_TASKS HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$m2b" 2>&1)"
    printf '%s' "$mi" | grep -qF '使えない値' || mbad="$mbad [P1-1 2b] settings の書き誤り (gh) を「使えない値」と言わない: $mi"
    printf '%s' "$mi" | grep -qF 'tasks: 設定済み' && mbad="$mbad [P1-1 2b] 書き誤りを「設定済み」と言った: $mi"
    mi="$(cd "$mt" && env -u TKM_HARNESS_TASKS HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    [ "$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get("TKM_HARNESS_TASKS"))' "$mt/.claude/settings.json" 2>/dev/null)" = gh ] \
      || mbad="$mbad [P1-1 init 7] settings の書き誤りを ledger に上書きした: $mi"
    printf '%s' "$mi" | grep -qF '使えない値' || mbad="$mbad [P1-1 init 7] 書き誤りで止まって聞かない: $mi"
    [ -e "$mt/docs/tasks/list.md" ] && mbad="$mbad [P1-1 init 7] 書き誤りのまま台帳を作った"
    rm -rf "$mt"; mkdir -p "$mt/.claude"; git -C "$mt" init -q 2>/dev/null
    printf 'tasks: gh\n' > "$mt/.claude/mode.yml"
    mi="$(cd "$mt" && env -u TKM_HARNESS_TASKS HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$m2b" 2>&1)"
    printf '%s' "$mi" | grep -qF '使えない値' || mbad="$mbad [P1-1 2b] mode.yml の書き誤り (gh) を「使えない値」と言わない: $mi"
    # P1-2: パッケージの mode.yml に tasks: があるモノレポで、トップへ ledger を書かない (init 7・2b の 2.x の控え)
    rm -rf "$mt"; mkdir -p "$mt/.claude" "$mt/apps/api/.claude"; git -C "$mt" init -q 2>/dev/null
    git -C "$mt" remote add origin https://github.com/acme/widgets/ 2>/dev/null
    printf 'tasks: github-project\n' > "$mt/apps/api/.claude/mode.yml"
    mi="$(cd "$mt" && env -u TKM_HARNESS_TASKS HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    [ -e "$mt/.claude/settings.json" ] && mbad="$mbad [P1-2 init 7] パッケージに tasks: があるのにトップへ settings.json を書いた: $(cat "$mt/.claude/settings.json")"
    [ "$(cd "$mt/apps/api" && env -u TKM_HARNESS_TASKS HOME="$mhome" /bin/bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_tasks_form \"\$PWD\"")" = github-project ] \
      || mbad="$mbad [P1-2 init 7] パッケージの github-project が変わった"
    printf '%s' "$mi" | grep -qF 'apps/api/.claude/mode.yml' || mbad="$mbad [P1-2 init 7] 配下の tasks: を見つけたと言わない: $mi"
    mkdir -p "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite"
    printf '{"form": "none"}\n' > "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-acme-widgets.json"
    mi="$(cd "$mt" && env -u TKM_HARNESS_TASKS HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$m2b" 2>&1)"
    [ -e "$mt/.claude/settings.json" ] && mbad="$mbad [P1-2 2b] パッケージに tasks: があるのに 2.x の控えからトップへ書いた: $(cat "$mt/.claude/settings.json")"
    printf '%s' "$mi" | grep -qF 'apps/api/.claude/mode.yml' || mbad="$mbad [P1-2 2b] 配下の tasks: を見つけたと言わない: $mi"
    rm -f "$mhome/.claude/plugins/data/hirai-lite-v2-hirai-lite/tasks-acme-widgets.json"
    # P1-10: settings.json が読めず ledger を書けないとき、黙らずに言い、台帳を作らない
    rm -rf "$mt"; mkdir -p "$mt/.claude"; git -C "$mt" init -q 2>/dev/null
    printf '{broken\n' > "$mt/.claude/settings.json"
    mi="$(cd "$mt" && env -u TKM_HARNESS_TASKS HOME="$mhome" CLAUDE_PLUGIN_ROOT="$ROOT" /bin/bash -c "$mblk" 2>&1)"
    printf '%s' "$mi" | grep -qF 'ledger を書けません' || mbad="$mbad [P1-10 init 7] ledger を書けなかったことを言わない: $mi"
    [ -e "$mt/docs/tasks/list.md" ] && mbad="$mbad [P1-10 init 7] 書けなかったのに台帳を作った"
    printf '%s' "$mi" | grep -qF '台帳は作りません' || mbad="$mbad [P1-10 init 7] 台帳を作らなかったことを言わない: $mi"
  else mbad="$mbad [P1-1・2・10] init 7 か update 2b の bash を取り出せない"; fi
  rm -rf "$mw"
  if [ -n "$mbad" ]; then fail 1 "足すプラグインの道具は PATH 無しで見つかり、mode.yml は引用符・順を守って読まれ、移行と init は形に従う" "$mbad"; return; fi

  # --- new-task / start-task / finish-task: 形の見分け (harness_tasks_form) を先に行い、
  # GitHub Project の形の節は hirai-task を呼ぶだけで台帳 (list.md 系) を読み書きしない。
  # 土台は足すプラグインの関数 (harness_ghp_*) を直接呼ばない。
  local ghpcmd bad6="" sec fseesec gline tline unsetbr
  for ghpcmd in new-task.md start-task.md finish-task.md; do
    sec="$(awk '/^## GitHub Project の形の場合$/ {f=1; next} f && /^## / {exit} f' "$ROOT/commands/$ghpcmd")"
    if [ -z "$sec" ]; then bad6="$bad6 ${ghpcmd}:GitHub Project の形の節が無い"; continue; fi
    printf '%s' "$sec" | grep -qF 'hirai-task' \
      || bad6="$bad6 ${ghpcmd}:GitHub Project の形の節が hirai-task を呼ばない"
    printf '%s' "$sec" | grep -qF '/plugin install tkm-harness@tkm-harness' \
      || bad6="$bad6 ${ghpcmd}:hirai-task が無いときの入れ方が無い"
    printf '%s' "$sec" | grep -qE 'list\.md|\$LIST|docs/tasks|harness_tasks_file' \
      && bad6="$bad6 ${ghpcmd}:GitHub Project の形の節が台帳 (list.md 系) を参照する行を持つ"
    grep -qF 'TKM_HARNESS_TASKS=ledger' "$ROOT/commands/$ghpcmd" && grep -qF '未設定' "$ROOT/commands/$ghpcmd" \
      || bad6="$bad6 ${ghpcmd}:台帳の節が「TKM_HARNESS_TASKS=ledger のときだけ」・未設定で止まる、になっていない"
    grep -qF '項目が無ければ `ledger`' "$ROOT/commands/$ghpcmd" && bad6="$bad6 ${ghpcmd}:「項目が無ければ ledger」が残っている"
    fseesec="$(awk '/^## 形の見分け/ {f=1; next} f && /^## / {exit} f' "$ROOT/commands/$ghpcmd")"
    printf '%s' "$fseesec" | grep -qF 'harness_tasks_form' \
      || bad6="$bad6 ${ghpcmd}:形の見分けの節が harness_tasks_form を呼ばない"
    # P1-3: 未設定の枝は「停止する」で終わり、台帳の手順へ進まない（形の見分けの節の中だけで見る）
    unsetbr="$(printf '%s' "$fseesec" | tr '\n' ' ' | sed 's/.*`unset`（未設定）なら//')"
    printf '%s' "$unsetbr" | grep -qF '停止する' || bad6="$bad6 ${ghpcmd}:unset の枝が「停止する」で終わらない"
    printf '%s' "$unsetbr" | grep -qF '台帳は作らず、読まず、書かない' || bad6="$bad6 ${ghpcmd}:unset の枝が「台帳は作らず、読まず、書かない」を持たない"
    printf '%s' "$unsetbr" | grep -qE '台帳の解決|台帳の手順に進' && bad6="$bad6 ${ghpcmd}:unset の枝が台帳の手順へ進む"
    gline="$(grep -n 'harness_tasks_form' "$ROOT/commands/$ghpcmd" | head -1 | cut -d: -f1)"
    tline="$(grep -n 'harness_tasks_file' "$ROOT/commands/$ghpcmd" | head -1 | cut -d: -f1)"
    if [ -n "$gline" ] && [ -n "$tline" ] && [ "$gline" -ge "$tline" ]; then
      bad6="$bad6 ${ghpcmd}:harness_tasks_form の呼び出しが harness_tasks_file より後"
    fi
  done
  local udoc
  for udoc in state.md config.md rules-audit.md init.md update.md; do
    grep -qF '未設定' "$ROOT/commands/$udoc" || bad6="$bad6 ${udoc}:tasks の未設定の扱いが書かれていない"
  done
  # P1-3: config.md の読み取りの塊を、list.md を置いた未設定のリポで動かし、台帳を探さないことを見る
  local cfgblk cfgd cfgo
  cfgblk="$(awk '/^## 読み取り/ {s=1} s && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' "$ROOT/commands/config.md")"
  cfgd="$(mktemp -d "${TMPDIR:-/tmp}/smoke-cfgread.XXXXXX")"
  if [ -n "$cfgblk" ] && [ -n "$cfgd" ]; then
    mkdir -p "$cfgd/repo/.claude" "$cfgd/repo/docs/tasks" "$cfgd/home"; git -C "$cfgd/repo" init -q 2>/dev/null
    printf '# list\n' > "$cfgd/repo/docs/tasks/list.md"
    cfgo="$(cd "$cfgd/repo" && env -u TKM_HARNESS_TASKS HOME="$cfgd/home" HARNESS_UPDATE_CHECK=off CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$cfgd/repo" /bin/bash -c "$cfgblk" 2>&1)"
    printf '%s' "$cfgo" | grep -qF '台帳は探しません' || bad6="$bad6 config.md:未設定のリポで「台帳は探しません」が出ない: $cfgo"
    printf '%s' "$cfgo" | grep -qF 'やること一覧' && bad6="$bad6 config.md:未設定のリポで list.md を探した: $cfgo"
  else bad6="$bad6 config.md:読み取りの塊を取り出せない"; fi
  rm -rf "$cfgd"
  grep -qF '項目が無ければ `ledger`' "$ROOT/rules/tasks.md" && bad6="$bad6 rules/tasks.md:「項目が無ければ ledger」が残っている"
  # (ghp-path.sh 自身と hirai-task の部品 hirai_*.py は、その関数を持つ・使う側なので数えない)
  if grep -rqE 'harness_ghp_' --exclude=ghp-path.sh --exclude='hirai_*.py' "$ROOT/commands" "$ROOT/hooks" "$ROOT/scripts" 2>/dev/null; then
    bad6="$bad6 hook・command・共通ライブラリが GitHub Project の関数 (harness_ghp_*) を直接呼んでいる: $(grep -rlE 'harness_ghp_' --exclude=ghp-path.sh --exclude='hirai_*.py' "$ROOT/commands" "$ROOT/hooks" "$ROOT/scripts" | head -3 | tr '\n' ' ')"
  fi
  if [ -n "$bad6" ]; then fail 1 "new-task・start-task・finish-task は形の見分けを先に行い、github-project の形で hirai-task を呼び、台帳を書かない" "$bad6"; return; fi

  pass 1 "session-start.sh は対象ファイル不在でも exit 0 / ${lines} 行 / [harness] prefix あり / statusline も空 stdin・壊れた JSON・控え不在/空/壊れで 2 行 + 設定リンク常時 + exit 0 (色あり/NO_COLOR とも) / 導入の残りは GitHub の形で控えがあるときだけ 2 行目の末尾に出て (台帳・残り空・NOTICE=off・控え無しでは出さない)・notify: orca のときだけ受けた JSON を Orca の道具へ背景で渡し (off・道具なし・実行権なし・遅い/失敗/大量出力でも 2 行・exit 0・道具の 4 秒を待たない) / 進め方は置き場 5 通りで冒頭と画面下部が一致し /config は在る側に書く / /update 手順 2-2 の移行は中身を保ち同名は上書きせず両方残し、移行後は冒頭と画面下部が docs/ の台帳を読む / /init 第 2 段階は 事実収集 → 範囲提示 → grilling 呼び出し の順で、事実収集の bash は中身ありでも空でも exit 0、grilling へ渡す指示に範囲の制約 (調達・法務へ踏み込まない / 不要な質問は落とす / 事実は自分で調べる) が入っている / tasks: の形は settings の env（4.x の間は mode.yml も）が決め (自動で見分けない)、台帳の形 5 場合 (remote 無し・GitHub 以外・gh が失敗・Project 0 件・tasks: github-project で hirai-task 無し) で冒頭と画面下部が尋ねず exit 0・5 行以内・gh を 1 回も呼ばず、hirai-task 無しは入れ方を 1 行示し、tasks: github-project + hirai-task は冒頭が取り直しを待たず画面下部が --refresh を付けずに あなたの番 を出す / PATH に hirai-task が無くても開始時と画面下が installed_plugins.json の版が最大の行から足すプラグインを見つけ、mode.yml の引用符・行末コメントを外して読み、項目ごとにプロジェクト > ホームの順で読み、notify: orca でも開始時は 5 行以内、/update 手順 2b は末尾 / の remote でも 2.x の控えを見つけて github-project を書き痕跡が無ければ書かずホームに書かず、/init 手順 7 は ledger のときだけ台帳を作る (/bin/bash 3.2) / new-task・start-task・finish-task は形の見分けを先に行い、GitHub Project の形の節は hirai-task を呼び入れ方を示し台帳を書かず、土台は harness_ghp_* を直接呼ばない"
}

# ---------- case 2: UserPromptSubmit の 2 本は、出してよい時だけ出す ----------
# (a) context-budget.sh は閾値未満で無出力
# (b) loop-reminder.sh は進め方が loop のときだけ出す (v1.11.0)。
#     **normal での無出力が最重要**。確認しながら進めたい利用者に毎ターン「確認を求めるな」が
#     入るのは、機能ではなく害。進め方の解決は scripts/tasks-path.sh の harness_mode 1 本に
#     通しているので、置き場 6 通り (ホーム / プロジェクト / 両方 / 無し) で出す・出さないを見る。
case_2() {
  local out rc
  # 既定の閾値は 50% (v1.15.0、80% → 50% に変更)。HC_CONTEXT_THRESHOLD を指定せず境界を見る:
  # 49% は無出力、50% ちょうどで発火する。
  out="$(TMPDIR="$(mkt)" HC_CONTEXT_RATIO=0.49 bash "$HOOKS/context-budget.sh" \
        <<< '{"session_id":"smoke-under-49"}' 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then fail 2 "閾値未満 (49%) は無出力" "exit=$rc"; return; fi
  if [ -n "$out" ]; then fail 2 "閾値未満 (49%) は無出力" "出力あり: $out"; return; fi
  out="$(TMPDIR="$(mkt)" HC_CONTEXT_RATIO=0.50 bash "$HOOKS/context-budget.sh" \
        <<< '{"session_id":"smoke-at-50"}' 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then fail 2 "既定の閾値 50% ちょうどで発火" "exit=$rc"; return; fi
  if ! printf '%s' "$out" | grep -q '使用率が 50%'; then
    fail 2 "既定の閾値 50% ちょうどで発火" "出力: ${out:-無}"; return
  fi

  local lr="$HOOKS/loop-reminder.sh"
  if [ ! -f "$lr" ]; then fail 2 "loop-reminder.sh が存在する" "$lr が無い"; return; fi
  local lw h p want where bad="" n
  lw="$(mkt)"; mkdir -p "$lw/home/.claude" "$lw/proj/.claude"

  # lr_run [env=値 ...] -> hook を実行し stdout+stderr を返す (rc は $lr_rc に入れる)
  lr_rc=0
  lr_run() {
    local o
    o="$(printf '%s' '{"session_id":"loop","prompt":"次を進めて"}' \
         | env "$@" HOME="$lw/home" CLAUDE_PLUGIN_ROOT="$ROOT" CLAUDE_PROJECT_DIR="$lw/proj" \
           bash "$lr" 2>&1)"; lr_rc=$?
    printf '%s' "$o"
  }

  # <ホーム側> <プロジェクト側> <出すか yes|no> <説明>   ("-" は mode.yml を置かない)
  while read -r h p want where; do
    [ -n "$h" ] || continue
    rm -f "$lw/home/.claude/mode.yml" "$lw/proj/.claude/mode.yml"
    [ "$h" = "-" ] || printf 'mode: %s\n' "$h" > "$lw/home/.claude/mode.yml"
    [ "$p" = "-" ] || printf 'mode: %s\n' "$p" > "$lw/proj/.claude/mode.yml"
    out="$(lr_run SMOKE=1)"
    [ "$lr_rc" -eq 0 ] || bad="$bad [${where}] exit=${lr_rc}"
    if [ "$want" = "yes" ]; then
      [ -n "$out" ] || bad="$bad [${where}] loop なのに無出力"
    else
      [ -z "$out" ] || bad="$bad [${where}] 出さないはずが出力: ${out}"
    fi
  done <<'EOF'
loop   -      yes ホームのみloop
-      loop   yes プロジェクトのみloop
normal loop   yes 両方あればプロジェクト側loop
loop   normal no  両方あればプロジェクト側normal
-      -      no  どちらも無し
normal -      no  ホームのみnormal
EOF
  if [ -n "$bad" ]; then rm -rf "$lw"; fail 2 "loop のときだけ出す" "$bad"; return; fi

  # loop の中身: 3〜5 行 / 全行 [harness] 始まり / 要点 4 つ (loop・stop・subagent・確認) が揃う
  rm -f "$lw/home/.claude/mode.yml"; printf 'mode: loop\n' > "$lw/proj/.claude/mode.yml"
  out="$(lr_run SMOKE=1)"
  n="$(printf '%s\n' "$out" | grep -c . || true)"
  if [ "${n:-0}" -lt 3 ] || [ "${n:-0}" -gt 5 ]; then
    rm -rf "$lw"; fail 2 "loop の再注入は 3〜5 行" "${n} 行: $out"; return
  fi
  if [ "$(printf '%s\n' "$out" | grep -c '^\[harness\] ' || true)" != "$n" ]; then
    rm -rf "$lw"; fail 2 "全行が [harness] で始まる" "$out"; return
  fi
  for h in 'loop' 'stop' 'subagent' '確認'; do
    printf '%s' "$out" | grep -qF "$h" || bad="$bad 要点[${h}]が無い"
  done
  if [ -n "$bad" ]; then rm -rf "$lw"; fail 2 "loop の要点が揃う" "$bad -- $out"; return; fi
  local lines="$n"

  # 止める手段と fail-open: off / 壊れた mode.yml / 読めない mode.yml / 共通ライブラリ不在 /
  # 空 stdin / 壊れた JSON。いずれも exit 0 で、出力は「無い」か「4 行そのまま」のどちらか。
  out="$(lr_run HC_LOOP_REMINDER=off)"
  { [ "$lr_rc" -eq 0 ] && [ -z "$out" ]; } || bad="$bad [off] exit=${lr_rc} 出力:${out}"
  printf 'mode: LOOP\n' > "$lw/proj/.claude/mode.yml"     # 大文字は loop ではない
  out="$(lr_run SMOKE=1)"
  { [ "$lr_rc" -eq 0 ] && [ -z "$out" ]; } || bad="$bad [大文字LOOP] exit=${lr_rc} 出力:${out}"
  printf '\001garbage\002 no colon\n' > "$lw/proj/.claude/mode.yml"
  out="$(lr_run SMOKE=1)"
  { [ "$lr_rc" -eq 0 ] && [ -z "$out" ]; } || bad="$bad [壊れた mode.yml] exit=${lr_rc} 出力:${out}"
  printf 'mode: loop\n' > "$lw/proj/.claude/mode.yml"; chmod 000 "$lw/proj/.claude/mode.yml"
  out="$(lr_run SMOKE=1)"
  { [ "$lr_rc" -eq 0 ] && [ -z "$out" ]; } || bad="$bad [読めない mode.yml] exit=${lr_rc} 出力:${out}"
  chmod 644 "$lw/proj/.claude/mode.yml"
  # 共通ライブラリ (scripts/tasks-path.sh) が無い置き方では、loop でも黙って通す
  mkdir -p "$lw/plug/hooks" && cp "$lr" "$lw/plug/hooks/"
  out="$(printf '%s' '{}' | HOME="$lw/home" CLAUDE_PLUGIN_ROOT="$lw/plug" \
        CLAUDE_PROJECT_DIR="$lw/proj" bash "$lw/plug/hooks/loop-reminder.sh" 2>&1)"; rc=$?
  { [ "$rc" -eq 0 ] && [ -z "$out" ]; } || bad="$bad [ライブラリ不在] exit=${rc} 出力:${out}"
  local src
  for src in '' '{"session_id":' 'zzz'; do
    out="$(printf '%s' "$src" | HOME="$lw/home" CLAUDE_PLUGIN_ROOT="$ROOT" \
          CLAUDE_PROJECT_DIR="$lw/proj" bash "$lr" 2>&1)"; rc=$?
    n="$(printf '%s\n' "$out" | grep -c . || true)"
    { [ "$rc" -eq 0 ] && [ "${n:-0}" -eq 4 ]; } || bad="$bad [異常入力 ${src:-空}] exit=${rc} ${n} 行"
  done
  rm -rf "$lw"

  # (c) worktree-guard.sh (PreToolUse・v3.0.0。_meta.md 条 5 の唯一の例外)。`worktree: block` のとき
  # Orca の worktree でない会話からの、リポの中の git に入るファイルの編集と git commit だけを止める。
  # 止めない側 (読み取り・リポの外・git に入らない場所・git switch / checkout・worktree の会話・off / warn)
  # が崩れると、無関係な作業まで止まる (止める範囲が条 5 の例外を超える)。使い捨ての repo と
  # linked worktree で、止める 6 場合と止めない 9 場合を実挙動で見る。
  local wg="$ROOT/hooks/worktree-guard.sh" gw gm gl gout gname gwant gcase gjson gcwd gwt_env gmode
  if ! command -v jq >/dev/null 2>&1; then
    fail 2 "worktree-guard の確かめに jq が要る" "jq が無い (hook は fail-open で通すため、確かめられない)"; return
  fi
  gw="$(mkt)"; gm="$gw/main"; gl="$gw/wt"
  mkdir -p "$gm/.claude" "$gw/home" "$gw/outside"
  git -C "$gm" init -q 2>/dev/null
  printf '.tmp/\n' > "$gm/.gitignore"; printf 'x\n' > "$gm/a.txt"
  printf 'worktree: block\n' > "$gm/.claude/mode.yml"
  git -C "$gm" add -A 2>/dev/null
  git -C "$gm" -c user.name=t -c user.email=t@example.com commit -q -m init 2>/dev/null
  git -C "$gm" worktree add -q "$gl" -b smoke-wt 2>/dev/null
  mkdir -p "$gm/.tmp"
  local howto_full='やりかけの変更は先に自分の端末で commit してから worktree を作る。別のリポも Orca の作業ツリーで（orca worktree create --repo path:<登録の path> --name <名前>。登録の path は orca repo list。cd では別のリポの作業ツリーへ追えない。Orca に登録していないリポは orca repo add --path <dir> で登録する）。'
  # <名前> <期待: deny|pass> <cwd の種別: main|wt> <ORCA_WORKTREE_ID: yes|no> <worktree の値: block|off|warn> <JSON>
  while IFS='|' read -r gname gwant gcwd gwt_env gmode gjson; do
    [ -n "$gname" ] || continue
    local gdir="$gm"; [ "$gcwd" = wt ] && gdir="$gl"
    gjson="${gjson//@D@/$gdir}"; gjson="${gjson//@O@/$gw/outside}"
    if [ "$gwt_env" = yes ]; then
      gout="$(printf '%s' "$gjson" | env HOME="$gw/home" ORCA_WORKTREE_ID=wt-1 CLAUDE_PROJECT_DIR="$gdir" HC_WORKTREE="$gmode" bash "$wg" 2>&1)"; rc=$?
    else
      gout="$(printf '%s' "$gjson" | env -u ORCA_WORKTREE_ID HOME="$gw/home" CLAUDE_PROJECT_DIR="$gdir" HC_WORKTREE="$gmode" bash "$wg" 2>&1)"; rc=$?
    fi
    if [ "$rc" -ne 0 ]; then bad="$bad [guard:${gname}] exit=${rc}"; continue; fi
    if printf '%s' "$gout" | grep -q '"permissionDecision": *"deny"'; then gcase=deny; else gcase=pass; fi
    [ "$gcase" = "$gwant" ] || bad="$bad [guard:${gname}] 期待=${gwant} 実際=${gcase}: ${gout}"
    if [ "$gwant" = deny ]; then
      printf '%s' "$gout" | grep -q 'orca worktree create' || bad="$bad [guard:${gname}] worktree の作り方が出ない"
      printf '%s' "$gout" | grep -qF -- '--repo path:' || bad="$bad [guard:${gname}] 別のリポの案内（--repo path:）が出ない"
      printf '%s' "$gout" | grep -qF 'git -C <dir> commit' && bad="$bad [guard:${gname}] 古い案内（git -C <dir> commit）が残っている"
      printf '%s' "$gout" | grep -qF "$howto_full" || bad="$bad [guard:${gname}] 案内の全文（orca_howto）が出ない: ${gout}"
      printf '%s' "$gout" | grep -qF 'Orca の worktree で作業してください: orca worktree create --name <名前> --base-branch <基の branch> （作った worktree の会話で同じ操作をする）。' || bad="$bad [guard:${gname}] 拒否の文の全文が出ない: ${gout}"
    elif [ -n "$gout" ]; then bad="$bad [guard:${gname}] 通すのに出力がある: ${gout}"; fi
  done <<'EOF_GUARD'
追跡ファイルの Edit|deny|main|no|block|{"tool_name":"Edit","cwd":"@D@","tool_input":{"file_path":"@D@/a.txt"}}
git に入る新規ファイルの Write|deny|main|no|block|{"tool_name":"Write","cwd":"@D@","tool_input":{"file_path":"@D@/docs/new.md"}}
git commit|deny|main|no|block|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git commit -m x"}}
add の後ろの git commit|deny|main|no|block|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git add -A && git commit -m x"}}
ORCA_WORKTREE_ID があっても本体の checkout|deny|main|yes|block|{"tool_name":"Edit","cwd":"@D@","tool_input":{"file_path":"@D@/a.txt"}}
worktree でも ORCA_WORKTREE_ID が無い|deny|wt|no|block|{"tool_name":"Edit","cwd":"@D@","tool_input":{"file_path":"@D@/a.txt"}}
git に入らない .tmp への Write|pass|main|no|block|{"tool_name":"Write","cwd":"@D@","tool_input":{"file_path":"@D@/.tmp/r.md"}}
リポの外への Write|pass|main|no|block|{"tool_name":"Write","cwd":"@D@","tool_input":{"file_path":"@O@/memo.md"}}
git switch|pass|main|no|block|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git switch -c feat/x"}}
git checkout -b|pass|main|no|block|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git checkout -b feat/y"}}
読み取り (git log --grep commit)|pass|main|no|block|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git log --grep commit"}}
Orca の worktree の Edit|pass|wt|yes|block|{"tool_name":"Edit","cwd":"@D@","tool_input":{"file_path":"@D@/a.txt"}}
Orca の worktree の git commit|pass|wt|yes|block|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git commit -m x"}}
worktree: off|pass|main|no|off|{"tool_name":"Edit","cwd":"@D@","tool_input":{"file_path":"@D@/a.txt"}}
worktree: warn|pass|main|no|warn|{"tool_name":"Bash","cwd":"@D@","tool_input":{"command":"git commit -m x"}}
EOF_GUARD
  # 壊れた入力・空の入力でも落ちず 1 バイトも出さない (fail-open)
  for gjson in '' 'zzz' '{"tool_name":'; do
    gout="$(printf '%s' "$gjson" | env -u ORCA_WORKTREE_ID HOME="$gw/home" CLAUDE_PROJECT_DIR="$gm" HC_WORKTREE=block bash "$wg" 2>&1)"; rc=$?
    { [ "$rc" -eq 0 ] && [ -z "$gout" ]; } || bad="$bad [guard:壊れた入力 ${gjson:-空}] exit=${rc} 出力:${gout}"
  done
  # mode.yml の値を読む (env を使わない経路): block のときだけ止め、項目が無ければ通す
  gout="$(printf '%s' "{\"tool_name\":\"Edit\",\"cwd\":\"$gm\",\"tool_input\":{\"file_path\":\"$gm/a.txt\"}}" \
        | env -u ORCA_WORKTREE_ID -u HC_WORKTREE HOME="$gw/home" CLAUDE_PROJECT_DIR="$gm" bash "$wg" 2>&1)"
  printf '%s' "$gout" | grep -q '"permissionDecision": *"deny"' || bad="$bad [guard:mode.yml の worktree: block を読まない] ${gout}"
  printf 'mode: normal\n' > "$gm/.claude/mode.yml"
  gout="$(printf '%s' "{\"tool_name\":\"Edit\",\"cwd\":\"$gm\",\"tool_input\":{\"file_path\":\"$gm/a.txt\"}}" \
        | env -u ORCA_WORKTREE_ID -u HC_WORKTREE HOME="$gw/home" CLAUDE_PROJECT_DIR="$gm" bash "$wg" 2>&1)"
  [ -z "$gout" ] || bad="$bad [guard:worktree の項目が無いのに止めた] ${gout}"
  # 会話の始まり（orca-context.sh）も同じ 1 文を出す（R10.2）
  gout="$(env -u ORCA_WORKTREE_ID HOME="$gw/home" CLAUDE_PROJECT_DIR="$gm" HC_WORKTREE=block bash "$HOOKS/../scripts/orca-context.sh" 2>&1)"
  printf '%s' "$gout" | grep -qF "[harness] worktree: block — Orca の worktree ではないため、Edit・Write・NotebookEdit での git に入るファイルの編集と git commit は止まります（MCP の書き込みの道具は止めません）。orca worktree create --name <名前> で worktree を作って作業してください。${howto_full}" || bad="$bad [ctx:block の文の全文が出ない] ${gout}"
  gout="$(env -u ORCA_WORKTREE_ID HOME="$gw/home" CLAUDE_PROJECT_DIR="$gm" HC_WORKTREE=warn bash "$HOOKS/../scripts/orca-context.sh" 2>&1)"
  printf '%s' "$gout" | grep -qF "[harness] worktree: warn — Orca の worktree ではありません。並行の会話と作業ツリーが重なる恐れがあります（orca worktree create --name <名前>）。${howto_full}" || bad="$bad [ctx:warn の文の全文が出ない] ${gout}"
  git -C "$gm" worktree remove --force "$gl" 2>/dev/null
  rm -rf "$gw"
  # (c2) 守るリポの決め方・コマンド形の読み取り・jq 無し (1 巡目の直し)。block のリポ P と無印のリポ Q を置き、
  # cwd ではなく**操作の対象**のリポで決めること、`git commit` の形が崩れても落とさないこと、heredoc の本文と
  # --dry-run を止めないこと、.tmp/ と .claude/state/ を止めないこと、jq が無くても python3 で読むことを見る。
  local g2w g2p g2q g2n g2bin g2t g2i=0 g2c g2out g2got
  g2w="$(mkt)"; g2p="$g2w/P"; g2q="$g2w/Q"; g2n="$g2w/NR"
  mkdir -p "$g2p/.claude" "$g2q" "$g2n" "$g2w/home" "$g2w/bin"
  for g2c in "$g2p" "$g2q"; do
    git -C "$g2c" init -q 2>/dev/null; printf 'x\n' > "$g2c/a.txt"; git -C "$g2c" add -A 2>/dev/null
    git -C "$g2c" -c user.name=t -c user.email=t@example.com commit -q -m init 2>/dev/null
  done
  printf 'worktree: "block"  # c\n' > "$g2p/.claude/mode.yml"
  # g2 <名前> <deny|pass> <JSON> [bash の実行ファイル] [PATH]
  g2() {
    g2out="$(printf '%s' "$3" | env -u ORCA_WORKTREE_ID -u HC_WORKTREE HOME="$g2w/home" CLAUDE_PROJECT_DIR="${G2_PROJ:-$g2p}" \
             PATH="${5:-$PATH}" "${4:-bash}" "$wg" 2>&1)"; g2got=$?
    [ "$g2got" -eq 0 ] || { bad="$bad [guard2:$1] exit=${g2got}"; return; }
    if printf '%s' "$g2out" | grep -q '"permissionDecision": *"deny"'; then g2got=deny; else g2got=pass; fi
    [ "$g2got" = "$2" ] || bad="$bad [guard2:$1] 期待=$2 実際=${g2got}: ${g2out}"
  }
  g2b() { jq -nc --arg c "$1" --arg d "$2" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}'; }
  g2e() { jq -nc --arg f "$1" --arg d "$2" '{tool_name:"Edit",cwd:$d,tool_input:{file_path:$f}}'; }
  # 守るリポは操作の対象で決める (cwd ではない)
  g2 "別リポへの git -C commit (P から Q)" pass "$(g2b "git -C $g2q commit -m x" "$g2p")"
  G2_PROJ="$g2q" g2 "別リポへの git -C commit (Q から P)" deny "$(g2b "git -C $g2p commit -m x" "$g2q")"
  g2 "別リポの Edit (cwd は P)" pass "$(g2e "$g2q/a.txt" "$g2p")"
  G2_PROJ="$g2q" g2 "P の Edit (cwd は Q)" deny "$(g2e "$g2p/a.txt" "$g2q")"
  g2 "P の Edit (cwd が非リポ)" deny "$(g2e "$g2p/a.txt" "$g2n")"
  g2 "cwd が非リポの git commit" deny "$(g2b 'git commit -m x' "$g2n")"
  G2_PROJ="$g2q" g2 "cwd が非リポの git -C P commit" deny "$(g2b "git -C $g2p commit -m x" "$g2n")"
  # 止めない場所
  g2 ".tmp/ は .gitignore に無くても通す" pass "$(g2e "$g2p/.tmp/x.md" "$g2p")"
  g2 ".claude/state/ は通す" pass "$(g2e "$g2p/.claude/state/latest.md" "$g2p")"
  g2 "docs/ の新規は止める" deny "$(g2e "$g2p/docs/n.md" "$g2p")"
  g2 "--dry-run は通す" pass "$(g2b 'git commit --dry-run' "$g2p")"
  g2 "--help は通す" pass "$(g2b 'git commit --help' "$g2p")"
  g2 "heredoc の本文の git commit は通す" pass "$(g2b $'cat > .tmp/s.md <<\'EOF\'\ngit commit -m "feat: x"\nEOF' "$g2p")"
  g2 "heredoc の後ろの本物は止める" deny "$(g2b $'cat <<EOF >/dev/null\nhi\nEOF\ngit commit -m x' "$g2p")"
  # GS-3: `$` を含む path (ルート定義の users.$id.tsx など) は字義どおり読んで止める / GS-5: 引用符・$((…))・<<< の中の << は heredoc の始まりではなく、次の行の git commit を止める
  touch "$g2p/users.\$id.tsx" "$g2p/\$slug.tsx"; git -C "$g2p" add -A 2>/dev/null
  g2 'GS-3: $ を含む既存の path の Edit' deny "$(g2e "$g2p/users.\$id.tsx" "$g2p")"
  g2 'GS-3: $ で始まる新規の path の Write' deny "$(g2e "$g2p/\$slug.tsx" "$g2p")"
  g2 'GS-5: 二重引用符の中の << の次の行の commit' deny "$(g2b $'grep -n "<<EOF" x.sh\ngit commit -m x' "$g2p")"
  g2 "GS-5: 単一引用符の中の << の次の行の commit" deny "$(g2b $'echo \'<<EOF\'\ngit commit -m x' "$g2p")"
  g2 'GS-5: $((1<<FOO)) の次の行の commit' deny "$(g2b $'echo $((1<<FOO))\ngit commit -m x' "$g2p")"
  g2 'GS-5: <<< の次の行の commit' deny "$(g2b $'cat <<<hi\ngit commit -m x' "$g2p")"
  g2 'GS-5: <<-"E" の本文の commit は通す' pass "$(g2b $'cat <<-"E"\n\tgit commit -m x\n\tE\n' "$g2p")"
  # commit の形 12 + 引用符つきの空白 path の -C + バックスラッシュ改行 + &&
  while IFS= read -r g2c; do
    [ -n "$g2c" ] || continue; g2i=$((g2i + 1))
    g2 "M1-${g2i}: ${g2c}" deny "$(g2b "$g2c" "$g2p")"
  done <<'EOF_M1'
if true; then git commit -m x; fi
{ git commit -m x; }
for i in 1; do git commit -m x; done
! git commit -m x
time git commit -m x
env GIT_EDITOR=true git commit -m x
echo a | xargs git commit -m
bash -c 'git commit -m x'
/usr/bin/git commit -m x
GIT_AUTHOR_NAME="a b" git commit -m x
git --git-dir=.git --work-tree=. commit -m x
pnpm ci:local && git commit -m x
EOF_M1
  mkdir -p "$g2w/sp dir/.claude"; git -C "$g2w/sp dir" init -q 2>/dev/null; printf 'worktree: block\n' > "$g2w/sp dir/.claude/mode.yml"
  G2_PROJ="$g2q" g2 "-C の引用符つき空白 path" deny "$(g2b "git -C \"$g2w/sp dir\" commit -m x" "$g2q")"
  g2 "バックスラッシュ改行" deny "$(g2b $'git \\\ncommit -m x' "$g2p")"
  g2 "git log --grep commit は通す" pass "$(g2b 'git log --grep commit' "$g2p")"
  g2 "bash 3.2 でも止める" deny "$(g2b 'git commit -m x' "$g2p")" /bin/bash
  # jq が無いとき: python3 で読んで止める。jq も python3 も無いときは止めず (fail-open) 無出力
  for g2t in bash sh cat sed awk head git env dirname basename tr python3 mktemp grep ls uname; do
    command -v "$g2t" >/dev/null 2>&1 && ln -sf "$(command -v "$g2t")" "$g2w/bin/$g2t"
  done
  g2 "jq 無し (python3 あり) の git commit" deny "$(g2b 'git commit -m x' "$g2p")" /bin/bash "$g2w/bin"
  g2 "jq 無し (python3 あり) の Edit" deny "$(g2e "$g2p/a.txt" "$g2p")" /bin/bash "$g2w/bin"
  rm -f "$g2w/bin/python3"
  g2 "jq も python3 も無いときは止めない" pass "$(g2b 'git commit -m x' "$g2p")" /bin/bash "$g2w/bin"
  g2out="$(env -u ORCA_WORKTREE_ID -u HC_WORKTREE PATH="$g2w/bin" CLAUDE_PROJECT_DIR="$g2p" HOME="$g2w/home" /bin/bash "$ROOT/scripts/orca-context.sh" 2>&1)"
  printf '%s' "$g2out" | grep -qF '止まりません' || bad="$bad [orca-context:jq も python3 も無いのに止まると言う] ${g2out}"
  rm -rf "$g2w"
  # hooks.json が PreToolUse を worktree-guard.sh に結んでいる (hook 本体があっても結ばれていなければ働かない)
  python3 - "$ROOT/hooks/hooks.json" <<'PYEOF' || bad="$bad [hooks.json に PreToolUse の worktree-guard.sh が結ばれていない]"
import json, sys
h = json.load(open(sys.argv[1]))["hooks"].get("PreToolUse", [])
ok = any("Edit" in e.get("matcher", "") and "Bash" in e.get("matcher", "")
         and any("worktree-guard.sh" in x.get("command", "") for x in e.get("hooks", [])) for e in h)
sys.exit(0 if ok else 1)
PYEOF
  # hooks.json が Notification (matcher permission_prompt) と PermissionDenied を notify-attention.sh に結んでいる
  python3 - "$ROOT/hooks/hooks.json" <<'PYEOF' || bad="$bad [hooks.json に Notification(permission_prompt) と PermissionDenied の notify-attention.sh が結ばれていない]"
import json, sys
h = json.load(open(sys.argv[1]))["hooks"]
def wired(ev, matcher):
    return any(e.get("matcher", "") == matcher
               and any("notify-attention.sh" in x.get("command", "") for x in e.get("hooks", [])) for e in h.get(ev, []))
sys.exit(0 if wired("Notification", "permission_prompt") and wired("PermissionDenied", "") else 1)
PYEOF
  # 見張り (PreToolUse) と開始の 1 行 (SessionStart) の制限は 30 秒 (5 秒では、負荷の平均 269 の機械で 6.3 秒かかって打ち切られ、Write が止まらずに通った・2026-11-24)。
  # 秒と、打ち切られたときの動き (通る) が README にある
  local hk_bad=""
  hook_secs() { python3 -I -c 'import json,sys
h=json.load(open(sys.argv[1]))["hooks"]
print(" ".join(str(x.get("timeout")) for e in h.get(sys.argv[2],[]) for x in e.get("hooks",[]) if sys.argv[3] in x.get("command","")))' "$1" "$2" "$3"; }
  hk_bad="$(hook_secs "$ROOT/hooks/hooks.json" PreToolUse worktree-guard.sh)/$(hook_secs "$ROOT/hooks/hooks.json" SessionStart session-start.sh)"
  [ "$hk_bad" = "30/30" ] || bad="$bad [見張りと開始の 1 行の制限が 30 秒でない] PreToolUse/SessionStart=${hk_bad}"
  { grep -qF '見張り（`worktree-guard.sh`）の制限は 30 秒' "$ROOT/README.md" && grep -qF '打ち切られた操作は通ります' "$ROOT/README.md"; } \
    || bad="$bad [README に見張りの制限の秒と、打ち切られたときの動きが無い]"
  # 知らせの hook 3 本 (Notification・StopFailure・PermissionDenied) の制限も 30 秒 (打ち切られると何も出さずに知らせが消える)
  hk_bad="$(hook_secs "$ROOT/hooks/hooks.json" Notification notify-attention.sh)/$(hook_secs "$ROOT/hooks/hooks.json" StopFailure notify-attention.sh)/$(hook_secs "$ROOT/hooks/hooks.json" PermissionDenied notify-attention.sh)"
  [ "$hk_bad" = "30/30/30" ] || bad="$bad [知らせの hook の制限が 30 秒でない] Notification/StopFailure/PermissionDenied=${hk_bad}"
  # 6 巡目: guard の入れ子の worktree・heredoc・日本語・大小の path・別 worktree、orca-context のサブディレクトリ表示。壊した複製 4 通りで FAIL することも見る。
  local r6g; r6g="$(r6_suite guard)"; [ -z "$r6g" ] || bad="$bad [6 巡目の guard・orca-context] $r6g"
  # 機能の切り替え (tasks・worktree・notify) を settings.json の env で読む (HM-R2)。壊した複製で FAIL することも見る
  local r6h; r6h="$(r6_suite hm)"; [ -z "$r6h" ] || bad="$bad [HM-R2 機能の切り替え] $r6h"
  if [ -n "$bad" ]; then fail 2 "止める手段と fail-open" "$bad"; return; fi

  pass 2 "context-budget.sh は既定の閾値 50% (v1.15.0) を境に 49% 無出力・50% ちょうどで発火 / loop-reminder.sh は置き場 6 通りで loop のときだけ ${lines} 行を出し normal では 1 バイトも出さない (要点 4 つ入り・全行 [harness] 始まり) / HC_LOOP_REMINDER=off・大文字 LOOP・壊れた/読めない mode.yml・共通ライブラリ不在でも exit 0 無出力 / worktree-guard.sh は worktree: block のとき、Orca の worktree でない会話からの git に入るファイルの Edit・Write と git commit を止めて worktree の作り方を出し (6 場合)、.tmp・リポの外・git switch・git checkout -b・読み取り・Orca の worktree の編集と commit・off・warn は通し (9 場合)、壊れた入力は fail-open、mode.yml の項目で働き、hooks.json の PreToolUse に結ばれている / 守るリポは cwd ではなく操作の対象 (git -C・Edit の file_path) で決め (別リポ・cwd が非リポ 7 場合)、git commit の形 12 と引用符つき -C・バックスラッシュ改行を止め、heredoc の本文・--dry-run・--help・.tmp/・.claude/state/ は止めず、/bin/bash 3.2 でも止め、jq 無しは python3 で読み、どちらも無ければ止めずに orca-context が「止まりません」と言う / block が環境変数・ホーム・対象とその祖先の mode.yml のどこにも無ければ git も awk も呼ばずに抜け、あれば漏らさず止める / hook の制限は 見張り・開始の 1 行・知らせの 3 本とも 30 秒"
}

# ---------- case 3: 閾値超過で 1 度だけ発火 ----------
case_3() {
  local td first second
  td="$(mkt)"
  first="$(TMPDIR="$td" HC_CONTEXT_RATIO=0.85 bash "$HOOKS/context-budget.sh" <<< '{"session_id":"smoke-over"}' 2>&1)"
  second="$(TMPDIR="$td" HC_CONTEXT_RATIO=0.85 bash "$HOOKS/context-budget.sh" <<< '{"session_id":"smoke-over"}' 2>&1)"
  rm -rf "$td"
  if ! printf '%s' "$first" | grep -q '/tkm-harness:state save'; then fail 3 "閾値超過で 1 度だけ発火" "1 回目が無出力"; return; fi
  if [ -n "$second" ]; then fail 3 "閾値超過で 1 度だけ発火" "2 回目も出力: $second"; return; fi

  # --- 画面下部と自動処理が同じ使用率を出す (v1.9.0 の不具合の再発検査) ---------------
  # v1.9.0 は画面下部が Claude Code の済みの百分率をそのまま出し、hook は
  # 「直近のトークン数 ÷ 200,000 固定」で計算していた。窓が 1,000,000 の会話では
  # 画面下部 17% / hook 83% と同じ瞬間に矛盾する 2 つの数字が出た。
  # 同じ量 (input + cache 作成 + cache 読み + output) と同じ窓を与えて、両者の値が
  # 1 の位まで一致することを窓 2 通り × 使用率 5 通りで確かめる。
  # 窓サイズは画面下部の入力 JSON にしか無いため、画面下部 → 控え → hook の受け渡しも同時に検査する。
  local ct in_t out_t win want sl_p hk_p tr bad3=""
  ct="$(mkt)"
  while read -r in_t out_t win want; do
    [ -n "$in_t" ] || continue
    tr="$ct/tr-${in_t}-${win}.jsonl"
    # usage の中に iterations[] があっても、数えるのは最初の 1 組だけ (実物と同じ形にしてある)
    printf '{"type":"assistant","message":{"usage":{"input_tokens":%s,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":%s,"server_tool_use":{"web_search_requests":0},"iterations":[{"input_tokens":999999,"output_tokens":999999}]}}}\n' \
      "$in_t" "$out_t" > "$tr"
    # 画面下部: 窓サイズを観測して控えに書く。表示の ctx は共通ライブラリで計算した値。
    sl_p="$(printf '{"session_id":"pair","context_window":{"total_input_tokens":%s,"total_output_tokens":%s,"context_window_size":%s,"used_percentage":%s}}' \
              "$in_t" "$out_t" "$win" "$want" \
            | TMPDIR="$ct" NO_COLOR=1 CLAUDE_PROJECT_DIR="$ct" HARNESS_UPDATE_CHECK=off \
              bash "$ROOT/scripts/statusline.sh" 2>/dev/null | sed -n '1s/.*ctx \([0-9]*\)%.*/\1/p')"
    # 自動処理: 控えから窓サイズを読む。閾値を最小にして使用率そのものを取り出す。
    hk_p="$(printf '{"session_id":"pair","transcript_path":"%s"}' "$tr" \
            | TMPDIR="$ct" HC_CONTEXT_THRESHOLD=0.0001 bash "$HOOKS/context-budget.sh" 2>/dev/null \
            | sed -n 's/.*使用率が \([0-9]*\)%.*/\1/p')"
    rm -f "$ct/claude-harness-lite/ctx-pair.fired"
    [ "$sl_p" = "$want" ] || bad3="$bad3 [in=${in_t} out=${out_t} 窓=${win}] 画面下部=${sl_p:-無}(期待 ${want})"
    [ "$hk_p" = "$want" ] || bad3="$bad3 [in=${in_t} out=${out_t} 窓=${win}] 自動処理=${hk_p:-無}(期待 ${want})"
  done <<'EOF'
168000 2000 1000000 17
168000 2000 200000 85
40000 0 200000 20
999999 1 1000000 100
1000 0 200000 1
EOF
  if [ -n "$bad3" ]; then rm -rf "$ct"; fail 3 "画面下部と自動処理は同じ使用率を出す" "$bad3"; return; fi

  # 窓サイズが分からないとき (控えも env も無い) は 200,000 とみなす。
  # 併せて HC_CONTEXT_WINDOW の明示指定が控えより優先されることも見る。
  local nw
  rm -rf "$ct/claude-harness-lite"
  nw="$(printf '{"session_id":"nowin","transcript_path":"%s"}' "$ct/tr-168000-1000000.jsonl" \
        | TMPDIR="$ct" HC_CONTEXT_THRESHOLD=0.0001 bash "$HOOKS/context-budget.sh" 2>/dev/null \
        | sed -n 's/.*使用率が \([0-9]*\)%.*/\1/p')"
  [ "$nw" = "85" ] || bad3="$bad3 窓不明の既定=${nw:-無}(期待 85 = 170000/200000)"
  nw="$(printf '{"session_id":"envwin","transcript_path":"%s"}' "$ct/tr-168000-1000000.jsonl" \
        | TMPDIR="$ct" HC_CONTEXT_WINDOW=1000000 HC_CONTEXT_THRESHOLD=0.0001 \
          bash "$HOOKS/context-budget.sh" 2>/dev/null \
        | sed -n 's/.*使用率が \([0-9]*\)%.*/\1/p')"
  [ "$nw" = "17" ] || bad3="$bad3 HC_CONTEXT_WINDOW 指定=${nw:-無}(期待 17)"

  # --- 窓推定 (v1.15.0): 控えも env も無く、使用トークンが 200,000 を超えるときは
  # 窓を 1,000,000 と推定し、表示に「（推定）」を添える。推定してもなお超える (1,000,000 超) ときは
  # 窓サイズ不明として発火しない (誤発火より沈黙)。HC_CONTEXT_WINDOW の明示は推定より優先する。
  rm -rf "$ct/claude-harness-lite"
  local tr_est="$ct/tr-est-300000.jsonl" tr_unk="$ct/tr-est-1200000.jsonl" est
  printf '{"type":"assistant","message":{"usage":{"input_tokens":300000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0,"server_tool_use":{"web_search_requests":0},"iterations":[{"input_tokens":999999,"output_tokens":999999}]}}}\n' > "$tr_est"
  printf '{"type":"assistant","message":{"usage":{"input_tokens":1200000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0,"server_tool_use":{"web_search_requests":0},"iterations":[{"input_tokens":999999,"output_tokens":999999}]}}}\n' > "$tr_unk"

  est="$(printf '{"session_id":"est-300k","transcript_path":"%s"}' "$tr_est" \
        | TMPDIR="$ct" HC_CONTEXT_THRESHOLD=0.0001 bash "$HOOKS/context-budget.sh" 2>/dev/null)"
  printf '%s' "$est" | grep -q '使用率が 30%' || bad3="$bad3 窓推定 (300000/1000000)=${est:-無}(期待 使用率が 30%)"
  printf '%s' "$est" | grep -q '窓 1000000 tokens（推定）' || bad3="$bad3 窓推定の表示=${est:-無}(期待 窓 1000000 tokens（推定）)"

  est="$(printf '{"session_id":"est-1200k","transcript_path":"%s"}' "$tr_unk" \
        | TMPDIR="$ct" HC_CONTEXT_THRESHOLD=0.0001 bash "$HOOKS/context-budget.sh" 2>/dev/null)"
  [ -z "$est" ] || bad3="$bad3 推定してもなお超過 (1200000)=出力あり(期待 無出力): $est"

  est="$(printf '{"session_id":"est-explicit","transcript_path":"%s"}' "$tr_est" \
        | TMPDIR="$ct" HC_CONTEXT_WINDOW=200000 HC_CONTEXT_THRESHOLD=0.0001 \
          bash "$HOOKS/context-budget.sh" 2>/dev/null)"
  printf '%s' "$est" | grep -q '使用率が 150%' || bad3="$bad3 HC_CONTEXT_WINDOW 明示時は推定しない=${est:-無}(期待 使用率が 150%)"
  printf '%s' "$est" | grep -q '（推定）' && bad3="$bad3 明示指定なのに（推定）が付いた: $est"

  # 異常入力 (空 stdin / 壊れた JSON / transcript が無い) でも黙って exit 0
  local src3 rc3 out
  for src3 in '' '{"session_id":' 'zzz' '{"session_id":"x","transcript_path":"/nope/none.jsonl"}'; do
    out="$(printf '%s' "$src3" | TMPDIR="$ct" bash "$HOOKS/context-budget.sh" 2>&1)"; rc3=$?
    [ "$rc3" -eq 0 ] || bad3="$bad3 [異常入力 ${src3}] exit=${rc3}"
    [ -z "$out" ] || bad3="$bad3 [異常入力 ${src3}] 出力あり: ${out}"
  done
  rm -rf "$ct"
  if [ -n "$bad3" ]; then fail 3 "窓サイズ不明時の既定 / 推定 / 異常入力" "$bad3"; return; fi

  pass 3 "context-budget.sh は 0.85 で 1 度発火し 2 度目は沈黙 / 画面下部と自動処理が同じ使用率 (窓 200k・1M × 5 通りで一致) / 窓が分からず 200,000 以下なら 200,000 とみなし HC_CONTEXT_WINDOW が優先 / 200,000 超なら 1,000,000 と推定し（推定）を表示 (v1.15.0) / 推定してもなお超えれば窓サイズ不明として無出力 / 空 stdin・壊れた JSON・transcript 不在でも無出力 exit 0"
}

# ---------- case 4: T0 予算 (警告 6,000 tokens / 上限 10,000 tokens) ----------
# 配布物としての T0 は rules/ 直下の frontmatter 無し + 導入先に置く CLAUDE.md 雛形。
# 雛形は v1.7.0 で templates/CLAUDE.md へ移した (プラグイン直下に置くと plugin validate が
# 「root の CLAUDE.md は project context として読まれない」と警告するため)。/init が配る対象で
# あることは変わらないので、T0 の計測対象からは外さない。
case_4() {
  local total=0 files=() f bytes tokens warn=""
  [ -f "$ROOT/templates/CLAUDE.md" ] && files+=("$ROOT/templates/CLAUDE.md")
  if [ -d "$ROOT/rules" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      has_paths_key "$f" || files+=("$f")
    done < <(find "$ROOT/rules" -maxdepth 1 -name '*.md' 2>/dev/null | sort)
  fi
  if [ "${#files[@]}" -eq 0 ]; then
    fail 4 "T0 予算 <= ${T0_BUDGET_MAX} tokens" "templates/CLAUDE.md / rules/*.md が未作成のため測定不可"; return
  fi
  for f in "${files[@]}"; do
    bytes="$(wc -c < "$f" 2>/dev/null | tr -d ' ')"
    total=$(( total + ${bytes:-0} ))
  done
  tokens=$(( total / 3 ))
  if [ "$tokens" -gt "$T0_BUDGET_MAX" ]; then
    fail 4 "T0 予算 <= ${T0_BUDGET_MAX} tokens" "${tokens} tokens (${total} bytes / ${#files[@]} file) -- 既存 1 件を T1/T2 へ降格するまで T0 に追加しない"; return
  fi
  if [ "$tokens" -gt "$T0_BUDGET_WARN" ]; then
    echo "WARN  case 4: T0 常時ロード ${tokens} tokens が警告線 ${T0_BUDGET_WARN} を超えた (上限 ${T0_BUDGET_MAX})。余裕があるうちに降格候補 1 件を決める"
    warn=" / WARN: ${T0_BUDGET_WARN} 超過 (上限 ${T0_BUDGET_MAX})"
  fi

  # 二重ロード検出。project scope と user scope の両方に同じ rule があると T0 は倍になり、
  # 警告線 6,000 を無言で割る。/init が使う scripts/scope-check.sh がその重なりを止める。
  local sc td out
  sc="$ROOT/scripts/scope-check.sh"
  if [ ! -f "$sc" ]; then fail 4 "scope-check.sh が存在する" "$sc が無い"; return; fi
  if [ $(( tokens * 2 )) -le "$T0_BUDGET_WARN" ]; then
    fail 4 "二重ロードは警告線に届く (検出の前提)" "倍でも $(( tokens * 2 )) <= ${T0_BUDGET_WARN}"; return
  fi
  td="$(mkt)"; mkdir -p "$td/proj/rules" "$td/home/rules"
  cp "$ROOT"/rules/*.md "$td/proj/rules/" 2>/dev/null
  # (a) 片側だけなら無警告
  out="$(bash "$sc" "$td/proj" "$td/home" 2>&1)"
  if [ -n "$out" ]; then rm -rf "$td"; fail 4 "片側だけなら無警告" "出力あり: $out"; return; fi
  # (b) 両側に同名があれば警告 + 重なったファイル名 + 消し方を出す
  cp "$ROOT"/rules/*.md "$td/home/rules/" 2>/dev/null
  out="$(bash "$sc" "$td/proj" "$td/home" 2>&1)"
  # (c) 同じ場所を 2 回渡した時 (ホーム直下で開いた等) は重複扱いしない
  local same; same="$(bash "$sc" "$td/proj" "$td/proj" 2>&1)"
  rm -rf "$td"
  if ! printf '%s\n' "$out" | grep -q '同じルールが 2 か所にあります'; then
    fail 4 "二重ロードを警告する" "警告が出ない: $out"; return
  fi
  if ! printf '%s\n' "$out" | grep -q 'core.md'; then
    fail 4 "重なったファイル名を出す" "core.md が出ない: $out"; return
  fi
  if ! printf '%s\n' "$out" | grep -q '^     rm .*rules/core.md$'; then
    fail 4 "消し方を出す" "rm の行が出ない: $out"; return
  fi
  if [ -n "$same" ]; then fail 4 "同一パスは重複扱いしない" "出力あり: $same"; return; fi

  # (d) 台帳の二重存在。移行 (/update 手順 2) で 1 件だけ同名衝突が残ると、docs/ 側だけが
  # 読まれて .claude/ 側は誰にも見られないまま更新され続ける。取りこぼしをここで止める。
  local dl q1 q2
  dl="$(mkt)"; mkdir -p "$dl/docs/tasks" "$dl/.claude/tasks" "$dl/home"
  : > "$dl/docs/tasks/list.md"
  q1="$(bash "$sc" "$dl/.claude" "$dl/home" "$dl" 2>&1)"
  : > "$dl/.claude/tasks/list.md"
  q2="$(bash "$sc" "$dl/.claude" "$dl/home" "$dl" 2>&1)"
  rm -rf "$dl"
  if [ -n "$q1" ]; then fail 4 "台帳が 1 か所なら無警告" "出力あり: $q1"; return; fi
  if ! printf '%s\n' "$q2" | grep -q 'タスク一覧表が 2 か所にあります'; then
    fail 4 "台帳の二重存在を警告する" "警告が出ない: $q2"; return
  fi

  # /add-rule と /rules-audit が見るルールの置き場。プロジェクト側を決め打ちすると
  # 全プロジェクト共通 (/init user) に置いた利用者に対し「既存ルール 0 件・予算 0 tokens」と
  # 誤判定し、重複ルールを素通しさせる (v1.0.0 の実害)。在る側を返すことを 4 通りで確かめる。
  local rw got want2 where2 h p
  rw="$(mkt)"; mkdir -p "$rw/home" "$rw/proj"
  while read -r h p want2 where2; do
    [ -n "$h" ] || continue
    rm -rf "$rw/home/.claude" "$rw/proj/.claude"; mkdir -p "$rw/home/.claude" "$rw/proj/.claude"
    [ "$h" = "-" ] || mkdir -p "$rw/home/.claude/rules"
    [ "$p" = "-" ] || mkdir -p "$rw/proj/.claude/rules"
    got="$(HOME="$rw/home" bash -c '. "$1/scripts/tasks-path.sh"; harness_rules_dir "$2"' _ "$ROOT" "$rw/proj")"
    case "$want2" in
      home) want2="$rw/home/.claude/rules" ;;
      proj) want2="$rw/proj/.claude/rules" ;;
    esac
    if [ "$got" != "$want2" ]; then
      rm -rf "$rw" "$td"; fail 4 "ルールの置き場は在る側 (${where2})" "期待=${want2} 実測=${got:-無}"; return
    fi
  done <<'EOF'
yes -   home ホームのみ
-   yes proj プロジェクトのみ
yes yes proj 両方あればプロジェクト側
-   -   proj どちらも無ければ新規作成先
EOF
  rm -rf "$rw"
  pass 4 "T0 常時ロード ${tokens} tokens (警告 ${T0_BUDGET_WARN} / 上限 ${T0_BUDGET_MAX}, ${#files[@]} file / ${total} bytes)${warn} / 二重ロード ($(( tokens * 2 ))) は scope-check.sh が警告 / 台帳が docs と .claude の 2 か所に在れば警告 / ルールの置き場は 4 通りとも在る側を返す"
}

# ---------- case 5: 層違反検出 (T0 は許可リストのファイルだけ / 本数 <= T0_MAX) ----------
case_5() {
  local n=0 f base names="" unexpected="" missing="" want
  if [ ! -d "$ROOT/rules" ]; then
    fail 5 "T0 rule は許可リストのみ" "rules/ が未作成のため測定不可"; return
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    has_paths_key "$f" && continue
    base="$(basename "$f")"
    n=$(( n + 1 )); names="$names $base"
    case " $T0_ALLOWLIST " in *" $base "*) ;; *) unexpected="$unexpected $base" ;; esac
  done < <(find "$ROOT/rules" -maxdepth 1 -name '*.md' 2>/dev/null | sort)
  if [ "$n" -eq 0 ]; then fail 5 "T0 rule は許可リストのみ" "rules/*.md が 0 件 (未作成)"; return; fi
  if [ -n "$unexpected" ]; then
    fail 5 "T0 rule は許可リスト (${T0_ALLOWLIST}) のみ" "想定外の T0 rule:${unexpected}"; return
  fi
  for want in $T0_ALLOWLIST; do
    case "$names " in *" $want "*) ;; *) missing="$missing $want" ;; esac
  done
  if [ -n "$missing" ]; then
    fail 5 "T0 rule は許可リスト (${T0_ALLOWLIST}) のみ" "許可リストが T0 に不在:${missing}"; return
  fi
  if [ "$n" -gt "$T0_MAX" ]; then fail 5 "T0 rule <= ${T0_MAX} 本" "${n} 本:${names}"; return; fi

  # 承認の規範は 3 点セットで成り立つ — T0 にカードの語 (ここ) / T1 からポインタ (ここ) /
  # T2 に本体と記入例 (case 10)。T0 側だけ消えると、コマンドを経由しない承認
  # (会話の中でのタスク着手や仕様変更の提案) が素通りする。承認は全作業に起きるので T0 に置く。
  local core="$ROOT/rules/core.md" it bad5="" nline
  if [ ! -f "$core" ]; then fail 5 "rules/core.md が存在する" "無い"; return; fi
  nline="$(grep -c '承認はカードで求める' "$core" | tr -d ' ')"
  if [ "${nline:-0}" -eq 0 ]; then
    bad5="承認の 1 行が core.md に無い"
  else
    # T0 に置いてよいのはカードの語と 1 行目の形まで。本体を書き写して T0 を太らせない (2 行以内)。
    # その 1 件が占める物理行数 = 見出し行 + 次の箇条書き/空行/見出しに当たるまでの続き行。
    local own
    own="$(awk '
      f && (/^- / || /^[[:space:]]*$/ || /^#/) { exit }
      f { n++ }
      /承認はカードで求める/ { f = 1; n = 1 }
      END { print n + 0 }
    ' "$core")"
    if [ "${own:-0}" -gt 2 ]; then
      bad5="$bad5 core.md:承認の記述が ${own} 行 (2 行以内。本体は T2 へ)"
    fi
    for it in $APPROVAL_ITEMS; do
      grep -qF "$it" "$core" || bad5="$bad5 core.md:[${it}]が無い"
    done
  fi
  # _meta.md 条 5 は承認された全文 (2026-11-23。例外は worktree: block の 1 つだけ) のまま。
  # 例外の範囲 (編集と git commit まで・読み取り / リポの外 / git に入らない場所 / branch の切り替えは止めない)
  # と失効条件が欠けると、止める hook が条 5 の許す範囲を超える。語を 1 つ変えても落ちるよう全文で比べる。
  local meta5_want meta5_got
  meta5_want='5. **機械強制は不可逆操作のみ**: `settings.json` の `deny` / `ask` と hook で止めてよいのは「間違えたら戻せない」操作だけ。本条が禁じているのは**止める**仕組みなので、context を注ぐだけの hook（reminder / 表示）は対象外。例外は 1 つ — `.claude/settings.json` の `env` で `TKM_HARNESS_WORKTREE=block` にしたリポ（移行の間は `.claude/mode.yml` の `worktree: block` も）では、Orca の worktree でない会話からの、リポの中の git に入るファイルの編集と `git commit` を止めてよい（並行の会話が同じ作業ツリーを触る事故を、編集の時点で止める）。読み取り・リポの外（`~/.claude` の記憶の置き場など）と git に入らない場所への書き込み・branch の切り替えは止めない。例外の失効: そのリポが `TKM_HARNESS_WORKTREE=block` を外したとき'
  meta5_got="$(grep -m1 '^5\. \*\*機械強制は不可逆操作のみ' "$ROOT/rules/_meta.md" 2>/dev/null)"
  [ "$meta5_got" = "$meta5_want" ] || bad5="$bad5 _meta.md 条 5 が承認された全文と違う: ${meta5_got:-無}"
  # T1 (タスク・設計の承認を扱う層) から T2 へのポインタ
  local tk="$ROOT/rules/tasks.md"
  if [ ! -f "$tk" ]; then bad5="$bad5 rules/tasks.md が無い"
  elif ! grep -qF "$APPROVAL_TEMPLATE" "$tk"; then
    bad5="$bad5 tasks.md:承認テンプレートへのポインタが無い"
  fi
  # GitHub Project の形の立ち上げ手順 (タスク管理の機能の T2): 4 手順・自動化 On 5 本 (設定値つき)・Off 6 本・ビュー 8 枚・画面でしか付けられない 3 つ
  local ps="$ROOT/docs/rules-reference/project-setup.md" it badps=""
  if [ ! -f "$ps" ]; then badps="project-setup.md が無い"
  else
    for it in 'is:pr' '階層表示' '並べ替え' 'グループ化' '## 1. 立ち上げの 4 手順' '## 6. ビュー 8 枚'; do
      grep -qF -- "$it" "$ps" || badps="$badps [${it}]が無い"
    done
    # 章ごとに区切って数える (別の章に同じ語があっても通さない)
    sec() { awk -v h="$1" '$0 ~ "^## "h"\\." {f=1;next} /^## /{f=0} f' "$ps"; }
    [ "$(sec 1 | grep -cE '^[1-4]\. ')" -eq 4 ] || badps="$badps 1章:番号つきの手順が 4 本でない"
    [ "$(sec 3 | grep -cE '^\| (Item added to project|Pull request linked to issue|Item closed|Auto-add to project|Auto-add sub-issues to project) ')" -eq 5 ] || badps="$badps 3章:On の自動化の表が 5 本でない"
    [ "$(sec 3 | grep -cE '^\| (Pull request merged|Auto-close issue|Item reopened|Code changes requested|Code review approved|Auto-archive items) ')" -eq 6 ] || badps="$badps 3章:Off の自動化の表が 6 本でない"
    sec 3 | grep -E '^\| Item added to project ' | grep -qF 'Set Status = 承認待ち' && sec 3 | grep -E '^\| Item added to project ' | grep -q 'issue だけ' || badps="$badps 3章:Item added の設定値(issue だけ・承認待ち)が無い"
    sec 3 | grep -E '^\| Pull request linked to issue ' | grep -qF 'Set Status = レビュー中' || badps="$badps 3章:Pull request linked の設定値(レビュー中)が無い"
    sec 3 | grep -E '^\| Item closed ' | grep -qF 'Set Status = 完了' && sec 3 | grep -E '^\| Item closed ' | grep -q 'issue だけ' || badps="$badps 3章:Item closed の設定値(issue だけ・完了)が無い"
    sec 3 | grep -E '^\| Auto-add to project ' | grep -qF 'is:pr' || badps="$badps 3章:Auto-add の設定値(is:pr)が無い"
    [ "$(sec 6 | grep -E '^\| ' | grep -v '^|---' | grep -vc '^| ビュー')" -eq 8 ] || badps="$badps 6章:ビューの表が 8 行でない"
  fi
  if [ -n "$bad5" ]; then fail 5 "承認は T0 に名前 / T1 からポインタ" "$bad5"; return; fi
  if [ -n "$badps" ]; then fail 5 "project-setup.md の立ち上げ手順・自動化・ビュー" "$badps"; return; fi
  # T2 は形を区別して書く (台帳と GitHub Project の 2 つの形。既定の形は無い): 承認の型の記入例は台帳 (list.md) を指さず、task-ledger.md は 2 つの形の区別を冒頭に持つ
  local rr="$ROOT/docs/rules-reference" badt2=""
  grep -qE 'list\.md|docs/tasks/|task-[0-9<]' "$rr/approval-template.md" && badt2="$badt2 approval-template.md が list.md を指す"
  grep -E 'list\.md|docs/tasks/|task-[0-9<]' "$rr/git-and-pr.md" | grep -vF '台帳の形' | grep -q . && badt2="$badt2 git-and-pr.md が形の区別なく list.md を指す"
  grep -n 'list.md' "$ROOT/docs/draft/README.md" | grep -vF '台帳の形' | grep -vF '一覧表を持つ形' | grep -q . && badt2="$badt2 docs/draft/README.md が形の区別なく list.md を指す行を持つ"
  grep -qF '2 つの形の区別' "$rr/task-ledger.md" || badt2="$badt2 task-ledger.md に 2 つの形の区別が無い"
  if [ -n "$badt2" ]; then fail 5 "T2 は形を区別して書く (台帳の形が既定・GitHub Project は足すプラグイン)" "$badt2"; return; fi

  pass 5 "T0 層の rule は許可リストどおり ${n} 本 <= ${T0_MAX} (${names# }) / core.md に承認の 1 行 (カードの 7 語入り・2 行以内) / _meta.md 条 5 は承認された全文 (例外は worktree: block の 1 つ) / tasks.md から T2 テンプレートへのポインタ / project-setup.md に 4 手順・自動化 On 5 本と Off 6 本・ビュー 8 枚・画面でしか付けられない 3 つ / T2 は 2 つの形を区別して書く"
}

# ---------- case 6: 数の予算 (hook<=6 / skill<=3 / smoke case<=10。command は v2.7.0 で上限を外し、数だけ出す) ----------
# hook は hooks/*.sh だけを数える (hooks.json は宣言であって hook スクリプトではない)。
# skill は skills/<名前>/SKILL.md を数える。本体は呼ばれた時だけ読まれるが name と
# description は常に載るため、数を予算で抑える (rules/_meta.md 「数の予算」)。
case_6() {
  local hooks cmds skills cases
  hooks="$(find "$ROOT/hooks" -maxdepth 1 -name '*.sh' 2>/dev/null | wc -l | tr -d ' ')"
  cmds="$(find "$ROOT/commands" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l | tr -d ' ')"
  skills="$(find "$ROOT/skills" -maxdepth 2 -name 'SKILL.md' 2>/dev/null | wc -l | tr -d ' ')"
  cases="$(grep -c '^case_[0-9][0-9]*()' "$here/smoke.sh" 2>/dev/null | tr -d ' ')"
  # hook の上限は 6 (5 → 6)。2 つのプラグインを 1 つにして、タスク管理の機能の hook coordinator-load.sh
  # (コーディネーターの会話だけの PostToolUse) が同じプラグインに入ったため (heyapro-app #2042)。
  local hook_max=6
  local msg="hook=${hooks}/${hook_max} command=${cmds} skill=${skills}/3 smoke case=${cases}/10"
  if [ "${hooks:-0}" -gt "$hook_max" ] || [ "${skills:-0}" -gt 3 ] || [ "${cases:-0}" -gt 10 ]; then
    fail 6 "数の予算" "$msg"; return
  fi

  # 数えるだけでは「消えた」「壊れた」に気づけない。同梱する skill が実在し、
  # frontmatter の name がフォルダ名と一致し、description を持つことまで見る。
  # 説明文は毎セッション載る (rules/_meta.md 「数の予算」) ので、
  # 壊れた skill は予算だけ食って何もしない状態になる。
  local want sf nm ds bad6=""
  # skill は 3 件 (grilling・context-engineering と、タスク管理の機能の github-project)。
  for want in grilling context-engineering github-project; do
    sf="$ROOT/skills/$want/SKILL.md"
    if [ ! -f "$sf" ]; then bad6="$bad6 ${want}:SKILL.md が無い"; continue; fi
    nm="$(awk 'NR==1&&$0!="---"{exit} NR>1&&/^---[[:space:]]*$/{exit} sub(/^name:[[:space:]]*/,""){print;exit}' "$sf")"
    ds="$(awk 'NR==1&&$0!="---"{exit} NR>1&&/^---[[:space:]]*$/{exit} /^description:[[:space:]]*./{print "ok";exit}' "$sf")"
    [ "$nm" = "$want" ] || bad6="$bad6 ${want}:name=${nm:-無し}"
    [ "$ds" = "ok" ] || bad6="$bad6 ${want}:description 無し"
  done
  # context-engineering は「公式を調べて書く」ことが存在意義なので、出典 URL が消えたら意味が無い。
  local ce="$ROOT/skills/context-engineering/references/official-sources.md" u
  if [ ! -f "$ce" ]; then
    bad6="$bad6 context-engineering:references/official-sources.md が無い"
  else
    for u in 'anthropic.com/engineering/effective-context-engineering-for-ai-agents' \
             'code.claude.com/docs/en/memory' 'code.claude.com/docs/en/skills' \
             'code.claude.com/docs/en/context-window'; do
      grep -qF "$u" "$ce" || bad6="$bad6 出典[${u}]が無い"
    done
  fi
  if [ -n "$bad6" ]; then fail 6 "同梱 skill が実在し出典を持つ" "不備:$bad6"; return; fi

  pass 6 "数の予算 ${msg} / 同梱 skill 3 件 (タスク管理の機能の github-project を含む) の name はフォルダ名と一致し description を持つ / 出典 URL 4 件が残っている"
}

# 更新検知 case (7/8) 用の作業 dir を組む。プラグインと同じ配置 (hooks/ scripts/ VERSION) にする。
#   curl スタブは「通信が起きたら $tmp/curl-called が生える」ことで通信の有無を可視化する。
setup_update_env() {
  local tmp="$1"
  mkdir -p "$tmp/hooks" "$tmp/scripts" "$tmp/bin" || return 1
  cp "$HOOKS/session-start.sh" "$tmp/hooks/" || return 1
  cp "$ROOT/scripts/update-check.sh" "$tmp/scripts/" || return 1
  cp "$ROOT/scripts/tasks-path.sh" "$tmp/scripts/" 2>/dev/null
  cat > "$tmp/bin/curl" <<EOF
#!/usr/bin/env bash
: > "$tmp/curl-called"
exit 1
EOF
  chmod +x "$tmp/bin/curl"
}

# run_session_start <plugin_root> <tmpdir> <HARNESS_UPDATE_CHECK 値> -> hook を実行し stdout+stderr を返す
run_session_start() {
  local tmp="$1" td="$2" chk="$3"
  PATH="$tmp/bin:$PATH" TMPDIR="$td" CLAUDE_PLUGIN_ROOT="$tmp" CLAUDE_PROJECT_DIR="$tmp" \
    HARNESS_UPDATE_CHECK="$chk" HARNESS_UPDATE_URL="http://127.0.0.1:9/VERSION" \
    bash "$tmp/hooks/session-start.sh" 2>&1
}

# run_statusline <plugin_root> <tmpdir> <stdin JSON> [HC_STATUSLINE_NOTICE] [HARNESS_UPDATE_CHECK]
#   -> 画面下部の 1 行を返す。
# HARNESS_UPDATE_CHECK は smoke 冒頭で off に export しているので、既定 on を明示的に上書きして渡す。
# curl スタブを PATH の先頭に置いたまま呼ぶ。statusline が通信すれば $tmp/curl-called が生える。
run_statusline() {
  local tmp="$1" td="$2" json="$3" notice="${4:-on}" chk="${5:-on}"
  printf '%s' "$json" | PATH="$tmp/bin:$PATH" TMPDIR="$td" NO_COLOR=1 CLAUDE_PROJECT_DIR="$tmp" TKM_HARNESS_TASKS=ledger \
    HARNESS_UPDATE_URL="http://127.0.0.1:9/VERSION" HC_STATUSLINE_NOTICE="$notice" \
    HARNESS_UPDATE_CHECK="$chk" bash "$ROOT/scripts/statusline.sh" 2>&1
}

# expect_notice <出力> <期待するお知らせ (空なら「何も出さない」)> -> 一致で rc 0、違えば理由を stdout
# お知らせは 2 行目の設定リンクの**後ろ**に出る。該当なしでも設定リンクは必ず残る。
expect_notice() {
  local out="$1" want="$2" why l2
  why="$(sl_shape "$out")" || { printf '%s' "$why"; return 1; }
  l2="$(printf '%s\n' "$out" | sed -n '2p')"
  if [ -n "$want" ]; then
    case "$l2" in
      "$SL_LINK    $want") return 0 ;;
      *) printf '2 行目が [リンク + %s] でない: %s' "$want" "$l2"; return 1 ;;
    esac
  fi
  case "$out" in
    *更新あり*|*きりの良いところで*) printf 'お知らせが出ている: %s' "$out"; return 1 ;;
  esac
  # 該当なしのときは 2 行目が設定リンクだけになる (リンクは常時表示なので消えてはいけない)
  if [ "$l2" != "$SL_LINK" ]; then printf '2 行目が設定リンクだけではない: %s' "$l2"; return 1; fi
  # 1 行目は従来どおり「やること <N>」で終わる
  case "$out" in
    *"やること "*) return 0 ;;
    *) printf '1 行目が やること <N> で終わっていない: %s' "$out"; return 1 ;;
  esac
}

# ---------- case 7: VERSION の形式 / キャッシュが新しい時は通信も出力もしない ----------
case_7() {
  local tmp td dir ver out stamp_before stamp_after
  if [ ! -f "$ROOT/VERSION" ]; then fail 7 "VERSION が semver 1 行" "VERSION が存在しない"; return; fi
  if [ "$(grep -c . "$ROOT/VERSION" | tr -d ' ')" != "1" ]; then
    fail 7 "VERSION が semver 1 行" "1 行ではない"; return
  fi
  ver="$(head -1 "$ROOT/VERSION" | tr -d '\r')"
  if ! printf '%s' "$ver" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    fail 7 "VERSION が semver 1 行" "semver ではない: $ver"; return
  fi

  tmp="$(mkt)"; td="$(mkt)"
  if ! setup_update_env "$tmp"; then rm -rf "$tmp" "$td"; fail 7 "更新検知の作業 dir 構築" "cp 失敗"; return; fi
  . "$ROOT/scripts/update-check.sh" 2>/dev/null
  dir="$(export TMPDIR="$td"; harness_update_cache_dir "$tmp")"
  mkdir -p "$dir"
  printf '%s\n' "$ver" > "$tmp/VERSION"

  # (a) キャッシュが新しい (stamp = 現在時刻) 時は通信も出力もしない
  printf '%s' "$ver" > "$dir/latest"
  date +%s > "$dir/stamp"
  stamp_before="$(cat "$dir/stamp")"
  out="$(run_session_start "$tmp" "$td" "on")"
  sleep 0.3
  stamp_after="$(cat "$dir/stamp" 2>/dev/null)"
  if [ -e "$tmp/curl-called" ]; then rm -rf "$tmp" "$td"; fail 7 "キャッシュが新しい時は通信しない" "curl が呼ばれた"; return; fi
  if [ "$stamp_before" != "$stamp_after" ]; then rm -rf "$tmp" "$td"; fail 7 "キャッシュが新しい時は通信しない" "stamp が更新された"; return; fi
  if printf '%s' "$out" | grep -q '更新あり'; then rm -rf "$tmp" "$td"; fail 7 "同版では無出力" "更新あり が出た: $out"; return; fi

  # (b) HARNESS_UPDATE_CHECK=off なら、新版が届いていて期限切れでも通信も表示もしない
  printf '%s' "99.0.0" > "$dir/latest"
  rm -f "$dir/stamp"
  out="$(run_session_start "$tmp" "$td" "off")"
  sleep 0.3
  if [ -e "$tmp/curl-called" ]; then rm -rf "$tmp" "$td"; fail 7 "off で通信しない" "curl が呼ばれた"; return; fi
  if [ -e "$dir/stamp" ]; then rm -rf "$tmp" "$td"; fail 7 "off で通信しない" "stamp が作られた"; return; fi
  if printf '%s' "$out" | grep -q '更新あり'; then rm -rf "$tmp" "$td"; fail 7 "off で無出力" "更新あり が出た: $out"; return; fi

  rm -rf "$tmp" "$td"

  # (c) 更新後の入れ替え (v1.13.0)。**既定 off が最重要** — opt-in していない利用者の
  # 導入先が、セッションを開いただけで 1 バイトでも変わってはいけない。そのうえで
  # opt-in したときは「版が変わった回だけ」「プラグイン所有の 3 本だけ」を入れ替え、
  # 利用者所有 (rules / settings.json / CLAUDE.md / 台帳) には触らないことを見る。
  local sw sp out7 bad7="" f7
  sw="$(mkt)"; sp="$sw/plug"
  mkdir -p "$sp/hooks" "$sw/proj/.claude/rules" "$sw/proj/docs/tasks" "$sw/home/.claude" "$sw/td"
  cp -R "$ROOT/scripts" "$sp/" 2>/dev/null
  cp "$HOOKS/session-start.sh" "$sp/hooks/" 2>/dev/null
  printf '9.9.0\n' > "$sp/VERSION"
  # 導入先: プラグイン所有の複製が古い状態 + 利用者所有のファイル一式
  printf '#!/usr/bin/env bash\n# statusLine (2 行)\necho OLD-statusline\n' > "$sw/proj/.claude/statusline.sh"
  printf '# 台帳 / 設計 draft / 事故記録\n# OLD tasks-path\n'     > "$sw/proj/.claude/tasks-path.sh"
  printf '# 決まりごと\n'                             > "$sw/proj/.claude/rules/core.md"
  printf '{"statusLine":{"command":"x"}}\n'           > "$sw/proj/.claude/settings.json"
  printf '# CLAUDE\n'                                 > "$sw/proj/CLAUDE.md"
  printf '| 1 | 未着手 | やること |\n'                > "$sw/proj/docs/tasks/list.md"
  printf 'mode: normal\n'                             > "$sw/proj/.claude/mode.yml"
  cp -R "$sw/proj" "$sw/orig"
  # run_sync <mode.yml の中身> -> セッション冒頭を 1 回動かして出力を返す (通信はしない)
  run_sync() {
    printf '%s' "$1" > "$sw/proj/.claude/mode.yml"
    HOME="$sw/home" TMPDIR="$sw/td" HARNESS_UPDATE_CHECK=off \
      CLAUDE_PLUGIN_ROOT="$sp" CLAUDE_PROJECT_DIR="$sw/proj" \
      bash "$sp/hooks/session-start.sh" 2>&1
  }
  # 1) 既定 (auto_sync を書いていない) では何も起きない
  out7="$(run_sync 'mode: normal
')"
  printf '%s' "$out7" | grep -q '入れ替えました' && bad7="$bad7 既定で入れ替えの報告が出た"
  for f7 in .claude/statusline.sh .claude/tasks-path.sh; do
    cmp -s "$sw/orig/$f7" "$sw/proj/$f7" || bad7="$bad7 既定で ${f7} が書き換わった"
  done
  [ -e "$sw/proj/.claude/context-usage.sh" ] && bad7="$bad7 既定で context-usage.sh が新設された"
  ls "$sw/proj/.claude"/*.bak >/dev/null 2>&1 && bad7="$bad7 既定で .bak が作られた"
  [ -d "$sw/td/claude-harness-lite" ] && bad7="$bad7 既定で版の控えが作られた"
  # 2) opt-in すると入れ替わる。中身が違うものは .bak に控えてから。
  out7="$(run_sync 'mode: normal
auto_sync: on
')"
  printf '%s' "$out7" | grep -q '入れ替えました' || bad7="$bad7 opt-in で報告が出ない: $out7"
  for f7 in statusline.sh tasks-path.sh context-usage.sh; do
    cmp -s "$sp/scripts/$f7" "$sw/proj/.claude/$f7" || bad7="$bad7 opt-in で ${f7} が配布版になっていない"
  done
  grep -q 'OLD-statusline' "$sw/proj/.claude/statusline.sh.bak" 2>/dev/null \
    || bad7="$bad7 元の statusline.sh が .bak に控えられていない"
  [ -x "$sw/proj/.claude/statusline.sh" ] || bad7="$bad7 入れ替え後に実行できない"
  # 3) 利用者所有は 1 バイトも変わらない (mode.yml は検査側で書き換えているので対象外)
  for f7 in .claude/rules/core.md .claude/settings.json CLAUDE.md docs/tasks/list.md; do
    cmp -s "$sw/orig/$f7" "$sw/proj/$f7" || bad7="$bad7 利用者所有の ${f7} が書き換わった"
  done
  # 4) 版が同じ回は何もしない (手を入れた複製もその版のうちは上書きしない)
  printf '#!/usr/bin/env bash\n# statusLine (2 行)\necho USER-EDIT\n' > "$sw/proj/.claude/statusline.sh"
  out7="$(run_sync 'mode: normal
auto_sync: on
')"
  printf '%s' "$out7" | grep -q '入れ替えました' && bad7="$bad7 同じ版で 2 度目の入れ替えが走った"
  grep -q 'USER-EDIT' "$sw/proj/.claude/statusline.sh" || bad7="$bad7 同じ版なのに上書きされた"
  # 5) 版が上がった回だけ、また入れ替わる
  printf '9.9.1\n' > "$sp/VERSION"
  out7="$(run_sync 'mode: normal
auto_sync: on
')"
  printf '%s' "$out7" | grep -q '入れ替えました' || bad7="$bad7 新しい版で入れ替えが走らない: $out7"
  cmp -s "$sp/scripts/statusline.sh" "$sw/proj/.claude/statusline.sh" \
    || bad7="$bad7 新しい版で配布版に戻っていない"
  grep -q 'USER-EDIT' "$sw/proj/.claude/statusline.sh.bak" 2>/dev/null \
    || bad7="$bad7 直前の内容が .bak に残っていない"
  # 6) HC_AUTO_SYNC=off は mode.yml より優先 / 壊れた環境でも exit 0
  printf '# statusLine (2 行)\nx' > "$sw/proj/.claude/statusline.sh"
  printf 'mode: normal\nauto_sync: on\n' > "$sw/proj/.claude/mode.yml"
  printf '9.9.2\n' > "$sp/VERSION"
  HC_AUTO_SYNC=off HOME="$sw/home" TMPDIR="$sw/td" HARNESS_UPDATE_CHECK=off \
    CLAUDE_PLUGIN_ROOT="$sp" CLAUDE_PROJECT_DIR="$sw/proj" \
    bash "$sp/hooks/session-start.sh" >/dev/null 2>&1
  grep -q '^x$' "$sw/proj/.claude/statusline.sh" || bad7="$bad7 HC_AUTO_SYNC=off が効かない"
  printf 'not a semver\n' > "$sp/VERSION"
  run_sync 'mode: normal
auto_sync: on
' >/dev/null 2>&1 || bad7="$bad7 VERSION が壊れていると exit 0 で抜けない"
  # 7) 控えを取れないときは入れ替えない (戻り道が無いまま書き換えない)。
  #    導入先を書き込み禁止にして .bak を作れなくする。root は権限を素通りするので飛ばす。
  if [ "$(id -u 2>/dev/null || printf 0)" != 0 ]; then
    mkdir -p "$sw/ro/.claude"
    printf '# statusLine (2 行)\nRO-SENTINEL\n'                  > "$sw/ro/.claude/statusline.sh"
    printf 'mode: normal\nauto_sync: on\n'  > "$sw/ro/.claude/mode.yml"
    printf '9.9.3\n' > "$sp/VERSION"
    chmod 555 "$sw/ro/.claude"
    HOME="$sw/home" TMPDIR="$sw/td2" HARNESS_UPDATE_CHECK=off \
      CLAUDE_PLUGIN_ROOT="$sp" CLAUDE_PROJECT_DIR="$sw/ro" \
      bash "$sp/hooks/session-start.sh" >/dev/null 2>&1 \
      || bad7="$bad7 控えを作れない環境で exit 0 にならない"
    chmod 755 "$sw/ro/.claude"
    grep -q 'RO-SENTINEL' "$sw/ro/.claude/statusline.sh" \
      || bad7="$bad7 控えを作れないのに入れ替えた"
    [ -e "$sw/ro/.claude/statusline.sh.bak" ] && bad7="$bad7 控えが無いのに .bak ができた"
  fi
  unset -f run_sync
  rm -rf "$sw"
  if [ -n "$bad7" ]; then fail 7 "更新後の入れ替えは既定 off で、版が変わった回だけ 3 本を揃える" "$bad7"; return; fi

  pass 7 "VERSION=${ver} は semver 1 行 / キャッシュ有効時と off 指定は通信も出力もしない / 更新後の入れ替えは既定 off (opt-in しなければ導入先は 1 バイトも変わらず .bak も版の控えも作られない)、opt-in 時はプラグイン所有の 3 本だけを版が変わった回に揃えて .bak に控え、rules・settings.json・CLAUDE.md・台帳には触らず、同じ版では何もせず、控えを作れないときは入れ替えず、HC_AUTO_SYNC=off と壊れた VERSION でも exit 0"
}

# ---------- case 8: 新版キャッシュのみ通知し、semver を数値比較する ----------
case_8() {
  local tmp td dir out want failed=0 local_v cached_v expect
  tmp="$(mkt)"; td="$(mkt)"
  if ! setup_update_env "$tmp"; then rm -rf "$tmp" "$td"; fail 8 "更新検知の作業 dir 構築" "cp 失敗"; return; fi
  . "$ROOT/scripts/update-check.sh" 2>/dev/null
  dir="$(export TMPDIR="$td"; harness_update_cache_dir "$tmp")"
  mkdir -p "$dir"

  # local / cached / 通知を期待するか (yes|no) の 5 組
  while read -r local_v cached_v expect; do
    [ -n "$local_v" ] || continue
    printf '%s\n' "$local_v" > "$tmp/VERSION"
    printf '%s' "$cached_v" > "$dir/latest"
    date +%s > "$dir/stamp"          # 期限内にして通信を起こさない
    out="$(run_session_start "$tmp" "$td" "on")"
    want="[harness] 更新あり v${local_v} → v${cached_v} (/tkm-harness:update で適用)"
    if [ "$expect" = "yes" ]; then
      if ! printf '%s\n' "$out" | grep -qF "$want"; then
        fail 8 "新版で 1 行通知" "local=${local_v} cached=${cached_v} で期待行が無い: $out"; failed=1; break
      fi
      if [ "$(printf '%s\n' "$out" | grep -c '更新あり')" != "1" ]; then
        fail 8 "新版で 1 行通知" "local=${local_v} cached=${cached_v} で 1 行ではない: $out"; failed=1; break
      fi
    else
      if printf '%s\n' "$out" | grep -q '更新あり'; then
        fail 8 "同版 / 旧版では無通知" "local=${local_v} cached=${cached_v} で通知が出た: $out"; failed=1; break
      fi
    fi
  done <<'EOF'
0.1.0 0.2.0 yes
0.1.0 0.1.0 no
0.2.0 0.1.0 no
0.9.0 0.10.0 yes
0.10.0 0.9.0 no
1.9.0 1.10.0 yes
1.10.0 1.9.0 no
EOF

  # 画面下部 2 行目のお知らせ。SessionStart が置いた控えを statusline が読むだけで、通信は起きない。
  # 上から順に 1 つだけ出し (1 更新あり > 2 context 高 > 何も出さない)、設定リンクは常時残る。
  local flag why; flag="$(update_flag_path "$td" "$tmp")"
  local up='更新あり → /tkm-harness:update' ctxmsg='きりの良いところで /tkm-harness:state save'
  local j_low='{"model":{"display_name":"X"},"context_window":{"used_percentage":12}}'
  local j_high='{"model":{"display_name":"X"},"context_window":{"used_percentage":85}}'
  while [ "$failed" -eq 0 ]; do
    # --- 新版が届いている状態を作る ---
    printf '%s\n' "0.1.0" > "$tmp/VERSION"; printf '%s' "0.2.0" > "$dir/latest"; date +%s > "$dir/stamp"
    run_session_start "$tmp" "$td" "on" >/dev/null
    if [ ! -s "$flag" ]; then fail 8 "SessionStart が更新の控えを置く" "$flag が無い"; failed=1; break; fi
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_low")" "$up")"; then
      fail 8 "優先 1: 更新あり" "$why"; failed=1; break
    fi
    # 両方該当でも更新が勝つ
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_high")" "$up")"; then
      fail 8 "優先 1 は context 高より強い" "$why"; failed=1; break
    fi
    # 枠ごと止める
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_high" off)" "")"; then
      fail 8 "HC_STATUSLINE_NOTICE=off でお知らせだけ止まり設定リンクは残る" "$why"; failed=1; break
    fi
    # 更新の知らせだけ止める (context 高は残る)
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_high" on off)" "$ctxmsg")"; then
      fail 8 "HARNESS_UPDATE_CHECK=off で更新の知らせだけ止まる" "$why"; failed=1; break
    fi

    # --- 最新版になった状態 (控えは消える) ---
    printf '%s\n' "0.2.0" > "$tmp/VERSION"; printf '%s' "0.2.0" > "$dir/latest"; date +%s > "$dir/stamp"
    run_session_start "$tmp" "$td" "on" >/dev/null
    if [ -e "$flag" ]; then fail 8 "最新版なら控えを消す" "$flag が残っている"; failed=1; break; fi
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_high")" "$ctxmsg")"; then
      fail 8 "優先 2: context 高" "$why"; failed=1; break
    fi
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_low")" "")"; then
      fail 8 "どちらでもなければ区切りごと出さない" "$why"; failed=1; break
    fi
    # 既定の閾値は 50% (v1.15.0、80% → 50% に変更)。HC_CONTEXT_THRESHOLD 未指定のまま境界を見る。
    local j_49='{"model":{"display_name":"X"},"context_window":{"used_percentage":49}}'
    local j_50='{"model":{"display_name":"X"},"context_window":{"used_percentage":50}}'
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_49")" "")"; then
      fail 8 "既定の閾値 50%: 49% ではお知らせを出さない" "$why"; failed=1; break
    fi
    if ! why="$(expect_notice "$(run_statusline "$tmp" "$td" "$j_50")" "$ctxmsg")"; then
      fail 8 "既定の閾値 50%: 50% ちょうどでお知らせを出す" "$why"; failed=1; break
    fi
    # 閾値は HC_CONTEXT_THRESHOLD で動く (割合でも百分率でも受ける)
    if ! why="$(expect_notice "$(HC_CONTEXT_THRESHOLD=0.90 run_statusline "$tmp" "$td" "$j_high")" "")"; then
      fail 8 "閾値 0.90 なら 85% では出さない" "$why"; failed=1; break
    fi
    if ! why="$(expect_notice "$(HC_CONTEXT_THRESHOLD=10 run_statusline "$tmp" "$td" "$j_low")" "$ctxmsg")"; then
      fail 8 "閾値 10 (百分率) なら 12% で出す" "$why"; failed=1; break
    fi
    break
  done

  # 更新あり控えの鍵分けの回帰: 同じ TMPDIR (機械 1 台) を共有する 2 つの案件で、片方にだけ更新ありの控えを
  # 作っても、もう片方の画面下には出ない (鍵がプロジェクトのパスで分かれているため)。
  # v1.14.2/v1.16.0 のような版違いの併用で「無関係な案件の更新あり」が出た実害の再現形。
  if [ "$failed" -eq 0 ]; then
    local projB flagA flagB
    projB="$(mkt)"
    printf '%s\n' "0.2.0" > "$tmp/VERSION"; printf '%s' "0.2.0" > "$dir/latest"; date +%s > "$dir/stamp"
    run_session_start "$tmp" "$td" "on" >/dev/null   # $tmp は最新版 = 控えは作らない
    flagA="$(update_flag_path "$td" "$tmp")"
    flagB="$(update_flag_path "$td" "$projB")"
    if [ "$flagA" = "$flagB" ]; then
      fail 8 "案件ごとにフラグの鍵が分かれる" "$tmp と $projB が同じパスになった: $flagA"
      failed=1
    else
      mkdir -p "$(dirname "$flagB")" && : > "$flagB"   # 別案件 (projB) だけに更新ありを装う
      if printf '%s\n' "$(run_statusline "$tmp" "$td" "$j_low")" | grep -q '更新あり'; then
        fail 8 "他案件の控えを自分の更新ありと読まない" "$tmp の画面下に $projB 分の通知が出た"
        failed=1
      fi
    fi
    rm -rf "$projB"
  fi

  # plugin_root と project_root を実際に別のパスにして session-start.sh を走らせる回帰。
  # run_session_start は両方を同じ $tmp に揃えるため、この 1 回だけは手で分ける —
  # 揃えたままだと「project_root で鍵を作る」と「plugin_root で鍵を作る」のどちらの実装でも
  # 同じ結果になり、退行を検出できない。
  if [ "$failed" -eq 0 ]; then
    local plugD projD tdD flagD_want flagD_wrong plugDdir
    plugD="$(mkt)"; projD="$(mkt)"; tdD="$(mkt)"
    mkdir -p "$plugD/hooks" "$plugD/scripts"
    cp "$HOOKS/session-start.sh" "$plugD/hooks/" 2>/dev/null
    cp "$ROOT/scripts/update-check.sh" "$ROOT/scripts/tasks-path.sh" "$plugD/scripts/" 2>/dev/null
    printf '0.1.0\n' > "$plugD/VERSION"
    plugDdir="$(TMPDIR="$tdD" bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_update_cache_dir \"$plugD\"")"
    mkdir -p "$plugDdir"
    printf '0.2.0' > "$plugDdir/latest"
    date +%s > "$plugDdir/stamp"
    PATH="$tmp/bin:$PATH" TMPDIR="$tdD" CLAUDE_PLUGIN_ROOT="$plugD" CLAUDE_PROJECT_DIR="$projD" \
      HARNESS_UPDATE_CHECK=on HARNESS_UPDATE_URL="http://127.0.0.1:9/VERSION" \
      bash "$plugD/hooks/session-start.sh" >/dev/null 2>&1
    flagD_want="$(update_flag_path "$tdD" "$projD")"   # 期待: project_root で鍵を作る
    flagD_wrong="$(update_flag_path "$tdD" "$plugD")"  # 退行: plugin_root で鍵を作る
    if [ ! -s "$flagD_want" ]; then
      fail 8 "更新ありの控えは project_root で鍵を作る (plugin_root != project_root)" \
        "plugin_root=${plugD} project_root=${projD} で ${flagD_want} が無い"; failed=1
    elif [ "$flagD_want" != "$flagD_wrong" ] && [ -s "$flagD_wrong" ]; then
      fail 8 "更新ありの控えは project_root だけに置かれる" \
        "plugin_root 側の鍵 (${flagD_wrong}) にも控えができた"; failed=1
    fi
    rm -rf "$plugD" "$projD" "$tdD"
  fi

  if [ -e "$tmp/curl-called" ]; then
    fail 8 "期限内は通信しない (statusline も含む)" "curl が呼ばれた"; failed=1
  fi
  rm -rf "$tmp" "$td"
  [ "$failed" -eq 0 ] || return

  # tasks: github-project と、更新あり・入れ替えの通知が同時に出る最悪の場合でも 5 行以内。
  # case 1 は形の単体、case 7/8 は更新検知単体しか見ていないので、ここで組み合わせる。
  # 偽の hirai-task (PATH の先頭) が line で 1 行を返す。
  local wtmp wtd wbin wout wlines badw=""
  wtmp="$(mkt)"; wtd="$(mkt)"; wbin="$wtmp/bin"
  mkdir -p "$wtmp/hooks" "$wtmp/scripts" "$wbin"
  cp "$HOOKS/session-start.sh" "$wtmp/hooks/" 2>/dev/null
  cp "$ROOT/scripts/update-check.sh" "$ROOT/scripts/tasks-path.sh" "$wtmp/scripts/" 2>/dev/null
  git -C "$wtmp" init -q 2>/dev/null
  printf '0.1.0\n' > "$wtmp/VERSION"
  printf '#!/usr/bin/env bash\n[ "$1" = is-coordinator ] && exit 1\n[ "$1" = line ] && [ -z "${2:-}" ] && echo "1（承認 1・裁定 0・取り込み 0）／進行中 1／待ち解け —"\nexit 0\n' > "$wbin/hirai-task"
  chmod +x "$wbin/hirai-task"
  local wudir; wudir="$(TMPDIR="$wtd" bash -c ". \"$wtmp/scripts/update-check.sh\"; harness_update_cache_dir \"$wtmp\"")"
  mkdir -p "$wudir"
  printf '0.2.0' > "$wudir/latest"
  date +%s > "$wudir/stamp"
  # 入れ替え (sync) の行も一緒に出るようにする (auto_sync: on + 導入先の複製が旧いまま) —
  # これで 3 つの常時行 + 更新あり + 入れ替え = 条件つきの行が全部出る真の最悪 (5 行) になる。
  mkdir -p "$wtmp/.claude"
  printf 'mode: normal\nauto_sync: on\ntasks: github-project\n' > "$wtmp/.claude/mode.yml"
  printf '#!/usr/bin/env bash\n# statusLine (2 行)\necho OLD\n' > "$wtmp/.claude/statusline.sh"
  printf '# 台帳 / 設計 draft / 事故記録\n# OLD\n' > "$wtmp/.claude/tasks-path.sh"
  wout="$(HOME="$wtmp/home" PATH="$wbin:$PATH" TMPDIR="$wtd" CLAUDE_PLUGIN_ROOT="$wtmp" \
        CLAUDE_PROJECT_DIR="$wtmp" HARNESS_UPDATE_CHECK=on bash "$wtmp/hooks/session-start.sh" 2>&1 </dev/null | cat)"
  wlines="$(printf '%s\n' "$wout" | grep -c . || true)"
  printf '%s' "$wout" | grep -q '入れ替えました' || badw="$badw 入れ替えの行が出ていない (真の最悪を作れていない): $wout"
  [ "${wlines:-0}" -le 5 ] || badw="$badw github-project + 更新あり + 入れ替え を同時に出すと 5 行を超えた: ${wlines} 行 -- $wout"
  printf '%s' "$wout" | grep -qF 'Project: あなたの番' || badw="$badw Project の行が出ていない: $wout"
  printf '%s' "$wout" | grep -q '更新あり' || badw="$badw 更新ありの行が出ていない: $wout"
  rm -rf "$wtmp" "$wtd"
  if [ -n "$badw" ]; then fail 8 "github-project と更新あり・入れ替えの行が全部出ても 5 行以内" "$badw"; return; fi

  # 6 巡目: hirai-task の行の絞り (worktree で入れた行・別のリポの行)・更新の知らせが 1 行・
  # coordinator があっても前回の続きは latest.md・cwd が違う画面下。壊した複製 5 通りで FAIL することも見る。
  local r6u; r6u="$(r6_suite update)"
  if [ -n "$r6u" ]; then fail 8 "hirai-task の行の絞り・更新の知らせ・開始時と画面下" "$r6u"; return; fi

  pass 8 "新版のみ 1 行通知 / 同版・旧版は無通知 / 0.9.0 < 0.10.0 と 1.9.0 < 1.10.0 を数値比較 / 画面下部 2 行目は設定リンクを常時出しつつ お知らせは 更新あり > context 高 > 無表示 の順に 1 つだけ (off で停止・閾値可変・通信なし) / 既定の閾値 50% (v1.15.0) を境に 49% 無出力・50% でお知らせを出す / フラグの鍵は案件 (CLAUDE_PROJECT_DIR) ごとに分かれ、plugin_root と project_root が別のパスでも project_root 側だけに置かれ、他案件の更新ありは漏れない / tasks: github-project の行と更新あり・入れ替えの行が同時に出ても 5 行以内 / hirai-task の行は worktree で入れても本体・別 worktree から当たり別のリポの行は採らず、更新の知らせは 1 行・前回の続きは coordinator でなく latest.md・cwd が違う画面下も会話のリポで引く (壊した複製 5 通りで FAIL)"
}

# ---------- case 9: マニフェストが妥当な JSON で、版が VERSION と一致する ----------
# 不一致だと更新検知 (VERSION 基準) と /plugin update (plugin.json 基準) が別の版を指し、
# 「更新あり」の通知が嘘になる。
case_9() {
  local f ver pver PM="$ROOT"
  for f in .claude-plugin/plugin.json .claude-plugin/marketplace.json hooks/hooks.json templates/settings.json \
           .claude-plugin/plugin.json; do
    if [ ! -f "$ROOT/$f" ]; then fail 9 "マニフェストが存在する" "$f が無い"; return; fi
    if ! python3 -m json.tool "$ROOT/$f" >/dev/null 2>&1; then
      fail 9 "マニフェストが妥当な JSON" "$f が JSON として読めない"; return
    fi
  done
  ver="$(head -1 "$ROOT/VERSION" 2>/dev/null | tr -d '\r')"
  pver="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version",""))' \
          "$ROOT/.claude-plugin/plugin.json" 2>/dev/null)"
  if [ "$pver" != "$ver" ]; then
    fail 9 "plugin.json の version が VERSION と一致" "VERSION=${ver} plugin.json=${pver}"; return
  fi

  # 更新の知らせの取得先は決め打ちしない (TKM-R5.2)。HARNESS_UPDATE_URL > known_marketplaces.json の配布元の source。
  # github・git (github.com) は https://raw.githubusercontent.com/<owner>/<repo>/main/VERSION、dir・file 無し・
  # 読めない JSON は空 (通信しない)。配る系列は main 1 本。
  local uhome uout ubad="" ucase
  uhome="$(mkt)"; mkdir -p "$uhome/.claude/plugins"
  for ucase in \
    'github|{"tkm-harness":{"source":{"source":"github","repo":"acme/fork"}}}|https://raw.githubusercontent.com/acme/fork/main/VERSION' \
    'git|{"tkm-harness":{"source":{"source":"git","url":"https://github.com/acme/fork2.git"}}}|https://raw.githubusercontent.com/acme/fork2/main/VERSION' \
    'dir|{"tkm-harness":{"source":{"source":"directory","path":"/work/tkm-harness"}}}|' \
    '別の配布元だけ|{"other":{"source":{"source":"github","repo":"acme/other"}}}|' \
    'broken|not json|' ; do
    printf '%s' "$(printf '%s' "$ucase" | cut -d'|' -f2)" > "$uhome/.claude/plugins/known_marketplaces.json"
    uout="$(env -i HOME="$uhome" PATH="$PATH" bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_update_url" 2>/dev/null)"
    [ "$uout" = "$(printf '%s' "$ucase" | cut -d'|' -f3)" ] || ubad="$ubad [$(printf '%s' "$ucase" | cut -d'|' -f1): [$uout]]"
  done
  rm -f "$uhome/.claude/plugins/known_marketplaces.json"
  uout="$(env -i HOME="$uhome" PATH="$PATH" bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_update_url" 2>/dev/null)"
  [ -z "$uout" ] || ubad="$ubad [file 無し: [$uout]]"
  printf '%s' '{"mine":{"source":{"source":"github","repo":"acme/mine"}}}' > "$uhome/.claude/plugins/known_marketplaces.json"
  uout="$(env -i HOME="$uhome" PATH="$PATH" HARNESS_MARKETPLACE_NAME=mine bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_update_url" 2>/dev/null)"
  [ "$uout" = "https://raw.githubusercontent.com/acme/mine/main/VERSION" ] || ubad="$ubad [HARNESS_MARKETPLACE_NAME: [$uout]]"
  uout="$(env -i HOME="$uhome" PATH="$PATH" HARNESS_UPDATE_URL=http://example.invalid/V bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_update_url" 2>/dev/null)"
  [ "$uout" = "http://example.invalid/V" ] || ubad="$ubad [HARNESS_UPDATE_URL の上書き: [$uout]]"
  rm -rf "$uhome"
  if [ -n "$ubad" ]; then fail 9 "更新の URL は配布元の source から組む (github・git・dir・file 無しの 4 通り)" "$ubad"; return; fi
  grep -qE 'thirai-classlab|hirai-method-lite' "$ROOT/scripts/update-check.sh" && { fail 9 "update-check.sh に持ち主・リポの名前を書かない" "$(grep -nE 'thirai-classlab|hirai-method-lite' "$ROOT/scripts/update-check.sh" | head -1)"; return; }

  # カタログ (marketplace.json) は 1 つのプラグイン tkm-harness (source "./"・owner.name tkm-harness)。
  # 版は VERSION と plugin.json と一致し、plugin.json に dependencies・repository は無い (fork がそのまま使える)。
  # entry 名は update-check.sh の HARNESS_ENTRY_NAME と同じ。控えの置き場 (ghp-path.sh の HARNESS_GHP_ID) は
  # Claude Code が entry 名とカタログ名から作るディレクトリ名 (<entry 名>-<カタログ名>) と同じ。
  local cat want_id ename_const ghp_id mname
  cat="$(python3 - "$ROOT/.claude-plugin/marketplace.json" "$ROOT/.claude-plugin/plugin.json" "$ROOT/VERSION" <<'PYEOF' 2>&1
import json, sys
d = json.load(open(sys.argv[1]))
base = json.load(open(sys.argv[2]))
ver = open(sys.argv[3]).read().strip()
errs = []
names = [e.get("name") for e in d.get("plugins", [])]
if names != ["tkm-harness"]:
    errs.append("entry が tkm-harness 1 つでない: %s" % names)
e = (d.get("plugins") or [{}])[0]
if d.get("name") != "tkm-harness": errs.append("カタログの name が tkm-harness でない: %r" % d.get("name"))
if (d.get("owner") or {}).get("name") != "tkm-harness": errs.append("owner.name が tkm-harness でない: %r" % d.get("owner"))
if e.get("source") != "./": errs.append("source が ./ でない: %r" % (e.get("source"),))
if not (e.get("version") == base.get("version") == ver): errs.append("版がそろわない: catalog=%s plugin.json=%s VERSION=%s" % (e.get("version"), base.get("version"), ver))
if (d.get("metadata") or {}).get("version") != ver: errs.append("metadata.version が VERSION と違う")
if base.get("name") != "tkm-harness": errs.append("plugin.json の name が tkm-harness でない")
for k in ("dependencies", "repository", "homepage"):
    if k in base: errs.append("plugin.json に %s がある (fork がそのまま使えない)" % k)
print("ERR " + " / ".join(errs) if errs else "OK\t%s" % d.get("name", ""))
PYEOF
)"
  case "$cat" in
    OK*) ;;
    *) fail 9 "カタログは 1 つのプラグイン tkm-harness で、plugin.json の版・名前・依存なしが一致する" "$cat"; return ;;
  esac
  mname="$(printf '%s' "$cat" | cut -f2)"
  ename_const="$(sed -n 's/^HARNESS_ENTRY_NAME="\(.*\)"$/\1/p' "$ROOT/scripts/update-check.sh" | head -1)"
  if [ "$ename_const" != "tkm-harness" ]; then
    fail 9 "entry 名が update-check.sh の HARNESS_ENTRY_NAME と一致 (tkm-harness)" "update-check.sh=${ename_const:-無}"; return
  fi
  want_id="tkm-harness-${mname}"
  ghp_id="$(sed -n 's/^HARNESS_GHP_ID="\(.*\)"$/\1/p' "$PM/scripts/ghp-path.sh" | head -1)"
  if [ "$ghp_id" != "$want_id" ]; then
    fail 9 "ghp-path.sh の HARNESS_GHP_ID が <entry 名>-<カタログ名> と一致" "want=${want_id} ghp-path.sh=${ghp_id:-無}"; return
  fi
  # 導入の残りの控え (hirai-task onboarding が書き、画面下が sed で読む) は、書く側 (bin/hirai-task) と読む側 (tasks-path.sh) が同じパスを指す
  # (どちらも <HOME>/.claude/plugins/data/<entry 名>-<カタログ名>/onboard-<owner>-<repo>.json)。片方の置き場だけを変えると画面下に出なくなる。
  local ob9 ob9_sh ob9_py
  ob9="$(mkt)"; git -C "$ob9" init -q 2>/dev/null; git -C "$ob9" remote add origin "https://github.com/ex-org/ex-repo.git" 2>/dev/null
  ob9_sh="$(cd "$ob9" && env -i PATH="$PATH" HOME="$ob9/h" bash -c ". \"$PM/scripts/tasks-path.sh\"; harness_onboard_file \"$ob9\"" 2>/dev/null)"
  ob9_py="$(cd "$ob9" && env -i PATH="$PATH" HOME="$ob9/h" python3 -I -c "
import sys
from importlib import machinery, util
sys.dont_write_bytecode = True
loader = machinery.SourceFileLoader('hirai_task_ob', '$PM/bin/hirai-task')
module = util.module_from_spec(util.spec_from_loader('hirai_task_ob', loader)); sys.modules['hirai_task_ob'] = module; loader.exec_module(module)
print(module._onboard_file())" 2>/dev/null)"
  # 通し: hirai-task が組んで書いた控え (gh なし) を、画面下が使う harness_onboard_remaining がそのまま読める
  local ob9_read
  (cd "$ob9" && env -i PATH="$PATH" HOME="$ob9/h" python3 -I -c "
import sys
from importlib import machinery, util
sys.dont_write_bytecode = True
loader = machinery.SourceFileLoader('hirai_task_ob', '$PM/bin/hirai-task')
module = util.module_from_spec(util.spec_from_loader('hirai_task_ob', loader)); sys.modules['hirai_task_ob'] = module; loader.exec_module(module)
diff = {'on': [], 'off': ['Auto-close issue'], 'unread': [], 'unreadOn': []}
module._write_onboard(module.onboarding_state({}, diff, 'https://example.invalid/p/1', 1, 1))" 2>/dev/null)
  ob9_read="$(cd "$ob9" && env -i PATH="$PATH" HOME="$ob9/h" bash -c ". \"$PM/scripts/tasks-path.sh\"; harness_onboard_remaining \"$ob9\"" 2>/dev/null)"
  rm -rf "$ob9"
  if [ "$ob9_read" != '2: 自動化・階層表示' ]; then
    fail 9 "hirai-task が書いた導入の控えを harness_onboard_remaining が読める" "read=[${ob9_read}]"; return
  fi
  # 公開の文書の TKM_HARNESS_PEOPLE の例 (GitHub の名前=表示名) は、example- で始まる架空の名前だけ (実在の人の名前を載せない)
  local people_hits
  people_hits="$(cd "$ROOT" && python3 -I -c '
import re, sys
for path in sys.argv[1:]:
    for number, line in enumerate(open(path, encoding="utf-8"), 1):
        if "TKM_HARNESS_PEOPLE" not in line and "名前の対応表" not in line:
            continue
        for login in re.findall(r"([A-Za-z0-9][A-Za-z0-9-]{2,})=[\u4e00-\u9fff]", line):
            if not login.startswith("example-"):
                print(f"{path}:{number}")
' CHANGELOG.md README.md skills/github-project/SKILL.md 2>&1 | head -3)"
  if [ -n "$people_hits" ]; then
    fail 9 "CHANGELOG・README・SKILL.md の人の名前の例は example- の架空の名前" "$people_hits"; return
  fi
  if [ -z "$ob9_sh" ] || [ "$ob9_sh" != "$ob9_py" ] || [ "${ob9_sh##*/data/}" != "${want_id}/onboard-ex-org-ex-repo.json" ]; then
    fail 9 "導入の残りの控えのパスが、書く側 (bin/hirai-task) と読む側 (tasks-path.sh) と entry 名で一致" "sh=${ob9_sh} py=${ob9_py} want=*/data/${want_id}/onboard-ex-org-ex-repo.json"; return
  fi
  # 名前の付け替え (TKM-R5・fork してそのまま使える): 動く部品に旧い名前・持ち主・リポの名前が残っていない。
  # 残してよいのは、旧系列 hirai-lite-v2 から移る道 (退役の hirai-lite-v2・その控え) と、出典を書いた文書だけ。
  local namehits
  namehits="$(cd "$ROOT" && grep -rnE '/hirai-lite:|/hirai-project-method:|hirai-lite@hirai-lite|hirai-project-method@hirai-lite|cache/hirai-lite/|HIRAI_METHOD_|thirai-classlab|hirai-method-lite|hirai-project-method' \
              hooks scripts bin commands skills templates rules agents .claude-plugin docs/rules-reference 2>/dev/null \
            | grep -v 'hirai-lite-v2' \
            | grep -v 'docs/rules-reference/\(design-process\|plugin-development\)\.md:' | head -3)"
  if [ -n "$namehits" ]; then
    fail 9 "動く部品に旧い名前 (hirai-lite・hirai-project-method・HIRAI_METHOD_) と持ち主・リポの名前が残っていない" "$namehits"; return
  fi
  # 退役した 2.x の entry 名 (hirai-lite-v2) の決め打ちが、土台と足すプラグインの動く部品に残っていない。
  # 残してよいのは、2.x から移る手順の説明 (update.md・init.md の「退役」の行・onboard.md の 2.x の行を調べる・uninstall する段・tasks-path.sh の
  # 2.x の控えを読む 1 か所・ghp-path.sh のコメント・templates/plugin-check.sh〔前身だけが入っている機械の見分け〕) だけ。ほかに出たら、本体探しが退役した版へ落ちる。
  local v2hits
  v2hits="$(grep -rn 'hirai-lite-v2\|HARNESS_V2_ENTRY_NAME' "$ROOT/hooks" "$ROOT/scripts" "$ROOT/bin" "$ROOT/templates" \
            "$PM/bin" "$PM/scripts" "$PM/commands" "$PM/skills" "$ROOT/commands" "$ROOT/rules" 2>/dev/null \
            | grep -v 'scripts/tasks-path\.sh:\|scripts/update-check\.sh:\|scripts/ghp-path\.sh:' \
            | grep -v 'commands/update\.md:\|commands/init\.md:\|commands/onboard\.md:\|templates/plugin-check\.sh:' | head -3)"
  if [ -n "$v2hits" ]; then
    fail 9 "hirai-lite-v2 の決め打ちが動く部品に残っていない" "$v2hits"; return
  fi
  # 2.x の控え (hirai-lite-v2-hirai-lite) を読む場所は tasks-path.sh の移行 (harness_tasks_migrate) の 1 つだけ。
  if grep -n 'hirai-lite-v2-hirai-lite' "$ROOT/scripts/update-check.sh" "$PM/scripts/ghp-path.sh" "$PM/bin/hirai-task" 2>/dev/null \
     | grep -v ':[0-9]*:[[:space:]]*#' | grep -q .; then
    fail 9 "2.x の控え (hirai-lite-v2-hirai-lite) を読むのは tasks-path.sh の移行だけ" "$(grep -n 'hirai-lite-v2-hirai-lite' "$ROOT/scripts/update-check.sh" "$PM/scripts/ghp-path.sh" "$PM/bin/hirai-task" | head -2)"; return
  fi
  # 手順書と README の install / update / uninstall は tkm-harness@tkm-harness を指す。hirai-lite-v2@ は 2.x から移る説明の中だけに在る。
  local ent_hits
  ent_hits="$(grep -nE 'plugin (install|update) hirai-lite-v2@' "$ROOT/README.md" "$ROOT"/commands/*.md 2>/dev/null \
              | grep -v '2\.x' | grep -v '退役' | grep -v '移' | head -3)"
  if [ -n "$ent_hits" ]; then
    fail 9 "README と commands/ の install・update が tkm-harness@tkm-harness を指す (退役した hirai-lite-v2@ へ案内しない)" "$ent_hits"; return
  fi
  # CLAUDE_PLUGIN_DATA / CLAUDE_PLUGIN_ROOT が別の値でも、空でも、書く側と読む側は同じ控えを指す。
  local c9tmp c9a c9b c9c
  c9tmp="$(mkt)"; git init -q "$c9tmp/r" 2>/dev/null
  git -C "$c9tmp/r" remote add origin "https://github.com/example-org/example-repo.git" 2>/dev/null
  c9a="$(env -i HOME="$c9tmp/h" PATH="$PATH" bash -c ". \"$PM/scripts/ghp-path.sh\"; harness_ghp_cache_file \"$c9tmp/r\"")"
  c9b="$(env -i HOME="$c9tmp/h" PATH="$PATH" CLAUDE_PLUGIN_DATA="$c9tmp/decoy-data" CLAUDE_PLUGIN_ROOT="$c9tmp/decoy-root" \
        bash -c ". \"$PM/scripts/ghp-path.sh\"; harness_ghp_cache_file \"$c9tmp/r\"")"
  c9c="$c9tmp/h/.claude/plugins/data/${want_id}/tasks-example-org-example-repo.json"
  rm -rf "$c9tmp"
  if [ "$c9a" != "$c9b" ] || [ "$c9a" != "$c9c" ]; then
    fail 9 "env の有無に関わらず控えのパスが <HOME>/.claude/plugins/data/<entry 名>-<カタログ名>/ を指す" \
      "unset=${c9a} decoy=${c9b} want=${c9c}"; return
  fi

  # 担当は GitHub の Assignees だけで決める（GHP-R1.6）: 無くなった手元の控え（load-assign.json）や assign --clear を、手順書・規則・README が案内していない
  local ga_hits
  ga_hits="$(grep -rn -e 'load-assign' -e 'assign <[a-z]*> --clear' -e 'assign [0-9][0-9]* --clear' -e 'assign <issue> <担当>' "$ROOT/commands" "$ROOT/skills" "$ROOT/rules" "$ROOT/docs/rules-reference" "$ROOT/README.md" "$ROOT/bin" 2>/dev/null | grep -v '^[^:]*bin/__pycache__' | cut -c1-160 | head -3)"
  if [ -n "$ga_hits" ]; then
    fail 9 "手順書・規則・README が、無くなった手元の控え（load-assign.json）や assign --clear を案内していない" "$ga_hits"; return
  fi

  # state save は、進行中の issue の候補を取る gh issue list に -R と --limit を付ける（既定の 30 件では、open が多いリポで取りこぼす）
  local st_hits
  st_hits="$(grep -n 'gh issue list' "$ROOT/commands/state.md" | grep -v -e '--limit' | cut -c1-160 | head -2)"
  if [ -n "$st_hits" ] || ! grep -q -e 'gh issue list -R' "$ROOT/commands/state.md"; then
    fail 9 "commands/state.md の gh issue list に -R と --limit が付いている" "$st_hits"; return
  fi

  pass 9 "マニフェスト 5 件が妥当な JSON / version=${pver} が VERSION と一致 / 更新の URL は配布元の source から組む (github・git・dir・file 無しの 4 通りと上書き 2 通り) / カタログは tkm-harness 1 つ (source ./・owner tkm-harness・依存 repository なし) / 控えの id=${want_id} / 動く部品に旧い名前と持ち主・リポの名前が無い"
}

# ---------- case 10: 同梱物 (MCP 定義 / agents) が壊れていない ----------
# .mcp.json に実キーを書いてしまう事故と、frontmatter 欠けで読み込まれない agent を止める。
# mcp_screen_issues <.mcp.json> <README.md> -> serena が起動のたびに画面を開く・README の起動方法が違うとき、問題を出す (無ければ空)
mcp_screen_issues() {
  python3 - "$1" "$2" <<'PY' 2>&1
import json, sys
servers = json.load(open(sys.argv[1], encoding="utf-8")).get("mcpServers", {})
readme = open(sys.argv[2], encoding="utf-8").read()
args = servers.get("serena", {}).get("args", [])
at = args.index("--open-web-dashboard") if "--open-web-dashboard" in args else -1
if at < 0 or args[at + 1:at + 2] != ["False"]:
    print("serena:--open-web-dashboard False が無い")
for name, cfg in servers.items():
    line = " ".join([cfg.get("command", "")] + cfg.get("args", []))
    rows = [r for r in readme.splitlines() if r.startswith("| `%s` |" % name)]
    if not any("| `%s` |" % line in r for r in rows):
        print("%s:README の表の起動方法が .mcp.json と違う" % name)
PY
}

# gitignore_issues <プラグインの root> -> 導入・更新の .gitignore の整え方の不備を stdout（無ければ空）。
# /init の手順 7 と /update の手順 4 を逐語に取り出して走らせる。
gitignore_issues() {
  local r="$1" w bad="" ib ub out out2 l f n d blk='/^```bash$/ { b = ""; c = 1; next } c && /^```$/ { if (b ~ /rules-reference\/approval-template\.md/) { printf "%s", b; exit } c = 0; next } c { b = b $0 "\n" }'
  local -x GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # 呼んだ人の git の設定を読まない
  ib="$(awk "$blk" "$r/commands/init.md")"; ub="$(awk "$blk" "$r/commands/update.md")"
  w="$(mkt)" || { printf '一時の dir を作れない'; return; }
  mkdir -p "$w/h"
  gi_new() { git init -q "$w/$1" 2>/dev/null; }
  gi_run() { (cd "$1" && env CLAUDE_PLUGIN_ROOT="$r" HOME="${3:-$w/h}" bash -c "$2" 2>&1); }
  gi_sync() { local dir="$1"; shift; (cd "$dir" && env HOME="$w/h" bash "$r/scripts/gitignore-sync.sh" "$@" 2>&1); }
  gi_ignored() { git -C "$1" -c core.excludesFile=/dev/null check-ignore -q --no-index "$2"; }
  gi_tracked() { git -C "$1" -c core.quotepath=false ls-files --error-unmatch -- ":(literal)$2" >/dev/null 2>&1; }
  gi_put() { mkdir -p "$(dirname "$1/$2")"; echo x > "$1/$2"; git -C "$1" add -f -- ":(literal)$2" 2>/dev/null; }
  # (a) 無い行だけ足す・既存の行は 1 バイトも変えない（末尾の改行が無い file・同じ意味の行がある file）
  gi_new p; printf 'node_modules/\n.tmp/\n**/.claude/state' > "$w/p/.gitignore"; cp "$w/p/.gitignore" "$w/before"
  gi_run "$w/p" "$ib" >/dev/null
  n="$(wc -c < "$w/before" | tr -d ' ')"
  { head -c "$n" "$w/p/.gitignore" | cmp -s - "$w/before" && [ "$(tail -c "+$((n + 1))" "$w/p/.gitignore" | head -c 1 | od -An -c | tr -d ' ')" = '\n' ]; } || bad="$bad 既存の行が変わった"
  [ "$(grep -c 'tmp/' "$w/p/.gitignore")" = 1 ] && [ "$(grep -c 'claude/state' "$w/p/.gitignore")" = 1 ] || bad="$bad ある行をもう一度足した"
  for l in .claude/state/latest.md .claude/settings.local.json .claude/worktrees/a/f .claude/statusline.sh.bak \
    docs/rules-reference/approval-template.md.bak .tmp/report.md .serena/cache/x .serena/project.local.yml .env.local apps/web/.env.production.local; do
    gi_ignored "$w/p" "$l" || bad="$bad 無視されない:$l"
  done
  for l in .serena/project.yml skills-lock.json .claude/rules-archive/.gitkeep .claude/statusline.sh .claude/settings.json .env .env.example notes.bak; do
    gi_ignored "$w/p" "$l" && bad="$bad 無視してはいけない:$l"
  done
  # (b) 二度目は何もしない
  cp "$w/p/.gitignore" "$w/once"; gi_run "$w/p" "$ib" >/dev/null
  cmp -s "$w/once" "$w/p/.gitignore" || bad="$bad 二度目に書き換えた"
  # (c) user 指定では足さない
  gi_new u; gi_run "$w/u" "${ib/SCOPE=;/SCOPE=user;}" >/dev/null
  [ ! -e "$w/u/.gitignore" ] || bad="$bad user 指定で .gitignore を書いた"
  # (d) パッケージから打っても toplevel の .gitignore に足す。root だけに効く既存の行では済にしない（toplevel で打っても）
  gi_new pkg; mkdir -p "$w/pkg/apps/api"; printf '.claude/state/\n' > "$w/pkg/.gitignore"; gi_run "$w/pkg/apps/api" "$ib" >/dev/null
  { [ ! -e "$w/pkg/apps/api/.gitignore" ] && grep -qxF '**/.claude/state/' "$w/pkg/.gitignore"; } || bad="$bad パッケージの控えが無視されない"
  gi_new root; printf '/.claude/state/\n/.tmp/\n' > "$w/root/.gitignore"; gi_sync "$w/root" >/dev/null
  { gi_ignored "$w/root" apps/api/.claude/state/latest.md && gi_ignored "$w/root" apps/api/.tmp/r.md; } || bad="$bad root だけの行で済にした"
  # (d-2) git と同じに読む: 行末のタブ・ディレクトリだけの行は別の意味・先頭の BOM は読み飛ばす
  gi_new tab; printf '.tmp/\t\n.env*.local/\n' > "$w/tab/.gitignore"; gi_sync "$w/tab" >/dev/null
  { gi_ignored "$w/tab" .tmp/r && gi_ignored "$w/tab" .env.local; } || bad="$bad 行末のタブ・末尾の / の行を同じ意味に数えた"
  gi_new bom; printf '\xEF\xBB\xBF.tmp/\n' > "$w/bom/.gitignore"; gi_sync "$w/bom" >/dev/null
  [ "$(grep -c 'tmp/' "$w/bom/.gitignore")" = 1 ] || bad="$bad BOM の行を重ねて足した"
  # (e) 打ち消し（!）の行があるもの・中の何かを残す打ち消しがあるものは足さない。残すと決めたものを tracked と言わない
  gi_new env; printf '!.env*.local\n' > "$w/env/.gitignore"; gi_put "$w/env" .env.test.local
  out="$(gi_sync "$w/env")"
  grep -qxF '.env*.local' "$w/env/.gitignore" && bad="$bad 打ち消しの行を上書きする行を足した"
  grep -qF 'tracked .env.test.local' <<<"$out$(gi_sync "$w/env" --check)" && bad="$bad 打ち消したものを tracked と言う"
  gi_new neg; printf '.env*.local\n!.env.test.local\n' > "$w/neg/.gitignore"; gi_put "$w/neg" .env.test.local
  grep -qF 'tracked .env.test.local' <<<"$(gi_sync "$w/neg")$(gi_sync "$w/neg" --check)" && bad="$bad 後ろの打ち消しで残したものを tracked と言う"
  for d in "" apps/api; do
    gi_new "keep${d%%/*}"; f="$w/keep${d%%/*}"; mkdir -p "$f/apps/api"; printf '.tmp/*\n!.tmp/.gitkeep\n' > "$f/.gitignore"; gi_put "$f" .tmp/.gitkeep
    out="$(gi_sync "$f${d:+/$d}")"
    { grep -qF 'kept .tmp/' <<<"$out" && ! grep -qxF '.tmp/' "$f/.gitignore" && ! gi_ignored "$f" .tmp/.gitkeep && ! grep -qF 'tracked .tmp/.gitkeep' <<<"$out"; } \
      || bad="$bad .tmp/* の打ち消しを無効にした(${d:-toplevel}):[$out]"
  done
  # (f) 追跡中のものは知らせるだけで外さない。--check は書かない
  gi_new trk; gi_put "$w/trk" .claude/state/latest.md; gi_put "$w/trk" .serena/project.yml
  out="$(gi_sync "$w/trk" --check)"
  { [ ! -e "$w/trk/.gitignore" ] && grep -qxF 'missing .tmp/' <<<"$out" && grep -qxF 'tracked .claude/state/latest.md' <<<"$out"; } \
    || bad="$bad --check が書いた・足りない行か追跡中を出さない:[$out]"
  out="$(gi_run "$w/trk" "$ib")"
  { grep -qxF 'tracked .claude/state/latest.md' <<<"$out" && grep -qF -- '--untrack' <<<"$out" && ! grep -qF 'tracked .serena/project.yml' <<<"$out"; } \
    || bad="$bad 追跡中の控えを知らせない:[$out]"
  gi_tracked "$w/trk" .claude/state/latest.md || bad="$bad 勝手に追跡を外した"
  # (f-2) 出した外し方をそのまま打つと、tracked に出たものだけが外れる（path に ' と空白があっても。手元のファイルは残る）
  d="$w/it's a repo"; git init -q "$d" 2>/dev/null; printf '.env*.local\n!.env.test.local\n' > "$d/.gitignore"
  for f in .claude/state/latest.md .env.local '.env.*.local' .env.test.local .serena/project.yml .env.example; do gi_put "$d" "$f"; done
  out="$(gi_sync "$d")"
  gi_new other; gi_put "$w/other" .claude/state/b.md; printf '.claude/state/\n' > "$w/other/.gitignore"
  out2="$(cd "$w/other" && export HOME="$w/h" && eval "$(sed -n 's/^外し方.*: \((cd .*--untrack)\)$/\1/p' <<<"$out")" 2>&1)"
  gi_tracked "$w/other" .claude/state/b.md || bad="$bad 外し方が打った場所のリポを外した"
  for f in .claude/state/latest.md .env.local '.env.*.local'; do
    { ! gi_tracked "$d" "$f" && [ -f "$d/$f" ]; } || bad="$bad --untrack が外さない・消した:$f:[$out2]"
  done
  for f in .env.test.local .serena/project.yml .env.example; do gi_tracked "$d" "$f" || bad="$bad --untrack が残すものを外した:$f"; done
  # (f-5) プラグインと toplevel の path に空白と日本語・パッケージから --untrack・HEAD とも手元とも違う staged があっても外れる
  mkdir -p "$w/plug in" && cp -R "$r/scripts" "$w/plug in/"
  d="$w/日本 語 repo"; git init -q "$d" 2>/dev/null; mkdir -p "$d/apps/api"; printf '.claude/state/\n**/.claude/state/\n' > "$d/.gitignore"
  gi_put "$d" .claude/state/a.md; gi_put "$d" apps/api/.claude/state/b.md; echo two > "$d/.claude/state/a.md"
  out="$(cd "$d/apps/api" && env HOME="$w/h" bash "$w/plug in/scripts/gitignore-sync.sh" 2>&1)"
  out2="$(cd "$w" && export HOME="$w/h" && eval "$(sed -n 's/^外し方.*: \((cd .*--untrack)\)$/\1/p' <<<"$out")" 2>&1)"
  { ! gi_tracked "$d" .claude/state/a.md && ! gi_tracked "$d" apps/api/.claude/state/b.md && [ "$(cat "$d/.claude/state/a.md")" = two ]; } \
    || bad="$bad 空白のある path・staged の差で外し方が効かない:[$out2]"
  grep '^外し方' <<<"$out" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || bad="$bad 外し方の行が UTF-8 として壊れている"
  gi_put "$d" apps/api/.claude/state/c.md; gi_sync "$d/apps/api" --untrack >/dev/null
  { ! gi_tracked "$d" apps/api/.claude/state/c.md && [ -f "$d/apps/api/.claude/state/c.md" ]; } || bad="$bad パッケージから --untrack が効かない"
  gi_sync "$d" --untrack --check >/dev/null; [ "$?" = 2 ] || bad="$bad --untrack をほかの引数と一緒に打てる"
  # (f-6) その clone だけの除外（.git/info/exclude・core.excludesFile）は数えない。入れ子の .gitignore は読む
  local -x XDG_CONFIG_HOME="$w/xdg"; mkdir -p "$w/xdg/git"; printf '.tmp/\n' > "$w/xdg/git/ignore"   # 各自のグローバルの除外
  gi_new ex; printf '.tmp/*\n!.tmp/.gitkeep\n' > "$w/ex/.gitignore"; mkdir -p "$w/ex/.git/info" "$w/ex/apps/api"
  printf '.tmp/\n' >> "$w/ex/.git/info/exclude";
  printf '!.env.test.local\n' > "$w/ex/apps/api/.gitignore"
  for f in .tmp/.gitkeep apps/x/.tmp/r.md .serena/project.yml apps/api/.env.test.local; do gi_put "$w/ex" "$f"; done
  printf '**/.claude/state/\n' >> "$w/ex/.gitignore"; gi_put "$w/ex" .claude/state/a.md
  printf '.env*.local\n' >> "$w/ex/.gitignore"
  out="$(gi_sync "$w/ex/apps/api")"; gi_sync "$w/ex/apps/api" --untrack >/dev/null
  for f in .tmp/.gitkeep apps/x/.tmp/r.md apps/api/.env.test.local; do
    { gi_tracked "$w/ex" "$f" && ! grep -qxF "tracked $f" <<<"$out"; } || bad="$bad その clone だけの除外を数えた・残すものを外した:$f"
  done
  ! gi_tracked "$w/ex" .claude/state/a.md || bad="$bad info/exclude のあるリポで控えを外さない"
  # (f-7) 中の 1 ファイルを残す打ち消しだけ（組の <dir>/* が無い）なら足す。行が足りないうちは外し方のコマンドを出さない
  gi_new lone; printf '!.claude/state/keep.md\n' > "$w/lone/.gitignore"; gi_put "$w/lone" .claude/state/latest.md
  out="$(gi_sync "$w/lone" --check)"
  { grep -qxF 'missing **/.claude/state/' <<<"$out" && grep -qF '先に' <<<"$out" && ! grep -qF -- '&& bash' <<<"$out"; } || bad="$bad 行が足りないのに外し方のコマンドを出す:[$out]"
  gi_sync "$w/lone" >/dev/null
  gi_ignored "$w/lone" .claude/state/latest.md || bad="$bad 単独の打ち消しで控えが無視されない"
  # (f-3) 書けないときも追跡中を知らせてから exit 1
  gi_new ro; gi_put "$w/ro" .claude/state/latest.md; : > "$w/ro/.gitignore"; chmod 444 "$w/ro/.gitignore"
  if [ ! -w "$w/ro/.gitignore" ]; then
    out="$(gi_sync "$w/ro")"; n=$?
    { [ "$n" = 1 ] && grep -qxF 'tracked .claude/state/latest.md' <<<"$out"; } || bad="$bad 書けないときに追跡中を知らせない:$n:[$out]"
  fi
  # (f-4) .env が無視も追跡もされていなければ知らせる（足さない）
  gi_new dot; echo s > "$w/dot/.env"
  grep -qF 'warn .env' <<<"$(gi_sync "$w/dot")" || bad="$bad .env を知らせない"
  # (g) 書かない場所: git のリポでない・toplevel がホーム（symlink の HOME も）・HOME が無い・.gitignore が symlink
  mkdir -p "$w/plain"; (cd "$w/plain" && env HOME="$w/h" GIT_CEILING_DIRECTORIES="$w" bash "$r/scripts/gitignore-sync.sh") >/dev/null 2>&1
  [ ! -e "$w/plain/.gitignore" ] || bad="$bad git の外に書いた"
  gi_new hr; ln -s "$w/hr" "$w/hl"
  for f in "$w/hr" "$w/hl" ""; do
    (cd "$w/hr" && env HOME="$f" bash "$r/scripts/gitignore-sync.sh") >/dev/null 2>&1
    [ ! -e "$w/hr/.gitignore" ] || { bad="$bad ホームに書いた(HOME=${f##*/})"; rm -f "$w/hr/.gitignore"; }
  done
  gi_new ln; echo mine > "$w/outside"; ln -s "$w/outside" "$w/ln/.gitignore"; gi_put "$w/ln" .claude/state/a.md
  out="$(gi_sync "$w/ln")$(gi_sync "$w/ln" --check)"
  { [ "$(cat "$w/outside")" = mine ] && grep -qF 'skip .gitignore（symlink' <<<"$out" && ! grep -qF 'ok .gitignore' <<<"$out" && grep -qxF 'tracked .claude/state/a.md' <<<"$out"; } || bad="$bad symlink の .gitignore に書いた:[$out]"
  # (h) /update: このリポに入れてあれば足し、入れていなければ足さない。追跡中は知らせるだけ
  gi_new un; mkdir -p "$w/un/.claude/rules"; echo m > "$w/un/.claude/rules/mine.md"
  printf '{"enabledPlugins":{"tkm-harness@tkm-harness":false}}\n' > "$w/un/.claude/settings.json"
  printf '{"env":{"TKM_HARNESS_MODE":"loop"}}\n' > "$w/un/.claude/settings.local.json"
  gi_run "$w/un" "$ub" >/dev/null
  [ ! -e "$w/un/.gitignore" ] || bad="$bad /update が入れていないリポに .gitignore を書いた"
  gi_new loc; mkdir -p "$w/loc/.claude"; printf '{"enabledPlugins": {"tkm-harness@tkm-harness": true}}\n' > "$w/loc/.claude/settings.local.json"
  gi_run "$w/loc" "$ub" >/dev/null
  [ -f "$w/loc/.gitignore" ] || bad="$bad /update が local の導入を見ない"
  gi_new up; mkdir -p "$w/up/.claude/rules"; : > "$w/up/.claude/rules/core.md"; gi_put "$w/up" .claude/state/latest.md
  out="$(gi_run "$w/up" "$ub")"
  grep -qxF '**/.claude/settings.local.json' "$w/up/.gitignore" 2>/dev/null || bad="$bad /update が .gitignore を整えない"
  gi_ignored "$w/up" apps/api/.claude/state/coordinator || bad="$bad パッケージの state が無視されない"
  { grep -qxF 'tracked .claude/state/latest.md' <<<"$out" && gi_tracked "$w/up" .claude/state/latest.md; } || bad="$bad /update が追跡中を知らせない・外した:[$out]"
  # (i) 手順書の側: 外すのは承認の後（注意 2 つと同じ段落）・/onboard の確かめる項目に在る
  for l in init.md update.md onboard.md; do
    grep -F -- '--untrack' "$r/commands/$l" | grep -F '承認されたときだけ' | grep -F 'worktree・clone' | grep -qF '作り直す' \
      || bad="$bad $l の --untrack の段落に承認・注意が無い"
  done
  grep -qF 'gitignore-sync.sh" --check' "$r/commands/onboard.md" && grep -qF '| 11 | .gitignore |' "$r/commands/onboard.md" || bad="$bad onboard.md に .gitignore の項目が無い"
  chmod 644 "$w/ro/.gitignore" 2>/dev/null; rm -rf "$w"; printf '%s' "$bad"
}

# orca_mutants -> 直した形を壊す式。名前|相対 path|出るはずのタグ|sed 式。名前が 2- で始まるものは tests/onboard-second.sh で確かめる
orca_mutants() {
  cat <<'X'
oo-always-on|scripts/orca-onboard.sh|[off]|s/^if \[ "\$notify" != orca \] \&\& \[ "\$wt" = off \]; then$/if false; then/
oo-long-timeout|scripts/orca-onboard.sh|[list-hang]|s/^LIST_TIMEOUT_SEC=5 /LIST_TIMEOUT_SEC=60 /
oo-scratch-counted|scripts/orca-onboard.sh|[manual]|s/and not is_scratch(p, every) //
oo-nested-counted|scripts/orca-onboard.sh|[manual]|s/ and not is_nested(p, parents)\]/]/
oo-main-left|scripts/orca-onboard.sh|[main]|s/\[ "\$gd" -ef "\$gc" \]; then/false; then/
oo-any-wt-ok|scripts/orca-onboard.sh|[not-orca]|s/elif in_orca_wt "\$top"; then/elif true; then/
oo-warn-says-stop|scripts/orca-onboard.sh|[manual-warn]|s/\[ "\$wt" != block \] ||/false ||/
oo-truncated|scripts/orca-onboard.sh|[truncated]|s/return "ok", None if result.get("truncated") else paths/return "ok", paths/
oo-writes|scripts/orca-onboard.sh|[read-only]|s/^has_left=0; has_unknown=0$/has_left=0; has_unknown=0; : > .orca-onboard-log/
oo-notify-help|bin/hirai-notify|[notify-help]|/-h|--help) usage/d
oo-nested-wt|scripts/orca-worktree.sh|[in-orca-nested]|/\*\/\.claude\/worktrees\/\*) return 0/d
ss-list|hooks/session-start.sh|[line|s/if command -v orca >\/dev\/null 2>\&1; then settings_line/if orca worktree list >\/dev\/null 2>\&1; then settings_line/
ss-always|hooks/session-start.sh|[line-off]|s/orca:\*|\*:warn|\*:block)$/*)/
pc-user|templates/plugin-check.sh|[check:installed-user]|s/if row\["scope"\] in ("user", "managed"):/if False:/
pc-no-file|templates/plugin-check.sh|[check:no-file]|s/return \[\]  # プラグインを 1 つも.*/raise ValueError("none")/
pc-worktree|templates/plugin-check.sh|[check:installed-project]|s/common_dir(path) == here if here else/os.path.realpath(path) == real if here else/
pc-old-counts|templates/plugin-check.sh|[check:old-plugin-only]|s/== "tkm-harness" for key in keys):/for key in keys):/
pc-noisy-broken|templates/plugin-check.sh|[check:unreadable|s/raise ValueError("plugins")/return []/
pc-config-dir|templates/plugin-check.sh|[check:config-dir]|s/\${CLAUDE_CONFIG_DIR:-\${HOME:+\$HOME\/\.claude}}/${HOME:+$HOME\/.claude}/
pc-no-predecessor|templates/plugin-check.sh|[predecessor:|s/^PREDECESSORS = .*/PREDECESSORS = ()/
pc-no-worktree-note|templates/plugin-check.sh|[wt-outside:|s/in ("warn", "block")$/in ()/
pc-note-in-orca|templates/plugin-check.sh|[wt-inside]|s/! in_orca_wt "\$top"; then outside=1/true; then outside=1/
pc-note-off|templates/plugin-check.sh|[wt-off]|s/worktree_mode(top) in ("warn", "block")$/worktree_mode(top) != "x"/
sy-source|scripts/plugin-check-sync.sh|[sync-secret|s/^SOURCE_RE = re.compile($/SOURCE_RE = re.compile(r".+") or (/
sy-symlink|scripts/plugin-check-sync.sh|[sync]|s/if os.path.islink(path):/if False:/
sy-duplicate|scripts/plugin-check-sync.sh|[sync]|s/if not registered:$/if True:/
sy-source-order|scripts/plugin-check-sync.sh|[sync-keep-source]|s/source = source or source_of(copy) or marketplace_source()/source = source or marketplace_source()/
sy-ignored|scripts/plugin-check-sync.sh|[sync-ignored]|s/        if ignored:$/        if False:/
sy-home|scripts/plugin-check-sync.sh|[sync]|s/if not home or (home + os.sep).startswith(top.rstrip(os.sep) + os.sep):/if not home:/
sy-userinfo|scripts/plugin-check-sync.sh|[sync-secret-arg:https|s/rf"|https:\/\/{NAME}/rf"|https:\/\/[^ ]*{NAME}/
sy-ignored-apply|scripts/plugin-check-sync.sh|[sync-ignored-apply]|s/^    if ignored:$/    if False:/
sy-command-guard|scripts/plugin-check-sync.sh|[sync-missing-copy]|s/\[ ! -f "$f" \] || bash "$f"/bash "$f"/
sy-command-broken|scripts/plugin-check-sync.sh|[sync-registered-command]|s/^COMMAND = 'f=/COMMAND = 'false \&\& f=/
sy-committed|scripts/plugin-check-sync.sh|[sync-uncommitted]|s/if not is_committed(top, wanted):/if False:/
oo-bad-response|scripts/orca-onboard.sh|[bad-response:|s/if reply\["ok"\] is not True:/if False:/
oo-unregistered|scripts/orca-onboard.sh|[unregistered]|s/state = "unregistered"$/pass/
oo-main-nested|scripts/orca-onboard.sh|[manual-main-nested]|s/parents = \[p for p in every if key_of(p) in keys\]/parents = [p for p in linked if key_of(p) in keys]/
guard-nolib-blocks|hooks/worktree-guard.sh|[nolib-guard]|s/^command -v in_orca_wt >\/dev\/null 2>&1 || exit 0$/command -v in_orca_wt >\/dev\/null 2>\&1 || exit 2/
ctx-nolib-silent|scripts/orca-context.sh|[nolib-context]|/判定の道具（scripts/s/echo/: /
pc-where|templates/plugin-check.sh|[install-where]|s/where = main_checkout_of(project)/where = ""/
pc-hc-env|templates/plugin-check.sh|[wt-hc]|s/for name in ("HC_WORKTREE", /for name in (/
pc-local|templates/plugin-check.sh|[wt-local]|s/(top, "settings.local.json"), //;s/(main_checkout, "settings.local.json"), //
2-version|scripts/onboard-state.sh|[ver-old]|s/if number(latest) > number(version):/if False:/
2-imported|scripts/onboard-state.sh|[not-imported:|s/return enabled and all(/return enabled or all(/
2-uncommitted|scripts/onboard-state.sh|[uncommitted]|s/out = git(top, "show", "HEAD:.claude\/settings.json") if top else None/out = type("o", (), {"returncode": 0, "stdout": open(os.path.join(top, ".claude\/settings.json")).read()})()/
2-not-owner-writes|scripts/onboard-state.sh|[not-owner:|s/^\[ "\$owner" -eq 1 \] || exit 0$/:/
2-block-main|scripts/onboard-state.sh|[block-main]|s/ \&\& ! in_orca_wt "\$top"; then/ \&\& false; then/
2-no-orca-item|scripts/onboard-state.sh|[block-no-orca]|s/command -v orca >\/dev\/null 2>\&1 \\$/true \\/
2-own-judged|scripts/onboard-state.sh|[own-copy]|s/if ! harness_is_owned_copy "\$d\/\$n" "\$n"; then/if false; then/
2-own-replaced|scripts/update-check.sh|[own-copy]|s/if ! harness_is_owned_copy "\$dst" "\$s"; then.*/if false; then/
2-market-ignored|scripts/update-check.sh|[notice-market]|s/local_v="\$(harness_local_version "\$base\/marketplaces\/\$market" 2>\/dev\/null)" || local_v=""/local_v=""/
2-howto-orca|scripts/orca-worktree.sh|[no-orca:|s/^  command -v orca >\/dev\/null 2>\&1 || printf/  true || printf/
2-deny-howto|hooks/worktree-guard.sh|[no-orca:deny]|s/\$(orca_howto)//
2-ctx-howto|scripts/orca-context.sh|[no-orca:ctx]|s/\$(orca_howto)//g
2-statusline|scripts/statusline.sh|[sl-missing]|s/^    plugin_missing=1$/    :/
2-lite-count|commands/onboard.md|[lite-count]|s/if key.split("@")\[0\] == "hirai-lite" and/if False and/
2-step0-stop|commands/onboard.md|[step0-stop]|s/（プラグインが壊れている）。止める"; exit 1; }/（プラグインが壊れている）。止める"; }/
2-stale-copy|hooks/session-start.sh|[stale-copy]|s/^  \[ -z "\$stale" \] || stale_line=/  true || stale_line=/
2-stale-own|hooks/session-start.sh|[stale-own]|s/ \&\& harness_is_owned_copy "\$c" "\$n" \&\& ! cmp/ \&\& ! cmp/
2-repair-call|hooks/session-start.sh|[repair-call]|s/^       HIRAI_TASK_ROOT="\$lroot" "\$task" load-repair .*$/       :/
2-repair-wait|hooks/session-start.sh|[repair-wait]|s|load-repair >/dev/null 2>\&1 </dev/null \&|load-repair >/dev/null 2>\&1 </dev/null|
X
}

# orca_issues -> 「Orca を実際に使えるか」と「プラグインが入っていない人への見張り」の検査（tests/onboard-orca.sh）。
# 直した形で不備 0 件、壊した写しで必ず不備が出ることを確かめ、問題を返す（無ければ空）
ORCA_MUTANT_JOBS=6
orca_issues() {
  local out line tag rel want ex d n=0
  out="$(bash "$ROOT/scripts/orca-onboard.sh" --selftest 2>&1)" || { printf '%s' "$out"; return 0; }
  out="$(bash "$ROOT/tests/onboard-second.sh" "$ROOT" 2>&1)" || { printf '%s' "$out"; return 0; }
  if [ "${HARNESS_SMOKE_QUICK:-}" = 1 ]; then orca_mutants | grep -c . >> "$R6_SKIP_FILE"; return 0; fi
  d="$(mkt)"
  while IFS= read -r line; do
    tag="${line%%|*}"; line="${line#*|}"; rel="${line%%|*}"; line="${line#*|}"; want="${line%%|*}"; ex="${line#*|}"
    (
      s="$d/$tag"; mkdir -p "$s"; r6_scratch "$s"; mkdir -p "$s/tests"; cp "$ROOT/tests/onboard-orca.sh" "$ROOT/tests/onboard-second.sh" "$s/tests/"; cp "$ROOT/README.md" "$s/"
      cp "$s/$rel" "$s/orig"; sed "$ex" "$s/orig" > "$s/$rel"
      if cmp -s "$s/orig" "$s/$rel"; then printf 'NOEFFECT 壊す式が効かない: %s\n' "$tag" > "$d/$tag.out"; exit 0; fi
      skip=1; [ "$want" != '[list-hang]' ] || skip=
      suite=onboard-orca.sh; case "$tag" in 2-*) suite=onboard-second.sh ;; esac
      got="$(ONBOARD_ORCA_NO_HANG="$skip" bash "$s/tests/$suite" "$s" 2>&1)"
      grep -qF -- "$want" <<<"$got" || printf 'NOFAIL 壊した複製 (%s) で %s %s が出ない: %s\n' "$rel" "$tag" "$want" "$(printf '%s' "$got" | head -1)" > "$d/$tag.out"
    ) &
    n=$((n+1)); [ $((n % ORCA_MUTANT_JOBS)) -ne 0 ] || wait
  done < <(orca_mutants)
  wait
  cat "$d"/*.out 2>/dev/null
  rm -rf "$d"
}

case_10() {
  local f base name desc bad=""
  # (a) .mcp.json は妥当な JSON で、env の値が全て ${...} 参照 (実値の直書き禁止)
  if [ ! -f "$ROOT/.mcp.json" ]; then fail 10 ".mcp.json が存在する" "無い"; return; fi
  if ! python3 -m json.tool "$ROOT/.mcp.json" >/dev/null 2>&1; then
    fail 10 ".mcp.json が妥当な JSON" "読めない"; return
  fi
  bad="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1])).get("mcpServers", {})
bad = []
for name, cfg in d.items():
    if not (cfg.get("command") or cfg.get("url")):
        bad.append(name + ":起動方法なし")
    for k, v in list(cfg.get("env", {}).items()) + list(cfg.get("headers", {}).items()):
        if not (isinstance(v, str) and v.startswith("${")):
            bad.append(name + "." + k + ":直書き")
print(" ".join(bad))
' "$ROOT/.mcp.json" 2>&1)"
  if [ -n "$bad" ]; then fail 10 "MCP の鍵は環境変数参照のみ" "$bad"; return; fi

  # (a-2) 同梱 MCP は版を固定する。プラグイン同梱の MCP は承認を挟まずつながるため、
  # @latest や ref なしの git URL のままだと配布元の任意のコミットが利用者の環境で実行される。
  bad="$(python3 -c '
import json, re, sys
d = json.load(open(sys.argv[1])).get("mcpServers", {})
bad = []
for name, cfg in d.items():
    for a in cfg.get("args", []):
        if not isinstance(a, str):
            continue
        if a.startswith(("git+", "http://", "https://")):
            # git+URL は @<tag/sha> が要る (URL 内の user@host は除く)
            if not re.search(r"@[0-9A-Za-z._/-]+$", a.split("//", 1)[-1]):
                bad.append(name + ":" + a + " に版指定なし")
        elif a.startswith("@") or re.match(r"^[A-Za-z0-9_.-]+@", a):
            # npm パッケージ指定 (@scope/pkg@ver または pkg@ver)
            ver = a.rsplit("@", 1)[-1]
            if ver in ("latest", "next", "canary", "") or not re.match(r"^[0-9]", ver):
                bad.append(name + ":" + a + " が可変の版")
print(" ".join(bad))
' "$ROOT/.mcp.json" 2>&1)"
  if [ -n "$bad" ]; then fail 10 "同梱 MCP は版を固定する" "$bad"; return; fi

  # (a-3) serena は既定だと起動のたびにダッシュボードをブラウザや窓で開く。会話を開いただけで利用者の画面に
  # 出ないよう --open-web-dashboard False を付け、README の表の起動方法は .mcp.json と同じ文字列にする。
  bad="$(mcp_screen_issues "$ROOT/.mcp.json" "$ROOT/README.md")"
  if [ -n "$bad" ]; then fail 10 "同梱 MCP は会話を開いただけで画面に出ない・README の起動方法が同じ" "$bad"; return; fi
  local mw; mw="$(mktemp -d)"
  sed -e '/"--open-web-dashboard"/d' -e 's/"False"/"ide"/' "$ROOT/.mcp.json" > "$mw/1.json"
  sed 's/"False"/"True"/' "$ROOT/.mcp.json" > "$mw/2.json"
  sed 's/"--open-web-dashboard"/"--open-web-dashbord"/' "$ROOT/.mcp.json" > "$mw/3.json"
  sed 's/ --open-web-dashboard False`/`/' "$ROOT/README.md" > "$mw/README.md"
  for f in "$mw/1.json" "$mw/2.json" "$mw/3.json"; do
    [ -n "$(mcp_screen_issues "$f" "$ROOT/README.md")" ] || bad="$bad 壊した複製 $(basename "$f") が FAIL しない"
  done
  [ -n "$(mcp_screen_issues "$ROOT/.mcp.json" "$mw/README.md")" ] || bad="$bad 壊した複製 README.md が FAIL しない"
  rm -rf "$mw"
  if [ -n "$bad" ]; then fail 10 "serena の引数と README の起動方法の確かめが空振りしない" "$bad"; return; fi

  # (b) agents/*.md は name (= ファイル名) と description を frontmatter に持つ
  if [ ! -d "$ROOT/agents" ]; then fail 10 "agents/ が存在する" "無い"; return; fi
  local n=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$(( n + 1 )); base="$(basename "$f" .md)"
    name="$(awk 'NR==1&&$0!="---"{exit} NR>1&&/^---[[:space:]]*$/{exit} sub(/^name:[[:space:]]*/,""){print;exit}' "$f")"
    desc="$(awk 'NR==1&&$0!="---"{exit} NR>1&&/^---[[:space:]]*$/{exit} /^description:[[:space:]]*./{print "ok";exit}' "$f")"
    [ "$name" = "$base" ] || bad="$bad ${base}:name=${name:-無し}"
    [ "$desc" = "ok" ] || bad="$bad ${base}:description無し"
  done < <(find "$ROOT/agents" -maxdepth 1 -name '*.md' 2>/dev/null | sort)
  if [ "$n" -eq 0 ]; then fail 10 "agents/*.md が 1 件以上" "0 件"; return; fi
  if [ -n "$bad" ]; then fail 10 "agent の frontmatter" "不備:$bad"; return; fi

  # (c) plugin.json が既定フォルダを再宣言していない。
  # commands / agents は「既定を置き換える」キーであり、hooks は既定の hooks/hooks.json と
  # 二重になると読み込み自体が失敗する。v0.6.0 はこの 3 キーを書いたため 12 command と
  # 3 agent が登録されず、プラグインが failed to load になった。既定配置に任せるのが正。
  bad="$(python3 -c '
import json, os, sys
root = sys.argv[1]
m = json.load(open(os.path.join(root, ".claude-plugin/plugin.json")))
print(" ".join(k for k in ("commands", "agents", "hooks") if k in m))
' "$ROOT" 2>&1)"
  if [ -n "$bad" ]; then
    fail 10 "plugin.json は既定フォルダを再宣言しない" "既定を上書きするキー:$bad"; return
  fi

  # (d) /state save の「次回に効くもの」工程。手順書そのものを検査する。
  # 承認の要否を取り違えると 2 方向に壊れる — (1) ルールが承認なしに増え、毎セッションの
  # 予算が黙って尽きる (2) 逆に T2 への追記まで止まり、何も残らない。並びと語で両方を止める。
  # 位置は見出し番号ではなくバイト位置で見るので、番号を振り直しても壊れない。
  # 行数の上限は 170（4.6.0 で 150 から上げた。索引の手順〔save の 7・resume の直近の経緯と grep の案内〕に 20 行ほど要り、
  # 既存の文を削って収めると意味が落ちる。/state を打ったときだけ読まれる手順書で、常時読まれる予算〔case 4・5〕には載らない）。
  local sm="$ROOT/commands/state.md" n_sm marker off prev=-1 key sm_max=170
  if [ ! -f "$sm" ]; then fail 10 "commands/state.md が存在する" "無い"; return; fi
  n_sm="$(grep -c '' "$sm" | tr -d ' ')"
  if [ "${n_sm:-0}" -gt "$sm_max" ]; then
    fail 10 "commands/state.md <= ${sm_max} 行" "${n_sm} 行 -- 詳細は skill 側へ出す"; return
  fi
  # 並び: 節の見出し → 0 件なら書かない → 承認を取る → /add-rule へ渡す
  for marker in '次回に効くものを置く' '0 件なら' 'AskUserQuestion' 'tkm-harness:add-rule'; do
    off="$(grep -obF -m1 "$marker" "$sm" 2>/dev/null | head -n 1 | cut -d: -f1)"  # -m1 は 1 行の中の一致をすべて出す
    if [ -z "$off" ]; then bad="$bad state.md:[${marker}]が無い"; continue; fi
    if [ "$off" -le "$prev" ]; then bad="$bad state.md:[${marker}]の順序が逆"; fi
    prev="$off"
  done
  # 自動で書く側 (承認不要・追記のみ) と、承認が要る側の切り分けが本文に残っている
  for key in 'harness_incidents_file' '追記のみ' '承認不要' 'Documents index' \
             'tkm-harness:context-engineering'; do
    grep -qF "$key" "$sm" || bad="$bad state.md:[${key}]が無い"
  done
  if [ -n "$bad" ]; then fail 10 "/state save が次回へ効かせる工程を持つ" "$bad"; return; fi

  # (d2) 索引（4.6.0・テックリード 2026-12-01）。save は 退避（必ず）→ latest.md → 索引に 1 回分 → 次回に効くもの、
  # resume は latest.md に加えて索引の末尾を読み、「直近の経緯」と grep の案内を出す。退避は任意の節に戻さない。
  # 関数の振る舞いは r6_state_checks が見る。ここは手順書がその関数を正しい並びで呼ぶことを見る。
  prev=-1
  for marker in 'cp "$S/latest.md" "$S/$(date +%Y%m%d-%H%M).md"' '**上書き**' 'harness_state_index_append "$S"' \
                '## 次回に効くものを置く' '# 再開 (`/state resume`)' 'harness_state_index_tail "$S"' '直近の経緯' \
                "grep -n '<語>'"; do
    off="$(grep -obF -m1 -- "$marker" "$sm" 2>/dev/null | head -n 1 | cut -d: -f1)"
    if [ -z "$off" ]; then bad="$bad state.md:[${marker}]が無い"; continue; fi
    if [ "$off" -le "$prev" ]; then bad="$bad state.md:[${marker}]の順序が逆"; fi
    prev="$off"
  done
  for key in '. "$P/scripts/state-index.sh"' 'HARNESS_STATE_INDEX_TAIL' '困ったとき' '消える場所を指さない' \
             '問いの番号' '成果物:' '学び:' '本体の作業ツリー' 'harness_state_index_file "$S"'; do
    grep -qF -- "$key" "$sm" || bad="$bad state.md:[${key}]が無い"
  done
  grep -qF '履歴を残す場合' "$sm" && bad="$bad state.md:退避が任意の節（履歴を残す場合）に残っている"
  grep -qF '[ -f "$S/latest.md" ] && cp' "$sm" && bad="$bad state.md:退避が && の連鎖で終わる（latest.md が無いと Bash ツールが失敗と返す）"
  if [ -n "$bad" ]; then fail 10 "/state の索引（save で足す・resume で末尾を読む）" "$bad"; return; fi
  local r6st; r6st="$(r6_suite state)"
  if [ -n "$r6st" ]; then fail 10 "/state の索引の振る舞い（scripts/state-index.sh・開始時の前回の続き）" "$r6st"; return; fi

  # (e) 承認テンプレート (T2) の本体と、承認を求める全コマンドからのポインタ。
  # 「〜してよいですか」だけでは承認する側が判断できない (rules/core.md 「承認はカードで
  # 求める」)。本体は T2 の 1 か所に置き、各コマンドはポインタだけを持つ
  # (丸写しすると片方が陳腐化する)。適用先はルール追加に限らず、タスク着手・完了・設計 draft・
  # 設定変更・元に戻せない操作まで含む。
  local at="$ROOT/$APPROVAL_TEMPLATE" it
  if [ ! -f "$at" ]; then fail 10 "承認テンプレート (T2) が存在する" "$APPROVAL_TEMPLATE が無い"; return; fi
  for it in $APPROVAL_ITEMS; do
    grep -qF "$it" "$at" || bad="$bad 承認テンプレート:[${it}]が無い"
  done
  grep -qF 'AskUserQuestion' "$at" || bad="$bad 承認テンプレート:[AskUserQuestion]が無い"
  # 記入例は 2 つ以上 (ルール追加だけの型にしない = 汎用であることの担保)
  local n_ex; n_ex="$(grep -c '^## 記入例' "$at" | tr -d ' ')"
  [ "${n_ex:-0}" -ge 2 ] || bad="$bad 承認テンプレート:記入例が ${n_ex:-0} 件 (2 件以上要る)"
  grep -q '悪い例' "$at" || bad="$bad 承認テンプレート:悪い例と良い例が無い"
  # v2.8.0: カードは 3 種 (承認・判断・人の作業) と issue の本文の目印を持ち、記入例のカード自身が
  # 長さの決まり (値は 1 行 60 字・1 行目は 80 字・全体 400 字) を守る。型の見本が決まりを破ると、
  # AI はそちらを真似る。進め方の用語集も同梱し、/init が導入先へ配る。
  for it in '判断カード' '人の作業カード' '<!-- card:approval -->' '<!-- card:decision -->' '<!-- card:work -->' '<!-- /card -->'; do
    grep -qF -- "$it" "$at" || bad="$bad 承認テンプレート:[${it}]が無い"
  done
  local cardbad
  cardbad="$(python3 - "$at" <<'PYCARD'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
out = []
for m in re.finditer(r"## (記入例 [0-9]+)[^\n]*\n\n```\n(.*?)```", s, re.S):
    rows = m.group(2).strip("\n").split("\n")
    if sum(len(r) for r in rows) > 400:
        out.append(m.group(1) + ":400字超")
    for i, r in enumerate(rows):
        val = r.partition(": ")[2]
        if len(val) > (80 if i == 0 else 60):
            out.append(m.group(1) + ":" + r.partition(":")[0] + "が長い")
    if any(r.startswith("承認すると") for r in rows) and not any(("戻せる" in r or "戻せない" in r) for r in rows if r.startswith("承認すると")):
        out.append(m.group(1) + ":承認すると に戻せるか が無い")
print(" ".join(out))
PYCARD
)"
  [ -z "$cardbad" ] || bad="$bad 承認テンプレート:記入例のカードが決まりを破る(${cardbad})"
  # コマンドの中のカードの例も同じ決まりで見る (AI はコマンドの例も真似る)。
  # 「決めること:」で始まる行から 7 行 (字下げは外す) を 1 枚とみなす。
  local cmdbad
  cmdbad="$(python3 - "$ROOT/commands" <<'PYCMD'
import pathlib, sys
out = []
for f in sorted(pathlib.Path(sys.argv[1]).glob("*.md")):
    rows = f.read_text(encoding="utf-8").split("\n")
    for i, r in enumerate(rows):
        if not r.strip().startswith("決めること: "):
            continue
        card = [x.strip() for x in rows[i:i + 7]]
        if sum(len(x) for x in card) > 400:
            out.append(f.name + ":400字超")
        for j, x in enumerate(card):
            if len(x.partition(": ")[2]) > (80 if j == 0 else 60):
                out.append(f.name + ":" + x.partition(":")[0] + "が長い")
        if not any(("戻せる" in x or "戻せない" in x) for x in card if x.startswith("承認すると")):
            out.append(f.name + ":承認すると に戻せるか が無い")
print(" ".join(out))
PYCMD
)"
  [ -z "$cmdbad" ] || bad="$bad コマンドの中のカードの例が決まりを破る(${cmdbad})"
  # 進め方の用語集 (wave・feature・8 状態) は GitHub Project の形の用語 (タスク管理の機能) で、プラグインには在るが /init は導入先へ配らない。
  [ -f "$ROOT/docs/rules-reference/glossary.md" ] || bad="$bad 進め方の用語集 (docs/rules-reference/glossary.md) が無い"
  grep -q 'glossary' "$ROOT/commands/init.md" && bad="$bad /init が用語集を導入先へ配る形になっている (配らない決まり)"
  # ファイルのどこかに path が在るだけでは足りない。承認の場面と結びついていない行
  # (置き場の説明・配置手順など) でも grep は通ってしまい、v1.14.2 で init.md を検査対象に
  # 入れた際に「承認のポインタを消しても、配置手順に同じパスが残っていて PASS する」ことが
  # 実測で分かった。**ポインタは AskUserQuestion と同じ 1 行に在る**ことまで見る。
  local site sp n_site=0 aline
  for site in $APPROVAL_SITES; do
    sp="$ROOT/commands/$site"
    if [ ! -f "$sp" ]; then bad="$bad commands/${site} が無い"; continue; fi
    n_site=$(( n_site + 1 ))
    aline="$(grep -F "$APPROVAL_TEMPLATE" "$sp" 2>/dev/null | grep -cF 'AskUserQuestion' | tr -d ' ')"
    if [ "${aline:-0}" -eq 0 ]; then
      bad="$bad ${site}:型へのポインタが AskUserQuestion と同じ行に無い"; continue
    fi
    # カードの語は同じ行のこともあれば直後の箇条書きのこともある (add-rule.md)。行は問わず、
    # ファイル内に 7 語すべてが在ることを見る。
    for it in $APPROVAL_ITEMS; do
      grep -qF "$it" "$sp" || bad="$bad ${site}:[${it}]が無い"
    done
  done
  if [ -n "$bad" ]; then fail 10 "承認を求める箇所は承認カードを出す" "$bad"; return; fi

  # 承認の型は**導入先にも要る**。ポインタは「導入先の docs/rules-reference/ (無ければプラグイン
  # 同梱の同名ファイル)」の 2 段書きで必ず解決するが、v1.14.1 まで導入先に実体が無く、1 段目を
  # 開いた利用者は空振りしていた。/init の手順 7 と /update の手順 4 を**逐語に取り出して**実行し、
  # (a) 無ければ配布版と 1 バイト違わず置く (b) 在れば触らない (c) 全プロジェクト共通 (user) と
  # docs/ の無い環境には作らない、を実挙動で確かめる。手順書そのものを走らせるので、
  # 文書と実挙動が離れた時点でここが落ちる。
  local at_blk ab ub aw abad="" uhit v
  at_blk='/^```bash$/ { b = ""; c = 1; next }
          c && /^```$/ { if (b ~ /rules-reference\/approval-template\.md/) { printf "%s", b; exit } c = 0; next }
          c { b = b $0 "\n" }'
  ab="$(awk "$at_blk" "$ROOT/commands/init.md")"
  ub="$(awk "$at_blk" "$ROOT/commands/update.md")"
  [ -n "$ab" ] || abad="$abad /init に承認の型を置く手順が無い"
  [ -n "$ub" ] || abad="$abad /update に承認の型を足す手順が無い"
  if [ -z "$abad" ]; then
    aw="$(mkt)"; mkdir -p "$aw/proj" "$aw/home" "$aw/u" "$aw/up/docs/rules-reference" "$aw/nod"
    # (a) /init 手順 7: 何も無いところに、配布版と同じ中身で置く
    ( cd "$aw/proj" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ab" ) >/dev/null 2>&1 \
      || abad="$abad /init 手順 7 が exit 0 で終わらない"
    cmp -s "$at" "$aw/proj/docs/rules-reference/approval-template.md" \
      || abad="$abad /init が承認の型を置かない (または中身が配布版と違う)"
    # (b) 2 回目は上書きしない (利用者が書き足した中身が消えない)
    printf 'USER-EDIT\n' >> "$aw/proj/docs/rules-reference/approval-template.md"
    ( cd "$aw/proj" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ab" ) >/dev/null 2>&1
    grep -q 'USER-EDIT' "$aw/proj/docs/rules-reference/approval-template.md" \
      || abad="$abad /init の 2 回目が承認の型を上書きした"
    # (b-2) PR の本文の雛形: 無ければ .github/ に配布版と 1 バイト違わず置き、在れば触らない (1 回目の実行で置かれている)
    cmp -s "$ROOT/templates/pull_request_template.md" "$aw/proj/.github/pull_request_template.md" \
      || abad="$abad /init が PR の雛形を置かない (または中身が配布版と違う)"
    printf 'USER-PR\n' >> "$aw/proj/.github/pull_request_template.md"
    ( cd "$aw/proj" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ab" ) >/dev/null 2>&1
    grep -q 'USER-PR' "$aw/proj/.github/pull_request_template.md" \
      || abad="$abad /init の 2 回目が PR の雛形を上書きした"
    # docs/ や リポ直下に別の置き場で在れば .github/ に重ねて置かない
    mkdir -p "$aw/prd/docs" "$aw/prr"; printf 'MINE\n' > "$aw/prd/docs/pull_request_template.md"; printf 'MINE\n' > "$aw/prr/PULL_REQUEST_TEMPLATE.md"
    ( cd "$aw/prd" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ab" ) >/dev/null 2>&1
    ( cd "$aw/prr" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ab" ) >/dev/null 2>&1
    { [ ! -e "$aw/prd/.github/pull_request_template.md" ] && [ "$(cat "$aw/prd/docs/pull_request_template.md")" = MINE ]; } \
      || abad="$abad /init が docs/ の PR の雛形があるのに .github/ へ置いた (または触った)"
    { [ ! -e "$aw/prr/.github/pull_request_template.md" ] && [ "$(cat "$aw/prr/PULL_REQUEST_TEMPLATE.md")" = MINE ]; } \
      || abad="$abad /init がリポ直下の PR の雛形があるのに .github/ へ置いた (または触った)"
    # (c) 全プロジェクト共通 (user) では docs/ ごと作らない (PR の雛形も置かない)
    ( cd "$aw/u" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "${ab/SCOPE=;/SCOPE=user;}" ) >/dev/null 2>&1
    [ -e "$aw/u/docs" ] && abad="$abad /init user が docs/ を作っている"
    [ -e "$aw/u/.github" ] && abad="$abad /init user が .github/ を作っている"
    # (c-2) /init 手順 5 の mode.yml: user ではホームの雛形から「機能の切り替え（tasks / worktree / notify）」の案内と nightly_ci: を写さず、project には写す
    # (tasks・worktree・notify の値そのものは settings.json の env に書く。雛形には案内の 3 行だけ)。
    # 逐語に取り出した block を走らせ、user の sed を無効にした block では FAIL することも見る (DC2-09)。
    local mb mbx mi blk
    mb="$(awk '/^```bash$/ { b = ""; c = 1; next } c && /^```$/ { if (b ~ /templates\/mode\.yml/) { printf "%s", b; exit } c = 0; next } c { b = b $0 "\n" }' "$ROOT/commands/init.md")"
    mbx="$(printf '%s' "$mb" | sed "s|sed -i.bak '/^# 機能の切り替え/,\$d' \"\$MF\"|true|")"
    if [ -z "$mb" ] || [ "$mb" = "$mbx" ]; then abad="$abad /init の mode.yml の block を取り出せない・壊せない"; else
      for mi in ok broken; do
        rm -rf "$aw/mu" "$aw/mp"; mkdir -p "$aw/mu/home" "$aw/mp"
        blk="$mb"; [ "$mi" = broken ] && blk="$mbx"
        ( cd "$aw/mu" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/mu/home" bash -c "${blk/SCOPE=;/SCOPE=user;}" ) >/dev/null 2>&1
        ( cd "$aw/mp" && git init -q . 2>/dev/null; env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/mu/home2" bash -c "$blk" ) >/dev/null 2>&1
        if [ "$mi" = ok ]; then
          grep -q '^mode: ' "$aw/mu/home/.claude/mode.yml" 2>/dev/null || abad="$abad /init user がホームに mode.yml を置かない"
          grep -qE 'TKM_HARNESS_TASKS|^nightly_ci:' "$aw/mu/home/.claude/mode.yml" 2>/dev/null && abad="$abad /init user がホームへ tasks・worktree・notify の案内か nightly_ci: を写した"
          grep -qE '^(tasks|worktree|notify):' "$aw/mp/.claude/mode.yml" 2>/dev/null && abad="$abad /init project が mode.yml に tasks:・worktree:・notify: の行を写した (値は settings.json の env に書く)"
          grep -q 'TKM_HARNESS_TASKS' "$aw/mp/.claude/mode.yml" 2>/dev/null || abad="$abad /init project が mode.yml に settings.json の env の案内を写さない"
          [ ! -e "$aw/mu/.claude/settings.local.json" ] && [ ! -e "$aw/mu/home/.claude/settings.local.json" ] || abad="$abad /init user が settings.local.json に進め方を書いた"
          # 進め方の本体は settings.local.json。書くかは mode.yml を置く前に決める: mode.yml か settings の進め方が前から在れば書かない・無ければ質問 3 の答えを書く。
          # 4.9.1 までは置いたあとに判定し、いま置いた mode.yml を数えて書かなかった（2026-12-07）
          if command -v python3 >/dev/null 2>&1; then
            _init_mm() { python3 -I -c 'import json, sys
try: print(json.load(open(sys.argv[1])).get("env", {}).get("TKM_HARNESS_MODE", ""))
except Exception: print("")' "$1"; }
            _init_run() { ( cd "$1" || exit 9; git init -q . 2>/dev/null; env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$2" ${4:-} bash -c "$3" 2>&1 ); }
            [ "$(_init_mm "$aw/mp/.claude/settings.local.json")" = normal ] || abad="$abad /init project が settings.local.json に TKM_HARNESS_MODE を書かない"
            [ -z "$(_init_mm "$aw/mp/.claude/settings.json")" ] || abad="$abad /init project が進め方をリポに入る settings.json に書いた"
            # 答えの値を書く（雛形の mode: normal と同じ値では見分けられないので loop で答える）
            mkdir -p "$aw/mq"; _init_run "$aw/mq" "$aw/mu/home2" "${blk/MODE=normal/MODE=loop}" >/dev/null
            [ "$(_init_mm "$aw/mq/.claude/settings.local.json")" = loop ] || abad="$abad /init project が質問 3 の答え (loop) を settings.local.json に書かない"
            # settings に進め方が前から在れば上書きしない。答えと違えば、その値のままだと 1 行言う（ホームの settings.json・プロジェクトの settings.local.json）
            mkdir -p "$aw/mh/home/.claude" "$aw/mh/p"; printf '{"env":{"TKM_HARNESS_MODE":"loop"}}\n' > "$aw/mh/home/.claude/settings.json"
            o="$(_init_run "$aw/mh/p" "$aw/mh/home" "$blk")"
            { [ -z "$(_init_mm "$aw/mh/p/.claude/settings.local.json")" ] && case "$o" in *'進め方は設定済みの loop のまま'*) true ;; *) false ;; esac; } \
              || abad="$abad /init project がホームの settings.json の進め方 (loop) を覆った・黙った"
            mkdir -p "$aw/mc/.claude"; printf '{"env":{"TKM_HARNESS_MODE":"loop"}}\n' > "$aw/mc/.claude/settings.local.json"
            o="$(_init_run "$aw/mc" "$aw/mu/home2" "$blk")"
            { [ "$(_init_mm "$aw/mc/.claude/settings.local.json")" = loop ] && case "$o" in *'進め方は設定済みの loop のまま'*) true ;; *) false ;; esac; } \
              || abad="$abad /init project が前から在る settings.local.json の進め方 (loop) を覆った・黙った"
            # settings.local.json が JSON として読めないときは、書けないことを 1 行で言う（黙らない）
            mkdir -p "$aw/mb/.claude"; printf '{"permissions": {,}\n' > "$aw/mb/.claude/settings.local.json"
            o="$(_init_run "$aw/mb" "$aw/mu/home2" "$blk")"
            case "$o" in *'TKM_HARNESS_MODE を settings.local.json に書けません'*) ;; *) abad="$abad /init project が settings.local.json に書けなかったのに黙った" ;; esac
            [ "$(cat "$aw/mb/.claude/settings.local.json")" = '{"permissions": {,}' ] || abad="$abad /init project が壊れた settings.local.json を書き換えた"
            # 壊れた settings.local.json とホームの settings.json の値: 壊れていることも 1 行言う（/config も書けないため）
            mkdir -p "$aw/mg/home/.claude" "$aw/mg/p/.claude"; printf '{"env":{"TKM_HARNESS_MODE":"normal"}}\n' > "$aw/mg/home/.claude/settings.json"; printf '{,}\n' > "$aw/mg/p/.claude/settings.local.json"
            o="$(_init_run "$aw/mg/p" "$aw/mg/home" "$blk")"
            { case "$o" in *'JSON として読めません'*) true ;; *) false ;; esac && [ "$(cat "$aw/mg/p/.claude/settings.local.json")" = '{,}' ]; } \
              || abad="$abad /init project が壊れた settings.local.json を黙って残した (ホームに値が在るとき)"
            # 使えない値（normal・loop 以外・型違い）は上書きせず 1 行言う。同じ値は黙る
            for iv in '"auto"' 'true'; do
              rm -rf "$aw/mv"; mkdir -p "$aw/mv/.claude"; printf '{"env":{"TKM_HARNESS_MODE":%s}}\n' "$iv" > "$aw/mv/.claude/settings.local.json"
              o="$(_init_run "$aw/mv" "$aw/mu/home2" "$blk")"
              { case "$o" in *'は使えない値です'*) true ;; *) false ;; esac && grep -qF "\"TKM_HARNESS_MODE\":$iv" <(tr -d ' \n' < "$aw/mv/.claude/settings.local.json" | sed 's/{"env":{"TKM_HARNESS_MODE":/"TKM_HARNESS_MODE":/'); } \
                || abad="$abad /init project が settings の使えない値 ($iv) を覆った・黙った"
            done
            rm -rf "$aw/ms"; mkdir -p "$aw/ms/home/.claude" "$aw/ms/p"; printf '{"env":{"TKM_HARNESS_MODE":"normal"}}\n' > "$aw/ms/home/.claude/settings.json"
            o="$(_init_run "$aw/ms/p" "$aw/ms/home" "$blk")"
            case "$o" in *設定済み*|*使えない*|*書けません*) abad="$abad /init project が settings の値と同じ答えなのに言った" ;; esac
            [ ! -e "$aw/ms/p/.claude/settings.local.json" ] || abad="$abad /init project が settings の値と同じ答えを settings.local.json に書いた"
            # HC_MODE と環境変数は数えない（4.9.1 までの harness_setting 版は、これらがあると書かなかった）
            rm -rf "$aw/me"; mkdir -p "$aw/me"
            _init_run "$aw/me" "$aw/mu/home2" "$blk" "HC_MODE=loop TKM_HARNESS_MODE=loop" >/dev/null
            [ "$(_init_mm "$aw/me/.claude/settings.local.json")" = normal ] || abad="$abad /init project が HC_MODE・環境変数の進め方 (loop) を数えて答え (normal) を書かない"
            # git の worktree では本体の checkout に書き、worktree には書かない
            rm -rf "$aw/mw"; mkdir -p "$aw/mw/main"; ( cd "$aw/mw/main" && git init -q . && git -c user.email=a@b -c user.name=n commit -q --allow-empty -m x && git worktree add -q ../wt -b wtb ) >/dev/null 2>&1
            o="$(_init_run "$aw/mw/wt" "$aw/mu/home2" "$blk")"
            { [ "$(_init_mm "$aw/mw/main/.claude/settings.local.json")" = normal ] && [ ! -e "$aw/mw/wt/.claude/settings.local.json" ]; } \
              || abad="$abad /init project が worktree で本体の checkout に書かない (または worktree に書いた)"
            # ホームが git のリポでも、その下の git でないプロジェクトの答えをホームの settings.local.json に書かない
            rm -rf "$aw/mx"; mkdir -p "$aw/mx/home/work/p1" "$aw/mx/home/work/p2"; git -C "$aw/mx/home" init -q . 2>/dev/null
            ( cd "$aw/mx/home/work/p1" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/mx/home" bash -c "${blk/MODE=normal/MODE=loop}" ) >/dev/null 2>&1
            o="$(cd "$aw/mx/home/work/p2" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/mx/home" bash -c "$blk" 2>&1)"
            { [ ! -e "$aw/mx/home/.claude/settings.local.json" ] && [ "$(_init_mm "$aw/mx/home/work/p1/.claude/settings.local.json")" = loop ] && [ "$(_init_mm "$aw/mx/home/work/p2/.claude/settings.local.json")" = normal ]; } \
              || abad="$abad /init project がホームの git のリポの ~/.claude/settings.local.json に書いた (または別プロジェクトの答えを捨てた)"
            # monorepo のパッケージ: toplevel の mode.yml を使うとき、質問 3 の答えと違えば 1 行言う（自分の mode.yml を使うときは言わない）
            rm -rf "$aw/mm"; mkdir -p "$aw/mm/.claude" "$aw/mm/apps/api/.claude"; printf 'mode: normal\n' > "$aw/mm/.claude/mode.yml"; printf '{}\n' > "$aw/mm/apps/api/.claude/settings.json"; git -C "$aw/mm" init -q . 2>/dev/null
            o="$(cd "$aw/mm/apps/api" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/mu/home2" bash -c "${blk/MODE=normal/MODE=loop}" 2>&1)"
            case "$o" in *"$aw/mm/.claude/mode.yml の normal を使います"*) ;; *) abad="$abad /init project が monorepo のパッケージで toplevel の mode.yml を使うのに黙って答え (loop) を捨てた" ;; esac
            # python3 が無いときは、書けない理由を分けて 1 行言う
            mkdir -p "$aw/nopy" "$aw/mn"; for c in git sed cp mkdir grep dirname rm cat head ls sort tail awk tr cut basename readlink uname mv chmod date wc env bash; do ln -sf "$(command -v $c)" "$aw/nopy/$c" 2>/dev/null; done
            o="$(cd "$aw/mn" && git init -q . 2>/dev/null; env PATH="$aw/nopy" CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/mu/home2" "$aw/nopy/bash" -c "$blk" 2>&1)"
            { case "$o" in *'（python3 が無い）'*) true ;; *) false ;; esac && [ ! -e "$aw/mn/.claude/settings.local.json" ]; } \
              || abad="$abad /init project が python3 が無いのに書けない理由を言わなかった"
            # 前から在る mode.yml（プロジェクト側・ホーム側）は決まっている側に数え、settings.local.json に書かない（質問 3 を飛ばす条件）
            mkdir -p "$aw/mk/.claude"; printf 'mode: loop\n' > "$aw/mk/.claude/mode.yml"
            o="$(_init_run "$aw/mk" "$aw/mu/home2" "$blk")"
            case "$o" in *使います*) abad="$abad /init project が自分の mode.yml を使うのに「使います」と言った" ;; esac
            { case "$o" in *"kept   $aw/mk/.claude/mode.yml"*) true ;; *) false ;; esac && [ ! -e "$aw/mk/.claude/settings.local.json" ]; } \
              || abad="$abad /init project が前から在るプロジェクト側の mode.yml (loop) を残さない・settings.local.json で覆った"
            mkdir -p "$aw/mj/home/.claude" "$aw/mj/p"; printf 'mode: loop\n' > "$aw/mj/home/.claude/mode.yml"
            o="$(_init_run "$aw/mj/p" "$aw/mj/home" "$blk")"
            { case "$o" in *"kept   $aw/mj/home/.claude/mode.yml"*) true ;; *) false ;; esac && [ ! -e "$aw/mj/p/.claude/settings.local.json" ] && [ ! -e "$aw/mj/p/.claude/mode.yml" ]; } \
              || abad="$abad /init project がホーム側の mode.yml (loop) があるのにプロジェクトへ進め方を書いた"
          fi
        else
          grep -q 'TKM_HARNESS_TASKS' "$aw/mu/home/.claude/mode.yml" 2>/dev/null || abad="$abad 壊した init の block (user の sed 無効) でも user のホームに案内が写らない (確かめが空振り)"
        fi
      done
    fi
    # (d) /update 手順 4: docs/rules-reference が在って型が無ければ足す / 在れば触らない
    ( cd "$aw/up" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ub" ) >/dev/null 2>&1
    cmp -s "$at" "$aw/up/docs/rules-reference/approval-template.md" \
      || abad="$abad /update が承認の型を足さない"
    printf 'USER-EDIT\n' >> "$aw/up/docs/rules-reference/approval-template.md"
    ( cd "$aw/up" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ub" ) >/dev/null 2>&1
    # 雛形が 3.0.x の 9 節 (v1) のままなら outdated を 1 行出し、書き換えない。今の版・雛形なしでは出さない
    mkdir -p "$aw/up/.github"
    for v in v1 v2; do
      printf '<!-- hirai-lite: pull_request_template %s -->\nx\n' "$v" > "$aw/up/.github/pull_request_template.md"
      uhit="$( cd "$aw/up" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ub" 2>&1 | grep -cxF 'outdated .github/pull_request_template.md' )"
      [ "$v:$uhit" = v1:1 ] || [ "$v:$uhit" = v2:0 ] || abad="$abad /update の手順 4 が雛形 $v で outdated を ${uhit} 回出した"
      [ "$(wc -l < "$aw/up/.github/pull_request_template.md" | tr -d ' ')" = 2 ] || abad="$abad /update の手順 4 が雛形を書き換えた"
    done
    rm -f "$aw/up/.github/pull_request_template.md"
    grep -q 'USER-EDIT' "$aw/up/docs/rules-reference/approval-template.md" \
      || abad="$abad /update が既存の承認の型を上書きした"
    # (e) docs/rules-reference が無い環境 (全プロジェクト共通で入れた場合) には新設しない
    ( cd "$aw/nod" && env CLAUDE_PLUGIN_ROOT="$ROOT" HOME="$aw/home" bash -c "$ub" ) >/dev/null 2>&1
    [ -e "$aw/nod/docs" ] && abad="$abad /update が docs/ を新設している"
    rm -rf "$aw"
  fi
  if [ -n "$abad" ]; then fail 10 "承認の型は導入先にも置かれる" "$abad"; return; fi

  # (f) プラグイン本体の場所の解決 (素材行)。$CLAUDE_PLUGIN_ROOT は**空で渡ることがある**ため、
  # これを直にパスの前へ置いた行は実環境で失敗する。v1.4.0 に /init で直したのに /update には
  # 取り残され、v1.14.0 の /update が手順 0 の冒頭で落ちた。**同じクラスの欠陥を横に残さない**ため、
  # commands/ 全体を機械で見る — (1) 無防備な使用が 0 件 (2) 素材行は 1 種類だけ (2 か所で
  # 書き方が割れると片方だけ直る) (3) 未設定でも実際に最新の版を解決できる (4) 共通ライブラリの
  # harness_plugin_root と同じ答えを返す (解決の作法が離れたらここが落ちる)。
  local pr_bad="" boot n_boot n_uniq unguarded pw out_boot out_fn n_up
  # 除外は素材行 (cache の fallback `cache/*/tkm-harness/` を持つ行) だけに絞る。
  # 末尾の / までを含めるので、退役した旧系列 (`cache/*/hirai-lite-v2/`) へ落ちる行が
  # 紛れ込んでも「無防備な使用」として引っかかる。
  unguarded="$(grep -n 'CLAUDE_PLUGIN_ROOT' "$ROOT"/commands/*.md \
               | grep -vF 'plugins/cache/*/tkm-harness/' | head -3)"
  [ -z "$unguarded" ] || pr_bad="$pr_bad 無防備な使用:[${unguarded}]"
  n_boot="$(grep -h '^P="${CLAUDE_PLUGIN_ROOT' "$ROOT"/commands/*.md | grep -c . | tr -d ' ')"
  n_uniq="$(grep -h '^P="${CLAUDE_PLUGIN_ROOT' "$ROOT"/commands/*.md | sort -u | grep -c . | tr -d ' ')"
  [ "${n_boot:-0}" -ge 2 ] || pr_bad="$pr_bad 素材行が ${n_boot:-0} 本 (init と update の両方に要る)"
  [ "${n_uniq:-0}" -eq 1 ] || pr_bad="$pr_bad 素材行の書き方が ${n_uniq:-0} 通りに割れている"
  for f in init.md update.md; do
    grep -q '^P="${CLAUDE_PLUGIN_ROOT' "$ROOT/commands/$f" || pr_bad="$pr_bad ${f}:素材行が無い"
  done
  boot="$(grep -h -m1 '^P="${CLAUDE_PLUGIN_ROOT' "$ROOT/commands/update.md")"
  if [ -z "$boot" ]; then
    fail 10 "/update の素材行" "commands/update.md から取り出せない"; return
  fi
  # 未設定 + 偽 HOME で逐語実行する。installed_plugins.json に tkm-harness の entry を 2 版
  # (3.0.0 / 3.10.0。辞書順だと "3.10.0" < "3.0.0" になるので、単純な文字列比較では古い版を
  # 選んでしまう) 置き、**退役した旧系列 hirai-lite-v2 の entry を、より大きい版 (9.9.0・DECOY) で**
  # 置く。cache にも tkm-harness と hirai-lite-v2 の両方を、配布元の段を fork の名前 (some-fork) にして置く
  # (配布元の段は決め打ちしない)。tkm-harness の最大版 (3.10.0) が勝ち、
  # hirai-lite-v2 には落ちない (3.0.0 の決め打ち撤去の退行を拾う)。
  pw="$(mkt)"; mkdir -p "$pw/proj" "$pw/td"
  local v3a="$pw/home/.claude/plugins/inst3/3.0.0" v3b="$pw/home/.claude/plugins/inst3/3.10.0" v2d="$pw/home/.claude/plugins/inst2/9.9.0"
  mkdir -p "$v3a" "$v3b" "$v2d"
  printf 'OLD\n' > "$v3a/VERSION"
  printf 'NEW\n' > "$v3b/VERSION"
  printf 'DECOY\n' > "$v2d/VERSION"
  mkdir -p "$pw/home/.claude/plugins"
  cat > "$pw/home/.claude/plugins/installed_plugins.json" <<JSONEOF
{"version":2,"plugins":{
  "tkm-harness@tkm-harness":[
    {"scope":"project","projectPath":"/a","installPath":"$v3a","version":"3.0.0"},
    {"scope":"project","projectPath":"/b","installPath":"$v3b","version":"3.10.0"}
  ],
  "hirai-lite-v2@hirai-lite":[
    {"scope":"project","projectPath":"/c","installPath":"$v2d","version":"9.9.0"}
  ]
}}
JSONEOF
  mkdir -p "$pw/home/.claude/plugins/cache/some-fork/tkm-harness/3.0.0" \
           "$pw/home/.claude/plugins/cache/some-fork/hirai-lite-v2/9.9.0"
  printf 'OLD\n' > "$pw/home/.claude/plugins/cache/some-fork/tkm-harness/3.0.0/VERSION"
  printf 'DECOY\n' > "$pw/home/.claude/plugins/cache/some-fork/hirai-lite-v2/9.9.0/VERSION"
  out_boot="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
              bash -c "$boot"'; cat "$P/VERSION"' 2>&1)"
  [ "$out_boot" = NEW ] \
    || pr_bad="$pr_bad installed_plugins.json の tkm-harness の最大版 (辞書順では負ける 3.10.0) に解決しない (退役した hirai-lite-v2 へ落ちていないか):[${out_boot}]"
  out_boot="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
              bash -c "$boot"'; printf %s "$P"' 2>&1)"
  out_fn="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
            bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_plugin_root" 2>&1)"
  [ "$out_boot" = "$out_fn" ] || pr_bad="$pr_bad 素材行と harness_plugin_root の答えが違う:[${out_boot}] [${out_fn}]"
  # installed_plugins.json が無い (または tkm-harness の行が無い) ときは、tkm-harness の
  # キャッシュ (cache/*/tkm-harness/。配布元の段は何でもよい) の最大版へ fallback する (退役した
  # cache/*/hirai-lite-v2/ には落ちない)。既存の 3.0.0 (OLD) に加えて 3.10.0 (NEW) を置く —
  # 辞書順では "3.10.0" < "3.0.0" になるため、`sort -V` を落とすと古い方 (3.0.0) を
  # 拾ってしまう (`tail -1` が入れ替わる)。この状態を以降の「手順 0」検査にも
  # 引き継ぐ (最終的に有効な版が NEW になる)。
  rm -f "$pw/home/.claude/plugins/installed_plugins.json"
  mkdir -p "$pw/home/.claude/plugins/cache/some-fork/tkm-harness/3.10.0"
  printf 'NEW\n' > "$pw/home/.claude/plugins/cache/some-fork/tkm-harness/3.10.0/VERSION"
  out_boot="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
              bash -c "$boot"'; cat "$P/VERSION"' 2>&1)"
  [ "$out_boot" = NEW ] \
    || pr_bad="$pr_bad installed_plugins.json 無しで tkm-harness のキャッシュ (配布元の段が some-fork) の最大版に fallback しない:[${out_boot}]"
  out_boot="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
              bash -c "$boot"'; printf %s "$P"' 2>&1)"
  out_fn="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
            bash -c ". \"$ROOT/scripts/update-check.sh\"; harness_plugin_root" 2>&1)"
  [ "$out_boot" = "$out_fn" ] \
    || pr_bad="$pr_bad 素材行と harness_plugin_root の答えが違う (installed_plugins.json 無し):[${out_boot}] [${out_fn}]"
  # 手順 0 を逐語実行する。**控えはコピーであって移動ではない** — 元の rules が残ること、控えが
  # /tmp 直下ではなく一時領域の専用フォルダに出来ること、いつ消えるかを画面に出していること、の
  # 3 点を実挙動で見る (v1.14.0 は「退避」と表示し、利用者は自分のルールが /tmp へ移されたと
  # 受け取った)。文言だけを grep すると、別の場所に同じ語が残っているだけで素通りする。
  local s0 out_s0
  s0="$(awk '/^## 手順 0:/ {f=1} f && /^```bash$/ {c=1; next} c && /^```$/ {exit} c' \
        "$ROOT/commands/update.md")"
  if [ -z "$s0" ]; then rm -rf "$pw"; fail 10 "/update 手順 0 を取り出せる" "取り出せない"; return; fi
  mkdir -p "$pw/proj/.claude/rules" "$pw/home/.claude/rules"
  printf 'PROJ-SENTINEL\n' > "$pw/proj/.claude/rules/core.md"
  printf 'HOME-SENTINEL\n' > "$pw/home/.claude/rules/core.md"
  out_s0="$(cd "$pw/proj" && env -u CLAUDE_PLUGIN_ROOT HOME="$pw/home" TMPDIR="$pw/td" \
            bash -c "$s0" 2>&1)"
  printf '%s' "$out_s0" | grep -q 'NEW' || pr_bad="$pr_bad 手順 0 が更新前の版を出さない:[${out_s0}]"
  printf '%s' "$out_s0" | grep -q '控え' || pr_bad="$pr_bad 手順 0 が控えをコピーと呼んでいない"
  printf '%s' "$out_s0" | grep -q '再起動' || pr_bad="$pr_bad 手順 0 が控えの消えるタイミングを出していない"
  printf '%s' "$out_s0" | grep -q '退避' && pr_bad="$pr_bad 手順 0 がコピーを 退避 と表示している"
  grep -q 'PROJ-SENTINEL' "$pw/proj/.claude/rules/core.md" 2>/dev/null \
    || pr_bad="$pr_bad 控えを取ったあと元の .claude/rules が残っていない (移動になっている)"
  grep -q 'HOME-SENTINEL' "$pw/home/.claude/rules/core.md" 2>/dev/null \
    || pr_bad="$pr_bad 控えを取ったあと元の ~/.claude/rules が残っていない (移動になっている)"
  grep -rq 'PROJ-SENTINEL' "$pw/td/claude-harness-lite"/rules-backup-*/ 2>/dev/null \
    || pr_bad="$pr_bad 控えが 一時領域/claude-harness-lite/rules-backup-*/ に出来ていない"
  grep -rq 'HOME-SENTINEL' "$pw/td/claude-harness-lite"/rules-backup-*/ 2>/dev/null \
    || pr_bad="$pr_bad ホーム側の控えが取れていない"
  rm -rf "$pw"
  # 素材を読む bash ブロックは**必ず素材行から始まる**。ブロックごとに新しいシェルで動くので、
  # 別ブロックで解決した $P は持ち越されない。素材行を落としたブロックは空の $P で走り、
  # v1.14.0 の /update と同じ失敗 (パスの先頭が消えて読めない) になる。
  local blk_bad
  blk_bad="$(awk -v boot="$boot" '
    FILENAME != prev { prev = FILENAME; inb = 0 }
    /^```bash[[:space:]]*$/ { inb = 1; hasBoot = 0; usesP = 0; start = FNR; next }
    inb && /^```[[:space:]]*$/ { if (usesP && !hasBoot) printf "%s:%d ", FILENAME, start; inb = 0; next }
    inb { if ($0 == boot) { hasBoot = 1; next }
          if ($0 ~ /\$P[^A-Za-z0-9_]/ || $0 ~ /\$P$/) usesP = 1 }
  ' "$ROOT"/commands/*.md)"
  [ -z "$blk_bad" ] || pr_bad="$pr_bad 素材行なしで \$P を使うブロック:[${blk_bad}]"

  # hirai-task (足すプラグインの bin/): 実行でき、偽の HOME・gh 無しで --selftest が exit 0、引数なしは exit 2、
  # git の外 (リポを決められない) では読む側も exit 2 で gh を呼ばない、公開リポなので
  # 導入先の内部の名前を持ち込まない (R12 の語)。
  local ht_home ht_rc ht_out PM="$ROOT"
  ht_home="$(mkt)"; mkdir -p "$ht_home/nogh"
  printf '#!/bin/sh\necho "$*" >> "%s/gh.log"\nexit 1\n' "$ht_home" > "$ht_home/nogh/gh"; chmod +x "$ht_home/nogh/gh"
  [ -x "$PM/bin/hirai-task" ] || pr_bad="$pr_bad bin/hirai-task が実行できない"
  [ -x "$ROOT/bin/hirai-notify" ] || pr_bad="$pr_bad bin/hirai-notify が実行できない"
  ht_out="$(cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/nogh:$PATH" python3 "$PM/bin/hirai-task" --selftest 2>&1)"; ht_rc=$?
  [ "$ht_rc" -eq 0 ] || pr_bad="$pr_bad hirai-task --selftest が exit ${ht_rc}: $(printf '%s' "$ht_out" | grep FAIL | head -3)"
  (cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/nogh:$PATH" python3 "$PM/bin/hirai-task" >/dev/null 2>&1); ht_rc=$?
  [ "$ht_rc" -eq 2 ] || pr_bad="$pr_bad hirai-task を引数なしで呼んだ exit が 2 でない: ${ht_rc}"
  ht_out="$(cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/nogh:$PATH" python3 "$PM/bin/hirai-task" ready 2>&1)"; ht_rc=$?
  { [ "$ht_rc" -eq 2 ] && printf '%s' "$ht_out" | grep -q 'リポを決められない'; } \
    || pr_bad="$pr_bad git の外の hirai-task ready が exit 2 と理由を出さない: exit ${ht_rc} [${ht_out}]"
  [ ! -e "$ht_home/gh.log" ] || pr_bad="$pr_bad hirai-task の selftest・リポ未解決で gh が呼ばれた: $(cat "$ht_home/gh.log")"
  find "$ROOT/scripts" "$ROOT/bin" "$PM/scripts" "$PM/bin" -name __pycache__ 2>/dev/null | grep -q . \
    && pr_bad="$pr_bad hirai-task --selftest がプラグインの置き場所に __pycache__ を作った"
  # design-merge は一時ディレクトリの写しにだけ当たる。gh は設計の承認の読み (GET。GHP-R2.9) だけで、書かない
  # (承認の読みの偽の gh は apprgh、ほかの呼び出しは gh.log に残す)。使い方の誤り (coverage に引数・impact に引数なし) は gh を呼ぶ前に exit 2。
  mkdir -p "$ht_home/dmtree/docs/draft" "$ht_home/dmtree/docs/4-domains/chat" "$ht_home/fakegh" "$ht_home/apprgh"
  printf '#!/bin/sh\necho "$@" >> "%s/gh.log"\nexit 1\n' "$ht_home" > "$ht_home/fakegh/gh"; chmod +x "$ht_home/fakegh/gh"
  cat > "$ht_home/apprgh/gh" <<APPRGH
#!/bin/sh
echo "\$*" >> "$ht_home/appr.log"
case "\$*" in
  *"--paginate repos/o/r/pulls/9/files "*) echo '[{"filename": "docs/draft/att.md", "status": "modified"}]' ;;
  *"--paginate repos/o/r/pulls/9/"*|*"--paginate repos/o/r/issues/9/comments "*) echo '[]' ;;
  *"-X GET repos/o/r/pulls/9 "*) echo '{"user": {"login": "example-tl"}, "merged_at": "2026-10-01T00:00:00Z"}' ;;
  *) exit 1 ;;
esac
APPRGH
  chmod +x "$ht_home/apprgh/gh"
  printf '# c\n\nid_prefix: CHAT\ndomain: chat\nstatus: 現在形\nrev: 1\n\n## 7. 要件と受入\n\n### 要件 CHAT-R1: 一つ\n- CHAT-R1.1 Given a When b Then c\n\n## 8. 上の層との差分\n' > "$ht_home/dmtree/docs/4-domains/chat/README.md"
  printf '# d\n\nid_prefix: ATT\ndomain: chat\nstatus: 承認\napproved_at: 2026-10-01（PR #9 の merge で承認）\nmerged_into:\n\n## 2. 目指す状態\n\n### 追加された要件\n\n### 要件 ATT-R1: 二つ\n- ATT-R1.1 Given a When b Then c\n\n## 3. 変える\n' > "$ht_home/dmtree/docs/draft/att.md"
  ht_out="$(cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/apprgh:$PATH" HIRAI_TASK_REPO=o/r HC_TL=example-tl HIRAI_TASK_ROOT="$ht_home/dmtree" python3 "$PM/bin/hirai-task" design-merge "$ht_home/dmtree/docs/draft/att.md" 2>&1)"; ht_rc=$?
  { [ "$ht_rc" -eq 0 ] && grep -q '^status: 取り込み済み' "$ht_home/dmtree/docs/draft/att.md" \
      && grep -q '^rev: 2' "$ht_home/dmtree/docs/4-domains/chat/README.md" \
      && grep -q '### 要件 ATT-R1: 二つ' "$ht_home/dmtree/docs/4-domains/chat/README.md"; } \
    || pr_bad="$pr_bad hirai-task design-merge が写しの木に当たらない: exit ${ht_rc} [${ht_out}]"
  { grep -q 'pulls/9' "$ht_home/appr.log" 2>/dev/null && ! grep -qE -- '-X (POST|PATCH|PUT|DELETE)' "$ht_home/appr.log"; } \
    || pr_bad="$pr_bad design-merge が承認を PR から読まない・GitHub に書いた: $(cat "$ht_home/appr.log" 2>/dev/null)"
  (cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/fakegh:$PATH" HIRAI_TASK_REPO=o/r python3 "$PM/bin/hirai-task" design-merge "$ht_home/dmtree/docs/draft/att.md" >/dev/null 2>&1); ht_rc=$?
  [ "$ht_rc" -eq 2 ] || pr_bad="$pr_bad 取り込み済みの提案への design-merge が exit 2 でない: ${ht_rc}"
  (cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/fakegh:$PATH" HIRAI_TASK_REPO=o/r python3 "$PM/bin/hirai-task" coverage extra >/dev/null 2>&1); ht_rc=$?
  [ "$ht_rc" -eq 2 ] || pr_bad="$pr_bad hirai-task coverage に引数を渡したときの exit が 2 でない: ${ht_rc}"
  (cd "$ht_home" && env HOME="$ht_home" PATH="$ht_home/fakegh:$PATH" HIRAI_TASK_REPO=o/r python3 "$PM/bin/hirai-task" impact >/dev/null 2>&1); ht_rc=$?
  [ "$ht_rc" -eq 2 ] || pr_bad="$pr_bad hirai-task impact を引数なしで呼んだ exit が 2 でない: ${ht_rc}"
  [ ! -e "$ht_home/gh.log" ] || pr_bad="$pr_bad 取り込み済みの design-merge・使い方の誤りで gh が呼ばれた: $(cat "$ht_home/gh.log")"
  rm -rf "$ht_home"
  # 導入先の内部の名前の一覧は公開リポに置かない。手元の一覧を HIRAI_INTERNAL_WORDS
  # (grep -E の式) で渡したときだけ検査する。渡さなければ一般の検査 (利用者の home 以下の絶対パス) だけを見る。
  # issue 番号の例は、push 前の目視の grep ('#[0-9]+' を commands/ で) に任せる。
  if [ -n "${HIRAI_INTERNAL_WORDS:-}" ]; then
    grep -nE "$HIRAI_INTERNAL_WORDS" "$PM/bin/hirai-task" "$PM/scripts/hirai_task_selftest.py" "$ROOT"/commands/*.md "$PM"/commands/*.md >/dev/null 2>&1 \
      && pr_bad="$pr_bad bin・selftest・commands に導入先の内部の名前が入っている"
  fi
  grep -nE '/Use''rs/' "$PM/bin/hirai-task" "$PM/scripts/hirai_task_selftest.py" >/dev/null 2>&1 \
    && pr_bad="$pr_bad bin/hirai-task か selftest に絶対パスが入っている"

  # Orca の担当の振り出しの順 (run-current → run-create → worker-start → assign) と、consumer_fenced の直し方 (receipt の failedStage) が 3 か所に在る
  local of
  for of in skills/github-project/SKILL.md commands/onboard.md README.md; do
    grep -qF 'orca orchestration run-create --objective' "$ROOT/$of" && grep -qF 'run-current' "$ROOT/$of" \
      && grep -qF 'consumer_fenced' "$ROOT/$of" && grep -qF 'failedStage' "$ROOT/$of" \
      || pr_bad="$pr_bad $of に run-current → run-create → worker-start の順か consumer_fenced の直し方が無い"
    grep -F -- '--worktree path:<dir>' "$ROOT/$of" | grep -F -- '--display-name' | grep -qF 'invalid_argument' \
      || pr_bad="$pr_bad $of に既存の checkout へ立てるときは --worktree path: だけ、の 1 行が無い"
    # コードを触る担当は新しい worktree に立て、渡す変更は先にコミットする
    grep -qF -- 'worker-start --worktree new-child' "$ROOT/$of" && grep -qF '先にブランチへコミットしてから立てる' "$ROOT/$of" && grep -qF 'worktree を作らなくてよい' "$ROOT/$of" \
      || pr_bad="$pr_bad $of にコードを触る担当は --worktree new-child・渡す変更は先にコミット・git に上げない作業は worktree 不要、が無い"
  done

  # /onboard の要の文: 2.x が user の範囲なら disable は --scope project (update の例外)・settings.local.json の true が勝つ・
  # uninstall はこのリポの行だけ・disable-model-invocation のコマンドは Read して行う
  local on="$ROOT/commands/onboard.md" need
  for need in 'update の手順 1 の例外' 'disable hirai-lite-v2@hirai-lite --scope project' '`.claude/settings.json` の `false` に勝つ' \
    '`[このリポ]` の `hirai-lite-v2@hirai-lite` の行を 1 本ずつ' '`[別のリポ]` の行には触れない' '`$P/commands/<名前>.md`' 'setup の steps' '写し 違う'; do
    grep -qF -- "$need" "$on" || pr_bad="$pr_bad onboard.md に「${need}」が無い"
  done

  # /onboard 手順 0 の行のラベル (逐語実行): このリポ・別のリポ・消えた場所・全体を分け、dict の形と 1.x の行も読み、git の外ではこのリポにしない
  local obw ob_in ob_out0
  obw="$(mkt)"; git init -q "$obw/here" 2>/dev/null; git init -q "$obw/other" 2>/dev/null; mkdir -p "$obw/here/sub" "$obw/plain"
  awk "/<<'PY'/ {f=1; next} /^PY\$/ {f=0} f" "$on" > "$obw/step0.py"
  printf '{"plugins":{"tkm-harness@tkm-harness":{"scope":"user"},"hirai-lite-v2@hirai-lite":[{"scope":"local","projectPath":"%s"},{"scope":"local","projectPath":"%s"},{"scope":"local","projectPath":"%s"},{"scope":"local","projectPath":"%s"}],"old-one@hirai-lite":[{"scope":"local","projectPath":"%s"}]}}\n' \
    "$obw/here/sub" "$obw/other" "$obw/gone" "$obw/plain" "$obw/here" > "$obw/in.json"
  ob_out0="$(cd "$obw/here" && python3 -I - "$obw/in.json" "$(git rev-parse --git-common-dir)" < "$obw/step0.py" 2>&1 | sed -E 's/ version=[^ ]*//')"
  ob_in="tkm-harness@tkm-harness scope=user projectPath=- [全体]
hirai-lite-v2@hirai-lite scope=local projectPath=$obw/here/sub [このリポ]
hirai-lite-v2@hirai-lite scope=local projectPath=$obw/other [別のリポ]
hirai-lite-v2@hirai-lite scope=local projectPath=$obw/gone [消えた場所]
hirai-lite-v2@hirai-lite scope=local projectPath=$obw/plain [別のリポ]
old-one@hirai-lite scope=local projectPath=$obw/here [このリポ]"
  [ "$ob_out0" = "$ob_in" ] || pr_bad="$pr_bad onboard 手順 0 のラベルが違う:[${ob_out0}]"
  ob_out0="$(cd "$obw/plain" && GIT_CEILING_DIRECTORIES="$obw" python3 -I - "$obw/in.json" "" < "$obw/step0.py" 2>&1)"
  { [ -n "$ob_out0" ] && ! grep -qF '[このリポ]' <<<"$ob_out0"; } || pr_bad="$pr_bad onboard 手順 0 が git の外でこのリポと言う:[${ob_out0}]"
  rm -rf "$obw"

  # /onboard 手順 0 の bash 全体 (逐語実行・偽の HOME と偽の hirai-task): 写しの cmp・setup の steps・statusLine の分類が出る
  local w0 w0_sh w0_out w0_n
  w0="$(mkt)"; mkdir -p "$w0/bin" "$w0/h/.claude" "$w0/r/.claude"; git -C "$w0/r" init -q 2>/dev/null
  printf '#!/bin/sh\ncase "$1" in setup) echo "{\\"steps\\": [1, 2]}" ;; *) echo "onboarding $*" ;; esac\n' > "$w0/bin/hirai-task"; chmod +x "$w0/bin/hirai-task"
  printf '{"statusLine":{"command":"sh \\"$HOME/.orca/agent-hooks/claude-statusline.sh\\""}}\n' > "$w0/h/.claude/settings.json"
  printf '{"statusLine":{"command":"bash \\"${CLAUDE_PROJECT_DIR:-.}/.claude/statusline.sh\\""}}\n' > "$w0/r/.claude/settings.json"
  cp "$ROOT/scripts/statusline.sh" "$w0/r/.claude/"; { sed -n '1,2p' "$ROOT/scripts/tasks-path.sh"; echo old; } > "$w0/r/.claude/tasks-path.sh"
  awk '/^```bash/ {f=1; n++; next} f && /^```/ {f=0} f && n == 1' "$on" > "$w0/step0.sh"
  for w0_sh in bash zsh; do
    command -v "$w0_sh" >/dev/null 2>&1 || continue
    w0_out="$(cd "$w0/r" && env -i PATH="$w0/bin:$PATH" HOME="$w0/h" CLAUDE_PLUGIN_ROOT="$ROOT" "$w0_sh" "$w0/step0.sh" 2>&1)"
    for w0_n in 'onboarding onboarding --refresh --json' 'setup の steps = 2 件' '写し 最新 .claude/statusline.sh' '写し 違う .claude/tasks-path.sh' \
      '写し 無い .claude/context-usage.sh（/update が置く）' 'statusLine=tkm' 'statusLine=Orca'; do
      grep -qF -- "$w0_n" <<<"$w0_out" || pr_bad="$pr_bad onboard 手順 0(${w0_sh}) に「${w0_n}」が出ない:[${w0_out}]"
    done
  done
  rm -rf "$w0"

  # /onboard 手順 9 (逐語実行): 変えた file だけを commit し (index のほかの変更は入れない)・mode.yml の消した行も入れ・
  # commit が落ちたら block を戻し・未 commit の変更があれば何も書かない。Bash ツールは zsh のことがあるので在れば zsh でも回す
  local w9 w9_sh w9_out
  w9="$(mkt)"
  awk '/^```bash/ {f=1; b=""; next} f && /^```/ {f=0; if (b ~ /harness_settings_set worktree block/) printf "%s", b; next} f {b = b $0 "\n"}' "$on" > "$w9/step9.sh"
  for w9_sh in bash zsh; do
    command -v "$w9_sh" >/dev/null 2>&1 || continue
    w9_repo() {
      rm -rf "$w9/r" "$w9/h"; mkdir -p "$w9/r/.claude" "$w9/h"; git -C "$w9/r" init -q
      git -C "$w9/r" config user.email t@example.invalid; git -C "$w9/r" config user.name t; git -C "$w9/r" config commit.gpgsign false
      printf '{\n  "env": {}\n}\n' > "$w9/r/.claude/settings.json"; printf 'worktree: warn\nmode: normal\n' > "$w9/r/.claude/mode.yml"
      git -C "$w9/r" add -A; git -C "$w9/r" commit -qm init
    }
    w9_run() { (cd "$w9/r" && env -i PATH="$PATH" HOME="$w9/h" CLAUDE_PLUGIN_ROOT="$ROOT" "$w9_sh" "$w9/step9.sh" 2>&1); }
    w9_repo; echo x > "$w9/r/other"; git -C "$w9/r" add other
    w9_out="$(w9_run)"
    [ "$(git -C "$w9/r" show --name-only --format= HEAD | sort | tr '\n' ' ')" = '.claude/mode.yml .claude/settings.json ' ] \
      && [ "$(git -C "$w9/r" status --porcelain)" = 'A  other' ] && grep -qF '"TKM_HARNESS_WORKTREE": "block"' "$w9/r/.claude/settings.json" \
      || pr_bad="$pr_bad onboard 手順 9(${w9_sh}) が block の 2 file だけを commit しない:[${w9_out}]"
    w9_repo; printf '#!/bin/sh\nexit 1\n' > "$w9/r/.git/hooks/pre-commit"; chmod +x "$w9/r/.git/hooks/pre-commit"
    w9_out="$(w9_run)"
    [ -z "$(git -C "$w9/r" status --porcelain)" ] && grep -qF 'block を戻した' <<<"$w9_out" \
      || pr_bad="$pr_bad onboard 手順 9(${w9_sh}) が commit の失敗で block を戻さない:[${w9_out}]"
    w9_repo; printf '{\n  "env": {"A": "1"}\n}\n' > "$w9/r/.claude/settings.json"
    w9_out="$(w9_run)"
    [ "$(git -C "$w9/r" log --oneline | grep -c .)" = 1 ] && ! grep -qF 'TKM_HARNESS_WORKTREE' "$w9/r/.claude/settings.json" \
      || pr_bad="$pr_bad onboard 手順 9(${w9_sh}) が未 commit の変更があるのに書く:[${w9_out}]"
  done
  rm -rf "$w9"

  # /onboard の最後の段は、worktree: block を書く行と commit が同じ bash のかたまりに在る (別の呼び出しにすると見張りが commit を止める)
  awk '/^```bash/ {f=1; w=0; next} /^```/ {f=0} f && /harness_settings_set worktree block/ {w=1} f && w && /git commit/ {ok=1} END {exit ok?0:1}' "$ROOT/commands/onboard.md" \
    || pr_bad="$pr_bad onboard.md に worktree block を書いて同じ呼び出しで commit する bash が無い"

  # /update の分量と、控え (コピー) の作法。「退避」はコピーを移動と誤解させるので使わない。
  n_up="$(grep -c '' "$ROOT/commands/update.md" | tr -d ' ')"
  [ "${n_up:-0}" -le 220 ] || pr_bad="$pr_bad update.md ${n_up} 行 (<=220)"
  n_in="$(grep -c '' "$ROOT/commands/init.md" | tr -d ' ')"
  [ "${n_in:-0}" -le 310 ] || pr_bad="$pr_bad init.md ${n_in} 行 (<=310)"
  # 導入・更新は .gitignore に無い行だけを足す（user 指定では足さない・追跡中は知らせるだけ）。
  local gi_bad; gi_bad="$(gitignore_issues "$ROOT")"
  [ -z "$gi_bad" ] || pr_bad="$pr_bad .gitignore:[${gi_bad}]"
  local oo_bad; oo_bad="$(orca_issues)"
  [ -z "$oo_bad" ] || pr_bad="$pr_bad Orca・見張り:[${oo_bad}]"
  # 「退避」はコピーを移動と誤解させる語。禁止を述べている 1 行 (…と書かない) 以外に出たら落とす。
  if grep -n '退避' "$ROOT/commands/update.md" | grep -qv 'と書かない'; then
    pr_bad="$pr_bad update.md にコピーを移動と誤解させる語 (退避) が残っている"
  fi
  grep -q '/tmp/rules' "$ROOT/commands/update.md" \
    && pr_bad="$pr_bad 控えが /tmp 直下に置かれている (再起動で消えるうえ他の利用者と混ざる)"

  # (g) hirai-notify の 6 経路 (1 巡目の直し)。偽の orca が引数を記録する。/bin/bash (3.2)・UTF-8・サブ dir・相対 path で打つ:
  #   H1 サブ dir から打っても root の mode.yml を読む (値は引用符つき) / H2 <file> を絶対 path に直し無ければ exit 2 /
  #   DC-03 本文は <絶対 path>｜<要約> (波括弧なしの変数は bash 3.2 の全角の区切りで壊れる) / M4 値の無い --to・--dispatch-id は exit 2 /
  #   M6 引数が環境変数より先・両方の引数なら --dispatch-id / notify: off は何もしない。
  local nw nbin nlog nrepo nsub nabs nrc nline nb=""
  nw="$(mkt)"; nbin="$nw/bin"; nlog="$nw/orca.log"; nrepo="$nw/repo"; nsub="$nrepo/apps/api"
  mkdir -p "$nbin" "$nsub" "$nrepo/.claude" "$nw/home"; git -C "$nrepo" init -q 2>/dev/null
  fake_orca "$nbin/orca"
  printf 'notify: "orca"  # c\n' > "$nrepo/.claude/mode.yml"
  printf 'q\n' > "$nrepo/.tmp-q.md"; nabs="$(cd "$nrepo" && pwd -P)/.tmp-q.md"
  # nrun <引数...> -> サブ dir から /bin/bash で打つ。exit は nrc、記録は nlog
  nrun() {
    : > "$nlog"
    ( cd "$nsub" && env -i HOME="$nw/home" PATH="$nbin:/usr/bin:/bin" LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 FAKE_LOG="$nlog" ${NENV:-NOP=1} \
        /bin/bash "$ROOT/bin/hirai-notify" "$@" ) >/dev/null 2>&1
    nrc=$?
  }
  nrun question ../../.tmp-q.md 要約A --to run:R1
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- "--body ${nabs}｜要約A" && printf '%s' "$nline" | grep -qF -- '--to run:R1'; } \
    || nb="$nb [サブ dir・相対 path・引用符つき notify から question] exit=${nrc} 記録=[${nline}] (期待: --body ${nabs}｜要約A)"
  nrun done ../../.tmp-q.md 要約B --to run:R1
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- "--body ${nabs}｜要約B" && printf '%s' "$nline" | grep -qF -- '--subject 完了: 要約B'; } \
    || nb="$nb [done --to] exit=${nrc} 記録=[${nline}]"
  nrun stopped ../../.tmp-q.md 要約C --dispatch-id d1
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- "--report-path ${nabs}" && printf '%s' "$nline" | grep -qF -- '--outcome failed' \
      && printf '%s' "$nline" | grep -qF -- '--dispatch-id d1' && printf '%s' "$nline" | grep -qF -- '--task-id task_d1'; } || nb="$nb [stopped --dispatch-id] exit=${nrc} 記録=[${nline}]"
  nrun done ../../.tmp-q.md 要約D --to run:X --dispatch-id d2
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- '--dispatch-id d2' && printf '%s' "$nline" | grep -qF -- '--task-id task_d2' && ! printf '%s' "$nline" | grep -qF -- '--to run:X'; } \
    || nb="$nb [--to と --dispatch-id の両方] --dispatch-id を採らない exit=${nrc} 記録=[${nline}]"
  NENV="HIRAI_DISPATCH_ID=d-OLD" nrun question ../../.tmp-q.md 要約E --to run:NEW
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- '--to run:NEW' && ! printf '%s' "$nline" | grep -qF 'd-OLD'; } \
    || nb="$nb [環境変数の Dispatch が明示の --to に勝った] exit=${nrc} 記録=[${nline}]"
  nrun done ../../.tmp-q.md 要約F --to
  { [ "$nrc" -eq 2 ] && [ ! -s "$nlog" ]; } || nb="$nb [値の無い --to] exit=${nrc} (期待 2・送らない)"
  nrun done ../../.tmp-q.md 要約F --dispatch-id
  { [ "$nrc" -eq 2 ] && [ ! -s "$nlog" ]; } || nb="$nb [値の無い --dispatch-id] exit=${nrc} (期待 2・送らない)"
  nrun done 要約G ../../.tmp-q.md --to run:R1
  { [ "$nrc" -eq 2 ] && [ ! -s "$nlog" ]; } || nb="$nb [<file> と <要約> の取り違え] exit=${nrc} (期待 2・送らない)"
  # (g-2) hirai-notify waiting: 宛先へ送るときは --type question（Orca は Dispatch の無い escalation を断る）・Dispatch の id を渡すときは escalation。
  # 件名は既定「権限の確認で止まっています」か --subject・本文は <git の root>｜<要約>。
  # --subject は waiting だけ (exit 2)・宛先が無ければ exit 1 で送らない。
  local nroot; nroot="$(cd "$nrepo" && pwd -P)"
  nrun waiting 要約W --to run:R1
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- '--type question' && printf '%s' "$nline" | grep -qF -- '--subject 権限の確認で止まっています' \
      && printf '%s' "$nline" | grep -qF -- "--body ${nroot}｜要約W" && printf '%s' "$nline" | grep -qF -- '--to run:R1'; } \
    || nb="$nb [waiting --to] exit=${nrc} 記録=[${nline}]"
  nrun waiting 要約W --subject 分類器が止めました --dispatch-id d9
  nline="$(cat "$nlog")"
  { [ "$nrc" -eq 0 ] && printf '%s' "$nline" | grep -qF -- '--type escalation' && printf '%s' "$nline" | grep -qF -- '--subject 分類器が止めました' && printf '%s' "$nline" | grep -qF -- '--dispatch-id d9'; } \
    || nb="$nb [waiting --subject] exit=${nrc} 記録=[${nline}]"
  nrun waiting 要約W
  { [ "$nrc" -eq 1 ] && [ ! -s "$nlog" ]; } || nb="$nb [waiting 宛先なし] exit=${nrc} (期待 1・送らない)"
  nrun question ../../.tmp-q.md 要約Q --subject X --to run:R1
  { [ "$nrc" -eq 2 ] && [ ! -s "$nlog" ]; } || nb="$nb [waiting 以外の --subject] exit=${nrc} (期待 2・送らない)"

  # GS-1: HIRAI_* の無い担当の宛先。--dispatch-id > --to > 環境変数 > .claude/state/coordinator > ORCA_TERMINAL_HANDLE (--to を省く) > どれも無ければ exit 1
  nrun done ../../.tmp-q.md 要約N
  { [ "$nrc" -eq 1 ] && [ ! -s "$nlog" ]; } || nb="$nb [宛先がどこにも無い] exit=${nrc} (期待 1・送らない) 記録=[$(cat "$nlog")]"
  mkdir -p "$nrepo/.claude/state"; printf 'run:FILE\n' > "$nrepo/.claude/state/coordinator"
  nrun done ../../.tmp-q.md 要約N
  { [ "$nrc" -eq 0 ] && grep -qF -- '--to run:FILE' "$nlog"; } || nb="$nb [state/coordinator の宛先を読まない] exit=${nrc} 記録=[$(cat "$nlog")]"
  NENV="HIRAI_COORDINATOR=run:ENV" nrun done ../../.tmp-q.md 要約N
  { [ "$nrc" -eq 0 ] && grep -qF -- '--to run:ENV' "$nlog" && ! grep -qF 'run:FILE' "$nlog"; } || nb="$nb [環境変数が state/coordinator に勝たない] exit=${nrc} 記録=[$(cat "$nlog")]"
  rm -f "$nrepo/.claude/state/coordinator"
  NENV="ORCA_TERMINAL_HANDLE=h1 FAKE_DISPATCH=ctx_h" nrun done ../../.tmp-q.md 要約N
  { [ "$nrc" -eq 0 ] && [ -s "$nlog" ] && ! grep -qF -- '--to' "$nlog"; } || nb="$nb [ORCA_TERMINAL_HANDLE だけのとき --to を省いて送らない] exit=${nrc} 記録=[$(cat "$nlog")]"
  NENV="ORCA_TERMINAL_HANDLE=h1" nrun done ../../.tmp-q.md 要約N
  { [ "$nrc" -eq 1 ] && [ ! -s "$nlog" ]; } || nb="$nb [宛先も Dispatch も無いのに送ったことにした] exit=${nrc} 記録=[$(cat "$nlog")]"

  # (g-3) hooks/notify-attention.sh: 偽の orca・使い捨てのリポ・/bin/bash 3.2。判断を変えない (標準出力なし・exit 0)。
  local na_out na_err na_rc
  na_out="$nw/na.out"; na_err="$nw/na.err"
  # na_run <HC_NOTIFY の値> <stdin の JSON> -> nlog を空にして hook を打つ。exit は na_rc、標準出力は na_out、標準エラーは na_err
  na_run() {
    : > "$nlog"
    printf '%s' "$2" | env -i HOME="$nw/home" PATH="$nbin:/usr/bin:/bin" LANG=en_US.UTF-8 FAKE_LOG="$nlog" HC_NOTIFY="$1" HIRAI_COORDINATOR="${NA_TO-run:R1}" \
      CLAUDE_PLUGIN_DATA="$nw/data" /bin/bash "$ROOT/hooks/notify-attention.sh" >"$na_out" 2>"$na_err"
    na_rc=$?
  }
  local long cmd70 j_perm j_deny
  # GS-2: コマンドの本文は送らない。先頭のコマンド名だけ (VAR=値 は VAR=…)。reason は NAME=値 と 20 字以上の英数字の並びを伏せる
  cmd70='API_TOKEN=\"abc def TOPSECRET-VAL\" PW=zzz /usr/bin/node scripts/x.js --key=TOPSECRET-ARG'
  j_perm="{\"hook_event_name\":\"Notification\",\"notification_type\":\"permission_prompt\",\"message\":\"Claude needs your permission to use Bash\",\"cwd\":\"$nrepo\",\"session_id\":\"s1\"}"
  na_run off "$j_perm"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$nlog" ] && [ ! -s "$na_out" ]; } || nb="$nb [notify-attention: notify off] exit=${na_rc} 送った=[$(cat "$nlog")]"
  na_run orca "$j_perm"
  nline="$(cat "$nlog")"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$na_out" ] && [ "$(grep -c . "$nlog")" -eq 1 ] && printf '%s' "$nline" | grep -qF -- '--type question' \
      && printf '%s' "$nline" | grep -qF -- '権限の確認で止まっています' && printf '%s' "$nline" | grep -qF -- "${nroot}｜Claude needs your permission to use Bash"; } \
    || nb="$nb [notify-attention: permission_prompt が 1 通] exit=${na_rc} 記録=[${nline}]"
  na_run orca "$j_perm"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$nlog" ] && [ ! -s "$na_out" ]; } || nb="$nb [notify-attention: 同じ会話の 1 分以内の 2 通目を送った] 記録=[$(cat "$nlog")]"
  na_run orca "{\"hook_event_name\":\"Notification\",\"notification_type\":\"idle_prompt\",\"message\":\"idle\",\"cwd\":\"$nrepo\",\"session_id\":\"s2\"}"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$nlog" ]; } || nb="$nb [notify-attention: permission_prompt 以外の通知を送った] 記録=[$(cat "$nlog")]"
  j_deny="{\"hook_event_name\":\"PermissionDenied\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"${cmd70}\",\"env\":{\"K\":\"TOPSECRET-ENV\"}},\"reason\":\"blocked TOKEN=TOPSECRET-R1 and ghp_aaaaaaaaaaaaaaaaaaaaaaaa1234\",\"cwd\":\"$nrepo\",\"session_id\":\"s3\"}"
  na_run orca "$j_deny"
  nline="$(cat "$nlog")"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$na_out" ] && [ "$(grep -c . "$nlog")" -eq 1 ] && printf '%s' "$nline" | grep -qF -- '--type question' \
      && printf '%s' "$nline" | grep -qF -- '分類器が止めました' && printf '%s' "$nline" | grep -qF -- 'Bash｜blocked NAME=… and …'; } \
    || nb="$nb [notify-attention: PermissionDenied が 1 通] exit=${na_rc} 記録=[${nline}]"
  printf '%s' "$nline" | grep -qE 'TOPSECRET|ghp_|--key|scripts/x\.js|zzz' && nb="$nb [notify-attention: コマンドの本文・値・長い英数字の並びを送った] 記録=[${nline}]"
  # 1 語で閉じる代入だけのときは、VAR=… と先頭のコマンド名を送る（値は送らない）
  na_run orca "{\"hook_event_name\":\"PermissionDenied\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"API_TOKEN=TOPSECRET-VAL /usr/bin/node scripts/x.js\"},\"reason\":\"blocked\",\"cwd\":\"$nrepo\",\"session_id\":\"s5\"}"
  nline="$(cat "$nlog")"
  { printf '%s' "$nline" | grep -qF -- 'Bash API_TOKEN=… node｜blocked' && ! printf '%s' "$nline" | grep -qE 'TOPSECRET|scripts/x\.js'; } || nb="$nb [notify-attention: 1 語の代入と先頭のコマンド名] 記録=[${nline}]"
  na_run orca '{broken json'
  { [ "$na_rc" -eq 0 ] && [ ! -s "$nlog" ] && [ ! -s "$na_out" ]; } || nb="$nb [notify-attention: 壊れた入力] exit=${na_rc}"
  NA_TO= na_run orca "{\"hook_event_name\":\"PermissionDenied\",\"tool_name\":\"Edit\",\"reason\":\"r\",\"cwd\":\"$nrepo\",\"session_id\":\"s4\"}"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$na_out" ] && [ "$(grep -c . "$na_err")" -eq 1 ]; } \
    || nb="$nb [notify-attention: 送れないときは stderr 1 行・出力なし・exit 0] exit=${na_rc} stderr 行=$(grep -c . "$na_err") 出力=$(wc -c < "$na_out")"
  [ ! -e "$nw/data/notify-attention-s4.last" ] || nb="$nb [notify-attention: 送れなかったのに 1 分の控えを書いた]"
  # StopFailure (API エラーで手番が終わった): 件名「API エラーで止まりました（<error>）」・本文 <root>｜<本文の先頭 80 字> を 1 通・同じ会話の 1 分以内の 2 通目は送らない・notify off は送らない
  local j_sf
  j_sf="{\"hook_event_name\":\"StopFailure\",\"error\":\"server_error\",\"last_assistant_message\":\"Request timed out\",\"cwd\":\"$nrepo\",\"session_id\":\"sf1\"}"
  na_run off "$j_sf"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$nlog" ] && [ ! -s "$na_out" ]; } || nb="$nb [notify-attention: StopFailure で notify off が送った] 記録=[$(cat "$nlog")]"
  na_run orca "$j_sf"
  nline="$(cat "$nlog")"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$na_out" ] && [ "$(grep -c . "$nlog")" -eq 1 ] && printf '%s' "$nline" | grep -qF -- '--type question' \
      && printf '%s' "$nline" | grep -qF -- 'API エラーで止まりました（server_error）' && printf '%s' "$nline" | grep -qF -- "${nroot}｜Request timed out"; } \
    || nb="$nb [notify-attention: StopFailure が 1 通] exit=${na_rc} 記録=[${nline}]"
  na_run orca "$j_sf"
  { [ "$na_rc" -eq 0 ] && [ ! -s "$nlog" ] && [ ! -s "$na_out" ]; } || nb="$nb [notify-attention: StopFailure の 1 分以内の 2 通目を送った] 記録=[$(cat "$nlog")]"
  printf 'notify: off\n' > "$nrepo/.claude/mode.yml"
  nrun done ../../.tmp-q.md 要約H --to run:R1
  { [ "$nrc" -eq 0 ] && [ ! -s "$nlog" ]; } || nb="$nb [notify: off] exit=${nrc} 送った: $(cat "$nlog")"
  # (g-4) hirai-pr-asset: 使い捨ての bare リポへ。branch pr-assets を作る・積み増す・作業ツリーと HEAD を動かさない・
  # remote を読めない / 無い / GitHub でないと exit 1・URL の中の認証情報を出さない・/bin/bash 3.2。
  # remote の URL は PATH の頭の git が PA_URL を答え、実際の読み書きは bare リポへ行く。
  local pw pa_rc pa_bad="" pa_head pa_st pa_out pa_url pa_n pa_fail=""
  pw="$(mkt)"; mkdir -p "$pw/img" "$pw/work" "$pw/bare.git" "$pw/gitbin"
  cat > "$pw/gitbin/git" <<'PAGIT'
#!/bin/sh
# PA_FAIL の 1 語（remote・ls-remote・fetch・push）で、token 入りの文を stderr に出して 128 で終わる
if [ -n "${PA_FAIL:-}" ] && [ "$1" = "$PA_FAIL" ]; then echo "fatal: could not read Password for 'https://SECRETTOKEN@github.com': Device not configured" >&2; exit 128; fi
if [ "$1 $2" = "remote get-url" ] && [ -n "${PA_URL:-}" ]; then printf "%s\n" "$PA_URL"; exit 0; fi
exec /usr/bin/git "$@"
PAGIT
  chmod +x "$pw/gitbin/git"
  git init -q --bare "$pw/bare.git" 2>/dev/null
  printf 'x' > "$pw/img/a.png"; printf 'y' > "$pw/img/b.png"
  ( cd "$pw/work" && git init -q 2>/dev/null && printf 'f\n' > f.txt && git add f.txt \
    && git -c user.name=t -c user.email=t@e commit -q -m init && git remote add origin "$pw/bare.git" ) >/dev/null 2>&1
  pa_head="$(git -C "$pw/work" rev-parse HEAD 2>/dev/null)"
  pa_st="$(git -C "$pw/work" status --porcelain 2>&1)$(git -C "$pw/work" symbolic-ref HEAD 2>&1)"
  # pa_run <dir> <引数...> -> exit は pa_rc、標準出力は pa_out
  pa_run() {
    local d="$1"; shift
    pa_out="$( cd "$d" && env -i HOME="$pw" PATH="$pw/gitbin:/usr/bin:/bin" PA_URL="$pa_url" PA_FAIL="${pa_fail:-}" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e \
      /bin/bash "$ROOT/bin/hirai-pr-asset" "$@" 2>"$pw/pa.err" )"
    pa_rc=$?
  }
  pa_url=https://github.com/o/r.git
  pa_run "$pw/work" 5 "$pw/img/a.png"
  { [ "$pa_rc" -eq 0 ] && git -C "$pw/bare.git" rev-parse -q --verify refs/heads/pr-assets >/dev/null 2>&1 \
      && git -C "$pw/bare.git" ls-tree -r --name-only pr-assets 2>/dev/null | grep -qx '5/a.png' && [ "$pa_out" = '![a](https://github.com/o/r/blob/pr-assets/5/a.png?raw=true)' ]; } \
    || pa_bad="$pa_bad [1 回目: branch を作り 5/a.png を置き貼る行を出す] exit=${pa_rc} $(cat "$pw/pa.err")"
  pa_run "$pw/work" 5 "$pw/img/b.png"
  { [ "$pa_rc" -eq 0 ] && [ "$(git -C "$pw/bare.git" rev-list --count pr-assets 2>/dev/null)" = 2 ] \
      && git -C "$pw/bare.git" ls-tree -r --name-only pr-assets 2>/dev/null | grep -qx '5/a.png' \
      && git -C "$pw/bare.git" ls-tree -r --name-only pr-assets 2>/dev/null | grep -qx '5/b.png'; } \
    || pa_bad="$pa_bad [2 回目: 積み増す (2 commit・a と b が残る)] exit=${pa_rc} $(cat "$pw/pa.err")"
  { [ "$(git -C "$pw/work" rev-parse HEAD 2>&1)" = "$pa_head" ] && [ "$(git -C "$pw/work" status --porcelain 2>&1)$(git -C "$pw/work" symbolic-ref HEAD 2>&1)" = "$pa_st" ] \
      && [ -z "$(git -C "$pw/work" branch --list pr-assets)" ]; } \
    || pa_bad="$pa_bad [作業ツリー・HEAD・branch が動いた]"
  # token の入った remote でも、貼る 1 行・stderr のどちらにも token を出さない。URL の形が違っても同じ slug
  for pa_url in 'https://x-access-token:SECRETTOKEN@github.com/o/r.git' 'https://a@SECRETTOKEN@github.com/o/r' 'git@github.com:o/r.git' 'ssh://git@github.com/o/r.git'; do
    pa_run "$pw/work" 5 "$pw/img/a.png"
    { [ "$pa_rc" -eq 0 ] && [ "$pa_out" = '![a](https://github.com/o/r/blob/pr-assets/5/a.png?raw=true)' ] && ! grep -q SECRETTOKEN "$pw/pa.err"; } \
      || pa_bad="$pa_bad [remote の URL の形] exit=${pa_rc} out=${pa_out%%SECRET*}"
  done
  # owner/repo を読めない remote（GitHub でない）は、押さず・URL を出さずに exit 1
  pa_n="$(git -C "$pw/bare.git" rev-list --count pr-assets 2>/dev/null)"
  for pa_url in 'https://t:SECRETTOKEN@example.com/o/r.git' 'https://t:SECRETTOKEN@github.com/o' "$pw/bare.git" 'https://github.com/o/r/x.git'; do
    pa_run "$pw/work" 5 "$pw/img/a.png"
    { [ "$pa_rc" -eq 1 ] && [ -z "$pa_out" ] && ! grep -q SECRETTOKEN "$pw/pa.err" && [ "$(git -C "$pw/bare.git" rev-list --count pr-assets 2>/dev/null)" = "$pa_n" ]; } \
      || pa_bad="$pa_bad [GitHub でない remote] exit=${pa_rc} out=${pa_out%%SECRET*}"
  done
  # git が token 入りの文で失敗しても（get-url・ls-remote・fetch・push）、--remote に URL を渡しても、stderr に token を出さずに exit 1
  pa_url=https://github.com/o/r.git
  for pa_fail in remote ls-remote fetch push; do
    pa_run "$pw/work" 5 "$pw/img/a.png"
    { [ "$pa_rc" -eq 1 ] && [ -z "$pa_out" ] && [ -s "$pw/pa.err" ] && ! grep -q SECRETTOKEN "$pw/pa.err"; } \
      || pa_bad="$pa_bad [${pa_fail} の失敗の文] exit=${pa_rc} err=$(sed 's/SECRETTOKEN/TOKEN が出た/g' "$pw/pa.err" | head -1)"
  done
  pa_fail=""; pa_url=""
  pa_run "$pw/work" --remote https://SECRETTOKEN@github.com/o/r.git 5 "$pw/img/a.png"
  { [ "$pa_rc" -eq 1 ] && [ -s "$pw/pa.err" ] && ! grep -q SECRETTOKEN "$pw/pa.err"; } \
    || pa_bad="$pa_bad [--remote に URL] exit=${pa_rc} err=$(sed 's/SECRETTOKEN/TOKEN が出た/g' "$pw/pa.err" | head -1)"
  pa_url=https://github.com/o/r.git
  git -C "$pw/work" remote set-url origin "$pw/missing.git" 2>/dev/null
  pa_run "$pw/work" 5 "$pw/img/a.png"
  [ "$pa_rc" -eq 1 ] || pa_bad="$pa_bad [remote を読めない] exit=${pa_rc} (期待 1)"
  git -C "$pw/work" remote remove origin 2>/dev/null; pa_url=""
  pa_run "$pw/work" 5 "$pw/img/a.png"
  [ "$pa_rc" -eq 1 ] || pa_bad="$pa_bad [remote が無い] exit=${pa_rc} (期待 1)"
  pa_run "$pw/work" abc "$pw/img/a.png"
  [ "$pa_rc" -eq 2 ] || pa_bad="$pa_bad [PR 番号が数字でない] exit=${pa_rc} (期待 2)"
  rm -rf "$pw"
  [ -z "$pa_bad" ] || nb="$nb hirai-pr-asset:${pa_bad}"

  # (g-5) hirai-watch: 偽の記録 5 場合 (API エラー終わり=出す・api-request 古い=出す・api-request 新しい=出さない・user 終わり古い=出す・end_turn 古い=出さない)
  # と 記録の dir 無し (「記録が無い」・止まりに数えず exit 0)・--orca (偽の orca・別リポと archived は見ない・orca 無しは exit 2)・/bin/bash でなく python3 の実行。
  local wb wb_bad="" wb_rc wb_out
  wb="$(mkt)"; mkdir -p "$wb/cfg/projects" "$wb/home" "$wb/obin" "$wb/repo"
  # wb_mk <path> <touch -t の値 or 空> -> 標準入力を <path> の記録 (dir 名は / と . を - にしたもの) にする
  wb_mk() {
    local d="$wb/cfg/projects/$(printf '%s' "$1" | sed 's#[/.]#-#g')"
    mkdir -p "$d"; cat > "$d/s.jsonl"; [ -z "${2:-}" ] || touch -t "$2" "$d/s.jsonl"; return 0
  }
  wb_mk /w/a <<'WE'
{"type":"user","message":{"content":"hi"}}
{"type":"assistant","isApiErrorMessage":true,"timestamp":"2026-11-23T01:00:00Z","message":{"content":[{"type":"text","text":"Request timed out"}]}}
{"type":"system","subtype":"turn_duration"}
WE
  wb_mk /w/b 202601010000 <<'WE'
{"type":"user","message":{"content":"hi"}}
{"type":"api-request"}
WE
  wb_mk /w/c <<'WE'
{"type":"user","message":{"content":"hi"}}
{"type":"api-request"}
WE
  wb_mk /w/d 202601010000 <<'WE'
{"type":"assistant","message":{"stop_reason":"tool_use","content":[]}}
{"type":"user","message":{"content":[{"type":"tool_result"}]}}
WE
  wb_mk /w/e 202601010000 <<'WE'
{"type":"user","message":{"content":"hi"}}
{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"ok"}]}}
WE
  wb_mk /w/x <<'WE'
{"type":"assistant","isApiErrorMessage":true,"message":{"content":[{"type":"text","text":"Request timed out"}]}}
WE
  # wb_run <引数...> -> exit は wb_rc、標準出力は wb_out (標準エラーは混ぜる)
  wb_run() {
    wb_out="$( cd "$wb/repo" && env -i HOME="$wb/home" PATH="${WB_PATH:-/usr/bin:/bin}" CLAUDE_CONFIG_DIR="$wb/cfg" LANG=en_US.UTF-8 \
      /usr/bin/python3 "$ROOT/bin/hirai-watch" "$@" 2>&1 )"
    wb_rc=$?
  }
  wb_run /w/a
  { [ "$wb_rc" -eq 1 ] && printf '%s' "$wb_out" | grep -qF 'API エラーで止まった' && printf '%s' "$wb_out" | grep -qF 'Request timed out'; } || wb_bad="$wb_bad [API エラーで終わり] exit=${wb_rc} 出力=[${wb_out}]"
  wb_run /w/b
  { [ "$wb_rc" -eq 1 ] && printf '%s' "$wb_out" | grep -qF '問い合わせの途中で'; } || wb_bad="$wb_bad [api-request のまま古い] exit=${wb_rc} 出力=[${wb_out}]"
  wb_run /w/c
  { [ "$wb_rc" -eq 0 ] && [ -z "$wb_out" ]; } || wb_bad="$wb_bad [api-request のまま新しい (止まりでない)] exit=${wb_rc} 出力=[${wb_out}]"
  wb_run /w/d
  { [ "$wb_rc" -eq 1 ] && printf '%s' "$wb_out" | grep -qF '問い合わせの途中で'; } || wb_bad="$wb_bad [tool_result の user で終わって古い] exit=${wb_rc} 出力=[${wb_out}]"
  wb_run /w/e
  { [ "$wb_rc" -eq 0 ] && [ -z "$wb_out" ]; } || wb_bad="$wb_bad [end_turn で終わって古い (普通の待ち)] exit=${wb_rc} 出力=[${wb_out}]"
  wb_run --minutes 100000000 /w/b
  { [ "$wb_rc" -eq 0 ] && [ -z "$wb_out" ]; } || wb_bad="$wb_bad [--minutes を大きくしても出した] exit=${wb_rc}"
  wb_run /w/none
  { [ "$wb_rc" -eq 0 ] && printf '%s' "$wb_out" | grep -qF '記録が無い'; } || wb_bad="$wb_bad [記録の dir が無い] exit=${wb_rc} 出力=[${wb_out}] (期待 記録が無い・exit 0)"
  wb_run /w/e /w/none /w/a
  { [ "$wb_rc" -eq 1 ] && [ "$(printf '%s\n' "$wb_out" | grep -c .)" -eq 2 ]; } || wb_bad="$wb_bad [複数 path で a だけが止まり] exit=${wb_rc} 出力=[${wb_out}]"
  # --orca: 偽の orca が 同じ repo の /w/a・/w/e と 別 repo の /w/x と archived の /w/b を返す。cwd の origin が o/r
  git -C "$wb/repo" init -q 2>/dev/null; git -C "$wb/repo" remote add origin git@github.com:o/r.git 2>/dev/null
  cat > "$wb/obin/orca" <<'WE'
#!/bin/sh
echo '{"result":{"worktrees":[{"path":"/w/a","projectId":"github:o/r"},{"path":"/w/e","projectId":"github:o/r"},{"path":"/w/x","projectId":"github:other/r"},{"path":"/w/b","projectId":"github:o/r","isArchived":true}]}}'
WE
  chmod +x "$wb/obin/orca"
  WB_PATH="$wb/obin:/usr/bin:/bin" wb_run --orca
  { [ "$wb_rc" -eq 1 ] && printf '%s' "$wb_out" | grep -qF '/w/a: ' && ! printf '%s' "$wb_out" | grep -qF '/w/x' && ! printf '%s' "$wb_out" | grep -qF '/w/b'; } \
    || wb_bad="$wb_bad [--orca は同じ repo の worktree だけを見て、別 repo と archived は見ない] exit=${wb_rc} 出力=[${wb_out}]"
  wb_run --orca
  { [ "$wb_rc" -eq 2 ] && [ -n "$wb_out" ]; } || wb_bad="$wb_bad [orca が無い --orca] exit=${wb_rc} (期待 2 と理由)"
  wb_run --bogus
  [ "$wb_rc" -eq 2 ] || wb_bad="$wb_bad [知らない引数] exit=${wb_rc} (期待 2)"
  rm -rf "$wb"
  [ -z "$wb_bad" ] || nb="$nb hirai-watch:${wb_bad}"

  # (g-6) PR の雛形: mermaid の例は HTML の注の中だけにある。注を除いた可視部に出ると PR の本文に描かれてしまう
  # (注の中に -- と > を続けた矢印を書くと注が途中で閉じ、例の残りが可視部に出る。例は = の太い矢印で書く。可視部に ``` と ==> も無いことを見る)
  python3 - "$ROOT/templates/pull_request_template.md" <<'PYEOF' || nb="$nb [pull_request_template: mermaid の例が注の中に無い か 注を除いた可視部に出ている]"
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
visible = re.sub(r"<!--.*?-->", "", t, flags=re.S)
if any(w in visible for w in ("mermaid", "flowchart", "```", "==>")):
    sys.exit(1)
if not re.search(r"<!--.*?```mermaid.*?-->", t, flags=re.S):
    sys.exit(1)
PYEOF
  # (g-7) PR の雛形は 4 種別の名前・頭の 4 行・必須の節・小見出し 4 つをこの順で持つ
  python3 - "$ROOT/templates/pull_request_template.md" <<'PYEOF' || nb="$nb [pull_request_template: 種別 4 つ・頭の 4 行・必須の節・小見出しが欠けるか順が違う]"
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
visible = re.sub(r"<!--.*?-->", "", t, flags=re.S)
kinds = ("見える変更", "見えない変更", "設計・決定の文書", "release")
want = ["## 何のため・どう解決するか", "### 困っていること", "### 目的", "### どう解決するか", "### 採らなかった案", "## 何が変わるか",
        "## 基本設計の全体像のどこが変わるか", "## 壊れうる所と戻し方", "## テストの結果", "## 進み具合", "## 承認カード", "## 対応する issue"]
lines = [x.rstrip() for x in visible.splitlines() if x.strip()]
head = [x.split(":")[0] for x in lines[:4]]
if [x for x in lines if x.startswith("#")] != want or head != ["種別", "利用者への影響", "決めてほしいこと", "task"] or lines[4] != want[0]:
    sys.exit(1)
if "<!--" in visible or any("\n- %s:" % k not in t for k in kinds):
    sys.exit(1)
PYEOF

  rm -rf "$nw"
  [ -z "$nb" ] || pr_bad="$pr_bad hirai-notify・notify-attention・hirai-pr-asset:${nb}"

  # PR の本文の型は、導入先の雛形・検査が先。プラグインの 4 種別は、どれも無いときだけ (commit.md・code.md・git-and-pr.md が同じ文)
  for f in commands/commit.md rules/code.md docs/rules-reference/git-and-pr.md README.md; do
    grep -qF '雛形も検査も無いときだけ' "$ROOT/$f" || pr_bad="$pr_bad ${f} に、導入先の雛形・検査を先に使う決まり（雛形も検査も無いときだけ 4 種別）が無い"
  done
  # 移行の手順の合格の条件に、版の数字（tkm-harness v3.0.0 など）を決め打ちしない（版を上げるたびに「先へ進まない」で止まる）
  grep -rnE 'tkm-harness v[0-9]+\.[0-9]+\.[0-9]+' "$ROOT/commands" "$ROOT/README.md" "$ROOT/docs" 2>/dev/null | grep -q . \
    && pr_bad="$pr_bad 版の決め打ち: $(grep -rnoE 'tkm-harness v[0-9]+\.[0-9]+\.[0-9]+' "$ROOT/commands" "$ROOT/README.md" "$ROOT/docs" 2>/dev/null | head -1)"
  grep -qF '30 秒を超えると何も出さずに打ち切られ' "$ROOT/README.md" || pr_bad="$pr_bad README に知らせの hook が 30 秒で打ち切られることが無い"
  # (h) 3.0.0 の直しが残っている: pr-retarget は bin/ にあり scripts/ に無い (Bash ツールでは土台の bin/ が PATH に入る) /
  # 承認ビューの節の本体は足すプラグインにあり土台の approval-template には指しだけ / 設計の起点は 3 行以内
  [ -x "$ROOT/bin/hirai-pr-retarget" ] || pr_bad="$pr_bad bin/hirai-pr-retarget が実行できない"
  [ ! -e "$ROOT/scripts/pr-retarget.sh" ] || pr_bad="$pr_bad scripts/pr-retarget.sh が残っている (bin/hirai-pr-retarget へ移したはず)"
  grep -rn 'pr-retarget\.sh' "$ROOT/rules" "$ROOT/commands" "$ROOT/docs" "$ROOT/README.md" "$ROOT/templates" 2>/dev/null | grep -q . \
    && pr_bad="$pr_bad 旧い pr-retarget.sh の名前が残っている: $(grep -rn 'pr-retarget\.sh' "$ROOT/rules" "$ROOT/commands" "$ROOT/docs" "$ROOT/README.md" "$ROOT/templates" | head -1)"
  grep -qF '| 答え | ボードですること' "$PM/docs/rules-reference/approval-view.md" 2>/dev/null || pr_bad="$pr_bad 足すプラグインの docs/rules-reference/approval-view.md に承認ビューの節の本体が無い"
  grep -qF '| 答え | ボードですること' "$ROOT/$APPROVAL_TEMPLATE" \
    && pr_bad="$pr_bad approval-template.md に承認ビューの節の本体が残っている (足すプラグインへ移したはず)"
  local n_core
  n_core="$(awk '/^- \*\*設計の起点\*\*/ {f=1; n=0} f && /^- \*\*/ && !/設計の起点/ {exit} f {n++} END {print n+0}' "$ROOT/rules/core.md")"
  { [ "${n_core:-0}" -ge 1 ] && [ "${n_core:-0}" -le 3 ]; } || pr_bad="$pr_bad core.md の 設計の起点 が ${n_core} 行 (1〜3 行)"
  grep -q 'docs/adr/' "$ROOT/templates/CLAUDE.md" || pr_bad="$pr_bad templates/CLAUDE.md の書類の表に ADR の置き場の行が無い"
  grep -q 'CLAUDE.md' "$ROOT/commands/new-draft.md" || pr_bad="$pr_bad new-draft.md の分かれ道 B が導入先の CLAUDE.md の表を指さない"
  # 6 巡目: notify の秘密の伏せ・coordinator の期限と done で消える、hirai-worktrees の 4 条件。壊した複製 5 通りで FAIL することも見る。
  local r6n; r6n="$(r6_suite notify)$(r6_suite worktrees)"; [ -z "$r6n" ] || pr_bad="$pr_bad [6 巡目の notify・hirai-worktrees] $r6n"
  if [ -n "$pr_bad" ]; then fail 10 "commands はプラグイン本体の場所を素材行で解決する" "$pr_bad"; return; fi

  pass 10 "MCP 定義は鍵を直書きせず・serena は起動時に画面を開かず README の起動方法と同じ (壊した複製 4 通りで FAIL) / agent ${n} 件の frontmatter が妥当 / plugin.json は既定配置に任せている / state.md ${n_sm} 行 (<=${sm_max}) に 仕分け→0 件なら書かない→承認→/add-rule 委譲 の工程がこの順で在り、索引は 退避→latest.md→1 回分を足す→次回に効くもの・resume は末尾を読んで直近の経緯と grep を案内する (索引の追記・追記のみ・鍵の形で止まる・末尾の回数・開始時に索引を前回の続きにしないことを壊した複製 14 通りで FAIL) / 承認テンプレート (T2) にカード 3 種と目印 + カードの 7 語 + AskUserQuestion + 記入例 ${n_ex} 件 (どれも長さの決まりの内) + 悪い例/良い例 + 進め方の用語集 / 承認を求める ${n_site} コマンドすべてが AskUserQuestion と同じ行にポインタを持ちカードの 7 語を備える / 手順書の逐語実行で /init は承認の型を導入先へ置き 2 回目は上書きせず user では docs/ を作らず、/update は無いときだけ足し在れば触らず docs/ を新設しない / commands の CLAUDE_PLUGIN_ROOT 無防備使用 0 件・素材行 ${n_boot} 本が 1 種類で \$P を使う全ブロックに在り、未設定でも installed_plugins.json の tkm-harness の最大版 (辞書順では負ける 3.10.0 で確認。退役した hirai-lite-v2 の大きい版には落ちない) → hirai-lite キャッシュの最大版の順で解決し harness_plugin_root と一致 / update.md ${n_up} 行 (<=220) / init.md ${n_in} 行 (<=310) / 手順 0 の逐語実行で 控えはコピー (project 側も home 側も元が残る)・置き場は一時領域の rules-backup-*・消えるタイミングを表示 を実挙動で確認 / hirai-notify は サブ dir・相対 path・引用符つき notify・/bin/bash 3.2・UTF-8 で <絶対 path>｜<要約> を送り、値の無い --to・--dispatch-id と取り違えは exit 2、引数が環境変数より先、notify: off は何も送らない / pr-retarget は bin/ にあり旧名が無く、承認ビューの節は足すプラグインにあり、設計の起点は 3 行以内で、ADR の置き場の行がある / guard の入れ子・heredoc・日本語・大小の path・notify の秘密の伏せと coordinator の期限・hirai-worktrees の 4 条件が壊した複製で FAIL し / hirai-task は偽の HOME・gh 無しで --selftest が通り、引数なしと git の外では exit 2、gh を呼ばず、絶対パスを持たない (内部の名前は HIRAI_INTERNAL_WORDS を渡したときだけ見る)"
}

case_1; case_2; case_3; case_4; case_5; case_6; case_7; case_8; case_9; case_10

echo "---"
if [ "${HARNESS_SMOKE_QUICK:-}" = 1 ]; then
  echo "SKIP 壊した複製の確かめ $(awk '{n += $1} END {print n + 0}' "$R6_SKIP_FILE") 本（HARNESS_SMOKE_QUICK）"
fi
rm -f "$R6_SKIP_FILE"
if [ "$FAILED" -ne 0 ]; then echo "RESULT: FAIL"; exit 1; fi
echo "RESULT: PASS"
exit 0
