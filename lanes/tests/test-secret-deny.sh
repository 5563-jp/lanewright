#!/bin/zsh -f
# 秘密を画面へ出す形の拒否一覧と、6 つの雛形の「秘密の値の扱い」節の回帰テスト（Issue #106）。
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
#   5. 6 つの雛形すべての「秘密の値の扱い」節が同一の文面で揃い、並べた止める形・安全な形（`-o` の無い `ps`・`ps -E`・
#      秘密変数の `echo` / `printf` 表示・引数なしの `declare -x` / `typeset -x` 等を含む全語句）がバッククォート付き語・句で入り、
#      手本 2 つ・運用文書にも同じ形が揃い、full / delta を含む結合プロンプトでも崩れないこと
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"

# 期待する一覧と禁止する巻き込み形を検証する共通 Python ヘルパ
VERIFY_PY='
import json, pathlib, re, sys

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
TEMPLATE_REQUIRED = [
    "`-o` の無い `ps`", "`ps -p <番号>`", "引数なしの `ps`",
    "`ps aux`", "`ps -ef`", "`ps -e`", "`ps -eo`", "`ps -o args`", "`ps -o command`", "`ps -E`",
    "`pgrep -l`", "`pgrep -a`", "`pgrep -fl`", "`pgrep -af`", "`/proc`",
    "引数なしの `env`", "`env`", "`printenv`", "`set`", "`export`",
    "`export -p`", "`declare -p`", "`typeset -p`",
    "引数なしの `declare -x`・`typeset -x`", "`declare -x`", "`typeset -x`",
    "`printenv X`",
    "`echo`", "`printf`", "長さだけなら `printenv X | wc -c`",
    "`security find-generic-password`", "`security find-internet-password`", "`op`",
    "`claude mcp`", "`codex mcp`", "`agy mcp`", "`gemini mcp`", "`cursor-agent mcp`", "`grok mcp`",
    "`pgrep -f <名前>`", "`ps -o pid,stat,etime,comm -p <番号>`",
    "変数の長さだけ見るなら `printenv X | wc -c`", "`curl -K -`",
    "`.env`", "`.env.*`", "`.env.example`", "`.env.sample`", "`.env*`",
]
EXAMPLE_REQUIRED = [
    "`-o` の無い `ps`", "`ps -p <番号>`", "引数なしの `ps`",
    "`ps aux`", "`ps -ef`", "`ps -e`", "`ps -eo`", "`ps -o args`", "`ps -o command`", "`ps -E`",
    "`pgrep -l`", "`pgrep -a`",
    "引数なしの `env`", "`printenv`", "`set`", "`export`", "`export -p`",
    "`declare -p`", "`typeset -p`", "引数なしの `declare -x`・`typeset -x`",
    "`printenv X`", "`echo`", "`printf`",
    "`security find-*-password`", "`op`", "`claude mcp`", "`codex mcp`",
    "`pgrep -f <名前>`", "`ps -o pid,stat,etime,comm -p <番号>`",
    "`printenv X | wc -c`", "`curl -K -`", "`.env*`",
]
OPERATING_RULES_BULLETS_REQUIRED = [
    "`.env.example`",
    "`-o` の無い `ps`", "`ps -p <番号>`", "引数なしの `ps`",
    "`ps` の全件や引数表示", "`ps -E`", "`pgrep -l` / `-a`",
    "引数なしの `env` / `printenv` / `set` / `export`", "`export -p`",
    "`declare -p` / `typeset -p`", "引数なしの `declare -x` / `typeset -x`",
    "`printenv X`", "秘密変数の `echo` / `printf` 表示",
    "`security find-*-password`", "`op`", "`claude mcp`", "`codex mcp`",
    "`pgrep -f <名前>`", "`ps -o pid,stat,etime,comm -p <番号>`",
    "`printenv X | wc -c`", "`curl -K -`",
]
OPERATING_RULES_PS_SHAPES_REQUIRED = [
    "`aux`", "`auxww`", "`-ef`", "`-e`", "`-A`", "`ax`", "`-ax`", "`-eo`", "`-o args`", "`-o command`",
]
OPERATING_RULES_PS_REASON_REQUIRED = [
    "`Bash(ps aux*)`", "`Bash(ps -e*)`", "`command(ps aux)`", "`command(ps auxww)`",
    "`ps -o args=`", "`ps -o command=`",
    "`Bash(ps -o args*)`", "`Bash(ps -o command*)`",
    "語の頭で比べる agy", "`args=`", "`command=`", "止まらない",
    "`ps -o pid,stat,etime,comm -p <番号>`",
]
OPERATING_RULES_LIMIT_SHAPES_REQUIRED = [
    "上の拒否の形に当たらない、引数なしの `ps` や `ps -p <番号>`",
    "`ps -E`", "`pgrep -f -l` の分け書き", "`echo` / `printf` での表示",
    "パス付きの実行", "`/usr/bin/env`", "`ps -o pid,args`", "`.env*`", "`curl -H`",
]
OPERATING_RULES_LIMIT_REASON_REQUIRED = [
    "先頭一致では書けないか、書くと安全な形まで止まる",
    "`ps -o pid,stat,etime,comm -p`", "`pgrep -f`", "`curl -K -`",
]

