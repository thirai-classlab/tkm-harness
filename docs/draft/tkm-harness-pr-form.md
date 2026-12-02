# PR の形を設定で選べるようにし、承認を PR の Approve にする（4.7.0）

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

決まったこと（導入先のテックリード。2026-12-01・2026-12-02。2026-12-02 の分が正）:
- PR は feature ごとに 1 本にする（RMP の ADR-0815 の「割り振り 1 = feature 1 = 作業ツリー 1 = PR 1 本」と同じ。ADR-0815 の「1 日で終わらない feature は割ってから振る」は採らない）
- PR の形（1 本か 2 本か）は、`.claude/settings.json` に置く設定で選べるようにする
- 承認は PR の Approve。merge は取り込みで、承認とは別の行為（2026-12-02）
- 「エンジニア OK」の段は無い。PR は Draft で出し、AI が TL にレビューを頼み（`gh pr edit <n> --add-reviewer <TL>`）、TL が GitHub の Approve を押せば承認。ラベルは使わない（2026-12-02）
- 流れ: 設計 draft を積んだ Draft の PR → AI が TL にレビューを頼む → TL が Approve（設計の承認。AI は `approved_at` を書く）→ 同じ PR に構築 → AI が同じ TL にもう一度頼む（再依頼。`gh pr edit <n> --add-reviewer <TL>` で、一度 Approve した TL を依頼の一覧に再び足す）→ TL が Approve → TL が Ready for review にして squash で取り込む。AI は承認・Draft を外す・取り込む・検査を緩める・戻せない操作・秘密の値を出す、をしない（2026-12-02）
- TL がだれかは、プロジェクト単位の設定 `TKM_HARNESS_TL`（`.claude/settings.json` の env。GitHub の login。新しい項目。読み方・書き方・一時の上書き `HC_TL` は既存の項目と同じ。未設定のときは番の数えで TL を見分けない）（2026-12-02）
- 作者が TL の PR（TL が自分で AI を動かした PR）は、GitHub が作者へのレビュー依頼（API が 422「Review cannot be requested from pull request author.」を返すのを実測した）と自分の Approve を受け付けない。この PR では依頼を出さず、TL は会話で承認し、AI が PR に「記録: …」で始まるコメントを残す（承認の記録）（2026-12-02）
- feature は日数では割らない（小さい PR は作らない）

## 1. 問題

### 提案: 設定 `TKM_HARNESS_PR` で PR の形（`feature` = 1 本・既定 / `design-and-feature` = 2 本）を選べるようにし、どちらの形でも承認を TL の Approve で受け（TL は設定 `TKM_HARNESS_TL`）、取り込み（merge）は TL がする

**決めること**: この形で 4.7.0 を作るか。**推奨**: 承認する

**目的**: 導入先が、今は 1 feature 1 PR で進め、人が増えたら設定 1 行で 2 本の形に移れる。どちらでも、設計の承認が「いつ・だれが」PR の上に残り、取り込みと混ざらない

**位置**: ハーネスの改善。tkm-harness の PR 1 本（4.7.0）

**承認すると**: §11-3 の 14 件を直す。何も書かないリポは、PR の本数は今と同じ（`tasks: github-project` は feature ごとに 1 本、台帳の形は task ごとに 1 本）。ただし AI は merge を打たなくなる（取り込みは人）。戻せる（設定を消すか、この PR を戻す）

**しないと**:
- 2 本の形へ移るとき、手順の文を手で全部書き換えることになる（今の文は 1 本だけ: `skills/github-project/SKILL.md:11`・`commands/commit.md:59`・`rules/code.md:40`）
- 設計の承認が「merge を承認とみなす」のまま残り（`commands/new-draft.md:48`・`templates/draft.md:17`）、承認と取り込みが混ざる
- AI が、承認を取ったあと merge を打つ手順が残る（`commands/commit.md:46-51`・`commands/finish-task.md:98`・`rules/core.md:7`）

