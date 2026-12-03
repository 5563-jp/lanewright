#!/bin/zsh -f
# Claude Code の Stop フック（lanes/hooks/claude-stop-watch-guard.sh）のテスト。
# 本物の見張りは使わず、--check の出力を返す偽の lanes-watch.sh と、一時ファイルのやりとりの記録だけで確かめる。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-stop-guard.XXXXXX")"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
hook="$LANES_DIR/hooks/claude-stop-watch-guard.sh"
count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# 偽の lanes-watch.sh: --check で GUARD_TEST_OUT の中身を出す（空なら何も出さずに失敗）
fake="$T/lanes-watch.sh"
print -r -- '#!/bin/zsh -f
[[ "$1" == --check ]] || exit 9
[[ -n "${GUARD_TEST_OUT:-}" ]] || exit 1
print -r -- "$GUARD_TEST_OUT"
[[ "$GUARD_TEST_OUT" == "WATCH OK"* ]] && exit 0 || exit 1' > "$fake"
export LANES_WATCH_GUARD_WATCH="$fake"
commander="$T/commander.jsonl"; other="$T/other.jsonl"
# 司令塔: Bash ツールで見張りを実行した記録（パスを引用符で囲んだ形）がある
print -r -- '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"zsh -f \"/kit/lanes/lanes-watch.sh\" --until-wake --max-hours 3"}}]}}' > "$commander"
# ほか: 見張りのコマンドを文中で言及しただけ（説明・手順の読み上げ）。実行はしていない
{ print -r -- '{"type":"user","message":{"content":"lanes-watch.sh --until-wake の使い方を教えて"}}'
  print -r -- '{"type":"assistant","message":{"content":[{"type":"text","text":"zsh -f lanes/lanes-watch.sh --until-wake をバックグラウンドで回す"},{"type":"tool_use","name":"Read","input":{"file_path":"lanes-watch.sh --until-wake"}}]}}'
  # Bash で中身を調べただけ（lanes-watch.sh が grep の引数）。見張りは起動していない
  print -r -- '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"grep -n -- \"--until-wake\" lanes/lanes-watch.sh"}}]}}'; } > "$other"
# 司令塔の別の形: cd の後に起動
direct="$T/direct.jsonl"
print -r -- '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cd /kit && ./lanes/lanes-watch.sh --interval 300 --until-wake"}}]}}' > "$direct"
# 行継続（\ と改行）の後に --until-wake、空白を含む引用パス、変数の代入つき
cont="$T/cont.jsonl"; spaced="$T/spaced.jsonl"
print -r -- '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"zsh -f lanes/lanes-watch.sh \\\n  --until-wake --max-hours 3"}}]}}' > "$cont"
print -r -- '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"LANES_RUNS_ROOT=/x zsh -f \"/Users/you/my kit/lanes/lanes-watch.sh\" --until-wake"}}]}}' > "$spaced"

cmd_jsonl() {
  local out="$1" cmd="$2"
  python3 -I - "$out" "$cmd" <<'PY'
import json, sys
out, cmd = sys.argv[1], sys.argv[2]
row = {"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash", "input": {"command": cmd}}]}}
with open(out, "w", encoding="utf-8") as f:
    f.write(json.dumps(row, ensure_ascii=False) + "\n")
