#!/usr/bin/env python3
"""hook の入力（標準入力の JSON）から、進みの表を出す操作か（hooks/coordinator-load.sh が呼ぶ）。
標準出力は 5 行: 1 行目 = table（振り出し・完了・取り込み・Ready・Approve）/ notice（担当からの知らせを受けた）/ 0、2 行目 = cwd、
3 行目 = 振り出しなら「launch」とコマンドに出る issue の番号（例「launch 12」。振り出しでなければ空）、4 行目 = hook の event、
5 行目 = TL が ! で打った操作（UserPromptSubmit のときだけ。表の頭に添える）。
PostToolUse(Bash): heredoc の本文を除き、区切った各部分を語に分け、コマンドの位置の語で決める（代入・制御の語・env・timeout・time・nice・command・exec・sudo は引数ごと飛ばし、bash -c の文はもう一度判定する）。
引用の中の文（指示文・commit の文・grep の引数）と、閉じない引用では table にしない。
UserPromptSubmit: ! で打ったコマンドは PostToolUse も UserPromptSubmit も起こさない（Claude Code 2.1.330 で実測）。そのため次の入力のときに、
transcript（入力の transcript_path）を前回の印から読み、人が ! で打った行（<bash-input>）を同じ決め方で見る。印は会話の記録ごとに 1 つ。"""
import datetime
import hashlib
import json
import os
import re
import shlex
import sys
import tempfile
import time

LAUNCH_SUBS = ("assign", "start")  # 振り出し（hirai-task・gh-task.sh）
DONE_SUBS = ("done", "after-merge")  # 完了
SQ, DQ = chr(39), chr(34)


def segments(cmd):
    # ; && || | & 改行 ( ) で区切る（引用の中は区切らない）。引用が閉じていなければ None
    quote, cur, segs, i = "", [], [], 0
    while i < len(cmd):
        c = cmd[i]
        if quote:
            cur.append(c)
            if c == "\\" and quote == DQ and i + 1 < len(cmd):
                i += 1
                cur.append(cmd[i])
            elif c == quote:
                quote = ""
        elif c == "\\" and i + 1 < len(cmd):
            cur.append(c)
            i += 1
            cur.append(cmd[i])
        elif c in (SQ, DQ):
            quote = c
            cur.append(c)
        elif c in ";&|()\n":
            segs.append("".join(cur))
            cur = []
        else:
            cur.append(c)
        i += 1
    if quote:
        return None
    segs.append("".join(cur))
    return segs


HEREDOC = re.compile(r"<<-?[ \t]*(?:'([^']*)'|\"([^\"]*)\"|\\?([A-Za-z0-9_]+))")
ASSIGN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
# 制御の語: 次の語をコマンドの位置として見る
CTRL = ("for", "while", "until", "if", "then", "else", "elif", "do", "done", "fi", "{", "}", "!", "case", "esac", "select")
SHELLS = ("bash", "sh", "zsh", "dash")
MAX_DEPTH = 3


def strip_heredocs(cmd):
    # heredoc（<<EOF・<<'EOF'・<<-EOF）の本文を、終わりの印の行まで取り除く。本文の ' や hirai-task start の行を見ないため
    out, i, quote, pending, n = [], 0, "", [], len(cmd)
    while i < n:
        c = cmd[i]
        if quote:
            out.append(c)
            if c == "\\" and quote == DQ and i + 1 < n:
                i += 1
                out.append(cmd[i])
            elif c == quote:
                quote = ""
        elif c == "\\" and i + 1 < n:
            out.append(c)
            i += 1
            out.append(cmd[i])
        elif c in (SQ, DQ):
            quote = c
            out.append(c)
        elif cmd.startswith("<<", i) and not cmd.startswith("<<<", i) and HEREDOC.match(cmd, i):
            m = HEREDOC.match(cmd, i)
            tag = next(g for g in m.groups() if g is not None)
            pending.append((tag, cmd.startswith("<<-", i)))
            out.append(m.group(0))
            i = m.end()
            continue
        elif c == "\n" and pending:
            out.append(c)
            i += 1
            for tag, dash in pending:
                while i < n:
                    j = cmd.find("\n", i)
                    j = n if j < 0 else j
                    line = cmd[i:j]
                    i = j + 1
                    if (line.lstrip("\t") if dash else line) == tag:
                        break
            pending = []
            continue
        else:
            out.append(c)
        i += 1
    return "".join(out)


