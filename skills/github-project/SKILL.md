---
name: github-project
description: GitHub Project でやること（wave・feature・task の issue と Status）を読む・書くとき、hirai-task や gh issue を使う前に読む。「進捗を見せて」「進捗は?」「タスクの状況」「だれが何をしている?」と聞かれたとき（スマートフォンからも）と、task の割り振り・着手・完了のときにも読む。正本（欄が正・本文の節は資料）・3 段・Status 8 値・着手の承認（ボードの着手可か TL の会話の承認）・完了条件・書き込みはメイン専任・承認カード・進みと割り振りの表（hirai-task load）の決まり。
---

# GitHub Project でのやること管理

`rules/tasks.md`（T1）の `paths:` は `docs/` の書類にしか当たらず、`hirai-task` と `gh` だけで進む作業では読まれない。そのため GitHub Project の形の規範はこの skill に置く（v2.7.0 で `tasks.md` から移した）。

- **正本は Project**: メインエージェントは、やることの正本を GitHub の issue と Project に置き、着手前に `hirai-task show <n>` で Status・種別・親・blocked by・Assignees を欄から読んでから、`gh issue view <n>` で本文を読む。本文の節（「担当（案）」「依存（計画の id）」・チェックリスト・承認カード）は資料で、欄と違えば欄が正 ／ 例: `hirai-task ready` で着手できる issue を出す ／ 失効: 外部トラッカー（Asana / Jira）に正本を移したとき
- **3 段**: メインエージェントは、仕事を wave → feature → task の 3 段（項目「種別」と sub-issue）で組み、PR の形は設定 `pr`（`TKM_HARNESS_PR`）で決める。既定の `feature` は feature ごとに 1 本でその feature の task を全部閉じ、`design-and-feature` は 1 つの feature に設計の PR（base は機能の branch）と機能の PR（base は既定の branch）の 2 本を出す ／ 例: `feature` の形なら feature #10 の PR の本文に `Closes #11`・`Closes #12` を書く ／ 失効: なし
- **Status は 8 値**: メインエージェントは、Status を次の 8 値で扱う。承認待ち / 着手可 / 判断待ち / 依存待ち / 進行中 / レビュー中 / 完了 / 保留。レビュー中と完了は原則として組込の自動化が動かす（進行中・レビュー中・空 のまま閉じた task は `today` が 完了 にする）。自動化が動かない PR（既定の branch 以外向け）のときだけ `hirai-task review <n>` で レビュー中 にする ／ 例: 既定の branch 向けの PR は出せばレビュー中になる ／ 失効: なし
- **feature の着手可はボードか TL の会話の承認で**: メインエージェントは、承認待ちの feature を、人がボードで「着手可」にするか TL が会話で着手を承認するまで待つ。TL が会話で承認したときだけ `hirai-task set <n> Status 着手可 --approved "<出どころ>"` を打つ（TL の gh だけ。承認者の一覧 `TKM_HARNESS_APPROVERS` は設計の承認だけで、ここには効かない・承認待ちからだけ。先に AI の印つきの「記録: 会話の承認で着手可にした（出どころ: …）」を issue に残してから Status を書く。TL でない gh・承認待ち以外の Status からは exit 2） ／ 例: feature が着手可で、未完了の blocked by が無ければ（先の wave が出ていなくても。着手可が wave の門を越えてよいの意思表示）、子の task はあとから足したものも `hirai-task start` で着手してよい（feature が承認待ちの間は呼ばない） ／ 失効: なし
- **完了条件は検証可能に**: メインエージェントは、issue の完了条件を再現コマンドか観察可能な事実で書く ／ 例: 「ログイン E2E が green」「`GET /health` が 200 を返す」 ／ 失効: なし
- **書き込みはメイン専任**: サブエージェントは issue を読むだけにし、Status や本文の変更は結果報告でメインに返す ／ 例: 報告に「#12 完了、Status を 完了 へ」と書く ／ 失効: なし
- **見回りの時機**: メインエージェントは、会話の最初に `hirai-task today`、自分が出した PR の merge の直後に `hirai-task after-merge <PR 番号>` を回す ／ 例: 新しい会話の最初の操作は `today` ／ 失効: 正本を GitHub 以外へ移したとき
- **見回りが書くもの**: `today` は align・close-parents に加え、閉じたのに Status が 完了 でない task のうち、今の Status が 進行中・レビュー中・空 で、[操作]・[User] でない task（この repo の行だけ）へ Status=完了 だけを書く（[操作]・[User] と、ほかの Status のまま閉じた行は stuck に番号と題を出すだけ。書く直前に読み直して書く相手でなければ飛ばし、1 回 5 件・45 秒まで、残りは次の today。書けない 1 件は理由を出してほかを続け、rate limit・権限の 403 なら残りを打ち切る。align と同じ許可 `- today は書かない: はい` に従う。today に `--json` は無い。close-parents は子が全部閉じた feature だけを閉じ、本文に未チェックの `- [ ]` が残る feature と wave は閉じない） ／ 例: `完了にした: #1（進行中 → 完了）題` ／ 失効: 正本を GitHub 以外へ移したとき
- **見回りが出す警告**: メインエージェントは、today の orphans が出す種別なしの行に「直す: `hirai-task set <n> 種別 task（feature・wave・設計メモならその値）`」を見たら、その行が feature・wave・設計メモなら種別をその値にして打つ。`set`・`start` は相手の種別が空だと同じ直し方つきの stderr に警告 1 行（止めない）。直近 7 日の `no-issue` ラベルの merge（既定の branch 向け。設計の PR もここに数える）は、issue を付け忘れた PR が混じっていないかを見る。wave-holds の「#N の子は終わった。出る条件を確かめて、ボードで wave を完了にする」「#N は閉じたが子孫 #m が未完了」は人に伝える（wave を完了にする・閉じるのは人。「出た」は wave が閉じたか完了で、子孫の task が完了・保留だけのもの。本文の「出る条件のコマンド」の行は読まない。常設の wave は保留にすれば出ない） ／ 例: `no-issue の merge（7 日）3 件: #11・#12・#13` ／ 失効: 正本を GitHub 以外へ移したとき

