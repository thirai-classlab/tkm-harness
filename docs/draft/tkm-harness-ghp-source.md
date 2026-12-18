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
status: 承認
approvals: 設計=PR #15
approved_at: 2026-12-02（PR #15。会話の承認の記録）
merged_into:

起案: 2026-12-02。材料: 導入先 ai-trainer-x での洗い出し（2026-12-02。確かめた 11 か所・情報ごとの表・直す順 PR-A〜F）。行番号は 4.7.1（1d60646）。4.7.0 と 4.7.1 の違いは commands/state.md・scripts/state-index.sh・tests/smoke.sh・README.md と版の表記だけ。ここで引く行は、どれも 4.7.1 の file で確かめた。

決まったこと（利用者・TL thirai-classlab。2026-12-02 のチャット）:
- 原則: やること・担当・状態・親子・依存・承認の正本は必ず GitHub Project（GHP。issue と PR を含む）。資料（issue 本文・設計メモ・台帳・mdv）に写してよいが、道具・手順・スキル・AI は GHP から取る。メソッドやスキルによって取得先が違うのは良くない
- D1 担当: Assignees だけを正にする。手元の割り振りの控え `load-assign.json` はやめ、順番は Project の「着手順」へ。全体像の「担当」の列も Assignees。`hirai-task assign <n> <login>` は GitHub の Assignees を書く（ほかの人も当てられる）。issue 本文の「担当（案）」は資料（道具は読まない）。`new` で起票するとき担当を渡せるようにする
- D2 設計の承認: GitHub の PR（TL の Approve か、TL の「記録:」で始まるコメント）から読む。draft の `approved_at` は写し
- D3 着手の承認（feature と `[操作]` の task）: 正本は Project の Status=着手可。人がボードで動かすか、人が会話で承認したのを受けて AI が Status を書く（そのとき issue に「記録: 会話の承認で着手可にした」を残す）。`start --approved` で承認待ちから進める道は外す。「着手可にするのは人だけ」を改める
- D4 wave が「出た」: wave と子孫の Project の Status で決める。本文の「出る条件のコマンド」の行は資料
- D5 feature 本文のチェックリストの行: 資料。作業の単位は feature、進みは feature の Status で数える（coverage も同じ数え方にする）
- 範囲に入れる: PR-E（古い板の控えを取り直す。書いた直後に 1 件読み直し、手元の重ねには読み直した値を入れる）・PR-F（`TKM_HARNESS_TASKS` が無いとき台帳へ黙って落ちない）
- D1〜D5 の外で、この設計が決めること（承認のときに TL が決め直せる。§8 の「仮置き」）: 会話の承認で着手可にできるのは TL の gh で動く会話だけ（R3.9）・`assign` は置き換えが既定（R1.4）・読む束の要判断は止めたうえで Status=判断待ちを書く（R5）・承認カードは項目が正（R6）・手元の重ね（overlay）は残し、読み直した値を入れる（R7.3）・PR は 3 本に分ける（§9）・4.8.0 より前の形の承認を通す移行の決まり（R2.10）
- 追加（2026-12-02 の指摘）: hook の案内「別のリポへの commit は `git -C <dir> commit` で」を「別のリポも Orca の作業ツリーで（`orca worktree create --repo path:<登録の path>`）」に直す

## 1. 問題

### 提案: やること・担当・状態・親子・依存・承認を、hirai-task・hook・手順書・スキル・AI のどれもが GitHub Project の欄（と PR）から読むようにし、issue 本文・設計メモ・台帳・手元の控えは資料として判断に使わない

**決めること**: この形で 4.8.0 を作るか（`assign` と `[操作]` の承認と、設定の無いリポの動きが変わる）。**推奨**: 承認する

**目的**: 担当・着手してよいか・wave が出たか・進みを、だれが・どの道具で・どの checkout で見ても同じ答えにする。例: ほかの人の task が自分の `ready` に出ない。`[操作]` の承認がボードに残る。設計メモの文字を書き換えただけでは起票が通らない

**位置**: ハーネスの改善。tkm-harness の PR 3 本（§9。この設計メモは 1 本目に積み、承認は 1 本目の上で受ける）。導入先 ai-trainer-x・rmp-app・movie の手当ては §9

**承認すると**: §11-3 の 10 段を 3 本の PR（4.8.0・4.8.1・4.8.2）に分けて、段ごとに先に落ちる検査を足してから積む。導入先は `/tkm-harness:update` のあと、手元の割り振りの控えを読まなくなり、`[操作]` は「承認待ち → 着手可（人がボードで、または TL の会話の承認を受けた AI）→ `start`」の順になる。戻せる（4.7.1 を入れ直す。GHP に書いた Assignees・着手順・Status はそのまま残る）。§8 の仮置き（D1〜D5 の外で決めること）は、承認のときに TL が決め直せる

**しないと**:
- 本文の「担当（案）」だけで Assignees が空の issue が 179 件あった（ai-trainer-x・2026-12-02 の控え）。`ready` と `start` は Assignees だけでほかの人の task を見分ける（`bin/hirai-task:1433-1449`）ので、ほかの人の task が自分の `ready` に出て、`start` が自分を Assignees に入れる（`ensure_assignee` `:6654-6706`）。175 件は 2026-12-02 に写したが、道具はまだ手元の控えと Orca の作業ツリーの名前を担当の列に使う（`:6288-6298`・`:6349-6352`、`scripts/hirai_progress.py:246-260`・`:309-317`・`:381-393`）
- `[操作]` は `start <n> --approved <何でも>` で承認待ちから進行中へ進み、ボードに承認が一度も出ない（`bin/hirai-task:1926-1949`）
- 設計の承認を draft の `approved_at` の文字で決めるので、AI が PR の前に書いた branch では起票が通り、main では断られる（`draft_approved_at` `:2063-2072`・`_stage_approval` `:2490-2508`）
- wave を閉じても、本文に「- 出る条件のコマンド: exit 0」が無いと「出ていない」と数える（`wave_has_exited` `:4400-4427`）。ai-trainer-x の 4 つの wave（#13〜#16）はどれもこの行が無く、W1 を閉じても W2 の task が依存待ちのまま残る
- 会話の始まりに、取った時刻の違う 2 つの数が並ぶ（17:46 の件数の控えの 1 行と、70 分前の板の控えの表。`hooks/session-start.sh:248`。2026-12-02 18:0x の実測）。件数の行は「（HH:MM 時点）」（`scripts/ghp-path.sh:156-160`）、表は「控えは N 分前の数です」（`bin/hirai-task:6424-6430`）を出すが、会話の始まりで取り直すのは件数の `line --refresh`（`hooks/session-start.sh:73`）だけで、古い板の控えは取り直さない

**注意**: 導入先で意味や見え方が変わるものが多い（`assign`・`[操作]` の承認・設定の無いリポ・設計の承認の読み方・wave の「出た」・承認カード・進みの % ほか。一覧は GHP-10）。とくに設計の承認は、PR 番号の無い `approved_at` では新しく起票できなくなる（rmp-app は `status: 承認` の draft 37 件のうち 19 件が「PR の merge で承認」の形で、R2.10 の移行の決まりで通す。TL の設定が無い導入先は §9 の手当てが要る）

## 2. 目指す状態

### 追加された要件

