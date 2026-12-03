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

# 引用符・エスケープ・行継続・パラメータ展開・コメント・リダイレクト・ヒアドキュメントを解釈した上で、
# 関数の定義本体を除き、コマンド区切りと括弧で分ける。前置きの変数代入・ラッパーコマンド
# （env / exec / nohup / time / command / builtin / noglob / nocorrect / nice / caffeinate / eval）と
# そのオプション、シェル（zsh / bash / sh / dash / ksh）とそのオプションを剥がした実行対象が lanes-watch.sh で、
# -- より前の引数に --until-wake（argparse が受け付ける省略形を含む）があるものだけを「見張りの起動」とみなす。
# grep・cat・echo・command -v・zsh -fn / -o no_exec・関数定義などの実行しない形は拾わず、前置きやシェルに
# 未知のオプションがある迷う書き方は 0 引数と 1 引数の両方を試して見落とさない側（安全側）に倒す。
OPS = ("&&", "||", "|&", ";;&", ";;", ";&", "&>>", "&>", ">>", "<<<", "<<-", "<<", ">&", "<&", ">|", "<>",
       ";", "&", "|", "(", ")", "<", ">")
SEPS = {";", "\n", "&", "|", "&&", "||", "|&", "(", ")", ";;", ";&", ";;&"}
ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=", re.DOTALL)
KEYWORDS = {"{", "}", "!", "then", "else", "elif", "do", "while", "until", "if", "function"}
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
    "nocorrect": ("", "", set(), set()),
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


def scan_backtick(text, i, wsubs, in_dq=False):
    buf, n = [], len(text)
    while i < n:
        c = text[i]
        if c == "`":
            wsubs.append("".join(buf))
            return "", i + 1
        if c == "\\" and i + 1 < n:
            nxt = text[i + 1]
            if nxt in ("\\", "`", "$") or (in_dq and nxt == '"'):
                buf.append(nxt); i += 2; continue
        buf.append(c); i += 1
    return None, n


def scan_param(text, i, wsubs, in_dq=False):
    start, n, depth = i - 2, len(text), 1
    while i < n:
        if text.startswith("\\\n", i):
            i += 2; continue
        if text.startswith("\\\r\n", i):
            i += 3; continue
        c = text[i]
        if c == "\\":
            if i + 1 >= n:
                return None, n
            i += 2
        elif not in_dq and text.startswith("$'", i):
            s, i = scan_ansi_single(text, i + 2)
            if s is None:
                return None, n
        elif not in_dq and c == "'":
            j = text.find("'", i + 1)
            if j < 0:
                return None, n
            i = j + 1
        elif c == '"':
            s, i = scan_double(text, i + 1, wsubs)
            if s is None:
                return None, n
        elif text.startswith("$(", i) or (not in_dq and text.startswith(("<(", ">("), i)):
            sub_toks, end, closed = tokenize(text, i + 2, stop_paren=True)
            if not closed:
                return None, n
            wsubs.append(sub_toks); i = end
        elif c == "`":
            bt, i = scan_backtick(text, i + 1, wsubs, in_dq=in_dq)
            if bt is None:
                return None, n
        elif text.startswith("${", i):
            depth += 1; i += 2
        elif c == "}":
            depth -= 1; i += 1
            if depth == 0:
                return text[start:i], i
        else:
            i += 1
    return None, n


def scan_double(text, i, wsubs):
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
        elif text.startswith("${", i):
            s, i = scan_param(text, i + 2, wsubs, in_dq=True)
            if s is None:
                return None, n
            buf.append(s)
        elif text.startswith("$(", i):
            sub_toks, end, closed = tokenize(text, i + 2, stop_paren=True)
            if not closed:
                return None, n
            wsubs.append(sub_toks)
            buf.append(text[i:end]); i = end
        elif c == "`":
            bt, end = scan_backtick(text, i + 1, wsubs, in_dq=True)
            if bt is None:
                return None, n
            buf.append(text[i:end]); i = end
        else:
            buf.append(c); i += 1
    return None, n


