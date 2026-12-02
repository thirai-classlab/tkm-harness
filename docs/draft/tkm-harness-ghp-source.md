# やることの正本を GitHub Project に一本化する（4.8.0）

id_prefix: GHP
kind: ハーネス・進め方
domain: —
implements: skills/github-project/SKILL.md「正本は Project」「feature の着手可は人だけ」「着手の承認は承認ビューで受ける」「箱をカードに合わせる」「警告の出た task は振らない」「worker-start のすぐあとに assign を打つ」「担当の列」「進行中・レビュー中なのに担当の居ないもの」, commands/start-task.md 手順 1, commands/new-task.md, commands/new-draft.md 手順 6・7, commands/board.md, commands/finish-task.md, commands/state.md, commands/rules-audit.md, templates/draft.md, docs/draft/README.md, docs/rules-reference/project-setup.md, bin/hirai-task, scripts/hirai_load.py・hirai_progress.py・hirai_board.py・ghp-path.sh・tasks-path.sh・statusline.sh・orca-context.sh・orca-worktree.sh, hooks/session-start.sh・worktree-guard.sh・coordinator-load.sh, README.md
decisions: 利用者（TL）の決定 D1〜D5（2026-12-02 のチャット。下の「決まったこと」）
upstream: docs/draft/tkm-harness-pr-form.md（TKP。承認を PR の Approve にし、判定を `pr_turns` の 1 か所にした）
downstream: 導入先 ai-trainer-x の .claude/rules/tasks.md の直し（導入先の issue。§9）
supersedes: —
wave: —
status: 起案
approvals:
approved_at:
merged_into:

起案: 2026-12-02。材料: 導入先 ai-trainer-x での洗い出し（2026-12-02。確かめた 11 か所・情報ごとの表・直す順 PR-A〜F）。行番号は 4.7.1（1d60646）。4.7.0 と 4.7.1 の違いは commands/state.md・scripts/state-index.sh・tests/smoke.sh・README.md と版の表記だけ。ここで引く行は、どれも 4.7.1 の file で確かめた。

決まったこと（利用者・TL thirai-classlab。2026-12-02 のチャット）:
- 原則: やること・担当・状態・親子・依存・承認の正本は必ず GitHub Project（GHP。issue と PR を含む）。資料（issue 本文・設計メモ・台帳・mdv）に写してよいが、道具・手順・スキル・AI は GHP から取る。メソッドやスキルによって取得先が違うのは良くない
- D1 担当: Assignees だけを正にする。手元の割り振りの控え `load-assign.json` はやめ、順番は Project の「着手順」へ。全体像の「担当」の列も Assignees。`hirai-task assign <n> <login>` は GitHub の Assignees を書く（ほかの人も当てられる）。issue 本文の「担当（案）」は資料（道具は読まない）。`new` で起票するとき担当を渡せるようにする
- D2 設計の承認: GitHub の PR（TL の Approve か、TL の「記録:」で始まるコメント）から読む。draft の `approved_at` は写し
- D3 着手の承認（feature と `[操作]` の task）: 正本は Project の Status=着手可。人がボードで動かすか、人が会話で承認したのを受けて AI が Status を書く（そのとき issue に「記録: 会話の承認で着手可にした」を残す）。`start --approved` で承認待ちから進める道は外す。「着手可にするのは人だけ」を改める
- D4 wave が「出た」: wave と子孫の Project の Status で決める。本文の「出る条件のコマンド」の行は資料
- D5 feature 本文のチェックリストの行: 資料。作業の単位は feature、進みは feature の Status で数える（coverage も同じ数え方にする）
- 範囲に入れる: PR-E（控えを読む所は時刻を添え、古ければ取り直す。overlay をやめ、書いた直後に 1 件読み直す）・PR-F（`TKM_HARNESS_TASKS` が無いとき台帳へ黙って落ちない）
- 追加（2026-12-02 の指摘）: hook の案内「別のリポへの commit は `git -C <dir> commit` で」を「別のリポも Orca の作業ツリーで（`orca worktree create --repo path:<登録の path>`）」に直す

## 1. 問題

### 提案: やること・担当・状態・親子・依存・承認を、hirai-task・hook・手順書・スキル・AI のどれもが GitHub Project の欄（と PR）から読むようにし、issue 本文・設計メモ・台帳・手元の控えは資料として判断に使わない

**決めること**: この形で 4.8.0 を作るか（`assign` と `[操作]` の承認と、設定の無いリポの動きが変わる）。**推奨**: 承認する

**目的**: 担当・着手してよいか・wave が出たか・進みを、だれが・どの道具で・どの checkout で見ても同じ答えにする。例: ほかの人の task が自分の `ready` に出ない。`[操作]` の承認がボードに残る。設計メモの文字を書き換えただけでは起票が通らない

**位置**: ハーネスの改善。tkm-harness の PR 1 本（4.8.0。この PR に設計と実装を積む）。導入先 ai-trainer-x の手当ては §9

**承認すると**: §11-3 の 10 段（PR-A〜F・案内の直し・手順書・検査・版）を、段ごとに先に落ちる検査を足してから、この PR に積む。導入先は `/tkm-harness:update` のあと、手元の割り振りの控えを読まなくなり、`[操作]` は「承認待ち → 着手可（人か、会話の承認を受けた AI）→ `start`」の順になる。戻せる（4.7.1 を入れ直す。GHP に書いた Assignees・着手順・Status はそのまま残る）。§8 の未決 2 件（wave を閉じる人・`assign` で外す道）は仮置きで進め、承認のときに TL が決め直せる