OP_TABLE_HEADERS_PREFIX = [
    "形", "Claude の実装", "Claude のレビュー・QA", "Gemini の実装", "Gemini のレビュー", "Codex",
]

def secret_section_span(lines, name):
    starts = [i for i, l in enumerate(lines) if l.strip() == "## 秘密の値の扱い"]
    assert len(starts) == 1, f"{name} の「## 秘密の値の扱い」見出しが 1 つでない: {len(starts)}"
    start = starts[0]
    end = len(lines)
    for j in range(start + 1, len(lines)):
        if lines[j].startswith("#"):
            end = j
            break
    while end > start + 1 and not lines[end - 1].strip():
        end -= 1
    return start, end

def extract_secret_section(text, name):
    lines = text.splitlines()
    start, end = secret_section_span(lines, name)
    return "\n".join(lines[start:end])

def example_secret_span(text, name):
    lines = text.splitlines()
    seps = [i for i, l in enumerate(lines) if l.strip() == "---- ここから ----"]
    assert len(seps) == 1 and lines[seps[0]] == "---- ここから ----", (
        f"templates/{name} の独立した「---- ここから ----」行が 1 行でない: {len(seps)}"
    )
    sep_idx = seps[0]
    head_text = "\n".join(lines[:sep_idx])
    assert head_text.rfind("<!--") <= head_text.rfind("-->"), (
        f"templates/{name} の「---- ここから ----」が HTML コメント内にある"
    )
    body_lines = lines[sep_idx + 1 :]
    idxs = [i for i, l in enumerate(body_lines) if l.startswith("- 秘密")]
    assert len(idxs) == 1, f"templates/{name} の「---- ここから ----」以降の秘密の箇条が 1 行でない: {len(idxs)}"
    before_secret = "\n".join(lines[: sep_idx + 1 + idxs[0]])
    assert before_secret.rfind("<!--") <= before_secret.rfind("-->"), (
        f"templates/{name} の秘密の箇条が HTML コメント内にある"
    )
    return lines[: sep_idx + 1], body_lines, idxs[0]

def split_md_row(line):
    s = line.strip()
    parts, buf, i = [], [], 0
    while i < len(s):
        if s[i] == "\\" and i + 1 < len(s):
            buf.append(s[i : i + 2]); i += 2
        elif s[i] == "|":
            parts.append("".join(buf)); buf = []; i += 1
        else:
            buf.append(s[i]); i += 1
    parts.append("".join(buf))
    assert len(parts) >= 3 and parts[0] == "" and parts[-1] == "", (
        f"表の行頭・行末が未エスケープの | でない: {line}"
    )
    return [p.strip() for p in parts[1:-1]]

def rebuild_md_row(cols):
    return "| " + " | ".join(cols) + " |"

def parse_ps_no_header(reason):
    sents = reason.split("。")
    hits = [
        i for i, s in enumerate(sents)
        if ("`ps -o args=`" in s or "`ps -o command=`" in s or "見出しを出さない" in s) and s.strip()
    ]
    assert len(hits) == 1, (
        f"docs/operating-rules.md の見出しなし ps の説明文が 1 文でない: {[sents[i] for i in hits]}"
    )
    s_idx = hits[0]
    s = sents[s_idx]
    for req in ("見出しを出さない", "`ps -o args=`", "`ps -o command=`"):
        assert req in s, f"docs/operating-rules.md の見出しなし ps の文に「{req}」が無い: {s}"
    assert s.count("Claude") == 1 and s.count("agy") == 1, (
        f"docs/operating-rules.md の見出しなし ps の文で Claude / agy が各 1 回でない: {s}"
    )
    i_c = s.index("Claude")
    i_a = s.index("語の頭で比べる agy") if "語の頭で比べる agy" in s else s.index("agy")
    if i_c < i_a:
        lead, first_tool, first_part, second_tool, second_part = s[:i_c], "Claude", s[i_c:i_a], "agy", s[i_a:]
    else:
        lead, first_tool, first_part, second_tool, second_part = s[:i_a], "agy", s[i_a:i_c], "Claude", s[i_c:]
    return sents, s_idx, lead, first_tool, second_tool, {first_tool: first_part, second_tool: second_part}