def skip_flags(r, with_value=()):
    # 先頭の -x を飛ばす。with_value の flag は次の語も飛ばす
    while r and r[0].startswith("-") and r[0] != "-":
        r = r[2:] if r[0] in with_value else r[1:]
    return r


def strip_prefix(w, depth, match):
    # 前置き（代入・制御の語・env・timeout・time・nice・command・exec・sudo・nohup）を引数ごと飛ばす。
    # bash -c '<文>' は文をもう一度判定にかけ、その真偽（bool）を返す。残った語の並び（list）を返すこともある
    while w:
        base = os.path.basename(w[0])
        if ASSIGN.match(w[0]) or w[0] in CTRL:
            w = w[1:]
        elif base == "env":
            w = skip_flags(w[1:], ("-u", "--unset", "-C", "--chdir", "-S"))
        elif base in SHELLS:
            r = w[1:]
            while r and r[0].startswith("-") and r[0] != "-":
                if re.fullmatch(r"-[A-Za-z]*c[A-Za-z]*", r[0]) and len(r) > 1:
                    return starts(r[1], depth + 1, match)
                r = r[1:]
            w = r
        elif base == "timeout":
            r = skip_flags(w[1:], ("-s", "--signal", "-k", "--kill-after"))
            w = r[1:] if r and re.fullmatch(r"[0-9.]+[smhd]?", r[0]) else r
        elif base == "nice":
            w = skip_flags(w[1:], ("-n", "--adjustment"))
        elif base == "command":
            if any(a.startswith("-") and ("v" in a or "V" in a) for a in w[1:2]):
                return False
            w = skip_flags(w[1:])
        elif base == "exec":
            w = skip_flags(w[1:], ("-a",))
        elif base == "sudo":
            w = skip_flags(w[1:], ("-u", "-g", "-h", "-p", "-C", "-D", "-R", "-T", "-U"))
        elif base in ("time", "nohup"):
            w = skip_flags(w[1:])
        else:
            break
    return w


def hits(seg, depth, match):
    # コマンドの位置の語だけで決める。引用の中の文は語の 1 つになるので当たらない
    try:
        w = shlex.split(seg)
    except ValueError:
        return False
    w = strip_prefix(w, depth, match)
    if isinstance(w, bool):
        return w
    if not w:
        return False
    base, rest = os.path.basename(w[0]), w[1:]
    if "--help" in rest or "-h" in rest:
        return False
    return match(base, rest)


def subcommand(rest):
    # hirai-task・gh-task.sh の最初の語（flag を飛ばす）と、その次の語
    words = [a for a in rest if not a.startswith("-")]
    return (words[0] if words else ""), words[1:2]


def issue_numbers(rest):
    # orca の引数に出る issue の番号（--issue N・--worktree issue:N・--name / --display-name の頭の番号）
    nums = []
    for i, a in enumerate(rest):
        key, eq, val = a.partition("=")
        if not eq:
            val = rest[i + 1] if i + 1 < len(rest) else ""
        if key == "--issue":
            m = re.fullmatch(r"#?(\d+)", val)
        elif key == "--worktree":
            m = re.fullmatch(r"issue:#?(\d+)", val)
        elif key in ("--name", "--display-name"):
            m = re.match(r"#?(\d+)\b", val)
        else:
            continue
        if m:
            nums.append(int(m.group(1)))
    return nums