### 要件 GHP-R1: システムは、担当を GitHub の Assignees だけで決める
- GHP-R1.1 Given Assignees がほかの人だけの task に、手元の `load-assign.json` で自分の作業セッションの名前が書かれている When `hirai-task load`・`board` を出す Then 担当の列はその人（`TKM_HARNESS_PEOPLE` があれば表示名）で、控えは読まない
- GHP-R1.2 Given 本文の「## 担当（案）」が自分で Assignees がほかの人 When `ready` Then 自分の候補から外して末尾の「ほかの人の task」に出す（本文の節は読まない）
- GHP-R1.3 Given 進行中で Assignees が空の task があり、Orca の作業ツリーの名前にその番号がある When `load` Then 「担当の居ないもの」に出す。Orca の名前は「いま動いている」の注にだけ出し、担当には使わない
- GHP-R1.4 Given どの task・feature でも When `hirai-task assign <n> <login> [順]` Then Assignees を login だけに置き換え（ほかの人も当てられる。足すときは `--add`）、順があれば Project の「着手順」に書き、書いた直後にその item を 1 件読み直して Assignees と着手順を出す（仮置き。置き換えを既定にするのは、2 人が並ぶと `split_others_tasks`〔`bin/hirai-task:1433-1449`〕が 2 人とも「自分の task」と見て、2 つの会話が同じ task を取るため）
- GHP-R1.5 Given login が GitHub の名前の形でない、GitHub が当てられないと返す（Assignees に入らない）、または順を渡したのに Project に「着手順」の項目が無い（任意の項目。`docs/rules-reference/project-setup.md:56`） When `assign` Then 何も書かずに exit 2 で理由を出す
- GHP-R1.6 Given どのコマンドでも When 動く Then `load-assign.json` を読まない・書かない（残っていても無視する）。`assign <n> --clear` は exit 2 で「手元の控えは無くなった。外すのは gh issue edit <n> --remove-assignee <login>」と出す
- GHP-R1.11 Given Assignees が 2 人以上の task When `ready`・`start` Then 自分が入っていれば候補に出すが、「#n は 2 人（a・b）が担当」と 1 行出し、外すコマンドを添える
- GHP-R1.12 Given Assignees の入った feature の子で、Assignees が空の 進行中・レビュー中 の task When `load` Then 「担当の居ないもの」に出さない（feature の担当が子も持つ。2026-12-03 利用者の決定〔レビューの P2-16 の案 A〕）
- GHP-R1.7 Given When `hirai-task new <題> --assignee <login>`（くり返し可）、`new --from-table` の表に「担当」の列がある Then 作った issue の Assignees に入れる。担当の無い行は空のまま
- GHP-R1.8 Given どの task でも When `hirai-task show <n>` Then Assignees の行を出す（AI が着手の前に欄から読めるように）
- GHP-R1.9 Given Assignees の入った feature（子の task の有無を問わない） When `load` Then 担当の表にその feature の行を入れる（今は手元の控えに載った feature だけを入れる。`scripts/hirai_load.py:331-334`）
- GHP-R1.10 Given When `load` の「いま動いている」・`board --progress` Then 担当の名前は Assignees（`TKM_HARNESS_PEOPLE` があれば表示名）で出し、Orca の作業ツリーの名前は同じ行の注にだけ出す（今は作業ツリーの名前が担当。`scripts/hirai_load.py:534-538`・`scripts/hirai_progress.py:372-375`）

### 要件 GHP-R2: システムは、設計の承認を GitHub の PR から読み、draft の `approved_at` は写しとして扱う

承認と draft の前後は時刻で比べない（承認のあと AI が `approved_at`・§12 を書く commit が必ず入る。squash・rebase で committer の日時は変わる。手元の `%cI` は +09:00 で GitHub は Z）。比べるのは**承認した commit の時点の draft の中身**と今の中身で、承認の写しの欄（`status`・`approved_at`・`approvals`・`merged_into`）と §12 履歴は比べない。

- GHP-R2.1 Given draft の `approved_at` が `<日付>（PR #<n> の Approve）` で、PR #n の変えた file にその draft があり、PR #n に TL（`TKM_HARNESS_TL`）の APPROVED のレビューがあって、そのレビューの commit（`commit.oid`）の時点の draft と今の draft が、写しの欄と §12 を除いて同じ When `hirai-task new --from-table <draft>`・`new --from-draft <draft>` Then 起票する（TL のレビューは最新の 1 件でなく全部を読み、条件に合う APPROVED が 1 件あればよい。設計を Approve したあと同じ PR の実装に変更依頼を出しても、設計の承認は消えない）
- GHP-R2.2 Given 作者が TL の PR When TL の書いた「記録:」で始まるコメントに `head <oid>` があり、その oid の時点の draft と今の draft が R2.1 と同じ比べで同じ Then 起票する（AI は「記録:」に、承認を受けた時点の PR の head の oid を書く。`commands/new-draft.md` 手順 6 と 4.7.0 の記録の書き方を直す）
- GHP-R2.3 Given PR に TL の APPROVED も「記録:」も無い、承認した時点から draft の中身が変わった、または PR #n の変えた file にその draft が無い When 起票 Then exit 2 で理由（どれに当たったか）を出し、何も作らない。中身が変わったときは「TL にもう一度頼む（gh pr edit <n> --add-reviewer <TL>）」を添える
- GHP-R2.4 Given `approved_at` に PR 番号が無い（日付だけ・「チャット」） When 起票 Then exit 2「承認の PR が無い。PR に Approve か『記録:』を残してから」（R2.10 の前の形を除く）
- GHP-R2.5 Given `TKM_HARNESS_TL` が未設定 When 起票 Then exit 2「TL が未設定なので承認を読めない（/tkm-harness:config tl <login>）」。`coverage` は 1 行「TL 未設定」と出し、承認済みの draft を起票漏れに数えない
- GHP-R2.6 Given `approvals:` に段ごとの PR（`要件=PR #a 設計=PR #b`） When 起票・`coverage` Then 段ごとにその PR を同じ判定で読む（1 回の実行で同じ PR は 1 回だけ引く）
- GHP-R2.7 Given 承認の PR が merge 済み・閉じている When 起票・`coverage`・`design-merge` Then 開いた PR と同じ判定で読む（PR 番号を指して引き、その時点の draft は GitHub の contents API で oid を指して読む。手元に commit が無くてもよい。今の PR の読みは開いた PR だけ〔`prs['open']`〕）
- GHP-R2.8 Given 「記録:」で始まるコメントを TL 以外が書いた When 起票 Then 承認と数えない（今の `_record_is_latest`〔`scripts/hirai_load.py:629-633`〕は書いた人を見ず、PR を引く query〔`bin/hirai-task:5942`・`:6108`〕はコメントの作者を取らない。作者を引く読みを足す）
- GHP-R2.9 Given When `hirai-task design-merge <draft>`（要件の段の承認を見る。`bin/hirai-task:4224`） Then R2.1〜R2.8 と同じ判定で承認を見る
- GHP-R2.10 Given `approved_at` が 4.8.0 より前の形（「（PR #n の merge で承認）」で PR #n が merge 済みかつ変えた file にその draft がある） When 起票・`coverage`・`design-merge` Then 承認と数える（その形では merge が承認だった。中身の比べはしない）。PR 番号の無い前の形（日付だけ・「チャット」・「テックリード」）は起票では R2.4 で断り、`coverage` では「前の形の承認（PR 番号なし）N 件」と別に数えて起票漏れに数えない
- GHP-R2.11 Given 承認を読む GitHub への問い合わせが落ちた When 起票 Then exit 1「承認を確かめられなかった（GitHub）」で何も作らない。`coverage` は「承認を確かめられなかった」と出し、起票漏れに数えない

