---
description: 1 回目はプラグインの rules / settings / mode.yml / CLAUDE.md / statusline / draft・事故記録の置き場を、このプロジェクト (既定) または全プロジェクト共通 (user) へ冪等に配置する (確認は 3 問。ユーザー設定に statusLine があれば 4 問。やること管理の形は `tasks: ledger`（台帳）か `tasks: github-project`（GitHub Project。タスク管理の機能を入れる）を書いて選ぶ。書かないと未設定)。2 回目は grilling skill で案件を伺い、CLAUDE.md と docs/ を埋める。既存ファイルは上書きしない。
argument-hint: "[user]"
disable-model-invocation: true
---

# /init [user]

**2 段階ある。** 1 回目は**セットアップ** (手順 0〜9)、2 回目以降は**案件ヒアリング** (手順 10 だけ実行し、手順 1〜9 は飛ばす)。どちらに進むかは手順 0 の実測で決め、**利用者に選ばせない**。第 1 段階は、素材置き場 (プラグイン本体) を読み、**手順 1 で確認のとれた配置先**へ書き込む。**手順 1 の返事をもらうまで 1 バイトも書き込まない** (手順 0 は読むだけ、手順 2 以降が書き込み)。**既存ファイルは 1 つも上書きしない。** 差分がある場合は差分を提示し、user が反映を指示したときだけ書き換える。各手順の結果は `placed` / `kept` / `diff` + パスで手元に控えるだけにし、**利用者に見せる文章は手順 9 の型でまとめる**。

## 0. 素材の置き場所といまの状態を調べる（読むだけ）

