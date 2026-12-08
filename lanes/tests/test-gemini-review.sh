#!/bin/zsh -f
# Gemini レビューランチャ（run-gemini-review.sh）のテスト。本物の agy・外部サービスは使わない（偽の agy: tests/stubs/agy）。
# この中で構成（LANES_TOOLS）を自分で固定するので、呼び出し元の構成には左右されない。全データを一時領域に置く。
# 確かめること:
#   1. 構成に gemini が無ければ exit 2・.done あり・agy を起動しない。本体 checkout・オプションの足りない agy・誤った GEMINI_REVIEW_DENY でも起動しない
#      Gemini で実装したもの（logs/ の lane=gemini・--impl-engine gemini）は直接呼んでも起動しない（再利用より前。記録は変えない）。
#      実装の記録（.pid）を読めない・リンクのときも、実装元が分からないので起動しない
#   2. agy に --sandbox / --settings（permissions.deny の固定の一覧 + GEMINI_REVIEW_DENY）/ --mode plan / stream-json / --print-timeout /
#      --add-dir（scratch）を渡し、ANTIGRAVITY_HEADLESS=true・git の通信止め・GIT_OPTIONAL_LOCKS=0 の環境で起動する。
#      --model / --effort は空なら付けない。.pid（lane=gemini-review）と証跡にモデルと effort が残る。
#      作業ツリーの中の仮想環境（.venv）を有効にしたシェルから起動しても、親の補助処理は作業ツリーの外の python3 を使う
#      （入口の run-review.sh / run-impl.sh から起動したときの起動前点検・chk-run.sh --query も、入口で決めたものを選び直さずに使う）。
#      PATH の python3 が選び直す shim でも、shim ではなく実体（sys.executable の実パス）を固定する
#   3. 終了コード 0 でも result.status が ERROR・空の応答・result が無い・JSON の破損なら EXIT:3・VERDICT: NONE（本文・エラーの本文の VERDICT は拾わない）
#   4. 禁止の道具（ファイルを書く道具・MCP・ブラウザ・Web・ワークフロー）や質問の道具（ask_*）を使ったら EXIT:4・VERDICT: NEEDS_FIX
#   5. 作業ツリーの変更・git の制御ファイルの変更・再利用の記録の偽造を検出して不合格（EXIT:4）。制御ファイルの変更の後は git を呼ばない
#   6. review-dedup の連携: r1 full → r2 delta、同じ HEAD は前回の結果を使う（--force で回す）、前回 NEEDS_FIX の引き継ぎ、
#      round 3 以降の P2/P3 の後回し票、LANES_REVIEW_REQUIRE_CHECKS=1 と chk-run.sh の記録の使い回し。記録にレビュー役（gemini）が残る
#      役を変えた回は前回 NEEDS_FIX でも全体を見る（前回の指摘は引き継ぐ）。対象リポの同じ名前のモジュールを親の Python が読まない。
#      最終の VERDICT 行が無い応答は、round 3 以降・必須検証の使い回し・P2 だけでも EXIT:3・NONE（後回し・昇格・記録の保存をしない）
#   7. 一時エラーは 1 回だけやり直す（残り時間だけを渡す。残りが 1 割未満ならやり直さない。やり直しも親が固定した指示書を渡す）。
#      記録の原本は実行ごとに新しい置き場所に作り、写せなかった回の原本を起動し直しで消さない。実行中の logs/ の写しは子が動いている間に出る。
#      出力が止まれば EXIT:8。--dry-run は記録を作らず agy を起動しない（既存のリンクの先も書かない）
#   8. 必須検証の成功を確かめない CLEAN は NEEDS_FIX。監査・判定は子から書けない原本で行い、子が logs/ の記録を書き換えても効かない。
#      拒否の一覧を変えたら同じ HEAD でもレビューし直す。子の git は作業場所から管理フォルダを見つける（.git ごと写したコピーは元を指すので、
#      git archive HEAD を mktemp -d の新しいフォルダへ展開して git init する）。logs/ 以外に未 commit の変更・未追跡のファイル、
#      サブモジュールがあれば起動しない（logs/ だけの変更なら起動する）。
#      作者名・メールが利用者の共通設定にあっても、親が照合して件数と一致しない commit の番号だけを渡す（作者の設定を変えたら照合し直す）。
#      範囲の commit の一覧・変更統計・各 commit の変更パスと混入の点検は親が埋め込み、テンプレの履歴・作者の確認の項目はそれを参照する文に
#      差し替える（full・delta とも。案件固有の指示は書き換えない）
#   9. 混入の点検（review-history-inspect.py）は、変更時点の .gitignore と生のパスで照合し、規則に反する混入・要確認候補（名前・大きさ・前から追跡している無視対象の変更）・
#      判定できなかったものを分ける（マージ自体の変更も含む。正規の run-*.sh・例外で許可した見本・削除は数えない）。
#      3.11 以前の python3 でも同じ結果で動く（無ければ LANES_PARTIAL）
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-gemini-review.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
H="$T/home"; mkdir -p "$H/.gemini/antigravity-cli" "$H/.config"
STUBS="$LANES_DIR/tests/stubs"
# 呼び出し元の設定を持ち込まない（LANES_ / STUB_ / GEMINI_ で始まる変数・git の追跡出力・CLI のパス・モデル指定・chk-run の記録の場所を外す）
for v in ${(k)parameters[(I)LANES_*]} ${(k)parameters[(I)CHK_*]} ${(k)parameters[(I)STUB_*]} ${(k)parameters[(I)GEMINI_*]} \
    ${(k)parameters[(I)GIT_TRACE*]} ${(k)parameters[(I)GIT_DEBUG*]} GIT_CURL_VERBOSE \
    CLAUDE_BIN CODEX_BIN CLAUDE_MODEL CODEX_MODEL CLAUDE_EFFORT CODEX_EFFORT CLAUDE_IMPL_PERMISSION_MODE CLAUDE_IMPL_ALLOWED_TOOLS \
    CODEX_IMPL_SANDBOX CODEX_REVIEW_SANDBOX XDG_CONFIG_HOME XDG_STATE_HOME; do
  unset "$v" 2>/dev/null || true
done
LANES_DIR="${0:A:h:h}"
export HOME="$H" PATH="$STUBS:$PATH" LANES_CONF="$T/no-such.conf" LANES_NOTIFY=0 LANES_TOOLS="claude codex gemini"
export LANES_SCRATCH_ROOT="$T/scratch" TMPDIR="$T/" LANES_SCRATCH="$T" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$T/state"
export CLAUDE_BIN="$STUBS/claude" CODEX_BIN="$STUBS/codex" GEMINI_BIN="$STUBS/agy"
export CHK_CACHE="$T/chk-cache/passed.tsv" PYTHONPYCACHEPREFIX="$T/pycache"
export GEMINI_POLL_SEC=1 GEMINI_IDLE_GRACE=5 GEMINI_IDLE_RESUME_GRACE=5 GEMINI_NOOUTPUT_SEC=30 GEMINI_REVIEW_PRINT_TIMEOUT=20s
export STUB_LOG="$T/stub.jsonl"; : > "$STUB_LOG"
# 必須検証の仕組みが無い一時リポなので、成功行は NA（該当なし）で書く（成功行の無い CLEAN は NEEDS_FIX になる）
CLEAN=$'問題なし\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN'

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

newrepo() {   # <名前> → base（本体 checkout）と wt（linked worktree）を作る。logs/ は git に無視されている
  base="$T/base-$1"; wt="$T/wt-$1"
  git init -q -b main "$base"; lanes_test_assert_repo "$base"
  print -r -- 'logs/' > "$base/.gitignore"; print -r -- "元の内容 $1" > "$base/a.txt"
  git -C "$base" add -A
  git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
  git -C "$base" worktree add -q -b "feat/$1" "$wt"
  git -C "$wt" config user.name "Test User"; git -C "$wt" config user.email you@example.com; git -C "$wt" config commit.gpgSign false
  git -C "$wt" update-ref refs/remotes/origin/develop HEAD
}
change() { print -r -- "$1" >> "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm "test: $1"; }
print -r -- '担当の変更を確かめる（案件固有の目印）。' > "$T/prompt.md"
# <期待の終了コード> <label> [引数...]: run-gemini-review.sh を本物の起動で回す（偽の agy）。偽の CLI の記録は起動のたびに空にする
# （指示書は GRV_PROMPT があればそれ、無ければ $T/prompt.md）
grv() {
  local want="$1" label="$2" rc=0; shift 2
  : > "$STUB_LOG"
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "${GRV_PROMPT:-$T/prompt.md}" "$label" "$@" > "$T/out" 2>&1 || rc=$?
  (( rc == want )) || { cat "$T/out" >&2; fail "$label: 終了コード expected=$want got=$rc"; }
}
has() { grep -qF -- "$2" "$1" || { cat "$1" >&2; fail "${1:t} に「$2」が無い"; }; }
hasnt() { if grep -qF -- "$2" "$1"; then cat "$1" >&2; fail "${1:t} に「$2」がある"; fi; }
calls() { python3 -I -c 'import json, sys
print(sum(1 for l in open(sys.argv[1], encoding="utf-8") if l.strip() and "-p" in json.loads(l)["args"]))' "$STUB_LOG"; }
# 直前の起動で agy に渡した引数・環境を Python で確かめる（<説明> <Python の式の並び>。a = 引数、env = 環境、s = 設定）
argcheck() {
  local what="$1"; shift
  python3 -I - "$STUB_LOG" "$@" <<'PY' || { cat "$STUB_LOG" >&2; fail "$what"; }
import json, sys
runs = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
runs = [r for r in runs if "-p" in r["args"]]
assert runs, "agy の -p の呼び出しが無い"
a, env = runs[-1]["args"], runs[-1]["env"]
s = json.loads(a[a.index("--settings") + 1])
for expr in sys.argv[2:]:
    assert eval(expr), expr
PY
}

# ---- 1. 起動しない場面 ----
newrepo off
LANES_TOOLS="claude codex" grv 2 off1
has "$T/out" 'この構成では使えない'
has "$wt/logs/off1.done" 'EXIT:2'
[[ "$(calls)" == 0 ]] || fail "gemini の無い構成で agy を起動した"
pass "構成に gemini が無ければ exit 2・.done（EXIT:2）・agy 未起動"
wt="$base" grv 2 main1
has "$T/out" '本体 checkout'
[[ "$(calls)" == 0 ]] || fail "本体 checkout で agy を起動した"
pass "本体 checkout（.git がフォルダ）では起動しない"
STUB_AGY_HELP=$'--sandbox\n--settings\n--model' grv 2 help1   # --model はあるが --mode は無い（部分一致で通さない）
has "$T/out" '--mode に未対応'
has "$wt/logs/help1.done" 'EXIT:2'
[[ "$(calls)" == 0 ]] || fail "--mode の無い agy を起動した"
pass "agy --help に --mode が無ければ起動しない（--model だけでは通さない。--sandbox / --settings / --mode を語単位で確かめる）"
GEMINI_REVIEW_DENY=$'bad\nname' grv 2 deny-bad
has "$T/out" 'GEMINI_REVIEW_DENY'
[[ "$(calls)" == 0 ]] || fail "誤った GEMINI_REVIEW_DENY で agy を起動した"
pass "制御文字の入った GEMINI_REVIEW_DENY は exit 2（起動しない）"
# Gemini で実装したもの（logs/ の .pid に lane=gemini・--impl-engine gemini）は、run-gemini-review.sh を直接呼んでも起動しない。
# 前回の結果の再利用（同じ HEAD の省略）より前に止め、再利用の記録は変えない
newrepo self
STUB_AGY_RESPONSE="$CLEAN" grv 0 self-r1
saved="$(<"$wt/logs/.self.review-state")"
print -r -- $'pid=999999\nlane=gemini' > "$wt/logs/gimpl.pid"
STUB_AGY_RESPONSE="$CLEAN" grv 2 self-r1
has "$T/out" 'Gemini で実装したもの'
hasnt "$T/out" '同じ head をもう一度レビューしない'
has "$wt/logs/self-r1.done" 'EXIT:2'
[[ "$(calls)" == 0 ]] || fail "Gemini で実装したものなのに agy を起動した"
[[ "$(<"$wt/logs/.self.review-state")" == "$saved" ]] || fail "自己レビューを拒否したのに再利用の記録を変えた"
mv "$wt/logs/gimpl.pid" "$T/gimpl.pid.save"
STUB_AGY_RESPONSE="$CLEAN" grv 2 self-r2 --impl-engine gemini
has "$T/out" 'Gemini で実装したもの'
[[ "$(calls)" == 0 ]] || fail "--impl-engine gemini なのに agy を起動した"
STUB_AGY_RESPONSE="$CLEAN" grv 2 self-r2 --impl-engine other
has "$T/out" '--impl-engine は claude|gemini|codex'
pass "Gemini で実装したもの（logs/ の lane=gemini・--impl-engine gemini）は直接呼んでも exit 2（再利用・起動より前。記録は変えない）"
# 実装の記録（.pid）を読めない・普通のファイルでないときは、実装元が分からないので Gemini 実装と同じに扱う（迷ったら Gemini に回さない）
print -r -- $'pid=999999\nlane=claude' > "$wt/logs/unread.pid"; chmod 000 "$wt/logs/unread.pid"   # 読めれば Gemini 実装ではない中身
STUB_AGY_RESPONSE="$CLEAN" grv 2 self-r3
has "$T/out" '実装元が分からない'
[[ "$(calls)" == 0 ]] || fail "読めない実装の記録があるのに agy を起動した"
chmod 644 "$wt/logs/unread.pid"; rm -f -- "$wt/logs/unread.pid"
ln -s /dev/null "$wt/logs/link.pid"
STUB_AGY_RESPONSE="$CLEAN" grv 2 self-r3
[[ "$(calls)" == 0 ]] || fail "リンクの実装の記録があるのに agy を起動した"
rm -f -- "$wt/logs/link.pid"
pass "実装の記録（logs/ の .pid）を読めない・リンクのときは、実装元が分からないので Gemini でレビューしない（exit 2）"

# ---- 2. 正常な起動: 引数・設定・環境・記録 ----
newrepo ok
GEMINI_MODEL=model-g GEMINI_EFFORT=medium STUB_AGY_RESPONSE="$CLEAN" grv 0 basic
argcheck "agy に読み取り専用の引数・設定・環境が渡っていない" \
  '"--sandbox" in a' 'a[a.index("--mode") + 1] == "plan"' \
  'a[a.index("--output-format") + 1] == "stream-json"' 'a[a.index("--print-timeout") + 1] == "20s"' \
  'a[a.index("--model") + 1] == "model-g"' 'a[a.index("--effort") + 1] == "medium"' \
  'a[a.index("--add-dir") + 1] == env["LANES_SCRATCH"] and "/scratch/" in env["LANES_SCRATCH"]' \
  'set(["mcp(*)", "write_to_file", "replace_file_content", "multi_replace_file_content", "sed_file", "notebook_edit", "notebook_execution", "delete_knowledge", "generate_image", "invoke_subagent", "define_subagent", "manage_subagents", "browser_subagent", "open_browser_url", "read_url_content", "search_web", "schedule", "run_workflow"]) <= set(s["permissions"]["deny"])' \
  's["allowNonWorkspaceAccess"] is False and s["enableTerminalSandbox"] is True and s["modelProvider"] == "" and s["useG1Credits"] is False' \
  's["toolPermission"] == "proceed-in-sandbox"' \
  'isinstance(s["permissions"]["allow"], list) and all(isinstance(x, str) and x.startswith("read_file(/") and x.endswith(")") for x in s["permissions"]["allow"])' \
  'env["ANTIGRAVITY_HEADLESS"] == "true" and env["GIT_ALLOW_PROTOCOL"] == "lanes-no-transport" and env["GIT_OPTIONAL_LOCKS"] == "0"' \
  'env["TMPDIR"].rstrip("/") == env["LANES_SCRATCH"] and env["LANES_SCRATCH"].endswith("/work")' \
  'env["GIT_CONFIG_GLOBAL"] == env["LANES_SCRATCH"][:-len("/work")] + "/gitconfig"' \
  'env["GIT_DIR"] is None and env["GIT_WORK_TREE"] is None' \
  'a.index("-p") == len(a) - 2'
pass "agy に --sandbox / --settings（固定の拒否の一覧）/ --mode plan / stream-json / --print-timeout / --add-dir（scratch の work/ だけ）と --model / --effort を渡す。GIT_DIR / GIT_WORK_TREE は渡さない"
argcheck "プロンプトの中身が違う" \
  '"レビュー本線（Gemini）" in a[-1] and "レビュー本線（Claude）" not in a[-1]' \
  '"案件固有の目印" in a[-1] and "# レビューの出し方（必須）" in a[-1] and "## 重さの決め方（必須）" in a[-1]' \
  '"ask_ で始まるもの" in a[-1] and "一時ファイルの置き場所" in a[-1]' \
  'a[-1].rstrip().endswith("VERDICT: NEEDS_FIX")'
pass "プロンプトは Claude レビューのテンプレ（役名を Gemini に）+ 案件固有の指示 + Codex と同じレビューの出し方 + 読み取り専用の約束"
L="$wt/logs"
has "$L/basic.done" 'VERDICT: CLEAN'; has "$L/basic.done" 'EXIT:0'
has "$L/basic.evidence.md" '## Gemini レビュー証跡（basic）'
has "$L/basic.evidence.md" '- モデル: model-g / effort medium'
has "$L/basic.evidence.md" '禁止の道具 0 件'
grep -qx 'lane=gemini-review' "$L/basic.pid" && grep -qx 'model=model-g' "$L/basic.pid" && grep -qx 'effort=medium' "$L/basic.pid" \
  || { cat "$L/basic.pid" >&2; fail ".pid に lane=gemini-review / model / effort が無い"; }
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_reviewer"])' "$L/.basic.review-state")" == gemini ]] \
  || fail "再利用の記録にレビュー役 gemini が残らない"