### 要件 GHP-R3: システムは、着手の承認を Project の Status=着手可 だけで受ける
- GHP-R3.1 Given どの task でも When `hirai-task start <n> --approved <x>` Then exit 2「--approved は無くなった。人がボードで着手可にするか、会話の承認を受けて hirai-task set <n> Status 着手可 --approved <出どころ>」で何も書かない
- GHP-R3.2 Given 承認待ちの feature で、blocked by の開いたものが 0 件で、TL が会話で着手を承認した When AI が `hirai-task set <n> Status 着手可 --approved "<出どころ>"` Then 先に issue に AI の印（`<!-- ai -->`。`hirai-task comments` が利用者の発言として拾わない。`bin/hirai-task:347`）つきの「記録: 会話の承認で着手可にした（出どころ: <出どころ>）」のコメントを残し、そのあと Status を着手可に書き、1 件読み直して出す
- GHP-R3.3 Given 承認待ちの `[操作]` の task When 同じ `set … --approved` Then 親の feature と blocked by の判定（`task_not_startable_reason` の目印を見ない判定）を通るときだけ、記録を残して着手可に書く。通らなければ exit 2 で理由を出し、記録も残さない
- GHP-R3.9 Given 今の Status が承認待ち以外（判断待ち・保留・依存待ちなど）、または `[User]` の task When `set <n> Status 着手可 --approved` Then exit 2 で何も書かない（`--approved` で動かせるのは承認待ちからだけ。判断待ちを会話の承認で外す道を作らない）
- GHP-R3.10 Given gh の login（`gh api user`）が `TKM_HARNESS_TL` でない When `set … --approved` Then exit 2「会話の承認で着手可にできるのは TL の会話だけ。人がボードで動かす」（仮置き。エンジニアの AI が自分の feature を着手可にする道を作らない）
- GHP-R3.11 Given 着手可の `[操作]` の task When `ready`・`pick_next` Then 候補に出さない（今の `[User]` と同じく外す。`bin/hirai-task:1227-1246`）。`board` の「あなたの番」に出し、`start <n>` で番号を指したときだけ進める（ほかの会話や /goal のループが権限の要る操作を拾わない）
- GHP-R3.12 Given 直近 24 時間に `--approved` で着手可にした item がある When `today` Then 番号・出どころ・書いた人を 1 行ずつ出す
- GHP-R3.4 Given `--approved` の値が空・改行を含む・200 字を超える When `set` Then exit 2 で何も書かない
- GHP-R3.5 Given feature か目印つきの task で `--approved` が無い When `set <n> Status 着手可` Then 今までどおり exit 2（人がボードで動かすか、会話の承認を受けて `--approved`）
- GHP-R3.6 Given 着手可の `[操作]` の task When `start <n>` Then 進行中へ進める。承認待ちの `[操作]` は exit 2「着手可になってから」
- GHP-R3.7 Given 記録のコメントは残ったが Status の書き込みが落ちた When 同じ `set … --approved` を打ち直す Then 直近の同じ記録があれば 2 本目を書かずに Status だけを書く
- GHP-R3.8 Given 道具が断る・案内する文（`ready`・`start`・`board`・`today`・承認カードの出力） When 承認待ちの `[操作]` や feature を出す Then 「`start <n> --approved`」を案内せず、「人がボードで着手可にするか、会話の承認を受けて `set <n> Status 着手可 --approved <出どころ>`」を案内する

### 要件 GHP-R4: システムは、wave が「出た」かを wave と子孫の Project の Status で決める
- GHP-R4.1 Given wave が閉じているか Status=完了 で、子孫の task が全部 完了・保留（閉じたものを含む） When `unblocked`・`align`・`today`・起票の承認カード Then 出たと数える。本文に「出る条件のコマンド」の行が無くても同じ
- GHP-R4.2 Given 子孫の task が全部 完了・保留だが、wave が開いていて Status が完了でない When `today` Then 出たと数えず、wave-holds に「#N の子は終わった。出る条件を確かめて、ボードで wave を完了にする」と出す（本文に行を書け、とは出さない。本文の「なし（人の判断）」の行のあり・なしでも変えない）
- GHP-R4.3 Given wave が閉じたが子孫に未完了の task がある When `today` Then 出たと数えず、wave-holds に「#N は閉じたが子孫 #m が未完了」と出す
- GHP-R4.4 Given 本文の「出る条件のコマンド」の行（`exit 0`・`なし（人の判断）`）のあり・なしだけが違う 2 つの wave When 判定・`close-parents`・wave-holds Then 結果は同じ
- GHP-R4.5 Given wave の直下の子が全部閉じた（本文に `exit 0` の行があってもなくても） When `close-parents` Then wave は閉じない（feature だけ閉じる）。wave を完了にする・閉じるのは人（ボード）。今は本文に `exit 0` の行があるときだけ閉じている（`bin/hirai-task:4549`）
- GHP-R4.6 Given Status=保留 の wave（常設の wave は保留にする。本文の「- 常設: はい」は読まない） When `today` の wave-holds Then 出さない
- GHP-R4.7 Given When `board`（`scripts/hirai_board.py` の `has_exited`・`exit_text`〔`:158-173`〕と凡例〔`:686-688`〕） Then R4.1〜R4.3 と同じ判定と文で「出た」を出す（board だけ本文の行で決める形を残さない）

### 要件 GHP-R5: システムは、着手してよいかを GHP の Status と blocked by で決め、文書の要判断は GHP の Status に写してから止める

守りは緩めない（今 `start` が止める場面では、4.8.0 でも止める）。変えるのは、止めた理由を GHP の Status に写し、`ready`・`board` とそろえること。

- GHP-R5.1 Given 着手可の task で、読む束の file に `[要判断: …]` がある When `start <n>` Then 進行中にせず、その task の Status を判断待ちに書き、1 件読み直して、exit 2 で path・行と「判断の issue を blocked by に張る（gh で）。決まったら人がボードで着手可に戻す」を出す（今は exit 2 だけで Status を変えないので、`ready` に出たまま `start` が断り続ける。`bin/hirai-task:2808-2864`・`:2886-2918`）
- GHP-R5.2 Given 目印の提案が失効・取り込み済み・版の差がある When `start <n>` Then 今までどおり exit 2 で止め、`--reread` を案内する（Status は書かない。版をそろえれば着手できるため）
- GHP-R5.3 Given 開いた task の読む束に `[要判断: …]` がある When `today`・`coverage` Then 番号・path・行を出し、Status が判断待ちでなければ「判断待ちにする: hirai-task set <n> Status 判断待ち」を 1 行添える
- GHP-R5.4 Given Status=判断待ち の task When `ready`・`start` Then 今までどおり出さない・断る（GHP の Status で止まる）。判断待ちから着手可へは `--approved` で動かせない（R3.9）

### 要件 GHP-R6: システムは、承認カードの「決めること」「推奨」を Project の項目「ひとこと」「推奨」から読む
- GHP-R6.1 Given 項目「ひとこと」「推奨」と本文のカードが違う When `board`・`load`・`pending` Then 項目の値を出す
- GHP-R6.2 Given 項目が空で本文にカードがある When `board` Then 「ひとこと未記入（card <n> --sync で本文から写せる）」と出し、本文の値は出さない
- GHP-R6.3 Given When `new`・`new --from-table` で feature・`[操作]` を起票する Then 本文のカードと同じ値を項目「ひとこと」「推奨」にも書く
- GHP-R6.4 Given 項目と本文が違う When `card --lint` Then 「#n 本文のカードが項目と違う（項目が正。本文は資料）」と出す。`card <n> --sync` は項目が空のときだけ書き、違うときは書かずに同じ文を出す

### 要件 GHP-R7: システムは、古い板の控えを間引いて取り直し、書いた直後は GHP を 1 件読み直した値を手元の重ねに入れる

件数の行（「（HH:MM 時点）」`scripts/ghp-path.sh:156-160`）と `load --cached` の表（「控えは N 分前の数です」`bin/hirai-task:6424-6430`）は、もう時刻を出している。足りないのは、古い板の控えを会話の始まりで取り直さないことと、書いた直後の重ね（overlay）に GHP でなく書いた値を入れていること。重ねそのものは残す（板の取り直しの最中に書いた行が古い板で上書きされるのを埋めている。`:5923`・`:6337`）。

- GHP-R7.1 Given 板の控えが 10 分より古い When 会話の始まり（`hooks/session-start.sh`） Then 背景で板の取り直しを 1 回起こし、今ある「控えは N 分前の数です」の行に「背景で取り直しています」を足す（行は増やさない）。ほかの会話がすでに取り直している（共有の鍵がある）か、直近の取り直しの始まりから 10 分たっていなければ起こさない（Orca で担当を何本同時に開いても取り直しは 1 本）
- GHP-R7.2 Given 板の控えを取り直す When 控えに書く Then 時刻（`fetched_epoch`）は取得の始めの時刻にし（今は終わり。`bin/hirai-task:5640-5664`）、file は鍵を取ってから置き換える（今は鍵なし。`:5855`。控えは作業ツリーをまたいで 1 つ。`:734-740`）
- GHP-R7.3 Given `start`・`done`・`set`・`review`・`reopen`・`after-merge`・`assign` が GHP に書いた When 書いた直後 Then その item を GHP から 1 件読み直し、読み直した値を手元の重ね（`load-overlay.json`）に入れる（今は書いた値を入れる）。重ねの行は、その行より後に始まった板の取得が届いたら外す（今の `LOAD_FETCH_SECONDS` の考えのまま）
- GHP-R7.4 Given 読み直しが書く前の値を返す（反映の遅れ） When 2 秒おきに 3 回まで読み直しても同じ Then 書いた値を重ねに入れ（今までどおり）、「GitHub の反映を確かめられなかった: #n（次の load で入る）」と 1 行出す。書き込みの結果（exit）は変えない（眠る時間は合わせて 6 秒。読み直し全体に 15 秒の締め切りを付け、Project の番号は 1 回だけ引く。CHANGELOG に書く）
- GHP-R7.5 Given 控えを読んで出す所のうち、時刻を出していない所（`hooks/coordinator-load.sh`・`board --cached`） When 出す Then 取得の時刻を添える（`scripts/statusline.sh` は 10 分より古いときだけ「(N 分前)」）

