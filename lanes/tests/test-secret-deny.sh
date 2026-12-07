#!/bin/zsh -f
# 秘密を画面へ出す形の拒否一覧と、雛形・手本・運用文書の秘密出力ルールの回帰テスト（Issue #106）。
# 守る文面は写し（lanes/tests/fixtures/secret-output/）と文字どおり比べる。文面を変えるときは写しも同じ commit で直す。
# 本物の CLI・外部サービスは使わない（偽の CLI: lanes/tests/stubs/{claude,agy}）。全データを一時領域に置く。
# 確かめること:
#   1. Claude 実装（run-claude.sh）の --disallowedTools に、秘密を出す形の一覧（完全一致 9 件 + 先頭一致 25 件 = 34 件）が
#      過不足なく入り、書き込み系・履歴操作の拒否や安全な形を巻き込む先頭一致が入っていないこと（一覧のどれか 1 つでも欠けると赤）。
#      CLAUDE_IMPL_PERMISSION_MODE / CLAUDE_IMPL_ALLOWED_TOOLS が空でも常時付き、呼び出し元の環境変数で上書きできないこと
#   2. Claude レビュー・QA（run-claude-review.sh・run-qa.sh）の --disallowedTools に、既存の読み取り専用拒否と統合した一覧が入り、
#      既存の Bash(claude *)・Bash(codex *)・Bash(agy *)・Bash(grok *)・Bash(op *) と重なる 5 件は 1 つにまとまり、
#      Bash(gemini mcp*)・Bash(cursor-agent mcp*) を含む残り 29 件がすべて入ること。CLAUDE_REVIEW_DENY の追加も効くこと
#   3. Gemini 実装（run-gemini.sh）の --settings の permissions.deny に mcp(*) + 秘密を出す形 29 件（計 30 件）が過不足なく入り、
#      書き込み道具の拒否や、効かない・安全な形を巻き込む command(env) / command(printenv) / command(set) / command(typeset -x) 等が入っていないこと
#   4. Gemini レビュー（run-gemini-review.sh）の --settings の permissions.deny に読み取り専用の道具 18 件 + 秘密を出す形 29 件（計 47 件）が入り、
#      run_command 自体は gem_audit で禁止道具扱いにならず完走すること。GEMINI_REVIEW_DENY の追加も効くこと
#   5. 6 つの雛形の「秘密の値の扱い」節、手本 2 つ（templates/AGENTS.md.example・templates/CLAUDE.md.example）の「---- ここから ----」より後ろの
#      秘密の箇条、docs/operating-rules.md の秘密の箇条書きと対応表の節、および full / delta を含む結合プロンプトについて、
#      守る文面が写しと文字どおりひと続きで一致し（CR 改行を含まず、HTML コメントの中に無く、運用文書の表の未エスケープ | 数も見出し行と揃う）、
#      守る塊の欠落・1 文字変更・CR 改行混入・コメント囲み・区切り前移動・表の未エスケープ | 混入では赤に、塊の外への追記や対象外ファイルの追加では緑のまま通ること
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
FIXTURES_DIR="$LANES_DIR/tests/fixtures/secret-output"

# 期待する拒否一覧と、写しとの文字どおり一致を検証する共通 Python ヘルパ
VERIFY_PY='
import json, pathlib, sys

CLAUDE_EXACT = [
    "Bash(env)", "Bash(printenv)", "Bash(set)", "Bash(export)", "Bash(export -p)",
    "Bash(typeset -x)", "Bash(typeset -p)", "Bash(declare -x)", "Bash(declare -p)",
]
CLAUDE_PREFIX = [
    "Bash(pgrep -l*)", "Bash(pgrep -a*)", "Bash(pgrep -fl*)", "Bash(pgrep -af*)", "Bash(pgrep -fa*)",
    "Bash(ps aux*)", "Bash(ps -ef*)", "Bash(ps -e*)", "Bash(ps -A*)", "Bash(ps ax*)", "Bash(ps -ax*)",
    "Bash(ps -eo*)", "Bash(ps -o args*)", "Bash(ps -o command*)",
    "Bash(declare -p *)", "Bash(typeset -p *)",
    "Bash(security find-generic-password*)", "Bash(security find-internet-password*)", "Bash(op *)",
    "Bash(claude mcp*)", "Bash(codex mcp*)", "Bash(agy mcp*)",
    "Bash(gemini mcp*)", "Bash(cursor-agent mcp*)", "Bash(grok mcp*)",
]
CLAUDE_SECRET = CLAUDE_EXACT + CLAUDE_PREFIX
CLAUDE_MERGED_IN_REVIEW = {"Bash(claude mcp*)", "Bash(codex mcp*)", "Bash(agy mcp*)", "Bash(grok mcp*)", "Bash(op *)"}
CLAUDE_FORBIDDEN_BROAD = {
    "Bash(printenv*)", "Bash(printenv *)", "Bash(env*)", "Bash(env *)",
    "Bash(set*)", "Bash(set *)", "Bash(export*)", "Bash(export *)",
    "Bash(typeset -x*)", "Bash(typeset -x *)", "Bash(declare -x*)", "Bash(declare -x *)",
    "Bash(pgrep -f*)", "Bash(pgrep -f *)", "Bash(ps -o*)", "Bash(ps -o *)", "Bash(op*)",
}
CLAUDE_WRITE_AND_REVIEW_ONLY = {
    "Task", "Edit", "Write", "MultiEdit", "NotebookEdit", "Agent",
    "Bash(git commit*)", "Bash(git push*)", "Bash(claude *)", "Bash(codex *)", "Bash(agy *)", "Bash(grok *)",
}

