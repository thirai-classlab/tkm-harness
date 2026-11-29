---
description: このリポを tkm-harness の GitHub Project の形で使いはじめる手順を、いまの状態を調べて「済 / 残り」で見せ、残りを上から順に進める。範囲の選び方（Orca は project）・2.x からの移行・env の設定・Project の立ち上げ・GitHub の画面の設定（On 5 本・Off 6 本・階層表示）・worktree: block・2.x の uninstall・画面下の表示・.gitignore まで。何度打っても、済んだものは飛ばす。
disable-model-invocation: true
---

# /onboard

**調べる → 表で見せる → 残りを上から 1 つずつ進める。** 何度打ってもよい（済は飛ばし、残りだけをやる）。Project を作る・commit する・設定を書くなど外向きの操作の前は、必ず承認を取る。**承認を求めるときは承認カード**（決めること・推奨 / 目的 / 位置 / 承認すると / しないと / 注意 / 詳しく）**を本文に示してから** `AskUserQuestion`（`承認する` / `承認しない` / `修正して提案し直す`）**を出す。型と記入例**: `docs/rules-reference/approval-template.md`（プロジェクトに無ければプラグイン同梱の同名ファイル。`AskUserQuestion` が使えないときの平文の出し方も同じファイル）。

利用者が打つ操作（`claude plugin …`・GitHub の画面）は、打つ文をそのまま出して待つ。`hirai-task` が PATH に無ければ「プラグインが壊れている」と報告して止まる。

## 手順 0: いまの状態を調べる（リポにも GitHub にも書かない。手元の控えだけ新しくする）

```bash
command -v hirai-task >/dev/null 2>&1 || echo "hirai-task が見つからない（プラグインが壊れている）。止める"
python3 -I - "$HOME/.claude/plugins/installed_plugins.json" "$(git rev-parse --git-common-dir 2>/dev/null)" <<'PY'
import json, os, subprocess, sys
try:
    plugins = json.load(open(sys.argv[1])).get("plugins", {})
except Exception:
    plugins = {}
def common(path):
    try:
        out = subprocess.run(["git", "-C", path, "rev-parse", "--git-common-dir"], capture_output=True, text=True).stdout.strip()
        return os.path.realpath(os.path.join(path, out)) if out else ""
    except Exception:
        return ""
here = os.path.realpath(sys.argv[2]) if sys.argv[2] else ""
old = sorted(k for k in plugins if k.endswith("@hirai-lite") and k != "hirai-lite-v2@hirai-lite")  # 1.x の名前
for key in ["tkm-harness@tkm-harness", "hirai-lite-v2@hirai-lite", *old]:
    value = plugins.get(key, [])
    for row in value if isinstance(value, list) else [value]:
        path = row.get("projectPath") or ""
        mine = "このリポ" if here and path and common(path) == here else ("全体" if not path else ("別のリポ" if os.path.isdir(path) else "消えた場所"))
        print(f'{key} scope={row.get("scope")} version={row.get("version")} projectPath={path or "-"} [{mine}]')
PY
for f in .claude/settings.json .claude/settings.local.json "$HOME/.claude/settings.json"; do
  [ -f "$f" ] && python3 -I -c 'import json,sys
d = json.load(open(sys.argv[1])); e = d.get("env", {}); c = (d.get("statusLine") or {}).get("command", "")
kind = "なし" if not c else "Orca" if "orca" in c.lower() else "tkm" if ".claude/statusline.sh" in c else "そのほか"
print(sys.argv[1], {k: v for k, v in e.items() if k.startswith("TKM_HARNESS_")}, "statusLine=" + kind, "enabledPlugins=", {k: v for k, v in d.get("enabledPlugins", {}).items() if k.startswith(("tkm-harness", "hirai-lite"))})' "$f" 2>/dev/null
done
hirai-task onboarding --refresh --json 2>&1 | head -30
hirai-task setup --json | python3 -I -c 'import json,sys
raw = sys.stdin.read()
print("setup の steps =", len(json.loads(raw)["steps"]), "件") if raw.startswith("{") else print("setup を読めなかった（未確認）")'
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
bash "$P/scripts/gitignore-sync.sh" --check
for d in .claude "$HOME/.claude"; do
  [ -f "$d/statusline.sh" ] || [ -f "$d/tasks-path.sh" ] || continue
  for n in statusline.sh tasks-path.sh context-usage.sh; do
    if cmp -s "$P/scripts/$n" "$d/$n"; then echo "写し 最新 $d/$n"; else echo "写し 古いか無い $d/$n"; fi
  done
done
```