### 要件 GHP-R8: システムは、`tasks` の設定が無いとき台帳の形に落ちず、決まっていないと言って止まる
- GHP-R8.1 Given `TKM_HARNESS_TASKS` も mode.yml の `tasks:` も無い（空・未知の値も） When 会話を開く Then 1 行目の設定の行に `tasks: 未設定`、やることの行（2 行目）に「tasks: 未設定（/tkm-harness:config tasks ledger か github-project を選ぶ）」と出し、台帳の件数は出さない
- GHP-R8.2 Given 未設定 When `/tkm-harness:new-task`・`start-task`・`finish-task` Then 台帳の手順に進まず、形を聞いて止まる。`state save` は止めずに保存を続け、進行中のタスクの欄に「tasks 未設定のため控えない」と書く（止めると経緯の保存まで止まるため）
- GHP-R8.3 Given `TKM_HARNESS_TASKS=ledger` When どこでも Then 今までどおり台帳の形
- GHP-R8.4 Given 未設定 When 画面下（statusline） Then やることの件数を出さず「tasks 未設定」と出す
- GHP-R8.5 Given When `/tkm-harness:init` が台帳を作る Then `TKM_HARNESS_TASKS=ledger` も書く。`/tkm-harness:update` は、2.x の控えがあれば今までどおり `harness_tasks_migrate`（`scripts/tasks-path.sh:686-`。前の設定を写すだけで、見分けではない）で書き、控えも設定も無いリポでは 1 回だけ形を聞いて書く（ほかに自動では見分けない）
- GHP-R8.6 Given 未設定 When `/tkm-harness:config`（`commands/config.md:21-28`）・`rules-audit`（`commands/rules-audit.md:62`） Then 台帳の枝へ進まず「tasks 未設定」と出す

### 要件 GHP-R9: システムは、作業の単位を feature にし、進みを feature の Status で数える（本文のチェックリストは資料）
- GHP-R9.1 Given feature の本文に `- [x] PZ-06`・`- [ ] PZ-07` があり Status=進行中 When `load`・`board`・`coverage` Then 進みは feature 1 件の「進行中」として数え、チェックの数は数えない
- GHP-R9.2 Given 子の task の無い着手可の feature When `ready` Then `[feature]` の行で出し、本文の未完の行数は添えない
- GHP-R9.3 Given 設計メモの表の行が feature の目印の `rows=` にある When `coverage` Then 「起票済み（#N の行。進みは #N の Status: <値>）」と出す
- GHP-R9.4 Given 子の task が無い feature（本文のチェックの行の有無を問わない） When 承認カード・`board` の止まりの判定（`feature_has_rows`〔`bin/hirai-task:6791-6794`〕・`:6808`） Then 「承認しても動かない」と出さない（作業の単位は feature なので、子が無くても feature 自体を進められる。R9.2 と同じ向き）

### 要件 GHP-R10: システムは、別のリポの作業も Orca の作業ツリーでするよう案内する
- GHP-R10.1 Given `worktree: block` のリポで、Orca の作業ツリーでない会話が git commit をした When `hooks/worktree-guard.sh` が止める Then 文に「別のリポも Orca の作業ツリーで（orca worktree create --repo path:<登録の path> --name <名前>。登録の path は orca repo list）」が入り、「git -C <dir> commit で」は入らない
- GHP-R10.2 Given `worktree: block`・`warn` で Orca の作業ツリーでない When 会話の始まり（`scripts/orca-context.sh`） Then 同じ 1 文が出る（文は `scripts/orca-worktree.sh` の `orca_howto` の 1 か所に置き、guard と開始時が同じものを出す）

### 要件 GHP-R11: 手順書とスキルは、AI に GHP の欄を先に読ませ、本文の節は資料と書く
- GHP-R11.1 Given 着手の前 When AI が `skills/github-project/SKILL.md` に従う Then `hirai-task show <n>` で Status・種別・親・blocked by・Assignees を欄から読み、`gh issue view <n>` で本文を読む。本文の「担当（案）」「依存（計画の id）」が欄と違えば欄が正
- GHP-R11.3 Given When `/tkm-harness:state save` が進行中の issue を控える（`commands/state.md:18`） Then Project の Status=進行中 で自分が Assignees に入っている issue から取る（commit の件名の `(#n)` から取らない）
- GHP-R11.2 Given When §10 の grep（語と対象は §10 の 1 か所に置く） Then 0 件（CHANGELOG と、無くなったことを述べる行は除く）

### 変更された要件

- GHP-R4.8（4.9.1 で足した。決まりの変更） Given 種別 feature の直下の子の issue が全部閉じたが、本文に未チェックの `- [ ]` の行が 1 行以上残る（または本文を読めなかった） When `close-parents`（`today`・`after-merge` から呼ばれるときも） Then その feature は閉じず、計画（`--json` の `kept_open`）に「本文に未チェックが残る」（読めなければ「本文を読めていない」）の理由と未チェックの行数を添えて並べ、画面にも 1 件 1 行で出す。wave は今までどおり閉じない（R4.5）。wave の本文は今までどおり読まない（R4.4）。理由: heyapro-app #2449（2026-12-06 の事故）。BE・FE をチェックリストの行にした feature（#769）は、設計の task の issue を閉じると直下の子が全部閉じたことになり、実装が残ったまま自動で閉じうる（#2427・#2428 を issue で起票して避けた）。今までの「bodies は読まない（本文の行で答えを変えない）」は wave の出る条件の行についての決まり（R4.4）で、feature の閉じ方まで本文を読まないとしていたのを改める。R9 の「本文のチェックリストは資料」（進みは数えない）は変えない。閉じない側だけに本文を使う（本文で閉じることは無い）

- GHP-R2.12（4.11.0 で足した。決まりの変更） Given 設定 `TKM_HARNESS_APPROVERS`（settings の file の `env`。カンマ区切りの GitHub の login。各項目の前後の空白と空の項目は捨て、大小は区別しない。一時の上書きは `HC_APPROVERS`。読む順は `TKM_HARNESS_TL` と同じ） When 設計の承認を読む（起票・`coverage`・`design-merge`。R2.1〜R2.11） Then 一覧の**全員**の APPROVED のレビューを承認と数える（一覧に無い人は、TL でも数えない。TL も数えるなら一覧に入れる）。会話の承認で着手可にする道（`set … --approved`。R3.7・R3.10・R3.12）は、一覧があっても今までどおり `TKM_HARNESS_TL` の 1 人だけ（TL の決定 2026-12-18。何に手を付けるかは TL が決める）。設定が無い・空白とカンマだけなら、今までどおり `TKM_HARNESS_TL` の 1 人だけ。作者が TL の PR の「記録:」（R2.2）は、一覧があっても TL が書いた物だけを数える（R2.8。TL が未設定なら数えない）。断る文は数える人の一覧を出す（「PR #n に承認者（a・b）の Approve も、TL（a）の「記録:」（head <oid>）も無い」・「承認者（a・b）にもう一度頼む（gh pr edit <n> --add-reviewer <作者でない承認者>）」）。TL も承認者も無いときは R2.5 の文を「TL も承認者も未設定なので承認を読めない（/tkm-harness:config tl <login> か approvers <login>,<login>）」に、`coverage` の 1 行を「TL も承認者も未設定」にする。TL の役割（会話の承認で着手可にする人・レビューを頼む相手・`pr_turns` の番の数え・「あなたの番」）は変えない。承認者が自分の PR を Approve する道は GitHub が断るので、道具では足さない。理由: 導入先 ai-trainer-x の TL の指示（2026-12-18。設計の承認と取り込みを、TL のほかにもう 1 人ができるようにする）。GitHub の権限と導入先の決まりの文は直したが、道具が TL 1 人の Approve と「記録:」しか数えず、ほかの人だけが Approve した設計の PR から起票できなかった。作者が TL の PR は、会話の承認の「記録:」のほかに、ほかの承認者の Approve でも承認になる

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