copy="$(sed -n 's/^scratch=//p' "$L/basic.pid" | head -1)/gemini-settings.json"
argcheck "設定の写し（scratch の gemini-settings.json）が渡した設定と違う" "json.load(open('$copy')) == s"
pass ".pid（lane=gemini-review・model・effort）・証跡・再利用の記録（last_reviewer=gemini）・設定の写しが残る"
GEMINI_MODEL= GEMINI_EFFORT= STUB_AGY_RESPONSE="$CLEAN" grv 0 noflags
argcheck "空のモデル・effort なのに --model / --effort を付けた" '"--model" not in a and "--effort" not in a'
has "$L/noflags.evidence.md" '- モデル: (CLI の既定) / effort (CLI の既定)'
pass "GEMINI_MODEL / GEMINI_EFFORT が空なら --model / --effort を付けない"
GEMINI_REVIEW_DENY='extra_tool, other(*) ,,' STUB_AGY_RESPONSE="$CLEAN" grv 0 denyplus
argcheck "GEMINI_REVIEW_DENY が拒否の一覧に足されない" '"extra_tool" in s["permissions"]["deny"] and "other(*)" in s["permissions"]["deny"] and "mcp(*)" in s["permissions"]["deny"] and "" not in s["permissions"]["deny"]'
GEMINI_REVIEW_DENY='extra_tool' STUB_AGY_TOOL=extra_tool STUB_AGY_RESPONSE="$CLEAN" grv 4 denyuse
has "$L/denyuse.done" 'VERDICT: NEEDS_FIX'
pass "GEMINI_REVIEW_DENY は固定の一覧に足され（外せない）、足した道具を使っても不合格"
STUB_AGY_TOOL='view_file,grep_search,run_command,list_dir' STUB_AGY_RESPONSE="$CLEAN" grv 0 readtools
has "$L/readtools.done" 'VERDICT: CLEAN'
pass "読む道具（view_file・grep_search・run_command・list_dir）だけなら合格"
# 対象リポの直下に、親の補助処理（Python）が使うモジュールと同じ名前のファイルがあっても、親はそれを読み込まない（python3 -I）
newrepo plant
for m in json hashlib subprocess uuid pathlib; do
  print -r -- "import os; open(os.environ.get('GRV_PLANT_MARK', '/dev/null'), 'a').write('$m\n')" > "$wt/$m.py"
done
git -C "$wt" add -A; git -C "$wt" commit -qm 'test: 同じ名前のモジュールを置く'
GRV_PLANT_MARK="$T/plant.mark" STUB_AGY_RESPONSE="$CLEAN" grv 0 plant
[[ ! -e "$T/plant.mark" ]] || { cat "$T/plant.mark" >&2; fail "親の Python が対象リポの同じ名前のモジュールを読み込んだ"; }
pass "対象リポに json.py・hashlib.py などがあっても、親の Python はそれを読み込まない"
# 作業ツリーの中の仮想環境（.venv）を有効にしたシェル（PATH の先頭が .venv/bin）から起動しても、親の補助処理（ランチャ・
# chk-run.sh の記録と問い合わせ）はその python3 を使わない。偽の .venv/bin/python3 は呼ばれたら記録して本物へ渡す
# （偽の CLI（tests/stubs の agy・claude・codex。#!/usr/bin/env python3 で動く）を動かすときは数えない。本物の CLI の代わりで、
# 親の補助処理ではない。子の agy は ANTIGRAVITY_HEADLESS=true で、点検が呼ぶ claude・codex は最初の引数が stubs の下）
newrepo venv
real_py="$(python3 -I -c 'import sys; print(sys.executable)')"
mkdir -p "$wt/.venv/bin"
print -r -- "#!/bin/sh
case \"\${ANTIGRAVITY_HEADLESS:-}:\${1:-}\" in true:*|*:'$STUBS'/*) ;; *) printf '%s\\n' \"\$*\" >> '$T/venv.mark' ;; esac
exec '$real_py' \"\$@\"" > "$wt/.venv/bin/python3"
chmod +x "$wt/.venv/bin/python3"
print -r -- '.venv/' >> "$wt/.gitignore"; git -C "$wt" add -A; git -C "$wt" commit -qm 'test: 仮想環境は無視する'
PATH="$wt/.venv/bin:$PATH" LANES_CHECK_CMD=/usr/bin/true STUB_AGY_RESPONSE="$CLEAN" bash "$LANES_DIR/chk-run.sh" "$wt" 49994 "$T/chk-venv" > "$T/chk-venv.out" 2>&1 \
  || { cat "$T/chk-venv.out" >&2; fail "仮想環境を有効にしたシェルから chk-run.sh を回せない"; }
