# PR の形を設定で選べるようにし、設計の承認を PR の上の承認にする（4.7.0）

id_prefix: TKP
kind: ハーネス・進め方
domain: —
implements: skills/github-project/SKILL.md「3 段」「承認の場所」, rules/code.md「1 PR = 1 feature」「PR」, rules/core.md「承認が要る操作」, commands/commit.md「承認が要る操作」「PR を作る」, commands/finish-task.md 手順 2・「merge を頼む前に」, commands/start-task.md 手順 5, commands/new-draft.md 手順 6・7, commands/new-task.md, commands/config.md §8, templates/draft.md, scripts/tasks-path.sh, bin/hirai-task, hooks/session-start.sh, docs/rules-reference/project-setup.md・task-ledger.md・approval-view.md・glossary.md・git-and-pr.md
decisions: 導入先のテックリードの決定（2026-12-01。下の「決まったこと」）
upstream: docs/draft/tkm-harness-settings.md（TKS。設定の置き場を settings.json の env にした）
downstream: 導入先の .claude/rules/tasks.md の直し（導入先の issue）
supersedes: —
wave: —
status: 承認
approvals: 要件=PR #14 設計=PR #14 task=PR #14
approved_at: 2026-12-01（PR #14 の上の承認）
merged_into:

起案: 2026-12-01。

決まったこと（導入先のテックリード。2026-12-01）:
- PR は feature ごとに 1 本にする（RMP の ADR-0815 の「割り振り 1 = feature 1 = 作業ツリー 1 = PR 1 本」と同じ。ADR-0815 の「1 日で終わらない feature は割ってから振る」は採らない）
- PR の形（1 本か 2 本か）は、`.claude/settings.json` に置く設定で選べるようにする
- 設計の承認は PR の上の承認。merge は取り込みで、承認とは別の行為
- 役目と承認の形は、導入先の 2026-11-30 の進め方の資料のまま: 役目は TL・エンジニア（AI を動かした人）・AI の 3 つ。承認は PR の上（TL のコメント「承認」かラベル「TL 承認済み」）。AI は、承認する・Draft を外す・取り込む・印のラベルを付ける・検査を緩める・戻せない操作をする・秘密の値を出す、をしない。TL が自分で AI を動かした PR は、エンジニアの確かめを TL が兼ねる
- feature は日数では割らない（小さい PR は作らない）

## 1. 問題

### 提案: 設定 `TKM_HARNESS_PR` で PR の形（`feature` = 1 本・既定 / `design-and-feature` = 2 本）を選べるようにし、どちらの形でも設計の承認を PR の上の TL の承認で受け、取り込み（merge）は人がする

**決めること**: この形で 4.7.0 を作るか。**推奨**: 承認する

**目的**: 導入先が、今は 1 feature 1 PR で進め、人が増えたら設定 1 行で 2 本の形に移れる。どちらでも、設計の承認が「いつ・だれが」PR の上に残り、取り込みと混ざらない

**位置**: ハーネスの改善。tkm-harness の PR 1 本（4.7.0）

**承認すると**: §11-3 の 14 件を直す。何も書かないリポは、PR の本数は今と同じ（`tasks: github-project` は feature ごとに 1 本、台帳の形は task ごとに 1 本）。ただし AI は merge を打たなくなる（取り込みは人）。戻せる（設定を消すか、この PR を戻す）

**しないと**:
- 2 本の形へ移るとき、手順の文を手で全部書き換えることになる（今の文は 1 本だけ: `skills/github-project/SKILL.md:11`・`commands/commit.md:59`・`rules/code.md:40`）
- 設計の承認が「merge を承認とみなす」のまま残り（`commands/new-draft.md:48`・`templates/draft.md:17`）、承認と取り込みが混ざる
- AI が、承認を取ったあと merge を打つ手順が残る（`commands/commit.md:46-51`・`commands/finish-task.md:98`・`rules/core.md:7`）

