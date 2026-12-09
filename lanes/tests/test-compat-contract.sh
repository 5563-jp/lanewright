#!/bin/zsh -f
# 互換性の約束（docs/compatibility.md の contract ブロック）とコードの整合テスト。
# 使い方: zsh -f lanes/tests/test-compat-contract.sh [<検査対象のキットルート>]
# 確かめること:
#   1. 前向き（一覧 → コード）:
#      - entry   : 約束した入口のファイルが通常のファイルとして実在する
#      - setting : 設定を読むコード（lanes/lanes.env または lanes/_common.sh の設定読込部）が実際に扱っている
#      - option  : その入口（および exec で引数をそのまま委譲する本体）が引数として解釈している（コメントや usage 文字列は除く）
#      - exit    : その入口（および exec 委譲先・共通部品）にその終了コードで終わる経路がある
#      - record  : 名指ししたファイルがコメントや純粋な比較条件の外でその語を書き出している
#   2. 逆向き（コード → 一覧）:
#      - docs/config.md の表の設定キー（および lanes/lanes.env の既定値定義キー）が、全部 setting か internal にある
#      - 約束した全入口（entry）が引数として解釈しているオプションが、全部 option か internal にある
#   3. 外すと赤になること（引数なしの通常実行時、一時フォルダにキットを写して種類ごとに壊し、1 行の理由を出して赤になることを確かめる）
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
import os
import re
import stat
import sys

kit = sys.argv[1]
compat_rel = "docs/compatibility.md"
compat_path = os.path.join(kit, compat_rel)
errors = []


def fail(loc, item, why):
    errors.append(f"FAIL [{loc}] {item}: {why}")


def is_regular_file(path):
    try:
        st = os.lstat(path)
    except OSError:
        return False
    return stat.S_ISREG(st.st_mode)


if not is_regular_file(compat_path):
    fail(f"{compat_rel}:1", "contract", "約束の文書（docs/compatibility.md）が通常のファイルとして存在しない")
    for e in errors:
        print(e, file=sys.stderr)
    sys.exit(1)

compat_lines = open(compat_path, encoding="utf-8").read().splitlines()

# ---- contract ブロックの読み取り ----
in_block = False
block_start = 0
block_count = 0
seen_items = {}

entries = {}           # file -> lineno
settings = {}          # key -> (lineno, is_internal)
options = {}           # (file, opt) -> (lineno, is_internal)
exits = {}             # (file, int_code) -> lineno
records = []           # (lineno, file, token)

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
    if kind == "entry":
        if len(parts) != 2:
            fail(f"{compat_rel}:{idx}", stripped, "entry は 'entry <相対パス>' の 2 語で書く")
            continue
        entries[parts[1]] = idx
    elif kind == "setting":
        if len(parts) != 2 or not re.fullmatch(r"[A-Z][A-Z0-9_]*", parts[1]):
            fail(f"{compat_rel}:{idx}", stripped, "setting は 'setting <KEY>' の形で書く")
            continue
        if parts[1] in settings:
            fail(f"{compat_rel}:{idx}", stripped, "同じキーが internal と重複している")
            continue
        settings[parts[1]] = (idx, False)
    elif kind == "option":
        if len(parts) != 3 or not parts[2].startswith("-"):
            fail(f"{compat_rel}:{idx}", stripped, "option は 'option <入口> <オプション>' の 3 語で書く")
            continue
        if (parts[1], parts[2]) in options:
            fail(f"{compat_rel}:{idx}", stripped, "同じオプションが internal と重複している")
            continue
        options[(parts[1], parts[2])] = (idx, False)
    elif kind == "exit":
        if len(parts) != 3 or not re.fullmatch(r"\d+", parts[2]):
            fail(f"{compat_rel}:{idx}", stripped, "exit は 'exit <入口> <非負整数>' の 3 語で書く")
            continue
        exits[(parts[1], int(parts[2]))] = idx
    elif kind == "record":
        rec_parts = raw.strip().split(None, 2)
        if len(rec_parts) < 3 or not rec_parts[2]:
            fail(f"{compat_rel}:{idx}", stripped, "record は 'record <ファイル> <語>' の形で書く")
            continue
        records.append((idx, rec_parts[1], rec_parts[2]))
    elif kind == "internal":
        if len(parts) == 3 and parts[1] == "setting" and re.fullmatch(r"[A-Z][A-Z0-9_]*", parts[2]):
            if parts[2] in settings:
                fail(f"{compat_rel}:{idx}", stripped, "同じキーが setting と重複している")
                continue
            settings[parts[2]] = (idx, True)
        elif len(parts) == 4 and parts[1] == "option" and parts[3].startswith("-"):
            if (parts[2], parts[3]) in options:
                fail(f"{compat_rel}:{idx}", stripped, "同じオプションが option と重複している")
                continue
            options[(parts[2], parts[3])] = (idx, True)
        else:
            fail(f"{compat_rel}:{idx}", stripped, "internal は 'internal setting <KEY>' または 'internal option <入口> <オプション>' で書く")
    else:
        fail(f"{compat_rel}:{idx}", stripped, f"未知の項目種別 '{kind}'")

