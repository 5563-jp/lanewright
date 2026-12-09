#!/bin/zsh -f
# 互換性の約束（docs/compatibility.md の contract ブロック・lanes/tests/compat-baseline.txt）とコードの整合テスト。
# 使い方: zsh -f lanes/tests/test-compat-contract.sh [<検査対象のキットルート>]
# 確かめること:
#   1. ベースライン（lanes/tests/compat-baseline.txt）:
#      - 写しにある約束行がすべて docs/compatibility.md の contract 囲みに残っている（追加は可、削除・変更は赤）
#   2. 前向き（一覧 → コード・既存テスト、全 7 種別: entry / setting / env / option / exit / record / internal）:
#      - entry    : 通常のファイルとして実在し、かつ実行権限がある
#      - setting  : lanes/lanes.env が既存値を捨てない展開で読む（例外キーは lanes/_common.sh が設定ファイルのみから読む）。
#                   テストファイル付きの行は、そのファイルが実在する selftest 対象（tests/test-*.sh・lanes/tests/test-*.sh）である
#      - env      : 名指ししたファイルが export / typeset -gx / コマンド前置代入でその環境変数を渡している
#      - option   : 入口と受け手が引数として解釈し、組み立て直して渡す入口では渡す側の文の綴りも一致する。
#                   Python は ast で add_argument / ArgumentParser と引数を消費する比較（== / in）だけを対象にし、変数代入は受付とみなさない
#      - exit     : 入口（委譲先・_common.sh の実関数定義を含む）にその終了経路があり、名指ししたテストが実在する selftest 対象である
#                   （テスト内部の数値や入力例の文字列検索はしない）
#      - record   : 書き込み先（.done / .pid / .evidence.md / .prompt.md / 標準出力）ごとに書き出し単位を分け、
#                   その記録を書く文の全部にキー境界一致でその語がある（内部関数名には依存しない）
#   3. 逆向き（コード → 一覧）:
#      - docs/config.md の表の設定キーと lanes/lanes.env の既定値定義キーが、すべて setting か internal setting にある
#      - 全入口（および "$@" 丸ごと委譲先の .py）が解釈するオプションが、すべて option か internal option にある
#   4. 検査器自体の破壊試験（小さな固定見本キットで、各検査軸の破壊が赤になり、内部関数名改名・引数リスト変数化・テスト入力値変更では緑のまま通ることを確かめる）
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


# ---- 共通のソース読み取り部品（クォート外のコメント除去・ヒアドキュメント分離）----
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
    """クォート内の文字列を空白に置き換えた骨格を返す（クォート内の exit や << を構文と誤認しないため）。"""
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


def split_clauses_outside_quotes(line, split_pipes=True):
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
            if ch == ";" or (split_pipes and ch == "|"):
                clauses.append("".join(cur))
                cur = []
                i += 1
                continue
        cur.append(ch)
        i += 1
    clauses.append("".join(cur))
    return clauses


def split_top_pipeline(line):
    """クォート外の単一パイプ '|'（'||' や '|&' ではない）で分割する。"""
    parts = []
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
        if not in_sq and not in_dq and ch == "|":
            if line[i : i + 2] == "||":
                cur.append("||")
                i += 2
                continue
            parts.append("".join(cur))
            cur = []
            i += 1
            continue
        cur.append(ch)
        i += 1
    parts.append("".join(cur))
    return parts


def find_heredoc_tag(cleaned_line, remaining_lines):
    """クォート外の <<-? ['"]?TAG['"]? を探し、対応する終端行が後続に実在するときだけ (tag, strip_tabs) を返す。"""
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
    """関数名に一切頼らず、複数行シングルクォート内の埋め込み Python ソース（import sys/argparse 等を含む有効 AST）を抽出する。"""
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
            if not in_sq and not in_dq and not trailing_bs:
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
        if ch in (" ", "\t") and not in_sq and not in_dq:
            if cur:
                words.append("".join(cur))
                cur = []
            continue
        cur.append(ch)
    if cur:
        words.append("".join(cur))
    return words


def unquote_shell_rhs(rhs):
    s = rhs.strip()
    if len(s) >= 2 and ((s[0] == '"' and s[-1] == '"') or (s[0] == "'" and s[-1] == "'")):
        return s[1:-1]
    return s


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

    # 逆向き A: docs/config.md の全 Markdown 表の第 1 列にある設定キー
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

    # 逆向き B: lanes/lanes.env で既定値定義されている設定キー
    if is_regular_file(os.path.join(kit, env_rel)):
        sh_l, _, _ = parse_shell_file(env_rel)
        for lineno, cl, _ in sh_l:
            for m in re.finditer(r"(?:^|[;\s])([A-Z][A-Z0-9_]*)=[^\n]*\$\{\1:?[-=]", cl):
                k = m.group(1)
                if k not in settings:
                    fail(f"{env_rel}:{lineno}", f"setting {k}", "lanes/lanes.env の設定キーが docs/compatibility.md の setting / internal に無い")

    # env: 利用者のコマンドへ渡す環境変数の export / typeset -gx / コマンド前置代入検査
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


# ---- 2. 入口・オプション（受け手・渡す側の綴り・Python AST を含む）の検査 ----
def extract_py_ast_options(py_src, src_rel, base_lineno=1):
    """add_argument / ArgumentParser と、sys.argv（およびそのスライス派生変数）に対する肯定比較（== / in）だけからオプションを取る。"""
    opts = {}
    try:
        tree = ast.parse(py_src)
    except SyntaxError:
        return opts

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

    def direct_opt_literals(expr):
        found = []
        if isinstance(expr, ast.Constant) and isinstance(expr.value, str) and OPT_TOKEN_RE.fullmatch(expr.value):
            found.append(expr.value)
        elif isinstance(expr, (ast.List, ast.Tuple, ast.Set)):
            for e in expr.elts:
                if isinstance(e, ast.Constant) and isinstance(e.value, str) and OPT_TOKEN_RE.fullmatch(e.value):
                    found.append(e.value)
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
                    for tok in direct_opt_literals(right_e):
                        opts.setdefault(tok, (src_rel, lno))
                if expr_uses_argv(right_e, argv_vars):
                    for tok in direct_opt_literals(left_e):
                        opts.setdefault(tok, (src_rel, lno))
    return opts