def launch_numbers(base, rest):
    # 振り出し（担当を立てる・着手）なら、コマンドに出る issue の番号の並び（無ければ空の並び）。振り出しでなければ None
    if base in ("hirai-task", "gh-task.sh"):
        sub, arg = subcommand(rest)
        if sub not in LAUNCH_SUBS:
            return None
        return [int(a.lstrip("#")) for a in arg if a.lstrip("#").isdigit()]
    if base == "orca":
        if rest[:2] in (["orchestration", "worker-start"], ["agent", "launch"]):
            return issue_numbers(rest[2:])
        if rest[:2] == ["worktree", "set"] and any(a == "--issue" or a.startswith("--issue=") for a in rest):
            return issue_numbers(rest[2:])
    return None


def is_start(base, rest):
    # 表を出す操作: 振り出し・完了（done・after-merge）・取り込み（gh pr merge）・Ready（gh pr ready）・Approve（gh pr review --approve）
    if launch_numbers(base, rest) is not None:
        return True
    if base in ("hirai-task", "gh-task.sh"):
        return subcommand(rest)[0] in DONE_SUBS
    if base == "gh":
        if rest[:2] in (["pr", "merge"], ["pr", "ready"]):
            return True
        return rest[:2] == ["pr", "review"] and any(a in ("--approve", "-a") for a in rest[2:])
    return False


def is_check(base, rest):
    return base == "orca" and rest[:2] == ["orchestration", "check"]


def starts(cmd, depth=0, match=is_start):
    if depth > MAX_DEPTH:
        return False
    return any(hits(seg, depth, match) for seg in (segments(strip_heredocs(cmd)) or []))


def launches(cmd):
    # 振り出しの部分があれば、その番号の並び（重ねず小さい順）。無ければ None
    found = []

    def note(base, rest):
        nums = launch_numbers(base, rest)
        if nums is not None:
            found.append(nums)
        return False  # 全部の部分を見る

    starts(cmd, match=note)
    return None if not found else sorted({n for nums in found for n in nums})


def has_no_message(response):
    # 出力に "messages":[] が読め、message の id がどこにも無いときだけ「知らせ 0 件」。読めない形は 0 件と決めない
    values = response.values() if isinstance(response, dict) else [response]
    text = "\n".join(v for v in values if isinstance(v, str))
    return bool(re.search(r'"messages"\s*:\s*\[\s*\]', text)) and not re.search(r"msg_[0-9a-z]", text)


BANG_OPEN, BANG_CLOSE = "<bash-input>", "</bash-input>"
BANG_TEXT_MAX = 64 * 1024  # 1 つの行の文はこの長さまで見る
BANG_TAIL_BYTES = 256 * 1024  # 印が無い（初めて・消えた）・記録が縮んだときに読む transcript の末尾
BANG_FRESH_SECONDS = 30 * 60  # 印が無いときは、この時間より前の ! を出さない（更新した直後に昔の ! で表を出さない）
BANG_MAX_BYTES = 4 * 1024 * 1024  # 印から先がこれより長ければ、末尾のこの分だけ読む
ASSIGN_VALUE = re.compile(r"""\b([A-Za-z_][A-Za-z0-9_]*)=(?:"[^"]*"|'[^']*'|\S+)""")


def bang_mark_file(transcript):
    base = os.environ.get("CLAUDE_PLUGIN_DATA") or os.path.join(os.environ.get("TMPDIR") or "/tmp", "claude-harness-lite")
    return os.path.join(base, "bang-marks", hashlib.sha1(transcript.encode("utf-8")).hexdigest()[:16])


def save_bang_mark(path, offset):
    # 印は読んだ所まで先に進める（表を出す前）。担当の会話・判定できない会話でも進め、同じ ! を 2 度読まない
    # （判定できない回・表の控えが読めない回に読んだ ! の表は、その回の 1 行〔hirai-task load を打つ〕か無しで終わり、次の入力では出ない）
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".mark-")
        with os.fdopen(fd, "w") as f:
            f.write(str(offset))
        os.replace(tmp, path)
    except OSError:
        pass  # 印を書けなければ、次も末尾から読む（新しい ! だけ。表が 1 回多く出るだけ）