## 承認の場所とカード（v2.8.0）

承認は 3 つに分かれる。設計の承認は PR の Approve（PR は Draft で出し、AI が `gh pr edit <n> --add-reviewer <TL>` で TL にレビューを頼み、TL が GitHub の Approve を押したら承認。TL は設定 `TKM_HARNESS_TL`。設定 `TKM_HARNESS_APPROVERS`（カンマ区切りの login）があれば、一覧のだれの Approve でも設計の承認で、作者が TL の PR は一覧のほかの人に頼める（着手可は TL だけ）。ラベルは使わない。実装を積んだら同じ TL にもう一度頼み、2 度目の Approve のあと TL が Ready for review にして squash で取り込む。作者が TL の PR は依頼を出せないので、TL が会話で承認し、AI が PR に「記録:」で始まり、承認を受けた時点の PR の head を `head <40 桁の oid>` で書いたコメントを残す）、着手の承認は Project の Status=着手可（人が承認ビューで動かすか、TL の会話の承認を受けて AI が `set … --approved` で書く）、取り込み（merge）は TL がする。取り込みは承認ではなく、AI は承認する・Draft を外す・`gh pr merge` を打つ、をしない。

設計の承認は `hirai-task`（`new --from-table`・`new --from-draft`・`coverage`・`design-merge`）が PR から読む。draft の `approvals:`（段ごと）か `approved_at:` の PR 番号の PR で、承認者（`TKM_HARNESS_APPROVERS` の全員。無ければ TL）の APPROVED のレビューか、作者が TL の PR に TL が書いた「記録:」（書き換えていないもの。`head` の oid はその PR の commit）の時点の draft と今の draft を、`status`・`approved_at`・`approvals`・`merged_into` と §12 履歴を除いて比べ、同じなら承認と数える。draft の `approved_at` は写しで、PR 番号が無ければ「承認の PR が無い。PR に Approve か『記録:』を残してから」、`TKM_HARNESS_TL` も `TKM_HARNESS_APPROVERS` も無ければ「TL も承認者も未設定なので承認を読めない（…）」で起票を断る。承認のあとで中身が変わったら TL（承認者があれば、作者でない承認者）にもう一度頼む。

4.8.0 より前の形「（PR #<n> の merge で承認）」は、PR #n が merge 済みでその draft を変えていれば承認と数える（その形では merge が承認だった。中身は比べない）。