FILE_OPTS_CACHE = {}


def extract_file_own_options(rel):
    """単一ファイル（.sh / .py）自身が引数として解釈しているオプション opt -> (file, lineno) を返す。"""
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
    """入口が exec ... <target> "$@" で引数を丸ごとそのまま委譲している先の一覧を返す。"""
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
    """組み立て直して子コマンドへ渡す入口で、実際に子へ渡す配列（"${ARR[@]}" 実行対象）に積まれるオプション名集合を返す。"""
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
        for sub_cl, sub_mk in zip(cl.splitlines(), masked.splitlines()):
            s_cl = sub_cl.strip()
            s_mk = sub_mk.strip()
            m_case = re.match(r"^(?:.*;\s*)?case\s+.+?\s+in\b(.*)$", s_mk)
            if m_case:
                if not re.search(r"(?:^|[;\s])esac(?:\s|;|$)", m_case.group(1)):
                    in_case += 1
                    cur_case_opts = []
                continue
            if in_case > 0:
                if re.search(r"(?:^|[;\s])esac(?:\s|;|$)", s_mk):
                    in_case -= 1
                    cur_case_opts = []
                    continue
                mp = re.match(r"^([^)]+)\)(.*)$", s_cl)
                if mp and "(" not in mp.group(1).lstrip("("):
                    cur_case_opts = []
                    for tok in mp.group(1).split("|"):
                        tok = tok.strip().strip("\"'")
                        if OPT_TOKEN_RE.fullmatch(tok):
                            cur_case_opts.append(tok)
                    arm_body = mp.group(2)
                    for arr in exec_arrays:
                        if re.search(rf'\b{re.escape(arr)}\+=\(\s*"?\$1"?(?:\s|\))', arm_body):
                            forwarded.update(cur_case_opts)
                    if ";;" in s_mk:
                        cur_case_opts = []
                elif cur_case_opts:
                    for arr in exec_arrays:
                        if re.search(rf'\b{re.escape(arr)}\+=\(\s*"?\$1"?(?:\s|\))', s_cl):
                            forwarded.update(cur_case_opts)
                    if ";;" in s_mk:
                        cur_case_opts = []

            for m_add in re.finditer(r"\b([A-Za-z_][A-Za-z0-9_]*)\+=\(([^)]*)\)", s_cl):
                arr_name, inner = m_add.group(1), m_add.group(2)
                if arr_name in exec_arrays:
                    for w in split_words_outside_quotes(inner):
                        uw = unquote_shell_rhs(w)
                        if OPT_TOKEN_RE.fullmatch(uw):
                            forwarded.add(uw)

    FORWARDED_OPTS_CACHE[rel] = forwarded
    return forwarded


# ---- 3. 終了コードの経路検査 ----
COMMON_FN_EXITS_CACHE = None