**注意**: 2 本の形は動かした実績が無い（RMP でも保留中）。手順の文だけを足し、GitHub の設定（ruleset・CODEOWNERS・承認の検査）は作らない

## 2. 目指す状態

### 追加された要件

### 要件 TKP-R1: システムは、設定 `pr` の値で PR の形を決める
- TKP-R1.1 Given `TKM_HARNESS_PR` が無い When 会話を開く Then 開始時の 1 行目に `pr: feature` が出て、PR の本数は今と同じ（`tasks: github-project` は feature ごと、台帳の形は task ごと。base は既定の branch）
- TKP-R1.2 Given `TKM_HARNESS_PR=design-and-feature` When `/tkm-harness:commit` で PR を作る Then 設計の PR は base を機能の branch に、機能の PR は base を既定の branch にする
- TKP-R1.3 Given 値が `feature`・`design-and-feature` のどちらでもない When 読む Then `feature` として扱う
- TKP-R1.4 Given `tasks: ledger` で `design-and-feature` When 会話を開く Then `feature` として扱い、開始時の 1 行目を `pr: feature（台帳の形では 2 本の形を使わない）` にする（行は増やさない）
- TKP-R1.5 Given どの値でも When `/tkm-harness:config pr <値>` Then `harness_settings_set` が settings.json の env の `TKM_HARNESS_PR` に書く（2 つの値のほかは rc 2 で書かない）

### 要件 TKP-R2: システムは、承認を PR の上の TL の Approve で受け、着手の承認と取り込みと分ける
- TKP-R2.1 Given `feature` の形で、feature が着手可になり `hirai-task start` で進行中の Draft の PR に設計 draft を積んだ When AI が `gh pr edit <n> --add-reviewer <TL>` で依頼し、TL が Approve を押す Then AI は設計 draft の `approved_at:` を `<日付>（PR #<n> の Approve）` にし、§12 に `- <日付> 承認（PR #<n> の Approve）` を足してから、同じ PR に実装を積む
- TKP-R2.2 Given TL の Approve が無い（作者が TL の PR は「記録: …」のコメントも無い） When AI が実装を積もうとする Then 積まずに、PR のコメントでエンジニアに渡す
- TKP-R2.3 Given 起票の元になる設計 draft（`new --from-table`）を Draft の PR で出した When TL が Approve する Then AI は `status: 承認`・`approvals:` の段・`approved_at:` を書き、merge を待たずに起票してよい。feature を着手可にするのは今までどおり人（承認ビュー）
- TKP-R2.4 Given 実装を積み終えた When AI が同じ TL にもう一度頼み、TL が Approve する Then 取り込み（Ready for review にして squash で merge）は TL がする。merge を承認と書かない
- TKP-R2.5 Given 作者が TL の PR（TL が自分で AI を動かした PR） When 設計か実装を承認に回す Then AI は依頼を出さず（GitHub が作者への依頼を断る）、TL が会話で承認し、AI が PR に「記録: …」で始まるコメントを残す。`approved_at:` は `<日付>（PR #<n>。会話の承認の記録）`、§12 は `- <日付> 承認（PR #<n>。会話の承認の記録）`

### 要件 TKP-R3: AI は、承認する・Draft を外す・取り込む・検査を緩める・承認なしに戻せない操作をする・秘密の値を出す、をしない
- TKP-R3.1 Given 設計か実装を積み終えた When 確かめに回す Then AI は `gh pr edit <n> --add-reviewer <TL>` で TL に頼み、Draft は外さない（外すのは TL）
- TKP-R3.2 Given 取り込める状態の PR When AI が見た Then `gh pr merge`・`gh pr ready`・`gh pr review --approve` を打たず、TL に頼む
- TKP-R3.3 Given TL が未設定 When AI が依頼先を決められない Then 依頼を出さず、user に TL を聞いて `/tkm-harness:config tl <login>` を案内する