def locate_operating_rules(lines):
    s10 = [i for i, l in enumerate(lines) if l.strip() == "## 10. 秘密を表示しない"]
    assert len(s10) == 1, f"docs/operating-rules.md の 10 章見出しが 1 つでない: {len(s10)}"
    sec_start = s10[0]
    sec_end = next((j for j in range(sec_start + 1, len(lines)) if lines[j].startswith("## ")), len(lines))
    tbl_h3 = [
        i for i in range(sec_start + 1, sec_end)
        if lines[i].strip() == "### 仕組みで止める範囲と指示書で守る範囲"
    ]
    assert len(tbl_h3) == 1, "docs/operating-rules.md に「### 仕組みで止める範囲と指示書で守る範囲」が 1 つでない"
    bullets_range = (sec_start + 1, tbl_h3[0])
    tbl_sec_end = next((j for j in range(tbl_h3[0] + 1, sec_end) if lines[j].startswith("### ")), sec_end)
    blocks, cur, in_fence = [], [], False
    for idx in range(tbl_h3[0] + 1, tbl_sec_end):
        stripped = lines[idx].strip()
        if stripped.startswith(("```", "~~~")):
            in_fence = not in_fence
            if cur: blocks.append(cur); cur = []
            continue
        if in_fence:
            continue
        if stripped.startswith("|") or (cur and stripped):
            cur.append(idx)
        elif cur:
            blocks.append(cur); cur = []
    if cur:
        blocks.append(cur)
    matched = []
    for blk in blocks:
        assert len(blk) >= 3, f"docs/operating-rules.md の対応表の行数が足りない: {len(blk)}"
        hdr = split_md_row(lines[blk[0]])
        delim = split_md_row(lines[blk[1]])
        assert len(delim) == len(hdr) and all(re.fullmatch(r":?-+:?", c) for c in delim), (
            f"docs/operating-rules.md の表の区切り行が見出しと合わない: hdr={hdr} delim={delim}"
        )
        rows = [(r_idx, split_md_row(lines[r_idx])) for r_idx in blk[2:]]
        for r_idx, cols in rows:
            assert len(cols) == len(hdr), (
                f"docs/operating-rules.md:{r_idx + 1} の列数 {len(cols)} が見出しの列数 {len(hdr)} と合わない: {cols}"
            )
        if len(hdr) == 7 and hdr[:6] == OP_TABLE_HEADERS_PREFIX and "理由" in hdr[6]:
            matched.append((hdr, rows))
    assert len(matched) == 1, f"docs/operating-rules.md の対応表が 1 つでない: {len(matched)}"
    hdr, data_rows = matched[0]
    ps_matches = [
        (i, c) for i, c in data_rows
        if "`ps` の全件・引数表示" in c[0] or any(t in c[0] for t in OPERATING_RULES_PS_SHAPES_REQUIRED)
    ]
    assert len(ps_matches) == 1, f"docs/operating-rules.md の ps 全件・引数表示の行が 1 行でない: {len(ps_matches)}"
    limit_matches = [
        (i, c) for i, c in data_rows
        if any(t in c[0] for t in OPERATING_RULES_LIMIT_SHAPES_REQUIRED)
    ]
    assert len(limit_matches) == 1, f"docs/operating-rules.md の限界の行が 1 行でない: {len(limit_matches)}"
    return {
        "bullets_range": bullets_range,
        "header": hdr,
        "data_rows": data_rows,
        "ps": ps_matches[0],
        "limit": limit_matches[0],
    }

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
    tpl_dir = pathlib.Path(sys.argv[2])
    sections = {name: extract_secret_section((tpl_dir / name).read_text(encoding="utf-8"), name) for name in TEMPLATES}
    base_name = TEMPLATES[0]
    base_sec = sections[base_name]
    for name, sec in sections.items():
        assert sec == base_sec, f"{name} の「## 秘密の値の扱い」節が {base_name} と一致しない"
        for token in TEMPLATE_REQUIRED:
            assert token in sec, f"{name} の「## 秘密の値の扱い」節に「{token}」が無い"
elif mode == "mutate-templates":
    tpl_dir = pathlib.Path(sys.argv[2])
    target, op = sys.argv[3], sys.argv[4]
    names = TEMPLATES if target == "all" else [target]
    assert set(names) <= set(TEMPLATES), f"unknown template target: {target}"
    for name in names:
        p = tpl_dir / name
        lines = p.read_text(encoding="utf-8").splitlines()
        start, end = secret_section_span(lines, name)
        sec = "\n".join(lines[start:end])
        if op == "replace":
            tok, rep = sys.argv[5], sys.argv[6]
            assert tok in sec, f"{name} の秘密節に「{tok}」が無い"
            new_sec = sec.replace(tok, rep, 1).splitlines()
        elif op == "append":
            new_sec = lines[start:end] + [sys.argv[5]]
        else:
            raise SystemExit(f"unknown mutate op: {op}")
        p.write_text("\n".join(lines[:start] + new_sec + lines[end:]) + "\n", encoding="utf-8")
