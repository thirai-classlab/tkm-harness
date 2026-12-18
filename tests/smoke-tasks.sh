#!/usr/bin/env bash
# tkm-harness のタスク管理の機能 (hirai-task・ghp-path.sh・coordinator-load.sh・進みの表の入れ方) の自己検証 smoke (15 case)。1 件でも FAIL なら exit 1。
# プラグイン全体の確かめは tests/smoke.sh。
#
#   ROOT = このスクリプトの 1 つ上 (プラグインのルート。1 つのプラグインなので土台も同じ)
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$here/.." && pwd)"
FAILED=0
# gh を呼ばせない。case 4 だけが偽の gh を PATH に置く。
export HARNESS_UPDATE_CHECK=off
# 設定の読み（TKS-R1）に効く環境変数を外す。Claude Code の中で回しても外と同じ結果にする（会話の env には TKM_HARNESS_TASKS などが入っている）。
unset HC_MODE HC_AUTO_SYNC TKM_HARNESS_MODE TKM_HARNESS_AUTO_SYNC TKM_HARNESS_PROJECT TKM_HARNESS_REPO \
  TKM_HARNESS_LOAD_DEADLINE TKM_HARNESS_LOAD_DEADLINE_LABEL TKM_HARNESS_LOAD_MAINLINE TKM_HARNESS_LOAD_MAINLINE_LABEL TKM_HARNESS_NIGHTLY_CI \
  HIRAI_TASK_PROJECT HIRAI_TASK_REPO HC_PR TKM_HARNESS_PR HC_TL TKM_HARNESS_TL HC_APPROVERS TKM_HARNESS_APPROVERS

pass() { echo "PASS  case $1: $2"; }
fail() { echo "FAIL  case $1: $2 — ${3:-}"; FAILED=1; }
tmpdirs=()
mk() { local d; d="$(mktemp -d)"; tmpdirs+=("$d"); printf '%s' "$d"; }
trap 'for d in "${tmpdirs[@]:-}"; do [ -n "$d" ] && rm -rf "$d"; done' EXIT

# case 1: 部品が揃っている (移した部品・タスク管理の command 2 本・skill・hook・旧 tasks-path.sh の指しが残っていない)
case_1() {
  local missing="" f
  for f in bin/hirai-task scripts/ghp-path.sh scripts/hirai_board.py scripts/hirai_card.py scripts/hirai_project_setup.py \
           scripts/hirai_task_selftest.py scripts/hirai_load.py scripts/hirai_progress.py commands/board.md commands/project-setup.md skills/github-project/SKILL.md hooks/hooks.json hooks/coordinator-load.sh \
           docs/rules-reference/project-setup.md docs/rules-reference/glossary.md docs/rules-reference/approval-view.md .claude-plugin/plugin.json VERSION; do
    [ -f "$ROOT/$f" ] || missing="$missing $f"
  done
  [ -x "$ROOT/bin/hirai-task" ] || missing="$missing bin/hirai-task(実行権限)"
  [ ! -e "$ROOT/plugins" ] || missing="$missing plugins/(1 つのプラグインにしたので無いはず)"
  [ -z "$missing" ] || { fail 1 "部品が揃っている" "無い:$missing"; return; }
  local stale
  stale="$(grep -n "HARNESS_V2_ENTRY_NAME\|hirai-lite-v2" "$ROOT/bin/hirai-task" "$ROOT"/scripts/hirai_*.py "$ROOT/commands/board.md" "$ROOT/commands/project-setup.md" "$ROOT"/skills/github-project/SKILL.md "$ROOT/docs/rules-reference/project-setup.md" "$ROOT/docs/rules-reference/glossary.md" | head -3)"
  [ -z "$stale" ] || { fail 1 "2.x の entry 名の指しが残っていない" "$stale"; return; }
  pass 1 "部品が揃っている (hirai-task・hirai_*.py・ghp-path.sh・board・project-setup・skill github-project・hook・plugins/ なし)"
}

# case 2: 版 (VERSION = plugin.json = カタログの版)。plugin.json に dependencies・repository が無い
case_2() {
  local v pj name ver
  v="$(tr -d '[:space:]' < "$ROOT/VERSION")"
  pj="$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d['name'], d['version'], 'dependencies' in d, 'repository' in d)" "$ROOT/.claude-plugin/plugin.json" 2>&1)" \
    || { fail 2 "plugin.json が読める" "$pj"; return; }
  set -- $pj; name="$1"; ver="$2"
  [ "$name" = "tkm-harness" ] || { fail 2 "name が tkm-harness" "$name"; return; }
  [ "$ver" = "$v" ] || { fail 2 "VERSION と plugin.json の version が一致" "VERSION=$v plugin.json=$ver"; return; }
  { [ "$3" = False ] && [ "$4" = False ]; } || { fail 2 "plugin.json に dependencies・repository が無い" "$pj"; return; }
  local mv
  mv="$(python3 -c "import json,sys; print(next((p.get('version','') for p in json.load(open(sys.argv[1]))['plugins'] if p['name']=='tkm-harness'), 'ENTRY無し'))" "$ROOT/.claude-plugin/marketplace.json")"
  [ "$mv" = "$v" ] || { fail 2 "カタログの tkm-harness の版が VERSION と一致" "catalog=$mv VERSION=$v"; return; }
  pass 2 "版 ${v} が VERSION・plugin.json・カタログで一致し、依存・repository を宣言していない"
}

# case 3: hirai-task の自己検査 (gh を使わない。同じプラグインの approval-template.md と templates/draft.md を読む)
case_3() {
  local out rc
  out="$("$ROOT/bin/hirai-task" --selftest 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || { fail 3 "hirai-task --selftest が exit 0" "rc=$rc $(printf '%s' "$out" | grep -m3 '^ *FAIL\|Error' )"; return; }
  printf '%s' "$out" | grep -q 'line は控えの 1 行を出し' || { fail 3 "line の自己検査が走っている" "出力に無い"; return; }
  # 別の場所へ写した bin・scripts だけでは、approval-template.md が無く検査を飛ばさず落ちる (土台探しの決め打ちが無い)
  local cp h got
  cp="$(mk)"; h="$(mk)"
  cp -R "$ROOT/bin" "$ROOT/scripts" "$cp/"
  got="$(HOME="$h" PYTHONDONTWRITEBYTECODE=1 python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import hirai_task_selftest as m; m._base_plugin_root()" "$cp/scripts" 2>&1 | tail -1)"
  case "$got" in *AssertionError*) ;; *) fail 3 "プラグインのルートに approval-template.md が無ければ検査を飛ばさず落ちる" "got=$got"; return ;; esac
  pass 3 "hirai-task --selftest が exit 0 ($(printf '%s' "$out" | grep -c 'PASS') 件)・ルートに approval-template.md が無ければ落ちる"
}

# case 4: 控えの id が entry 名-カタログ名。ghp-path.sh だけを source しても動き、土台の関数を要らない
case_4() {
  local id want catalog
  id="$(sed -n 's/^HARNESS_GHP_ID="\(.*\)"$/\1/p' "$ROOT/scripts/ghp-path.sh" | head -1)"
  catalog="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['name'])" "$ROOT/.claude-plugin/marketplace.json")"
  want="tkm-harness-${catalog}"
  [ "$id" = "$want" ] || { fail 4 "HARNESS_GHP_ID が <entry 名>-<カタログ名>" "want=$want ghp-path.sh=${id:-無}"; return; }
  local h r p
  h="$(mk)"; r="$(mk)"
  p="$(env -i HOME="$h" PATH="$PATH" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; harness_ghp_cache_file \"$r\"; echo; type harness_tasks_file >/dev/null 2>&1 && echo LEAK")"
  printf '%s' "$p" | grep -q "^$h/.claude/plugins/data/$want/tasks-unknown.json" || { fail 4 "控えの path が data/$want/ の下" "$p"; return; }
  printf '%s' "$p" | grep -q LEAK && { fail 4 "ghp-path.sh だけで動く (土台の関数を持ち込まない)" "harness_tasks_file が定義された"; return; }
  pass 4 "控えの id=${want}・ghp-path.sh は単独で読める"
}

# case 5: hirai-task line の出し分け (実物の ghp-path.sh と偽の HOME・偽の gh)
#   控え無し=空 / 控えあり=1 行 / 引数なしは gh を呼ばない / --refresh は背景で gh を呼ぶ / form が ghp でない=空
# check5b <scripts のある dir>: 設定の Project の番号（settings.json の env）があれば projectsV2 を打たず、番号から引いて form=ghp にする
check5b() {
  local sd="$1" h r bin log f
  h="$(mk)"; r="$(mk)"; bin="$(mk)"; log="$h/gh-log"
  git -C "$r" init -q && git -C "$r" remote add origin https://github.com/acme/widgets.git
  mkdir -p "$r/.claude"; printf '%s\n' '{"env":{"TKM_HARNESS_PROJECT":"7"}}' > "$r/.claude/settings.json"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s"\ncase "$*" in *"projectV2(number"*) echo PVT_abc ;; esac\nexit 0\n' "$log" > "$bin/gh"; chmod +x "$bin/gh"
  HOME="$h" PATH="$bin:$PATH" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_refresh now \"$r\"" >/dev/null 2>&1
  f="$(HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_cache_file \"$r\"")"
  [ -f "$log" ] || { printf '%s' "gh を 1 回も呼ばない"; return; }
  ! grep -q 'projectsV2' "$log" || { printf '%s' "設定の Project の番号があるのに projectsV2 を打った"; return; }
  grep -q 'projectV2(number' "$log" || { printf '%s' "番号から Project を引く問い合わせを打たない"; return; }
  grep -q '"form": *"ghp"' "$f" && grep -q 'PVT_abc' "$f" && grep -Eq '"project_number": *"?7' "$f" || printf '%s' "form=ghp・id・番号 7 を控えに書かない($(tr '\n' ' ' < "$f" 2>/dev/null | head -c 200))"
}
# check5c <scripts のある dir>: 設定の repo を読む・origin の末尾が .git/ でも owner/name・設定の Project の番号が正の整数でなければ探しに行かず件数の行を出さない
check5c() {
  local sd="$1" h r bin log f out bad="" v
  h="$(mk)"; r="$(mk)"; bin="$(mk)"; log="$h/gh-log"
  git -C "$r" init -q && git -C "$r" remote add origin https://github.com/acme/other.git/
  mkdir -p "$r/.claude"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s"\ncase "$*" in *"projectV2(number"*) echo PVT_abc ;; esac\nexit 0\n' "$log" > "$bin/gh"; chmod +x "$bin/gh"
  out="$(HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_repo_slug \"$r\"")"
  [ "$out" = "acme/other" ] || bad="$bad origin の末尾が .git/ のとき owner/name にならない(out=$out);"
  printf '%s\n' '{"env":{"TKM_HARNESS_PROJECT":"7","TKM_HARNESS_REPO":"o/r"}}' > "$r/.claude/settings.json"
  HOME="$h" PATH="$bin:$PATH" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_refresh now \"$r\"" >/dev/null 2>&1
  f="$(HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_cache_file \"$r\"")"
  { grep -q 'o=o ' "$log" 2>/dev/null && grep -q 'r=r ' "$log" && case "$f" in *tasks-o-r.json) true ;; *) false ;; esac; } || bad="$bad 設定の TKM_HARNESS_REPO=o/r を読まない(log=$(head -c 200 "$log" 2>/dev/null) file=$f);"
  for v in abc 0; do
    h="$(mk)"; log="$h/gh-log"; printf '#!/usr/bin/env bash\necho "$*" >> "%s"\nexit 0\n' "$log" > "$bin/gh"
    printf '{"env":{"TKM_HARNESS_PROJECT":"%s"}}\n' "$v" > "$r/.claude/settings.json"
    HOME="$h" PATH="$bin:$PATH" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_refresh now \"$r\"" >/dev/null 2>&1
    f="$(HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_cache_file \"$r\"")"
    [ ! -s "$log" ] && grep -q '"form": *"invalid_project"' "$f" 2>/dev/null && [ -z "$(HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_line \"$r\"")" ] \
      || bad="$bad TKM_HARNESS_PROJECT=$v で探しに行った/控えに理由が無い/件数の行が出た(log=$(head -c 120 "$log" 2>/dev/null));"
  done
  printf '%s' "$bad"
}
# check5d <プラグインの根> <scripts のある dir>: `line --refresh` の背景の子が、PR の読み（レビュー依頼・最新のレビュー）を Python の pr_turns で数えて控えに書き、
# 次の `line` の内訳（承認・レビュー・裁定・取り込み）に出る。TL 未設定の会話では数を書かず、前の形のまま。
check5d() {
  local root="$1" sd="$2" h r bin i out want
  h="$(mk)"; r="$(mk)"; bin="$(mk)"
  git -C "$r" init -q && git -C "$r" remote add origin https://github.com/acme/widgets.git
  mkdir -p "$r/.claude"
  printf '%s\n' '{"env":{"TKM_HARNESS_PROJECT":"7","TKM_HARNESS_TASKS":"github-project","TKM_HARNESS_TL":"tl"}}' > "$r/.claude/settings.json"
  cat > "$bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *reviewRequests*) echo call >> "${GH_CALL_LOG:-/dev/null}"; printf '%s\n' '{"data":{"viewer":{"login":"tl"},"repository":{"defaultBranchRef":{"name":"main"},"open":{"totalCount":3,"nodes":[
    {"number":5,"isDraft":true,"mergeable":"MERGEABLE","headRefName":"a","author":{"login":"eng"},"closingIssuesReferences":{"nodes":[]},"baseRefName":"main","reviewRequests":{"nodes":[{"requestedReviewer":{"login":"tl"}}]},"latestOpinionatedReviews":{"nodes":[]},"comments":{"nodes":[]},"commits":{"nodes":[]}},
    {"number":6,"isDraft":true,"mergeable":"MERGEABLE","headRefName":"b","author":{"login":"eng"},"closingIssuesReferences":{"nodes":[{"number":9,"repository":{"nameWithOwner":"acme/widgets"}}]},"baseRefName":"main","reviewRequests":{"nodes":[]},"latestOpinionatedReviews":{"nodes":[{"author":{"login":"tl"},"state":"APPROVED","submittedAt":"2026-12-02T00:00:00Z"}]},"comments":{"nodes":[]},"commits":{"nodes":[]}},
    {"number":7,"isDraft":true,"mergeable":"MERGEABLE","headRefName":"c","author":{"login":"eng"},"closingIssuesReferences":{"nodes":[]},"baseRefName":"main","reviewRequests":{"nodes":[]},"latestOpinionatedReviews":{"nodes":[]},"comments":{"nodes":[]},"commits":{"nodes":[]}}]},"merged":{"nodes":[]}}}}' ;;
  *"projectV2(number"*) echo PVT_abc ;;
  *"items(first:1"*) printf '0\t0\t0\t0\n' ;;