### 要件 TKP-R4: システムは、だれの番かを PR の状態で数え、判定は Python の 1 か所（`pr_turns`）にして、進みの表（`hirai-task load`）・全体像（`hirai-task board`）・開始時の 1 行に出す
- TKP-R4.1 Given レビュー依頼に TL がいる PR（Draft でも） When 数える Then 「レビュー（TL の番）」
- TKP-R4.2 Given TL の最新の Approve／変更依頼（コメントだけのレビューは数えない）が Approve で、それが最後の commit より後（日付が無い古い控えは今の判定）で、そのあとに TL への依頼が無く、本文に `Closes` がある PR（作者は問わない） When TL の会話（読んだ人が TL）で数える Then 「取り込み（TL の番）」。TL でない人の会話には数えない
- TKP-R4.3 Given 作者が TL の PR（依頼が無い） When 数える Then 「作業中（TL 自身）」で、TL の番に入れない。ただし最後のコメントが「記録:」で始まり、それが最後の commit より後で、`Closes` がある PR は「取り込み」
- TKP-R4.4 Given 上のどれでもない Draft の PR When 数える Then 「エンジニア（AI）の番」（作者ごと）。Draft でないどれでもない PR は数えない
- TKP-R4.5 Given 設定 `pr` が `design-and-feature` の設計の PR（base が既定の branch でない） When TL が Approve した Then `Closes` が無くても「取り込み」。`feature` の形で積み上げた PR（base が既定の branch でない）は普通の PR として数える
- TKP-R4.6 Given TL が未設定 When 数える Then TL の番（レビュー・取り込み・作業中）は数えず、Draft はエンジニアの番
- TKP-R4.7 Given 会話の始め When 開始時の 1 行を出す Then 「あなたの番」の内訳は「承認・レビュー・裁定・取り込み」（控えに数があるとき）。数は `hirai-task line --refresh` の背景の子が `pr_turns` で数えて控えに書く（jq では数えない）
- TKP-R4.8 Given 全体像（`board --summary`） When 出す Then 「レビュー（PR の Approve 待ち）」はレビューに当たる PR、「レビュー中（PR の merge）」は取り込みに当たる PR を PR の番号で出す（TL が未設定、または番を数えられない＝load の控えが無いときは、status が レビュー中 の task 全部）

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
- 入れない: GitHub の ruleset・CODEOWNERS・承認の検査（RMP も保留。承認の印にラベルは使わない）、branch の名前の決まり（別の提案）、feature を日数で割る決まり

## 8. リスク