elif mode == "mutate-example":
    p = pathlib.Path(sys.argv[2])
    op = sys.argv[3]
    head_lines, body_lines, idx = example_secret_span(p.read_text(encoding="utf-8"), p.name)
    if op == "drop-token":
        tok = sys.argv[4]
        assert tok in body_lines[idx], f"{p.name} の秘密の箇条に「{tok}」が無い"
        body_lines[idx] = body_lines[idx].replace(tok, "", 1)
        out_lines = head_lines + body_lines
    elif op == "drop-sep":
        assert head_lines[-1] == "---- ここから ----"
        out_lines = head_lines[:-1] + body_lines
    elif op == "dup-sep":
        out_lines = head_lines + ["---- ここから ----"] + body_lines
    elif op == "move-into-comment":
        sec_line = body_lines.pop(idx)
        close_idx = max(i for i, l in enumerate(head_lines) if "-->" in l)
        out_lines = head_lines[:close_idx] + [sec_line] + head_lines[close_idx:] + body_lines
    elif op == "move-before-sep":
        sec_line = body_lines.pop(idx)
        out_lines = head_lines[:-1] + [sec_line, head_lines[-1]] + body_lines
    else:
        raise SystemExit(f"unknown mutate-example op: {op}")
    p.write_text("\n".join(out_lines) + "\n", encoding="utf-8")
elif mode == "mutate-operating-rules":
    p = pathlib.Path(sys.argv[2])
    cid = sys.argv[3]
    lines = p.read_text(encoding="utf-8").splitlines()
    loc = locate_operating_rules(lines)
    if cid == "bullets":
        b0, b1 = loc["bullets_range"]
        sec = "\n".join(lines[b0:b1])
        tok = "`ps -E`"
        assert tok in sec
        lines[b0:b1] = sec.replace(tok, "", 1).splitlines()
    elif cid == "table-unescaped-pipe":
        pipe_rows = [(i, c) for i, c in loc["data_rows"] if "`\\|`" in c[6]]
        assert pipe_rows, "バッククォート内の \\| を持つ行が無い"
        r_idx, r_cols = pipe_rows[0]
        r_cols[6] = r_cols[6].replace("`\\|`", "`|`", 1)
        lines[r_idx] = rebuild_md_row(r_cols)
    elif cid == "table-col-mismatch":
        ps_idx, ps_cols = loc["ps"]
        ps_cols.append("余分な列")
        lines[ps_idx] = rebuild_md_row(ps_cols)
    elif cid == "ps-diff":
        ps_idx, ps_cols = loc["ps"]
        tok = "`ps -o args=`"
        assert tok in ps_cols[6]
        ps_cols[6] = ps_cols[6].replace(tok, "", 1)
        lines[ps_idx] = rebuild_md_row(ps_cols)
    elif cid == "ps-swap":
        ps_idx, ps_cols = loc["ps"]
        sents, s_idx, lead, first_tool, second_tool, clauses = parse_ps_no_header(ps_cols[6])
        clauses["Claude"] = clauses["Claude"].replace("止まる", "止まらない", 1)
        clauses["agy"] = clauses["agy"].replace("止まらない", "止まる", 1)
        sents[s_idx] = lead + clauses[first_tool] + clauses[second_tool]
        ps_cols[6] = "。".join(sents)
        lines[ps_idx] = rebuild_md_row(ps_cols)
    elif cid == "limit-missing":
        lim_idx, lim_cols = loc["limit"]
        tok = "上の拒否の形に当たらない、引数なしの `ps` や `ps -p <番号>`"
        assert tok in lim_cols[0]
        lim_cols[0] = lim_cols[0].replace(tok, "", 1)
        lines[lim_idx] = rebuild_md_row(lim_cols)
    elif cid == "limit-old-ps":
        lim_idx, lim_cols = loc["limit"]
        tok = "上の拒否の形に当たらない、引数なしの `ps` や `ps -p <番号>`"
        assert tok in lim_cols[0]
        lim_cols[0] = lim_cols[0].replace(tok, "`-o` の無い `ps`（`ps -p <番号>`・引数なしの `ps`）", 1)
        lines[lim_idx] = rebuild_md_row(lim_cols)
    elif cid == "limit-reason":
        lim_idx, lim_cols = loc["limit"]
        tok = "先頭一致では書けないか、書くと安全な形まで止まる"
        assert tok in lim_cols[6]
        lim_cols[6] = lim_cols[6].replace(tok, "", 1)
        lines[lim_idx] = rebuild_md_row(lim_cols)
    elif cid == "unrelated-edits":
        b0, _ = loc["bullets_range"]
        ps_idx, ps_cols = loc["ps"]
        sents, s_idx, lead, first_tool, second_tool, clauses = parse_ps_no_header(ps_cols[6])
        lead = re.sub(r"(?<!、)見出しを出さない", "、見出しを出さない", lead, count=1)
        clauses["agy"] = clauses["agy"].replace("agy では ", "agy では、", 1)
        sents[s_idx] = lead + clauses[first_tool] + clauses[second_tool]
        ps_cols[6] = "。".join(sents)
        lines[ps_idx] = rebuild_md_row(ps_cols)
        last_row_idx = loc["data_rows"][-1][0]
        lines.insert(
            last_row_idx + 1,
            rebuild_md_row([
                "別の確認コマンド（`lsof` 等）", "指示書だけ", "指示書だけ",
                "指示書だけ", "指示書だけ", "指示書だけ（Codex の実装は案件の指示書の側）",
                "通常の確認を巻き込むため指示書で守る",
            ]),
        )
        lines.insert(b0, "### 基本方針")
        lines.insert(b0, "")
    else:
        raise SystemExit(f"unknown mutate-operating-rules cid: {cid}")
    p.write_text("\n".join(lines) + "\n", encoding="utf-8")
