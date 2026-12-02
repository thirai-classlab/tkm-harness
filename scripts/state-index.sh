#!/usr/bin/env bash
# /tkm-harness:state の索引（本体の作業ツリーの .claude/state/index.md）を扱う共通ライブラリ。source して使う（bash・zsh）。
#
# **索引は履歴だけを残す台帳**（テックリード 2026-12-01）。latest.md は save のたびに上書きされ、resume は前回の 1 本しか
# 読まないため、2 回前より前の「なぜ今こうなっているか・もう決めたことか・前にも詰まったか・何が残ったか」が分からなかった。
# save のたびに 1 回分を末尾へ足す。並びは古い順（末尾がいちばん新しい）・追記のみで、既存の行は書き換えない。
# resume は latest.md に加えて末尾の HARNESS_STATE_INDEX_TAIL 回分を読む。それより前は grep で引く。
#
# 1 回分 = 見出し「## YYYY-MM-DD HH:MM <作業ツリーの名前>」（ここで付ける）+ 本文（呼び出し元が標準入力で渡す）。
# 本文の中身（したこと・決めたこと / 学び / 成果物）と書き方の決まりは commands/state.md の save の手順にある。
#
# **置き場は本体の作業ツリーの 1 本**（テックリード 2026-12-01）。作業ツリー（Orca の担当）で save しても、索引は本体の
# 作業ツリー（git rev-parse --git-common-dir の親）の同じ位置（ふつうは <本体>/.claude/state/index.md）に足す。作業ツリーを
# 消しても経緯が残り、どの作業ツリーの resume も同じ 1 本を読む。latest.md と退避の控えは今のまま作業ツリーに置く。
# 並行の担当が同時に足しても行が混ざらないよう、1 回分は一時の file から cat の 1 回の >> で書き（上限
# HARNESS_STATE_INDEX_MAX_BYTES で 1 回の書き込みに収める）、頭書きは一時の file を ln で置いて 1 つだけにする。
#
# 本文に鍵の形（ghp_・github_pat_・xox・AKIA・sk- など）があれば 1 バイトも書かずに止める（rc 2）。索引は消さない
# 台帳なので、一度入った秘密は残り続ける。止めるときも値は出さず、形の名前と本文の行の番号だけを言う。
#
# file-top に set -e / set -o pipefail を書かない。source 元の shell flags を汚染し、
# パイプ先の早期終了で呼び出し元ごと落ちる事故を防ぐため。Claude Code の Bash ツール（zsh）からも source されるので、
# zsh で特別な意味を持つ名前（path・status など）を変数に使わない。grep・cat は command で呼ぶ（利用者の shell の関数・alias
# 〔grep を ugrep で包む・cat を bat にする〕を通さない。-n の出力の形が変わると行の番号を取り違える）。

# resume が読む回数。3 にした根拠:
#   - 困りごとは「2 回前より前が分からない」だった。末尾の 1 回分は latest.md と同じ save なので、3 回分で 2 回前・3 回前まで届く
#   - 1 回分は見本で 5〜10 行。3 回分で 30 行ほどに収まり、latest.md（上限 120 行）と合わせても再開で読む量をほとんど増やさない
#   - それより前は読まずに grep で引く（読む量は回数に比例して増えるが、grep で引く量は増えない）
HARNESS_STATE_INDEX_TAIL=3

# 1 回分の本文の上限（バイト）。3000 にした根拠:
#   - 1 回分は見本で 5〜10 行・1,000 バイトほど（日本語は 1 字 3 バイト）。3 倍の余裕がある
#   - 中身の長いもの（調査の生の結果など）は索引に書かずに置き場を指す決まり（テックリード 2026-12-01）を、ここで止めて守る
#   - 見出しと合わせて 4 KiB（cat の書き出しの単位の下限）に収まり、1 回分が 1 回の書き込みになる（同時に足しても行が混ざらない）
HARNESS_STATE_INDEX_MAX_BYTES=3000