- 4.7.0 の `pr_turns`（`scripts/hirai_load.py:658-668`。補助の `_tl_review`・`_after_last_commit`・`_record_is_latest` は `:600-652`）: だれの番かを、TL の最新の意見（latestOpinionatedReviews）・「記録:」・最後の commit との時刻の前後で決めている。設計の承認（R2）には**そのままは使えない**: 時刻で比べる（承認のあとの写しの commit・squash・rebase で誤って断る）・最新の意見だけを読む（実装への変更依頼で設計の承認が消える）・「記録:」の書いた人を見ない・開いた PR だけを読む。R2 は `RECORD_MARK` の語だけを共有し、読みは新しく足す（PR 番号を指してレビュー全部・作者つきのコメント・変えた file・oid の時点の draft を引く）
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
| 承認と draft の比べ | A 承認した commit の時点の draft の中身と今の中身（写しの欄と §12 を除く） | 採る | 承認のあとの写しの commit・squash・rebase に左右されない。どの checkout でも同じ答え |
| | B draft を最後に変えた commit の時刻と承認の時刻 | 採らない | 承認のあと AI が `approved_at` を書く commit が必ず入るので、ほぼ毎回断る |
| 前の形の承認 | A「PR の merge で承認」で PR が merge 済みなら通す。PR 番号の無い形は新しい起票だけ断る | 採る（仮置き） | rmp-app の 37 件を壊さない。起票済みの draft は困らない |
| | B 4.8.0 から全部断り、導入先に記録を残させる | 採らない | 導入先ごとに 20 件以上の手当てが要る |
| 着手の承認 | A Status=着手可 だけ。人か、会話の承認を受けた AI が書き、AI は記録を残す | 採る（D3） | ボードに必ず承認が出る。人がボードを開かなくても進める |
| | B 人がボードで動かしたものだけ | 採らない | 会話で承認した人に、ボードを開く手間が残る |
| | C 今の `start --approved` | 採らない | 何を書いても通り、ボードに出ない |
| 会話の承認を受けられる会話 | A TL の gh で動く会話だけ（`gh api user` が `TKM_HARNESS_TL`） | 採る（仮置き） | エンジニアの AI が loop の仮置きで自分の feature を着手可にする道を、道具で止められる |
| | B だれの会話でもよい（記録だけ残す） | 採らない | 道具は「人が承認したか」を確かめられない |
| wave の出た | A wave と子孫の Status | 採る（D4） | GHP だけで決まる |
| | B 行を必須にし、導入先に書かせる | 採らない | 本文の文字で状態が決まるまま |
| 控え | A 時刻を添え、古ければ取り直す。書いた直後は 1 件読み直す | 採る | 会話の始まりを速いまま保ち、古さが見える |
| | B 控えを使わず毎回 GHP を読む | 採らない | 会話の始まりが数秒遅れる |
| 書いた直後の重ね | A 重ねは残し、読み直した値を入れる | 採る（仮置き） | 取り直しの最中に書いた行が古い板で上書きされるのを、今の重ねが埋めている |
| | B 重ねをやめ、板の控えのその行に上書きする | 採らない | 取り直しと書き込みが重なると書いた行が消える。並行の会話の書き込みも消える |
| 読む束の要判断 | A 止めたうえで Status=判断待ちを書く | 採る（仮置き） | 守りを緩めず、`ready`・`board` と答えがそろう |
| | B 止めずに 1 行の注を出す | 採らない | 判断の残る task が進行中になる（守りが緩む） |
| `assign` | A 置き換えが既定、足すのは `--add` | 採る（仮置き） | 2 人が並ぶと 2 つの会話が同じ task を取る |
| | B 足すだけ | 採らない | 同上 |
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

各論点の A。D1〜D5 に当たる論点は利用者（TL）の決定（2026-12-02 のチャット）。「仮置き」の論点（D1〜D5 の外。冒頭の「D1〜D5 の外で、この設計が決めること」）は、この設計メモの承認で決まり、承認のときに TL が決め直せる。ADR には起こさず、この設計メモで引く（tkm-harness には ADR の置き場が無い。4.7.0 の TKP と同じ扱い）。

## 7. 範囲

- 入れる: 担当（R1）・設計の承認（R2）・着手の承認（R3）・wave の出た（R4）・着手の判定（R5）・承認カード（R6）・控えと会話の始まり（R7）・設定の無いリポ（R8）・チェックリスト（R9）・別のリポの案内（R10）・手順書とスキルの文（R11）・検査・CHANGELOG
- 入れない:
  - GHP に新しい欄は足さない（「担当」の欄も足さない。「着手順」「ひとこと」「推奨」は今ある欄）
  - 台帳の形（`tasks: ledger`）の承認の読み方（`commands/new-task.md` の台帳の手順は `approved_at` のまま。GHP が無い形のため）
  - wave の本文の「- 常設: はい」を Project の欄に移すこと（R4.5 で道具が wave を閉じなくなり、この行を読む所が無くなる。常設の wave は Status=保留 にする〔R4.6〕。行は資料として残してよい）
  - 件数の行と板の表を同じ取得から作ること（どちらももう時刻を出している。件数の数え方〔`scripts/ghp-path.sh:274-400`〕と板の数え方が一致するかは確かめていない。次の版で見る）
  - 「- today は書かない: はい」（`NO_TODAY_MARK`。`bin/hirai-task:349`・`:4639-4647`）: 開いた issue の本文にこの行があると、`align`・`close-parents`・`today` が書き込みをやめる。やること・状態の正本ではなく、道具の書き込みを止める非常の印で、GHP に置き換える欄が無い（ラベルは使わない）。そのまま残す
  - 導入先への書き込み（Assignees の写し・#98 の blocked by・本文の節の名前）。§9 に手順だけ書く
  - GitHub の ruleset・CODEOWNERS・ラベル（4.7.0 と同じ）
  - issue 本文の「担当（案）」「依存（計画の id）」の節を消すこと（資料として残してよい）

## 8. リスク

| リスク | 兆候 | 手当て |
|---|---|---|
| AI が会話の承認なしに `set … --approved` で着手可にする（道具は人が承認したかを確かめられない） | ボードの承認待ちが、人の答えの無いまま着手可になる | TL の gh の会話だけに限る（R3.10）。動かせるのは承認待ちからだけ（R3.9）。記録のコメントに出どころ（会話の答えの要約）を書く。`today` が直近 24 時間の分を出す（R3.12）。SKILL.md に「人の答えを引けないときは打たない」を書く |
| rmp-app など、PR 番号の無い前の形の承認が残る導入先 | 新しい行を足した draft から起票できない | R2.10 で「PR の merge で承認」の形は通す。PR 番号の無い形（rmp-app で 3 件以上）は、新しく起票するときだけ TL の承認を PR に残し直す。CHANGELOG に書く |
| `TKM_HARNESS_TL` の無い導入先（rmp-app） | 起票が「TL が未設定」で断られる | §9 の手当て（`/tkm-harness:config tl <login>`）。`coverage` は 1 行で知らせ、起票漏れに数えない（R2.5） |
| 承認のあとに draft の本文を直すと、起票が断られる（R2.3） | `new --from-table` が「承認した時点から draft が変わった」で exit 2 | 出力に「TL にもう一度頼む（gh pr edit <n> --add-reviewer <TL>）」を添える。誤字の直しでも同じに扱う（どこまでを軽い直しとするかを道具は決めない）。写しの欄と §12 だけの直しは断らない |
| 承認の読みが GitHub への問い合わせを増やす | draft が多いリポで `coverage` が数秒以上 | 1 回の実行で同じ PR は 1 回だけ引く。落ちたら「確かめられなかった」と出し、起票漏れに数えない（R2.11） |
| 書いた直後の読み直しが、反映の遅れで古い値を返す（R7.4） | 書き込みが遅くなる（眠る 6 秒＋全体の締め切り 15 秒） | 2 秒おきに 3 回まで。だめなら書いた値を重ねに入れて 1 行出す（今までどおりの動き） |
| `start` が要判断で Status=判断待ちを書く（R5.1） | 読む束の書き誤りで、着手可の task が判断待ちになる | 出力に path・行を出す。戻すのは人がボードで着手可へ（AI の `--approved` では戻せない） |
| 導入先の画面下と会話の始まりが食い違う | ai-trainer-x・rmp-app は画面下に写しの `.claude/statusline.sh`・`tasks-path.sh` を使う（rmp-app は auto_sync が off）。`/tkm-harness:update` まで R7.5・R8.4 が届かない | CHANGELOG と §9 に「`/tkm-harness:update` で写しも入れ替える」を書く |
| 仮置き: wave を閉じる人（R4.5） | 子が全部閉じた wave が開いたまま残る | 「人がボードで完了にする」（今の `exit 0` の行の門を、人の判断に置き換える）。子が閉じたら道具が閉じる案は、出る条件の確かめが無くなるので採らない。承認のとき TL が決め直せる |
| 仮置き: 会話の承認は TL の会話だけ（R3.10） | エンジニアが自分の feature を会話で進めたいとき、ボードを開く手間が残る | 承認のとき TL が決め直せる（「担当の会話も可」にするなら R3.10 を外す） |
| 仮置き: `assign` は置き換えが既定（R1.4） | 2 人で持ちたい task で、前の人が外れる | `--add` で足す。2 人以上なら `ready`・`start` が 1 行出す（R1.11） |

