---
description: 承認済 draft から docs/tasks/task-<id>-<slug>.md を作り、docs/tasks/list.md に 1 行追加する。GitHub Project の形では、親と依存と目印を決めて hirai-task new で issue を起票する。
---

# /new-task <id> <slug>（GitHub Project の形では /new-task <題名>）

引数の読み方は形で変わる。台帳の形は `id` と `slug` の 2 つ、GitHub Project の形は題名 1 つ。「形の見分け」のあとで、揃っていなければ聞き返して停止する。

## 形の見分け (最初に 1 回)

タスク管理の形は、リポの `.claude/settings.json` の `env`（`TKM_HARNESS_TASKS`。4.x の間は mode.yml の `tasks:` も読む）（`ledger` か `github-project`。項目が無い・空・未知の値は `unset`＝未設定）が決める。Project の有無・remote・gh の結果からは見分けない（GitHub を叩かない）。`ledger` が台帳の形（このファイル本来の手順。`TKM_HARNESS_TASKS=ledger` のときだけ）、`github-project` が GitHub Project の形。未設定は台帳の形に落とさず、形を聞いて止まる。

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
[ -f "$P/scripts/tasks-path.sh" ] || { echo "プラグイン本体が見つからない"; exit 2; }
. "$P/scripts/tasks-path.sh"; harness_tasks_form "$PWD"; echo
HT="$(harness_pm_task_bin 2>/dev/null || true)"; echo "hirai-task: ${HT:-なし}"
```

exit code が 2 (プラグイン本体が見つからない) なら、その場で報告して停止する (台帳の手順にもフォールバックしない)。1 行目の出力が `github-project` なら、下の「## GitHub Project の形の場合」だけを行い、以降の台帳の手順は行わない (台帳は作らず、書かない)。`ledger`（`TKM_HARNESS_TASKS=ledger`）のときだけ、この節は無視して下の「## 台帳の解決」から続ける。`unset`（未設定）なら、台帳の手順にも GitHub Project の形にも進まず、「tasks: 未設定です。`/tkm-harness:config tasks ledger` か `/tkm-harness:config tasks github-project` で形を選んでください」と伝えて停止する（尋ねて、答えを待つ。台帳は作らず、読まず、書かない）。

**`hirai-task` は PATH に頼らず絶対 path で呼ぶ。** 上の 2 行目の `hirai-task: <絶対 path>` を `$HT` として、以降の `hirai-task <サブコマンド>` は `"$HT" <サブコマンド>` と読み替える（プラグインの `bin/` が PATH に入るのは Bash ツールだけで、hook と画面下には入らない。同じ関数でそろえてある）。`なし` なら、`github-project` の形では「hirai-task が見つからない（プラグインが壊れている。`/plugin install tkm-harness@tkm-harness` で入れ直す）」と 1 行で報告して終了する。

## GitHub Project の形の場合

台帳は読まない・作らない・書かない。`$HT` が `なし` なら「hirai-task が見つからない（プラグインが壊れている。`/plugin install tkm-harness@tkm-harness` で入れ直す）」と 1 行で報告して終了する（台帳の手順にもフォールバックしない）。題名が無ければ聞き返して停止する。

`hirai-task new` は issue を作るだけで、親の決め方や依存の張り方は決めない。決めてから `new` を呼ぶ。判定はここで、書き込みは `hirai-task` で行う。設計の PR が PR の上で承認されたら（TL の Approve〔`TKM_HARNESS_APPROVERS` があれば一覧のだれかの Approve〕か、作者が TL の PR では TL の「記録:」。`status: 承認`・`approvals:`・`approved_at:` はその写し）、merge を待たずに起票してよい。`hirai-task new --from-table`・`--from-draft` は承認を PR から読み、承認した時点の draft と今の draft が（写しの欄と §12 を除いて）同じときだけ起票する（PR 番号が無い・`TKM_HARNESS_TL` も `TKM_HARNESS_APPROVERS` も無い・承認のあとで中身が変わった、では理由を出して断る。読み方は skill `github-project` の「承認の場所とカード」）。feature の着手可は、人が承認ビューで動かすか、TL の会話の承認を受けて `set … --approved` で書く。

### 書式

- **1 issue = ゴール 1 文 + 手順 + 完了条件**: 本文にこの 3 つを書く。draft から起こすなら `--from-draft <パス>` で渡す（承認済みの draft だけ通る。承認は `approved_at:` の写しでなく PR から読む）
- **1 issue = 1 セッション**: 変更ファイルが 10 を超えるか、完了条件が 7 コマンドを超えるか、参照点が 8 箇所を超えるときは、同じ feature の子として task を分ける（task の下にはさらに子を作らない。親子は wave → feature → task の 3 段まで）
- **完了条件はコマンドで書く**: 「`<テストコマンド>` が exit 0」のように、実行できるコマンドと期待する結果で書く
- **参照は path:line で書く**: 本文に正本の `path:line` と、元 draft の相対 path・節を書き、会話の文脈に依存させない
- **やらないことを名指しする**: 隣の issue の範囲を issue 番号で名指しする（例: 「認証の実装は #12 の範囲」）

### 親の決め方

task と feature は親が必須。親は feature（task の場合）か wave（feature の場合）で、`new` はこの組み合わせを確かめ、親が無い・違えば理由を出して exit 2 にする（REST は 1 回も呼ばない）。`hirai-task show <n>` で対象の feature・wave の番号を見てから `--parent <n>` で渡す（`hirai-task ready` の行の `[feature #<番号>]` が親の feature。承認待ちの feature は `hirai-task pending` が出す）。wave・設計メモは親を持たない（`--parent` を渡すと exit 2）。

親が無いときは、`new` で作る（1 件ずつ・作った直後に承認待ちで出る）。

- **feature が無い**: `hirai-task new <題名> --kind feature --parent <wave の番号>`。承認待ちで作られ、「ボードで着手可にする」と 1 行で知らされる。着手可へは、人がボードで動かすか、TL の会話の承認を受けて `hirai-task set <n> Status 着手可 --approved "<出どころ>"`（それ以外で AI は着手可に書かない）。本文の承認カードが雛形でなければ、`new` がその決めること・推奨を項目「ひとこと」「推奨」にも書く（項目が正。本文は資料）
- **親の feature が着手可のとき**: 目印の無い task は、あとから足したものでも、未完了の blocked by が無ければ（先の wave は見ない）`hirai-task start <番号>` で着手できる。`new` は、`start` が通る形のときだけ「親 #N は着手可。`hirai-task start <番号>` で着手できる」と 1 行で知らせ、通らない形では「いまは着手できない: <理由>」と出す（本文には何も足さない。通らない task は align が依存待ちへ動かす）
- **wave が無い**: `hirai-task new <題名> --kind wave`。wave の issue の本文の「まだ作っていない wave」の節にあるものだけ作れる。節の書式は 1 行 1 件で、`- P3 基盤の部品・着手順 4・blocked by P1・目的と条件`（名前は最初の「・」まで。blocked by は `#番号` か短い ID）。作ったあと、節の blocked by が張られ、「並び順をボードで直してください」と知らされる。節に無い wave は作らず exit 2

### 止める依存と緩い依存

- **止める依存**（着手を実際に止めるもの）は `--blocked-by <n1,n2,...>` で GitHub の issue dependencies（blocked by）に張る。task 同士・裁定の issue への依存はここに入れる
- **緩い依存**（並行してよい・順序の目印）は blocked by にせず、本文に文章で書く（例: 「#15 の完了を待たずに書ける」）

### 目印

題名の先頭に付ける。

- `[操作]`: 人の資格・権限が要るが AI が行う task。実行の前に 1 件ずつ**承認カード**で承認を取る（本文の先頭にカードを置き、決めること・推奨は項目「ひとこと」「推奨」にも置く）。承認待ちから着手可へは、人がボードで動かすか、TL の会話の承認を受けて `hirai-task set <n> Status 着手可 --approved "<出どころ>"`（親の feature と blocked by の判定を通るときだけ。先の wave は見ない）。着手可の `[操作]` は `ready` に出ず、`hirai-task start <n>` で番号を指したときだけ進行中に進む（承認待ちのままなら「着手可になってから」と断られる）
- `[User]`: 人が手を動かす task。本文の先頭に**人の作業カード**（やること・誰が・手順・終わったら・これで動くもの）を置く。`hirai-task ready` にも align にも出ない。`hirai-task today` が番号で出す

### bug の親

- **bug の定義**: すでに入っている物の振る舞いが、正本・意図と食い違う、または壊れている。見た目は、崩れ・余白ずれ・色違いだけ。まだ無い物（新しく作る物・後回しにした作業・見た目の作り替え）には、ラベル bug を付けない

ラベル bug を付ける task（`--label-bug`）は、不具合の出た機能の、いま進んでいる wave の feature に付ける。親は bug でも必須。決められなければ作らず、候補を添えて人に聞く。親を無理にこじつけない。

### 設計と issue の突き合わせ

設計（新しい形の draft）から起票した task は、本文の先頭の `rmp-task` の目印で設計と結ばれている。起票のあとと設計 PR の merge のあとに `hirai-task coverage` を回すと、承認済みの提案の表にあって issue が無い行（起票漏れ）、提案の承認が進んだのに古い版を指している open の issue、失効した提案を指す open の issue が出る（承認は起票と同じく PR から読む。TL 未設定・PR 番号の無い前の形・確かめられなかったものは起票漏れに数えず 1 行で出す。feature の `rows=` の行は「起票済み（#N の行。進みは #N の Status: <値>）」、読む束に要判断がある task は「判断待ちにする: hirai-task set <n> Status 判断待ち」と出る）。設計の「位置と前後」（11-1）の `#番号` の状態は `hirai-task impact <draft>` で引く。設計が実装されたあと、差分を現在形（`docs/4-domains/<領域>/README.md`）に当てるのは `hirai-task design-merge <draft>`（承認は要らない。結果は PR で見える）。

判定できる終了条件: `hirai-task new` が exit 0 で、作った issue 番号を報告できたこと。成立しなければ原因を 1 行で報告して停止する。

## 台帳の解決 (最初に 1 回)

台帳パスは `$HARNESS_TASKS_FILE` > `docs/tasks/list.md` > (旧レイアウト) `.claude/tasks/list.md` の順に解決する。**新しく作るときは常に `harness_root` の下の `docs/tasks/list.md`**（`apps/api` など自分の `.claude/` を持たないサブディレクトリで打っても、toplevel の下に 1 本だけ作る。出力の「作る場所」）。

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
[ -f "$P/scripts/tasks-path.sh" ] || { echo "プラグイン本体が見つからない"; exit 2; }
. "$P/scripts/tasks-path.sh"; LIST="$(harness_tasks_file "$PWD")"; echo "台帳 ${LIST:-なし} (無いとき作る場所: $(harness_root "$PWD")/docs/tasks/list.md)"
```

exit code が 2 (プラグイン本体が見つからない) なら、その場で報告して停止する (**既存の `docs/tasks/list.md` を上書きしない**)。空 (exit 1) なら台帳が無い。**その場で、出力の「作る場所」に作ってから続行する**。

```bash
LIST=<出力の「作る場所」の path>
mkdir -p "$(dirname "$LIST")"
printf '# タスク台帳\n\nstatus は 未着手 / 進行中 / 完了 の 3 種。\n\n| # | status | タスク | 概要 | 依存先 | 詳細 |\n|---|--------|-------|------|-------|------|\n' > "$LIST"
```

以降この文書の `docs/tasks/list.md` は `$LIST` に、`docs/tasks/` は `$(dirname "$LIST")` に読み替える (タスクファイルは台帳と同じディレクトリに置く)。`docs/draft/` は `harness_draft_dir "$PWD"` が返す draft dir (通常 `docs/draft/`) に読み替える。

## 事前チェック (どれか 1 つでも失敗したら作成しない)

1. `grep -E '^approved_at: (20|PR #)' docs/draft/<slug>.md` が exit 0。失敗 → 「draft が未承認。/tkm-harness:new-draft <slug> で承認を得る」と報告して終了。
2. `ls docs/tasks/task-<id>-*.md` が exit 1 (同 id が未使用)。exit 0 なら「id <id> は既に使われている」と既存ファイル名を出して終了。
3. `grep -c '^| <id> ' docs/tasks/list.md` が 0。1 以上なら既存行を表示して終了。

hot fix で draft を省く場合のみ `--no-draft` を付ける。その場合 1 を飛ばし、タスクファイルの `設計:` に `なし (hot fix)` と書く。

## タスクファイルの作成

`docs/tasks/task-<id>-<slug>.md` を以下で作る。

```markdown
# task-<id>: <タイトル>

- 設計: docs/draft/<slug>.md
- 依存先: <task-N1, task-N2 または なし>
- status: 未着手

## ゴール
<観察できる状態を 1 文>

## 完了条件
<再現できる検証コマンド。例: `npm test -- auth` が exit 0>

## Step
| # | status | 作業概要 | 完了条件 |
|---|---|---|---|
| 1 | 未着手 | | |
| 2 | 未着手 | | |
| 3 | 未着手 | テストを green にする | <検証コマンド> |
```

- ゴールは draft の §2 目指す状態から 1 文で、完了条件は §10 完了条件から、Step は §11-3 の表で `<id>` に当たる行（題名・完了条件）から写す。§11-3 に当たる行が無いときは Step を user に聞く（draft の §4 先行例・§5 案は写さない）。
- 依存先を書く場合は task id を列挙し、依存が無ければ `なし` と書く。空欄で残さない。
- status は `未着手` / `進行中` / `完了` の 3 種のみ使う。

## list.md への追加

`docs/tasks/list.md` の一覧テーブル末尾に 1 行 append する。既存行は変更しない。

```
| <id> | 未着手 | <タイトル> | <何のため × 何をやる × 何ができるようになる> | <依存先 id or —> | [task-<id>-<slug>.md](task-<id>-<slug>.md) |
```

概要列は 3 要素を 1 文にまとめる (例: 「認証エラーの再ログインループを止めるため、token 更新処理を書き換え、期限切れでも再ログインなしで継続できるようにする」)。

## 判定できる終了条件

- `ls docs/tasks/task-<id>-<slug>.md` が exit 0。
- `grep -c '^| <id> ' docs/tasks/list.md` が 1。
- `grep -E '適切に|必要に応じて|可能な限り|十分に|慎重に' docs/tasks/task-<id>-<slug>.md` が 0 件。

3 つ成立したら `task-<id> 追加。着手は /tkm-harness:start-task <id>` と 1 行で報告する。