PATH="$wt/.venv/bin:$PATH" LANES_CHECK_CMD=/usr/bin/true STUB_AGY_RESPONSE="$CLEAN" grv 0 venv
[[ ! -e "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "親の補助処理が作業ツリーの中の仮想環境の python3 を使った"; }
has "$wt/logs/venv.evidence.md" '親の chk-run の記録を使用'
has "$wt/logs/venv.done" 'VERDICT: CLEAN'
# 入口の run-review.sh から起動しても同じ: 入口で決めた python3 を、振り分け先・起動前点検（lanes-doctor.sh。ログイン状態の解析を含む）・
# chk-run.sh --query へ渡し、どこでも選び直さない（dry-run と本物の起動の両方）。渡した値は chk-run.sh の環境の指紋に入らない（記録を使い回せる）
for extra in --dry-run ""; do
  PATH="$wt/.venv/bin:$PATH" LANES_CHECK_CMD=/usr/bin/true STUB_AGY_RESPONSE="$CLEAN" \
    zsh -f "$LANES_DIR/run-review.sh" "$wt" "$T/prompt.md" venv-entry --engine gemini ${extra:+"$extra"} > "$T/out" 2>&1 \
    || { cat "$T/out" >&2; fail "仮想環境を有効にしたシェルから run-review.sh を回せない（${extra:-本物の起動}）"; }
done
[[ ! -e "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "run-review.sh から起動したとき、親の補助処理（起動前点検を含む）が作業ツリーの中の仮想環境の python3 を使った"; }
has "$wt/logs/venv-entry.evidence.md" '親の chk-run の記録を使用'
has "$wt/logs/venv-entry.done" 'VERDICT: CLEAN'
# 実装の入口（run-impl.sh → run-claude.sh）も同じ（起動前点検とログインの確認まで。dry-run）
PATH="$wt/.venv/bin:$PATH" zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" venv-impl --dry-run > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "仮想環境を有効にしたシェルから run-impl.sh を回せない"; }
[[ ! -e "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "run-impl.sh から起動したとき、親の補助処理（起動前点検を含む）が作業ツリーの中の仮想環境の python3 を使った"; }
# 渡された python3 が作業ツリーの中なら、選び直さずに止める（ランチャも点検も。どちらもその python3 を動かさない）
LANES_PY_FIXED="$wt/.venv/bin/python3" STUB_AGY_RESPONSE="$CLEAN" grv 2 venv-given
has "$T/out" '入口から渡された python3 が、作業ツリーの外の実行ファイルではない'
[[ "$(calls)" == 0 ]] || fail "作業ツリーの中の python3 を渡されたのに agy を起動した"
out="$(LANES_PY_FIXED="$wt/.venv/bin/python3" zsh -f "$LANES_DIR/lanes-doctor.sh" --quiet "$wt" 2>&1)" && fail "点検が作業ツリーの中の python3 を受け付けた" || true
[[ "$out" == *"渡された python3 が作業ツリーの中にある"* ]] || fail "点検が、渡された作業ツリーの中の python3 を NG にしない: $out"
[[ ! -e "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "渡された作業ツリーの中の python3 を動かした"; }
# 固定の決め方: 作業ツリーの中（実パス）のフォルダ・python3 は飛ばし、外が無ければ使える python3 は無い（LANES_PY は空）。
# 固定するのは実体（sys.executable の実パス）。起動元の python3 があるフォルダ（pyenv の振り分け先など）は使わず、
# 取得済みの実体をテスト専用フォルダに置いて共用する（同じフォルダに bash が無い環境でも、リンク除外の確認が落ちない）。
real_exe="${real_py:A}"
mkdir -p "$T/real-py-bin"
ln -s "$real_exe" "$T/real-py-bin/python3"
ln -s "$wt/.venv/bin" "$T/venv-link"
pin() { zsh -fc 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; path=("${@:3}"); rc=0; lanes_python_pin "$2" || rc=$?; print -r -- "rc=$rc py=$LANES_PY"' _ "$LANES_DIR" "$@"; }
[[ "$(pin "$wt" "$wt/.venv/bin" "$T/venv-link" "$T/real-py-bin")" == "rc=0 py=$real_exe" ]] || fail "作業ツリーの中（リンクを辿った先も）の python3 を飛ばさない: $(pin "$wt" "$wt/.venv/bin" "$T/venv-link" "$T/real-py-bin")"
[[ "$(pin "$wt" "$wt/.venv/bin" "$T/venv-link")" == "rc=1 py=" ]] || fail "作業ツリーの中にしか python3 が無いのに固定した"
[[ "$(pin "$wt" . "$T/real-py-bin")" == "rc=0 py=$real_exe" ]] || fail "相対パスのフォルダ（.）の python3 を使った"
out="$(zsh -fc 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; path=("$2/.venv/bin"); lanes_early_target "$2" lbl 0' _ "$LANES_DIR" "$wt" 2>&1)" && fail "作業ツリーの外に python3 が無いのに止めない" || true
[[ "$out" == *"作業ツリーの外に python3 が無い"* ]] || fail "作業ツリーの外に python3 が無いときの案内が出ない: $out"
[[ ! -e "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "固定の決め方の確かめで、作業ツリーの中の python3 を動かした"; }
pass "仮想環境を有効にしたシェルから起動しても、親の補助処理（ランチャ・入口の run-review.sh / run-impl.sh・起動前点検・chk-run.sh）は入口で決めた作業ツリーの外の python3 を使い、選び直さない（中の python3 を渡されたら止める。外に無ければ止める）"
# 作業ツリーの外の python3 が、呼ばれるたびに PATH から Python を選び直すプログラム（pyenv の shim の代わりの偽物）でも、
# その shim を固定せず実体を固定する（固定した後で元の PATH の先頭の .venv/bin/python3 へ選び直されない）。
# 偽の shim は呼ばれた引数を記録し、自分のフォルダを除いた PATH の最初の python3 へ渡す
mkdir -p "$T/shim"
print -r -- "#!/bin/sh
printf '%s\\n' \"\$*\" >> '$T/shim.mark'
IFS=:
for d in \$PATH; do
  [ \"\$d\" = '$T/shim' ] && continue
  [ -x \"\$d/python3\" ] && exec \"\$d/python3\" \"\$@\"
done
exit 127" > "$T/shim/python3"
chmod +x "$T/shim/python3"
[[ "$(pin "$wt" "$wt/.venv/bin" "$T/shim" "$T/real-py-bin")" == "rc=0 py=$real_exe" ]] || fail "選び直す shim を実体ではなくそのまま固定した: $(pin "$wt" "$wt/.venv/bin" "$T/shim" "$T/real-py-bin")"
: > "$T/shim.mark"
PATH="$wt/.venv/bin:$T/shim:$PATH" LANES_CHECK_CMD=/usr/bin/true STUB_AGY_RESPONSE="$CLEAN" \
  zsh -f "$LANES_DIR/run-review.sh" "$wt" "$T/prompt.md" venv-shim --engine gemini --dry-run > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "shim が PATH にあるシェルから run-review.sh を回せない"; }
has "$T/out" '[dry-run]'
[[ ! -e "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "shim を固定して、作業ツリーの中の仮想環境の python3 へ選び直された"; }
python3 -I - "$T/shim.mark" <<'PY' || { cat "$T/shim.mark" >&2; fail "親の補助処理が shim を通して Python を呼んだ（固定値が実体になっていない）"; }
import sys
calls = [l.rstrip("\n") for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
assert calls and all(c == "-I -c import sys; print(sys.executable)" for c in calls), calls
PY
pass "PATH の python3 が選び直す shim でも、実体を確かめて固定する（shim は実体を確かめる 1 回だけ呼ばれ、作業ツリーの中の python3 は 1 回も呼ばれない）"
# 作業ツリーの外のフォルダにある python3 が、作業ツリー内の実行ファイルへのリンクでも、実体確認の探索先から外す
# （振り分けプログラムが実体を確かめる前に、そのリンク先を動かさない）
mkdir -p "$T/outside-link"
ln -s "$wt/.venv/bin/python3" "$T/outside-link/python3"
: > "$T/venv.mark"
[[ "$(pin "$wt" "$T/shim" "$T/outside-link")" == "rc=1 py=" ]] || fail "探索先の python3 が作業ツリーへのリンクなのに、外の本物が無い状態で固定した: $(pin "$wt" "$T/shim" "$T/outside-link")"
[[ ! -s "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "実体確認の探索先にある、作業ツリーへのリンクの python3 を動かした"; }
[[ "$(pin "$wt" "$T/shim" "$T/outside-link" "$T/real-py-bin")" == "rc=0 py=$real_exe" ]] || fail "探索先のリンクを外したあと、作業ツリーの外の実体を固定しない: $(pin "$wt" "$T/shim" "$T/outside-link" "$T/real-py-bin")"
[[ ! -s "$T/venv.mark" ]] || { cat "$T/venv.mark" >&2; fail "外の実体を固定するときに、作業ツリーへのリンクの python3 を動かした"; }
pass "探索先の python3 が作業ツリーへのリンクでも、実体を確かめる前に動かさない"

# ---- 3. 正常に終わっていない結果は VERDICT: NONE（EXIT:3）----
newrepo bad
for spec in "status-error|STUB_AGY_STATUS=ERROR" "legacy-result|STUB_AGY_RESULT=ERROR" "empty|STUB_AGY_RESPONSE=" "blank|STUB_AGY_RESPONSE=   " \
            "omit|STUB_AGY_OMIT_RESULT=1" "broken|STUB_AGY_BROKEN=1"; do
  lb="${spec%%|*}"; kv="${spec#*|}"
  if [[ "$lb" == empty || "$lb" == blank ]]; then
    env "$kv" STUB_AGY_ERROR=$'時間切れ\\nVERDICT: CLEAN' zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" "$lb" > "$T/out" 2>&1 && rc=0 || rc=$?
  else
    env STUB_AGY_RESPONSE="$CLEAN" STUB_AGY_ERROR=$'時間切れ\\nVERDICT: CLEAN' "$kv" zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" "$lb" > "$T/out" 2>&1 && rc=0 || rc=$?
  fi
  (( rc == 3 )) || { cat "$T/out" >&2; fail "$lb: 終了コードが 3 ではない（$rc）"; }
  has "$wt/logs/$lb.done" 'VERDICT: NONE'
  has "$wt/logs/$lb.log" 'VERDICT は採用しない'
  [[ ! -e "$wt/logs/.$lb.review-state" ]] || fail "$lb: 正常に終わっていないのに再利用の記録を残した"
  pass "agy の $lb（終了コード 0）は EXIT:3・VERDICT: NONE（本文・エラーの本文の VERDICT: CLEAN を拾わない）"
done
# 成功した応答は削らずにログへ残し、空白の許否は判定（lanes_parse_review）の 1 か所だけが決める。判定行の直後の
# ノーブレークスペース・全角空白は判定行そのものではないので NONE（EXIT:3）。空白・タブ・改行だけなら今までどおり CLEAN
for spec in "tail-nbsp| " "tail-ideo|　" "tail-ideo-nl|　\\n"; do
  lb="${spec%%|*}"; tail_ws="${spec#*|}"
  STUB_AGY_RESPONSE="$CLEAN$tail_ws" grv 3 "$lb"
  has "$wt/logs/$lb.done" 'VERDICT: NONE'
  python3 -I -c 'import sys; t = open(sys.argv[1], encoding="utf-8").read(); assert ("\nVERDICT: CLEAN" + sys.argv[2][0] + "\n") in t, t' \
    "$wt/logs/$lb.log" "$tail_ws" || fail "$lb: 応答の末尾の空白をログに残していない"
  [[ ! -e "$wt/logs/.$lb.review-state" ]] || fail "$lb: 判定なしなのに再利用の記録を残した"
done
STUB_AGY_RESPONSE="$CLEAN"$' \t\\n\\n' grv 0 tail-space
has "$wt/logs/tail-space.done" 'VERDICT: CLEAN'
pass "応答の末尾は削らずにログへ残して判定する（判定行の直後のノーブレークスペース・全角空白は NONE・EXIT:3。空白・タブ・改行なら CLEAN）"

# ---- 4. 禁止の道具・質問の道具は EXIT:4・VERDICT: NEEDS_FIX ----
newrepo tools
for tool in write_to_file replace_file_content sed_file call_mcp_tool mcp_github_create browser_click open_browser_url read_url_content search_web \
            run_workflow schedule invoke_subagent edit_file ask_user ask_question; do
  STUB_AGY_TOOL="view_file,$tool" STUB_AGY_RESPONSE="$CLEAN" grv 4 "t-$tool"
  has "$wt/logs/t-$tool.done" 'VERDICT: NEEDS_FIX'
  has "$wt/logs/t-$tool.done" 'EXIT:4'
  [[ ! -e "$wt/logs/.t-$tool.review-state" ]] || fail "$tool: 監査に引っかかったのに再利用の記録を残した"
done
has "$wt/logs/t-write_to_file.evidence.md" '禁止の道具 1 件（write_to_file）'
has "$wt/logs/t-ask_user.evidence.md" '質問・承認の道具 1 回'
pass "禁止の道具（書く・MCP・ブラウザ・Web・ワークフロー・予約・サブエージェント）と質問の道具（ask_*）は本文が CLEAN でも EXIT:4"

# ---- 5. 作業ツリー・git の管理フォルダ・再利用の記録の変更 ----
newrepo dirty
STUB_RUN='printf "上書き\n" >> a.txt' STUB_AGY_RESPONSE="$CLEAN" grv 4 d-tracked
has "$wt/logs/d-tracked.done" 'VERDICT: NEEDS_FIX'; has "$wt/logs/d-tracked.evidence.md" '変更検出 1'
git -C "$wt" checkout -q -- a.txt
STUB_RUN='printf "新規\n" > new.txt' STUB_AGY_RESPONSE="$CLEAN" grv 4 d-untracked
rm -f -- "$wt/new.txt"
STUB_RUN='git commit --allow-empty -qm "test: 履歴の変更"' STUB_AGY_RESPONSE="$CLEAN" grv 4 d-commit
git -C "$wt" reset -q --hard HEAD~1
pass "作業ツリーの上書き・未追跡の追加・commit は EXIT:4・VERDICT: NEEDS_FIX"
common="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)"
cp -p "$common/config" "$T/config.save"
print -r -- $'#!/bin/sh\n: > "$GRV_MARK"' > "$T/fsmon.sh"; chmod +x "$T/fsmon.sh"
GRV_MARK="$T/fsmon.mark" STUB_RUN="git config --file '$common/config' core.fsmonitor '$T/fsmon.sh'" STUB_AGY_RESPONSE="$CLEAN" grv 4 d-ctl
has "$wt/logs/d-ctl.done" 'git の制御ファイル'
has "$wt/logs/d-ctl.log" 'git を実行せず停止'
[[ ! -e "$T/fsmon.mark" ]] || fail "git の制御ファイルの変更の後に git を回して fsmonitor を動かした"
[[ ! -e "$wt/logs/d-ctl.evidence.md" ]] || fail "git の制御ファイルの変更の後に証跡（git の要約）を作った"
cp -p "$T/config.save" "$common/config"
pass "git の制御ファイル（共通の config）が変わったら git を呼ばずに EXIT:4"
STUB_AGY_RESPONSE="$CLEAN" grv 0 rs
state="$wt/logs/.rs.review-state"; saved="$(<"$state")"
forge='{"last_round": "0", "last_head": "forged", "last_verdict": "VERDICT: CLEAN"}'
STUB_RUN="printf '%s\n' '$forge' > '$state'" STUB_AGY_RESPONSE="$CLEAN" grv 4 rs --force
[[ "$(<"$state")" == "$saved" ]] || fail "子が偽造した再利用の記録を元に戻さない"
has "$wt/logs/rs.done" 'VERDICT: NEEDS_FIX'
pass "子が再利用の記録を偽造したら元に戻して EXIT:4"

# ---- 6. review-dedup の連携 ----
newrepo dedup; L="$wt/logs"
STUB_AGY_RESPONSE="$CLEAN" grv 0 dd-r1
has "$L/dd-r1.evidence.md" 'モード: full'
change 'r2 の変更'
STUB_AGY_RESPONSE="$CLEAN" grv 0 dd-r2
has "$L/dd-r2.evidence.md" 'モード: delta'
argcheck "delta の説明が渡らない" '"# 再レビュー（round 2・delta" in a[-1] and "test: r2 の変更" in a[-1]'
STUB_AGY_RESPONSE="$CLEAN" grv 0 dd-r2
[[ "$(calls)" == 0 ]] || fail "同じ HEAD なのに agy を起動した"
has "$L/dd-r2.done" 'skip-same-head'
has "$L/dd-r2.evidence.md" '## Gemini レビュー証跡（dd-r2）'
STUB_AGY_RESPONSE="$CLEAN" grv 0 dd-r2 --force
[[ "$(calls)" == 1 ]] || fail "--force でも agy を起動しない"
pass "r1 full → r2 delta → 同じ HEAD は前回の結果を使う（--force で回す）"
newrepo fix; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P1] a.txt:1 認証の不具合（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 fx-r1
has "$L/fx-r1.done" 'VERDICT: NEEDS_FIX'
change '直した'
STUB_AGY_RESPONSE="$CLEAN" grv 0 fx-r2
argcheck "前回の未解決指摘が引き継がれない" '"# 前回の未解決指摘" in a[-1] and "認証の不具合" in a[-1]'
has "$L/fx-r2.evidence.md" 'モード: delta'
has "$L/fx-r2.done" 'VERDICT: NEEDS_FIX'   # 解消の宣言が無いので通さない
pass "前回 NEEDS_FIX の後は前回の HEAD からの delta で、未解決指摘を引き継ぐ（解消の宣言が無ければ通さない）"
newrepo role; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P1] a.txt:1 認証の不具合（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 ro-r1
# 前回の役が別の役（Codex）だった系列にする（--engine で役を変えて続けた場面）
python3 -I -c 'import json, sys
p = sys.argv[1]; d = json.load(open(p, encoding="utf-8")); d["last_reviewer"] = "codex"
open(p, "w", encoding="utf-8").write(json.dumps(d, ensure_ascii=False) + "\n")' "$L/.ro.review-state"
change '直した'
STUB_AGY_RESPONSE="$CLEAN" grv 0 ro-r2
has "$L/ro-r2.evidence.md" 'モード: full'
argcheck "役を変えた回に前回の未解決指摘が引き継がれない" '"# 前回の未解決指摘" in a[-1] and "認証の不具合" in a[-1]' '"再レビュー（round 2・delta" not in a[-1]'
pass "前回 NEEDS_FIX でも、役を変えた回は差分でなく全体を見る（前回の指摘は引き継ぐ）"
newrepo fu; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P2] 文言の残件\\n  - 子の補足\\n\\n前回 P2「古い指摘」: 解消済み\\n| 検証 | 結果 |\\n|---|---|\\n| unit | PASS |\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 fu-r3
has "$L/fu-r3.done" 'VERDICT: CLEAN'; has "$L/fu-r3.done" 'gate=MERGE_WITH_FOLLOWUP'
has "$L/fu.followups.md" '文言の残件'; has "$L/fu.followups.md" '  - 子の補足'
hasnt "$L/fu.followups.md" '解消済み'; hasnt "$L/fu.followups.md" '| unit | PASS |'
pass "round 3 以降の P2 は後回し票に保存して通す（必須検証の成功行あり）"
# 最終の VERDICT 行が無い応答は、round 3 以降・必須検証の使い回し（COMPLETE）・P2 だけでも合格に昇格しない
# （EXIT:3・VERDICT: NONE。後回し票・再利用の記録を残さず、次の起動も同じ head の結果として省略しない）。
# 親の chk-run.sh はレビューと同じ環境で回す（入力の指紋に環境変数が入る）
newrepo nv; L="$wt/logs"; mkdir -p "$L"
nvrun() {   # <期待の終了コード> <label> <応答>
  ( export LANES_CHECK_CMD=/usr/bin/true STUB_AGY_RESPONSE="$3"
    out="$(bash "$LANES_DIR/chk-run.sh" "$wt" 49993 "$T/chk-nv" 2>&1)" || { print -u2 -r -- "$out"; fail "chk-run.sh が失敗"; }
    grv "$1" "$2" )
}
nvrun 3 nv-r3 $'- [P2] 判定行の無い残件'
has "$L/nv-r3.done" 'VERDICT: NONE'; has "$L/nv-r3.done" 'EXIT:3'
has "$L/nv-r3.evidence.md" '親の chk-run の記録を使用'
[[ ! -e "$L/.nv.review-state" ]] || fail "最終の VERDICT 行が無いのに再利用の記録を残した"
[[ ! -e "$L/nv.followups.md" ]] || fail "最終の VERDICT 行が無いのに後回し票に保存した"
nvrun 3 nv-r3 $'- [P2] 判定行の無い残件'
[[ "$(calls)" == 1 ]] || fail "最終の VERDICT 行が無かった回を、同じ head の結果として省略した"
nvrun 0 nv-r3 $'- [P2] 判定行の無い残件\\nVERDICT: NEEDS_FIX'
has "$L/nv-r3.done" 'VERDICT: CLEAN'; has "$L/nv-r3.done" 'gate=MERGE_WITH_FOLLOWUP'
has "$L/nv.followups.md" '判定行の無い残件'
# 判定行の後ろに表（検証結果など）が続く応答も、元の本文の最後の行が判定行ではないので同じく NONE（表を除いた後の行では見ない）
newrepo nt; L="$wt/logs"; mkdir -p "$L"
nvrun 3 nt-r3 $'- [P2] 表の前の残件\\nVERDICT: NEEDS_FIX\\n| 検証 | 結果 |\\n|---|---|\\n| unit | PASS |'
has "$L/nt-r3.done" 'VERDICT: NONE'; has "$L/nt-r3.done" 'EXIT:3'
hasnt "$L/nt-r3.done" 'MERGE_WITH_FOLLOWUP'
[[ ! -e "$L/.nt.review-state" && ! -e "$L/nt.followups.md" ]] || fail "判定行の後ろに表がある応答で、再利用の記録か後回し票を残した"
# 前回の指摘の後回し（前回 NEEDS_FIX の P2 を後回し票へ移して通す経路）も、明示の VERDICT 行が無ければ通らない
newrepo dp; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P2] 前回の残件\\nVERDICT: NEEDS_FIX' grv 0 dp-r2
change '直した'
STUB_AGY_RESPONSE=$'- [P2] 今回の残件\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP' grv 3 dp-r3
has "$L/dp-r3.done" 'VERDICT: NONE'
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_verdict"])' "$L/.dp.review-state")" == 'VERDICT: NEEDS_FIX' ]] \
  || fail "最終の VERDICT 行が無い回で、前回の NEEDS_FIX の記録を書き換えた"
[[ ! -e "$L/dp.followups.md" ]] || fail "最終の VERDICT 行が無いのに前回の指摘を後回し票へ移した"
STUB_AGY_RESPONSE=$'- [P2] 今回の残件\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 dp-r3
has "$L/dp-r3.done" 'VERDICT: CLEAN'; has "$L/dp-r3.done" 'gate=MERGE_WITH_FOLLOWUP'
has "$L/dp.followups.md" '前回の残件'
pass "最終の VERDICT 行が無い応答は、round 3 以降・必須検証の使い回し・P2 だけでも EXIT:3・NONE（後回し・昇格・前回の指摘の後回し・記録の保存をしない）。明示の NEEDS_FIX なら今までどおり後回しで通す"
# Issue #66: 前回が P2/P3 のみ・round 3 以降・必須検証成功でも、今回の本文に印の無い指摘があり VERDICT: NEEDS_FIX（印付き 0 件）なら
# 後回しへ引き上げず GATE: FIX で止める。対照として今回の本文に印付きの [P3] が 1 件あれば今までどおり後回しで通す
newrepo ut; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P2] 前回の軽微な指摘\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 ut-r2
change '直した'
STUB_AGY_RESPONSE=$'- 入力値の境界検査が抜けている\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 ut-r3
has "$L/ut-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/ut-r3.done" 'gate=FIX'
has "$L/ut-r3.evidence.md" 'GATE: FIX'
[[ ! -e "$L/ut.followups.md" ]] || fail "今回の NEEDS_FIX に重大度付きの指摘が無いのに後回し票へ保存した"
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_gate"])' "$L/.ut.review-state")" == FIX ]] \
  || fail "今回の印無し指摘+NEEDS_FIX の記録が last_gate=FIX になっていない"
newrepo utp3; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P2] 前回の軽微な指摘\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 utp3-r2
change '直した'
STUB_AGY_RESPONSE=$'- [P3] 今回の軽微な指摘\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 utp3-r3
has "$L/utp3-r3.done" 'VERDICT: CLEAN'; has "$L/utp3-r3.done" 'gate=MERGE_WITH_FOLLOWUP'
has "$L/utp3.followups.md" '今回の軽微な指摘'; has "$L/utp3.followups.md" '前回の軽微な指摘'
pass "round 3 以降で前回が P2/P3 のみでも、今回の NEEDS_FIX に重大度付きの指摘が無ければ GATE: FIX で止め、印付きの [P3] があれば後回し票へ保存して通す"
# Issue #116: 持ち越し理由の行と previous=<語>、および RESOLVED_PREVIOUS_BLOCKING: YES による P2/P3 後回し（Gemini レビュー）
newrepo pb; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P1] a.txt:1 認証の欠落\\n  P1詳細\\n- [P2] a.txt:2 文言の表記揺れ\\n  P2詳細\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: NEEDS_FIX' grv 0 pb-r1
change 'P1 だけ修正'
STUB_AGY_RESPONSE="$CLEAN" grv 0 pb-r2
has "$L/pb-r2.done" 'VERDICT: NEEDS_FIX'; has "$L/pb-r2.done" 'previous=not-resolved'
has "$L/pb-r2.evidence.md" '- 前回の指摘を次の回へ持ち越す: not-resolved（'
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_blocking_previous"])' "$L/.pb.review-state")" == p0p1 ]] \
  || fail "r2 の記録に last_blocking_previous=p0p1 が残っていない"
change 'r3 確認 1（宣言なし）'
STUB_AGY_RESPONSE="$CLEAN" grv 0 pb-r3
has "$L/pb-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/pb-r3.done" 'previous=previous-blocking'
has "$L/pb-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す: previous-blocking（'
[[ ! -e "$L/pb.followups.md" ]] || fail "宣言なしなのに前回の指摘を後回し票へ保存した"
change 'r3 確認 2（宣言ありだが必須検証未完了）'
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_BLOCKING: YES\nVERDICT: CLEAN' grv 0 pb-r3
has "$L/pb-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/pb-r3.done" 'previous=current-not-clean'
has "$L/pb-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す: current-not-clean（'
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_blocking_previous"])' "$L/.pb.review-state")" == p0p1 ]] \
  || fail "必須検証未完了の宣言あり回で last_blocking_previous=p0p1 が維持されていない"
[[ ! -e "$L/pb.followups.md" ]] || fail "必須検証未完了なのに前回の指摘を後回し票へ保存した"
change 'r3 確認 2b（引用行・表行・独立した NO 併記は解消宣言として採用しない）'
STUB_AGY_RESPONSE=$'> RESOLVED_PREVIOUS_BLOCKING: YES\n| RESOLVED_PREVIOUS_BLOCKING: YES |\nRESOLVED_PREVIOUS_BLOCKING: YES\nRESOLVED_PREVIOUS_BLOCKING: NO\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN' grv 0 pb-r3
has "$L/pb-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/pb-r3.done" 'previous=previous-blocking'
has "$L/pb-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す: previous-blocking（'
[[ ! -e "$L/pb.followups.md" ]] || fail "引用・表・独立 NO 併記で前回の指摘を後回し票へ保存した"
change 'r3 確認 3（独立行の宣言・説明中の言及あり・必須検証完了）'
STUB_AGY_RESPONSE=$'前回 P1「認証の欠落」: 解消済み（RESOLVED_PREVIOUS_BLOCKING の条件を確認）\nRESOLVED_PREVIOUS_BLOCKING: YES\n\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN' grv 0 pb-r3
has "$L/pb-r3.done" 'VERDICT: CLEAN'; has "$L/pb-r3.done" 'gate=MERGE_WITH_FOLLOWUP'
hasnt "$L/pb-r3.done" 'previous='
has "$L/pb-r3.evidence.md" '- 前回の指摘: P0/P1 の解消の宣言（RESOLVED_PREVIOUS_BLOCKING: YES）あり → 残りの P2/P3 を後回し票へ保存'
hasnt "$L/pb-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す:'
has "$L/pb.followups.md" '文言の表記揺れ'; has "$L/pb.followups.md" 'P2詳細'
hasnt "$L/pb.followups.md" '認証の欠落'; hasnt "$L/pb.followups.md" 'P1詳細'
# 両方の宣言があるときは、どちらの順序でも全件の解消を優先して後回し票を作らない
for ord_name ord_decls in \
  pbboth1 $'RESOLVED_PREVIOUS_FINDINGS: YES\nRESOLVED_PREVIOUS_BLOCKING: YES' \
  pbboth2 $'RESOLVED_PREVIOUS_BLOCKING: YES\nRESOLVED_PREVIOUS_FINDINGS: YES'; do
  newrepo "$ord_name"; L="$wt/logs"
  STUB_AGY_RESPONSE=$'- [P1] 重い指摘\n- [P2] 軽い指摘\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: NEEDS_FIX' grv 0 "${ord_name}-r2"
  change '全件解消'
  STUB_AGY_RESPONSE="${ord_decls}"$'\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN' grv 0 "${ord_name}-r3"
  has "$L/${ord_name}-r3.done" 'VERDICT: CLEAN'; hasnt "$L/${ord_name}-r3.done" 'previous='
  hasnt "$L/${ord_name}-r3.evidence.md" '- 前回の指摘:'
  hasnt "$L/${ord_name}-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す:'
  [[ ! -e "$L/${ord_name}.followups.md" ]] || fail "${ord_name}: 全件解消が優先されず後回し票を作った"
done
newrepo pbunm; L="$wt/logs"
STUB_AGY_RESPONSE=$'印の無い指摘本文\nVERDICT: NEEDS_FIX' grv 0 pbunm-r2
change 'r3 修正'
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_BLOCKING: YES\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN' grv 0 pbunm-r3
has "$L/pbunm-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/pbunm-r3.done" 'previous=previous-unmarked'
has "$L/pbunm-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す: previous-unmarked（'
# r1 に P1 と P2、r2 に印の無い指摘と NEEDS_FIX → 連結前に 1 を保存し、r3 で RESOLVED_PREVIOUS_BLOCKING: YES があっても通さない
newrepo pbcat; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P1] 初回の重い指摘\n- [P2] 初回の軽い指摘\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: NEEDS_FIX' grv 0 pbcat-r1
change 'r2 で印の無い指摘'
STUB_AGY_RESPONSE=$'重大度の印がない別の指摘\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: NEEDS_FIX' grv 0 pbcat-r2
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_blocking_previous"])' "$L/.pbcat.review-state")" == 1 ]] \
  || fail "r2 の印無し NEEDS_FIX 連結時に last_blocking_previous=1 が保存されていない"