出力から、次の 11 項目を **済 / 残り** で表にして見せる（表のあとに、残りの 1 つ目から進める）。判定は下の「済の条件」。読めなかった項目は「未確認」と書き、勝手に済にしない。

| # | 項目 | 済の条件 |
|---|---|---|
| 1 | 範囲 | `tkm-harness@tkm-harness` の行に、`[このリポ]` の scope `project` か、`[全体]`（user）がある。利用者が `local` を選んだなら「対象外」（理由を書く） |
| 2 | 2.x からの移行 | `[このリポ]` と `[全体]` の `hirai-lite-v2` の行が無い、または 2.x が disable 済みで開始時の 1 行に `tkm-harness v` が出ている。1.x の行（`@hirai-lite` のほかの名前）が `[このリポ]`・`[全体]` にあれば残り（README の「hirai-lite から移る」） |
| 3 | 写しの同期 | 手順 0 の「写し」が全部「最新」。1 行も出なければ（写しを置いていない）「対象外」 |
| 4 | env の設定 | `.claude/settings.json` の `env` に `TKM_HARNESS_TASKS=github-project`（Orca を使うなら `TKM_HARNESS_NOTIFY=orca`）と `TKM_HARNESS_PROJECT=<番号>` |
| 5 | Project の立ち上げ | 手順 0 の `setup の steps` が 0 件 |
| 6 | 自動化 | `hirai-task onboarding` の「自動化」が済（On 5 本・Off 6 本が目標どおり） |
| 7 | 階層表示 | `hirai-task onboarding` の「階層表示」が済 |
| 8 | 画面下の表示 | `.claude/settings.json` か `settings.local.json` の `statusLine` が `tkm`、またはどちらも `なし` でユーザー設定が `Orca`・`なし` 以外（手順 7） |
| 9 | worktree: block | `TKM_HARNESS_WORKTREE=block`（Orca の worktree で並行に進めるリポだけ。使わなければ「対象外」） |
| 10 | 2.x の uninstall | `[このリポ]` の `hirai-lite-v2` の行が 0 件。`[別のリポ]` は数えない（そのリポで `/tkm-harness:onboard`）。`[消えた場所]` も数えない（掃除は任意）。`[全体]`（user）は、ほかに 2.x を使うリポが無いと利用者が確かめてから数える（材料: `ls ~/.claude/plugins/data/hirai-lite-v2-hirai-lite/`）。それまでは「対象外（ほかのリポがまだ使う）」 |
| 11 | .gitignore | 手順 0 に `ok .gitignore` が出て、`tracked` の行が無い（`missing` か `tracked` があれば残り。手順 3b。`skip` なら「対象外」） |

## 手順 1: 範囲を決めて入れる（項目 1）

**Orca の worktree で並行に進めるなら、`project` の範囲を勧める。** `local` の行は入れた場所（`projectPath`）だけに効き、別の場所に作る worktree では読み込まれない。`project` なら `.claude/settings.json` の `enabledPlugins` を commit でき、worktree も同じ設定でプラグインを読み込む。1 人だけ・worktree を使わないなら `local` でもよい。**2.x の行が user の範囲（`[全体]`）でも tkm-harness は `project` で入れ、手順 2 の disable を `--scope project` で打つ**（`local` は選ばない）。

入れるのは利用者（端末。`projectPath` と同じ場所で打つ。worktree ではなく本体の checkout）。

```
/plugin marketplace update tkm-harness
claude plugin install tkm-harness@tkm-harness --scope project
```

打ったら Claude Code を開き直し、開始時の 1 行に `tkm-harness v` と版が出ることを確かめてから、もう一度 `/tkm-harness:onboard` を打ってもらう（開き直すまで新しいプラグインは読み込まれない）。

## 手順 2: 2.x（`hirai-lite-v2`）から移る（項目 2。2.x の行が無ければ飛ばす）

**手順はここに書き写さない。** `/tkm-harness:update` の手順 1 の「2.x（`hirai-lite-v2`）から移るとき」の 0〜4 に従う。要点だけ:

- `hirai-lite-v2` を先に uninstall しない（2.x の控えが消え、GitHub Project の形を引き継げない）。順は install（手順 1）→ **disable** → 開き直して `tkm-harness v` を確かめる → 手順 3 → commit を既定の branch に入れる → uninstall（手順 10）。
- disable は、2.x の行が project・local ならその範囲で打つ: `claude plugin disable hirai-lite-v2@hirai-lite --scope <範囲>`。
- **update の手順 1 の例外（「2.x と同じ範囲で入れる」「v2 が入っている範囲で disable」の 2 つ）**: 2.x の行が **user の範囲（`[全体]`）**なら、tkm-harness は `project` で入れ、`claude plugin disable hirai-lite-v2@hirai-lite --scope project` を打つ（このリポの `.claude/settings.json` に `false` を書く。手順 8 の commit に入る。ほかのリポの 2.x は止めない）。`--scope user` で打つと、ほかのリポでは 2.x も tkm-harness も読み込まれなくなる。
- `.claude/settings.local.json` の `true` は `.claude/settings.json` の `false` に勝つ。2.x を **local** で持つ人（チームのほかの人も）は、`--scope local` の disable を自分で打つ。

## 手順 3: 写しを同期する（項目 3）

**`/tkm-harness:update`・`/tkm-harness:config`・`/tkm-harness:project-setup` は `disable-model-invocation: true` で Claude からは呼べない。`$P/commands/<名前>.md`（`update.md`・`config.md`・`project-setup.md`。`$P` は手順 0 の素材行）を Read し、その手順をこの場で実行する**（利用者に打ち直してもらわない。端末で打つ `claude plugin …` は利用者。承認は相手の手順のカードを使う）。

`update.md` の手順を行う（画面下の `statusline.sh`・`tasks-path.sh`・`context-usage.sh` の写しを最新にし、`mode.yml` の項目を `env` へ移す）。**2.x の控えの形が `none` だったときは `TKM_HARNESS_TASKS` が自動では書かれない**ので、手順 4 で手で書く。

## 手順 3b: .gitignore を整える（項目 11）

`missing` があれば打ち、足した行（`added`）を見せる（toplevel の `.gitignore` の末尾に無い行だけを足す。既存の行は変えない。手順 3 の `update.md` で足し済みのこともある）。commit は手順 8（承認あり）に入れる:

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
bash "$P/scripts/gitignore-sync.sh"
```

`tracked <path>` が出たら、`.gitignore` に書くだけでは追跡が外れない。`bash "$P/scripts/gitignore-sync.sh" --untrack`（`tracked` のものだけを `git rm --cached` で外す）を承認カードで提案し、承認されたときだけ打つ（勝手に打たない）。カードの「注意」に「手元のファイルは残るが、この commit を取り込んだほかの worktree・clone では同じファイルが消える（要るものは先に控える）」「秘密の値は履歴に残るので作り直す」を書く。外した分も手順 8 の commit に入れる。

## 手順 4: env を設定する（項目 4）

`config.md` の項目 8（`env` の 1 つのキーだけを書く）で、足りないものを書く。`worktree` は**最後**（手順 9）。

| キー | 値 | 備考 |
|---|---|---|
| `TKM_HARNESS_TASKS` | `github-project` | GitHub の形にする |
| `TKM_HARNESS_NOTIFY` | `orca` | Orca のコーディネーターへ知らせるとき。画面下の転送もこの値で決まる（手順 7） |
| `TKM_HARNESS_PROJECT` | Project の番号 | 手順 5 で番号が分かってから書く |

書くのは `.claude/settings.json`（チームで共有する値。commit は手順 8 でまとめて）。**承認を取ってから書く。**

## 手順 5: Project を立ち上げる（項目 5）

`project-setup.md` の手順を行う（計画を見せ、承認を取ってから作る。すでにあれば足りないものだけを足す）。作ったら出力の番号を手順 4 の `TKM_HARNESS_PROJECT` に書く。

- 紐づけで `Could not resolve to a Repository with the name '@me/<repo>'` と落ちたら、4.4.0 以前の `hirai-task`（`--owner @me` で紐づけていた）。4.5.0 以降は本物の owner と `owner/name` で紐づける。古いままなら手で `gh project link <番号> --owner <owner> --repo <owner>/<repo>` を打ち、`HIRAI_TASK_PROJECT=<番号>` を付けて `hirai-task setup --apply` をやり直す。

## 手順 6: GitHub の画面で自動化と階層表示を設定する（項目 6・7）

作った直後の Project は、組込の自動化 **11 本が全部 On**。次の表のとおり **On 5 本・Off 6 本**にする（`https://github.com/<users または orgs>/<owner>/projects/<番号>/workflows`。`hirai-task setup` が URL を出す）。API では変えられないので、利用者が画面で行う。