if in_block:
    fail(f"{compat_rel}:{block_start}", "```contract", "閉じていない contract 囲みがある")
if block_count == 0 or not settings or not entries or not options or not exits or not records:
    fail(f"{compat_rel}:1", "contract", "contract 囲みの必須種別（setting / entry / option / exit / record）が揃っていない")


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
            if ch == ";":
                clauses.append("".join(cur))
                cur = []
                i += 1
                continue
        cur.append(ch)
        i += 1
    clauses.append("".join(cur))
    return clauses


def find_heredoc_tag(cleaned_line, remaining_lines):
    """クォート外の <<-? ['"]?TAG['"]? を探し、対応する終端行が後続に実在するときだけ (tag, strip_tabs) を返す。"""
    skel = mask_quotes(cleaned_line)
    # ただし <<'TAG' のクォート内タグ名は元の行から取るため、skel 上の << の位置を使う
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


def parse_shell_file(rel):
    """シェルスクリプトを走査し、(sh_lines[(lineno, cleaned, masked)], heredocs[(lineno, header_cleaned, body_lines)], detach_py_lines[(lineno, line)]) を返す。"""
    path = os.path.join(kit, rel)
    raw = open(path, encoding="utf-8").read()
    lines = raw.splitlines()
    sh_lines = []
    heredocs = []
    detach_py = []
    i = 0
    while i < len(lines):
        line = lines[i]
        lineno = i + 1
        if line.lstrip().startswith("#"):
            i += 1
            continue
        # detach-run.sh の detach_py_source() { print -r -- '...' } 埋め込み Python
        if "detach_py_source()" in line and "'" in line:
            i += 1
            while i < len(lines) and not lines[i].strip().startswith("' }"):
                detach_py.append((i + 1, lines[i]))
                i += 1
            i += 1
            continue
        # 複数行クォート（例: zsh -f -c '...' や LANES_PIDFILE_BASE="..."）を 1 論理行に結合
        logical = line
        end_i = i
        while True:
            cl_try = strip_comment_outside_quotes(logical)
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
            if not in_sq and not in_dq:
                break
            if end_i + 1 >= len(lines):
                break
            end_i += 1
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
    return sh_lines, heredocs, detach_py


# ---- 1. 設定キーの前向き・逆向き検査 ----
def check_settings():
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

    def key_handled_in_code(key):
        # lanes/lanes.env での代入または既定値付き展開
        if re.search(rf"(?<![A-Za-z0-9_]){re.escape(key)}=", env_code):
            return True
        if re.search(rf"\$\{{{re.escape(key)}:?-", env_code):
            return True
        # lanes/_common.sh で LANES_CONF を直接 source して読むキー（LANES_GENERATED_EXTRA_DIRS）
        if (
            re.search(rf"parameters\[{re.escape(key)}\]", cmn_code)
            and re.search(rf"\$\{{{re.escape(key)}:?-", cmn_code)
        ):
            return True
        return False

    for key, (lineno, _is_int) in settings.items():
        kind_label = "internal setting" if _is_int else "setting"
        if not key_handled_in_code(key):
            fail(f"{compat_rel}:{lineno}", f"{kind_label} {key}", "設定を読むコード（lanes/lanes.env 等）に定義・参照が無い")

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

    # 逆向き B: lanes/lanes.env で既定値展開されている設定キー
    if is_regular_file(os.path.join(kit, env_rel)):
        sh_l, _, _ = parse_shell_file(env_rel)
        for lineno, cl, _ in sh_l:
            for m in re.finditer(r"(?:^|[;\s])([A-Z][A-Z0-9_]*)=\"\$\{\1:?-", cl):
                k = m.group(1)
                if k not in settings:
                    fail(f"{env_rel}:{lineno}", f"setting {k}", "lanes/lanes.env の設定キーが docs/compatibility.md の setting / internal に無い")


