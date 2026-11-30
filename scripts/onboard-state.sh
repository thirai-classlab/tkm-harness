#!/usr/bin/env bash
# onboard-state.sh [--not-owner] — /tkm-harness:onboard の手順 0 の判定（版・導入済みか・block のリポの書き込み・写し）。
# 読むだけ（何も書かない）。調べる場所は打った dir。常に exit 0（使い方の誤りは 2）。
#   --not-owner : 導入済みのリポの「導入を受け持たない人」向け。持ち主の作業は名前だけを出し、書き換えの提案につながる行を出さない
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX 2>/dev/null
here="$(CDPATH= builtin cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && builtin pwd -P)"
owner=1
case "${1:-}" in
  '') ;;
  --not-owner) owner=0 ;;
  *) echo "usage: onboard-state.sh [--not-owner]" >&2; exit 2 ;;
esac
for lib in tasks-path.sh orca-worktree.sh update-check.sh; do
  . "$here/$lib" 2>/dev/null || { echo "未確認 判定の道具（scripts/${lib}）を読めない"; exit 0; }
done
top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""

# --- 版と、導入済みのリポか ---
report_repo() {
  python3 -I - "$HOME/.claude/plugins" "$top" <<'PY'
import json, os, re, subprocess, sys
plugins_dir, top = sys.argv[1], sys.argv[2]

def git(path, *args):
    try:
        return subprocess.run(["git", "-C", path, *args], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return None

def common(path):
    out = git(path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    return os.path.realpath(out.stdout.strip()) if out and out.returncode == 0 else ""

def number(version):
    return [int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(version).split("-", 1)[0])]

def version_line():
    here = common(top) if top else ""
    # この checkout と本体の checkout に効く行だけを比べる（ほかの作業ツリーに残った古い行は、ここの動きを変えない）
    places = {os.path.realpath(p) for p in (top, os.path.dirname(here) if os.path.basename(here) == ".git" else "") if p}
    with open(os.path.join(plugins_dir, "installed_plugins.json"), encoding="utf-8") as f:
        listing = json.load(f)["plugins"]
    mine, everywhere = [], []
    for key, rows in listing.items():
        name, _, market = key.partition("@")
        if name != "tkm-harness":
            continue
        for row in rows:
            entry = (number(row["version"]), row["version"], row["scope"], market)
            path = row.get("projectPath")
            if row["scope"] in ("user", "managed"):
                everywhere.append(entry)
            elif path and here and os.path.isdir(path) and common(path) == here \
                    and os.path.realpath(git(path, "rev-parse", "--show-toplevel").stdout.strip()) in places:
                mine.append(entry)
    rows = mine or everywhere
    if not rows:
        return "版 未確認: このリポに効く tkm-harness の行が無い"
    _, version, scope, market = min(rows)  # 古い行が 1 つでもあれば知らせる
    with open(os.path.join(plugins_dir, "marketplaces", market, "VERSION"), encoding="utf-8") as f:
        latest = f.readline().strip()
    if number(latest) > number(version):
        return ("版 古い %s → %s: 本体の checkout の端末で claude plugin marketplace update %s と "
                "claude plugin update tkm-harness@%s --scope %s を打ち、Claude Code を開き直す" % (version, latest, market, market, scope))
    return "版 最新 %s（入手先の手元の版は %s）" % (version, latest)

def is_imported():
    out = git(top, "show", "HEAD:.claude/settings.json") if top else None
    if not out or out.returncode != 0:
        return False
    try:
        data = json.loads(out.stdout)
        enabled = any(k.split("@", 1)[0] == "tkm-harness" and v is True for k, v in data["enabledPlugins"].items())
        return enabled and all(str(data["env"].get(k, "")).strip() for k in ("TKM_HARNESS_TASKS", "TKM_HARNESS_PROJECT"))
    except (ValueError, KeyError, TypeError, AttributeError):
        return False

try:
    print(version_line())
except (OSError, ValueError, KeyError, TypeError, AttributeError):
    print("版 未確認: installed_plugins.json か入手先の VERSION を読めない")
print("imported" if is_imported() else "not-imported")
PY
}
imported="not-imported"
if command -v python3 >/dev/null 2>&1 && out="$(report_repo 2>/dev/null)"; then
  printf '%s\n' "$out" | sed '$d'
  imported="${out##*$'\n'}"
else
  echo "版 未確認: python3 で調べられない"
fi

if [ "$owner" -eq 0 ]; then
  echo "あなた向け: 見るのは項目 1・2・7・10・12 と gh の scope（gh auth status に project が無ければ gh auth refresh -s project）・Orca の有無"
  echo "持ち主の作業（あなたは書かない）: 項目 3・4・5・6・8・9・11・13"
elif [ "$imported" = imported ]; then
  echo "導入 済: このリポは導入済み（git の .claude/settings.json）。利用者に「このリポの導入を受け持つ人ですか」を 1 回だけ聞く。受け持たないなら --not-owner を付けて打ち直す"
else
  echo "導入 まだ: git の .claude/settings.json に enabledPlugins の tkm-harness・TKM_HARNESS_TASKS・TKM_HARNESS_PROJECT がそろっていない"
fi

# --- block のリポ: 本体では書き始めない・Orca が無い ---
root="$(harness_root "$PWD")"
if [ -n "$top" ] && [ "$(harness_worktree "$root")" = block ]; then
  label="項目 9 残り（Orca が無い）"; [ "$owner" -eq 1 ] || label="Orca が無い"
  command -v orca >/dev/null 2>&1 \
    || echo "${label}: このリポは全員が Orca の作業ツリーで作業する。Orca を入れて（https://github.com/stablyai/orca）、orca worktree create --name <名前> で作業ツリーを作る"
  if [ "$owner" -eq 1 ] && ! in_orca_wt "$top"; then
    echo "書き込み ここでは始めない: このリポは worktree: block で、この会話は Orca の作業ツリーではない。このリポのファイルを書き換える手順（3・3b・4・7・7b・8）は、Orca の作業ツリー（origin の既定の branch から作る）で同じ手順を行う。install・disable・uninstall は本体で打ち、commit だけ Orca の作業ツリーで行う"
  fi
fi

[ "$owner" -eq 1 ] || exit 0

# --- 写し（tkm の写しでないものは判定に入れない） ---
for d in .claude "$HOME/.claude"; do
  [ "$d" = .claude ] || [ ! "$d" -ef .claude ] || continue
  shown="$d"; [ "$d" = .claude ] || shown="~/.claude"
  has_statusline=0; has_own=0
  for n in statusline.sh tasks-path.sh context-usage.sh; do
    [ -f "$d/$n" ] && harness_is_owned_copy "$d/$n" "$n" || continue
    has_own=1; [ "$n" != statusline.sh ] || has_statusline=1
  done
  for n in statusline.sh tasks-path.sh context-usage.sh; do
    if [ -f "$d/$n" ]; then
      if ! harness_is_owned_copy "$d/$n" "$n"; then echo "写し 対象外 $shown/${n}（tkm の写しではない）"
      elif cmp -s "$here/$n" "$d/$n"; then echo "写し 最新 $shown/$n"
      else echo "写し 違う $shown/$n"; fi
    elif [ "$has_own" -eq 1 ]; then
      if [ "$n" = context-usage.sh ] && [ "$has_statusline" -eq 1 ]; then echo "写し 無い $shown/${n}（/update が置く）"
      else echo "写し 無い $shown/${n}（/update は置かない。残りに数えない）"; fi
    fi
  done
done
exit 0