**On にする 5 本**

| 自動化 | 設定値 |
|---|---|
| Item added to project | 対象は issue だけ（PR は除く）。Set Status = 承認待ち |
| Pull request linked to issue | Set Status = レビュー中 |
| Item closed | 対象は issue だけ。Set Status = 完了 |
| Auto-add to project | フィルタ `is:pr` |
| Auto-add sub-issues to project | On のまま |

**Off にする 6 本**

| 自動化 | 理由 |
|---|---|
| Pull request merged | 完了は Item closed が付ける。既定の行き先は置き換え前の Done |
| Auto-close issue | Status だけの変更で issue を閉じない |
| Item reopened | 開き直しの Status は人と `hirai-task` が決める |
| Code changes requested | レビューの出来事で Status を動かさない |
| Code review approved | レビューの出来事で Status を動かさない |
| Auto-archive items | アーカイブすると閉じた行が進みの数から消える |

あわせて、**全体**ビューの Hierarchy を On にする（ビューの設定。画面でだけできる）。

終わったと言われたら確かめる。On/Off は GraphQL で読める（Set Status とフィルタの値は読めないので、On の 5 本の設定値は画面で目で確かめてもらう）。

```bash
hirai-task onboarding --refresh
```

「自動化」が残りなら、出た名前（On にする / Off にする）だけをもう一度頼む（「読めなかった」の名前は、画面で有無と On/Off を確かめてもらう。画面で On でも残る場合は、残りのまま理由を報告する）。済なら、階層表示を利用者に確かめ、済と言われたら `hirai-task onboarding --confirm hierarchy` で控える（画面下の「導入 残り」が消える）。

## 手順 7: 画面下の表示を確かめる（項目 8）

statusLine は **1 つしか使われず、プロジェクトの設定がユーザーの設定を隠す。** ユーザー設定（`~/.claude/settings.json`）の `statusLine` が Orca の `~/.orca/agent-hooks/claude-statusline.sh` のとき、その道具は何も表示せず、受けた JSON を Orca へ送るだけ。

- プロジェクトに tkm の `statusLine` が無いリポ: 画面下が空になる。→ `/tkm-harness:config` の 5 で有効にする（Orca の使用量の表示は、次の項目で引き継ぐ）。
- tkm の `statusLine` があるリポ: そのままだと Orca へ JSON が届かない。**`TKM_HARNESS_NOTIFY=orca` なら、4.5.0 以降の `statusline.sh` が同じ JSON を Orca の道具へ渡す**（背景・出力は捨てる・表示は変わらない）。`/tkm-harness:update`（手順 3）で写しが 4.5.0 以降になっていることを確かめる。
- 使わない: `.claude/settings.json` の `statusLine` を消す（ユーザー設定の表示に戻る）。

## 手順 8: 設定を commit する

ここまでに変えたファイルを 1 つの commit にして既定の branch に入れる: `.gitignore`（と手順 3b で外した追跡）・`.claude/settings.json`（`env`・`enabledPlugins`・`statusLine`）と、手順 3 で入れ替わった写し（`.claude/statusline.sh`・`tasks-path.sh`・`context-usage.sh`）。**承認を取ってから** commit する（承認カードの「承認すると」に、入るファイルの一覧と「戻すときは revert」を書く）。既定の branch への push・PR の merge は `/tkm-harness:commit` の決まりに従う。

## Orca で担当を振り出すときの順番（手順 9 の前に伝える。Orca を使わなければ飛ばす）

`run-current` → 無ければ `run-create` → `worker-start` → `assign` の順。`orca orchestration run-current --json` で Run を確かめ、無ければ `orca orchestration run-create --objective "<目的>" --json` で作る。Run が結びついていないと `worker-start` は `consumer_fenced` で失敗する。失敗したら `run-create` してから打ち直し、打ち直す前に receipt の `failedStage` を見て二重に立てない。