# ---- 2. 入口・オプションの前向き・逆向き検査 ----
OPT_TOKEN_RE = re.compile(r"-(?:[A-Za-z0-9]|-[A-Za-z0-9_][A-Za-z0-9_-]*)")


def extract_entry_options(rel):
    """入口ファイルが引数として解釈しているオプション opt -> (file, lineno) を返す。"""
    opts = {}
    path = os.path.join(kit, rel)
    if not is_regular_file(path):
        return opts
    sh_lines, _, detach_py = parse_shell_file(rel)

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
            # 位置引数との直接比較（[ "$1" = "--foo" ], [ "${1-}" = "--foo" ], [ "$2" = "--query" ], " $* " != *" --foo "* 等）
            for m in re.finditer(
                r"""\$(?:\{?[123@*]\}?|\{[123][:-][^}]*\}|apply)"?\s*(?:=|==|!=)\s*\S*?"(--[A-Za-z0-9_][A-Za-z0-9_-]*|-[A-Za-z0-9])\s*\"""" ,
                sub_cl,
            ):
                opts.setdefault(m.group(1), (rel, lineno))

    # Python 委譲先（exec python3 ... "${0:A:h}/foo.py" "$@"）および detach-run.sh の埋め込み Python
    py_sources = []
    if detach_py:
        py_sources.append((rel, detach_py))
    for _, cl, _ in sh_lines:
        m_exec = re.search(r"""exec\s+python3\b.*?(?:\$\{0:A:h\}|\$LANES_DIR)/([A-Za-z0-9_.-]+\.py)"\s+"\$@"\s*$""", cl.strip())
        if m_exec:
            comp_rel = os.path.normpath(os.path.join(os.path.dirname(rel), m_exec.group(1)))
            comp_path = os.path.join(kit, comp_rel)
            if is_regular_file(comp_path):
                comp_lines = list(enumerate(open(comp_path, encoding="utf-8").read().splitlines(), 1))
                py_sources.append((comp_rel, comp_lines))

    for src_rel, numbered_lines in py_sources:
        for lno, pl in numbered_lines:
            if pl.lstrip().startswith("#"):
                continue
            pl_nc = strip_comment_outside_quotes(pl)
            if "add_argument(" in pl_nc:
                for m in re.finditer(r"""["'](--[A-Za-z0-9_][A-Za-z0-9_-]*|-[A-Za-z0-9])["']""", pl_nc):
                    opts.setdefault(m.group(1), (src_rel, lno))
            if "ArgumentParser(" in pl_nc and "add_help=False" not in pl_nc:
                opts.setdefault("-h", (src_rel, lno))
                opts.setdefault("--help", (src_rel, lno))
            if any(k in pl_nc for k in ("sys.argv", "TMUX_WORDS", "rest[:1]")):
                for m in re.finditer(r"""["'](--[A-Za-z0-9_][A-Za-z0-9_-]*|-[A-Za-z0-9])["']""", pl_nc):
                    opts.setdefault(m.group(1), (src_rel, lno))
    return opts


