#!/bin/zsh -f
# 互換性の約束（docs/compatibility.md の contract ブロック・lanes/tests/compat-baseline.txt）とコードの整合テスト。
# 使い方: zsh -f lanes/tests/test-compat-contract.sh [<検査対象のキットルート>]
# 確かめること（名前のうっかり変更の検出。枝ごとの取りこぼしは selftest.sh の振る舞いテストと人のレビューで見る）:
#   1. ベースライン（lanes/tests/compat-baseline.txt）:
#      - 写しにある約束行がすべて docs/compatibility.md の contract 囲みに残っている（追加は可、削除・変更は赤）
#   2. 前向き（一覧 → コード・既存テスト、全 7 種別: entry / setting / env / option / exit / record / internal）:
#      - entry    : 通常のファイルとして実在し、かつ実行権限がある
#      - setting  : lanes/lanes.env が既存値を捨てない展開で読む（例外キーは lanes/_common.sh が設定ファイルのみから読む）。
#                   テストファイル付きの行は、そのファイルが実在する selftest 対象（tests/test-*.sh・lanes/tests/test-*.sh）である
#      - env      : 名指ししたファイルが export / typeset -gx / コマンド前置代入でその環境変数を渡している
#      - option   : 入口と受け手が引数として解釈し、組み立て直して渡す入口では配列代入単位で渡す側の綴りも一致する。
#                   Python は ast で add_argument / ArgumentParser と引数比較（== / in、その式が参照したモジュール直下の定数を含む）を見る
#      - exit     : 入口が entry にあり、名指しした振る舞いテストが実在する selftest 対象である
#      - record   : 記録の語を書く文字列が、読む側の使う先頭の形（画面 QA の判定語は語全体）でソースに残っている
#   3. 逆向き（コード → 一覧）:
#      - docs/config.md の表の設定キーと lanes/lanes.env の既定値定義キーが、すべて setting か internal setting にある
#      - 全入口（および "$@" 丸ごと委譲先の .py）が解釈するオプションが、すべて option か internal option にある
#   4. 検査器自体の破壊・非破壊試験（小さな固定見本キットで赤・緑を確かめる）
# 本物の CLI・ネットワークには触らず、入口を起動せずにソースを読んで確かめる。構成（LANES_TOOLS）には左右されない。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate

SELF="${0:A}"
DEFAULT_KIT="${SELF:h:h:h}"
TARGET_KIT="${1:-${DEFAULT_KIT}}"
(( $# <= 1 )) || { print -u2 -- "ERROR: 引数は検査対象のキットルート 1 つまで"; exit 2; }
[[ -d "${TARGET_KIT}" ]] || { print -u2 -- "FAIL [docs/compatibility.md:1] kit: ディレクトリが無い: ${TARGET_KIT}"; exit 1; }
TARGET_KIT="${TARGET_KIT:A}"

PY_BIN=/Library/Developer/CommandLineTools/usr/bin/python3
[[ -f "${PY_BIN}" && -x "${PY_BIN}" ]] || PY_BIN=python3

check_kit() {
  local kit_dir="$1"
  "${PY_BIN}" -I - "${kit_dir}" <<'PY'
import ast
import os
import re
import stat
import sys

kit = sys.argv[1]
compat_rel = "docs/compatibility.md"
compat_path = os.path.join(kit, compat_rel)
baseline_rel = "lanes/tests/compat-baseline.txt"
baseline_path = os.path.join(kit, baseline_rel)
errors = []


def fail(loc, item, why):
    errors.append(f"FAIL [{loc}] {item}: {why}")


def is_regular_file(path):
    try:
        st = os.lstat(path)
    except OSError:
        return False
    return stat.S_ISREG(st.st_mode)


def is_executable_regular_file(path):
    try:
        st = os.lstat(path)
    except OSError:
        return False
    return stat.S_ISREG(st.st_mode) and bool(st.st_mode & 0o111) and os.access(path, os.X_OK)


if not is_regular_file(compat_path):
    fail(f"{compat_rel}:1", "contract", "約束の文書（docs/compatibility.md）が通常のファイルとして存在しない")
    for e in errors:
        print(e, file=sys.stderr)
    sys.exit(1)

compat_lines = open(compat_path, encoding="utf-8").read().splitlines()

# ---- contract ブロックの読み取り（7 種別固定: entry / setting / env / option / exit / record / internal）----
in_block = False
block_start = 0
block_count = 0
seen_items = {}
promised_lines = set()

entries = {}           # file -> lineno
settings = {}          # key -> (lineno, is_internal, test_rel)
envs = []              # (lineno, file, name)
options = {}           # (entry, opt) -> (lineno, is_internal, receivers_tuple)
exits = {}             # (entry, int_code) -> (lineno, test_rel)
records = []           # (lineno, file, token)

VAR_NAME_RE = re.compile(r"^[A-Z][A-Z0-9_]*$")
OPT_TOKEN_RE = re.compile(r"^-(?:[A-Za-z0-9]|-[A-Za-z0-9_][A-Za-z0-9_-]*)$")
SELFTEST_TARGET_RE = re.compile(r"^(?:lanes/)?tests/test-[A-Za-z0-9_.-]+\.sh$")
SELF_TEST_REL = "lanes/tests/test-compat-contract.sh"

for idx, raw in enumerate(compat_lines, 1):
    stripped = raw.strip()
    if not in_block:
        if stripped == "```contract":
            in_block = True
            block_start = idx
            block_count += 1
        continue
    if stripped == "```":
        in_block = False
        continue
    if not stripped:
        fail(f"{compat_rel}:{idx}", "contract", "contract 囲みの中に空行がある（1 行 1 項目で書く）")
        continue
    if stripped in seen_items:
        fail(f"{compat_rel}:{idx}", stripped, f"{compat_rel}:{seen_items[stripped]} と重複している")
        continue
    seen_items[stripped] = idx

    parts = stripped.split()
    kind = parts[0]
    if kind != "internal":
        promised_lines.add(stripped)

    if kind == "entry":
        if len(parts) != 2:
            fail(f"{compat_rel}:{idx}", stripped, "entry は 'entry <相対パス>' の 2 語で書く")
            continue
        entries[parts[1]] = idx
    elif kind == "setting":
        if len(parts) not in (2, 3) or not VAR_NAME_RE.fullmatch(parts[1]):
            fail(f"{compat_rel}:{idx}", stripped, "setting は 'setting <KEY> [<守るテスト>]' の形で書く")
            continue
        if parts[1] in settings:
            fail(f"{compat_rel}:{idx}", stripped, "同じキーが internal と重複している")
            continue
        settings[parts[1]] = (idx, False, parts[2] if len(parts) == 3 else "")
    elif kind == "env":
        if len(parts) != 3 or not VAR_NAME_RE.fullmatch(parts[2]):
            fail(f"{compat_rel}:{idx}", stripped, "env は 'env <ファイル> <環境変数名>' の 3 語で書く")
            continue
        envs.append((idx, parts[1], parts[2]))
    elif kind == "option":
        if len(parts) < 3 or not OPT_TOKEN_RE.fullmatch(parts[2]):
            fail(f"{compat_rel}:{idx}", stripped, "option は 'option <入口> <オプション> [<受け手>...]' で書く")
            continue
        if (parts[1], parts[2]) in options:
            fail(f"{compat_rel}:{idx}", stripped, "同じオプションが internal と重複している")
            continue
        options[(parts[1], parts[2])] = (idx, False, tuple(parts[3:]))
    elif kind == "exit":
        if len(parts) != 4 or not re.fullmatch(r"\d+", parts[2]):
            fail(f"{compat_rel}:{idx}", stripped, "exit は 'exit <入口> <非負整数> <守るテスト>' の 4 語で書く")
            continue
        key = (parts[1], int(parts[2]))
        if key in exits:
            fail(f"{compat_rel}:{idx}", stripped, "同じ入口・終了コードの exit 行が重複している")
            continue
        exits[key] = (idx, parts[3])
    elif kind == "record":
        rec_parts = stripped.split(None, 2)
        if len(rec_parts) < 3 or not rec_parts[2]:
            fail(f"{compat_rel}:{idx}", stripped, "record は 'record <ファイル> <語>' の形で書く")
            continue
        records.append((idx, rec_parts[1], rec_parts[2]))
    elif kind == "internal":
        if len(parts) == 3 and parts[1] == "setting" and VAR_NAME_RE.fullmatch(parts[2]):
            if parts[2] in settings:
                fail(f"{compat_rel}:{idx}", stripped, "同じキーが setting と重複している")
                continue
            settings[parts[2]] = (idx, True, "")
        elif len(parts) >= 4 and parts[1] == "option" and OPT_TOKEN_RE.fullmatch(parts[3]):
            if (parts[2], parts[3]) in options:
                fail(f"{compat_rel}:{idx}", stripped, "同じオプションが option と重複している")
                continue
            options[(parts[2], parts[3])] = (idx, True, tuple(parts[4:]))
        else:
            fail(
                f"{compat_rel}:{idx}",
                stripped,
                "internal は 'internal setting <KEY>' または 'internal option <入口> <オプション> [<受け手>...]' で書く",
            )
    else:
        fail(f"{compat_rel}:{idx}", stripped, f"未知の項目種別 '{kind}'（使えるのは entry / setting / env / option / exit / record / internal の 7 種のみ）")

if in_block:
    fail(f"{compat_rel}:{block_start}", "```contract", "閉じていない contract 囲みがある")
has_promised_setting = any(not v[1] for v in settings.values())
has_promised_option = any(not v[1] for v in options.values())
if (
    block_count == 0
    or not has_promised_setting
    or not envs
    or not entries
    or not has_promised_option
    or not exits
    or not records
):
    fail(
        f"{compat_rel}:1",
        "contract",
        "contract 囲みの必須種別（setting / env / entry / option / exit / record）が揃っていない",
    )


def verify_selftest_target(lineno, item_label, test_rel):
    """名指しされた振る舞いテストが実在する通常ファイルであり、かつ selftest.sh の対象（tests/test-*.sh・lanes/tests/test-*.sh）であることだけを確かめる。"""
    if test_rel == SELF_TEST_REL or not SELFTEST_TARGET_RE.fullmatch(test_rel):
        fail(
            f"{compat_rel}:{lineno}",
            item_label,
            f"守るテスト {test_rel} が selftest.sh の実行対象（tests/test-*.sh または lanes/tests/test-*.sh）ではない",
        )
        return False
    if not is_regular_file(os.path.join(kit, test_rel)):
        fail(
            f"{compat_rel}:{lineno}",
            item_label,
            f"守るテスト {test_rel} が通常のファイルとして存在しない",
        )
        return False
    return True


# ---- ベースライン（compat-baseline.txt）の包含検査 ----
if not is_regular_file(baseline_path):
    fail(f"{baseline_rel}:1", "baseline", f"約束の写し（{baseline_rel}）が通常のファイルとして存在しない")
else:
    base_seen = {}
    base_count = 0
    for b_idx, b_raw in enumerate(open(baseline_path, encoding="utf-8").read().splitlines(), 1):
        bs = b_raw.strip()
        if bs.startswith("#"):
            continue
        if not bs:
            fail(f"{baseline_rel}:{b_idx}", "baseline", "compat-baseline.txt に空行がある")
            continue
        if bs.startswith("internal "):
            fail(f"{baseline_rel}:{b_idx}", bs, "compat-baseline.txt に約束しない internal 行は入れない")
            continue
        if bs in base_seen:
            fail(f"{baseline_rel}:{b_idx}", bs, f"{baseline_rel}:{base_seen[bs]} と重複している")
            continue
        base_seen[bs] = b_idx
        base_count += 1
        if bs not in promised_lines:
            fail(f"{baseline_rel}:{b_idx}", bs, f"写しにある約束が {compat_rel} の contract 囲みから消えている")
    if base_count == 0:
        fail(f"{baseline_rel}:1", "baseline", "compat-baseline.txt に約束の行が 1 件も無い")


# ---- 共通のソース読み取り部品（クォート外のコメント除去・配列代入結合・ヒアドキュメント分離）----
def strip_comment_outside_quotes(line):
    out = []
    in_sq = in_dq = esc = False
    for i, ch in enumerate(line):
        if esc:
            out.append(ch)
            esc = False
            continue
        if ch == "\\" and not in_sq:
            out.append(ch)
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
            out.append(ch)
            continue
        if ch == '"' and not in_sq:
            in_dq = not in_dq
            out.append(ch)
            continue
        if ch == "#" and not in_sq and not in_dq and (i == 0 or line[i - 1].isspace()):
            break
        out.append(ch)
    return "".join(out)


def mask_quotes(line):
    """クォート内の文字列を空白に置き換えた骨格を返す。"""
    out = []
    in_sq = in_dq = esc = False
    for ch in line:
        if esc:
            out.append(" " if (in_sq or in_dq) else ch)
            esc = False
            continue
        if ch == "\\" and not in_sq:
            out.append(" " if in_dq else ch)
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
            out.append("'")
            continue
        if ch == '"' and not in_sq:
            in_dq = not in_dq
            out.append('"')
            continue
        out.append(" " if (in_sq or in_dq) else ch)
    return "".join(out)


def has_unclosed_array_assign(mk_text):
    """クォート外の配列代入 VAR=(... / VAR+=(... の丸括弧がまだ閉じていなければ True。"""
    pos = 0
    while True:
        m = re.search(r"\b[A-Za-z_][A-Za-z0-9_]*\+?=\(", mk_text[pos:])
        if not m:
            return False
        open_idx = pos + m.end() - 1
        depth = 0
        closed = False
        for k in range(open_idx, len(mk_text)):
            if mk_text[k] == "(":
                depth += 1
            elif mk_text[k] == ")":
                depth -= 1
                if depth == 0:
                    pos = k + 1
                    closed = True
                    break
        if not closed:
            return True


def iter_array_appends(cl_text, mk_text):
    """論理行内の ARR+=(...) を閉じ括弧まで 1 回の代入として走査し、(arr_name, inner_cl) を返す。"""
    pos = 0
    while True:
        m = re.search(r"\b([A-Za-z_][A-Za-z0-9_]*)\+=\(", mk_text[pos:])
        if not m:
            break
        arr_name = m.group(1)
        open_idx = pos + m.end() - 1
        depth = 0
        close_idx = -1
        for k in range(open_idx, len(mk_text)):
            if mk_text[k] == "(":
                depth += 1
            elif mk_text[k] == ")":
                depth -= 1
                if depth == 0:
                    close_idx = k
                    break
        if close_idx < 0:
            break
        yield arr_name, cl_text[open_idx + 1 : close_idx]
        pos = close_idx + 1


def split_clauses_outside_quotes(line):
    clauses = []
    cur = []
    in_sq = in_dq = esc = False
    i = 0
    while i < len(line):
        ch = line[i]
        if esc:
            cur.append(ch)
            esc = False
            i += 1
            continue
        if ch == "\\" and not in_sq:
            cur.append(ch)
            esc = True
            i += 1
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
            cur.append(ch)
            i += 1
            continue
        if ch == '"' and not in_sq:
            in_dq = not in_dq
            cur.append(ch)
            i += 1
            continue
        if not in_sq and not in_dq:
            if line[i : i + 2] in ("&&", "||"):
                clauses.append("".join(cur))
                cur = []
                i += 2
                continue
            if ch in (";", "|"):
                clauses.append("".join(cur))
                cur = []
                i += 1
                continue
        cur.append(ch)
        i += 1
    clauses.append("".join(cur))
    return clauses


def find_heredoc_tag(cleaned_line, remaining_lines):
    skel = mask_quotes(cleaned_line)
    for m in re.finditer(r"(?<!<)<<(-?)\s*", skel):
        if cleaned_line[m.start() : m.start() + 3] == "<<<":
            continue
        strip_tabs = m.group(1) == "-"
        rest = cleaned_line[m.end() :]
        tm = re.match(r"""^(?:'([A-Za-z_][A-Za-z0-9_]*)'|"([A-Za-z_][A-Za-z0-9_]*)"|([A-Za-z_][A-Za-z0-9_]*))""", rest)
        if not tm:
            continue
        tag = tm.group(1) or tm.group(2) or tm.group(3)
        for rl in remaining_lines:
            cand = rl.lstrip("\t") if strip_tabs else rl
            if cand == tag:
                return tag, strip_tabs
    return None, False


def extract_single_quoted_py_chunks(raw_text):
    """関数名に頼らず、複数行シングルクォート内の埋め込み Python ソース（import sys/argparse 等を含む有効 AST）を抽出する。"""
    chunks = []
    in_sq = in_dq = esc = False
    sq_start_line = 0
    sq_buf = []
    line_no = 1
    i = 0
    n = len(raw_text)
    while i < n:
        ch = raw_text[i]
        if not in_sq and not in_dq and ch == "#":
            if i == 0 or raw_text[i - 1] in (" ", "\t", "\n"):
                while i < n and raw_text[i] != "\n":
                    i += 1
                continue
        if esc:
            if in_sq:
                sq_buf.append(ch)
            if ch == "\n":
                line_no += 1
            esc = False
            i += 1
            continue
        if ch == "\\" and not in_sq:
            esc = True
            i += 1
            continue
        if ch == '"' and not in_sq:
            in_dq = not in_dq
            i += 1
            continue
        if ch == "'" and not in_dq:
            if not in_sq:
                in_sq = True
                sq_start_line = line_no
                sq_buf = []
            else:
                in_sq = False
                cand = "".join(sq_buf)
                if cand.count("\n") >= 3:
                    try:
                        tree = ast.parse(cand)
                    except SyntaxError:
                        tree = None
                    if tree is not None:
                        imported = set()
                        for node in ast.walk(tree):
                            if isinstance(node, ast.Import):
                                for alias in node.names:
                                    imported.add(alias.name.split(".")[0])
                            elif isinstance(node, ast.ImportFrom) and node.module:
                                imported.add(node.module.split(".")[0])
                        if imported & {"sys", "argparse"}:
                            chunks.append((sq_start_line, cand))
            i += 1
            continue
        if in_sq:
            sq_buf.append(ch)
        if ch == "\n":
            line_no += 1
        i += 1
    return chunks


SHELL_PARSE_CACHE = {}


def parse_shell_file(rel):
    """シェルスクリプトを走査し、(sh_lines[(lineno, cleaned, masked)], heredocs[(lineno, header_cleaned, body_lines)], embedded_py[(lineno, py_src)]) を返す。"""
    if rel in SHELL_PARSE_CACHE:
        return SHELL_PARSE_CACHE[rel]
    path = os.path.join(kit, rel)
    raw = open(path, encoding="utf-8").read()
    lines = raw.splitlines()
    sh_lines = []
    heredocs = []
    i = 0
    while i < len(lines):
        line = lines[i]
        lineno = i + 1
        if line.lstrip().startswith("#"):
            i += 1
            continue
        logical = line
        end_i = i
        while True:
            cl_try = "\n".join(strip_comment_outside_quotes(p) for p in logical.splitlines())
            in_sq = in_dq = esc = False
            for ch in cl_try:
                if esc:
                    esc = False
                    continue
                if ch == "\\" and not in_sq:
                    esc = True
                    continue
                if ch == "'" and not in_dq:
                    in_sq = not in_sq
                elif ch == '"' and not in_sq:
                    in_dq = not in_dq
            trailing_bs = cl_try.endswith("\\") and not in_sq and not in_dq
            unclosed_arr = (not in_sq and not in_dq) and has_unclosed_array_assign(mask_quotes(cl_try))
            if not in_sq and not in_dq and not trailing_bs and not unclosed_arr:
                break
            if end_i + 1 >= len(lines):
                break
            end_i += 1
            if trailing_bs:
                logical = logical[:-1] + " " + lines[end_i]
            else:
                logical += "\n" + lines[end_i]

        cl = "\n".join(strip_comment_outside_quotes(part) for part in logical.splitlines())
        masked = mask_quotes(cl)
        sh_lines.append((lineno, cl, masked))

        first_cl = cl.splitlines()[0] if cl else ""
        tag, strip_tabs = find_heredoc_tag(first_cl, lines[end_i + 1 :])
        i = end_i + 1
        if tag:
            body = []
            while i < len(lines):
                cand = lines[i].lstrip("\t") if strip_tabs else lines[i]
                if cand == tag:
                    break
                body.append((i + 1, lines[i]))
                i += 1
            heredocs.append((lineno, cl, body))
        i += 1 if tag else 0

    embedded_py = list(extract_single_quoted_py_chunks(raw))
    for h_lineno, hdr, body in heredocs:
        if any(k in hdr for k in ("python", "PYTHON", "LANES_PY", '"$py"', "<<'PY", "<<PY")):
            py_src = "\n".join(l for _, l in body)
            try:
                ast.parse(py_src)
                embedded_py.append((h_lineno, py_src))
            except SyntaxError:
                pass

    res = (sh_lines, heredocs, embedded_py)
    SHELL_PARSE_CACHE[rel] = res
    return res


def split_words_outside_quotes(s):
    words = []
    cur = []
    in_sq = in_dq = esc = False
    for ch in s:
        if esc:
            cur.append(ch)
            esc = False
            continue
        if ch == "\\" and not in_sq:
            cur.append(ch)
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
            cur.append(ch)
            continue
        if ch == '"' and not in_sq:
            in_dq = not in_dq
            cur.append(ch)
            continue
        if ch in (" ", "\t", "\n") and not in_sq and not in_dq:
            if cur:
                words.append("".join(cur))
                cur = []
            continue
        cur.append(ch)
    if cur:
        words.append("".join(cur))
    return words


def decode_shell_word_concat(raw_expr):
    """シェルのクォート連結（"a"$'\\n'"b" など）を剥がした文字列を返す。"""
    s = raw_expr.strip()
    out = []
    i = 0
    n = len(s)
    while i < n:
        if s[i : i + 2] == "$'":
            i += 2
            while i < n and s[i] != "'":
                if s[i] == "\\" and i + 1 < n:
                    nxt = s[i + 1]
                    out.append({"n": "\n", "r": "\r", "t": "\t", "\\": "\\", "'": "'"}.get(nxt, nxt))
                    i += 2
                else:
                    out.append(s[i])
                    i += 1
            i += 1
        elif s[i] == "'":
            i += 1
            while i < n and s[i] != "'":
                out.append(s[i])
                i += 1
            i += 1
        elif s[i] == '"':
            i += 1
            while i < n and s[i] != '"':
                if s[i] == "\\" and i + 1 < n and s[i + 1] in ('"', "\\", "`"):
                    out.append(s[i + 1])
                    i += 2
                else:
                    out.append(s[i])
                    i += 1
            i += 1
        elif s[i] == "\\" and i + 1 < n:
            out.append(s[i + 1])
            i += 2
        else:
            out.append(s[i])
            i += 1
    return "".join(out)


# ---- 1. 設定キー（setting）と環境変数（env）の検査 ----
def check_settings_and_envs():
    env_rel = "lanes/lanes.env"
    cmn_rel = "lanes/_common.sh"
    cfg_rel = "docs/config.md"
    env_code = ""
    if is_regular_file(os.path.join(kit, env_rel)):
        sh_l, _, _ = parse_shell_file(env_rel)
        env_code = "\n".join(cl for _, cl, _ in sh_l)
    cmn_code = ""
    if is_regular_file(os.path.join(kit, cmn_rel)):
        sh_l, _, _ = parse_shell_file(cmn_rel)
        cmn_code = "\n".join(cl for _, cl, _ in sh_l)

    def key_preserves_override(key):
        if re.search(rf"\$\{{{re.escape(key)}:?[-=]", env_code):
            return True
        if re.search(rf"\$\{{\+{re.escape(key)}\}}.*?(?:\|\||&&).*?\b{re.escape(key)}=", env_code):
            return True
        if (
            re.search(rf"parameters\[{re.escape(key)}\]", cmn_code)
            and re.search(rf"\bunset\s+[^\n]*\b{re.escape(key)}\b", cmn_code)
            and re.search(r'\bsource\s+"\$LANES_CONF"', cmn_code)
        ):
            return True
        return False

    for key, (lineno, is_int, test_rel) in settings.items():
        kind_label = "internal setting" if is_int else "setting"
        if not key_preserves_override(key):
            fail(
                f"{compat_rel}:{lineno}",
                f"{kind_label} {key}",
                "既存値を優先する展開（${KEY:-...} 等）または設定ファイル専用読込がコードに無い",
            )
        if test_rel:
            verify_selftest_target(lineno, f"{kind_label} {key}", test_rel)

    if not is_regular_file(os.path.join(kit, cfg_rel)):
        fail(f"{cfg_rel}:1", "config", "docs/config.md が存在しない")
    else:
        for idx, line in enumerate(open(os.path.join(kit, cfg_rel), encoding="utf-8").read().splitlines(), 1):
            s = line.strip()
            if s.startswith("|") and not re.match(r"^\|\s*[-:]+\s*\|", s):
                cols = [c.strip() for c in s.strip("|").split("|")]
                if cols:
                    for m in re.finditer(r"`([A-Z][A-Z0-9_]*)`", cols[0]):
                        k = m.group(1)
                        if k not in settings:
                            fail(f"{cfg_rel}:{idx}", f"setting {k}", "docs/config.md の表のキーが docs/compatibility.md の setting / internal に無い")

    if is_regular_file(os.path.join(kit, env_rel)):
        sh_l, _, _ = parse_shell_file(env_rel)
        for lineno, cl, _ in sh_l:
            for m in re.finditer(r"(?:^|[;\s])([A-Z][A-Z0-9_]*)=[^\n]*\$\{\1:?[-=]", cl):
                k = m.group(1)
                if k not in settings:
                    fail(f"{env_rel}:{lineno}", f"setting {k}", "lanes/lanes.env の設定キーが docs/compatibility.md の setting / internal に無い")

    for lineno, rel, name in envs:
        path = os.path.join(kit, rel)
        if not is_regular_file(path):
            fail(f"{compat_rel}:{lineno}", f"env {rel} {name}", f"名指ししたファイル {rel} が通常のファイルとして存在しない")
            continue
        sh_l, _, _ = parse_shell_file(rel)
        exported = False
        for _, cl, _ in sh_l:
            for clause in split_clauses_outside_quotes(cl):
                cs = clause.strip()
                if re.match(r"^export\s+", cs) and re.search(rf"(?<![A-Za-z0-9_]){re.escape(name)}(?:=|\s|$)", cs):
                    exported = True
                    break
                if re.match(r"^(?:typeset|declare)\s+(?:-[A-Za-z]*x[A-Za-z]*\s+)+", cs) and re.search(
                    rf"(?<![A-Za-z0-9_]){re.escape(name)}=", cs
                ):
                    exported = True
                    break
                m_pre = re.match(
                    r"""^(?:[A-Za-z_][A-Za-z0-9_]*=(?:"[^"]*"|'[^']*'|\S+)\s+)+(.+)$""",
                    cs,
                )
                if m_pre and re.search(rf"(?:^|\s){re.escape(name)}=", cs):
                    rest_cmd = m_pre.group(1).strip()
                    if rest_cmd and not re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", rest_cmd):
                        exported = True
                        break
            if exported:
                break
        if not exported:
            fail(f"{compat_rel}:{lineno}", f"env {rel} {name}", f"{rel} に {name} を export またはコマンド前置で渡す箇所が無い")


# ---- 2. 入口・オプション（受け手・配列代入単位の渡す綴り・Python AST 定数解決を含む）の検査 ----
def extract_py_ast_options(py_src, src_rel, base_lineno=1):
    """add_argument / ArgumentParser と、sys.argv（および派生変数）を == / in で比べる式（参照したモジュール直下定数を含む）からオプションを取る。"""
    opts = {}
    try:
        tree = ast.parse(py_src)
    except SyntaxError:
        return opts

    str_consts = {}
    module_consts = {}
    for stmt in tree.body:
        pairs = []
        if isinstance(stmt, ast.Assign):
            pairs = [(t, stmt.value) for t in stmt.targets]
        elif isinstance(stmt, ast.AnnAssign) and stmt.value is not None:
            pairs = [(stmt.target, stmt.value)]
        for tgt, val in pairs:
            if isinstance(tgt, ast.Name) and isinstance(val, ast.Constant) and isinstance(val.value, str):
                str_consts[tgt.id] = val.value
                module_consts[tgt.id] = [val.value]

    for stmt in tree.body:
        pairs = []
        if isinstance(stmt, ast.Assign):
            pairs = [(t, stmt.value) for t in stmt.targets]
        elif isinstance(stmt, ast.AnnAssign) and stmt.value is not None:
            pairs = [(stmt.target, stmt.value)]
        for tgt, val in pairs:
            if isinstance(tgt, ast.Name) and isinstance(val, (ast.Tuple, ast.List)) and val.elts:
                items = []
                ok = True
                for e in val.elts:
                    if isinstance(e, ast.Constant) and isinstance(e.value, str):
                        items.append(e.value)
                    elif isinstance(e, ast.Name) and e.id in str_consts:
                        items.append(str_consts[e.id])
                    else:
                        ok = False
                        break
                if ok:
                    module_consts[tgt.id] = items

    def expr_uses_argv(expr, argv_vars):
        for sub in ast.walk(expr):
            if isinstance(sub, ast.Attribute) and sub.attr == "argv":
                return True
            if isinstance(sub, ast.Name) and sub.id in argv_vars:
                return True
        return False

    argv_vars = {"argv"}
    for _ in range(3):
        changed = False
        for node in ast.walk(tree):
            if isinstance(node, ast.Assign):
                for tgt in node.targets:
                    if isinstance(tgt, ast.Name) and expr_uses_argv(node.value, argv_vars):
                        if tgt.id not in argv_vars:
                            argv_vars.add(tgt.id)
                            changed = True
                    elif isinstance(tgt, (ast.Tuple, ast.List)) and isinstance(node.value, (ast.Tuple, ast.List)):
                        for te, ve in zip(tgt.elts, node.value.elts):
                            if isinstance(te, ast.Name) and expr_uses_argv(ve, argv_vars):
                                if te.id not in argv_vars:
                                    argv_vars.add(te.id)
                                    changed = True
        if not changed:
            break

    def resolve_opt_expr(expr):
        found = []
        if isinstance(expr, ast.Constant) and isinstance(expr.value, str):
            if OPT_TOKEN_RE.fullmatch(expr.value):
                found.append(expr.value)
        elif isinstance(expr, ast.Name) and expr.id in module_consts:
            for s in module_consts[expr.id]:
                if OPT_TOKEN_RE.fullmatch(s):
                    found.append(s)
        elif isinstance(expr, (ast.List, ast.Tuple, ast.Set)):
            for e in expr.elts:
                found.extend(resolve_opt_expr(e))
        return found

    for node in ast.walk(tree):
        lno = base_lineno + getattr(node, "lineno", 1) - 1
        if isinstance(node, ast.Call):
            fn_name = ""
            if isinstance(node.func, ast.Attribute):
                fn_name = node.func.attr
            elif isinstance(node.func, ast.Name):
                fn_name = node.func.id
            if fn_name == "add_argument":
                for arg in node.args:
                    if isinstance(arg, ast.Constant) and isinstance(arg.value, str) and OPT_TOKEN_RE.fullmatch(arg.value):
                        opts.setdefault(arg.value, (src_rel, lno))
            elif fn_name == "ArgumentParser":
                add_help = True
                for kw in node.keywords:
                    if kw.arg == "add_help" and isinstance(kw.value, ast.Constant) and kw.value.value is False:
                        add_help = False
                if add_help:
                    opts.setdefault("-h", (src_rel, lno))
                    opts.setdefault("--help", (src_rel, lno))
        elif isinstance(node, ast.Compare):
            operands = [node.left, *node.comparators]
            for left_e, op, right_e in zip(operands, node.ops, operands[1:]):
                if not isinstance(op, (ast.Eq, ast.In)):
                    continue
                if expr_uses_argv(left_e, argv_vars):
                    for tok in resolve_opt_expr(right_e):
                        opts.setdefault(tok, (src_rel, lno))
                if expr_uses_argv(right_e, argv_vars):
                    for tok in resolve_opt_expr(left_e):
                        opts.setdefault(tok, (src_rel, lno))
    return opts


FILE_OPTS_CACHE = {}


def extract_file_own_options(rel):
    if rel in FILE_OPTS_CACHE:
        return FILE_OPTS_CACHE[rel]
    opts = {}
    path = os.path.join(kit, rel)
    if not is_regular_file(path):
        FILE_OPTS_CACHE[rel] = opts
        return opts
    if rel.endswith(".py"):
        py_src = open(path, encoding="utf-8").read()
        opts = extract_py_ast_options(py_src, rel, 1)
        FILE_OPTS_CACHE[rel] = opts
        return opts

    sh_lines, _, embedded_py = parse_shell_file(rel)
    in_case = 0
    for lineno, cl, masked in sh_lines:
        for sub_cl, sub_mk in zip(cl.splitlines(), masked.splitlines()):
            s_cl = sub_cl.strip()
            s_mk = sub_mk.strip()
            m_case = re.match(r"^(?:.*;\s*)?case\s+.+?\s+in\b(.*)$", s_mk)
            if m_case:
                rest_after_in = s_cl[len(s_cl) - len(m_case.group(1)) :] if m_case.group(1) else ""
                has_inline_esac = bool(re.search(r"(?:^|[;\s])esac(?:\s|;|$)", m_case.group(1)))
                if rest_after_in.strip():
                    for seg in rest_after_in.split(";;"):
                        mp = re.match(r"^\s*([^)]+)\)", seg)
                        if mp:
                            for tok in mp.group(1).split("|"):
                                tok = tok.strip().strip("\"'")
                                if OPT_TOKEN_RE.fullmatch(tok):
                                    opts.setdefault(tok, (rel, lineno))
                if not has_inline_esac:
                    in_case += 1
                continue
            if in_case > 0:
                if re.search(r"(?:^|[;\s])esac(?:\s|;|$)", s_mk):
                    in_case -= 1
                    continue
                mp = re.match(r"^([^)]+)\)", s_cl)
                if mp and "(" not in mp.group(1).lstrip("("):
                    for tok in mp.group(1).split("|"):
                        tok = tok.strip().strip("\"'")
                        if OPT_TOKEN_RE.fullmatch(tok):
                            opts.setdefault(tok, (rel, lineno))
            for m in re.finditer(
                r"""\$(?:\{?[123@*]\}?|\{[123][:-][^}]*\})"?\s*(?:=|==|!=)\s*\S*?"(--[A-Za-z0-9_][A-Za-z0-9_-]*|-[A-Za-z0-9])\s*\"""" ,
                sub_cl,
            ):
                opts.setdefault(m.group(1), (rel, lineno))

    for base_lno, py_src in embedded_py:
        if "argv" in py_src or "ArgumentParser" in py_src:
            for k, v in extract_py_ast_options(py_src, rel, base_lno).items():
                opts.setdefault(k, v)

    FILE_OPTS_CACHE[rel] = opts
    return opts


def find_passthrough_delegates(rel):
    path = os.path.join(kit, rel)
    if not is_regular_file(path) or rel.endswith(".py"):
        return []
    sh_lines, _, _ = parse_shell_file(rel)
    targets = []
    for _, cl, _ in sh_lines:
        m = re.search(
            r"""exec\s+(?:/bin/)?(?:zsh|bash|python3)\b[^\n]*?(?:\$LANES_DIR|\$SCRIPT_DIR|\$\{0:A:h\})/([A-Za-z0-9_.-]+\.(?:sh|py))"\s+"\$@"\s*$""",
            cl.strip(),
        )
        if m:
            targets.append(os.path.normpath(os.path.join(os.path.dirname(rel), m.group(1))))
    return targets


FORWARDED_OPTS_CACHE = {}


def extract_forwarded_options(rel):
    """組み立て直して子コマンドへ渡す入口で、子へ渡す配列に積まれるオプション名集合を代入単位で返す。"""
    if rel in FORWARDED_OPTS_CACHE:
        return FORWARDED_OPTS_CACHE[rel]
    forwarded = set()
    path = os.path.join(kit, rel)
    if not is_regular_file(path) or rel.endswith(".py"):
        FORWARDED_OPTS_CACHE[rel] = forwarded
        return forwarded

    sh_lines, _, _ = parse_shell_file(rel)
    exec_arrays = set()
    for _, cl, _ in sh_lines:
        for clause in split_clauses_outside_quotes(cl):
            cs = clause.strip()
            if re.match(r"^(?:print|echo|printf)\b", cs):
                continue
            for m_arr in re.finditer(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\[@\]\}', cs):
                exec_arrays.add(m_arr.group(1))

    in_case = 0
    cur_case_opts = []
    for _, cl, masked in sh_lines:
        s_cl = cl.strip()
        s_mk = masked.strip()
        m_case = re.match(r"^(?:.*;\s*)?case\s+.+?\s+in\b(.*)$", s_mk, re.S)
        if m_case:
            if not re.search(r"(?:^|[;\s])esac(?:\s|;|$)", m_case.group(1)):
                in_case += 1
                cur_case_opts = []
        elif in_case > 0:
            if re.search(r"(?:^|[;\s])esac(?:\s|;|$)", s_mk):
                in_case -= 1
                cur_case_opts = []
            else:
                mp = re.match(r"^([^)]+)\)(.*)$", s_cl, re.S)
                if mp and "(" not in mp.group(1).lstrip("("):
                    cur_case_opts = []
                    for tok in mp.group(1).split("|"):
                        tok = tok.strip().strip("\"'")
                        if OPT_TOKEN_RE.fullmatch(tok):
                            cur_case_opts.append(tok)

        for arr_name, inner in iter_array_appends(cl, masked):
            if arr_name not in exec_arrays:
                continue
            words = [decode_shell_word_concat(w) for w in split_words_outside_quotes(inner)]
            for uw in words:
                if OPT_TOKEN_RE.fullmatch(uw):
                    forwarded.add(uw)
            if cur_case_opts and words and words[0] in ("$1", "${1}"):
                forwarded.update(cur_case_opts)

        if in_case > 0 and ";;" in s_mk:
            cur_case_opts = []

    FORWARDED_OPTS_CACHE[rel] = forwarded
    return forwarded


# ---- 3. 記録の語（record）の「読む側の形」での照合 ----
def extract_py_print_strings(py_src):
    """Python AST の標準出力 print(...) の第 1 引数が評価されうる文字列候補を返す。"""
    try:
        tree = ast.parse(py_src)
    except SyntaxError:
        return []

    var_init_exprs = {}
    for node in ast.walk(tree):
        if isinstance(node, ast.Assign):
            for t in node.targets:
                if isinstance(t, ast.Name):
                    var_init_exprs.setdefault(t.id, []).append(node.value)

    def eval_strings(expr, depth=0, seen_vars=None):
        if depth > 8 or expr is None:
            return []
        if seen_vars is None:
            seen_vars = set()
        if isinstance(expr, ast.Constant) and isinstance(expr.value, str):
            return [expr.value]
        if isinstance(expr, ast.JoinedStr):
            parts = [""]
            for v in expr.values:
                if isinstance(v, ast.Constant) and isinstance(v.value, str):
                    parts = [p + v.value for p in parts]
                else:
                    parts = [p + "{}" for p in parts]
            return parts
        if isinstance(expr, ast.BinOp) and isinstance(expr.op, ast.Add):
            lefts = eval_strings(expr.left, depth + 1, seen_vars) or [""]
            rights = eval_strings(expr.right, depth + 1, seen_vars) or [""]
            return [l + r for l in lefts[:8] for r in rights[:8]]
        if isinstance(expr, ast.IfExp):
            return eval_strings(expr.body, depth + 1, seen_vars) + eval_strings(expr.orelse, depth + 1, seen_vars)
        if isinstance(expr, ast.Call) and isinstance(expr.func, ast.Attribute) and expr.func.attr == "join" and len(expr.args) == 1:
            seps = eval_strings(expr.func.value, depth + 1, seen_vars) or [""]
            seq_arg = expr.args[0]
            seq_cands = []
            if isinstance(seq_arg, (ast.List, ast.Tuple)):
                seq_cands.append(seq_arg)
            elif isinstance(seq_arg, ast.Name):
                for rhs in var_init_exprs.get(seq_arg.id, []):
                    if isinstance(rhs, (ast.List, ast.Tuple)):
                        seq_cands.append(rhs)
            res = []
            for seq_node in seq_cands:
                if not seq_node.elts:
                    res.append("")
                    continue
                heads = eval_strings(seq_node.elts[0], depth + 1, seen_vars)
                if len(seq_node.elts) == 1:
                    res.extend(heads)
                else:
                    for h in heads:
                        for sp in seps[:4]:
                            res.append(h + sp + "{}")
            return res
        if isinstance(expr, ast.Name) and expr.id not in seen_vars:
            res = []
            next_seen = seen_vars | {expr.id}
            for rhs in var_init_exprs.get(expr.id, []):
                res.extend(eval_strings(rhs, depth + 1, next_seen))
            return res
        return []

    emitted = []
    for node in ast.walk(tree):
        if not (isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "print"):
            continue
        is_stderr = False
        for kw in node.keywords:
            if kw.arg == "file":
                seg = ast.get_source_segment(py_src, kw.value) or ""
                if "stderr" in seg:
                    is_stderr = True
        if is_stderr or not node.args:
            continue
        emitted.extend(eval_strings(node.args[0]))
    return emitted


VAR_REF_RE = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)(?:[:#%/-][^}]*)?\}|([A-Za-z_][A-Za-z0-9_]*))")


def collect_shell_var_rhs(sh_lines):
    var_rhs = {}

    def add_rhs(name, raw_val):
        u = decode_shell_word_concat(raw_val)
        lst = var_rhs.setdefault(name, [])
        if u not in lst:
            lst.append(u)
        for m_def in re.finditer(r"\$\{[A-Za-z0-9_]+:?-(.*?)\}", u):
            dv = decode_shell_word_concat(m_def.group(1))
            if dv not in lst:
                lst.append(dv)

    for _, cl, _ in sh_lines:
        for clause in split_clauses_outside_quotes(cl):
            cs = clause.strip()
            cs = re.sub(r"^(?:then|else|do|\{|\()\s+", "", cs)
            cs = re.sub(r"\s*(?:\}|\))\s*$", "", cs).strip()
            if not cs or re.match(r"^(?:if\s+|elif\s+|while\s+|!\s*)*(?:\[\[|\[)(?:\s|$)", cs):
                continue
            if re.match(r"^(?:print|echo|printf)\b", cs):
                continue
            is_decl = bool(re.match(r"^(?:typeset|local|declare)\b", cs))
            words = split_words_outside_quotes(cs)
            if is_decl:
                for w in words[1:]:
                    if w.startswith("-") or w.startswith("+"):
                        continue
                    mw = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", w, re.S)
                    if mw:
                        add_rhs(mw.group(1), mw.group(2))
            elif words and all(re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", w, re.S) for w in words):
                for w in words:
                    mw = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", w, re.S)
                    if mw:
                        add_rhs(mw.group(1), mw.group(2))
    return var_rhs


def expand_shell_template(tmpl, var_rhs):
    """出力文字列内の $VAR / ${VAR...} をその位置で代入右辺値へインライン置換した候補一覧を返す。"""
    results = [tmpl]
    queue = [(tmpl, frozenset())]
    while queue and len(results) < 48:
        cur, used = queue.pop(0)
        seen_in_cur = []
        for m in VAR_REF_RE.finditer(cur):
            vn = m.group(1) or m.group(2)
            if vn not in used and vn in var_rhs and all(vn != x[0] for x in seen_in_cur):
                seen_in_cur.append((vn, m.start(), m.end()))
                if len(seen_in_cur) >= 2:
                    break
        for vn, s_idx, e_idx in seen_in_cur:
            for rhs in var_rhs[vn][:12]:
                nxt = cur[:s_idx] + rhs + cur[e_idx:]
                if nxt not in results:
                    results.append(nxt)
                    if len(used) < 2:
                        queue.append((nxt, used | {vn}))
                if len(results) >= 48:
                    break
    return results


def extract_shell_clause_template(cs_no_redir):
    words = split_words_outside_quotes(cs_no_redir)
    if not words or words[0] not in ("print", "echo", "printf"):
        return None
    cmd = words[0]
    idx = 1
    if cmd == "print":
        sep = " "
        while idx < len(words):
            w = words[idx]
            if w in ("--", "-"):
                idx += 1
                break
            if re.fullmatch(r"-[A-Za-z]*u2[A-Za-z]*", w):
                return None
            if re.fullmatch(r"-[A-Za-z]*u", w):
                if "l" in w:
                    sep = "\n"
                if idx + 1 < len(words) and decode_shell_word_concat(words[idx + 1]) == "2":
                    return None
                idx += 2
                continue
            if re.fullmatch(r"-[rnlNPps]+", w):
                if "l" in w:
                    sep = "\n"
                idx += 1
                continue
            break
        return sep.join(decode_shell_word_concat(w) for w in words[idx:])
    if cmd == "echo":
        while idx < len(words) and re.fullmatch(r"-[neE]+", words[idx]):
            idx += 1
        return " ".join(decode_shell_word_concat(w) for w in words[idx:])
    # printf
    while idx < len(words):
        w = words[idx]
        if w == "--":
            idx += 1
            break
        if w == "-v":
            return None
        break
    if idx >= len(words):
        return None
    fmt = decode_shell_word_concat(words[idx]).replace("\\n", "\n").replace("\\t", "\t")
    args = [decode_shell_word_concat(w) for w in words[idx + 1 :]]
    arg_i = 0

    def repl_spec(m):
        nonlocal arg_i
        spec = m.group(0)
        if spec == "%%":
            return "%"
        if arg_i < len(args):
            val = args[arg_i]
            arg_i += 1
            return val
        return ""

    return re.sub(r"%%|%[-+0 #]*\d*(?:\.\d+)?[sbd]", repl_spec, fmt)


EMITTED_CACHE = {}


def get_file_emitted_strings(rel):
    if rel in EMITTED_CACHE:
        return EMITTED_CACHE[rel]
    path = os.path.join(kit, rel)
    if not is_regular_file(path):
        EMITTED_CACHE[rel] = None
        return None
    if rel.endswith(".py"):
        res = extract_py_print_strings(open(path, encoding="utf-8").read())
        EMITTED_CACHE[rel] = res
        return res

    sh_lines, heredocs, embedded_py = parse_shell_file(rel)
    var_rhs = collect_shell_var_rhs(sh_lines)
    emitted = []

    for _, cl, mk in sh_lines:
        if "osascript" in mk:
            continue
        if ">" in mk and re.search(r"""\d*>>?\s*(?:"[^"]*\.lane"|'[^']*\.lane'|\S*\.lane)(?:\s|$)""", cl):
            continue
        for clause in split_clauses_outside_quotes(cl):
            cs = clause.strip()
            cs = re.sub(r"^(?:then|else|do|\{|\()\s+", "", cs)
            cs = re.sub(r"\s*(?:\}|\))\s*$", "", cs).strip()
            if not cs or re.match(r"^(?:if\s+|elif\s+|while\s+|!\s*)*(?:\[\[|\[)(?:\s|$)", cs):
                continue
            if re.search(r"(?:^|\s)(?:1?>&2|2>&1\s+>&2)\b", mask_quotes(cs)):
                continue
            cs_no_redir = re.sub(r"""\s+\d*>>?\s*(?:"[^"]*"|'[^']*'|\S+)\s*$""", "", cs).strip()
            tmpl = extract_shell_clause_template(cs_no_redir)
            if tmpl is not None:
                emitted.extend(expand_shell_template(tmpl, var_rhs))

    for _, hdr, body in heredocs:
        if re.search(r"\bcat\s+<<", hdr) and ">&2" not in mask_quotes(hdr):
            if re.search(r"""\d*>>?\s*(?:"[^"]*\.lane"|'[^']*\.lane'|\S*\.lane)(?:\s|$)""", hdr):
                continue
            emitted.extend(expand_shell_template("\n".join(l for _, l in body), var_rhs))

    for _, py_src in embedded_py:
        emitted.extend(extract_py_print_strings(py_src))

    EMITTED_CACHE[rel] = emitted
    return emitted


KV_LINE_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")


def is_kv_record_block(s):
    lines = [ln for ln in s.splitlines() if ln.strip()]
    return len(lines) >= 2 and all(KV_LINE_RE.match(ln) for ln in lines)


def record_matches(token, emitted_strings):
    if token.startswith("SCREEN_VERDICT:"):
        rx = re.compile(r"(?:^|(?<=[\s\"'`]))" + re.escape(token) + r"(?:$|(?=[\s\"'`);。、]))")
        return any(rx.search(s) for s in emitted_strings)
    if token.startswith("## "):
        rx = re.compile(r"\A" + re.escape(token) + r"(?:$|(?=[\s（(]))")
        return any(rx.search(s) for s in emitted_strings)
    if token.endswith(("=", ":")):
        for s in emitted_strings:
            if s.startswith(token):
                return True
            if token.endswith("=") and is_kv_record_block(s):
                if any(ln.startswith(token) for ln in s.splitlines()):
                    return True
        return False
    rx = re.compile(r"\A" + re.escape(token) + r"(?:$|(?=\s))")
    return any(rx.search(s) for s in emitted_strings)


def check_all_records():
    for lineno, rel, token in records:
        item_label = f"record {rel} {token}"
        emitted = get_file_emitted_strings(rel)
        if emitted is None:
            fail(f"{compat_rel}:{lineno}", item_label, f"名指ししたファイル {rel} が通常のファイルとして存在しない")
            continue
        if not record_matches(token, emitted):
            fail(f"{compat_rel}:{lineno}", item_label, f"{rel} に読む側の使う形の '{token}' を書き出す箇所が無い")


# ---- 実行 ----
check_settings_and_envs()

entry_own_opts = {}
entry_all_opts = {}

for ent, lineno in entries.items():
    ent_path = os.path.join(kit, ent)
    if not is_regular_file(ent_path):
        fail(f"{compat_rel}:{lineno}", f"entry {ent}", "入口のファイルが通常のファイルとして存在しない")
        continue
    if not is_executable_regular_file(ent_path):
        fail(f"{compat_rel}:{lineno}", f"entry {ent}", "入口のファイルに実行権限が無い")
        continue
    own = extract_file_own_options(ent)
    entry_own_opts[ent] = own
    combined = dict(own)
    for d_rel in find_passthrough_delegates(ent):
        for opt, loc in extract_file_own_options(d_rel).items():
            combined.setdefault(opt, loc)
    entry_all_opts[ent] = combined

for (ent, opt), (lineno, is_int, receivers) in options.items():
    kind_label = "internal option" if is_int else "option"
    item_label = f"{kind_label} {ent} {opt}"
    if ent not in entries:
        fail(f"{compat_rel}:{lineno}", item_label, f"{ent} が entry に登録されていない")
        continue
    if ent not in entry_own_opts:
        continue
    passthroughs = set(find_passthrough_delegates(ent))
    if not receivers:
        if opt not in entry_own_opts[ent]:
            fail(f"{compat_rel}:{lineno}", item_label, f"{ent} の引数解釈箇所に {opt} が無い")
    else:
        is_passthrough = set(receivers) <= passthroughs
        if not is_passthrough:
            if opt not in entry_own_opts[ent]:
                fail(f"{compat_rel}:{lineno}", item_label, f"入口 {ent} 自身の引数解釈箇所に {opt} が無い")
            elif opt not in extract_forwarded_options(ent):
                fail(f"{compat_rel}:{lineno}", item_label, f"入口 {ent} から受け手へ渡す引数組み立て文に {opt} が無い")
        for recv in receivers:
            recv_path = os.path.join(kit, recv)
            if not is_regular_file(recv_path):
                fail(f"{compat_rel}:{lineno}", item_label, f"受け手のファイル {recv} が通常のファイルとして存在しない")
                continue
            if recv in passthroughs and recv not in find_passthrough_delegates(ent):
                fail(f"{compat_rel}:{lineno}", item_label, f"{ent} から {recv} への引数委譲が無い")
                continue
            recv_opts = extract_file_own_options(recv)
            if opt not in recv_opts:
                fail(f"{compat_rel}:{lineno}", item_label, f"受け手 {recv} の引数解釈箇所に {opt} が無い")

for ent, found_opts in entry_all_opts.items():
    for opt, (src_rel, src_line) in sorted(found_opts.items()):
        if (ent, opt) not in options:
            fail(f"{src_rel}:{src_line}", f"option {ent} {opt}", "入口（または委譲先）が解釈するオプションが docs/compatibility.md の option / internal に無い")

for (ent, code), (lineno, test_rel) in exits.items():
    item_label = f"exit {ent} {code}"
    if ent not in entries:
        fail(f"{compat_rel}:{lineno}", item_label, f"{ent} が entry に登録されていない")
        continue
    verify_selftest_target(lineno, item_label, test_rel)

check_all_records()

if errors:
    for e in errors:
        print(e, file=sys.stderr)
    sys.exit(1)

print(
    f"OK: settings={len(settings)} envs={len(envs)} entries={len(entries)} "
    f"options={len(options)} exits={len(exits)} records={len(records)}"
)
PY
}

count=0
pass() { count=$(( count + 1 )); print -r -- "ok ${count} $*"; }
die_test() { print -u2 -- "FAIL: $*"; exit 1; }

# 引数付きで呼ばれたときは、その対象キットの検査だけを行って終了する
if (( $# == 1 )); then
  check_kit "${TARGET_KIT}"
  exit 0
fi

# 1. 現在のキットでベースライン・前向き・逆向きの契約検査がすべて通ること
summary="$(check_kit "${TARGET_KIT}")" || exit 1
pass "現在のキットが docs/compatibility.md・compat-baseline.txt の契約と一致（${summary}）"

# 2. 検査器自体の破壊・非破壊試験（小さな固定見本キットを一時フォルダに作り、赤・緑を確かめる）
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "${scratch_base}" && -d "${scratch_base}" ]] || die_test "LANES_SCRATCH か TMPDIR の既存ディレクトリが必要"
M="$(mktemp -d "${scratch_base%/}/compat-contract.XXXXXX")"
trap 'rm -rf -- "${M}"' EXIT

build_sample_kit() {
  local dst="$1"
  mkdir -p "${dst}/docs" "${dst}/lanes/tests"
  cat > "${dst}/docs/config.md" <<'EOF'
| キー | 既定 | 意味 |
|---|---|---|
| `LANES_TOOLS` | `claude` | 道具 |
EOF
  cat > "${dst}/lanes/lanes.env" <<'EOF'
LANES_TOOLS="${LANES_TOOLS:-claude}"
EOF
  cat > "${dst}/lanes/_common.sh" <<'EOF'
lanes_die() { print -ru2 -- "ERROR: $*"; exit 2; }
record_early_done() {
  local donefile="$1/a.done"
  {
    print -- "EXIT:2"
    print -- "VERDICT: NONE"
    print -- "finished=now"
    print -- "note=early"
  } > "$donefile"
}
lanes_mark_done() {
  local rc="$1" verdict="${2:-VERDICT: NONE}" note="${3:-}"
  local donefile="$LANES_DONEFILE"
  {
    print -- "EXIT:$rc"
    print -- "$verdict"
    print -- "finished=now"
    [[ -n "$note" ]] && print -- "note=$note"
  } > "$donefile"
}
parse_verdict() {
  python3 -I - <<'PY'
import sys
verdict = "CLEAN" if len(sys.argv) > 1 else "NEEDS_FIX"
print("VERDICT: " + verdict)
PY
}
write_pid() {
  local logdir="$1" pid="123" lane="sample"
  typeset -g PID_BODY="pid=$$
lane=$lane
child_pid=$pid"
  print -r -- "$PID_BODY" > "$logdir/a.pid"
  { print -r -- "lane=sample"; } > "$2/.lane"
}
export_scratch() {
  typeset -gx LANES_SCRATCH="$1"
}
EOF
  cat > "${dst}/lanes/run-entry.sh" <<'EOF'
#!/bin/zsh -f
LANES_DIR="${0:A:h}"; source "$LANES_DIR/_common.sh"
embed_py_helper() { print -r -- '
import sys
RESERVED_WORDS = ("--embedded", "--linger")
rest = sys.argv[1:]
if rest[:1] == ["--embedded"]:
    sys.exit(0)
if rest[:1] == ["--linger"] and rest[0] not in RESERVED_WORDS:
    sys.exit(0)
' }
v_arg=""
while (( $# )); do
  case "$1" in
    --dry-run) shift ;;
    --verify) v_arg="$2"; shift 2 ;;
    *) break ;;
  esac
done
typeset -a worker_args
worker_args=()
[[ -z "$v_arg" ]] || worker_args+=(--verify "$v_arg")
if [[ "${1:-}" == "delegate" ]]; then
  exec zsh -f "$LANES_DIR/run-worker.sh" "${worker_args[@]}"
fi
if [[ "${1:-}" == "run" ]]; then
  st_word="RUNNING"; rc_out=10
else
  st_word="DONE"; rc_out=0
fi
printf '%-8s\n' "$st_word"
print -- "  --- 最終出力: a.log"
exit $rc_out
EOF
  cat > "${dst}/lanes/run-worker.sh" <<'EOF'
#!/bin/zsh -f
LANES_DIR="${0:A:h}"; source "$LANES_DIR/_common.sh"
while (( $# )); do
  case "$1" in
    --verify) shift 2 ;;
    *) break ;;
  esac
done
evidence="$1/a.evidence.md"
prompt="$1/a.prompt.md"
cat <<'PROMPT_EOF' > "$prompt"
最終行は次のいずれか1行だけ:
VERDICT: CLEAN
VERDICT: NEEDS_FIX
PROMPT_EOF
{
  print -- "## Sample レビュー証跡（a）"
} > "$evidence"
{
  print -- "最後に SCREEN_VERDICT: CLEAN または SCREEN_VERDICT: NEEDS_FIX を出す"
} >> "$prompt"
lanes_mark_done 0 "VERDICT: CLEAN" "normal"
exit 0
EOF
  cat > "${dst}/lanes/watch-entry.sh" <<'EOF'
#!/bin/zsh -f
exec python3 -B "${0:A:h}/watch_core.py" "$@"
EOF
  cat > "${dst}/lanes/watch_core.py" <<'EOF'
import argparse
import subprocess
import sys

REARM = "RE-ARM: 再監視する"


def run_child():
    return subprocess.Popen(["zsh", "-f", "child.sh", "--no-append"])


def main():
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--check", action="store_true")
    parser.parse_args()
    msg = "WAKE: ok"
    print(msg)
    print(REARM)
    return 0


if __name__ == "__main__":
    sys.exit(main())
EOF
  chmod +x "${dst}/lanes/run-entry.sh" "${dst}/lanes/run-worker.sh" "${dst}/lanes/watch-entry.sh"
  cat > "${dst}/lanes/tests/test-sample.sh" <<'EOF'
#!/bin/zsh -f
out="$(LANES_TOOLS=other zsh -f lanes/run-entry.sh run)"; rc=$?
[[ $rc == 10 && "$out" == RUNNING* ]]
EOF
  cat > "${dst}/lanes/tests/compat-baseline.txt" <<'EOF'
setting LANES_TOOLS lanes/tests/test-sample.sh
env lanes/_common.sh LANES_SCRATCH
entry lanes/run-entry.sh
option lanes/run-entry.sh --dry-run
option lanes/run-entry.sh --verify lanes/run-worker.sh
option lanes/run-entry.sh --embedded
option lanes/run-entry.sh --linger
exit lanes/run-entry.sh 0 lanes/tests/test-sample.sh
exit lanes/run-entry.sh 10 lanes/tests/test-sample.sh
entry lanes/watch-entry.sh
option lanes/watch-entry.sh --check lanes/watch_core.py
exit lanes/watch-entry.sh 0 lanes/tests/test-sample.sh
record lanes/_common.sh EXIT:
record lanes/_common.sh finished=
record lanes/_common.sh note=
record lanes/_common.sh VERDICT: CLEAN
record lanes/_common.sh VERDICT: NEEDS_FIX
record lanes/_common.sh VERDICT: NONE
record lanes/_common.sh pid=
record lanes/_common.sh child_pid=
record lanes/run-worker.sh ## Sample レビュー証跡
record lanes/run-worker.sh SCREEN_VERDICT: CLEAN
record lanes/run-worker.sh SCREEN_VERDICT: NEEDS_FIX
record lanes/run-entry.sh RUNNING
record lanes/run-entry.sh DONE
record lanes/watch_core.py WAKE:
record lanes/watch_core.py RE-ARM:
EOF
  {
    print -r -- '# 見本'
    print -r -- '```contract'
    cat "${dst}/lanes/tests/compat-baseline.txt"
    print -r -- '```'
  } > "${dst}/docs/compatibility.md"
}

S="${M}/sample"
build_sample_kit "${S}"
check_kit "${S}" >/dev/null || die_test "未変更の見本キットで赤になった"

assert_sample_red() {
  local case_name="$1" expected_substr="$2"
  shift 2
  local work="${M}/case-${case_name}" out_file="${M}/${case_name}.err" rc=0
  cp -R "${S}" "${work}"
  "$@" "${work}"
  check_kit "${work}" >/dev/null 2>"${out_file}" || rc=$?
  rm -rf -- "${work}"
  (( rc == 1 )) || { cat "${out_file}" >&2; die_test "壊した場面（${case_name}）で赤（exit 1）にならない（rc=${rc}）"; }
  grep -q '^FAIL \[' "${out_file}" && grep -qF -- "${expected_substr}" "${out_file}" \
    || { cat "${out_file}" >&2; die_test "壊した場面（${case_name}）の理由行に '${expected_substr}' が無い"; }
  pass "外すと赤になる（${case_name}）: $(grep -m1 '^FAIL \[' "${out_file}")"
}

assert_sample_green() {
  local case_name="$1"
  shift
  local work="${M}/green-${case_name}"
  cp -R "${S}" "${work}"
  "$@" "${work}"
  check_kit "${work}" >/dev/null || die_test "互換性を壊さない変更（${case_name}）で赤になった"
  rm -rf -- "${work}"
  pass "互換性を保つ変更では緑のまま通る（${case_name}）"
}

# 赤になること
mut_setting_rename() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/lanes.env"; open(p,"w").write("LANES_TOOL_LIST=\"${LANES_TOOL_LIST:-claude}\"\n")' "$1"; }
assert_sample_red "setting-rename" "setting LANES_TOOLS:" mut_setting_rename

mut_setting_fixed() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/lanes.env"; open(p,"w").write("LANES_TOOLS=\"claude\"\n")' "$1"; }
assert_sample_red "setting-no-override" "setting LANES_TOOLS:" mut_setting_fixed

mut_opt_del() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("--dry-run) shift ;;\n",""); open(p,"w").write(s)' "$1"; }
assert_sample_red "option-delete" "option lanes/run-entry.sh --dry-run:" mut_opt_del

mut_recv_opt_del() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("--verify)","--renamed-verify)"); open(p,"w").write(s)' "$1"; }
assert_sample_red "receiver-option-delete" "option lanes/run-entry.sh --verify:" mut_recv_opt_del

mut_forward_opt_rename() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("worker_args+=(--verify","worker_args+=(--starting-point"); open(p,"w").write(s)' "$1"; }
assert_sample_red "forwarded-option-rename" "option lanes/run-entry.sh --verify:" mut_forward_opt_rename

mut_py_linger_cmp() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("[\"--linger\"]","[\"linger\"]"); open(p,"w").write(s)' "$1"; }
assert_sample_red "py-reserved-vs-accepted" "option lanes/run-entry.sh --linger:" mut_py_linger_cmp

mut_py_const_unlisted() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("rest = sys.argv[1:]","EXTRA_FLAGS = (\"--once\",)\nrest = sys.argv[1:]\nif rest and rest[0] in EXTRA_FLAGS:\n    sys.exit(0)"); open(p,"w").write(s)' "$1"; }
assert_sample_red "py-const-unlisted-opt" "option lanes/run-entry.sh --once:" mut_py_const_unlisted

mut_finished_dash() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/_common.sh"; s=open(p).read().replace("finished=now","- finished=now"); open(p,"w").write(s)' "$1"; }
assert_sample_red "done-finished-leading" "record lanes/_common.sh finished=:" mut_finished_dash

mut_rearm_prefix() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/watch_core.py"; s=open(p).read().replace("RE-ARM: 再監視する","watch RE-ARM: 再監視する"); open(p,"w").write(s)' "$1"; }
assert_sample_red "rearm-leading" "record lanes/watch_core.py RE-ARM::" mut_rearm_prefix

mut_evidence_blank() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("## Sample レビュー証跡（a）","\\n## Sample レビュー証跡（a）"); open(p,"w").write(s)' "$1"; }
assert_sample_red "evidence-leading-blank" "record lanes/run-worker.sh ## Sample レビュー証跡:" mut_evidence_blank

mut_verdict_prefix() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/_common.sh"; s=open(p).read().replace("\"VERDICT: \" + verdict","\"前回 VERDICT: \" + verdict"); open(p,"w").write(s)' "$1"; }
assert_sample_red "verdict-leading" "record lanes/_common.sh VERDICT: CLEAN:" mut_verdict_prefix

mut_screen_verdict_val() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("SCREEN_VERDICT: CLEAN","SCREEN_VERDICT: PASS"); open(p,"w").write(s)' "$1"; }
assert_sample_red "screen-verdict-clean" "record lanes/run-worker.sh SCREEN_VERDICT: CLEAN:" mut_screen_verdict_val

mut_record_pid() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/_common.sh"; s=open(p).read().replace("pid=$$","parent=$$"); open(p,"w").write(s)' "$1"; }
assert_sample_red "record-pid-boundary" "record lanes/_common.sh pid=:" mut_record_pid

mut_baseline_drop() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/docs/compatibility.md"; s=open(p).read().replace("record lanes/watch_core.py WAKE:\n",""); open(p,"w").write(s)' "$1"; }
assert_sample_red "baseline-line-removed" "record lanes/watch_core.py WAKE::" mut_baseline_drop

mut_chmod_x() { chmod -x "$1/lanes/run-entry.sh"; }
assert_sample_red "entry-not-executable" "entry lanes/run-entry.sh:" mut_chmod_x

mut_multiline_py_opt() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/watch_core.py"; s=open(p).read().replace("parser.parse_args()","parser.add_argument(\n        \"--unlisted-multi\",\n        action=\"store_true\",\n    )\n    parser.parse_args()"); open(p,"w").write(s)' "$1"; }
assert_sample_red "unlisted-multiline-py-opt" "option lanes/watch-entry.sh --unlisted-multi:" mut_multiline_py_opt

mut_del_behavior_test() { rm -f "$1/lanes/tests/test-sample.sh"; }
assert_sample_red "missing-behavior-test" "lanes/tests/test-sample.sh" mut_del_behavior_test

mut_non_selftest_path() {
  cp "$1/lanes/tests/test-sample.sh" "$1/lanes/tests/helper-sample.sh"
  "${PY_BIN}" -I -c 'import sys
for rel in ("/docs/compatibility.md", "/lanes/tests/compat-baseline.txt"):
    p = sys.argv[1] + rel
    s = open(p).read()
    open(p, "w").write(s.replace("lanes/tests/test-sample.sh", "lanes/tests/helper-sample.sh"))
' "$1"
}
assert_sample_red "non-selftest-target" "lanes/tests/helper-sample.sh" mut_non_selftest_path

mut_drop_env_export() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/_common.sh"; s=open(p).read().replace("typeset -gx LANES_SCRATCH","local LANES_SCRATCH"); open(p,"w").write(s)' "$1"; }
assert_sample_red "drop-env-export" "env lanes/_common.sh LANES_SCRATCH:" mut_drop_env_export

# 緑のまま通ること
green_quote_exit_code() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("rc_out=10","rc_out=\"10\""); open(p,"w").write(s)' "$1"; }
assert_sample_green "quote-exit-code" green_quote_exit_code

green_braced_evidence_var() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("} > \"$evidence\"","} > \"${evidence}\""); open(p,"w").write(s)' "$1"; }
assert_sample_green "braced-evidence-var" green_braced_evidence_var

green_multiline_forwarded_arr() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("worker_args+=(--verify \"$v_arg\")","worker_args+=(\n  --verify\n  \"$v_arg\"\n)"); open(p,"w").write(s)' "$1"; }
assert_sample_green "multiline-forwarded-array" green_multiline_forwarded_arr

green_const_linger() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("RESERVED_WORDS = (\"--embedded\", \"--linger\")","LINGER_OPT = \"--linger\"\nRESERVED_WORDS = (\"--embedded\", LINGER_OPT)").replace("[\"--linger\"]","[LINGER_OPT]"); open(p,"w").write(s)' "$1"; }
assert_sample_green "py-const-linger" green_const_linger

green_tail_desc() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("  --- 最終出力: a.log","LOG  最終出力: a.log"); open(p,"w").write(s)' "$1"; }
assert_sample_green "status-tail-desc" green_tail_desc

green_rename_done_fn() {
  "${PY_BIN}" -I -c 'import sys
for rel in ("/lanes/_common.sh", "/lanes/run-worker.sh"):
    p = sys.argv[1] + rel
    s = open(p).read()
    open(p, "w").write(s.replace("lanes_mark_done", "internal_write_done_record"))
' "$1"
}
assert_sample_green "rename-done-helper" green_rename_done_fn

green_list_var_child_flag() {
  "${PY_BIN}" -I -c 'import sys
p = sys.argv[1] + "/lanes/watch_core.py"
s = open(p).read()
s = s.replace("return subprocess.Popen([\x22zsh\x22, \x22-f\x22, \x22child.sh\x22, \x22--no-append\x22])", "CHILD_FLAGS = [\x22--no-append\x22]\n    return subprocess.Popen([\x22zsh\x22, \x22-f\x22, \x22child.sh\x22, *CHILD_FLAGS])")
open(p, "w").write(s)
' "$1"
}
assert_sample_green "list-var-child-flag" green_list_var_child_flag

green_test_value_change() {
  "${PY_BIN}" -I -c 'import sys
p = sys.argv[1] + "/lanes/tests/test-sample.sh"
s = open(p).read()
open(p, "w").write(s.replace("other", "override"))
' "$1"
}
assert_sample_green "change-test-input-value" green_test_value_change

print -r -- "PASS: ${count} 件"
