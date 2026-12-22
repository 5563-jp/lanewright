#!/bin/zsh -f
# Codex レビュー（codex exec review）の判定テスト。旧ログと失敗・引用・矛盾の合成例で安全側の判定を確かめる。
# 実行: zsh lanes/tests/test-codex-verdict.sh
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"; source "$LANES_DIR/_common.sh"
F="${0:A:h}/fixtures/codex-verdict"
pass=0; fail=0
check() {   # <fixture> <期待 VERDICT> [P0 P1 P2 P3 の期待件数]
  local got; got="$(lanes_codex_verdict "$F/$1")"
  local sev="" k; if (( $# > 2 )); then for k in P0 P1 P2 P3; do sev+="$(lanes_count_findings "$F/$1" $k) "; done; sev="${sev% }"; fi
  if [[ "$got" == "VERDICT: $2" && ( $# -le 2 || "$sev" == "$3" ) ]]; then
    pass=$(( pass + 1 )); print -- "ok   $1 → $got${sev:+ ($sev)}"
  else
    fail=$(( fail + 1 )); print -- "FAIL $1 → $got${sev:+ ($sev)}（期待 VERDICT: $2${3:+ ($3)}）"
  fi
}
check needs_fix-p1-form.log                            NEEDS_FIX "0 1 0 0"
check needs_fix-p2-store.log                           NEEDS_FIX "0 0 1 0"
# 自由文だけではレビューの完了を保証できない。旧 CLEAN の期待値を NONE に変更する。
check clean-ja-shuusei-ga-hitsuyou-na-mondai-nashi.log NONE      "0 0 0 0"
check clean-ja-fuguai-kakunin-dekinakatta.log          NONE
check clean-ja-mitsukarimasen-deshita.log              NONE
check clean-ja-mondai-mitsukaranakatta.log             NONE
check clean-en-did-not-find-any.log                    NONE
check clean-en-no-issues-found.log                     NONE
check clean-p3-only.log                                NONE     "0 0 0 1"
# 重大な指摘があるのに末尾 CLEAN で上書きする旧挙動を禁止する。
check explicit-clean-wins.log                          NEEDS_FIX "0 1 0 0"
check none-empty.log                                   NONE
check does-not-exist.log                               NONE
check explicit-clean.log                              CLEAN     "0 0 0 0"
check explicit-pass.log                               CLEAN
check explicit-bold-clean.log                         CLEAN
check explicit-inline-clean.log                       CLEAN
check explicit-bullet-clean.log                       CLEAN
check explicit-needs-fix.log                          NEEDS_FIX
check bare-p0-clean.log                                NEEDS_FIX "1 0 0 0"
check bare-p1-clean.log                                NEEDS_FIX "0 1 0 0"
check bold-p1-clean.log                                NEEDS_FIX "0 1 0 0"
check numbered-p1-clean.log                            NEEDS_FIX "0 1 0 0"
check bare-p2-clean.log                                NEEDS_FIX "0 0 1 0"
check nobracket-bold-p1-clean.log                      NEEDS_FIX "0 1 0 0"
check nobracket-heading-p2-clean.log                   NEEDS_FIX "0 0 1 0"
check p3-explicit-clean.log                            CLEAN     "0 0 0 1"
check unavailable-ja.log                               NONE
check unavailable-ja-clean.log                         NONE
check unavailable-en-clean.log                         NONE
# 「できました」など完了を示す肯定文は、実施不能の否定文として拾わない。
check available-ja-performed-clean.log                CLEAN
check available-ja-executed-clean.log                 CLEAN
check available-ja-completed-clean.log                CLEAN
check available-ja-carried-out-clean.log              CLEAN
check verdict-code-fence.log                           NONE      "0 0 0 0"
check verdict-tilde-fence.log                          NONE      "0 0 0 0"
check verdict-unclosed-fence.log                       NONE
check quoted-verdict.log                               NONE      "0 0 0 0"
check table-verdict.log                                NONE      "0 0 0 0"
check indented-verdict.log                             NONE      "0 0 0 0"
check numbered-verdict.log                             NONE
check mid-body-verdict.log                             NONE
check conflicting-verdicts.log                        NEEDS_FIX
check code-example-then-clean.log                     CLEAN     "0 0 0 0"
check partial-verdict.log                              NONE
scratch_root="${LANES_SCRATCH:-${TMPDIR:?TMPDIR が必要}}"
T="$(mktemp -d "${scratch_root%/}/codex-events.XXXXXX")"
trap 'rm -rf -- "$T"' EXIT
# 通常レビューの本文は既存実ログ由来の例を利用し、CLI の完了イベントを別に再現する。
python3 - "$LANES_DIR" "$F" "$T" <<'PY_EVENTS'
import hashlib, json, os, pathlib, subprocess, sys, time
lanes, fixtures, root = map(pathlib.Path, sys.argv[1:])
passed = 0
producer = root / "producer.py"
producer.write_text("import pathlib,sys; print(pathlib.Path(sys.argv[1]).read_text(),end='')")
def check(body, expected, *, tail=True, error=False, mutate=False):
    global passed
    log, proof, stream = root/'body.log', root/'proof.json', root/'events.jsonl'
    events = [{'type': 'thread.started', 'thread_id': 'test'}, {'type': 'turn.started'},
              {'type': 'item.completed', 'item': {'id': 'i', 'type': 'agent_message', 'text': body}}]
    if error: events.append({'type': 'turn.failed', 'error': {'message': '模擬中断'}})
    if tail: events.append({'type': 'turn.completed', 'usage': {}})
    stream.write_text(''.join(json.dumps(x,ensure_ascii=False)+'\n' for x in events))
    subprocess.run([sys.executable,str(lanes/'codex-review-output.py'),str(log),str(proof),
                    sys.executable,str(producer),str(stream)],check=True)
    if mutate: log.write_text(log.read_text()+'\n変更')
    code='LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; lanes_codex_verdict "$2" "$3"'
    r=subprocess.run(['zsh','-fc',code,'_',str(lanes),str(log),str(proof)],capture_output=True,text=True,check=True)
    assert r.stdout.strip() == 'VERDICT: '+expected, (body,r.stdout,expected)
    passed += 1
for fixture in sorted(fixtures.glob('clean-*.log')):
    expected='NONE' if fixture.name=='clean-p3-only.log' else 'CLEAN'
    check(fixture.read_text(),expected)
# 成功を述べる文があっても、最後の判定行が NEEDS_FIX なら合格にしない（判定行の後ろに全角空白・ノーブレークスペースが付いていても）。
# 完了証明つきのこの経路では、判定行の候補が空になると、前半の成功文だけで CLEAN と推定してしまう
# （0.1.10 の作業中に、判定行の候補を空白とタブだけで作る制限を足して一度入った誤合格。0.1.8・0.1.9 は NEEDS_FIX）
check('単体テストに問題は見つからなかったが、結合時の修正が必要\nVERDICT: NEEDS_FIX\u3000','NEEDS_FIX')
check('単体テストに問題は見つからなかったが、結合時の修正が必要\nVERDICT: NEEDS_FIX\u00a0\n','NEEDS_FIX')
check('問題は見つからなかった\n**VERDICT: NEEDS_FIX**\u3000\n','NEEDS_FIX')
# 行区切りの文字（U+2028・U+2029・改ページなど）をまたいだ合格の判定行は採用しない（成功文も無いので NONE）。NEEDS_FIX は拾う
check('確認した。\nVERDICT:\u2028CLEAN','NONE')
check('確認した。\n\u2028    VERDICT: CLEAN','NONE')
check('確認した。\nVERDICT:\u2029PASS','NONE')
check('確認した。\nVERDICT:\x0cCLEAN','NONE')
check('確認した。\nVERDICT:\u2028NEEDS_FIX','NEEDS_FIX')
# 合格の候補の行を行区切りの文字で却下したときも「候補があった」事実は残し、成功文だけで CLEAN と推定しない。
# 末尾の判定の照合も元の行番号で行い、先頭の判定行と末尾の却下された候補を取り違えない。
check('VERDICT: CLEAN\u2028\n単体テストに問題は見つからなかったが、結合時の修正が必要','NONE')
check('VERDICT:\u2028CLEAN\n単体テストに問題は見つからなかったが、結合時の修正が必要','NONE')
check('VERDICT: PASS\x0c\n問題は見つからなかった','NONE')
check('単体テストに問題は見つからなかったが、結合時の修正が必要\n\u2028    VERDICT: CLEAN','NONE')
check('VERDICT: CLEAN\nこの判定は取り消す\n\u2028    VERDICT: CLEAN','NONE')
check('VERDICT: CLEAN\nこの判定は取り消す\nVERDICT: CLEAN\u2028','NONE')
check('**VERDICT: CLEAN**\nこの判定は取り消す\n**VERDICT: CLEAN**\u2028','NONE')
# 途中に却下した合格候補があっても、最後が正規の判定行ならその判定になり、NEEDS_FIX があれば厳しい側が優先される。
check('VERDICT:\u2028CLEAN\n確認した。\nVERDICT: CLEAN','CLEAN')
check('\u2028    VERDICT: CLEAN\n確認した。\nVERDICT: CLEAN','CLEAN')
check('VERDICT:\u2028CLEAN\nVERDICT: NEEDS_FIX','NEEDS_FIX')
check('VERDICT: NEEDS_FIX\n\u2028    VERDICT: CLEAN\nVERDICT: CLEAN','NEEDS_FIX')
check('VERDICT: NEEDS_FIX\n\u2028    VERDICT: CLEAN','NONE')
check('VERDICT: NEEDS_FIX\nVERDICT: CLEAN\n\u2028VERDICT: CLEAN','NONE')
check('\u3000VERDICT: NEEDS_FIX\u3000\nVERDICT: CLEAN','NEEDS_FIX')
# 空白とタブ以外の空白類（全角空白・ノーブレークスペースなど）を含む合格候補も却下し、成功文推定や途中行との照合で CLEAN にしない。
check('VERDICT: CLEAN\n\u3000VERDICT: CLEAN\u3000','NONE')
check('\u3000VERDICT: CLEAN\u3000','NONE')
check('VERDICT: PASS\u00a0','NONE')
check('VERDICT:\u3000CLEAN','NONE')
check('- \u3000VERDICT: CLEAN','NONE')
check('**\u3000VERDICT: CLEAN\u3000**','NONE')
check('`\u00a0VERDICT: CLEAN`','NONE')
check('\u3000VERDICT: CLEAN\u3000\n問題は見つからなかった','NONE')
check('VERDICT: NEEDS_FIX\n\u3000VERDICT: CLEAN\u3000','NONE')
check('書式例:\n    VERDICT: CLEAN\n変更に問題は見つからなかった','CLEAN')
check('書式例:\n  \tVERDICT: CLEAN\n変更に問題は見つからなかった','CLEAN')
# 普通の合格の判定行（行頭・前後の空白とタブ・行末の CR・箇条書き・太字・行内コード・PASS）は今までどおり
check('確認した。\nVERDICT: CLEAN','CLEAN')
check('確認した。\n  VERDICT: CLEAN\t','CLEAN')
check('確認した。\r\nVERDICT: PASS\r\n','CLEAN')
check('確認した。\n- VERDICT: CLEAN','CLEAN')
check('確認した。\n**VERDICT: CLEAN**','CLEAN')
check('確認した。\n`VERDICT: PASS`','CLEAN')
check('No issues found.','NONE',tail=False)
check('No issues found.','NONE',error=True)
check('No issues found.','NONE',mutate=True)
# 本文に CR（\r）が入っても、完了証明のハッシュは書き手と同じバイト列で照合する。
check('No issues found.\r\n','CLEAN')
check('確認した。\r変更に問題は見つからなかった','CLEAN')
check('作業を開始します。','NONE')
check('Review was interrupted. No issues found.','NONE')
check('[P2] 残件\nレビューを完了できませんでした\nVERDICT: CLEAN','NONE')
check('[P1] 重大な残件\nReview was interrupted.','NONE')
check('[P2] 残件\n```\n途切れた出力','NONE')
check('- [P1]（ブロックする）入力値の検証漏れ\nVERDICT: CLEAN','NEEDS_FIX')
check('- `[P1]`: 入力値の検証漏れ\nVERDICT: CLEAN','NEEDS_FIX')
check('変更に問題は見つからなかった\n- [P2]（ブロックする）再試行の上限なし','NEEDS_FIX')
check('### [P1] 入力値の検証漏れ\nVERDICT: CLEAN','NEEDS_FIX')
check('- ［P1］（ブロックする）入力値の検証漏れ\nVERDICT: CLEAN','NEEDS_FIX')
check('- 【P2】（ブロックする）再試行の上限なし\nVERDICT: CLEAN','NEEDS_FIX')
check('- **P1**: 入力値の検証漏れ\nVERDICT: CLEAN','NEEDS_FIX')
check('変更に問題は見つからなかった\n- **P2**（ブロックする）再試行の上限なし','NEEDS_FIX')
check('### P1: 入力値の検証漏れ\nVERDICT: CLEAN','NEEDS_FIX')
# 中間イベントの本文は保存せず、受信時刻だけで監視上の生存を更新する。
repo=root/'heartbeat'; (repo/'logs').mkdir(parents=True)
subprocess.run(['git','init','-q',str(repo)],check=True)
assert os.path.realpath(subprocess.check_output(['git', '-C', str(repo), 'rev-parse', '--show-toplevel'], text=True).strip()) == os.path.realpath(str(repo)), '一時リポの外の git に届いている: ' + str(repo)   # 本物のリポを書き換えない
subprocess.run(['git','-C',str(repo),'-c','user.name=Test User','-c','user.email=you@example.com',
                'commit','--allow-empty','-qm','test: 初期化'],check=True)
producer.write_text("import json,time\nprint(json.dumps({'type':'turn.started'}),flush=True)\n"
                    "for _ in range(15):\n print(json.dumps({'type':'item.completed','item':{'type':'command_execution','command':'非公開の模擬本文'}}),flush=True); time.sleep(.2)\n"
                    "print(json.dumps({'type':'item.completed','item':{'type':'agent_message','text':'No issues found.'}}),flush=True)\n"
                    "print(json.dumps({'type':'turn.completed'}),flush=True)\n")
log, proof = repo/'logs/pulse.last.md', repo/'logs/pulse.completion.json'
p=subprocess.Popen([sys.executable,str(lanes/'codex-review-output.py'),str(log),str(proof),sys.executable,str(producer)])
try:
    start=subprocess.check_output(['ps','-o','lstart=','-p',str(p.pid)],env={**os.environ,'LC_ALL':'C','TZ':'UTC'},text=True).strip()
    (repo/'logs/pulse.pid').write_text(f'pid={p.pid}\nlstart={start}\nstarted_epoch={int(time.time())-7200}\n')
    for _ in range(50):
        if proof.exists(): break
        time.sleep(.02)
    first=proof.stat().st_mtime_ns
    time.sleep(1.3)
    assert proof.stat().st_mtime_ns > first and '非公開' not in proof.read_text() and not log.exists()
    result=subprocess.run(['zsh','-f',str(lanes/'lanes-status.sh'),str(repo),'pulse'],capture_output=True,text=True)
    assert result.returncode == 10 and result.stdout.startswith('RUNNING'), result.stdout
    p.wait(timeout=10)
    assert json.loads(proof.read_text())['completed'] is True and log.read_text()=='No issues found.'
    passed += 1
finally:
    if p.poll() is None: p.terminate(); p.wait(timeout=5)
print(f'---- 完了イベント {passed} passed, 0 failed')
PY_EVENTS
# 本文を直接与えて、解消宣言・必須検証・レビュー不能の判定を両方向で固定する。
parse_case() {   # <mode> <期待> <本文>
  local f="$T/case.md" got; print -r -- "$3" > "$f"
  if [[ "$1" == codex ]]; then got="$(lanes_extract_verdict "$f")"; else got="$(lanes_parse_review "$f" "$1")"; fi
  if [[ "$got" == "$2" ]]; then pass=$(( pass + 1 )); print -- "ok   $1 → $got"
  else fail=$(( fail + 1 )); print -- "FAIL $1 → $got（期待 $2）: ${3//$'\n'/ / }"; fi
}
nl=$'\n'; fence='```'
# 解消宣言: コード例・引用・表の外にある、行全体が <宣言の名前>: YES / NO の独立行だけを数え、
# 1 件以上あってすべて YES かつ閉じていないコードの囲みが無いときだけ YES（ba77a6b と同じ読み方・Issue #116）。
parse_case resolved YES "全件の解消根拠を確認${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN"
parse_case resolved NO  "書式の例:${nl}${fence}${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}${fence}${nl}VERDICT: CLEAN"
parse_case resolved NO  "~~~${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}~~~${nl}VERDICT: CLEAN"
parse_case resolved NO  "> RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN"
parse_case resolved NO  "    RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN"
parse_case resolved NO  "| RESOLVED_PREVIOUS_FINDINGS: YES | 例 |${nl}VERDICT: CLEAN"
parse_case resolved NO  "RESOLVED_PREVIOUS_FINDINGS: YES${nl}${fence}${nl}途切れた出力"
parse_case resolved NO  "RESOLVED_PREVIOUS_FINDINGS: YES${nl}RESOLVED_PREVIOUS_FINDINGS: NO${nl}VERDICT: CLEAN"
parse_case resolved NO  "解消宣言は RESOLVED_PREVIOUS_FINDINGS: YES と書く${nl}VERDICT: CLEAN"
parse_case resolved NO  "VERDICT: CLEAN"
# 前回の重い指摘（P0/P1）のみの解消宣言（resolved_blocking）も resolved と同じ規則で読む（Issue #116）。
parse_case resolved_blocking YES "前回の P1 の解消根拠を確認${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "書式の例:${nl}${fence}${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}${fence}${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "~~~${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}~~~${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "> RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "    RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "| RESOLVED_PREVIOUS_BLOCKING: YES | 例 |${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "- RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "\`RESOLVED_PREVIOUS_BLOCKING: YES\`${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "**RESOLVED_PREVIOUS_BLOCKING: YES**${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "RESOLVED_PREVIOUS_BLOCKING: YES${nl}${fence}${nl}途切れた出力"
parse_case resolved_blocking NO  "RESOLVED_PREVIOUS_BLOCKING: YES${nl}RESOLVED_PREVIOUS_BLOCKING: NO${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "解消宣言は RESOLVED_PREVIOUS_BLOCKING: YES と書く${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "VERDICT: CLEAN"
# 両方の宣言で、VERDICT の位置や説明中の名前への言及に左右されず独立行を読み、同一行の飾り・囲み・独立した NO は解消扱いにしない（Issue #116）。
decl_tab=$'\t'
decl_u3000="$(printf '\xe3\x80\x80')"
decl_u00a0="$(printf '\xc2\xa0')"
decl_u2028="$(printf '\xe2\x80\xa8')"
for decl_mode decl_tag in resolved RESOLVED_PREVIOUS_FINDINGS resolved_blocking RESOLVED_PREVIOUS_BLOCKING; do
  # 明示 VERDICT 行を出さない Codex の応答（No issues found.）や、VERDICT の前の任意位置にある独立行の宣言は YES
  parse_case "$decl_mode" YES "全件の解消を確認${nl}${decl_tag}: YES${nl}No issues found."
  parse_case "$decl_mode" YES "${decl_tag}: YES${nl}${nl}検証完了${nl}| unit | PASS |${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" YES $'確認済み\r\n'"${decl_tag}: YES"$'\r\nVERDICT: CLEAN\r\n'
  # 説明文の中で宣言名に触れただけでは拒否しない（引用行・表行・コード囲み内の例があっても外の独立行 YES を読む）
  parse_case "$decl_mode" YES "前回指摘は解消済みで ${decl_tag} の条件を満たす${nl}${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" YES "${fence}${nl}${decl_tag}: NO${nl}${fence}${nl}> ${decl_tag}: NO${nl}| ${decl_tag}: NO | 例 |${nl}${decl_tag}: YES${nl}VERDICT: CLEAN"
  # 独立した NO の行が 1 行でもあれば（引用の後ろや説明の後ろでも）解消扱いにしない
  parse_case "$decl_mode" NO  "${decl_tag}: NO${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}: YES${nl}> 引用例${nl}${decl_tag}: NO${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "> 引用例${nl}${decl_tag}: NO${nl}${decl_tag}: YES${nl}VERDICT: CLEAN"
  # 同じ行の飾り・字下げ幅 4 以上・引用行・表行・未閉鎖フェンスは NO
  parse_case "$decl_mode" NO  "- ${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "* ${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "1. ${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "**${decl_tag}: YES**${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "\`${decl_tag}: YES\`${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tab}${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "  ${decl_tab}${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}: YES（全件確認済み）${nl}VERDICT: CLEAN"
  # コロンの後の空白は半角空白・タブ・空白なしだけを受理し、全角空白（U+3000）・改行しない空白（U+00A0）・行区切り（U+2028）は拒否する
  parse_case "$decl_mode" YES "${decl_tag}: YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" YES "${decl_tag}:${decl_tab}YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" YES "${decl_tag}:YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}: YES${nl}${decl_tag}:${decl_tab}NO${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}: YES${nl}${decl_tag}:NO${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}:${decl_u3000}YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}:${decl_u00a0}YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}:${decl_u2028}YES${nl}VERDICT: CLEAN"
  parse_case "$decl_mode" NO  "${decl_tag}: ${decl_u3000}YES${nl}VERDICT: CLEAN"
done
# 両方の宣言が同じ本文にあるときは、順序にかかわらずそれぞれの宣言を別々に確かめる（Issue #116）。
for both_body in \
  "RESOLVED_PREVIOUS_FINDINGS: YES${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN" \
  "RESOLVED_PREVIOUS_BLOCKING: YES${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN" \
  "RESOLVED_PREVIOUS_BLOCKING: YES${nl}確認完了${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}No issues found."; do
  parse_case resolved          YES "$both_body"
  parse_case resolved_blocking YES "$both_body"
done
parse_case resolved          NO  "RESOLVED_PREVIOUS_FINDINGS: NO${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking YES "RESOLVED_PREVIOUS_FINDINGS: NO${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}VERDICT: CLEAN"
parse_case resolved          YES "RESOLVED_PREVIOUS_BLOCKING: NO${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN"
parse_case resolved_blocking NO  "RESOLVED_PREVIOUS_BLOCKING: NO${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}VERDICT: CLEAN"
# build はレビューでは回さない。build だけの未実施・省略は正直な報告として受理する。
skip_line='CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP'
pass_line='CHECKS: typecheck=PASS lint=PASS unit=PASS build=PASS'
parse_case checks COMPLETE   "$skip_line"
parse_case checks COMPLETE   "$pass_line"
parse_case checks COMPLETE   "build: 未実施（最終検証で担保）${nl}${skip_line}"
parse_case checks COMPLETE   "- build: 未実施（実施条件に当たらない）${nl}${skip_line}"
parse_case checks COMPLETE   "| build | 未実施（最終検証で担保） |${nl}${skip_line}"
parse_case checks COMPLETE   "ビルド: 省略（最終検証で担保）${nl}${skip_line}"
parse_case checks COMPLETE   "build: skipped${nl}${skip_line}"
parse_case checks INCOMPLETE "build: 失敗${nl}${skip_line}"
parse_case checks INCOMPLETE "| build | FAIL |${nl}${skip_line}"
parse_case checks INCOMPLETE "typecheck / build: 未実施${nl}${skip_line}"
parse_case checks INCOMPLETE "unit・build: 未実施${nl}${skip_line}"
parse_case checks INCOMPLETE "Could not run lint${nl}${skip_line}"
parse_case checks INCOMPLETE "CHECKS: typecheck=PASS lint=PASS unit=PASS build=FAIL"
parse_case checks INCOMPLETE "CHECKS: typecheck=PASS lint=PASS unit=SKIP build=SKIP"
parse_case checks INCOMPLETE "${skip_line}${nl}${pass_line}"
parse_case checks INCOMPLETE "${fence}${nl}${skip_line}${nl}${fence}"
parse_case checks INCOMPLETE "build: 未実施"
# 対象リポジトリにその仕組み自体が無い項目は NA（該当なし（未導入））として受理する。仕組みがあるのに未実施なら従来どおり不足。
na_line='CHECKS: typecheck=PASS lint=NA unit=NA build=SKIP'
parse_case checks COMPLETE   "$na_line"
parse_case checks COMPLETE   "lint: 該当なし（未導入。package.json に lint が無い）${nl}${na_line}"
parse_case checks COMPLETE   "| unit | 該当なし（未導入） |${nl}${na_line}"
parse_case checks INCOMPLETE "lint: 未実施${nl}${na_line}"
parse_case checks INCOMPLETE "CHECKS: typecheck=PASS lint=NA unit=SKIP build=SKIP"
parse_case checks INCOMPLETE "CHECKS: typecheck=PASS lint=NA unit=NA build=NA"
# ランチャが見た仕組みの有無（LANES_CHECKS_PRESENT）と突き合わせる。仕組みがある項目の NA・該当なしは不合格
LANES_CHECKS_PRESENT=lint parse_case checks INCOMPLETE "$na_line"
LANES_CHECKS_PRESENT=typecheck parse_case checks COMPLETE "$na_line"
LANES_CHECKS_PRESENT=all parse_case checks COMPLETE "$na_line"
LANES_CHECKS_PRESENT=all parse_case checks INCOMPLETE "CHECKS: typecheck=NA lint=NA unit=NA build=SKIP"
LANES_CHECKS_PRESENT=unit parse_case codex 'VERDICT: NEEDS_FIX' "- 単体テスト: 該当なし（未導入）${nl}VERDICT: CLEAN"
LANES_CHECKS_PRESENT=unit parse_case codex 'VERDICT: NEEDS_FIX' "| unit | 該当なし |${nl}VERDICT: CLEAN"
LANES_CHECKS_PRESENT=lint parse_case codex 'VERDICT: CLEAN' "- 単体テスト: 該当なし（未導入）${nl}VERDICT: CLEAN"
# 言い換え（未導入など）と、項目名の太字・行内コードも同じく突き合わせる
LANES_CHECKS_PRESENT=lint parse_case codex 'VERDICT: NEEDS_FIX' "- lint: 未導入${nl}VERDICT: CLEAN"
LANES_CHECKS_PRESENT=lint parse_case codex 'VERDICT: NEEDS_FIX' "| lint | 未導入 |${nl}VERDICT: CLEAN"
LANES_CHECKS_PRESENT=lint parse_case codex 'VERDICT: NEEDS_FIX' "**lint**: 該当なし（未導入）${nl}VERDICT: CLEAN"
LANES_CHECKS_PRESENT=lint parse_case codex 'VERDICT: NEEDS_FIX' "\`lint\`: 該当なし${nl}VERDICT: CLEAN"
LANES_CHECKS_PRESENT=unit parse_case codex 'VERDICT: NEEDS_FIX' "- 単体テスト: 仕組みが無い${nl}VERDICT: CLEAN"
# 行区切りの文字（ここでは U+2028。0.1.9 までの行分けでは、ここで行が切れて判定にならなかった）をまたいだ合格の判定行は採用しない。
# 下の 2 行は、「VERDICT:」と「CLEAN」の間・行頭（そのあとに空白 4 個の字下げ）に U+2028 を置いたもの（文字そのものを書いている）
parse_case extract 'VERDICT: NONE'      "確認した${nl}VERDICT: CLEAN"
parse_case extract 'VERDICT: NONE'      "確認した${nl}     VERDICT: CLEAN"
parse_case extract 'VERDICT: NEEDS_FIX' "確認した${nl}VERDICT: NEEDS_FIX"
parse_case codex 'VERDICT: NEEDS_FIX' "**lint**: 未実施${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NEEDS_FIX' "- \`unit\`: 未実施${nl}VERDICT: CLEAN"
parse_case checks INCOMPLETE "**lint**: 未実施${nl}${na_line}"
parse_case checks COMPLETE   "**lint**: 該当なし（未導入）${nl}${na_line}"
# 明示 CLEAN との組み合わせ: build だけの未実施は CLEAN のまま、他の未実施・build 失敗は NEEDS_FIX。
parse_case codex 'VERDICT: CLEAN'     "build: 未実施（実施条件に当たらない）${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NEEDS_FIX' "ビルドに失敗${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NEEDS_FIX' "lint: 未実施${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: CLEAN'     "unit: 該当なし（未導入）${nl}${na_line}${nl}VERDICT: CLEAN"
# レビュー不能の判定: 直後で否定された言い回しは不能の報告ではない。否定の無い不能は従来どおり NONE。
parse_case codex 'VERDICT: CLEAN' "レビューで確認できなかった点はない${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: CLEAN' "レビューで確認できなかったことはありません${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: CLEAN' "レビューの範囲で確認できなかった箇所も無い${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NONE'  "レビューで確認できなかった${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NONE'  "レビューを完了できなかった。理由は時間切れ${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NONE'  "レビューを中断した${nl}VERDICT: CLEAN"
parse_case codex 'VERDICT: NONE'  "レビューを完了できなかった点はないとは言えない${nl}VERDICT: CLEAN"
# レビュー役（Claude・Gemini）の判定（review）: 整形前の元の本文の最後の空でない行（前後の空白を除く）が
# `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` そのものでなければ、指摘の重大度から推定せず NONE（表・引用・飾りの付いた行が最後でも NONE）。
# 字下げ幅 4 以上（4 空白・タブ・空白とタブの混在）のコード例は本文解析では除外するので、それが最後の空でない行なら NONE。前後1〜2個の空白だけなら従来どおり採用する。
# 必須検証の記録の使い回しでも、字下げのコード例だけでは合格にしない（explicit＝本文末尾に採用可能な判定行、も必要）。
# 実装・QA の自己申告（extract）は今までどおり重大度から NEEDS_FIX を推定し、表の後ろの判定行の扱いも変えない
parse_case review  'VERDICT: NONE'      "- [P2] 判定行の無い残件${nl}${skip_line}"
parse_case review  'VERDICT: NONE'      "- [P1] 判定行の無い重大な指摘"
parse_case review  'VERDICT: NONE'      "- [P2] 残件${nl}VERDICT: NEEDS_FIX${nl}追記の行"
parse_case review  'VERDICT: NONE'      "- [P2] 残件${nl}VERDICT: NEEDS_FIX${nl}| 検証 | 結果 |${nl}|---|---|${nl}| unit | PASS |"
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN${nl}| 検証 | 結果 |"
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN${nl}> 補足の引用"
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}**VERDICT: CLEAN**"
parse_case review  'VERDICT: NEEDS_FIX' "- [P2] 残件${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
parse_case review  'VERDICT: NEEDS_FIX' "- [P2] 残件${nl}${skip_line}${nl}VERDICT: CLEAN"
parse_case review  'VERDICT: CLEAN'     "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN"
parse_case review  'VERDICT: CLEAN'     "問題なし${nl}${skip_line}${nl}  VERDICT: CLEAN  ${nl}${nl}   ${nl}"
parse_case review  'VERDICT: NONE'      "判定行の記入例:${nl}    VERDICT: CLEAN"
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}    VERDICT: CLEAN"
parse_case review  'VERDICT: NONE'      $'問題なし\n\tVERDICT: CLEAN'
parse_case review  'VERDICT: NONE'      "書式例:${nl}${nl}    VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review  'VERDICT: NONE'  "判定行の記入例:${nl}    VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review  'VERDICT: NONE'  "書式例:${nl}${nl}    VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review  'VERDICT: CLEAN' "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN"
# VERDICT: CLEAN の後ろにレビュー用の解消宣言が付いた本文は、review でも実装・QA 用の extract でも ba77a6b と同じく VERDICT: NONE になる（Issue #116）
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN${nl}RESOLVED_PREVIOUS_FINDINGS: YES"
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN${nl}RESOLVED_PREVIOUS_BLOCKING: YES"
parse_case review  'VERDICT: NONE'      "- [P2] 残件${nl}${skip_line}${nl}VERDICT: NEEDS_FIX${nl}RESOLVED_PREVIOUS_BLOCKING: YES"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}VERDICT: CLEAN${nl}RESOLVED_PREVIOUS_FINDINGS: YES"
parse_case extract 'VERDICT: NONE'      "問題なし${nl}VERDICT: CLEAN${nl}RESOLVED_PREVIOUS_FINDINGS: YES"
parse_case extract 'VERDICT: NONE'      "問題なし${nl}VERDICT: CLEAN${nl}RESOLVED_PREVIOUS_BLOCKING: YES"
# 字下げの幅は、空白を 1 桁・タブを次の 4 の倍数の桁までとして数える（本文の入口の 1 か所）。空白とタブを混ぜても幅 4 以上ならコード例で NONE。
# 必須検証の使い回しの有無・「書式例:」の後ろでも同じ。前後 1〜3 個の空白（とタブの後ろ側）だけの判定行は今までどおり採用する
tab=$'\t'
for reuse in 0 1; do
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "問題なし${nl}${skip_line}${nl}${nl}  ${tab}VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "書式例:${nl}${nl}  ${tab}VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "書式例:${nl}${nl} ${tab}VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "書式例:${nl}${nl}   ${tab}VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "書式例:${nl}${nl}${tab} VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "書式例:${nl}${nl}    VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NONE'  "書式例:${nl}${nl}${tab}VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: CLEAN' "問題なし${nl}${skip_line}${nl} VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: CLEAN' "問題なし${nl}${skip_line}${nl}  VERDICT: CLEAN${tab}"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: CLEAN' "問題なし${nl}${skip_line}${nl}   VERDICT: CLEAN"
  LANES_REVIEW_CHECKS_REUSED=$reuse parse_case review 'VERDICT: NEEDS_FIX' "- [P2] 残件${nl}${skip_line}${nl}  VERDICT: NEEDS_FIX  "
done
# 最後の空でない行は、本文解析で採用した行そのもの（行番号で照合）。前に同じ中身の判定行があっても、最後がコード例なら NONE
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN${nl}${nl}  ${tab}VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "VERDICT: CLEAN${nl}${nl}    VERDICT: CLEAN"
# 行は \n・\r\n・\r だけで分ける（\v・\f・U+2028 で分けると、コード例の行の途中から判定行が始まったように見える）。
# 判定行の前後に付けてよいのは空白とタブだけ（ノーブレークスペース・全角空白で囲んだ行は判定行そのものではない）
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "書式例:${nl}${nl}    例"$'\v'"VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "書式例:${nl}${nl}    例"$' '"VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}"$' '"VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}"$'　'"VERDICT: CLEAN"
# 末尾の側も同じ（判定行の直後のノーブレークスペース・全角空白は許さない。本文の末尾が改行でも同じ）
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}VERDICT: CLEAN"$' '
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}VERDICT: CLEAN"$'　\n'
# 判定行の後ろの行も同じ（空白・タブ以外が残る行は空行ではない。全角空白・ノーブレークスペース・改ページだけの行が最後なら NONE）
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}VERDICT: CLEAN${nl}"$'　\n'
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}VERDICT: CLEAN${nl}"$' '
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE' "問題なし${nl}VERDICT: CLEAN${nl}"$'\f\n'
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: CLEAN' "問題なし${nl}VERDICT: CLEAN${nl}"$' \t\n\n'
parse_case review  'VERDICT: CLEAN'     "問題なし"$'\r\n'"${skip_line}"$'\r\n'"VERDICT: CLEAN"$'\r\n'
parse_case extract 'VERDICT: NEEDS_FIX' "- [P2] 判定行の無い残件${nl}${skip_line}"
parse_case extract 'VERDICT: CLEAN'     "問題なし${nl}VERDICT: CLEAN${nl}| 検証 | 結果 |"
# 却下した合格候補の保持と行番号照合（extract・review・infer の各経路）
u2028=$'\xe2\x80\xa8'; u3000=$'\xe3\x80\x80'; u00a0=$'\xc2\xa0'
parse_case extract 'VERDICT: NONE'      "VERDICT: CLEAN${u2028}${nl}単体テストに問題は見つからなかったが、結合時の修正が必要"
parse_case extract 'VERDICT: NONE'      "VERDICT: CLEAN${nl}この判定は取り消す${nl}${u2028}    VERDICT: CLEAN"
parse_case extract 'VERDICT: NONE'      "VERDICT: CLEAN${nl}この判定は取り消す${nl}VERDICT: CLEAN${u2028}"
parse_case extract 'VERDICT: NONE'      "VERDICT: NEEDS_FIX${nl}VERDICT: CLEAN${nl}${u2028}VERDICT: CLEAN"
parse_case extract 'VERDICT: CLEAN'     "VERDICT:${u2028}CLEAN${nl}VERDICT: CLEAN"
parse_case extract 'VERDICT: NEEDS_FIX' "VERDICT:${u2028}CLEAN${nl}VERDICT: NEEDS_FIX"
# 空白とタブ以外の空白類を含む合格候補は却下し、普通の合格の書き方と NEEDS_FIX の厳格検出は維持する
parse_case extract 'VERDICT: NONE'      "VERDICT: CLEAN${nl}${u3000}VERDICT: CLEAN${u3000}"
parse_case extract 'VERDICT: NONE'      "${u3000}VERDICT: CLEAN${u3000}"
parse_case extract 'VERDICT: NONE'      "VERDICT: PASS${u00a0}"
parse_case extract 'VERDICT: NONE'      "VERDICT:${u3000}CLEAN"
parse_case extract 'VERDICT: NONE'      "- ${u3000}VERDICT: CLEAN"
parse_case extract 'VERDICT: NONE'      "**${u3000}VERDICT: CLEAN${u3000}**"
parse_case extract 'VERDICT: NONE'      "\`${u00a0}VERDICT: CLEAN\`"
parse_case extract 'VERDICT: NONE'      "VERDICT: NEEDS_FIX${nl}${u3000}VERDICT: CLEAN${u3000}"
parse_case extract 'VERDICT: CLEAN'     "${u3000}VERDICT: CLEAN${u3000}${nl}VERDICT: CLEAN"
parse_case extract 'VERDICT: NEEDS_FIX' "${u3000}VERDICT: CLEAN${u3000}${nl}VERDICT: NEEDS_FIX"
parse_case extract 'VERDICT: NEEDS_FIX' "${u3000}VERDICT: NEEDS_FIX${u3000}"
parse_case extract 'VERDICT: CLEAN'     "VERDICT: CLEAN"
parse_case extract 'VERDICT: CLEAN'     "  VERDICT: PASS${tab}"
parse_case extract 'VERDICT: CLEAN'     $'確認した\r\nVERDICT: CLEAN\r\n'
parse_case extract 'VERDICT: CLEAN'     "- VERDICT: CLEAN"
parse_case extract 'VERDICT: CLEAN'     "**VERDICT: CLEAN**"
parse_case extract 'VERDICT: CLEAN'     "\`VERDICT: CLEAN\`"
parse_case review  'VERDICT: NONE'      "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN${nl}この判定は取り消す${nl}${u2028}    VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE'  "VERDICT: CLEAN${u2028}${nl}単体テストに問題は見つからなかったが、結合時の修正が必要"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: NONE'  "VERDICT: CLEAN${nl}この判定は取り消す${nl}${u2028}    VERDICT: CLEAN"
parse_case review  'VERDICT: CLEAN'     "VERDICT:${u2028}CLEAN${nl}${skip_line}${nl}VERDICT: CLEAN"
LANES_REVIEW_CHECKS_REUSED=1 parse_case review 'VERDICT: CLEAN' "${u2028}    VERDICT: CLEAN${nl}問題なし${nl}VERDICT: CLEAN"
parse_case review  'VERDICT: NEEDS_FIX' "VERDICT:${u2028}CLEAN${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
parse_case review  'VERDICT: NEEDS_FIX' "VERDICT: NEEDS_FIX${nl}${u2028}    VERDICT: CLEAN${nl}${skip_line}${nl}VERDICT: CLEAN"
parse_case review  'VERDICT: NONE'      "- [P2] 指摘${nl}${skip_line}${nl}VERDICT: NEEDS_FIX${nl}${u2028}    VERDICT: CLEAN"
parse_case review  'VERDICT: NEEDS_FIX' "${u3000}VERDICT: NEEDS_FIX${u3000}${nl}${skip_line}${nl}VERDICT: CLEAN"
parse_case infer   'VERDICT: NONE'      "VERDICT: CLEAN${u2028}${nl}単体テストに問題は見つからなかったが、結合時の修正が必要"
parse_case infer   'VERDICT: NONE'      "VERDICT: CLEAN${nl}この判定は取り消す${nl}${u2028}    VERDICT: CLEAN"
parse_case infer   'VERDICT: NONE'      "${u3000}VERDICT: CLEAN${u3000}"
parse_case infer   'VERDICT: NONE'      "VERDICT: CLEAN"
parse_case infer   'VERDICT: NEEDS_FIX' "- [P2] 指摘${nl}VERDICT: CLEAN${u2028}"
# Issue #43: 印の直後に空白が無い書き方・印の前の行内飾り（*・_・`・__）でも数え落とさず、followups にも同じ式で残す。
# 完了証明つきの codex・review（使い回し有無）・extract・件数（P0〜P3）を一括で確かめる。
make_proof() {   # <本文ファイル> <証明ファイル>
  "$LANES_PY" -I -c 'import hashlib, json, pathlib, sys
raw = pathlib.Path(sys.argv[1]).read_bytes()
pathlib.Path(sys.argv[2]).write_text(json.dumps({"completed": True, "sha256": hashlib.sha256(raw).hexdigest()}))' "$1" "$2"
}
severity_case() {   # <名前> <期待 VERDICT> <期待 P0 P1 P2 P3> <本文>
  local f="$T/sev.md" pf="$T/sev.proof.json" sev="" k r0 r1 ex cx
  print -r -- "$4" > "$f"; make_proof "$f" "$pf"
  for k in P0 P1 P2 P3; do sev+="$(lanes_count_findings "$f" $k) "; done; sev="${sev% }"
  r0="$(lanes_review_verdict "$f")"
  r1="$(LANES_REVIEW_CHECKS_REUSED=1 lanes_review_verdict "$f")"
  ex="$(lanes_extract_verdict "$f")"
  cx="$(lanes_codex_verdict "$f" "$pf")"
  if [[ "$sev" == "$3" && "$r0" == "VERDICT: $2" && "$r1" == "VERDICT: $2" && "$ex" == "VERDICT: $2" && "$cx" == "VERDICT: $2" ]]; then
    pass=$(( pass + 1 )); print -- "ok   severity($1) → $2 ($sev)"
  else
    fail=$(( fail + 1 )); print -- "FAIL severity($1) → sev='$sev' review='$r0' reused='$r1' extract='$ex' codex='$cx'（期待 $2 ($3)）"
  fi
}
followup_case() {   # <名前> <期待rc:0|1> <期待出力> <本文>
  local f="$T/fu.md" got="" rc=0
  print -r -- "$4" > "$f"
  got="$(lanes_parse_review "$f" followups)" || rc=$?
  if (( rc == $2 )) && [[ "$got" == "$3" ]]; then
    pass=$(( pass + 1 )); print -- "ok   followups($1) → rc=$rc"
  else
    fail=$(( fail + 1 )); print -- "FAIL followups($1) → rc=$rc got='${got//$'\n'/ / }'（期待 rc=$2 '${3//$'\n'/ / }'）"
  fi
}
# Issue #43 の各書き方 × 最終行 VERDICT: CLEAN → 件数が数えられ、全経路で NEEDS_FIX になる
severity_case 'issue43-全角括弧'        NEEDS_FIX '0 1 0 0' "- [P1]（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-半角括弧'        NEEDS_FIX '0 1 0 0' "- [P1](blocking) 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-太字+全角括弧'   NEEDS_FIX '0 1 0 0' "- **[P1]**（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-全角コロン'      NEEDS_FIX '0 1 0 0' "- [P1]：入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-半角コロン'      NEEDS_FIX '0 1 0 0' "- [P1]: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-ダッシュ'        NEEDS_FIX '0 1 0 0' "- [P1]—入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-文字直結'        NEEDS_FIX '0 1 0 0' "- [P1]入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-後ろ太字直結'    NEEDS_FIX '0 1 0 0' "- [P1]**太字の見出し** 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-行全体太字'      NEEDS_FIX '0 1 0 0' "- **[P1]：入力値の検証漏れ**${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-番号付きP0'      NEEDS_FIX '1 0 0 0' "1. [P0]: 権限検査の欠落${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-丸括弧番号P2'    NEEDS_FIX '0 0 1 0' "2) [P2]（ブロックする）再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue43-箇条書き無し'    NEEDS_FIX '0 1 0 0' "[P1]（重大）境界値の未検証${nl}${skip_line}${nl}VERDICT: CLEAN"
# 印の前の行内飾り（斜体 *・_、太字 __、行内コード `、複合飾り）
severity_case 'wrap-斜体アスタリスク'   NEEDS_FIX '0 1 0 0' "- *[P1]* 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-斜体アスタ直結'     NEEDS_FIX '0 1 0 0' "*[P1]*（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-斜体アンダースコア' NEEDS_FIX '0 1 0 0' "- _[P1]_（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-太字アンダースコア' NEEDS_FIX '0 1 0 0' "- __[P1]__（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-行内コード空白'     NEEDS_FIX '0 1 0 0' "- \`[P1]\` 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-行内コード直結'     NEEDS_FIX '0 1 0 0' "- \`[P1]\`: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-太字+行内コードP2'  NEEDS_FIX '0 0 1 0' "- **\`[P2]\`**（ブロックする）文言の不統一${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'wrap-太字斜体P0'         NEEDS_FIX '1 0 0 0' "- ***[P0]*** 秘密値の露出${nl}${skip_line}${nl}VERDICT: CLEAN"
# 見出しの印（#〜######）と全角括弧（［P1］・【P1】）の各書き方 × 最終行 VERDICT: CLEAN
severity_case 'heading-h1-p0'           NEEDS_FIX '1 0 0 0' "# [P0] 秘密値の露出${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-h2-p1'           NEEDS_FIX '0 1 0 0' "## [P1] 認可検査の欠落${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-h3-p1-直結'      NEEDS_FIX '0 1 0 0' "### [P1]（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-h4-太字p2'       NEEDS_FIX '0 0 1 0' "#### **[P2]**（ブロックする）再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-h6-行内コードp1' NEEDS_FIX '0 1 0 0' "###### \`[P1]\`: 境界値の未検証${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-行末のみ'        NEEDS_FIX '0 1 0 0' "### [P1]${nl}次行に本文${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'fw-bracket-空白p1'       NEEDS_FIX '0 1 0 0' "- ［P1］ 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'fw-bracket-直結p1'       NEEDS_FIX '0 1 0 0' "- ［P1］（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'fw-bracket-太字番号p0'   NEEDS_FIX '1 0 0 0' "1. **［P0］**：権限検査の欠落${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'lenticular-空白p1'       NEEDS_FIX '0 1 0 0' "- 【P1】 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'lenticular-直結p2'       NEEDS_FIX '0 0 1 0' "- 【P2】（ブロックする）一覧の並び順が戻る${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'lenticular-斜体箇条書き無し' NEEDS_FIX '0 1 0 0' "*【P1】*：境界値の未検証${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-lenticular-p1'   NEEDS_FIX '0 1 0 0' "### 【P1】 見出しと隅付き括弧の指摘${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-fw-bracket-p2'   NEEDS_FIX '0 0 1 0' "### \`［P2］\`（ブロックする）見出しと全角角括弧の指摘${nl}${skip_line}${nl}VERDICT: CLEAN"
# 完了証明つき codex で VERDICT 行が無く成功文がある場合でも、空白なしの指摘があれば CLEAN 推定せず NEEDS_FIX になる
print -r -- "変更に問題は見つからなかった${nl}- [P1]（ブロックする）例外時の後始末漏れ" > "$T/cx-succ.md"
make_proof "$T/cx-succ.md" "$T/cx-succ.proof.json"
cx_got="$(lanes_codex_verdict "$T/cx-succ.md" "$T/cx-succ.proof.json")"
if [[ "$cx_got" == 'VERDICT: NEEDS_FIX' ]]; then pass=$(( pass + 1 )); print -- "ok   codex-proof-success-override → $cx_got"
else fail=$(( fail + 1 )); print -- "FAIL codex-proof-success-override → $cx_got（期待 VERDICT: NEEDS_FIX）"; fi
# followups: [P2]（…）・[P3]（…）や行内飾り・見出し・全角括弧の本文が保存され、指摘でない見出し・----・VERDICT:・後続の P1 で塊が切れる
followup_case 'p2-全角括弧' 0 "- [P2]（ブロックする）一覧の並び順が戻る${nl}  2行目の補足" \
  "- [P2]（ブロックする）一覧の並び順が戻る${nl}  2行目の補足${nl}VERDICT: NEEDS_FIX"
followup_case 'p3-全角括弧' 0 "- [P3]（ブロックしない）変数名の表記揺れ" \
  "- [P3]（ブロックしない）変数名の表記揺れ${nl}VERDICT: CLEAN"
followup_case 'p2-p3-複合と終端' 0 "- **[P2]**（ブロックする）指摘A${nl}  補足A${nl}${nl}- \`[P3]\`：指摘B" \
  "- **[P2]**（ブロックする）指摘A${nl}  補足A${nl}## まとめ${nl}ここは入らない${nl}- \`[P3]\`：指摘B${nl}----${nl}ここも入らない${nl}VERDICT: NEEDS_FIX"
followup_case 'p2直後の空白なしp1を混ぜない' 0 "- [P2] 軽微な指摘" \
  "- [P2] 軽微な指摘${nl}- [P1]（ブロックする）重大な指摘${nl}VERDICT: NEEDS_FIX"
followup_case '見出し指摘で新塊を開始し非指摘見出しで終了' 0 \
  "### [P2]（ブロックする）一覧の並び順が戻る${nl}再現手順の説明${nl}- 補足の箇条書き${nl}${nl}### 【P3】（ブロックしない）変数名の表記揺れ${nl}軽微な補足" \
  "### [P2]（ブロックする）一覧の並び順が戻る${nl}再現手順の説明${nl}- 補足の箇条書き${nl}### 【P3】（ブロックしない）変数名の表記揺れ${nl}軽微な補足${nl}## まとめ${nl}ここは入らない${nl}VERDICT: NEEDS_FIX"
followup_case '全角括弧と見出しの連続塊' 0 \
  "- ［P2］（ブロックする）指摘A${nl}  補足A${nl}${nl}#### **[P2]** 指摘B${nl}  補足B${nl}${nl}- 【P3】：指摘C" \
  "- ［P2］（ブロックする）指摘A${nl}  補足A${nl}#### **[P2]** 指摘B${nl}  補足B${nl}- 【P3】：指摘C${nl}----${nl}ここは入らない${nl}VERDICT: NEEDS_FIX"
followup_case '見出しP2直後の見出しP1を混ぜない' 0 \
  "### [P2] 軽微な指摘${nl}P2の本文" \
  "### [P2] 軽微な指摘${nl}P2の本文${nl}### [P1] 重大な指摘${nl}P1の本文${nl}VERDICT: NEEDS_FIX"
# 対照: 指摘なし・行頭に印の無い解消確認のみ・従来の半角空白／全角空白／行末・非対応の混在括弧・コード例や引用や表の中は変わらない
severity_case '対照-指摘なし'           CLEAN     '0 0 0 0' "問題なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-解消確認行のみ'     CLEAN     '0 0 0 0' "前回 P1「入力値の検証」: 解消済み（src/form.ts:20 で確認）${nl}- 前回 [P2]（ブロックする）並び順: 解消済み${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-独立行の重い指摘解消宣言' CLEAN '0 0 0 0' "前回 P1「入力値の検証」: 解消済み${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-独立行の重い指摘解消宣言とP2' NEEDS_FIX '0 0 1 0' "- [P2] 今回の軽微な指摘${nl}RESOLVED_PREVIOUS_BLOCKING: YES${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
severity_case '対照-従来の半角空白'     NEEDS_FIX '0 1 0 0' "- [P1] 従来の指摘${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-従来の全角空白'     NEEDS_FIX '0 0 1 0' "- [P2]${u3000}従来の全角空白の指摘${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-従来の行末'         NEEDS_FIX '0 1 0 0' "- [P1]${nl}  次行に本文${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'p3-全角括弧は件数1でCLEAN' CLEAN     '0 0 0 1' "- [P3]（ブロックしない）軽微な文言${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'heading-lenticular-p3は件数1でCLEAN' CLEAN '0 0 0 1' "### 【P3】（ブロックしない）軽微な文言${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-従来のP3のみはCLEAN'  CLEAN     '0 0 0 1' "- [P3] 従来の軽微な文言${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-非対応の混在括弧'   CLEAN     '0 0 0 0' "- ［P1】 左右非対応の括弧${nl}- [P1］ 半角と全角の混在${nl}- 【P2] 隅付きと半角の混在${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-コード引用表は除外' CLEAN     '0 0 0 0' "${fence}${nl}- [P1]（コード内）${nl}${fence}${nl}    - [P1]（4空白字下げ）${nl}> - [P1]（引用）${nl}| - \`[P1]\`（表） | 値 |${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case '対照-解消確認のみは保存なし' 1 '' \
  "前回 P2「並び順」: 解消済み${nl}VERDICT: CLEAN"
followup_case '対照-従来の半角全角行末' 0 "- [P2] 半角空白の指摘${nl}  補足1${nl}${nl}- [P3]${u3000}全角空白の指摘${nl}${nl}- [P2]${nl}  次行の指摘" \
  "- [P2] 半角空白の指摘${nl}  補足1${nl}- [P3]${u3000}全角空白の指摘${nl}- [P2]${nl}  次行の指摘${nl}VERDICT: NEEDS_FIX"
# Issue #47: 角括弧なしの重大度表記（直後がコロン :・： か太字の閉じ **・__）でも数え落とさず、followups にも同じ式で残す。
severity_case 'issue47-太字+半角コロン'     NEEDS_FIX '0 1 0 0' "- **P1**: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字+全角コロン'     NEEDS_FIX '0 1 0 0' "- **P1**：入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字内半角コロン'    NEEDS_FIX '0 1 0 0' "- **P1:** 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字内全角コロン'    NEEDS_FIX '0 1 0 0' "- **P1：** 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字+空白'           NEEDS_FIX '0 1 0 0' "- **P1** 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字+全角丸括弧'     NEEDS_FIX '0 1 0 0' "- **P1**（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字+ダッシュ'       NEEDS_FIX '0 1 0 0' "- **P1**—入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字文字直結'        NEEDS_FIX '0 1 0 0' "- **P1**入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字行末のみ'        NEEDS_FIX '0 1 0 0' "- **P1**${nl}  次行に本文${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-行全体太字コロン'    NEEDS_FIX '0 1 0 0' "- **P1: 入力値の検証漏れ**${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-半角コロン'          NEEDS_FIX '0 1 0 0' "- P1: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-全角コロン'          NEEDS_FIX '0 1 0 0' "- P1：入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-半角コロン直結P2'    NEEDS_FIX '0 0 1 0' "- P2:（ブロックする）一覧の並び順が戻る${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-番号付き太字P0'      NEEDS_FIX '1 0 0 0' "1. **P0**: 権限検査の欠落${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-丸括弧番号P2'        NEEDS_FIX '0 0 1 0' "2) P2: 再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-箇条書き無しコロン'  NEEDS_FIX '0 1 0 0' "P1: 境界値の未検証${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-箇条書き無し太字'    NEEDS_FIX '0 1 0 0' "**P1** 境界値の未検証${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-斜体アスタ+コロン'   NEEDS_FIX '0 1 0 0' "- *P1*: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-斜体アンダ+コロン'   NEEDS_FIX '0 1 0 0' "- _P1_: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字アンダ+括弧'     NEEDS_FIX '0 1 0 0' "- __P1__（ブロックする）入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字アンダ+コロン'   NEEDS_FIX '0 1 0 0' "- __P1__: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-行内コード+コロン'   NEEDS_FIX '0 1 0 0' "- \`P1\`: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字+行内コードP2'   NEEDS_FIX '0 0 1 0' "- **\`P2\`**（ブロックする）文言の不統一${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-太字斜体P0'          NEEDS_FIX '1 0 0 0' "- ***P0*** 秘密値の露出${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-heading-h2-コロンp1' NEEDS_FIX '0 1 0 0' "## P1: 認可検査の欠落${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-heading-h3-太字p0'   NEEDS_FIX '1 0 0 0' "### **P0** 秘密値の露出${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-heading-太字行末のみ' NEEDS_FIX '0 1 0 0' "### **P1**${nl}次行に本文${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-p3のみは件数1でCLEAN' CLEAN    '0 0 0 1' "- **P3**（ブロックしない）軽微な文言${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue47-heading-p3は件数1でCLEAN' CLEAN '0 0 0 1' "### P3: 軽微な文言${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-散文の説明行は非該当'   CLEAN     '0 0 0 0' "P1 の件数は 0 件${nl}P0〜P3 の決まりに従い確認した${nl}P1**ゼロ**を確認した${nl}P2__ゼロ__を確認した${nl}- P0 / P1: なし${nl}- **P0 / P1**: なし${nl}- \`P1\` は該当なし${nl}*P2* は該当なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-英数字識別子は非該当'   CLEAN     '0 0 0 0' "- P10: パーセンタイルの集計を確認${nl}- P256: 署名の検証は適切${nl}- \`P256\`: 鍵の検証を確認${nl}- **P2P**: 通信は使わない${nl}- \`P1_TOKEN\`: 環境変数から読まない${nl}- \`P1__internal\`: 内部変数${nl}- p1: 小文字は対象外${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-角括弧なし解消確認行'   CLEAN     '0 0 0 0' "前回 **P1**「入力値の検証」: 解消済み${nl}- 前回 P2: 解消済み${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-非対応混在括弧+コロン'  CLEAN     '0 0 0 0' "- ［P1】: 左右非対応の括弧${nl}- [P1］: 半角と全角の混在${nl}- 【P2]: 隅付きと半角の混在${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case 'issue47-太字とコロンのP2P3' 0 "- **P2**（ブロックする）一覧の並び順が戻る${nl}  2行目の補足${nl}${nl}- P3: 変数名の表記揺れ" \
  "- **P2**（ブロックする）一覧の並び順が戻る${nl}  2行目の補足${nl}## まとめ${nl}ここは入らない${nl}- P3: 変数名の表記揺れ${nl}----${nl}ここも入らない${nl}VERDICT: NEEDS_FIX"
followup_case 'issue47-P2直後の角括弧なしP1を混ぜない' 0 "- [P2] 軽微な指摘" \
  "- [P2] 軽微な指摘${nl}- **P1**: 重大な指摘${nl}VERDICT: NEEDS_FIX"
followup_case 'issue47-角括弧なし見出しP2と後続見出しP1' 0 \
  "### P2: 一覧の並び順が戻る${nl}P2の本文${nl}${nl}### **P3**（ブロックしない）変数名の表記揺れ${nl}軽微な補足" \
  "### P2: 一覧の並び順が戻る${nl}P2の本文${nl}### **P3**（ブロックしない）変数名の表記揺れ${nl}軽微な補足${nl}### P1: 重大な指摘${nl}P1の本文${nl}## まとめ${nl}ここは入らない${nl}VERDICT: NEEDS_FIX"
# 行内コードは中身がちょうど重大度の形のときだけ数え、型名・識別子・未閉鎖・空コードや先頭 __ 識別子は数えない（followups も同じ）
severity_case '対照-行内コード型名P2ポインタ' CLEAN   '0 0 0 0' "- \`P2*\`: 既存の型${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-行内コード接頭アンダP1'   CLEAN   '0 0 0 0' "- \`_P1\`: 確認済み${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-太字アンダ識別子P2'       CLEAN   '0 0 0 0' "- __P2__internal: 内部変数${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-行内コードと強調の境界'   CLEAN   '0 0 0 0' "- \`[P2]*\`: 配列型${nl}- \`_[P1]\`: 変数${nl}- \`**P1**\`: 表記例${nl}- \`foo\` \`P1\`: 2つ目${nl}- \`P1\` \`foo\`: 散文${nl}- \`P1: 閉じ無し${nl}- \`[P2] 閉じ無し${nl}- \`\`: 空コード${nl}- \`\`P2: 空の直後${nl}- P2*: 開き強調なし${nl}- \`P1\`*: 開き強調なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '行内コード括弧P2単体'          NEEDS_FIX '0 0 1 0' "- \`[P2]\` 再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '行内コード全角括弧P2'          NEEDS_FIX '0 0 1 0' "- \`【P2】\`: 再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '行内コード2連先頭P1コロン'     NEEDS_FIX '0 1 0 0' "- \`P1\`: \`foo\` の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '行内コード2連先頭括弧P2'       NEEDS_FIX '0 0 1 0' "- \`[P2]\` \`foo\` の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case '対照-行内コード型名P2は保存なし' 1 '' \
  "- \`P2*\`: 既存の型${nl}VERDICT: NEEDS_FIX"
followup_case '対照-太字アンダ識別子P2は保存なし' 1 '' \
  "- __P2__internal: 内部変数${nl}VERDICT: NEEDS_FIX"
followup_case '対照-行内コード境界は保存なし' 1 '' \
  "- \`[P2]*\`: 配列型${nl}- \`[P2] 閉じ無し${nl}- \`\`P2: 空の直後${nl}- P2*: 開き強調なし${nl}VERDICT: NEEDS_FIX"
followup_case '行内コード重大度のP2保存' 0 "- \`P2\`: 指摘A${nl}${nl}- **\`P2\`**（ブロックする）指摘B${nl}${nl}- \`[P2]\` 指摘C" \
  "- \`P2\`: 指摘A${nl}- **\`P2\`**（ブロックする）指摘B${nl}- \`[P2]\` 指摘C${nl}- \`P1\`: 重大な指摘${nl}VERDICT: NEEDS_FIX"
# 行内コードは開きと同じ長さのバッククォートの並びで閉じたときだけ（中身の前後の空白 1 つずつは外す）。長さが違う・中身に ` が混ざるものは数えない
severity_case '行内コード二重括弧P1'         NEEDS_FIX '0 1 0 0' "- \`\`[P1]\`\` Handle errors${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '行内コード二重P1コロン'       NEEDS_FIX '0 1 0 0' "- \`\`P1\`\`: Handle errors${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '行内コード三重と前後空白P1'   NEEDS_FIX '0 2 0 0' "- \`\`\`P1\`\`\`: 三重の区切り${nl}- \`\` P1 \`\`: 前後に空白1つ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-行内コード途中の二重区切り' CLEAN '0 0 0 0' "- \`[P2]\`\`field\`: 説明${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-行内コード区切りの長さ違い' CLEAN '0 0 0 0' "- \`P1\`\`: 閉じが長い${nl}- \`\`P1\`: 閉じが短い${nl}- \`  P1  \`: 前後に空白2つ${nl}- \` P1\`: 片側だけ空白${nl}- \`\` \`P2\` \`\`: 例示${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case '対照-行内コード途中の二重区切りは保存なし' 1 '' \
  "- \`[P2]\`\`field\`: 説明${nl}VERDICT: NEEDS_FIX"
followup_case '行内コード二重区切りのP2保存とP1で終了' 0 "- \`\`[P2]\`\` 指摘A" \
  "- \`\`[P2]\`\` 指摘A${nl}- \`\`P1\`\`: Handle errors${nl}VERDICT: NEEDS_FIX"
# __ の識別子として外すのは、閉じ強調が _ だけでできていて（__・___）直後に英数字が続くときだけ（閉じ強調に * が入る形は数える。Issue #71）
severity_case '太字アンダ+斜体閉じP1'        NEEDS_FIX '0 1 0 0' "- *__P1__*Handle errors${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '太字アンダ閉じ直後斜体P1'     NEEDS_FIX '0 1 0 0' "- __P1__*Handle errors*${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue71-太字アンダ閉じ+斜体アンダ見出しP1' NEEDS_FIX '0 1 0 0' "- __P1__*__Handle errors__*${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue71-斜体太字アンダ閉じ+アンダ見出しP1' NEEDS_FIX '0 1 0 0' "- *__P1__*__Handle errors__${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue71-アンダ内斜体閉じ直結P1' NEEDS_FIX '0 1 0 0' "- __*P1*__Handle errors${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'P2の後の太字アンダ+斜体閉じP1' NEEDS_FIX '0 1 1 0' "- [P2] 先の指摘${nl}- *__P1__*Handle errors${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'P2の後の太字アンダ閉じ直後斜体P1' NEEDS_FIX '0 1 1 0' "- [P2] 先の指摘${nl}- __P1__*Handle errors*${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue71-P2の後の太字アンダ+斜体アンダ見出しP1' NEEDS_FIX '0 1 1 0' "- [P2] 先の指摘${nl}- __P1__*__Handle errors__*${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue71-P2の後の斜体太字アンダ+アンダ見出しP1' NEEDS_FIX '0 1 1 0' "- [P2] 先の指摘${nl}- *__P1__*__Handle errors__${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '太字斜体アンダの境界P1'       NEEDS_FIX '0 2 0 0' "- ___P1___ 太字斜体${nl}- __P1__${nl}次行に本文${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-太字アンダ識別子の続き' CLEAN   '0 0 0 0' "- ___P1___internal${nl}- *__P1__internal*${nl}- __P2__internal *bold*${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case 'P2直後の太字アンダ+斜体閉じP1を混ぜない' 0 "- [P2] 先の指摘" \
  "- [P2] 先の指摘${nl}- *__P1__*Handle errors${nl}VERDICT: NEEDS_FIX"
followup_case 'P2直後の太字アンダ閉じ直後斜体P1を混ぜない' 0 "- [P2] 先の指摘" \
  "- [P2] 先の指摘${nl}- __P1__*Handle errors*${nl}VERDICT: NEEDS_FIX"
followup_case 'issue71-P2直後の太字アンダ+斜体アンダ見出しP1を混ぜない' 0 "- [P2] 先の指摘" \
  "- [P2] 先の指摘${nl}- __P1__*__Handle errors__*${nl}  P1の補足${nl}VERDICT: NEEDS_FIX"
followup_case 'issue71-P2直後の斜体太字アンダ+アンダ見出しP1を混ぜない' 0 "- [P2] 先の指摘" \
  "- [P2] 先の指摘${nl}- *__P1__*__Handle errors__${nl}  P1の補足${nl}VERDICT: NEEDS_FIX"
followup_case 'issue71-太字アンダ+斜体アンダ見出しP2の保存' 0 "- __P2__*__Sort order__*${nl}  2行目の補足" \
  "- __P2__*__Sort order__*${nl}  2行目の補足${nl}- __P1__*__Handle errors__*${nl}VERDICT: NEEDS_FIX"
# Issue #72: 角括弧内の番号付き重大度（[P3-1]・［P1-2］・【P2-1】 など、- の後に半角数字）を数え、followups の塊も始める
severity_case 'issue72-半角番号P3太字'       CLEAN     '0 0 0 1' "- [P3-1] **軽微な指摘**${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-半角番号P3連番4件'    CLEAN     '0 0 0 4' "- [P3-1] 指摘1${nl}- [P3-2] 指摘2${nl}- [P3-3] 指摘3${nl}- [P3-4] 指摘4${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-半角番号P1コロン'     NEEDS_FIX '0 1 0 0' "- [P1-2]: 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-全角角括弧番号P1'     NEEDS_FIX '0 1 0 0' "- ［P1-2］ 入力値の検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-隅付き括弧番号P2'     NEEDS_FIX '0 0 1 0' "- 【P2-1】 再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-2桁番号P2'            NEEDS_FIX '0 0 1 0' "- [P2-10]（ブロックする）再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-太字と番号リストP0'   NEEDS_FIX '1 0 0 0' "1. **[P0-01]** 権限検査の欠落${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-見出し番号P1'         NEEDS_FIX '0 1 0 0' "### [P1-3] 見出しの番号付き指摘${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-行内コード番号P2P1'   NEEDS_FIX '0 1 1 0' "- \`[P2-1]\`: 行内コードの指摘${nl}- \`\`［P1-2］\`\` 二重区切りの指摘${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-issue72-対象外の番号形'  CLEAN     '0 0 0 0' "- [P10] 2桁重大度${nl}- [P256] 鍵長${nl}- [P4-1] 範囲外重大度${nl}- [P1-x] 英字枝番${nl}- [P1-] 数字欠落${nl}- [P1-1a] 数字と英字${nl}- [P1-1-2] 二段番号${nl}- [P1_TOKEN] トークン名${nl}- [P1_1] アンダースコア区切り${nl}- [P1.1] ドット区切り${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-issue72-全角混在角括弧外' CLEAN    '0 0 0 0' "- ［P1-２］ 全角数字${nl}- ［P1ー2］ 長音${nl}- ［P1−2］ 全角マイナス${nl}- ［P1-2】 左右非対応${nl}- [P1-2］ 半角全角混在${nl}- 【P2-1] 隅付き半角混在${nl}- P1-2: 角括弧なし番号${nl}- **P2-1**: 太字角括弧なし番号${nl}- \`[P2-1]*\`: 型名${nl}- \`[P1-2] 閉じ無し${nl}- 前回 [P2-1] 並び順: 解消済み${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case 'issue72-番号付きP3単体の保存' 0 "- [P3-1] **軽微な指摘**${nl}  2行目の補足" \
  "- [P3-1] **軽微な指摘**${nl}  2行目の補足${nl}VERDICT: CLEAN"
followup_case 'issue72-番号付きP2P3の保存と番号付きP1での終端' 0 \
  "- 【P2-1】 再試行の上限なし${nl}  補足A${nl}${nl}### ［P3-2］ 表記揺れ${nl}  補足B" \
  "- 【P2-1】 再試行の上限なし${nl}  補足A${nl}### ［P3-2］ 表記揺れ${nl}  補足B${nl}- [P1-2]: 重大な指摘${nl}  P1の補足${nl}## まとめ${nl}ここは入らない${nl}VERDICT: NEEDS_FIX"
followup_case '対照-issue72-対象外の番号形は保存なし' 1 '' \
  "- [P20] 2桁重大度${nl}- [P2-x] 英字枝番${nl}- [P2_TOKEN] トークン名${nl}- P2-1: 角括弧なし番号${nl}VERDICT: NEEDS_FIX"
# Issue #72 追加分: 角括弧の中で重大度（および任意の -数字）の直後に区切り（・ : ： 空白 （）と説明が続く形も数え、followups の塊も始める
severity_case 'issue72-太字中黒P2ブロックする'   NEEDS_FIX '0 0 1 0' "- **[P2・ブロックする]** 一覧の並び順が保存されない${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-太字中黒P3ブロックしない' CLEAN     '0 0 0 1' "- **[P3・ブロックしない]** 変数名の表記揺れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-中黒P2が3件とP3が1件'     NEEDS_FIX '0 0 3 1' "- **[P2・ブロックする]** 指摘1${nl}- **[P2・ブロックする]** 指摘2${nl}- **[P2・ブロックする]** 指摘3${nl}- **[P3・ブロックしない]** 指摘4${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-半角コロン説明P1'         NEEDS_FIX '0 1 0 0' "- [P1: 認証] トークンの検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-全角コロン説明P1'         NEEDS_FIX '0 1 0 0' "- ［P1：認証］ トークンの検証漏れ${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-隅付き丸括弧説明P2'       NEEDS_FIX '0 0 1 0' "- 【P2（性能）】 再試行の上限なし${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-半角全角空白説明P0P2'     NEEDS_FIX '1 0 1 0' "1. [P0 秘密] 鍵の露出${nl}2. ［P2${u3000}ブロックする］ 並び順${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-番号と区切り説明の複合'   NEEDS_FIX '0 1 1 1' "- **[P2-1・ブロックする]** 並び順${nl}- [P1-2: 認証] 認可漏れ${nl}- 【P3-10（ブロックしない）】 文言${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case 'issue72-見出し行内コード配列添字' NEEDS_FIX '0 1 1 1' "### 【P1: args[0] の未検証】 見出しの指摘${nl}- \`[P2・ブロックする]\`: 行内コードの指摘${nl}- \`\` [P3: 軽微] \`\` 二重コード前後空白${nl}${skip_line}${nl}VERDICT: CLEAN"
severity_case '対照-issue72-識別子と区切り後空と対象外区切り' CLEAN '0 0 0 0' "- [P10] 2桁重大度${nl}- [P1-x] 英字枝番${nl}- [P1_TOKEN] トークン名${nl}- [P1・] 中黒後空${nl}- [P1・ ] 中黒後空白のみ${nl}- [P1:] 半角コロン後空${nl}- [P1：] 全角コロン後空${nl}- [P1: ] コロン後空白のみ${nl}- [P1 ] 半角空白のみ${nl}- [P1${u3000}] 全角空白のみ${nl}- [P1（] 開き丸括弧のみ${nl}- [P1-1・] 番号と中黒後空${nl}- [P2(blocking)] 半角丸括弧直結${nl}- [P2/性能] スラッシュ直結${nl}- [P2—性能] ダッシュ直結${nl}- [P1: \`foo\`] 角括弧内コード${nl}- \`[P2 \` と \`foo]\`: 2つの行内コード${nl}- \`[P2・ブロックする]*\`: 型名相当${nl}- ［P1・説明】 左右非対応${nl}- [P1: 説明］ 左右非対応${nl}- 【P2（性能）] 左右非対応${nl}- 前回 [P2・ブロックする] 並び順: 解消済み${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case 'issue72-中黒P2P3の保存' 0 \
  "- **[P2・ブロックする]** 一覧の並び順${nl}  補足1${nl}${nl}- **[P3・ブロックしない]** 表記揺れ" \
  "- **[P2・ブロックする]** 一覧の並び順${nl}  補足1${nl}- **[P3・ブロックしない]** 表記揺れ${nl}VERDICT: NEEDS_FIX"
followup_case 'issue72-丸括弧P2保存とコロンP1終端' 0 \
  "- 【P2（性能）】 再試行の上限なし${nl}  補足A${nl}${nl}- **[P2-1・ブロックする]** 番号と説明" \
  "- 【P2（性能）】 再試行の上限なし${nl}  補足A${nl}- **[P2-1・ブロックする]** 番号と説明${nl}- [P1: 認証] 重大な指摘${nl}  P1の補足${nl}## まとめ${nl}ここは入らない${nl}VERDICT: NEEDS_FIX"
followup_case '対照-issue72-区切り後空と対象外区切りは保存なし' 1 '' \
  "- [P20] 2桁重大度${nl}- [P2-x] 英字枝番${nl}- [P2_TOKEN] トークン名${nl}- [P2・] 中黒後空${nl}- [P2: ] コロン後空白のみ${nl}- [P2 ] 空白のみ${nl}- [P2（] 開き丸括弧のみ${nl}- [P2(blocking)] 半角丸括弧直結${nl}VERDICT: NEEDS_FIX"
# Issue #93: followups の出力は元の行（字下げ・入れ子・コードの囲み・塊内の空行・引用・表）を保ち、判定と件数は変えない
issue93_body="- [P2] **境界の値で取り違える**
  - **場所:**
    - \`src/render.ts:77-92\`
    - \`src/render.ts:123-125\`
  - **影響:**
    - 古い値が残る。
  - **直し方:**
    1. 数え方をそろえる。
    \`\`\`ts
    const n = count(html)
    \`\`\`

- [P3] **README の書き足し**
  - **場所:** \`README.md:42\`

VERDICT: NEEDS_FIX"
issue93_want="- [P2] **境界の値で取り違える**
  - **場所:**
    - \`src/render.ts:77-92\`
    - \`src/render.ts:123-125\`
  - **影響:**
    - 古い値が残る。
  - **直し方:**
    1. 数え方をそろえる。
    \`\`\`ts
    const n = count(html)
    \`\`\`

- [P3] **README の書き足し**
  - **場所:** \`README.md:42\`"
followup_case 'issue93-入れ子とコード囲みと空行保持' 0 "$issue93_want" "$issue93_body"
followup_case 'issue93-塊内の空行と末尾空白行除去' 0 \
  "- [P2] 塊の中に空行がある指摘${nl}  1段目の説明${nl}${nl}    \`\`\`ts${nl}    const a = 1${nl}${nl}    const b = 2${nl}    \`\`\`" \
  "- [P2] 塊の中に空行がある指摘${nl}  1段目の説明${nl}${nl}    \`\`\`ts${nl}    const a = 1${nl}${nl}    const b = 2${nl}    \`\`\`${nl}   ${nl}${tab}${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-2字下げの指摘は塊全体を左寄せ' 0 \
  "- [P2] **2字下げの指摘**${nl}  - **場所:**${nl}    - \`src/a.ts:10\`${nl}${nl}    \`\`\`ts${nl}    const x = 1${nl}    \`\`\`${nl}浅い補足${nl}無字下げ補足" \
  "  - [P2] **2字下げの指摘**  ${nl}    - **場所:**${nl}      - \`src/a.ts:10\`${nl}${nl}      \`\`\`ts${nl}      const x = 1${nl}      \`\`\`${nl} 浅い補足${nl}無字下げ補足${nl}   ${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-タブ字下げと全角空白先頭とCRLF' 0 \
  "- [P2] タブ字下げを含む2字下げ指摘${nl}  const a = 1${nl}      const b = 2${nl}  echo ok${nl}${nl}- [P3] 全角空白先頭の指摘${nl}    4空白の子" \
  $'  - [P2] タブ字下げを含む2字下げ指摘\r\n\tconst a = 1\r\n\t\tconst b = 2\r\n  \techo ok\r\n\r\n'"${u3000}- [P3] 全角空白先頭の指摘"$'\r\n    4空白の子\r\nVERDICT: NEEDS_FIX\r\n'
issue93_embedded="- [P3] コード例と囲みを含む軽微な指摘
  - 囲みの中の擬似指摘と判定行:
    \`\`\`md
    - [P1] 囲みの中の例
    VERDICT: NEEDS_FIX
    \`\`\`
  - 4空白字下げのコード例:

    - [P1] 字下げしたコード例
    VERDICT: NEEDS_FIX
  - 引用と表:
    > - [P1] 引用の中
    | 項目 | 値 |
    | - [P1] | VERDICT: NEEDS_FIX |

## 検証結果
${skip_line}
VERDICT: CLEAN"
issue93_embedded_want="- [P3] コード例と囲みを含む軽微な指摘
  - 囲みの中の擬似指摘と判定行:
    \`\`\`md
    - [P1] 囲みの中の例
    VERDICT: NEEDS_FIX
    \`\`\`
  - 4空白字下げのコード例:

    - [P1] 字下げしたコード例
    VERDICT: NEEDS_FIX
  - 引用と表:
    > - [P1] 引用の中
    | 項目 | 値 |
    | - [P1] | VERDICT: NEEDS_FIX |"
followup_case 'issue93-囲みと4字下げ内のP1とVERDICTは本文に写る' 0 "$issue93_embedded_want" "$issue93_embedded"
severity_case 'issue93-囲みと4字下げ内のP1とVERDICTは判定不変' CLEAN '0 0 0 1' "$issue93_embedded"
followup_case 'issue93-終端の後ろの囲みと字下げは入らない' 0 \
  "- [P2] 最初の指摘${nl}    - 4空白の子A${nl}${nl}- [P3] 2つ目の指摘${nl}    - 4空白の子B" \
  "- [P2] 最初の指摘${nl}    - 4空白の子A${nl}- [P1] 重大な指摘${nl}    - P1の4空白の子${nl}    \`\`\`${nl}    p1_code()${nl}    \`\`\`${nl}## まとめ${nl}    まとめの4空白${nl}- [P3] 2つ目の指摘${nl}    - 4空白の子B${nl}----${nl}    区切り後の4空白${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-空白とタブ混在の兄弟項目が同じ幅にそろう' 0 \
  "- [P2] 2字下げの指摘${nl}  - 空白4個${nl}  - 空白2とタブ${nl}  - 空白1とタブ${nl}  - タブ1個${nl}      - 空白8個${nl}      - 空白4とタブ${nl}      - タブ2個${nl}${nl}- [P3] 字下げなしの指摘${nl}${tab}- タブのまま${nl}    - 空白4個のまま" \
  "  - [P2] 2字下げの指摘${nl}    - 空白4個${nl}  ${tab}- 空白2とタブ${nl} ${tab}- 空白1とタブ${nl}${tab}- タブ1個${nl}        - 空白8個${nl}    ${tab}- 空白4とタブ${nl}${tab}${tab}- タブ2個${nl}- [P3] 字下げなしの指摘${nl}${tab}- タブのまま${nl}    - 空白4個のまま${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-閉じた囲み内の4字下げフェンス例に余計な行を足さない' 0 \
  "- [P2] フェンス例を含む指摘${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}\`\`\`" \
  "- [P2] フェンス例を含む指摘${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}\`\`\`"
followup_case 'issue93-HTMLコメント内の囲み記号に余計な行を足さない' 0 \
  "- [P2] HTMLコメントを含む指摘${nl}<!--${nl}\`\`\`${nl}-->" \
  "- [P2] HTMLコメントを含む指摘${nl}<!--${nl}\`\`\`${nl}-->"
followup_case 'issue93-閉じないコード囲みも閉じ行を補わず元の行を写す' 0 \
  "- [P2] 途中で切れた2字下げ指摘${nl}  ~~~~sh${nl}  echo hi" \
  "  - [P2] 途中で切れた2字下げ指摘${nl}    ~~~~sh${nl}    echo hi${nl}   ${nl}${tab}"
followup_case 'issue93-2字下げ指摘のMakefileコード例で先頭タブを保つ' 0 \
  "- [P2] Makefile の例${nl}\`\`\`makefile${nl}all:${nl}${tab}@echo ok${nl}  @echo one${nl}  @echo zero${nl} ${tab}@echo three${nl}\`\`\`" \
  "  - [P2] Makefile の例${nl}  \`\`\`makefile${nl}  all:${nl}  ${tab}@echo ok${nl} ${tab}@echo one${nl}${tab}@echo zero${nl}   ${tab}@echo three${nl}  \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-入れ子フェンス内のタブ保持と囲み記号行の幅合わせ' 0 \
  "- [P2] 入れ子フェンスと囲み外の混在${nl}  \`\`\`\`md${nl}  ${tab}\`\`\`makefile${nl}  all:${nl}  ${tab}@echo nested${nl}  ${tab}\`\`\`${nl}  \`\`\`\`${nl}  - 外の項目" \
  "  - [P2] 入れ子フェンスと囲み外の混在${nl}${tab}\`\`\`\`md${nl}    ${tab}\`\`\`makefile${nl}    all:${nl}    ${tab}@echo nested${nl}    ${tab}\`\`\`${nl}    \`\`\`\`${nl}  ${tab}- 外の項目${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-入れ子Python囲みの外側タブと空白の幅合わせ' 0 \
  "- [P2] Python の例${nl}  \`\`\`python${nl}  x = 1${nl}  x += 1${nl}  \`\`\`" \
  "  - [P2] Python の例${nl}    \`\`\`python${nl}    x = 1${nl}  ${tab}x += 1${nl}    \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-囲み内の開き幅をまたぐ先頭タブの分離' 0 \
  "- [P2] 開き幅2をまたぐタブ（drop2）${nl}\`\`\`py${nl}  x = 1${nl}  ${tab}y = 2${nl}\`\`\`${nl}${nl}- [P3] 開き幅2をまたぐタブ（drop1）${nl} \`\`\`py${nl}   x = 1${nl} \`\`\`" \
  "  - [P2] 開き幅2をまたぐタブ（drop2）${nl}  \`\`\`py${nl}${tab}x = 1${nl}${tab}${tab}y = 2${nl}  \`\`\`${nl} - [P3] 開き幅2をまたぐタブ（drop1）${nl}  \`\`\`py${nl}${tab}x = 1${nl}  \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue93-浅い開きと複数囲みの境界' 0 \
  "- [P2] 浅い開きと複数囲みの境界${nl}\`\`\`py${nl}  z = 0${nl}\`\`\`${nl}\`\`\`py${nl}  a = 1${nl}   b = 2${nl}\`\`\`${nl}   \`\`\`py${nl} c = 3${nl}d = 4${nl}${nl}   ${tab}e = 5${nl}   \`\`\`" \
  "   - [P2] 浅い開きと複数囲みの境界${nl}\`\`\`py${nl}  z = 0${nl}\`\`\`${nl} \`\`\`py${nl}   a = 1${nl}${tab}b = 2${nl} \`\`\`${nl}      \`\`\`py${nl}    c = 3${nl}  d = 4${nl}${nl}      ${tab}e = 5${nl}      \`\`\`${nl}VERDICT: NEEDS_FIX"
# Issue #95 (1): 字下げされた箇条書き指摘と囲み外の箇条書き行で、記号直後のタブを元の本文の桁幅の空白にしてから左へ寄せる（drop=0・囲み内・項目本文+4以上の字下げコードは不変）
followup_case 'issue95-1-1字下げ箇条書き記号直後タブとPython囲み' 0 \
  "-  [P2] 例${nl}    \`\`\`python${nl}    x = 1${nl}   x += 1${nl}    \`\`\`" \
  " -${tab}[P2] 例${nl}     \`\`\`python${nl}     x = 1${nl}${tab}x += 1${nl}     \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-1-子項目と番号付き記号直後タブと対照の囲み内・drop0' 0 \
  "-  [P2] 親の指摘${nl}  -    子のハイフン${nl}  *    子のアスタ${nl}  +    子のプラス${nl}  10.  子の番号ドット${nl}  2)   子の番号括弧${nl}    \`\`\`sh${nl}    -${tab}in_fence_tab${nl}    \`\`\`${nl}${nl}-${tab}[P3] drop0はそのまま${nl}  -${tab}drop0の子もそのまま" \
  " -${tab}[P2] 親の指摘  ${nl}   -${tab}子のハイフン${nl}   *${tab}子のアスタ${nl}   +${tab}子のプラス${nl}   10.${tab}子の番号ドット${nl}   2)${tab}子の番号括弧${nl}     \`\`\`sh${nl}     -${tab}in_fence_tab${nl}     \`\`\`${nl}-${tab}[P3] drop0はそのまま${nl}  -${tab}drop0の子もそのまま${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-1-囲みを使わない字下げコードのタブ保持と対照の子項目タブ展開' 0 \
  "- [P2] 差分の例${nl}  -    子の項目は空白に直る${nl}${nl}        -${tab}old${nl}        +${tab}new" \
  " - [P2] 差分の例${nl}   -${tab}子の項目は空白に直る${nl}${nl}         -${tab}old${nl}         +${tab}new${nl}VERDICT: NEEDS_FIX"
# Issue #95 (2): 判定では閉じたと数えるが表示では閉じていない囲み（開きより 4 桁以上深い閉じ記号のみ）に閉じ行を 1 行補う
followup_case 'issue95-2-4空白の閉じ記号のみで本物の閉じ行が無い囲みを閉じる' 0 \
  "- [P2] 例${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}\`\`\`" \
  "- [P2] 例${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-字下げ指摘と長いチルダ囲みの未閉鎖補完' 0 \
  "- [P2] 字下げチルダ例${nl}  ~~~~md${nl}  例:${nl}      ~~~~${nl}  ~~~~" \
  "  - [P2] 字下げチルダ例${nl}    ~~~~md${nl}    例:${nl}        ~~~~${nl}   ${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-対照-本物の閉じ行もあるr2の例と通常の閉じた囲みは何も足さない' 0 \
  "- [P2] r2の例${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}\`\`\`${nl}VERDICT: NEEDS_FIX" \
  "- [P2] r2の例${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}\`\`\`${nl}VERDICT: NEEDS_FIX"
parse_case review 'VERDICT: NONE' "- [P2] r2の例${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}\`\`\`${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-対照-普通に閉じた囲みは何も足さない' 0 \
  "- [P2] 普通の囲み${nl}  \`\`\`ts${nl}  const ok = true${nl}  \`\`\`" \
  "- [P2] 普通の囲み${nl}  \`\`\`ts${nl}  const ok = true${nl}  \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-1字下げ指摘で行頭開きと4空白閉じは左寄せ後3空白で閉じるので何も足さない' 0 \
  "- [P2] 例${nl}\`\`\`md${nl}例:${nl}   \`\`\`${nl}${skip_line}" \
  " - [P2] 例${nl}\`\`\`md${nl}例:${nl}    \`\`\`${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-3字下げ指摘で行頭開きと6空白閉じは左寄せ後3空白で閉じるので何も足さない' 0 \
  "- [P2] 例${nl}\`\`\`md${nl}例:${nl}   \`\`\`" \
  "   - [P2] 例${nl}\`\`\`md${nl}例:${nl}      \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-項目内の囲みが空行なしのCHECKSで項目ごと終わる形は何も足さない' 0 \
  "- [P2] 例${nl}  \`\`\`md${nl}  例:${nl}      \`\`\`${nl}CHECKS: typecheck=PASS lint=PASS unit=PASS" \
  "- [P2] 例${nl}  \`\`\`md${nl}  例:${nl}      \`\`\`${nl}CHECKS: typecheck=PASS lint=PASS unit=PASS${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-項目内の囲みが空行なしの行頭段落で項目ごと終わる形は何も足さない' 0 \
  "- [P2] 例${nl}  \`\`\`md${nl}  例:${nl}      \`\`\`${nl}直し方: こうする" \
  "- [P2] 例${nl}  \`\`\`md${nl}  例:${nl}      \`\`\`${nl}直し方: こうする${nl}${nl}CHECKS: typecheck=PASS lint=PASS unit=PASS${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-項目内の囲みが浅い開きで終わって新しい未閉鎖囲みが始まる形は新しい閉じ行を足す' 0 \
  "- [P2] 例${nl}  \`\`\`md${nl}  例:${nl}      \`\`\`${nl}\`\`\`ts${nl}const a = 1${nl}    \`\`\`${nl}\`\`\`" \
  "- [P2] 例${nl}  \`\`\`md${nl}  例:${nl}      \`\`\`${nl}\`\`\`ts${nl}const a = 1${nl}    \`\`\`${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-2-項目内の未閉鎖囲みの中に浅い行があり深い閉じ記号で終わる形は何も足さない' 0 \
  "- [P2] 例${nl}  \`\`\`md${nl}浅い行${nl}      \`\`\`" \
  "- [P2] 例${nl}  \`\`\`md${nl}浅い行${nl}      \`\`\`${nl}VERDICT: NEEDS_FIX"
# Issue #95 (3): 箇条書き指摘では空行の後に項目本文の桁より浅い行が来たら手前で止め、見出し形・非箇条書き形・空行なし・項目内の表や段落は保つ
issue95_3_body="- [P2] 最後の指摘
  - 子の補足
  | 項目内の表 | 値 |
  |---|---|
  | a | 1 |

  空行をはさんだ項目内の段落

  \`\`\`ts
  const a = 1

const shallow_in_fence = 2
  \`\`\`

前回 P2「古い指摘」: 解消済み（src/a.ts:10）
RESOLVED_PREVIOUS_FINDINGS: YES

| 検証 | 結果 |
|---|---|
| typecheck | PASS |
| unit | PASS |

一時フォルダの後始末を確認した。
${skip_line}
VERDICT: CLEAN"
issue95_3_want="- [P2] 最後の指摘
  - 子の補足
  | 項目内の表 | 値 |
  |---|---|
  | a | 1 |

  空行をはさんだ項目内の段落

  \`\`\`ts
  const a = 1

const shallow_in_fence = 2
  \`\`\`"
followup_case 'issue95-3-箇条書き指摘の後ろの解消確認・検証表・後始末を落とす' 0 "$issue95_3_want" "$issue95_3_body"
severity_case 'issue95-3-判定と件数は変わらない' CLEAN '0 0 0 1' "- [P3] 最後の軽微な指摘${nl}  - 子の行${nl}${nl}前回 P2「古い指摘」: 解消済み${nl}RESOLVED_PREVIOUS_FINDINGS: YES${nl}| unit | PASS |${nl}${skip_line}${nl}VERDICT: CLEAN"
followup_case 'issue95-3-番号付きとタブ記号の箇条書き指摘でも項目外を落とす' 0 \
  "1. [P2] 番号付き指摘${nl}   子の行${nl}${nl}-  [P3] タブ記号の指摘${nl}   3桁の子" \
  "1. [P2] 番号付き指摘${nl}   子の行${nl}${nl}  2桁は項目外なので落ちる${nl} -${tab}[P3] タブ記号の指摘${nl}    3桁の子${nl}${nl}   元の3桁は元の本文桁4より浅いので落ちる${nl}VERDICT: NEEDS_FIX"
followup_case 'issue95-3-対照-空行なしの浅い行と見出し形・非箇条書き形は従来どおり写す' 0 \
  "- [P2] 空行なしの指摘${nl}${skip_line}${nl}${nl}### [P2] 見出しの指摘${nl}本文${nl}${nl}前回 P2: 解消済み${nl}| unit | PASS |${nl}${nl}[P3] 箇条書きでない指摘${nl}${nl}後始末の行" \
  "- [P2] 空行なしの指摘${nl}${skip_line}${nl}### [P2] 見出しの指摘${nl}本文${nl}${nl}前回 P2: 解消済み${nl}| unit | PASS |${nl}[P3] 箇条書きでない指摘${nl}${nl}後始末の行${nl}VERDICT: NEEDS_FIX"
# Issue #143: まとめの見出し（範囲内に同じ重さの指摘行がほかにある見出し）と「なし」の印は件数に数えず、followups の塊も始めない
issue143_group_body="### P1：誤った約束${nl}- [P1] 指摘1${nl}- [P1] 指摘2${nl}### P2：軽い${nl}- [P2] 指摘3${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-まとめの見出し'     NEEDS_FIX '0 2 1 0' "${issue143_group_body}"
severity_case 'issue143-入れ子の見出し'     NEEDS_FIX '0 2 0 0' "## P1：重い指摘${nl}### [P1] A${nl}本文A${nl}### [P1] B${nl}本文B${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-三段入れ子の見出し' NEEDS_FIX '0 1 0 0' "# P1：大まとめ${nl}## P1：中まとめ${nl}### [P1] 個別指摘${nl}本文${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-なしの見出し'       CLEAN     '0 0 0 0' "### P1：なし${nl}### P2：なし${nl}問題は見つからなかった${nl}VERDICT: CLEAN"
severity_case 'issue143-なしと注記'         CLEAN     '0 0 0 0' "- P1：なし（前回の 2 件は解消）${nl}VERDICT: CLEAN"
severity_case 'issue143-なしの各語と飾り'   CLEAN     '0 0 0 0' "### P0: 無し。${nl}### P1: 該当なし${nl}### P2: 指摘なし${nl}### P3: None.${nl}- P1: none (resolved).${nl}- P2: 0 件（前回の 1 件は解消）${nl}- P3: 0件${nl}- **P1**: なし${nl}- **P1:** なし${nl}- **P1: なし**${nl}- **[P2]** なし${nl}### [P1: なし]${nl}### ［P2：該当なし］${nl}### 【P3 なし】${nl}- [P1・指摘なし]${nl}- [P2: なし]（解消）${nl}- [P2-1: 0件]${nl}- \`P1\`: なし${nl}VERDICT: CLEAN"
severity_case 'issue143-まとめ見出し下になしと実指摘' NEEDS_FIX '0 1 0 0' "### P1：まとめ${nl}- [P1] なし${nl}- [P1] 実指摘${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-子見出しがなしのみなら親見出しを数える' NEEDS_FIX '0 1 0 0' "### P1：まとめ${nl}#### P1：なし${nl}VERDICT: CLEAN"
severity_case 'issue143-子箇条書きがなしのみなら親見出しを数える' NEEDS_FIX '0 1 0 0' "### P1：まとめ${nl}- [P1] なし${nl}VERDICT: CLEAN"
severity_case 'issue143-句点の後ろに丸括弧注記' CLEAN '0 0 0 0' "- P1：なし。（前回の2件は解消済み）${nl}VERDICT: CLEAN"
severity_case 'issue143-注記の中に関数名の対括弧' CLEAN '0 0 0 0' "- [P1] None (fixed in parse())${nl}VERDICT: CLEAN"
severity_case 'issue143-対の強調のなし'     CLEAN     '0 0 0 0' "- [P1] **なし**${nl}VERDICT: CLEAN"
severity_case 'issue143-入れ子強調のなし-太字と斜体' CLEAN '0 0 0 0' "- _**P1**: なし_${nl}VERDICT: CLEAN"
severity_case 'issue143-入れ子強調のなし-括弧内斜体と太字' CLEAN '0 0 0 0' "- **_[P2]_：なし**${nl}VERDICT: CLEAN"
severity_case 'issue143-入れ子強調のなし-コロン直後と括弧内説明' CLEAN '0 0 0 0' "- _**P1:** なし_${nl}- _**P1**:_ なし${nl}- _P1: **なし**_${nl}- _**[P1: なし]**（解消）_${nl}VERDICT: CLEAN"
followup_case 'issue143-まとめ見出しは塊に入らず子のP2のみ' 0 "- [P2] 指摘3" "${issue143_group_body}"
followup_case 'issue143-前のP2塊をまとめ見出しで終え子のP2だけ別塊' 0 \
  "- [P2] 先の指摘${nl}  補足1${nl}${nl}- [P2] 子の指摘${nl}  補足2" \
  "- [P2] 先の指摘${nl}  補足1${nl}### P2：軽い${nl}前置き文${nl}- [P2] 子の指摘${nl}  補足2${nl}VERDICT: NEEDS_FIX"
followup_case 'issue143-なしのP2P3は塊を始めない' 1 '' \
  "### P2：なし${nl}- P3：なし（解消）${nl}- [P2: なし]${nl}VERDICT: CLEAN"
followup_case 'issue143-なしの見出しで前のP2塊を終える' 0 "- [P2] 残件${nl}  補足" \
  "- [P2] 残件${nl}  補足${nl}### P3：なし${nl}ここは入らない${nl}VERDICT: NEEDS_FIX"
followup_case 'issue143-なしの箇条書きで前のP2塊を終える' 0 "- [P2] 入力例を更新する" \
  "- [P2] 入力例を更新する${nl}- [P1] なし${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
followup_case 'issue143-なしのP2箇条書きでも前のP2塊を終える' 0 "- [P2] 入力例を更新する" \
  "- [P2] 入力例を更新する${nl}- [P2] なし（前回分は解消）${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
followup_case 'issue143-入れ子強調のなしP2は塊を始めない' 1 '' \
  "- **_[P2]_：なし**${nl}VERDICT: CLEAN"
followup_case 'issue143-入れ子強調のなしで前のP2塊を終える' 0 "- [P2] 入力例を更新する" \
  "- [P2] 入力例を更新する${nl}- **_[P2]_：なし**${nl}${skip_line}${nl}VERDICT: NEEDS_FIX"
# Issue #143 対照（直す前も後も変わらない形・守りを外すと赤になる境界）
severity_case 'issue143-対照-なしの後ろに別の文'   NEEDS_FIX '0 1 0 0' "### P1：なしの時に落ちる${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-文末がなしの指摘'     NEEDS_FIX '0 0 1 0' "- [P2] 再試行の上限なし${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-違う重さの子のみ'     NEEDS_FIX '0 1 1 0' "### P1：重い${nl}- [P2] 軽い指摘${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-囲みの中は子にしない' NEEDS_FIX '0 1 0 0' "### P1：例${nl}${fence}${nl}- [P1] 例${nl}${fence}${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-引用字下げ表は子にしない' NEEDS_FIX '0 1 0 0' "### P1：例${nl}> - [P1] 引用例${nl}    - [P1] 字下げ例${nl}| - [P1] 表例 | 値 |${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-浅い見出しで範囲終了' NEEDS_FIX '0 2 0 0' "### P1：まとめ${nl}## 次の節${nl}- [P1] A${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-対照-同じ深さの見出しで範囲終了' NEEDS_FIX '0 2 0 0' "### P1：まとめ${nl}### 次の節${nl}- [P1] A${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-対照-区切り線で範囲終了'   NEEDS_FIX '0 0 2 0' "### P2：まとめ${nl}----${nl}- [P2] A${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-対照-判定行で範囲終了'     NEEDS_FIX '0 0 2 0' "### P2：まとめ${nl}VERDICT: NEEDS_FIX${nl}- [P2] A${nl}VERDICT: NEEDS_FIX"
severity_case 'issue143-対照-括弧またぎ0件は非該当' NEEDS_FIX '0 1 0 0' "- [P1: 0] 件${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-括弧内なしでも後ろに文' NEEDS_FIX '0 1 0 0' "- [P1: なし] なしの時に落ちる${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-括弧内項目名で後ろなし' NEEDS_FIX '0 0 1 0' "- [P2: 再試行の上限] なし${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-二重コロン識別子'     NEEDS_FIX '0 1 0 0' "- P1::None${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-2つの丸括弧間の文'    NEEDS_FIX '0 1 0 0' "- P1: なし（前回分）だが（別経路で）落ちる${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-丸括弧注記2つ'        NEEDS_FIX '0 1 0 0' "- P1: なし（解消）（別注記）${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-アンダースコア始まり識別子' NEEDS_FIX '0 1 0 0' "- [P1] _none(value)${nl}  空文字を渡すと例外になる${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-太字行内のアンダースコア識別子' NEEDS_FIX '0 1 0 0' "- **P1: _none(value)**${nl}  不具合の説明${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-前後アンダースコア識別子呼び出し' NEEDS_FIX '0 1 0 0' "- [P1] __none__(value)${nl}  不具合の説明${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-空括弧の関数呼び出し' NEEDS_FIX '0 1 0 0' "- [P1] none()${nl}  不具合の説明${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-閉じの無い強調'       NEEDS_FIX '0 1 0 0' "- [P1] **なし${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-閉じの足りない丸括弧' NEEDS_FIX '0 1 0 0' "- [P1] なし（解消${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-注記内の未閉鎖半角括弧' NEEDS_FIX '0 1 0 0' "- [P1] なし（前回の parse( は解消）${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-種類違いと閉じ余りの丸括弧' NEEDS_FIX '0 2 0 0' "- [P1] なし (resolved）${nl}- [P1] なし（解消））${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-句点2つと括弧内外の注記2つ' NEEDS_FIX '0 2 0 0' "- [P1] なし。。${nl}- [P1: なし（前回分）]（別注記）${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-太字印の後ろに片側斜体のなし' NEEDS_FIX '0 1 0 0' "- **P1**: _なし${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-入れ子強調の外側閉じ欠落' NEEDS_FIX '0 1 0 0' "- _**P1**: なし${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-入れ子強調の外側と識別子アンダースコア' NEEDS_FIX '0 1 0 0' "- _**P1**_none(value)${nl}  不具合の説明${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-斜体印とコロン直結の識別子アンダースコア' NEEDS_FIX '0 1 0 0' "- _[P1]:_none(value)${nl}  不具合の説明${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-入れ子強調の閉じ過剰と括弧つき外側閉じ欠落' NEEDS_FIX '0 2 0 0' "- _**P1**: なし__${nl}- _**[P1: なし]**${nl}VERDICT: CLEAN"
severity_case 'issue143-対照-交差した強調は非対' NEEDS_FIX '0 1 0 0' "- _*P1_: なし*${nl}VERDICT: CLEAN"
# 長い区切り線（* 5000 個など）で行の長さに比例する時間で終わること（旧式の総当たりでは 20 秒以上かかり超過する一方、線形時間なら数ミリ秒で終わる）
"$LANES_PY" -I -c 'import pathlib, sys
lines = ["*" * 5000, "_" * 5000] + ["*" * 50000] * 10 + ["- __P2" + "_" * 30000 + "a"] * 5 + ["- [P2" + " " * 25000 + "a" * 25000, "- [P2・" + "a" * 30000] + ["VERDICT: CLEAN"]
pathlib.Path(sys.argv[1]).write_text("\n".join(lines) + "\n")' "$T/long-sep.md"
sep_out="$(typeset -F SECONDS=0; g="$(lanes_parse_review "$T/long-sep.md" P2)"; print -r -- "$g $SECONDS")"
sep_got="${sep_out%% *}"; sep_sec="${sep_out#* }"
if [[ "$sep_got" == 0 ]] && (( sep_sec < 10.0 )); then
  pass=$(( pass + 1 )); print -- "ok   long-separator → P2=$sep_got (${sep_sec}s)"
else
  fail=$(( fail + 1 )); print -- "FAIL long-separator → P2=$sep_got (${sep_sec}s, 期待 0 かつ < 10.0s)"
fi
# Issue #108: Codex CLI が判定行の後ろへ自分で付ける指摘一覧（見出しは、指摘が 1 件だけなら「Review comment:」、2 件以上なら
# 「Full review comments:」）は、完了証明と一致した本文で、判定行が VERDICT: CLEAN の 1 行だけ・後ろが決まった形の P3 だけの一覧で終わり、
# 見出しが項目の数と合うときに限り、CLEAN のまま認める。形が少しでも違えば今までどおり通さない。
list_form=""
codex_list_case() {   # <名前> <期待 VERDICT> <本文>
  local f="$T/list.md" pf="$T/list.proof.json" got name="${list_form:+$list_form・}$1"
  print -rn -- "$3" > "$f"; make_proof "$f" "$pf"
  got="$(lanes_codex_verdict "$f" "$pf")"
  if [[ "$got" == "VERDICT: $2" ]]; then pass=$(( pass + 1 )); print -- "ok   issue108($name) → $got"
  else fail=$(( fail + 1 )); print -- "FAIL issue108($name) → $got（期待 VERDICT: $2）"; fi
}
# 実例 4 件の形を写した見本（行の種類の並びは実例と同じ・名前とパスは一般的なものに置き換え）。
# one（指摘が 1 件だけの実例）は、重さごとの件数を並べたまとめの行（P0:0 / P1:0 / …）だけを除いてある。
# その行は見出しとは関係なく P0 の指摘 1 件に数えられ（件数の数え方は全レビュー共通）、NEEDS_FIX になるため
for list_name list_sev in report '0 0 0 4' three '0 0 0 3' two '0 0 0 2' one '0 0 0 2'; do
  list_fx="codex-list-p3-$list_name.log"; list_body="$(<"$F/$list_fx")"
  codex_list_case "見本-$list_name" CLEAN "$list_body"
  LANES_REVIEW_CHECKS_REUSED=1 codex_list_case "見本-$list_name-必須検証の使い回し" CLEAN "$list_body"
  # 完了証明を渡さない codex・extract・review・infer は今までどおり判定なし。件数の数え方も変えない
  check "$list_fx" NONE "$list_sev"
  for list_mode in extract review infer; do parse_case "$list_mode" 'VERDICT: NONE' "$list_body"; done
done
# 完了証明が未完了・SHA-256 違い・壊れている・無いときは通さない
for list_fx in one two; do
  list_f="$F/codex-list-p3-$list_fx.log"; list_sha="$("$LANES_PY" -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$list_f")"
  for list_name list_proof in 未完了 "{\"completed\": false, \"sha256\": \"$list_sha\"}" completedが文字列 "{\"completed\": \"true\", \"sha256\": \"$list_sha\"}" \
      SHA違い "{\"completed\": true, \"sha256\": \"${list_sha//[0-9]/0}\"}" SHAなし '{"completed": true}' 壊れたJSON '{"completed": true' 空 '' ファイルなし -; do
    print -rn -- "$list_proof" > "$T/list-bad.json"; [[ "$list_name" != ファイルなし ]] || rm -f -- "$T/list-bad.json"
    list_got="$(lanes_codex_verdict "$list_f" "$T/list-bad.json")"
    if [[ "$list_got" == 'VERDICT: NONE' ]]; then pass=$(( pass + 1 )); print -- "ok   issue108(証明-$list_fx-$list_name) → $list_got"
    else fail=$(( fail + 1 )); print -- "FAIL issue108(証明-$list_fx-$list_name) → $list_got（期待 VERDICT: NONE）"; fi
  done
done
list_one="Review comment:"; list_many="Full review comments:"; list_loc=" — /workspace/example-app/src/parse.ts:10-12"
list_top="確認した。${nl}VERDICT: CLEAN${nl}${nl}"
list_a="- [P3] 見出しの説明を補う${list_loc}${nl}  \`parse\` の説明が足りない。${nl}  **例**を 1 つ足す。"; list_b="- [P3] 名前をそろえる${list_loc}${nl}  表記が 2 通りある。"
# 見出しは項目の数で 1 つに決まる（1 件だけ → Review comment:・2 件以上 → Full review comments:）。合わない組み合わせは、一覧が欠けた疑いとして通さない
codex_list_case '1件用の見出しに1項目' CLEAN "${list_top}${list_one}${nl}${nl}${list_a}"
codex_list_case '1件用の見出しに2項目' NONE "${list_top}${list_one}${nl}${nl}${list_a}${nl}${nl}${list_b}"
codex_list_case '2件以上用の見出しに1項目' NONE "${list_top}${list_many}${nl}${nl}${list_a}"
codex_list_case '2件以上用の見出しに2項目' CLEAN "${list_top}${list_many}${nl}${nl}${list_a}${nl}${nl}${list_b}"
# レビュー役が自分で書いた 1 件の一覧の後ろに、CLI の一覧が続く形
codex_list_case '1件の一覧の後ろに1件の一覧' NONE "${list_top}${list_one}${nl}${nl}${list_a}${nl}${nl}${list_one}${nl}${nl}${list_b}"
codex_list_case '1件の一覧の後ろに2件の一覧' NONE "${list_top}${list_one}${nl}${nl}${list_a}${nl}${nl}${list_many}${nl}${nl}${list_a}${nl}${nl}${list_b}"
codex_list_case '1件の一覧の後ろにP1の一覧' NEEDS_FIX "${list_top}${list_one}${nl}${nl}${list_a}${nl}${nl}${list_one}${nl}${nl}${list_b/\[P3\]/[P1]}"
codex_list_case '後ろが文章だけ' NONE "${list_top}ただし、もう一度見る。"
codex_list_case '2件のうち先頭が印なし' NONE "${list_top}${list_many}${nl}${nl}${list_b/\[P3\] /}${nl}${nl}${list_a}"
for k in P0 P1 P2; do codex_list_case "2件のうち先頭が$k" NEEDS_FIX "${list_top}${list_many}${nl}${nl}${list_b/\[P3\]/[$k]}${nl}${nl}${list_a}"; done
# ここからは同じ形を 2 通りの土台（1 件だけの一覧と、正しい 1 件目の後ろに続く 2 件目）で確かめる。どちらの土台も、崩さなければ CLEAN になる
for list_form list_h list_first in 1件用 "$list_one" '' 2件以上用 "$list_many" "${list_b}${nl}${nl}"; do
  list_rest="${list_h}${nl}${nl}${list_first}"; list_pre="${list_top}${list_rest}"
  # 認める形（末尾の改行・CRLF・途中のファイル名に verdict の語があるだけ）
  codex_list_case '崩していない土台' CLEAN "${list_pre}${list_a}"
  codex_list_case '末尾の改行' CLEAN "${list_pre}${list_a}${nl}"
  list_crlf=$'\r\n'; list_body="${list_pre}${list_a}"
  codex_list_case 'CRLF' CLEAN "${list_body//$nl/$list_crlf}"
  codex_list_case 'ファイル名のverdict' CLEAN "${list_pre}- [P3] 題 — /workspace/example-app/tests/test-codex-verdict.sh:11-12${nl}  説明。"
  # レビュー不能・中断の文言、閉じていないコードの囲み、必須検証の不足は、一覧の前でも中でも今までの扱いのまま
  codex_list_case '不能の文言が前' NONE "レビューを完了できませんでした。${nl}${list_pre}${list_a}"
  codex_list_case '中断の文言が一覧の中' NONE "${list_pre}${list_a}${nl}  Review was interrupted."
  codex_list_case '前で囲みが閉じていない' NONE "${fence}${nl}例${nl}${list_pre}${list_a}"
  codex_list_case '一覧の中で囲みが閉じていない' NONE "${list_pre}${list_a}${nl}  ${fence}${nl}  例"
  codex_list_case '必須検証の未実施' NEEDS_FIX "lint: 未実施${nl}${list_pre}${list_a}"
  codex_list_case '必須検証の失敗' NEEDS_FIX "CHECKS: typecheck=PASS lint=FAIL unit=PASS build=SKIP${nl}${list_pre}${list_a}"
  # 判定行の矛盾・飾り・一覧の中の判定行
  codex_list_case '前にNEEDS_FIX' NONE "VERDICT: NEEDS_FIX${nl}${list_pre}${list_a}"
  codex_list_case '前に却下された候補' NONE "VERDICT: CLEAN${u2028}${nl}${list_pre}${list_a}"
  codex_list_case '前にもCLEAN' NONE "VERDICT: CLEAN${nl}この判定は取り消す。${nl}${list_pre}${list_a}"
  codex_list_case '一覧の中にNEEDS_FIX' NONE "${list_pre}${list_a}${nl}  VERDICT: NEEDS_FIX${nl}  続き。"
  codex_list_case '一覧の中にCLEAN' NONE "${list_pre}${list_a}${nl}  VERDICT: CLEAN${nl}  続き。"
  codex_list_case '一覧の文中に判定' NONE "${list_pre}${list_a}${nl}  判定は VERDICT: NEEDS_FIX に変える。"
  codex_list_case '一覧の文中に飾り付きの判定' NONE "${list_pre}${list_a}${nl}  判定は **Verdict**：NEEDS_FIX に変える。"
  codex_list_case '題に判定' NONE "${list_pre}- [P3] VERDICT: NEEDS_FIX に変える${list_loc}${nl}  説明。"
  codex_list_case '太字の判定行' NONE "確認した。${nl}**VERDICT: CLEAN**${nl}${nl}${list_rest}${list_a}"
  codex_list_case 'PASSの判定行' NONE "確認した。${nl}VERDICT: PASS${nl}${nl}${list_rest}${list_a}"
  codex_list_case '判定行が囲みの中' NONE "${fence}${nl}VERDICT: CLEAN${nl}${fence}${nl}${nl}${list_rest}${list_a}"
  codex_list_case 'NEEDS_FIXの後ろのP3だけの一覧' NONE "確認した。${nl}VERDICT: NEEDS_FIX${nl}${nl}${list_rest}${list_a}"
  codex_list_case 'NEEDS_FIXの後ろのP2の一覧' NEEDS_FIX "確認した。${nl}VERDICT: NEEDS_FIX${nl}${nl}${list_rest}${list_a/\[P3\]/[P2]}"
  # 一覧の説明に書かれた宣言の例を、前回の指摘の解消や検証の成功として読ませない
  codex_list_case '一覧の中に解消宣言' NONE "${list_pre}${list_a}${nl}  RESOLVED_PREVIOUS_FINDINGS: YES"
  codex_list_case '一覧の中に検証の成功行' NONE "${list_pre}${list_a}${nl}  CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP"
  # 決まった形の一覧ではない文章（判定行と見出しの間・見出しの違い・一覧の後ろ・空行の後ろ・空行の数）
  codex_list_case '後ろが見出しだけ' NONE "${list_top}${list_h}"
  codex_list_case '見出しの前に文章' NONE "${list_top}ただし、もう一度見る。${nl}${nl}${list_rest}${list_a}"
  codex_list_case '見出しと項目の間に文章' NONE "${list_top}${list_h}${nl}${nl}次のとおり。${nl}${nl}${list_first}${list_a}"
  for list_bad in 'Other comments:' 'Review comments:' 'Full review comment:' "## $list_h" "${(L)list_h}"; do
    codex_list_case "見出しが「$list_bad」" NONE "${list_top}${list_bad}${nl}${nl}${list_first}${list_a}"
  done
  codex_list_case '見出しが無い' NONE "${list_top}${list_first}${list_a}"
  codex_list_case '判定行の直後に見出し' NONE "確認した。${nl}VERDICT: CLEAN${nl}${list_rest}${list_a}"
  codex_list_case '見出しの直後に項目' NONE "${list_top}${list_h}${nl}${list_first}${list_a}"
  codex_list_case '見出しの前の空行が2つ' NONE "${list_top}${nl}${list_rest}${list_a}"
  codex_list_case '見出しの後ろの空行が2つ' NONE "${list_top}${list_h}${nl}${nl}${nl}${list_first}${list_a}"
  codex_list_case '一覧の後ろに文章' NONE "${list_pre}${list_a}${nl}${nl}ただし、もう一度見る。"
  codex_list_case '項目の直後に字下げなしの文章' NONE "${list_pre}${list_a}${nl}ただし、もう一度見る。"
  codex_list_case '空行の後ろに字下げした文章' NONE "${list_pre}${list_a}${nl}${nl}  ただし、もう一度見る。"
  codex_list_case '次の項目との間の空行が2つ' NONE "${list_pre}${list_a}${nl}${nl}${nl}${list_b}"
  codex_list_case '次の項目との間に空行が無い' NONE "${list_pre}${list_a}${nl}${list_b}"
  # 重さを読めない項目・位置の無い項目・説明の無い項目
  for list_name list_bad in 印なし '- 名前をそろえる' 別の語 '- [High] 名前をそろえる' P4 '- [P4] 名前をそろえる' 太字の印 '- **[P3]** 名前をそろえる' 印の直後に空白なし '- [P3]名前をそろえる' \
      角括弧なし '- P3: 名前をそろえる' 番号の項目 '1. [P3] 名前をそろえる' 二重の印 '- [P3] [P1] 名前をそろえる'; do
    codex_list_case "$list_name" NONE "${list_pre}${list_bad}${list_loc}${nl}  説明。"
  done
  codex_list_case '位置が無い' NONE "${list_pre}- [P3] 名前をそろえる${nl}  説明。"
  codex_list_case '位置が1行だけの形' NONE "${list_pre}- [P3] 名前をそろえる — src/parse.ts:10${nl}  説明。"
  codex_list_case '説明が無い' NONE "${list_pre}- [P3] 名前をそろえる${list_loc}"
  # 一覧に P0〜P2 があれば、説明の中の字下げした項目でも合格にしない
  for k in P0 P1 P2; do codex_list_case "一覧に$k" NEEDS_FIX "${list_pre}${list_a/\[P3\]/[$k]}"; done
  codex_list_case '説明の中の箇条書きのP1' NEEDS_FIX "${list_pre}${list_a}${nl}  - [P1] 認可の漏れ"
  codex_list_case '説明の文中のP1' NONE "${list_pre}${list_a}${nl}  こちらは［P1］として直す。"
  # 解析器が読み飛ばす行（囲み・引用・表・字下げ 4 以上）に重い指摘や判定が隠れる形と、実例に無い形の説明
  codex_list_case '説明に閉じた囲み' NONE "${list_pre}${list_a}${nl}  ${fence}${nl}  認可の漏れ${nl}  ${fence}"
  codex_list_case '説明にチルダの囲み' NONE "${list_pre}${list_a}${nl}  ~~~${nl}  認可の漏れ${nl}  ~~~"
  codex_list_case '説明に引用' NONE "${list_pre}${list_a}${nl}  > 認可の漏れ"
  codex_list_case '説明に表' NONE "${list_pre}${list_a}${nl}  | 認可の漏れ | 重い |"
  codex_list_case '説明に字下げ4' NONE "${list_pre}${list_a}${nl}    認可の漏れ"
  codex_list_case '説明にタブ' NONE "${list_pre}${list_a}${nl}"$'\t'"認可の漏れ"
  codex_list_case '説明に空白だけの行' NONE "${list_pre}${list_a}${nl}  ${nl}  認可の漏れ"
  codex_list_case '説明に箇条書き' NONE "${list_pre}${list_a}${nl}  - 認可の漏れ"
  codex_list_case '説明に番号' NONE "${list_pre}${list_a}${nl}  1. 認可の漏れ"
  codex_list_case '説明に見出し' NONE "${list_pre}${list_a}${nl}  ### 認可の漏れ"
done
list_form=""
# 長い題・長い説明でも、行の長さに比例する時間で終わる
"$LANES_PY" -I -c 'import pathlib, sys
body = "VERDICT: CLEAN\n\nReview comment:\n\n- [P3] 題" + " — a:1" * 40000 + "\n  説明" + "。:1-" * 40000 + "\n" + "  説明 - x\n" * 20000 + "末尾"
pathlib.Path(sys.argv[1]).write_text(body, encoding="utf-8")' "$T/long-list.md"
make_proof "$T/long-list.md" "$T/long-list.json"
list_out="$(typeset -F SECONDS=0; g="$(lanes_codex_verdict "$T/long-list.md" "$T/long-list.json")"; print -r -- "$g|$SECONDS")"
if [[ "${list_out%%|*}" == 'VERDICT: NONE' ]] && (( ${list_out#*|} < 10.0 )); then pass=$(( pass + 1 )); print -- "ok   issue108(長い行) → ${list_out#*|}s"
else fail=$(( fail + 1 )); print -- "FAIL issue108(長い行) → $list_out（期待 VERDICT: NONE かつ < 10.0s）"; fi
# Issue #103: item.completed の error 項目は警告として扱い completed を壊さず、件数と種類（固定語）だけを残し、
# 未完了時は既知一覧の固定語の理由だけを残し、run-codex-review.sh は証跡と .done に理由・警告を出す（パスや自由文は非転記）。
issue103_rc=0
"$LANES_PY" -I - "$LANES_DIR" "$T" <<'PY_ISSUE103' || issue103_rc=$?
import ast, hashlib, json, os, pathlib, secrets, subprocess, sys
lanes, root = map(pathlib.Path, sys.argv[1:])
work = root / 'issue103'
work.mkdir(parents=True, exist_ok=True)
producer = work / 'producer.py'
producer.write_text(
    'import os, pathlib, sys\n'
    'sys.stdout.buffer.write(pathlib.Path(sys.argv[1]).read_bytes())\n'
    'sys.stdout.buffer.flush()\n'
    'sys.exit(int(os.environ.get("PROD_RC", "0")))\n',
    encoding='utf-8',
)
def run_stream(raw_bytes, *, rc=0):
    log = work / 'out.last.md'
    proof = work / 'out.completion.json'
    stream = work / 'stream.bin'
    log.unlink(missing_ok=True)
    proof.unlink(missing_ok=True)
    stream.write_bytes(raw_bytes)
    env = dict(os.environ, PROD_RC=str(rc))
    r = subprocess.run([sys.executable, str(lanes / 'codex-review-output.py'), str(log), str(proof),
                        sys.executable, str(producer), str(stream)], env=env, capture_output=True, text=True)
    pf = json.loads(proof.read_text(encoding='utf-8'))
    code = 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; lanes_codex_verdict "$2" "$3"'
    vr = subprocess.run(['zsh', '-fc', code, '_', str(lanes), str(log), str(proof)],
                        capture_output=True, text=True, check=True).stdout.strip()
    return r.returncode, pf, vr, log.read_bytes()
def jlines(*events):
    return ''.join(json.dumps(e, ensure_ascii=False) + '\n' for e in events).encode('utf-8')
checks_skip = 'CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP'

# 1. 警告項目（item.completed + type=error）があっても turn.completed まで届けば completed=True で本文どおり判定し、
#    印には件数と種類（project-doc-over-limit / other）だけを書き、警告本文やパスを 1 文字も残さない
fake_doc_path = '/srv/private-project/sub/AGENTS.md'
rc, pf, vr, _ = run_stream(jlines(
    {'type': 'thread.started', 'thread_id': 't1'},
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': f'Project doc {fake_doc_path} exceeds project_doc_max_bytes (32768); truncated'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': f'- [P2] 境界値の確認漏れ\n{checks_skip}\nVERDICT: NEEDS_FIX'}},
    {'type': 'turn.completed', 'usage': {}},
))
pf_text = json.dumps(pf, ensure_ascii=False)
assert rc == 0 and pf.get('completed') is True and 'reasons' not in pf, pf
assert pf.get('warnings') == 1 and pf.get('warning_kinds') == ['project-doc-over-limit'] and 'warning' not in pf, pf
assert 'private-project' not in pf_text and 'AGENTS.md' not in pf_text, pf_text
assert vr == 'VERDICT: NEEDS_FIX', vr

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': 'Minor notice for /srv/private-project/config.toml'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed', 'usage': {}},
))
pf_text = json.dumps(pf, ensure_ascii=False)
assert rc == 0 and pf.get('completed') is True and pf.get('warnings') == 1 and pf.get('warning_kinds') == ['other'] and 'warning' not in pf, pf
assert 'private-project' not in pf_text and 'config.toml' not in pf_text and vr == 'VERDICT: CLEAN', (pf_text, vr)

# turn.started より前に出た警告項目も数え、turn.completed まで届けば完了とする
rc, pf, vr, _ = run_stream(jlines(
    {'type': 'item.completed', 'item': {'id': 'w0', 'type': 'error', 'message': '初期読込の警告'}},
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'VERDICT: NEEDS_FIX'}},
    {'type': 'turn.completed', 'usage': {}},
))
assert rc == 0 and pf.get('completed') is True and pf.get('warnings') == 1 and pf.get('warning_kinds') == ['other'] and 'warning' not in pf and vr == 'VERDICT: NEEDS_FIX', (pf, vr)

# 警告 0 件のときは warnings / warning_kinds を出さない
rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed', 'usage': {}},
))
assert rc == 0 and pf.get('completed') is True and 'warnings' not in pf and 'warning_kinds' not in pf and vr == 'VERDICT: CLEAN', (pf, vr)

# 2. 複数件の警告は総件数を数え、warning_kinds は重複なし・出た順になる（サロゲートやパスを含む警告本文も印に入らない）
raw_multi = (
    json.dumps({'type': 'turn.started'}) + '\n'
    + '{"type":"item.completed","item":{"id":"w1","type":"error","message":"other warn /srv/secret-one\\ud800"}}\n'
    + json.dumps({'type': 'item.completed', 'item': {'id': 'w2', 'type': 'error', 'message': '/srv/secret-two exceeds project_doc_max_bytes'}}, ensure_ascii=False) + '\n'
    + json.dumps({'type': 'item.completed', 'item': {'id': 'w3', 'type': 'error', 'message': '3件目の警告 /srv/secret-three'}}, ensure_ascii=False) + '\n'
    + json.dumps({'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'VERDICT: CLEAN'}}, ensure_ascii=False) + '\n'
    + json.dumps({'type': 'turn.completed'}) + '\n'
).encode('utf-8')
rc, pf, vr, _ = run_stream(raw_multi)
pf_text = json.dumps(pf, ensure_ascii=False)
assert rc == 0 and pf.get('completed') is True and pf.get('warnings') == 3 and pf.get('warning_kinds') == ['other', 'project-doc-over-limit'], pf
assert 'warning' not in pf and 'secret-' not in pf_text and vr == 'VERDICT: CLEAN', (pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': 'first project_doc_max_bytes'}},
    {'type': 'item.completed', 'item': {'id': 'w2', 'type': 'error', 'message': 'second project_doc_max_bytes'}},
    {'type': 'item.completed', 'item': {'id': 'w3', 'type': 'error', 'message': 'third generic warning'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'VERDICT: CLEAN'}},
    {'type': 'turn.completed'},
))
assert rc == 0 and pf.get('warnings') == 3 and pf.get('warning_kinds') == ['project-doc-over-limit', 'other'], pf

# 2b. [P2] message キーがあれば文字列必須（null や数値を text / error.message で救済せず malformed にする）。キーが無いときだけ代替を読む
for bad_item in (
    {'id': 'w1', 'type': 'error', 'message': None, 'text': '救済されない文字列'},
    {'id': 'w1', 'type': 'error', 'message': None, 'error': {'message': '救済されない文字列'}},
    {'id': 'w1', 'type': 'error', 'message': 123, 'text': '救済されない文字列'},
    {'id': 'w1', 'type': 'error', 'error': {'message': None}, 'text': '救済されない文字列'},
    {'id': 'w1', 'type': 'error', 'error': None, 'text': '救済されない文字列'},
    {'id': 'w1', 'type': 'error', 'error': {}, 'text': '救済されない文字列'},
    {'id': 'w1', 'type': 'error', 'error': 'bad', 'text': '救済されない文字列'},
):
    rc, pf, vr, _ = run_stream(jlines(
        {'type': 'turn.started'},
        {'type': 'item.completed', 'item': bad_item},
        {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
        {'type': 'turn.completed'},
    ))
    assert pf.get('completed') is False and pf.get('reasons') == ['malformed'] and 'warnings' not in pf and vr == 'VERDICT: NONE', (bad_item, pf, vr)

for alt_item, want_kind in (
    ({'id': 'w1', 'type': 'error', 'error': {'message': 'exceeds project_doc_max_bytes'}}, 'project-doc-over-limit'),
    ({'id': 'w1', 'type': 'error', 'text': 'fallback notice'}, 'other'),
):
    rc, pf, vr, _ = run_stream(jlines(
        {'type': 'turn.started'},
        {'type': 'item.completed', 'item': alt_item},
        {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
        {'type': 'turn.completed'},
    ))
    assert rc == 0 and pf.get('completed') is True and pf.get('warnings') == 1 and pf.get('warning_kinds') == [want_kind] and vr == 'VERDICT: CLEAN', (alt_item, pf, vr)

# 3. 警告だけで turn.completed が無い出力は completed=False（no-turn-completed）。本文末尾が VERDICT: NEEDS_FIX でも救済せず NONE
rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': 'project_doc_max_bytes exceeded'}},
))
assert pf.get('completed') is False and 'no-turn-completed' in pf.get('reasons', []) and pf.get('warnings') == 1 and pf.get('warning_kinds') == ['project-doc-over-limit'] and vr == 'VERDICT: NONE', (pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': 'AGENTS.md truncated'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': '- [P1] 重大指摘\nVERDICT: NEEDS_FIX'}},
))
assert pf.get('completed') is False and pf.get('reasons') == ['no-turn-completed'] and vr == 'VERDICT: NONE', (pf, vr)

# 4. 既存の失敗条件はすべて completed=False のまま、固定語の理由が入り、イベント内の自由文は転記されない
rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'VERDICT: NEEDS_FIX'}},
    {'type': 'turn.failed', 'error': {'message': '転記禁止の失敗詳細'}},
))
assert pf.get('completed') is False and pf.get('reasons') == ['turn-failed', 'no-turn-completed'] and vr == 'VERDICT: NONE' and '転記禁止' not in json.dumps(pf, ensure_ascii=False), (pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'error', 'message': '転記禁止の最上位エラー'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed'},
))
assert pf.get('completed') is False and pf.get('reasons') == ['error-event'] and vr == 'VERDICT: NONE' and '転記禁止' not in json.dumps(pf, ensure_ascii=False), (pf, vr)

rc, pf, vr, _ = run_stream(b'{"type":"turn.started"}\nnot-json\n{"type":"item.completed","item":{"id":"m","type":"agent_message","text":"No issues found."}}\n{"type":"turn.completed"}\n')
assert pf.get('completed') is False and pf.get('reasons') == ['malformed'] and vr == 'VERDICT: NONE', (pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed'},
))
assert pf.get('completed') is False and pf.get('reasons') == ['duplicate-turn'] and vr == 'VERDICT: NONE', (pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed'},
    {'type': 'item.completed', 'item': {'id': 'w2', 'type': 'error', 'message': '完了後の警告も失敗'}},
))
assert pf.get('completed') is False and pf.get('reasons') == ['event-after-completed'] and vr == 'VERDICT: NONE', (pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed'},
), rc=2)
assert rc == 2 and pf.get('completed') is False and pf.get('reasons') == ['rc-nonzero'] and vr == 'VERDICT: NONE', (rc, pf, vr)

rc, pf, vr, _ = run_stream(jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': '   \n\t  '}},
    {'type': 'turn.completed'},
))
assert pf.get('completed') is False and pf.get('reasons') == ['empty-body'] and vr == 'VERDICT: NONE', (pf, vr)

rc, pf, vr, _ = run_stream(b'{"type":"turn.started"}\n\xff\xfe\n')
assert pf.get('completed') is False and 'unicode' in pf.get('reasons', []) and vr == 'VERDICT: NONE', (pf, vr)

# 4b. [P2] 書き手（codex-review-output.py）の fail("...") の語がすべて _common.sh の一覧（LANES_CODEX_NONE_REASONS）にあることを確かめる
known_out = subprocess.run(
    ['zsh', '-fc', 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; print -rl -- "${LANES_CODEX_NONE_REASONS[@]}"', '_', str(lanes)],
    capture_output=True, text=True, check=True,
).stdout.splitlines()
known_reasons = {x for x in known_out if x}
assert len(known_reasons) >= 15, known_reasons
def writer_reasons_covered(py_src, allowed):
    tree = ast.parse(py_src)
    found = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == 'fail':
            if len(node.args) != 1 or node.keywords:
                return False
            arg = node.args[0]
            if not (isinstance(arg, ast.Constant) and isinstance(arg.value, str) and arg.value):
                return False
            found.append(arg.value)
    return bool(found) and set(found) <= allowed
writer_src = (lanes / 'codex-review-output.py').read_text(encoding='utf-8')
assert writer_reasons_covered(writer_src, known_reasons), known_reasons
assert not writer_reasons_covered(writer_src + '\ndef _probe():\n    fail("unlisted-new-reason")\n', known_reasons)

# 5. 古い形式の completion.json（completed と sha256 のみ）も今までどおり読める
legacy_body = work / 'legacy.md'
legacy_proof = work / 'legacy.proof.json'
legacy_bytes = b'No issues found.\n'
legacy_body.write_bytes(legacy_bytes)
legacy_sha = hashlib.sha256(legacy_bytes).hexdigest()
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': legacy_sha}), encoding='utf-8')
code = 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; lanes_codex_verdict "$2" "$3"'
assert subprocess.run(['zsh', '-fc', code, '_', str(lanes), str(legacy_body), str(legacy_proof)], capture_output=True, text=True, check=True).stdout.strip() == 'VERDICT: CLEAN'
legacy_proof.write_text(json.dumps({'completed': False, 'sha256': legacy_sha}), encoding='utf-8')
assert subprocess.run(['zsh', '-fc', code, '_', str(lanes), str(legacy_body), str(legacy_proof)], capture_output=True, text=True, check=True).stdout.strip() == 'VERDICT: NONE'

# 5b. lanes_codex_proof_meta の境界値（旧形式・欠損・ハッシュ不一致・未知語除外・旧 warning 非読取・リンク非追跡）
meta_code = 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; lanes_codex_proof_meta "$2" "$3" "$4" "$5"'
def proof_meta(bpath, ppath, crc=0, extra=''):
    out = subprocess.run(['zsh', '-fc', meta_code, '_', str(lanes), str(bpath), str(ppath), str(crc), str(extra)],
                         capture_output=True, text=True, check=True).stdout.splitlines()
    return dict(line.split('=', 1) for line in out if '=' in line)
assert proof_meta(legacy_body, legacy_proof) == {'reason': 'incomplete-proof', 'warning': ''}
assert proof_meta(legacy_body, work / 'missing.json', crc=2) == {'reason': 'no-completion-proof,rc-nonzero', 'warning': ''}
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': '00'}), encoding='utf-8')
assert proof_meta(legacy_body, legacy_proof) == {'reason': 'sha256-mismatch', 'warning': ''}
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': legacy_sha}), encoding='utf-8')
assert proof_meta(legacy_body, legacy_proof, extra='followups-write-failed') == {'reason': 'followups-write-failed', 'warning': ''}
assert proof_meta(legacy_body, legacy_proof, extra='previous-record-unreadable') == {'reason': 'previous-record-unreadable', 'warning': ''}
assert proof_meta(legacy_body, legacy_proof, extra='undocumented-extra') == {'reason': 'no-verdict-in-body', 'warning': ''}
# [P2] 未定義の理由語（文字種が合っていても一覧に無い語）だけなら incomplete-proof に倒す
legacy_proof.write_text(json.dumps({'completed': False, 'sha256': '00', 'reasons': ['undocumented-code']}), encoding='utf-8')
assert proof_meta(legacy_body, legacy_proof) == {'reason': 'incomplete-proof', 'warning': ''}
# 自由文・改行・未定義語・bool/0/負数の warnings・古い warning（文）は採用しない
legacy_proof.write_text(json.dumps({'completed': False, 'sha256': '00', 'reasons': ['undocumented-code', 'turn-failed', 'free text!', 'bad\nline'], 'warnings': True, 'warning': '/srv/secret/AGENTS.md'}), encoding='utf-8')
assert proof_meta(legacy_body, legacy_proof) == {'reason': 'turn-failed', 'warning': ''}
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': legacy_sha, 'warnings': 0, 'warning_kinds': ['other']}), encoding='utf-8')
assert proof_meta(legacy_body, legacy_proof) == {'reason': 'no-verdict-in-body', 'warning': ''}
# 古い形の印に warning（パス入りの文）があっても読まず、件数だけ出す
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': legacy_sha, 'warnings': 2, 'warning': '/srv/secret-path/AGENTS.md truncated'}), encoding='utf-8')
m_old = proof_meta(legacy_body, legacy_proof)
assert m_old == {'reason': 'no-verdict-in-body', 'warning': 'Codex の警告 2 件'} and 'secret-path' not in repr(m_old), m_old
# warning_kinds は決まった 2 語だけを採用し、ほかの語・型違い・重複を捨てる
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': legacy_sha, 'warnings': 3, 'warning_kinds': ['project-doc-over-limit', 'unknown-kind', 99, 'other', 'project-doc-over-limit'], 'warning': '/srv/secret-path/old'}), encoding='utf-8')
m_kinds = proof_meta(legacy_body, legacy_proof)
assert m_kinds == {'reason': 'no-verdict-in-body', 'warning': 'Codex の警告 3 件（種類: project-doc-over-limit,other）'}, m_kinds
# [P2] シンボリックリンクに置き換えた印・本文を読まない（O_NOFOLLOW）
other_proof = work / 'other-real.proof.json'
other_proof.write_text(json.dumps({'completed': False, 'sha256': legacy_sha, 'reasons': ['turn-failed'], 'warnings': 4, 'warning_kinds': ['other']}), encoding='utf-8')
link_proof = work / 'link.proof.json'
link_proof.unlink(missing_ok=True)
link_proof.symlink_to(other_proof)
assert proof_meta(legacy_body, link_proof) == {'reason': 'no-completion-proof', 'warning': ''}
assert proof_meta(legacy_body, link_proof, crc=2) == {'reason': 'no-completion-proof,rc-nonzero', 'warning': ''}
link_body = work / 'link.body.md'
link_body.unlink(missing_ok=True)
link_body.symlink_to(legacy_body)
legacy_proof.write_text(json.dumps({'completed': True, 'sha256': legacy_sha}), encoding='utf-8')
assert proof_meta(link_body, legacy_proof) == {'reason': 'sha256-mismatch', 'warning': ''}

# 6. run-codex-review.sh + stubs/codex での証跡・.done・lanes-status.sh の検証
stubs = lanes / 'tests' / 'stubs'
home = work / 'home'
(home / '.config').mkdir(parents=True, exist_ok=True)
repo = work / 'repo'
repo.mkdir()
subprocess.run(['git', '-C', str(repo), 'init', '-q', '-b', 'main'], check=True)
assert os.path.realpath(subprocess.check_output(['git', '-C', str(repo), 'rev-parse', '--show-toplevel'], text=True).strip()) == os.path.realpath(str(repo))
subprocess.run(['git', '-C', str(repo), 'config', 'user.name', 'Test User'], check=True)
subprocess.run(['git', '-C', str(repo), 'config', 'user.email', 'you@example.com'], check=True)
(repo / '.gitignore').write_text('logs/\n', encoding='utf-8')
(repo / 'a.txt').write_text('1\n', encoding='utf-8')
subprocess.run(['git', '-C', str(repo), 'add', '.'], check=True)
subprocess.run(['git', '-C', str(repo), 'commit', '-qm', 'test: 初期'], check=True)
base = subprocess.check_output(['git', '-C', str(repo), 'rev-parse', 'HEAD'], text=True).strip()
subprocess.run(['git', '-C', str(repo), 'update-ref', 'refs/remotes/origin/develop', base], check=True)
(repo / 'a.txt').write_text('2\n', encoding='utf-8')
subprocess.run(['git', '-C', str(repo), 'add', 'a.txt'], check=True)
subprocess.run(['git', '-C', str(repo), 'commit', '-qm', 'feat: 変更'], check=True)
prompt = work / 'prompt.md'
prompt.write_text('差分をレビューする。\n', encoding='utf-8')

base_env = {k: v for k, v in os.environ.items() if not k.startswith(('LANES_', 'CHK_', 'STUB_'))}
base_env.update({
    'HOME': str(home),
    'PATH': f"{stubs}:{os.environ.get('PATH', '')}",
    'LANES_CONF': str(work / 'no-such.conf'),
    'LANES_TOOLS': 'claude codex',
    'CODEX_BIN': str(stubs / 'codex'),
    'CLAUDE_BIN': str(stubs / 'claude'),
    'LANES_NOTIFY': '0',
    'LANES_SCRATCH_ROOT': str(work / 'scratch'),
    'TMPDIR': str(work) + '/',
    'LANES_SCRATCH': str(work),
    'XDG_CONFIG_HOME': str(home / '.config'),
    'XDG_STATE_HOME': str(work / 'state'),
    'CHK_CACHE': str(work / 'chk-cache' / 'passed.tsv'),
})
def run_review(label, events_bytes, *, rc=0, round_num=1, force=True, stub_run=''):
    env = dict(base_env, STUB_CODEX_REVIEW_EVENTS=events_bytes.decode('utf-8'), STUB_CODEX_REVIEW_RC=str(rc))
    if stub_run:
        env['STUB_RUN'] = stub_run
    cmd = ['zsh', '-f', str(lanes / 'run-codex-review.sh'), str(repo), str(prompt), label, '--base', 'origin/develop', '--round', str(round_num)]
    if force:
        cmd.append('--force')
    r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=60)
    ev_path = repo / 'logs' / f'{label}.evidence.md'
    assert ev_path.exists(), (label, r.returncode, r.stdout, r.stderr)
    ev = ev_path.read_text(encoding='utf-8')
    dn = (repo / 'logs' / f'{label}.done').read_text(encoding='utf-8')
    st = subprocess.run(['zsh', '-f', str(lanes / 'lanes-status.sh'), str(repo), label], env=base_env, capture_output=True, text=True)
    return r.returncode, ev, dn, st

# 6a. [P1] 架空のパスを含む警告 2 件 + NEEDS_FIX 本文 → 印・証跡・.done にそのパスが 1 文字も出ず、件数と種類だけが出る
#     証跡の「ログ」「作業場所」欄に入る一時フォルダ名と重ならないよう、実行ごとに固有の印を埋め込む
warn_tok = secrets.token_hex(8)
ws_mark, repo_mark, doc_mark, note_mark = (
    f'secret-workspace-{warn_tok}', f'internal-repo-{warn_tok}', f'AGENTS-{warn_tok}.md', f'extra-note-{warn_tok}.txt'
)
secret_p1 = f'/srv/{ws_mark}/{repo_mark}/{doc_mark}'
secret_p2 = f'/srv/{ws_mark}/{repo_mark}/{note_mark}'
rc, ev, dn, st = run_review('warn-nf-r1', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': f'Project doc {secret_p1} exceeds project_doc_max_bytes (32768)'}},
    {'type': 'item.completed', 'item': {'id': 'w2', 'type': 'error', 'message': f'Notice on {secret_p2}'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': f'- [P2] 修正が必要\n{checks_skip}\nVERDICT: NEEDS_FIX'}},
    {'type': 'turn.completed'},
))
pf_nf = (repo / 'logs' / 'warn-nf-r1.completion.json').read_text(encoding='utf-8')
assert rc == 0 and 'EXIT:0\nVERDICT: NEEDS_FIX\n' in dn and 'reason=' not in dn, (rc, dn)
assert '- Codex の警告 2 件（種類: project-doc-over-limit,other）\n' in ev and '判定なしの理由' not in ev, ev
for leaked in (secret_p1, secret_p2, ws_mark, repo_mark, doc_mark, note_mark):
    assert leaked not in pf_nf and leaked not in ev and leaked not in dn, (leaked, pf_nf, ev, dn)
assert st.returncode == 0 and st.stdout.startswith('DONE'), st.stdout

# 6b. 警告 1 件 + CLEAN 本文 → EXIT:0・VERDICT: CLEAN・証跡に件数と種類・パス非転記
rc, ev, dn, st = run_review('warn-clean-r1', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': f'{secret_p1} exceeds project_doc_max_bytes'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed'},
))
pf_cl = (repo / 'logs' / 'warn-clean-r1.completion.json').read_text(encoding='utf-8')
assert rc == 0 and 'EXIT:0\nVERDICT: CLEAN\n' in dn and '- Codex の警告 1 件（種類: project-doc-over-limit）\n' in ev, (rc, dn, ev)
for leaked in (secret_p1, ws_mark, repo_mark, doc_mark):
    assert leaked not in pf_cl and leaked not in ev and leaked not in dn, (leaked, pf_cl, ev, dn)

# 6c. 警告 + turn.completed 欠落（末尾 NEEDS_FIX でも NONE）→ EXIT:3・証跡と .done に理由・証跡に警告種類
rc, ev, dn, st = run_review('warn-noturn-r1', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'w1', 'type': 'error', 'message': 'AGENTS.md truncated'}},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': '- [P1] 指摘\nVERDICT: NEEDS_FIX'}},
))
assert rc == 3 and 'EXIT:3\nVERDICT: NONE\n' in dn and 'reason=no-turn-completed' in dn, (rc, dn)
assert '- 判定なしの理由: no-turn-completed\n' in ev and '- Codex の警告 1 件（種類: other）\n' in ev, ev
assert st.returncode == 13 and 'reason=no-turn-completed' in st.stdout, st.stdout

# 6d. turn.failed + 非 0 終了 → EXIT:1・理由が複数並び、自由文は出ない
rc, ev, dn, st = run_review('fail-turn-r1', jlines(
    {'type': 'turn.started'},
    {'type': 'turn.failed', 'error': {'message': '秘密の詳細メッセージ'}},
), rc=1)
assert rc == 1 and 'EXIT:1\nVERDICT: NONE\n' in dn and 'reason=turn-failed,no-turn-completed,rc-nonzero,empty-body' in dn, (rc, dn)
assert '- 判定なしの理由: turn-failed,no-turn-completed,rc-nonzero,empty-body\n' in ev, ev
assert '秘密の詳細メッセージ' not in ev and '秘密の詳細メッセージ' not in dn, (ev, dn)

# 6e. イベント列は完走（rc=0）だが本文の未閉鎖コード囲みで VERDICT: NONE → 理由は no-verdict-in-body（rc-nonzero にしない）
rc, ev, dn, st = run_review('unclosed-body-r1', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': '- [P2] 途切れ\n```ts\nconst a = 1'}},
    {'type': 'turn.completed'},
))
assert rc == 3 and 'reason=no-verdict-in-body' in dn and 'rc-nonzero' not in dn and '- 判定なしの理由: no-verdict-in-body\n' in ev, (rc, dn, ev)

# 6f. 最上位の error イベント → EXIT:3・VERDICT: NONE・理由 error-event
rc, ev, dn, st = run_review('top-error-r1', jlines(
    {'type': 'turn.started'},
    {'type': 'error', 'message': '転記しない最上位エラー'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': 'No issues found.'}},
    {'type': 'turn.completed'},
))
assert rc == 3 and 'EXIT:3\nVERDICT: NONE\n' in dn and 'reason=error-event' in dn and '- 判定なしの理由: error-event\n' in ev, (rc, dn, ev)
assert '転記しない最上位エラー' not in ev and '転記しない最上位エラー' not in dn, (ev, dn)

# 6g. [P3] 後回し票を書く予定がある回（round 3）でも、実行中に前回記録の本文が読めなくなったときは
#     followups-write-failed ではなく previous-record-unreadable になる（起動前の前回本文欠落チェックとは別の経路）
head_short = subprocess.check_output(['git', '-C', str(repo), 'rev-parse', '--short=12', 'HEAD'], text=True).strip()
(repo / 'logs' / 'prevread-r2.evidence.md').write_text(
    f'## Codex レビュー証跡（prevread-r2）\n- VERDICT: NEEDS_FIX\n- 実行: 2026-01-01 00:00:00 JST / 約 1 分 / EXIT:0\n- HEAD: {head_short} → {head_short} / 対象・条件の変更検出 0\n',
    encoding='utf-8',
)
(repo / 'logs' / 'prevread-r2.log').write_text(
    f'- [P2] 前回の軽微な指摘\n{checks_skip}\nVERDICT: NEEDS_FIX\n',
    encoding='utf-8',
)
rc, ev, dn, _ = run_review('prevread-r3', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': f'No issues found.\n{checks_skip}'}},
    {'type': 'turn.completed'},
), round_num=3, force=False, stub_run='rm -f logs/prevread-r2.log')
assert rc == 3 and 'EXIT:3\nVERDICT: NONE\n' in dn and 'reason=previous-record-unreadable' in dn and 'followups-write-failed' not in dn, (rc, dn)
assert '- 判定なしの理由: previous-record-unreadable\n' in ev and 'followups-write-failed' not in ev, ev
assert not (repo / 'logs' / 'prevread.followups.md').exists()

# 6h. [P3] 前回軽微指摘の後回し票保存に失敗したときは followups-write-failed になる
rc, _, _, _ = run_review('prevwrite-r2', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': f'- [P2] 前回の軽微な指摘\n{checks_skip}\nVERDICT: NEEDS_FIX'}},
    {'type': 'turn.completed'},
), round_num=2)
assert rc == 0
(repo / 'logs' / 'prevwrite.followups.md').mkdir()
rc, ev, dn, _ = run_review('prevwrite-r3', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': f'No issues found.\n{checks_skip}'}},
    {'type': 'turn.completed'},
), round_num=3, force=False)
assert rc == 3 and 'EXIT:3\nVERDICT: NONE\n' in dn and 'reason=followups-write-failed' in dn and 'previous-record-unreadable' not in dn, (rc, dn)
assert '- 判定なしの理由: followups-write-failed\n' in ev, ev

# 6i. [P3] 今回の P2/P3 後回し票保存（294行目付近の経路）に失敗したときも followups-write-failed になる
(repo / 'logs' / 'curwrite.followups.md').mkdir()
rc, ev, dn, _ = run_review('curwrite-r3', jlines(
    {'type': 'turn.started'},
    {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': f'- [P2] 今回の軽微な指摘\n{checks_skip}\nVERDICT: NEEDS_FIX'}},
    {'type': 'turn.completed'},
), round_num=3)
assert rc == 3 and 'EXIT:3\nVERDICT: NONE\n' in dn and 'reason=followups-write-failed' in dn and '- 判定なしの理由: followups-write-failed\n' in ev, (rc, dn, ev)
# 7. Issue #108: 判定行の後ろに CLI が付けた P3 だけの一覧（1 件だけ・2 件）がある本文 → ランチャを通しても EXIT:0・VERDICT: CLEAN。
#    同じ形で P2 が混ざれば NEEDS_FIX、一覧の後ろに別の文章があれば今までどおり EXIT:3・no-verdict-in-body
list_body = (lanes / 'tests/fixtures/codex-verdict/codex-list-p3-two.log').read_text(encoding='utf-8')
list_one = (lanes / 'tests/fixtures/codex-verdict/codex-list-p3-one.log').read_text(encoding='utf-8')
for name, text, want_rc, want in (
    ('list-one-r1', list_one, 0, 'EXIT:0\nVERDICT: CLEAN\n'),
    ('list-p3-r1', list_body, 0, 'EXIT:0\nVERDICT: CLEAN\n'),
    ('list-p2-r1', list_body.replace('- [P3] mapHeader', '- [P2] mapHeader'), 0, 'EXIT:0\nVERDICT: NEEDS_FIX\n'),
    ('list-tail-r1', list_body + '\n\nただし、もう一度見る。', 3, 'EXIT:3\nVERDICT: NONE\n'),
):
    rc, ev, dn, _ = run_review(name, jlines(
        {'type': 'turn.started'},
        {'type': 'item.completed', 'item': {'id': 'm1', 'type': 'agent_message', 'text': text}},
        {'type': 'turn.completed'},
    ))
    assert rc == want_rc and want in dn and ('reason=no-verdict-in-body' in dn) == (want_rc == 3), (name, rc, dn)
PY_ISSUE103
if (( issue103_rc == 0 )); then
  pass=$(( pass + 1 )); print -- "ok   issue103-codex-warning-and-reasons"
else
  fail=$(( fail + 1 )); print -- "FAIL issue103-codex-warning-and-reasons"
fi
# Issue #116: lanes_parse_review の埋め込み Python（PYREVIEW）が Python 3.7 で構文エラーにならないこと（:= を戻すと赤になること）
py37_rc=0
"$LANES_PY" -I - "$LANES_DIR/_common.sh" <<'PY_PARSE_REVIEW_PY37' || py37_rc=$?
import ast, pathlib, re, sys

text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
matches = re.findall(r"(?ms)<<'PYREVIEW'\n(.*?)\nPYREVIEW$", text)
assert len(matches) == 1 and "RESOLVED_PREVIOUS_BLOCKING" in matches[0], len(matches)
py_src = matches[0]

def is_py37_syntax(src):
    kw = {"feature_version": (3, 7)} if sys.version_info >= (3, 8) else {}
    try:
        tree = ast.parse(src, **kw)
    except SyntaxError:
        return False
    # Python 3.9 の ast.parse(..., feature_version=(3, 7)) は NamedExpr（:=）・位置専用引数・緩和デコレータを
    # SyntaxError にしない（3.10 以降では ast.parse 自体が拒否する）ため、AST ノードでも併せて拒否する。
    named_expr = getattr(ast, "NamedExpr", ())
    for node in ast.walk(tree):
        if named_expr and isinstance(node, named_expr):
            return False
        if isinstance(node, ast.arguments) and getattr(node, "posonlyargs", ()):
            return False
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            if any(not isinstance(d, (ast.Name, ast.Attribute, ast.Call)) for d in node.decorator_list):
                return False
    return True

assert is_py37_syntax(py_src), "PYREVIEW に Python 3.8 以上の構文がある"
assert not is_py37_syntax(py_src + "\n_probe = [m for line in lines if (m := line)]\n"), ":= を検出できていない"
PY_PARSE_REVIEW_PY37
if (( py37_rc == 0 )); then
  pass=$(( pass + 1 )); print -- "ok   pyreview-py37-syntax"
else
  fail=$(( fail + 1 )); print -- "FAIL pyreview-py37-syntax"
fi
print -- "---- $pass passed, $fail failed"
(( fail == 0 ))