## 9. 出し方と戻し方

- 出し方（tkm-harness）: PR を 3 本に分ける（仮置き。1 本に積むと bin のおよそ 60 か所と文書 15 本の差分になり、見る人が 1 人では追えない）。この設計メモは 1 本目に積み、承認は 1 本目の上で受ける（2 本目・3 本目はこの承認を引く）。どの PR も作者が TL（thirai-classlab）なので、GitHub は TL のレビュー依頼と Approve を受け付けない。承認は TL が会話で答え、AI が PR に「記録: …（head <oid>）」のコメントを残す。取り込みは TL
  - 1 本目（4.8.0）: 設計メモ・別のリポの案内（R10）・設定の無いリポ（R8）。どちらも小さく、ほかの段に依存しない
  - 2 本目（4.8.1）: 担当（R1）・控え（R7）。R1.4 の読み直しは R7.3 の仕組みを使うので同じ PR
  - 3 本目（4.8.2）: wave と要判断（R4・R5）・承認（R2・R3）・承認カード（R6）・チェックリスト（R9）
- 導入先の更新: `/tkm-harness:update` で写し（`.claude/statusline.sh`・`tasks-path.sh` など）も入れ替える。`tasks` の設定が無いリポは 1 回だけ形を聞かれる。`.git/hirai-task/load-assign.json` は読まなくなるので消してよい（消さなくても害は無い）
- 戻し方: 4.7.1 を入れ直す。GHP に書いた Assignees・着手順・Status・記録のコメントはそのまま残り、4.7.1 でも読める（4.7.1 は控えも読むので、担当の列は控えと Orca の名前に戻る）
- 戻せない操作: なし（増える GitHub への書き込みは `assign`〔Assignees・着手順〕・`set … --approved`〔記録のコメント・Status〕・`start` の判断待ち〔Status〕だけで、どれも打ち直しかコメントの削除で戻せる）

導入先の手当て（tkm-harness の PR とは別に、GitHub や導入先のリポへ書くので利用者の承認を取ってから打つ）:
- ai-trainer-x 済み（2026-12-02）: 本文の「担当（案）」だけで Assignees が空だった 179 件のうち 175 件を Assignees へ写した（thirai-classlab 90・もう 1 人の開発者 85。未定の 4 件は当てない）。写したあと、担当（案）のある open の issue で Assignees が空なのは未定の 4 件だけ（`gh issue list` で確かめた）。控え: `~/atx-backup/analysis/2026-12-02-ghp-source/assignees-copied-20261202.tsv`（1 行 1 件: 番号・login）。戻すときはこの控えの番号に `gh issue edit <n> --remove-assignee <login>`
- ai-trainer-x 済み: `.claude/settings.json` に `TKM_HARNESS_TL=thirai-classlab` がある（`.claude/settings.json:39`）
- ai-trainer-x 残り 1: #98 の blocked by。本文の「依存（計画の id）」は T1-P-1（#55）・T1-P-10（#64）なのに、GHP の blocked by が 0 件（ほかの 157 件は対応している）。#98 は PR #243 でレビュー中。どちらが正しいかを利用者が決めてから、blocked by を張るか本文を直す
- ai-trainer-x 残り 2: 本文の節名を「担当（資料。正は Assignees）」「依存（資料。正は blocked by）」にする（任意。道具は読まないので動きは変わらない）
- ai-trainer-x 残り 3: `docs/tasks/list.md`（先頭に「進捗はこの表で表す」）を履歴へ移すか、先頭を「2026-11-30 までの履歴。正は GitHub Project」に直す
- ai-trainer-x 残り 4: `.claude/rules/tasks.md:14` の「着手前に `gh issue view <n>` で本文と依存を読む」を R11.1 の文に直す（`.claude/rules/_meta.md` のパイプライン〔`/tkm-harness:add-rule`〕と利用者の承認を通す）
- ai-trainer-x 残り 5: 常設の wave があれば Status=保留 にする（R4.6）
- rmp-app: `TKM_HARNESS_TL` を設定する（今は無い）。`status: 承認` の draft 37 件のうち「PR の merge で承認」の形の 19 件は R2.10 で通る。PR 番号の無い形は、新しく起票するときに承認を PR に残し直す。画面下の写しは `/tkm-harness:update` で入れ替える（auto_sync が off）
- movie（4.5.0）: 4.8.0 へ上げるときに同じ確かめをする（draft の `approved_at` の形は未確認）
- 4.8.2 に上げれば要らなくなるもの: 4 つの wave（#13〜#16）に「出る条件のコマンド」の行を足すこと（R4）。承認待ちの `[操作]`（例: #59）は、人がボードで着手可にするか、TL の会話の承認を受けて `set … --approved`

## 10. 完了条件

- PR ごとに `bash tests/smoke.sh`・`bash tests/smoke-tasks.sh`・`python3 -I scripts/hirai_task_selftest.py` がどれも exit 0
- 新しい検査は `tests/smoke-tasks.sh`・`scripts/hirai_task_selftest.py`、または `tests/smoke.sh` の今ある case に足す（`tests/smoke.sh` の case は 10/10、hook は上限。`_meta.md` の数の予算）。例や見本の TL の名前は `example-` で書く（`tests/smoke.sh` case 9 は skills・commands・rules・docs/rules-reference に実在の名前があると落ちる。`:3532-3537`）
- 段ごとに、先に足した検査が直す前の版で FAIL し、直したあとで PASS する（検査を足した commit と直した commit を分け、PR の本文に FAIL の出力を貼る）。壊した複製で、その段の検査が FAIL する:
  - R10: guard の拒否の文と開始時の文に `orca worktree create --repo path:` が入り、`git -C <dir> commit` が入らない（今ある case 2 の検査〔`tests/smoke.sh:2507`〕は `orca worktree create` があるかだけを見るので、今の文でも通る。`--repo path:` と `git -C` の無いことを見る検査を足す）
  - R8: `TKM_HARNESS_TASKS` を消した checkout で、会話の始まりに台帳の件数が出ず「tasks: 未設定」が出る。`ledger` を書けば今までどおり件数が出る。`/tkm-harness:config` が未設定で台帳の枝へ進まない
  - R1: Assignees がほかの人だけの task に `load-assign.json` で自分の名前を書いても、`load` と `board --progress` の担当の列がその人になる（壊し方: `_load_assignments` を戻す）。Assignees の入った feature が担当の表に出る。進行中で Assignees が空で作業ツリーの名前にある task が「担当の居ないもの」に出る（壊し方: `has_worker` の除外を戻す）。`assign 12 octocat 3` が偽の gh に Assignees の置き換えと「着手順」の書き込みを 1 回ずつ送る（偽の gh〔`tests/smoke-tasks.sh:790-813`〕に REST と mutation を足す。case 14 の足場の `assign 12 --clear`〔`:786`・`:838-842`〕は別の足場に替える）。「着手順」の無い Project で `assign 12 octocat 3` が何も書かずに exit 2
  - R7: 板の控えの時刻を 70 分前にした状態で、会話の始まりに取り直しが 1 回だけ起き（2 本同時に開いても 1 回）、「背景で取り直しています」が出る。`start` のあと重ねのその行が、偽の gh が読み直しで返した値になる
  - R4: 本文に行が無く Status=完了 で閉じた wave の後ろの wave の task が `unblocked` に出る（壊し方: `has_command_line` を条件に戻す）。本文に `exit 0` の行があり子が全部閉じた wave を `close-parents` が閉じない。`board` の「出た」が同じ答え
  - R5: 読む束に `[要判断: x]` がある着手可の task で、`start` が exit 2 で、偽の gh に Status=判断待ちの書き込みを 1 回送る
  - R2: 承認（偽の gh が PR #9 の APPROVED と `commit.oid`=A を返す）のあとに `approved_at`・§12 だけを書いた draft で `new --from-table` が exit 0。本文の 1 行を変えた draft で exit 2。PR #9 の変えた file にその draft が無いと exit 2。TL の APPROVED のあとに TL の変更依頼がある PR でも exit 0。TL 以外の「記録:」では exit 2。「（PR #9 の merge で承認）」で PR #9 が merge 済みなら exit 0
  - R3: 承認待ちの `[操作]` に `start <n> --approved x` が exit 2 で何も書かない。TL の gh で `set <n> Status 着手可 --approved "会話の承認 12/02"` が AI の印つきの記録のコメント 1 本 → Status の順に送る（打ち直しで記録は 2 本目を送らない）。判断待ちの task・TL でない gh では exit 2。着手可の `[操作]` が `ready` に出ない
  - R6: 項目「ひとこと」だけを直した feature で、`board --summary` が項目の値を出す
  - R9: チェックの付いた行がある進行中の feature で、`load` の進みが feature 1 件の進行中として数えられる。子の無い承認待ちの feature の承認カードに「承認しても動かない」が出ない