esac
exit 0
GH
  chmod +x "$bin/gh"
  HOME="$h" PATH="$bin:$PATH" HIRAI_TASK_ROOT="$r" HIRAI_TASK_REPO=acme/widgets "$root/bin/hirai-task" line --refresh >/dev/null
  want="2（承認 0・レビュー 1・裁定 0・取り込み 1）／"
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    out="$(HOME="$h" PATH="$bin:$PATH" HIRAI_TASK_ROOT="$r" HIRAI_TASK_REPO=acme/widgets "$root/bin/hirai-task" line)"
    case "$out" in "$want"*) break ;; esac
    sleep 0.5
  done
  case "$out" in "$want"*) ;; *) printf '%s' "子が番を数えて控えに書かない（レビュー 1・取り込み 1 の期待。out=${out}）"; return ;; esac
  f="$(HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; harness_ghp_cache_file \"$r\"")"
  grep -Eq '"turn_epoch": *[1-9][0-9]+' "$f" 2>/dev/null || { printf '%s' "番の数えの時刻（turn_epoch）を書かない（毎回 GitHub を叩く）"; return; }
  # turn_epoch が新しい控えで、もう一度 line --refresh を打っても、PR の問い合わせ（偽の gh）は呼ばれない
  local glog; glog="$h/gh-pr-calls"; : > "$glog"
  GH_CALL_LOG="$glog" HOME="$h" PATH="$bin:$PATH" HIRAI_TASK_ROOT="$r" HIRAI_TASK_REPO=acme/widgets "$root/bin/hirai-task" line --refresh >/dev/null
  sleep 3
  [ ! -s "$glog" ] || { printf '%s' "新しい控えで --refresh が PR を読みに行った（turn_epoch の間隔を守らない）"; return; }
  # TL を外すと数を書かない（番の数えで TL を見分けない）。控えの時刻を戻して取り直させる
  printf '%s\n' '{"env":{"TKM_HARNESS_PROJECT":"7","TKM_HARNESS_TASKS":"github-project"}}' > "$r/.claude/settings.json"
  HOME="$h" bash -c ". \"$sd/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; sed -i.bak 's/\"turn_epoch\": .*/\"turn_epoch\": 1,/' \"\$f\""
  HOME="$h" PATH="$bin:$PATH" HIRAI_TASK_ROOT="$r" HIRAI_TASK_REPO=acme/widgets "$root/bin/hirai-task" line --refresh >/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    out="$(HOME="$h" PATH="$bin:$PATH" HIRAI_TASK_ROOT="$r" HIRAI_TASK_REPO=acme/widgets "$root/bin/hirai-task" line)"
    case "$out" in "0（承認 0・裁定 0・取り込み 0）／"*) break ;; esac
    sleep 0.5
  done
  case "$out" in "0（承認 0・裁定 0・取り込み 0）／"*) ;; *) printf '%s' "TL 未設定で番の数が残った（out=${out}）" ;; esac
}
case_5() {
  local h r bin calls out i d
  h="$(mk)"; r="$(mk)"; bin="$(mk)"; calls="$h/gh-calls"
  git -C "$r" init -q && git -C "$r" remote add origin https://github.com/acme/widgets.git
  printf '#!/usr/bin/env bash\necho call >> "%s"\nexit 1\n' "$calls" > "$bin/gh"; chmod +x "$bin/gh"
  run_line() { HOME="$h" PATH="$bin:$PATH" HIRAI_TASK_ROOT="$r" HIRAI_TASK_REPO=acme/widgets "$ROOT/bin/hirai-task" line "$@"; }
  out="$(run_line)"; [ $? -eq 0 ] && [ -z "$out" ] || { fail 5 "控えが無いとき空で exit 0" "out=$out"; return; }
  [ ! -e "$calls" ] || { fail 5 "引数なしの line は gh を呼ばない" "呼んだ"; return; }
  # 控えを作る (form=ghp・件数 2/1/0/3)
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_probe \"\$f\" ghp PVT_x 7; harness_ghp_write_counts \"\$f\" 2 1 0 3"
  out="$(run_line)"
  case "$out" in "3（承認 2・裁定 1・取り込み 0）／進行中 3／待ち解け —（"*"時点）") ;; *) fail 5 "控えがあれば 1 行を出す" "out=$out"; return ;; esac
  [ ! -e "$calls" ] || { fail 5 "引数なしの line は gh を呼ばない (控えあり)" "呼んだ"; return; }
  # GHP-R7.5: 画面下（line --age）は件数の控えが 10 分より古いときだけ「（N 分前）」を添える。会話の始まり（引数なしの line）は添えない
  out="$(run_line --age)"
  case "$out" in *"分前）") fail 5 "新しい控えに「（N 分前）」を添えた" "out=$out"; return ;; esac
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_counts \"\$f\" 2 1 0 3 \$(( \$(date -u +%s) - 1500 ))"
  out="$(run_line --age)"
  case "$out" in *"時点）（25 分前）") ;; *) fail 5 "10 分より古い控えに「（N 分前）」を添える（line --age）" "out=$out"; return ;; esac
  out="$(run_line)"
  case "$out" in *"分前）") fail 5 "引数なしの line（会話の始まり）に「（N 分前）」を添えた" "out=$out"; return ;; esac
  grep -q '" line --age' "$ROOT/scripts/statusline.sh" || { fail 5 "画面下が line --age を呼ばない" "scripts/statusline.sh"; return; }
  [ ! -e "$calls" ] || { fail 5 "line --age は gh を呼ばない" "呼んだ"; return; }
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_counts \"\$f\" 2 1 0 3"
  # TL の番の数（レビュー・取り込み）が控えにあれば内訳に足し、取り込みはその数を使う（古い控え・TL 未設定は上の形のまま）
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_turns \"$r\" 4 5"
  out="$(run_line)"
  case "$out" in "12（承認 2・レビュー 4・裁定 1・取り込み 5）／進行中 3／待ち解け —（"*"時点）") ;; *) fail 5 "レビュー・取り込みの数があれば内訳に足し、取り込みは番の数えの値を使う" "out=$out"; return ;; esac
  # 見分け直し・件数の取り直しの書き込みは、番の数えを消さない（壊すと内訳が前の形に戻る）
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_probe \"\$f\" ghp PVT_x 7; harness_ghp_write_counts \"\$f\" 2 1 0 3"
  out="$(run_line)"
  case "$out" in "12（承認 2・レビュー 4・裁定 1・取り込み 5）／"*) ;; *) fail 5 "見分け直しと件数の書き込みが番の数えを残す" "out=$out"; return ;; esac
  # 書き込みのあとの now は件数の時刻だけ新しくする: 番の数えが件数より古ければ「（番は HH:MM 時点）」を添える（新しい番には添えない）
  case "$out" in *"（番は "*) fail 5 "新しい番に「（番は HH:MM 時点）」を添えた" "out=$out"; return ;; esac
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_counts \"\$f\" 2 1 0 3 \$(( \$(date -u +%s) + 300 ))"
  out="$(run_line)"
  case "$out" in "12（承認 2・レビュー 4・裁定 1・取り込み 5）／進行中 3／待ち解け —（"??:??" 時点）（番は "??:??" 時点）") ;; *) fail 5 "番が件数より古いとき「（番は HH:MM 時点）」を添える" "out=$out"; return ;; esac
  # 番の時刻（turn_hm）の無い古い控えは、古い番を出さず前の形に戻す
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; sed -i.bak '/\"turn_hm\"/d' \"\$f\""
  out="$(run_line)"
  case "$out" in "3（承認 2・裁定 1・取り込み 0）／進行中 3／待ち解け —（"*"時点）") ;; *) fail 5 "番の時刻の無い古い番は出さず前の形に戻す" "out=$out"; return ;; esac
  # tl は project・repo と同じく、打ったリポの settings の file が先（会話のリポの環境変数 TKM_HARNESS_TL を持ち込まない）
  d="$(mk)"; mkdir -p "$d/.claude"; printf '%s\n' '{"env":{"TKM_HARNESS_TL":"filetl"}}' > "$d/.claude/settings.json"
  out="$(HOME="$h" TKM_HARNESS_TL=envtl bash -c ". \"$ROOT/scripts/tasks-path.sh\"; harness_tl \"$d\"")"
  [ "$out" = "filetl" ] || { fail 5 "tl が環境変数を先に読んだ（file を先に読まない）" "out=$out"; return; }
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; harness_ghp_write_turns \"$r\" \"\" \"\""
  out="$(run_line)"
  case "$out" in "3（承認 2・裁定 1・取り込み 0）／進行中 3／待ち解け —（"*"時点）") ;; *) fail 5 "番の数えを空で書けば前の形の 1 行に戻る（TL 未設定）" "out=$out"; return ;; esac
  out="$(check5d "$ROOT" "$ROOT/scripts")"; [ -z "$out" ] || { fail 5 "line --refresh の背景の子が、Python で番を数えて控えに書く" "$out"; return; }
  # 壊した写し（取り込みを番の数えに替えない）で check5d が FAIL する
  d="$(mk)"; cp -R "$ROOT/bin" "$ROOT/scripts" "$d/"
  sed 's/^    c="\$(harness_ghp_cache_get "\$f" turn_ingest)" || c=0$/    c=0/' "$ROOT/scripts/ghp-path.sh" > "$d/scripts/ghp-path.sh"
  cmp -s "$ROOT/scripts/ghp-path.sh" "$d/scripts/ghp-path.sh" && { fail 5 "壊した写し（取り込みを番の数えに替えない）を作れた" "当たらず元と同じ"; return; }
  [ -n "$(check5d "$d" "$d/scripts")" ] || { fail 5 "壊した写しで check5d が FAIL する" "壊したのに通った"; return; }
  # 壊した写し（番の数えを毎回取り直す。間隔の判定を外す）でも check5d が FAIL する
  d="$(mk)"; cp -R "$ROOT/bin" "$ROOT/scripts" "$d/"
  sed 's/^  \[ "\$(( now - e ))" -ge .*$/  return 0/' "$ROOT/scripts/ghp-path.sh" > "$d/scripts/ghp-path.sh"
  cmp -s "$ROOT/scripts/ghp-path.sh" "$d/scripts/ghp-path.sh" && { fail 5 "壊した写し（番の数えの間隔を外す）を作れた" "当たらず元と同じ"; return; }
  [ -n "$(check5d "$d" "$d/scripts")" ] || { fail 5 "壊した写し（間隔を外す）で check5d が FAIL する" "壊したのに通った"; return; }
  # 書いた直後は見分けも件数も間隔内で飛ばされるので、見分け (probed_epoch) を 0 に戻してから gh が呼ばれることを見る
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; sed -i.bak 's/\"probed_epoch\": .*/\"probed_epoch\": 0/' \"\$f\""
  run_line --refresh >/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do [ -e "$calls" ] && break; sleep 0.5; done
  [ -e "$calls" ] || { fail 5 "--refresh は背景で gh を呼ぶ" "5 秒待っても呼ばれない"; return; }
  # form が none なら出さない
  HOME="$h" bash -c ". \"$ROOT/scripts/ghp-path.sh\"; f=\"\$(harness_ghp_cache_file \"$r\")\"; harness_ghp_write_probe \"\$f\" none"
  out="$(run_line)"; [ -z "$out" ] || { fail 5 "form が ghp でなければ出さない" "out=$out"; return; }
  # 設定の Project の番号があるとき（#1）。壊した写し（番号の分岐を外す）で FAIL する
  out="$(check5b "$ROOT/scripts")"; [ -z "$out" ] || { fail 5 "設定の Project の番号で projectsV2 を飛ばす" "$out"; return; }
  d="$(mk)"; mkdir -p "$d/scripts"; cp "$ROOT"/scripts/*.sh "$d/scripts/"
  sed 's/if \[ -n "\$set_proj" \]; then$/if false; then/' "$ROOT/scripts/ghp-path.sh" > "$d/scripts/ghp-path.sh"
  cmp -s "$ROOT/scripts/ghp-path.sh" "$d/scripts/ghp-path.sh" && { fail 5 "壊した写しを作れた" "sed が当たらず元と同じ"; return; }
  [ -n "$(check5b "$d/scripts")" ] || { fail 5 "壊した写しで検査が FAIL する" "壊したのに通った"; return; }
  out="$(check5c "$ROOT/scripts")"; [ -z "$out" ] || { fail 5 "画面下の repo・Project の落とし方が hirai-task と同じ" "$out"; return; }
  for i in 1 2 3; do
    d="$(mk)"; mkdir -p "$d/scripts"; cp "$ROOT"/scripts/*.sh "$d/scripts/"
    case "$i" in
      1) sed 's/^  slug="\$(harness_ghp_setting repo "\$root")"$/  slug=""/' "$ROOT/scripts/ghp-path.sh" > "$d/scripts/ghp-path.sh" ;;
      2) sed 's/s#\/+\$##; s#\\.git\$##/s#\\.git$##; s#\/+$##/' "$ROOT/scripts/ghp-path.sh" > "$d/scripts/ghp-path.sh" ;;
      3) sed 's/0\*|\*\[!0-9\]\*) harness_ghp_write_probe "\$f" invalid_project; return 0 ;;/0*|*[!0-9]*) set_proj="" ;;/' "$ROOT/scripts/ghp-path.sh" > "$d/scripts/ghp-path.sh" ;;
    esac
    cmp -s "$ROOT/scripts/ghp-path.sh" "$d/scripts/ghp-path.sh" && { fail 5 "壊した写し $i を作れた" "当たらず元と同じ"; return; }
    [ -n "$(check5c "$d/scripts")" ] || { fail 5 "壊した写し ${i}（check5c）で検査が FAIL する" "壊したのに通った"; return; }
  done
  pass 5 "line: 控え無し=空・控えあり=1 行（承認・レビュー・裁定・取り込み。見分け直しと件数の書き込みは番の数えを消さない）・引数なしは gh 不使用・--refresh は背景の子が Python の pr_turns で番を数えて控えに書く（TL 未設定は書かない）・--refresh は背景で gh・form none=空・設定の Project の番号なら projectsV2 を打たない・設定の repo を読む・origin の .git/ を外す・番号が不正なら探さず行を出さない（壊した写しで FAIL）"
}

# case 6: 土台との境目 (土台の smoke が見る範囲の逆側) — 土台の source を要らず、ghp-path.sh が bash 3.2 の書き方 (連想配列なし)
case_6() {
  grep -n 'declare -A\|mapfile\|readarray\|\${[a-zA-Z_]*,,}' "$ROOT/scripts/ghp-path.sh" | head -1 | grep -q . \
    && { fail 6 "ghp-path.sh が bash 3.2 で動く書き方 (連想配列・mapfile・小文字化なし)" "$(grep -n 'declare -A\|mapfile\|readarray' "$ROOT/scripts/ghp-path.sh" | head -1)"; return; }
  bash -n "$ROOT/scripts/ghp-path.sh" || { fail 6 "ghp-path.sh の構文" "bash -n が落ちた"; return; }
  pass 6 "ghp-path.sh は bash 3.2 の書き方で構文が通る"
}

# case 7: コーディネーターの hook（止めない・100 行以内・知らせを受けたときの 1 行。表の出し方は case 13。表の文の控えが無い土台なので「hirai-task load を打つ」の 1 行）
case_7() {
  local h="$ROOT/hooks/coordinator-load.sh" cfg="$ROOT/hooks/hooks.json" s out rc lines bad=""
  bash -n "$h" || { fail 7 "coordinator-load.sh の構文" "bash -n が落ちた"; return; }
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); e=d["hooks"]; assert len(e["PostToolUse"])==1 and e["PostToolUse"][0]["matcher"]=="Bash" and "coordinator-load.sh" in e["PostToolUse"][0]["hooks"][0]["command"]' "$cfg" 2>/dev/null \
    || { fail 7 "hooks.json の PostToolUse は Bash の coordinator-load.sh の 1 本" "形が違う"; return; }
  lines="$(wc -l < "$h" | tr -d ' ')"
  [ "$lines" -le 100 ] || { fail 7 "hook は 100 行以内" "$lines 行"; return; }
  s="$(mk)"; mkdir -p "$s/hooks" "$s/bin" "$s/scripts" "$s/repo" "$s/fake"
  cp "$h" "$s/hooks/"; cp "$ROOT/scripts/hirai_hook_kind.py" "$ROOT/scripts/hirai_hook_table.py" "$s/scripts/"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "$@" >> "$FAKE_LOG"' 'pwd -P >> "$FAKE_LOG"' 'exit "${FAKE_RC:-0}"' > "$s/bin/hirai-task"
  printf '%s\n' '#!/usr/bin/env bash' 'echo GH >> "$FAKE_LOG"; exit 1' > "$s/fake/gh"
  chmod +x "$s/bin/hirai-task" "$s/fake/gh"
  run7() { # run7 <HC_NOTIFY> <ORCA_TERMINAL_HANDLE> <hirai-task の exit> <tool_name> <command> <tool_response>
    : > "$s/log"
    out="$(python3 -c 'import json,sys;print(json.dumps({"tool_name":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":sys.argv[4]},"cwd":sys.argv[3]}))' "$4" "$5" "$s/repo" "$6" \
      | env -i PATH="$s/fake:$PATH" HOME="$s" HC_NOTIFY="$1" ORCA_TERMINAL_HANDLE="$2" FAKE_RC="$3" FAKE_LOG="$s/log" CLAUDE_PLUGIN_ROOT="$s" bash "$s/hooks/coordinator-load.sh" 2>"$s/err")"; rc=$?
  }
  local msg='{"messages":[{"id":"msg_ab12","type":"worker_done"}]}'
  run7 off term_1 0 Bash "orca orchestration check --wait" "$msg"
  { [ "$rc" = 0 ] && printf '%s' "$out" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert set(d)=={"systemMessage","hookSpecificOutput"}, d           # decision・continue など止める口が無い
h=d["hookSpecificOutput"]; assert h["hookEventName"]=="PostToolUse" and set(h)=={"hookEventName","additionalContext"}, h
for v in (d["systemMessage"], h["additionalContext"]):
    assert "`hirai-task load`" in v and "\n" not in v, v      # 表の文の控えが無いので黙らず 1 行
'; } || bad="$bad 知らせを受けたのに 1 行が両方に出ない・形が違う(rc=$rc out=$out);"
  [ "$(head -1 "$s/log")" = "is-coordinator" ] && [ "$(sed -n 2p "$s/log")" = "$(cd "$s/repo" && pwd -P)" ] || bad="$bad 会話の cwd で is-coordinator を呼んでいない($(cat "$s/log"));"
  grep -q GH "$s/log" && bad="$bad gh を叩いた;"
  run7 off term_1 0 Bash "orca orchestration check" '{"messages":[]}'; [ -z "$out" ] && [ "$rc" = 0 ] && [ ! -s "$s/log" ] || bad="$bad 知らせが無いのに出た;"
  run7 off term_1 1 Bash "orca orchestration check" "$msg"; [ -z "$out" ] && [ "$rc" = 0 ] || bad="$bad コーディネーターでないのに出た;"
  # 判定は is-coordinator だけが持つ（hook は HC_NOTIFY・端末の印を自分で見ない）: 0 なら HC_NOTIFY=orca・端末の印なしでも出る / 3（判定できない）は出さない
  run7 orca term_1 0 Bash "orca orchestration check" "$msg"; [ -n "$out" ] && [ "$rc" = 0 ] || bad="$bad 判定を is-coordinator に任せていない（HC_NOTIFY=orca で出ない）;"
  run7 off "" 0 Bash "orca orchestration check" "$msg"; [ -n "$out" ] && [ "$rc" = 0 ] || bad="$bad 判定を is-coordinator に任せていない（端末の印なしで出ない）;"
  run7 off term_1 3 Bash "orca orchestration check" "$msg"; [ -z "$out" ] && [ "$rc" = 0 ] || bad="$bad 判定できない（exit 3）のに出た;"
  run7 off term_1 0 Bash "echo orca orchestration checkout msg_ab12" "$msg"; [ -z "$out" ] && [ "$rc" = 0 ] || bad="$bad 関係ないコマンドで出た;"
  run7 off term_1 0 Read "orca orchestration check" "$msg"; [ -z "$out" ] && [ "$rc" = 0 ] || bad="$bad Bash 以外で出た;"
  run7 off term_1 0 Bash "cd x && orca orchestration check --wait" "$msg"; [ -n "$out" ] || bad="$bad && のあとの check で出ない;"
  run7 off term_1 0 Bash "orca orchestration check --ack d1 | head -3" "ok"; [ -n "$out" ] && [ "$rc" = 0 ] || bad="$bad 受領（--ack）で出ない;"
  run7 off term_1 0 Bash "orca worktree list --ack" "ok"; [ -z "$out" ] || bad="$bad check でないコマンドの --ack で出た;"
  out="$(printf 'not json' | env -i PATH="$s/fake:$PATH" HOME="$s" HC_NOTIFY=off ORCA_TERMINAL_HANDLE=t CLAUDE_PLUGIN_ROOT="$s" bash "$s/hooks/coordinator-load.sh" 2>&1)"; rc=$?
  { [ "$rc" = 0 ] && [ -z "$out" ]; } || bad="$bad 壊れた入力で落ちたか出た;"
  run7 off term_1 0 Bash "orca orchestration check" "$msg"; [ ! -s "$s/err" ] || bad="$bad 標準エラーに出した($(cat "$s/err"));"
  [ -z "$bad" ] || { fail 7 "コーディネーターの hook" "$bad"; return; }
  pass 7 "知らせを受けたときだけ足し（表の文の控えが無ければ「hirai-task load を打って貼る」の 1 行を両方に）、担当・他の会話・知らせ無し・壊れた入力では何も出さず exit 0（止める口なし・gh を叩かない）"
}

# ---------- 進みの表をコーディネーターの会話へ入れる (TKM-R9。lane E) ----------
# 偽の gh・偽の orca・偽の hirai-task だけで動かす。本物の gh・orca は呼ばない（PATH に本物の orca が無い env -i で回す）。
PY_DIR="$(dirname "$(command -v python3)")"
BASE_PATH="/usr/bin:/bin:$PY_DIR"

# 偽の orca: FAKE_MODE が worker-list の答えを決め、全部の呼び出しを $FAKE_LOG に 1 行ずつ書く
#   listed=呼んだ端末（環境変数 ORCA_TERMINAL_HANDLE）が 1 頁目に載る / absent=載らない / page2=1 頁目に無く hasMore・2 頁目（--cursor c2）に載る / fail=exit 1 / sleep=8 秒眠る / badjson=壊れた出力
mk_fake_orca() {
  cat > "$1" <<'FAKEORCA'
#!/usr/bin/env bash
printf '%s [%s]\n' "$*" "$#" >> "$FAKE_LOG"
[ "${1:-} ${2:-}" = "orchestration worker-list" ] || exit 0
H="${ORCA_TERMINAL_HANDLE:-none}"
case "${FAKE_MODE:-absent}" in
  fail) echo "runtime unavailable" >&2; exit 1 ;;
  sleep) sleep 8; exit 0 ;;
  badjson) echo "not json"; exit 0 ;;
  listed) echo '{"ok":true,"result":{"workers":[{"agentTerminalHandle":"term_X"},{"agentTerminalHandle":"'"$H"'"}],"page":{"hasMore":false,"nextCursor":null}}}' ;;
  page2)
    case " $* " in
      *" --cursor c2 "*) echo '{"ok":true,"result":{"workers":[{"agentTerminalHandle":"'"$H"'"}],"page":{"hasMore":false,"nextCursor":null}}}' ;;
      *) echo '{"ok":true,"result":{"workers":[{"agentTerminalHandle":"term_X"}],"page":{"hasMore":true,"nextCursor":"c2"}}}' ;;
    esac ;;
  *) echo '{"ok":true,"result":{"workers":[{"agentTerminalHandle":"term_X"}],"page":{"hasMore":false,"nextCursor":null}}}' ;;
esac
FAKEORCA
  chmod +x "$1"
}

# mk_repo <dir> <settings.json の env の tasks（空なら env なし）> [mode.yml の中身] -> git のリポ
mk_repo() {
  mkdir -p "$1/.claude"; git -C "$1" init -q
  if [ -n "$2" ]; then printf '{"env":{"TKM_HARNESS_TASKS":"%s"}}\n' "$2" > "$1/.claude/settings.json"; else echo '{}' > "$1/.claude/settings.json"; fi
  [ -z "${3:-}" ] || printf '%s\n' "$3" > "$1/.claude/mode.yml"
}

# case 8: SessionStart が、親のいない会話にだけ進みの表（控え）を additionalContext で入れる (TKM-R9.1・R9.2)
check8() { # check8 <session-start.sh> -> 食い違いの文（無ければ空）
  local hook="$1" s bad="" out rc src plain t8 e8
  s="$(mk)"; mkdir -p "$s/plug/bin" "$s/plug/hooks" "$s/fake" "$s/home"
  cp -R "$ROOT/scripts" "$s/plug/scripts"; cp "$ROOT/VERSION" "$s/plug/"; cp "$hook" "$s/plug/hooks/session-start.sh"
  cat > "$s/plug/bin/hirai-task" <<'FAKETASK'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
case "$1" in
  is-coordinator) exit "${FAKE_ROLE_RC:-0}" ;;
  load) [ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
        [ "${FAKE_LOAD_RC:-0}" != 0 ] || { echo "TABLE-ROW"; echo "（控え: 3 分前）"; }
        exit "${FAKE_LOAD_RC:-0}" ;;
  *) exit 0 ;;
esac
FAKETASK
  printf '#!/usr/bin/env bash\necho GH >> "$FAKE_LOG"; exit 1\n' > "$s/fake/gh"
  chmod +x "$s/plug/bin/hirai-task" "$s/fake/gh"
  mk_repo "$s/gp" github-project; mk_repo "$s/ledger" ""
  run8() { # run8 <repo> <source> [VAR=値 ...] -> out, rc, log
    local repo="$1" source="$2"; shift 2
    : > "$s/log"
    out="$(printf '{"hook_event_name":"SessionStart","source":"%s"}' "$source" | ( cd "$repo" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" HARNESS_UPDATE_CHECK=off CLAUDE_PLUGIN_ROOT="$s/plug" CLAUDE_PROJECT_DIR="$repo" FAKE_LOG="$s/log" "$@" bash "$s/plug/hooks/session-start.sh" 2>"$s/err" ))"; rc=$?
  }
  ctx() { printf '%s' "$out" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); h=d["hookSpecificOutput"]; assert list(d)==["hookSpecificOutput"] and h["hookEventName"]=="SessionStart" and set(h)=={"hookEventName","additionalContext"}, d; print(h["additionalContext"])'; }
  # 担当の会話（親がいる = exit 1）の出力を基準にする（今の行は変えない）
  run8 "$s/gp" startup FAKE_ROLE_RC=1; plain="$out"
  { [ "$rc" = 0 ] && printf '%s' "$plain" | grep -q '^\[harness\] 進め方' && ! printf '%s' "$plain" | grep -q 'hookSpecificOutput\|TABLE-ROW'; } || bad="$bad 担当（親がいる）の会話の出力が平文の今の行でない(rc=$rc);"
  for src in startup resume clear compact; do
    run8 "$s/gp" "$src"
    { [ "$rc" = 0 ] && ctx > "$s/ctx" 2>/dev/null; } || { bad="$bad [$src] additionalContext の JSON でない(rc=$rc out=$out);"; continue; }
    { grep -q 'TABLE-ROW' "$s/ctx" && grep -q '（控え: 3 分前）' "$s/ctx" && grep -q 'hirai-task load --detail' "$s/ctx"; } || bad="$bad [$src] 表と控えの古さが入っていない;"
    [ "$(head -n "$(printf '%s\n' "$plain" | wc -l | tr -d ' ')" "$s/ctx")" = "$plain" ] || bad="$bad [$src] 開始時の今の行が変わった;"
    grep -qx 'load --cached --summary --refetch' "$s/log" || bad="$bad [$src] load --cached --summary --refetch を呼んでいない($(tr '\n' '|' < "$s/log"));"
    { ! grep -q 'GH\|load --refresh\|^load$' "$s/log"; } || bad="$bad [$src] GitHub を叩く呼び方をした;"
  done
  run8 "$s/gp" startup FAKE_LOAD_RC=3
  { ctx > "$s/ctx" 2>/dev/null && grep -q '進みの表の控えがありません（`hirai-task load` で作る）' "$s/ctx" && ! grep -q 'TABLE-ROW' "$s/ctx"; } || bad="$bad 控えが無いときの 1 行が出ない(out=$out);"
  run8 "$s/gp" startup FAKE_ROLE_RC=3
  { ctx > "$s/ctx" 2>/dev/null && grep -q '判定できなかった' "$s/ctx" && ! grep -q 'TABLE-ROW' "$s/ctx" && ! grep -qx 'load --cached --summary --refetch' "$s/log"; } || bad="$bad 判定できないとき 1 行で断らず表を入れた(out=$out);"
  t8="$(date +%s)"
  run8 "$s/gp" startup FAKE_SLEEP=6 HARNESS_LOAD_LIMIT_SEC=1
  e8=$(( $(date +%s) - t8 ))
  { ctx > "$s/ctx" 2>/dev/null && grep -q '1 秒で出せなかった' "$s/ctx" && ! grep -q 'TABLE-ROW' "$s/ctx"; } || bad="$bad 上限を超えたとき 1 行で断らない(out=$out);"
  # 子（sleep 6）ごと止める（process group）。子だけ止める形に壊すと 6 秒かかるので、4 秒以下を合格にする
  [ "$e8" -le 4 ] || bad="$bad 上限を超えたのに ${e8} 秒かかった（子ごと止めていない）;"
  run8 "$s/gp" startup TKM_HARNESS_LOAD_ON_START=off
  { [ "$out" = "$plain" ] && ! grep -q 'is-coordinator\|^load' "$s/log"; } || bad="$bad TKM_HARNESS_LOAD_ON_START=off（環境変数）でも入れた;"
  printf '{"env":{"TKM_HARNESS_TASKS":"github-project","TKM_HARNESS_LOAD_ON_START":"off"}}\n' > "$s/gp/.claude/settings.json"
  run8 "$s/gp" startup
  { ! printf '%s' "$out" | grep -q 'hookSpecificOutput\|TABLE-ROW' && ! grep -q '^load' "$s/log"; } || bad="$bad settings.json の env の LOAD_ON_START=off でも入れた;"
  printf '{"env":{"TKM_HARNESS_TASKS":"github-project"}}\n' > "$s/gp/.claude/settings.json"
  run8 "$s/ledger" startup
  { ! printf '%s' "$out" | grep -q 'hookSpecificOutput\|TABLE-ROW' && [ ! -s "$s/log" ]; } || bad="$bad GitHub Project で回さないリポ（台帳）で入れた/hirai-task を呼んだ;"
  rm -f "$s/plug/bin/hirai-task"
  run8 "$s/gp" startup
  { ! printf '%s' "$out" | grep -q 'hookSpecificOutput\|TABLE-ROW' && [ "$rc" = 0 ]; } || bad="$bad hirai-task が無いのに表を入れた/落ちた;"
  printf '%s' "$bad"
}
case_8() {
  local bad hook="$ROOT/hooks/session-start.sh" m d
  bash -n "$hook" || { fail 8 "session-start.sh の構文" "bash -n が落ちた"; return; }
  bad="$(check8 "$hook")"
  [ -z "$bad" ] || { fail 8 "SessionStart の進みの表" "$bad"; return; }
  # 壊した写し 3 つで、それぞれ検査が FAIL する
  d="$(mk)"
  sed 's#\[ "$(harness_setting load_on_start "$lroot" 2>/dev/null || true)" != "off" \] || return 0#true#' "$hook" > "$d/no-off.sh"
  sed 's#is-coordinator >/dev/null || rc=\$?#is-coordinator >/dev/null || rc=0#' "$hook" > "$d/no-role.sh"
  sed 's#"\$task" load --cached --summary --refetch)#"$task" load --summary)#' "$hook" > "$d/no-cached.sh"
  for m in no-off no-role no-cached; do
    cmp -s "$hook" "$d/$m.sh" && { fail 8 "壊した写し $m を作れた" "sed が当たらず元と同じ"; return; }
    [ -n "$(check8 "$d/$m.sh")" ] || { fail 8 "壊した写し $m で検査が FAIL する" "壊したのに通った"; return; }
  done
  pass 8 "SessionStart の startup・resume・clear・compact で、親のいない会話にだけ控えの表と古さを additionalContext で入れ、担当・判定不能・控え無し・上限超え・off・台帳のリポ・hirai-task 無しでは入れない/1 行だけ（壊した写し 3 つで FAIL）"
}

# case 9: hirai-task is-coordinator は「親がいるか」で決める (TKM-R9.5〜R9.7・6b(a)。偽の orca)
check9() { # check9 <プラグインの root> -> 食い違いの文
  local plug="$1" s bad="" rc t0 el
  s="$(mk)"; mkdir -p "$s/fake" "$s/home"; mk_fake_orca "$s/fake/orca"
  mk_repo "$s/gp" github-project; mk_repo "$s/led" ""; mk_repo "$s/both" ledger "tasks: github-project"; mk_repo "$s/ymlonly" "" "tasks: github-project"
  local task="$plug/bin/hirai-task"
  r9() { # r9 <repo> <FAKE_MODE> [VAR=値 ...] -> rc。引数は ARGS（既定 is-coordinator）。log は $s/log
    local repo="$1" mode="$2"; shift 2
    ( cd "$repo" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" FAKE_LOG="$s/log" FAKE_MODE="$mode" "$@" "$task" is-coordinator ${ARGS9:-} >"$s/out" 2>"$s/err" </dev/null )
  }
  : > "$s/log"; r9 "$s/gp" listed ORCA_TERMINAL_HANDLE=term_W; rc=$?
  [ "$rc" = 1 ] || bad="$bad worker-list に載る端末が担当扱い（exit 1）でない(rc=$rc);"
  { grep -q 'worker-list.*--limit 100' "$s/log" && ! grep -q 'terminal-state' "$s/log"; } || bad="$bad worker-list を --limit 100 で・--terminal-state なしで引いていない($(cat "$s/log"));"
  : > "$s/log"; r9 "$s/gp" absent ORCA_TERMINAL_HANDLE=term_A; rc=$?
  [ "$rc" = 0 ] || bad="$bad 載っていない端末が親なし（exit 0）でない(rc=$rc);"
  : > "$s/log"; r9 "$s/gp" page2 ORCA_TERMINAL_HANDLE=term_P2; rc=$?
  { [ "$rc" = 1 ] && grep -q -- '--cursor c2' "$s/log"; } || bad="$bad 2 頁目に載る端末を頁送りで見つけない(rc=$rc log=$(tr '\n' '|' < "$s/log"));"
  : > "$s/log"; r9 "$s/gp" fail ORCA_TERMINAL_HANDLE=term_F; rc=$?
  { [ "$rc" = 3 ] && [ ! -s "$s/out" ]; } || bad="$bad worker-list が exit 1 のとき exit 3（判定できない）でない(rc=$rc);"
  : > "$s/log"; r9 "$s/gp" badjson ORCA_TERMINAL_HANDLE=term_J; rc=$?
  [ "$rc" = 3 ] || bad="$bad 壊れた JSON のとき exit 3 でない(rc=$rc);"
  t0=$SECONDS; r9 "$s/gp" sleep ORCA_TERMINAL_HANDLE=term_S; rc=$?; el=$((SECONDS - t0))
  { [ "$rc" = 3 ] && [ "$el" -le 5 ]; } || bad="$bad 眠る orca を 2 秒の上限で切って exit 3 にしない(rc=$rc ${el} 秒);"
  : > "$s/log"; r9 "$s/gp" absent ORCA_TERMINAL_HANDLE=term_H HC_NOTIFY=off; rc=$?
  { [ "$rc" = 0 ] && [ ! -s "$s/log" ]; } || bad="$bad HC_NOTIFY=off が worker-list を引かず親なしにならない(rc=$rc);"
  : > "$s/log"; r9 "$s/gp" listed ORCA_TERMINAL_HANDLE=term_R1 TKM_HARNESS_ROLE=coordinator; rc=$?
  { [ "$rc" = 0 ] && [ ! -s "$s/log" ]; } || bad="$bad TKM_HARNESS_ROLE=coordinator が worker-list に勝たない(rc=$rc);"
  : > "$s/log"; r9 "$s/gp" absent ORCA_TERMINAL_HANDLE=term_R2 HC_NOTIFY=off TKM_HARNESS_ROLE=worker; rc=$?
  { [ "$rc" = 1 ] && [ ! -s "$s/log" ]; } || bad="$bad TKM_HARNESS_ROLE=worker が HC_NOTIFY=off に勝たない(rc=$rc);"
  : > "$s/log"; r9 "$s/gp" listed; rc=$?
  { [ "$rc" = 0 ] && [ ! -s "$s/log" ]; } || bad="$bad 端末の印が無い会話が親なしにならない(rc=$rc);"
  ( cd "$s/gp" && env -i PATH="$BASE_PATH" HOME="$s/home" ORCA_TERMINAL_HANDLE=term_N "$task" is-coordinator >/dev/null 2>&1 </dev/null ); rc=$?
  [ "$rc" = 0 ] || bad="$bad orca が無い会話が親なしにならない(rc=$rc);"
  r9 "$s/led" absent ORCA_TERMINAL_HANDLE=term_T; rc=$?
  [ "$rc" = 1 ] || bad="$bad tasks が github-project でないリポで表の側が偽（exit 1）にならない(rc=$rc);"
  # 判定の控え: 端末ごとに 10 分。判定できなかったときは控えない
  : > "$s/log"; r9 "$s/gp" absent ORCA_TERMINAL_HANDLE=term_C; r9 "$s/gp" absent ORCA_TERMINAL_HANDLE=term_C
  [ "$(grep -c worker-list "$s/log")" = 1 ] || bad="$bad 同じ端末の 2 回目が控えを使わない(worker-list $(grep -c worker-list "$s/log") 回);"
  : > "$s/log"; r9 "$s/gp" fail ORCA_TERMINAL_HANDLE=term_U; r9 "$s/gp" fail ORCA_TERMINAL_HANDLE=term_U
  [ "$(grep -c worker-list "$s/log")" = 2 ] || bad="$bad 判定できなかった結果を控えた;"
  # 6b(a): settings.json の env は mode.yml に勝つ・mode.yml だけの tasks: も読む・--role は tasks の形を見ない
  r9 "$s/both" absent ORCA_TERMINAL_HANDLE=term_B; rc=$?
  [ "$rc" = 1 ] || bad="$bad settings.json の tasks が mode.yml の tasks に勝たない(rc=$rc);"
  r9 "$s/ymlonly" absent ORCA_TERMINAL_HANDLE=term_Y; rc=$?
  [ "$rc" = 0 ] || bad="$bad mode.yml だけの tasks: github-project を読まない(rc=$rc);"
  ARGS9=--role r9 "$s/led" absent ORCA_TERMINAL_HANDLE=term_T; rc=$?
  { [ "$rc" = 0 ] && [ "$(cat "$s/out")" = coordinator ]; } || bad="$bad --role が tasks の形と無関係に coordinator を 1 語で出さない(rc=$rc out=$(cat "$s/out"));"
  # 親がいない会話 (worker-list に載らない) の done は送らず、黙らず stderr に 1 行出す（Run の外で立てた担当の知らせが消える原因を見せる）
  printf '# r\n' > "$s/f.md"; : > "$s/log"
  ( cd "$s/gp" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" FAKE_LOG="$s/log" FAKE_MODE=absent HC_NOTIFY=orca ORCA_TERMINAL_HANDLE=term_D \
      "$plug/bin/hirai-notify" done "$s/f.md" 完了 --to run:abc >"$s/out" 2>"$s/err" </dev/null ); rc=$?
  { [ "$rc" = 0 ] && grep -q 'TKM_HARNESS_ROLE=worker' "$s/err" && ! grep -q 'send' "$s/log"; } || bad="$bad 親がいない会話の done が黙って消える（stderr に理由が無い）か送った(rc=$rc err=$(cat "$s/err") log=$(cat "$s/log"));"
  printf '%s' "$bad"
}
case_9() {
  local bad d m
  bad="$(check9 "$ROOT")"
  [ -z "$bad" ] || { fail 9 "is-coordinator は親がいるかで決まる" "$bad"; return; }
  d="$(mk)"; mkdir -p "$d/a" "$d/b" "$d/c"
  for m in a b c; do cp -R "$ROOT/bin" "$ROOT/scripts" "$d/$m/"; done
  sed "s|cursor = page.get('nextCursor') or ''|cursor = ''|" "$ROOT/bin/hirai-task" > "$d/a/bin/hirai-task"
  sed "s|^ROLE_LIMIT_SECONDS = 2 |ROLE_LIMIT_SECONDS = 60 |" "$ROOT/bin/hirai-task" > "$d/b/bin/hirai-task"
  python3 -I - "$ROOT/bin/hirai-task" "$d/c/bin/hirai-task" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
s = s.replace("    for path in _settings_files():\n", "    for path in []:\n", 1)
open(sys.argv[2], "w", encoding="utf-8").write(s)
PY
  chmod +x "$d"/*/bin/hirai-task
  for m in a b c; do
    cmp -s "$ROOT/bin/hirai-task" "$d/$m/bin/hirai-task" && { fail 9 "壊した写し $m を作れた" "当たらず元と同じ"; return; }
    [ -n "$(check9 "$d/$m")" ] || { fail 9 "壊した写し $m で検査が FAIL する" "壊したのに通った"; return; }
  done
  pass 9 "is-coordinator: 上書き > HC_NOTIFY=off > 端末・orca なし > worker-list（2 頁目・載る/載らない・exit 1・壊れた JSON・眠る・控え）・settings.json の env が mode.yml に勝つ（壊した写し 3 つで FAIL）"
}