- **着手の承認は承認ビューで受ける**: メインエージェントは、承認待ちの feature と `[操作]` の承認カードの「決めること」「推奨」を項目「ひとこと」「推奨」に置く（本文のカードが雛形でなければ `hirai-task new` が書く。項目が空なら `hirai-task card <n> --sync` で本文から写す）。項目が正で、本文のカードは資料（項目が入っていると `--sync` は書かず、本文と違えば「本文のカードが項目と違う（項目が正。本文は資料）」と出す） ／ 例: 会話では「承認ビューに 3 件あります（推奨: 承認する 2・承認しない 1）」と件数を伝える ／ 失効: 承認を別の場（会議・外部の道具）に移したとき
- **承認ビューの答えを拾う**: メインエージェントは、会話の最初に `hirai-task comments` で承認ビューの答え（承認しない・直して出し直す・条件つき）を拾い、カードと本文の承認の記録を直す ／ 例: 「直して出し直す: 範囲を画面 1 つに」→ 本文のカードを直し、ボードで項目「ひとこと」「推奨」を空にしてから `--sync`（項目が入っていると書かない） ／ 失効: なし
- **着手は承認のあとに**: メインエージェントは、承認待ちの feature の子の作業を、feature が着手可になってから PR にする ／ 例: feature #12 が承認待ちなら #12 のカードを出して待つ ／ 失効: なし
- **箱をカードに合わせる**: メインエージェントは、判断待ちには判断カードのある問いだけを置き、人が行う作業は `[User]`（人の作業カード）、人の権限で AI が行う操作は `[操作]`（承認カード）にする ／ 例: 外部の申込を待つ issue は `[User]` にする ／ 失効: なし
- **`[操作]` は番号を指して進める**: メインエージェントは、承認待ちの `[操作]` を、人がボードで着手可にするか、TL の会話の承認を受けて `hirai-task set <n> Status 着手可 --approved "<出どころ>"` で着手可にしてから行う。着手可の `[操作]` は `ready` と次のタスクに出ず、ボードの「あなたの番」（操作の実行）に出るので、`hirai-task start <n>` で番号を指したときだけ進める ／ 例: 「#41 の操作の実行を始める」→ `hirai-task start 41` ／ 失効: なし
- **答えが出た判断はその日に閉じる**: メインエージェントは、判断待ちの問いに答えが出たら、出どころ（会議・PR・ADR）を本文に書いてその日のうちに閉じる ／ 例: 「PR #46 で決着。案 A を採用」と書いて閉じる ／ 失効: なし
- **要判断で止まったら判断待ち**: `hirai-task start` は、着手可の task の読む束に止める `[要判断: …]` があると、Status を判断待ちに書いて exit 2 で止まる。メインエージェントは、判断の issue を blocked by に張り（gh で）、決まったら人がボードで着手可に戻すのを待つ（会話の承認でも、判断待ちからは着手可にしない） ／ 例: `today`・`coverage` が「判断待ちにする: hirai-task set <n> Status 判断待ち」を添えた task は、その 1 行を打つ ／ 失効: なし
- **カードは今日の分から書く**: メインエージェントは、会話の最初に `hirai-task card --lint` の件数を伝え、カードを書くのは今日着手するものと期限の近い判断に絞る ／ 例: 「カードの抜け: 承認 12・判断 16。今日は #12 と #40 を書く」 ／ 失効: なし

## 進みと割り振りの表（進捗を聞かれたとき）

`hirai-task load` が、GitHub Project の issue・PR・CI の実物から表を出す（読むだけ。`--json` は同じ材料の機械可読）。「どこで何件止まっているか」は `/tkm-harness:board`（件数と止まり）、`load` は進み（%）と、だれが何をどの順でしているか。

- **表はそのまま貼る**: メインエージェントは、`hirai-task load` の出力を言い換えず、数え直さず貼る ／ 例: 「進捗を見せて」に `hirai-task load` の出力だけを返す ／ 失効: なし
- **表を出すのは 4 つの時機だけ**: メインエージェントは、新しい task を振ったとき（着手を含む）・完了したとき・進捗の確認を頼まれたとき・task に進捗があったとき（段が上がった・止まった）に表を出し、返答のたびには出さない ／ 例: 割り振りは `hirai-task assign 40 example-dev 1` の出力の終わりに出る ／ 失効: なし
- **警告の出た task は取らない**: メインエージェントは、`start` が「ほかの人の task」と警告した task に `assign` を打たず（`assign` は Assignees を置き換えるので、ほかの人の担当を外してしまう）、ユーザーに聞く ／ 例: 「#51 は example-dev の task。開いている PR #160」→ 打たずに、どう進めるかを聞く。担当を外すと決まったときは `gh issue edit 51 --remove-assignee example-dev` ／ 失効: なし

