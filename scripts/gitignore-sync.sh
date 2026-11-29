#!/usr/bin/env bash
# gitignore-sync.sh [--check] [--installed-only] | --untrack
# ハーネス（と同梱の道具）がリポの中に作る「各自の控え・秘密」を、toplevel の .gitignore に無い行だけ足す。
# /tkm-harness:init の手順 7・/update の手順 4・/onboard の手順 3b が打つ（/onboard の調べは --check）。打つ場所はハーネスの root（$PWD）。
#   --check          : 何も書かない。足りない行を `missing <行>` で出す
#   --installed-only : $PWD/.claude にこのリポ向けの導入が無ければ何もしない（全プロジェクト共通だけの人のリポに書かない）
#   --untrack        : 追跡中で .gitignore が実際に無視するファイルを追跡から外す（手元のファイルは残る）。承認を取ってから打つ
# 出力: `added <行>`・`missing <行>`・`kept <行>`（打ち消しがあるので足さない）・`ok …`・`skip …`・`warn …`・
#       追跡中のものは `tracked <path>` と外し方（このスクリプトは --untrack を打たれたときだけ外す）。
# 既存の行は変えない・消さない（末尾に足すだけ）。
# 無視しないもの（追跡する前提）: skills-lock.json・.claude/rules-archive/・.serena/project.yml
set -u

HEADER='# tkm-harness: 各自の控えと秘密（git に入れない）'
TRACKED_MAX=20
# どの行も全部の深さに効かせる（`**/` はパッケージ〔自分の .claude を持つサブディレクトリ〕の下のため。`/` を途中に持たない行はもともと効く）。
IGNORE_LINES=(
  '**/.claude/state/'
  '**/.claude/settings.local.json'
  '**/.claude/worktrees/'
  '**/.claude/*.bak'
  '**/docs/rules-reference/*.bak'
  '.tmp/'
  '**/.serena/cache/'
  '**/.serena/project.local.yml'
  '.env*.local'
)

usage() { echo "usage: gitignore-sync.sh [--check] [--installed-only] | --untrack" >&2; exit 2; }
check=0; installed_only=0; untrack=0
for a in "$@"; do
  case "$a" in
    --check) check=1 ;;
    --installed-only) installed_only=1 ;;
    --untrack) untrack=1 ;;
    *) usage ;;
  esac
done
[ "$untrack" = 0 ] || [ "$#" -eq 1 ] || usage

# is_installed -> $PWD/.claude にこのリポ向けの導入があれば 0
is_installed() {
  local enabled='"tkm-harness@[^"]*"[[:space:]]*:[[:space:]]*true'
  [ -e .claude/statusline.sh ] || [ -e .claude/mode.yml ] || [ -e .claude/rules/core.md ] || [ -e .claude/rules/_meta.md ] \
    || grep -qE "TKM_HARNESS_|$enabled" .claude/settings.json 2>/dev/null \
    || grep -qE "$enabled" .claude/settings.local.json 2>/dev/null
}
if [ "$installed_only" = 1 ] && ! is_installed; then echo "skip .gitignore（このリポには入れていない）"; exit 0; fi

top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
[ -n "$top" ] || { echo "skip .gitignore（git のリポではない）"; exit 0; }
home=""
[ -z "${HOME:-}" ] || home="$(CDPATH= builtin cd -- "$HOME" >/dev/null 2>&1 && builtin pwd -P)"
[ -n "$home" ] || { echo "skip .gitignore（ホームが分からない）"; exit 0; }
case "${home%/}/" in "${top%/}"/*) echo "skip .gitignore（git の toplevel がホームかその上）"; exit 0 ;; esac
file="$top/.gitignore"
# git は symlink の .gitignore を読まない。書くと symlink の先（リポの外かもしれない）が変わる。
if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; then echo "skip .gitignore（symlink・普通のファイルでない）"; exit 0; fi

# pattern_key <行> -> _KEY（比べる形）・_ANY（全部の深さに効くなら 1）・_DIR（ディレクトリだけに効くなら 1）
pattern_key() {
  _KEY="$1"; _ANY=0; _DIR=0
  case "$_KEY" in
    '**/'*) _KEY="${_KEY#\*\*/}"; _ANY=1 ;;
    /*) _KEY="${_KEY#/}" ;;
    *) case "${_KEY%/}" in */*) ;; *) _ANY=1 ;; esac ;;
  esac
  case "$_KEY" in */) _KEY="${_KEY%/}"; _DIR=1 ;; esac
}