# case 10: hirai-notify の note・done 後の comment・親がいない会話では送らない (TKM-R9.4 の口・R9.5)
check10() { # check10 <プラグインの root> -> 食い違いの文
  local plug="$1" s bad="" rc top n
  s="$(mk)"; mkdir -p "$s/fake" "$s/home"; mk_fake_orca "$s/fake/orca"
  mk_repo "$s/r" ""; printf '{"env":{"TKM_HARNESS_NOTIFY":"orca"}}\n' > "$s/r/.claude/settings.json"; echo rep > "$s/r/rep.md"
  mk_repo "$s/o" ""   # notify の設定なし
  top="$(cd "$s/r" && pwd -P)"
  local nt="$plug/bin/hirai-notify"
  n10() { # n10 <repo> <FAKE_MODE> [VAR=値 ...] -- <引数...>
    local repo="$1" mode="$2"; shift 2; local ev=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do ev+=("$1"); shift; done; shift
    : > "$s/log"
    ( cd "$repo" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" FAKE_LOG="$s/log" FAKE_MODE="$mode" ${ev[@]+"${ev[@]}"} "$BASH" "$nt" "$@" >"$s/out" 2>"$s/err" </dev/null )
  }
  n10 "$s/r" absent -- note "ビルドを直している"; rc=$?
  { [ "$rc" = 0 ] && grep -qxF "worktree set --worktree path:$top --comment ビルドを直している [6]" "$s/log"; } || bad="$bad note が作業ツリーの comment に書かれない(rc=$rc log=$(cat "$s/log"));"
  n10 "$s/r" absent -- note "あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをんあいうえおかきくけこさしすせそ"; rc=$?
  n=$(sed -n 's/^worktree set --worktree path:[^ ]* --comment \(.*\) \[6\]$/\1/p' "$s/log" | python3 -I -c 'import sys; print(len(sys.stdin.read().rstrip("\n")))')
  { [ "$rc" = 0 ] && [ "$n" = 60 ]; } || bad="$bad note が 60 字で切れない(rc=$rc 字数=$n);"
  n10 "$s/r" absent -- note; rc=$?
  { [ "$rc" = 0 ] && grep -qxF "worktree set --worktree path:$top --comment  [6]" "$s/log"; } || bad="$bad 文なしの note が comment を空にしない(rc=$rc log=$(cat "$s/log"));"
  n10 "$s/o" absent -- note "x"; rc=$?
  { [ "$rc" = 0 ] && [ ! -s "$s/log" ]; } || bad="$bad notify が off なのに note が orca を呼んだ(rc=$rc);"
  ( cd "$s/r" && env -i PATH="$BASE_PATH" HOME="$s/home" "$BASH" "$nt" note x >/dev/null 2>&1 </dev/null ); rc=$?
  [ "$rc" = 0 ] || bad="$bad orca が無いのに note が exit 0 でない(rc=$rc);"
  n10 "$s/r" absent HIRAI_COORDINATOR=run:C -- done rep.md 完了; rc=$?
  { [ "$rc" = 0 ] && grep -q '^orchestration send' "$s/log" && [ "$(tail -1 "$s/log")" = "worktree set --worktree path:$top --comment 完了報告済み [6]" ]; } || bad="$bad done を送れたあとに comment を「完了報告済み」にしない(rc=$rc log=$(tr '\n' '|' < "$s/log"));"
  # 親がいない会話は送らない・親がいる／判定できないときは送る
  n10 "$s/r" absent HIRAI_COORDINATOR=run:C ORCA_TERMINAL_HANDLE=term_A -- question rep.md 決めて; rc=$?
  { [ "$rc" = 0 ] && ! grep -q '^orchestration send' "$s/log"; } || bad="$bad 親がいない会話（worker-list に載らない）が送った(rc=$rc);"
  n10 "$s/r" listed HIRAI_COORDINATOR=run:C ORCA_TERMINAL_HANDLE=term_L -- question rep.md 決めて; rc=$?
  { [ "$rc" = 0 ] && grep -q '^orchestration send' "$s/log"; } || bad="$bad 親がいる担当が送れない(rc=$rc);"
  n10 "$s/r" fail HIRAI_COORDINATOR=run:C ORCA_TERMINAL_HANDLE=term_F -- question rep.md 決めて; rc=$?
  { [ "$rc" = 0 ] && grep -q '^orchestration send' "$s/log"; } || bad="$bad 判定できないときに送らない(rc=$rc);"
  n10 "$s/r" listed HIRAI_COORDINATOR=run:C ORCA_TERMINAL_HANDLE=term_R TKM_HARNESS_ROLE=coordinator -- question rep.md 決めて; rc=$?
  { [ "$rc" = 0 ] && ! grep -q '^orchestration send' "$s/log"; } || bad="$bad TKM_HARNESS_ROLE=coordinator なのに送った(rc=$rc);"
  n10 "$s/r" absent HIRAI_COORDINATOR=run:C -- question rep.md 決めて; rc=$?
  { [ "$rc" = 0 ] && grep -q '^orchestration send' "$s/log"; } || bad="$bad 端末の印も上書きも無い会話の今までの送り方が変わった(rc=$rc);"
  printf '%s' "$bad"
}
case_10() {
  local bad d m
  bad="$(check10 "$ROOT")"
  [ -z "$bad" ] || { fail 10 "hirai-notify の note・comment・親の判定" "$bad"; return; }
  d="$(mk)"; mkdir -p "$d/a" "$d/b" "$d/c"
  for m in a b c; do cp -R "$ROOT/bin" "$ROOT/scripts" "$d/$m/"; done
  sed 's|^  if \[ "\$role" = "coordinator" \]; then|  if false; then|' "$ROOT/bin/hirai-notify" > "$d/a/bin/hirai-notify"
  sed 's|^  worktree_comment "完了報告済み"|  true|' "$ROOT/bin/hirai-notify" > "$d/b/bin/hirai-notify"
  sed 's|^NOTE_MAX_CHARS=60|NOTE_MAX_CHARS=600|' "$ROOT/bin/hirai-notify" > "$d/c/bin/hirai-notify"
  chmod +x "$d"/*/bin/hirai-notify
  for m in a b c; do
    cmp -s "$ROOT/bin/hirai-notify" "$d/$m/bin/hirai-notify" && { fail 10 "壊した写し $m を作れた" "当たらず元と同じ"; return; }
    [ -n "$(check10 "$d/$m")" ] || { fail 10 "壊した写し $m で検査が FAIL する" "壊したのに通った"; return; }
  done
  pass 10 "hirai-notify note（60 字・空で消す・off と orca なしは exit 0）・done 後の「完了報告済み」・親がいない会話は送らず、親がいる/判定不能は送る（壊した写し 3 つで FAIL）"
}

# case 11: 設定の読み先 (6b(b)): notify-attention.sh と開始時の 1 行目が、settings の env の TKM_HARNESS_NOTIFY を読む
check11() { # check11 <プラグインの root> -> 食い違いの文
  local plug="$1" s bad="" rc out
  s="$(mk)"; mkdir -p "$s/fake" "$s/home" "$s/data"; mk_fake_orca "$s/fake/orca"
  mk_repo "$s/on" ""; printf '{"env":{"TKM_HARNESS_NOTIFY":"orca"}}\n' > "$s/on/.claude/settings.json"
  mk_repo "$s/off" ""
  local j='{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission","cwd":"REPO","session_id":"s1"}'
  na11() { : > "$s/log"; printf '%s' "${j//REPO/$1}" | ( cd "$1" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" FAKE_LOG="$s/log" FAKE_MODE=absent HIRAI_COORDINATOR=run:C CLAUDE_PLUGIN_DATA="$s/data/$2" "$BASH" "$plug/hooks/notify-attention.sh" >"$s/out" 2>"$s/err" ); rc=$?; }
  na11 "$s/on" a
  { [ "$rc" = 0 ] && [ ! -s "$s/out" ] && grep -q '^orchestration send --type question' "$s/log"; } || bad="$bad settings の env の TKM_HARNESS_NOTIFY=orca で notify-attention が送らない(rc=$rc log=$(cat "$s/log"));"
  na11 "$s/off" b
  { [ "$rc" = 0 ] && [ ! -s "$s/log" ]; } || bad="$bad notify の設定が無いのに notify-attention が送った;"
  out="$( cd "$s/on" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" HARNESS_UPDATE_CHECK=off CLAUDE_PLUGIN_ROOT="$plug" CLAUDE_PROJECT_DIR="$s/on" bash "$plug/hooks/session-start.sh" </dev/null 2>/dev/null )"
  printf '%s' "$out" | head -1 | grep -q 'notify: orca' || bad="$bad 開始時の 1 行目の notify: が settings の値（orca）にならない($(printf '%s' "$out" | head -1));"
  out="$( cd "$s/off" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" HARNESS_UPDATE_CHECK=off CLAUDE_PLUGIN_ROOT="$plug" CLAUDE_PROJECT_DIR="$s/off" bash "$plug/hooks/session-start.sh" </dev/null 2>/dev/null )"
  printf '%s' "$out" | head -1 | grep -q 'notify: off' || bad="$bad 設定が無いとき開始時の 1 行目が notify: off にならない;"
  printf '%s' "$bad"
}
case_11() {
  local bad d
  bad="$(check11 "$ROOT")"
  [ -z "$bad" ] || { fail 11 "settings の env の notify の読み先" "$bad"; return; }
  # 壊した写し: notify-attention.sh が土台の設定を読まず、HC_NOTIFY だけ見る
  d="$(mk)"; mkdir -p "$d/a"; cp -R "$ROOT/hooks" "$ROOT/scripts" "$ROOT/bin" "$ROOT/VERSION" "$d/a/"
  sed 's|harness_notify "\$PWD"|echo off|' "$ROOT/hooks/notify-attention.sh" > "$d/a/hooks/notify-attention.sh"
  cmp -s "$ROOT/hooks/notify-attention.sh" "$d/a/hooks/notify-attention.sh" && { fail 11 "壊した写しを作れた" "sed が当たらず元と同じ"; return; }
  [ -n "$(check11 "$d/a")" ] || { fail 11 "壊した写しで検査が FAIL する" "壊したのに通った"; return; }
  pass 11 "settings の env の TKM_HARNESS_NOTIFY=orca で notify-attention が送り、開始時の 1 行目が notify: orca になる（設定が無ければ off。壊した写しで FAIL）"
}

# case 12: 設定の読みの分岐 (TKS-R1・R2.2・R2.3): Project の番号・リポの形の誤りは exit 2、設定の番号なら projectsV2 を打たない、
# リポは設定が git remote に勝つ。偽の gh は呼び出しを記録する（応答は常に失敗）。
check12() { # check12 <プラグインの root> -> 食い違いの文
  local plug="$1" s bad="" rc
  s="$(mk)"; mkdir -p "$s/fake" "$s/home"
  printf '#!/usr/bin/env bash\necho "$*" >> "$FAKE_LOG"; exit 1\n' > "$s/fake/gh"; chmod +x "$s/fake/gh"
  mk_repo "$s/r" ""; git -C "$s/r" remote add origin https://github.com/acme/widgets.git
  local task="$plug/bin/hirai-task"
  r12() { # r12 <settings.json の中身> [VAR=値 ...] -> rc。log は $s/log
    printf '%s\n' "$1" > "$s/r/.claude/settings.json"; shift; : > "$s/log"
    ( cd "$s/r" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" FAKE_LOG="$s/log" "$@" "$task" ready >"$s/out" 2>"$s/err" </dev/null )
  }
  r12 '{"env":{"TKM_HARNESS_PROJECT":"abc"}}'; rc=$?
  { [ "$rc" = 2 ] && grep -q 'TKM_HARNESS_PROJECT' "$s/err" && ! grep -q 'projectsV2' "$s/log"; } || bad="$bad TKM_HARNESS_PROJECT=abc が exit 2 で断られない(rc=$rc err=$(head -c 200 "$s/err"));"
  r12 '{"env":{"TKM_HARNESS_PROJECT":"7"}}'; rc=$?
  { ! grep -q 'projectsV2' "$s/log" && grep -q 'api' "$s/log"; } || bad="$bad TKM_HARNESS_PROJECT=7 でも Project を探しに行った/gh を呼ばない(log=$(head -c 200 "$s/log"));"
  r12 '{"env":{"TKM_HARNESS_REPO":"noslash"}}'; rc=$?
  { [ "$rc" = 2 ] && grep -q 'owner/name' "$s/err" && [ ! -s "$s/log" ]; } || bad="$bad TKM_HARNESS_REPO=noslash が exit 2 で断られない(rc=$rc);"
  r12 '{"env":{"TKM_HARNESS_PROJECT":"7","TKM_HARNESS_REPO":"o/r"}}'; rc=$?
  grep -q 'o/r\|-f owner=o\|owner=o' "$s/log" || bad="$bad 設定の repo=o/r が git remote に勝たない(log=$(head -c 300 "$s/log"));"
  r12 '{"env":{"TKM_HARNESS_PROJECT":"7"}}' HIRAI_TASK_PROJECT=oops; rc=$?
  { [ "$rc" = 2 ] && grep -q 'HIRAI_TASK_PROJECT' "$s/err"; } || bad="$bad 一時の上書き HIRAI_TASK_PROJECT が settings に勝たない(rc=$rc);"
  r12 '{"env":{"TKM_HARNESS_PROJECT":7}}'; rc=$?
  { ! grep -q 'projectsV2' "$s/log" && grep -q 'api' "$s/log"; } || bad="$bad settings の数値の TKM_HARNESS_PROJECT=7 を黙って捨てて探しに行った(log=$(head -c 200 "$s/log"));"
  r12 '{"env":{}}' TKM_HARNESS_PROJECT=7; rc=$?
  grep -q 'projectsV2' "$s/log" || bad="$bad 別のリポの会話の env の TKM_HARNESS_PROJECT=7 が効いて探しに行かない(log=$(head -c 200 "$s/log"));"
  # setup が設定の repo・Project の番号を受ける（TKS-R2.2・R2.3）: 偽の gh は何を聞かれても「Project 無し」と答える。
  # 番号を渡す道が生きていれば read_project が o/#7 を探して「見つからない」で exit 1、崩れれば自動の選びに落ちて計画だけ出し exit 0
  cat > "$s/fake/gh-setup" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
  "auth status") echo "  - Token scopes: 'project', 'repo'" >&2; exit 0 ;;
  "api graphql") cat >> "$FAKE_LOG"; echo '{"data":{"viewer":{"login":"me"},"repositoryOwner":{"__typename":"Organization","projectV2":null},"repository":{"projectsV2":{"nodes":[]}}}}'; exit 0 ;;
esac
exit 1
FAKE
  chmod +x "$s/fake/gh-setup"
  printf '%s\n' '{"env":{"TKM_HARNESS_PROJECT":"7","TKM_HARNESS_REPO":"o/r"}}' > "$s/r/.claude/settings.json"; : > "$s/log"
  ( cd "$s/r" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" FAKE_LOG="$s/log" HIRAI_SETUP_GH="$s/fake/gh-setup" "$task" setup >"$s/out" 2>"$s/err" </dev/null ); rc=$?
  { [ "$rc" = 1 ] && grep -q 'o/#7' "$s/err" && grep -Eq "number\"? ?: ?7" "$s/log"; } || bad="$bad setup が設定の repo=o/r・Project=7 を使わない(rc=$rc err=$(head -c 200 "$s/err"));"
  printf '%s' "$bad"
}
case_12() {
  local bad d m
  bad="$(check12 "$ROOT")"
  [ -z "$bad" ] || { fail 12 "設定の読みの分岐" "$bad"; return; }
  d="$(mk)"; mkdir -p "$d/a" "$d/b" "$d/c" "$d/d" "$d/e" "$d/f"
  for m in a b c d e f; do cp -R "$ROOT/bin" "$ROOT/scripts" "$d/$m/"; done
  python3 -I - "$ROOT/bin/hirai-task" "$d" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
a = s.replace("        if not re.fullmatch(r'[1-9][0-9]*', PROJECT_NUMBER_OVERRIDE):", "        if False:", 1)
b = s.replace("    if _REPO_SETTING and not _REPO_SHAPE_RE.fullmatch(_REPO_SETTING):", "    if False:", 1)
c = s.replace("[_TEMP_OVERRIDES[key]] if key in _TEMP_OVERRIDES else []", "[]", 1)
d = s.replace("    if key not in _FILE_FIRST_KEYS:", "    if True:", 1)
e = s.replace("        if isinstance(value, int) and not isinstance(value, bool):", "        if False:", 1)
f = s.replace("main(tail, repo=REPO, project=PROJECT_NUMBER_OVERRIDE)", "main(tail)", 1)
for m, v in (("a", a), ("b", b), ("c", c), ("d", d), ("e", e), ("f", f)):
    open(sys.argv[2] + "/" + m + "/bin/hirai-task", "w", encoding="utf-8").write(v)
PY
  chmod +x "$d"/*/bin/hirai-task
  for m in a b c d e f; do
    cmp -s "$ROOT/bin/hirai-task" "$d/$m/bin/hirai-task" && { fail 12 "壊した写し $m を作れた" "当たらず元と同じ"; return; }
    [ -n "$(check12 "$d/$m")" ] || { fail 12 "壊した写し $m で検査が FAIL する" "壊したのに通った"; return; }
  done
  pass 12 "設定の Project の番号が正の整数でなければ exit 2・数値の 7 も使う・番号があれば projectsV2 を打たない・別のリポの会話の env の番号は効かない・repo の形の誤りは exit 2・一時の上書きが settings に勝つ・setup が設定の repo と番号を使う（壊した写し 9 つで FAIL）"
}

# case 13: 振り出し・完了・Ready・Approve のあとに進みの表を出す hook (TKS-R5・heyapro-app #2507)。
# hook は表を作り直さず、hirai-task load が控えと一緒に書いた表の文（<git の共有の dir>/hirai-task/load-render.json）を読むだけ。偽の hirai-task は is-coordinator だけ答える
# 要件 → 検査: R5.1 = 振り出し・完了・Ready・Approve の 36 通りで 1 つの JSON に systemMessage と additionalContext の両方（load も gh も呼ばない）
#   R5.2 = 対象外のコマンド・担当（1）・判定できない（3）では 1 バイトも出ず exit 0 / 表の文が無い・壊れていれば黙らず「hirai-task load を打って貼る」の 1 行を両方に
#   R5.3 = 知らせの 1 行は今までどおり・両方に当たれば表だけ / R5.4 = 10,000 字を超える表は末尾が 1 行に切られる・hooks.json は 1 本のまま / 壊した写しで FAIL
mk13() { # mk13 <dir> <hook の写し> [操作の判定の写し] [表を読む側の写し]: 偽の hirai-task と偽の gh と git のリポを置いた土台を作る
  mkdir -p "$1/hooks" "$1/bin" "$1/scripts" "$1/repo" "$1/fake" "$1/data"; cp "$2" "$1/hooks/coordinator-load.sh"
  cp "${3:-$ROOT/scripts/hirai_hook_kind.py}" "$1/scripts/hirai_hook_kind.py"
  cp "${4:-$ROOT/scripts/hirai_hook_table.py}" "$1/scripts/hirai_hook_table.py" 2>/dev/null
  git -C "$1/repo" init -q
  cat > "$1/bin/hirai-task" <<'FAKE'
#!/usr/bin/env bash
echo "$@" >> "$FAKE_LOG"
case "$1" in
  is-coordinator) exit "${FAKE_COORD:-0}" ;;
esac
echo 'hook が hirai-task を is-coordinator 以外で呼んだ' >&2
exit 1
FAKE
  printf '%s\n' '#!/usr/bin/env bash' 'echo GH >> "$FAKE_LOG"; exit 1' > "$1/fake/gh"
  chmod +x "$1/bin/hirai-task" "$1/fake/gh"
  render13 "$1" ok
}
render13() { # render13 <土台> <ok|big|none|broken>: hirai-task load が書く表の文の控えを置く
  local f="$1/repo/.git/hirai-task/load-render.json"
  mkdir -p "$(dirname "$f")"
  case "$2" in
    none) rm -f "$f"; return ;;
    broken) printf '{"version": 1, "summary": ' > "$f"; return ;;
    oldver) printf '{"version": 0, "summary": "全体 40%%", "detail": ""}' > "$f"; return ;;
  esac
  python3 -I - "$f" "$2" <<'PY'