| 時機 | 打つもの |
|---|---|
| 進捗の確認を頼まれた | `hirai-task load` |
| 新しい task を振った | `hirai-task assign <n> <GitHub の名前> [順]`（Assignees をその名前だけに置き換える。足すときは `--add`。順は Project の「着手順」へ書き、「着手順」の項目が無い Project で順を渡すと何も書かずに exit 2。外すのは `gh issue edit <n> --remove-assignee <login>`。書いた直後に読み直した Assignees と着手順を出す） |
| 着手した・完了した | `hirai-task start <n>`・`hirai-task done <n>`・`hirai-task after-merge <PR>` |
| 進捗があった | `hirai-task load --changed`（前回と比べて段・担当・順番・止まりの印が動いたときだけ出し、動いていなければ 1 行も出さず exit 3）。コーディネーターの会話では、前景の `orca orchestration check` を打つと（出力に `"messages":[]` が読める 0 件のときを除く）、hook が、段・担当・順番が動いていれば表を、いなければ「打つ」の 1 行を足す。背景で待って受けたときは出ないので、自分で打つ |

**割り振り・着手・完了のあとの表は、コーディネーターの会話だけに出る。** コーディネーターの会話は、**親（立てたコーディネーター）がいない会話**で、`tasks` が `github-project` のリポのとき。親の有無は `hirai-task is-coordinator` が、上書き `TKM_HARNESS_ROLE=coordinator|worker` > `HC_NOTIFY=off`（コーディネーターの印）> Orca が無い（親なし）> `orca orchestration worker-list` に自分の端末（`ORCA_TERMINAL_HANDLE`）が載っているか（載っていれば親がいる担当・載っていなければ親なし）の順で決める。Orca があって 2 秒で引けない・JSON が読めないときは「判定できない」で、表は入れない（`hirai-notify` は今までどおり送る）。`worker-start` 以外（`orca worktree create --agent` など）で立てた担当は worker-list に載らず「親なし」と見なされるので、その会話では `TKM_HARNESS_ROLE=worker` を付ける。板の控えが 1 本も無いときは 1 行の断り、10 分より古い控えで描くときは（`--cached` は新しくても。0 分前は言わない）表の先頭に「控えは N 分前の数です（取得 HH:MM）。取り直す: hirai-task load」の 1 行が出る。`start`・`done`・`reopen`・`review`・`set Status`・`after-merge`・`assign` が書いた変更は、書いた直後にその item を GitHub から 1 件読み直した値が、板の控えが追いつくまで表に重なる（反映が遅れていれば 2 秒おきに 3 回まで読み直す。眠る時間は合わせて 6 秒で、読み直し全体に 15 秒の締め切りがあり〔それを過ぎたら続きを読み直さない。1 回の gh の待ちは 25 秒まで〕、after-merge は閉じた issue の件数ぶんでも締め切りと Project の番号の引きを 1 つにする。それでも書いた値が返らなければ書いた値を重ね、「GitHub の反映を確かめられなかった: #n（次の load で入る）」を 1 行出す）。`--cached` は gh を叩かず、手元の控えだけを読む（板と PR の控えのどちらかが無ければ exit 3・何も出さない）。

### 会話の始まりに表が入る（コーディネーターの会話）