# _harness_state_index_forms -> 鍵の形を「名前<TAB>拡張正規表現」で 1 行ずつ。
# 値の長さまで見て、語の一部（ghp_line・task-ledger・desk-）や形の説明（「ghp_ の形」）では止めない。
# 形を足したら tests/smoke.sh の r6_state_checks（state-secret）にも 1 つ足す。
_harness_state_index_forms() {
  printf '%s\t%s\n' \
    'GitHub の鍵（ghp_・gho_ など）' 'gh[pousr]_[A-Za-z0-9]{20,}' \
    'GitHub の鍵（github_pat_）' 'github_pat_[A-Za-z0-9_]{20,}' \
    'Slack の鍵（xox）' 'xox[abposr]-[A-Za-z0-9-]{10,}' \
    'AWS の鍵（AKIA・ASIA）' '(AKIA|ASIA)[0-9A-Z]{16}' \
    'API の鍵（sk-）' '(^|[^A-Za-z0-9_-])sk-[A-Za-z0-9_-]{20,}' \
    'Google の鍵（AIza）' 'AIza[0-9A-Za-z_-]{35}' \
    '秘密鍵（BEGIN … PRIVATE KEY）' '-----BEGIN [A-Z ]*PRIVATE KEY-----'
}

# _harness_state_index_secret -> 標準入力に鍵の形があれば「<形の名前>（<n> 行目）」を形ごとに 1 行 stdout・rc 0。
# 無ければ何も出さず rc 1。値は出さない。バイトで見る（LC_ALL=C。日本語の文字が [A-Za-z] に紛れない）。
# grep が動かない（exit 2 以上）ときは「<形の名前>（検査できない）」を出して rc 0（書かない側に倒す）。
_harness_state_index_secret() {
  local text name re hit found=1
  text="$(command cat)"
  while IFS=$'\t' read -r name re; do
    [ -n "$re" ] || continue
    hit="$(printf '%s\n' "$text" | LC_ALL=C command grep -nE -e "$re")"
    case $? in
      0) printf '%s（%s 行目）\n' "$name" "$(printf '%s\n' "$hit" | head -n 1 | cut -d: -f1)"; found=0 ;;
      1) ;;
      *) printf '%s（検査できない）\n' "$name"; found=0 ;;
    esac
  done <<EOF
$(_harness_state_index_forms)
EOF
  return "$found"
}