# is_listed <足す行> -> 同じ意味の行が在れば 0。打ち消し（その行か、その中の何かを残す行）が在れば 0 で _NEGATION に入れる。
# root だけに効く行は数えない（パッケージの下が無視されないまま残るため）。
is_listed() {
  local line key dir first=1 negation=""
  _NEGATION=""
  [ -f "$file" ] || return 1
  pattern_key "$1"; key="$_KEY"; dir="$_DIR"
  while IFS= read -r line || [ -n "$line" ]; do
    [ "$first" = 0 ] || { line="${line#$'\xEF\xBB\xBF'}"; first=0; }
    line="${line%$'\r'}"; line="${line%"${line##*[! ]}"}"   # git が落とすのは行末の空白だけ（タブは残る）
    case "$line" in
      ''|'#'*) ;;
      '!'*) pattern_key "${line#!}"; case "$_KEY" in "$key"|"$key"/*) negation="$line" ;; esac ;;
      *) pattern_key "$line"
         [ "$_KEY" = "$key" ] && [ "$_ANY" = 1 ] && { [ "$_DIR" = 0 ] || [ "$dir" = 1 ]; } && return 0 ;;
    esac
  done < "$file"
  [ -n "$negation" ] || return 1
  _NEGATION="$negation"
}

# spec_of <足す行> -> その行が覆う範囲の pathspec
spec_of() {
  pattern_key "$1"
  if [ "$_DIR" = 1 ]; then printf ':(top,glob)**/%s/**' "$_KEY"; else printf ':(top,glob)**/%s' "$_KEY"; fi
}
specs=()
for l in "${IGNORE_LINES[@]}"; do specs+=("$(spec_of "$l")"); done

# ignored_tracked -> 追跡中で、.gitignore が実際に無視する path（NUL 区切り）。打ち消しと入れ子の .gitignore は git が判定する。
# 各自のグローバルの除外は、ほかの clone に効かないので数えない。
ignored_tracked() {
  git -C "$top" ls-files -z -- "${specs[@]}" | git -C "$top" -c core.excludesFile=/dev/null check-ignore --no-index -z --stdin
}

if [ "$untrack" = 1 ]; then
  list="$(ignored_tracked | tr '\0' '\n')"
  [ -n "$list" ] || { echo "ok 追跡から外すものは無い"; exit 0; }
  # path は文字どおりに渡す（名前の `*` を広げない）
  ignored_tracked | xargs -0 git --literal-pathspecs -C "$top" rm --cached -q -- \
    || { echo "gitignore-sync: 追跡から外せなかった" >&2; exit 1; }
  printf '%s\n' "$list" | sed 's/^/untracked /'
  exit 0
fi

missing=(); failed=0
for l in "${IGNORE_LINES[@]}"; do
  if ! is_listed "$l"; then missing+=("$l")
  elif [ -n "$_NEGATION" ]; then echo "kept ${l}（${_NEGATION} があるので足さない）"; fi
done

pending=()   # まだ .gitignore に無い行（--check と、書けなかったとき）
if [ "${#missing[@]}" -eq 0 ]; then
  echo "ok .gitignore（足す行は無い）"
elif [ "$check" = 1 ]; then
  pending=("${missing[@]}")
  printf 'missing %s\n' "${missing[@]}"
elif {
    [ ! -s "$file" ] || [ -z "$(tail -c 1 "$file")" ] || printf '\n'
    grep -qF -- "$HEADER" "$file" 2>/dev/null || printf '%s\n' "$HEADER"
    printf '%s\n' "${missing[@]}"
  } >> "$file"; then
  printf 'added %s\n' "${missing[@]}"
else
  echo "gitignore-sync: $file に書けない" >&2; failed=1
  pending=("${missing[@]}")
  printf 'missing %s\n' "${missing[@]}"
fi

# .env は足さない（追跡する流儀がある）。無視も追跡もされていなければ知らせるだけ。
if [ -f "$top/.env" ] && [ -z "$(git -C "$top" ls-files -- .env)" ] \
  && ! git -C "$top" -c core.excludesFile=/dev/null check-ignore -q --no-index .env; then
  echo "warn .env が無視されていない（秘密の値なら .gitignore に足す）"
fi

# すでに追跡されているものは .gitignore では外れない。知らせるだけで、外さない。
# まだ無い行の範囲は、足せば無視されるものとしてそのまま数える。
tracked_list() {
  local l p=()
  if [ "${#pending[@]}" -gt 0 ]; then
    for l in "${pending[@]}"; do p+=("$(spec_of "$l")"); done
    git -C "$top" ls-files -z -- "${p[@]}"
  fi
  ignored_tracked
}
count=0
while IFS= read -r -d '' f; do
  count=$((count + 1))
  [ "$count" -gt "$TRACKED_MAX" ] || printf 'tracked %s\n' "$f"
done < <(tracked_list | sort -z -u)
if [ "$count" -gt 0 ]; then
  [ "$count" -le "$TRACKED_MAX" ] || echo "tracked ほか $((count - TRACKED_MAX)) 件"
  self="$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && builtin pwd -P)/$(basename "${BASH_SOURCE[0]}")"
  printf '外し方（承認を取ってから。%s 件。手元のファイルは残る）: bash %q --untrack\n' "$count" "$self"
fi
exit "$failed"