親がいない会話（コーディネーター）には、会話の始まり・`/clear`・圧縮のあと（SessionStart の startup・resume・clear・compact）に、`hirai-task load --cached` の表が `additionalContext` として丸ごと入る（表を出すときは GitHub を叩かない。控えの古さを 1 行添える。控えが 10 分より古ければ、背景で取り直しを 1 回だけ起こし〔ほかの会話が取り直している間と、直近の取り直しの始まりから 10 分たつまでは起こさない〕、その古さの行に「背景で取り直しています」が付く。控えが無ければ「進みの表の控えがありません（`hirai-task load` で作る）」の 1 行だけ）。担当の会話・GitHub Project で回さないリポ・親の有無を判定できないとき（1 行で断る）は入らない。`TKM_HARNESS_LOAD_ON_START=off`（settings.json の env）で止める（既定は入れる）。このほか、コーディネーターの会話では、振り出し（`orca orchestration worker-start`・`orca agent launch`・`orca worktree set --issue`・`hirai-task` / `gh-task.sh` の `assign`・`start`）、完了（`done`・`after-merge`。人が取り込んだあとは `hirai-task after-merge`）、取り込み（`gh pr merge`）・Ready（`gh pr ready`）・Approve（`gh pr review --approve`）のあとに、hook が人の画面（systemMessage）と AI の context の両方へ必ず 1 回出す（段・担当・順番が hook の前回から動いていれば全体のサマリー（wave の表を含む）と作業中の詳細、動いていなければ全体のサマリー（wave の表を含む）だけ。`assign` や `start` が自分の出力に表を出したあとでも出る。AI が出力を切っても人の画面に出る。同じ表を貼り直さない。GitHub は叩かず、`hirai-task load` が控えと一緒に書いた表の文を読むだけ。表の文が無い・読めないときは「`hirai-task load` を打って、出力を切らずに本文へ貼る」の 1 行が両方に出るので、そのとおり打って貼る）。TL が `!` で打った取り込み・Ready は、次の入力のときに同じ表が出る（`!` は hook を起こさないため）。振り出しのあとは、同じ feature のほかの開いた PR・作業ツリーの知らせ（「同じ feature #F に PR #P（branch B）がある。…その PR に積む」）が表の前に出る。このほかの時機は、上の表のとおり `assign`・`start`・`done`・`after-merge` の出力の最後と、担当からの知らせを受けたとき。

### 担当を Orca で立てるとき（担当は GitHub の Assignees、「いまやっていること」は Orca から）

- **順番は `run-current` → 無ければ `run-create` → `worker-start` → `assign`**: `orca orchestration worker-start` は、コーディネーターの端末に Run が結びついていないと `consumer_fenced`（`worker-start requires the coordinator terminal currently bound to the Task Run.`）で失敗する。先に `orca orchestration run-current --json` で確かめ、無ければ `orca orchestration run-create --objective "<目的>" --json` で作る（作ると `run-current` が Run を返す） ／ `consumer_fenced` で失敗したら、`run-create` してから打ち直す。打ち直す前に receipt の `failedStage` を見て、立ててしまった担当を二重に立てない ／ 読むだけの担当を既存の checkout に立てるときは `--worktree path:<dir>` だけにし、`--repo`・`--name`・`--display-name`・`--setup` を付けない（新しい worktree を作るときだけのオプションで、付けると `invalid_argument`） ／ 失効: なし
- **git に上げるコードを触る担当は新しい worktree に立てる**: git に上げるコードを触る担当は `orca orchestration worker-start --worktree new-child`（並べて独立に進めるなら `new-top-level`）で、担当ごとに新しい worktree を作って立てる。本体の checkout・`current`・ほかの担当と同じ `path:` には立てない（同じ checkout で検査とレビューを並べると、一時ファイルが検査を壊した例がある）。担当に渡す変更（未コミットの作業・入れたばかりのスキル）は、先にブランチへコミットしてから立てる（新しい worktree はコミットからしか作られない）。読むだけの調査・レビューは同じ worktree でもよいが、検査を回す担当とは分ける。git に上げない作業（POC・調査・生成物をリポの外に置くだけの作業）は worktree を作らなくてよい（本体の git に入るファイルは触らない） ／ 例: `orca orchestration worker-start --spec '<依頼>' --worktree new-child --agent claude` ／ 失効: なし
- **`worker-start` のすぐあとに `assign` を打つ**: メインエージェント（コーディネーター）は、`orca orchestration worker-start` で担当を立てたら、続けて `hirai-task assign <issue> <GitHub の名前> [順]` を打つ（担当の名前は GitHub の Assignees に書く。作業ツリーの名前は担当に使わない） ／ 例: `hirai-task assign 40 example-dev 1`（打たないと Assignees が空のままで、表では担当の居ないものに出る） ／ 失効: なし
- **担当は feature ごとに 1 つ**: メインエージェント（コーディネーター）は、task の担当を立てる前に `hirai-task show <n>` で親の feature を引き、同じ feature に開いた PR か作業ツリーがあれば新しく立てず、その担当（作業ツリー）に task を足して 1 本の PR に積む（`start` と振り出しの hook が「同じ feature #F に PR #P（branch B）がある」と知らせる） ／ 例: #2412 の親 #1798 に PR #2498 があれば、#2498 の担当に #2412 を渡す ／ 失効: PR の形（設定 `pr`）が feature 単位でなくなったとき
- **作業ツリーに題と番号を付ける**: メインエージェントは、担当の作業ツリーに `orca worktree set --worktree path:<path> --display-name '<#番号 短い題>' --issue <番号>` を付ける ／ 例: `--display-name '#40 通知の設定画面' --issue 40`（表の担当の名前と番号はここから出る） ／ 失効: なし
- **していることが変わったら書く**: 担当は、していることが変わったら `hirai-notify note '<いまやっていること>'` を打つ（60 字で切れる。空なら消える。Orca が無い・`notify` が off なら何もしない。`hirai-notify done` を送れたら「完了報告済み」に変わる） ／ 例: `hirai-notify note 'CI の赤を直している'` ／ 失効: なし