`$CLAUDE_PLUGIN_ROOT` は空で渡ることがある。空・不在なら次の順で探す: `$CLAUDE_PLUGIN_ROOT` → `~/.claude/plugins/installed_plugins.json` のうち plugin 名が `tkm-harness` の行 (実際のエントリ名が変わったら、この行と `scripts/update-check.sh` の `HARNESS_ENTRY_NAME` を合わせる) の**版が最新の installPath** → `~/.claude/plugins/cache/*/tkm-harness/<版>/` のうち**版が最新のもの**。退役した旧系列の行（`hirai-lite-v2`）と `marketplaces/hirai-lite` には落とさない。下の 1 行目を**素材行**と呼び、素材を読む bash ブロックの先頭に毎回そのまま置く (ブロックごとに新しいシェルで動くため、変数は持ち越されない)。

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh" 2>/dev/null; R="$(command -v harness_root >/dev/null 2>&1 && harness_root "$PWD")"; [ -n "$R" ] && [ "$R" != "$(builtin pwd -P)" ] && echo "ここはリポのサブディレクトリ。$R で開き直してから打つ（この行が出たら止める）"; ls -d "$P/rules" "$P/templates/settings.json" >/dev/null && echo "素材 $P (版 $(cat "$P/VERSION" 2>/dev/null))"
{ [ -d .claude/tasks ] || [ -d .claude/draft ] || [ -d .claude/rules-reference ]; } && echo "旧レイアウトあり (.claude/ の書類を /tkm-harness:update で docs/ へ移す)"; echo "台帳・draft・事故記録の置き場 docs (無ければ作る)"
for d in .claude "$HOME/.claude"; do for t in rules settings.json mode.yml statusline.sh; do [ -e "$d/$t" ] && echo "既存 $d/$t"; done; done; for c in CLAUDE.md "$HOME/.claude/CLAUDE.md"; do [ -e "$c" ] && echo "既存 $c"; done; echo "(出ていないものは未配置)"
for a in AGENTS.md .claude/AGENTS.md; do [ -e "$a" ] && echo "既存 $a (CLAUDE.md を置くと読まれなくなるので、置くときは先頭で @$a を読み込む)"; done; python3 -I -c 'import json,sys;s=json.load(open(sys.argv[1])).get("statusLine");print("ユーザー設定に statusLine あり: "+str(s.get("command",""))[:80]) if isinstance(s,dict) else None' "$HOME/.claude/settings.json" 2>/dev/null
# 第 2 段階に進むか: 4 点セットが揃った配置先があり、対応する CLAUDE.md にプレースホルダ <...> が残っている
SD=; for d in .claude "$HOME/.claude"; do n=0; for t in rules settings.json mode.yml statusline.sh; do [ -e "$d/$t" ] && n=$((n+1)); done; [ "$n" -eq 4 ] && SD="$d"; done
CM=; [ "$SD" = .claude ] && CM=CLAUDE.md; [ -n "$SD" ] && [ "$SD" != .claude ] && CM="$HOME/.claude/CLAUDE.md"
if [ -n "$CM" ] && [ -f "$CM" ] && [ "$(grep -c '<[^<>]*>' "$CM")" -gt 0 ]; then echo "第 2 段階 (ヒアリング) へ: $CM にプレースホルダ $(grep -c '<[^<>]*>' "$CM") 行"; else echo "第 1 段階 (セットアップ) へ"; fi
```

`ls -d` が失敗したら素材が見つかっていない。そこで止め、`/plugin` で入れ直してもらう。**この手順では書き込まない。** **2 行目が `ここはリポのサブディレクトリ。… で開き直してから打つ` と出したら、ここで止める**（判定は `harness_root "$PWD"`〈dir から toplevel まで上へ見て、最初に `.claude/mode.yml`・`.claude/settings.json`・`.claude/rules` のどれかを持つ dir。無ければ toplevel〉が `$PWD` と違うか〈どちらも `pwd -P`〉で、`.claude/state/` だけの dir でも出る。以降の手順が `.claude/`・`docs/` を `$PWD` の下に作ってしまうため。示された dir で Claude Code を開き直してから打ち直してもらう。上の 3 つのどれかを持つパッケージで開いたときは出ず、そのパッケージが root になる）。**`第 2 段階 (ヒアリング) へ` と出たら、手順 1〜9 を飛ばして手順 10 へ進む。** 判定条件は 3 つとも真であること: (1) 配置先 (`.claude/` か `~/.claude/`) に `rules` / `settings.json` / `mode.yml` / `statusline.sh` の 4 つが揃っている (2) その配置先に対応する `CLAUDE.md` がある (3) その `CLAUDE.md` に `<...>` 形式のプレースホルダが 1 行以上残っている。**プレースホルダが 0 行なら第 2 段階に入らない** (もう伺い済み)。そのときは第 1 段階を走らせ、手順 1 の「すでに一式が入っています」で終わる。

## 1. 実行前に確認する（返事を待つ）

**`AskUserQuestion` ツールを 1 回だけ呼び、下の 4 問をまとめて出す**。返事が来るまで手順 2 以降を実行しない。各問は既定にしたい選択肢を**先頭**に置き、その `label` に `(推奨)` を付ける。`description` には「選ぶと何が起きるか」を 1 行で書く。

| # | `header` | `question` | `options` (先頭が既定 / `label` — `description`) |
|---|---|---|---|
| 1 | `置き場所` | 設定一式をどこに入れますか | `このプロジェクトのみ (推奨)` — いま開いているフォルダの `.claude/` に置きます。ほかのプロジェクトには影響しません ／ `全プロジェクト共通` — ホームの `~/.claude/` に置き、このパソコンで開く全プロジェクトに効きます |
| 2 | `ultracode` | `ultracode`（深く考えて自動で手分けする。利用量が増える）を有効にしますか | `有効にする (推奨)` — 回答が丁寧になりますが、そのぶん利用量（費用）が増えます ／ `有効にしない` — 利用量は増えません。あとから `/tkm-harness:config` で有効にできます |
| 3 | `mode` | `mode`（進め方）をどちらにしますか | `normal（確認あり）(推奨)` — 重要な分かれ道で確認してから進みます。はじめて使うときはこちら ／ `loop（自動で進む）` — 確認を求めず最後まで進みます。止めたいときは「stop」と伝えます |
| 4 | `画面下部` | 画面下部の表示を tkm-harness のもの（進め方・残り容量・やることの数）にしますか。いまはユーザー設定の表示が出ています | `いまの表示のまま (推奨)` — このプロジェクトの設定に画面下部の表示を書きません。あとから `/tkm-harness:config` で切り替えられます ／ `tkm-harness の表示にする` — このプロジェクトではユーザー設定の表示が隠れます |

**書類の置き場所は聞かない。** このプロジェクトに入れるときは**常に `docs/`** を使う (無ければ作る、手順 7)。 **`AskUserQuestion` が使えないとき** (ツール不在・呼び出しに失敗した等) は、同じ質問を平文 1 通で送って返事を待つ (v1.5.0 までのやり方。既定を明記し「はい」の一言で全部を既定で進める。書き方は `docs/rules-reference/approval-template.md` の「AskUserQuestion が使えないとき」)。

**聞く数を減らす条件。** 当てはまる質問は `AskUserQuestion` に**含めず**、代わりにその 1 行を本文で伝える (質問が 1 つも残らなければ、**`AskUserQuestion` を呼ばずに**その 1 行だけ伝えて手順 2 へ進む)。

| 条件 | 省く質問 | 代わりに伝える 1 行 |
|---|---|---|
| 引数に `user` が付いている | 1 | 全プロジェクト共通（ホーム）に入れます。 |
| 配置先に `settings.json` がすでにある | 2 | 安全設定のファイルはすでにあります。上書きしないので、違いがあれば後でお見せします。 |
| 手順 0 に「ユーザー設定に statusLine あり」が出ていない・配置先に `settings.json` がある・引数に `user` が付いている（ユーザー設定そのものに書くので隠れない） | 4 | （伝えない） |
| `mode.yml` がプロジェクト側かホーム側のどちらかにすでにある（手順 0 の「既存 …/mode.yml」） | 3 | 進め方の設定はすでにあるので、そのまま使います（上書きしません）。 |
| 手順 0 で配置先の 4 つとも「既存」だった | 1〜3 すべて | すでに一式が入っています。**今回は何も上書きしません**（すべてそのまま）。違いがあれば後でお見せします。 |

質問 1 で「全プロジェクト共通」を選ばれたとき、および引数が `user` のときは、**手順 7 を丸ごと飛ばす**（draft・事故記録はプロジェクトごとの中身なので作らない）。

## 2. 配置先を決める

手順 1 の答え (引数 `user` も同じ) で `SCOPE` を確定する。「このプロジェクトだけ」(既定) は `SCOPE=` を空のままにし、配置先 `$D` は `.claude`（いま開いているプロジェクトだけに効く）。「全プロジェクト共通」/ 引数 `user` は `SCOPE=user` とし、`$D` は `$HOME/.claude`（このパソコンの全プロジェクトに効く）。

**以降の bash ブロックは毎回この 1 行から始める**（`SCOPE=` を確定値に埋めてから実行する）。

```bash
SCOPE=; D=.claude; [ "$SCOPE" = user ] && D="$HOME/.claude"; mkdir -p "$D"; echo "配置先 $D"
```

## 3. rules を配置する

```bash
SCOPE=; D=.claude; [ "$SCOPE" = user ] && D="$HOME/.claude"; mkdir -p "$D/rules"
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
for f in "$P"/rules/*.md; do d="$D/rules/$(basename "$f")"; if [ -e "$d" ]; then echo "kept   $d"; else cp "$f" "$d" && echo "placed $d"; fi; done
for f in "$D"/rules/*.md; do sed -n '1,10p' "$f" | grep -q '^paths:' && echo "T1 $f" || echo "T0 $f"; done
```

**5 本すべて**を判定する。期待値は `T0` が `_meta.md` `core.md` の 2 本、`T1` が `tasks.md` `code.md` `ops.md` の 3 本。T1 のはずのファイルが `T0` と出たら `paths:` frontmatter が欠けている。その 1 本を消して cp をやり直す。

## 4. 退避先を作る

失効したルールの移動先 (T3)。ロードされない。空ディレクトリは git に載らないため `.gitkeep` を置く。

```bash
SCOPE=; D=.claude; [ "$SCOPE" = user ] && D="$HOME/.claude"
mkdir -p "$D/rules-archive" && : > "$D/rules-archive/.gitkeep" && ls -a "$D/rules-archive"
```

## 5. settings.json を配置・マージする

`ULTRA` は手順 1 の質問 2 の答え。「有効にする」(既定) なら `on`、「有効にしない」なら `off`。`SL` は質問 4 の答えで、「いまの表示のまま」(既定) なら `off`、「tkm-harness の表示にする」か質問 4 を省いたときは `on`。

```bash
SCOPE=; D=.claude; [ "$SCOPE" = user ] && D="$HOME/.claude"; ULTRA=on; SL=on
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
cat "$P/templates/settings.json"   # 素材。差分提示の元にする
if [ -e "$D/settings.json" ]; then echo "kept   $D/settings.json (下記手順で差分を提示する)"; else
  cp "$P/templates/settings.json" "$D/settings.json" && echo "placed $D/settings.json"
  K=; [ "$ULTRA" = off ] && K=ultracode; [ "$SL" = off ] && K="$K statusLine"; [ -z "$K" ] || { python3 -I -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));[d.pop(k,None) for k in sys.argv[2:]];json.dump(d,open(p,"w"),ensure_ascii=False,indent=2)' "$D/settings.json" $K && echo "removed $K"; }
  [ "$D" = .claude ] || python3 -I -c 'import json,os,sys;p=sys.argv[1];d=json.load(open(p));d["statusLine"]={"type":"command","command":"bash \""+os.path.expanduser("~/.claude/statusline.sh")+"\""};json.dump(d,open(p,"w"),ensure_ascii=False,indent=2)' "$D/settings.json"
fi
python3 -m json.tool "$D/settings.json" >/dev/null && echo "settings.json は妥当な JSON"
```

- 無かった場合は上の `cp` で配置済み。素材は `"ultracode": true` を含み、**xhigh 推論と自動 workflow オーケストレーションが有効になってトークン消費が増える**。だから手順 1 の質問 2 で先に聞く。`off` を選ばれたときは上の `python3` が `ultracode` だけを落とす (`workflowSizeGuideline`・`permissions`・`statusLine` は残る)。
- **`user` 指定時だけ** `statusLine.command` を `$HOME` を展開した絶対パス (`bash "/…/.claude/statusline.sh"`) に書き換える。素材の `${CLAUDE_PROJECT_DIR}` は開くプロジェクトごとに変わるため、全プロジェクト共通の設定からは使えない。既存 settings.json に差分提示する場合も、`user` 指定時は同じ絶対パスの形で提案する。
- あった場合は **上書きしない**。素材と突き合わせて差分だけを提示し、承認された分だけ既存 JSON へ追加する。`permissions` キーが無ければ素材の `permissions` をそのまま**新設してよい**。`permissions.deny` / `permissions.ask` があるときは素材にしかないエントリを一覧で出し「この N 件を追記しますか?」と聞き、承認分だけ配列末尾に足す。
  - **既存の `permissions.allow` は 1 件も削らず、並び順も変えない** (素材に `allow` は無いのでそのまま残す)。`deny` / `ask` の既存エントリも同じく保全する。top-level の `ultracode` / `workflowSizeGuideline` / `statusLine` も同じく差分として提示し（素材の `workflowSizeGuideline` は `medium`。導入先が `medium` のときは差分が出ない。素材が `unrestricted` のままだと、/init の回し直しで承認ひとつで `unrestricted` に戻る）、**`ultracode` は利用量が増えるキーなので差分に含まれるときは「入れますか」と必ず聞く。** `hooks` / `env` など素材に無いキーには触れない。
  - 差分の反映を求めるのは**承認**なので、**承認カード**（決めること・推奨 / 目的 / 位置 / 承認すると / しないと / 注意 / 詳しく）**を本文に示してから** `AskUserQuestion`（`承認する` / `承認しない` / `修正して提案し直す`）**を出す。型と記入例**: `docs/rules-reference/approval-template.md`（プロジェクトに無ければプラグイン同梱の同名ファイル。`AskUserQuestion` が使えないときの平文の出し方も同じファイル）。
- マージ後は必ず `python3 -m json.tool "$D/settings.json" >/dev/null` を再実行し、exit 0 を確認する。0 以外なら編集前の内容へ戻す。

## 6. mode.yml / CLAUDE.md / statusline を配置する

`MODE` は手順 1 の質問 3 の答え。「normal（確認あり）」(既定) なら `normal`、「loop（自動で進む）」なら `loop`。

**進め方は 2 か所に置く（4.1.0〜）。** 本体は各自の `.claude/settings.local.json` の `env.TKM_HARNESS_MODE`（`/config` と同じ `harness_settings_set mode`。git の worktree なら本体の checkout の settings.local.json。リポに入らない）で、`mode.yml` の `mode:` は settings.local.json を持たない人のための予備（効く順は settings が先）。`mode.yml` の置き場は `$D` で決め打ちせず、すでに在る側（`harness_mode_file`）に通す。`$D` 基準にすると、ホーム側だけに `mode.yml` を置いている人のプロジェクトへ `.claude/mode.yml` を新設し、ホーム側を黙って覆い隠す。`user` 指定のときだけはホーム側に入れると決まっているので、そちらを直に指す（`user` 指定では settings.local.json に書かない。ホームに settings.local.json は無いため）。**settings.local.json に書くかは、`mode.yml` を置く前に決める（`HAD`・`CUR`）。** `mode.yml` が前から在る（手順 1 の質問 3 を飛ばす条件）か、settings（本体と toplevel の settings.local.json・toplevel の settings.json・ホームの settings.json）に `TKM_HARNESS_MODE` が前から在れば書かない。settings の値が質問 3 の答えと違うときは、その値のままだと 1 行出す。`normal`・`loop` 以外（型違いも）は上書きせず「使えない値」と 1 行出す（黙って上書きしない・黙って捨てない）。monorepo のパッケージで toplevel の `mode.yml` を使うとき（質問 3 を聞いたのに捨てる場合）も 1 行出す。どちらも無ければ質問 3 の答えを書き、書けなかったとき（settings.local.json が JSON として読めない・python3 が無い）は 1 行出す。判定と書き込みは `harness_init_mode`（`scripts/tasks-path.sh`）に通す。シェルの一時の上書き（`HC_MODE`）と環境変数は数えない。4.9.1 までは `mode.yml` を置いたあとに `harness_setting mode` で判定していたので、いま置いた `mode.yml` を「決まっている」と数えて書かなかった（2026-12-07 の事故）。**`user` 指定のときは、雛形の「機能の切り替え（tasks / worktree / notify）」の案内と `nightly_ci:`（雛形の `# 機能の切り替え（tasks / worktree / notify）` の行から末尾まで）をホームに写さない**（ホームの値は全リポに効くため、`tasks`・`worktree`・`notify` はプロジェクトの `.claude/settings.json` の `env` にだけ書く。`/tkm-harness:config` の項目 8 が書く。`nightly_ci:` はプロジェクトの `.claude/mode.yml` に書く）。

```bash
SCOPE=; D=.claude; [ "$SCOPE" = user ] && D="$HOME/.claude"; MODE=normal
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"
if [ "$SCOPE" = user ]; then MF="$HOME/.claude/mode.yml"; else MF="$(harness_mode_file "$PWD" || printf '%s/.claude/mode.yml' "$(harness_root "$PWD")")"; fi
mkdir -p "$(dirname "$MF")"
HAD=; [ -e "$MF" ] && HAD=yml; [ "$HAD" = yml ] && echo "kept   $MF" || { cp "$P/templates/mode.yml" "$MF" && sed -i.bak "s/^mode: .*/mode: $MODE/" "$MF" && rm -f "$MF.bak" && { [ "$SCOPE" != user ] || { sed -i.bak '/^# 機能の切り替え/,$d' "$MF" && rm -f "$MF.bak"; }; } && echo "placed $MF ($MODE)"; }
grep -c '^mode: \(normal\|loop\)$' "$MF"; [ "$SCOPE" = user ] || harness_init_mode "$MODE" "$HAD" "$MF" "$PWD"
C=CLAUDE.md; [ "$SCOPE" = user ] && C="$HOME/.claude/CLAUDE.md"; [ -e "$C" ] && echo "kept   $C" || { cp "$P/templates/CLAUDE.md" "$C" && echo "placed $C"; [ -n "$SCOPE" ] || for a in AGENTS.md .claude/AGENTS.md; do [ -e "$a" ] && { printf '@%s\n\n' "$a" | cat - "$C" > "$C.tmp" && mv "$C.tmp" "$C" && echo "imported $a"; }; done; }
for s in statusline.sh tasks-path.sh context-usage.sh; do [ -e "$D/$s" ] && echo "kept   $D/$s" || { cp "$P/scripts/$s" "$D/$s" && chmod +x "$D/$s" && echo "placed $D/$s"; }; done
bash "$D/statusline.sh" </dev/null
```

`statusline.sh` と `tasks-path.sh` と `context-usage.sh` の 3 本は**プラグイン所有**で、`/update` を実行すると配布版で置き換わる (中身を変えていた場合は `.bak` に退避される)。手を入れるなら別名でコピーして使う。`context-usage.sh` は context 使用率の計算を集めた共通ライブラリで、`statusline.sh` が同じディレクトリから読む (v1.10.0 で追加。無くても画面下部は 2 行を返すが、使用率が Claude Code の済みの値になり自動処理と食い違う)。プラグインの場所を指す環境変数は settings.json では展開されない (hook / MCP など プラグインコンポーネント側だけの機能。`docs/rules-reference/plugin-development.md` §4) ため、statusline はスクリプトごと配置先へ複製し、手順 5 の `statusLine.command` から呼ぶ。最後に 2 行 (いまの状態 / 設定リンク) が出力されれば配線は成立している。進め方 (`mode.yml`) はプロジェクト側を先に見て、無ければホーム側を見る。

`CLAUDE.md` は**常時読まれる分 (T0) の 1 本**で、プロジェクト固有情報 (概要 / Tech Stack / Commands) と rules への index を持つ雛形。**無ければ黙って置き、あれば触らない** (`kept`)。新しく置くときに `AGENTS.md`（か `.claude/AGENTS.md`）があれば、先頭に `@AGENTS.md` を足す (`imported`。CLAUDE.md があると Claude Code は AGENTS.md を読まないため。`_meta.md` の `@import` の唯一の例外)。質問は増やさない (手順 1 は 4 問が上限)。置き先は、このプロジェクトなら**リポジトリ直下の `CLAUDE.md`**、`user` 指定なら `~/.claude/CLAUDE.md` (`.claude/` の中ではない — Claude Code が読むのはこの 2 か所)。中身は `<...>` のプレースホルダのままなので、埋めてもらうことを手順 9 の報告で 1 行伝える。行動規範は書かない (それは `rules/core.md` の担当)。

## 7. 台帳・draft・事故記録を作る（このプロジェクトに入れるときだけ）

**init は台帳を作るので、`.claude/settings.json` の `env` に `TKM_HARNESS_TASKS=ledger` も書く（尋ねて止まらない。値が空のときだけ書く。すでに `github-project` が書いてあれば台帳は作らず、そのままにする。`gh` のような使えない値が書いてあれば上書きせず「使えない値」と言って台帳は作らない。トップの下のパッケージ（`<dir>/.claude/mode.yml`）が `tasks:` を持つなら、トップに書くとそのパッケージの形も変わるので書かず、見つけた path を言って台帳は作らない。書けなかったときもそう言って台帳は作らない）。設定が無いままだと、会話の始まりに「tasks: 未設定」と出る。** GitHub Project で回すリポは、台帳を作ったあとで `/plugin install tkm-harness@tkm-harness` を入れ、`/tkm-harness:config` の項目 8 で `tasks: github-project` にし、`/tkm-harness:project-setup` を打ってもらう（Claude からは呼べない。Project の作成・リポへの紐づけ・項目を自動で行い、画面でしかできない分は URL つきで案内する）。

台帳 / 設計メモ / 事故記録は**プロジェクトごとの中身**なので、`user` 指定時は作らない。**置き場は常に `docs/`** で、無ければ作る (`docs/tasks/` `docs/draft/` `docs/rules-reference/` の 3 つ)。承認の型 (`docs/rules-reference/approval-template.md`) だけは**プロジェクトに依存しない参照資料**だが、各コマンドのポインタが**プロジェクト相対の `docs/rules-reference/`** を指すため、置き場はここに揃える（`user` 指定時は `docs/` を作らないので置かない。ポインタの 2 段目「プラグイン同梱の同名ファイル」で解決する）。ただし**旧レイアウト (`.claude/tasks/` などが残っている環境) では、ここでは何も作らず `/tkm-harness:update` の移行手順 (手順 2) に回す**。

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
SCOPE=; [ "$SCOPE" = user ] || bash "$P/scripts/gitignore-sync.sh"  # .gitignore に無い行だけ足す
if [ "$SCOPE" = user ]; then echo "skip 台帳 / 設計メモ / 記録帳 (全プロジェクト共通には作らない)"; elif ls -d .claude/tasks .claude/draft .claude/rules-reference 2>/dev/null | grep -q .; then echo "skip 旧レイアウト — .claude/ の書類を /tkm-harness:update で docs/ へ移してから作る"
else BASE=docs; mkdir -p "$BASE/tasks" "$BASE/draft" "$BASE/rules-reference"; : > "$BASE/draft/.gitkeep"
. "$P/scripts/tasks-path.sh"; TR="$(harness_setting tasks "$PWD")"; TP="$(harness_tasks_pkg_yml "$PWD" | head -3 | tr '\n' ' ')"; if [ "$(harness_tasks_form "$PWD")" = unset ]; then if [ -n "$TR" ]; then echo "tasks: 書いてある値「${TR}」は使えない値です（ledger か github-project）。上書きせず、台帳は作りません。/tkm-harness:config tasks で直してください"; elif [ -n "$TP" ]; then echo "tasks: 配下の ${TP}に tasks: があるので、トップに ledger を書きません（書くとそのパッケージの形も変わります）。台帳は作りません。形は /tkm-harness:config tasks で選んでください"; else harness_settings_set tasks ledger "$PWD" >/dev/null || echo "tasks: ledger を書けません（.claude/settings.json が JSON として読めない・python3 が無い）。台帳は作りません"; fi; fi
if [ "$(harness_tasks_form "$PWD")" = ledger ]; then
[ -e "$BASE/tasks/list.md" ] || printf '# タスク台帳\n\nstatus は 未着手 / 進行中 / 完了 の 3 種。\n\n| # | status | タスク | 概要 | 依存先 | 詳細 |\n|---|--------|-------|------|-------|------|\n' > "$BASE/tasks/list.md"
[ -e "$BASE/tasks/parking-lot.md" ] || printf '# 保留タスク\n\n| # | 状態 | タスク | 保留理由 | 再開条件 | 元の設計 |\n|---|------|-------|---------|---------|---------|\n' > "$BASE/tasks/parking-lot.md"; fi
[ -e "$BASE/rules-reference/incidents.md" ] || printf '# 事故記録\n\n1 回目はここに 1 行。2 回目で /tkm-harness:add-rule に回す。\n\n| 日付 | 事象 | 影響 | 直し方 | 再発回数 |\n|-----|------|------|-------|--------|\n' > "$BASE/rules-reference/incidents.md"
[ -e "$BASE/rules-reference/approval-template.md" ] || cp "$P/docs/rules-reference/approval-template.md" "$BASE/rules-reference/approval-template.md"; PR=.github/pull_request_template.md; HAVE=; for f in pull_request_template.md PULL_REQUEST_TEMPLATE.md docs/pull_request_template.md .github/pull_request_template.md .github/PULL_REQUEST_TEMPLATE.md PULL_REQUEST_TEMPLATE docs/PULL_REQUEST_TEMPLATE .github/PULL_REQUEST_TEMPLATE; do [ -e "$f" ] && HAVE=1; done; if [ -n "$HAVE" ]; then echo "kept   PR の本文の雛形 (すでにある)"; else mkdir -p .github && cp "$P/templates/pull_request_template.md" "$PR" && echo "placed $PR"; fi
ls "$BASE/rules-reference/incidents.md" "$BASE/rules-reference/approval-template.md" && ls -d "$BASE/draft"
fi
```

