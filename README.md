# tkm-harness

Claude Code に「AI が守る決まりごと（ルール）」をひとそろい配る、小さな追加パーツです。あわせて、mode（進め方）の設定・やること（ファイルの一覧表 list.md は `TKM_HARNESS_TASKS=ledger`、GitHub の issue と Project で回すリポは `TKM_HARNESS_TASKS=github-project` で選ぶ。書かないと「tasks: 未設定」と出て止まる）・取り返しのつかない操作の前の確認・statusLine（画面下部の情報表示）が手に入ります。

いちばんの特徴は、**決まりごとが増えすぎないように上限を決めて管理する**こと。ルールを足すときは必ず決まった手順を通すので、AI が毎回読む文章が際限なく膨らんで肝心なことが埋もれる、という状態を防げます。

## 使いはじめる

所要 5 分ほど。上から順に、書いてあるとおり操作すれば終わります。

⚠️ **表示は Claude Code のバージョンや環境によって変わることがあります。** ここに書いたのは Claude Code 2.1.247 で実際に確かめた内容です。見覚えのない画面が出たときは、文面を読んでから判断してください。確かめきれなかった点は[この節の最後](#確認できなかったこと)にまとめました。

**前提: Claude Code 2.1.91 以上**です。要る版は 2 つあります。2.1.89: `PermissionDenied` hook の追加（それより古いと `hooks/hooks.json` 全体が読まれず、hook が 1 本も動きません。会話には何も出ません）。2.1.91: プラグインの `bin/` の道具を Bash から裸の名前で呼べる（`hirai-notify`・`hirai-worktrees`・`hirai-task` など）。足りないときは先に `claude update` を打ちます。出典（各版の項）: [Claude Code の CHANGELOG](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)。

### 1. プラグインを追加する

Claude Code で次の 2 行を順に実行します。

```
/plugin marketplace add thirai-classlab/tkm-harness
/plugin install tkm-harness@tkm-harness
```

- **1 行目は配布元の一覧を登録するだけ**です。この時点では何もインストールされません。
- **2 行目で実際に入ります。** 詳細画面が開き、次のステップの選択を求められます。

> **ターミナルから 1 行で入れることもできます**（使いたいプロジェクトのフォルダで実行。配布元の登録と導入を 1 回で行い、範囲は Local）。
>
> ```
> claude plugin install tkm-harness --marketplace thirai-classlab/tkm-harness --scope local
> ```
>
> **GitHub Project で使うリポは `--scope project`** にし、本体の checkout（`git worktree` で作ったフォルダではない方）で打ちます。
>
> Claude Code 2.1.312 の `claude plugin install --help` で `--marketplace`（まだ登録していない配布元は先にユーザー設定へ登録する）と `--scope` があることを確かめました。このあとは手順 4 の `/tkm-harness:init` へ進みます。

ターミナルから同じ操作（`claude plugin marketplace add …`）を試したときは確認は出ず、`✔ Successfully added marketplace: tkm-harness` とだけ表示されました。**画面の中から `/plugin` で実行した場合に確認が出るかは未確認です。** 出た場合は、追加先が `thirai-classlab/tkm-harness` になっていることを確かめてから進めてください。

なお公式ドキュメントには「プラグインとマーケットプレイスは、あなたの権限で任意のプログラムを実行できる。信頼できる配布元のものだけを入れること」という注意書きがあります（[Security](https://code.claude.com/docs/en/discover-plugins.md#security)）。

### 2. 「どこに入れますか」と聞かれます → **Local** を選びます

2 行目を実行すると、**入れる範囲**を 3 つから選ぶよう求められます。ここは必ず答える必要があります。

| 選択肢 | 効く範囲 | 記録される場所 | ほかの人にも配られるか |
|---|---|---|---|
| **Local**（おすすめ） | いま開いているプロジェクトで、自分だけ | そのフォルダの `.claude/settings.local.json` | 配られない（git に入らない） |
| **User** | このパソコンで開くすべてのプロジェクト、自分だけ | ホームの `~/.claude/settings.json` | 配られない |
| **Project** | いま開いているプロジェクトを触る人全員 | そのフォルダの `.claude/settings.json` | **配られる**（このファイルを commit すると全員に効く。ただし commit は有効にするだけで入れません。入れる操作は人ごとに要ります → 下の「hirai-lite から移る」） |

> **Orca の worktree で並行に進める・GitHub Project でやることを管理するリポは、Project を選びます。** Local の記録は入れたフォルダだけに効き、別の場所に作る worktree では読み込まれません。Project なら `.claude/settings.json` の `enabledPlugins` を commit でき、worktree も同じ設定でプラグインを読み込みます。導入の手順は `/tkm-harness:onboard` が順に案内します（下の「GitHub Project で使うリポの導入」）。

**Local をおすすめする理由**は 3 つです。

- **自分の作業だけに効く。** 合わない・重いと感じたら、自分の側だけで止められます。
- **チームの共有設定を書き換えない。** Project は `.claude/settings.json` に書き込みます。これは commit してチーム全員に配るためのファイルなので、まず自分で試す段階では触らないのが安全です。
- **後から変えられる。** 一度消して入れ直すだけです（→ [後から変えたいとき](#後から変えたいとき)）。

> **全プロジェクトで使いたい場合は User を選びます。**（決まりごと（ルール）を**どこに置くか**はこれとは別の話です → [全プロジェクトで使いたいとき](#全プロジェクトで使いたいとき)）

（ターミナルから `claude plugin install …` を実行した場合、この選択画面は出ずに **User** に入ります。範囲を指定したいときは `--scope local` のように付けます。）

### 3. 導入される内容が一覧で表示されます

同じ詳細画面に、このプラグインが持ち込むものが出ます。入れる前に中身を確かめられます。

| 表示 | 中身 |
|---|---|
| コマンド 15 個 + スキル 3 個（画面では合わせて **Skills**） | `/tkm-harness:init` `/tkm-harness:commit` `/tkm-harness:start-task` など、こちらから呼び出して使う操作 15 個と、AI が必要なときに自分で読む手引き 3 個（`grilling` / `context-engineering` / `github-project`）。GitHub Project 用の `/tkm-harness:board`・`:project-setup`・`:onboard` と skill `github-project`（タスク管理の機能）もここに入っている |
| エージェント 1 個（**Agents**） | テストを先に書く進め方の担当（`tdd-guide`）。v2.7.0 でレビューの agent 2 個は外した（正しさは組み込みの `/code-review`。脆弱性は観点を指示した reviewer と、利用者が打つ `/security-review`。詳しくは「同梱しているエージェント」） |
| 自動処理 6 本 | セッション開始時の表示（版と効いている設定を含む）、容量が増えたときの警告、`loop`（自動で進む）のときの進め方の再掲、`worktree: block` のときだけ働く編集前の確認（`worktree-guard.sh`。既定の `off` では何もしない）、`notify: orca` のときだけ働く「権限の確認で止まっています」の知らせ（`notify-attention.sh`。判断は変えない）、コーディネーターの会話だけで働く PostToolUse と UserPromptSubmit（`coordinator-load.sh`。振り出し・完了・取り込み・Ready・Approve のあと〔TL が `!` で打った分は次の入力のとき〕に進みの表を人の画面にも出し、振り出しのあとは同じ feature の開いた PR・作業ツリーを知らせ、担当からの知らせの 1 行を足す。止めない） |
| 外部ツール接続 2 個（**MCP servers**） | コードを検索する `serena` と、ライブラリの公式ドキュメントを取ってくる `context7` |

あわせて、毎回のセッションで常にかかる容量の見積もりも出ます（v1.8.0 をターミナルの `claude plugin details` で見ると `Always-on: ~520 tok` と表示されました。v1.7.0 は約 452 tokens で、増えた分は `grilling` の名前と説明が常時載るぶんです）。

> **`Skills` の件数はコマンドとスキルの合計です。** 4.0.0 はコマンド 14 個 + スキル 3 個の 17 件になるはずです（4.0.0 の実機での表示は、下の「使い捨ての HOME での確認」を参照。v2.7.0 も `Skills (17)` = コマンド 14 + スキル 3 でした）。`Agents (1)`、`MCP servers (2)` と並びます（2026-11-15、偽の HOME に手元の写しを入れて Claude Code 2.1.312 で確認。`Always-on: ~637 tok` と出ました。2.6.0 は `Skills (14)`・`Agents (3)`・約 609 tokens。この見積もりは `disable-model-invocation: true` の 5 本の説明文も数えていますが、[公式](https://code.claude.com/docs/en/skills) ではその説明文は会話に載りません）。
>
> **`Hooks` の件数はスクリプトの本数ではなく、きっかけ（イベント）の種類数です。** v1.11.0 の `claude plugin details tkm-harness` は `Hooks (2)  SessionStart, UserPromptSubmit` と出ますが、スクリプトは 3 本あります（`UserPromptSubmit` に 2 本ぶら下がっているため）。偽 HOME への実インストールで確かめた挙動で、3 本目を足しても表示は `(2)` のままです（別イベントを足したコピーでは `(3)` に増えました）。本数を数えるなら `ls <プラグイン>/hooks/*.sh`、または `tests/smoke.sh` case 6 の `hook=6/6`（今の本数）を見てください。

- **自動処理（hooks）だけを対象にした承認画面は出ません。** 入れた時点で動きます。中身は `hooks/session-start.sh` と `hooks/context-budget.sh` と `hooks/loop-reminder.sh` と `hooks/worktree-guard.sh` と `hooks/notify-attention.sh` と `hooks/coordinator-load.sh` の 6 本だけで、どれも短いシェルスクリプトです。**`worktree-guard.sh` 以外は操作を止めません**（文章を足すか、コーディネーターへ知らせる・表を入れるだけで、承認・拒否の判断は変えません）。`worktree-guard.sh` は `.claude/settings.json` の env に `TKM_HARNESS_WORKTREE` を `block` で置いたリポ（4.x の間は `.claude/mode.yml` の `worktree: block` も読みます）でだけ、Orca の worktree でない会話からの Edit・Write・NotebookEdit と `git commit` を止めます（MCP の書き込みの道具は止めません。既定は `off` で何もしません。→ [Orca で並行に進める](#orca-で並行に進める選べる機能)）。`loop-reminder.sh` は進め方が `loop` のときだけ動き、`normal`（確認あり）では 1 バイトも出しません。
- **外部ツール接続（MCP）の 2 つも、承認なしで自動的につながります。** `claude mcp list` で確かめると `plugin:tkm-harness:serena: uvx … - ✔ Connected` のように、名前の頭に `plugin:tkm-harness:` が付いて出ます。`serena` は `uvx`（[uv](https://docs.astral.sh/uv/)）、`context7` は `npx`（Node.js）が必要です。無い場合は該当のものが「つながらない」と出るだけで、ほかの機能はそのまま動きます。

選び終わると `Plugin is now active.`（もう使えます）か `Run /reload-plugins to activate.`（`/reload-plugins` と入力すると使えます）のどちらかが出ます。後者なら、そのまま `/reload-plugins` を実行してください。

### 4. 使いたいプロジェクトで `/tkm-harness:init` と入力します

ここで初めて、決まりごと（ルール）と設定がそのプロジェクトに置かれます。

**置く前に 3 つだけ質問されます**（ユーザー設定にすでに画面下部の表示がある人には、それを替えるかの 1 問が足されて 4 つ。v2.7.0 から。v1.4.0 から。v1.6.0 から Claude Code 標準の選択 UI で出ます。v1.8.0 で「ファイルの置き場所」を聞くのをやめて 3 つになりました）。どこに入れるか / [`ultracode`（深く考えて自動で手分けする。利用量が増える）](#ultracode-について)を有効にするか / [mode（進め方）](#mode進め方とは)を `normal`（確認あり）と `loop`（自動で進む）のどちらにするか の 3 つで、それぞれ既定の選択肢に `(推奨)` が付いているので、そのまま選べば進みます。すでに入っている設定は上書きしないので、該当する質問は省かれます（`mode.yml` がすでにあれば mode は聞かれません）。すでに一式が入っているプロジェクトで実行したときは質問されず、「すべてそのまま」と報告されます。

置かれるのは次のものです。

- `.claude/rules/` — 決まりごと本体
- `.claude/settings.json` — 安全設定と画面下部の表示
- `.claude/mode.yml` — mode（進め方）の予備（本体は各自の `.claude/settings.local.json`。→ [mode（進め方）とは](#mode進め方とは)）。**すでにホーム側（`~/.claude/mode.yml`）に持っている人には、プロジェクト側に新しく作りません**（そちらを黙って覆い隠さないため）
- `CLAUDE.md` — このプロジェクトの説明（概要 / 使っている技術 / よく使うコマンド）の下書き。中身は**次の `/tkm-harness:init` で伺って埋めます**。すでにある場合は触りません
- `docs/` — 書類の置き場。**無ければ作ります**（`docs/draft/` 設計メモ / `docs/rules-reference/` 困ったことの記録帳と承認の型）。**プロジェクトの書類は常にここです。** 旧版（v1.8.0 以前）で `.claude/tasks/` などに作った環境は、`/tkm-harness:update` が `docs/` へ移します（中身はそのまま移動します）
- `.gitignore`（リポの toplevel） — 下の「[.gitignore に足す行](#gitignore-に足す行)」のうち無い行だけを足します

**このとき、ファイルを作るためのシェルコマンド（`cp` `mkdir` `python3` など）を実行してよいか、そのつど聞かれます。**

| 選択肢 | 意味 |
|---|---|
| はい | 今回だけ実行する |
| はい、今後は確認しない | 同じコマンドを次回から聞かずに実行する |
| いいえ | 実行しない |

許可しないとファイルが置かれません。`/init` は既存のファイルを 1 つも上書きしません。許可しなかった手順は飛ばされ、そのぶん置かれないままになります。最後に何を置いたかの報告が出るので、足りなければもう一度 `/tkm-harness:init` を実行してください。

> **ここで別の確認が出ることがあります。** 開いたプロジェクト自身が直下に `.mcp.json` を持っている場合、そのサーバーについて「つないでよいか」を別途聞かれます。これはプラグインとは無関係で、そのプロジェクトが持ち込む設定です。答えないままにすると `⏸ Pending approval` と表示され、**そのサーバーだけが使えません**（プラグイン側の 2 つや、決まりごと・コマンド・画面下部の表示には影響しません）。いまの状態を見るには `claude mcp list`、答え直すには `claude mcp reset-project-choices` です。

#### .gitignore に足す行

`/tkm-harness:init`・`/tkm-harness:update`・`/tkm-harness:onboard`（v4.5.1）は、toplevel の `.gitignore` の末尾に**無い行だけ**を足します。既存の行は変えず、消しません。全部の深さに効く同じ意味の行があるとき、`!` の打ち消し（その行か、中の何かを残す行）があるときは足しません。`.gitignore` が symlink のときは書かず、追跡中のものだけを知らせます。追跡中かの判定は共有する `.gitignore` だけで行い、`.git/info/exclude` と各自のグローバルの除外は数えません。`.env` は足しません（追跡する流儀があるため。無視も追跡もされていなければ 1 行知らせます）。全プロジェクト共通（`user`）の導入と、このリポに入れていないときの `/update` は触りません。

| 足す行 | 何のファイルか |
|---|---|
| `**/.claude/state/` | `/tkm-harness:state save` の引き継ぎメモと、コーディネーターの宛先の控え |
| `**/.claude/settings.local.json` | 各自の mode（進め方）など、自分だけの設定 |
| `**/.claude/worktrees/` | Claude Code の組み込みエージェントが作業用の worktree を作る場所 |
| `**/.claude/*.bak` | `/update` が画面下部などのスクリプトを入れ替える前に取る控え |
| `**/docs/rules-reference/*.bak` | `/update` が承認の型を置き換える前に取る控え |
| `.tmp/` | `notify: orca` の問い・報告などの書き出し先 |
| `**/.serena/cache/` | 同梱の Serena MCP の手元の控え（cache） |
| `**/.serena/project.local.yml` | Serena の自分だけの設定 |
| `.env*.local` | API キーなどの秘密の値（`.env.local`・`.env.production.local` など） |

**無視しないもの**（追跡する前提）: `skills-lock.json`・`.claude/rules-archive/`・`.serena/project.yml`（共有する設定）。

**すでに git の管理に入っているファイルは、`.gitignore` に書くだけでは外れません。** 見つけたときは `gitignore-sync.sh --untrack`（実際に無視されるファイルだけを `git rm --cached` で外す。手元のファイルは残る）を承認カードで提案し、承認されたときだけ打ちます。ただし、その commit を取り込んだほかの worktree・clone では同じファイルが消えます。秘密の値は履歴に残るので作り直してください。

**既知の制限**（どれもまれな書き方。追跡を外すのは承認した後だけなので、黙って消えることはありません）:

| 形 | 起きること | どうするか |
|---|---|---|
| 入れ子の `.gitignore` の打ち消し（`.tmp/.gitignore` に `*` と `!.gitignore` など） | toplevel に `.tmp/` を足し、残していた `.tmp/.gitignore` を `tracked` と出す | カードを断り、toplevel の `.gitignore` の末尾に `!/.tmp/` を足す |
| 広い行と打ち消しの組（`.env*` と `!.env.test.local` など） | 後ろに足した `.env*.local` が勝ち、残していたファイルを `tracked` と出す | カードを断り、打ち消しの行（`!.env.test.local`）を末尾にもう一度書く |
| toplevel だけの `.tmp/*` と `!.tmp/.gitkeep` | `kept` と出して `.tmp/` を足さないので、パッケージの `.tmp/` は無視されず、知らせも出ない | `**/*/.tmp/` のようにパッケージの側の行を自分で足す |
| `HOME` を実体と大文字小文字だけ違う綴りにしている | ホームが git の toplevel のとき、見分けられずに書く | 足された行を消し、`HOME` の綴りを直す |

### 5. セッションを閉じて開き直し、もう一度 `/tkm-harness:init` と入力します

決まりごとはセッションを始めるときに読み込まれるため、`/tkm-harness:init` を実行したセッションにはまだ反映されていません。閉じて開き直すと有効になります。

**開き直したら、もう一度 `/tkm-harness:init` と入力してください。今度は案件のことを伺います。** 質問より先に、**AI がリポジトリを調べて「ここまでは調べました」と見せます**（README / `package.json` などの設定ファイル / フォルダ構成 / `git log` / 既存の `docs/`）。そのうえで同梱の `grilling`（[同梱している skill](#同梱している-skillスキル)）が、ゴール → 背景 → スコープ → 体制 → 技術構成 → やること の順に、**前提が決まった質問だけをまとめて出し、それぞれに推奨回答を添えて**聞いてきます。ファイルの中身や依存関係のような「調べれば分かること」は聞かれません（AI が自分で読みます）。**伺うのはこのリポジトリの開発について決めていただくことだけ**で、調達・法務・人事・営業といった、こちらから挙げていない領域には踏み込みません（v1.12.0）。**範囲外だと思ったら「その質問は不要」と答えてください。その枝はその場で取り下げられ、聞き直されません。** 伺った内容は `CLAUDE.md` と `docs/`（`overview.md` / `requirements.md` / `architecture.md`）に書き込まれます。やることは台帳（`docs/tasks/list.md`）に足します。`tasks: github-project` のリポだけ、GitHub の issue と Project に載せます（立ち上げの手順は `docs/rules-reference/project-setup.md`。`/new-task`・`/start-task`・`/finish-task` は `hirai-task` を呼んで Project の Status を動かします）。**伺えなかった章のファイルは作られません**（見出しだけの空ファイルを置かないため）。

これで準備完了です。2 回目の `/init` を済ませたあとは、`/init` は「すべてそのまま」と報告するだけになります。

### うまくいったか確かめる

画面下部に「mode: normal（確認あり）」（`loop` を選んだ場合は「mode: loop（自動で進む）」）と出ていれば OK です。

### 後から変えたいとき

| やりたいこと | 入力するもの |
|---|---|
| 入れる範囲を変える | いったん消してから入れ直す。ターミナルなら `claude plugin uninstall tkm-harness@tkm-harness --scope local` のあと `claude plugin install tkm-harness@tkm-harness --scope user` |
| プラグインを止める / 消す | `/plugin` →「Installed」タブ |
| 外部ツール接続（MCP）を個別に切る | `/mcp` |
| `.mcp.json` の承認をやり直す | `claude mcp reset-project-choices`（選択が消え、次回また聞かれます） |
| コマンドの実行許可を見直す | `/permissions` |

### 確認できなかったこと

- 画面の中から `/plugin marketplace add` / `/plugin install` を実行したときの表示そのもの（対話画面のため、ターミナルからの実行結果と公式ドキュメントの記述で代用しています）
- 「入れる範囲」を選ぶ画面での並び順と、はじめから選ばれている選択肢。3 つの選択肢があることと[それぞれの意味](https://code.claude.com/docs/en/discover-plugins.md#install-plugins)は公式ドキュメントに、記録される場所はターミナルから `--scope` を指定して実際に入れた結果で確かめています
- フォルダを信頼するか尋ねる画面が出る条件。このプラグインが配る安全設定は「禁止」と「確認」だけで、公式ドキュメントによればこの 2 つは信頼の確認を待たずに効きます

## 設定の置き場と効く順（`.claude/settings.json` の `env`。mode だけ `.claude/settings.local.json`）

プロジェクトごとの設定（4.1.0 から）は、各リポの `.claude/settings.json` の `env` に集まります。**各自の好みの mode だけは `.claude/settings.local.json`**（git に入らない）に書きます。`/tkm-harness:config` が 1 つのキーだけを書きます。

| 項目 | env の名前 | 値 | 既定 | `/config` が書く先 |
|---|---|---|---|---|
| mode（進め方） | `TKM_HARNESS_MODE` | `normal` ／ `loop` | `normal` | `settings.local.json`（Claude Code が最初に読むもの。worktree の会話からは本体の checkout の） |
| auto_sync（更新後の入れ替え） | `TKM_HARNESS_AUTO_SYNC` | `on` ／ `off` | `off` | `settings.json` |
| tasks・worktree・notify | `TKM_HARNESS_TASKS`・`_WORKTREE`・`_NOTIFY` | 下の表 | 未設定（tasks）・`off`・`off` | `settings.json` |
| pr（PR の形。4.7.0） | `TKM_HARNESS_PR` | `feature`（feature ごとに 1 本）／ `design-and-feature`（設計の PR と機能の PR の 2 本。`tasks: github-project` のときだけ） | `feature` | `settings.json`（`/tkm-harness:config pr <値>`）。設計の承認は PR の Approve（TL が押す。`TKM_HARNESS_APPROVERS` があれば一覧のだれか）で受け、merge は TL がする（AI は打たない）。[設計メモ](docs/draft/tkm-harness-pr-form.md) |
| tl（テックリード。4.7.0） | `TKM_HARNESS_TL` | TL の GitHub の login（英数字とハイフン） | 無し（番の数えで TL を見分けない） | `settings.json`（`/tkm-harness:config tl <login>`）。PR のレビューを頼む相手で、承認と取り込みをする人。一時の上書きは `HC_TL`。[設計メモ](docs/draft/tkm-harness-pr-form.md) |
| approvers（設計の承認を数える人。4.11.0） | `TKM_HARNESS_APPROVERS` | GitHub の login をカンマで区切る（例 `example-tl,example-dev`。前後の空白は捨て、大小は区別しない） | 無し（TL の 1 人だけ） | `settings.json`（`/tkm-harness:config approvers <login>,<login>`）。書けば、`hirai-task` は一覧の**全員**の Approve を設計の承認に数える（TL も数えるなら一覧に入れる）。効くのは設計の承認だけで、会話の承認で着手可にする（`set … --approved`）のは今までどおり TL だけ（何に手を付けるかは TL が決める）。作者が TL の PR の「記録:」は TL が書いた物だけ。TL の役割（着手可・レビューを頼む相手・進みの表の番）は変わらない。一時の上書きは `HC_APPROVERS`。[要件 GHP-R2.12](docs/draft/tkm-harness-ghp-source.md) |
| project（GitHub Project の番号） | `TKM_HARNESS_PROJECT` | 正の整数 | 無し（リポに紐づいた Project を探す） | `settings.json` |
| repo（owner/リポ） | `TKM_HARNESS_REPO` | `<owner>/<name>` | `git remote get-url origin` | `settings.json` |
| 進みの表の期限と本線 | `TKM_HARNESS_LOAD_DEADLINE`・`_LOAD_DEADLINE_LABEL`・`_LOAD_MAINLINE`・`_LOAD_MAINLINE_LABEL` | 期限は `YYYY-MM-DD` | 空 | `settings.json`（手で書く） |
| 進みの表の名前の対応表 | `TKM_HARNESS_PEOPLE` | `GitHub の名前=表示名,…`（例 `example-dev-a=佐藤,example-dev-b=鈴木`） | 空（GitHub の名前のまま） | `settings.json`（手で書く） |
| 前夜の CI | `TKM_HARNESS_NIGHTLY_CI` | workflow のファイル名 | 空 | `settings.json`（手で書く） |

**効く順（上が先）**: ① シェルの一時の上書き（`HC_MODE`・`HC_AUTO_SYNC`・`HC_TASKS`・`HC_WORKTREE`・`HC_NOTIFY`・`HC_PR`・`HC_TL`・`HC_APPROVERS`・`HIRAI_TASK_PROJECT`・`HIRAI_TASK_REPO`） → ② 環境変数 `TKM_HARNESS_<項目>`（Claude Code の中では `settings.local.json` > `settings.json` の `env` が重なって届きます） → ③ settings の file の `env`（本体の checkout の `settings.local.json` → toplevel の `settings.local.json` → toplevel の `settings.json` → `~/.claude/settings.json`。Claude Code の外の端末・CI と、②が空のときに読みます） → ④ `.claude/mode.yml` の `<項目>:`（移行用の予備） → ⑤ 既定。保存すると同じ会話の次の Bash・hook から新しい値が効きます（消したときだけ、開き直すまで古い値が残ります）。

**4 種だけ例外（project・repo・期限と本線の 4 つ・前夜の CI）**: 同じ会話から別のリポで打つと、②（会話のリポの値）が別のリポの Project を持ち込むため、①の次に③（**打ったリポ**の settings の file）を読み、②は使いません（file を読む python3 が無いときだけ②）。順は ①（`HIRAI_TASK_PROJECT`・`HIRAI_TASK_REPO`）→ ③ → ④（期限と本線・前夜の CI だけ） → ⑤。tl・approvers も同じ理由で②を使いません（①は `HC_TL`・`HC_APPROVERS`。④も読みます）。mode・auto_sync・tasks・worktree・notify は上の順のままです。

## やることの形と Orca の設定（`.claude/settings.json` の `env`）

効かせる機能は、各リポの `.claude/settings.json` の `env` の 3 項目で選びます。**自動では見分けません**（会話の開始時の 1 行目に、版と今の値が出ます。例: `tkm-harness v<版>・tasks: ledger・worktree: off・notify: off`。`notify: orca` か `worktree: warn`・`block` のリポでは、後ろに `・Orca: 使える` か `・Orca: 見つからない（orca の CLI が無い。/tkm-harness:onboard）` が付きます。ここで見るのは `orca` の CLI が在るかだけです〔v4.5.3〕）。変えるときは `/tkm-harness:config`（項目 8。`env` の 1 つのキーだけを書きます）。プラグインがプロジェクトの `settings.json` から読めるのは `env` だけです（[公式: settings の env](https://code.claude.com/docs/en/settings-reference.md#env)）。

```json
{
  "env": {
    "TKM_HARNESS_TASKS": "github-project",
    "TKM_HARNESS_WORKTREE": "block",
    "TKM_HARNESS_NOTIFY": "orca"
  }
}
```

- **読む順（上が先）**: 上の「設定の置き場と効く順」と同じです。**同じ名前ならシェルの値より settings の値が勝つ**ので（Claude Code 2.1.312 で実測）、一時の上書きは別の名前の `HC_*` にしてあります。Claude Code の中でも、②が空のときは settings の file を直に読みます（開いたあとに書いた値と、移す前に開いた会話のため）。未知の値は既定（tasks は未設定・`off`・`off`）に倒します
- **自分だけ変える**: `.claude/settings.local.json`（git に入りません）の `env` に同じ名前で書きます。チームの `settings.json` より先に効きます
- **mode.yml からの移行**: `mode.yml` にだけ値がある間は、会話の開始時に 1 行（settings の env へ移せます。mode は `settings.local.json` へ・ほかは `settings.json` へ）が出ます。`/tkm-harness:update` が `env` へ移します。`tasks`・`worktree`・`notify` は `mode.yml` の行を消し（`tasks`・`notify` は `hirai-task` のために残す）、mode・auto_sync・期限と本線・前夜の CI は `mode.yml` の行を残します（チームの `mode.yml` の `mode:` を消すと、`settings.local.json` を持たない人が normal に戻るため）
- `settings.json` の `env` は、書くと同じ会話の次の Bash・hook から効きます（Claude Code が会話の途中の保存を環境変数に入れます。消したときだけ、開き直すまで古い値が残ります）

| 項目 | 値（`tasks` は既定なし。ほかは既定が先頭） | 効くこと |
|---|---|---|
| `tasks` | `ledger` ／ `github-project`（既定なし。書かないと未設定で、台帳に進まず形を選ぶまで止まる） | `ledger`: やることを `docs/tasks/list.md`（台帳）で持つ。`/tkm-harness:new-task`・`start-task`・`finish-task`・`state` は尋ねて止まらず、GitHub に通信しません。`github-project`: 同じコマンドが `hirai-task` を呼びます。プラグインの `hirai-task`（絶対 path）が見つからなければ「プラグインが壊れている」と `/plugin install tkm-harness@tkm-harness` での入れ直しを 1 行で示して止まります |
| `worktree` | `off` ／ `warn` ／ `block` | Orca の worktree でない会話の扱い。`warn` は開始時に警告を 1 行出すだけ。`block` は Edit・Write・NotebookEdit と `git commit` を止める（MCP の書き込みの道具は止めません。下の節） |
| `notify` | `off` ／ `orca` | Orca のコーディネーターへの知らせ（下の節） |

### タスク管理の機能（GitHub Project）を使う

追加で入れるものはありません。タスク管理の機能（`hirai-task`・`/tkm-harness:board`・`/tkm-harness:project-setup`・skill `github-project`・コーディネーターの会話だけで働く hook 1 本）は tkm-harness の中に入っています。

- 使うリポは、`.claude/settings.json` の `env` に `TKM_HARNESS_TASKS=github-project` を書きます（`/tkm-harness:config` の項目 8）。書かなければ「tasks: 未設定」で、台帳にも GitHub にも進みません（4.8.0 から。台帳で回すなら `TKM_HARNESS_TASKS=ledger`）
- `hirai-task` は、プラグインの `bin/` から呼ばれます（hook と画面下には `bin/` が PATH に入らないので、`CLAUDE_PLUGIN_ROOT` → `installed_plugins.json` の `tkm-harness` の行 → キャッシュ `~/.claude/plugins/cache/*/tkm-harness/` の最大版の順に絶対 path で探します。配布元の名前は決め打ちしません）

### タスク管理の機能に入っているもの

| 部品 | 中身 |
|---|---|
| `bin/hirai-task` | リポに紐づいた GitHub Project のタスクを読み書きする 1 本の道具（ready・start・new・board・card・setup・line ほか）。Claude Code がプラグインの `bin/` を PATH に入れる |
| `commands/board.md` | `/tkm-harness:board` 全体像と、どこで何件止まっているか |
| `commands/project-setup.md` | `/tkm-harness:project-setup` Project の作成・紐づけ・項目・ビューの立ち上げ（既定は計画だけ。`--apply` で書く） |
| `commands/onboard.md` | `/tkm-harness:onboard` このリポを GitHub Project の形で使いはじめる手順の案内（範囲・2.x からの移行・env・Project・画面の設定・worktree: block・2.x の uninstall・画面下の表示・Orca を実際に使えるか・プラグインが入っていない人への見張りを調べて 済 / 残り で出し、残りを上から進める。何度打っても済は飛ばす） |
| `bin/hirai-task onboarding` | 自動化の On/Off が目標（On 5 本・Off 6 本）と合うか・階層表示が済んだかを 済 / 残り で出す。控えは 24 時間。`--refresh` で取り直し、`--confirm hierarchy` で階層表示を済と控える。`ready` は食い違いがあるとき末尾に 1 行足す（読めなければ黙って飛ばす。`HIRAI_TASK_ONBOARD_CHECK=off` で止める）。画面下の「導入 残り」もこの控えを読む |
| `bin/hirai-task load`・`assign` | 全体の %・担当ごとの順番と進捗率の表と、担当（Assignees）を決める `assign <n> <GitHub の名前> [順]`・Assignees の決まり（「進捗を見せて」などで出る。決まりは `skills/github-project/` の「進みと割り振りの表」） |
| `bin/hirai-task board --progress`・`scripts/hirai_progress.py` | `load` と同じ計算に、担当（Assignees）と「いまやっていること」（`orca worktree list` の表示名・linkedIssue・linkedPR・comment が第一。Orca が無いときは PR の branch 名と Assignees）と「これから立てる」を足した表。`--json` で同じ中身を機械の形で出す。期限・本線の設定は環境変数 `TKM_HARNESS_LOAD_DEADLINE`・`_DEADLINE_LABEL`・`_MAINLINE`・`_MAINLINE_LABEL`（導入先の `.claude/settings.json` の `env`）が先、無ければ `mode.yml` の `load_*` |
| `hooks/coordinator-load.sh` | コーディネーターの会話だけの PostToolUse(Bash) と UserPromptSubmit（止めない・gh は叩かない。振り出し〔`orca orchestration worker-start`・`orca agent launch`・`orca worktree set --issue`・`hirai-task` / `gh-task.sh` の `assign`・`start`〕、完了〔`done`・`after-merge`〕、取り込み〔`gh pr merge`〕・Ready〔`gh pr ready`〕・Approve〔`gh pr review --approve`〕のあと、平文の表を systemMessage〔人の画面〕と additionalContext〔AI〕の両方に必ず 1 回出す（段・担当・順番が hook の前回から動いていれば全体のサマリー（wave の表を含む）と作業中の詳細、動いていなければ全体のサマリー（wave の表を含む）だけ。コマンドが自分の出力に表を出したあとでも出る）。表は hook の中で作り直さず、`hirai-task load` が控えを書くときに一緒に書いた表の文（`<git の共有の dir>/hirai-task/load-render.json`。start・done などが重ねを書いたときも描き直す）を読むだけ。表の文が無い・読めないときは黙らず「`hirai-task load` を打って、出力を切らずに本文へ貼る」の 1 行を両方に出す。振り出しのあとは、同じ feature にほかの開いた PR（Closes・Refs）か作業ツリーがあれば「同じ feature #F に PR #P（branch B）がある。PR の単位は feature なので、その PR に積む」を表の前に置く（番号の無い振り出しは、PR・作業ツリーが 2 つ以上に分かれている feature）。TL が `!` で打ったコマンドは PostToolUse も UserPromptSubmit も起こさない（Claude Code 2.1.330 で実測）ので、次の入力の UserPromptSubmit で transcript を前回の印〔`$CLAUDE_PLUGIN_DATA/bang-marks/`〕から読み、`!` の取り込み・Ready などがあれば同じ表を出す。各欄 10,000 字まで・超えたら末尾に「（続きは hirai-task load）」。振り出し・完了と知らせが重なれば前者だけ。知らせを受けたとき（前景の `orca orchestration check`。出力に `"messages":[]` が読めて id が無ければ黙る）は、動いていれば表を、いなければ「`hirai-task load --changed` を打つ」の 1 行を足す。コーディネーターか（親〔立てたコーディネーター〕がいない会話で、tasks が `github-project`）の判定は `hirai-task is-coordinator` が持つ。担当の会話・判定できない会話・台帳のリポでは出ない） |
| `skills/github-project/` | GitHub Project の形の規範（正本は Project・3 段・Status 8 値・書き込みはメイン専任・承認カード） |
| `docs/rules-reference/project-setup.md`・`glossary.md` | 立ち上げの手順と、wave・feature・8 状態の用語 |
| `hirai-task today` の見回りの書き込み | align・close-parents に加え、**閉じたのに Status が 完了 でない task へ Status=完了 だけを書く**（書き込みが 1 種増える。書くのは今の Status が 進行中・レビュー中・空 で、[操作]・[User] でない task（この repo の行だけ。閉じた理由が not planned・duplicate でも同じ）。[操作]・[User] と、承認待ち・判断待ち・依存待ち・着手可・保留 のまま閉じた行は、今までどおり stuck に番号と題を出すだけ（誤って閉じた・実行していないものがありうる）。書く直前に state・種別・Status・題を読み直し、書く相手でなくなっていれば飛ばす。1 件書くたびに `完了にした: #n（前の Status → 完了）題` を出し、書けない 1 件は理由を出してほかを続け、rate limit・権限の 403 なら残りを打ち切る（rate limit の回は align も一覧だけ）。1 回 5 件・45 秒まで（45 秒を超える前に次を始めないだけで、始めた 1 件は最後まで行う）。次の today は試した所の続きから。align と同じ許可（`- today は書かない: はい`）に従う。today に `--json`・`--dry-run` は無く、付けると exit 2）。**「この repo の行だけ」は完了の書き込みだけの決まり**（align・close-parents は、複数のリポを載せた Project で別 repo の行を絞らない。1.0.0 と同じ）。種別なしの行には直すコマンドを 1 行出し、`set`・`start` は相手の種別が空なら stderr に警告 1 行（止めない。種別の項目が無い Project では、どちらも出さない）。直近 7 日に `no-issue` ラベルで merge した既定の branch 向けの PR を番号で出す（closed の PR 100 件の読みを使い、API を増やさない。100 件で見切れて 0 件のときも「0 件」と出す） |
| `hirai-task` の feature の単位（HM-R4） | PR と承認の単位は feature。`start`・`review`・`done`・`set <feature> Status 進行中\|レビュー中\|完了` は feature を受ける（着手できるのは着手可の feature だけ。wave は今までどおり断る）。承認待ち → 着手可は、人がボードで行うか、TL が会話で承認したときだけ AI が `hirai-task set <n> Status 着手可 --approved "<出どころ>"` で書く（TL の gh だけ〔承認者の一覧 `TKM_HARNESS_APPROVERS` に居ても TL でなければ断る〕・承認待ちからだけ。先に AI の印つきの「記録:」を issue に残す。4.8.2）。`ready` は、開いたコードの task の子が無い着手可の feature も `[feature]` の印で出す（進みは feature の Status で数え、本文のチェックリストは資料。4.8.2 で未完の行数を外した）。`new --from-table` は印（`[操作]`・`[User]`）の無い task の行を issue にせず、親の feature の本文の `## やること` に `- [ ] <id>: <題名>` で並べ、目印に `rows=`・`reads=`（束の和）を書く。`coverage` は `rows=` を起票済みと数え、`show`・`start` は feature の `reads=` を読む束で出す。`after-merge` は `Closes` で閉じた feature（進行中・レビュー中）を 完了 にする |
| `hirai-task today` の `nightly_ci` の 1 行 | `.claude/settings.json` の `env` `TKM_HARNESS_NIGHTLY_CI`（予備: `.claude/mode.yml` の `nightly_ci: <workflow のファイル名>`）があるときだけ、`gh run list --event schedule -L 1` の結果を先頭に 1 行出す |
| `scripts/ghp-path.sh` | 件数の控え（`~/.claude/plugins/data/tkm-harness-tkm-harness/`）を読み書きするシェル関数 |

- 確かめるのは `bash tests/smoke-tasks.sh`（タスク管理の機能と進みの表の入れ方の 14 case）
- 全体の進みに期限の行や本線の印を出すときは、`.claude/settings.json` の `env`（`TKM_HARNESS_LOAD_DEADLINE`・`TKM_HARNESS_LOAD_DEADLINE_LABEL`・`TKM_HARNESS_LOAD_MAINLINE`・`TKM_HARNESS_LOAD_MAINLINE_LABEL`）に書く（予備: `.claude/mode.yml` の `load_deadline`・`load_deadline_label`・`load_mainline`・`load_mainline_label`。`env` が先。書き方は `skills/github-project/SKILL.md`）
- 進みの表の「担当」の列・「人ごと」の段に出す名前は、`.claude/settings.json` の `env` の `TKM_HARNESS_PEOPLE`（`example-dev-a=佐藤,example-dev-b=鈴木`）で GitHub の名前から表示名に直す（無い人は GitHub の名前のまま）。`hirai-task ready` は Assignees に自分以外が居て自分が居ない task を一覧から外し（末尾に `ほかの人が担当（取らない）: #n（佐藤）` の 1 行）、`hirai-task start` はその task を断る（`取るなら --take`）
- `hirai-task ready` は、Project の組込の自動化の On/Off が目標（On 5 本・Off 6 本。`docs/rules-reference/project-setup.md` の 3 章）と違うとき、末尾に 1 行だけ足します（`自動化の On/Off が目標と違う — On にする: … ／ Off にする: …（<Project の URL>/workflows）`（どちらか無ければその側は出ません））。結果は 24 時間控え、通信・権限の失敗は黙って飛ばし、1 時間は問い合わせ直しません（`ready` の出力と終了コードは変わりません）。On にするはずの自動化が Project から返らないときも、この 1 行と「残り」に出ます。1 行の末尾のとおり、直したら `hirai-task onboarding --refresh` で取り直します
- 夜間に回す CI の赤を見逃さないときは、`.claude/settings.json` の `env` に `TKM_HARNESS_NIGHTLY_CI=ci.yml`（workflow のファイル名。予備: `.claude/mode.yml` の `nightly_ci: ci.yml`）を足す。`hirai-task today` の先頭に、その workflow の直近の schedule の run の結果を 1 行出す。空か無ければ何も出さず gh も呼ばない

### Orca で並行に進める（選べる機能）

[Orca](https://github.com/stablyai/orca) の worktree で複数の会話を並行に動かすリポ向けです。どちらも既定は `off` で、入れただけでは何も変わりません。

- **担当を振り出す順番**: `orca orchestration run-current --json` で Run を確かめ → 無ければ `orca orchestration run-create --objective "<目的>" --json` → `orca orchestration worker-start` → `hirai-task assign <issue> <GitHub の名前>`。コーディネーターの端末に Run が結びついていないと `worker-start` は `consumer_fenced` で失敗します。失敗したら `run-create` してから打ち直し、打ち直す前に receipt の `failedStage` を見て二重に立てないようにします。読むだけの担当を既存の checkout に立てるときは `--worktree path:<dir>` だけにし、`--repo`・`--name`・`--display-name`・`--setup` を付けない（新しい worktree を作るときだけのオプションで、付けると `invalid_argument`）。
- **git に上げるコードを触る担当は新しい worktree に**: git に上げるコードを触る担当は `orca orchestration worker-start --worktree new-child`（並べて独立に進めるなら `new-top-level`）で、担当ごとに新しい worktree を作って立てる。本体の checkout・`current`・ほかの担当と同じ `path:` には立てない（同じ checkout で検査とレビューを並べると、一時ファイルが検査を壊した例がある）。担当に渡す変更（未コミットの作業・入れたばかりのスキル）は、先にブランチへコミットしてから立てる（新しい worktree はコミットからしか作られない）。読むだけの調査・レビューは同じ worktree でもよいが、検査を回す担当とは分ける。git に上げない作業（POC・調査・生成物をリポの外に置くだけの作業）は worktree を作らなくてよい（本体の git に入るファイルは触らない）。
- `worktree: block`: Orca の worktree でない会話からの、**リポの中の git に入るファイル**への Edit・Write・NotebookEdit と、`git commit` を止め、worktree の作り方を 1 行で示します。Orca の会話とみなすのは、`ORCA_WORKTREE_ID` の path の `git rev-parse --git-common-dir` が対象のリポと同じで、対象の toplevel が id の path そのものか `/.claude/worktrees/` の下にあるときです（Orca の worktree の中に `isolation: 'worktree'` の subagent が作る入れ子の worktree も通ります）。macOS で大文字小文字だけが違う path は同じ場所として扱います（`-ef`）。**serena などの MCP の書き込みの道具と、Bash でのファイルの書き換えは止めません。** **読み取り・リポの外（`~/.claude` の記憶の置き場など）・git に入らない場所（`.tmp/` など）への書き込み・`git switch`・`git checkout` は止めません。** 並行の会話が同じ作業ツリーを触る事故を編集の時点で止めるための、`rules/_meta.md` 条 5 の唯一の例外です。`block` を外せば例外も消えます
- `notify: orca`: 担当の会話が終わったとき・止まったとき・ユーザーに決めてもらうことができたときに、`hirai-notify` でコーディネーターへ知らせます。Orca が立ち上げた担当は `worker_done`・`question`（Dispatch の id は、Orca が担当の最初に差し込む前置きの文から `--dispatch-id` で渡す。Orca は task の id の無い `worker_done` を断るので、`--task-id`〔前置きの文の Task の id〕か、無ければ Dispatch の id から `orca orchestration worker-show` で引いて添え〔15 秒まで〕、引けなければ足りないものを stderr に出して**送らずに exit 1**）、立ち上げられていない会話は依頼文で渡された宛先へ `status`・`question`（`bin/hirai-notify`）。宛先の決め方は上が先で、`--dispatch-id` ＞ `--to` ＞ 環境変数 `HIRAI_DISPATCH_ID` ＞ `HIRAI_COORDINATOR` ＞ 導入先の `.claude/state/coordinator`（1 行 `run:<id>`。担当が依頼文で宛先を渡されたら最初に書く。**更新から 24 時間を過ぎたら使わず、担当が終わるとき（`done`）に消えます**）＞ どれも無く `ORCA_TERMINAL_HANDLE` があれば宛先を省いて送ります。**担当は、終わる前に報告の頭へ worktree の残りの作業（なし／あり: 内容）を書きます**（`scripts/orca-context.sh` が開始時に出す知らせ方の 1 行）。`hirai-notify done` は、今いる worktree の残りを自分で数えて本文に足します（未コミット 0・未 push 0 なら「worktree の残り: なし」、そうでなければ「worktree の残り: 未コミット N 件・未 push M 件」。未 push は origin のどの branch にも無い commit の数で、upstream の有無によらない。git でない場所では足しません）
- `notify: orca` のときは、担当の会話が**権限の確認の画面で止まったとき**（Notification の `permission_prompt`。約 6 秒待っても答えが無いとき）と、auto mode の分類器が操作を止めたとき（`PermissionDenied`）にも、`hooks/notify-attention.sh` が `hirai-notify waiting <要約>`（宛先〔`HIRAI_COORDINATOR`・控え〕へ送るときは `--type question`。Orca は、動いている Dispatch の無い差出人の `escalation` を断って `status` に変えるため。宛先を省くときと Dispatch の id を渡すときは `--type escalation` で、宛先を省くと Orca が差出人の端末の Dispatch から引きます。件名は「権限の確認で止まっています」「分類器が止めました」、本文は `<リポの root>｜<message か tool_name と reason の要約>`）を送ります。ユーザーが画面を見に行くまで止まりに気付けない事故（2026-11-23 に 2 回）への手当てです。**判断は変えません**（何も出力せず exit 0）。送れなくても操作の判断は変えず、stderr に 1 行だけ出します。**Orca が応答しないと、1 回につき最長 30 秒待ちます**（hook の制限の 30 秒を超えると何も出さずに打ち切られます。送れなかったときは 1 分の控えを書かないので、次の 1 回も同じだけ待ちえます）。同じ会話から 1 分に 2 通以上は送りません。秘密を含みうる `tool_input` の中身は送りません。送るのは道具の名前（`tool_name`）と Bash の**先頭のコマンド名だけ**で、`VAR=値 cmd` は `VAR=…` に伏せ、`VAR=…`・`(VAR=…)`・`$(…)`・括弧で始まる形では代入とコマンド置換の中身を読まず、コマンド名が決められなければ道具の名前だけです。`reason` は 80 字までで、値らしい並びは伏せます
- `notify: orca` のときは、担当の会話が **API エラーで手番を終えたとき**（`StopFailure`。`error` は `rate_limit`・`authentication_failed`・`server_error`・`unknown` など）にも、`hooks/notify-attention.sh` が `hirai-notify waiting`（種類は上と同じ。件名は「API エラーで止まりました（<error>）」、本文は `<リポの root>｜<last_assistant_message の先頭 80 字>`）を送ります。判断は変えず、1 分に 2 通以上は送りません。「Request timed out」で必ず `StopFailure` が起きるかは公式の文書に無いので、取りこぼしは次の `hirai-watch` が拾います
- **進みの表は 2 つのかたまり**（4.4.0）: 「サマリー」（全体の進み・残りの内訳・セクションごとの次のタスク・あなたの番）と「作業中の詳細」（自分の担当〔セクションが小見出し〕・ほかの開発者〔人の名前が小見出し〕・人ごと・担当の居ないもの）。かたまりの間は空行 2 つ、どの行も幅 120 桁以内。`hirai-task load` は両方、`--summary` はサマリーだけ、`--detail` は詳細だけ（`--cached`・`--changed`・`--json` と組み合わせられる）。会話の最初はサマリーだけ（詳細は `hirai-task load --detail` と 1 行で案内）、振り出し・完了のあとの hook は詳細だけ（頭に全体のサマリー〔wave の表を含む〕）を出す
- **進みの表を会話の始まりに入れる**（TKM-R9）: 親（立てたコーディネーター）がいない会話で、tasks が `github-project` のリポでは、会話の始まり・`/clear`・圧縮のあと（SessionStart の startup・resume・clear・compact）に `hirai-task load --cached` の表を丸ごと `additionalContext` で入れます（GitHub は叩かない・控えの古さを 1 行添える・控えが無ければ 1 行だけ・load は 10 秒で切る）。担当の会話・台帳のリポ・hirai-task が無いときは何も足さず、開始時の今の行も変わりません。止めるのは settings.json の env `TKM_HARNESS_LOAD_ON_START=off`。親の有無は `hirai-task is-coordinator`（`--role` で coordinator・worker・unknown を 1 語）が、上書き `TKM_HARNESS_ROLE=coordinator|worker` > `HC_NOTIFY=off` > Orca が無い（親なし）> `orca orchestration worker-list` に端末（`ORCA_TERMINAL_HANDLE`）が載っているか（載っていれば親がいる担当）の順で決めます（判定の結果は端末ごとに 10 分控える。Orca があって 2 秒で引けないときは「判定できない」で、表は入れず `hirai-notify` は今までどおり送る）。`hirai-notify` は、親がいない会話（coordinator）では送りません。担当は `hirai-notify note '<いまやっていること>'` で、作業ツリーの Orca の comment（進みの表の「いまやっていること」）を書けます（60 字・空で消す・`done` を送れたら「完了報告済み」）。`worker-start` 以外で立てた担当は `TKM_HARNESS_ROLE=worker` を付けます
- **コーディネーターの見回り（`hirai-watch`）**: PC のスリープや API の時間切れで担当の会話が応答の途中で止まると、知らせる側も止まっていることがあります。コーディネーターは `hirai-watch [--minutes N] [--wait-hours N] [--orca] [<worktree の path> ...]`（`bin/`）で、各 worktree の会話の記録（`~/.claude/projects/<cwd の / と . を - に置き換えた名前>/*.jsonl` の最新 1 本）を読み、止まりと待ちを 1 行ずつ出します。止まりは 2 つ: (a) 最後の会話の行が API エラーの assistant（`isApiErrorMessage: true`）かその直後の `turn_duration`、(b) 最後の行が `api-request` のまま、または最後の会話の行が user（tool_result を含む）のままで、記録の更新が N 分（既定 15）より前。待ちは 1 つ: 最後の会話の行が `stop_reason: end_turn` の assistant（または直後の `turn_duration`）で、記録の更新が `--wait-hours N`（既定 4）より前で、最後の手番に「`orca orchestration send` の `--type question`」「`hirai-notify question`・`waiting`」の Bash の呼び出しがあるか、最後の assistant の本文に「承認」があるとき、「`<path>: 待ち（N 時間）`」を出します（本文は出しません）。人の返事を待っている会話なので、止まりには数えません。止まりが 1 件でもあれば exit 1、待ちだけなら exit 3、どちらも無ければ何も出さず exit 0。`--orca` は `orca worktree list --json` から、今のリポ（`git remote get-url origin`）と同じ `projectId` の worktree を全部見ます（`orca` が無ければ exit 2 と理由）。記録の dir が無い worktree は「記録が無い」と出すだけで止まりに数えません。回し方の例: Monitor や定期の起き上がりで 10 分ごとに `hirai-watch --orca --minutes 15` を回し、exit 1 のときだけ出力を見て、止まった担当の端末に「続けて」を送る（`orca terminal send`）。**待ち（exit 3）には「続けて」を送りません。問いの中身（`orca orchestration check`・承認の文）を見て、答えるか、人に回します。** 出すのは API エラーの文の先頭 80 字だけで、本文は出しません
- **worktree の片付け（`hirai-worktrees list [--orca] [--json]`）**: 今のリポの worktree を 1 行ずつ、`消してよい` か `残す` かを理由つきで出します。**消す操作は持ちません**（`git worktree remove` を呼びません。消すのは人です）。`消してよい` は次の 8 つが**全部**そろった worktree だけで、1 つでも欠ける・読めないときは理由つきで `残す` です。(1) 作業がない（`git status --porcelain` が空。`GIT_OPTIONAL_LOCKS=0` で打ち、ほかの会話の index を触りません）。(2) 動いているプロセスが無い（その worktree か下を cwd に持つプロセスが 0。`lsof` を 1 回だけ打って全 worktree に使い、無ければ `/proc/*/cwd`。どちらも読めなければ「プロセス 未確認」。この道具自身とその親は数えません）。(3) 動いている端末が無い（`orca terminal list --json`。`worktreePath` が空なら `worktreeId` の `::` の後ろを使い、どちらも無い端末・`truncated: true` があれば「端末 未確認」。**入れ子の worktree は、祖先の worktree に端末かプロセスがあれば `残す（外側の worktree が使用中）`**）。(4) locked・prunable・bare・本体の checkout・今いる worktree ではない（打った会話の親プロセスの cwd がある worktree も「今いる worktree」で、対象外）。(5) その path の下にほかの worktree が無い（`git worktree list` の全行で見る。locked・detached・prunable の入れ子も数え、あれば `残す（入れ子の worktree がある: …）`）。(6) branch がある（detached は `残す`）。(7) 取り込み済み（先頭が既定の branch〈`origin/HEAD`〉の祖先、`git cherry` がすべて `-`、または HEAD の commit を head に持つ PR が MERGED）。(8) 中身が origin にある（upstream があり `git rev-list @{u}..` が 0 件、または HEAD の commit を head に持つ PR が MERGED。PR は `gh api repos/{owner}/{repo}/commits/<HEAD>/pulls` の行のうち `merged_at` があり `head.sha` が HEAD と同じものを見る。Orca の branch 名は PR の head と違うので名前では引きません）。upstream が無く PR も確かめられないときは `残す（upstream が無い）`。upstream が既定の branch（`origin/HEAD` の指す ref）そのものの worktree（`git worktree add -b x ../x origin/main` の作りたて）も、upstream が無いのと同じ扱いで、PR が MERGED のときだけ通します。中身が既定の branch に入っているだけでは通しません（作りたての worktree が入るため）。`gh` が無い・失敗したときは、PR で決める条件を通さず、理由に「gh 未確認」と書きます。
  - 作り直せない無視ファイル: `git status --porcelain --ignored` の `!!` の行から、作り直せる dir（`node_modules`・`dist`・`build`・`out`・`.next`・`.turbo`・`.cache`・`coverage`・`__pycache__`・`.venv`・`.pytest_cache`・`playwright-report`・`test-results`・`*.tsbuildinfo`・`.eslintcache`・`.DS_Store`）を除いた残りのファイル数を、先頭の dir ごとに数えます（上限 1,000 で止めて「1000 件以上」）。1 件以上あれば、行は「消してよい  <path>  [branch]  作業なし・…／退避が要る: .tmp 12 件・…／持ち主の会話: 未確認」の形で出て（verdict は `消してよい` のまま。`--json` は `evacuate` の配列）、消す前に持ち主が退避します。
  - 「消してよい」の行には必ず「持ち主の会話: 未確認（コーディネーターが確かめる）」が付きます。道具は会話の持ち主を知りません。コーディネーターが持ち主に聞いてから消します。
  - 一覧の末尾に「消し方: `git worktree remove <path>`（branch は残る）。`orca worktree rm` は merge 済みの手元の branch も消そうとするので、残したいときは使わない」の 1 行が出ます。
  - `local-ci.sh` の `lci-*` と Workflow の `.claude/worktrees` の `agent-*`・`wf_*` も一覧に出ます（外しません）。使用中の判定（(2)(3)(5)）に当たれば `残す` です。
  - exit code は 0（一覧が出た）・2（git のリポでない・使い方の誤り。`--orca` で `orca` が無いときも 2）。`hirai-task after-merge` の出力の末尾と、`hirai-notify done` の本文の末尾に、1 本以上あるときだけ「消してよい worktree: N 本（うち退避が要る M 本。`hirai-worktrees list` で見る）」の 1 行を足します（0 本なら出しません）。`hirai-notify done` の 1 行は `hirai-worktrees list --json` を打つので、GitHub の PR の確かめ（`gh`）と最大 15 秒の待ちが増えます。15 秒を超えたときは「消してよい worktree: 数えられなかった（`hirai-worktrees list` で見る）」と出します。`hirai-notify done` が数える未コミットから `.tmp/`・`.claude/state/` の行は除きます
- **`worktree: block` の限界（止める範囲を広げません。`_meta.md` 条 5 は止めすぎを避ける）**:
  - `cd <別のリポ> && git commit` は `cd` を追わず、**会話の cwd のリポ**で判定します。別のリポの作業も、そのリポの Orca の作業ツリーで行ってください（`orca worktree create --repo path:<登録の path> --name <名前>`。登録の path は `orca repo list`。拒否の文言と会話の始まりにも同じ 1 文を出します）
  - `git -C` の引数に変数やコマンド置換（`$DIR`・`$(...)`）を含む形は、値を解決できないので**通します**
  - **読み切れないコマンドは、止める側に倒さず通します**（`_meta.md` 条 5 の例外は編集と commit だけ）。通る例: 二重引用符の中のバッククォートの `git commit`（`echo "`git commit -m x`"`）、`bash -c $'git commit -m x'`、`git -C "$DIR" commit`（`-C` の先が変数）、`$GIT commit`（コマンド名が変数）、heredoc や pipe で bash に渡す `git commit`（`bash <<'EOF'`）、別の道具（スクリプト）が中で打つ `git commit`。`eval "git commit …"`・`bash -c 'git commit …'`・`$(…)` の中の `git commit` は中身を調べて止めます
  - **見張り（`worktree-guard.sh`）の制限は 30 秒**です（`hooks/hooks.json` の `timeout`。Claude Code の既定は 600 秒）。超えると Claude Code が hook を打ち切って出力を捨て、**打ち切られた操作は通ります**（`PreToolUse` の時間切れは止めません。[hooks の「Timeouts」](https://code.claude.com/docs/en/hooks#timeouts)）。普段は 0.1 秒ほどで終わりますが、負荷の平均が 269（16 コア）の機械で 6.3 秒かかり、3.0.0 の 5 秒では Write が止まらずに通りました（2026-11-24）。**環境変数 `HC_WORKTREE`・`TKM_HARNESS_WORKTREE`・ホームと対象の dir とその祖先の `settings.json`・`settings.local.json`・`mode.yml` のどこにも `block` の字が無ければ、`python3` も `git` もコマンドの読み取り（`awk`）も呼ばずに抜けます**（`git -C`・`--git-dir`・`--work-tree` のあるコマンドだけは、対象を知るために読み取ってから、`git` の前に抜けます。`core.worktree` でよその dir を作業ツリーにしたリポと、submodule の git dir〔`.git/modules/<名>`〕の中からの操作では、その先の `mode.yml` を見ません）。会話の開始の 1 行（`session-start.sh`）の制限も 30 秒です。時間切れを止める側に倒す形（`onFailure: "block"`・Claude Code 2.1.295 以上）は入れていません
  - 二重引用符の中に別々の commit を入れた `"$( )"` が約 2,500 個を超えると、読むのに 30 秒を超えることがあります（16 コア・負荷の平均 9〜20 の機械の実測で 1,000 個 7〜12 秒・2,500 個 20 秒。引用符の外の `$( )` は 1,000 個でも 0.1 秒）。二重引用符の中で、算術として閉じない `$((` を入れ子にした形も同じです（22 段で 9 秒。1 段ごとに約 2 倍になり、24 段で 30 秒を超えます）。超えたら上のとおり止まりません
  - 外側のリポの `.tmp/` と `.claude/state/` の下は、その写し自身の settings が `worktree: block` でも止めません（そこに作った別の clone・worktree の編集と commit は、その clone の toplevel が対象です）

### PR の本文と画面のキャプチャ

PR の本文の型は、導入先に PR の雛形か本文を見る検査があれば、そちらが先です。雛形も検査も無いときだけ、4 種別（見える変更 / 見えない変更 / 設計・決定の文書 / release）の型で書きます。頭の 4 行（種別・利用者への影響・決めてほしいこと・task）のすぐ下に「何のため・どう解決するか」（困っていること・目的・どう解決するか・採らなかった案。前 → 後の mermaid の図 1 枚）を置き、何が変わるか → 基本設計の全体像のどこが変わるか（図とリンクだけ）→ 壊れうる所と戻し方 → テスト、と抽象から具体の順に書きます。雛形は `templates/pull_request_template.md` で、`/tkm-harness:init` が導入先の `.github/pull_request_template.md` に**無ければ**置きます（あれば触りません）。背景と各節の書き方は `docs/rules-reference/git-and-pr.md` の §9、規範は `rules/code.md` の「PR」の節です。画面を変えた PR は前後のキャプチャを、画面が変わる設計の PR はこれからの見た目の絵を、`hirai-pr-asset <PR 番号> <png ...>` で branch `pr-assets` に置き、出た Markdown の 1 行を「何が変わるか」に貼ります（作業ツリーの branch は動かしません。押し先は git の remote から引き、読めない・GitHub の owner/repo を読めないと、押さずに exit 1。URL の中の認証情報は、貼る 1 行にも失敗の文にも出しません）。

## やること管理（GitHub Project）・コンソール・スマートフォン

この節は**`TKM_HARNESS_TASKS=github-project` のリポだけ**の話です。やることを GitHub の issue と Project（wave → feature → task、Status 8 値）で持ち、読み書きは `hirai-task` が行います（プラグインの `bin/` が Bash の PATH に入ります）。台帳の形（`TKM_HARNESS_TASKS=ledger`）のリポは読まなくて構いません。

### 新しいプロジェクトで立ち上げる（`/tkm-harness:project-setup`、v2.7.0）

`/tkm-harness:init` のあとに `/tkm-harness:project-setup` と入力します。

1. まず**計画だけ**を見せます（何を作るか・何がすでにあるか）。GitHub に Project を作る外向きの操作なので、ここで承認をお願いします
2. 承認すると、Project の作成・リポへの紐づけ・項目（Status 8 値・種別・着手順・ひとこと・推奨）・ビュー 8 枚までを自動で行います。組織にテンプレートの Project があれば `--from-template <owner>/<番号>` で複製して作ります（ビュー・項目・auto-add 以外の自動化を引き継ぎます）
3. 組込の自動化の設定と、全体ビューの階層表示・wave の並びは GitHub の API では設定できないので、**何を・どこで（URL）・どの値で**の表で案内します。作った直後の Project は組込の 11 本が**全部 On**です。次のとおりにします（Project がすでにあるときは、いまの On/Off を読んで食い違う分を出します）

   | | 自動化 |
   |---|---|
   | **On にする 5 本** | Item added to project（issue だけ・Set Status = 承認待ち）／ Pull request linked to issue（Set Status = レビュー中）／ Item closed（issue だけ・Set Status = 完了）／ Auto-add to project（フィルタ `is:pr`）／ Auto-add sub-issues to project |
   | **Off にする 6 本** | Pull request merged ／ Auto-close issue ／ Item reopened ／ Code changes requested ／ Code review approved ／ Auto-archive items（理由は `docs/rules-reference/project-setup.md` の 3 章。完了は Item closed が付ける・Status だけの変更で issue を閉じない・着手可へ動かすのは人か TL の会話の承認・レビューの出来事で Status を動かさない・アーカイブすると閉じた行が進みの数から消える） |

   On/Off は API で読めますが、Set Status とフィルタの値は読めないので、On の 5 本の設定値は画面で目で確かめます
4. 最後に `hirai-task ready` が動くことを確かめます

紐づけは本物の owner と `owner/name` で行います（4.4.0 までは個人のリポで `--owner @me --repo <name>` と渡し、`Could not resolve to a Repository with the name '@me/<repo>'` で落ちました。4.5.0 で直しました）。

すでに Project が紐づいているリポでは作り直さず、足りない項目・選択肢だけを足します。手順の本体は `docs/rules-reference/project-setup.md` です。`gh` の token に `project` の権限が要ります（無ければ `gh auth refresh -s project` を案内します）。

### GitHub Project で使うリポの導入（`/tkm-harness:onboard`、v4.5.0）

新しく使うリポ・2.x（`hirai-lite-v2`）から移るリポは、`/tkm-harness:onboard` と入力します。**いまの状態を調べて 13 項目を 済 / 残り で表にし**、残りを上から 1 つずつ進めます（何度打ってもよく、済は飛ばします）。外向きの操作（Project を作る・設定を書く・commit する）の前は承認カードで承認を取ります。

| # | 項目 | 中身 |
|---|---|---|
| 1 | 範囲 | Orca の worktree で並行に進めるなら `project`（`enabledPlugins` を commit でき、worktree も同じ設定で読み込む。`local` は入れたフォルダだけ） |
| 2 | 2.x からの移行 | `/tkm-harness:update` の手順 1 に従う（install → disable → 開き直して版を確かめる）。uninstall は最後 |
| 3 | 写しの同期 | `/tkm-harness:update`（`statusline.sh`・`tasks-path.sh`。2.x の控えの形が `none` だったときは `TKM_HARNESS_TASKS` が自動では書かれない） |
| 4 | env | `TKM_HARNESS_TASKS=github-project`・`TKM_HARNESS_NOTIFY=orca`・`TKM_HARNESS_PROJECT=<番号>` |
| 5 | Project | `/tkm-harness:project-setup` |
| 6 | 自動化 | 画面で On 5 本・Off 6 本（上の表）。`hirai-task onboarding --refresh` が On/Off を読んで確かめる |
| 7 | 階層表示 | 全体ビューの Hierarchy を On（画面でだけ。済んだら `hirai-task onboarding --confirm hierarchy`） |
| 8 | 画面下の表示 | statusLine は 1 つしか使われず、プロジェクトの設定がユーザーの設定を隠す（下の「statusline について」） |
| 9 | `worktree: block` | **最後**に書く（書くと本体の checkout では commit できなくなる。書く Bash と commit は同じ Bash 呼び出しで打つ） |
| 10 | 2.x の uninstall | このリポの 2.x の行の `projectPath` ごとに `claude plugin uninstall hirai-lite-v2@hirai-lite --scope <範囲> --keep-data`（サブディレクトリの行も 1 本ずつ）。別のリポの行には触れない。消えた場所の行は対象外（掃除は任意） |
| 11 | `.gitignore` | [.gitignore に足す行](#gitignore-に足す行)がすべてあり、追跡されていない（残っていれば手順 8 の commit の前に済ませる） |
| 12 | Orca を実際に使えるか（v4.5.3） | `scripts/orca-onboard.sh`（読むだけ）。下の「Orca を実際に使えるかの確かめ」 |
| 13 | 見張り（v4.5.3） | `scripts/plugin-check-sync.sh`。下の「プラグインが入っていない人への見張り」 |

導入に残りがあるリポでは、画面下の 2 行目に `導入 残り 2: 自動化・階層表示 → /tkm-harness:onboard` が出ます（控えを読むだけで gh は呼びません。残りが無ければ出ません。`HC_STATUSLINE_NOTICE=off` で止まります）。控えは `hirai-task ready`（24 時間に 1 回まで）・`setup --apply`・`onboarding` が書きます。**4.4.0 までに導入して階層表示を On にしているリポも、機械ごとに 1 回 `hirai-task onboarding --confirm hierarchy` を打つまで「階層表示」が残ります**（階層表示は API で読めないため）。

#### あとから入る人・版・block のリポ（v4.5.3）

`scripts/onboard-state.sh`（読むだけ）が手順 0 で次を出します。

- **版**: このリポに効く行の版と、入手先の手元の版を比べます。古ければ `版 古い 4.4.0 → 4.5.1` と更新の打ち方を出し、項目 1 は残りになります。画面下の「更新あり」も、通信の控え（24 時間は取り直さない）に加えて入手先の手元の版を見ます（4.5.3 以降を入れている行で効きます）
- **導入済みのリポ**（git の `.claude/settings.json` に `enabledPlugins` の tkm-harness・`TKM_HARNESS_TASKS`・`TKM_HARNESS_PROJECT`）: 「導入を受け持つ人か」を 1 回聞きます。受け持たない人には書き込みと commit を提案しません
- **`worktree: block`** のリポで Orca の作業ツリーでない会話: リポのファイルを書き換える手順を始めません。このリポは全員が Orca の作業ツリーで作業します（人ごとに止めを外す道はありません）。Orca が無ければ、入れて `orca worktree create --name <名前>` で作ります
- **写し**: 「無い」と「違う」を分けます。tkm の写しでないもの（自分で作った `~/.claude/statusline.sh` など）は、判定にも `/update` の入れ替えにも入れません

プラグインが無い・壊れている機械では、リポの `statusline.sh` の 2 行目が入れる 2 行に替わります（配布元の名前は見張りの写しから取り、無ければ `<配布元>`）。

#### 版を上げたあとの手元の控え（v4.5.3）

| 手元に残るもの | 版を上げたあと |
|---|---|
| 進みの表の控え（`<git の共通 dir>/hirai-task/`） | 同じ Project なら設定の違い（番号の有無）を問わず読む。読めない形は、コーディネーターの会話の始まりが背景で取り直す（`hirai-task load-repair`。同じ指定では 1 時間に 1 回まで） |
| 役割・前回の表の控え | そのまま読む（役割の控えは期限で取り直す。割り振りと順番は GitHub の Assignees と着手順で、手元の控えは無い） |
| 自動化・階層表示の控え | 読めなければ「まだ調べていない」として取り直す（階層表示は機械ごとに `--confirm hierarchy`） |
| 画面下の「更新あり」の印 | 次の会話の始まりに作り直すか消す |
| `.claude/` の写し（`statusline.sh`・`tasks-path.sh`・`context-usage.sh`・見張り） | 自動では替わらない。違えば会話の始まりに 1 行（`/tkm-harness:update`） |
| `.claude/mode.yml` だけにある設定 | 会話の始まりに移し方の 1 行（今までどおり） |

#### Orca を実際に使えるかの確かめ（項目 12、v4.5.3）

`notify: orca` か `worktree: warn`・`block` のリポだけが対象です（ほかは「対象外」）。何も書かず、作らず、消しません。

1. `orca` の CLI が在るか
2. `orca worktree list --json` が 5 秒以内に成功し、Orca の形の応答が返るか（返らなければ app が動いていない・つながっていない）。本体の checkout が一覧に無ければ「このリポが Orca に登録されていない」
3. いまの会話が Orca の作業ツリーか（`worktree-guard.sh` と同じ関数。本体の checkout は「コーディネーター用」で、残りにしない）
4. このリポの作業ツリーのうち、Orca の一覧に無いものの数と path。`worktree: block` では、その作業ツリーの会話は編集と commit が止まります。**消しません**（中身は `hirai-worktrees list`）。使い捨ての写し（`.tmp/`・`.claude/state/` の下）と、Orca の作業ツリーが作った入れ子は数えません
5. `notify: orca` のリポでは `hirai-notify --help` が打てるか

手で打つ確かめは `bash <プラグイン>/scripts/orca-onboard.sh`、道具の自己検査は `--selftest` です。

#### プラグインが入っていない人への見張り（項目 13、v4.5.3）

プラグインは、リポの設定に「有効」と書いて commit しても各自の機械には入りません。入っていなくても画面に何も出ず、`/tkm-harness:onboard` も打てません。そこで、**リポの側**に小さい script を置きます。`/tkm-harness:onboard`（と `init`・`update`）が、承認を取ってから `.claude/hooks/tkm-harness-check.sh` を写し、`.claude/settings.json` の SessionStart に登録します。commit して既定の branch に入れると、ほかの人に届きます。

| 状態 | 会話の始まりに AI の context へ足すもの |
|---|---|
| このリポ向け（か user の範囲）に `tkm-harness` が入っている | 何も足さない（版が古くても） |
| 入っていない | 入れる 1 行（`claude plugin install tkm-harness --marketplace <配布元> --scope project`。本体の checkout で打つ）と「開き直す」 |
| 前身（`hirai-lite`・`hirai-lite-v2`）だけが入っている | 上に加えて「tkm-harness を入れる → 開き直す → 前身を外す」の順（前身を先に外さない） |
| 入っておらず、`worktree: warn`・`block` で、Orca の作業ツリーでない会話 | 上に加えて「編集と commit は Orca の作業ツリーで」と `orca worktree create --name <名前>` |
| python3 が無い・`installed_plugins.json` の形が読めない | 何も足さない |

何も止めません。出すのは AI への context なので、AI が最初の返事で伝えます。配布元の名前は、写すときに `known_marketplaces.json` から埋めます（ローカルのフォルダから入れた人は `--source <owner/repo>`）。認証情報の入った URL は受けません。写しが `.gitignore` で無視されるリポには何も書きません。`worktree: block` のリポでは、Orca の作業ツリーの会話で置いて commit します。写しは手で直さないでください（次の同期で置き換わります）。

**分かっている限り（既知の制限）**

- `local` の範囲でこのリポに入れた行も「入っている」と数えます。`local` は入れたフォルダだけに効くので、自分で切った作業ツリーではプラグインが読み込まれなくても、見張りは黙ります（`project` で入れると避けられます）
- `enabledPlugins` で無効にしている場合は見分けません
- 見張りは `~/.claude/mode.yml` の `worktree:` は読みません
- 写しの改行が CRLF に変わると動きません（Windows の `autocrlf` で起きるかは未確認）
- Orca のリポごとの設定で「外で切った作業ツリーも一覧に出す」にしていると、項目 12 の 4 は、その作業ツリーを「Orca の外」と数えません
- `Orca: 使える` と項目 12 の 1 は `orca` という名前のコマンドが在るかを見ます。Linux には同じ名前の画面読み上げの道具があります（項目 12 の 2 は、その場合は残りになります）

### 全体像と、どこで何件止まっているか（`/tkm-harness:board`、v2.7.0）

`/tkm-harness:board` と入力するか、「どこで何件止まっている?」と頼むと、GitHub Project から次をまとめて出します（「進捗を見せて」は全体の %・担当ごとの順番と進捗率の表で、`hirai-task load` が出します）（読むだけで、GitHub には書き込みません）。

- **止まっているものの件数**: 承認待ち・判断待ち（裁定）・依存待ち・保留・レビュー中・着手可なのに着手できない（理由ごと）・人の作業（`[User]`）
- **あなたの番**: 人が動かすもの（承認待ちの feature・判断待ち・`[User]`・レビュー中の PR）
- wave ごと × Status の件数

会話には短い表で出し、詳しい版は HTML（wave の依存図・wave ごとの feature 表・止まっている task の表）に書き出してパスを出します。ターミナルでは `hirai-task board --text` で wave → feature → task の木も見られます。着手できるかの最終判断は `hirai-task ready` が正です（「着手できる」の数は `ready` と同じ判定で数えます）。HTML と取得の控えは git の管理ディレクトリの下（`.git/hirai-task/`）に置くので、作業ツリーは汚れません。控えは 10 分使い、そのあいだは GitHub に問い合わせません（今すぐ取り直すときは `/tkm-harness:board refresh`）。

### 承認・判断・人の作業をカードで受ける（v2.8.0）

承認待ちの feature・判断待ち・人の作業（`[User]`・`[操作]`）には、issue の本文の先頭に**カード**を置きます（型は `docs/rules-reference/approval-template.md`）。1 行目に「決めること」と「推奨」があるので、案件を知らない人でも本文の頭だけで判断できます。

| 道具 | すること |
|---|---|
| `hirai-task card <番号>` | 本文のカードを読み、形（必要な行・順番・長さ）を確かめて会話の形で出す。問題があれば理由を並べる |
| `hirai-task card <番号> --sync` | 承認カードの「決めること」「推奨」を、ボードの項目「ひとこと」「推奨」に写す（項目が空のときだけ。承認しても今は作業が動かない feature は、その理由も添える）。項目が正で、本文のカードは資料（4.8.2。項目が入っていれば書かず、本文と違えば「本文のカードが項目と違う（項目が正。本文は資料）」と出す）。承認ビューで一覧を並べて選べる |
| `hirai-task card --lint` | カードの無い・形の崩れた承認待ち・判断待ち・人の作業と、本文のカードが項目「ひとこと」「推奨」と違う行を一覧にする（読むだけ。会話の最初に回す） |
| `/tkm-harness:board` | 「あなたの番」にカードの 1 行目（承認カードは項目「ひとこと」「推奨」。空なら「ひとこと未記入（card <n> --sync で本文から写せる）」）を出し、**承認しても作業が動かない feature**（中身が保留・判断待ちだけ、blocked by がある）に理由つきの印を付ける（子の task の無い feature は feature 自体を進めるので印を付けない） |

feature を起こすと（`hirai-task new --kind feature`・`new --from-table`）、本文の先頭に承認カードの雛形が入ります。設計メモから埋められる行は埋め、推奨は空けておきます（推奨は AI が案件を読んで書きます。承認する人が書くものではありません）。本文のカードが雛形でなければ、起票のときに決めること・推奨を項目「ひとこと」「推奨」にも書きます（`[操作]` も同じ）。`hirai-task setup` は項目「ひとこと」「推奨」と、ビュー「人の作業」「人の操作」を足し、承認ビューを「承認待ちの feature だけ」に絞ります。

### スマートフォンから進捗を見て、指示する（v2.7.0）

| やりたいこと | やり方 | 前提 |
|---|---|---|
| 進捗を聞く・指示する | Claude アプリの **Code** から、手元で動いているセッションを開き、「進捗を見せて」と送る（`hirai-task load` の表が返る）。止まっている所の短い表は「どこで何件止まっている?」。そのまま「#123 に着手して」と指示できます | 手元の PC で Claude Code が動いていること（[Remote Control](https://code.claude.com/docs/en/remote-control)）。`/config` の **Enable Remote Control for all sessions** をオンにすると毎回自動でつながります。アプリは Claude Code で `/mobile` と打つと QR が出ます |
| 確認や質問にスマホで答える | 許可の確認・質問が来たら通知が届くので、アプリで答える | `/config` の **Push when actions required** をオン |
| PC を閉じていても進捗を見る | 進捗用の issue を 1 本作ってピン留めし、`hirai-task board --publish <その issue の番号>` で本文に要約を書いておく。GitHub アプリでいつでも読めます。Project のビュー（承認・裁定・止まっているもの）も GitHub アプリで開けます | `--publish` だけは GitHub に書き込みます（目印の間だけを置き換え、ほかの本文は変えません） |
| 着手を承認する・裁定する | GitHub アプリで feature の Status を「着手可」に動かす。判断待ちの issue にはコメントで答える | コメントは次の会話の最初に `hirai-task comments` が拾います |

- Remote Control は claude.ai のログインが要ります（API キーや Bedrock・Vertex では使えません）。実行とファイルは手元の PC のままです
- アプリから打ったスラッシュコマンドが通るかは確かめていません。「どこで何件止まっている?」のように文で頼めば、Claude が `/tkm-harness:board` を呼びます（「進捗を見せて」は `hirai-task load`）

## hirai-lite から移る

プラグイン名が `hirai-lite`（3.x）・`hirai-project-method`（1.x）から `tkm-harness`（4.0.0）に変わり、2 つのプラグインが 1 つになりました（GitHub Project のタスク管理は tkm-harness の中の「タスク管理の機能」です）。**入れている範囲（`--scope`）は、いま入れている範囲と同じにして**、端末で次の 4 行を順に打ちます。install・uninstall は、いまの行の `projectPath` と同じ場所（worktree ではなく本体の checkout）で打ちます。

```
claude plugin marketplace add thirai-classlab/tkm-harness
claude plugin install tkm-harness@tkm-harness --scope <範囲>
claude plugin uninstall hirai-project-method@hirai-lite --scope <範囲> --keep-data
claude plugin uninstall hirai-lite@hirai-lite --scope <範囲> --keep-data
```

- **command の名前が変わります。** `/hirai-lite:init` は `/tkm-harness:init`、`/hirai-project-method:board` は `/tkm-harness:board` のように、先頭が `/tkm-harness:` になります（`/hirai-lite:` は使えなくなります）。
- **`.claude/mode.yml` の項目は `.claude/settings.json` の `env` へ移ります。** 4.0.0 で `tasks`・`worktree`・`notify`（`TKM_HARNESS_TASKS`・`TKM_HARNESS_WORKTREE`・`TKM_HARNESS_NOTIFY`）、4.1.0 で `auto_sync`・期限と本線・前夜の CI が `settings.json` へ、`mode` が各自の `settings.local.json` へ移ります。`/tkm-harness:update` が移し、移行の間は `mode.yml` も予備として読みます（上の「設定の置き場と効く順」）。環境変数の名前が `HIRAI_METHOD_*` だった版（4.0.0 より前の開発版）を使っていたリポは、`TKM_HARNESS_*` に書き換えます。
- **`--keep-data` を付ける**のは、件数の控え（`~/.claude/plugins/data/…`）を消さないためです。新しい控えは `tkm-harness-tkm-harness/` に作り直されるので、最初の会話では画面下の件数が出るまで 1 回待ちます。
- **2 つのプラグインを同じ範囲に入れていた場合も、4 行目まで打ちます**（`hirai-project-method` の uninstall は、`hirai-lite` の前に）。入れていなかった側の uninstall は「not installed」と出るだけで、害はありません。
- **旧 `hirai-lite-v2`（2.x）から移るとき**は、更新ではなく入れ替えです。順は上の 4 行ではなく `/tkm-harness:update` の手順 1（`hirai-lite-v2` を先に uninstall しない・控えを読ませてから外す）に従います。範囲の選び方から env・Project・画面の設定・uninstall までを順に案内するのが `/tkm-harness:onboard` です（上の「GitHub Project で使うリポの導入」）。
- **ほかの人と clone は、各自の clone で同じ 4 行を打ちます。** `enabledPlugins` を commit で配っているリポ（`.claude/settings.json`）は、`hirai-lite@hirai-lite`・`hirai-project-method@hirai-lite` を `tkm-harness@tkm-harness` に書き換えて commit します。commit は有効にするだけで入れません。入れる操作は人ごと・clone ごとに要ります。

### ターミナルから入れるとき、clone で落ちることがある

`claude plugin install` が `git@github.com:` で clone する環境では、SSH の鍵が無いと落ちることがあります（2.x の github source で起きた記録があります。`tkm-harness` はカタログと同じリポジトリの中を指す相対 path ですが、カタログの追加の clone で同じ形になる可能性があり、未検証です）。その実行だけ HTTPS に読み替えて打ちます。

```
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_0=git@github.com: claude plugin install tkm-harness --marketplace thirai-classlab/tkm-harness --scope local
```

## `/clear` と続きの再開

会話が長くなったら `/clear` と入力してリセットできます。**消えるのは会話の履歴だけ**です。`CLAUDE.md` と `.claude/rules/` に書いた決まりごとは、[新しい会話のはじめに読み込み直されます](https://code.claude.com/docs/en/memory.md)ので、消えません。ウィンドウを閉じて開き直しても結果は同じで、どちらでも構いません。

ただし**会話の中だけで伝えたことは消えます**。続きをやるなら、消す前に `/tkm-harness:state save` で今の状況を保存し、リセットしたあとに `/tkm-harness:state resume` と入力してください。

`/tkm-harness:state save` は、今の状況（`.claude/state/latest.md`。上書き）とは別に、**経緯の索引 `.claude/state/index.md` に 1 回分を足します**（4.6.0）。索引は本体の作業ツリーに 1 本だけ置き（4.7.1）、Orca の担当の作業ツリーで保存しても本体の 1 本に（見出しに作業ツリーの名前を付けて）足すので、作業ツリーを消しても残ります。履歴だけを残す台帳で、古い順・追記のみ、既存の行は書き換えません。1 回分は「したこと・決めたこと」「学び」「成果物（名前・置き場・状態）」で、1 行だけ読んで分かる文で書きます。`/tkm-harness:state resume` は前回の保存に加えて索引の末尾 3 回分を読み、再開の案内に「直近の経緯」を出します。それより前は本体の作業ツリーで `grep -n '<語>' .claude/state/index.md` と引けます（同じ失敗をしそう・経緯が分からない・前に決めたか分からないとき）。鍵の形（`ghp_`・`github_pat_`・`xox`・`AKIA`・`sk-` など）が混ざっていると、索引には 1 バイトも書かずに止まります。上書きの前の保存は、毎回 `.claude/state/<日時>.md` に残ります。

`/tkm-harness:state save` は、今の状況を保存したあとに **「次回以降も効くもの」を仕分けます**（v1.14.0）。会話で決まった判断や、詰まって学んだことを、`docs/` 側（背景・事故記録・技術判断）へは**そのまま追記**し、**ルールにあたるもの（`.claude/rules/` や `settings.json`）は必ず承認を取ってから** `/tkm-harness:add-rule` の 6 工程に通します。**次回に効くものが無ければ何も書かず、その旨を 1 行返します**（セッションのたびにルールが勝手に増えないように）。

**承認を求めるときは、承認カードで出します**（v2.8.0。それまでの「判断材料 5 項目」を置き換えました）。1 行目に**決めることと推奨**、続けて**目的（誰の何が良くなるか）/ 位置（全体のどこか）/ 承認すると / しないと / 注意**、最後に番号とリンク。7 行・400 字以内で、案件を知らない人でも 1 分で決められることを目指します。そのうえで、承認する・承認しない・修正して提案し直す、から選んでいただきます。

```
決めること: ログインの試行回数に上限を設けるか。推奨: 承認する
目的: 他人のパスワードを当て続ける攻撃を止め、利用者の口座を守る
位置: 公開前の「安全の仕上げ」の段。この段の残りは3件
承認すると: AIが3つの作業を順に進め、変更3本で出す。1本ずつ戻せる
しないと: 公開後、総当たりの攻撃を止める手段がない（推測。今は観測なし）
注意: 正しい利用者が5回間違えると15分待つ。問い合わせが増えるおそれ
詳しく: feature #7（作業 #31〜#33）／用語は「進め方の用語」
```

**カードのすぐ下には「判断の材料」を必ず付けます**（4.10.0）。なぜそうしたいのか（確かめた事実 → 困ること → だからこの案）・試したことと結果・できる方法・ほかの案と選ばなかった理由・増える費用（円/月。増えないなら 0 円）・影響・まだ分からないこと、の 7 行です。「できない」「外す」「止める」と言う前には、今の条件のまま実現する方法を調べて試し、それでも無理なら「いくら増やせばできるか」を出します。選択肢には、目的をそのまま満たす案を必ず 1 つ入れます。

「どれにするか」は**判断カード**（選択肢・推奨・期限）、人の手が要る作業は**人の作業カード**（やること・手順・終わったら）で頼みます。**同じ型を、頼むすべての場面で使います** — ルール追加、タスクの着手・完了、設計メモの承認、ルールの棚卸し、commit の分割と元に戻せない操作、費用や動きが変わる設定、参照されていないファイルの削除、既存の安全設定への差分の反映、GitHub Project の立ち上げ。型の本体は `docs/rules-reference/approval-template.md`（判断の材料の書き方・「できない」と言う前にすること・記入例 6 つ・悪い例→良い例つき）で、**常時読まれる場所にはカードの名前と 1 行目の形、判断の材料の項目、「できない」で終えない決まりだけ**を置いています。この型は **`/init` が導入先の `docs/rules-reference/` にも配置します**（進め方の用語集 `glossary.md` はタスク管理の機能 にあり、`/init` は配置しません）。すでに入っている環境では `/update` が、写しが古い型のままかを見分け、置き換えてよいかを承認カードで伺います（元の写しは `.bak` に残します）。

GitHub Project でやることを管理するリポでは、**着手の承認はボードの承認ビューで受けます**。feature の本文の先頭に承認カードを置き、項目「ひとこと」「推奨」に写すので、ボードの表で一覧を並べて選べます。承認ビューのこの 2 列は `/tkm-harness:project-setup`（`hirai-task setup`）が出します（今の列は消さず末尾に足します。v2.8.1。スマートフォンの GitHub アプリでこの列がどう見えるかは未確認です）。決めるのは本文のカード（7 行）を開いてからです。答え方は 4 つです — **承認する**: 状態を「着手可」に ／ **条件つきで承認する**: 「着手可」にして条件をコメント ／ **承認しない**: 「保留」にして理由をコメント ／ **直して出し直す**: 直してほしい点をコメント（AI が次の会話の最初に拾ってカードを直します）。PR では着手の承認を求めません（PR の取り込みは出来上がりの確認です）。TL が会話で着手を承認したときだけ、AI が `hirai-task set <n> Status 着手可 --approved "<出どころ>"` で、先に AI の印つきの「記録: 会話の承認で着手可にした（出どころ: …）」を issue に残してから「着手可」にします（TL の gh だけ・承認待ちからだけ。`hirai-task today` が直近 24 時間の分を出します。4.8.2）。

（`/clear` と「閉じて開き直す」が細かい点まで完全に同じかどうかは、公式ドキュメントに書かれていません。迷うときは閉じて開き直すほうが確実です。）

## 更新する（既定では自動で新しくなりません）

⚠️ **既定では、放っておいても新しくなりません。** 入れたときの中身がそのまま残り続けます。新しい版が出たら、下の手順で自分で入れ替えてください。自動にすることもできます（[更新を自動にする](#更新を自動にする既定は無効)）が、**このプラグインは自動処理と決まりごとを配るので、更新は動きの変更になります。** 黙って書き換わると「昨日と違う動きをする理由」を追えなくなるため、**既定は無効**にしてあります。

### 更新の合図

セッションを開いたとき、画面の最初のほうにこんな 1 行が出ることがあります。

```
[harness] 更新あり v0.3.0 → v0.9.0 (/tkm-harness:update で適用)
```

これが **更新してくださいの合図**です。比べる相手の版は、`known_marketplaces.json` の配布元 `tkm-harness` の source（github か git の github.com）から `https://raw.githubusercontent.com/<owner>/<repo>/main/VERSION` を組んで取ります（手元の dir の配布元・読めないときは通信せず、知らせも出ません。`HARNESS_UPDATE_URL` で上書きできます）。出たら下の 4 ステップを上から順にやります。合図が出ていなくても更新はできます（合図には時間差があります → [合図が出ないとき](#合図が出ないとき)）。

### 手順（上から順に）

| 順番 | 入力するもの | 何が起きるか |
|---|---|---|
| 1 | `/plugin marketplace update tkm-harness` | 配布元の一覧を取り直します。2 の前に打ちます（直前に取り直していないと、2 が古い一覧を見ることがあります） |
| 2 | 端末で `claude plugin update tkm-harness@tkm-harness --scope <入れた範囲>`（画面なら `/plugin` → Installed → Update now）| 本体を新しい版に入れ替えます。`/plugin update …` と打っても会話の中のコマンドとしては無く、`/plugin` のメニューが開くだけで更新されません |
| 3 | Claude Code を閉じて開き直す | ここで入れ替えが実際に効きます |
| 4 | `/tkm-harness:update` | プロジェクト側にコピーされているスクリプトを最新にし、旧版で `.claude/` に作った書類を `docs/` へ移し、`.gitignore` に[無い行](#gitignore-に足す行)を足します |

**4 を飛ばすと、画面下部の表示が古いままになります。**（auto_sync が `off` の導入先で 4.0.0 の写しのまま 4.1.0 に上げたときも、`/tkm-harness:config` で mode を変えたあと、画面下は `/tkm-harness:update` で写しを入れ替えるまで `mode.yml` の古い値を出します。4.0.0 の写しは `TKM_HARNESS_MODE` を読みません。） ステップ 1〜3 で新しくなるのはコマンド・自動処理・エージェント・外部ツール接続だけで、`/tkm-harness:init` のときにプロジェクトへ**コピーされた**ファイル（画面下部の表示スクリプトなど）は、その場に残った古いコピーのままだからです。

ステップ 4 が入れ替えるのは、あなたが編集する前提でない 3 本（`statusline.sh` / `tasks-path.sh` / `context-usage.sh`）だけです。手を入れていた場合は、元の内容を `.bak` という名前で残してから入れ替えます。**決まりごと（ルール）・安全設定・mode（進め方）の設定・やること（GitHub の issue と Project。台帳の形のリポでは list.md）には触りません。**

### 更新を自動にする（既定は無効）

ステップ 1〜3 と ステップ 4 は、それぞれ別々に自動にできます。**どちらも既定は無効**で、`/tkm-harness:config` の項目 7 で今の状態を確認・切り替えできます。片方だけ有効にしても構いません。

| 自動にできるもの | 切り替え方 | 誰がやるのか |
|---|---|---|
| **ステップ 1〜3**（本体の入れ替え） | `/plugin` → **Marketplaces** → `tkm-harness` → **Enable auto-update** | **Claude Code 本体の機能です。** このプラグインは何もしていません |
| **ステップ 4**（複製された 3 本） | `/tkm-harness:config` → 7 → 更新後の入れ替えを有効 | このプラグイン |

**ステップ 1〜3 の自動化は、Claude Code がもともと持っている仕組みです。** マーケットプレイス単位で切り替えるもので、`tkm-harness` のような第三者のマーケットプレイスは**既定で無効**です（Anthropic 公式のものは既定で有効）。有効にすると、Claude Code が対話の会話で最初の文を送ったあとの背景で（最大 10 分の遅延を挟んで）一覧と本体を新しくします（実測: 1.16.0 → 3.0.0 は約 4 分半後）。**動いているセッションはそのまま**で、`Plugin updated: tkm-harness · Run /reload-plugins to apply` の 1 行が出ます。反映は `/reload-plugins` か次に開いたときからです。配布元の `main` が古い中身に戻ったときは、同じ仕組みで下がります（実測: 3.0.0 → 1.16.0 は約 4 分後）。

```json
{
  "extraKnownMarketplaces": {
    "tkm-harness": {
      "source": { "source": "github", "repo": "thirai-classlab/tkm-harness" },
      "autoUpdate": true
    }
  }
}
```

**ステップ 4 の自動化がこのプラグインの受け持ちです。** 有効にすると、`.claude/settings.json` の `env` に `TKM_HARNESS_AUTO_SYNC=on` が書かれ、**プラグインの版が変わった回のセッション冒頭だけ**、複製された 3 本を配布版に揃えて 1 行報告します。

```
[harness] v1.13.0 に合わせてスクリプト 2 件を入れ替えました (元の内容は .bak に保存) — 反映は次回起動から
```

- **版が同じ回は何もしません。** 比較すらしないので、ふだんのセッション開始は 1 バイトも遅くなりません。手を入れた複製も、その版のうちは上書きされません。
- **中身が配布版と違うものは `.bak` に控えてから**入れ替えます。控えが取れなかったファイルは入れ替えません（戻り道を必ず残します）。
- **決まりごと（ルール）・安全設定・`CLAUDE.md`・やること（GitHub の issue と Project。台帳の形のリポでは list.md）は、自動では一切書き換えません。** 対象は上の 3 本だけです。
- 失敗してもセッションは壊れません（通信も CLI 呼び出しもせず、何が起きても `exit 0` で抜けます）。
- ステップ 2（書類の移動）と ステップ 3（rules の再配置）は**自動にできません**。どちらも「同名衝突をどちらに寄せるか」「どのルールを新しくするか」という利用者の判断を含むので、`/tkm-harness:update` で人が見ます。
- 1 回だけ止めたいときは環境変数 `HC_AUTO_SYNC=off`（settings の `env` より優先されます）。

### 合図が出ないとき

**合図が出ないことは「最新である」ことの証明にはなりません。** 次の 2 つの間は必ず黙っています（実際に動かして確かめました）。

- **入れた直後の 1 セッション目。** 表示に使うのは前回調べた結果なので、初回は比べる相手がありません。**2 セッション目から**出ます。
- **前回調べてから 24 時間の間。** 調べた時点で最新だったなら、その直後に新しい版が出ても、次に調べるまで気づきません。

いますぐ確かめたいときは、`/tkm-harness:update` と入力して「更新があるか調べて」と伝えてください。手で確かめるなら次の 2 つを見比べます（値が違えば更新できます）。

```bash
U="$(. "$P/scripts/update-check.sh"; harness_update_url)"; [ -n "$U" ] && curl -fsSL "$U"   # 公開されている最新版（配布元の source から組む）
claude plugin list                                                                            # いま入っている版
```

24 時間を待たずに調べ直させたいときは、控えを消してからセッションを開き直します。

```bash
rm -rf "${TMPDIR:-/tmp}/claude-harness-lite"
```

（合図そのものを止めたいときは環境変数 `HARNESS_UPDATE_CHECK=off` を設定してください。）

### v0.6.0 以前を入れている場合

**v0.1.0 〜 v0.6.0 には不具合があります。** マニフェスト (`plugin.json`) が自動で読み込まれる `hooks/hooks.json` を二重に指していたため、`/plugin` の一覧や `claude plugin list` で次のように表示されます。

```
Status: ✘ failed to load
Error: Hook load failed: Duplicate hooks file detected: ./hooks/hooks.json …
```

Claude Code 2.1.247 で実際に確かめたところ、この表示が出ていても**コマンド 12 個・自動処理 2 個・エージェント 3 個・外部ツール接続 2 個はいずれも動いていました**（`claude plugin details` の一覧だけがエージェント数を 0 と誤って表示します）。とはいえ「読み込みに失敗した」と表示され続けるのは正常ではなく、Claude Code の版によっては本当に読み込まれない可能性があります。**v0.7.0 で修正済みなので、上の手順で更新してください。**

いま入っている版は `claude plugin list` の `Version:` 行で分かります。

## 全プロジェクトで使いたいとき

> ここは**決まりごと（ルール）をどこに置くか**の話です。[ステップ 2](#2-どこに入れますかと聞かれます--local-を選びます) の「プラグインを入れる範囲」とは**別の話**で、`/tkm-harness:init` に `user` を付けるかどうかだけで決まります。どこでも使えるようにしたいなら、ステップ 2 で **User** を選んだうえで、ここでも `user` を付けます。

置き場所は 2 つあります。ふつうは `/tkm-harness:init`（既定）のままで大丈夫です。

| やり方 | 入力するもの | 置かれる場所 | 効く範囲 |
|---|---|---|---|
| このプロジェクトだけ（既定） | `/tkm-harness:init` | いま開いているフォルダの `.claude/` | このプロジェクトだけ |
| 全プロジェクト共通 | `/tkm-harness:init user` | ホームの `~/.claude/` | このパソコンで開くすべてのプロジェクト |

全プロジェクト共通に入れると、決まりごと・安全設定・mode（進め方）の設定・statusLine（画面下部の情報表示）がどこでも効きます。プロジェクトの説明の下書き（`CLAUDE.md`）も `~/.claude/CLAUDE.md` に置かれます（`.claude/` の中ではなく、この位置が Claude Code の読む場所です）。ただし**やること（台帳の形のときの list.md）・設計メモの置き場・困ったことの記録帳は作られません**。これらはプロジェクトごとの中身なので、共通の場所に置いても意味がないためです。

⚠️ **両方には入れないでください。** 同じ決まりごとが 2 か所にあると、まったく同じ文章が 2 回読み込まれ、AI が一度に読める容量を無駄に使います（実測で約 3,600 が約 7,300 になり、このハーネスが自分に課している警告線 6,000 を超えます）。`/tkm-harness:init` はもう一方の場所に同じ名前のファイルを見つけると警告を出すので、案内どおりどちらか一方を消してください。

**確認できたこと / できなかったこと**（実装の根拠）:

- ホームの `~/.claude/rules/` が読み込まれることは公式ドキュメントに明記があります。[memory.md](https://code.claude.com/docs/en/memory.md) の「User-level rules」: *Personal rules in `~/.claude/rules/` apply to every project on your machine.* / *User-level rules are loaded before project rules, giving project rules higher priority.*
- **`paths:` を書いたファイルは、ホーム側（`~/.claude/rules/`）でも「該当するファイルを読む・書くときだけ」読まれます。** 照合の基準は、セッションを始めたフォルダです（[公式](https://code.claude.com/docs/en/memory.md) の Path-specific rules。2026-11-15 に確認。以前この節で「未確認」としていた点は、公式に明記されました）。

## mode（進め方）とは

作業の進め方の設定で、値は 2 つだけ。4.1.0 から各自の `.claude/settings.local.json` の `env` `TKM_HARNESS_MODE` に入っていて（`mode.yml` の `mode:` は無いときの予備）、**`/tkm-harness:init` の 3 問目で選ぶ**（v1.7.0 から。すでに `mode.yml` がある場合は聞かれず、いまの設定がそのまま残る）。後から `/tkm-harness:config` で切り替えられる（一覧の「1. mode（進め方）」）。画面下部の表示にも出る。

利用者に見せる表記は **`<正式名>（<短い解説>）`** に統一している（v1.6.0 から）。正式名だけでは設定を触ったことのない人に伝わらず、解説だけでは `mode.yml` や `settings.json` の中身と結び付かないため、両方を出す。同じ規則を `ultracode（深く考えて自動で手分けする。利用量が増える）` と `statusLine（画面下部の情報表示）` にも適用している。

| 値 | 表示 | 挙動 |
|---|---|---|
| `normal`（既定） | `normal（確認あり）` | 重要な分かれ道で確認しながら進む |
| `loop` | `loop（自動で進む）` | 確認を求めず最後まで自動で進む（止めたいときは「stop」と伝える） |

**`loop` の進め方は毎ターン思い出させる（v1.11.0）。** ルール本体（`.claude/rules/core.md`）はセッション開始時に一度読まれるだけなので、会話が長くなると効きが薄れて途中で止まる（実使用で「よく止まる」と報告された）。`hooks/loop-reminder.sh` が毎ターン 4 行だけ要点を差し込んで、これを補う。

- **止まる条件は 3 つだけ**（「stop」と言われた / やることが終わった / 続けられないエラー）、**subagent の完了待ちは停止理由にならない**、**ただし新しい設計の追加・決めた内容の変更・元に戻せない操作は `loop` でも確認する**、の 3 点を再掲する
- **`normal` のときは 1 バイトも出さない。** 確認しながら進めたい人に「確認を求めるな」が毎ターン入るのは害でしかないため（`tests/smoke.sh` case 2 が置き場 6 通りで検査する）
- **何も止めない。** 文章を足すだけで、操作を BLOCK も `ask` もしない（`rules/_meta.md` 条 5 の「機械強制は不可逆操作のみ」は**止める**仕組みへの制限なので、reminder は対象外）
- 止めたいときは環境変数 `HC_LOOP_REMINDER=off`
- **Claude Code 2.1.x の後半から、UserPromptSubmit は利用者の入力以外でも動く**（`/loop` の繰り返し・背景の subagent の報告・他のセッションからのメッセージなど。カタログ調査 2026-11-15）。`loop` のときは、そのたびに 4 行が足されます。気になるなら上の環境変数で止めてください

**止まらずに続けるのは、組み込みの `/goal` と組み合わせる（v2.7.0）。** `loop` は「確認を求めない」設定で、ターンが終わったあとに次のターンを始める仕組みではありません。組み込みの `/goal <終わりの条件>` を打つと、ターンごとに別のモデルが条件を満たしたかを判定し、満たすまで続けます（[公式](https://code.claude.com/docs/en/goal)）。たとえば次のように打ちます。

```
/goal hirai-task ready が空で、着手した task はすべて PR を出した
```

- `/goal` は組み込みのコマンドなので、打つのは利用者です（Claude からは呼べません）。判定するモデルはコマンドを実行せずファイルも読まないので、会話の中に出る結果（`hirai-task ready` の出力など）で判定できる条件にします
- `/goal` は権限の確認を減らしません。確認なしで続けるには auto mode と組み合わせます。元に戻せない操作の前の確認は `loop` でも残ります

## ultracode について

`templates/settings.json` は `"ultracode": true` を含む。ultracode は xhigh 推論と、タスクごとの自動 workflow オーケストレーションを常時 on にする設定で、**通常運用よりトークン消費が大きい**。従量課金で使う場合はコスト増を見込むこと。

**v1.4.0 から、`/tkm-harness:init` は配置する前にこれを有効にしてよいか尋ねる**（既定は「有効にする」。v1.6.0 から Claude Code 標準の選択 UI で尋ね、既定の選択肢に `(推奨)` が付く）。「有効にしない」と答えると、`ultracode` を外した settings.json を配置する（`workflowSizeGuideline` は残す。安全設定 `permissions` と画面下部の表示 `statusLine` は残る）。あとから変えるときは、導入先の `.claude/settings.json` の `ultracode` キーを削除するか `false` にする。プラグイン側の素材を編集する必要はない。

併せて `"workflowSizeGuideline": "medium"`（10 本未満の目安）を置く。この値は 1 本の Workflow の総数の助言で、同時数はランタイムが別に抑える（強制上限ではなく、ultracode の付属でもない。on・off のどちらでも効く）。ultracode が on のあいだは「Large workflow」の警告が出ないので、この目安と、レビューの規範（`rules/core.md` の「レビューは並列で立てる」: 観点 2〜3 本・HIGH 以上の行にだけ反証）が歯止めになる。手動起動の同時数の根拠は実測（2026-08-21）。**メインエージェントが Agent tool で手動で** 4 subagent を同時起動した際、3 件が 600 秒無進捗で stall し 1 件が API 接続断となり成果物はゼロだった。同時 2 件へ落としたところ 5 件連続で成功した（`rules/core.md` の「同時起動は 2 件まで」の根拠）。この事故は**メインが手で並べて起動する場合**の話であり、Workflow ツール内部の並列実行は Workflow ランタイム自身が制御するため別問題（同じ制約を負わない）。小さいスライスで試してから本番実行する、大きな監査は目安を `small` などへ絞る、が肥大への対処になる。

## statusline について

`/tkm-harness:init` は `scripts/statusline.sh` と `scripts/tasks-path.sh` と `scripts/context-usage.sh` を配置先の `.claude/` へ複製し、`templates/settings.json` の `statusLine.command`（`bash "${CLAUDE_PROJECT_DIR:-.}/.claude/statusline.sh"`）から呼ぶ。表示は **2 行**で、1 行目が**いまの状態**、2 行目が**次にできる操作**（v1.5.0 から）。

**ユーザー設定（`~/.claude/settings.json`）にすでに statusLine がある人は、`/tkm-harness:init` が書くかどうかを聞きます（v2.7.0）。** statusLine は 1 つしか持てず、プロジェクトの設定に書くとユーザー設定の表示（Orca など別の道具のものを含む）が隠れるためです。既定は「いまの表示のまま」で、あとから `/tkm-harness:config` の 5 で切り替えられます。

```
Claude Opus 4.5 | ctx 12% ・5h 3% ・7d 8% | mode: normal（確認あり） | feat/rate-limit | やること 4
設定を確認・変更 → /tkm-harness:config
```

GitHub の形のリポでは、末尾の「やること <N>」が「あなたの番 <N>（…）」に替わる。値は `gh` を呼ばず、控えのファイルを読むだけで出す（通信しない）。

1 行目は `<model> | ctx <N>% ・5h <N>% ・7d <N>% | mode: <進め方> | <branch> | やること <N>`。進め方は正式名 + 解説で出す（`normal` → `normal（確認あり）` / `loop` → `loop（自動で進む）`、未知の値はそのまま）。上の例の 1 行目は**表示幅 99 桁**（`loop` でも 99 桁、未知の値なら 93 桁）。v1.5.0 の 89 桁から 10 桁伸びたが、解説を `確認` `自動` まで削っても 95 桁 / 93 桁にしかならず「収まる端末の幅」は変わらないため、読めることを優先して解説を残している。2 行目の設定リンクは**常に出る**（37 桁）。

**色は補助でしかない。** モデル名 / ブランチ / やること はグレー、`ctx` `5h` `7d` は緑 → 黄 → 赤（50% 以上で黄、80% 以上で赤）、`mode` の値は進め方ごとに別の色、設定リンクは控えめなシアン、お知らせは黄。**色を落としても意味は変わらない**ように、数値には `%`、進め方には `normal（確認あり）` / `loop（自動で進む）`、リンクにはコマンド名を文字として必ず出している（色覚特性や配色設定で色が伝わらない環境を想定）。環境変数 `NO_COLOR` が設定されていれば色を一切出さない。

**お知らせ**は 2 行目の設定リンクの後ろに、下の表を上から見て**当てはまった 1 つだけ**を出す。どれにも当てはまらなければ設定リンクだけが残る。

| 優先 | 出るとき | 表示 |
|---|---|---|
| 1 | 新しい版が出ている | `更新あり → /tkm-harness:update` |
| 2 | ctx が閾値以上（既定 50%、`HC_CONTEXT_THRESHOLD` で変更）| `きりの良いところで /tkm-harness:state save` |

```
設定を確認・変更 → /tkm-harness:config    きりの良いところで /tkm-harness:state save
```

**導入の残り**（v4.5.0）: GitHub の形（`tasks: github-project`）のリポで、導入に残りがあるときは、お知らせとは別に 2 行目の末尾へ `導入 残り 2: 自動化・階層表示 → /tkm-harness:onboard` を足します（残りは「自動化」＝ On/Off が目標と違う・On にするはずのものが読めない、「階層表示」＝ 画面で On にして `hirai-task onboarding --confirm hierarchy` で控えるまで）。`hirai-task` が書いた控えを読むだけで、gh は呼びません。残りが無い・控えが無いときは出ません。

**Orca の画面下の道具への転送**（v4.5.0）: Claude Code が使う `statusLine` は 1 つだけで、プロジェクトの設定がユーザーの設定を隠します。ユーザー設定の `statusLine` が Orca の `~/.orca/agent-hooks/claude-statusline.sh` のとき、その道具は何も表示せず、受けた JSON（`rate_limits` を含むとき）を Orca へ送るだけです。そのため、tkm の `statusLine` が無いリポでは画面下が空になり、ある（プロジェクトに書いた）リポでは Orca に使用量が届きません。**`notify` が `orca` のとき、`statusline.sh` は受けた JSON をそのまま Orca の道具へも渡します**（道具が無い・実行できないときは何もしません。背景で動かし、出力は捨てるので、この表示の 2 行と終了コードは変わりません）。`notify: off` では渡しません。tkm の `statusLine` が無いリポで Orca の使用量を送りたいときも、`/tkm-harness:config` の 5 で有効にして `notify: orca` にします。

お知らせを止めるなら環境変数 `HC_STATUSLINE_NOTICE=off`（1 の行だけ止めるなら `HARNESS_UPDATE_CHECK=off`）。どちらの場合も設定リンクは残る。**画面下部の表示は通信しない。** 何度も描き直されるため、新しい版が出ているかどうかはセッション開始時の調べ物が置いた控えを読むだけで、`statusline.sh` からは一切通信しない（実測 38ms / 到達不能な URL を設定しても遅くならない）。控えは 24 時間に 1 回しか取り直さないので、更新の合図が出る条件は[合図が出ないとき](#合図が出ないとき)と同じ。

全プロジェクト共通（`/tkm-harness:init user`）に入れた場合だけは、`statusLine.command` を `$HOME` を展開した絶対パス（例: `bash "/home/you/.claude/statusline.sh"`）に書き換える。`${CLAUDE_PROJECT_DIR}` は開いているプロジェクトごとに変わるため、全プロジェクト共通の設定からは使えないため。進め方（`mode.yml`）はプロジェクト側を先に見て、無ければホーム側を見る。

`.claude/statusline.sh` と `.claude/tasks-path.sh` と `.claude/context-usage.sh` の 3 本は**プラグイン所有**であり、`/update` で配布版に置き換わる（中身を変えていた場合は `.bak` に控えを取ってから置き換える。コピーなので元の内容は残る）。`.claude/rules/` `settings.json` `mode.yml` `CLAUDE.md`（と、台帳の形のリポなら `docs/tasks/list.md`）は利用者所有で、更新では触らない。入れ替えの実装は `scripts/update-check.sh` の `harness_sync_owned_scripts` 1 本に集約してあり、`/update` の手順 4（`force` 付き = 必ず実行 + 1 件ずつ作業ログ）と SessionStart の自動入れ替え（opt-in + 版が変わった回だけ + 1 行報告）が**同じ関数**を通る。

プラグイン側のパスを直接指さないのは、**`${CLAUDE_PLUGIN_ROOT}` が settings.json では展開されないため**（[公式仕様](https://code.claude.com/docs/en/plugins-reference.md)の「Where `${CLAUDE_PLUGIN_ROOT}` is Available」に statusLine と project settings は含まれない）。手で配線する場合は `.claude/settings.json` に上記 `statusLine` ブロックを足すか、絶対パスを書く。不要なら `statusLine` キーを消す。

## context 使用率の出し方（画面下部と自動処理で 1 本に統一）

画面下部の `ctx <N>%` と、自動処理（`hooks/context-budget.sh`）が出す「context 使用率が N% に達しました」は、**v1.10.0 から同じ計算を通る**。計算は共通ライブラリ [`scripts/context-usage.sh`](scripts/context-usage.sh) の 1 か所にあり、両方がそれを読む（`scripts/tasks-path.sh` の `harness_mode` と同じ作法）。

| | 中身 |
|---|---|
| 分子 | `input_tokens` + `cache_creation_input_tokens` + `cache_read_input_tokens` + `output_tokens`（**直近の応答 1 件**。会話全体の足し算ではない）|
| 分母 | 窓（context window）のサイズ。`HC_CONTEXT_WINDOW` → 実測値の控え → 既定 `200000` の順に決める |
| 使用率 | 分子 ÷ 分母 を四捨五入した整数の百分率 |
| 閾値 | `HC_CONTEXT_THRESHOLD`（既定 `0.50`。`0.50` でも `50` でも受ける、v1.15.0 で 80% → 50% に変更）。**使用率がこれ以上**で発火する（残量では見ない）|

**窓のサイズは画面下部だけが知っている。** Claude Code が画面下部に渡す JSON には [`context_window.context_window_size`](https://code.claude.com/docs/en/statusline)（`200000` か `1000000`）が入っているが、**自動処理（hook）に渡される JSON にも、transcript にも、環境変数にも入っていない**。そこで画面下部が観測した値を `${TMPDIR:-/tmp}/claude-harness-lite/ctx-window-<セッション ID>` に控え、自動処理はそれを読む（更新の合図を SessionStart → 画面下部へ渡しているのと同じ作法）。

**控えが無いときは推定する（v1.15.0）。** Claude Code の窓は 200,000 か 1,000,000 の 2 種類しか無い。控えが無い条件は次のとおり。

- `statusLine` を設定していない、または `/tkm-harness:init` を実行していない（画面下部が一度も動かないため控えができない）
- 会話の 1 ターン目で、画面下部がまだ一度も描かれていない
- 窓が 1,000,000 の会話（Claude Opus 5 など）で、上記のどちらかに当たる

このとき、直近の使用トークン数が 200,000 を超えていれば「200k の窓ではあり得ない量」として窓を 1,000,000 と**推定**し、表示に「（推定）」を添える（例: `窓 1000000 tokens（推定）`）。推定してもなお 100% を超える（使用トークン数が 1,000,000 も超える）ときは「窓サイズ不明」として扱い、**自動処理は発火しない**（誤って大きい使用率を出すより、沈黙するほうが安全）。

**v1.10.0 〜 v1.14.x の不具合**: 上記の控えが無い条件では窓を 200,000 固定とみなしていたため、控えの無い 1M セッションで実際の使用率とかけ離れた値（例: 使用率 386%）が出ることがあった。実環境で観測（2026-09-15）。

推定が効く条件・効かない条件は次のとおり。

| 状況 | 推定は効くか |
|---|---|
| 控えが無く、直近の使用トークン数が 200,000 を超えている | 効く（窓 1,000,000 と推定し「（推定）」を表示） |
| 控えが無く、直近の使用トークン数が 200,000 以下 | 効かない（200k の会話と 1M の会話の使用開始直後を区別できないため、既定の 200,000 のまま。1M 会話の使用開始直後はこのケースに当たり、実際より高めに出ることがある） |
| 控えが無く、直近の使用トークン数が 1,000,000 を超えている | 効かない（推定してもなお 100% を超える = 窓サイズ不明として発火しない） |
| `HC_CONTEXT_WINDOW` を明示している | 効かない（明示が優先、推定はしない。窓を実際より小さく指定すると使用率は 100% を超えて出ることがある） |
| 控え（画面下部が観測した実測値）がある | 効かない（実測値をそのまま使うため、推定の出番が無い） |

確実に外したいとき、または 1M 会話の使用開始直後（トークン数がまだ 200,000 以下）で早めに正しい値を出したいときは `HC_CONTEXT_WINDOW` で明示する。

```bash
export HC_CONTEXT_WINDOW=1000000   # 窓が 1M の会話
```

**v1.9.0 までの不具合**: 画面下部は Claude Code が計算済みの百分率をそのまま出し、自動処理は「直近のトークン数 ÷ 200,000 **固定**」を自分で計算していた。窓が 1,000,000 の会話では、同じ瞬間に画面下部が `ctx 17%`、自動処理が「83% に達しました」と表示した。**正しかったのは画面下部の 17%** で、自動処理の 83% は分母を 5 分の 1 に取り違えた誤りだった。

## 同梱している MCP サーバー（外部ツール接続）

プラグインの `.mcp.json` で 2 つ配る。インストールした時点で有効になり、`/init` の配置対象ではない。

| 名前 | 用途 | 起動方法 | 必要なもの |
|---|---|---|---|
| `serena` | コードの検索とシンボル操作 | `uvx --from git+https://github.com/oraios/serena@v1.7.0 serena start-mcp-server --context ide-assistant --open-web-dashboard False` | [uv](https://docs.astral.sh/uv/)（`uvx`） |
| `context7` | ライブラリ公式ドキュメントの取得 | `npx -y @upstash/context7-mcp@4.0.3` | Node.js（`npx`） |

- **バージョンを固定している。** 同梱の外部ツール接続は、インストールすると承認を挟まずにつながる。固定しないと、配布元の最新コミットがそのままあなたのパソコンで実行されることになるため、`serena` はタグ `v1.7.0`、`context7` は `4.0.3` に固定している。**新しい版に上げたいときは `.mcp.json` の 2 か所を書き換える**（`git+https://github.com/oraios/serena@<タグ>` と `@upstash/context7-mcp@<バージョン>`）。実在するタグ・バージョンかを [serena のタグ一覧](https://github.com/oraios/serena/tags) と `npm view @upstash/context7-mcp versions` で確かめてから書き換える（存在しない指定にすると起動しなくなる）。
- **`serena` のダッシュボードは、会話を開いても勝手に開かない。** `serena` の既定は「起動のたびにダッシュボードをブラウザや窓で開く」なので、`--open-web-dashboard False` を付けている（v1.7.0 で実測。この引数は `~/.serena/serena_config.yml` の `web_dashboard_open_on_launch: true` より優先される）。見たいときは会話で「serena のダッシュボードを開いて」と頼む。ダッシュボードの機能そのものは切っていない（macOS ではメニューバーの印から開ける）。
- **API キーは書かない。** `context7` は `CONTEXT7_API_KEY` 環境変数を参照するだけで、未設定でも動く（レート制限が緩くなる有料キーを持っている人だけが設定する）。
- **すでに自分で `context7` を設定している場合、プラグイン側は登録されないことがある。** 起動コマンドが完全に一致するものは重複として 1 つにまとめられるため。動作に支障は無いが、`claude plugin details tkm-harness` の外部ツール接続の数が実際の状態と違って見えることがある。実際につながっている一覧は `claude mcp list` で確かめる。
- **起動できなくてもセッションは壊れない。** `uvx` や `npx` が無い環境では該当サーバーが接続失敗として表示されるだけで、rules / commands / hooks / 画面下部の表示はそのまま動く。使わないなら `/plugin` の設定でそのサーバーを無効にする。

## 同梱している skill（スキル）

`skills/` に 3 つ（上限 3。`github-project` はタスク管理の機能）。コマンドと違って**こちらから呼び出さなくてよい** — 必要な場面を AI が判断して自分で読む手引き。名前と説明だけが常時載り、**本文は読まれた時にだけ**コンテキストに入る（[公式](https://code.claude.com/docs/en/skills)）ので、長い手引きを持っても普段の容量を食わない。

| 名前 | 役割 |
|---|---|
| `grilling` | 決めごとを掘り下げて聞く進め方。決定事項を design tree に置き、**前提が確定した質問だけをまとめて 1 ラウンドで出し、各問に推奨回答を添える**。事実（ファイルの中身・依存・既存コマンド）は AI が自分で調べ、**決定だけを利用者に聞く** |
| `context-engineering` | 決まったこと・学んだことを**次のセッションでも読まれる場所**へ置く判断。T0（毎回）/ T1（該当ファイルを触った時）/ T2（明示 Read のみ）/ T3（読まない）のどれに何をどう書くか、予算をどう守るかを、**Anthropic 公式の記述と URL つき**でまとめてある。承認の型は全作業に効く汎用規範なのでこの skill には入れず、T2 に置いてある（v1.14.0） |

`/tkm-harness:init` の 2 回目（案件ヒアリング）が `grilling` を呼ぶ。単体でも「この案を詰めたい」「grill me」のように頼めば起動する。`context-engineering` は `/tkm-harness:state save` の「次回に効くものを置く」工程と `/tkm-harness:add-rule` が参照する。出典は `skills/context-engineering/references/official-sources.md` に逐語引用と取得日つきで置いてある。

[mattpocock/skills](https://github.com/mattpocock/skills)（MIT License, Copyright (c) 2026 Matt Pocock）の `skills/productivity/grilling/SKILL.md` を **1 バイトも変えずに**取り込み、出典・commit・sha256 を [`NOTICE.md`](NOTICE.md) に保持している（`context-engineering` は本ハーネスの自作）。

**上流にはこれを含む 25 個のスキルがある。** 全部欲しいときは、このプラグインとは別に入れる:

```
claude plugins install mattpocock-skills
```

（上流から取り込んだのが `grilling` 1 個だけなのは、`rules/_meta.md` の「数の予算」で skill を 3 個までに抑えているため。25 個を抱えると `name` と `description` が常時ロードされて予算を食う。）

## 同梱しているエージェント

`agents/` に 1 つ（`tdd-guide`。テストを先に書く進め方の案内）。

**レビューの担当は v2.7.0 で Claude Code 組み込みのものに替えた。** 以前は `code-reviewer` と `security-reviewer` も同梱していたが、外した。

- **正しさ**: 組み込みの `/code-review`（bundled skill。Claude が回せる。本体と一緒に更新され、effort の段階や PR の指定も使える）。`rules/core.md` のレビューの例もこれを名指しする
- **再利用・簡素化**: 組み込みの `/simplify`（bundled skill）。**直しまで当てる**ので、並列レビューの観点には入れず、指摘の対応が終わってから単独で回す
- **脆弱性**: 組み込みの `/security-review` は**利用者が打つコマンド**で、Claude からは呼べない（[公式のコマンド一覧](https://code.claude.com/docs/en/commands) で Skill の印が無い）。AI が回すレビューでは、脆弱性の観点を指示した reviewer（サブエージェント）を立て、merge 前に利用者が `/security-review` を打つ

以前の `tkm-harness:code-reviewer` を呼んでいた手順は `/code-review` に、`tkm-harness:security-reviewer` は脆弱性の観点の reviewer か利用者の `/security-review` に読み替える。

`tdd-guide` は [everything-claude-code](https://github.com/affaan-m/everything-claude-code)（MIT License, Copyright (c) 2026 Affaan Mustafa）から取り込み、出典と著作権表示をファイル冒頭と [`NOTICE.md`](NOTICE.md) に保持している（v2.7.0 でカバレッジの「80%+」を「導入先が決めた基準」に替えた。tkm-harness の rules に無い数値を持ち込まないため）。

## 詳しい導入手順

ここから下は仕組みを知りたい人向け。配布は **Claude Code プラグイン** 1 経路のみ。プラグイン名は `tkm-harness`。

1. **マーケットプレイスを追加してインストールする**。

   ```
   /plugin marketplace add thirai-classlab/tkm-harness
   /plugin install tkm-harness@tkm-harness
   ```

   GitHub Project でやることを回すリポも、追加で入れるものはない（タスク管理の機能は同じプラグインの中。`.claude/settings.json` の `env` に `TKM_HARNESS_TASKS=github-project`）。旧 `hirai-lite`・`hirai-project-method` からは、上の「hirai-lite から移る」の 4 行で移る。

   commands / hooks / agents / MCP サーバー定義はこの時点で有効になる。**rules はまだ配られていない** — プラグインには rules というコンポーネントが無いため。

2. **rules を配置する** — 対象プロジェクトを開いて `/tkm-harness:init` を実行する（全プロジェクト共通に入れるなら `/tkm-harness:init user`）。`rules/*.md` を `.claude/rules/` へ、`templates/settings.json` の permissions と `statusLine` を `.claude/settings.json` へ、`templates/mode.yml` を `.claude/mode.yml` へ（`mode:` の値は手順 1 の質問 3 の答え。ホーム側にすでにあればそちらを使い、プロジェクト側に新設しない）、`templates/CLAUDE.md` をリポジトリ直下の `CLAUDE.md` へ（`user` 指定なら `~/.claude/CLAUDE.md`）、`scripts/statusline.sh` と `scripts/tasks-path.sh` と `scripts/context-usage.sh` を `.claude/` へ配置し、draft dir・事故記録・`.claude/rules-archive/` を作る（`tasks: ledger` のリポでは `docs/tasks/list.md` と `parking-lot.md` も作る。`tasks: github-project` のリポでは作らない）。既存ファイルは上書きしない。

   draft / 事故記録は **常に `docs/` 配下に作る（`docs/` が無ければ作る）**。旧レイアウト（`.claude/tasks/` `.claude/draft/` `.claude/rules-reference/` が残っている環境）のときは**ここでは何も作らず `/tkm-harness:update` の手順 2 に回す** — `docs/` 側に作るとパス解決が `docs/` を先に見るため既存の台帳が黙って隠れるので、先に `mv` で移してから 1 通りに揃える。`scripts/tasks-path.sh` の解決順（`$HARNESS_TASKS_FILE` → `docs/…` → `.claude/…`）は移行前・未移行の環境で台帳を見失わないために残してある。`user` 指定時は draft / 事故記録を作らず、`statusLine.command` だけ絶対パスへ書き換える。

3. **CLAUDE.md を埋める（`/init` の 2 回目）** — 雛形（`templates/CLAUDE.md`）は手順 2 の `/init` が置く（無いときだけ置き、あれば触らない）。**次のセッションで `/tkm-harness:init` をもう一度実行すると、`grilling` skill でヒアリングを行い、`<...>` プレースホルダを実値（概要 / Tech Stack / Commands）に置換し、`docs/` に得られた分だけ書類を作る。** 第 2 段階に入る条件は「配置先に `rules` / `settings.json` / `mode.yml` / `statusline.sh` の 4 つが揃っている」かつ「対応する `CLAUDE.md` に `<...>` が 1 行以上残っている」の 2 つ（埋め終われば入らない）。行動規範は書かない。それは `.claude/rules/core.md` の担当。**`CLAUDE.md` は T0（常時ロード）の 1 本**で、`tests/smoke.sh` case 4 の予算計算にも `templates/CLAUDE.md` として含まれている。雛形をプラグイン直下でなく `templates/` に置いているのは、`claude plugin validate --strict` が「プラグインルートの `CLAUDE.md` は project context として読まれない」と警告するため（v1.7.0 で移動）。

4. **ロード検証** — **`/init` の次に開くセッション**で行う（rules は起動時に読まれるため、`/init` を実行したセッション内では確認できない。`/init` の終了条件にも含めていない）。新しいセッションを開き、T0 の 3 ファイルが載っていること、T1 が `paths:` 該当ファイルを開くまで載らないことを確認する。想定と違えば frontmatter を直す。

5. **更新する** — 既定では自動更新しない（本体の自動更新は Claude Code 本体の機能で、第三者マーケットプレイスは既定 off。複製された 3 本の入れ替えは settings の env `TKM_HARNESS_AUTO_SYNC`、既定 off。どちらも `/tkm-harness:config` の項目 7）。手順は `/plugin marketplace update tkm-harness` → 端末で `claude plugin update tkm-harness@tkm-harness --scope <入れた範囲>`（画面なら `/plugin` → Installed → Update now）→ 再起動 → `/tkm-harness:update`（旧レイアウトの書類を `docs/` へ `mv` で移す → rules を再配置 → プラグイン所有の `statusline.sh` / `tasks-path.sh` / `context-usage.sh` を、配置先 (`.claude/` または `$HOME/.claude/`) のうち**実際に在る側だけ**配布版に入れ替え）。利用者向けの手順は[更新する](#更新する既定では自動で新しくなりません)。

## 受け持ち（責務分離）

決まりごとは 3 つの層に分かれます。どの層の話かで、直す先が決まります。

| 層 | 何を持つか | どこにあるか |
|---|---|---|
| **1. tkm-harness の土台** | 決まりの予算と 3 層（T0・T1・T2・T3）・進め方（`mode`）・取り返しのつかない操作の前の確認・画面下・Orca の worktree の強制と知らせ・commit・verify・更新 | このプラグインの `rules/`・`hooks/`・`commands/`・`scripts/`・`templates/` |
| **2. タスク管理の機能** | GitHub Project のタスクの形（wave → feature → task・Status 8 値・承認カード）と、読み書きの道具（`hirai-task`・`/tkm-harness:board`・`/tkm-harness:project-setup`・skill `github-project`・コーディネーターの会話だけの hook）。`TKM_HARNESS_TASKS=github-project` のリポだけが使う | 同じプラグインの `bin/hirai-task`・`scripts/hirai_*.py`・`skills/github-project/`・`docs/rules-reference/project-setup.md` |
| **3. 各リポのハーネス** | そのリポだけの決まり（スタック・層・DB・環境変数・文書の正本・検査・そのリポ固有の hook や skill）と、機能の切り替え（`.claude/settings.json` の `env`） | 各リポの `.claude/`・`docs/`・`scripts/`・`CLAUDE.md` |

どちらを直すかの判定は次の 1 表です。

| 直したいこと | 直す先 |
|---|---|
| どのリポでも同じであるべき進め方・予算・確認・知らせ・画面下 | 1（土台）。このリポに PR |
| GitHub Project の形（Status・目印・カード）や `hirai-task` の挙動 | 2（タスク管理の機能）。このリポに PR |
| そのリポのスタック・検査・文書の置き場・固有の hook | 3（各リポのハーネス）。そのリポに PR |
| 1・2 と 3 が食い違う | 3 が正。リポの規範が先で、食い違いは 3 に書き残してから 1・2 を直す |
| 機能を使うか・使わないか（`tasks`・`worktree`・`notify`） | 3（そのリポの `.claude/settings.json` の `env`）。プラグインは書き換えません |

## fork して使う

tkm-harness は、そのまま fork して自分の owner で配れるように作ってあります（配布の一覧の `source` は `./`。動く部品に持ち主とリポの名前は書いてありません）。

1. このリポを fork する（owner が変わっても、プラグイン名・配布元の名前は `tkm-harness` のままです）
2. 使う人は、fork の owner で追加して入れる: `/plugin marketplace add <fork の owner>/tkm-harness` → `/plugin install tkm-harness@tkm-harness`
3. チームの設定で配るときは、`.claude/settings.json` の `extraKnownMarketplaces.tkm-harness.source.repo` を `<fork の owner>/tkm-harness` に替える
4. 更新の知らせは、入れた配布元の `source`（`~/.claude/plugins/known_marketplaces.json`）から `https://raw.githubusercontent.com/<owner>/<repo>/main/VERSION` を組んで比べるので、fork を入れた人は fork の版を見ます（手元の dir の配布元では通信しません。`HARNESS_UPDATE_URL` で上書きできます）
5. 版を上げるときは `VERSION`・`.claude-plugin/plugin.json`・`.claude-plugin/marketplace.json`（`plugins[0].version` と `metadata.version`）の 4 か所を同じ値にします（`tests/smoke.sh` case 9 が見ます）

## このリポジトリの構成

| パス | 中身 |
|---|---|
| `.claude-plugin/plugin.json` | プラグインのマニフェスト（`VERSION` と同じ版を書く） |
| `.claude-plugin/marketplace.json` | マーケットプレイス定義。1 つのプラグイン `tkm-harness`（`source: "./"`・`owner.name` は `tkm-harness`）。fork したらそのまま自分の owner で配れる |
| `bin/` | `hirai-notify`（Orca のコーディネーターへの知らせ）・`hirai-watch`（止まった会話の見回り）・`hirai-worktrees`（worktree の片付けの一覧。消さない）・`hirai-pr-retarget`（積んだ PR の付け替え）・`hirai-pr-asset`（PR の本文に載せる画面のキャプチャを branch `pr-assets` に置く）。`hirai-task`（GitHub Project のタスク管理の道具）も `bin/` にある |
| `.mcp.json` | 同梱する MCP サーバー 2 つの定義（キーは環境変数参照のみ） |
| `agents/` | サブエージェント 1 個（`tdd-guide`。MIT、出典は `NOTICE.md`） |
| `commands/` | スラッシュコマンド 14 個（数の上限は v2.7.0 で外した。`init`・`update`・`config`・`rules-audit` は `disable-model-invocation: true` で説明文が常時載らず、Claude からは呼ばれない） |
| `skills/` | スキル 3 個（`grilling` は MIT で出典は `NOTICE.md` / `context-engineering` は自作、`references/` に公式出典 / `github-project` はタスク管理の機能）。`plugin.json` に `skills` キーは書かない（既定で読まれる） |
| `hooks/` | `hooks.json` + SessionStart 1 本（`session-start.sh`）と UserPromptSubmit 3 本（`loop-reminder.sh` / `context-budget.sh` / `coordinator-load.sh`）は context を足すだけで、操作は止めない。PreToolUse 1 本（`worktree-guard.sh`）は `worktree: block` のときだけ Edit・Write・NotebookEdit と `git commit` を止める（MCP の書き込みの道具は止めない。条 5 の例外。既定の `off` では何もしない）。Notification・PermissionDenied・StopFailure に結ぶ 1 本（`notify-attention.sh`）は `notify: orca` のときだけコーディネーターへ知らせる（判断は変えない）。PostToolUse 1 本（`coordinator-load.sh`。UserPromptSubmit にも結ぶ）はコーディネーターの会話だけに、振り出し・完了・取り込み・Ready・Approve（TL の `!` の分は次の入力のとき）のあとの進みの表（動いていなければ全体のサマリー〔wave の表を含む〕）と同じ feature の知らせ、知らせを受けたときの表か 1 行を足す（止めない） |
| `rules/` | **プラグインは読まない。** `/init` が配置先の `.claude/rules/` へ配る素材 |
| `scripts/` | hook / statusline が source する共通ライブラリ（パス解決 `tasks-path.sh` / context 使用率 `context-usage.sh` / 更新検知 `update-check.sh` / GitHub Project の控え `ghp-path.sh`）+ `/state` の索引 `state-index.sh` + `hirai-task` の部品（`hirai_*.py`）+ `/init` の二重ロード検査 + `.gitignore` の追記（`gitignore-sync.sh`） |
| `templates/` | `plugin-check.sh`（プラグインが入っていない人への見張りの雛形） / `settings.json` / `mode.yml` / `CLAUDE.md` / draft / `pull_request_template.md`（PR の本文の 4 種別の型。`/init` が導入先の `.github/` に、無ければ置く）の雛形（`CLAUDE.md` は `/init` が導入先へ置く。プラグイン直下に置くと `validate --strict` が警告するため `templates/` に置いている） |
| `tests/smoke.sh` | 自己検証 10 case（予算監査を含む。hook 6 / skill 3 / case 10 の上限も case 6 が見る。command は数だけ出す） |
| `tests/onboard-orca.sh` | Orca の確かめと見張りの検査（偽の `orca` と使い捨ての HOME。`smoke.sh` の case 10 が呼ぶ） |
| `tests/onboard-second.sh` | あとから入る人の道・版の比べ・写し・控えの取り直しの呼び出しの検査（`smoke.sh` の case 10 が呼ぶ） |
| `tests/smoke-tasks.sh` | タスク管理の機能（`hirai-task`・`ghp-path.sh`・`coordinator-load.sh`）の自己検証 15 case |
| `CHANGELOG.md` | 版ごとの変更点。v0.6.0 以前の既知の不具合もここに記録 |
| `CONTRIBUTING.md` | 開発の進め方。**`main` 1 本で配る**（プラグイン `tkm-harness` 1 つ。旧 `hirai-lite` の `v2` は凍結） |

自己テストは `claude --plugin-dir .` でこのリポジトリ自身をプラグインとして読ませて行う。

## rules 3 層 + 退避層

Claude Code は `.claude/rules/*.md` を再帰的に発見する。`paths:` frontmatter を持つファイルは**該当ファイルを Read・Write・Edit した時と、Bash の単一ファイルの読み（`cat`・`head` など）の時にだけ**ロードされ、持たないファイルは**起動時に常時**ロードされる（[公式仕様](https://code.claude.com/docs/en/memory.md)。Write・Edit は Claude Code 2.1.288、Bash の読みは 2.1.293 から）。`gh` や `hirai-task` だけで進む作業ではファイルに触れないので、T1 は載らない。この挙動をそのまま層設計に使う。

| 層 | 置き場所 | ロード条件 | 予算 | 入れてよいもの |
|---|---|---|---|---|
| **T0 常時** | `CLAUDE.md` / `.claude/rules/*.md`（frontmatter 無し） | 毎セッション | **警告 6,000 / 上限 10,000 tokens** | 全作業に例外なく効く規範のみ。既定では入れない |
| **T1 条件** | `.claude/rules/*.md`（`paths:` あり） | 該当ファイルを触った時 | 1 file 2,000 tokens | ドメイン規範（タスク運用 / コード / インフラ） |
| **T2 参照** | `docs/rules-reference/**` | AI が明示 Read した時のみ | 無制限 | 背景・事故記録・詳細手順・過去の経緯・**承認テンプレート** |
| **T3 退避** | `.claude/rules-archive/**` | ロードしない | — | 失効したルール（履歴として保持） |

T2 を `.claude/rules/` の**外**に置くのは意図的。`rules/` の中に置くと `paths:` を書き忘れた瞬間に T0 へ昇格してしまう。物理配置でこの事故を防いでいる。同じ理由で T0 から T2 へのポインタは張らない（張ると T0 が背景説明で膨らむ）。ポインタは T1 から張る。

同じ理由で **T0 の二重計上も禁止**する。`~/.claude/rules/` と `<project>/.claude/rules/` の両方に同じファイルがあると T0 は倍（実測 3,643 → 7,286 tokens）になり、6,000 の警告線を無言で割る。`/init` は反対側の scope を毎回検査し、重なりがあれば警告を出す（`scripts/scope-check.sh`、`tests/smoke.sh` case 4 で検証）。

`@import` は使わない。CLAUDE.md 展開時に常時展開されるため、context 削減効果がゼロどころか純増になる。

## 設計思想

**常時ロードされるコンテキストの総量に予算を置き、ルールの追加をパイプライン化する**ことだけを設計の中心に据えている。

前身の `hirai-method` は 1,629 file / shell 54,373 行まで肥大し、guard 36 個中 10 個が「ハーネス自身の開発を妨げるため」という理由で無効化されていた。原因は個々のルールではなく、**ルールを追加するときに置き場所・分量・表現・重複を検討する工程が無かった**ことにある。本リポジトリはその 1 点を構造で解く。

**1. 既定は「入れない」。** T0 は 2 段階の予算を持つ。6,000 tokens で `tests/smoke.sh` case 4 が警告を出し（PASS のまま。余裕があるうちに降格候補を決める）、10,000 tokens が hard cap で FAIL する。追加は容易で削除は困難、という非対称を予算で打ち消す。上限に達した後の追加は、既存 1 件を T1/T2 へ降格するまで通らない。**上限は「入れてよい量」ではない** — 新規ルールの既定はあくまで T1 で、T0 に置くには「全作業に例外なく効く」ことの立証が要る（`_meta.md` 条 2）。

**2. 事故 2 回目で初めてルール化する。** 1 回目は事故記録（`docs/rules-reference/incidents.md`）に 1 行記録するだけ。推測による予防ルールを禁じる。前身のハーネスでは、規範の多くが発火実績ゼロの先回りだった。

**3. 機械強制は不可逆操作のみ。** `settings.json` の `deny` / `ask` と hook で止めてよいのは「間違えたら戻せない」操作だけ。無害な操作を止める guard は速度を削り、やがて無効化されて規範と実挙動の乖離を生む。禁じているのは**止めること**なので、context を注ぐだけの hook（`loop-reminder.sh` のような reminder、`session-start.sh` のような表示）はこの条の対象外である。例外は 1 つだけ（3.0.0・2026-11-23 承認）— `.claude/mode.yml` に `worktree: block` を置いたリポでは、Orca の worktree でない会話からの、リポの中の git に入るファイルの編集と `git commit` を止めてよい。読み取り・リポの外（`~/.claude` の記憶の置き場など）・git に入らない場所への書き込み・branch の切り替えは止めない。

**4. メタルールが最初に適用される対象は、メタルール自身。** 「機械強制は不可逆操作のみ」に従えば、予算監査そのものを hook にはできない（予算超過は不可逆ではない）。よって予算チェックと層違反検出は `tests/smoke.sh` の case として実装し、commit 前に走らせる。結果、止めない hook が 4 本と、`worktree: block` のときだけ止める hook が 1 本（条 5 の例外）の計 5 本に収まる。

**5. ゼロから始めて、必要になったものだけ足す。** 前身の 1,629 file から選び出すのではない。実プロジェクトで使い、不足したものだけを `/add-rule` のパイプライン経由で戻す。何が本当に必要かは、削ってみないと分からない。

## ルールを追加するとき

`rules/_meta.md`（配置先では `.claude/rules/_meta.md`）に 9 条とパイプラインがある。要点だけ:

- 追加はユーザー承認必須。削除は承認不要（削除の摩擦を追加より低くする）
- 1 ルール 1 事象・3 行以内。書式は `- **<名前>**: <肯定形 1 行> ／ 例: <1 つ> ／ 失効: <条件>`
- 禁止語彙: `適切に` / `必要に応じて` / `可能な限り` / `十分に` / `慎重に`
- 四半期ごとに点検し、発火 0 のルールは `.claude/rules-archive/` へ退避する（`/rules-audit`）
