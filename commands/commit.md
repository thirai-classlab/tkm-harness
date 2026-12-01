---
description: 変更を論理単位に分けて commit する。1 commit = 1 機能または 1 修正、各 commit でテストが green。
---

# /commit

## 手順

1. 変更の全体を実測する。

```bash
git status --porcelain
git diff --stat
git diff --cached --stat
```

2. 変更ファイルを論理単位に分ける。1 単位 = 1 機能追加、1 バグ修正、1 リファクタ、1 ドキュメント更新のいずれか 1 つ。異なる単位を同じ commit に混ぜない。
3. 単位が 2 つ以上ある場合は、単位ごとのファイル一覧と commit 件名案をチャットに一覧表示し、この順で commit してよいか user に確認する。単位が 1 つなら確認せず 4 へ進む。
4. 単位ごとに以下を実行する。

```bash
git add <その単位のファイルを明示列挙>
git diff --cached --stat          # 意図した file だけが載っていることを確認
/tkm-harness:verify                 # build / test / lint が exit 0（素の /verify は組み込みのアプリ確認に当たる）
git commit -m "<type>: <件名>"
```

`git add -A` と `git add .` は使わない。ファイル名を明示して add する。

5. `/tkm-harness:verify` が exit 0 以外を返した単位は commit しない。出力末尾 20 行を提示して停止する。
6. 全単位の commit 後に結果を検証する。

```bash
git log --oneline -<単位数>
git status --porcelain            # 出力が空、または意図的に残した file のみ
```

## commit メッセージ

書式は `<type>: <件名>`。`<type>` は `feat` / `fix` / `refactor` / `docs` / `test` / `chore` / `perf` / `ci` から選ぶ。

- 件名は 50 文字以内、何が変わったかを現在形で書く。
- issue に紐づく場合は件名の中に `(#n)` を書く（台帳の形のリポでは末尾に `(task-<id>)`）。末尾の `(#PR)` は squash merge に任せ、自分では付けない (付けると PR 番号と二重になる)。
- 本文が要る場合は `-m` を 2 回使う。heredoc は使わない。

## 承認が要る操作

以下は user が承認するまで実行しない。**承認を求めるときは承認カード**（決めること・推奨 / 目的 / 位置 / 承認すると / しないと / 注意 / 詳しく）**を本文に示してから** `AskUserQuestion`（`承認する` / `承認しない` / `修正して提案し直す`）**を出す。型と記入例**: `docs/rules-reference/approval-template.md`（プロジェクトに無ければプラグイン同梱の同名ファイル。`AskUserQuestion` が使えないときの平文の出し方も同じファイル）。

- 既定ブランチ（`gh repo view --json defaultBranchRef --jq .defaultBranchRef.name` で引く）への push (`git push origin <既定ブランチ>`)
- `git push --force` と `git reset --hard`
- `git commit --amend` で push 済 commit を書き換えること

feature branch への `git push` と `gh pr create` は実行してよい。この 2 つは別々の Bash 呼び出しに分けて実行する。

## AI が打たない操作（承認を取っても打たない）

次は user が承認と言っても AI は打たない。取り込みと承認は人がする。AI は PR のコメントで頼む。

- `gh pr merge`（取り込みは人に頼む。PR のコメントで「取り込みをお願いします」と書く）
- `gh pr ready`（Draft を外すのは、確かめたエンジニア）
- `gh pr review --approve`（GitHub の Approve を付けない）
- ラベル「TL 承認済み」の付与
- 本文が「承認」で始まるコメント（AI と TL が同じアカウントのとき、TL の承認と見分けられなくなる）

## PR を作る

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
[ -f "$P/scripts/tasks-path.sh" ] || { echo "プラグイン本体が見つからない"; exit 2; }
. "$P/scripts/tasks-path.sh"; harness_pr_form "$PWD"
```

- PR の形は設定 `pr` で決まる。上の塊の最後の行が値を返す（`feature`・`design-and-feature` のどちらか。無い・不明な値は `feature`。`tasks: ledger` では常に `feature`）。
- どちらの形でも 1 PR = 1 feature（台帳の形は 1 task）。差分が 500 行を超えるなら feature を割って、下の PR から積む（目安は残す）。FE と BE を同時に進めるときだけ層で PR を分ける。
- `feature`（既定）: `tasks: github-project` で、設計 draft を積む feature のときだけ、設計 draft を積んだ PR を `gh pr create --draft` で出し（base は既定のブランチ）、TL が PR の上で承認する（コメント「承認」かラベル「TL 承認済み」。会話で明示の承認があれば AI が「記録: …」で始まるコメントで残す。GitHub の Approve は数えない）まで、実装は積まない。承認が付いたら `/tkm-harness:new-draft` 手順 6・7 のとおり draft に記録してから、**同じ PR** に実装を積む。承認が無いまま積もうとしたら、積まずに PR のコメントでエンジニア（AI を動かした人）に渡す。台帳の形と、設計 draft を持たない PR は、今までどおり実装を積んで出す（取り込みは人に頼む点だけ変わる）。
- TL が自分で AI を動かした PR は、エンジニアの確かめを TL が兼ねる（作者は Approve を押せないので、TL がコメント「承認」で残す）。
- `design-and-feature`: 機能の branch を既定のブランチから切り（`/tkm-harness:start-task` 手順 5）、設計の PR は **base を機能の branch** にして `gh pr create --draft --base <機能の branch>` で出す。機能の PR は base を既定のブランチにする。承認の受け方は `feature` と同じ。
- 設計か実装を積み終えたら、PR のコメントでエンジニアに渡す。Draft は外さない（確かめて Draft を外し、TL に渡すのはエンジニア）。エンジニアが TL に設計を渡すコメントは、書き出しを「設計を TL に渡す」にする（仮置き）。進みの表と全体像は、この書き出しのコメントがあり、そのあとに承認（「承認」「記録:」で始まるコメント・ラベル「TL 承認済み」）が無い Draft の PR を「設計の承認（TL の番）」に数え、渡しの無い Draft の PR は「エンジニアの番」に数える。
- 本文の型は導入先のものに従う。PR の雛形（`.github/`・`docs/`・直下の `pull_request_template.md` か、`PULL_REQUEST_TEMPLATE/` の種別ごとの file）か本文を見る検査があれば、その型で書く。雛形も検査も無いときだけ、プラグインの 4 種別の型（`templates/pull_request_template.md`。書き方は `docs/rules-reference/git-and-pr.md` §9）で書く。どちらも、雛形を作業用の file に写して埋め、`gh pr create --draft [--base <機能の branch>] --title <題> --body-file <file>` で出す（CLI は雛形を自動では読まない）。
- 本文にその feature の task の `Closes #<n>` を 1 行ずつ全部入れる（台帳の形は `task-<id>`）。`feature` の形では、Draft の PR を開いた時点では書かず、実装を積んでから足す（開いた時点で task がレビュー中に動くため）。部分の PR は、残りの完了条件を別 task へ移してから `Closes` にする。
- 積み上げた PR の下が squash で入ったら `hirai-pr-retarget`（土台の `bin/`。Bash ツールでは PATH に入る）で付け替える。
- 取り込み（merge）は人に頼む。頼む前に `gh pr checks <n>` を見る手順は `rules/code.md` の「PR」にある。

## 判定できる終了条件

- `git log --oneline -1` が新しい commit を返す。
- `git status --porcelain` の出力に、意図せず残ったファイルが無い。
- 各 commit 時点で `/tkm-harness:verify` が exit 0 だった。