def get_common_fn_exits():
    """lanes/_common.sh の関数定義を実際に読み、関数ごとの明示 exit コード集合を返す（関数名での数値決め打ちはしない）。"""
    global COMMON_FN_EXITS_CACHE
    if COMMON_FN_EXITS_CACHE is not None:
        return COMMON_FN_EXITS_CACHE
    fn_exits = {}
    cmn_rel = "lanes/_common.sh"
    if not is_regular_file(os.path.join(kit, cmn_rel)):
        COMMON_FN_EXITS_CACHE = fn_exits
        return fn_exits
    _, _, _ = parse_shell_file(cmn_rel)
    raw_lines = open(os.path.join(kit, cmn_rel), encoding="utf-8").read().splitlines()
    cur_fn = None
    brace_depth = 0
    for raw in raw_lines:
        if raw.lstrip().startswith("#"):
            continue
        cl = strip_comment_outside_quotes(raw)
        mk = re.sub(r"\$\{[^}]*\}", "", mask_quotes(cl))
        if cur_fn is None:
            m_start = re.match(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{(.*)$", mk)
            if m_start:
                fn = m_start.group(1)
                rest = m_start.group(2)
                codes = {int(m.group(1)) for m in re.finditer(r"(?<![A-Za-z0-9_-])exit\s+(\d+)\b", rest)}
                delta = 1 + rest.count("{") - rest.count("}")
                if delta <= 0:
                    if codes:
                        fn_exits[fn] = codes
                else:
                    cur_fn = fn
                    brace_depth = delta
                    fn_exits.setdefault(fn, set()).update(codes)
        else:
            codes = {int(m.group(1)) for m in re.finditer(r"(?<![A-Za-z0-9_-])exit\s+(\d+)\b", mk)}
            fn_exits[cur_fn].update(codes)
            brace_depth += mk.count("{") - mk.count("}")
            if brace_depth <= 0:
                cur_fn = None
                brace_depth = 0
    COMMON_FN_EXITS_CACHE = fn_exits
    return fn_exits


def extract_py_ast_exits(py_src):
    codes = set()
    try:
        tree = ast.parse(py_src)
    except SyntaxError:
        return codes
    has_main_exit = False
    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            fn_name = ""
            if isinstance(node.func, ast.Attribute):
                fn_name = node.func.attr
            elif isinstance(node.func, ast.Name):
                fn_name = node.func.id
            if fn_name == "exit":
                if node.args and isinstance(node.args[0], ast.Constant) and isinstance(node.args[0].value, int):
                    codes.add(node.args[0].value)
                elif node.args and isinstance(node.args[0], ast.Call):
                    has_main_exit = True
    if has_main_exit:
        for node in ast.walk(tree):
            if isinstance(node, ast.Return) and isinstance(node.value, ast.Constant) and isinstance(node.value.value, int):
                codes.add(node.value.value)
            elif isinstance(node, ast.Return) and isinstance(node.value, ast.Name):
                ret_var = node.value.id
                for sub in ast.walk(tree):
                    if isinstance(sub, ast.Assign):
                        for t in sub.targets:
                            if isinstance(t, ast.Name) and t.id == ret_var and isinstance(sub.value, ast.Constant) and isinstance(sub.value.value, int):
                                codes.add(sub.value.value)
                            elif isinstance(t, ast.Tuple) and isinstance(sub.value, ast.Tuple):
                                for te, ve in zip(t.elts, sub.value.elts):
                                    if isinstance(te, ast.Name) and te.id == ret_var and isinstance(ve, ast.Constant) and isinstance(ve.value, int):
                                        codes.add(ve.value)
    if tree.body and not isinstance(tree.body[-1], ast.Raise):
        last_src = ast.get_source_segment(py_src, tree.body[-1]) or ""
        if "sys.exit" not in last_src:
            codes.add(0)
    return codes


def extract_entry_exits(rel, visited=None):
    if visited is None:
        visited = set()
    if rel in visited:
        return set()
    visited.add(rel)
    path = os.path.join(kit, rel)
    if not is_regular_file(path):
        return set()
    if rel.endswith(".py"):
        return extract_py_ast_exits(open(path, encoding="utf-8").read())

    sh_lines, _, embedded_py = parse_shell_file(rel)
    sh_clean = "\n".join(cl for _, cl, _ in sh_lines)
    sh_masked = "\n".join(mk for _, _, mk in sh_lines)
    codes = set()

    for m in re.finditer(r"(?<![A-Za-z0-9_-])exit\s+(\d+)\b", sh_masked):
        codes.add(int(m.group(1)))

    exit_vars = set()
    for _, cl, _ in sh_lines:
        for clause in split_clauses_outside_quotes(cl):
            cs = clause.strip()
            m_ev = re.match(r"""^(?:.*\s)?exit\s+"?\$(?:\{?([A-Za-z_][A-Za-z0-9_]*)\}?)"?\s*$""", cs)
            if m_ev:
                exit_vars.add(m_ev.group(1))
    expanded = True
    while expanded:
        expanded = False
        for v in list(exit_vars):
            for m in re.finditer(rf"\b{re.escape(v)}=\"?\$(?:\{{?([A-Za-z_][A-Za-z0-9_]*)\}}?)\"?", sh_clean):
                if m.group(1) not in exit_vars:
                    exit_vars.add(m.group(1))
                    expanded = True
    for v in exit_vars:
        for m in re.finditer(rf"\b{re.escape(v)}=(\d+)\b", sh_masked):
            codes.add(int(m.group(1)))

    for m in re.finditer(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\|\|\s*exit\s+\$\?", sh_clean):
        fn = m.group(1)
        m_fn = re.search(rf"^{re.escape(fn)}\(\)\s*\{{(.*?)^\}}", sh_masked, re.M | re.S)
        if m_fn:
            for rm in re.finditer(r"\breturn\s+(\d+)\b", m_fn.group(1)):
                codes.add(int(rm.group(1)))

    if "_common.sh" in sh_clean:
        for fn, fn_codes in get_common_fn_exits().items():
            if re.search(rf"\b{re.escape(fn)}\b", sh_masked):
                codes |= fn_codes
        if re.search(r"\bdie\b", sh_masked) and re.search(r"die\(\)\s*\{[^\n]*lanes_die", sh_masked):
            codes |= get_common_fn_exits().get("lanes_die", set())

    if "lanes.env" in sh_clean or "_strip-env.zsh" in sh_clean or "_common.sh" in sh_clean:
        env_path = os.path.join(kit, "lanes/lanes.env")
        if is_regular_file(env_path):
            _, _, _ = parse_shell_file("lanes/lanes.env")
            env_mk = "\n".join(mk for _, _, mk in SHELL_PARSE_CACHE["lanes/lanes.env"][0])
            for m in re.finditer(r"(?<![A-Za-z0-9_-])(?:return|exit)\s+(\d+)\b", env_mk):
                codes.add(int(m.group(1)))

    non_empty = [mk.strip() for _, _, mk in sh_lines if mk.strip()]
    if non_empty:
        last_stmt = non_empty[-1]
        if not re.match(r"^(?:exit|exec)\b", last_stmt) and "exec " not in last_stmt:
            codes.add(0)

    for _, py_src in embedded_py:
        if "argv" in py_src or "sys.exit" in py_src:
            codes |= extract_py_ast_exits(py_src)

    delegated = set()
    for m in re.finditer(
        r"""exec\s+(?:/bin/)?(?:zsh|bash|python3)\b[^\n]*?(?:\$LANES_DIR|\$SCRIPT_DIR|\$\{0:A:h\})/([A-Za-z0-9_.-]+\.(?:sh|py))""",
        sh_clean,
    ):
        delegated.add(os.path.normpath(os.path.join(os.path.dirname(rel), m.group(1))))
    if "$LANES_DIR/$target" in sh_clean:
        for m in re.finditer(r"\btarget=([A-Za-z0-9_.-]+\.sh)\b", sh_clean):
            delegated.add(os.path.normpath(os.path.join(os.path.dirname(rel), m.group(1))))
    if "CLEANUP_CMD=" in sh_clean:
        for m in re.finditer(r"CLEANUP_CMD=\([^\n]*?\$SCRIPT_DIR/([A-Za-z0-9_.-]+\.sh)", sh_clean):
            delegated.add(os.path.normpath(os.path.join(os.path.dirname(rel), m.group(1))))
    for d in delegated:
        codes |= extract_entry_exits(d, visited)
    return codes


# ---- 4. 記録の語（record）の書き込み先別・全書き出し単位検査 ----
def token_boundary_regex(token):
    start_b = r"(?:^|(?<=[\s\"'`]))"
    if token.endswith(("=", ":")):
        end_b = r""
    elif token.startswith("## "):
        end_b = r"(?:$|(?=[\s（(\"']))"
    else:
        end_b = r"(?:$|(?=[\s\"'`);]))"
    return re.compile(start_b + re.escape(token) + end_b, re.M)


def analyze_py_ast_prints(py_src):
    """Python AST から (全 stdout 出力文字列, until_wake 終了前分岐ごとの出力文字列一覧) を返す。"""
    try:
        tree = ast.parse(py_src)
    except SyntaxError:
        return "", []

    var_exprs = {}

    def record_assign(name, val_node):
        var_exprs.setdefault(name, []).append(val_node)

    for node in ast.walk(tree):
        if isinstance(node, ast.Assign):
            for t in node.targets:
                if isinstance(t, ast.Name):
                    record_assign(t.id, node.value)
        elif isinstance(node, ast.AugAssign) and isinstance(node.target, ast.Name):
            record_assign(node.target.id, node.value)
        elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
            if node.func.attr in ("append", "extend") and isinstance(node.func.value, ast.Name) and node.args:
                record_assign(node.func.value.id, node.args[0])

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
        if isinstance(expr, (ast.List, ast.Tuple, ast.Set)):
            res = []
            for e in expr.elts:
                res.extend(eval_strings(e, depth + 1, seen_vars))
            return res
        if isinstance(expr, ast.ListComp):
            return eval_strings(expr.elt, depth + 1, seen_vars)
        if isinstance(expr, ast.Call):
            res = []
            if isinstance(expr.func, ast.Attribute):
                res.extend(eval_strings(expr.func.value, depth + 1, seen_vars))
            for a in expr.args:
                res.extend(eval_strings(a, depth + 1, seen_vars))
            return res
        if isinstance(expr, ast.Name) and expr.id not in seen_vars:
            res = []
            next_seen = seen_vars | {expr.id}
            for rhs in var_exprs.get(expr.id, []):
                res.extend(eval_strings(rhs, depth + 1, next_seen))
            return res
        return []

    def is_stdout_print(call_node):
        if not (isinstance(call_node, ast.Call) and isinstance(call_node.func, ast.Name) and call_node.func.id == "print"):
            return False
        for kw in call_node.keywords:
            if kw.arg == "file":
                seg = ast.get_source_segment(py_src, kw.value) or ""
                if "stderr" in seg:
                    return False
        return True

    printed = []
    for node in ast.walk(tree):
        if is_stdout_print(node):
            for arg in node.args:
                printed.extend(eval_strings(arg))

    # until_wake 条件付きで終了（または直後に return）する分岐ごとの stdout print
    until_wake_branches = []
    for parent in ast.walk(tree):
        body = getattr(parent, "body", None)
        if not isinstance(body, list):
            continue
        for i, stmt in enumerate(body):
            if isinstance(stmt, ast.If):
                test_seg = ast.get_source_segment(py_src, stmt.test) or ""
                if "until_wake" not in test_seg or "not " in test_seg:
                    continue
                ends_with_return = any(isinstance(s, ast.Return) for s in stmt.body) or (
                    i + 1 < len(body) and isinstance(body[i + 1], ast.Return)
                )
                if not ends_with_return:
                    continue
                b_strs = []
                for sub in ast.walk(stmt):
                    if is_stdout_print(sub):
                        for arg in sub.args:
                            b_strs.extend(eval_strings(arg))
                until_wake_branches.append("\n".join(b_strs))

    return "\n".join(printed), until_wake_branches


KNOWN_RECORD_SUFFIXES = (
    ".evidence.md",
    ".prompt.md",
    ".meta.txt",
    ".done",
    ".pid",
    ".lane",
    ".log",
    ".json",
    ".lock",
)


def collect_shell_var_info(sh_lines):
    """ファイル内の変数代入から (var_rhs, var_dest) を構築する。左辺の VAR= 自身は一切含めない。"""
    var_rhs = {}

    def add_rhs(name, raw_val):
        u = unquote_shell_rhs(raw_val)
        var_rhs.setdefault(name, []).append(u)
        # ${2:-VERDICT: NONE} などのパラメータ既定値も独立した右辺候補として保持
        for m_def in re.finditer(r"\$\{[A-Za-z0-9_]+:?-(.*?)\}", u):
            var_rhs[name].append(unquote_shell_rhs(m_def.group(1)))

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
                    mw = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\+?=(.*)$", w, re.S)
                    if mw:
                        add_rhs(mw.group(1), mw.group(2))
            elif words and all(re.match(r"^[A-Za-z_][A-Za-z0-9_]*\+?=", w, re.S) for w in words):
                for w in words:
                    mw = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\+?=(.*)$", w, re.S)
                    if mw:
                        add_rhs(mw.group(1), mw.group(2))

    var_dest = {}
    for v, rhs_list in var_rhs.items():
        for rhs in rhs_list:
            clean_rhs = rhs.strip().strip("\"'")
            for suf in KNOWN_RECORD_SUFFIXES:
                if clean_rhs.endswith(suf):
                    var_dest[v] = suf
                    break
            if v in var_dest:
                break
    for _ in range(3):
        changed = False
        for v, rhs_list in var_rhs.items():
            if v in var_dest:
                continue
            for rhs in rhs_list:
                m_ref = re.fullmatch(r"""["']?\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))["']?""", rhs.strip())
                if m_ref:
                    ref_name = m_ref.group(1) or m_ref.group(2)
                    if ref_name in var_dest:
                        var_dest[v] = var_dest[ref_name]
                        changed = True
                        break
        if not changed:
            break
    return var_rhs, var_dest


def resolve_target_dest(expr, var_dest):
    s = expr.strip()
    unq = unquote_shell_rhs(s)
    for suf in KNOWN_RECORD_SUFFIXES:
        if unq.endswith(suf):
            return suf
    for m_v in re.finditer(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)(?:[:#%/-][^}]*)?\}|([A-Za-z_][A-Za-z0-9_]*))", s):
        vn = m_v.group(1) or m_v.group(2)
        if vn in var_dest:
            return var_dest[vn]
    return "other"


def expand_unit_payloads(payloads, var_rhs):
    """その書き出し単位の中で参照されている変数（$VAR / ${VAR...}）の右辺値だけをその単位へ展開する。"""
    out = list(payloads)
    referenced = set()
    for p in payloads:
        for m in re.finditer(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)(?:[:#%/-][^}]*)?\}|([A-Za-z_][A-Za-z0-9_]*))", p):
            referenced.add(m.group(1) or m.group(2))
    for _ in range(2):
        added = set()
        for v in referenced:
            for rhs in var_rhs.get(v, []):
                out.append(rhs)
                for m in re.finditer(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)(?:[:#%/-][^}]*)?\}|([A-Za-z_][A-Za-z0-9_]*))", rhs):
                    cand = m.group(1) or m.group(2)
                    if cand not in referenced:
                        added.add(cand)
        if not added:
            break
        referenced |= added
    return "\n".join(out)


def extract_print_payload_from_clause(cs_no_redir):
    m_pr = re.match(r"^(print|echo|printf)\b(.*)$", cs_no_redir, re.S)
    if not m_pr:
        return None
    cmd, rest = m_pr.group(1), m_pr.group(2).strip()
    if cmd == "print":
        if re.match(r"^-(?:[A-Za-z]*u2\b|u\s)", rest):
            return None
        while True:
            m_fl = re.match(r"^-(?:[rnl]+|-)\s+(.*)$", rest, re.S)
            if not m_fl:
                break
            rest = m_fl.group(1).strip()
    elif cmd == "echo":
        while True:
            m_fl = re.match(r"^-[neE]+\s+(.*)$", rest, re.S)
            if not m_fl:
                break
            rest = m_fl.group(1).strip()
    return unquote_shell_rhs(rest)


COMMON_DONE_HELPERS_CACHE = None


def get_common_done_helpers():
    """lanes/_common.sh の関数定義から、.done へ > リダイレクトで書き込む関数と、判定行として出力される位置引数番号を関数名非依存で自動発見する。"""
    global COMMON_DONE_HELPERS_CACHE
    if COMMON_DONE_HELPERS_CACHE is not None:
        return COMMON_DONE_HELPERS_CACHE
    helpers = {}
    cmn_rel = "lanes/_common.sh"
    if not is_regular_file(os.path.join(kit, cmn_rel)):
        COMMON_DONE_HELPERS_CACHE = helpers
        return helpers

    sh_lines, _, _ = parse_shell_file(cmn_rel)
    _, var_dest = collect_shell_var_info(sh_lines)

    cur_fn = None
    fn_depth = 0
    fn_lines = []
    funcs = []
    for _, cl, mk in sh_lines:
        mk_np = re.sub(r"\$\{[^}]*\}", "", mk)
        if cur_fn is None:
            m_fn = re.match(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{(.*)$", mk_np, re.S)
            if m_fn:
                fn = m_fn.group(1)
                rest_mk = m_fn.group(2)
                delta = 1 + rest_mk.count("{") - rest_mk.count("}")
                m_cl = re.match(r"^\s*[A-Za-z_][A-Za-z0-9_]*\s*\(\)\s*\{(.*)$", cl, re.S)
                first_body = m_cl.group(1) if m_cl else ""
                if delta <= 0:
                    funcs.append((fn, [first_body]))
                else:
                    cur_fn = fn
                    fn_depth = delta
                    fn_lines = [first_body]
        else:
            fn_lines.append(cl)
            fn_depth += mk_np.count("{") - mk_np.count("}")
            if fn_depth <= 0:
                funcs.append((cur_fn, fn_lines))
                cur_fn = None
                fn_depth = 0
                fn_lines = []

    for fn, body_lines in funcs:
        body_txt = "\n".join(body_lines)
        has_done_redir = False
        for m_rd in re.finditer(r'(?<!>)>\s*("[^"]+"|\'[^\']+\'|\S+)', body_txt):
            if resolve_target_dest(m_rd.group(1), var_dest) == ".done":
                has_done_redir = True
                break
        if not has_done_redir:
            continue
        param_map = {}
        for bl in body_lines:
            for clause in split_clauses_outside_quotes(bl):
                words = split_words_outside_quotes(clause.strip())
                for w in words:
                    mw = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=[\"']?\$\{?([1-9])(?:[:-][^}]*)?\}?[\"']?$", w)
                    if mw:
                        param_map[mw.group(1)] = int(mw.group(2))
        verdict_idxs = set()
        for bl in body_lines:
            for clause in split_clauses_outside_quotes(bl):
                p = extract_print_payload_from_clause(clause.strip())
                if p:
                    m_pv = re.fullmatch(r"\$(?:\{([A-Za-z0-9_]+)\}|([A-Za-z0-9_]+))", p.strip())
                    if m_pv:
                        vn = m_pv.group(1) or m_pv.group(2)
                        if vn.isdigit():
                            verdict_idxs.add(int(vn))
                        elif vn in param_map:
                            verdict_idxs.add(param_map[vn])
        if verdict_idxs:
            helpers[fn] = sorted(verdict_idxs)

    # 2 段ラッパー関数（位置引数をそのまま完了関数へ中継する関数）も関数名非依存で自動追跡する
    for _ in range(2):
        changed = False
        for fn, body_lines in funcs:
            if fn in helpers:
                continue
            param_map = {}
            for bl in body_lines:
                for clause in split_clauses_outside_quotes(bl):
                    for w in split_words_outside_quotes(clause.strip()):
                        mw = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=[\"']?\$\{?([1-9])(?:[:-][^}]*)?\}?[\"']?$", w)
                        if mw:
                            param_map[mw.group(1)] = int(mw.group(2))
            relayed = set()
            for bl in body_lines:
                for clause in split_clauses_outside_quotes(bl):
                    words = split_words_outside_quotes(clause.strip())
                    if words and words[0] in helpers:
                        for idx_arg in helpers[words[0]]:
                            if len(words) > idx_arg:
                                arg_val = unquote_shell_rhs(words[idx_arg]).strip()
                                m_pv = re.fullmatch(r"\$(?:\{([A-Za-z0-9_]+)\}|([A-Za-z0-9_]+))", arg_val)
                                if m_pv:
                                    vn = m_pv.group(1) or m_pv.group(2)
                                    if vn.isdigit():
                                        relayed.add(int(vn))
                                    elif vn in param_map:
                                        relayed.add(param_map[vn])
            if relayed:
                helpers[fn] = sorted(relayed)
                changed = True
        if not changed:
            break

    COMMON_DONE_HELPERS_CACHE = helpers
    return helpers


WRITER_ANALYSIS_CACHE = {}


def analyze_writer_file(rel):
    """ファイルを書き込み先ごとの単位に分解して返す。"""
    if rel in WRITER_ANALYSIS_CACHE:
        return WRITER_ANALYSIS_CACHE[rel]
    path = os.path.join(kit, rel)
    if not is_regular_file(path):
        WRITER_ANALYSIS_CACHE[rel] = None
        return None
    if rel.endswith(".py"):
        py_out, uw_branches = analyze_py_ast_prints(open(path, encoding="utf-8").read())
        res = {
            "is_py": True,
            "write_units": {"stdout": [py_out] if py_out else []},
            "py_stdout": py_out,
            "until_wake_branches": uw_branches,
            "done_call_text": "",
            "status_words": set(),
        }
        WRITER_ANALYSIS_CACHE[rel] = res
        return res

    sh_lines, heredocs, embedded_py = parse_shell_file(rel)
    var_rhs, var_dest = collect_shell_var_info(sh_lines)
    done_helpers = get_common_done_helpers()

    raw_write_units = {}   # dest -> list of payload_lists
    done_call_payloads = []
    status_line_vars = set()
    direct_status_words = set()

    def add_unit(mode, dest, payloads):
        if not payloads or dest in ("stderr", ".lane", ".lock"):
            return
        if mode == "write":
            raw_write_units.setdefault(dest, []).append(payloads)

    def collect_payloads_from_text(block_text):
        pls = []
        for b_line in block_text.splitlines():
            if "osascript" in mask_quotes(b_line):
                continue
            for clause in split_clauses_outside_quotes(b_line):
                cs = clause.strip()
                cs = re.sub(r"^(?:then|else|do|\{|\()\s+", "", cs)
                cs = re.sub(r"\s*(?:\}|\))\s*$", "", cs).strip()
                if not cs or re.match(r"^(?:if\s+|elif\s+|while\s+|!\s*)*(?:\[\[|\[)(?:\s|$)", cs):
                    continue
                if re.search(r"(?:^|\s)(?:1?>&2|2>&1\s+>&2)\b", mask_quotes(cs)):
                    continue
                cs_no_redir = re.sub(r"""\s+\d*>>?\s*(?:"[^"]*"|'[^']*'|\S+)\s*$""", "", cs).strip()
                p = extract_print_payload_from_clause(cs_no_redir)
                if p is not None:
                    pls.append(p)
        return pls

    i = 0
    n = len(sh_lines)
    while i < n:
        lineno, cl, mk = sh_lines[i]
        mk_np = re.sub(r"\$\{[^}]*\}", "", mk).strip()

        # 1) 複数行の複合ブロック { ... } > target / { ... } | writer target
        is_fn_def = bool(re.match(r"^[A-Za-z_][A-Za-z0-9_]*\s*\(\)\s*\{", mk_np))
        if not is_fn_def and re.match(r"^\{\s*(?:$|[^}])", mk_np) and (mk_np.count("{") - mk_np.count("}")) > 0:
            depth = mk_np.count("{") - mk_np.count("}")
            inner_lines = [re.sub(r"^\s*\{\s*", "", cl, count=1)]
            j = i + 1
            tail_cl = ""
            tail_mk = ""
            while j < n and depth > 0:
                _, j_cl, j_mk = sh_lines[j]
                j_np = re.sub(r"\$\{[^}]*\}", "", j_mk)
                depth += j_np.count("{") - j_np.count("}")
                if depth <= 0:
                    m_close = re.match(r"^(.*)\}(.*)$", j_cl, re.S)
                    m_close_mk = re.match(r"^(.*)\}(.*)$", j_mk, re.S)
                    if m_close:
                        inner_lines.append(m_close.group(1))
                        tail_cl = m_close.group(2).strip()
                        tail_mk = m_close_mk.group(2).strip() if m_close_mk else ""
                    else:
                        inner_lines.append(j_cl)
                    j += 1
                    break
                inner_lines.append(j_cl)
                j += 1

            if re.search(r"(?:^|\s)(?:1?>&2|2>&1\s+>&2)\b", tail_mk):
                i = j
                continue
            pls = collect_payloads_from_text("\n".join(inner_lines))
            m_app = re.match(r"""^>>\s*("[^"]*"|'[^']*'|\S+)""", tail_cl)
            m_wrt = re.match(r"""^>\s*("[^"]*"|'[^']*'|\S+)""", tail_cl)
            m_pip = re.match(r"""^\|\s*(.+)$""", tail_cl)
            if m_app:
                add_unit("append", resolve_target_dest(m_app.group(1), var_dest), pls)
            elif m_wrt:
                add_unit("write", resolve_target_dest(m_wrt.group(1), var_dest), pls)
            elif m_pip:
                d = resolve_target_dest(m_pip.group(1), var_dest)
                add_unit("write", d if d != "other" else "stdout", pls)
            else:
                for p in pls:
                    add_unit("write", "stdout", [p])
            i = j
            continue

        i += 1
        if "osascript" in mk:
            continue

        # 2) 単一論理行のパイプライン: print ... | writer "$PIDFILE" など
        pipe_parts = split_top_pipeline(cl)
        if len(pipe_parts) >= 2:
            rhs_dest = resolve_target_dest(pipe_parts[-1], var_dest)
            if rhs_dest != "other":
                pls = collect_payloads_from_text(pipe_parts[0])
                add_unit("write", rhs_dest, pls)
                continue

        # 3) 単一行の複合ブロック { ... } > target / >> target / >&2
        m_sb = re.match(r"^\s*\{(.*)\}\s*(.+)$", cl, re.S)
        if m_sb and not is_fn_def:
            sb_body, sb_tail = m_sb.group(1), m_sb.group(2).strip()
            sb_tail_mk = mask_quotes(sb_tail)
            if re.search(r"(?:^|\s)(?:1?>&2|2>&1\s+>&2)\b", sb_tail_mk):
                continue
            m_app = re.match(r"""^>>\s*("[^"]*"|'[^']*'|\S+)""", sb_tail)
            m_wrt = re.match(r"""^>\s*("[^"]*"|'[^']*'|\S+)""", sb_tail)
            if m_app or m_wrt:
                pls = collect_payloads_from_text(sb_body)
                if m_app:
                    add_unit("append", resolve_target_dest(m_app.group(1), var_dest), pls)
                else:
                    add_unit("write", resolve_target_dest(m_wrt.group(1), var_dest), pls)
                continue

        # 4) 通常の単文・節
        for clause in split_clauses_outside_quotes(cl):
            cs = clause.strip()
            cs = re.sub(r"^(?:then|else|do|\{|\()\s+", "", cs)
            cs = re.sub(r"\s*(?:\}|\))\s*$", "", cs).strip()
            if not cs or re.match(r"^(?:if\s+|elif\s+|while\s+|!\s*)*(?:\[\[|\[)(?:\s|$)", cs):
                continue
            cs_mk = mask_quotes(cs)
            if re.search(r"(?:^|\s)(?:1?>&2|2>&1\s+>&2)\b", cs_mk):
                continue

            mode = "write"
            dest = "stdout"
            m_redir = re.search(r"""\s+\d*(>>?)\s*("[^"]*"|'[^']*'|\S+)\s*$""", cs)
            if m_redir:
                mode = "append" if m_redir.group(1) == ">>" else "write"
                dest = resolve_target_dest(m_redir.group(2), var_dest)
            cs_no_redir = re.sub(r"""\s+\d*>>?\s*(?:"[^"]*"|'[^']*'|\S+)\s*$""", "", cs).strip()

            words = split_words_outside_quotes(cs_no_redir)
            if words and words[0] in done_helpers:
                for idx_arg in done_helpers[words[0]]:
                    if len(words) > idx_arg:
                        done_call_payloads.append(unquote_shell_rhs(words[idx_arg]))
                continue

            p = extract_print_payload_from_clause(cs_no_redir)
            if p is not None:
                add_unit(mode, dest, [p])
                if mode == "write" and dest == "stdout":
                    # printf '%-8s ...' "$state" のような状態行フォーマット出力の追跡
                    if cs_no_redir.startswith("printf"):
                        m_st = re.search(r"""%-?\d*s.*?\s+"?\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))"?""", cs_no_redir)
                        if m_st:
                            status_line_vars.add(m_st.group(1) or m_st.group(2))
                    elif not p.startswith(" ") and re.match(r"^[A-Z][A-Z0-9_]*\s{2,}", p):
                        direct_status_words.add(p.split()[0])

    for _, hdr, body in heredocs:
        if re.search(r"\bcat\s+<<", hdr) and ">&2" not in mask_quotes(hdr):
            m_redir = re.search(r"""\s+\d*(>>?)\s*("[^"]*"|'[^']*'|\S+)""", hdr)
            if m_redir:
                mode = "append" if m_redir.group(1) == ">>" else "write"
                dest = resolve_target_dest(m_redir.group(2), var_dest)
            else:
                mode, dest = "write", "stdout"
            add_unit(mode, dest, [l for _, l in body])

    py_stdout_parts = []
    for _, py_src in embedded_py:
        py_out, _ = analyze_py_ast_prints(py_src)
        if py_out:
            py_stdout_parts.append(py_out)
            add_unit("write", "stdout", [py_out])

    expanded_units = {
        dest: [expand_unit_payloads(pls, var_rhs) for pls in unit_list]
        for dest, unit_list in raw_write_units.items()
    }
    status_words = set(direct_status_words)
    for sv in status_line_vars:
        for rhs in var_rhs.get(sv, []):
            if rhs:
                status_words.add(rhs)

    res = {
        "is_py": False,
        "write_units": expanded_units,
        "py_stdout": "\n".join(py_stdout_parts),
        "until_wake_branches": [],
        "done_call_text": expand_unit_payloads(done_call_payloads, var_rhs) if done_call_payloads else "",
        "status_words": status_words,
    }
    WRITER_ANALYSIS_CACHE[rel] = res
    return res


def check_all_records():
    promised_by_file = {}
    for _, rel, tok in records:
        promised_by_file.setdefault(rel, set()).add(tok)

    checked_status_files = set()
    for lineno, rel, token in records:
        item_label = f"record {rel} {token}"
        info = analyze_writer_file(rel)
        if info is None:
            fail(f"{compat_rel}:{lineno}", item_label, f"名指ししたファイル {rel} が通常のファイルとして存在しない")
            continue
        rx = token_boundary_regex(token)
        units = info["write_units"]

        if token.startswith("## "):
            ev_units = units.get(".evidence.md", [])
            if not ev_units or not all(rx.search(u) for u in ev_units):
                fail(
                    f"{compat_rel}:{lineno}",
                    item_label,
                    f"{rel} の .evidence.md 書き出し分岐の全部（{len(ev_units)} 箇所）に '{token}' が揃っていない",
                )
        elif token.startswith("SCREEN_VERDICT:"):
            pr_units = units.get(".prompt.md", [])
            if not pr_units or not all(rx.search(u) for u in pr_units):
                fail(
                    f"{compat_rel}:{lineno}",
                    item_label,
                    f"{rel} の .prompt.md 書き出し文にキー境界一致の '{token}' が無い",
                )
        elif token.startswith("VERDICT:"):
            done_units = units.get(".done", [])
            if done_units:
                if token == "VERDICT: NONE":
                    if not all(rx.search(u) for u in done_units):
                        fail(
                            f"{compat_rel}:{lineno}",
                            item_label,
                            f"{rel} の .done 書き出し分岐の全部（{len(done_units)} 箇所）に '{token}' が揃っていない",
                        )
                else:
                    if not (any(rx.search(u) for u in done_units) or rx.search(info["py_stdout"])):
                        fail(f"{compat_rel}:{lineno}", item_label, f"{rel} の判定書き出しに '{token}' が無い")
            else:
                if not rx.search(info["done_call_text"]):
                    fail(f"{compat_rel}:{lineno}", item_label, f"{rel} から .done へ渡す判定値に '{token}' が無い")
        elif ".done" in units or ".pid" in units:
            done_units = units.get(".done", [])
            pid_units = units.get(".pid", [])
            ok_done = bool(done_units) and all(rx.search(u) for u in done_units)
            if token.startswith("child_"):
                ok_pid = bool(pid_units) and any(rx.search(u) for u in pid_units)
            else:
                ok_pid = bool(pid_units) and all(rx.search(u) for u in pid_units)
            if not (ok_done or ok_pid):
                fail(
                    f"{compat_rel}:{lineno}",
                    item_label,
                    f"{rel} の該当記録ファイル（.done / .pid）の全書き出し文にキー境界一致の '{token}' が揃っていない",
                )
        else:
            out_units = units.get("stdout", [])
            joined_out = "\n".join(out_units)
            if not rx.search(joined_out):
                fail(f"{compat_rel}:{lineno}", item_label, f"{rel} の標準出力の書き出し文にキー境界一致の '{token}' が無い")
                continue
            if info["is_py"] and token == "RE-ARM:" and info["until_wake_branches"]:
                if not all(rx.search(b) for b in info["until_wake_branches"]):
                    fail(
                        f"{compat_rel}:{lineno}",
                        item_label,
                        f"{rel} の until_wake 終了分岐の全部に '{token}' が揃っていない",
                    )
            if info["status_words"] and rel not in checked_status_files:
                checked_status_files.add(rel)
                unlisted = sorted(info["status_words"] - promised_by_file.get(rel, set()))
                if unlisted:
                    fail(
                        f"{compat_rel}:{lineno}",
                        item_label,
                        f"{rel} の状態行分岐に約束外の先頭語がある: {', '.join(unlisted)}",
                    )


# ---- 実行 ----
check_settings_and_envs()

entry_own_opts = {}
entry_all_opts = {}
entry_exits_cache = {}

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
    entry_exits_cache[ent] = extract_entry_exits(ent)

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
    if ent in entry_exits_cache and code not in entry_exits_cache[ent]:
        fail(f"{compat_rel}:{lineno}", item_label, f"{ent} に終了コード {code} で終わる経路が無い")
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

# 2. 検査器自体の破壊試験（小さな固定見本キットを一時フォルダに作り、本体コードの内部整形に依存せず全検査軸の赤・緑を確かめる）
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
if [[ "${2:-}" == "skip" ]]; then
  {
    print -- "## Sample レビュー証跡（a）"
  } > "$evidence"
  lanes_mark_done 0 "VERDICT: CLEAN" "skip"
  exit 0
fi
{
  print -- "## Sample レビュー証跡（a）"
} > "$evidence"
{
  print -- "最後に SCREEN_VERDICT: CLEAN または SCREEN_VERDICT: NEEDS_FIX を出す"
} > "$prompt"
lanes_mark_done 0 "VERDICT: NEEDS_FIX" "normal"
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


def run_child():
    return subprocess.Popen(["zsh", "-f", "child.sh", "--no-append"])


def main():
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--check", action="store_true")
    parser.parse_args()
    msg = "WAKE: ok"
    print(msg)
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
record lanes/_common.sh VERDICT: NONE
record lanes/_common.sh pid=
record lanes/_common.sh child_pid=
record lanes/run-worker.sh ## Sample レビュー証跡
record lanes/run-worker.sh VERDICT: CLEAN
record lanes/run-worker.sh VERDICT: NEEDS_FIX
record lanes/run-worker.sh SCREEN_VERDICT: CLEAN
record lanes/run-worker.sh SCREEN_VERDICT: NEEDS_FIX
record lanes/run-entry.sh RUNNING
record lanes/run-entry.sh DONE
record lanes/watch_core.py WAKE:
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

# 1) 設定キーの名前を変える / 固定代入にして上書きを壊す
mut_setting_rename() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/lanes.env"; open(p,"w").write("LANES_TOOL_LIST=\"${LANES_TOOL_LIST:-claude}\"\n")' "$1"; }
assert_sample_red "setting-rename" "setting LANES_TOOLS:" mut_setting_rename

mut_setting_fixed() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/lanes.env"; open(p,"w").write("LANES_TOOLS=\"claude\"\n")' "$1"; }
assert_sample_red "setting-no-override" "setting LANES_TOOLS:" mut_setting_fixed

# 2) 入口・受け手・渡す側のオプションを壊す / Python 比較の --linger を壊す
mut_opt_del() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("--dry-run) shift ;;\n",""); open(p,"w").write(s)' "$1"; }
assert_sample_red "option-delete" "option lanes/run-entry.sh --dry-run:" mut_opt_del

mut_recv_opt_del() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("--verify)","--renamed-verify)"); open(p,"w").write(s)' "$1"; }
assert_sample_red "receiver-option-delete" "option lanes/run-entry.sh --verify:" mut_recv_opt_del

mut_forward_opt_rename() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("worker_args+=(--verify","worker_args+=(--starting-point"); open(p,"w").write(s)' "$1"; }
assert_sample_red "forwarded-option-rename" "option lanes/run-entry.sh --verify:" mut_forward_opt_rename

mut_py_linger_cmp() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("[\"--linger\"]","[\"linger\"]"); open(p,"w").write(s)' "$1"; }
assert_sample_red "py-reserved-vs-accepted" "option lanes/run-entry.sh --linger:" mut_py_linger_cmp

# 3) 通常終了側の .done だけ・省略レビュー側の証跡見出しだけ・画面 QA 判定値の片方だけを壊す
mut_normal_done_only() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/_common.sh"; s=open(p).read().replace("EXIT:$rc","CODE:$rc"); open(p,"w").write(s)' "$1"; }
assert_sample_red "done-normal-branch-only" "record lanes/_common.sh EXIT::" mut_normal_done_only

mut_skip_evidence_only() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("## Sample レビュー証跡（a）","## Sample 省略証跡（a）",1); open(p,"w").write(s)' "$1"; }
assert_sample_red "evidence-skip-branch-only" "record lanes/run-worker.sh ## Sample レビュー証跡:" mut_skip_evidence_only

mut_screen_verdict_val() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-worker.sh"; s=open(p).read().replace("SCREEN_VERDICT: CLEAN","SCREEN_VERDICT: PASS"); open(p,"w").write(s)' "$1"; }
assert_sample_red "screen-verdict-clean" "record lanes/run-worker.sh SCREEN_VERDICT: CLEAN:" mut_screen_verdict_val

# 4) 記録のキー境界・写し消失・実行権限・複数行 Python 未分類オプション・テスト対象パス・env export 消失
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

mut_drop_exit_path() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/run-entry.sh"; s=open(p).read().replace("rc_out=10","rc_out=11"); open(p,"w").write(s)' "$1"; }
assert_sample_red "drop-exit-code-path" "exit lanes/run-entry.sh 10:" mut_drop_exit_path

mut_drop_env_export() { "${PY_BIN}" -I -c 'import sys; p=sys.argv[1]+"/lanes/_common.sh"; s=open(p).read().replace("typeset -gx LANES_SCRATCH","local LANES_SCRATCH"); open(p,"w").write(s)' "$1"; }
assert_sample_red "drop-env-export" "env lanes/_common.sh LANES_SCRATCH:" mut_drop_env_export

# 5) 互換性を壊さない内部整理では緑のまま通ること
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