def tokenize(text, start=0, stop_paren=False):
    toks, heredocs = [], []
    word, quoted, wsubs = None, False, []
    i, n, paren_depth = start, len(text), 0
    expect_heredoc = None

    def add(s):
        nonlocal word
        if word is None:
            word = [s]
        else:
            word.append(s)

    def flush():
        nonlocal word, quoted, wsubs, expect_heredoc
        if word is not None:
            joined = "".join(word)
            if expect_heredoc is not None:
                heredocs.append((expect_heredoc, joined))
                expect_heredoc = None
            else:
                toks.append(("w", joined, quoted, wsubs))
            word, quoted, wsubs = None, False, []

    while i < n:
        if text.startswith("\\\n", i):
            i += 2; continue
        if text.startswith("\\\r\n", i):
            i += 3; continue
        c = text[i]
        if c == "\\":
            if i + 1 >= n:
                word, wsubs = None, []; break
            add(text[i + 1]); quoted = True; i += 2
        elif text.startswith("$'", i):
            s, i = scan_ansi_single(text, i + 2)
            if s is None:
                word, wsubs = None, []; break
            add(s); quoted = True
        elif c == "'":
            j = text.find("'", i + 1)
            if j < 0:
                word, wsubs = None, []; break
            add(text[i + 1:j]); quoted = True; i = j + 1
        elif c == '"':
            s, i = scan_double(text, i + 1, wsubs)
            if s is None:
                word, wsubs = None, []; break
            add(s); quoted = True
        elif text.startswith("${", i):
            s, i = scan_param(text, i + 2, wsubs, in_dq=False)
            if s is None:
                word, wsubs = None, []; break
            add(s)
        elif text.startswith(("$(", "<(", ">("), i):
            sub_toks, end, closed = tokenize(text, i + 2, stop_paren=True)
            if not closed:
                word, wsubs = None, []; break
            wsubs.append(sub_toks)
            add(text[i:end]); i = end
        elif c == "`":
            bt, end = scan_backtick(text, i + 1, wsubs, in_dq=False)
            if bt is None:
                word, wsubs = None, []; break
            add(text[i:end]); i = end
        elif c == "#" and word is None:
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c in " \t\r":
            flush(); i += 1
        elif c == "\n":
            flush(); expect_heredoc = None
            toks.append(("op", "\n"))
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
                add(c); i += 1; continue
            if word is not None and not quoted and not wsubs and "".join(word).isdigit() and op[0] in "<>":
                word = None   # 2>&1 の 2 などはファイル記述子番号でありコマンド語ではない
            flush(); expect_heredoc = None
            if stop_paren and op == ")" and paren_depth == 0:
                return toks, i + 1, True
            if op == "(":
                paren_depth += 1
            elif op == ")" and paren_depth > 0:
                paren_depth -= 1
            if op in ("<<", "<<-"):
                expect_heredoc = (op == "<<-")
            else:
                toks.append(("op", op))
            i += len(op)
    flush()
    return toks, i, False


def is_bare_word(tk, target=None):
    return tk[0] == "w" and not tk[2] and (target is None or tk[1] == target)


def skip_newlines(toks, idx):
    while idx < len(toks) and toks[idx] == ("op", "\n"):
        idx += 1
    return idx


