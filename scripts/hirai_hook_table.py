#!/usr/bin/env python3
"""coordinator-load.sh が、コーディネーターの会話だと分かったあとに呼ぶ。表は作り直さず、`hirai-task load` が控えと一緒に書いた
表の文（<git の共有の dir>/hirai-task/load-render.json）を読むだけ（負荷の高い Mac でも数十ミリ秒。heyapro-app #2507）。
引数: <kind: table|notice> <event: PostToolUse|UserPromptSubmit> <launch: 空か「launch 12 13」> [! で打った操作]
標準出力: hook の JSON 1 つ（systemMessage は人の画面、additionalContext は AI の context）。出すものが無ければ空。常に exit 0。
表の文が無い・読めないときは黙らず、「hirai-task load を打って、出力を切らずに本文へ貼る」の 1 行を両方に出す。
段・担当・順番が hook の前回の印（load-hook.json。hirai-task load --hook と同じ形）から動いていれば全体のサマリー + 作業中の詳細、
動いていなければ全体のサマリーだけ（知らせを受けたときは案内の 1 行だけ）。振り出しなら同じ feature の開いた PR・作業ツリーの知らせを表の前に置く。"""
import json
import os
import subprocess
import sys
import tempfile
import time

LIMIT, TAIL = 10000, "（続きは hirai-task load）"
RENDER_VERSION = 1
GIT_SECONDS = 5  # 負荷の高い Mac でも git rev-parse を待つ（hooks.json の持ち時間は 10 秒）
RENDER_MAX_BYTES = 2 * 1024 * 1024  # 表の控えはこの大きさまで読む
EVENTS = ("PostToolUse", "UserPromptSubmit")
NOTES_MAX = 5  # 分かれている feature の知らせを何行まで出すか（残りは「ほか N」）
HEAD = "この表は人の画面にも出ています（hook）。同じ表を貼り直さず、必要なら要点だけ述べます。\n"
NOTICE = "担当からの知らせを受けました。"
UNCHANGED_NOTICE = NOTICE + "`hirai-task load --changed` を打ち、出力があればそのまま貼ります（段・担当・順番が動いていなければ何も出ません）。"
FALLBACK = "進みの表を出せませんでした（{why}）。`hirai-task load` を打って、出力を切らずに本文へ貼ります。"


def emit(event, ctx, message=None):
    out = {"systemMessage": message} if message else {}
    out["hookSpecificOutput"] = {"hookEventName": event, "additionalContext": ctx}
    print(json.dumps(out, ensure_ascii=False))


def cut(text):
    return text if len(text) <= LIMIT else text[: LIMIT - len(TAIL) - 1].rstrip() + "\n" + TAIL


def fallback(event, why):
    line = FALLBACK.format(why=why)
    emit(event, line, line)
    return 0


def state_dir():
    # (hirai-task の _shared_state_dir と同じ置き場〔本体と各作業ツリーで共有する git の dir の下の hirai-task/〕, 取れない理由)
    try:
        r = subprocess.run(["git", "rev-parse", "--git-common-dir"], capture_output=True, text=True, timeout=GIT_SECONDS)
    except subprocess.TimeoutExpired:
        return None, "git が %d 秒で答えなかった" % GIT_SECONDS
    except (OSError, subprocess.SubprocessError):
        return None, "git を動かせない"
    common = r.stdout.strip()
    if r.returncode != 0 or not common:
        return None, "git のリポの外"
    return os.path.join(os.path.abspath(common), "hirai-task"), ""


def read_render(directory):
    # (表の文, 読めない理由)
    try:
        with open(os.path.join(directory, "load-render.json"), encoding="utf-8") as f:
            data = json.loads(f.read(RENDER_MAX_BYTES))
    except FileNotFoundError:
        return None, "表の控えが無い"
    except (OSError, ValueError):
        return None, "表の控えが読めない"
    if not isinstance(data, dict) or data.get("version") != RENDER_VERSION or not isinstance(data.get("summary"), str) \
            or not isinstance(data.get("detail"), str) or not data["summary"].strip():
        return None, "表の控えが古い形か壊れている"
    return data, ""


def read_mark(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_mark(path, render):
    # hirai-task の _save_load_state(hook=True) と同じ形（鍵と段・担当・順番の印）。書けなければ次も「動いた」で出すだけ
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".load-hook-")
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump({"key": render.get("key"), "signature": render.get("signature")}, f, ensure_ascii=False)
        os.replace(tmp, path)
        tmp = None
    except (OSError, TypeError, ValueError):
        pass
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass


def age_line(render):
    epoch, template = render.get("fetched_epoch"), render.get("age_line")
    if not isinstance(epoch, (int, float)) or not isinstance(template, str):
        return ""
    minutes = int(max(0, time.time() - epoch) // 60)
    return template.replace("{minutes}", str(minutes)) if minutes > 0 else ""


def launch_notes(render, numbers):
    # 振り出しの番号があればその task の知らせ、無ければ分かれている feature の知らせ
    notes = render.get("notes") if isinstance(render.get("notes"), dict) else {}
    by_issue = notes.get("by_issue") if isinstance(notes.get("by_issue"), dict) else {}
    if numbers:
        lines = [by_issue.get(n) for n in numbers]
    else:
        split = notes.get("split") if isinstance(notes.get("split"), list) else []
        lines = split[:NOTES_MAX] + (["ほか %d 件（hirai-task load で見る）" % (len(split) - NOTES_MAX)] if len(split) > NOTES_MAX else [])
    return list(dict.fromkeys(x for x in lines if isinstance(x, str) and x))


def main(kind, event, launch, said):
    is_launch, numbers = launch[:1] == ["launch"], launch[1:]
    directory, why = state_dir()
    render, why = read_render(directory) if directory else (None, why)
    if render is None:
        return fallback(event, why)
    mark_path = os.path.join(directory, "load-hook.json")
    previous = read_mark(mark_path)
    changed = previous.get("key") != render.get("key") or previous.get("signature") != render.get("signature")
    if kind == "notice" and not changed:
        emit(event, UNCHANGED_NOTICE)
        return 0
    notes = launch_notes(render, numbers) if is_launch else []
    table = render["summary"].strip() + ("\n\n\n" + render["detail"].strip() if changed and render["detail"].strip() else "")
    body = "\n\n".join(x for x in ("\n".join(notes), age_line(render), table) if x)
    head = (NOTICE if kind == "notice" else "") + ("TL が ! で打った操作（%s）のあとの表です。" % said if said else "") + HEAD
    ctx, message = cut(head + body), cut(body)
    if changed:
        save_mark(mark_path, render)
    emit(event, ctx, message)  # 出すのは最後に 1 回（あとの例外で JSON を 2 つ出さない）
    return 0


if __name__ == "__main__":
    args = sys.argv[1:] + [""] * 4
    hook_event = args[1] if args[1] in EVENTS else "PostToolUse"
    try:
        main(args[0], hook_event, args[2].split(), args[3])
    except Exception as exc:  # noqa: BLE001 - 表を出す場面で黙らない（1 行を出す）。hook は止めない（常に exit 0）
        fallback(hook_event, "表の控えの読みで %s" % type(exc).__name__)
    sys.exit(0)