GEMINI_SECRET = [
    "command(pgrep -l)", "command(pgrep -a)", "command(pgrep -fl)", "command(pgrep -lf)",
    "command(pgrep -al)", "command(pgrep -la)", "command(pgrep -fa)", "command(pgrep -af)",
    "command(ps aux)", "command(ps auxww)", "command(ps -ef)", "command(ps -e)", "command(ps -A)",
    "command(ps ax)", "command(ps -ax)", "command(ps -eo)", "command(ps -o args)", "command(ps -o command)",
    "command(declare -p)", "command(typeset -p)",
    "command(security find-generic-password)", "command(security find-internet-password)", "command(op)",
    "command(claude mcp)", "command(codex mcp)", "command(agy mcp)",
    "command(gemini mcp)", "command(cursor-agent mcp)", "command(grok mcp)",
]
GEMINI_REVIEW_TOOLS = [
    "mcp(*)", "write_to_file", "replace_file_content", "multi_replace_file_content", "sed_file", "notebook_edit",
    "notebook_execution", "delete_knowledge", "generate_image", "invoke_subagent", "define_subagent", "manage_subagents",
    "browser_subagent", "open_browser_url", "read_url_content", "search_web", "schedule", "run_workflow",
]
GEMINI_FORBIDDEN_BROAD = {
    "command(printenv)", "command(set)", "command(env)", "command(export)", "command(export -p)",
    "command(typeset -x)", "command(declare -x)", "command(pgrep -f)", "command(ps -o)",
}

TEMPLATES = [
    "claude-impl-preamble.md", "gemini-impl-preamble.md", "claude-review-full.md",
    "claude-review-delta.md", "codex-review-focus.md", "qa-bot.md",
]
EXAMPLES = [
    ("AGENTS.md.example", "agents-md-example-bullet.md"),
    ("CLAUDE.md.example", "claude-md-example-bullet.md"),
]

def read_lines(path):
    with path.open(encoding="utf-8", newline="") as f:
        t = f.read()
    assert "\r" not in t, f"{path} に CR 改行がある"
    if not t:
        return []
    return t[:-1].split("\n") if t.endswith("\n") else t.split("\n")

def write_lines(path, lines):
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")

def find_block_hits(doc_lines, fix_lines):
    assert fix_lines, "empty fixture"
    m = len(fix_lines)
    return [i for i in range(len(doc_lines) - m + 1) if doc_lines[i : i + m] == fix_lines]

def span_in_html_comment(lines, start, end):
    in_comment = False
    for idx in range(end):
        line = lines[idx]
        touched = in_comment
        pos = 0
        while True:
            if not in_comment:
                k = line.find("<!--", pos)
                if k < 0:
                    break
                in_comment = True
                touched = True
                pos = k + 4
            else:
                k = line.find("-->", pos)
                if k < 0:
                    break
                in_comment = False
                pos = k + 3
        if idx >= start and touched:
            return True
    return False

def verify_verbatim_block(doc_lines, fix_lines, label):
    hits = find_block_hits(doc_lines, fix_lines)
    assert len(hits) == 1, f"{label} に写しの行の並びがひと続きでちょうど 1 回現れない: {len(hits)} 回"
    start = hits[0]
    assert not span_in_html_comment(doc_lines, start, start + len(fix_lines)), (
        f"{label} の写しの行の並びが HTML コメントの中にある"
    )
    return start

def count_unescaped_pipes(line):
    n, i = 0, 0
    while i < len(line):
        if line[i] == "\\" and i + 1 < len(line):
            i += 2
        elif line[i] == "|":
            n += 1
            i += 1
        else:
            i += 1
    return n

def apply_mutate(op, doc_path, fix_path, rest):
    doc_lines = read_lines(doc_path)
    fix_lines = read_lines(fix_path)
    hits = find_block_hits(doc_lines, fix_lines)
    assert hits, f"{doc_path} に {fix_path.name} の塊が見つからない"
    start = hits[0]
    m = len(fix_lines)
    if op == "drop-line":
        rel = int(rest[0]) if rest else 0
        out = doc_lines[: start + rel] + doc_lines[start + rel + 1 :]
        write_lines(doc_path, out)
    elif op == "dup-block":
        out = doc_lines[: start + m] + [""] + fix_lines + doc_lines[start + m :]
        write_lines(doc_path, out)
    elif op == "replace-text":
        old, new = rest[0], rest[1]
        blk = list(doc_lines[start : start + m])
        changed = False
        for i, l in enumerate(blk):
            if old in l:
                blk[i] = l.replace(old, new, 1)
                changed = True
                break
        if not changed:
            for i, l in enumerate(blk):
                if l:
                    blk[i] = l[:-1] + ("x" if l[-1] != "x" else "y")
                    changed = True
                    break
        assert changed, "書き換え対象の行が無い"
        write_lines(doc_path, doc_lines[:start] + blk + doc_lines[start + m :])
    elif op == "wrap-comment":
        out = doc_lines[:start] + ["<!--"] + doc_lines[start : start + m] + ["-->"] + doc_lines[start + m :]
        write_lines(doc_path, out)
    elif op == "crlf-block":
        raw = (
            "".join(l + "\n" for l in doc_lines[:start])
            + "".join(l + "\r\n" for l in doc_lines[start : start + m])
            + "".join(l + "\n" for l in doc_lines[start + m :])
        )
        with doc_path.open("w", encoding="utf-8", newline="") as f:
            f.write(raw)
    elif op == "add-outside":
        where = rest[0]
        extra = ["", "### 追加の小見出し", "", "守る塊の外に足した説明段落。", ""]
        if where == "before":
            out = doc_lines[:start] + extra + doc_lines[start:]
        elif where == "after":
            out = doc_lines[: start + m] + extra + doc_lines[start + m :]
        else:
            raise SystemExit(f"unknown where: {where}")
        write_lines(doc_path, out)
    elif op == "example-before-sep":
        seps = [i for i, l in enumerate(doc_lines) if l == "---- ここから ----"]
        assert len(seps) == 1 and start > seps[0]
        blk = doc_lines[start : start + m]
        rest_lines = doc_lines[:start] + doc_lines[start + m :]
        sep_idx = seps[0]
        write_lines(doc_path, rest_lines[:sep_idx] + blk + rest_lines[sep_idx:])
    elif op == "example-drop-sep":
        seps = [i for i, l in enumerate(doc_lines) if l == "---- ここから ----"]
        assert len(seps) == 1
        write_lines(doc_path, doc_lines[: seps[0]] + doc_lines[seps[0] + 1 :])
    elif op == "example-dup-sep":
        seps = [i for i, l in enumerate(doc_lines) if l == "---- ここから ----"]
        assert len(seps) == 1
        write_lines(doc_path, doc_lines[: seps[0] + 1] + ["---- ここから ----"] + doc_lines[seps[0] + 1 :])
    elif op == "break-table-pipe":
        new_fix = list(fix_lines)
        tbl_idxs = [i for i, l in enumerate(new_fix) if l.startswith("|")]
        assert len(tbl_idxs) >= 3
        data_idxs = tbl_idxs[2:]
        done = False
        for i in data_idxs:
            if "\\|" in new_fix[i]:
                new_fix[i] = new_fix[i].replace("\\|", "|", 1)
                done = True
                break
        if not done:
            i = data_idxs[0]
            pos = new_fix[i].rfind("|")
            assert pos > 0
            new_fix[i] = new_fix[i][:pos] + "| extra " + new_fix[i][pos:]
        write_lines(fix_path, new_fix)
        write_lines(doc_path, doc_lines[:start] + new_fix + doc_lines[start + m :])
    else:
        raise SystemExit(f"unknown mutate op: {op}")