**しないと**:
- 本文の「担当（案）」だけで Assignees が空の issue が 179 件あった（ai-trainer-x・2026-12-02 の控え）。`ready` と `start` は Assignees だけでほかの人の task を見分ける（`bin/hirai-task:1433-1449`）ので、ほかの人の task が自分の `ready` に出て、`start` が自分を Assignees に入れる（`ensure_assignee` `:6654-6706`）。175 件は 2026-12-02 に写したが、道具はまだ手元の控えと Orca の作業ツリーの名前を担当の列に使う（`:6288-6298`・`:6349-6352`、`scripts/hirai_progress.py:246-260`・`:309-317`・`:381-393`）
- `[操作]` は `start <n> --approved <何でも>` で承認待ちから進行中へ進み、ボードに承認が一度も出ない（`bin/hirai-task:1926-1949`）
- 設計の承認を draft の `approved_at` の文字で決めるので、AI が PR の前に書いた branch では起票が通り、main では断られる（`draft_approved_at` `:2063-2072`・`_stage_approval` `:2490-2508`）
- wave を閉じても、本文に「- 出る条件のコマンド: exit 0」が無いと「出ていない」と数える（`wave_has_exited` `:4400-4427`）。ai-trainer-x の 4 つの wave（#13〜#16）はどれもこの行が無く、W1 を閉じても W2 の task が依存待ちのまま残る
- 会話の始まりに、70 分前の板の控えの表と、17:46 の件数の控えの 1 行が、時刻なしで並ぶ（`hooks/session-start.sh:248`。2026-12-02 18:0x の実測）

**注意**: 導入先で意味が変わる操作が 3 つある。`assign`（手元の控え → GitHub の Assignees と「着手順」を書く）・`[操作]` の承認（`start --approved` が無くなり、着手可を経る）・`tasks` の設定が無いリポ（台帳へ落ちず、形を聞いて止まる）。CHANGELOG に導入先への影響として書く

## 2. 目指す状態

### 追加された要件

### 要件 GHP-R1: システムは、担当を GitHub の Assignees だけで決める
- GHP-R1.1 Given Assignees がほかの人だけの task に、手元の `load-assign.json` で自分の作業セッションの名前が書かれている When `hirai-task load`・`board` を出す Then 担当の列はその人（`TKM_HARNESS_PEOPLE` があれば表示名）で、控えは読まない
- GHP-R1.2 Given 本文の「## 担当（案）」が自分で Assignees がほかの人 When `ready` Then 自分の候補から外して末尾の「ほかの人の task」に出す（本文の節は読まない）
- GHP-R1.3 Given 進行中で Assignees が空の task があり、Orca の作業ツリーの名前にその番号がある When `load` Then 「担当の居ないもの」に出す。Orca の名前は「いま動いている」の注にだけ出し、担当には使わない
- GHP-R1.4 Given どの task・feature でも When `hirai-task assign <n> <login> [順]` Then Assignees に login を足し（ほかの人も当てられる。置き換えない）、順があれば Project の「着手順」に書き、書いた直後にその item を 1 件読み直して Assignees と着手順を出す
- GHP-R1.5 Given login が GitHub の名前の形でない、または GitHub が当てられないと返す（Assignees に入らない） When `assign` Then exit 2 で理由を出し、着手順も書かない
- GHP-R1.6 Given どのコマンドでも When 動く Then `load-assign.json` を読まない・書かない（残っていても無視する）。`assign <n> --clear` は exit 2 で「手元の控えは無くなった。外すのは gh issue edit <n> --remove-assignee <login>」と出す
- GHP-R1.7 Given When `hirai-task new <題> --assignee <login>`（くり返し可）、`new --from-table` の表に「担当」の列がある Then 作った issue の Assignees に入れる。担当の無い行は空のまま
- GHP-R1.8 Given どの task でも When `hirai-task show <n>` Then Assignees の行を出す（AI が着手の前に欄から読めるように）

### 要件 GHP-R2: システムは、設計の承認を GitHub の PR から読み、draft の `approved_at` は写しとして扱う
- GHP-R2.1 Given draft の `approved_at` が `<日付>（PR #<n> の Approve）` で、PR #n の TL（`TKM_HARNESS_TL`）の最新の Approve／変更依頼が Approve で、それがその draft の file を最後に変えた commit より後 When `hirai-task new --from-table <draft>`・`new --from-draft <draft>` Then 起票する
- GHP-R2.2 Given 作者が TL の PR When TL の書いた「記録:」で始まるコメントが、その draft の file を最後に変えた commit より後にある Then 起票する
- GHP-R2.3 Given `approved_at` に PR 番号があるが、その PR に TL の Approve も「記録:」も無い（または承認のあとに draft が変わった） When 起票 Then exit 2「PR #n に TL の承認が無い（approved_at は写し）」で何も作らない
- GHP-R2.4 Given `approved_at` に PR 番号が無い（日付だけ・「チャット」） When 起票 Then exit 2「承認の PR が無い。PR に Approve か『記録:』を残してから」
- GHP-R2.5 Given `TKM_HARNESS_TL` が未設定 When 起票 Then exit 2「TL が未設定なので承認を読めない（/tkm-harness:config tl <login>）」
- GHP-R2.6 Given `approvals:` に段ごとの PR（`要件=PR #a 設計=PR #b`） When 起票・`coverage` Then 段ごとにその PR を同じ判定で読む（1 回の実行で同じ PR は 1 回だけ引く）

### 要件 GHP-R3: システムは、着手の承認を Project の Status=着手可 だけで受ける
- GHP-R3.1 Given どの task でも When `hirai-task start <n> --approved <x>` Then exit 2「--approved は無くなった。人がボードで着手可にするか、会話の承認を受けて hirai-task set <n> Status 着手可 --approved <出どころ>」で何も書かない
- GHP-R3.2 Given 承認待ちの feature で、人が会話で着手を承認した When AI が `hirai-task set <n> Status 着手可 --approved "<出どころ>"` Then 先に issue に「記録: 会話の承認で着手可にした（出どころ: <出どころ>）」のコメントを残し、そのあと Status を着手可に書き、1 件読み直して出す
- GHP-R3.3 Given 承認待ちの `[操作]` の task When 同じ `set … --approved` Then 親の feature と blocked by の判定（`task_not_startable_reason` の目印を見ない判定）を通るときだけ、記録を残して着手可に書く。通らなければ exit 2 で理由を出し、記録も残さない
- GHP-R3.4 Given `--approved` の値が空・改行を含む・200 字を超える When `set` Then exit 2 で何も書かない
- GHP-R3.5 Given feature か目印つきの task で `--approved` が無い When `set <n> Status 着手可` Then 今までどおり exit 2（人がボードで動かすか、会話の承認を受けて `--approved`）
- GHP-R3.6 Given 着手可の `[操作]` の task When `start <n>` Then 進行中へ進める。承認待ちの `[操作]` は exit 2「着手可になってから」
- GHP-R3.7 Given 記録のコメントは残ったが Status の書き込みが落ちた When 同じ `set … --approved` を打ち直す Then 直近の同じ記録があれば 2 本目を書かずに Status だけを書く