`docs/` が新しくできたかどうかを手元に控える (手順 9 の報告で 1 行使う)。`skip 旧レイアウト` と出たときは、手順 9 の報告で書類の行を出さず、代わりに `/tkm-harness:update` を案内する 1 行を書く。 **プラグインが入っていない人への見張り**（`user` 指定では置かない）: 素材の場所の `scripts/plugin-check-sync.sh --check` が `残り 見張り` なら、手順 5 の承認の型で承認を取り、承認されたら `--check` なしの `plugin-check-sync.sh` を打つ（`.claude/hooks/tkm-harness-check.sh` を写し、`.claude/settings.json` の SessionStart に登録する。入っていない機械でだけ入れ方を context に足し、何も止めない。commit してもらう）。 `worktree: block` で Orca の作業ツリーでない会話なら、本体の checkout には書かない（作業ツリーの会話で打つ）。commit するのは写しと `.claude/settings.json` の 2 つで、置いたら報告に 1 行書く。 **PR の本文の雛形**（`templates/pull_request_template.md`・4 種別）は、導入先に `pull_request_template.md` がリポ直下・`docs/`・`.github/` のどこにも無いときだけ `.github/pull_request_template.md` へ置く。あれば 1 バイトも触らない（`kept`）。`user` 指定時は置かない。置いたときは手順 9 の報告で 1 行足す（`✅ PR の本文の雛形を置きました → .github/pull_request_template.md`。画面のキャプチャを載せる道具は `hirai-pr-asset`）。 **`.gitignore`**（toplevel。`user` 指定時は触らない）には、各自の控えと秘密の行を無いものだけ足す（`scripts/gitignore-sync.sh`。既存の行は変えない）。`added` が出たら手順 9 に 1 行足す: `✅ git に入れないファイルの指定を足しました → .gitignore（<件数> 行。commit してください）`。**`tracked <path>` が出たら**、`.gitignore` だけでは追跡が外れないので、出た「外し方」の `(cd … --untrack)` の行（`tracked` のものだけを `git rm --cached` で外す）を**手順 5 の承認カードで**提案し、承認されたときだけ打つ（勝手に打たない）。カードの「注意」に「手元のファイルは残るが、この commit を取り込んだほかの worktree・clone では同じファイルが消える」「秘密の値は履歴に残るので作り直す」を書く。