import json, sys, time
summary = "━━ サマリー（全体の進み） ━━\n全体 40% (2/5)\nセクション W1 1/2\n"
detail = "━━ 作業中の詳細（いま動いているもの） ━━\n| a | 60% |\n"
if sys.argv[2] == "big":
    detail = "あ" * 12000 + "\n"
notes = {"by_issue": {"2412": "同じ feature #1798 に PR #2498（branch b/2115-x）・#2504（branch b/2181-y）がある。PR の単位は feature なので、その PR に積む"},
         "split": ["feature #1798 が PR #2498・#2504・#2505 に分かれている。PR の単位は feature なので、1 本の PR にまとめる"]}
json.dump({"version": 1, "key": "o/r#7", "signature": {"s": [1, 2]}, "summary": summary, "detail": detail,
           "fetched_epoch": time.time() - 300, "age_line": "控えは {minutes} 分前の数です（取得 21:51）。取り直す: hirai-task load",
           "notes": notes, "trees": {"numbers": [], "names": {}}}, open(sys.argv[1], "w"), ensure_ascii=False)
PY
}
run13() { # run13 <土台> <is-coordinator の exit> <command> [tool_response] [keep]  → out・rc・$1/log（keep が無ければ hook の前回の印を消して「動いた」にする）
  : > "$1/log"
  [ -n "${5:-}" ] || rm -f "$1/repo/.git/hirai-task/load-hook.json"
  out="$(python3 -c 'import json,sys;print(json.dumps({"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[1]},"tool_response":{"stdout":sys.argv[3]},"cwd":sys.argv[2]}))' "$3" "$1/repo" "${4:-ok}" \
    | env -i PATH="$1/fake:$PATH" HOME="$1" FAKE_COORD="$2" FAKE_LOG="$1/log" CLAUDE_PLUGIN_ROOT="$1" CLAUDE_PLUGIN_DATA="$1/data" bash "$1/hooks/coordinator-load.sh" 2>"$1/err")"; rc=$?
}
both13() { # both13 <python の式（v は各欄の文字）>: out の systemMessage と additionalContext の両方が式を満たす
  printf '%s' "$out" | python3 -I -c '
import json,sys
d=json.load(sys.stdin)
assert set(d)=={"systemMessage","hookSpecificOutput"}, list(d)
h=d["hookSpecificOutput"]; assert set(h)=={"hookEventName","additionalContext"}, h
for v in (d["systemMessage"], h["additionalContext"]):
    assert eval(sys.argv[1]), (sys.argv[1], v[:300])
' "$1" 2>/dev/null
}
check13() { # check13 <土台> → 壊れている所を文字で返す（空なら全部通った）
  local s="$1" bad="" c t0
  local starts=(
    "orca orchestration worker-start --agent claude --spec x"
    "orca worktree set --worktree id:1 --issue 12"
    "hirai-task assign 12 w1"
    "hirai-task start 12"
    "bash scripts/gh-task.sh assign 12 w1"
    "bash scripts/gh-task.sh start 12 | tail -3"
    "hirai-task done 12"
    "cd x && hirai-task after-merge 5"
    "bash scripts/gh-task.sh done 12; echo ok"
    "gh pr merge 5 --squash"
    "gh pr ready 2502"
    "gh pr review 5 --approve"
    "gh pr review --approve 5 -b ok"
    "gh pr review 5 -a"
    "orca agent launch --worktree issue:12 --agent claude"
    "bash scripts/gh-task.sh --cost start 12"
    "\"\$P/bin/hirai-task\" start 12"
    "GH_TOKEN=x env bash scripts/gh-task.sh done 12"
    "bash -c 'hirai-task start 12'"
    "sh -c \"hirai-task done 12; echo ok\""
    "for n in 12 13; do hirai-task done \$n; done"
    "while true; do gh pr merge 5; break; done"
    "if true; then hirai-task start 12; fi"
    "{ hirai-task start 12; }"
    "( hirai-task start 12 )"
    "! hirai-task start 12"
    "env -u GITHUB_PAT gh pr merge 5 --squash"
    "env -i hirai-task start 12"
    "timeout 60 hirai-task done 12"
    "time hirai-task done 12"
    "nice -n 5 hirai-task done 12"
    "command hirai-task done 12"
    "exec hirai-task done 12"
    "sudo hirai-task start 1"
    "cat > s.md <<'EOF'"$'\n'"it's a spec"$'\n'"EOF"$'\n'"orca orchestration worker-start --spec s.md"
    "cat > s.md <<-EOF"$'\n'$'\t'"body"$'\n'$'\t'"EOF"$'\n'"hirai-task start 12"
  )
  for c in "${starts[@]}"; do
    run13 "$s" 0 "$c"
    { [ "$rc" = 0 ] && both13 '"セクション W1 1/2" in v and "| a | 60% |" in v and "控えは 5 分前の数です" in v' \
      && printf '%s' "$out" | python3 -I -c '
import json,sys
d=json.load(sys.stdin); h=d["hookSpecificOutput"]
assert h["hookEventName"]=="PostToolUse" and "人の画面にも出ています" in h["additionalContext"] and "人の画面にも出ています" not in d["systemMessage"]
' 2>/dev/null; } || bad="$bad [$c] で表が両方に出ない(rc=$rc out=${out:0:200});"
    [ "$(cat "$s/log")" = "is-coordinator" ] || bad="$bad [$c] で is-coordinator のほかに hirai-task か gh を呼んだ($(tr '\n' ' ' < "$s/log"));"
  done
  for c in "hirai-task ready" "hirai-task show 1" "git status" "echo hirai-task start 1" "hirai-task start --help" "hirai-task done -h" "gh pr view 5" "orca worktree set --worktree id:1 --display-name x" "orca worktree list" \
    "gh pr review 5 --comment -b x" "gh pr ready --help" "orca agent list" "echo gh pr ready 5" \
    "orca orchestration send --body \"着手は hirai-task start 12\"" "orca terminal send --text \"gh pr merge はしない\"" \
    "git commit -m \"docs: hirai-task start を直す\"" "grep -n \"hirai-task done\" README.md" "hirai-task start 12 \"閉じない引用" \
    "cat > s.md <<'EOF'"$'\n'"手順"$'\n'"hirai-task start 12"$'\n'"gh pr merge 5"$'\n'"EOF" "cat <<EOF"$'\n'"hirai-task done 1"$'\n'"EOF" \
    "command -v hirai-task" "bash -c 'echo hirai-task start 12'" "for n in 1; do echo hirai-task done \$n; done"; do
    run13 "$s" 0 "$c"; { [ -z "$out" ] && [ "$rc" = 0 ] && [ ! -s "$s/log" ]; } || bad="$bad 対象外 [$c] で出たか呼んだ;"
  done
  run13 "$s" 1 "hirai-task start 1"; { [ -z "$out" ] && [ "$rc" = 0 ]; } || bad="$bad 担当の会話（is-coordinator=1）で出た;"
  run13 "$s" 3 "hirai-task start 1"; { [ -z "$out" ] && [ "$rc" = 0 ]; } || bad="$bad 判定できない（3）で出た;"
  # 前回の印: 表を出したら印を書く（hirai-task の load --hook と同じ形）。動いていなければ全体のサマリーだけ
  run13 "$s" 0 "hirai-task start 1"
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d=={"key":"o/r#7","signature":{"s":[1,2]}}, d' "$s/repo/.git/hirai-task/load-hook.json" 2>/dev/null \
    || bad="$bad 表を出したあと hook の前回の印（load-hook.json）を書かない;"
  run13 "$s" 0 "hirai-task start 1" ok keep
  { [ "$rc" = 0 ] && both13 '"セクション W1 1/2" in v and "| a | 60% |" not in v'; } || bad="$bad 動いていないとき全体のサマリーだけが両方に出ない(out=${out:0:300});"
  # 表の文が無い・壊れている: 黙らず「hirai-task load を打って、出力を切らずに本文へ貼る」の 1 行を両方に
  for c in none broken oldver; do
    render13 "$s" "$c"; run13 "$s" 0 "hirai-task start 1"
    { [ "$rc" = 0 ] && both13 '"`hirai-task load`" in v and "出力を切らずに本文へ貼" in v and v.count("\n") <= 1'; } || bad="$bad 表の文が $c のとき黙った・1 行でない(out=${out:0:200});"
    run13 "$s" 0 "orca orchestration check --wait" '{"messages":[{"id":"msg_ab12"}]}'
    { [ "$rc" = 0 ] && both13 '"`hirai-task load`" in v'; } || bad="$bad 表の文が $c のとき、知らせを受けても黙った;"
  done
  render13 "$s" big; run13 "$s" 0 "hirai-task start 1"
  printf '%s' "$out" | python3 -c '
import json,sys
d=json.load(sys.stdin)
for v in (d["systemMessage"], d["hookSpecificOutput"]["additionalContext"]):
    assert len(v)<=10000 and v.endswith("（続きは hirai-task load）") and v.count("\n")>=1, (len(v), v[-30:])
' 2>/dev/null || bad="$bad 10,000 字を超える表が切られない;"
  render13 "$s" ok
  run13 "$s" 0 "hirai-task start 1"
  run13 "$s" 0 "orca orchestration check --wait" '{"messages":[{"id":"msg_ab12"}]}' keep
  printf '%s' "$out" | grep -q 'load --changed' && ! printf '%s' "$out" | grep -q systemMessage || bad="$bad 動いていない知らせが案内の 1 行でない($out);"
  run13 "$s" 0 "orca orchestration check --wait" 'ok'
  printf '%s' "$out" | grep -q systemMessage && printf '%s' "$out" | grep -q '担当からの知らせ' || bad="$bad 知らせで動いた表が出ない($out);"
  run13 "$s" 0 "hirai-task start 1 && orca orchestration check --wait" '{"messages":[{"id":"msg_ab12"}]}'
  [ "$(printf '%s' "$out" | wc -l | tr -d ' ')" = 0 ] && printf '%s' "$out" | grep -q '| a | 60% |' && ! printf '%s' "$out" | grep -q 'load --changed' || bad="$bad 両方に当たったとき表だけでない;"
  t0="$(python3 -c 'import time;print(time.time())')"
  run13 "$s" 0 "gh pr merge 5 --merge"
  python3 -c 'import sys,time; sys.exit(0 if time.time()-float(sys.argv[1]) < 5 else 1)' "$t0" || bad="$bad hook が 5 秒以上かかった;"
  printf '%s' "$bad"
}
case_13() {
  local h="$ROOT/hooks/coordinator-load.sh" k="$ROOT/scripts/hirai_hook_kind.py" tb="$ROOT/scripts/hirai_hook_table.py" s d bad v src dst
  bash -n "$h" || { fail 13 "coordinator-load.sh の構文" "bash -n が落ちた"; return; }
  [ -f "$tb" ] || { fail 13 "表を読む側 scripts/hirai_hook_table.py がある" "無い"; return; }
  s="$(mk)"; mk13 "$s" "$h"
  bad="$(check13 "$s")"
  [ -z "$bad" ] || { fail 13 "進みの表の hook" "$bad"; return; }
  # 壊した写し 11 個: merge・ready・Approve の判定を外す・is-coordinator を見ない・表を切らない・systemMessage を出さない・表の文が無いとき黙る・前回の印を書かない・heredoc の本文を除かない・制御の語を飛ばさない・bash -c の文を見ない
  for v in 1 2 3 4 5 6 7 8 9 10 11; do
    d="$(mk)"; mk13 "$d" "$h"; src="$h"; dst="$d/hooks/coordinator-load.sh"
    case "$v" in
      1) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/(\["pr", "merge"\], \["pr", "ready"\])/(["pr", "ready"],)/' "$src" > "$dst" ;;
      2) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/(\["pr", "merge"\], \["pr", "ready"\])/(["pr", "merge"],)/' "$src" > "$dst" ;;
      3) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/any(a in ("--approve", "-a") for a in rest\[2:\])/False/' "$src" > "$dst" ;;
      4) sed 's/^"\$task" is-coordinator .*$/true/' "$src" > "$dst" ;;
      5) src="$tb"; dst="$d/scripts/hirai_hook_table.py"; sed 's/return text if len(text) <= LIMIT else .*$/return text/' "$src" > "$dst" ;;
      6) src="$tb"; dst="$d/scripts/hirai_hook_table.py"; sed 's/ctx, message = cut(head + body), cut(body)/ctx, message = cut(head + body), None/' "$src" > "$dst" ;;
      7) src="$tb"; dst="$d/scripts/hirai_hook_table.py"; sed 's/return fallback(event, why)/return 0/' "$src" > "$dst" ;;
      8) src="$tb"; dst="$d/scripts/hirai_hook_table.py"; sed 's/^        save_mark(.*$/        pass/' "$src" > "$dst" ;;
      9) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/^    return "".join(out)$/    return cmd/' "$src" > "$dst" ;;
      10) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/^CTRL = .*$/CTRL = ()/' "$src" > "$dst" ;;
      11) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/return starts(r\[1\], depth + 1, match)/return False/' "$src" > "$dst" ;;
    esac
    cmp -s "$src" "$dst" && { fail 13 "壊した写し $v を作れた" "sed が当たらず元と同じ"; return; }
    [ -n "$(check13 "$d")" ] || { fail 13 "壊した写し $v で検査が FAIL する" "壊したのに通った"; return; }
  done
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1]))["hooks"]; assert len(d["PostToolUse"])==1 and d["PostToolUse"][0]["hooks"][0]["timeout"]==10' "$ROOT/hooks/hooks.json" 2>/dev/null \
    || { fail 13 "hooks.json の PostToolUse は 1 本・timeout 10 秒" "形が違う"; return; }
  pass 13 "振り出し・完了・Ready・Approve の 36 通り（bash -c・for・while・if・{ }・( )・!・env・timeout・time・nice・command・exec・sudo・heredoc を含む）で、控えの表の文（load-render.json）を読むだけで表が systemMessage と additionalContext の両方に出る（hirai-task は is-coordinator だけ・gh なし・5 秒以内。前回の印を書き、動いていなければサマリーだけ）。対象外・担当・判定不能では出ず、表の文が無い・壊れていれば黙らず「hirai-task load を打って貼る」の 1 行を両方に出す。10,000 字で切る。知らせは動いていれば表・いなければ案内の 1 行（壊した写し 11 個で FAIL）"
}