### 要件 GHP-R4: システムは、wave が「出た」かを wave と子孫の Project の Status で決める
- GHP-R4.1 Given wave が閉じているか Status=完了 で、子孫の task が全部 完了・保留（閉じたものを含む） When `unblocked`・`align`・`today`・起票の承認カード Then 出たと数える。本文に「出る条件のコマンド」の行が無くても同じ
- GHP-R4.2 Given 子孫の task が全部 完了・保留だが、wave が開いていて Status が完了でない When `today` Then 出たと数えず、wave-holds に「#N の子は終わった。出る条件を確かめて、ボードで wave を完了にする」と出す（本文に行を書け、とは出さない。本文の「なし（人の判断）」の行のあり・なしでも変えない）
- GHP-R4.3 Given wave が閉じたが子孫に未完了の task がある When `today` Then 出たと数えず、wave-holds に「#N は閉じたが子孫 #m が未完了」と出す
- GHP-R4.4 Given 本文の「出る条件のコマンド」の行（`exit 0`・`なし（人の判断）`）のあり・なしだけが違う 2 つの wave When 判定・`close-parents`・wave-holds Then 結果は同じ
- GHP-R4.5 Given wave の直下の子が全部閉じた（本文に `exit 0` の行があってもなくても） When `close-parents` Then wave は閉じない（feature だけ閉じる）。wave を完了にする・閉じるのは人（ボード）。今は本文に `exit 0` の行があるときだけ閉じている（`bin/hirai-task:4549`）

### 要件 GHP-R5: システムは、着手してよいかを GHP の Status と blocked by だけで決め、文書の検査は報告に回す
- GHP-R5.1 Given 着手可の task で、読む束の file に `[要判断: …]` がある、または目印の提案が失効・取り込み済み・版の差がある When `start <n>` Then 止めずに進行中へ書き、読む束の後ろに「読む束に要判断がある: <path>:<行>（判断待ちにするなら hirai-task set <n> Status 判断待ち）」を 1 行出す
- GHP-R5.2 Given 開いた task の読む束に `[要判断: …]` がある When `today`・`coverage` Then 番号・path・行を出し、判断待ちにする手順（`set <n> Status 判断待ち` と判断の issue を blocked by に張る）を 1 行添える
- GHP-R5.3 Given Status=判断待ち の task When `ready`・`start` Then 今までどおり出さない・断る（GHP の Status で止まる）
- GHP-R5.4 Given When `start <n> --reread` Then 今までどおり目印の `rev=`・`reread=` を書き直す（止める理由ではなく、資料の版をそろえる手段として残す）

### 要件 GHP-R6: システムは、承認カードの「決めること」「推奨」を Project の項目「ひとこと」「推奨」から読む
- GHP-R6.1 Given 項目「ひとこと」「推奨」と本文のカードが違う When `board`・`load`・`pending` Then 項目の値を出す
- GHP-R6.2 Given 項目が空で本文にカードがある When `board` Then 「ひとこと未記入（card <n> --sync で本文から写せる）」と出し、本文の値は出さない
- GHP-R6.3 Given When `new`・`new --from-table` で feature・`[操作]` を起票する Then 本文のカードと同じ値を項目「ひとこと」「推奨」にも書く
- GHP-R6.4 Given 項目と本文が違う When `card --lint` Then 「#n 本文のカードが項目と違う（項目が正。本文は資料）」と出す。`card <n> --sync` は項目が空のときだけ書き、違うときは書かずに同じ文を出す

### 要件 GHP-R7: システムは、控えから出す数と表に取得の時刻を添え、古ければ取り直し、書いた直後は GHP を 1 件読み直す
- GHP-R7.1 Given 板の控えが 10 分より古い When 会話の始まり（SessionStart）に表を入れる Then 表の先頭に「控えは HH:MM（N 分前）」と出し、背景で取り直しを 1 回起こして「背景で取り直しています」と書く
- GHP-R7.2 Given When 会話の始まりの 1 行目の件数と表を出す Then 件数と表は同じ取得から作り、同じ時刻を添える（件数の控えと板の控えで時刻が違う数を並べない）
- GHP-R7.3 Given `start`・`done`・`set`・`review`・`reopen`・`after-merge`・`assign` が GHP に書いた When 書いた直後 Then その item を GHP から 1 件読み直し、板の控えのその行に上書きする。`load-overlay.json` は読まない・書かない
- GHP-R7.4 Given 読み直しが書く前の値を返す（反映の遅れ） When 2 秒おきに 3 回まで読み直しても同じ Then 控えに書かず「控えに入れられなかった: #n（次の load で入る）」と 1 行出す。書き込みの結果（exit）は変えない
- GHP-R7.5 Given 控えを読んで出すどの所（`load --cached`・`board --cached`・`hooks/coordinator-load.sh`・`hooks/session-start.sh`） When 出す Then 取得の時刻を添える（`scripts/statusline.sh` は 10 分より古いときだけ「(N 分前)」）