# _harness_state_index_near <dir> -> dir か、在る中でいちばん近い祖先の実体の path を _HSI_NEAR に、足りない分（/a/b）を
# _HSI_SUF に入れる。引けなければ rc 1。値を変数で返すので $( ) の中で呼ばない（サブシェルの変数は戻らない）。
_harness_state_index_near() {
  local e="${1%/}"
  _HSI_NEAR=""; _HSI_SUF=""
  [ -n "$e" ] || return 1
  while [ ! -d "$e" ]; do
    case "$e" in */*) _HSI_SUF="/${e##*/}$_HSI_SUF"; e="${e%/*}"; [ -n "$e" ] || e=/ ;; *) return 1 ;; esac
  done
  _HSI_NEAR="$(CDPATH= builtin cd -- "$e" >/dev/null 2>&1 && builtin pwd -P)"
  [ -n "$_HSI_NEAR" ]
}

# harness_state_index_dir <控えの dir> -> 索引を置く dir を stdout。常に rc 0。
#   控えの dir が git の作業ツリーの中なら、本体の作業ツリー（git rev-parse --git-common-dir の親）の同じ位置
#   （<作業ツリー>/.claude/state → <本体>/.claude/state・<作業ツリー>/pkg/.claude/state → <本体>/pkg/.claude/state）。
#   本体の中ならそのまま。git でない・本体が引けない（共有の git の dir が .git でない・本体の dir が無い）ときは控えの dir のまま。
harness_state_index_dir() {
  local e top common main suf
  _harness_state_index_near "${1:-}" || { printf '%s' "${1:-}"; return 0; }
  e="$_HSI_NEAR"; suf="$_HSI_SUF"
  top="$(CDPATH= builtin cd -- "$e" >/dev/null 2>&1 && command git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$top" ] && top="$(CDPATH= builtin cd -- "$top" >/dev/null 2>&1 && builtin pwd -P)"
  # --git-common-dir は本体では相対（.git・../.git）、作業ツリーでは絶対の path。その dir から引いて実体にする
  common="$(CDPATH= builtin cd -- "$e" >/dev/null 2>&1 && CDPATH= builtin cd -- "$(command git rev-parse --git-common-dir 2>/dev/null)" >/dev/null 2>&1 && builtin pwd -P)"
  main=""
  if [ -n "$top" ] && [ -n "$common" ] && [ "${common##*/}" = .git ]; then main="${common%/.git}"; fi
  case "$e/" in "$top"/*) ;; *) main="" ;; esac
  if [ -z "$main" ] || [ ! -d "$main" ]; then printf '%s' "$e$suf"; return 0; fi
  printf '%s' "$main${e#"$top"}$suf"
}

# harness_state_index_file <控えの dir> -> 索引の file の path（<harness_state_index_dir>/index.md）を stdout。常に rc 0。
harness_state_index_file() {
  printf '%s/index.md' "$(harness_state_index_dir "${1:-}")"
}

# _harness_state_index_name <控えの dir> -> 見出しに付ける作業ツリーの名前（branch。無ければ作業ツリーの dir の名前）。git でなければ空。
_harness_state_index_name() {
  local e b
  _harness_state_index_near "${1:-}" || return 0
  e="$_HSI_NEAR"
  b="$(CDPATH= builtin cd -- "$e" >/dev/null 2>&1 && command git symbolic-ref -q --short HEAD 2>/dev/null)"
  if [ -z "$b" ]; then
    b="$(CDPATH= builtin cd -- "$e" >/dev/null 2>&1 && command git rev-parse --show-toplevel 2>/dev/null)"
    b="${b##*/}"
  fi
  printf '%s' "$b"
}

# _harness_state_index_header -> 索引を新しく作るときの頭書き。見出しは # 1 つ（1 回分の ## と分け、末尾を読むときに数えない）。
_harness_state_index_header() {
  printf '%s\n' \
    '# 作業の索引' \
    '' \
    '/tkm-harness:state save が 1 回ごとに末尾へ足す台帳（古い順・追記のみ。既存の行は書き換えない）。' \
    '1 回分は「したこと・決めたこと」「学び」「成果物」。困ったとき（同じ失敗・経緯が分からない・前に決めたか分からない）は grep で引く。' \
    "例: grep -n 'terraform' index.md（行の上の ## がその回の日時）"
}