elif mode == "docs":
    kit_dir = pathlib.Path(sys.argv[2])
    for ex in ("AGENTS.md.example", "CLAUDE.md.example"):
        _, lines, idx = example_secret_span((kit_dir / "templates" / ex).read_text(encoding="utf-8"), ex)
        sec_line = lines[idx]
        for token in EXAMPLE_REQUIRED:
            assert token in sec_line, f"templates/{ex} の秘密の箇条に「{token}」が無い"
    op_lines = (kit_dir / "docs" / "operating-rules.md").read_text(encoding="utf-8").splitlines()
    loc = locate_operating_rules(op_lines)
    b0, b1 = loc["bullets_range"]
    bullets_sec = "\n".join(op_lines[b0:b1])
    for token in OPERATING_RULES_BULLETS_REQUIRED:
        assert token in bullets_sec, f"docs/operating-rules.md の箇条書きに「{token}」が無い"
    _, ps_row = loc["ps"]
    assert ps_row[1:5] == ["仕組みで止める"] * 4 and ps_row[5].startswith("指示書だけ"), ps_row[1:6]
    for token in OPERATING_RULES_PS_SHAPES_REQUIRED:
        assert token in ps_row[0], f"docs/operating-rules.md の ps 行（形）に「{token}」が無い"
    for token in OPERATING_RULES_PS_REASON_REQUIRED:
        assert token in ps_row[6], f"docs/operating-rules.md の ps 行（道具ごとの違い）に「{token}」が無い"
    _, _, lead, _, _, clauses = parse_ps_no_header(ps_row[6])
    assert not any(w in lead for w in ("止まる", "止まら", "止め")), (
        f"docs/operating-rules.md の見出しなし ps の文で道具名の前に判定語がある: {lead}"
    )
    c_cl, a_cl = clauses["Claude"], clauses["agy"]
    assert "`Bash(ps -o args*)`" in c_cl and "`Bash(ps -o command*)`" in c_cl, (
        f"docs/operating-rules.md の見出しなし ps の Claude 節に拒否形が無い: {c_cl}"
    )
    assert "止まる" in c_cl and not any(w in c_cl for w in ("止まら", "止めら", "止めない", "止めず")) and not any(
        w in c_cl[c_cl.index("止まる") :] for w in ("ない", "なく")
    ), f"docs/operating-rules.md の見出しなし ps の Claude 節が「止まる」になっていない: {c_cl}"
    assert "語の頭で比べる agy" in a_cl and "`args=`" in a_cl and "`command=`" in a_cl, (
        f"docs/operating-rules.md の見出しなし ps の agy 節に語先頭一致の説明が無い: {a_cl}"
    )
    assert "止まらない" in a_cl and not any(w in a_cl for w in ("止まる", "止まり", "止められる")) and not any(
        w in a_cl[a_cl.index("止まらない") + len("止まらない") :] for w in ("ない", "なく")
    ), f"docs/operating-rules.md の見出しなし ps の agy 節が「止まらない」になっていない: {a_cl}"
    _, limit_row = loc["limit"]
    assert limit_row[1:5] == ["指示書だけ"] * 4 and limit_row[5].startswith("指示書だけ"), limit_row[1:6]
    assert "`-o` の無い `ps`" not in limit_row[0], "docs/operating-rules.md の限界の行に拒否一覧と重なる「`-o` の無い `ps`」が残っている"
    for token in OPERATING_RULES_LIMIT_SHAPES_REQUIRED:
        assert token in limit_row[0], f"docs/operating-rules.md の限界の行（形）に「{token}」が無い"
    for token in OPERATING_RULES_LIMIT_REASON_REQUIRED:
        assert token in limit_row[6], f"docs/operating-rules.md の限界の行（理由）に「{token}」が無い"
