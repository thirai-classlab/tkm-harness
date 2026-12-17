---
description: セッション状態を .claude/state/latest.md に保存して経緯を索引 index.md に足し (/state save)、そこから作業を再開する (/state resume)。
---

# /state save | /state resume [loop]

第 1 引数で分岐する。`save` なら「保存」節、`resume` なら「再開」節を実行する。引数が空、または `save` / `resume` のどちらでもない場合は `使い方: /tkm-harness:state save | /tkm-harness:state resume [loop]` と 1 行返して停止する。

---

# 保存 (`/state save`)

context 使用率 50% 到達時と、作業を中断する時に実行する。

## 手順

1. `git rev-parse --abbrev-ref HEAD` / `git log --oneline -5` / `git status --porcelain` を実行し、現在の git 状態を実測する。控えの置き場 `$S` は `. "$P/scripts/tasks-path.sh"; S="$(harness_state_dir "$PWD")"` が返す dir（`$P` の探し方は `start-task` の「形の見分け」と同じ）。渡された dir → `harness_root` の順で控えが在る方で、無ければ `harness_root` の下に新しく作る（開始時の「前回の続き」も同じ関数を通す。`apps/api` で保存しても、toplevel で開き直して読める）。以降の `$S` はこの値。
2. 進行中のタスクを 1 件控える。形は `.claude/settings.json` の `env`（`TKM_HARNESS_TASKS`。4.x の間は mode.yml の `tasks:` も読む） が決める（`. "$P/scripts/tasks-path.sh"; harness_tasks_form "$PWD"` が `ledger`・`github-project`・`unset`（未設定）のどれかを返す。`$P` の探し方は `start-task` の「形の見分け」と同じ）。`unset` なら台帳を読まず、「tasks: 未設定です。`/tkm-harness:config tasks ledger` か `github-project` で形を選んでください」と報告して、進行中のタスクの欄に「tasks 未設定のため控えない」と書く。`github-project` なら、Project の Status が 進行中 で自分が Assignees に入っている issue を控える（候補は `gh issue list -R <owner>/<repo> --assignee @me --state open --limit 200 --json number,title` で出す。`-R` と `--limit` を必ず付ける: 既定の 30 件では、open が多いリポで進行中の issue が候補から漏れる。番号は `hirai-task load --json` の `people` の自分の行の `tasks` で絞ってから、その番号だけ `hirai-task show <n>` を打ち、status が 進行中 のものを取る。commit の件名の `(#n)` から取らない。候補が複数あるときは user に聞く）。`ledger`（`TKM_HARNESS_TASKS=ledger` のときだけ）なら台帳 (`$HARNESS_TASKS_FILE` > `docs/tasks/list.md` > 旧レイアウトの `.claude/tasks/list.md`。`harness_tasks_file "$PWD"`) を Read し、status が `進行中` の行と `未着手` の行の id を取り出す。
3. 前の控えを必ず退避する: `mkdir -p "$S"; if [ -f "$S/latest.md" ]; then cp "$S/latest.md" "$S/$(date +%Y%m%d-%H%M).md"; fi`。そのうえで `$S/latest.md` を以下の書式で**上書き**保存する。

```markdown
# session state — YYYY-MM-DD HH:MM

## branch / commit
- branch: <branch 名>
- HEAD: <短縮 hash> <commit 件名>
- 未コミット: <git status --porcelain の行数> 件
  <ファイル名を最大 10 件列挙。11 件以上は「他 N 件」と書く>

## 進行中タスク
- issue #<番号>（台帳の形は task-<id>）: <タイトル> / 次にやる作業: <概要>
- 直前に実行して成功したコマンド: <コマンド>
- 次に実行するコマンド: <コマンド 1 つ>

## 未着手タスク
- <issue #番号 または 台帳の id>: <タイトル>（`github-project` は `hirai-task ready` の先頭 3 件。`ledger` は台帳の未着手の行）

## 判明した事実
- <このセッションで実測して確定した事実。1 行 1 件、推測は書かない>

## 詰まっている点
- <再現手順と観察したエラー文字列。無ければ「なし」>
```

