#!/usr/bin/env bash
# gitignore-sync.sh [--check] [--installed-only]
# ハーネス（と同梱の道具）がリポの中に作る「各自の控え・秘密」を、toplevel の .gitignore に無い行だけ足す。
# /tkm-harness:init の手順 7・/update の手順 4 が打ち、/onboard は --check で確かめる。打つ場所はハーネスの root（$PWD）。
#   --check          : 何も書かない。足りない行を `missing <行>` で出す
#   --installed-only : $PWD/.claude にこのリポ向けの導入が無ければ何もしない（全プロジェクト共通だけの人のリポに書かない）
# 出力: `added <行>`・`missing <行>`・`ok …`・`skip …`・追跡中のものは `tracked <path>` と外すコマンド（打たない。承認を取る人が打つ）。
# 既存の行は変えない・消さない（末尾に足すだけ）。`!` の打ち消しがある行は足さない。
# 無視しないもの（追跡する前提）: skills-lock.json・.claude/rules-archive/・.serena/project.yml
set -u

HEADER='# tkm-harness: 各自の控えと秘密（git に入れない）'
TRACKED_MAX=20
# `**/` はパッケージ（自分の .claude を持つサブディレクトリ）の下にも効かせるため。`/` を途中に持たない行はもともと全部の深さに効く。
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

check=0; installed_only=0
for a in "$@"; do
  case "$a" in
    --check) check=1 ;;
    --installed-only) installed_only=1 ;;
    *) echo "usage: gitignore-sync.sh [--check] [--installed-only]" >&2; exit 2 ;;
  esac
done

if [ "$installed_only" = 1 ] && [ ! -d .claude/rules ] && [ ! -e .claude/statusline.sh ] && [ ! -e .claude/mode.yml ] \
  && ! grep -qE 'TKM_HARNESS_|tkm-harness@' .claude/settings.json 2>/dev/null; then
  echo "skip .gitignore（このリポには入れていない）"; exit 0
fi

top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
[ -n "$top" ] || { echo "skip .gitignore（git のリポではない）"; exit 0; }
home="$(CDPATH= builtin cd -- "${HOME:-/nonexistent}" >/dev/null 2>&1 && builtin pwd -P)" || home=""
case "$home/" in "${top%/}"/*) echo "skip .gitignore（git の toplevel がホームかその上）"; exit 0 ;; esac
prefix="$(git rev-parse --show-prefix 2>/dev/null)"   # toplevel で打てば空
file="$top/.gitignore"

# pattern_key <行> -> _KEY（比べる形）と _ANY（1 なら全部の深さに効く）
pattern_key() {
  _KEY="$1"; _ANY=0
  case "$_KEY" in
    '**/'*) _KEY="${_KEY#\*\*/}"; _ANY=1 ;;
    /*) _KEY="${_KEY#/}" ;;
    *) case "${_KEY%/}" in */*) ;; *) _ANY=1 ;; esac ;;
  esac
  _KEY="${_KEY%/}"
}

# is_listed <足す行> -> 同じ意味の行（か打ち消し）が .gitignore に在れば 0。toplevel だけに効く行は、toplevel で打ったときだけ数える。
is_listed() {
  local line key
  [ -f "$file" ] || return 1
  pattern_key "$1"; key="$_KEY"
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%"${line##*[![:space:]]}"}"
    case "$line" in ''|'#'*) continue ;; '!'*) pattern_key "${line#!}"; [ "$_KEY" = "$key" ] && return 0; continue ;; esac
    pattern_key "$line"
    [ "$_KEY" = "$key" ] && { [ "$_ANY" = 1 ] || [ -z "$prefix" ]; } && return 0
  done < "$file"
  return 1
}

missing=()
for l in "${IGNORE_LINES[@]}"; do is_listed "$l" || missing+=("$l"); done

if [ "${#missing[@]}" -eq 0 ]; then
  echo "ok .gitignore（足す行は無い）"
elif [ "$check" = 1 ]; then
  printf 'missing %s\n' "${missing[@]}"
else
  {
    [ ! -s "$file" ] || [ -z "$(tail -c 1 "$file")" ] || printf '\n'
    grep -qF -- "$HEADER" "$file" 2>/dev/null || printf '%s\n' "$HEADER"
    printf '%s\n' "${missing[@]}"
  } >> "$file" || { echo "gitignore-sync: $file に書けない" >&2; exit 1; }
  printf 'added %s\n' "${missing[@]}"
fi

# すでに追跡されているものは .gitignore では外れない。知らせるだけで、外さない。
specs=(); count=0
for l in "${IGNORE_LINES[@]}"; do
  pattern_key "$l"
  case "$l" in */) spec=":(top,glob)**/$_KEY/**" ;; *) spec=":(top,glob)**/$_KEY" ;; esac
  found="$(git -C "$top" -c core.quotepath=false ls-files -- "$spec")"
  [ -n "$found" ] || continue
  specs+=("'$spec'")
  while IFS= read -r f; do
    count=$((count + 1))
    [ "$count" -gt "$TRACKED_MAX" ] || printf 'tracked %s\n' "$f"
  done <<< "$found"
done
[ "$count" -gt 0 ] || exit 0
[ "$count" -le "$TRACKED_MAX" ] || echo "tracked ほか $((count - TRACKED_MAX)) 件"
echo "外すコマンド（承認を取ってから。手元のファイルは残る）: git -C '$top' rm -r --cached -- ${specs[*]}"