mode = sys.argv[1]
if mode == "claude-impl":
    runs = [json.loads(l) for l in open(sys.argv[2], encoding="utf-8") if l.strip()]
    args = [r["args"] for r in runs if "-p" in r["args"]][-1]
    assert args[-1] == "-p", args
    dis_flags = [a for a in args if a.startswith("--disallowedTools=")]
    assert len(dis_flags) == 1 and "--disallowedTools" not in args, args
    items = dis_flags[0].split("=", 1)[1].split(",")
    assert items == CLAUDE_SECRET, f"mismatch: missing={set(CLAUDE_SECRET)-set(items)} extra={set(items)-set(CLAUDE_SECRET)}"
    assert not (set(items) & CLAUDE_WRITE_AND_REVIEW_ONLY), set(items) & CLAUDE_WRITE_AND_REVIEW_ONLY
    assert not (set(items) & CLAUDE_FORBIDDEN_BROAD), set(items) & CLAUDE_FORBIDDEN_BROAD
elif mode == "claude-review":
    extra_expected = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else ""
    runs = [json.loads(l) for l in open(sys.argv[2], encoding="utf-8") if l.strip()]
    args = [r["args"] for r in runs if "-p" in r["args"]][-1]
    dis_flags = [a for a in args if a.startswith("--disallowedTools=")]
    assert len(dis_flags) == 1, args
    items = dis_flags[0].split("=", 1)[1].split(",")
    assert len(items) == len(set(items)), f"duplicates in disallowedTools: {items}"
    want_secret = set(CLAUDE_SECRET) - CLAUDE_MERGED_IN_REVIEW
    assert want_secret <= set(items), f"missing secret items: {want_secret - set(items)}"
    for merged in ("Bash(claude *)", "Bash(codex *)", "Bash(agy *)", "Bash(grok *)", "Bash(op *)"):
        assert merged in items, f"missing merged base item: {merged}"
    for redundant in ("Bash(claude mcp*)", "Bash(codex mcp*)", "Bash(agy mcp*)", "Bash(grok mcp*)"):
        assert redundant not in items, f"redundant item was not merged: {redundant}"
    for ro in ("Edit", "Write", "MultiEdit", "NotebookEdit", "Agent", "Task", "Bash(git push*)"):
        assert ro in items, f"missing review-only item: {ro}"
    assert not (set(items) & CLAUDE_FORBIDDEN_BROAD), set(items) & CLAUDE_FORBIDDEN_BROAD
    if extra_expected:
        assert extra_expected in items, f"extra deny missing: {extra_expected}"
elif mode == "gemini-impl":
    deny = json.loads(sys.argv[2])["permissions"]["deny"]
    want = ["mcp(*)"] + GEMINI_SECRET
    assert deny == want, f"mismatch: missing={set(want)-set(deny)} extra={set(deny)-set(want)}"
    assert not (set(deny) & set(GEMINI_REVIEW_TOOLS[1:])), set(deny) & set(GEMINI_REVIEW_TOOLS[1:])
    assert not (set(deny) & GEMINI_FORBIDDEN_BROAD), set(deny) & GEMINI_FORBIDDEN_BROAD
elif mode == "gemini-review":
    extra_expected = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else ""
    runs = [json.loads(l) for l in open(sys.argv[2], encoding="utf-8") if l.strip()]
    args = [r["args"] for r in runs if "-p" in r["args"]][-1]
    deny = json.loads(args[args.index("--settings") + 1])["permissions"]["deny"]
    want = GEMINI_REVIEW_TOOLS + GEMINI_SECRET + ([extra_expected] if extra_expected else [])
    assert deny == want, f"mismatch: missing={set(want)-set(deny)} extra={set(deny)-set(want)}"
    assert not (set(deny) & GEMINI_FORBIDDEN_BROAD), set(deny) & GEMINI_FORBIDDEN_BROAD
elif mode == "templates":
    tpl_dir, fix_dir = pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    sec_lines = read_lines(fix_dir / "template-secret-section.md")
    for name in TEMPLATES:
        verify_verbatim_block(read_lines(tpl_dir / name), sec_lines, f"lanes/templates/{name}")