### 要件 GHP-R8: システムは、`tasks` の設定が無いとき台帳の形に落ちず、決まっていないと言って止まる
- GHP-R8.1 Given `TKM_HARNESS_TASKS` も mode.yml の `tasks:` も無い（空・未知の値も） When 会話を開く Then 1 行目に「tasks: 未設定（/tkm-harness:config tasks ledger か github-project を選ぶ）」と出し、台帳の件数は出さない
- GHP-R8.2 Given 未設定 When `/tkm-harness:new-task`・`start-task`・`finish-task`・`state` Then 台帳の手順に進まず、形を聞いて止まる
- GHP-R8.3 Given `TKM_HARNESS_TASKS=ledger` When どこでも Then 今までどおり台帳の形
- GHP-R8.4 Given 未設定 When 画面下（statusline） Then やることの件数を出さず「tasks 未設定」と出す
- GHP-R8.5 Given When `/tkm-harness:init` が台帳を作る Then `TKM_HARNESS_TASKS=ledger` も書く。`/tkm-harness:update` は、未設定のリポで 1 回だけ形を聞いて書く（自動では見分けない）

### 要件 GHP-R9: システムは、作業の単位を feature にし、進みを feature の Status で数える（本文のチェックリストは資料）
- GHP-R9.1 Given feature の本文に `- [x] PZ-06`・`- [ ] PZ-07` があり Status=進行中 When `load`・`board`・`coverage` Then 進みは feature 1 件の「進行中」として数え、チェックの数は数えない
- GHP-R9.2 Given 子の task の無い着手可の feature When `ready` Then `[feature]` の行で出し、本文の未完の行数は添えない
- GHP-R9.3 Given 設計メモの表の行が feature の目印の `rows=` にある When `coverage` Then 「起票済み（#N の行。進みは #N の Status: <値>）」と出す

### 要件 GHP-R10: システムは、別のリポの作業も Orca の作業ツリーでするよう案内する
- GHP-R10.1 Given `worktree: block` のリポで、Orca の作業ツリーでない会話が git commit をした When `hooks/worktree-guard.sh` が止める Then 文に「別のリポも Orca の作業ツリーで（orca worktree create --repo path:<登録の path> --name <名前>。登録の path は orca repo list）」が入り、「git -C <dir> commit で」は入らない
- GHP-R10.2 Given `worktree: block`・`warn` で Orca の作業ツリーでない When 会話の始まり（`scripts/orca-context.sh`） Then 同じ 1 文が出る（文は `scripts/orca-worktree.sh` の `orca_howto` の 1 か所に置き、guard と開始時が同じものを出す）

### 要件 GHP-R11: 手順書とスキルは、AI に GHP の欄を先に読ませ、本文の節は資料と書く
- GHP-R11.1 Given 着手の前 When AI が `skills/github-project/SKILL.md` に従う Then `hirai-task show <n>` で Status・種別・親・blocked by・Assignees を欄から読み、`gh issue view <n>` で本文を読む。本文の「担当（案）」「依存（計画の id）」が欄と違えば欄が正
- GHP-R11.2 Given 手順書・スキル・rules・docs/rules-reference When grep する Then `start <n> --approved`・`load-assign.json`・「着手可にするのは人」「着手可へは人だけ」「AI は動かさない」（着手可について）・「merge で承認」が 0 件（CHANGELOG と、無くなったことを述べる 1 行は除く）

### 変更された要件

### 削除された要件

## 3. 変える上の層の現在形

- `skills/github-project/SKILL.md:10`「着手前に `gh issue view <n>` で本文と依存を読む」、`:13`「feature の着手可は人だけ」、`:24`「本文の先頭に承認カードを置き、`card <n> --sync` で項目に写す」、`:27`「`[操作]`（承認カード）」、`:37`「`assign` は警告しても控えに書く。`--clear` で外す」、`:46`・`:50`「`load --cached` の表を入れる（GitHub は叩かない）」「`start`・`done` などの変更は板の控えが追いつくまで表に重なる」、`:56`「`worker-start` のすぐあとに `assign <issue> <担当> [順]`（打たないと担当の列が空）」、`:66`「担当の列は手元の控え（`load-assign.json`）から」、`:67`「担当の居ないものは控え・作業ツリーの名前・Assignees を合わせて決める」
- `commands/start-task.md:26`「`[操作]` の task は `--approved <出どころ>` を付ける経路がある」、`:27-29`「読む束の `[要判断]` で止まる」
- `commands/new-task.md:28`・`:44`「feature を着手可にするのは人（AI は動かさない）」、`:57`「`start <n> --approved <出どころ>` でだけ承認待ちから進行中に進められる」
- `commands/new-draft.md:48`「feature を着手可にするのは人で、承認ビューで動かす」、手順 6「承認が付いたら AI が `approved_at` を書き、`--from-table` はそれで判定する」
- `templates/draft.md:17`・`docs/draft/README.md:11`・`:36`（`approved_at:` の書き方。道具がこれで判定する前提。README は「（チャット）」の形を例に出している）
- `commands/board.md:19`「担当と注は `orca worktree list` から。Orca が無いときは PR の branch 名と Assignees」、`:25`「あなたの番はカードの『決めること』『推奨』で出す」
- `commands/start-task.md`・`finish-task.md`・`new-task.md`・`state.md` の「台帳の解決」の節: 形が `ledger` なら台帳へ（`harness_tasks_form` は無い・空・未知を `ledger` と返す。`scripts/tasks-path.sh:433-439`）
- `commands/rules-audit.md:65`「形は `.claude/mode.yml` の `tasks:` が決める」（書き誤り。今は settings の env）
- `docs/rules-reference/project-setup.md:43`「着手可へは人だけが動かす」、`:69`「AI は feature の『承認待ち → 着手可』を自分で動かさない」「`[操作]` は `start --approved` で進める」
- `README.md:267`「別のリポへ commit するときは `git -C <dir> commit` を使ってください」、`:293`「着手可へ動かすのは人だけ」
- `hooks/worktree-guard.sh:168`（拒否の文）「別のリポへの commit は git -C <dir> commit で（cd では追えません）」
- `bin/hirai-task` の冒頭の説明（`:9`「assign <issue> <作業のセッション> [順]・--clear（手元の控え）」、`:106-108`「approve は廃止。feature の承認待ち→着手可は人だけが動かす」、`:141-142`「`--approved` は `[操作]` の task に限り…」、`:153-156`「close-parents … 常設」、`:158-162`「wave が出た（子孫の条件と『出る条件のコマンド』の行）」）
- `bin/hirai-task:4536-4549`（`close-parents`）「wave は、さらに『出る条件のコマンド』の行が本文に無ければ閉じない」、`:4947-4964`（wave-holds）「コマンドを回して本文に行を書くこと」