## 8. 二重ロードを調べる

同じルールがプロジェクト側とホーム側の両方にあると、同じ文章が 2 回読み込まれて容量を無駄に使う。**引数に関わらず毎回**実行する。引数の順番は固定。

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
bash "$P/scripts/scope-check.sh" .claude "$HOME/.claude"
```

無出力なら重なりなし。警告が出たら**その全文をそのまま手順 9 の報告の末尾に載せる**。勝手に消さない (どちらを残すかは利用者が決める)。

## 9. 利用者へ報告する

bash の出力は作業ログであって報告ではない。**最後に必ず下の型で日本語 1 通にまとめる。** `placed` は「新しく置きました」、`kept` は「すでにあったので、そのままにしました」、`diff` は「違いがあるので、変更してよいか確認します」と言い換える。`T0` / `T1` / `paths:` / `exit 0` / `scope` といった内部の言葉は出さない。パスは出してよいが、何のファイルかを日本語で必ず添える。件数とパスは実測値に差し替え、すでにあったファイルが 0 件ならその 1 行ごと省く。

```
セットアップが完了しました。

✅ ルールを 5 件置きました → .claude/rules/
   ・いつも読まれるルール 2 件（作業の基本方針と、ルールの増やし方）
   ・必要なときだけ読まれるルール 3 件（タスク管理 / コード / インフラ）
