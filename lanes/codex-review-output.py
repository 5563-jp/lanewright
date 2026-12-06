#!/usr/bin/env python3
"""Codex の完了イベントと最終本文を取り出す。実行コマンド・中間出力は保存しない。"""
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import unicodedata


def warning_head_of(text):
    """警告文の改行・制御文字を空白に置き換え、先頭 120 文字までに整える。"""
    cleaned = "".join(
        " " if unicodedata.category(ch) in ("Cc", "Cf", "Cs", "Zl", "Zp") else ch
        for ch in text
    )
    return re.sub(r" +", " ", cleaned).strip(" ")[:120].rstrip(" ")


def open_logdir(log, proof):
    """書き込み先の logs/ を子の起動前に開いておく。symlink は開かない。
    子が実行中に logs/ を symlink や別のフォルダに差し替えても、差し替え先へは書かない（開いたフォルダへ書く）。"""
    if log.parent != proof.parent:
        raise ValueError("log と proof は同じフォルダに置く")
    return os.open(log.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)


def write_at(dfd, name, data):
    """開いておいたフォルダの中で、新しい一時ファイルに書いてから名前を置き換える。
    置き換えは名前だけを付け替えるので、元の名前が symlink やハードリンクでも、その先のファイルは書き換えない。"""
    tmp = f".{name}.{os.getpid()}.{time.monotonic_ns()}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o666, dir_fd=dfd)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.replace(tmp, name, src_dir_fd=dfd, dst_dir_fd=dfd)
    except BaseException:
        try:
            os.unlink(tmp, dir_fd=dfd)
        except OSError:
            pass
        raise


def main():
    log, proof = map(pathlib.Path, sys.argv[1:3])
    dfd = open_logdir(log, proof)
    body = ""
    started = completed = invalid = False
    reasons = []
    warnings = 0
    warning_head = ""
    heartbeat = 0

    def fail(reason):
        nonlocal invalid
        invalid = True
        if reason not in reasons:
            reasons.append(reason)

    # stderr はランチャの非公開ログへ流す。JSONL のコマンド・環境は転記しない。
    with subprocess.Popen(sys.argv[3:], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          text=True, encoding="utf-8", errors="strict") as child:
        try:
            for line in child.stdout:
                # 中間のコマンド本文は残さず、受信時刻だけで無出力の誤判定を防ぐ。
                now = time.monotonic()
                if now - heartbeat >= 1:
                    write_at(dfd, proof.name, (json.dumps({"completed": False, "received_at": time.time()}) + "\n").encode("utf-8"))
                    heartbeat = now
                if completed:
                    fail("event-after-completed")
                try:
                    event = json.loads(line)
                    if not isinstance(event, dict) or not isinstance(event.get("type"), str) or not event["type"]:
                        raise TypeError
                    kind = event["type"]
                    if kind == "turn.started":
                        if started:
                            fail("duplicate-turn")
                        started = True
                    elif kind == "turn.completed":
                        if not started:
                            fail("malformed")
                        else:
                            completed = True
                    elif kind == "turn.failed":
                        fail("turn-failed")
                    elif kind == "error":
                        fail("error-event")
                    elif kind == "item.completed":
                        item = event["item"]
                        if not isinstance(item, dict) or not isinstance(item.get("type"), str) or not item["type"]:
                            raise TypeError
                        if item["type"] == "agent_message":
                            if not started or not isinstance(item.get("text"), str):
                                fail("malformed")
                            else:
                                body = item["text"]
                        elif item["type"] == "error":
                            msg = item.get("message")
                            if msg is None and isinstance(item.get("error"), dict):
                                msg = item["error"].get("message")
                            if msg is None:
                                msg = item.get("text")
                            if not isinstance(msg, str):
                                fail("malformed")
                            else:
                                if warnings == 0:
                                    warning_head = warning_head_of(msg)
                                warnings += 1
                except (ValueError, KeyError, TypeError):
                    fail("malformed")
        except UnicodeError:
            fail("unicode")
            # 壊れた出力も最後まで消費し、子をパイプ待ちに残さない。
            child.stdout.close()
        rc = child.wait()
    if not completed:
        fail("no-turn-completed")
    if rc != 0:
        fail("rc-nonzero")
    # 改行変換を挟まずバイト列で書き、同じバイト列のハッシュを証明にする（読む側も read_bytes で照合）。
    try:
        data = body.encode("utf-8")
    except UnicodeError:
        data = b""
        fail("unicode")
    if not body.strip():
        fail("empty-body")
    ok = bool(completed and not invalid)
    record = {"completed": ok, "sha256": hashlib.sha256(data).hexdigest()}
    if not ok:
        record["reasons"] = reasons
    if warnings > 0:
        record["warnings"] = warnings
        record["warning"] = warning_head
    write_at(dfd, log.name, data)
    write_at(dfd, proof.name, (json.dumps(record) + "\n").encode("utf-8"))
    return rc if rc > 0 else 128 - rc if rc < 0 else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        print("ERROR: レビューの完了イベントを取得できない", file=sys.stderr)
        sys.exit(3)
