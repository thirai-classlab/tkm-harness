#!/usr/bin/env bash
# Orca の作業ツリーの会話かの判定と、移るときの補足の文。source して使う（hooks/worktree-guard.sh・scripts/orca-context.sh・scripts/orca-onboard.sh が同じ関数を呼ぶ）。
# source 元の shell flags を汚さないよう、file-top に set を書かない。

# in_orca_wt <top> -> rc 0 なら Orca の worktree の会話。
# 環境変数 ORCA_WORKTREE_ID があり、<top> の --git-dir と --git-common-dir が違い（= リンクされた worktree）、
# ORCA_WORKTREE_ID が path を含むなら、その path の --git-common-dir が同じで、<top> が path そのもの（-ef）か
# /.claude/worktrees/ の下（その worktree が作った入れ子の worktree）であること。
in_orca_wt() {
  local top="$1" gd gc wc idpath
  [ -n "${ORCA_WORKTREE_ID:-}" ] || return 1
  gd="$(git -C "$top" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  gc="$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [ -n "$gd" ] && [ -n "$gc" ] && [ "$gd" != "$gc" ] || return 1
  idpath="${ORCA_WORKTREE_ID##*::}"
  case "$idpath" in
    /*)
      [ -d "$idpath" ] || return 1
      wc="$(git -C "$idpath" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
      [ -n "$wc" ] && [ "$wc" -ef "$gc" ] || return 1
      [ "$top" -ef "$idpath" ] && return 0
      case "$top" in */.claude/worktrees/*) return 0 ;; esac
      return 1 ;;
  esac
  return 0
}

# orca_howto -> Orca の作業ツリーへ移るときの補足（guard の拒否の文と開始時の文が同じものを出す）
orca_howto() {
  printf 'やりかけの変更は先に自分の端末で commit してから worktree を作る。'
  printf '別のリポも Orca の作業ツリーで（orca worktree create --repo path:<登録の path> --name <名前>。登録の path は orca repo list。cd では別のリポの作業ツリーへ追えない。Orca に登録していないリポは orca repo add --path <dir> で登録する）。'
  command -v orca >/dev/null 2>&1 || printf 'orca が打てないときは、先に Orca を入れて（https://github.com/stablyai/orca）から作る。'
}