- 3 本目まで済んだあと、次の grep がどれも 0 件（無くなったことを述べる行と CHANGELOG は除く）:
  - `grep -rn 'load-assign' bin scripts hooks commands skills rules docs/rules-reference README.md` と `grep -rnw 'LOAD_ASSIGN' bin scripts`（`-w` で `LOAD_ASSIGNEE_CHUNK`・`LOAD_ASSIGNEE_LIMIT` を外す）
  - `grep -n '_EXIT_LINE_RE' bin/hirai-task`
  - `grep -rn 'git -C <dir> commit' hooks scripts README.md`
  - `grep -rnE 'start[^|;]*--approved' bin scripts hooks commands skills rules docs/rules-reference README.md`
  - `grep -rn -e '着手可にするのは人' -e '着手可へは人だけ' -e '着手可は人だけ' -e '自分で動かさない' -e 'AI は動かさない' -e 'merge で承認' commands skills rules docs/rules-reference README.md templates`（「merge で承認」は R2.10 の前の形を述べる行を除く）
- このメモと、直した手順書・スキル・rules に、`rules/_meta.md` の禁止語彙が 0 件（`commands/new-draft.md` 手順 4 の grep）

## 11. task

### 11-1. 位置と前後

- 入る wave: —（ハーネスの改善。この提案だけで閉じる）
- 止める依存（既存）: なし
- この設計を待つ既存 task: 導入先 ai-trainer-x の `.claude/rules/tasks.md` の直し（§9 の残り 4）
- 変える既存 task: なし
- 重なりを見る言葉: 「担当」「Assignees」「load-assign」「着手順」「--approved」「着手可は人だけ」「approved_at」「出る条件のコマンド」「load-overlay」「台帳」「チェックリスト」「ひとこと」「git -C」

### 11-2. impact の出力

未実行（tkm-harness は `tasks: github-project` のリポでないため。段は下の表で、PR と commit の順として扱う）。

### 11-3. 表

段の順は PR の順（§9）。どの段も、先に `scripts/hirai_task_selftest.py` か `tests/smoke-tasks.sh`・`tests/smoke.sh` の今ある case に落ちる検査を足し、落ちるのを見てから直す。手順書の文は、その動きを変える段と同じ PR で直す。