**注意**: 2 本の形は動かした実績が無い（RMP でも保留中）。手順の文だけを足し、GitHub の設定（ruleset・ラベル・CODEOWNERS・承認の検査）は作らない

## 2. 目指す状態

### 追加された要件

### 要件 TKP-R1: システムは、設定 `pr` の値で PR の形を決める
- TKP-R1.1 Given `TKM_HARNESS_PR` が無い When 会話を開く Then 開始時の 1 行目に `pr: feature` が出て、PR の本数は今と同じ（`tasks: github-project` は feature ごと、台帳の形は task ごと。base は既定の branch）
- TKP-R1.2 Given `TKM_HARNESS_PR=design-and-feature` When `/tkm-harness:commit` で PR を作る Then 設計の PR は base を機能の branch に、機能の PR は base を既定の branch にする
- TKP-R1.3 Given 値が `feature`・`design-and-feature` のどちらでもない When 読む Then `feature` として扱う
- TKP-R1.4 Given `tasks: ledger` で `design-and-feature` When 会話を開く Then `feature` として扱い、開始時の 1 行目を `pr: feature（台帳の形では 2 本の形を使わない）` にする（行は増やさない）
- TKP-R1.5 Given どの値でも When `/tkm-harness:config pr <値>` Then `harness_settings_set` が settings.json の env の `TKM_HARNESS_PR` に書く（2 つの値のほかは rc 2 で書かない）

### 要件 TKP-R2: システムは、設計の承認を PR の上の TL の承認で受け、着手の承認と取り込みと分ける
- TKP-R2.1 Given `feature` の形で、feature が着手可になり `hirai-task start` で進行中の Draft の PR に設計 draft を積んだ When TL が PR にコメント「承認」を書くかラベル「TL 承認済み」を付ける Then AI は設計 draft の `approved_at:` を `<日付>（PR #<n> の上の承認）` にし、§12 に `- <日付> 承認（PR #<n> の上のコメント）` を足してから、同じ PR に実装を積む
- TKP-R2.2 Given 承認（コメント「承認」かラベル「TL 承認済み」。会話での承認は AI の「記録: …」のコメント）が無い When AI が実装を積もうとする Then 積まずに、PR のコメントでエンジニアに渡す
- TKP-R2.3 Given 起票の元になる設計 draft（`new --from-table`）を PR で出した When TL が PR の上で承認する Then AI は `status: 承認`・`approvals:` の段・`approved_at:` を書き、merge を待たずに起票してよい。feature を着手可にするのは今までどおり人（承認ビュー）
- TKP-R2.4 Given 承認された PR When 取り込みを頼む Then 取り込み（merge）は承認とは別に人に頼み、merge を承認と書かない
- TKP-R2.5 Given TL が自分で AI を動かした PR When 設計を承認に回す Then エンジニアの確かめを TL が兼ねる（GitHub の Approve は作者自身では押せないので、コメント「承認」で残す）

### 要件 TKP-R3: AI は、承認する・Draft を外す・取り込む・印のラベルを付ける・検査を緩める・戻せない操作をする・秘密の値を出す、をしない
- TKP-R3.1 Given 設計か実装を積み終えた When 確かめに回す Then AI は PR のコメントでエンジニア（AI を動かした人）に渡し、Draft は外さない（確かめて Draft を外し、TL に渡すのはエンジニア）
- TKP-R3.2 Given 取り込める状態の PR When AI が見た Then `gh pr merge`・`gh pr ready`・`gh pr review --approve`・ラベル「TL 承認済み」の付与を打たず、PR のコメントで取り込みを頼む
- TKP-R3.3 Given どの段でも When AI が PR にコメントを書く Then 本文を「承認」で始めない（AI と TL が同じアカウントのとき、承認と見分けられなくなるため）

