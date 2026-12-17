---
description: 四半期のルール棚卸し。T0/T1 の全ルールを列挙し、予算残・失効条件・発火実績を点検して削除候補を提示する。
disable-model-invocation: true
---

# /rules-audit

3 か月ごと、または T0 予算が上限に達した時に実行する。削除に user 承認は要らない。追加のみ承認が要る。

## ⓪ ルールの置き場を決める

ルールはこのプロジェクト (`.claude/rules/`) と全プロジェクト共通 (`~/.claude/rules/`) の 2 通りに置ける
(`/init` に `user` を付けたかで決まる)。**決め打ちすると対象 0 件で棚卸しが空振りする。**

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"; R="$(harness_rules_dir "$PWD")"; echo "ルールの置き場 $R"
bash "$P/scripts/scope-check.sh" "$(harness_root "$PWD")/.claude" "$HOME/.claude"
```

以降の `$R` はここで解決した置き場。2 行目が警告を出したら 2 か所に同じルールが在り、**両方が読み込まれている**
(予算は合計で効いている)。棚卸しの最初の削除候補としてその重なりを挙げ、警告の全文を結果に載せる。

## ① 全ルールの列挙

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"; R="$(harness_rules_dir "$PWD")"
for f in CLAUDE.md "$HOME/.claude/CLAUDE.md" AGENTS.md .claude/AGENTS.md "$R"/*.md; do  # AGENTS.md は直接か @AGENTS.md で毎回読まれる
  [ -f "$f" ] || continue
  if head -5 "$f" | grep -q '^paths:'; then L=T1; else L=T0; fi
  printf '%s\t%s\t%s bytes\n' "$L" "$f" "$(wc -c < "$f")"
done
```

各ファイルを Read し、`- **<名前>**:` 形式のルール行を抜き出して番号を振る。**列挙が 0 件なら
置き場の解決に失敗している** ので ⓪ に戻る (「ルール無し」と結論づけない)。