## 4. 先行例

- 4.7.0 の `pr_turns`（`scripts/hirai_load.py:600-652`）: TL の Approve・「記録:」・最後の commit との前後を 1 か所で判定している。設計の承認（R2）はこの部品（`_tl_review`・`RECORD_MARK`）を使い回す。違いは、比べる相手を「PR の最後の commit」でなく「その draft の file を最後に変えた commit」にすること（同じ PR に実装を積むので、PR の最後の commit は承認より後になる）
- 4.3.0 の「ほかの人だけが担当の task」（`split_others_tasks` `:1433-1449`・`start --take`）: Assignees で見分ける部品はもうある。R1 はこれを担当の列と「担当の居ないもの」にも広げる
- 2026-11-30 の ai-trainer-x の移行（台帳 → GitHub Project。`a4cff36a`）: 設定が入る前の commit を checkout すると台帳の件数が出た（R8 の理由）
- RMP の ADR-0815: 割り振り 1 = feature 1（作業の単位は feature。R9 と同じ向き）

## 5. 案

| 論点 | 案 | 採るか | 理由 |
|---|---|---|---|
| 担当 | A Assignees だけ | 採る（D1） | GitHub が持つ欄で、だれの機械でも同じ |
| | B Project に「担当」の欄を足す | 採らない | Assignees と二重になる |
| | C 手元の控えを残し、Assignees と突き合わせる | 採らない | 機械ごとに答えが変わる |
| 設計の承認 | A PR の TL の Approve・「記録:」を読む | 採る（D2） | 承認の場（PR）と読む場がそろう |
| | B 設計メモの issue の Status | 採らない | 承認の場を変えることになる |
| 着手の承認 | A Status=着手可 だけ。人か、会話の承認を受けた AI が書き、AI は記録を残す | 採る（D3） | ボードに必ず承認が出る。人がボードを開かなくても進める |
| | B 人がボードで動かしたものだけ | 採らない | 会話で承認した人に、ボードを開く手間が残る |
| | C 今の `start --approved` | 採らない | 何を書いても通り、ボードに出ない |
| wave の出た | A wave と子孫の Status | 採る（D4） | GHP だけで決まる |
| | B 行を必須にし、導入先に書かせる | 採らない | 本文の文字で状態が決まるまま |
| 控え | A 時刻を添え、古ければ取り直す。書いた直後は 1 件読み直す | 採る | 会話の始まりを速いまま保ち、古さが見える |
| | B 控えを使わず毎回 GHP を読む | 採らない | 会話の始まりが数秒遅れる |
| 設定の無いリポ | A 台帳へ落ちず、形を聞いて止まる | 採る（洗い出しの推奨） | 設定を読めない checkout で台帳の手順に進まない |
| | B 台帳のまま、開始時に「未設定」と言うだけ | 採らない | command は台帳の手順に進んでしまう |
| | C GHP の跡（控え・紐づいた Project）があるときだけ止まる | 採らない | 新しい機械では跡が無く、そこが落ちる場面。自動で見分けない決まりにも反する |
| チェックリスト | A 資料。進みは feature の Status | 採る（D5） | issue が増えない |
| | B 行を sub-issue にする | 採らない | issue が増える |
| 承認カード | A 項目「ひとこと」「推奨」が正 | 採る | 人が承認ビューで見る欄と、AI が出す値が同じになる |
| | B 今のまま本文が正 | 採らない | 項目が空のまま AI だけが本文の値を出す |
| 別のリポの案内 | A Orca の作業ツリーで（`--repo path:`） | 採る（2026-12-02 の指摘） | 別のリポも並行の会話と作業ツリーが重ならない |
| | B 今の `git -C <dir> commit` | 採らない | 本体の checkout に書き込むことになる |

## 6. 採用

各論点の A。決定は利用者（TL）の D1〜D5（2026-12-02 のチャット）。ADR には起こさず、この設計メモの「決まったこと」で引く（tkm-harness には ADR の置き場が無い。4.7.0 の TKP と同じ扱い）。

## 7. 範囲

- 入れる: 担当（R1）・設計の承認（R2）・着手の承認（R3）・wave の出た（R4）・着手の判定（R5）・承認カード（R6）・控えと会話の始まり（R7）・設定の無いリポ（R8）・チェックリスト（R9）・別のリポの案内（R10）・手順書とスキルの文（R11）・検査・CHANGELOG
- 入れない:
  - GHP に新しい欄は足さない（「担当」の欄も足さない。「着手順」「ひとこと」「推奨」は今ある欄）
  - 台帳の形（`tasks: ledger`）の承認の読み方（`commands/new-task.md` の台帳の手順は `approved_at` のまま。GHP が無い形のため）
  - wave の本文の「- 常設: はい」を Project の欄に移すこと（R4.5 で道具が wave を閉じなくなり、この行を読む所が無くなる。行は資料として残してよい）
  - 導入先への書き込み（Assignees の写し・#98 の blocked by・本文の節の名前）。§9 に手順だけ書く
  - GitHub の ruleset・CODEOWNERS・ラベル（4.7.0 と同じ）
  - issue 本文の「担当（案）」「依存（計画の id）」の節を消すこと（資料として残してよい）

## 8. リスク