### 表の読み方

- **2 つのかたまり（4.4.0）**: 表は「サマリー」（全体の進み・残りの内訳・セクションの表・あなたの番）と「作業中の詳細」（自分の担当・ほかの開発者・人ごと・担当の居ないもの）に分かれ、間は空行 2 つ。`hirai-task load --summary`・`--detail` で片方だけ出る。会話の最初の hook はサマリーだけ、振り出し・完了のあとの hook は詳細だけ（頭に全体のサマリー〔wave の表を含む〕）。どの行も幅 120 桁以内。
- **表の形**: 桁をそろえた平文（Markdown の表は使わない。全角は幅 2 で数える）。1 行目は `全体 完了/全体（%）`・保留を除いた %・期限の残り件数。次に セクションごとに 1 行（完了/全体と「次のタスク」＝そのセクションで着手順がいちばん若い開いている task 1 件と、だれの番か［進行中・レビュー中・着手可・人・判断・承認待ち・依存待ち・保留］と担当者）。その次が「いま動いている」（feature・task の番号・段の語・担当）、「人ごと（開いている task）」（担当者ごと・状態ごと）、「あなたの番」（レビュー待ちの PR〔TL へのレビュー依頼が付いたもの。Draft でも〕・取り込み待ちの PR〔TL の最新のレビューが Approve で、そのあとに TL への依頼が無く、本文に `Closes` があるもの。TL の会話にだけ数える〕・判断待ち・人の作業。そのほかの Draft の PR はエンジニアの番、作者が TL の PR は「作業中（TL 自身）」として、どちらも「作業中の詳細」に出る。TL は設定 `TKM_HARNESS_TL` で、無ければ TL の番は数えない。base が既定の branch でない PR を設計の PR と見るのは `pr` が `design-and-feature` のときだけ）、最後に担当の居ないもの
- 進捗は申告でなく実物で決まる（段の語は 着手＝20／draft＝50／ready＝60／CI 緑＝70／merge 済み＝90。止まりは CI 赤・衝突の語）: 0 着手前／20 進行中・レビュー中（PR なし）／50 draft の PR／60 ready で CI が走っているか赤・検査なし／70 CI 緑／90 merge 済みで issue が開いている（Status が 完了 の開いた issue も）／100 issue が閉じた。控えに無い（新しい）issue は 0% で、完了に数えない。作業の単位は feature で、子の task の無い feature は feature 1 件をその Status で数える（本文のチェックリストの `[x]` は数えない。チェックリストは資料）
- **止まっているもの**: CI が赤・PR が衝突している task は、「いま動いている」の段の語（CI 赤・衝突）と、担当の居ないものの行の `#n（CI 赤）` に出る（draft の CI 赤は出さない）
- **担当の列**: GitHub の Assignees の名前（`TKM_HARNESS_PEOPLE` があれば表示名）から出す。順番は Project の「着手順」（Project に「担当」の項目は足さない）。自分の行は、動いている task（進行中・レビュー中）と「着手順」を付けた開いている task。Assignees の入った feature も担当の表に入る。作業ツリー（Orca）の名前は「いま動いている」の行の注にだけ出し、担当には使わない。閉じた task は出さない
- **進行中・レビュー中なのに担当の居ないもの**: Assignees が空の 進行中・レビュー中の task（作業ツリー〔Orca の一覧・`git worktree list`〕の名前に番号があっても出す。ほかの開発者の開いている PR がある行は「いま動いている」に GitHub の名前で出す）。0 件なら行ごと出さない。残さない
- **ほかの開発者の PR**: 割り振りもほかの人の Assignees も無い open の task を閉じる、自分でない人の開いている PR。「いま動いている」に担当を GitHub の名前で出す（同じ task を閉じる PR が複数あっても 1 行）
- 期限の行・本線の印は、設定があるときだけ出る。置き場は `.claude/settings.json` の `env`（読む順は settings の file（打ったリポの。環境変数は読まない）> そのリポの `.claude/mode.yml`。ホームの mode.yml は読まない）:

```json
{"env": {
  "TKM_HARNESS_LOAD_DEADLINE": "2026-12-15",
  "TKM_HARNESS_LOAD_DEADLINE_LABEL": "ベータ（12/15・エージェントのオンボーディング）",
  "TKM_HARNESS_LOAD_MAINLINE": "営業の登録",
  "TKM_HARNESS_LOAD_MAINLINE_LABEL": "ベータの本線"
}}
```

`DEADLINE` は本文に「期限: 2026-12-15」の行がある open の issue を数える（日付に触れただけの issue は数えない）。`MAINLINE` はこの語を含むセクションに印を付ける。mode.yml の `load_deadline:` などは予備として今も読む。

### Assignees（だれの task か）

`start` は、Assignees が空なら動かしている GitHub ユーザーを入れる。ほかの人（複数人を含む）が入っていたら警告を 1 行出す（その人の開いている PR も）。空でも、ほかの人の開いている PR がその task を閉じるなら、入れずに警告する。PR を確かめられないときも入れない。上書き・追加はしない。確かめられないときは標準エラーに 1 行で、着手の結果は変わらない。自分を含む 2 人以上が担当の task は、`ready`・`start` が「#n は 2 人（a・b）が担当」と外すコマンドの 1 行を出す。

`assign` は担当を GitHub の Assignees に書くコマンドで、置き換えが既定（ほかの人が入っていたらその人が外れるので、ほかの人の task に打たない）。2 人で持つときは `--add`。`hirai-task new <題> --assignee <login>`（くり返せる）と `new --from-table` の表の「担当」の列は、起票した issue の Assignees に入れる。`hirai-task show <n>` は Assignees の行を出す（着手の前に欄から読む）。

**ほかの人が担当の task は取らない（4.3.0）**: Assignees に自分以外が居て自分が居ない task は、`ready` の一覧から外れ（末尾に `ほかの人が担当（取らない）: #n（佐藤）` の 1 行）、`start` は `#n は <名前> が担当。取るなら --take` と断って exit 2。取ってよいと言われたときだけ `start <n> --take`。名前は `TKM_HARNESS_PEOPLE`（`GitHub の名前=表示名,…`）で直す。進みの表は、次のタスクの行の末尾に担当の列を出し、「いま動いている」のあとに「人ごと（開いている task）」（担当者ごと・状態ごと。自分のアカウントは AI の担当と人の作業に分ける）を出す。板の控えに担当者が無い古い形のときは、先頭に「控えに担当者が無い。取り直す: hirai-task load」と出る。

### 止まったとき

- exit 1: 取得に失敗した（gh の失敗・認証・レート制限）。標準エラーの末尾を伝え、`hirai-task load --refresh` を添える。「0%」「0 件」とは言わない
- exit 2: 呼び方の誤り。標準エラーをそのまま出す
- exit 3: 出すものが無い（`--changed` で動きが無い・`--cached` で控えが無い・`--if-coordinator` の対象外）。標準出力は 1 行も出ない

## 関連

- 立ち上げ・Status の動かし方・ビュー: `docs/rules-reference/project-setup.md`（無ければプラグイン同梱の同名ファイル）。新しいリポでは利用者に `/tkm-harness:project-setup` を打ってもらう（Claude からは呼べない）
- 全体像と、どこで何件止まっているか: `/tkm-harness:board`（`hirai-task board`）
- 承認を求めるときの型（承認カード・判断カード・人の作業カード）: `docs/rules-reference/approval-template.md`
- 進め方の用語: `docs/rules-reference/glossary.md`（案件を知らない人に渡すとき）