## ② 予算の実測

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"; R="$(harness_rules_dir "$PWD")"
for f in CLAUDE.md "$HOME/.claude/CLAUDE.md" AGENTS.md .claude/AGENTS.md "$R"/*.md; do  # AGENTS.md は直接か @AGENTS.md で毎回読まれる
  [ -f "$f" ] || continue; head -5 "$f" | grep -q '^paths:' || wc -c "$f"
done | awk '{s+=$1} END {print "T0:", s, "bytes ≈", int(s/3), "tokens / 警告 6000 / 上限 10000"}'
for f in "$R"/*.md; do [ -f "$f" ] && head -5 "$f" | grep -q '^paths:' \
  && echo "T1 $f $(( $(wc -c < "$f") / 3 )) tokens / 上限 2000"; done
ls "$R"/*.md | wc -l                                 # T1 は 6 本まで (導入先の rules)
ls "$P"/hooks/*.sh | wc -l          # hook は 5 本まで (プラグイン側)
ls "$P"/commands/*.md | wc -l       # command の数 (上限なし。v2.7.0 で外した)
```

組み込みの点検も並べる。`/doctor prompt-audit "$R"`（Claude Code 2.1.283 以降の skill）は Claude が回し、古い書き方・存在しない参照・矛盾を修正案つきで受け取る。`/context all`（毎回読まれる量の実測）と `/skill-doctor`（skill ごとの常時の量と使われた回数。手元のターミナルだけで動き、Remote Control 越しでは使えない）は組み込みのコマンドで Claude からは呼べないので、user に打ってもらい結果を貼ってもらう。貼られなければ「未実測」と書いて先へ進む。

## ③ 失効条件の点検

各ルール行の `失効:` を読み、その条件が既に成立しているかを実測で判定する。

```bash
P="${CLAUDE_PLUGIN_ROOT}"; [ -d "$P" ] || P="$(command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json,re,sys; d=json.load(open(sys.argv[1])); r=[x for k,v in d.get("plugins",{}).items() if k.split("@",1)[0]==sys.argv[2] for x in v if x.get("installPath")]; r.sort(key=lambda x:[int(n) if n.isdigit() else 0 for n in re.split(r"[.]", str(x.get("version","0")).split("-",1)[0])]); print(r[-1]["installPath"] if r else "")' "$HOME/.claude/plugins/installed_plugins.json" tkm-harness 2>/dev/null)"; [ -d "$P" ] || P="$(ls -d "$HOME"/.claude/plugins/cache/*/tkm-harness/*/ 2>/dev/null | sort -V | tail -1)"; P="${P%/}"
. "$P/scripts/tasks-path.sh"; harness_tasks_form "$PWD"
```

- 「正本を GitHub に移したら」（タスクの規範にある失効条件の例）→ 上の bash の `harness_tasks_form "$PWD"` が `github-project` なら成立。`ledger` なら未成立。`unset`（tasks が未設定）なら台帳の枝へは進まず、「tasks 未設定」と報告する（成立と読まない）。プラグイン本体が見つからない（exit 2）ときは「判定できない」と報告する（成立と読まない）。**`docs/tasks/list.md` の有無だけでは判定しない** — GitHub Project の形へ移ったあとも古い台帳ファイルが物理的に残っていることがあるため。形は `.claude/settings.json` の `env`（`TKM_HARNESS_TASKS`。4.x の間は mode.yml の `tasks:` も読む）が決める。
- 「CI で必ず落ちる構成になったら」→ `ls .github/workflows/*.yml` が exit 0 なら成立。
- `失効:` の記載が無い行は、それ自体を欠陥として一覧に載せる。

## ④ 発火実績の点検

各ルールについて、直近 3 か月の commit にそのルールが効いた痕跡があるかを調べる。

```bash
git log --since='3 months ago' --oneline | wc -l
git log --since='3 months ago' -S'<ルールに出てくる固有語>' --oneline -- <ルールの対象 path>
```

2 つ目の出力が 0 行なら **発火 0** と判定する。

## ⑤ 結果表と削除候補

次の表を出す。

```
| # | 層 | ファイル | ルール名 | tokens | 失効条件 | 成立 | 発火 |
|---|----|---------|---------|--------|---------|------|------|
```

その上で削除候補を優先順に提示する。

1. 失効条件が成立しているもの。
2. 発火 0 のもの。
3. `失効:` の記載が無いもの (記載を足すか削除するかを選ばせる)。
4. T0 にあるが「どの作業のときだけ必要か」を 1 文で言えるもの (T1 へ降格)。
5. `/doctor prompt-audit` が古い・矛盾と指したもの、`/skill-doctor` で使われていない skill (表の下に別表で出し、件数と元の指摘の文をそのまま添える)。`/doctor` の checkup が「常時読む指示を skill や入れ子の CLAUDE.md へ移す」と提案しても、T0 の `core.md`・`_meta.md` は毎回読む前提の層なので、そのまま受けずに user に判断を回す。

## ⑥ 実行

1 と 2 は user 承認なしで削除する。削除したルールは行ごと `$R` と同じ側の `rules-archive/<元ファイル名>.md`
(`$(dirname "$R")/rules-archive/…`) へ移し、日付と削除理由 1 行を添える。3 と 4 は user に選ばせる。
**承認を求めるときは承認カード**（決めること・推奨 / 目的 / 位置 / 承認すると / しないと / 注意 / 詳しく）**と「判断の材料」を本文に示してから** `AskUserQuestion`（`承認する` / `承認しない` / `修正して提案し直す`）**を出す。型と記入例**: `docs/rules-reference/approval-template.md`（プロジェクトに無ければプラグイン同梱の同名ファイル。`AskUserQuestion` が使えないときの平文の出し方も同じファイル）。 「承認すると」には毎回読まれる量（T0）の現在値 → 削除後の値を数字で入れる。

削除後に ② を再実行し、T0 tokens が減ったことを実測する。

## 判定できる終了条件

- ⓪ でルールの置き場を実測し、① の列挙が 1 件以上ある。
- 結果表を出力した。
- T0 ≤ 10,000 tokens（6,000 超は警告として報告する）、T1 各 ≤ 2,000 tokens、T1 ≤ 6 本、hook ≤ 5 本が全部成立する（command は上限なし）。
- 成立しない項目があれば、その項目名と実測値と削除候補を報告して停止する。