# case 15: TL が ! で打った gh pr merge・ready を UserPromptSubmit で拾う（heyapro-app #2507 の 4）と、
#          振り出しのあとに同じ feature の開いた PR・作業ツリーを知らせる（#2508 の 2）。! は PostToolUse も UserPromptSubmit も起こさない（Claude Code 2.1.330 で実測）ので、
#          次の UserPromptSubmit で transcript を前回の印から読む
run15() { # run15 <土台> <is-coordinator の exit> <transcript> → out・rc・$1/log
  : > "$1/log"; rm -f "$1/repo/.git/hirai-task/load-hook.json"
  out="$(python3 -c 'import json,sys;print(json.dumps({"hook_event_name":"UserPromptSubmit","session_id":"s1","transcript_path":sys.argv[1],"cwd":sys.argv[2],"prompt":"なんで表が出ないの","permission_mode":"default"}))' "$3" "$1/repo" \
    | env -i PATH="$1/fake:$PATH" HOME="$1" FAKE_COORD="$2" FAKE_LOG="$1/log" CLAUDE_PLUGIN_ROOT="$1" CLAUDE_PLUGIN_DATA="$1/data" bash "$1/hooks/coordinator-load.sh" 2>"$1/err")"; rc=$?
}
line15() { # line15 <transcript> <user|assistant> <文>: transcript に 1 行足す（Claude Code の形）
  python3 -I -c 'import datetime,json,sys
role, text = sys.argv[2], sys.argv[3]
msg = {"role": role, "content": text if role == "user" else [{"type": "text", "text": text}]}
at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
open(sys.argv[1], "a").write(json.dumps({"type": role, "message": msg, "uuid": "u", "timestamp": at}, ensure_ascii=False) + "\n")' "$@"
}
check15() { # check15 <土台> → 壊れている所を文字で返す
  local s="$1" bad="" t="$1/t.jsonl" c
  : > "$t"
  line15 "$t" user "進めて"; line15 "$t" assistant "はい"
  line15 "$t" user "<bash-input>gh pr merge 2489 --merge</bash-input>"
  line15 "$t" user "<bash-stdout>merged</bash-stdout><bash-stderr></bash-stderr>"
  run15 "$s" 0 "$t"
  { [ "$rc" = 0 ] && both13 '"セクション W1 1/2" in v' && printf '%s' "$out" | python3 -I -c '
import json,sys
d=json.load(sys.stdin); h=d["hookSpecificOutput"]
assert h["hookEventName"]=="UserPromptSubmit" and "gh pr merge 2489" in h["additionalContext"], h' 2>/dev/null; } || bad="$bad ! の gh pr merge のあとの UserPromptSubmit で表が両方に出ない(rc=$rc out=${out:0:300});"
  run15 "$s" 0 "$t"; { [ -z "$out" ] && [ ! -s "$s/log" ]; } || bad="$bad 前回の印から先に ! が無いのに出たか is-coordinator を呼んだ(out=${out:0:100});"
  python3 -I -c 'import sys; open(sys.argv[1], "a").write("{\"type\":\"user\",\"x\":\"bash-input\",\"y\":" + "[" * 100000 + "]" * 100000 + "}\n")' "$t"
  line15 "$t" user "<bash-input>GH_TOKEN=ghp_secret123 X=\"a b\" gh pr ready 2502</bash-input>"
  run15 "$s" 0 "$t"; { both13 '"セクション W1 1/2" in v' && printf '%s' "$out" | grep -q 'GH_TOKEN=\*\*\* X=\*\*\* gh pr ready 2502' && ! printf '%s' "$out" | grep -q 'ghp_secret\|a b'; } || bad="$bad 深い入れ子の行のあとの ! の gh pr ready で出ないか、代入の値を伏せない(${out:0:300});"
  line15 "$t" user "<bash-input>git status</bash-input>"; line15 "$t" assistant "<bash-input>gh pr merge 1</bash-input> と打ってください"
  line15 "$t" user "次は gh pr merge 5 を打つ?"
  line15 "$t" user "記録の例: <bash-input>gh pr merge 5</bash-input> の行が残る"
  run15 "$s" 0 "$t"; { [ -z "$out" ] && [ ! -s "$s/log" ]; } || bad="$bad 対象外の !・AI の文・普通の入力の中の文で出た;"
  line15 "$t" user "<bash-input>gh pr merge 7 --merge</bash-input>"
  run15 "$s" 1 "$t"; [ -z "$out" ] || bad="$bad 担当の会話で ! の表が出た;"
  run15 "$s" 0 "$t"; [ -z "$out" ] || bad="$bad 担当の会話で読んだ ! を、印を進めずにもう一度出した;"
  run15 "$s" 0 "$s/nothing.jsonl"; { [ -z "$out" ] && [ "$rc" = 0 ]; } || bad="$bad transcript が無いのに出たか落ちた;"
  printf '%s' "{\"type\":\"user\",\"timestamp\":\"$(date -u +%Y-%m-%dT%H:%M:%S.000Z)\",\"message\":{\"role\":\"user\",\"content\":\"<bash-input>gh pr merge 9</bash-" >> "$t"
  run15 "$s" 0 "$t"; [ -z "$out" ] || bad="$bad 書きかけの行で出た;"
  printf '%s\n' "input>\"}}" >> "$t"
  run15 "$s" 0 "$t"; both13 '"セクション W1 1/2" in v' || bad="$bad 書きかけだった行が書き終わったあとに出ない;"
  # 記録が縮んだ（印が大きすぎる）・印が無い: 末尾を読むが、30 分より前の ! は出さない（今の ! は出す）
  : > "$t"; line15 "$t" user "<bash-input>gh pr merge 11</bash-input>"
  run15 "$s" 0 "$t"; { both13 '"セクション W1 1/2" in v' && printf '%s' "$out" | grep -q 'gh pr merge 11'; } || bad="$bad 記録が縮んだあとの ! で出ない;"
  rm -rf "$s/data/bang-marks"; : > "$t"
  python3 -I -c 'import json,sys
old = {"type": "user", "timestamp": "2026-01-01T00:00:00.000Z", "message": {"role": "user", "content": "<bash-input>gh pr merge 12</bash-input>"}}
open(sys.argv[1], "a").write(json.dumps(old) + "\n")' "$t"
  run15 "$s" 0 "$t"; [ -z "$out" ] || bad="$bad 印が無いとき、30 分より前の ! を出した;"
  # 同じ feature の知らせ（#2508）: 振り出しの番号があればその task の行、無ければ分かれている feature の行。表より先に置く。完了では出さない
  for c in "hirai-task start 2412" "hirai-task assign 2412 me 1" "orca worktree set --worktree id:1 --issue 2412" "orca orchestration worker-start --worktree issue:2412 --agent claude --spec x" \
    "orca orchestration worker-start --name 2412-agent-purpose-row --agent claude --spec x"; do
    run13 "$s" 0 "$c"
    both13 '"同じ feature #1798 に PR #2498" in v and v.index("同じ feature #1798") < v.index("セクション W1 1/2")' || bad="$bad [$c] のあとに同じ feature の知らせが表より先に両方へ出ない(out=${out:0:300});"
  done
  run13 "$s" 0 "orca orchestration worker-start --agent claude --spec-file s.md"
  both13 '"feature #1798 が PR #2498・#2504・#2505 に分かれている" in v' || bad="$bad 番号の無い振り出しで、分かれている feature の知らせが出ない;"
  for c in "hirai-task done 2412" "gh pr merge 5" "hirai-task start 12"; do
    run13 "$s" 0 "$c"; both13 '"同じ feature" not in v and "に分かれている" not in v' || bad="$bad [$c] で関係ない知らせが出た;"
  done
  printf '%s' "$bad"
}
case_15() {
  local h="$ROOT/hooks/coordinator-load.sh" k="$ROOT/scripts/hirai_hook_kind.py" tb="$ROOT/scripts/hirai_hook_table.py" s d bad v src dst
  [ -f "$tb" ] || { fail 15 "表を読む側 scripts/hirai_hook_table.py がある" "無い"; return; }
  s="$(mk)"; mk13 "$s" "$h"
  bad="$(check15 "$s")"
  [ -z "$bad" ] || { fail 15 "! の取り込み・Ready と同じ feature の知らせ" "$bad"; return; }
  # 壊した写し: UserPromptSubmit で transcript を読まない・印を進めない・知らせを出さない
  for v in 1 2 3; do
    d="$(mk)"; mk13 "$d" "$h"
    case "$v" in
      1) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/if event == "UserPromptSubmit":/if False:/' "$src" > "$dst" ;;
      2) src="$k"; dst="$d/scripts/hirai_hook_kind.py"; sed 's/^    save_bang_mark(.*$/    pass/' "$src" > "$dst" ;;
      3) src="$tb"; dst="$d/scripts/hirai_hook_table.py"; sed 's/notes = launch_notes(render, numbers) if is_launch else \[\]/notes = []/' "$src" > "$dst" ;;
    esac
    cmp -s "$src" "$dst" && { fail 15 "壊した写し $v を作れた" "sed が当たらず元と同じ"; return; }
    [ -n "$(check15 "$d")" ] || { fail 15 "壊した写し $v で検査が FAIL する" "壊したのに通った"; return; }
  done
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1]))["hooks"]["UserPromptSubmit"]; c=[h for e in d for h in e["hooks"] if "coordinator-load.sh" in h["command"]]; assert len(c)==1 and c[0]["timeout"]<=10' "$ROOT/hooks/hooks.json" 2>/dev/null \
    || { fail 15 "hooks.json の UserPromptSubmit に coordinator-load.sh が 1 本（10 秒以内）" "形が違う"; return; }
  pass 15 "TL が ! で打った gh pr merge・ready を、次の UserPromptSubmit で transcript の前回の印から読んで表を両方に出す（1 回だけ・対象外の !・AI の文・書きかけの行・担当では出ない）。振り出しのあとに同じ feature の開いた PR・作業ツリーの知らせを表より先に両方へ出す（番号が無ければ分かれている feature。完了では出さない。壊した写し 3 つで FAIL）"
}