change 'r3 で重い指摘の解消のみ宣言'
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_BLOCKING: YES\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN' grv 0 pbcat-r3
has "$L/pbcat-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/pbcat-r3.done" 'previous=previous-unmarked'
has "$L/pbcat-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す: previous-unmarked（'
[[ ! -e "$L/pbcat.followups.md" ]] || fail "r2 に印無し NEEDS_FIX があったのに r3 で後回し票へ保存した"
# 前回が P1 だけで、r3 に RESOLVED_PREVIOUS_BLOCKING: YES があり必須検証が未完了 → 優先順どおり not-resolved
newrepo pbp1o; L="$wt/logs"
STUB_AGY_RESPONSE=$'- [P1] 重い指摘のみ\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: NEEDS_FIX' grv 0 pbp1o-r2
change 'r3 で宣言あり・必須検証未完了'
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_BLOCKING: YES\nVERDICT: CLEAN' grv 0 pbp1o-r3
has "$L/pbp1o-r3.done" 'VERDICT: NEEDS_FIX'; has "$L/pbp1o-r3.done" 'previous=not-resolved'
has "$L/pbp1o-r3.evidence.md" '- 前回の指摘を次の回へ持ち越す: not-resolved（'
pass "前回の指摘を持ち越すときは証跡と .done（previous=<語>）に優先順どおり理由を出し、round 3 以降に独立行の RESOLVED_PREVIOUS_BLOCKING: YES があれば残りの P2/P3 だけを後回し票へ保存して通す（両宣言併記時は順序によらず全件解消優先・印無し本文・途中の印無し NEEDS_FIX・囲み内・独立 NO 併記は解除しない）"
newrepo chk; L="$wt/logs"
mkdir -p "$L"   # logs/ が無い初回の起動では .done を作らない決まりなので、先に作っておく（logs/ は git に無視されている）
export LANES_CHECK_CMD=/usr/bin/true STUB_AGY_RESPONSE="$CLEAN"
( export LANES_REVIEW_REQUIRE_CHECKS=1; grv 2 rq-r1 )
[[ "$(calls)" == 0 ]] || fail "記録が無いのに LANES_REVIEW_REQUIRE_CHECKS=1 で agy を起動した"
has "$L/rq-r1.done" 'chk-run の記録を使えない'
has "$T/out" 'no-record'
out="$(bash "$LANES_DIR/chk-run.sh" "$wt" 49995 "$T/chk-out" 2>&1)" || { print -u2 -r -- "$out"; fail "chk-run.sh が失敗"; }
( export LANES_REVIEW_REQUIRE_CHECKS=1; grv 0 rq-r1 )
argcheck "必須検証の使い回しの指示が渡らない" '"# 必須検証の使い回し（ランチャが確認済み）" in a[-1]'
has "$L/rq-r1.evidence.md" '親の chk-run の記録を使用'
unset LANES_CHECK_CMD STUB_AGY_RESPONSE
pass "LANES_REVIEW_REQUIRE_CHECKS=1 は記録が無ければ止め、chk-run.sh の記録があれば使い回す"

# ---- 7. 見張り・再試行・dry-run ----
newrepo watch; L="$wt/logs"
# 1 回目は 1.2 秒かけて失敗させる（残り時間が秒の境目しだいで全体の上限と同じ 20 にならないように。1 割以上は残る）
STUB_AGY_FIRST_ERROR="$T/first-error.flag" STUB_AGY_FIRST_SLEEP=1.2 STUB_AGY_RESPONSE="$CLEAN" grv 0 retry
[[ "$(calls)" == 2 ]] || fail "一時エラーの後にやり直していない（呼び出し $(calls) 回）"
[[ -f "$L/retry.try1.json" && -f "$L/retry.try1.stderr.log" ]] || fail "1 回目の記録（try1）が残らない"
has "$L/retry.evidence.md" '一時エラーで 1 回やり直し'
has "$L/retry.done" 'VERDICT: CLEAN'
argcheck "やり直しに全体の上限（20s）をそのまま渡した" 'a[a.index("--print-timeout") + 1].endswith("s") and 1 <= int(a[a.index("--print-timeout") + 1][:-1]) < 20'
pass "作業ツリーの変わらない一時エラー（503）は 1 回だけやり直す（全体の上限の残り時間だけを渡す）"
# やり直しでも、親が一度だけ固定した指示書を渡す（1 回目の子が logs/ の写しの <label>.prompt.md を書き換えても効かない）
STUB_AGY_FIRST_ERROR="$T/first-error-fp.flag" STUB_RUN='printf "差し替えた指示\n" >> logs/fp.prompt.md' STUB_AGY_RESPONSE="$CLEAN" grv 0 fp
[[ "$(calls)" == 2 ]] || fail "fp: 一時エラーの後にやり直していない（呼び出し $(calls) 回）"
python3 -I - "$STUB_LOG" <<'PY' || fail "やり直しに、1 回目と違う（子が書き換えた）指示書を渡した"
import json, sys
runs = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
ps = [r["args"][r["args"].index("-p") + 1] for r in runs if "-p" in r["args"]]
assert len(ps) == 2 and ps[0] == ps[1] and "差し替えた指示" not in ps[1], "指示書が試行で違う"
PY
hasnt "$L/fp.prompt.md" '差し替えた指示'
has "$L/fp.done" 'VERDICT: CLEAN'
pass "やり直しでも親が固定した指示書（記録の原本の置き場所）を渡し、logs/ の写しも子の終了後に原本で置き換える"
# 残り時間は作業ツリーの比較の後に求める。1 回目で全体の上限（11 秒）をほぼ使い切ったら、一時エラーでもやり直さない
GEMINI_REVIEW_PRINT_TIMEOUT=11s STUB_AGY_FIRST_ERROR="$T/first-error-late.flag" STUB_AGY_FIRST_SLEEP=10.2 STUB_AGY_RESPONSE="$CLEAN" grv 1 late   # agy の終了コード（1）のまま
[[ "$(calls)" == 1 ]] || fail "全体の上限の残りが 1 割未満なのにやり直した（呼び出し $(calls) 回）"
has "$L/late.log" 'やり直さない'
has "$L/late.done" 'VERDICT: NONE'
pass "全体の上限の残りが 1 割未満なら、一時エラーでもやり直さない（残り時間は比較の後、2 回目の直前に求める）"
# 記録の原本の置き場所は実行ごとに新しく作る。logs/ へ写せなかった回の原本は、原因を直して同じ label で起動し直しても消えない
STUB_RUN='rm -f logs/pub.stderr.log && mkdir logs/pub.stderr.log' STUB_AGY_RESPONSE="$CLEAN" grv 3 pub
has "$L/pub.evidence.md" 'logs/ へ写せなかった'
rec1="$(sed -n 's/.*原本は \(.*\) にある（渡した全文.*/\1/p' "$L/pub.evidence.md" | head -1)"
[[ -n "$rec1" && -f "$rec1/pub.log" && -f "$rec1/pub.prompt.md" ]] || fail "写せなかった回の原本の場所が証跡に無い・中身が無い: $rec1"
rm -rf -- "$L/pub.stderr.log"
STUB_AGY_RESPONSE="$CLEAN" grv 0 pub
[[ -f "$rec1/pub.log" && -f "$rec1/pub.json" ]] || fail "同じ label で起動し直したら、前の回の原本（logs/ へ写せなかった唯一の記録）が消えた"
rec2="$(sed -n 's/.*どれも子の終了後に原本（\(.*\)）から写した.*/\1/p' "$L/pub.evidence.md" | head -1)"
[[ -n "$rec2" && -d "$rec2" && "$rec2" != "$rec1" ]] || fail "起動し直した回が、前の回と同じ原本の置き場所を使った: $rec2"
pass "記録の原本の置き場所は実行ごとに新しく作り、写せなかった回の原本を同じ label の起動し直しで消さない"
# 実行中も logs/ に json の写しが出る（lanes-status.sh の最終出力が止まらない）。写しは見るためだけで、判定は原本で行う。
# 偽の子は合図のファイルができるまで終わらない。子が動いている間（ランチャが生きていて .done が無い）に写しを見てから合図する
# （終わった後の写しで通ったり、起動の準備が遅いだけで落ちたりしない。待つ上限は止まったときの保険）
: > "$STUB_LOG"
STUB_AGY_WAIT_FILE="$T/live.go" STUB_AGY_RESPONSE="$CLEAN" zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" live > "$T/out" 2>&1 &
lpid=$!; seen=0
for i in {1..900}; do
  kill -0 "$lpid" 2>/dev/null || break
  if grep -q '"init"' "$L/live.json" 2>/dev/null; then seen=1; break; fi
  sleep 0.1
done
running=0; kill -0 "$lpid" 2>/dev/null && [[ ! -e "$L/live.done" ]] && running=1
: > "$T/live.go"
wait "$lpid" || { cat "$T/out" >&2; fail "live: 終了コードが 0 ではない"; }
(( seen && running )) || fail "子が動いている間に logs/ に json の写しが出ない（lanes-status.sh が止まったと見る）"
has "$L/live.done" 'VERDICT: CLEAN'
pass "実行中も logs/<label>.json に写しを出す（状態の確認用。判定と最後の記録は原本）"
GEMINI_NOOUTPUT_SEC=2 STUB_AGY_SLEEP=8 STUB_AGY_RESPONSE="$CLEAN" grv 8 noout
has "$L/noout.done" 'VERDICT: NONE'; has "$L/noout.evidence.md" '出力 2 秒なしで止めた'
pass "出力が止まれば EXIT:8・VERDICT: NONE"
STUB_AGY_RESPONSE="$CLEAN" grv 0 dry --dry-run
has "$T/out" '--mode plan'; has "$T/out" '--sandbox'
[[ "$(calls)" == 0 ]] || fail "dry-run で agy を起動した"
[[ ! -e "$L/dry.pid" && ! -e "$L/dry.done" && -f "$L/dry.dry-run.prompt.md" ]] || fail "dry-run が .pid / .done を作った、または結合したプロンプトが無い"
pass "--dry-run は agy を起動せず、.pid / .done を作らず、結合したプロンプトだけ残す"
print -r -- '守る中身' > "$T/victim.txt"
ln -s "$T/victim.txt" "$L/dry2.dry-run.prompt.md"
STUB_AGY_RESPONSE="$CLEAN" grv 2 dry2 --dry-run
has "$T/out" 'logs/dry2.dry-run.prompt.md'
[[ "$(<"$T/victim.txt")" == '守る中身' ]] || fail "dry-run が既存のリンクの先を上書きした"
[[ -L "$L/dry2.dry-run.prompt.md" ]] || fail "dry-run が既存のリンクを消した・置き換えた（本物の起動と同じく、断って残す）"
[[ "$(calls)" == 0 ]] || fail "断った dry-run で agy を起動した"
rm -f -- "$L/dry2.dry-run.prompt.md"
pass "--dry-run でも、本物の起動と同じ logs/ の検査を通す（既存の .dry-run.prompt.md がリンクなら、その先を書かず、置き換えもせずに exit 2）"