- 決まった: 承認は GitHub の Approve（2026-12-02）。コメント「承認」で承認する決まりと、「設計を TL に渡す」の書き出しは無くした
- 未決: `feature` の形で `Closes` を本文に書く時期（Draft の PR を開いた時点で task がレビュー中に動く）。既定は「実装を積んでから書く」（仮置き）
- 未決: `commands/commit.md:59`・`rules/code.md:40` の「差分が 500 行を超えるなら feature を割って、下の PR から積む」を残すか（決まったことは「小さい PR は作らない」）。既定は残す（仮置き）
- 会話の承認は、作者が TL の PR だけ（GitHub が依頼と自分の Approve を断るため）。TL が会話で承認し、AI が PR に「記録: …」で始まるコメントを残す（2026-12-02）。ほかの PR は Approve だけ
- 決まった: TL がだれかは設定 `TKM_HARNESS_TL`（2026-12-02）。コメントの書き手で見分ける必要は無くなった（Approve は GitHub が書き手を持つ）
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
| TKP-7 | 文書 | harness | `commands/new-draft.md` 手順 6・7・`templates/draft.md:17`・`commands/new-task.md`: 承認は PR の Approve（作者が TL の PR は会話の承認の記録）。`approved_at` と §12 の書き方 | — | — | R2.1・R2.3 | grep が 0 件 |
| TKP-8 | 実装 | harness | `bin/hirai-task`: `_HISTORY_APPROVAL_RE`:3689 が新しい履歴の行を読む（今の「merge で承認」も読み続ける）。`fetch_closed_prs`・`is_design_pr`:4999-5017 が base を既定の branch に絞らずに設計の PR を拾う | — | TKP-7 | R2.1・R1.2 | selftest に 2 件足して通る |
| TKP-9 | 文書 | harness | `skills/github-project/SKILL.md:11・20-24`・`docs/rules-reference/approval-view.md:3-13`・`glossary.md:64`・`approval-template.md:24・257・259`・`project-setup.md:17`・`task-ledger.md:10`・`git-and-pr.md:94`: PR の形は設定 `pr`、承認（PR の Approve）と着手の承認（承認ビュー）と取り込み（TL）を分ける | — | — | R2.1〜R2.5 | 文がある |
| TKP-10 | 文書 | harness | `rules/code.md:40-41`: 「1 PR = 1 feature」を形で分ける | — | — | R1.2 | 文がある |
| TKP-11 | 文書 | harness | `commands/commit.md:46-55`・`commands/finish-task.md:98`・`rules/core.md:7`: `gh pr merge` を「AI は打たない。取り込みは人に頼む」に。`gh pr ready`・`gh pr review --approve` も AI がしない操作に | — | — | R3.1〜R3.3・R2.4 | grep の行がどれも「打たない」側 |
| TKP-12 | 検査 | harness | `tests/smoke.sh`・`scripts/hirai_task_selftest.py`: 5 通りの値・「merge で承認」が無いこと | — | TKP-1〜TKP-11 | R1・R2 | exit 0。壊して FAIL を見る |
| TKP-13 | 文書 | harness | `CHANGELOG.md`・`VERSION`・`.claude-plugin/plugin.json`・`.claude-plugin/marketplace.json`（`plugins[0].version`・`metadata.version`）・`README.md` を 4.7.0 に | — | TKP-12 | — | smoke case 9 が通る |
| TKP-14 | 実装 | harness | 番の数え（R4）: `scripts/hirai_load.py` の `pr_turns`（1 か所）・`bin/hirai-task` の PR の読み（`reviewRequests`・`latestReviews`）と `line --refresh` の背景の子・`scripts/ghp-path.sh`（jq の判定を消す。`harness_ghp_write_turns`）・`scripts/hirai_board.py` の `your_turn`・`commands/board.md`・`skills/github-project/SKILL.md` | — | TKP-1・TKP-15 | R4 | selftest に場合（レビュー依頼中・Approve 後の再依頼・Approve 済みで Closes あり・作者が TL・TL 未設定・積み上げた PR・古い控え）を足して通る |
| TKP-15 | 実装 | harness | 設定 `tl`（`TKM_HARNESS_TL`。`harness_tl`・`harness_settings_set tl`・`HC_TL`）と `commands/config.md`・README の設定の表 | — | TKP-1 | R1・R3.3 | `harness_tl` が読み・書く。不正な login は rc 2 |

## 12. 履歴

- 2026-12-01 起案
- 2026-12-01 承認（PR #14 の上のコメント。TL の会話での答えを AI が「記録: …」のコメントで残した。§8 の仮置き）
- 2026-12-02 ラベルで管理しないと決めた（テックリード）。承認の印にラベル（「TL 承認済み」ほか）を使わない。番の数え（R4）もラベルを読まない
- 2026-12-02 承認の受け方を決め直した（テックリード）。「エンジニア OK」の段は無い。PR は Draft で出し、AI が `gh pr edit <n> --add-reviewer <TL>` で TL に頼み、TL が GitHub の Approve を押せば承認。実装を積んだら同じ TL にもう一度頼み、2 度目の Approve のあと TL が Ready for review にして squash で取り込む。TL は設定 `TKM_HARNESS_TL`。作者が TL の PR は依頼を出せない（API が 422）ので、TL が会話で承認し、AI が「記録: …」のコメントを残す。コメント「承認」で承認する決まりと「設計を TL に渡す」の書き出しは無くした。番の数え（R4）は判定を Python の `pr_turns` の 1 か所にし、開始時の 1 行の jq は消した