✅ 安全設定を追加しました → .claude/settings.json
   本番反映や強制 push など、取り返しのつかない操作の前に確認が入ります
✅ ultracode（深く考えて自動で手分けする。利用量が増える）を有効にしました
✅ mode（進め方）の設定を置きました → .claude/settings.local.json（自分だけの設定。いまは normal（確認あり））と .claude/mode.yml（予備）
   後から /tkm-harness:config で loop（自動で進む）に変えられます
✅ プロジェクト情報の下書きを置きました → CLAUDE.md（中身は次回に伺って埋めます）
✅ タスク一覧表を作りました → docs/tasks/list.md
   GitHub Project で回すときは、/tkm-harness:config で tasks を github-project にします
✅ 設計メモの置き場を作りました → docs/draft/
✅ 困ったことの記録帳と、承認をお願いするときの型（承認カード）を置きました → docs/rules-reference/
✅ statusLine（画面下部の情報表示）を有効にしました（進め方・残り容量・やること の数が見えます）

すでにあったファイルは変更していません（3 件）。

次にやること
このセッションを一度閉じて開き直すと、置いたルールが読み込まれます。そのうえで
**もう一度 /tkm-harness:init と入力してください。今度は案件のことを伺い、CLAUDE.md と
docs/ の書類を埋めます。**
```

- 質問 2 で「有効にしない」を選ばれたら、3 行目を `✅ ultracode（深く考えて自動で手分けする設定）は入れていません（利用量は増えません）` に差し替える。
- 質問 3 で `loop（自動で進む）` を選ばれたら、mode の 2 行を `✅ mode（進め方）の設定を置きました → <実際の書き込み先>（いまは loop（自動で進む））` ＋ `後から /tkm-harness:config で normal（確認あり）に戻せます。止めたいときは「stop」と伝えてください` に差し替える。**どちらを選んでも「後から /tkm-harness:config で変えられます」の 1 行は必ず残す。** パスは手順 6 の `placed` の行と `$MF` の実測値を書く（ホーム側だった場合は `~/.claude/mode.yml` と出る）。手順 6 の出力で mode の行を変える（settings.local.json の `placed` 行が無いとき）。「TKM_HARNESS_MODE を settings.local.json に書けません」は ✅ にせず `⚠ mode（進め方）は .claude/mode.yml（予備）にだけ置きました。settings.local.json に書けなかったので、/tkm-harness:config mode <値> で書き直してください`（python3 が無いときは python3 を入れてから）。「設定済みの <値> のまま」は `✅ mode（進め方）は設定済みの <値> のままにしました（質問 3 の <答え> にするなら /tkm-harness:config mode <答え>）` に、新しく置いた `.claude/mode.yml`（git に入る）があれば `.claude/mode.yml（予備）には <答え> を置きました` を足す。「使えない値」は `⚠ settings の進め方（<値>）は使えない値です。/tkm-harness:config mode <答え> で直してください` に。「を使います」は `✅ mode（進め方）は前からある <path> の <値> のままにしました（質問 3 の <答え> にするなら /tkm-harness:config mode <答え>）` に。どれも出ず `placed` も無い（同じ値が設定済み・mode.yml が前から在る）ときは `✅ mode（進め方）は前からある設定のままにしました（<値>）` にし、「そのままにしたもの」に数える。
- `docs/` を新しく作ったときは、タスク一覧表の行の前に 1 行足す: `✅ 書類の置き場を作りました → docs/`。手順 7 が `skip 旧レイアウト` だったときは手順 7 の 4 行を出さず、代わりに 1 行書く: `やることの一覧表などは .claude/ の下にあります。/tkm-harness:update を実行すると docs/ へ移します（中身はそのまま移動します）。`
- `imported AGENTS.md` と出たときは CLAUDE.md の行に 1 行足す: `   AGENTS.md も読まれるよう、先頭で読み込んでいます（Codex など他のエージェントと同じ指示を共有できます）`。手順 5 で `removed … statusLine` と出たときは statusLine の行を `✅ 画面下部の表示は、いまの表示（ユーザー設定）のままにしました。/tkm-harness:config で切り替えられます` に差し替える。
- `CLAUDE.md` がすでにあった場合は、その 2 行を出さず「そのままにしたもの」に数える (中身は 1 バイトも触っていない)。手順 1 で「すでに一式が入っています」と伝えた再実行のときは、1 行目を `すでに入っている一式を確認しました。変更はありません。` にし、`✅` 行を出さずに「そのままにしたもの」の件数と一覧だけを書く。
- `user` 指定時は 1 行目を `すべてのプロジェクトで使えるようにしました。` にし、パスを `~/.claude/…` に差し替え、**タスク一覧表 / 設計メモの置き場 / 困ったことの記録帳の 3 行を省く**。代わりに 1 行足す: `やることの一覧表と設計メモは、プロジェクトごとの中身なので案内していません（各プロジェクトで /tkm-harness:init を実行すると案内します）。`
- 手順 8 の警告が出ていたら、報告の末尾にその全文をそのまま貼る。中身が違うファイルがあれば末尾に 1 行足し、**手順 5 の承認の型（承認カード → `AskUserQuestion`）で**指示を待ってから書き換える。例: `.claude/settings.json はすでにあり、中身が違います。足したい安全設定が 4 件あります。入れてよいですか?`
- 途中で止まったら同じ調子で「何が起きたか」「どうすればよいか」「ここまでに置いたもの」を書く。例: `⚠️ 安全設定のファイル (.claude/settings.json) が読めませんでした。書き方が壊れている可能性があります。中身を直すか、別名に退避してから /tkm-harness:init をもう一度実行してください。ここまでに置いたもの: ルール 5 件 / 台帳と設計メモの置き場`

## 10. 案件を伺い、CLAUDE.md と docs/ を埋める（第 2 段階）

手順 0 が `第 2 段階 (ヒアリング) へ` と出したときだけ実行する。**手順 1〜8 は飛ばす。順番は 10-1 → 10-2 → 10-3 で固定し、調べる前に質問しない。** 観点だけを渡して質問を作らせると、足がかりが無いぶん案件一般で聞かれそうな問い (予算・調達・契約) に流れる。**v1.11.0 の実使用で「弁護士費用パッケージの一括発注（予算枠の確保）」という、このリポジトリの開発と無関係な質問が出た。** 先に事実を集めて渡し、範囲を区切ってから聞く。

### 10-1. まずリポジトリを調べる（読むだけ・まだ質問しない）

```bash
echo "== 名前 =="; basename "$PWD"; echo "== README =="; for f in README.md readme.md README.rst README.txt docs/README.md; do [ -f "$f" ] && { sed -n '1,40p' "$f"; break; }; done
echo "== 設定ファイル =="; for f in package.json pyproject.toml go.mod Cargo.toml composer.json Gemfile pom.xml build.gradle build.gradle.kts Makefile requirements.txt deno.json .github/workflows; do [ -e "$f" ] && echo "あり $f"; done
[ -f package.json ] && python3 -I -c 'import json;d=json.load(open("package.json"));print("name:",d.get("name",""));print("scripts:",", ".join(d.get("scripts",{})));print("deps:",", ".join(list(d.get("dependencies",{}))[:20]))' 2>/dev/null
echo "== 構成 =="; ls -d */ 2>/dev/null | head -20; echo "== 履歴 =="; git log --oneline -10 2>/dev/null | cat
echo "== 既存の書類 =="; find docs -name '*.md' 2>/dev/null | head -20; echo "== 以上 =="
```

**何も見つからなくてもエラーにしない** (空のリポジトリでは見出しだけが並ぶ)。出力は作業ログなので貼らない。ここから**分かったこと**を箇条書き 3〜8 行に要約して手元に控える (10-2 で見せ、10-3 で `grilling` に渡す)。読めた中身は**質問の材料**であって、同じことを利用者に聞き直さない。足りなければ Read / Glob で補ってよい (`src/` の構成、`.github/workflows/` の中身など)。

### 10-2. 分かったことを見せ、伺う範囲を伝える

質問に入る前に、下の型で 1 通送る。**ここで範囲を言っておくと、範囲外の質問が出たときに利用者が止められる。** ただし**リポジトリが空のとき** (10-1 で見出し以外がほとんど出ない) は材料がゼロなので、型は使わず**まず 1 問だけ聞く**: 「このリポジトリで何を作りますか」。**いきなり多数の質問を出さない。** その答えを 10-3 の「分かっている事実」に足してから広げる。

```
ここまでは自分で調べました。

