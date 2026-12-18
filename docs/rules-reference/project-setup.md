# GitHub Project でやることを管理する立ち上げ手順

`/tkm-harness:init` が案内する、GitHub の形（GitHub Project にやることを載せる形）の立ち上げ手順。設定のファイルは作らない。共通の仕組みはプラグインに入っており、案件ごとの中身（wave・feature・順番・期日）は Project の中に持つ。

**自動で立ち上げる（v2.7.0）**: `/tkm-harness:project-setup`（中身は `hirai-task setup`）が、下の手順 1 と 3（Project の作成・リポへの紐づけ・項目と Status の 8 値）と 6 章のビュー 8 枚を API で行う。最初は計画を出すだけで、承認してから書き込む。すでに Project があれば、足りないものだけを足す。組織のテンプレートの Project があれば `--from-template <owner>/<番号>` で複製する（ビュー・項目・auto-add 以外の自動化を引き継ぐ。[GitHub Docs: Copying an existing project](https://docs.github.com/en/issues/planning-and-tracking-with-projects/creating-projects/copying-an-existing-project)）。画面でしかできない作業（手順 2 と 7 章）は、URL と設定値の表で出す。

## 1. 立ち上げの 4 手順

1. Project を作り、リポに紐づける
2. 組込の自動化を設定する（3 章。On 5 本・Off 6 本）
3. 項目「種別」を作る（4 章）
4. wave と feature の issue を作り、並べ替える（5 章）

## 2. 仕事の組み立て

- **3 段**: wave → feature → task。段は項目「種別」と sub-issue で表す。着手の承認は feature の単位で、人がボードで「着手可」に動かすか、TL が会話で承認したら AI が `hirai-task set <n> Status 着手可 --approved "<出どころ>"` で書く。着手可の feature の子の task（目印なし）は、あとから足したものも着手してよい
- **task**: feature の中の作業の 1 項目。PR の形は設定 `pr` で決まる（既定 `feature` は feature ごとに 1 本。`design-and-feature` は設計の PR と機能の PR の 2 本）。本文に含む task の `Closes #<番号>` を全部書く（`feature` の形では Draft の PR を開いた時点では書かず、実装を積んでから足す（`design-and-feature` の設計の PR には書かない））。設計の承認は PR の Approve（TL が押す。作者が TL の PR は TL の「記録:」に承認を受けた時点の head の oid）で、`hirai-task` は PR から読む（draft の `approved_at` は写し）。取り込み（merge）は TL
- **止める依存**: blocked by で表す。wave の行の並び順が wave の並び
- **止めた設計**: 種別「設計メモ」・Status「保留」の issue にする。理由と再開条件は本文に書く

## 3. 組込の自動化 11 本の設定値（On 5 本・Off 6 本。画面で設定する）

Project の Workflows（`/workflows`）で、**次の On 5 本を On に、Off 6 本を Off にする**。トークンは要らない。**API では On・Off を変えられない**（GraphQL にあるのは読むことと `deleteProjectV2Workflow` だけ。2026-11-15 に [リファレンス](https://docs.github.com/en/graphql/reference/projects) で確認）。`hirai-task setup` は URL と設定値を表で出す。

作った直後の Project は、**11 本が全部 On** になっている。On の 5 本は設定値（対象・Set Status）も直す。Off の 6 本は、既定の行き先が置き換える前の Status（Todo・In Progress・Done）で、そのまま動くと 8 値の Status を壊す。

**On にする 5 本**

| 自動化 | 設定値 | 効果 |
|---|---|---|
| Item added to project | 対象は issue だけ（PR は除く）。Set Status = 承認待ち | task が Project に入ったら承認待ち |
| Pull request linked to issue | Set Status = レビュー中 | PR が task に紐づいたらレビュー中 |
| Item closed | 対象は issue だけ。Set Status = 完了 | merge で `Closes` が task を閉じたら完了 |
| Auto-add to project | フィルタ `is:pr`（リポは紐づけたリポ） | PR が Project に入り、取り込みのビューに出る |
| Auto-add sub-issues to project | On のまま | sub-issue が Project に入る |

**Off にする 6 本**

| 自動化 | Off にする理由 |
|---|---|
| Pull request merged | 完了は Item closed が付ける。既定の行き先は置き換え前の Done |
| Auto-close issue | Status だけを動かして issue を閉じない（閉じるのは merge の `Closes`） |
| Item reopened | 開き直したときの Status は人と `hirai-task` が決める。着手可へは人（ボード）か TL の会話の承認（`set … --approved`）で動かす |
| Code changes requested | レビューの出来事で Status を動かさない |
| Code review approved | レビューの出来事で Status を動かさない |
| Auto-archive items | アーカイブすると閉じた行が進みの数から消える |

- **On・Off は読める**: `query{user(login:"<owner>"){projectV2(number:<n>){workflows(first:30){nodes{name enabled}}}}}`（組織は `organization(...)`）。**Set Status とフィルタの値は読めない**ので、On の 5 本の設定値は画面で目で確かめる。`hirai-task setup`（Project があるとき）は On/Off の食い違いを出し、`hirai-task ready` は食い違いがあるとき 1 行だけ足す（結果は 24 時間控える。`hirai-task onboarding --refresh` で取り直す）
- **確かめ方**: 新しい PR の `projectItems.totalCount` が 1 になれば Auto-add が効いている。Item added と Item closed が issue だけに絞れたかは画面で見る

## 4. 項目とその値

- **Status**（単一選択・8 値）: 承認待ち / 着手可 / 判断待ち / 依存待ち / 進行中 / レビュー中 / 完了 / 保留
- **種別**（単一選択・4 値）: wave / feature / task / 設計メモ
- **ひとこと**（文字）・**推奨**（単一選択・3 値: 承認する / 条件つき / 承認しない）: 承認待ちの feature と `[操作]` の承認カード（`docs/rules-reference/approval-template.md`）の「決めること」と「推奨」。**項目が正で、本文の先頭のカードは資料**（`board` は項目の値を出す）。`hirai-task new` が本文のカード（雛形でないもの）から書き、項目が空なら `hirai-task card <番号> --sync` が本文から写す（入っていれば書かない。本文と違えば `card --sync`・`card --lint` が「本文のカードが項目と違う（項目が正。本文は資料）」と出す）。承認ビューにこの 2 列を出せば、本文を開かずに判断できる（v2.8.0）。列は `hirai-task setup` が出す（今の列は消さず末尾に足す。v2.8.1）
- **着手順**（数値・任意）: task の行に入れる。ある Project では `hirai-task ready` が小さい順に出し、値の無い行は後ろに回る（同じ値・無い行どうしは wave の並び順）。wave・feature に入れても効かない。型は Number にする（Text では読まない）

| Status | 入るとき | 動かすもの |
|---|---|---|
| 承認待ち | task が Project に入ったとき | 自動（Item added） |
| 着手可 | feature の着手が承認されたとき | 人が feature を動かし（TL の会話の承認なら AI が `set … --approved` で書く）、AI が子の task をそろえる（そろう前でも、未完了の blocked by が無ければ、`hirai-task start` で承認待ちの子を進行中にできる。先の wave が出ていなくても、着手可の feature が wave の門を越えてよいの意思表示なので止めない） |
| 判断待ち | 裁定が要るとき | AI（着手可の task の読む束に止める `[要判断]` があれば、`hirai-task start` が書いてから止まる） |
| 依存待ち | 先の task（blocked by）が済んでいないとき | AI |
| 進行中 | AI が着手したとき | AI（`hirai-task start <n>`） |
| レビュー中 | PR が task に紐づいたとき | 自動（Pull request linked） |
| 完了 | PR を merge したとき | 自動（Item closed）。進行中・レビュー中・空 のまま閉じた task（[操作]・[User] を除く）は `hirai-task today` が 完了 にする |
| 保留 | 止めると決めたとき | AI |

- feature の「承認待ち → 着手可」は、人がボードで動かすか、TL が会話で承認したときだけ AI が `hirai-task set <n> Status 着手可 --approved "<出どころ>"` で書く（TL の gh だけ〔承認者の一覧 `TKM_HARNESS_APPROVERS` は設計の承認だけで、ここには効かない〕・承認待ちからだけ。先に AI の印つきの「記録: 会話の承認で着手可にした（出どころ: …）」を issue に残してから Status を書く。`today` が直近 24 時間の分を出す）。承認待ちの `[操作]` も同じ 2 つの道で着手可にする（親の feature と blocked by の判定を通るときだけ）。ほかの道で AI は着手可に書かない
- 着手可の feature の子の task（目印なし・あとから足したものも）は、`hirai-task align`（today が回す）が着手可へ（blocked by が済んでいなければ依存待ちへ）動かす。先の wave が出ていなくても動かし、today に「先の wave #N が出ていないが feature #M が着手可なので通した」と 1 行出す（wave の門は、承認待ちの feature を自動で着手可にしない門として残る）。`set`（→ 着手可）・`start`（承認待ち → 進行中）も、align が「着手可へ」と出す子だけを通す。`set` で進行中を書けるのはレビュー中・進行中・完了からだけ（承認待ち・判断待ち・依存待ち・保留・着手可・空からは `start` を使う）。レビュー中・完了を `set`・`review` で書けるのも、進行中・レビュー中・完了の task からだけ（そのほかからは exit 2。2 手で進行中に回れない。閉じる `done`・開き直す `reopen`・見回りの `today` の完了書き込みは別）。`[操作]`・`[User]` の task は align も set も動かさない（会話の承認は上の 1 行）。着手可の `[操作]` は `ready` に出ず、`hirai-task start <n>` で番号を指したときだけ進む
- 依存待ち・判断待ち・保留が解けた task は、親 feature の Status に合わせて戻す（着手可なら着手可、承認待ちなら承認待ち）。承認待ちの feature の依存待ちの子は、先の wave が出るまで `unblocked` に出ない（着手可の feature の子は wave を見ない）

## 5. wave と feature の作り方

- **wave**: 種別 wave の issue。Project の中での行の並び順が wave の並び（ボードで行を並べ替える）。終わりの無い仕事は常設の wave に置き、その wave の Status は保留にする（保留の wave は `today` の wave-holds に出ない）
  - **「出た」**: wave が閉じたか Status=完了 で、子孫の task が全部 完了・保留（閉じたものを含む）なら「出た」（後続の wave の task が進む）。wave を完了にする・閉じるのは人（ボードで。`close-parents` は feature だけを閉じ、wave は閉じない。本文に未チェックの `- [ ]` が残る feature も閉じない）。子が済んだのに開いた wave は `today` の wave-holds に「#N の子は終わった。出る条件を確かめて、ボードで wave を完了にする」、閉じたのに子孫に未完了がある wave は「#N は閉じたが子孫 #m が未完了」と出る。本文の出る条件は資料で、`- 出る条件のコマンド: …` の行と `- 常設: はい` の行は道具が読まない（人の判断で出る wave も、判断したらボードで完了にする）
- **feature**: 種別 feature の issue。wave の sub-issue にする（wave × 機能）
- **task**: 種別 task の issue。feature の sub-issue にする。起票は `/tkm-harness:new-task`（`hirai-task new`）が種別と親を付けて Project に入れる
- **期日**: Milestone は期日のある出す段だけに付ける

## 6. ビュー 8 枚

| ビュー | 絞り込み | 見るもの |
|---|---|---|
| 承認 | `種別:feature status:承認待ち`（列に「ひとこと」「推奨」） | 着手の承認を待つ feature。カードの決めることと推奨で判断する |
| 裁定 | `status:判断待ち` | 人の答えを待つ問い |
| 取り込み | `is:pr is:open` | merge を待つ PR |
| 全体 | 階層 On・`種別:wave`・並べ替えなし | wave を並び順に並べ、開くと feature と task の帯 |
| 止まっているもの | `種別:task status:依存待ち,判断待ち,保留` | 待っている task |
| 保留中の設計メモ | `種別:設計メモ status:保留` | 止めた設計 |
| 人の作業 | `is:open title:*User*` | 人が手を動かす作業（`[User]`）。人の作業カードを読んで行う |
| 人の操作 | `is:open title:*操作*` | 人の資格・権限が要るが AI が行う操作（`[操作]`）。承認カードで承認し（人がボードで着手可にするか、TL の会話の承認を受けて `hirai-task set <番号> Status 着手可 --approved <出どころ>`）、着手可になったら `hirai-task start <番号>` で進める |

- 機能をまたいで見るとき: `種別:feature title:*認証*` のように絞る
- 承認ビューの絞り込みは v2.7.0 まで `種別:feature status:承認待ち,着手可` だった。`hirai-task setup` は、今の値が前の版の値のときだけ新しい値へ書き換え、利用者が変えた値は食い違いとして表に出す
- 人の作業・人の操作の 2 枚に分けるのは、題名の部分一致の `field:*TEXT*` は公式の Filtering projects にあるが、`*` と OR の `,` を組み合わせた書き方は書かれていないため（2026-11-15 確認）。`User`・`操作` を題名に含む別の行も出る
- 帯は直下の子だけを数える。wave の行は feature が閉じた数、feature の行は task の完了の割合

## 7. 画面でしか付けられない 3 つ

ビュー 8 枚の作成と、名前・レイアウト・絞り込み・表示する項目（`visibleFieldIds`）は API で変えられる（`createProjectV2View`・`updateProjectV2View`。`hirai-task setup` が行う）。下の 3 つを変える入力は API に無い（2026-11-15 に GraphQL のスキーマ `UpdateProjectV2ViewInput`・`ProjectV2ViewConfigurationInput` と [リファレンス](https://docs.github.com/en/graphql/reference/projects) で確認）ので、人が画面で付ける。

1. **階層表示**: 全体ビューで Hierarchy を On にする（済んだら `hirai-task onboarding --confirm hierarchy` で控える。画面下の「導入 残り」が消える）
2. **並べ替え**: wave の並びを決める（全体ビューは並べ替えなしで、Project の行の並びに従う）
3. **グループ化**: 種別でのグループ化は、どのビューに付けるかが決まっていない。付けるなら人が画面で決める

承認ビューの「ひとこと」「推奨」の列は、`hirai-task setup` が API（`updateProjectV2View` の `configuration.visibleFieldIds`）で出す。今見えている列の後ろに 2 つを足した一覧を渡すので、今の列は消えず並びも変わらない。2 つとも見えていれば何もしない（v2.8.1。2026-11-15 に rmp-app の Project #7 の承認ビューで当てて確かめた）。

## 8. 立ち上げ後の確かめ

- `hirai-task ready` が、着手できる task を出す（空でもエラーにならない）
- `hirai-task card --lint` が、要るカード（承認待ちの feature と `[操作]` に承認カード・判断待ちに判断カード・`[User]` に人の作業カード）の抜けと形、項目「ひとこと」「推奨」との食い違いを出す（直したら承認カードは `hirai-task card <番号> --sync`）
- テスト用 issue を 1 本作って Project に入れ、Status が承認待ちになる
- テスト用 PR に `Closes #<番号>` を書いて出し、レビュー中 → merge で完了と動く