| リスク | 兆候 | 手当て |
|---|---|---|
| AI が会話の承認なしに `set … --approved` で着手可にする（道具は人が承認したかを確かめられない。書き込みは利用者の gh の名前で残る） | ボードの承認待ちが、人の答えの無いまま着手可になる | issue に「記録: 会話の承認で着手可にした（出どころ: …）」を必ず残し、出どころに会話の答えの要約を書く。SKILL.md に「人の答えを引けないときは打たない」を書く。`today` が直近 24 時間に `--approved` で着手可にした番号を出す |
| `start` が文書の `[要判断]`・失効で止まらなくなる（R5） | 判断の残る task が進行中になる | `start` の出力に 1 行出し、`today`・`coverage` が毎回出す。AI は見つけたら判断待ちにする（SKILL.md） |
| 設定の無い台帳のリポが、4.8.0 で止まる（R8） | 更新のあと「tasks: 未設定」が出て、`new-task` などが聞き返す | `/tkm-harness:update` が 1 回だけ聞いて書く。CHANGELOG に「`/tkm-harness:config tasks ledger` を 1 回打つ」と書く |
| 承認のあとに draft を直す commit を足すと、起票が断られる（R2.1） | `new --from-table` が「承認のあとに draft が変わった」で exit 2 | 出力に「TL にもう一度頼む（gh pr edit <n> --add-reviewer <TL>）」を添える。誤字の直しでも同じに扱う（どこまでを軽い直しとするかを道具は決めない） |
| PR の commit の日時と Approve の日時の比べ（rebase で古い日付の commit を後から push する） | 承認より前の日付の commit が、承認のあとに入る | 比べる日時は commit の committer の日時。rebase で前後が入れ替わる場合は断る側に倒れない（未確認。実装で確かめ、倒れるなら push の日時を読む） |
| `coverage` が承認の PR を GitHub から読むので遅くなる | draft が多いリポで `coverage` が数秒以上 | 1 回の実行で同じ PR は 1 回だけ引く。読めないときは「承認を確かめられなかった」と出し、起票漏れとは数えない |
| 書いた直後の 1 件読み直しが、反映の遅れで古い値を返す（R7.4） | 控えの Status が書いた値と違う | 2 秒おきに 3 回まで。だめなら控えに書かず 1 行出す。次の `load` で入る |
| 件数の控えと板の控えを同じ取得から作ると、`line --refresh`（2 分に 1 回）が重くなる | 画面下の数が遅れる | 件数は板の控えから数える 1 関数にし、取り直しは板の取り直しに乗せる（細部は実装で `scripts/ghp-path.sh:274-400` と照らす。未確認） |
| 未決: wave を閉じる人（R4.5） | 子が全部閉じた wave が開いたまま残る | 仮置きは「人がボードで完了にする」（今の `exit 0` の行の門を、人の判断に置き換える。wave の Status は今も道具では書かない）。子が閉じたら道具が閉じる案（feature と同じ）は、出る条件の確かめが無くなるので採らない。承認のとき TL が決める |
| 未決: `assign` が足すだけで外さない | 担当を替えると前の人が残る | 外すのは `gh issue edit <n> --remove-assignee <login>`（R1.6 の案内）。`assign` に外す道を足すかは使ってみて決める |

## 9. 出し方と戻し方

- 出し方（tkm-harness）: この PR 1 本（4.8.0）。設計（このメモ）を TL が承認したあと、§11-3 の段の順に同じ PR に積む。この PR は作者が TL（thirai-classlab）なので、GitHub は TL のレビュー依頼と Approve を受け付けない。承認は TL が会話で答え、AI が PR に「記録: …」のコメントを残す（4.7.0 の TKP-R2.5）。取り込みは TL
- 導入先の更新: `/tkm-harness:update` のあと、`tasks` の設定が無いリポは 1 回だけ形を聞かれる。`.git/hirai-task/load-assign.json`・`load-overlay.json` は読まなくなるので消してよい（消さなくても害は無い）
- 戻し方: 4.7.1 を入れ直す。GHP に書いた Assignees・着手順・Status・記録のコメントはそのまま残り、4.7.1 でも読める（4.7.1 は控えも読むので、担当の列は控えと Orca の名前に戻る）
- 戻せない操作: なし（この版で増える GitHub への書き込みは `assign`〔Assignees・着手順〕と `set … --approved`〔記録のコメント・Status〕だけで、どれも打ち直しかコメントの削除で戻せる）

導入先 ai-trainer-x の手当て（tkm-harness の PR とは別に、GitHub へ書くので利用者の承認を取ってから打つ）:
- 済み（2026-12-02）: 本文の「担当（案）」だけで Assignees が空だった 179 件のうち 175 件を Assignees へ写した（thirai-classlab 90・もう 1 人の開発者 85。未定の 4 件は当てない）。控え: `~/atx-backup/analysis/2026-12-02-ghp-source/assignees-copied-20261202.tsv`（1 行 1 件: 番号・login）。戻すときはこの控えの番号に `gh issue edit <n> --remove-assignee <login>`
- 残り 1: #98 の blocked by。本文の「依存（計画の id）」に id があるのに GHP の blocked by が 0 件の 1 件（ほかの 157 件は対応している）。どちらが正しいかを利用者が決めてから、blocked by を張るか本文を直す
- 残り 2: 本文の節名を「担当（資料。正は Assignees）」「依存（資料。正は blocked by）」にする（任意。道具は読まないので、4.8.0 の動きは変わらない）
- 残り 3: `docs/tasks/list.md`（先頭に「進捗はこの表で表す」）を履歴へ移すか、先頭を「2026-11-30 までの履歴。正は GitHub Project」に直す
- 残り 4: `.claude/rules/tasks.md:14` の「着手前に `gh issue view <n>` で本文と依存を読む」を R11.1 の文に直す（`.claude/rules/_meta.md` のパイプライン〔`/tkm-harness:add-rule`〕と利用者の承認を通す）
- 残り 5: `.claude/settings.json` の env に `TKM_HARNESS_TL=thirai-classlab` が無ければ足す（R2 は TL が未設定だと起票を断る）
- 4.8.0 に上げれば要らなくなるもの: 4 つの wave（#13〜#16）に「出る条件のコマンド」の行を足すこと（R4）。承認待ちの `[操作]`（例: #59）は、人がボードで着手可にするか、会話の承認を受けて `set … --approved`