# harness_state_index_append <控えの dir> -> 標準入力の本文を 1 回分として索引（harness_state_index_file）の末尾へ足し、その path を stdout。
#   見出し「## YYYY-MM-DD HH:MM <作業ツリーの名前>」はここで付ける。索引が無ければ頭書きを付けて作り、dir が無ければ作る。
#   rc 0 足した / rc 2 書かずに止めた（dir の引数が無い・空の本文・見出しの行・上限を超える・鍵の形。理由は標準エラー）/ rc 1 書けない
#   1 回分は最後に cat の 1 回の >> で書く（検査で止まったときに半端な 1 回分を残さず、同時に足すほかの担当と行が混ざらない）。
harness_state_index_append() {
  local dir="${1:-}" f body heading_at hits name bytes tmp out=""
  if [ -z "$dir" ]; then
    echo 'state-index: 控えの dir を渡す（harness_state_index_append "$S"。本文は標準入力）' >&2
    return 2
  fi
  body="$(command cat)"
  if ! printf '%s' "$body" | LC_ALL=C command grep -q '[^[:space:]]'; then
    echo 'state-index: 本文が空。書かなかった（したこと・決めたこと／学び／成果物を渡す）' >&2
    return 2
  fi
  # 1 回分の境目は「## 」の行。本文に見出しがあると、末尾を読む回数がずれる（#2205 のような番号は見出しではない）
  heading_at="$(printf '%s\n' "$body" | LC_ALL=C command grep -nE '^#{1,6}([[:space:]]|$)' | head -n 1 | cut -d: -f1)"
  if [ -n "$heading_at" ]; then
    echo "state-index: 本文の ${heading_at} 行目が見出し（# で始まる）。書かなかった（1 回分の見出しはここで付ける。本文は「- 」の行と「成果物:」で書く）" >&2
    return 2
  fi
  bytes="$(printf '%s' "$body" | command wc -c | tr -cd '0-9')"
  if [ "${bytes:-0}" -gt "$HARNESS_STATE_INDEX_MAX_BYTES" ]; then
    echo "state-index: 本文が ${bytes} バイトで、上限 ${HARNESS_STATE_INDEX_MAX_BYTES} バイトを超える。書かなかった（長い中身は file に置いて、索引からはその置き場を指す）" >&2
    return 2
  fi
  if hits="$(printf '%s\n' "$body" | _harness_state_index_secret)"; then
    echo "state-index: 秘密の形の検査で止めた。索引に書かなかった（その値を消すか伏せて、足し直す）: $(printf '%s' "$hits" | tr '\n' ' ')" >&2
    return 2
  fi
  name="$(_harness_state_index_name "$dir")"
  dir="$(harness_state_index_dir "$dir")"
  f="$dir/index.md"
  mkdir -p "$dir" 2>/dev/null || { echo "state-index: ${dir} を作れない" >&2; return 1; }
  # 頭書きは、書き終えた一時の file を ln で置く（ln は在れば失敗するので、同時に作っても 1 つ・1 回分より前に置かれる）
  if [ ! -f "$f" ]; then
    tmp="$dir/.index.md.$$"
    _harness_state_index_header > "$tmp" 2>/dev/null && command ln "$tmp" "$f" 2>/dev/null
    command rm -f "$tmp"
  fi
  out=$'\n'"## $(date '+%Y-%m-%d %H:%M')${name:+ $name}"$'\n'"${body}"$'\n'
  # 1 回分を一時の file に書いてから cat で足す。shell の printf は行ごとに書き出す（bash は標準出力を行で区切って流す）ので、
  # そのまま >> すると同時に足すほかの担当と行が混ざる。cat は上限の内の 1 回分を 1 回の書き込みで足す（O_APPEND）
  tmp="$dir/.index.md.$$.entry"
  if ! { printf '%s' "$out" > "$tmp" && command cat "$tmp" >> "$f"; }; then
    command rm -f "$tmp"; echo "state-index: ${f} に書けない" >&2; return 1
  fi
  command rm -f "$tmp"
  printf '%s\n' "$f"
}

# harness_state_index_tail <控えの dir> [回数] -> 索引（harness_state_index_file）の末尾の 回数（既定 HARNESS_STATE_INDEX_TAIL）回分を、見出しごと古い順に stdout。
#   索引が無ければ何も出さず rc 0（索引が無いのは「まだ save していない」で、誤りではない）。dir の引数が無ければ rc 2。
harness_state_index_tail() {
  local f n="${2:-$HARNESS_STATE_INDEX_TAIL}"
  if [ -z "${1:-}" ]; then echo 'state-index: 控えの dir を渡す（harness_state_index_tail "$S" [回数]）' >&2; return 2; fi
  f="$(harness_state_index_file "$1")"
  case "$n" in ''|*[!0-9]*) n="$HARNESS_STATE_INDEX_TAIL" ;; esac
  [ -f "$f" ] || return 0
  # 1 度目に「## 」の数を数え、2 度目に末尾の n 個目から出す（頭書きは 0 個目なので出さない）
  awk -v n="$n" 'FNR == NR { if (/^## /) c++; next } /^## / { i++ } i > 0 && i > c - n { print }' "$f" "$f"
  return 0
}