### 要件 TKP-R4: システムは、だれの番かを PR の状態で数え、進みの表（`hirai-task load`）と全体像（`hirai-task board`）に出す
- TKP-R4.1 Given 開いている PR が Draft でなく、検査が緑で衝突が無い When 進みの表・全体像を出す Then 「取り込み（TL の番）」に数える。Draft の PR は取り込みに数えない
- TKP-R4.2 Given Draft の PR に「設計を TL に渡す」で始まるコメントがあり、そのあとに TL の承認（「承認」で始まるコメント・ラベル「TL 承認済み」・「記録:」で始まる会話の承認の記録のどれか）が無い When 出す Then 「設計の承認（TL の番）」に数える（「設計を TL に渡す」の書き出しは仮置き）
- TKP-R4.3 Given 上の 2 つのどちらでもない Draft の PR When 出す Then 「エンジニアの番（Draft）」に数える（作者ごと）
- TKP-R4.4 Given `design-and-feature` の設計の PR（base が既定の branch でない）が Draft でなく、TL の承認が無い When 出す Then 「設計の承認（TL の番）」に数え、承認があれば「取り込み（TL の番）」に数える
- TKP-R4.5 Given 会話の始め When 進みの表を入れる Then 1 行目の「あなたの番」の内訳に「設計の承認」を足す（承認・設計の承認・裁定・取り込み）

### 変更された要件

### 削除された要件

## 3. 変える上の層の現在形

- `skills/github-project/SKILL.md:11`「PR は feature ごとに 1 本にしてその feature の task を全部閉じる」
- `rules/code.md:40`「1 PR = 1 feature: 実装者は、1 つの feature（台帳の形は 1 つの task ファイル）の完了条件を 1 PR にする。差分が 500 行を超えるなら feature を割って下の PR から積み」
- `commands/commit.md:46-51`（承認が要る操作）・`commands/finish-task.md:98`・`rules/core.md:7`: `gh pr merge` は user が承認したら AI が打つ
- `commands/commit.md:59-60`「1 PR = 1 feature（台帳の形は 1 task）」「`gh pr create --title <題> --body-file <file>`」（`--draft` が無い）
- `commands/finish-task.md:27`「`baseRefName` が既定ブランチでない……なら……停止する」（2 本の形の設計の PR は base が機能の branch になる）
- `commands/new-draft.md:47-48`「user がチャットで承認したら……」「その PR の merge を承認とみなす」
- `templates/draft.md:17`「approved_at は設計の PR を出したら『<merge を頼む日>（PR #<この PR の番号> の merge で承認）』と書き」
- `docs/rules-reference/approval-view.md:13`・`glossary.md:64`「設計メモの承認を設計の PR の merge で受けることはある」
- `bin/hirai-task:3689`（`_HISTORY_APPROVAL_RE`）・`:4999-5017`（`fetch_closed_prs`・`is_design_pr`）: 承認の履歴と設計の PR の見分けが「merge」と「base が既定の branch」を前提にしている

## 4. 先行例

- RMP（heyapro-app）の ADR-0815: 割り振り 1 = feature 1 = 作業ツリー 1 = PR 1 本（日数で feature を割る決まりは採らない）
- RMP の PR #2199（ADR-0907〜0928）: 設計の PR（設計の branch → 機能の branch）と機能の PR（機能の branch → 幹）の 2 本・GitHub で止める。2026-11-30 に保留（人が増えたときに再開する予定）
- RMP の ADR-0536: 承認アカウントは AI の PR の作者と同じで Approve を押せない

## 5. 案

| 案 | 中身 | 採らない理由 |
|---|---|---|
| A 設定で選ぶ（推奨） | `TKM_HARNESS_PR` = `feature`（既定）/ `design-and-feature` | — |
| B 1 本だけ | 今のまま | 2 本へ移るとき手で全部書き換える |
| C 2 本だけ | 2 本に固定 | RMP でも保留。人が少ないうちは重い |

承認の受け方と、AI が取り込まないことは、どの案でも同じ。

## 6. 採用

A。

## 7. 範囲

- 入れる: 設定 `pr` の読み書き・手順の文の分岐・設計の承認の受け方・AI がしないこと・開始時の表示・検査
- 入れない: GitHub の ruleset・ラベル・CODEOWNERS・承認の検査（RMP も保留。ラベル「TL 承認済み」は導入先が作ったときだけ読む）、branch の名前の決まり（別の提案）、feature を日数で割る決まり