elif mode == "prompt-file":
    text = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
    for token in (
        "`-o` の無い `ps`", "`ps -E`", "引数なしの `declare -x`・`typeset -x`",
        "`echo`", "`printf`", "`op`", "`set`",
        "`ps -o pid,stat,etime,comm -p <番号>`", "`printenv X | wc -c`", "`curl -K -`",
        "`security find-generic-password`",
    ):
        assert token in text, f"{sys.argv[2]} に「{token}」が無い"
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

# ---- 1. 6 つの雛形に同一の「秘密の値の扱い」節があり、手本 2 つ・運用文書にも同じ形が揃うこと ----
python3 -I -c "$VERIFY_PY" templates "$LANES_DIR/templates" || fail "6 つの雛形に必要な項目または節の一致が揃っていない"
python3 -I -c "$VERIFY_PY" docs "${LANES_DIR:h}" || fail "手本（templates/*.example）または docs/operating-rules.md に必要な項目が揃っていない"
pass "6 つの雛形すべてに同一の「秘密の値の扱い」節があり、手本 2 つ・運用文書にも止める形と安全な形が揃う"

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

# ---- 2. dry-run でも Claude 実装・レビュー・QA の --disallowedTools と結合プロンプトが揃うこと ----
zsh -f "$LANES_DIR/run-claude.sh" "$wt" "$T/prompt.md" c-dry --dry-run > "$T/c-dry.out" 2>&1 \
  || { cat "$T/c-dry.out" >&2; fail "run-claude.sh --dry-run が失敗"; }