# ---- 3. 終了コードの前向き検査 ----
def extract_py_exits(numbered_lines):
    codes = set()
    cleaned = [strip_comment_outside_quotes(l) for _, l in numbered_lines if not l.lstrip().startswith("#")]
    full = "\n".join(cleaned)
    for m in re.finditer(r"\bsys\.exit\((\d+)\)", full):
        codes.add(int(m.group(1)))
    if "sys.exit(main())" in full:
        for m in re.finditer(r"\breturn\s+(\d+)\b", full):
            codes.add(int(m.group(1)))
        if re.search(r"\breturn\s+code\b", full):
            for m in re.finditer(r"\bcode\s*=\s*(?:[^=\n]+,\s*)?(\d+)\b", full):
                codes.add(int(m.group(1)))
    if re.search(r"\bprint\(p\.pid\)\s*$", full.strip()):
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
        numbered = list(enumerate(open(path, encoding="utf-8").read().splitlines(), 1))
        return extract_py_exits(numbered)

    sh_lines, _, detach_py = parse_shell_file(rel)
    sh_clean = "\n".join(cl for _, cl, _ in sh_lines)
    sh_masked = "\n".join(mk for _, _, mk in sh_lines)
    codes = set()

    # クォート外の明示の exit <N>
    for m in re.finditer(r"(?<![A-Za-z0-9_-])exit\s+(\d+)\b", sh_masked):
        codes.add(int(m.group(1)))

    # 変数による exit $var / exit "$var"（クォート内も含むため sh_clean の行末・単文で確認）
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

    # 関数戻り値のそのままの exit: func_name || exit $?
    for m in re.finditer(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\|\|\s*exit\s+\$\?", sh_clean):
        fn = m.group(1)
        m_fn = re.search(rf"^{re.escape(fn)}\(\)\s*\{{(.*?)^\}}", sh_masked, re.M | re.S)
        if m_fn:
            for rm in re.finditer(r"\breturn\s+(\d+)\b", m_fn.group(1)):
                codes.add(int(rm.group(1)))

    # _common.sh の共通終了ヘルパー
    if "_common.sh" in sh_clean:
        if re.search(r"\b(?:lanes_die|die)\b", sh_masked):
            codes.add(2)
        if re.search(r"\blanes_logdir_check\b", sh_masked):
            codes.add(5)

    # 末尾到達による正常終了（0）
    non_empty = [mk.strip() for _, _, mk in sh_lines if mk.strip()]
    if non_empty:
        last_stmt = non_empty[-1]
        if not re.match(r"^(?:exit|exec)\b", last_stmt) and "exec " not in last_stmt:
            codes.add(0)

    if detach_py:
        codes |= extract_py_exits(detach_py)

    # exec / 委譲先スクリプトの終了コード合流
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


# ---- 4. 記録の語（record）の前向き検査 ----
def extract_writer_text(rel):
    """コメント・docstring・純粋な読み取り比較単文を除いた、書き出し・代入側のコード全文を返す。"""
    path = os.path.join(kit, rel)
    if not is_regular_file(path):
        return None
    if rel.endswith(".py"):
        raw = open(path, encoding="utf-8").read()
        out = []
        in_doc = False
        doc_delim = None
        for line in raw.splitlines():
            s = line.strip()
            if not in_doc:
                if s.startswith("#"):
                    continue
                if s.startswith(('"""', "'''")):
                    delim = s[:3]
                    if s.count(delim) == 1:
                        in_doc = True
                        doc_delim = delim
                    continue
                cl = strip_comment_outside_quotes(line)
                if re.match(r"^(?:if|elif)\b", cl.strip()) and "print(" not in cl:
                    continue
                if any(fn in cl for fn in ("re.match(", "re.search(", "re.fullmatch(")):
                    continue
                out.append(cl)
            else:
                if doc_delim in s:
                    in_doc = False
        return "\n".join(out)

    sh_lines, heredocs, detach_py = parse_shell_file(rel)
    out = []
    for _, cl, _ in sh_lines:
        for clause in split_clauses_outside_quotes(cl):
            cs = clause.strip()
            cs = re.sub(r"^(?:then|else|do|\{|\()\s+", "", cs)
            if not cs:
                continue
            if re.match(r"^(?:if\s+|elif\s+|while\s+|!\s*)*(?:\[\[|\[)(?:\s|$)", cs):
                continue
            if re.match(r"^(?:grep|sed|awk|case)\b", cs):
                continue
            if re.match(r"^[^=()]+?\)\s*$", cs):
                continue
            out.append(cs)
    for _, hdr, body in heredocs:
        if re.search(r"\bcat\s+<<", hdr):
            out.extend(l for _, l in body)
        elif any(k in hdr for k in ("python", "PYTHON", "LANES_PY", '"$py"', "<<'PY", "<<PY")):
            for _, bl in body:
                if bl.lstrip().startswith("#"):
                    continue
                bcl = strip_comment_outside_quotes(bl)
                if re.match(r"^(?:if|elif)\b", bcl.strip()) and "print(" not in bcl:
                    continue
                out.append(bcl)
    for _, pl in detach_py:
        if not pl.lstrip().startswith("#"):
            out.append(strip_comment_outside_quotes(pl))
    return "\n".join(out)


# ---- 実行 ----
check_settings()

entry_opts_cache = {}
entry_exits_cache = {}
for ent, lineno in entries.items():
    if not is_regular_file(os.path.join(kit, ent)):
        fail(f"{compat_rel}:{lineno}", f"entry {ent}", "入口のファイルが通常のファイルとして存在しない")
        continue
    entry_opts_cache[ent] = extract_entry_options(ent)
    entry_exits_cache[ent] = extract_entry_exits(ent)

for (ent, opt), (lineno, is_int) in options.items():
    kind_label = "internal option" if is_int else "option"
    if ent not in entries:
        fail(f"{compat_rel}:{lineno}", f"{kind_label} {ent} {opt}", f"{ent} が entry に登録されていない")
        continue
    if ent in entry_opts_cache and opt not in entry_opts_cache[ent]:
        fail(f"{compat_rel}:{lineno}", f"{kind_label} {ent} {opt}", f"{ent} の引数解釈箇所に {opt} が無い")

for ent, found_opts in entry_opts_cache.items():
    for opt, (src_rel, src_line) in sorted(found_opts.items()):
        if (ent, opt) not in options:
            fail(f"{src_rel}:{src_line}", f"option {ent} {opt}", "入口が解釈するオプションが docs/compatibility.md の option / internal に無い")

for (ent, code), lineno in exits.items():
    if ent not in entries:
        fail(f"{compat_rel}:{lineno}", f"exit {ent} {code}", f"{ent} が entry に登録されていない")
        continue
    if ent in entry_exits_cache and code not in entry_exits_cache[ent]:
        fail(f"{compat_rel}:{lineno}", f"exit {ent} {code}", f"{ent} に終了コード {code} で終わる経路が無い")

writer_cache = {}
for lineno, rel, token in records:
    if rel not in writer_cache:
        writer_cache[rel] = extract_writer_text(rel)
    text = writer_cache[rel]
    if text is None:
        fail(f"{compat_rel}:{lineno}", f"record {rel} {token}", f"名指ししたファイル {rel} が通常のファイルとして存在しない")
    elif token not in text:
        fail(f"{compat_rel}:{lineno}", f"record {rel} {token}", f"{rel} の出力・代入コードに '{token}' が無い")

if errors:
    for e in errors:
        print(e, file=sys.stderr)
    sys.exit(1)

print(
    f"OK: settings={len(settings)} entries={len(entries)} "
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

# 1. 現在のキットで前向き・逆向きの契約検査がすべて通ること
summary="$(check_kit "${TARGET_KIT}")" || exit 1
pass "現在のキットが docs/compatibility.md の契約と一致（${summary}）"

# 2. 外すと赤になることを確かめる（一時フォルダに検査対象だけを写し、種類ごとに 1 つずつ壊して赤と 1 行の理由を見る）
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "${scratch_base}" && -d "${scratch_base}" ]] || die_test "LANES_SCRATCH か TMPDIR の既存ディレクトリが必要"
M="$(mktemp -d "${scratch_base%/}/compat-contract.XXXXXX")"
trap 'st=$?; (( st != 0 )) || rm -rf -- "${M}"' EXIT