## 8. リスク

- 未決: GitHub の Approve も承認として数えるか（資料はコメント「承認」とラベル「TL 承認済み」）。既定は数えない（仮置き）
- 未決: `feature` の形で `Closes` を本文に書く時期（Draft の PR を開いた時点で task がレビュー中に動く）。既定は「実装を積んでから書く」（仮置き）
- 未決: `commands/commit.md:59`・`rules/code.md:40` の「差分が 500 行を超えるなら feature を割って、下の PR から積む」を残すか（決まったことは「小さい PR は作らない」）。既定は残す（仮置き）
- 会話での承認も受ける（仮置き）。user が会話で明示した承認は、AI が PR に「記録: …」で始まるコメントで残す（本文を「承認」で始めない）。`commands/commit.md`・`commands/new-draft.md`・`skills/github-project/SKILL.md`・TKP-R2.2 は同じ言い方にする
- 未決: TL のコメント「承認」を書き手で見分ける手段（TL の GitHub の名前を置く設定が無い）。当面は TKP-R3.3 で AI が「承認」で始まるコメントを書かないことで見分ける（仮置き）
- AI が merge を打たなくなるので、今まで AI に取り込ませていた導入先は、人の手が 1 つ増える
- 2 本の形は動かした実績が無い。最初に使う導入先で 1 本通してから既定を変えない

## 9. 出し方と戻し方

- 出し方: tkm-harness の PR 1 本（4.7.0）。導入先は `/tkm-harness:update` のあと、必要なら `/tkm-harness:config pr design-and-feature`
- 戻し方: 設定を消す（`feature` に戻る）。プラグインごと戻すなら 4.6.x を入れ直す

## 10. 完了条件

- `bash tests/smoke.sh` と `python3 -I scripts/hirai_task_selftest.py` が exit 0
- 設定なし・`feature`・`design-and-feature`・未知の値の 4 通りと、`tasks: ledger` で `design-and-feature` の 1 通りで、`harness_pr_form` と開始時の 1 行目が期待どおり（壊して FAIL を見てから採る）
- `grep -rn "merge を承認とみなす\|merge で承認\|merge で受け" commands templates skills rules docs/rules-reference` が 0 件
- `grep -rn "gh pr merge" commands rules skills` の行が、どれも「AI は打たない」側の文

## 11. task

### 11-1. 位置と前後

- 入る wave: —（ハーネスの改善。この提案だけで閉じる）
- 止める依存: なし
- この設計を待つ既存 task: 導入先の .claude/rules/tasks.md の直し
- 変える既存 task: なし
- 重なりを見る言葉: 「1 PR = 1 feature」「merge で承認」「gh pr merge」「Draft」「approved_at」

### 11-2. impact の出力

未実行（承認のあと `hirai-task impact` で出す）。

### 11-3. 表