elif mode == "docs":
    kit_dir, fix_dir = pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    for ex, fix_name in EXAMPLES:
        doc_lines = read_lines(kit_dir / "templates" / ex)
        fix_lines = read_lines(fix_dir / fix_name)
        start = verify_verbatim_block(doc_lines, fix_lines, f"templates/{ex}")
        seps = [i for i, l in enumerate(doc_lines) if l == "---- ここから ----"]
        assert len(seps) == 1, f"templates/{ex} の独立した「---- ここから ----」行が 1 つでない: {len(seps)}"
        assert start > seps[0], f"templates/{ex} の写しの行が「---- ここから ----」より後ろに無い"
    op_lines = read_lines(kit_dir / "docs" / "operating-rules.md")
    b_fix = read_lines(fix_dir / "operating-rules-bullets.md")
    m_fix = read_lines(fix_dir / "operating-rules-matrix.md")
    verify_verbatim_block(op_lines, b_fix, "docs/operating-rules.md（秘密の箇条書き）")
    m_start = verify_verbatim_block(op_lines, m_fix, "docs/operating-rules.md（対応表の節）")
    tbl_runs, cur = [], []
    for l in op_lines[m_start : m_start + len(m_fix)]:
        if l.startswith("|"):
            cur.append(l)
        elif cur:
            tbl_runs.append(cur); cur = []
    if cur:
        tbl_runs.append(cur)
    assert len(tbl_runs) == 1 and len(tbl_runs[0]) >= 2, (
        f"docs/operating-rules.md の写し範囲内の表の塊が 1 つ（2 行以上）でない: {len(tbl_runs)}"
    )
    hdr_pipes = count_unescaped_pipes(tbl_runs[0][0])
    assert hdr_pipes >= 2, f"docs/operating-rules.md の表見出しに | が足りない: {hdr_pipes}"
    for r_idx, row in enumerate(tbl_runs[0][1:], start=2):
        p_cnt = count_unescaped_pipes(row)
        assert p_cnt == hdr_pipes, (
            f"docs/operating-rules.md の表 {r_idx} 行目の未エスケープ | 数 {p_cnt} が見出し行 {hdr_pipes} と合わない"
        )
elif mode == "prompt-file":
    doc_lines = read_lines(pathlib.Path(sys.argv[2]))
    sec_lines = read_lines(pathlib.Path(sys.argv[3]) / "template-secret-section.md")
    want_n = int(sys.argv[4]) if len(sys.argv) > 4 else 1
    hits = find_block_hits(doc_lines, sec_lines)
    assert len(hits) == want_n, f"{sys.argv[2]} に雛形の写しが {want_n} 回現れない: {len(hits)} 回"
    for s in hits:
        assert not span_in_html_comment(doc_lines, s, s + len(sec_lines)), (
            f"{sys.argv[2]} の雛形の写しが HTML コメントの中にある"
        )
elif mode == "mutate":
    apply_mutate(sys.argv[2], pathlib.Path(sys.argv[3]), pathlib.Path(sys.argv[4]), sys.argv[5:])
elif mode == "mutate-templates":
    tpl_dir, fix_path = pathlib.Path(sys.argv[3]), pathlib.Path(sys.argv[4])
    for name in TEMPLATES:
        apply_mutate(sys.argv[2], tpl_dir / name, fix_path, sys.argv[5:])
else:
    raise SystemExit(f"unknown mode: {mode}")
'

scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-secret-deny.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
H="$T/home"; mkdir -p "$H/.gemini/antigravity-cli" "$H/.config"
STUBS="$LANES_DIR/tests/stubs"
for v in ${(k)parameters[(I)LANES_*]} ${(k)parameters[(I)CHK_*]} ${(k)parameters[(I)STUB_*]} ${(k)parameters[(I)GEMINI_*]} \
    ${(k)parameters[(I)CLAUDE_*]} ${(k)parameters[(I)CODEX_*]} XDG_CONFIG_HOME XDG_STATE_HOME; do
  unset "$v" 2>/dev/null || true
done
LANES_DIR="${0:A:h:h}"
FIXTURES_DIR="$LANES_DIR/tests/fixtures/secret-output"
export HOME="$H" PATH="$STUBS:$PATH" LANES_CONF="$T/no-such.conf" LANES_NOTIFY=0 LANES_TOOLS="claude codex gemini"
export LANES_SCRATCH_ROOT="$T/scratch" TMPDIR="$T/" LANES_SCRATCH="$T" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$T/state"
export CLAUDE_BIN="$STUBS/claude" CODEX_BIN="$STUBS/codex" GEMINI_BIN="$STUBS/agy"
export GEMINI_POLL_SEC=1 GEMINI_IDLE_GRACE=5 GEMINI_IDLE_RESUME_GRACE=5 GEMINI_NOOUTPUT_SEC=20
export GEMINI_PRINT_TIMEOUT=20s GEMINI_REVIEW_PRINT_TIMEOUT=20s
export STUB_LOG="$T/stub.jsonl"; : > "$STUB_LOG"
CLEAN=$'問題なし\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN'

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -ru2 -- "FAIL: $*（$T）"; exit 1; }