4. 「次に実行するコマンド」は 1 つだけ書く。複数書かない。
5. 「判明した事実」には実行結果で確認できたものだけ書く。推測は書かない。
6. 保存後に `wc -l "$S/latest.md"` を実行し、120 行を超えていたら「判明した事実」の古い行から削って 120 行以内にする。
7. **索引に今回の 1 回分を足す**（本体の作業ツリーの `.claude/state/index.md` の 1 本。Orca の担当の作業ツリーで save しても本体に足すので、作業ツリーを消しても残る。履歴だけを残す台帳で、古い順・追記のみ。見出し `## 日付 時刻 作業ツリーの名前` は関数が付ける）。中身は 3 つ: **したこと・決めたこと**（何を・なぜを 1 行ずつ）/ `- 学び:`（詰まったこと・うまくいったこと・分かったこと）/ `成果物:` の下に名前・置き場・状態（取り込み済み・作業中・Draft など）を 1 行ずつ（無ければ `成果物: なし`）。見本:

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"; . "$P/scripts/state-index.sh"; S="$(harness_state_dir "$PWD")"; harness_state_index_append "$S" <<'EOF'
- AI が確認なしで本番の terraform apply を打てた穴をふさいだ
- terraform destroy・秘密の書き換え・STG への配布も、確認で止めることにした
- 学び: 止める行を * で始めると grep の文字にも当たるが、外すと $PWD などの打ち方で抜ける。抜けるほうが怖いので * のまま
成果物:
- PR #2205 確認で止める設定を 38 行足した（取り込み済み）
EOF
```

   - 1 行だけ読んで分かる文で書く。問いの番号（Q1）や案の記号（a・e・f・B）を使わない。指し（PR 番号・path）は詳しく見たい人のために末尾に添えるだけ
   - 成果物は消える場所を指さない（作業ツリーの `.tmp/` は作業ツリーと一緒に消える）。残すものは消えない場所へ写してから書く。中身の長いもの（調査の生の結果など）は書かずに置き場を指す（本文が 3,000 バイトを超えると書かずに止まる）
   - 鍵の形（`ghp_`・`github_pat_`・`xox`・`AKIA`・`sk-` など）があると 1 バイトも書かずに exit 2 で止まる（形と行の番号だけを言う）。その値を消すか伏せて打ち直す

## 次回に効くものを置く

state ファイルは**次のセッションの最初の 1 手**を渡すもので、会話が終われば役目を終える。ここでやるのは別の仕事 — このセッションで確定して**次回以降も効くもの**を、次回も読み込まれる場所へ移す。層の選び方に迷ったら `/tkm-harness:context-engineering` を読む（どこに置くと・いつ読まれるかの公式の根拠が入っている）。

8. 次の 3 種を列挙する。**意思決定**（採った案と、採らなかった案とその理由）/ **教訓**（失敗、詰まった点、うまくいった手順）/ **取り決め**（会話の中で決まったルール的なもの）。実際に決まった / 実際に詰まったものだけを書き、推測を混ぜない。
9. **0 件なら「次回に効くものはありません」と 1 行返してこの節を終える。** 無理に記録を作らない（既定は入れない）。ここで作った 1 件が来年も毎セッション載り続ける。
10. 各件の置き場を `.claude/rules/_meta.md` の条文で決める（条 1 = 事故 1 回目は記録して終わり / 条 2 = 既定は T1 / 条 5 = 元に戻せない操作だけ `settings.json` の `deny` / `ask` / 条 8 = 追加は承認必須）。4 択に整理した表は上の skill の §3 にある。**新しい判定基準を作らない。**
11. **自動で書いてよいもの**（承認不要。**追記のみ**で、既存行の書き換え・削除はしない）。
    - 事故 1 回目 / 背景・経緯 / 詳細 → 事故記録（`tasks-path.sh` の `harness_incidents_file "$PWD"` が返すパス。通常は `docs/rules-reference/incidents.md`）か `docs/rules-reference/` の該当ファイル
    - 意思決定の記録 → `docs/` の該当ファイル（技術判断なら `docs/architecture.md`）
12. **ルールの追加（T0 / T1 / `settings.json`）は自分で書かない。** 本文に承認カード（**決めること・推奨 / 目的 / 位置 / 承認すると / しないと / 注意 / 詳しく**）をこの語で、その下に「判断の材料」を示し（型と記入例、選ぶ UI が使えないときの平文の出し方は `docs/rules-reference/approval-template.md`）、そのうえで `AskUserQuestion`（`承認する` / `承認しない` / `修正して提案し直す`）を出す。カードは本文に書き、選択肢の説明文に詰め込まない。**承認されたものだけ** `/tkm-harness:add-rule "<ルール案 1 行>"` に渡す（分類 → 重複検査 → 層決定 → 記述最適化 → 予算 → 配置とロード検証の 6 工程）。承認が得られなければ 1 バイトも書かない（`_meta.md` 条 8）。ここで自前の追記手順を作らない。実際に出す文面の例:

    ```
    決めること: 数を数えるコマンドの落とし穴を、決まりに1行足すか。推奨: 承認する
    目的: 同じ失敗でスクリプトが止まるのを防ぐ（今回で2回目）
    位置: コードを書く作業でだけ読まれる決まり（毎回は読まれない）
    承認すると: 読む量は1,240→1,310 tokens（上限2,000）。消せば戻せる
    しないと: 同じ書き方がまた入りうる（推測）
    注意: 既存の背景の記述と重なるが、あちらは背景でこれは決まり
    詳しく: .claude/rules/code.md に足す1行の全文は下に
    ```
    カードの下に全文を置く:「メインエージェントは、`grep -c` の結果を `tr -cd '0-9'` に通してから数値比較する ／ 例: `n="$(grep -c x f | tr -cd '0-9')"` ／ 失効: なし」
13. `docs/` に新しいファイルを作った場合だけ、`CLAUDE.md` の Documents index に 1 行足す（実在しない行は消す、という既存の方針に従う）。
14. 何をどこに置いたかを 1 行ずつ報告する。承認待ちのものは「承認待ち」と明示する。

## 判定できる終了条件 (save)

- `ls "$S/latest.md"` が exit 0。
- `head -1 "$S/latest.md"` が `# session state` で始まる。
- `wc -l "$S/latest.md"` が 120 以下。
- 索引への追記（手順 7）が exit 0 で終わった（鍵の形で止まったら、値を消すか伏せて足し直した）。
- 「次回に効くもの」を仕分け済み。0 件ならその旨を 1 行出した。1 件以上なら T2 / `docs/` は追記済み、ルール案は承認を取ったものだけ `/tkm-harness:add-rule` に渡した。