| id | kind | stream | 題名 | 親 | 止める依存 | 要件 | 完了条件 |
|---|---|---|---|---|---|---|---|
| GHP-1 | 実装 | harness | 【1 本目】別のリポの案内: `scripts/orca-worktree.sh` の `orca_howto` に「別のリポも Orca の作業ツリーで（orca worktree create --repo path:<登録の path> --name <名前>。登録の path は orca repo list）」を足し、`hooks/worktree-guard.sh:168` の「別のリポへの commit は git -C <dir> commit で（cd では追えません）」を消す。`README.md:267` も同じ文に | — | — | R10 | §10 の R10 の検査 |
| GHP-2 | 実装 | harness | 【1 本目】設定の無いリポ: `harness_tasks_form`（`scripts/tasks-path.sh:433-439`）が未設定を `unset` で返し、`hooks/session-start.sh:54`（`tasks_form="ledger"` の既定）・`:55-56`・`:83-91`・`scripts/statusline.sh:131-160`・`scripts/tasks-path.sh:446` が台帳へ落ちない。`commands/start-task.md`・`finish-task.md`・`new-task.md`・`state.md` の台帳の節を「`TKM_HARNESS_TASKS=ledger` のときだけ」に。`commands/config.md:21-28`・`rules-audit.md:62`・`:65`（書き誤りの直しも）・`rules/tasks.md:14`（「項目が無ければ ledger」）。`commands/init.md`・`update.md:119`（R8.5。`harness_tasks_migrate` との関係） | — | — | R8 | §10 の R8 の検査 |
| GHP-3 | 文書 | harness | 【1 本目】版: `CHANGELOG.md`（設定の無いリポが止まる・`/tkm-harness:config tasks ledger` を 1 回打つ・別のリポの案内）・`VERSION`・`.claude-plugin/plugin.json`・`.claude-plugin/marketplace.json`（`plugins[0].version`・`metadata.version`）・`README.md` を 4.8.0 に | — | GHP-1・GHP-2 | — | `tests/smoke.sh` case 9 が通る |
| GHP-4 | 実装 | harness | 【2 本目】担当（D1）: `bin/hirai-task` の `_load_assignments`・`_write_assignments`・`_assignee_candidates`・`_orca_assignments`（`:6288-6303`・`:6349-6352`・`:6709-6720`）、`board --progress` の道（`:5866-5869`）、`scripts/hirai_progress.py` の `worktree_assign`・`merge_assign`・`fallback_assign`（`:246-260`・`:309-317`・`:381-393`）・`collect`（`:319-377`。`:372-375` で Orca の名前を担当にしている）・`build`（`:432` が `fallback_assign` を呼ぶ）を外すか Assignees に替える。`scripts/hirai_load.py` の feature を担当の行に入れる条件（`:331-334`。控え → Assignees）・`has_worker` の除外（`:429-433`・`:468-471`。R1.3 の逆なので外す）・`running_rows`（`:534-538`。担当は Assignees、作業ツリーの名前は注）。人ごと（`:439-466`）はもう Assignees で数えているので変えない。`assign <n> <login> [順]`（置き換え・`--add`・着手順）・`new --assignee`・`--from-table` の「担当」の列・`show` の Assignees の行・2 人以上の注（R1.11）。`tests/smoke-tasks.sh` case 14 の足場と偽の gh（§10 の R1） | — | GHP-3 | R1 | §10 の R1 の検査 |
| GHP-5 | 実装 | harness | 【2 本目】控えと会話の始まり: `hooks/session-start.sh:240-255` で板の控えが 10 分より古ければ、鍵と間引き（`:249-251` の考え）つきで背景の取り直しを 1 回起こす。板の取得の時刻を始めの時刻にし（`bin/hirai-task:5640-5664`）、控えの file を鍵を取ってから置き換える（`:5855`）。`_record_overlay`（`:6321-6347`）と呼ぶ所（`:5498`・`:7355`・`:7374`・`:7384`・`:7393`・`:7404`）で、書いた直後に 1 件読み直した値を重ねに入れる（`_apply_overlay` の `:5865`・`:6363` は今のまま）。`hooks/coordinator-load.sh:49`・`:57` と `board --cached` に時刻 | — | GHP-4 | R7 | §10 の R7 の検査 |
| GHP-6 | 文書 | harness | 【2 本目】手順書と版: `skills/github-project/SKILL.md`（`:37`・`:46`・`:50`・`:56`・`:66`・`:67`）・`commands/board.md:19`・`commands/state.md:18`（R11.3）・`bin/hirai-task` の冒頭の説明 `:9` を R1・R7 の向きに。`CHANGELOG.md`（`assign` の意味が変わる・置き換えが既定・`--clear` が無くなる・`load-assign.json` は消してよい・書き込みが最大 6 秒遅くなる・`/tkm-harness:update` で写しも入れ替える）と版を 4.8.1 に | — | GHP-5 | R11 | `tests/smoke.sh` case 9 が通る。§10 の `load-assign` の grep が 0 件 |
| GHP-7 | 実装 | harness | 【3 本目】wave と要判断（D4）: `wave_has_exited`（`bin/hirai-task:4400-4427`）を wave と子孫の Status・state で決め、`_EXIT_LINE_RE`・`_HUMAN_JUDGMENT_LINE_RE`（`:351`・`:354`）と読む所（`:4425`・`:4450`・`:4549`・`:4956-4957`・`:5755-5756`）を外す。`scripts/hirai_board.py` の `has_exited`・`exit_text`（`:158-173`）と凡例（`:686-688`）も同じ判定と文に。`close-parents` は wave を閉じない（R4.5）。wave-holds（`:4947-4964`）の文を R4.2・R4.3 に、保留の wave は出さない（R4.6）。`start` の読む束の要判断（`:2808-2864`・`:2886-2918`）で Status=判断待ちを書いてから止める（R5.1）。`today`・`coverage` の注（R5.3） | — | GHP-6 | R4・R5 | §10 の R4・R5 の検査 |
| GHP-8 | 実装 | harness | 【3 本目】承認（D2・D3）: `draft_approved_at`（`:2063-2072`）・`_stage_approval`（`:2490-2508`）・`latest_approval_pr`（`:3700-3711`）・`coverage_findings`（`:3714-`）・`design-merge`（`:4224`）を、PR 番号を指してレビュー全部・作者つきのコメント・変えた file・oid の時点の draft を GitHub から読み、中身で比べる判定に替える（R2。前の形は R2.10）。`start --approved`（`:1926-1949`）を exit 2 に。`set <n> Status 着手可 --approved <出どころ>`（承認待ちからだけ・TL の gh だけ・記録に AI の印）。着手可の `[操作]` を `ready_rows`（`:1227-1246`）から外す。`today` に直近 24 時間の `--approved`（R3.12）。`start --approved` へ案内する文（`:327`・`:338`・`:1709`・`:1757`・`:1775`・`:1884-1885`・`:1959`・`:1972`・`:4608`・`:6775`・`:7280`・`:7358`）を R3.8 の案内に | — | GHP-7 | R2・R3 | §10 の R2・R3 の検査 |
| GHP-9 | 実装 | harness | 【3 本目】承認カードとチェックリスト（D5）: `board_view` のカードの読み（`:5726` の中の `:5759-5766`）が項目「ひとこと」「推奨」を読む。`new`・`--from-table`（`:2322-2327`）が項目にも書く。`card --lint`（`:6897-6951`。とくに `:6917-6920`）の向きを逆にし、`card --sync`（`:6819-6860`）は空のときだけ書く。進みを feature の Status で数え（`ready` の未完の行数 `:1418` を外す）、`coverage` の `rows=` の出し方を R9.3 に。`feature_has_rows`（`:6791-6794`）と `:6808` の止まりの判定を R9.4 に | — | GHP-8 | R6・R9 | §10 の R6・R9 の検査 |
| GHP-10 | 文書 | harness | 【3 本目】手順書と版: `skills/github-project/SKILL.md`（`:3`・`:10`・`:13`・`:24`・`:27`）・`commands/start-task.md:26-29`・`new-task.md:28`・`:44`・`:57`・`new-draft.md:48`・手順 6（記録に `head <oid>`）・`:56`・`:60`・`board.md:25`・`templates/draft.md:17`・`docs/draft/README.md`・`docs/rules-reference/project-setup.md:43`・`:69`・`:75`・`:91`・`glossary.md:43`・`design-process.md:235`・`rules/core.md:23`・`README.md:293`・`bin/hirai-task` の冒頭の説明（`:106-108`・`:141-142`・`:153-156`・`:158-162`）を R2〜R6・R9・R11 の向きに。`CHANGELOG.md`（`start --approved` が無くなる・会話の承認は TL の gh だけ・`[操作]` は `ready` に出ない・承認の読み方と前の形・`TKM_HARNESS_TL` が無いと起票を断る・開いた wave は「出た」と数えない・「なし（人の判断）」の wave は閉じれば出る・`close-parents` が wave を閉じない・常設の wave は保留に・`start` が要判断で判断待ちを書く・承認カードは項目が正で `card --sync`・`--lint` の向きが逆・進みの % が変わる）と版を 4.8.2 に | — | GHP-9 | R11 | `tests/smoke.sh` case 9 が通る。§10 の grep がどれも 0 件 |

## 12. 履歴

- 2026-12-02 起案（利用者の決定 D1〜D5 と、洗い出しの PR-E・PR-F・案内の直しを範囲に入れた）
- 2026-12-02 レビュー 2 本（コードとの突き合わせ・設計の穴）を受けて直した: 承認と draft を時刻でなく中身で比べる（R2）・前の形の承認を通す（R2.10。rmp-app の 37 件）・会話の承認を承認待ちから・TL の会話だけに限る（R3.9・R3.10）・着手可の `[操作]` を `ready` から外す（R3.11）・要判断は止めたうえで判断待ちを書く（R5。守りを緩めない）・重ねは残して読み直した値を入れる（R7）・`assign` は置き換えが既定（R1.4）・board と `board --progress` と `has_worker` を範囲に足した・PR を 3 本に分けた・§10 の grep を直した（`LOAD_ASSIGN` は `-w`、bin を対象に）
- 2026-12-02 承認（PR #15。会話の承認の記録。head 787ba942。仮置き 7 点を含む）
- 2026-12-02 実装に合わせて直した: R8.1（未設定の全文はやることの行に出す）・R8.2（`state save` は止めずに保存を続ける）。2 本目で仮置きした点: 自分の担当の行は Assignees に自分が居る開いた task のうち 進行中・レビュー中か着手順のあるもの・担当は 1 人 1 行・`assign` の前に GitHub へ当てられるかを確かめる。R7.5 のうち画面下の「(N 分前)」は 3 本目へ回した（`tests/smoke-tasks.sh` case 5 が行の末尾を完全一致で見ているため）。`board --cached` は今の版に無いので、board の出どころの行に取得の時刻を足した
- 2026-12-03 利用者の決定で R1.12 を足した（担当のいる feature の子は「担当の居ないもの」に出さない。2 本目のレビューの P2-16 の案 A）
- 2026-12-05 3 本目（4.8.2）で仮置きした点: R4.3 は Status=完了 で開いた wave にも当て、文を「#N は完了にしたが子孫 #m が未完了」にする（閉じた wave は「閉じたが」）。R5.1 で判断待ちを書くのは着手可の task だけ（承認待ち・進行中では今までどおり書かずに止める）。R5.3 は start が止める要判断（その task の要件を含む行）だけを出す。R2.2 の「記録:」は 40 桁の oid で、その PR の commit を指し、書き換えていないコメントだけを数える（書き込み権のある人がコメントを書き換えて別の commit を指せないように）。PR が無い番号は「PR #n が無い」で断る。R2.10 の前の形は設計どおり TL を見ない（merge した人に絞るかは TL に聞いている）。R3.7 の「同じ記録」は TL が書いたものだけ。R6.3 の項目の書き込みは blocked by のあとで、落ちても起票は止めず `card <n> --sync` を案内する。R6.4 は項目の末尾の「（今は動かない: …）」を除いて比べる。R9.1 は進みの数え（wave の帯・`load` の節）だけに feature を入れ、task の一覧には入れない。R7.5 の画面下は `hirai-task line --age`（会話の始まりは添えない）
- 2026-12-11 GHP-R4.8 を足した（決まりの変更。heyapro-app #2449・12-06 の事故。close-parents は本文に未チェックの `- [ ]` が残る feature を閉じない）。TL が取り込みのときに外せるよう、from-table の直し（同じ 4.9.1）とは別の commit
- 2026-12-18 GHP-R2.12 を足した（決まりの変更。承認者を `TKM_HARNESS_APPROVERS` で複数にする。導入先 ai-trainer-x の TL の指示。4.11.0）。同じ日の TL の決定で、広げるのは設計の承認だけにし、会話の承認で着手可にする道は TL だけに残した