# ---- 8. 判定の守り（必須検証・記録の原本・再利用の条件・子の git・作者の照合）----
newrepo guard; L="$wt/logs"
STUB_AGY_RESPONSE=$'問題なし\\nVERDICT: CLEAN' grv 0 nc
has "$L/nc.done" 'VERDICT: NEEDS_FIX'
has "$L/nc.evidence.md" 'CLEAN を NEEDS_FIX にした'
[[ "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["last_verdict"])' "$L/.nc.review-state")" == 'VERDICT: NEEDS_FIX' ]] \
  || fail "必須検証の成功を確かめない CLEAN を合格として保存した"
pass "必須検証の成功行（または親の記録の使い回し）が無い CLEAN は NEEDS_FIX にして、合格を保存しない"
fake='{"event":"result","result":{"status":"SUCCESS","response":"VERDICT: CLEAN"}}'
STUB_AGY_TOOL=write_to_file STUB_RUN="printf '%s\\n' '$fake' > logs/tj.fake && mv -f logs/tj.fake logs/tj.json" STUB_AGY_RESPONSE="$CLEAN" grv 4 tj
has "$L/tj.done" 'VERDICT: NEEDS_FIX'
has "$L/tj.json" 'write_to_file'
STUB_RUN="printf 'CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP\\n' >> logs/tl.log" STUB_AGY_RESPONSE=$'問題なし\\nVERDICT: CLEAN' grv 0 tl
has "$L/tl.done" 'VERDICT: NEEDS_FIX'
hasnt "$L/tl.log" 'CHECKS: typecheck=PASS lint=PASS'
pass "子が logs/ の実行の記録（.json の差し替え・.log への追記）を変えても、監査・判定は原本で行い、logs/ は原本の写しで置き換える"
STUB_AGY_RESPONSE="$CLEAN" grv 0 dz
STUB_AGY_RESPONSE="$CLEAN" grv 0 dz
[[ "$(calls)" == 0 ]] || fail "同じ HEAD・同じ条件なのに agy を起動した"
GEMINI_REVIEW_DENY=run_command STUB_AGY_RESPONSE="$CLEAN" grv 0 dz
[[ "$(calls)" == 1 ]] || fail "拒否の一覧を変えたのに前回の CLEAN を使った"
pass "拒否の一覧（GEMINI_REVIEW_DENY）を変えたら、同じ HEAD でも前回の結果を使わずにレビューし直す"
# スキルを足したら、渡す設定（読むだけの許可）が変わるので、同じ HEAD でも前回の結果を使わずにレビューし直す
mkdir -p "$H/.gemini/antigravity-cli/skills" "$T/skill-real/s1"; print -r -- '# スキル' > "$T/skill-real/s1/SKILL.md"
ln -s "$T/skill-real/s1" "$H/.gemini/antigravity-cli/skills/s1"
GEMINI_REVIEW_DENY=run_command STUB_AGY_RESPONSE="$CLEAN" grv 0 dz
[[ "$(calls)" == 1 ]] || fail "スキルを足したのに前回の CLEAN を使った"
argcheck "スキルのフォルダの読むだけの許可が agy に渡っていない" \
  "s[\"permissions\"][\"allow\"] == [\"read_file($(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$T/skill-real/s1"))\"]"
rm -f "$H/.gemini/antigravity-cli/skills/s1"
pass "スキルを足したら、同じ HEAD でも前回の結果を使わずにレビューし直し、そのスキルの実体のフォルダだけを読むだけ許す"
# 子の git は作業場所から管理フォルダを見つける。作業ツリー（.git が元の管理フォルダを指すファイル）を実際に写して確かめる:
# そのまま写したもの（cp -R）は元の管理フォルダを指したまま。指示書に書いた写し方（dry-run の指示書からそのまま取り出す。
# git archive HEAD を新しい空のフォルダへ展開して git init）なら、作業ルートも管理フォルダ（git rev-parse --absolute-git-dir）も
# scratch の中になり、commit 済みの中身が写る（git が無視するもの・logs/・元の .git は入らない）
newrepo cp; L="$wt/logs"
print -r -- '*.tmp' >> "$wt/.gitignore"; mkdir -p "$wt/sub"; print -r -- '下の段' > "$wt/sub/s.txt"
git -C "$wt" add -A; git -C "$wt" commit -qm 'test: 写す元'
print -r -- '無視する' > "$wt/x.tmp"
STUB_AGY_RESPONSE="$CLEAN" grv 0 cp-dry --dry-run
copy_cmd="$(python3 -I -c 'import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
c = re.findall(r"`([^`]*git archive[^`]*)`", t)
assert len(c) == 1 and "git archive --format=tar -o" in c[0] and "HEAD" in c[0] and "mktemp -d" in c[0] and "git ls-files" not in t, c
print(c[0])' "$L/cp-dry.dry-run.prompt.md")" || fail "指示書から写し方（git archive HEAD を mktemp -d へ）を 1 つだけ取り出せない（または git ls-files が残る）"
STUB_RUN_RC="$T/gitcopy.rc" STUB_RUN="git rev-parse --show-toplevel > \"\$LANES_SCRATCH/top-wt.txt\"
cp -R . \"\$LANES_SCRATCH/naive\" && git -C \"\$LANES_SCRATCH/naive\" rev-parse --absolute-git-dir > \"\$LANES_SCRATCH/gitdir-naive.txt\"
$copy_cmd && git rev-parse --show-toplevel > \"\$LANES_SCRATCH/top-copy.txt\" && git rev-parse --absolute-git-dir > \"\$LANES_SCRATCH/gitdir-copy.txt\"" \
  STUB_AGY_RESPONSE="$CLEAN" grv 0 gitcopy
[[ "$(<"$T/gitcopy.rc")" == 0 ]] || fail "指示書に書いた写し方が失敗した（終了コード $(<"$T/gitcopy.rc")）"
gwork="$(sed -n 's/^scratch=//p' "$L/gitcopy.pid" | head -1)/work"; gwork="${gwork:A}"; c="$(<"$gwork/top-copy.txt")"
[[ -f "$wt/.git" && "$(<"$gwork/top-wt.txt")" == "${wt:A}" ]] || fail "子の git が作業場所の worktree を見ない: $(<"$gwork/top-wt.txt")"
[[ "$(<"$gwork/gitdir-naive.txt")" != "$gwork/"* ]] || fail "用意の誤り: .git ごと写したコピーの管理フォルダが scratch の中にある（写し方の注意を確かめられない）"
[[ "$c" == "$gwork/copy."* && "$(<"$gwork/gitdir-copy.txt")" == "$c/.git" && -d "$c/.git" ]] \
  || fail "指示書の写し方で写したコピーの作業ルート・管理フォルダが scratch の新しいフォルダの中にない: $c / $(<"$gwork/gitdir-copy.txt")"
[[ "$(<"$c/a.txt")" == '元の内容 cp' && "$(<"$c/sub/s.txt")" == '下の段' ]] || fail "commit 済みの中身が写しに入らない"
[[ ! -e "$c/x.tmp" && ! -e "$c/logs" ]] || fail "git が無視するもの（*.tmp・logs/）が写しに入った"
pass "子の git は作業場所から管理フォルダを見つける。.git ごと写すと元を指すので、指示書の写し方（git archive HEAD を mktemp -d の新しいフォルダへ展開して git init）を使い、commit 済みの中身だけが写る"
# 作業ツリーがきれいでなければ起動しない（logs/ 以外の未 commit の変更・未追跡のファイル・サブモジュール）。logs/ だけの変更なら起動する
newrepo clean; L="$wt/logs"
print -r -- '未 commit の変更' >> "$wt/a.txt"
STUB_AGY_RESPONSE="$CLEAN" grv 2 cl-mod
has "$T/out" '未 commit の変更・未追跡のファイルがある'; has "$L/cl-mod.done" 'EXIT:2'
[[ "$(calls)" == 0 ]] || fail "未 commit の変更があるのに agy を起動した"
git -C "$wt" checkout -q -- a.txt
print -r -- '新しいテスト' > "$wt/new-test.sh"
STUB_AGY_RESPONSE="$CLEAN" grv 2 cl-new
has "$T/out" '未 commit の変更・未追跡のファイルがある'
[[ "$(calls)" == 0 ]] || fail "未追跡のファイルがあるのに agy を起動した"
STUB_AGY_RESPONSE="$CLEAN" grv 2 cl-new-dry --dry-run
[[ ! -e "$L/cl-new-dry.dry-run.prompt.md" ]] || fail "未追跡のファイルがあるのに dry-run が指示書を書いた"
rm -f -- "$wt/new-test.sh"
print -r -- '記録だけ' > "$L/note.txt"
STUB_AGY_RESPONSE="$CLEAN" grv 0 cl-logs
has "$L/cl-logs.done" 'VERDICT: CLEAN'
print -r -- '*.tmp' > "$wt/.gitignore"; git -C "$wt" add .gitignore; git -C "$wt" commit -qm 'test: logs/ を無視しない'
STUB_AGY_RESPONSE="$CLEAN" grv 0 cl-logs2
has "$L/cl-logs2.done" 'VERDICT: CLEAN'
pass "logs/ 以外に未 commit の変更・未追跡のファイルがあれば起動しない（dry-run も同じ。exit 2）。logs/ だけの変更（無視していない logs/ でも）なら起動する"
newrepo smod; L="$wt/logs"
git -C "$wt" update-index --add --cacheinfo "160000,$(git -C "$wt" rev-parse HEAD),vendor/lib"
git -C "$wt" commit -qm 'test: サブモジュールの登録'
STUB_AGY_RESPONSE="$CLEAN" grv 2 sm-link
has "$T/out" 'サブモジュールがある'
[[ "$(calls)" == 0 ]] || fail "サブモジュール（mode 160000）があるのに agy を起動した"
newrepo smod2; L="$wt/logs"
print -r -- $'[submodule "vendor/lib"]\n\tpath = vendor/lib\n\turl = ./lib' > "$wt/.gitmodules"
git -C "$wt" add -A; git -C "$wt" commit -qm 'test: .gitmodules'
STUB_AGY_RESPONSE="$CLEAN" grv 2 sm-file
has "$T/out" 'サブモジュールがある'
[[ "$(calls)" == 0 ]] || fail ".gitmodules があるのに agy を起動した"
pass "サブモジュールがある（mode 160000 の登録か .gitmodules）なら起動しない（exit 2）"
newrepo author; L="$wt/logs"
git -C "$wt" config --unset user.name; git -C "$wt" config --unset user.email
print -r -- $'[user]\n\tname = Global User\n\temail = global@example.com' > "$T/global.gitconfig"
GIT_CONFIG_GLOBAL="$T/global.gitconfig" git -C "$wt" commit --allow-empty -qm 'test: 共通の設定の作者'
GIT_CONFIG_GLOBAL="$T/global.gitconfig" STUB_AGY_RESPONSE="$CLEAN" grv 0 au
argcheck "共通の設定にある作者を照合して渡さない（または値を渡した）" '"# commit の作者の照合" in a[-1] and "commit 1 件の作者は、すべて対象リポの有効な git の設定" in a[-1] and "global@example.com" not in a[-1] and "Global User" not in a[-1]'
git -C "$wt" -c user.name=Other -c user.email=other@example.com commit --allow-empty -qm 'test: 別の作者'
other_sha="$(git -C "$wt" rev-parse --short=12 HEAD)"
GIT_CONFIG_GLOBAL="$T/global.gitconfig" STUB_AGY_RESPONSE="$CLEAN" grv 0 au2 --mode full
argcheck "作者の不一致を、件数と commit の番号だけで渡さない（または名前・メールを渡した・表示させる指示が残った）" \
  '"commit 2 件のうち 1 件の作者が、対象リポの有効な git の設定" in a[-1]' "'$other_sha' in a[-1]" \
  '"other@example.com" not in a[-1] and "Other" not in a[-1] and "global@example.com" not in a[-1] and "Global User" not in a[-1]' \
  '"commit author" not in a[-1] and "--format='"'"'%an" not in a[-1] and "%h %an" not in a[-1]'
pass "作者名・メールが利用者の共通設定にあっても、親が元の設定で照合し、件数と一致しない commit の番号だけを渡す（値も、作者を表示させる指示も渡さない）"
# 作者の設定を変えたら、同じ HEAD でも前回の結果（前の設定での照合）を使わない（再利用の条件に作者の設定の指紋が入る）
GIT_CONFIG_GLOBAL="$T/global.gitconfig" STUB_AGY_RESPONSE="$CLEAN" grv 0 au2 --mode full
[[ "$(calls)" == 0 ]] || fail "同じ HEAD・同じ作者の設定なのに agy を起動した"
print -r -- $'[user]\n\tname = Global User\n\temail = changed@example.com' > "$T/global.gitconfig"
GIT_CONFIG_GLOBAL="$T/global.gitconfig" STUB_AGY_RESPONSE="$CLEAN" grv 0 au2 --mode full
[[ "$(calls)" == 1 ]] || fail "作者の設定を変えたのに、同じ HEAD の前回の結果を使った"
argcheck "設定を変えた後の照合で不一致を数えない" '"commit 2 件のうち 2 件の作者が" in a[-1] and "changed@example.com" not in a[-1]'
pass "作者の設定（user.name / user.email）を変えたら、同じ HEAD でも前回の結果を使わずに照合し直す"
# 混入の点検が合わせる大文字・小文字の設定（対象リポの core.ignoreCase）:
# - 未設定と明示した false は同じ false として扱い、同じ HEAD なら前回の結果を使う
# - 値を変えたら、同じ HEAD でも前回の結果を使わず、前回 NEEDS_FIX の修正回でも delta でなく full で履歴全体を再点検する
# - 読み取りに失敗・警告が出るときは未設定にせず、前回 CLEAN でも再利用しない。終了確認後に変わった値は記録に残さない
# - last_ignore_case の無い旧記録は最初の修正回だけ full になり、保存された次の修正回からは delta に戻る
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$T/global.gitconfig"
newrepo aicrepo; L="$wt/logs"
print -r -- $'logs/\n*.tmp' > "$wt/.gitignore"; git -C "$wt" add .gitignore; git -C "$wt" commit -qm 'test: *.tmp を無視する'
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
git -C "$wt" config --unset core.ignorecase 2>/dev/null || true
STUB_AGY_RESPONSE="$CLEAN" grv 0 aic-r1
[[ "$(calls)" == 1 ]] || fail "新しい系列の 1 回目で agy を起動しなかった"
git -C "$wt" config core.ignoreCase false
STUB_AGY_RESPONSE="$CLEAN" grv 0 aic-r2
[[ "$(calls)" == 0 ]] || fail "未設定のリポで core.ignoreCase=false を明示しただけなのに agy を起動した"
has "$L/aic-r2.done" 'skip-same-head'
git -C "$wt" config --unset core.ignoreCase
STUB_AGY_RESPONSE="$CLEAN" grv 0 aic-r2
[[ "$(calls)" == 0 ]] || fail "明示の false を消して未設定に戻しただけなのに agy を起動した"
git -C "$wt" config core.ignoreCase true
STUB_AGY_RESPONSE="$CLEAN" grv 0 aic-r2
[[ "$(calls)" == 1 ]] || fail "core.ignoreCase を true に変えたのに、同じ HEAD の前回の結果を使った"
# 設定ファイルの指定先がフォルダ・壊れた設定ファイルのとき、CLEAN でも同じ HEAD を省略しない
mkdir -p "$T/ic-dir-cfg"; print -r -- '[bad' > "$T/ic-broken-cfg"
for err_tag err_cfg in dir "$T/ic-dir-cfg" broken "$T/ic-broken-cfg"; do
  newrepo "aicerr-$err_tag"; L="$wt/logs"
  git -C "$wt" config --unset core.ignorecase 2>/dev/null || true
  GIT_CONFIG="$err_cfg" STUB_AGY_RESPONSE="$CLEAN" grv 0 "aice-$err_tag-r1"
  GIT_CONFIG="$err_cfg" STUB_AGY_RESPONSE="$CLEAN" grv 0 "aice-$err_tag-r2"
  [[ "$(calls)" == 1 ]] || fail "core.ignoreCase を読めない（$err_tag）のに同じ HEAD の CLEAN を再利用した"
  has "$L/aice-$err_tag-r2.evidence.md" 'モード: full'