・<言語 / フレームワーク>　・<よく使うコマンド>
・<フォルダ構成から読み取れること>　・<直近の作業（git log から）>

ここから伺うのは、**このリポジトリの開発について決めていただくこと**だけです。
聞く必要のないことがあれば「その質問は不要」と言ってください。その場で取り下げ、聞き直しません。
```

### 10-3. grilling を呼んで伺う

**質問を自分で組み立てない。同梱の `grilling` skill を使う。** `Skill` ツールで `grilling` を呼び、下の指示を**そのまま**渡す (`<...>` は 10-1 / 10-2 の実測値に差し替える)。`grilling` は前提が確定した質問群 (frontier) を毎ラウンドまとめて出し、各問に推奨回答を添える。frontier が空になるまで続ける。**範囲外の質問が出たら、利用者の指摘を待たずに自分で落とす。** `grilling` が呼べないとき (skill が読み込まれていない等) は、`AskUserQuestion` で最低限の 3 問 (このプロジェクトは何をするものか / 使っている技術 / よく使うコマンド) を 1 回で聞き、その答えだけで先へ進む。

```
目的: このリポジトリのソフトウェア開発について、ゴールから詳細までを明らかにする。

すでに調べて分かっている事実 (再質問しない): <10-1 で要約した箇条書き>