# 内部の拒否一覧 4 変数が _common.sh で実際に定義され、かつ子プロセスへ export されないことを確かめる
check_no_secret_export() {
  local dir="$1" out
  out="$(LANES_CLAUDE_SECRET_DENY=x LANES_CLAUDE_IMPL_DENY=y LANES_CLAUDE_REVIEW_DENY_BASE=z LANES_GEMINI_SECRET_DENY=w \
    zsh -fc 'set -euo pipefail
      LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
      (( ${#LANES_GEMINI_SECRET_DENY} == 29 && ${#LANES_CLAUDE_SECRET_DENY} == 34 ))
      [[ -n "$LANES_CLAUDE_IMPL_DENY" && -n "$LANES_CLAUDE_REVIEW_DENY_BASE" ]]
      print -r -- LOADED_OK
      python3 -I -c "import os
for k in (\"LANES_CLAUDE_SECRET_DENY\", \"LANES_CLAUDE_IMPL_DENY\", \"LANES_CLAUDE_REVIEW_DENY_BASE\", \"LANES_GEMINI_SECRET_DENY\"):
    if k in os.environ: print(k)"' _ "$dir" 2>"$T/leak.err")" || return 1
  [[ "$out" == "LOADED_OK" ]]
}

# ---- 1. 6 つの雛形・手本 2 つ・運用文書の守る文面が写しと文字どおり一致し、表の列数も揃うこと ----
python3 -I -c "$VERIFY_PY" templates "$LANES_DIR/templates" "$FIXTURES_DIR" || fail "6 つの雛形の「秘密の値の扱い」節が写しと一致しない"
python3 -I -c "$VERIFY_PY" docs "${LANES_DIR:h}" "$FIXTURES_DIR" || fail "手本（templates/*.example）または docs/operating-rules.md が写し・表列数の条件を満たさない"
pass "6 つの雛形・手本 2 つ・docs/operating-rules.md の守る文面が写しと文字どおり一致し、表の列区切りも揃う"

base="$T/base"; wt="$T/wt"
git init -q -b main "$base"; lanes_test_assert_repo "$base"
print -r -- 'logs/' > "$base/.gitignore"
print -r -- '初期内容' > "$base/a.txt"
git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
git -C "$base" worktree add -q -b feat/secret-deny "$wt"
git -C "$wt" config user.name "Test User"
git -C "$wt" config user.email you@example.com
git -C "$wt" config commit.gpgSign false
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
print -r -- '担当の変更を確認する。' > "$T/prompt.md"

# ---- 2. dry-run でも Claude 実装・レビュー・QA の --disallowedTools と結合プロンプトの写しが揃うこと ----
zsh -f "$LANES_DIR/run-claude.sh" "$wt" "$T/prompt.md" c-dry --dry-run > "$T/c-dry.out" 2>&1 \
  || { cat "$T/c-dry.out" >&2; fail "run-claude.sh --dry-run が失敗"; }
grep -qF -- '--disallowedTools=Bash(env),Bash(printenv),' "$T/c-dry.out" \
  && ! grep -qF -- '--disallowedTools=Task,' "$T/c-dry.out" \
  || { cat "$T/c-dry.out" >&2; fail "run-claude.sh --dry-run の --disallowedTools が想定と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-dry.dry-run.prompt.md" "$FIXTURES_DIR" || fail "run-claude.sh --dry-run のプロンプトに雛形の写しが無い"

zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" cr-dry --dry-run > "$T/cr-dry.out" 2>&1 \
  || { cat "$T/cr-dry.out" >&2; fail "run-claude-review.sh --dry-run が失敗"; }
grep -qF -- 'Edit,Write,' "$T/cr-dry.out" && grep -qF -- ',Bash(env),Bash(printenv),' "$T/cr-dry.out" \
  && grep -qF -- ',Bash(ps -e*),' "$T/cr-dry.out" && grep -qF -- ',Bash(cursor-agent mcp*)' "$T/cr-dry.out" \
  && ! grep -qF -- 'Bash(claude mcp*)' "$T/cr-dry.out" \
  || { cat "$T/cr-dry.out" >&2; fail "run-claude-review.sh --dry-run の --disallowedTools が想定と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/cr-dry.dry-run.prompt.md" "$FIXTURES_DIR" || fail "run-claude-review.sh --dry-run のプロンプトに雛形の写しが無い"

zsh -f "$LANES_DIR/run-qa.sh" "$wt" "$T/prompt.md" qa-dry --dry-run > "$T/qa-dry.out" 2>&1 \
  || { cat "$T/qa-dry.out" >&2; fail "run-qa.sh --dry-run が失敗"; }
grep -qF -- ',Bash(env),Bash(printenv),' "$T/qa-dry.out" \
  || { cat "$T/qa-dry.out" >&2; fail "run-qa.sh --dry-run の --disallowedTools が想定と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/qa-dry.dry-run.prompt.md" "$FIXTURES_DIR" || fail "run-qa.sh --dry-run のプロンプトに雛形の写しが無い"
pass "Claude 実装・レビュー・QA の --dry-run でも拒否一覧と結合プロンプトの秘密規則の写しが揃う"

# ---- 3. Claude 実装（run-claude.sh）: 秘密を出す形だけを拒否し、書き込み拒否や過剰な先頭一致を入れない ----
: > "$STUB_LOG"
zsh -f "$LANES_DIR/run-claude.sh" "$wt" "$T/prompt.md" c-impl > "$T/out" 2>&1 || { cat "$T/out" >&2; fail "run-claude.sh が失敗"; }
python3 -I -c "$VERIFY_PY" claude-impl "$STUB_LOG" || { cat "$STUB_LOG" >&2; fail "run-claude.sh の --disallowedTools が仕様と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-impl.prompt.md" "$FIXTURES_DIR" || fail "run-claude.sh のプロンプトに雛形の写しが無い"
pass "Claude 実装は --disallowedTools に秘密出力の 34 件だけを渡し、書き込み拒否や安全な形を巻き込む指定を入れない"

: > "$STUB_LOG"
CLAUDE_IMPL_PERMISSION_MODE="" CLAUDE_IMPL_ALLOWED_TOOLS="" \
  LANES_CLAUDE_SECRET_DENY="Read" LANES_CLAUDE_IMPL_DENY="Read" \
  zsh -f "$LANES_DIR/run-claude.sh" "$wt" "$T/prompt.md" c-impl-empty > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "空許可設定での run-claude.sh が失敗"; }
python3 -I -c "$VERIFY_PY" claude-impl "$STUB_LOG" || fail "空許可設定や環境変数で run-claude.sh の拒否一覧が変わった"
# 子プロセスへ内部の拒否一覧変数を export しないこと（読み込み成功の印も確かめ、読み込み失敗で素通りさせない）
check_no_secret_export "$LANES_DIR" \
  || { cat "$T/leak.err" >&2 2>/dev/null || true; fail "内部の拒否一覧変数が子プロセスへ export されているか、_common.sh の読み込みに失敗した"; }
pass "Claude 実装の拒否一覧は許可設定が空でも常時付き、呼び出し元の環境変数で上書きされず子へも export されない"

# ---- 4. Claude レビュー・QA（run-claude-review.sh・run-qa.sh）: 既存項目との統合と追加拒否 ----
: > "$STUB_LOG"
LANES_CLAUDE_REVIEW_DENY_BASE="Read" zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" c-rev-r1 > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-claude-review.sh が失敗"; }
python3 -I -c "$VERIFY_PY" claude-review "$STUB_LOG" || { cat "$STUB_LOG" >&2; fail "run-claude-review.sh の --disallowedTools が仕様と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-rev-r1.prompt.md" "$FIXTURES_DIR" || fail "run-claude-review.sh（full）のプロンプトに雛形の写しが無い"

: > "$STUB_LOG"
CLAUDE_REVIEW_DENY="Bash(custom-secret*)" zsh -f "$LANES_DIR/run-qa.sh" "$wt" "$T/prompt.md" c-qa > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-qa.sh が失敗"; }
python3 -I -c "$VERIFY_PY" claude-review "$STUB_LOG" "Bash(custom-secret*)" || { cat "$STUB_LOG" >&2; fail "run-qa.sh の --disallowedTools が仕様と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-qa.prompt.md" "$FIXTURES_DIR" || fail "run-qa.sh のプロンプトに雛形の写しが無い"
pass "Claude レビューと QA は既存項目（Bash(claude *) 等）と重なる 5 件を統合した拒否一覧を渡し、CLAUDE_REVIEW_DENY も重ねる"

# ---- 5. Gemini 実装（run-gemini.sh）: mcp(*) + 29 件を渡し、書き込み拒否や巻き込み形を入れない ----
# Gemini 実装の .pid（lane=gemini）が残ると後の Gemini レビューが自己レビュー防止で止まるため、別の linked worktree で回す
wtg="$T/wt-gem-impl"
git -C "$base" worktree add -q -b feat/gem-impl "$wtg"
git -C "$wtg" config user.name "Test User"
git -C "$wtg" config user.email you@example.com
git -C "$wtg" config commit.gpgSign false
: > "$STUB_LOG"
LANES_GEMINI_SECRET_DENY="mcp(*)" zsh -f "$LANES_DIR/run-gemini.sh" "$wtg" "$T/prompt.md" g-impl \
  --verify /usr/bin/true --allow-path a.txt --no-push > "$T/out" 2>&1 || { cat "$T/out" >&2; fail "run-gemini.sh が失敗"; }
gem_impl_settings="$(python3 -I -c 'import json, sys
runs = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
a = [r["args"] for r in runs if "-p" in r["args"]][-1]
print(a[a.index("--settings") + 1])' "$STUB_LOG")"
python3 -I -c "$VERIFY_PY" gemini-impl "$gem_impl_settings" || fail "run-gemini.sh の permissions.deny が仕様と違う: $gem_impl_settings"
python3 -I -c "$VERIFY_PY" prompt-file "$wtg/logs/g-impl.prompt.md" "$FIXTURES_DIR" || fail "run-gemini.sh のプロンプトに雛形の写しが無い"
pass "Gemini 実装は permissions.deny に mcp(*) + 秘密出力の 29 件（計 30 件）を渡し、書き込み拒否や巻き込み形を入れない"

# ---- 6. Gemini レビュー（run-gemini-review.sh）: 18 + 29 = 47 件、run_command は監査で禁止扱いにならない、delta でも崩れない ----
: > "$STUB_LOG"
STUB_AGY_TOOL="run_command" STUB_AGY_RESPONSE="$CLEAN" \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" g-rev-r1 > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-gemini-review.sh（r1 full）が失敗"; }
python3 -I -c "$VERIFY_PY" gemini-review "$STUB_LOG" || { cat "$STUB_LOG" >&2; fail "run-gemini-review.sh の permissions.deny が仕様と違う"; }
grep -qF -- '拒否の一覧 47 件' "$wt/logs/g-rev-r1.evidence.md" || { cat "$wt/logs/g-rev-r1.evidence.md" >&2; fail "証跡の拒否件数が 47 件でない"; }
grep -q '^VERDICT: CLEAN$' "$wt/logs/g-rev-r1.done" || fail "run_command を使った Gemini レビューが CLEAN にならない"
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/g-rev-r1.prompt.md" "$FIXTURES_DIR" 2 || fail "run-gemini-review.sh（full）のプロンプトに雛形の写し 2 か所が無い"

print -r -- '2 回目の変更' >> "$wt/a.txt"
git -C "$wt" add a.txt
git -C "$wt" commit -qm 'feat: 2 回目の変更'
: > "$STUB_LOG"
STUB_AGY_RESPONSE="$CLEAN" \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" g-rev-r2 > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-gemini-review.sh（r2 delta）が失敗"; }
python3 -I -c "$VERIFY_PY" gemini-review "$STUB_LOG" || { cat "$STUB_LOG" >&2; fail "run-gemini-review.sh（r2 delta）の permissions.deny が仕様と違う"; }
grep -qF -- 'モード: delta' "$wt/logs/g-rev-r2.evidence.md" \
  || { cat "$wt/logs/g-rev-r2.evidence.md" >&2; fail "g-rev-r2 の証跡に「モード: delta」が出ていない"; }
grep -qF -- 'delta 再レビュー' "$wt/logs/g-rev-r2.prompt.md" || fail "g-rev-r2 が delta テンプレになっていない"
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/g-rev-r2.prompt.md" "$FIXTURES_DIR" 2 || fail "run-gemini-review.sh（delta）のプロンプトに雛形の写し 2 か所が無い"

: > "$STUB_LOG"
GEMINI_REVIEW_DENY="extra_review_tool" STUB_AGY_RESPONSE="$CLEAN" \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" g-rev-extra > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-gemini-review.sh（GEMINI_REVIEW_DENY 追加）が失敗"; }
python3 -I -c "$VERIFY_PY" gemini-review "$STUB_LOG" "extra_review_tool" || fail "GEMINI_REVIEW_DENY 追加時の permissions.deny が仕様と違う"
pass "Gemini レビューは permissions.deny に 18 + 29 = 47 件を渡し、run_command を誤って禁止せず、delta と GEMINI_REVIEW_DENY でも正しく動く"

# ---- 7. 守りを 1 つ外すと赤になり、守る塊の外への追記では緑のまま通ることの自己確認 ----
prepare_mut() {
  rm -rf "$T/mut"; mkdir -p "$T/mut/templates" "$T/mut/kit/templates" "$T/mut/kit/docs" "$T/mut/fixtures"
  cp "$LANES_DIR/templates/"*.md "$T/mut/templates/"
  print -r -- $'# 無関係なメモ\n- 対象外のファイル' > "$T/mut/templates/unrelated-note.md"
  cp "${LANES_DIR:h}/templates/AGENTS.md.example" "${LANES_DIR:h}/templates/CLAUDE.md.example" "$T/mut/kit/templates/"
  cp "${LANES_DIR:h}/docs/operating-rules.md" "$T/mut/kit/docs/"
  cp "$FIXTURES_DIR/"*.md "$T/mut/fixtures/"
}

# (a) 守る塊の外に小見出しや段落・無関係な Markdown を足しても緑のまま通ること（6 件すべてへの追記を含む）
prepare_mut
python3 -I -c "$VERIFY_PY" mutate add-outside "$T/mut/templates/claude-impl-preamble.md" "$T/mut/fixtures/template-secret-section.md" before
python3 -I -c "$VERIFY_PY" mutate-templates add-outside "$T/mut/templates" "$T/mut/fixtures/template-secret-section.md" after
[[ -f "$T/mut/templates/unrelated-note.md" ]] || fail "対象外の unrelated-note.md が消えた"
python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" "$T/mut/fixtures" \
  || fail "雛形の守る塊の外に小見出し・段落や無関係な Markdown を足しただけで赤になった"

python3 -I -c "$VERIFY_PY" mutate add-outside "$T/mut/kit/templates/AGENTS.md.example" "$T/mut/fixtures/agents-md-example-bullet.md" before
python3 -I -c "$VERIFY_PY" mutate add-outside "$T/mut/kit/templates/CLAUDE.md.example" "$T/mut/fixtures/claude-md-example-bullet.md" after
python3 -I -c "$VERIFY_PY" mutate add-outside "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/operating-rules-bullets.md" before
python3 -I -c "$VERIFY_PY" mutate add-outside "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/operating-rules-bullets.md" after
python3 -I -c "$VERIFY_PY" mutate add-outside "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/operating-rules-matrix.md" after
python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" "$T/mut/fixtures" \
  || fail "手本・docs/operating-rules.md の守る塊の外に小見出しや段落を足しただけで赤になった"

# (b) 雛形（1 つだけ・6 つ同時、対象外ファイルを残したまま）: 1 行削除・1 文字変更・重複・HTML コメント囲み・守る塊の CRLF 化で赤になること
typeset -a op_args
for mut_op in \
  "drop-line:0" \
  "replace-text:ps:ls" \
  "dup-block:" \
  "wrap-comment:" \
  "crlf-block:"; do
  op_name="${mut_op%%:*}"; op_rest="${mut_op#*:}"
  op_args=()
  if [[ "$op_name" == "replace-text" ]]; then
    op_args=("${op_rest%%:*}" "${op_rest#*:}")
  elif [[ -n "$op_rest" ]]; then
    op_args=("$op_rest")
  fi
  prepare_mut
  python3 -I -c "$VERIFY_PY" mutate "$op_name" "$T/mut/templates/qa-bot.md" "$T/mut/fixtures/template-secret-section.md" "${op_args[@]}"
  if python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" "$T/mut/fixtures" >"$T/mut/tpl.out" 2>&1; then
    fail "qa-bot.md の ${mut_op} で templates 検査が赤にならない"
  fi
  if [[ "$op_name" == "crlf-block" ]] && ! grep -qF -- 'CR 改行がある' "$T/mut/tpl.out"; then
    cat "$T/mut/tpl.out" >&2
    fail "qa-bot.md の crlf-block が CR 改行検査以外で落ちた"
  fi
  prepare_mut
  python3 -I -c "$VERIFY_PY" mutate-templates "$op_name" "$T/mut/templates" "$T/mut/fixtures/template-secret-section.md" "${op_args[@]}"
  [[ -f "$T/mut/templates/unrelated-note.md" ]] || fail "対象外の unrelated-note.md が消えた"
  if python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" "$T/mut/fixtures" >"$T/mut/tpl-all.out" 2>&1; then
    fail "6 つの雛形すべての ${mut_op} で templates 検査が赤にならない"
  fi
  if [[ "$op_name" == "crlf-block" ]] && ! grep -qF -- 'CR 改行がある' "$T/mut/tpl-all.out"; then
    cat "$T/mut/tpl-all.out" >&2
    fail "6 つの雛形すべての crlf-block が CR 改行検査以外で落ちた"
  fi
done

# (c) 手本 2 つ: 1 行削除・1 文字変更・前後行だけの HTML コメント囲み・区切り前移動（コメント外）・区切り削除・区切り重複で赤になること
for ex_pair in "AGENTS.md.example:agents-md-example-bullet.md" "CLAUDE.md.example:claude-md-example-bullet.md"; do
  ex_name="${ex_pair%%:*}"; ex_fix="${ex_pair#*:}"
  for ex_op in drop-line replace-ps dup-block wrap-comment example-before-sep example-drop-sep example-dup-sep; do
    prepare_mut
    if [[ "$ex_op" == "replace-ps" ]]; then
      python3 -I -c "$VERIFY_PY" mutate replace-text "$T/mut/kit/templates/$ex_name" "$T/mut/fixtures/$ex_fix" "ps" "ls"
    else
      python3 -I -c "$VERIFY_PY" mutate "$ex_op" "$T/mut/kit/templates/$ex_name" "$T/mut/fixtures/$ex_fix"
    fi
    if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" "$T/mut/fixtures" >/dev/null 2>&1; then
      fail "templates/${ex_name} の ${ex_op} で docs 検査が赤にならない"
    fi
  done
done

# (d) 運用文書 2 塊: 1 行削除・1 文字変更（ps→ls・止まる→止まらない）・重複・前後行だけの HTML コメント囲み、および文書と写し両方の未エスケープ | で赤になること
for op_fix in operating-rules-bullets.md operating-rules-matrix.md; do
  for op_case in drop-line replace-ps dup-block wrap-comment; do
    prepare_mut
    if [[ "$op_case" == "replace-ps" ]]; then
      python3 -I -c "$VERIFY_PY" mutate replace-text "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/$op_fix" "ps" "ls"
    else
      python3 -I -c "$VERIFY_PY" mutate "$op_case" "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/$op_fix"
    fi
    if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" "$T/mut/fixtures" >/dev/null 2>&1; then
      fail "docs/operating-rules.md（${op_fix}）の ${op_case} で docs 検査が赤にならない"
    fi
  done
done
prepare_mut
python3 -I -c "$VERIFY_PY" mutate replace-text "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/operating-rules-matrix.md" "止まる" "止まらない"
if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" "$T/mut/fixtures" >/dev/null 2>&1; then
  fail "docs/operating-rules.md の「止まる」→「止まらない」改変で docs 検査が赤にならない"
fi
prepare_mut
python3 -I -c "$VERIFY_PY" mutate break-table-pipe "$T/mut/kit/docs/operating-rules.md" "$T/mut/fixtures/operating-rules-matrix.md"
if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" "$T/mut/fixtures" >/dev/null 2>&1; then
  fail "docs/operating-rules.md と写しの両方で表の未エスケープ | を増やしたのに docs 検査が赤にならない"
fi

# (e) 結合プロンプト: 1 行削除・HTML コメント囲み・2 回出現のうち 1 回欠落で赤になること
prepare_mut
cp "$wt/logs/c-impl.prompt.md" "$T/mut/prompt1.md"
python3 -I -c "$VERIFY_PY" mutate drop-line "$T/mut/prompt1.md" "$T/mut/fixtures/template-secret-section.md" 0
if python3 -I -c "$VERIFY_PY" prompt-file "$T/mut/prompt1.md" "$T/mut/fixtures" >/dev/null 2>&1; then
  fail "結合プロンプトから 1 行消したのに prompt-file 検査が赤にならない"
fi
cp "$wt/logs/c-impl.prompt.md" "$T/mut/prompt2.md"
python3 -I -c "$VERIFY_PY" mutate wrap-comment "$T/mut/prompt2.md" "$T/mut/fixtures/template-secret-section.md"
if python3 -I -c "$VERIFY_PY" prompt-file "$T/mut/prompt2.md" "$T/mut/fixtures" >/dev/null 2>&1; then
  fail "結合プロンプトの写しを HTML コメントで囲んだのに prompt-file 検査が赤にならない"
fi
cp "$wt/logs/g-rev-r2.prompt.md" "$T/mut/prompt3.md"
python3 -I -c "$VERIFY_PY" mutate drop-line "$T/mut/prompt3.md" "$T/mut/fixtures/template-secret-section.md" 0
if python3 -I -c "$VERIFY_PY" prompt-file "$T/mut/prompt3.md" "$T/mut/fixtures" 2 >/dev/null 2>&1; then
  fail "2 か所ある結合プロンプトの片方から 1 行消したのに prompt-file 検査が赤にならない"
fi

# (f) 拒否一覧 1 項目削除と _common.sh の export 防止削除（変更なし）
fake_log="$T/mut/claude.jsonl"
python3 -I -c '
import json, sys
items = [x for x in sys.argv[2].split(",") if x and x != "Bash(ps -e*)"]
assert len(items) == 33, items
open(sys.argv[1], "w", encoding="utf-8").write(json.dumps({"args": ["--strict-mcp-config", "--disallowedTools=" + ",".join(items), "-p"]}) + "\n")
' "$fake_log" "$(zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; print -r -- "$LANES_CLAUDE_IMPL_DENY"' _ "$LANES_DIR")"
if python3 -I -c "$VERIFY_PY" claude-impl "$fake_log" >/dev/null 2>&1; then
  fail "Claude の拒否一覧から 1 項目（Bash(ps -e*)）を消したのに赤にならない"
fi
fake_gem="$(zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; python3 -I -c "
import json, sys
deny = [\"mcp(*)\"] + [x for x in sys.argv[1:] if x != \"command(pgrep -lf)\"]
assert len(deny) == 29, deny
print(json.dumps({\"permissions\": {\"deny\": deny}}))
" "${LANES_GEMINI_SECRET_DENY[@]}"' _ "$LANES_DIR")"
if python3 -I -c "$VERIFY_PY" gemini-impl "$fake_gem" >/dev/null 2>&1; then
  fail "Gemini の拒否一覧から 1 項目（command(pgrep -lf)）を消したのに赤にならない"
fi
if check_no_secret_export "$T/mut/no-such" >/dev/null 2>&1; then
  fail "_common.sh の読み込みに失敗したのに非 export 検査が赤にならない"
fi
mkdir -p "$T/mut/lanes"
cp "$LANES_DIR/lanes.env" "$T/mut/lanes/lanes.env"
python3 -I -c '
import pathlib, sys
s = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
u = "unset LANES_GEMINI_SECRET_DENY LANES_CLAUDE_SECRET_DENY LANES_CLAUDE_IMPL_DENY LANES_CLAUDE_REVIEW_DENY_BASE"
assert u in s and "typeset -g +x LANES_CLAUDE_IMPL_DENY=" in s, "守りの行が見つからない"
s = s.replace(u, "# stripped").replace("typeset -g +x LANES_CLAUDE_IMPL_DENY=", "typeset -g LANES_CLAUDE_IMPL_DENY=")
pathlib.Path(sys.argv[2]).write_text(s, encoding="utf-8")
' "$LANES_DIR/_common.sh" "$T/mut/lanes/_common.sh"
if check_no_secret_export "$T/mut/lanes" >/dev/null 2>&1; then
  fail "_common.sh の export 防止（unset と typeset -g +x）を外したのに赤にならない"
fi
pass "写しとの一致・CR 改行なし・HTML コメント外・手本区切り・表の列数・拒否一覧・export 防止の守りを 1 つ外すと検査が赤になる"

print -r -- "PASS: $count 件 / EXIT:0"