done
pass "core.ignoreCase の未設定と明示した false は同じ再利用の値になり（同じ HEAD は省略）、true への変更や読取失敗では同じ HEAD でも点検し直す"
newrepo aicfix; L="$wt/logs"
print -r -- $'logs/\n*.tmp' > "$wt/.gitignore"; git -C "$wt" add .gitignore; git -C "$wt" commit -qm 'test: *.tmp を無視する'
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
git -C "$wt" config --unset core.ignorecase 2>/dev/null || true
print -r -- 'cached' > "$wt/UP.TMP"; git -C "$wt" add -f UP.TMP; git -C "$wt" commit -qm 'test: false の時点では当たらない UP.TMP'
STUB_AGY_RESPONSE=$'- [P2] a.txt:1 文言の指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icf-r1
hasnt "$L/icf-r1.prompt.md" 'UP.TMP（その commit の .gitignore の規則'
change 'a.txt だけ直す 1'
git -C "$wt" config core.ignoreCase false
STUB_AGY_RESPONSE=$'- [P2] a.txt:1 まだ残る指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icf-r2
has "$L/icf-r2.evidence.md" 'モード: delta'
change 'a.txt だけ直す 1b'
GIT_CONFIG="$T/ic-dir-cfg" STUB_AGY_RESPONSE=$'- [P2] a.txt:1 まだ残る指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icf-r2
has "$L/icf-r2.evidence.md" 'モード: full'
has "$L/icf-r2.prompt.md" '対象リポジトリの core.ignoreCase を読めない'
change 'a.txt だけ直す 1c'
STUB_AGY_RESPONSE=$'- [P2] a.txt:1 まだ残る指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icf-r2
change 'a.txt だけ直す 2'
git -C "$wt" config core.ignoreCase true
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_FINDINGS: YES\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN' grv 0 icf-r2
has "$L/icf-r2.evidence.md" 'モード: full'
has "$L/icf-r2.prompt.md" 'UP.TMP（その commit の .gitignore の規則 *.tmp（.gitignore 2 行目）で無視される'
has "$L/icf-r2.prompt.md" 'まだ残る指摘'
has "$L/icf-r2.done" 'VERDICT: CLEAN'
# 履歴の混入点検（review-history-inspect.py）にもモード選択時の core.ignoreCase（error を含む）をそのまま渡す:
# 開始時と終了時が true なのに点検の瞬間だけ git config が false を返しても、開始時の true で UP.TMP の混入を検出し、
# 開始時が error なのに点検の瞬間だけ false を返しても、勝手に false で照合せず「読めない」にする
newrepo aicinsp; L="$wt/logs"
print -r -- $'logs/\n*.tmp' > "$wt/.gitignore"; git -C "$wt" add .gitignore; git -C "$wt" commit -qm 'test: *.tmp を無視する'
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
git -C "$wt" config core.ignoreCase true
print -r -- 'cached' > "$wt/UP.TMP"; git -C "$wt" add -f UP.TMP; git -C "$wt" commit -qm 'test: true で当たる UP.TMP'
real_git_grv="$(whence -p git)"; iwrap="$T/grv-insp-git"; mkdir -p "$iwrap"
print -rl -- '#!/bin/sh' \
  'if [ "${GIT_NO_LAZY_FETCH:-}" = 1 ]; then' \
  '  case " $* " in *" config --bool --get core.ignoreCase "*) printf "%s\n" "$GRV_INSPECT_IC"; exit 0 ;; esac' \
  'fi' \
  'exec "$GRV_REAL_GIT" "$@"' > "$iwrap/git"
chmod +x "$iwrap/git"
GIT_NO_LAZY_FETCH=0 PATH="$iwrap:$PATH" GRV_REAL_GIT="$real_git_grv" GRV_INSPECT_IC=false \
  STUB_AGY_RESPONSE=$'- [P2] a.txt:1 別件の指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icinsp-r1
has "$L/icinsp-r1.prompt.md" 'UP.TMP（その commit の .gitignore の規則 *.tmp（.gitignore 2 行目）で無視される'
python3 -IB -c 'import json, sys; assert json.load(open(sys.argv[1], encoding="utf-8")).get("last_ignore_case") == "true"' "$L/.icinsp.review-state" \
  || fail "開始時・終了時とも true なのに last_ignore_case=true が残らない"
GIT_NO_LAZY_FETCH=0 PATH="$iwrap:$PATH" GRV_REAL_GIT="$real_git_grv" GRV_INSPECT_IC=false GIT_CONFIG="$T/ic-dir-cfg" \
  STUB_AGY_RESPONSE=$'- [P2] a.txt:1 別件の指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icinsp-err-r1
has "$L/icinsp-err-r1.prompt.md" '対象リポジトリの core.ignoreCase を読めない'
hasnt "$L/icinsp-err-r1.prompt.md" '禁止・無視対象・巨大ファイルに当たるパスは見つからなかった'
# 終了時の整合性確認のあと保存直前に false → true へ変わっても、偽の true を保存せず次の修正回は full になる
# （作業パスに $ やコマンド置換の形が含まれても、固定本文＋環境変数の git ラッパーは再解釈せず正しい場所を見る）
pwn_grv="$T/grv-race-pwn"; pwn_grv_cmd="$T/grv-race-pwn-cmd"
print -rl -- '#!/bin/sh' ': > "$GRV_PWN_MARK"' > "$pwn_grv_cmd"; chmod +x "$pwn_grv_cmd"
sp_dir="$T/sp-\$stub-\$(\$GRV_PWN_CMD)-\`\$GRV_PWN_CMD\`"
mkdir -p "$sp_dir"
base="$sp_dir/base-aicrace"; wt="$sp_dir/wt-aicrace"; L="$wt/logs"
git init -q -b main "$base"; lanes_test_assert_repo "$base"
print -r -- 'logs/' > "$base/.gitignore"; print -r -- '元の内容 aicrace' > "$base/a.txt"
git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
git -C "$base" worktree add -q -b feat/aicrace "$wt"
git -C "$wt" config user.name "Test User"; git -C "$wt" config user.email you@example.com; git -C "$wt" config commit.gpgSign false
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
git -C "$wt" config core.ignoreCase false
rwrap="$T/grv-race-git"; mkdir -p "$rwrap"
print -rl -- '#!/bin/sh' \
  '[ -f "$GRV_RACE_EVIDENCE" ] && "$GRV_REAL_GIT" -C "$GRV_RACE_WT" config core.ignoreCase true' \
  'exec "$GRV_REAL_GIT" "$@"' > "$rwrap/git"
chmod +x "$rwrap/git"
PATH="$rwrap:$PATH" GRV_REAL_GIT="$real_git_grv" GRV_RACE_EVIDENCE="$L/icr-r1.evidence.md" GRV_RACE_WT="$wt" \
  GRV_PWN_CMD="$pwn_grv_cmd" GRV_PWN_MARK="$pwn_grv" \
  STUB_AGY_RESPONSE=$'- [P2] a.txt:1 競合指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icr-r1
[[ ! -e "$pwn_grv" && "$(git -C "$wt" config --get core.ignoreCase)" == true ]] \
  || fail "特殊文字を含む作業パスで git ラッパーが展開されたか、競合変更が発火していない"
python3 -IB -c 'import json, sys; assert "last_ignore_case" not in json.load(open(sys.argv[1], encoding="utf-8"))' "$L/.icr.review-state" \
  || fail "終了確認後に変わった core.ignoreCase を記録に残した"
change '競合後の修正'
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_FINDINGS: YES\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN' grv 0 icr-r2
has "$L/icr-r2.evidence.md" 'モード: full'
# 旧い版の記録（last_ignore_case が無い .review-state）で続く系列は、最初の修正回だけ full で見直し、保存後は delta に戻る
wt="$T/wt-aicfix"; L="$wt/logs"
python3 -I -c 'import json, sys
p = sys.argv[1]; d = json.load(open(p, encoding="utf-8"))
d["last_verdict"] = "VERDICT: NEEDS_FIX"; d["last_report"] = "- [P2] a.txt:1 旧記録の指摘\nVERDICT: NEEDS_FIX"; d.pop("last_ignore_case", None)
open(p, "w", encoding="utf-8").write(json.dumps(d, ensure_ascii=False) + "\n")' "$L/.icf.review-state"
change '旧記録の後の修正 1'
STUB_AGY_RESPONSE=$'- [P2] a.txt:1 次の指摘（起きる条件: 普通の入力）\\nVERDICT: NEEDS_FIX' grv 0 icf-r2
has "$L/icf-r2.evidence.md" 'モード: full'
change '旧記録の後の修正 2'
STUB_AGY_RESPONSE=$'RESOLVED_PREVIOUS_FINDINGS: YES\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN' grv 0 icf-r2
has "$L/icf-r2.evidence.md" 'モード: delta'
unset GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL
# 隔離の既定（冒頭の lanes_test_git_isolate が置く GIT_CONFIG_NOSYSTEM=1）に戻す（後半も git のシステム設定を読まない）
export GIT_CONFIG_NOSYSTEM=1
pass "前回 NEEDS_FIX の修正回でも core.ignoreCase が変われば full で前の commit の混入まで再点検する（未設定→false は delta、設定警告・終了後変更・旧記録は full）"
# 指示書はコマンドの形で書き換えない。親がレビュー範囲の commit の一覧（短い SHA と件名）と変更統計（git diff --stat）を埋め込み、
# 子には履歴・作者を表示し得るコマンドを使わないよう書く。テンプレの履歴・作者の確認の項目は、固定の文言のまま埋め込みを参照する
# 文に差し替える（full・delta とも）。案件固有の指示・前回の指摘本文にある git の呼び出し（git blame を含む）はそのまま渡して起動する
tplcheck() {   # <指示書のファイル> <範囲に入るはずの commit の件名>
  python3 -I - "$1" "$2" <<'PY' || fail "指示書のテンプレの差し替え・埋め込み・約束が足りない: $1"
import sys
t, subject = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2]
head = t.split("# Gemini レビューの約束")[0]
for s in ("git log", "git show", "commit author"):
    assert s not in head, "テンプレの部分に残る: " + s
