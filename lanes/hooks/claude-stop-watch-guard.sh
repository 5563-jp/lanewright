#!/bin/zsh -f
# Claude Code の Stop フック（Claude が返事を終えようとしたときに走る）用。司令塔のセッションが、5 分の見張り
# （lanes-watch.sh --until-wake）を付けないまま待ちに入るのを、仕組みで止める。
#
# 止める条件（全部そろったときだけ）:
#   1. このセッションのやりとりの記録（Stop フックに渡される transcript_path。1 行 1 JSON）の中に、Bash ツールで実際に実行した
#      コマンドとして `lanes-watch.sh` を起動し、その引数に `--until-wake` があるものがある＝このセッションが司令塔として見張りを使っている。
#      会話の文中で言及しただけ（説明を求めた・手順を読んだ）・grep などで中身を調べただけのセッションには何もしない。
#      パスを引用符で囲んだ実行・括弧のグループ・前置きのコマンド（`env -i` など）付きの実行も拾う
#   2. `lanes-watch.sh --check` が WATCH OK でない（見張りが止まった・古い）
#   3. 動いているレーンがある（LANES RUNNING が 1 以上）か、次工程待ちのレーンがある（直近 N 分 DONE が 1 以上）
# 止めるときは {"decision":"block","reason":...} を返し、見張りをかけ直すよう Claude に伝える。
# 止めたあとの 2 回目（stop_hook_active が true）は止めない（同じ理由で止め続けて抜けられなくなるのを防ぐ）。
# どこかで失敗したら止めない（フックの不具合でセッションを止めない）。
#
# 登録（~/.claude/settings.json または対象のリポの .claude/settings.json の "hooks"）:
#   "Stop": [{"hooks": [{"type": "command", "command": "zsh -f <kit>/lanes/hooks/claude-stop-watch-guard.sh"}]}]
# 見張りのスクリプトの場所は、このファイルの 1 つ上の lanes-watch.sh（LANES_WATCH_GUARD_WATCH で差し替え可。テスト用）。
emulate -L zsh
setopt pipe_fail
input="$(cat 2>/dev/null)" || exit 0
watch="${LANES_WATCH_GUARD_WATCH:-${0:A:h:h}/lanes-watch.sh}"
[[ -f "$watch" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
parsed="$(print -r -- "$input" | python3 -I -c 'import json,sys
try:
    d=json.load(sys.stdin)
except Exception:
    sys.exit(1)
print("1" if d.get("stop_hook_active") else "0")
print(d.get("transcript_path") or "")' 2>/dev/null)" || exit 0
active="${${(f)parsed}[1]}"; transcript="${${(f)parsed}[2]:-}"
[[ "$active" == 0 ]] || exit 0
[[ -n "$transcript" && -f "$transcript" && ! -L "$transcript" ]] || exit 0
python3 -I - "$transcript" <<'PY' 2>/dev/null || exit 0
import json, os, re, sys

# 引用符・エスケープ・行継続・コメント・リダイレクト・ヒアドキュメントを解釈した上で、コマンド区切りと括弧で分ける。
# 前置きの変数代入・ラッパーコマンド（env / exec / nohup / time / command / builtin / noglob / nice / caffeinate / eval）と
# そのオプション、シェル（zsh / bash / sh / dash / ksh）とそのオプションを剥がした実行対象が lanes-watch.sh で、
# -- より前の引数に --until-wake があるものだけを「見張りの起動」とみなす。
# grep・cat・echo・command -v・zsh -fn などの実行しない形は拾わず、前置きやシェルに未知のオプションがある迷う書き方は
# 0 引数と 1 引数の両方を試して見落とさない側（安全側）に倒す。
OPS = ("&&", "||", "|&", ";;&", ";;", ";&", "&>>", "&>", ">>", "<<<", "<<-", "<<", ">&", "<&", ">|", "<>",
       ";", "&", "|", "(", ")", "<", ">")
SEPS = {";", "&", "|", "&&", "||", "|&", "(", ")", ";;", ";&", ";;&"}
ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=", re.DOTALL)
KEYWORDS = {"{", "}", "!", "then", "else", "elif", "do", "while", "until", "if"}
SHELLS = {"zsh", "bash", "sh", "dash", "ksh"}
WRAP_SPEC = {
    "env": ("0iv", "uCPSa",
            {"--ignore-environment", "--null", "--debug", "--block-signal", "--default-signal", "--ignore-signal"},
            {"--unset", "--chdir", "--split-string", "--argv0"}),
    "exec": ("cl", "a", set(), set()),
    "nohup": ("", "", set(), set()),
    "time": ("plhvqa", "fo", {"--portability", "--verbose", "--quiet", "--append"}, {"--format", "--output"}),
    "command": ("p", "", set(), set()),
    "builtin": ("", "", set(), set()),
    "noglob": ("", "", set(), set()),
    "nice": ("", "n", set(), {"--adjustment"}),
    "caffeinate": ("dimsu", "tw", set(), set()),
}


def scan_ansi_single(text, i):
    buf, n = [], len(text)
    while i < n:
        c = text[i]
        if c == "'":
            return "".join(buf), i + 1
        if c == "\\" and i + 1 < n:
            buf.append(text[i + 1]); i += 2
        else:
            buf.append(c); i += 1
    return None, n


def scan_backtick(text, i, subs, in_dq=False):
    buf, n = [], len(text)
    while i < n:
        c = text[i]
        if c == "`":
            subs.append("".join(buf))
            return i + 1
        if c == "\\" and i + 1 < n:
            nxt = text[i + 1]
            if nxt in ("\\", "`", "$") or (in_dq and nxt == '"'):
                buf.append(nxt); i += 2; continue
        buf.append(c); i += 1
    return n


def scan_double(text, i, subs):
    buf, n = [], len(text)
    while i < n:
        if text.startswith("\\\n", i):
            i += 2; continue
        if text.startswith("\\\r\n", i):
            i += 3; continue
        c = text[i]
        if c == '"':
            return "".join(buf), i + 1
        if c == "\\" and i + 1 < n:
            nxt = text[i + 1]
            buf.append(nxt if nxt in ('"', "\\", "$", "`") else text[i:i + 2])
            i += 2
        elif text.startswith("$(", i):
            end = scan_subst(text, i + 2, subs)
            buf.append(text[i:end]); i = end
        elif c == "`":
            end = scan_backtick(text, i + 1, subs, in_dq=True)
            buf.append(text[i:end]); i = end
        else:
            buf.append(c); i += 1
    return None, n


def scan_subst(text, start, subs):
    i, n, depth, word_start = start, len(text), 1, True
    while i < n:
        if text.startswith("\\\n", i):
            i += 2; continue
        if text.startswith("\\\r\n", i):
            i += 3; continue
        c = text[i]
        if c == "\\" and i + 1 < n:
            i += 2; word_start = False
        elif text.startswith("$'", i):
            _, i = scan_ansi_single(text, i + 2); word_start = False
        elif c == "'":
            j = text.find("'", i + 1)
            i = n if j < 0 else j + 1; word_start = False
        elif c == '"':
            _, i = scan_double(text, i + 1, subs); word_start = False
        elif text.startswith("$(", i):
            i = scan_subst(text, i + 2, subs); word_start = False
        elif c == "`":
            i = scan_backtick(text, i + 1, subs); word_start = False
        elif c == "#" and word_start:
            j = text.find("\n", i)
            i = n if j < 0 else j; word_start = True
        elif c == "(":
            depth += 1; i += 1; word_start = True
        elif c == ")":
            depth -= 1
            if depth == 0:
                subs.append(text[start:i])
                return i + 1
            i += 1; word_start = True
        else:
            word_start = c in " \t\r\n;&|"
            i += 1
    return n


def tokenize(text):
    toks, subs, heredocs = [], [], []
    word, quoted, i, n = None, False, 0, len(text)
    expect_heredoc = None

    def flush():
        nonlocal word, quoted, expect_heredoc
        if word is not None:
            if expect_heredoc is not None:
                heredocs.append((expect_heredoc, word))
                expect_heredoc = None
            else:
                toks.append(("w", word))
            word, quoted = None, False

    while i < n:
        if text.startswith("\\\n", i):
            i += 2; continue
        if text.startswith("\\\r\n", i):
            i += 3; continue
        c = text[i]
        if c == "\\":
            if i + 1 >= n:
                word = None; break
            word = (word or "") + text[i + 1]; quoted = True; i += 2
        elif text.startswith("$'", i):
            s, i = scan_ansi_single(text, i + 2)
            if s is None:
                word = None; break
            word = (word or "") + s; quoted = True
        elif c == "'":
            j = text.find("'", i + 1)
            if j < 0:
                word = None; break
            word = (word or "") + text[i + 1:j]; quoted = True; i = j + 1
        elif c == '"':
            s, i = scan_double(text, i + 1, subs)
            if s is None:
                word = None; break
            word = (word or "") + s; quoted = True
        elif text.startswith(("$(", "<(", ">("), i):
            end = scan_subst(text, i + 2, subs)
            word = (word or "") + text[i:end]; i = end
        elif c == "`":
            end = scan_backtick(text, i + 1, subs)
            word = (word or "") + text[i:end]; i = end
        elif c == "#" and word is None:
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c in " \t\r":
            flush(); i += 1
        elif c == "\n":
            flush(); expect_heredoc = None
            toks.append(("op", ";"))
            i += 1
            for strip_tab, delim in heredocs:
                while i < n:
                    nl = text.find("\n", i)
                    line = text[i:n if nl < 0 else nl].rstrip("\r")
                    i = n if nl < 0 else nl + 1
                    if (line.lstrip("\t") if strip_tab else line) == delim:
                        break
            heredocs.clear()
        else:
            op = next((x for x in OPS if text.startswith(x, i)), None)
            if op is None:
                word = (word or "") + c; i += 1; continue
            if word is not None and not quoted and word.isdigit() and op[0] in "<>":
                word = None   # 2>&1 の 2 などはファイル記述子番号でありコマンド語ではない
            flush(); expect_heredoc = None
            if op in ("<<", "<<-"):
                expect_heredoc = (op == "<<-")
            else:
                toks.append(("op", op))
            i += len(op)
    flush()
    return toks, subs


def segments(toks):
    cur, skip = [], False
    for kind, val in toks:
        if skip:
            skip = False; continue
        if kind == "op":
            if val in SEPS:
                if cur:
                    yield tuple(cur); cur = []
            else:
                skip = True   # リダイレクト先の 1 語をコマンド語から外す
        else:
            cur.append(val)
    if cur:
        yield tuple(cur)


def is_watch_target(w, i):
    if i < len(w) and os.path.basename(w[i]) == "lanes-watch.sh":
        args = w[i + 1:]
        if "--" in args:
            args = args[:args.index("--")]
        return "--until-wake" in args
    return False


def runs_watch(cmd, depth=0):
    if depth > 5 or not isinstance(cmd, str):
        return False
    toks, subs = tokenize(cmd)
    for seg in segments(toks):
        if seg_runs_watch(seg, depth):
            return True
    return any(runs_watch(s, depth + 1) for s in subs)


def seg_runs_watch(seg, depth):
    memo = set()

    def check_wrap(prog, w, i):
        state = ("wrap", prog, w, i)
        if state in memo or i >= len(w):
            return False
        memo.add(state)
        flags, arg_flags, long_noarg, long_arg = WRAP_SPEC[prog]
        t = w[i]
        if t == "--":
            return check_head(w, i + 1)
        if prog == "env" and t == "-":
            return check_wrap(prog, w, i + 1)
        if prog == "nice" and re.fullmatch(r"[+-]\d+", t):
            return check_wrap(prog, w, i + 1)
        if t in ("--help", "--version"):
            return False
        if not t.startswith("-") or t == "-":
            return check_head(w, i)
        if t.startswith("--"):
            name, eq, val = t.partition("=")
            if prog == "env" and name == "--split-string":
                if not eq:
                    if i + 1 >= len(w):
                        return False
                    val, nxt = w[i + 1], i + 2
                else:
                    nxt = i + 1
                if depth > 5:
                    return False
                extra = tuple(v for k, v in tokenize(val)[0] if k == "w")
                return seg_runs_watch(("env",) + extra + w[nxt:], depth + 1)
            if name in long_noarg:
                return check_wrap(prog, w, i + 1)
            if name in long_arg:
                return check_wrap(prog, w, i + (1 if eq else 2))
            if eq:
                return check_wrap(prog, w, i + 1)
            return check_wrap(prog, w, i + 1) or check_wrap(prog, w, i + 2)
        if prog == "command" and ("v" in t[1:] or "V" in t[1:]):
            return False
        chars = t[1:]
        for idx, ch in enumerate(chars):
            if ch in flags:
                continue
            if ch in arg_flags:
                rest_arg = chars[idx + 1:]
                if prog == "env" and ch == "S":
                    if not rest_arg:
                        if i + 1 >= len(w):
                            return False
                        rest_arg, nxt = w[i + 1], i + 2
                    else:
                        nxt = i + 1
                    if depth > 5:
                        return False
                    extra = tuple(v for k, v in tokenize(rest_arg)[0] if k == "w")
                    return seg_runs_watch(("env",) + extra + w[nxt:], depth + 1)
                return check_wrap(prog, w, i + (1 if rest_arg else 2))
            return check_wrap(prog, w, i + 1) or check_wrap(prog, w, i + 2)
        return check_wrap(prog, w, i + 1)

    def check_shell(prog, w, i, has_c, has_s):
        state = ("sh", prog, w, i, has_c, has_s)
        if state in memo or i >= len(w):
            return False
        memo.add(state)
        t = w[i]
        if t in ("--", "-"):
            return check_shell_operand(w, i + 1, has_c, has_s)
        if t in ("--help", "--version", "--noexec"):
            return False
        if t == "--command":
            return check_shell(prog, w, i + 1, True, has_s)
        if t.startswith("--"):
            name, eq, _ = t.partition("=")
            if name in ("--rcfile", "--init-file"):
                return check_shell(prog, w, i + (1 if eq else 2), has_c, has_s)
            if name in ("--login", "--norc", "--noprofile", "--posix", "--restricted", "--interactive"):
                return check_shell(prog, w, i + 1, has_c, has_s)
            if eq:
                return check_shell(prog, w, i + 1, has_c, has_s)
            return check_shell(prog, w, i + 1, has_c, has_s) or check_shell(prog, w, i + 2, has_c, has_s)
        if t[0] in "-+" and len(t) > 1:
            sign, chars = t[0], t[1:]
            for idx, ch in enumerate(chars):
                if sign == "-" and ch == "n":
                    return False
                if sign == "-" and ch == "c":
                    has_c = True
                elif sign == "-" and ch == "s":
                    has_s = True
                elif ch == "o" or (prog == "bash" and ch == "O"):
                    opt_name = chars[idx + 1:]
                    if opt_name:
                        if sign == "-" and ch == "o" and opt_name == "noexec":
                            return False
                        return check_shell(prog, w, i + 1, has_c, has_s)
                    if i + 1 >= len(w) or (sign == "-" and ch == "o" and w[i + 1] == "noexec"):
                        return False
                    return check_shell(prog, w, i + 2, has_c, has_s)
                elif not ch.isalnum():
                    return check_shell(prog, w, i + 1, has_c, has_s) or check_shell(prog, w, i + 2, has_c, has_s)
            return check_shell(prog, w, i + 1, has_c, has_s)
        return check_shell_operand(w, i, has_c, has_s)

    def check_shell_operand(w, i, has_c, has_s):
        if i >= len(w):
            return False
        if has_c:
            return runs_watch(w[i], depth + 1)
        if has_s:
            return False
        return is_watch_target(w, i)

    def check_head(w, i):
        state = ("head", w, i)
        if state in memo:
            return False
        memo.add(state)
        while i < len(w) and w[i] in KEYWORDS:
            i += 1
        while i < len(w) and ASSIGN_RE.match(w[i]):
            i += 1
        if i >= len(w):
            return False
        prog = os.path.basename(w[i])
        if prog == "eval":
            rest = w[i + 1:]
            if rest and rest[0] == "--":
                rest = rest[1:]
            return runs_watch(" ".join(rest), depth + 1)
        if prog in WRAP_SPEC:
            return check_wrap(prog, w, i + 1)
        if prog in SHELLS:
            return check_shell(prog, w, i + 1, False, False)
        return is_watch_target(w, i)

    return check_head(seg, 0)


for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    try:
        d = json.loads(line)
    except ValueError:
        continue
    c = (d.get("message") or {}).get("content") if isinstance(d, dict) else None
    if not isinstance(c, list):
        continue
    for b in c:
        if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("name") == "Bash":
            cmd = (b.get("input") or {}).get("command")
            if isinstance(cmd, str) and runs_watch(cmd):
                sys.exit(0)
sys.exit(1)
PY
out="$(zsh -f "$watch" --check 2>/dev/null)"; rc=$?
first="${${(f)out}[1]:-}"
[[ "$first" == "WATCH OK"* ]] && exit 0
# --check が全く動かない（出力が無い）ときは判断できないので止めない
[[ -n "$first" ]] || exit 0
running="$(print -r -- "$out" | sed -n 's/^LANES RUNNING \([0-9][0-9]*\).*/\1/p' | head -1)"
waiting="$(print -r -- "$out" | sed -n 's/^直近[0-9]*分 DONE（次工程待ち）: \([0-9][0-9]*\) 件.*/\1/p' | head -1)"
(( ${running:-0} > 0 || ${waiting:-0} > 0 )) || exit 0
python3 -I -c 'import json,sys
first, running, waiting, watch = sys.argv[1:5]
reason = (f"見張りが止まっている（{first}）のに、動いているレーンが {running} 本、次工程待ちが {waiting} 件ある。"
          f"返事を終える前に `zsh -f {watch} --until-wake` をバックグラウンドで起動し直し、"
          "次工程待ちのレーンがあれば次の作業へつなぐこと。")
print(json.dumps({"decision": "block", "reason": reason}, ensure_ascii=False))' "$first" "${running:-0}" "${waiting:-0}" "$watch" || exit 0
exit 0