grep -qF -- '--disallowedTools=Bash(env),Bash(printenv),' "$T/c-dry.out" \
  && ! grep -qF -- '--disallowedTools=Task,' "$T/c-dry.out" \
  || { cat "$T/c-dry.out" >&2; fail "run-claude.sh --dry-run の --disallowedTools が想定と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-dry.dry-run.prompt.md" || fail "run-claude.sh --dry-run のプロンプトに秘密の規則が無い"

zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" cr-dry --dry-run > "$T/cr-dry.out" 2>&1 \
  || { cat "$T/cr-dry.out" >&2; fail "run-claude-review.sh --dry-run が失敗"; }
grep -qF -- 'Edit,Write,' "$T/cr-dry.out" && grep -qF -- ',Bash(env),Bash(printenv),' "$T/cr-dry.out" \
  && grep -qF -- ',Bash(ps -e*),' "$T/cr-dry.out" && grep -qF -- ',Bash(cursor-agent mcp*)' "$T/cr-dry.out" \
  && ! grep -qF -- 'Bash(claude mcp*)' "$T/cr-dry.out" \
  || { cat "$T/cr-dry.out" >&2; fail "run-claude-review.sh --dry-run の --disallowedTools が想定と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/cr-dry.dry-run.prompt.md" || fail "run-claude-review.sh --dry-run のプロンプトに秘密の規則が無い"

zsh -f "$LANES_DIR/run-qa.sh" "$wt" "$T/prompt.md" qa-dry --dry-run > "$T/qa-dry.out" 2>&1 \
  || { cat "$T/qa-dry.out" >&2; fail "run-qa.sh --dry-run が失敗"; }
grep -qF -- ',Bash(env),Bash(printenv),' "$T/qa-dry.out" \
  || { cat "$T/qa-dry.out" >&2; fail "run-qa.sh --dry-run の --disallowedTools が想定と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/qa-dry.dry-run.prompt.md" || fail "run-qa.sh --dry-run のプロンプトに秘密の規則が無い"
pass "Claude 実装・レビュー・QA の --dry-run でも拒否一覧と結合プロンプトの秘密規則が揃う"

# ---- 3. Claude 実装（run-claude.sh）: 秘密を出す形だけを拒否し、書き込み拒否や過剰な先頭一致を入れない ----
: > "$STUB_LOG"
zsh -f "$LANES_DIR/run-claude.sh" "$wt" "$T/prompt.md" c-impl > "$T/out" 2>&1 || { cat "$T/out" >&2; fail "run-claude.sh が失敗"; }
python3 -I -c "$VERIFY_PY" claude-impl "$STUB_LOG" || { cat "$STUB_LOG" >&2; fail "run-claude.sh の --disallowedTools が仕様と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-impl.prompt.md" || fail "run-claude.sh のプロンプトに秘密の規則が無い"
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
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-rev-r1.prompt.md" || fail "run-claude-review.sh（full）のプロンプトに秘密の規則が無い"

: > "$STUB_LOG"
CLAUDE_REVIEW_DENY="Bash(custom-secret*)" zsh -f "$LANES_DIR/run-qa.sh" "$wt" "$T/prompt.md" c-qa > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-qa.sh が失敗"; }
python3 -I -c "$VERIFY_PY" claude-review "$STUB_LOG" "Bash(custom-secret*)" || { cat "$STUB_LOG" >&2; fail "run-qa.sh の --disallowedTools が仕様と違う"; }
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/c-qa.prompt.md" || fail "run-qa.sh のプロンプトに秘密の規則が無い"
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
python3 -I -c "$VERIFY_PY" prompt-file "$wtg/logs/g-impl.prompt.md" || fail "run-gemini.sh のプロンプトに秘密の規則が無い"
pass "Gemini 実装は permissions.deny に mcp(*) + 秘密出力の 29 件（計 30 件）を渡し、書き込み拒否や巻き込み形を入れない"

# ---- 6. Gemini レビュー（run-gemini-review.sh）: 18 + 29 = 47 件、run_command は監査で禁止扱いにならない、delta でも崩れない ----
: > "$STUB_LOG"
STUB_AGY_TOOL="run_command" STUB_AGY_RESPONSE="$CLEAN" \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" g-rev-r1 > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-gemini-review.sh（r1 full）が失敗"; }
python3 -I -c "$VERIFY_PY" gemini-review "$STUB_LOG" || { cat "$STUB_LOG" >&2; fail "run-gemini-review.sh の permissions.deny が仕様と違う"; }
grep -qF -- '拒否の一覧 47 件' "$wt/logs/g-rev-r1.evidence.md" || { cat "$wt/logs/g-rev-r1.evidence.md" >&2; fail "証跡の拒否件数が 47 件でない"; }
grep -q '^VERDICT: CLEAN$' "$wt/logs/g-rev-r1.done" || fail "run_command を使った Gemini レビューが CLEAN にならない"
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/g-rev-r1.prompt.md" || fail "run-gemini-review.sh（full）のプロンプトに秘密の規則が無い"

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
python3 -I -c "$VERIFY_PY" prompt-file "$wt/logs/g-rev-r2.prompt.md" || fail "run-gemini-review.sh（delta）のプロンプトに秘密の規則が無い"

: > "$STUB_LOG"
GEMINI_REVIEW_DENY="extra_review_tool" STUB_AGY_RESPONSE="$CLEAN" \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" g-rev-extra > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "run-gemini-review.sh（GEMINI_REVIEW_DENY 追加）が失敗"; }
python3 -I -c "$VERIFY_PY" gemini-review "$STUB_LOG" "extra_review_tool" || fail "GEMINI_REVIEW_DENY 追加時の permissions.deny が仕様と違う"
pass "Gemini レビューは permissions.deny に 18 + 29 = 47 件を渡し、run_command を誤って禁止せず、delta と GEMINI_REVIEW_DENY でも正しく動く"

# ---- 7. 守りを 1 つ外すと赤になることの自己確認（一時コピーで 1 項目欠落を検出する）----
# 無関係な Markdown 同居や秘密節の後ろに別節がある状態でも、6 雛形の秘密節だけを検査・変更できること
prepare_mut_templates() {
  rm -rf "$T/mut/templates"; mkdir -p "$T/mut/templates"
  cp "$LANES_DIR/templates/"*.md "$T/mut/templates/"
  print -r -- $'# 無関係なメモ\n- このファイルには対象の語句は無い' > "$T/mut/templates/unrelated-note.md"
  printf '\n## 別の節\n- 秘密節の後ろに置いた無関係な箇条\n' >> "$T/mut/templates/codex-review-focus.md"
}
prepare_mut_templates
python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" \
  || fail '無関係な Markdown や後続の別節があるだけで templates 検査が失敗した'
# (a) 1 つの雛形（qa-bot.md）の「秘密の値の扱い」節から `op` / `set` / `echo` / `curl -K -` を消すと赤になること
for drop_tok in '`op`' '`set`' '`echo`' '`curl -K -`'; do
  prepare_mut_templates
  python3 -I -c "$VERIFY_PY" mutate-templates "$T/mut/templates" qa-bot.md replace "$drop_tok" ""
  if python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" >/dev/null 2>&1; then
    fail "qa-bot.md から ${drop_tok} を消したのに赤にならない"
  fi
done
# (b) 6 つの雛形すべての秘密節から同時に 1 語句を消しても（節どうしは一致したまま）、語句検査で赤になること
for drop_tok in '`op`' '`set`' '`echo`' '`printf`' '`-o` の無い `ps`' '`ps -E`' '`pgrep -a`' '引数なしの `declare -x`' '`curl -K -`'; do
  prepare_mut_templates
  rep=""; [[ "$drop_tok" == '引数なしの `declare -x`' ]] && rep='`declare -x`'
  python3 -I -c "$VERIFY_PY" mutate-templates "$T/mut/templates" all replace "$drop_tok" "$rep"
  if python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" >/dev/null 2>&1; then
    fail "6 つの雛形すべてから ${drop_tok} を消したのに赤にならない"
  fi
done
# (c) 語句はすべて残したまま 1 つの雛形の秘密節だけ文面がずれた場合も、節一致検査で赤になること
prepare_mut_templates
python3 -I -c "$VERIFY_PY" mutate-templates "$T/mut/templates" codex-review-focus.md append "- 補足行"
if python3 -I -c "$VERIFY_PY" templates "$T/mut/templates" >/dev/null 2>&1; then
  fail '1 つの雛形の「秘密の値の扱い」節だけ文面がずれたのに赤にならない'
fi
# (d) 手本 2 つ・運用文書の各箇所から 1 項目欠落または修正前の形に戻すと赤になること
prepare_mut_kit() {
  rm -rf "$T/mut/kit"; mkdir -p "$T/mut/kit/templates" "$T/mut/kit/docs"
  cp "${LANES_DIR:h}/templates/AGENTS.md.example" "${LANES_DIR:h}/templates/CLAUDE.md.example" "$T/mut/kit/templates/"
  cp "${LANES_DIR:h}/docs/operating-rules.md" "$T/mut/kit/docs/"
}
prepare_mut_kit
python3 -I -c "$VERIFY_PY" mutate-example "$T/mut/kit/templates/AGENTS.md.example" drop-token '`echo`'
if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" >/dev/null 2>&1; then
  fail 'templates/AGENTS.md.example から `echo` を消したのに赤にならない'
fi
for ex in AGENTS.md.example CLAUDE.md.example; do
  for drop_tok in '`ps aux`' '`ps -ef`' '`ps -e`' '`ps -eo`' '`ps -o args`' '`ps -o command`' '`pgrep -l`' '`pgrep -a`'; do
    prepare_mut_kit
    python3 -I -c "$VERIFY_PY" mutate-example "$T/mut/kit/templates/$ex" drop-token "$drop_tok"
    if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" >/dev/null 2>&1; then
      fail "templates/${ex} から ${drop_tok} を消したのに赤にならない"
    fi
  done
  for ex_op in drop-sep dup-sep move-into-comment move-before-sep; do
    prepare_mut_kit
    python3 -I -c "$VERIFY_PY" mutate-example "$T/mut/kit/templates/$ex" "$ex_op"
    if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" >/dev/null 2>&1; then
      fail "templates/${ex} の区切り検査（${ex_op}）で赤にならない"
    fi
  done
done
# 箇条書き前の小見出し追加・別の「指示書だけ」行の追加・読点の追加では緑のまま通り、その上から欠落・逆転を入れると赤になること
prepare_mut_kit
python3 -I -c "$VERIFY_PY" mutate-operating-rules "$T/mut/kit/docs/operating-rules.md" unrelated-edits
python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" \
  || fail "docs/operating-rules.md に無関係な編集（小見出し・別の指示書だけ行・読点）を足しただけで赤になった"
cp "$T/mut/kit/docs/operating-rules.md" "$T/mut/operating-rules.unrel.md"
for case_id in bullets table-unescaped-pipe table-col-mismatch ps-diff ps-swap limit-missing limit-old-ps limit-reason; do
  prepare_mut_kit
  python3 -I -c "$VERIFY_PY" mutate-operating-rules "$T/mut/kit/docs/operating-rules.md" "$case_id"
  if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" >/dev/null 2>&1; then
    fail "docs/operating-rules.md の ${case_id} で赤にならない"
  fi
  prepare_mut_kit
  cp "$T/mut/operating-rules.unrel.md" "$T/mut/kit/docs/operating-rules.md"
  python3 -I -c "$VERIFY_PY" mutate-operating-rules "$T/mut/kit/docs/operating-rules.md" "$case_id"
  if python3 -I -c "$VERIFY_PY" docs "$T/mut/kit" >/dev/null 2>&1; then
    fail "無関係な編集付きの docs/operating-rules.md の ${case_id} で赤にならない"
  fi
done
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
pass "一覧の 1 項目・雛形の安全な形・export 防止を外すと検査が赤になる"

print -r -- "PASS: $count 件 / EXIT:0"