PY
}
# Issue #1: 引用パス内の ; & |・エスケープ・括弧グループ・リダイレクト・先行コマンドの "$()"・コマンド置換
cmd_jsonl "$T/semi-dq.jsonl" 'zsh -f "/kit/dir;1/lanes/lanes-watch.sh" --until-wake'
cmd_jsonl "$T/semi-sq.jsonl" "zsh -f '/kit/dir;1&2|3/lanes/lanes-watch.sh' --until-wake"
cmd_jsonl "$T/semi-esc.jsonl" 'LANES_WATCH_HEARTBEAT=/kit/dir\;1/hb zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/semi-ansi.jsonl" "zsh -f \$'/kit/dir;1/lanes/lanes-watch.sh' --until-wake"
cmd_jsonl "$T/subshell-cd.jsonl" '(cd /kit && zsh -f lanes/lanes-watch.sh --until-wake)'
cmd_jsonl "$T/subshell-direct.jsonl" '(zsh -f lanes/lanes-watch.sh --until-wake)'
cmd_jsonl "$T/brace-group.jsonl" '{ zsh -f lanes/lanes-watch.sh --until-wake; }'
cmd_jsonl "$T/redir-mid.jsonl" '2>/dev/null zsh -f lanes/lanes-watch.sh </dev/null --until-wake'
cmd_jsonl "$T/dq-subst-semi.jsonl" 'MSG="$(printf '\''"'\'')" zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/cmd-subst.jsonl" 'pid=$(zsh -f lanes/lanes-watch.sh --until-wake & echo $!)'
# Issue #2: 前置きのコマンドとそのオプション・シェルのオプション・未知オプション（安全側）
cmd_jsonl "$T/env-i.jsonl" 'env -i PATH=/usr/bin:/bin zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/env-opts.jsonl" '/usr/bin/env -u VAR -C "/kit/a;b" --unset=OTHER zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/env-split.jsonl" 'env -S "zsh -f lanes/lanes-watch.sh --until-wake"'
cmd_jsonl "$T/eval-watch.jsonl" 'eval "zsh -f lanes/lanes-watch.sh --until-wake"'
cmd_jsonl "$T/nocorrect.jsonl" 'nocorrect zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/abbrev-until.jsonl" 'zsh -f lanes/lanes-watch.sh --until'
cmd_jsonl "$T/param-semi.jsonl" 'FOO=${Y//;/_} zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/param-dq-quote.jsonl" 'MSG="${FOO:-don'\''t;bar}" BAR=${Y//{/_} zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/func-then-run.jsonl" 'w() { echo noop; }; zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/subst-heredoc-then-run.jsonl" $'git commit -m "$(cat <<\'EOF\'\nfix (#1): don\'t drop watch\nEOF\n)" && zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/subst-heredoc-tab-run.jsonl" $'msg="$(cat <<-\'EOF\'\n\tfix (#1): don\'t drop\n\tEOF\n)" && zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/herestring-then-run.jsonl" $'cat <<< "(#1) don\'t"\nzsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/subst-two-heredocs-run.jsonl" $'msg="$(cat <<\'E1\'; cat <<\'E2\'\n(#1)\nE1\ndon\'t\nE2\n)" && zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/subst-nested-heredoc-run.jsonl" $'msg="$(echo "$(cat <<\'E1\'\n(#1) don\'t\nE1\n)" && cat <<\'E2\'\n(#2) can\'t\nE2\n)" && zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/backtick-heredoc-run.jsonl" $'msg=`cat <<\'EOF\'\n(#1) don\'t\nEOF\n` && zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/commit-heredoc-only.jsonl" $'git commit -m "$(cat <<\'EOF\'\ndocs: `lanes-watch.sh --until-wake` の説明を追加\nEOF\n)"'
cmd_jsonl "$T/pr-heredoc-only.jsonl" $'gh pr create --title "fix" --body "$(cat <<\'EOF\'\n- `zsh -f lanes/lanes-watch.sh --until-wake` を確認\nEOF\n)"'
cmd_jsonl "$T/empty-arg-then-run.jsonl" "bash -c '' && zsh -f lanes/lanes-watch.sh --until-wake"
python3 -I - "$T/bad-input-then-run.jsonl" <<'PY'
import json, sys
bad_tr = sys.argv[1]
with open(bad_tr, "w", encoding="utf-8") as f:
    f.write(json.dumps({"type": "assistant", "message": "not-a-dict"}) + "\n")
    f.write(json.dumps({"type": "assistant", "message": {"content": [
        {"type": "tool_use", "name": "Bash", "input": "not-a-dict"},
        {"type": "tool_use", "name": "Bash", "input": {"command": "zsh -f lanes/lanes-watch.sh --until-wake"}},
    ]}}, ensure_ascii=False) + "\n")
PY
# r2: 関数の本体の中の起動は、定義だけでも「起動あり」と数える（呼んだかを追わない。定義だけの形は受け入れる）
cmd_jsonl "$T/func-def-call.jsonl" 'start_watch() { zsh -f lanes/lanes-watch.sh --until-wake; }; start_watch'
cmd_jsonl "$T/func-case-brace-run.jsonl" 'f() { case foo in x) :;; {) :;; esac; }; zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/func-def-only.jsonl" 'w() { zsh -f lanes/lanes-watch.sh --until-wake; }'
cmd_jsonl "$T/func-keyword-def-only.jsonl" 'function w { zsh -f lanes/lanes-watch.sh --until-wake; }'
# r2: 終わりの印の行が見つからない << はヒアドキュメントとして扱わない（$[ ] の算術式）・(( )) の中の << は読まない
cmd_jsonl "$T/arith-bracket-run.jsonl" $'n=$[1 << 2\n]; zsh -f lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/arith-paren-run.jsonl" $'n=$((1 << 2\n)) && zsh -f lanes/lanes-watch.sh --until-wake\n2'
# r2: 引用していないヒアドキュメントの本文の置換は実行される。シェルが標準入力から読む本文も実行される
cmd_jsonl "$T/heredoc-unquoted-subst.jsonl" $'msg="$(cat <<EOF\nrun $(zsh -f lanes/lanes-watch.sh --until-wake)\nEOF\n)"'
cmd_jsonl "$T/heredoc-unquoted-backtick.jsonl" $'cat <<EOF\nrun `zsh -f lanes/lanes-watch.sh --until-wake`\nEOF'
cmd_jsonl "$T/heredoc-to-shell.jsonl" $'zsh -f <<\'EOF\'\nzsh -f lanes/lanes-watch.sh --until-wake\nEOF'
cmd_jsonl "$T/herestring-to-shell.jsonl" "bash <<< 'zsh -f lanes/lanes-watch.sh --until-wake'"
# r2: シェルの実行の有効・無効は、オペランドの時点の最後の状態で決める
cmd_jsonl "$T/noexec-then-plus-n.jsonl" "zsh -o NOEXEC +n -c 'zsh -f lanes/lanes-watch.sh --until-wake'"
cmd_jsonl "$T/n-then-plus-o.jsonl" 'zsh -n +o no_exec lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/wrappers.jsonl" 'command -p exec -a watch nice -n 10 time -p zsh -f lanes/lanes-watch.sh --until-wake >/dev/null 2>&1 &'
cmd_jsonl "$T/sh-opt-o.jsonl" 'zsh -f -o pipefail lanes/lanes-watch.sh --until-wake'
cmd_jsonl "$T/sh-opt-c.jsonl" 'zsh -fc "cd /kit && ./lanes/lanes-watch.sh --until-wake"'
cmd_jsonl "$T/sh-c-then-f.jsonl" 'zsh -c -f "zsh -f \"/kit/a;b/lanes/lanes-watch.sh\" --until-wake"'
cmd_jsonl "$T/wrap-unknown.jsonl" 'env --unknown-flag val -i zsh -f lanes/lanes-watch.sh --until-wake'
# 取り違え防止: 括弧や env -i 付きの grep・文字列出力・--check・構文検査・場所確認・コメント・ヒアドキュメント
python3 -I - "$T/non-watch.jsonl" <<'PY'
import json, sys
cmds = [
    '(env -i grep -n -- "--until-wake" "/kit/a;b/lanes/lanes-watch.sh")',
    'echo "zsh -f lanes/lanes-watch.sh --until-wake"',
    'echo --until-wake > lanes-watch.sh',
    'zsh -f lanes/lanes-watch.sh --check',
    'zsh -f lanes/lanes-watch.sh && echo --until-wake',
    'zsh -f lanes/lanes-watch.sh -- --until-wake',
    'command -v lanes/lanes-watch.sh --until-wake',
    'command -pv lanes-watch.sh --until-wake',
    'zsh -fn lanes/lanes-watch.sh --until-wake',
    'zsh -o noexec lanes/lanes-watch.sh --until-wake',
    'zsh -o no_exec lanes/lanes-watch.sh --until-wake',
    'zsh -o NOEXEC lanes/lanes-watch.sh --until-wake',
    'zsh -ono_exec lanes/lanes-watch.sh --until-wake',
    'zsh -s lanes/lanes-watch.sh --until-wake',
    '# zsh -f lanes/lanes-watch.sh --until-wake',
    'echo ok # ; zsh -f lanes/lanes-watch.sh --until-wake',
    "cat <<'EOF' > /dev/null\nzsh -f lanes/lanes-watch.sh --until-wake\nEOF",
    "msg=\"$(cat <<-'EOF'\n\t`zsh -f lanes/lanes-watch.sh --until-wake`\n\tEOF\n)\"",
    "msg=\"$(echo \"$(cat <<'EOF'\n`zsh -f lanes/lanes-watch.sh --until-wake`\nEOF\n)\")\"",
    'cat <<< "zsh -f lanes/lanes-watch.sh --until-wake"',
    "msg=`cat <<'EOF'\n\\`zsh -f lanes/lanes-watch.sh --until-wake\\`\nEOF\n`",
    'env -S "grep --" lanes/lanes-watch.sh --until-wake',
    'eval "echo lanes-watch.sh --until-wake"',
    'zsh +o exec lanes/lanes-watch.sh --until-wake',
    "zsh -c ':' <<'EOF'\nzsh -f lanes/lanes-watch.sh --until-wake\nEOF",
    "cat <<EOF\nzsh -f lanes/lanes-watch.sh --until-wake\nEOF",
    "env -S 'echo `zsh -f lanes/lanes-watch.sh --until-wake`'",
    'zsh -f lanes/lanes-watch.sh --u --check',
    'zsh -f lanes/lanes-watch.sh --u --help',
    'zsh -f lanes/lanes-watch.sh --until-wake -h',
    'echo ${Y:-; zsh -f lanes/lanes-watch.sh --until-wake ;}',
    'zsh -f lanes/lanes-watch.sh -u',
    'zsh -f lanes/lanes-watch.sh --until=1',
    "bash -c ''",
    'zsh -f "" lanes/lanes-watch.sh --until-wake',
    "sh -c '' ''",
    'zsh -fc "grep -- --until-wake lanes/lanes-watch.sh"',
    'echo $(zsh -f lanes/lanes-watch.sh --until-wake',
    'zsh -f "lanes/lanes-watch.sh --until-wake',
]
with open(sys.argv[1], "w", encoding="utf-8") as f:
    for c in cmds:
        row = {"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash", "input": {"command": c}}]}}
        f.write(json.dumps(row, ensure_ascii=False) + "\n")