明らかにしたい観点 (質問は列挙しない。design tree はそちらで組む): ゴール / 背景 / スコープ（何を作らないかを含む）/ 関係者と体制 / ドメイン用語 / 要件 / 技術構成 / データの持ち方 / 関連リポジトリ / いまの進捗 / よく使うコマンド

対象範囲 (この外へ枝を伸ばさない):
- このリポジトリのソフトウェア開発に関する決定に限る。調達・法務・人事・営業・予算枠・契約・発注など、利用者が自分から挙げていない領域には踏み込まない。利用者がその話題を自分から出したときだけ、その範囲を扱ってよい。
- 事実は自分で調べる。ファイルを読めば分かることは利用者に聞かない (sub-agent を dispatch してよい)。利用者に聞くのは決定だけ。
- 利用者が「その質問は不要」「関係ない」と答えた質問は、その枝ごと即座に落とす。言い換えて聞き直さない。落とした枝の子も聞かない。
```

### 10-4. CLAUDE.md のプレースホルダを埋める

伺った内容で `<...>` を実値に置換する (置き場は手順 0 の `$CM`)。**行動規範は書かない** (それは `rules/core.md` の担当)。冒頭の `> 汎用ハーネステンプレート。…` の引用ブロックは丸ごと消す (もう雛形ではない)。

- 「プロジェクト概要」「Tech Stack」「Commands」の 3 節を実値にする。**伺えていない項目は行ごと消す** (`<URL>` のまま残さない)。
- 「Rules index」は触らない。「Documents index」は 10-5 で実際に作ったファイルの行だけ残し、作らなかった行は消す。増えた書類があれば行を足す。
- 終わったら `grep -c '<[^<>]*>' "$CM"` が **0** であることを確かめる。0 なら次回以降の `/init` は第 2 段階に入らない。

### 10-5. docs/ に書類を作る

**空のファイルを量産しない。伺って中身が得られたものだけ作る。** 得られていない章のために見出しだけのファイルを置かない (このハーネスの「既定は入れない」原則に反する)。置き場は手順 7 の `$BASE` (通常 `docs`)。

| ファイル | 中身 | 作る条件 |
|---|---|---|
| `$BASE/overview.md` | ゴール / 背景 / スコープ（**何を作らないか**を含む）/ 関係者と体制 / ドメイン用語 / 関連リポジトリ | ゴールが 1 文で書ける |
| `$BASE/requirements.md` | 要件（機能・非機能） | 要件が 1 件以上挙がった |
| `$BASE/architecture.md` | 構成 / データの持ち方 / その技術を選んだ理由 | 構成・データ・技術判断のどれかが 1 件以上挙がった |
| `$BASE/draft/<slug>.md` | 設計メモ | これから作るものが具体化している。雛形は `templates/draft.md` |

各ファイルは**得られた項目だけ**を書く（挙がらなかった見出しは置かない）。`list.md` は既存の表に行を足すだけにする (`status` は `未着手`。`tasks: github-project` のリポは台帳を使わず、GitHub の issue と Project の Status で表す)。**進捗表 (`status.md` の類) は新しく作らない** — 台帳の `status` 列がその役目。やることが挙がったら `draft/` に起こし、承認を経てから `/tkm-harness:new-task` でタスクにする。

### 10-6. 報告する

```
案件のことを伺えたので、書類にまとめました。