def bang_of(text):
    # 人が ! で打った行の文は <bash-input> で始まる（貼った文の途中の <bash-input> は拾わない）。線形に 1 つだけ読む
    text = text[:BANG_TEXT_MAX].lstrip()
    if not text.startswith(BANG_OPEN):
        return None
    end = text.find(BANG_CLOSE, len(BANG_OPEN))
    return text[len(BANG_OPEN):end] if end >= 0 else None


def is_fresh(entry):
    try:
        at = datetime.datetime.fromisoformat(str(entry.get("timestamp")).replace("Z", "+00:00")).timestamp()
    except (ValueError, OverflowError, OSError):
        return False
    return time.time() - at < BANG_FRESH_SECONDS


def bang_commands(transcript):
    # transcript の前回の印から先で、人が ! で打った行（type user の <bash-input>）のコマンド。読んだ所まで印を進める（書きかけの行の前まで）
    if not isinstance(transcript, str) or not os.path.isfile(transcript):
        return []
    size = os.path.getsize(transcript)
    mark = bang_mark_file(transcript)
    try:
        with open(mark) as f:
            start = int(f.read().strip())
    except (OSError, ValueError):
        start = -1
    fresh_only = start < 0 or start > size  # 印が無い・記録が縮んだ: 末尾を読み、新しい ! だけ
    if fresh_only:
        start = max(0, size - BANG_TAIL_BYTES)
    start = max(start, size - BANG_MAX_BYTES)
    with open(transcript, "rb") as f:
        f.seek(start)
        chunk = f.read(size - start)
    end = chunk.rfind(b"\n")
    if end < 0:
        return []
    save_bang_mark(mark, start + end + 1)
    commands = []
    for line in chunk[:end].split(b"\n"):
        if b"bash-input" not in line:
            continue
        try:
            entry = json.loads(line)
        except (ValueError, RecursionError):
            continue  # 読めない行は飛ばし、後ろの ! は読む
        if not isinstance(entry, dict) or entry.get("type") != "user" or (fresh_only and not is_fresh(entry)):
            continue
        content = (entry.get("message") or {}).get("content")
        texts = [content] if isinstance(content, str) else [x.get("text") or "" for x in content if isinstance(x, dict)] if isinstance(content, list) else []
        commands += [c for c in (bang_of(t) for t in texts if isinstance(t, str)) if c]
    return commands


def masked(cmd):
    # 表の頭に添える ! の操作。代入の値（GH_TOKEN=… など）は伏せる
    return ASSIGN_VALUE.sub(r"\1=***", " ".join(cmd.split()))[:80]


try:
    d = json.load(sys.stdin)
    event = d.get("hook_event_name") or "PostToolUse"
    kind, launch, said = "0", None, ""
    if event == "UserPromptSubmit":
        try:
            found = bang_commands(d.get("transcript_path"))
        except Exception:  # noqa: BLE001 - 記録が読めなければ、この入力では見ない（PostToolUse の判定は続ける）
            found = []
        hit = [c for c in found if starts(c)]
        if hit:
            kind = "table"
            nums = [launches(c) for c in hit]
            launch = None if all(n is None for n in nums) else sorted({x for n in nums if n for x in n})
            said = " ／ ".join(masked(c) for c in hit[-3:])
    elif d.get("tool_name") == "Bash":
        cmd = (d.get("tool_input") or {}).get("command") or ""
        if starts(cmd):
            kind = "table"
            launch = launches(cmd)
        if kind == "0" and starts(cmd, match=is_check) and not has_no_message(d.get("tool_response")):
            kind = "notice"
    print(kind)
    print(d.get("cwd") or "")
    print("" if launch is None else " ".join(["launch"] + [str(n) for n in launch]))
    print(event)
    print(said)
except Exception:
    print("0")