git に上げるコードを触る担当は `orca orchestration worker-start --worktree new-child`（並べて独立に進めるなら `new-top-level`）で、担当ごとに新しい worktree を作って立てる。本体の checkout・`current`・ほかの担当と同じ `path:` には立てない（同じ checkout で検査とレビューを並べると、一時ファイルが検査を壊した例がある）。担当に渡す変更（未コミットの作業・入れたばかりのスキル）は、先にブランチへコミットしてから立てる（新しい worktree はコミットからしか作られない）。読むだけの調査・レビューは同じ worktree でもよいが、検査を回す担当とは分ける。git に上げない作業（POC・調査・生成物をリポの外に置くだけの作業）は worktree を作らなくてよい（本体の git に入るファイルは触らない）。

読むだけの担当を既存の checkout に立てるときは `--worktree path:<dir>` だけにし、`--repo`・`--name`・`--display-name`・`--setup` を付けない（新しい worktree を作るときだけのオプションで、付けると `invalid_argument`）。

## 手順 9: worktree: block は最後に書く（項目 9。使わなければ飛ばす）

`block` は Orca の worktree でない会話からの編集と `git commit` を止める。**書いたあとは、本体の checkout では commit できなくなる**ので、他の設定の commit が済んでから書く。書く Bash と commit を**同じ Bash 呼び出し**で打つ（見張りは次のツール呼び出しから効く）。承認を取ってから:

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"
top="$(git rev-parse --show-toplevel)"; s="$top/.claude/settings.json"; m="$top/.claude/mode.yml"
if [ -n "$(git -C "$top" status --porcelain -- .claude/settings.json .claude/mode.yml)" ]; then
  echo "settings.json か mode.yml に commit していない変更がある。手順 8 を先に済ませる（何も書いていない）"
else
  b="$(mktemp -d)"; cp "$s" "$b/s" 2>/dev/null; cp "$m" "$b/m" 2>/dev/null
  # `/tkm-harness:config` の項目 8 と同じ書き方で書き、同じ呼び出しの中で、変えた file だけを commit する（index のほかの変更は入れない）
  if f="$(harness_settings_set worktree block "$PWD")"; then
    set -- "$f"; if [ -f "$b/m" ] && ! cmp -s "$b/m" "$m" && git -C "$top" ls-files --error-unmatch .claude/mode.yml >/dev/null 2>&1; then set -- "$f" "$m"; fi
    if ! { git add -- "$@" && git commit -m "chore: worktree を block にする" -- "$@"; }; then
      git reset -q -- "$@"
      if [ -f "$b/s" ]; then cp "$b/s" "$s"; else rm -f "$s"; fi
      [ -f "$b/m" ] && cp "$b/m" "$m"
      echo "commit できなかったので block を戻した"
    fi
  fi
  rm -rf "$b"
fi
```

## 手順 10: 2.x を uninstall する（項目 10。2.x の行が無ければ飛ばす）

手順 8 の commit が既定の branch に入り、手順 1 で入れた tkm-harness が動いていることを確かめてから。**手順 0 の表の `[このリポ]` の `hirai-lite-v2@hirai-lite` の行を 1 本ずつ**、その行の `projectPath` に `cd` して打つ（サブディレクトリの行も 1 本ずつ）。**`[別のリポ]` の行には触れない**（そのリポのハーネスが無くなる）。`[全体]`（user の範囲）の行は、2.x を使う全部のリポで手順 3 まで済んだと利用者が確かめたときだけ打つ（`projectPath` を持たず、どこで打ってもよい）:

```
claude plugin uninstall hirai-lite-v2@hirai-lite --scope <その行の範囲> --keep-data
```

`--keep-data` は控えを消さないため。打ったら手順 0 をもう一度回し、`[このリポ]` の行が 0 件になったことを確かめる。

`[消えた場所]` の行の掃除は任意。するなら 1 本ずつ: `mkdir -p <projectPath>` → そこへ `cd` して上の uninstall → 空のまま `rmdir <projectPath>`。

## 手順 11: 報告する

手順 0 をもう一度回し、11 項目の表（済 / 残り / 対象外 / 未確認）と、残りの次の 1 手だけを出す。残りが 0 なら「導入は済」と言う。

## 判定できる終了条件

- 手順 0 の 11 項目すべてが「済」か「対象外」で、`hirai-task onboarding` が「自動化」「階層表示」とも済。
- 2 回目に打ったとき、済の項目に何も書き込まず・承認も求めなかった（冪等）。