# case 14: コマンドが表を出したあとでも、hook は人の画面と context に出す（本物の bin/hirai-task と hook・偽の gh と orca・使い捨ての git リポと HOME）
mk14() { # mk14 <dir> <プラグインの root>
  mkdir -p "$1/home" "$1/repo/.claude" "$1/fake"; git -C "$1/repo" init -q
  printf '%s\n' '{"env":{"TKM_HARNESS_REPO":"o/r","TKM_HARNESS_PROJECT":"7","TKM_HARNESS_TASKS":"github-project"}}' > "$1/repo/.claude/settings.json"
  printf '%s' '{"assignees":{"12":[],"13":[]},"order":{}}' > "$1/fake/state.json"
  : > "$1/fake/log.txt"
  # 偽の gh: GraphQL（板・PR・1 件の読み直し）と REST（Assignees・Project の項目と欄）。書き込みは fake/log.txt に 1 行ずつ残し、state.json に反映する。
  # fake/no-order があれば Project に「着手順」の欄が無い
  cat > "$1/fake/gh" <<'FAKEGH'
#!/usr/bin/env python3
import json, os, re, sys
here = os.path.dirname(os.path.abspath(__file__))
argv = sys.argv[1:]
q = " ".join(argv)
state = json.load(open(os.path.join(here, "state.json")))
def save():
    json.dump(state, open(os.path.join(here, "state.json"), "w"))
def log(line):
    open(os.path.join(here, "log.txt"), "a").write(line + "\n")
def values(n):
    nodes = [{"__typename": "ProjectV2ItemFieldSingleSelectValue", "name": "進行中", "field": {"name": "Status"}},
             {"__typename": "ProjectV2ItemFieldSingleSelectValue", "name": "task", "field": {"name": "種別"}}]
    if state["order"].get(str(n)) is not None:
        nodes.append({"__typename": "ProjectV2ItemFieldNumberValue", "number": state["order"][str(n)], "field": {"name": "着手順"}})
    return nodes
def logins(n):
    return {"nodes": [{"login": x} for x in state["assignees"].get(str(n), [])]}
def issue(n, title):
    return {"id": "I%d" % n, "fieldValues": {"nodes": values(n)},
        "content": {"__typename": "Issue", "number": n, "title": title, "state": "OPEN",
                    "url": "https://github.com/o/r/issues/%d" % n, "parent": None}}
def out(obj):
    print(json.dumps(obj))
if "--paginate" in argv and "/fields" in q:
    fields = [{"id": 9001, "name": "Status", "options": [{"id": "S1", "name": {"raw": "進行中"}}]},
              {"id": 9002, "name": "種別", "options": [{"id": "K1", "name": {"raw": "task"}}]}]
    if not os.path.exists(os.path.join(here, "no-order")):
        fields.append({"id": 9003, "name": "着手順"})
    out(fields)
elif argv[:2] == ["api", "-X"]:
    method, path = argv[2], argv[3]
    body = json.loads(sys.stdin.read()) if "--input" in argv else None
    m = re.fullmatch(r"repos/o/r/issues/(\d+)(/assignees)?", path)
    if method == "GET" and path == "user":
        out({"login": "me"})
    elif method == "GET" and path.startswith("repos/o/r/assignees/"):
        if path.endswith("example-nobody"):
            sys.exit("HTTP 404: Not Found")
    elif method in ("PATCH", "POST") and m:
        n = m.group(1)
        log("%s %s %s" % (method, path, json.dumps(body, ensure_ascii=False)))
        if method == "PATCH":
            state["assignees"][n] = list(body["assignees"])
        else:
            state["assignees"][n] = state["assignees"].get(n, []) + [x for x in body["assignees"] if x not in state["assignees"].get(n, [])]
        save()
        out({"assignees": [{"login": x} for x in state["assignees"][n]]})
    elif method == "GET" and "/projectsV2/7/items?q=" in path:
        n = int(re.search(r"%23(\d+)", path).group(1))
        out([{"id": 1000 + n, "content": {"number": n, "repository_url": "https://api.github.com/repos/o/r"}}])
    elif method == "PATCH" and "/projectsV2/7/items/" in path:
        log("PATCH %s %s" % (path, json.dumps(body)))
        n = int(path.rsplit("/", 1)[1]) - 1000
        for f in body["fields"]:
            if f["id"] == 9003:
                state["order"][str(n)] = float(f["value"])
        save()
        out({"id": 1000 + n})
    else:
        sys.exit("unhandled fake gh REST: " + q[:200])
elif "repositoryOwner" in q:
    out({"data": {"repositoryOwner": {"__typename": "Organization"}}})
elif "issue(number:$number)" in q:
    n = int(next(a for a in argv if a.startswith("number=")).split("=")[1])
    out({"data": {"repository": {"issue": {"title": "task %d" % n, "body": "", "state": "OPEN", "parent": None,
        "assignees": logins(n), "blockedBy": {"totalCount": 0, "nodes": []},
        "projectItems": {"nodes": [{"id": "I%d" % n, "project": {"number": 7}, "fieldValues": {"nodes": values(n)}}]}}}}})
elif "pullRequests(states: OPEN" in q:
    repo = {"open": {"totalCount": 0, "nodes": []}, "merged": {"nodes": []}}
    for i, n in re.findall(r"a(\d+): issue\(number: (\d+)\)", q):
        repo["a" + i] = {"number": int(n), "assignees": logins(n)}
    out({"data": {"viewer": {"login": "me"}, "repository": repo}})
elif "items(first:" in q:
    log("ITEMS")
    out({"data": {"repository": {"projectV2": {"items": {"pageInfo": {"hasNextPage": False, "endCursor": None},
                                                         "nodes": [issue(12, "甲の作業"), issue(13, "乙の作業")]}}}}})
elif re.search(r"\bi0:", q):
    nums = re.findall(r"issue\(number:\s*(\d+)\)", q)
    out({"data": {"i%d" % k: {"issue": {"number": int(n), "body": "", "blockedBy": {"totalCount": 0, "nodes": []},
          "closedByPullRequestsReferences": {"nodes": []}, "assignees": logins(n)}} for k, n in enumerate(nums)}})
else:
    sys.exit("unhandled fake gh: " + q[:200])
FAKEGH
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' > "$1/fake/orca"
  chmod +x "$1/fake/gh" "$1/fake/orca"
}
env14() { env -i PATH="$1/fake:$BASE_PATH" HOME="$1/home" CLAUDE_PLUGIN_ROOT="$2" "${@:3}"; }
task14() { ( cd "$1/repo" && env14 "$1" "$2" "$2/bin/hirai-task" "${@:3}" ); }
hook14() { # hook14 <土台> <プラグイン> <command> [stdout] → out
  out="$(python3 -c 'import json,sys;print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]},"tool_response":{"stdout":sys.argv[3]},"cwd":sys.argv[2]}))' "$3" "$1/repo" "${4:-ok}" \
    | env14 "$1" "$2" bash "$2/hooks/coordinator-load.sh" 2>"$1/err")"
}
has14() { # has14 <table|line>: out の systemMessage と additionalContext の両方に、表（作業中の詳細つき）か全体のサマリー（wave の表を含む）だけが入る
  printf '%s' "$out" | python3 -I -c '
import json,sys
d=json.load(sys.stdin)
for v in (d["systemMessage"], d["hookSpecificOutput"]["additionalContext"]):
    assert "全体 " in v, v
    assert ("作業中の詳細" in v) == (sys.argv[1] == "table"), v
' "$1" 2>/dev/null
}
check14() { # check14 <プラグイン> [r7] → 壊れている所を文字で返す（r7 を付けたときだけ、会話の始まりの背景の取り直しも見る）
  local plug="$1" s bad="" before rc
  s="$(mk)"; mk14 "$s" "$plug"
  task14 "$s" "$plug" load >"$s/load.out" 2>&1 || { printf '足場の load が失敗: %s' "$(cat "$s/load.out")"; return; }
  # 前の版が読んでいた手元の控え（load-assign.json）を植える: 読まれていれば、assign の表に planted-owner-x が出る
  printf '{"assign": {"12": {"owner": "planted-owner-x", "order": 1}}}' > "$s/repo/.git/hirai-task/load-assign.json"
  cp "$s/repo/.git/hirai-task/load-assign.json" "$s/planted.json"
  # assign: Assignees の置き換えと「着手順」の書き込みを 1 回ずつ送り、書いた直後に読み直した値と表を出す（手元の控えは使わない）
  task14 "$s" "$plug" assign 12 example-dev 3 >"$s/assign.out" 2>&1 && grep -q '全体 ' "$s/assign.out" || bad="$bad assign が表を出さない($(cat "$s/assign.out"));"
  [ "$(grep -c '^PATCH repos/o/r/issues/12 {"assignees": \["example-dev"\]}$' "$s/fake/log.txt")" = 1 ] || bad="$bad Assignees の置き換えが 1 回でない($(cat "$s/fake/log.txt"));"
  [ "$(grep -c '^PATCH orgs/o/projectsV2/7/items/1012 ' "$s/fake/log.txt")" = 1 ] || bad="$bad 着手順の書き込みが 1 回でない($(cat "$s/fake/log.txt"));"
  grep -q 'Assignees=example-dev' "$s/assign.out" && grep -q '着手順=3' "$s/assign.out" || bad="$bad 読み直した Assignees と着手順を出さない($(cat "$s/assign.out"));"
  cmp -s "$s/planted.json" "$s/repo/.git/hirai-task/load-assign.json" || bad="$bad 手元の控え（load-assign.json）を書き換えた;"
  grep -q 'planted-owner-x' "$s/assign.out" && bad="$bad 手元の控えの名前が assign の表に出た;"
  # 書いた直後の読み直した値と重ねが、担当の表に入る（assign のあと、gh を叩かない --cached の表に自分の行が出る）
  task14 "$s" "$plug" load --cached --json >"$s/cached.out" 2>&1  # --json は前回の表の印を進めない（hook の検査を乱さない）
  grep -q 'example-dev' "$s/cached.out" || bad="$bad assign のあとの load --cached の表に、重ねた担当 example-dev が出ない($(head -c 300 "$s/cached.out"));"
  hook14 "$s" "$plug" "hirai-task assign 12 example-dev 3"; has14 table || bad="$bad assign のあとの hook に表が無い(out=$out);"
  : > "$s/fake/log.txt"; touch "$s/fake/no-order"
  task14 "$s" "$plug" assign 12 example-dev 3 >"$s/assign2.out" 2>&1; rc=$?
  { [ "$rc" = 2 ] && ! grep -q '^P' "$s/fake/log.txt"; } || bad="$bad 着手順の無い Project で順を渡したのに exit 2 でない・書いた(rc=$rc log=$(cat "$s/fake/log.txt"));"
  rm -f "$s/fake/no-order"
  task14 "$s" "$plug" assign 12 --clear >"$s/assign3.out" 2>&1; rc=$?
  { [ "$rc" = 2 ] && grep -q 'gh issue edit 12 --remove-assignee' "$s/assign3.out"; } || bad="$bad --clear が exit 2 で案内しない(rc=$rc $(cat "$s/assign3.out"));"
  hook14 "$s" "$plug" "hirai-task start 13"; has14 line || bad="$bad 動いていないとき全体のサマリーが出ない(out=$out);"
  task14 "$s" "$plug" assign 13 example-dev >/dev/null 2>&1; task14 "$s" "$plug" load >/dev/null 2>&1
  hook14 "$s" "$plug" "orca orchestration check --wait > .tmp/c.json" ""
  has14 table && printf '%s' "$out" | grep -q '担当からの知らせ' || bad="$bad 出力に id の無い知らせで表が出ない(out=$out);"
  hook14 "$s" "$plug" "orca orchestration check" "ok"
  printf '%s' "$out" | grep -q 'load --changed' && ! printf '%s' "$out" | grep -q systemMessage || bad="$bad 動いていない知らせで案内の 1 行でない(out=$out);"
  hook14 "$s" "$plug" "orca orchestration check --json" '{"messages": []}'; [ -z "$out" ] || bad="$bad 知らせ 0 件で出た(out=$out);"
  hook14 "$s" "$plug" "grep -n \"orca orchestration check\" README.md" "x"; [ -z "$out" ] || bad="$bad 引用の中の check で出た;"
  [ "${2:-}" = r7 ] || { printf '%s' "$bad"; return; }
  # 会話の始まり: 板の控えが 70 分前なら、2 本同時に開いても背景の取り直しは 1 回で、古さの行に「背景で取り直しています」が出る
  task14 "$s" "$plug" load >/dev/null 2>&1
  python3 -I -c 'import json,sys
for f in sys.argv[1:]:
    d = json.load(open(f)); d["fetched_epoch"] -= 70 * 60; json.dump(d, open(f, "w"))' "$s/repo/.git/hirai-task/gh-board-cache.json" "$s/repo/.git/hirai-task/gh-load-prs.json"
  : > "$s/fake/log.txt"
  for i in 1 2; do
    ( printf '{"hook_event_name":"SessionStart","source":"startup"}' | ( cd "$s/repo" && env -i PATH="$s/fake:$BASE_PATH" HOME="$s/home" HARNESS_UPDATE_CHECK=off CLAUDE_PLUGIN_ROOT="$plug" CLAUDE_PROJECT_DIR="$s/repo" bash "$plug/hooks/session-start.sh" ) > "$s/start$i.out" 2>/dev/null ) &
  done
  wait
  for _ in $(seq 75); do  # 取り直しの子が板を引き終え、鍵が空くまで 0.2 秒おきに最大 15 秒待つ
    if [ "$(grep -c '^ITEMS$' "$s/fake/log.txt")" -ge 1 ] && python3 -I -c 'import fcntl,sys
h=open(sys.argv[1],"a+")
try: fcntl.flock(h,fcntl.LOCK_EX|fcntl.LOCK_NB)
except OSError: sys.exit(1)' "$s/repo/.git/hirai-task/load-refetch.lock" 2>/dev/null; then break; fi
    sleep 0.2
  done
  [ "$(grep -c '^ITEMS$' "$s/fake/log.txt")" = 1 ] || bad="$bad 板の控えが古い会話を 2 本同時に開いて、取り直しが 1 回でない($(grep -c '^ITEMS$' "$s/fake/log.txt") 回);"
  cat "$s/start1.out" "$s/start2.out" | grep -q '背景で取り直しています' || bad="$bad 古さの行に「背景で取り直しています」が出ない;"
  printf '%s' "$bad"
}
case_14() {
  local d bad
  bad="$(check14 "$ROOT" r7)"
  [ -z "$bad" ] || { fail 14 "コマンドが表を出したあとの hook" "$bad"; return; }
  # 壊した写し: hook がコマンドと同じ印を使う形に戻すと FAIL する
  d="$(mk)"; cp -R "$ROOT/bin" "$ROOT/hooks" "$ROOT/scripts" "$d/"
  sed 's/"load-hook.json"/"load-last.json"/' "$ROOT/scripts/hirai_hook_table.py" > "$d/scripts/hirai_hook_table.py"
  cmp -s "$ROOT/scripts/hirai_hook_table.py" "$d/scripts/hirai_hook_table.py" && { fail 14 "壊した写しを作れた" "sed が当たらない"; return; }
  [ -n "$(check14 "$d")" ] || { fail 14 "壊した写しで検査が FAIL する" "壊したのに通った"; return; }
  pass 14 "assign が表を出したあとも hook は表を出し、動いていなければ全体のサマリー、知らせはコマンドで当てる（0 件は黙る。印をコマンドと共有すると FAIL）"
}

for n in ${SMOKE_CASES:-1 2 3 4 5 6 7 8 9 10 11 12 13 14 15}; do "case_$n"; done
[ "$FAILED" -eq 0 ] && echo "ALL PASS" || { echo "FAILED"; exit 1; }