PY
dead_running=$'WATCH DEAD\nLANES RUNNING 2（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 0 件'
dead_waiting=$'WATCH STALE age=1200 pid=5\nLANES RUNNING 0（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 1 件'
dead_idle=$'WATCH DEAD\nLANES RUNNING 0（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 0 件'
ok_running=$'WATCH OK age=30 pid=5\nLANES RUNNING 2（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 1 件'

# <期待 block|none> <説明> <transcript> <stop_hook_active> <--check の出力>
case_run() {
  local want="$1" name="$2" tr="$3" active="$4" out="$5" got rc=0
  got="$(print -r -- "{\"session_id\":\"s\",\"transcript_path\":\"$tr\",\"stop_hook_active\":$active}" | GUARD_TEST_OUT="$out" zsh -f "$hook")" || rc=$?
  (( rc == 0 )) || fail "$name: フックが 0 以外で終わった（$rc）"
  if [[ "$want" == block ]]; then
    print -r -- "$got" | python3 -I -c 'import json,sys
d=json.load(sys.stdin); assert d["decision"]=="block" and "--until-wake" in d["reason"]' 2>/dev/null || fail "$name: 止めていない（出力: $got）"
  else
    [[ -z "$got" ]] || fail "$name: 止めるべきでないのに出力がある（$got）"
  fi
  pass "$name"
}
case_run block "司令塔のセッションで見張りが死に、レーンが動いていれば止める" "$commander" false "$dead_running"
case_run block "見張りが古く、次工程待ちがあれば止める" "$commander" false "$dead_waiting"
case_run block "cd の後に起動した見張りも司令塔として見る" "$direct" false "$dead_running"
case_run block "行継続の後の --until-wake も見張りの起動として見る" "$cont" false "$dead_running"
case_run block "空白を含む引用パス・変数の代入つきの起動も見る" "$spaced" false "$dead_running"
case_run block "二重引用のパスに ; を含む起動も見る（#1）" "$T/semi-dq.jsonl" false "$dead_running"
case_run block "単一引用のパスに ; & | を含む起動も見る（#1）" "$T/semi-sq.jsonl" false "$dead_running"
case_run block "バックスラッシュで ; をエスケープしたパスの起動も見る（#1）" "$T/semi-esc.jsonl" false "$dead_running"
case_run block "ANSI-C 引用のパスに ; を含む起動も見る（#1）" "$T/semi-ansi.jsonl" false "$dead_running"
case_run block "サブシェルの括弧グループ内の cd && 起動も見る（#1）" "$T/subshell-cd.jsonl" false "$dead_running"
case_run block "サブシェルの括弧で直接包んだ起動も見る（#1）" "$T/subshell-direct.jsonl" false "$dead_running"
case_run block "波括弧グループ内の起動も見る（#1）" "$T/brace-group.jsonl" false "$dead_running"
case_run block "先頭や途中にリダイレクトがある起動も見る（#1）" "$T/redir-mid.jsonl" false "$dead_running"
case_run block "二重引用内のコマンド置換に引用符があっても起動を見る（#1）" "$T/dq-subst-semi.jsonl" false "$dead_running"
case_run block "コマンド置換の中で起動した見張りも見る（#1）" "$T/cmd-subst.jsonl" false "$dead_running"
case_run block "env -i と変数代入つきの起動も見る（#2）" "$T/env-i.jsonl" false "$dead_running"
case_run block "パス付き env と値を取るオプション（-u / -C）つきの起動も見る（#2）" "$T/env-opts.jsonl" false "$dead_running"
case_run block "env -S の文字列展開による起動も見る（#2）" "$T/env-split.jsonl" false "$dead_running"
case_run block "command -p / exec -a / nice -n / time -p を重ねた起動も見る（#2）" "$T/wrappers.jsonl" false "$dead_running"
case_run block "シェルの値を取るオプション（-o pipefail）つきの起動も見る（#2）" "$T/sh-opt-o.jsonl" false "$dead_running"
case_run block "シェルの -fc によるコマンド文字列の起動も見る（#1・#2）" "$T/sh-opt-c.jsonl" false "$dead_running"
case_run block "シェルの -c の後に -f が続く起動も見る（#1・#2）" "$T/sh-c-then-f.jsonl" false "$dead_running"
case_run block "前置きに未知のオプションがある迷う書き方は安全側で止める（#2）" "$T/wrap-unknown.jsonl" false "$dead_running"
case_run block "eval によるコマンド文字列の起動も見る" "$T/eval-watch.jsonl" false "$dead_running"
case_run block "zsh の nocorrect 前置き付きの起動も見る" "$T/nocorrect.jsonl" false "$dead_running"
case_run block "argparse が受け付ける省略形 --until での起動も見る" "$T/abbrev-until.jsonl" false "$dead_running"
case_run block '${...} の中の ; で区切らず後続の起動を見る' "$T/param-semi.jsonl" false "$dead_running"
case_run block '二重引用内の ${...} の単一引用や裸の { で壊れず後続の起動を見る' "$T/param-dq-quote.jsonl" false "$dead_running"
case_run block "関数の定義の後に実際に起動していれば止める" "$T/func-then-run.jsonl" false "$dead_running"
case_run block 'コマンド置換内のヒアドキュメント本文に (#1) や単一引用があっても後続の起動を見る' "$T/subst-heredoc-then-run.jsonl" false "$dead_running"
case_run block 'コマンド置換内の <<- ヒアドキュメントの後続の起動も見る' "$T/subst-heredoc-tab-run.jsonl" false "$dead_running"
case_run block '<<< ヒアストリングをヒアドキュメントと混同せず後続行の起動を見る' "$T/herestring-then-run.jsonl" false "$dead_running"
case_run block 'コマンド置換内の同一行 2 つのヒアドキュメントの後続の起動も見る' "$T/subst-two-heredocs-run.jsonl" false "$dead_running"
case_run block '入れ子のコマンド置換内のヒアドキュメントの後続の起動も見る' "$T/subst-nested-heredoc-run.jsonl" false "$dead_running"
case_run block 'バッククォート置換内のヒアドキュメントの後続の起動も見る' "$T/backtick-heredoc-run.jsonl" false "$dead_running"
case_run block "bash -c '' の空の語の後に、同じ呼び出しで本物の起動があれば止める" "$T/empty-arg-then-run.jsonl" false "$dead_running"
case_run block "関数を定義して同じ呼び出しで呼んだ起動を見る（r2）" "$T/func-def-call.jsonl" false "$dead_running"
case_run block '関数の本体の case のパターン {) で、後ろの起動を捨てない（r2）' "$T/func-case-brace-run.jsonl" false "$dead_running"
case_run block "関数を定義しただけでも本体の起動を数える（受け入れる形）" "$T/func-def-only.jsonl" false "$dead_running"
case_run block "function で定義しただけでも本体の起動を数える（受け入れる形）" "$T/func-keyword-def-only.jsonl" false "$dead_running"
case_run block '終わりの印の行が無い << は捨てず、$[ ] の後ろの起動を見る（r2）' "$T/arith-bracket-run.jsonl" false "$dead_running"
case_run block '$(( )) の中の << はヒアドキュメントと読まない（r2）' "$T/arith-paren-run.jsonl" false "$dead_running"
case_run block '引用していないヒアドキュメントの本文の $( ) の起動を見る（r2）' "$T/heredoc-unquoted-subst.jsonl" false "$dead_running"
case_run block '引用していないヒアドキュメントの本文のバッククォートの起動を見る（r2）' "$T/heredoc-unquoted-backtick.jsonl" false "$dead_running"
case_run block "シェルに渡したヒアドキュメントの本文の起動を見る" "$T/heredoc-to-shell.jsonl" false "$dead_running"
case_run block "シェルに渡したヒアストリングの起動を見る" "$T/herestring-to-shell.jsonl" false "$dead_running"
case_run block "-o NOEXEC の後ろの +n で実行が戻る起動を見る（r2）" "$T/noexec-then-plus-n.jsonl" false "$dead_running"
case_run block "-n の後ろの +o no_exec で実行が戻る起動を見る（r2）" "$T/n-then-plus-o.jsonl" false "$dead_running"
case_run block "input や message が辞書でない要素の後に本物の起動があれば止める" "$T/bad-input-then-run.jsonl" false "$dead_running"
case_run none "git commit のヒアドキュメント本文内のバッククォート記述は止めない" "$T/commit-heredoc-only.jsonl" false "$dead_running"
case_run none "gh pr create のヒアドキュメント本文内のバッククォート記述は止めない" "$T/pr-heredoc-only.jsonl" false "$dead_running"
case_run none "括弧や env -i 付きの grep・構文検査・場所確認・コメント・ヒアドキュメントは止めない" "$T/non-watch.jsonl" false "$dead_running"
case_run none "見張りが生きていれば止めない" "$commander" false "$ok_running"
case_run none "動いているレーンも次工程待ちも無ければ止めない" "$commander" false "$dead_idle"
case_run none "見張りを文中で言及した・grep で中身を調べただけのセッションは止めない" "$other" false "$dead_running"
case_run none "止めた後の 2 回目（stop_hook_active）は止めない" "$commander" true "$dead_running"
case_run none "やりとりの記録が無ければ止めない" "$T/no-such.jsonl" false "$dead_running"
case_run none "--check が何も返さなければ止めない" "$commander" false ""
ln -s "$commander" "$T/link.jsonl"
case_run none "やりとりの記録が symlink なら読まない" "$T/link.jsonl" false "$dead_running"
rc=0; got="$(print -r -- 'こわれた入力' | GUARD_TEST_OUT="$dead_running" zsh -f "$hook")" || rc=$?
(( rc == 0 )) && [[ -z "$got" ]] || fail "壊れた入力で止めた・失敗した"
pass "壊れた入力では止めない"
print -r -- "PASS: stop guard（$count 件）"