copy_kit_subset() {
  local dst="$1"
  mkdir -p "${dst}/docs" "${dst}/lanes/hooks"
  cp "${TARGET_KIT}/install.sh" "${TARGET_KIT}/selftest.sh" "${dst}/"
  cp "${TARGET_KIT}/docs/"*.md "${dst}/docs/"
  cp "${TARGET_KIT}/lanes/"*.sh "${TARGET_KIT}/lanes/"*.zsh "${TARGET_KIT}/lanes/"*.py "${TARGET_KIT}/lanes/lanes.env" "${dst}/lanes/"
  cp "${TARGET_KIT}/lanes/hooks/"*.sh "${dst}/lanes/hooks/"
}

copy_kit_subset "${M}/base"
check_kit "${M}/base" >/dev/null || die_test "写した直後の未変更キットで赤になった"

assert_red_with_edit() {
  local case_name="$1" rel_file="$2" expected_substr="$3" py_edit="$4"
  local target="${M}/base/${rel_file}" backup="${M}/backup" out_file="${M}/${case_name}.err" rc=0
  cp "${target}" "${backup}"
  "${PY_BIN}" -I -c "${py_edit}" "${target}"
  check_kit "${M}/base" >/dev/null 2>"${out_file}" || rc=$?
  cp "${backup}" "${target}"
  rm -f "${backup}"
  (( rc == 1 )) || { cat "${out_file}" >&2; die_test "壊した場面（${case_name}）で赤（exit 1）にならない（rc=${rc}）"; }
  grep -q '^FAIL \[' "${out_file}" && grep -qF -- "${expected_substr}" "${out_file}" \
    || { cat "${out_file}" >&2; die_test "壊した場面（${case_name}）の理由行に '${expected_substr}' が無い"; }
  pass "外すと赤になる（${case_name}）: $(grep -m1 '^FAIL \[' "${out_file}")"
}