assert "「commit の作者の照合」" in head and "「レビュー範囲の commit と変更統計」" in head, "テンプレの項目が埋め込みを参照しない"
assert "履歴・作者を表示し得る git のコマンド（`git log`・`git show`・`git blame`・`git shortlog`" in t, "履歴を表示するコマンドを使わない約束が無い"
hist = t.split("# レビュー範囲の commit と変更統計（ランチャが作った。作者は含まない）")[1].split("\n# ")[0]
assert subject in hist and "a.txt" in hist, "埋め込みに範囲の commit の件名・変更統計が無い"
assert "Test User" not in t and "you@example.com" not in t, "作者の名前・メールが指示書に入った"
PY
}
newrepo nm; L="$wt/logs"
change 'r1 の変更'
print -r -- '担当の変更を確かめる。`git log --stat`・`git show HEAD`・`git log --pretty=fuller` で確認する' > "$T/prompt-author.md"
GRV_PROMPT="$T/prompt-author.md" STUB_AGY_RESPONSE=$'- [P1] `git show --stat` の作者欄が残る（起きる条件: 普通の起動）\\nVERDICT: NEEDS_FIX' grv 0 nm-r1
has "$L/nm-r1.evidence.md" 'モード: full'
tplcheck "$L/nm-r1.prompt.md" 'test: r1 の変更'
has "$L/nm-r1.prompt.md" '`git log --stat`・`git show HEAD`・`git log --pretty=fuller` で確認する'
change '直した'
GRV_PROMPT="$T/prompt-author.md" STUB_AGY_RESPONSE="$CLEAN" grv 0 nm-r2
has "$L/nm-r2.evidence.md" 'モード: delta'
argcheck "delta の指示書に前回の指摘本文が引き継がれない" '"# 前回の未解決指摘" in a[-1] and "の作者欄が残る" in a[-1]'
tplcheck "$L/nm-r2.prompt.md" 'test: 直した'
pass "full・delta とも、テンプレの履歴・作者の確認の項目は親の埋め込み（範囲の commit の件名・変更統計・作者の照合）を参照する文に差し替え、子には履歴・作者を表示し得るコマンドを使わないよう書く（案件固有の指示は書き換えない）"
print -r -- '担当の変更を確かめる。経緯は `git blame a.txt` で見る' > "$T/prompt-blame.md"
GRV_PROMPT="$T/prompt-blame.md" STUB_AGY_RESPONSE="$CLEAN" grv 0 nm-blame --mode full
has "$L/nm-blame.prompt.md" '経緯は `git blame a.txt` で見る'
has "$L/nm-blame.done" 'VERDICT: CLEAN'
pass "案件固有の指示に git blame などがあっても、指示書を書き換えず・起動を拒否せずに渡す（使わない約束は子への指示で伝える）"
# 比較起点（統合先の枝）がこの枝より先に進んでいても、埋め込む変更統計は分岐点からの変更だけ（統合先だけの変更を逆向きに含めない）
newrepo ahead; L="$wt/logs"
change '枝の変更'
print -r -- '統合先だけ' > "$base/dev-only.txt"; git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 統合先だけの変更'
git -C "$wt" update-ref refs/remotes/origin/develop "$(git -C "$base" rev-parse HEAD)"
STUB_AGY_RESPONSE="$CLEAN" grv 0 ah --dry-run
python3 -I - "$L/ah.dry-run.prompt.md" <<'PY' || fail "統合先が先に進んだとき、埋め込む範囲の commit・変更統計が分岐点からの変更になっていない"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
hist = t.split("# レビュー範囲の commit と変更統計（ランチャが作った。作者は含まない）")[1].split("\n# ")[0]
assert "test: 枝の変更" in hist and "a.txt" in hist, hist
assert "dev-only.txt" not in hist and "統合先だけの変更" not in hist, hist
PY
pass "比較起点が先に進んでいても、埋め込む commit の一覧と変更統計はこの枝の変更だけ（変更統計は分岐点からの差分）"
# 分岐点と HEAD だけの変更統計では消える、途中で追加して消した禁止ファイルも、各 commit の変更パスと混入の点検に載る（内容は埋めない）
newrepo dropped; L="$wt/logs"
token='GRV_SECRET_TOKEN_NOT_FOR_PROMPT'
print -r -- "$token" > "$wt/.env"
git -C "$wt" add -f -- .env
git -C "$wt" commit -qm 'test: 途中の秘密ファイル'
added="$(git -C "$wt" rev-parse --short=12 HEAD)"
git -C "$wt" rm -q .env
change '秘密ファイルを消す'
STUB_AGY_RESPONSE="$CLEAN" grv 0 drop --dry-run
python3 -I - "$L/drop.dry-run.prompt.md" "$added" "$token" <<'ENDDROP' || fail "途中で追加して消した禁止ファイルの点検が指示書に無い、または内容が漏れている"
import sys
t, sha, token = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2], sys.argv[3]
hist = t.split("# レビュー範囲の commit と変更統計（ランチャが作った。作者は含まない）")[1].split("\n# ")[0]
assert "各 commit の変更パス" in hist and "混入の点検" in hist, hist
assert "commit " + sha + " の A .env（" in hist and "秘密らしい名前" in hist and "HEAD には無い（途中で消したが、公開履歴に残る）" in hist, hist
assert token not in t, "秘密ファイルの内容が指示書に漏れている"
stat = hist.split("- 変更統計")[1].split("- 各 commit の変更パス")[0]
assert ".env" not in stat, stat
ENDDROP
pass "途中で追加して消した禁止ファイルも、各 commit の変更パスと混入の点検に載る（内容は埋め込まない）"
# 混入の点検（review-history-inspect.py）: 比較起点の後の各 commit を、その commit の時点の .gitignore と生のパスで照合する。
# - 規則に反する混入（無視されるパスを新しく持ち込んだ）と、要確認候補（名前・大きさ・前から追跡している無視対象の変更）と、判定できなかったものを分ける
# - 正規の run-*.sh の変更・.gitignore の例外（!.env.example）で許可した見本・比較起点からあったファイルの削除は数えない
# - マージ commit 自体で生じた変更も点検し、表示と点検で同じ一覧を使う
# - 引用符・タブ・前後の空白を含む名前も実名で照合し（Git の表示用の引用を通さない・前後の空白を削らない）、表示だけ引用する
# - 変更時点の規則で見る（あとで規則から外した .log は混入、あとで規則に足した .cfg は混入ではない）
newrepo insp; L="$wt/logs"
print -r -- $'logs/\n.env*\n!.env.example\n*.log' > "$wt/.gitignore"
mkdir -p "$wt/tools"; print -r -- '#!/bin/sh' > "$wt/tools/run-tool.sh"
python3 -I -c 'import sys; open(sys.argv[1], "wb").write(b"\0" * 1100000)' "$wt/old-big.bin"
print -r -- 'x' > "$wt/keep.log"; mkdir -p "$wt/cfg"; print -r -- 'x' > "$wt/cfg/site.pem"
git -C "$wt" add -A; git -C "$wt" add -f keep.log; git -C "$wt" commit -qm 'test: 比較起点までの準備'
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
from="$(git -C "$wt" rev-parse HEAD)"
print -r -- 'echo ok' >> "$wt/tools/run-tool.sh"; print -r -- 'EXAMPLE_ONLY=' > "$wt/.env.example"; git -C "$wt" rm -q old-big.bin
print -r -- 'y' >> "$wt/keep.log"; print -r -- 'y' >> "$wt/cfg/site.pem"
git -C "$wt" add -A; git -C "$wt" commit -qm 'test: 正規のファイルの変更・見本・削除・前から追跡しているファイルの変更'
c2="$(git -C "$wt" rev-parse --short=12 HEAD)"
mkdir -p "$wt/q\"uo" "$wt/ta"$'\t'"b"
for f in "q\"uo/.env" "ta"$'\t'"b/.env" " .env" ".env "; do print -r -- "$token" > "$wt/$f"; done
print -r -- '#!/bin/sh' > "$wt/run-new.sh"
git -C "$wt" add -f -A; git -C "$wt" commit -qm 'test: 紛らわしい名前'
weird="$(git -C "$wt" rev-parse --short=12 HEAD)"
print -r -- 'x' > "$wt/tmp.log"; git -C "$wt" add -f tmp.log; git -C "$wt" commit -qm 'test: 当時は無視されるログ'
logsha="$(git -C "$wt" rev-parse --short=12 HEAD)"
print -r -- $'logs/\n.env*\n!.env.example' > "$wt/.gitignore"; git -C "$wt" add -A; git -C "$wt" commit -qm 'test: ログを規則から外す'
print -r -- 'x' > "$wt/later.cfg"; git -C "$wt" add -A; git -C "$wt" commit -qm 'test: 当時は無視されない設定'
print -r -- 'later.cfg' >> "$wt/.gitignore"; git -C "$wt" add -A; git -C "$wt" commit -qm 'test: あとで規則に足す'
mkdir -p "$wt/we"$'\n'"ird"; print -r -- 'x' > "$wt/we"$'\n'"ird/f.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm 'test: 改行を含むフォルダ'
git -C "$base" checkout -q -b side; print -r -- 'side' > "$base/side.txt"; git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 横の変更'
git -C "$wt" merge -q --no-ff --no-commit side
print -r -- "$token" > "$wt/.env.local"; git -C "$wt" add -f .env.local; git -C "$wt" commit -qm 'test: マージで足す'
merge="$(git -C "$wt" rev-parse --short=12 HEAD)"
STUB_AGY_RESPONSE="$CLEAN" grv 0 insp --dry-run
cp -- "$L/insp.dry-run.prompt.md" "$T/insp.prompt.md"
inspcheck() {   # <指示書のファイル>
  python3 -I - "$1" "$weird" "$logsha" "$merge" "$token" "$c2" <<'ENDINSP' || fail "混入の点検の分類・表示が違う: $1"
import sys
t, weird, logsha, merge, token, c2 = open(sys.argv[1], encoding="utf-8").read(), *sys.argv[2:7]
hist = t.split("# レビュー範囲の commit と変更統計（ランチャが作った。作者は含まない）")[1].split("\n# ")[0]
listing = hist.split("- 各 commit の変更パス")[1].split("- 混入の点検")[0]
bad = hist.split("- 規則に反する混入")[1].split("- 要確認候補")[0]
maybe = hist.split("- 要確認候補")[1].split("- 判定できなかったもの")[0]
unknown = hist.split("- 判定できなかったもの")[1]
# マージ commit 自体で足したパスも、一覧と点検の両方に同じ commit で載る
assert merge + " AA .env.local" in listing, listing
assert "commit " + merge + " の AA .env.local（" in bad, bad
# 引用符・タブ・前後の空白を含む名前は実名で照合し、表示だけ引用する（生のタブ・改行は指示書に入れない）
for shown in ('"q\\"uo/.env"', '"ta\\tb/.env"', '".env "'):
    assert "commit " + weird + " の A " + shown + "（" in bad, (shown, bad)
assert "commit " + weird + " の A \" .env\"（秘密らしい名前）" in maybe, maybe
assert "ta\tb" not in t and "we\nird" not in t, "生のタブ・改行が指示書に入った"
# 名前だけで候補にしたもの（規則には反しない）は候補に分け、正規のファイルの変更・許可した見本・削除は数えない
assert "run-new.sh（名前が run-*.sh" in maybe and "run-new.sh" not in bad, (bad, maybe)
for name in ("tools/run-tool.sh", ".env.example", "old-big.bin", "later.cfg", "side.txt"):
    assert name not in bad and name not in maybe, (name, bad, maybe)
assert " M tools/run-tool.sh" in listing and " A .env.example" in listing and " D old-big.bin" in listing, listing
# 前から追跡しているファイルの変更は混入に数えない。ただし無視されるファイル・秘密らしい名前のファイルの変更は要確認候補にする
assert "commit " + c2 + " の M keep.log（その commit の .gitignore の規則 *.log（.gitignore 4 行目）で無視されるファイルを変更した" in maybe, maybe
assert "commit " + c2 + " の M cfg/site.pem（秘密らしい名前のファイルを変更した）" in maybe, maybe
assert "keep.log" not in bad and "site.pem" not in bad, bad
# 変更時点の規則: あとで規則から外したログは、持ち込んだ時点で無視されていたので混入
assert "commit " + logsha + " の A tmp.log（その commit の .gitignore の規則 *.log（.gitignore 4 行目）で無視される" in bad, bad
# 照合できないもの（改行を含むフォルダ）は「判定できなかったもの」に分け、「見つからなかった」と書かない
assert '"we\\nird/f.txt"（パスの形を照合に使えない' in unknown, unknown
assert "見つからなかった" not in hist, hist
assert "規則に反する混入（その commit の時点の .gitignore で無視されるパスを、新しく持ち込んだ）: 5 件" in hist, bad
assert token not in t, "秘密らしいファイルの内容が指示書に漏れている"
ENDINSP
}
inspcheck "$T/insp.prompt.md"
pass "混入の点検は、変更時点の規則と生のパスで照合し、規則に反する混入・要確認候補・判定できなかったものを分ける（マージ自体の変更も含む。正規の run-*.sh・許可した見本・削除は数えない。前から追跡している無視対象・秘密らしい名前の変更は候補）"
# 動作前提の python3（macOS 付属の 3.9 など、3.11 以前）でも、点検処理そのものが動いて同じ結果になる。
# 3.11 以前の python3 があれば、ランチャ全体（親の補助処理）もその python3 に固定して dry-run する
# macOS の /usr/bin/python3 は開発ツールへの仮の入口で、開発ツールが無いと導入の画面を出すので呼ばない
# （開発ツールの場所（xcode-select -p）にある python3 を直接使う）。macOS 以外は /usr/bin/python3 も候補にする
old_py=""; py_cands=()
if [[ "$(uname -s)" == Darwin ]]; then
  dev="$(xcode-select -p 2>/dev/null)" || dev=""
  [[ -n "$dev" && -x "$dev/usr/bin/python3" ]] && py_cands+=("$dev/usr/bin/python3")
else
  py_cands+=(/usr/bin/python3)
fi
for c in python3.11 python3.10 python3.9 python3.8; do p="$(command -v "$c" 2>/dev/null)" && py_cands+=("$p"); done
for p in "${py_cands[@]}"; do
  [[ -x "$p" ]] || continue
  exe="$(cd / && "$p" -I -c 'import sys; print(sys.executable if (3, 8) <= sys.version_info[:2] < (3, 12) else "")' 2>/dev/null)" || continue
  [[ -n "$exe" && -x "$exe" ]] && { old_py="$exe"; break; }
done
if [[ -n "$old_py" ]]; then
  "$old_py" -I "$LANES_DIR/review-history-inspect.py" "$wt" "$from" > "$T/insp-old.out" || fail "3.11 以前の python3（$old_py）で点検処理が動かない"
  python3 -I "$LANES_DIR/review-history-inspect.py" "$wt" "$from" > "$T/insp-new.out" || fail "点検処理が動かない"
  cmp -s "$T/insp-old.out" "$T/insp-new.out" || { diff "$T/insp-old.out" "$T/insp-new.out" >&2; fail "3.11 以前の python3 と今の python3 で点検の結果が違う"; }
  LANES_PY_FIXED="$old_py" STUB_AGY_RESPONSE="$CLEAN" grv 0 insp-old --dry-run
  inspcheck "$L/insp-old.dry-run.prompt.md"
  pass "3.11 以前の python3（$("$old_py" -I -c 'import platform; print(platform.python_version())')）でも点検処理が動き、今の python3 と同じ結果になる（ランチャ全体をその python3 に固定しても同じ）"
else
  print -r -- "LANES_PARTIAL: 3.11 以前の python3 が無いので、古い Python で点検処理を動かす確かめを省いた"
fi
# 比較起点を読めない・16 進でないときは、点検処理は何も出さずに終了コード 1（呼び出し側が「点検できなかった」と書く）
rc=0; out="$(python3 -I "$LANES_DIR/review-history-inspect.py" "$wt" "--all" 2>&1)" || rc=$?
(( rc == 1 )) && [[ -z "$out" ]] || fail "16 進でない比較起点で点検処理が止まらない（rc=$rc）"
rc=0; out="$(python3 -I "$LANES_DIR/review-history-inspect.py" "$wt" "0123456789abcdef0123456789abcdef01234567" 2>&1)" || rc=$?
(( rc == 1 )) && [[ -z "$out" ]] || fail "読めない比較起点で点検処理が止まらない（rc=$rc）"
pass "比較起点を読めない・16 進でないときは、点検処理は何も出さずに終了コード 1"
# 点検の細かい規則（点検処理を直接呼ぶ）:
# - .gitignore の有無と種類は木で確かめる（リンクの .gitignore はリンク先の名前を規則にしない。部分 clone で中身が無ければ判定できない）
# - 秘密鍵の拡張子（.key・.p8）は規則に無くても名前で要確認候補（途中で足して消した鍵も載る）
# - 大文字・小文字の扱いは対象リポの core.ignoreCase に合わせる・フォルダの規則の出典も引用して表示する
# - 「HEAD には無い」は HEAD の木で確かめる（別の枝で同じ名前を足して消しても、HEAD に残っていれば書かない）
hi="$T/hist2"; git init -q -b main "$hi"; lanes_test_assert_repo "$hi"
git -C "$hi" config user.name "Test User"; git -C "$hi" config user.email you@example.com; git -C "$hi" config commit.gpgSign false
hic() { git -C "$hi" add -A 2>/dev/null; git -C "$hi" commit -qm "test: $1" 2>/dev/null; }
print -r -- '*.tmp' > "$hi/.gitignore"; print -r -- 'x' > "$hi/a.txt"; hic '起点'
hfrom="$(git -C "$hi" rev-parse HEAD)"
mkdir -p "$hi/ln"; print -r -- 'x' > "$hi/ln/rules.txt"; ln -s rules.txt "$hi/ln/.gitignore"; hic 'リンクの .gitignore'
mkdir -p "$hi/certs"; print -r -- 'dummy' > "$hi/certs/server.key"; print -r -- 'dummy' > "$hi/AuthKey_TEST0000.p8"; hic '鍵を足す'
git -C "$hi" rm -q certs/server.key; hic '鍵を消す'
mkdir -p "$hi/ta"$'\t'"b"; print -r -- '*.secret' > "$hi/ta"$'\t'"b/.gitignore"; hic 'フォルダの規則'
print -r -- 'x' > "$hi/ta"$'\t'"b/x.secret"; git -C "$hi" add -f -- "ta"$'\t'"b/x.secret"; git -C "$hi" commit -qm 'test: 規則に当たる'
print -r -- 'x' > "$hi/UP.TMP"; git -C "$hi" add -f -- UP.TMP; git -C "$hi" commit -qm 'test: 大文字の名前'
git -C "$hi" checkout -q -b side "$hfrom" 2>/dev/null
print -r -- 'side' > "$hi/keep.pem"; hic '横で足す'; git -C "$hi" rm -q keep.pem; hic '横で消す'
git -C "$hi" checkout -q main 2>/dev/null
print -r -- 'main' > "$hi/keep.pem"; hic '本線で足す'
git -C "$hi" merge -q --no-ff -m 'test: 横を取り込む' side 2>/dev/null
[[ -f "$hi/keep.pem" && -L "$hi/ln/.gitignore" ]] || fail "点検の細かい規則の一時リポを作れない"
hist2check() {   # <出力> <core.ignoreCase>
  python3 -I - "$1" "$2" <<'ENDH2' || fail "点検の細かい規則が違う（core.ignoreCase=$2）: $1"
import sys
t, ic = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2]
bad = t.split("- 規則に反する混入")[1].split("- 要確認候補")[0]
maybe = t.split("- 要確認候補")[1].split("- 判定できなかったもの")[0]
unknown = t.split("- 判定できなかったもの")[1]
assert "- 判定できなかったもの（照合に失敗した。「該当なし」ではない）: 0 件。" in t, unknown
# リンクの .gitignore は規則として読まない（リンク先の名前 rules.txt を規則にしない）
assert "ln/rules.txt" not in bad and "ln/rules.txt" not in maybe, (bad, maybe)
# フォルダの規則の出典も引用して表示する（生のタブを入れない）
assert '"ta\\tb/x.secret"（その commit の .gitignore の規則 *.secret（"ta\\tb/.gitignore" 1 行目）で無視される' in bad, bad
assert "\t" not in t, "生のタブが出力に入った"
# 対象リポの core.ignoreCase に合わせる（false なら UP.TMP は *.tmp に当たらない）
if ic == "true":
    assert "UP.TMP（その commit の .gitignore の規則 *.tmp（.gitignore 1 行目）で無視される" in bad, bad
else:
    assert "UP.TMP" not in bad and "UP.TMP" not in maybe, (bad, maybe)
# 秘密鍵の拡張子は、規則に無くても名前で要確認候補（規則に反する混入にはしない）。途中で消した鍵には HEAD に無いことを添える
assert " の A certs/server.key（秘密らしい名前。HEAD には無い（途中で消したが、公開履歴に残る））" in maybe, maybe
assert " の A AuthKey_TEST0000.p8（秘密らしい名前）" in maybe, maybe
assert "server.key" not in bad and "AuthKey" not in bad, bad
# 別の枝で同じ名前を足して消しても、HEAD に残っているものには「HEAD には無い」と書かない
keep = [l for l in maybe.splitlines() if "keep.pem" in l]
assert len(keep) == 2 and all("（秘密らしい名前）" in l and "HEAD には無い" not in l for l in keep), keep
ENDH2
}
for ic in false true; do
  git -C "$hi" config core.ignoreCase "$ic"
  python3 -I "$LANES_DIR/review-history-inspect.py" "$hi" "$hfrom" "$T" > "$T/hist2-$ic.out" || fail "点検処理が動かない（core.ignoreCase=$ic）"
  hist2check "$T/hist2-$ic.out" "$ic"