✅ CLAUDE.md を埋めました（プロジェクト概要 / Tech Stack / Commands）
✅ ゴールと背景をまとめました → docs/overview.md
✅ 要件をまとめました → docs/requirements.md
✅ やることを 3 件、設計メモにまとめました → docs/draft/（承認されたら /tkm-harness:new-task で task（やること）にします）

伺えなかったところは書類を作っていません（構成の判断 → docs/architecture.md）。
あとから話していただければ足します。

次にやること: docs/overview.md を読んで、違うところがあれば教えてください。
```

実際に作ったファイルだけを `✅` で挙げ、**作らなかったものは「作っていません」の 1 行にまとめる**（見出しだけのファイルを置いたと誤解させない）。`<...>` / `T0` / `frontmatter` といった内部の言葉は出さない。

## 判定できる終了条件

### 第 1 段階（手順 0〜9）

次の 4 つが揃った時点で完了。**大前提として、手順 1 の `AskUserQuestion` を呼んで返事を得てから手順 2 以降を実行していること** (質問を全部省ける条件に当てはまった場合は、`AskUserQuestion` を呼ばずその 1 行を伝えてから実行したこと)。揃ったことを確認したうえで、手順 9 の型で報告する (`$D` は手順 2 で決めた配置先)。

- `ls "$D"/rules/*.md` が 5 件返し、手順 3 の層判定が T0 2 本 / T1 3 本になる。
- `python3 -m json.tool "$D/settings.json"` が exit 0。質問 2 で「有効にしない」を選ばれた場合は加えて `grep -c '"ultracode"' "$D/settings.json"` が 0。
- `ls "$D/rules-archive/.gitkeep" "$D/statusline.sh"` が exit 0。進め方は `ls "$MF"` が exit 0 で `grep -c '^mode: \(normal\|loop\)$' "$MF"` が 1 (質問 3 で選ばれた値、既存を残したときはその値のまま)。このプロジェクトに入れて `mode.yml` も settings の進め方も前から無かったときは加えて、`harness_mode_write_file "$PWD"` の file（settings.local.json）の `env.TKM_HARNESS_MODE` が質問 3 の値になる（手順 6 が「書けません」を出したときを除く。そのときは手順 9 の ⚠ の行で報告する。`harness_mode "$PWD"` は `mode.yml` から同じ値を返すので、書き損じを見分けられない）。前から在ったときは `harness_mode "$PWD"` がその値のまま（settings の値が質問 3 と違えば、手順 6 が 1 行出している）。**`$MF` がホーム側だったときは `.claude/mode.yml` が作られていないこと** (`ls .claude/mode.yml` が exit 1)。CLAUDE.md も置き場に在る (`ls CLAUDE.md`、`user` 指定なら `ls "$HOME/.claude/CLAUDE.md"`)。このプロジェクトに入れたときは加えて `ls -d docs` と手順 7 の最終行 (台帳 / parking-lot / incidents / 承認の型 / draft dir の 5 パス) も exit 0 (手順 7 が `skip 旧レイアウト` だった場合を除く)。
- 手順 8 を実行済み。警告が出た場合は報告に転記済み。

### 第 2 段階（手順 10）

- **1 問目より前に 10-1 を実行し、10-2 で分かったことと伺う範囲を伝えている**（調べれば分かることを聞いていない）。
- `grep -c '<[^<>]*>' "$CM"` が 0（プレースホルダが 1 つも残っていない）。
- `$CM` の「Documents index」に載っている行のファイルが**すべて実在する**（`ls` が exit 0）。
- 作ったと報告したファイルがすべて実在し、**中身が見出しだけのファイルが 1 つも無い**。

## 次回セッションの宿題 (ロードの実測)
配置しただけではロードは検証できず、**同じセッションでは確認できない** (rules は起動時に読まれるため)。`/init` の終了条件には含めない。次にこのリポジトリでセッションを開いた時、冒頭で `core.md` の文言 (例: `commit 粒度`) が載っていて `tasks.md` の文言 (例: `台帳は 1 枚`) が載っておらず、台帳を Read した後に後者が載れば層は正しい。載り方が違えば該当ファイルの `paths:` を直す。

ホーム側 (`user` 指定) に置いた場合、`~/.claude/rules/` が読まれること自体は[公式ドキュメント](https://code.claude.com/docs/en/memory.md)に明記があるが、`paths:` 付きファイルがホーム側でも「該当ファイルを開いた時だけ」読まれるかは明記が無い。上の宿題で実測して確かめる。