def strip_func_defs(toks):
    out = []
    i, n, cmd_start, skip_redir = 0, len(toks), True, False
    while i < n:
        tk = toks[i]
        if skip_redir:
            out.append(tk); skip_redir = False; i += 1; continue
        if cmd_start:
            m = None
            if (tk[0] == "w" and tk[1] and not (not tk[2] and tk[1] in KEYWORDS)
                    and i + 2 < n and toks[i + 1] == ("op", "(") and toks[i + 2] == ("op", ")")):
                m = skip_newlines(toks, i + 3)
            elif is_bare_word(tk, "function") and i + 1 < n and toks[i + 1][0] == "w" and not is_bare_word(toks[i + 1], "{"):
                j = i + 2
                if j + 1 < n and toks[j] == ("op", "(") and toks[j + 1] == ("op", ")"):
                    j += 2
                m = skip_newlines(toks, j)
            if m is not None and m < n and (is_bare_word(toks[m], "{") or toks[m] == ("op", "(")):
                if toks[m] == ("op", "("):
                    depth, j = 1, m + 1
                    while j < n and depth > 0:
                        if toks[j] == ("op", "("):
                            depth += 1
                        elif toks[j] == ("op", ")"):
                            depth -= 1
                        j += 1
                else:
                    depth, j, b_start, b_redir = 1, m + 1, True, False
                    while j < n and depth > 0:
                        bt = toks[j]
                        if b_redir:
                            b_redir = False
                        elif bt[0] == "op":
                            if bt[1] in SEPS:
                                b_start = True
                            else:
                                b_redir = True
                        elif is_bare_word(bt, "}"):
                            depth -= 1; b_start = True
                        elif b_start and is_bare_word(bt, "{"):
                            depth += 1; b_start = True
                        elif b_start and not bt[2] and (bt[1] in KEYWORDS or ASSIGN_RE.match(bt[1])):
                            b_start = True
                        else:
                            b_start = False
                        j += 1
                while j < n and toks[j][0] == "op" and toks[j][1] not in SEPS:
                    j += 2 if (j + 1 < n and toks[j + 1][0] == "w") else 1
                i = j; cmd_start = True; continue
        out.append(tk)
        if tk[0] == "op":
            if tk[1] in SEPS:
                cmd_start = True
            else:
                skip_redir = True
        elif cmd_start and not tk[2] and (tk[1] in KEYWORDS or ASSIGN_RE.match(tk[1])):
            cmd_start = True
        else:
            cmd_start = False
        i += 1
    return out


def segments(toks):
    cur, skip = [], False
    for tk in toks:
        if skip:
            skip = False; continue
        if tk[0] == "op":
            if tk[1] in SEPS:
                if cur:
                    yield tuple(cur); cur = []
            else:
                skip = True   # リダイレクト先の 1 語をコマンド語から外す
        else:
            cur.append(tk[1])
    if cur:
        yield tuple(cur)


def is_watch_target(w, i):
    if i < len(w) and os.path.basename(w[i]) == "lanes-watch.sh":
        args = w[i + 1:]
        if "--" in args:
            args = args[:args.index("--")]
        return any(len(a) >= 3 and "--until-wake".startswith(a) for a in args)
    return False


def is_noexec(opt):
    return opt.lower().replace("_", "").replace("-", "") == "noexec"


def toks_run_watch(toks, depth):
    if depth > 5:
        return False
    toks = strip_func_defs(toks)
    for seg in segments(toks):
        if seg_runs_watch(seg, depth):
            return True
    for tk in toks:
        if tk[0] == "w":
            for sub in tk[3]:
                if (toks_run_watch(sub, depth + 1) if isinstance(sub, list) else runs_watch(sub, depth + 1)):
                    return True
    return False


def runs_watch(cmd, depth=0):
    if depth > 5 or not isinstance(cmd, str):
        return False
    toks, _, _ = tokenize(cmd)
    return toks_run_watch(toks, depth)


def seg_runs_watch(seg, depth):
    memo = set()

    def split_env(w, val, nxt):
        if depth > 5:
            return False
        sub_toks = tokenize(val)[0]
        extra = tuple(tk[1] for tk in sub_toks if tk[0] == "w")
        if seg_runs_watch(("env",) + extra + w[nxt:], depth + 1):
            return True
        return any(
            toks_run_watch(sub, depth + 1) if isinstance(sub, list) else runs_watch(sub, depth + 1)
            for tk in sub_toks if tk[0] == "w" for sub in tk[3]
        )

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
                return split_env(w, val, nxt)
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
                    return split_env(w, rest_arg, nxt)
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
        if t in ("--help", "--version") or (t.startswith("--") and is_noexec(t[2:])):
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
        if len(t) > 1 and t[0] in "-+":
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
                        if sign == "-" and ch == "o" and is_noexec(opt_name):
                            return False
                        return check_shell(prog, w, i + 1, has_c, has_s)
                    if i + 1 >= len(w) or (sign == "-" and ch == "o" and is_noexec(w[i + 1])):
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
    except Exception:
        continue
    msg = d.get("message") if isinstance(d, dict) else None
    c = msg.get("content") if isinstance(msg, dict) else None
    if not isinstance(c, list):
        continue
    for b in c:
        try:
            if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("name") == "Bash":
                inp = b.get("input")
                cmd = inp.get("command") if isinstance(inp, dict) else None
                if isinstance(cmd, str) and runs_watch(cmd):
                    sys.exit(0)
        except Exception:
            continue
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