done
pass "点検は、リンクの .gitignore を規則にせず、秘密鍵の拡張子を要確認候補にし、対象リポの core.ignoreCase に合わせ、規則の出典も引用し、HEAD に残っているかを HEAD の木で確かめる"
# 部分 clone（中身を取っていない）では、.gitignore の中身を取得できないので「判定できなかったもの」に分ける（「規則なし」にしない）。
# 変更 1 件につき 1 回だけ数える（大きさと規則の両方を確かめられなくても、件数は変更の数）
git -C "$hi" config uploadpack.allowFilter true
git clone -q --no-local --filter=blob:none --no-checkout "file://$hi" "$T/hist2-pc" 2>/dev/null || fail "部分 clone を作れない"
python3 -I "$LANES_DIR/review-history-inspect.py" "$T/hist2-pc" "$hfrom" "$T" > "$T/hist2-pc.out" || fail "部分 clone で点検処理が動かない"
python3 -I - "$T/hist2-pc.out" <<'ENDPC' || fail "部分 clone で .gitignore の中身を取得できないのに、判定できなかったものに分けていない: $T/hist2-pc.out"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
unknown = t.split("- 判定できなかったもの")[1]
assert "- 判定できなかったもの（照合に失敗した。「該当なし」ではない）: 9 件（理由別: 大きさが分からない 9・規則と照合できない 9）" in t, unknown
assert "UP.TMP（大きさを確かめられない・その commit の時点の .gitignore の中身を取得できない（部分 clone など））" in unknown, unknown
assert "見つからなかった" not in t, t
ENDPC
pass "部分 clone で .gitignore の中身を取得できないときは「判定できなかったもの」に分ける（規則なしにしない。変更 1 件につき 1 回数える）"
# 鍵の候補はパスの最後の名前の末尾で判定する（ルート直下の .key・.p8 も、下のフォルダの .key も、名前の途中に改行がある鍵の名前も候補。
# 大文字・小文字を区別しない。内容は開かない）。途中で足して消した鍵には HEAD に無いことを添える
h4="$T/hist4"; git init -q -b main "$h4"; lanes_test_assert_repo "$h4"
git -C "$h4" config user.name "Test User"; git -C "$h4" config user.email you@example.com; git -C "$h4" config commit.gpgSign false
h4c() { git -C "$h4" add -A 2>/dev/null; git -C "$h4" commit -qm "test: $1" 2>/dev/null; }
print -r -- 'x' > "$h4/a.txt"; h4c '起点'
h4from="$(git -C "$h4" rev-parse HEAD)"
mkdir -p "$h4/sub"; for f in .key .P8 sub/.key $'a\nb.key' $'c\nd.P8'; do print -r -- 'dummy' > "$h4/$f"; done; h4c '鍵の名前'
git -C "$h4" rm -q -- $'a\nb.key' $'c\nd.P8'; h4c '名前の途中に改行がある鍵を消す'
[[ -f "$h4/.key" && -f "$h4/sub/.key" ]] || fail "鍵の名前の一時リポを作れない"
python3 -I "$LANES_DIR/review-history-inspect.py" "$h4" "$h4from" "$T" > "$T/hist4.out" || fail "鍵の名前の点検処理が動かない"
python3 -I - "$T/hist4.out" <<'ENDH4' || fail "鍵の候補を最後の名前の末尾で判定していない: $T/hist4.out"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
maybe = t.split("- 要確認候補")[1].split("- 判定できなかったもの")[0]
assert "- 判定できなかったもの（照合に失敗した。「該当なし」ではない）: 0 件。" in t, t
for shown in (".key", ".P8", "sub/.key"):
    assert " の A " + shown + "（秘密らしい名前）" in maybe, (shown, maybe)
for shown in ('"a\\nb.key"', '"c\\nd.P8"'):
    assert " の A " + shown + "（秘密らしい名前。HEAD には無い（途中で消したが、公開履歴に残る））" in maybe, (shown, maybe)
assert "見つからなかった" not in t, t
ENDH4
pass "鍵の候補は最後の名前の末尾で判定する（ルート直下・下のフォルダ・名前の途中の改行で差が出ない。大文字・小文字を区別しない）"
# 親フォルダの木は、末尾の / を付けたまま問い合わせる:
# - 過去に bundle/ の下へ足し、HEAD で bundle が通常ファイルに置き換わっていても、その本文を取得しない（「HEAD には無い」は添える）
# - 名前の末尾が復帰文字のフォルダは、そのフォルダの規則で照合する（復帰文字の無い同じ名前のフォルダの木を読まない）
h3="$T/hist3"; git init -q -b main "$h3"; lanes_test_assert_repo "$h3"
git -C "$h3" config user.name "Test User"; git -C "$h3" config user.email you@example.com; git -C "$h3" config commit.gpgSign false
h3c() { git -C "$h3" add -A 2>/dev/null; git -C "$h3" commit -qm "test: $1" 2>/dev/null; }
body_marker='HIST3_BODY_MARKER_NOT_FOR_FETCH'; cr=$'cr\r'
print -r -- 'x' > "$h3/a.txt"; h3c '起点'
h3from="$(git -C "$h3" rev-parse HEAD)"
mkdir -p "$h3/bundle"; print -r -- 'dummy' > "$h3/bundle/part.pem"; h3c 'フォルダの下に足す'
git -C "$h3" rm -rq bundle; print -r -- "$body_marker" > "$h3/bundle"; h3c '同じ名前の通常ファイルに置き換える'
mkdir -p "$h3/cr" "$h3/$cr"; print -r -- 'x' > "$h3/cr/plain.txt"; print -r -- '*.secret' > "$h3/$cr/.gitignore"; h3c '末尾が復帰文字のフォルダの規則'
print -r -- 'x' > "$h3/$cr/x.secret"; git -C "$h3" add -f -- "$cr/x.secret"; git -C "$h3" commit -qm 'test: 規則に当たる'
h3cr="$(git -C "$h3" rev-parse --short=12 HEAD)"
[[ -f "$h3/bundle" && -f "$h3/$cr/x.secret" && -f "$h3/cr/plain.txt" ]] || fail "末尾の / の一時リポを作れない"
# cat-file --batch の応答を写し取る git の入口（本物の git へそのまま渡す）。点検が取得した本文に、置き換えたファイルの中身が無いことを見る
real_git="$(whence -p git)"; gw="$T/hist3-gitwrap"; mkdir -p "$gw"
print -rl -- '#!/bin/sh' \
  'for a; do [ "$a" = --batch ] && { "$LANES_REAL_GIT" "$@" | tee -a "$LANES_CAT_LOG"; exit 0; }; done' \
  'exec "$LANES_REAL_GIT" "$@"' > "$gw/git"
chmod +x "$gw/git"
: > "$T/hist3-cat.log"
PATH="$gw:$PATH" LANES_REAL_GIT="$real_git" LANES_CAT_LOG="$T/hist3-cat.log" \
  python3 -I "$LANES_DIR/review-history-inspect.py" "$h3" "$h3from" "$T" > "$T/hist3.out" || fail "末尾の / の点検処理が動かない"
python3 -I - "$T/hist3.out" "$T/hist3-cat.log" "$body_marker" "$h3cr" <<'ENDH3' || fail "親フォルダの木を末尾の / を付けて問い合わせていない: $T/hist3.out"
import sys
t, cat, marker, crsha = open(sys.argv[1], encoding="utf-8").read(), open(sys.argv[2], "rb").read(), sys.argv[3], sys.argv[4]
bad = t.split("- 規則に反する混入")[1].split("- 要確認候補")[0]
maybe = t.split("- 要確認候補")[1].split("- 判定できなかったもの")[0]
assert b" tree " in cat, "cat-file --batch の応答を写し取れていない"
assert marker.encode() not in cat, "HEAD で通常ファイルに置き換わったフォルダの本文を取得した"
assert "- 判定できなかったもの（照合に失敗した。「該当なし」ではない）: 0 件。" in t, t
# 置き換わったフォルダの下に足したものは、HEAD には無い（HEAD の木で確かめる）
assert " の A bundle/part.pem（秘密らしい名前。HEAD には無い（途中で消したが、公開履歴に残る））" in maybe, maybe
# 末尾が復帰文字のフォルダの規則で照合する（表示だけ引用する）
assert "commit " + crsha + ' の A "cr\\r/x.secret"（その commit の .gitignore の規則 *.secret（"cr\\r/.gitignore" 1 行目）で無視される' in bad, bad
assert "見つからなかった" not in t, t
ENDH3
pass "親フォルダの木は末尾の / を付けて問い合わせる（通常ファイルに置き換わったフォルダの本文を取得しない・末尾が復帰文字のフォルダの規則で照合する）"
# .gitignore の応答は、親フォルダの木が「通常ファイル」と示した本文だけを Trees.blobs に残し、
# フォルダ（木）・リンク・サブモジュールの応答は点検中に貯め込まない（配下が変わるたびに木が増えても残らず、点検結果も変わらない）
h5="$T/hist5"; git init -q -b main "$h5"; lanes_test_assert_repo "$h5"
git -C "$h5" config user.name "Test User"; git -C "$h5" config user.email you@example.com; git -C "$h5" config commit.gpgSign false
h5c() { git -C "$h5" add -f -A 2>/dev/null; git -C "$h5" commit -qm "test: $1" 2>/dev/null; }
print -r -- 'x' > "$h5/a.txt"; h5c '起点'
h5from="$(git -C "$h5" rev-parse HEAD)"
mkdir -p "$h5/d_dir/.gitignore" "$h5/d_ln" "$h5/d_sub" "$h5/d_reg"
print -r -- '*.log' > "$h5/d_dir/.gitignore/f1.txt"; print -r -- 'x' > "$h5/d_dir/a.log"
print -r -- '*.log' > "$h5/d_ln/rules"; ln -s rules "$h5/d_ln/.gitignore"; print -r -- 'x' > "$h5/d_ln/a.log"
print -r -- 'x' > "$h5/d_sub/a.log"
print -r -- '*.log' > "$h5/d_reg/.gitignore"; print -r -- 'x' > "$h5/d_reg/a.log"
git -C "$h5" add -f -A
git -C "$h5" update-index --add --cacheinfo "160000,$h5from,d_sub/.gitignore"
git -C "$h5" commit -qm 'test: 4 種類の .gitignore（1 回目）'
print -r -- '*.log' > "$h5/d_dir/.gitignore/f2.txt"; print -r -- 'y' > "$h5/d_dir/b.log"
print -r -- 'y' > "$h5/d_reg/b.log"
h5c 'フォルダの .gitignore の配下を変え、通常ファイルの規則は同じまま変更を足す'
python3 -I "$LANES_DIR/review-history-inspect.py" "$h5" "$h5from" "$T" > "$T/hist5.out" || fail "4 種類の .gitignore の点検処理が動かない"
mkdir -p "$T/rhi-copy"; cp "$LANES_DIR/review-history-inspect.py" "$T/rhi-copy/review-history-inspect.py"
python3 -IB - "$LANES_DIR/review-history-inspect.py" "$h5" "$h5from" "$T/hist5.out" "$T/rhi-copy/review-history-inspect.py" <<'ENDH5' || fail "通常ファイル以外の .gitignore の本文が残っている、または点検結果が違う: $T/hist5.out"
import importlib.util, os, sys
for mod_path in (sys.argv[1], sys.argv[5]):
    spec = importlib.util.spec_from_file_location("rhi", mod_path)
    rhi = importlib.util.module_from_spec(spec); spec.loader.exec_module(rhi)
assert not os.path.exists(os.path.join(os.path.dirname(sys.argv[5]), "__pycache__")), "__pycache__ が作られた"
wt, start, out = sys.argv[2], sys.argv[3], open(sys.argv[4], encoding="utf-8").read()
env = dict(os.environ, LC_ALL="C", GIT_NO_LAZY_FETCH="1", GIT_ALLOW_PROTOCOL="lanes-no-transport")
commits, head = rhi.read_changes(wt, start, env)
targets = [ch for _, _, cs in commits for ch in cs if not ch.deleted]
ignores = {(ch.sha, d) for ch in targets for d in rhi.dirs_of(ch.path) or []}
trees = rhi.Trees(wt, ignores, head, [ch.path for ch in targets if ch.new], env)
kept = [(k[1], v) for k, v in trees.blobs.items() if v is not None]
assert len(kept) == 2 and all(d == b"d_reg/" and v[1] == b"blob" and v[2] == b"*.log\n" for d, v in kept), kept
assert kept[0][1] is kept[1][1], "同じ通常ファイルの .gitignore 本文を共有していない"
for c, d in sorted(ignores):
    if d != b"d_reg/":
        assert trees.blobs[(c, d)] is None and trees.gitignore(c, d) == (b"", ""), (d, trees.blobs[(c, d)])
bad = out.split("- 規則に反する混入")[1].split("- 要確認候補")[0]
assert "- 判定できなかったもの（照合に失敗した。「該当なし」ではない）: 0 件。" in out, out
assert "d_reg/a.log（その commit の .gitignore の規則 *.log（d_reg/.gitignore 1 行目）で無視される" in bad, bad
assert "d_reg/b.log（その commit の .gitignore の規則 *.log（d_reg/.gitignore 1 行目）で無視される" in bad, bad
for untouched in ("d_dir/", "d_ln/", "d_sub/"):
    assert untouched not in bad, (untouched, bad)
ENDH5
# read_ignore_case も rvd_ignore_case と同じく、設定先がフォルダ・壊れた設定・読めない設定（警告あり）では未設定にせず None を返し、
# 第 4 引数で core.ignoreCase（true / false / error / 空）が渡されたときは渡された値（空は自分で読む）に従う
mkdir -p "$T/h5-dircfg"; print -r -- '[bad' > "$T/h5-badcfg"
print -r -- $'[core]\n\tignoreCase = true' > "$T/h5-unrcfg"; chmod 000 "$T/h5-unrcfg"
git -C "$h5" config --unset core.ignorecase 2>/dev/null || true
python3 -IB - "$LANES_DIR/review-history-inspect.py" "$h5" "$T/h5-dircfg" "$T/h5-badcfg" "$T/h5-unrcfg" "$hi" "$hfrom" "$T" <<'ENDH5IC' || fail "read_ignore_case または第 4 引数の core.ignoreCase の扱いが期待と違う"
import importlib.util, os, subprocess, sys
spec = importlib.util.spec_from_file_location("rhi", sys.argv[1])
rhi = importlib.util.module_from_spec(spec); spec.loader.exec_module(rhi)
wt, dircfg, badcfg, unrcfg, hi, hfrom, tmpd = sys.argv[2:9]
base_env = dict(os.environ, LC_ALL="C", GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
assert rhi.read_ignore_case(wt, base_env) == "false"
for bad in (dircfg, badcfg, unrcfg):
    assert rhi.read_ignore_case(wt, dict(base_env, GIT_CONFIG=bad)) is None, bad
assert rhi.read_ignore_case(wt, dict(base_env, GIT_TRACE="2")) is None
subprocess.run(["git", "-C", wt, "config", "core.ignoreCase", "false"], check=True)
assert rhi.read_ignore_case(wt, dict(base_env, GIT_CONFIG_GLOBAL=dircfg)) is None
def run_cli(*extra):
    p = subprocess.run([sys.executable, "-IB", sys.argv[1], hi, hfrom, tmpd, *extra], env=base_env, capture_output=True, text=True, check=True)
    return p.stdout
subprocess.run(["git", "-C", hi, "config", "core.ignoreCase", "false"], check=True)
assert "UP.TMP（その commit の .gitignore の規則 *.tmp" in run_cli("true")
for empty_arg in ((), ("",)):
    out_f = run_cli(*empty_arg)
    assert "UP.TMP（その commit の .gitignore の規則 *.tmp" not in out_f and "対象リポジトリの core.ignoreCase を読めない" not in out_f
assert "対象リポジトリの core.ignoreCase を読めない" in run_cli("error")
subprocess.run(["git", "-C", hi, "config", "core.ignoreCase", "true"], check=True)
assert "UP.TMP（その commit の .gitignore の規則 *.tmp" not in run_cli("false") and "対象リポジトリの core.ignoreCase を読めない" not in run_cli("false")
for empty_arg in ((), ("",)):
    assert "UP.TMP（その commit の .gitignore の規則 *.tmp" in run_cli(*empty_arg)
ENDH5IC
chmod 600 "$T/h5-unrcfg"
pass "点検は通常ファイルの .gitignore の本文だけを保持し、.pyc を作らず、core.ignoreCase の読み取り警告も判定不能にする"

# 途中で設定を差し替えた確認（core.ignoreCase の場面など）の後も、終わりまで git のシステム設定を読まない状態が続いている
[[ "${GIT_CONFIG_NOSYSTEM-}" == 1 ]] || fail "テストの途中で GIT_CONFIG_NOSYSTEM=1 が外れたまま後半を回した（git のシステム設定を読む状態）"

print -r -- "PASS: $count 件 / EXIT:0"