5 つ成立したら、次の「利用者へ出す案内」を応答本文に出す。

## 利用者へ出す案内 (save の最後)

保存が済んだら、**必ず下の型で案内する**。画面下部の表示ではなく応答本文に出す。
内部の言葉 (`state` / `T0` / `exit 0` など) は出さず、平易な日本語で時系列に書く。
`$S`・`<索引の path>`（足したときに出た path）・`<進行中タスク>` は実測値に差し替える。

```
保存しました → $S/latest.md
経緯を索引に足しました → <索引の path>（困ったときは grep で引けます）
進行中: issue #12 レート制限の実装 — 次の完了条件: レスポンスヘッダに残数を返す

新しいセッションで続きから始めるには:
1. /clear と入力します
   会話の履歴だけが消えます。プロジェクトの決まりごと (CLAUDE.md と .claude/rules/) は
   新しい会話のはじめに読み込み直されるので、消えません。
   ウィンドウを閉じて開き直しても結果は同じです。どちらでも構いません。
2. /tkm-harness:state resume と入力します
   いま保存した内容を読み込んで、続きから再開します
```

- **手順 1 を「閉じて開き直す」だけに限定しない。** `/clear` は「空のコンテキストで新しい会話を始める」操作で ([公式](https://code.claude.com/docs/en/commands.md))、CLAUDE.md と `.claude/rules/` は「毎回の会話のはじめに読み込まれる」([公式](https://code.claude.com/docs/en/memory.md))。この 2 つから、`/clear` の後もルールは読み込み直される。
- ただし `/clear` と「閉じて開き直す」が**あらゆる点で同じ**とは公式に書かれていない (そこは確認できていない)。迷う利用者には安全側の「閉じて開き直す」を勧めてよい。どちらでも再開はできる。
- 会話の中だけで伝えた指示 (ファイルに書いていないもの) は `/clear` で消える。残したいものは上の「次回に効くものを置く」で置き場を決めるか、この保存に書く。

---

# 再開 (`/state resume`)

## 手順

1. `$S/latest.md`（`$S` は保存と同じ `S="$(harness_state_dir "$PWD")"`）を Read する。ファイルが無ければ「保存された state が無い。/tkm-harness:state save で作る」と報告して終了する。続けて `. "$P/scripts/state-index.sh"; harness_state_index_tail "$S"` で索引（本体の作業ツリーの 1 本。path は `harness_state_index_file "$S"`）の末尾 3 回分（`HARNESS_STATE_INDEX_TAIL`。回数の根拠は同じ file）を読む。何も出なければ索引はまだ無い（次の save から残る）。
2. `git rev-parse --abbrev-ref HEAD` を実行し、state に書かれた branch と突き合わせる。不一致なら state の branch 名を提示し「切替えますか?」と聞く。承認されたら `git switch <state の branch>` を実行する。承認が無ければ現 branch のまま 3 へ進む。
3. `git log --oneline -1` を実行し、HEAD を突き合わせる。state の HEAD と一致しなければ、`git log --oneline <state の hash>..HEAD` で state 保存後に積まれた commit を列挙し、チャットに提示する。

4. 形は `.claude/settings.json` の `env`（`TKM_HARNESS_TASKS`。4.x の間は mode.yml の `tasks:` も読む） が決める（`. "$P/scripts/tasks-path.sh"; harness_tasks_form "$PWD"` が `ledger`・`github-project`・`unset`（未設定）のどれかを返す。`$P` の探し方は `start-task` の「形の見分け」と同じ）。`unset` なら台帳を読まず、「tasks 未設定のため、タスクの突き合わせはしない」と 1 行で報告して 5 へ進む。`github-project` のとき、`HT="$(harness_pm_task_bin)"`（`hirai-task` の絶対 path。PATH に頼らない）を引いて `"$HT" show <n>` で state の issue の Status と開閉を確かめる。進行中でない・閉じているなら「state より GitHub 側が新しい」と報告し、GitHub 側を正とする。`harness_pm_task_bin` が空なら「hirai-task が見つからない（プラグインが壊れている。`/plugin install tkm-harness@tkm-harness` で入れ直す）」と報告して 5 へ進む。`ledger`（`TKM_HARNESS_TASKS=ledger` のときだけ）のとき、台帳を Read し、state の「進行中タスク」の id が今も `進行中` かを確認する。`完了` になっていれば「state より台帳が新しい」と報告し、台帳側を正とする。
5. 4 で読んだ issue の本文（台帳の形では完了条件の列）から、まだ満たしていない完了条件を 1 つ選ぶ。tasks が未設定で読んでいないときは、進行中を「—（tasks 未設定）」、次の完了条件を「—」と書く。
6. 再開サマリを次の書式で 1 回だけ出す。

```
再開: branch <name> / HEAD <hash>
進行中: issue #<番号> <タイトル> — 次の完了条件: <1 つ>
詰まり: <state の「詰まっている点」または なし>
次に実行: <state の「次に実行するコマンド」>
直近の経緯（古い順）:
- <MM-DD> <索引のその回のしたこと・決めたことの要を 1 行>（回ごとに 1 行。索引が無ければ「索引なし」の 1 行）
困ったら（同じ失敗・経緯が分からない・前に決めたか分からない）: grep -n '<語>' <索引の path>
```

7. state の「次に実行するコマンド」を実行する。exit 0 なら step の作業を続ける。exit 0 以外なら出力末尾 20 行を提示して停止する。

## 困ったときは索引を引く

同じ失敗を繰り返しそう・今の形になった経緯が分からない・前に決めたか分からないときは、推測で進めずに `grep -n '<語>' "$(harness_state_index_file "$S")"` で索引を引く（行の上の `## ` がその回の日時と作業ツリー）。末尾の 3 回分より前もここに残っている。

## loop 引数

`/state resume loop` で呼ばれた場合、6 のサマリ出力後に mode（進め方）を `loop`（自動で進む）へ書き換え（書き込みは `tasks-path.sh` の `harness_settings_set mode loop "$PWD"`。書き先は settings.local.json で、`/tkm-harness:config` と同じ経路）、形に合わせて連続で着手する。

- `ledger`: 台帳の `進行中` → `未着手` の順に着手する。着手できるのは対応 draft の `approved_at:` が埋まっているタスクのみ。空のタスクに到達したら、その id を報告して停止する。GitHub は呼ばない
- `github-project`: `hirai-task ready`（`harness_pm_task_bin` の絶対 path で呼ぶ）の結果を上から順に着手する。`harness_pm_task_bin` が空なら「hirai-task が見つからない（プラグインが壊れている。`/plugin install tkm-harness@tkm-harness` で入れ直す）」と報告して終了する。一覧が空になったら、その旨を報告して停止する。続けるのを仕組みに任せたいときは、組み込みの `/goal hirai-task ready が空で、着手した task はすべて PR を出した` を打つよう 1 行で案内する（`/goal` は Claude からは呼べない）

loop 実行を止める条件は 3 つ。
- user が停止を指示した。
- 同一のエラー文字列で 3 回連続して失敗した。
- context 使用率が 50% に達した (この場合は `/tkm-harness:state save` を実行してから停止する)。

## 判定できる終了条件 (resume)

- `git rev-parse --abbrev-ref HEAD` が state の branch と一致する、または user が現 branch 続行を選んだ。
- 再開サマリ（4 行・直近の経緯・困ったらの 1 行）を出力した。