# 壊す 1: 設定キーの名前を変える（lanes/lanes.env の LANES_TOOLS を別名に変える。_common.sh に参照が残っていても赤になること）
assert_red_with_edit "mut-setting" "lanes/lanes.env" "setting LANES_TOOLS:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read().replace("LANES_TOOLS","LANES_TOOL_LIST"); open(p,"w",encoding="utf-8").write(s)'

# 壊す 2: オプションを消す（lanes/run-impl.sh の引数解釈から --verify を消す。usage 文字列に残っていても赤になること）
assert_red_with_edit "mut-opt-del" "lanes/run-impl.sh" "option lanes/run-impl.sh --verify:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read().replace("--verify|--allow-path)","--allow-path)"); open(p,"w",encoding="utf-8").write(s)'

# 壊す 3: 記録の語を変える（lanes/lanes-status.sh の書き出し state="DONE" を変える。比較式に DONE が残っていても赤になること）
assert_red_with_edit "mut-record" "lanes/lanes-status.sh" "record lanes/lanes-status.sh DONE:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read().replace("state=\"DONE\"","state=\"FINISHED\""); open(p,"w",encoding="utf-8").write(s)'

# 壊す 4: 約束していないオプションを足す（逆向き。シェルの case と Python 委譲の argparse の両方）
assert_red_with_edit "mut-opt-add" "lanes/run-impl.sh" "option lanes/run-impl.sh --unlisted-flag:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read().replace("--dry-run)","--unlisted-flag) shift ;;\n    --dry-run)"); open(p,"w",encoding="utf-8").write(s)'

assert_red_with_edit "mut-opt-add-py" "lanes/lanes_watch.py" "option lanes/lanes-watch.sh --unlisted-watch:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read().replace("\"--check\"","\"--unlisted-watch\", action=\"store_true\")\n    parser.add_argument(\"--check\""); open(p,"w",encoding="utf-8").write(s)'

# 壊す 5: 終了コードを変える（lanes/lanes-status.sh の STALLED の code=11 を変える）および docs/config.md に未記載キーを足す（逆向き）
assert_red_with_edit "mut-exit" "lanes/lanes-status.sh" "exit lanes/lanes-status.sh 11:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read().replace("code=11","code=99"); open(p,"w",encoding="utf-8").write(s)'

assert_red_with_edit "mut-cfg-add" "docs/config.md" "setting LANES_UNLISTED_KEY:" \
  'import sys; p=sys.argv[1]; s=open(p,encoding="utf-8").read()+"\n| `LANES_UNLISTED_KEY` | 空 | 未記載のキー |\n"; open(p,"w",encoding="utf-8").write(s)'

print -r -- "PASS: ${count} 件"