## 10. 完了条件

- `bash tests/smoke.sh`・`bash tests/smoke-tasks.sh`・`python3 -I scripts/hirai_task_selftest.py` がどれも exit 0
- 段ごとに、先に足した検査が直す前の版で FAIL し、直したあとで PASS する（検査を足した commit と直した commit を分け、PR の本文に FAIL の出力を貼る）。壊した複製（下の「壊し方」を 1 つずつ戻した版）で、その段の検査が FAIL する:
  - R1: Assignees がほかの人だけの task に `load-assign.json` で自分の名前を書いても、`load` の担当の列がその人になる（壊し方: `_load_assignments` を戻す）。`assign 12 octocat 3` が偽の gh に Assignees の追加と「着手順」の書き込みを 1 回ずつ送る
  - R2: `approved_at: 2026-12-02（PR #9 の Approve）` で、偽の gh が PR #9 に Approve を返さないとき `new --from-table` が exit 2。Approve を返し、それが draft の最後の commit より後なら exit 0。前なら exit 2
  - R3: 承認待ちの `[操作]` に `start <n> --approved x` が exit 2 で何も書かない。`set <n> Status 着手可 --approved "会話の承認 12/02"` が記録のコメント 1 本 → Status の順に送る（打ち直しで記録は 2 本目を送らない）
  - R4: 本文に行が無く Status=完了 で閉じた wave の後ろの wave の task が `unblocked` に出る（壊し方: `has_command_line` を条件に戻す）。本文に `exit 0` の行があり子が全部閉じた wave を `close-parents` が閉じない
  - R5: 読む束に `[要判断: x]` がある着手可の task で、`start` が exit 0 で進行中を書き、1 行の注を出す
  - R6: 項目「ひとこと」だけを直した feature で、`board --summary` が項目の値を出す
  - R7: 板の控えの時刻を 70 分前にした状態で、会話の始まりの出力に「控えは HH:MM（70 分前）」と取り直しの起動が出る。`start` のあと `load-overlay.json` ができず、板の控えのその行が読み直した値になる
  - R8: `TKM_HARNESS_TASKS` を消した checkout で、会話の始まりに台帳の件数が出ず「tasks: 未設定」が出る。`ledger` を書けば今までどおり件数が出る
  - R9: チェックの付いた行がある進行中の feature で、`load` の進みが feature 1 件の進行中として数えられる
  - R10: guard の拒否の文と開始時の文に `orca worktree create --repo path:` が入り、`git -C <dir> commit` が入らない
- `grep -rn "load-assign\|LOAD_ASSIGN\|load-overlay\|LOAD_OVERLAY" bin scripts hooks commands skills | grep -v selftest` が 0 件
- `grep -n "_EXIT_LINE_RE" bin/hirai-task` が 0 件
- `grep -rn "git -C <dir> commit" hooks scripts README.md` が 0 件
- `grep -rn -e "start <n> --approved" -e "start --approved" -e "着手可にするのは人" -e "着手可へは人だけ" commands skills rules docs/rules-reference README.md` が、どれも「無くなった」と述べる行だけ
- このメモと、直した手順書・スキル・rules に、`rules/_meta.md` の禁止語彙が 0 件（`commands/new-draft.md` 手順 4 の grep）

## 11. task

### 11-1. 位置と前後

- 入る wave: —（ハーネスの改善。この提案だけで閉じる）
- 止める依存（既存）: なし
- この設計を待つ既存 task: 導入先 ai-trainer-x の `.claude/rules/tasks.md` の直し（§9 の残り 4）
- 変える既存 task: なし
- 重なりを見る言葉: 「担当」「Assignees」「load-assign」「着手順」「--approved」「着手可は人だけ」「approved_at」「出る条件のコマンド」「load-overlay」「台帳」「チェックリスト」「ひとこと」「git -C」

### 11-2. impact の出力

未実行（tkm-harness は `tasks: github-project` のリポでないため。段は下の表で、この PR の commit の順として扱う）。

### 11-3. 表

段の順は洗い出しの「直す順」に、案内の直しと手順書・検査・版を足したもの。どの段も、先に `scripts/hirai_task_selftest.py` か `tests/smoke-tasks.sh`・`tests/smoke.sh` に落ちる検査を足し、落ちるのを見てから直す。