| id | kind | stream | 題名 | 親 | 止める依存 | 要件 | 完了条件 |
|---|---|---|---|---|---|---|---|
| TKP-1 | 実装 | harness | 設定 `pr` を読み書きする（`scripts/tasks-path.sh` の `_harness_item_up`・`_harness_item_hc`・`harness_settings_set`:555 に `pr`、`harness_pr_form` を足す。`bin/hirai-task` の `_harness_setting`・`_HC_KEYS`:5979） | — | — | R1.3・R1.5 | 4 通りの値で `harness_pr_form` が期待どおり |
| TKP-2 | 実装 | harness | 開始時の 1 行目に `pr: <値>`（`hooks/session-start.sh:164`。台帳の形の断りも同じ行。行は増やさない） | — | TKP-1 | R1.1・R1.4 | smoke の行数の数えが通る |
| TKP-3 | 文書 | harness | `commands/config.md`（argument-hint・一覧の 8・変更の 8）に `pr` | — | TKP-1 | R1.5 | `/tkm-harness:config pr design-and-feature` で書ける |
| TKP-4 | 文書 | harness | `commands/commit.md`「PR を作る」: 形で分ける。`feature` は設計 draft を積んだ PR を `gh pr create --draft` で出す。`design-and-feature` の設計の PR は base を機能の branch に | — | TKP-1 | R1.2・R2.1 | 文がある |
| TKP-5 | 文書 | harness | `commands/finish-task.md` 手順 2: `design-and-feature` の設計の PR は base = 機能の branch を通す | — | TKP-1 | R1.2 | 文がある |
| TKP-6 | 文書 | harness | `commands/start-task.md` 手順 5: `design-and-feature` のときだけ機能の branch を既定の branch から作る | — | TKP-1 | R1.2 | 文がある |
| TKP-7 | 文書 | harness | `commands/new-draft.md` 手順 6・7・`templates/draft.md:17`・`commands/new-task.md`: 承認は PR の上（コメント「承認」かラベル「TL 承認済み」）。`approved_at` と §12 の書き方 | — | — | R2.1・R2.3 | grep が 0 件 |
| TKP-8 | 実装 | harness | `bin/hirai-task`: `_HISTORY_APPROVAL_RE`:3689 が新しい履歴の行を読む（今の「merge で承認」も読み続ける）。`fetch_closed_prs`・`is_design_pr`:4999-5017 が base を既定の branch に絞らずに設計の PR を拾う | — | TKP-7 | R2.1・R1.2 | selftest に 2 件足して通る |
| TKP-9 | 文書 | harness | `skills/github-project/SKILL.md:11・20-24`・`docs/rules-reference/approval-view.md:3-13`・`glossary.md:64`・`approval-template.md:24・257・259`・`project-setup.md:17`・`task-ledger.md:10`・`git-and-pr.md:94`: PR の形は設定 `pr`、設計の承認（PR の上）と着手の承認（承認ビュー）と取り込み（人）を分ける | — | — | R2.1〜R2.5 | 文がある |
| TKP-10 | 文書 | harness | `rules/code.md:40-41`: 「1 PR = 1 feature」を形で分ける | — | — | R1.2 | 文がある |
| TKP-11 | 文書 | harness | `commands/commit.md:46-55`・`commands/finish-task.md:98`・`rules/core.md:7`: `gh pr merge` を「AI は打たない。取り込みは人に頼む」に。`gh pr ready`・`gh pr review --approve`・ラベルの付与も AI がしない操作に | — | — | R3.1〜R3.3・R2.4 | grep の行がどれも「打たない」側 |
| TKP-12 | 検査 | harness | `tests/smoke.sh`・`scripts/hirai_task_selftest.py`: 5 通りの値・「merge で承認」が無いこと | — | TKP-1〜TKP-11 | R1・R2 | exit 0。壊して FAIL を見る |
| TKP-13 | 文書 | harness | `CHANGELOG.md`・`VERSION`・`.claude-plugin/plugin.json`・`.claude-plugin/marketplace.json`（`plugins[0].version`・`metadata.version`）・`README.md` を 4.7.0 に | — | TKP-12 | — | smoke case 9 が通る |
| TKP-14 | 実装 | harness | 番の数え（R4）: `bin/hirai-task` の PR の読み（`_LOAD_PR_NODE` に labels と comments の頭）・`scripts/hirai_load.py` の `turn_rows`・`scripts/hirai_board.py` の `your_turn`・`hooks/session-start.sh` の「あなたの番」の内訳・`commands/commit.md` と `commands/board.md` の渡し方の書き出し「設計を TL に渡す」 | — | TKP-1 | R4 | selftest に 4 通り（取り込み・設計の承認・エンジニアの番・2 本の形の設計の PR）を足して通る |

## 12. 履歴

- 2026-12-01 起案
- 2026-12-01 承認（PR #14 の上のコメント。TL の会話での答えを AI が「記録: …」のコメントで残した。§8 の仮置き）