| id | kind | stream | 題名 | 親 | 止める依存 | 要件 | 完了条件 |
|---|---|---|---|---|---|---|---|
| GHP-1 | 実装 | harness | PR-A 担当（D1）: `bin/hirai-task` の `_load_assignments`・`_write_assignments`・`_assignee_candidates`・`_orca_assignments`（`:6288-6303`・`:6349-6352`・`:6709-6720`）と `scripts/hirai_progress.py` の `worktree_assign`・`merge_assign`・`fallback_assign`（`:246-260`・`:309-317`・`:381-393`）を外し、担当の列・担当の居ないもの・人ごと（`scripts/hirai_load.py:375-392`・`:439-466`）を Assignees で決める。`assign <n> <login> [順]` は Assignees に足し、順を「着手順」に書く。`new --assignee`・`--from-table` の「担当」の列。`show` に Assignees の行。Orca の名前は「いま動いている」の注にだけ使う。`tests/smoke-tasks.sh` case 14（`check14`）の控えの検査を置き換える | — | — | R1 | §10 の R1 の検査が直す前に FAIL・直したあとに PASS |
| GHP-2 | 実装 | harness | PR-E 控えと会話の始まり: `hooks/session-start.sh:240-255` で板の控えが 10 分より古ければ背景で取り直し、時刻を添える。件数（`scripts/ghp-path.sh:87-96`・`:274-400`）と板を同じ取得から作る。`_record_overlay`・`_apply_overlay`（`bin/hirai-task:6321-6347` と呼ぶ所 `:5498`・`:7355`・`:7374`・`:7384`・`:7393`・`:7404`）をやめ、書いた直後に 1 件読み直して板の控えに上書きする。`hooks/coordinator-load.sh:49`・`:57` と `load --cached` に時刻 | — | GHP-1 | R7 | §10 の R7 の検査 |
| GHP-3 | 実装 | harness | PR-C Status（D4 と要判断）: `wave_has_exited`（`:4400-4427`）を wave と子孫の Status・state で決め、`_EXIT_LINE_RE`・`_HUMAN_JUDGMENT_LINE_RE`（`:351`・`:354`）と読む所（`:4425`・`:4450`・`:4549`・`:4956-4957`・`:5755-5756`）を外す。`close-parents` は wave を閉じない（R4.5）。wave-holds（`:4947-4964`）の文を R4.2・R4.3 に。`start` の文書の検査（`:2808-2866`・`:2886-2918`）を止める理由から外し、注の 1 行と `today`・`coverage` の報告に回す | — | GHP-2 | R4・R5 | §10 の R4・R5 の検査 |
| GHP-4 | 実装 | harness | PR-B 承認（D2・D3）: `draft_approved_at`（`:2063-2072`）・`_stage_approval`（`:2490-2508`）・`latest_approval_pr`（`:3700-3711`）・`coverage_findings`（`:3714-`）を、`approved_at`・`approvals` の PR 番号から TL の Approve・「記録:」を GitHub で読む判定に替える（`scripts/hirai_load.py` の `_tl_review`・`RECORD_MARK` を使い、比べる相手は draft の file を最後に変えた commit）。`start --approved`（`:1926-1949`）を exit 2 に。`set <n> Status 着手可 --approved <出どころ>` を足す（feature と `[操作]`。記録のコメント → Status → 読み直し） | — | GHP-3 | R2・R3 | §10 の R2・R3 の検査 |
| GHP-5 | 実装 | harness | PR-D 承認カード: `board`・`load`・`pending`（`:5759-5766`）が項目「ひとこと」「推奨」を読む。`new`・`--from-table`（`:2322-2327`）が項目にも書く。`card --lint`（`:6897-6951`。とくに `:6917-6920`）の向きを逆にし、`card --sync`（`:6819-6860`）は空のときだけ書く | — | GHP-4 | R6 | §10 の R6 の検査 |
| GHP-6 | 実装 | harness | PR-F 台帳と一覧（と D5）: `harness_tasks_form`（`scripts/tasks-path.sh:433-439`）が未設定を `unset` で返し、`hooks/session-start.sh:55-56`・`:83-91`・`scripts/statusline.sh:131-160`・`scripts/tasks-path.sh:446` が台帳へ落ちない。`commands/start-task.md`・`finish-task.md`・`new-task.md`・`state.md` の台帳の節を「`TKM_HARNESS_TASKS=ledger` のときだけ」に。`commands/init.md`・`update.md`（R8.5）。進みを feature の Status で数え（`ready` の未完の行数 `:1418` を外す）、`coverage` の `rows=` の出し方を R9.3 に | — | GHP-5 | R8・R9 | §10 の R8・R9 の検査 |
| GHP-7 | 実装 | harness | 案内の直し: `scripts/orca-worktree.sh` の `orca_howto` に「別のリポも Orca の作業ツリーで（orca worktree create --repo path:<登録の path> --name <名前>。登録の path は orca repo list）」を足し、`hooks/worktree-guard.sh:168` の「別のリポへの commit は git -C <dir> commit で（cd では追えません）」を消す。`README.md:267` も同じ文に | — | — | R10 | §10 の R10 の検査。`tests/smoke.sh` の guard の文の検査が通る |
| GHP-8 | 文書 | harness | 手順書とスキル: `skills/github-project/SKILL.md`（`:3`・`:10`・`:13`・`:24`・`:27`・`:37`・`:46`・`:50`・`:56`・`:66`・`:67`）・`commands/start-task.md:26-29`・`new-task.md:28`・`:44`・`:57`・`new-draft.md:48` と手順 6・`board.md:19`・`:25`・`rules-audit.md:65`・`templates/draft.md:17`・`docs/draft/README.md`・`docs/rules-reference/project-setup.md:43`・`:69`・`README.md:293`・`bin/hirai-task` の冒頭の説明を、R1〜R11 の向きに直す | — | GHP-1〜GHP-7 | R11 | §10 の grep が 0 件 |
| GHP-9 | 検査 | harness | 検査の仕上げ: 段ごとに足した検査を `tests/smoke-tasks.sh` の case と `scripts/hirai_task_selftest.py` にまとめ、壊した複製で FAIL を見る（§10 の 10 通り） | — | GHP-1〜GHP-8 | R1〜R10 | 3 本とも exit 0。壊した複製で 10 通りとも FAIL |
| GHP-10 | 文書 | harness | 版と変更履歴: `CHANGELOG.md`（導入先への影響: `assign` の意味・`start --approved` が無くなる・会話の承認で AI が着手可を書ける・設定の無いリポが止まる・`close-parents` が wave を閉じなくなる・`start` が文書の要判断で止まらなくなる・`load-assign.json` と `load-overlay.json` は消してよい・`TKM_HARNESS_TL` が無いと起票を断る）・`VERSION`・`.claude-plugin/plugin.json`・`.claude-plugin/marketplace.json`（`plugins[0].version`・`metadata.version`）・`README.md` を 4.8.0 に | — | GHP-9 | — | `tests/smoke.sh` case 9 が通る |

## 12. 履歴

- 2026-12-02 起案（利用者の決定 D1〜D5 と、洗い出しの PR-E・PR-F・案内の直しを範囲に入れた）
