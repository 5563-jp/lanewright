#!/bin/bash
# chk-run.sh / prepare-screen-qa.sh / vercel_autoredeploy.py の自己テスト
# 実行: bash lanes/tests/test-chk-run.sh
set -u
[ -n "${ZSH_VERSION:-}" ] && setopt NO_BG_NICE SH_WORD_SPLIT 2>/dev/null || true
source "$(cd "$(dirname "$0")" && pwd -P)/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

caller_pwd=$(pwd -P) || exit 1
L=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
repo_top=$(cd "$L/../.." && pwd -P) || exit 1

# 確認コマンドの例として本物の npm（Node.js に付属）で package.json の scripts を回す。無ければ理由を出して止める
# （黙って対象外にしない。自己テストの前提として README の「前提」に Node.js・npm を書いてある）
command -v npm >/dev/null 2>&1 || { echo "ERROR: このテストは npm を使う（PATH に無い）。Node.js（npm 付き）を入れてから再実行する" >&2; exit 1; }
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || { echo "HOME が無効: ${HOME:-}" >&2; exit 1; }
if [ -n "${LANES_SCRATCH:-}" ] && [ ! -d "$LANES_SCRATCH" ]; then
  echo "LANES_SCRATCH が存在しない: $LANES_SCRATCH" >&2; exit 1
fi
if [ -n "${TMPDIR:-}" ] && [ ! -d "$TMPDIR" ]; then
  echo "TMPDIR が存在しない: $TMPDIR" >&2; exit 1
fi

base_tmp="${TEST_CHK_RUN_ROOT:-${LANES_SCRATCH:-${TMPDIR:-/tmp}}}"
base_tmp="${base_tmp%/}"
[ -n "$base_tmp" ] && [ -d "$base_tmp" ] || { echo "一時領域の親ディレクトリが無い: $base_tmp" >&2; exit 1; }
real_base=$(cd "$base_tmp" && pwd -P) || { echo "一時領域の親を解決できない: $base_tmp" >&2; exit 1; }
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
lanes_test_git_isolate "$real_base"

root=$(TMPDIR="$real_base" mktemp -d "$real_base/test-chk-run.XXXXXX") || { echo "一時領域の作成に失敗" >&2; exit 1; }
real_root=$(cd "$root" && pwd -P) || { echo "一時領域の解決に失敗: $root" >&2; exit 1; }
case "$real_root" in
  "$real_base"/test-chk-run.*) ;;
  *) echo "一時領域のパスが想定外: $real_root" >&2; exit 1 ;;
esac

cleanup() {
  cd / 2>/dev/null || true
  case "${real_root:-}" in
    "$real_base"/test-chk-run.*) rm -rf "$real_root" 2>/dev/null || true ;;
  esac
}
trap cleanup EXIT

mkdir -p "$real_root/r" "$real_root/out" || { echo "作業ディレクトリの作成に失敗: $real_root" >&2; exit 1; }
cd "$real_root/r" || { echo "作業ディレクトリへの移動に失敗: $real_root/r" >&2; exit 1; }
real_r=$(pwd -P) || exit 1
case "$real_r" in
  "$real_root"/r) ;;
  *) echo "現在のディレクトリが一時領域内ではない: $real_r" >&2; exit 1 ;;
esac
if [ "$real_r" = "$caller_pwd" ] || [ "$real_r" = "$L" ] || [ "$real_r" = "$repo_top" ]; then
  echo "作業先が呼び出し元または本体リポジトリと同一: $real_r" >&2
  exit 1
fi

export PYTHONPYCACHEPREFIX="$real_root/pycache"
git init -q || exit 1
lanes_test_assert_repo .
git config user.email t@t || exit 1
git config user.name t || exit 1
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"echo tc","test":"echo 3 件 OK","build":"echo build","smoke:iphone":"echo SMOKE_OK"}}
J
mkdir -p src docs; echo x > src/a.ts; echo d > docs/a.md; git add -A; git commit -qm c1 || exit 1
# 確認コマンドは設定キー LANES_CHECK_CMD で渡す（対象リポに .lanes/check.sh があればそちらが優先）
unset LANES_CHECK_CMD
export CHK_CACHE="$real_root/passed.tsv"
# npm がネットワークに触らないようにする（更新のお知らせの確認を止め、オフラインで動かす）
export npm_config_update_notifier=false npm_config_offline=true
export LANES_CHECK_CMD='npm run typecheck && npm test && npm run build && npm run smoke:iphone'
run() { bash "$L/chk-run.sh" "$real_root/r" 49999 "$real_root/out" "$@"; }
pass=0; fail=0
ok() { pass=$((pass+1)); echo "ok   $1"; }
ng() { fail=$((fail+1)); echo "FAIL $1"; }
has() { if grep -qE "$3" <<< "$2"; then ok "$1"; else ng "$1（'$3' が無い）"; printf '%s\n' "$2" | sed 's/^/     /'; fi; }
hasnt() { if grep -qE "$3" <<< "$2"; then ng "$1（'$3' がある）"; else ok "$1"; fi; }

o=$(run); rc=$?;     has  "初回は全部回す"            "$o" '^check=0（'; has "初回を記録" "$o" '^recorded=.*full'; [ $rc = 0 ] && ok "初回 exit 0" || ng "初回 exit $rc"
hasnt "記録したときは「通ったが記録しない」の行を出さない" "$o" '^record=no'
o=$(run);            has  "同じ tree は飛ばす"        "$o" '^skip=same-tree'; has "check 行は残す" "$o" '^check=0 SKIP\(same-tree\)'
o=$(run --force);    has  "--force は回す"            "$o" '^check=0（'
echo d2 >> docs/a.md; mkdir -p src/tests; echo t > src/tests/x.test.ts; git add -A; git commit -qm docs
o=$(run);            has  "docs・テストだけは tc・test" "$o" '^check=0（'; has "docs・テスト差分でも build を回す" "$o" '^check=0（'; has "smoke も回す" "$o" '^check=0（'
o=$(run);            has  "その tree も次は飛ばす"    "$o" '^skip=same-tree'
echo y >> src/a.ts; git commit -qam code
o=$(run);            has  "コード変更は全部"          "$o" '^check=0（'; has "smoke も回す" "$o" '^check=0（'
echo z >> src/a.ts
o=$(run);            hasnt "未 commit の変更があると飛ばさない" "$o" 'skip='; hasnt "未 commit は記録しない" "$o" '^recorded='
# 通ったのに記録しないときは、黙らずに理由を出す（次も省かない・レビューが親の記録を使い回せない理由が分かるように）
has  "未 commit で記録しない理由を出す" "$o" '^record=no reason=uncommitted（.*未 commit の変更か未追跡のファイルがある: src/a\.ts）$'
git checkout -q -- src/a.ts
git checkout -q -b release HEAD; git commit -q --allow-empty -m rel
o=$(run);            has  "release 枝（tree 同じ）は飛ばす" "$o" '^skip=same-tree'

# ---- 問い合わせ（--query）: 回さずに、記録を使い回せるかだけ答える。何も実行・作成しない ----
q() { bash "$L/chk-run.sh" "$real_root/r" --query "$@"; }
qmark="$real_root/qmark"
saved_cmd=$LANES_CHECK_CMD
export LANES_CHECK_CMD="touch $qmark"
o=$(run);            has  "問い合わせの準備: 記録する" "$o" '^recorded='
rm -f "$qmark"; out_before=$(ls -la "$real_root/out"); lines_before=$(wc -l < "$CHK_CACHE")
o=$(q); rc=$?
has  "問い合わせ: 記録ありで yes"        "$o" '^reuse=yes$'
has  "問い合わせ: 記録の head を出す"    "$o" '^head=[0-9a-f]{12}$'
has  "問い合わせ: 記録の日時を出す"      "$o" '^recorded=.+'
has  "問い合わせ: 確認コマンドの種類"    "$o" '^check=LANES_CHECK_CMD$'
[ $rc = 0 ] && ok "問い合わせ: yes は exit 0" || ng "問い合わせ: yes なのに exit $rc"
[ ! -e "$qmark" ] && ok "問い合わせ: 確認コマンドを実行しない" || ng "問い合わせ: 確認コマンドを実行した"
[ "$(wc -l < "$CHK_CACHE")" = "$lines_before" ] && ok "問い合わせ: 記録を書かない" || ng "問い合わせ: 記録を書いた"
[ "$(ls -la "$real_root/out")" = "$out_before" ] && ok "問い合わせ: 出力先を書き換えない" || ng "問い合わせ: 出力先を書き換えた"
o=$(LANES_ENTRY_PREFLIGHT=1 LANES_REVIEW_REUSE_CHECKS=1 LANES_REVIEW_REQUIRE_CHECKS=1 q); has "問い合わせ: 入口・ランチャの制御の値は指紋に入れない" "$o" '^reuse=yes$'
has  "問い合わせ: 照合した入力の指紋を出す" "$o" '^fp=.+'
# 指紋から外す制御の値は、確認コマンドにも届かない（届くと、値で結果を変えられるのに「同じ」と扱ってしまう）
o=$(LANES_REVIEW_REUSE_CHECKS=1 LANES_REVIEW_REQUIRE_CHECKS=1 LANES_ENTRY_PREFLIGHT=1 LANES_CHECK_CMD='test -z "${LANES_REVIEW_REUSE_CHECKS:-}${LANES_REVIEW_REQUIRE_CHECKS:-}${LANES_ENTRY_PREFLIGHT:-}"' run --force); rc=$?
[ $rc = 0 ] && ok "制御の値（LANES_REVIEW_REUSE_CHECKS・LANES_REVIEW_REQUIRE_CHECKS・LANES_ENTRY_PREFLIGHT）は確認コマンドに渡さない" || ng "制御の値が確認コマンドに届いた（exit ${rc}）"
o=$(LANES_CHECK_CMD="touch $qmark.b" q); rc=$?
has  "問い合わせ: 確認コマンドの変更で no" "$o" '^reuse=no reason=input-changed$'; [ $rc = 1 ] && ok "問い合わせ: no は exit 1" || ng "問い合わせ: no なのに exit $rc"
o=$(EXTRA_FOR_TEST=1 q); has "問い合わせ: 環境変数の違いで no" "$o" '^reuse=no reason=input-changed$'
echo w >> docs/a.md
o=$(q);              has  "問い合わせ: 未 commit の変更で no" "$o" '^reuse=no reason=uncommitted$'
git commit -qam q2
o=$(q);              has  "問い合わせ: tree が違えば no" "$o" '^reuse=no reason=no-record$'
[ ! -e "$qmark" ] && ok "問い合わせ: no のときも実行しない" || ng "問い合わせ: no のときに確認コマンドを実行した"
o=$(CHK_CACHE="$real_root/nocache/sub/passed.tsv" q)
has  "問い合わせ: 記録が無ければ no" "$o" '^reuse=no reason=no-record$'
[ ! -e "$real_root/nocache" ] && ok "問い合わせ: 記録のフォルダを作らない" || ng "問い合わせ: 記録のフォルダを作った"
[ "$(awk -F'\t' 'END{print NF}' "$CHK_CACHE")" = "8" ] && ok "成功の記録（passed.tsv）は 8 列を維持する" || ng "成功の記録の列数が 8 でない: $(awk -F'\t' 'END{print NF}' "$CHK_CACHE")"
printf '%s\tx\tfull\tx\tx\tx\n' "$(git rev-parse 'HEAD^{tree}')" > "$real_root/old.tsv"
o=$(CHK_CACHE="$real_root/old.tsv" q); has "問い合わせ: 旧形式（port・outdir の無い）記録は使わない" "$o" '^reuse=no reason=no-record$'
o=$(LANES_CONF="$real_root/none.conf" LANES_CHECK_CMD='' q); has "問い合わせ: 確認コマンドが無ければ no" "$o" '^reuse=no reason=no-check$'
q extra >/dev/null 2>&1; rc=$?; [ $rc = 2 ] && ok "問い合わせ: 余計な引数は exit 2" || ng "問い合わせ: 余計な引数で exit $rc"
bash "$L/chk-run.sh" "$real_root/no-such-wt" --query >/dev/null 2>&1; rc=$?; [ $rc = 2 ] && ok "問い合わせ: worktree が無ければ exit 2" || ng "問い合わせ: worktree が無いのに exit $rc"
# Issue #114: BASH_ENV・ENV が環境にあっても startup-env で断らず、親が同じ環境で記録していれば問い合わせは reuse=yes になる。
# worktree が無い・git の作業ツリーでないフォルダは今までどおり exit 2
mkdir -p "$real_root/not-git"
se_real_git=$(command -v git) || { echo "git が PATH に無い" >&2; exit 1; }
o=$(bash "$L/chk-run.sh" "$real_root/not-git" --query 2>&1); rc=$?
{ [ $rc = 2 ] && printf '%s\n' "$o" | grep -qF "git 作業ツリーではない: $real_root/not-git" && ! printf '%s\n' "$o" | grep -q '^reuse='; } \
  && ok "問い合わせ: git でないフォルダは exit 2" || ng "問い合わせ: git でないのに exit $rc: $o"
se_file="$real_root/harmless-startup.sh"
printf '%s\n' ': # 何もしない起動時の設定' > "$se_file"
for se in "BASH_ENV=$se_file" "ENV=$se_file"; do
  o=$(env "$se" bash "$L/chk-run.sh" "$real_root/no-such-wt" --query 2>&1); rc=$?
  { [ $rc = 2 ] && printf '%s\n' "$o" | grep -qF "worktree が無い: $real_root/no-such-wt" && ! printf '%s\n' "$o" | grep -q '^reuse='; } \
    && ok "問い合わせ: ${se%%=*} があっても worktree が無ければ exit 2" || ng "問い合わせ: ${se%%=*} があると worktree が無いのに exit $rc: $o"
  o=$(env "$se" bash "$L/chk-run.sh" "$real_root/not-git" --query 2>&1); rc=$?
  { [ $rc = 2 ] && printf '%s\n' "$o" | grep -qF "git 作業ツリーではない: $real_root/not-git" && ! printf '%s\n' "$o" | grep -q '^reuse='; } \
    && ok "問い合わせ: ${se%%=*} があっても git でないフォルダは exit 2" || ng "問い合わせ: ${se%%=*} があると git でないフォルダで exit $rc: $o"
done
se_cache="$real_root/se-passed.tsv"
o=$(env BASH_ENV="$se_file" ENV="$se_file" CHK_CACHE="$se_cache" LANES_CHECK_CMD="/usr/bin/true" bash "$L/chk-run.sh" "$real_root/r" 49999 "$real_root/out-se" 2>&1); rc=$?
has "BASH_ENV がある環境で記録できる" "$o" '^recorded='
o=$(env BASH_ENV="$se_file" ENV="$se_file" CHK_CACHE="$se_cache" LANES_CHECK_CMD="/usr/bin/true" bash "$L/chk-run.sh" "$real_root/r" --query 2>&1); rc=$?
{ [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "BASH_ENV がある環境で記録し、同じ環境から問い合わせると reuse=yes" || ng "BASH_ENV がある環境での問い合わせ失敗 (rc=$rc): $o"
# BASH_ENV・ENV 自体は除外の後に消してから内部 bash と確認コマンドを起動し指紋にも入れないため、値が変わっても外しても確認環境は同じ（reuse=yes）
se_file_alt="$real_root/harmless-startup-alt.sh"
printf '%s\n' ': # 別の何もしない起動時の設定' > "$se_file_alt"
o=$(env BASH_ENV="$se_file_alt" ENV="$se_file_alt" CHK_CACHE="$se_cache" LANES_CHECK_CMD="/usr/bin/true" bash "$L/chk-run.sh" "$real_root/r" --query 2>&1); rc=$?
{ [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "何もしない BASH_ENV・ENV のパスを変えて問い合わせても reuse=yes" || ng "何もしない BASH_ENV・ENV のパス変更時の問い合わせが期待外 (rc=$rc): $o"
o=$(env CHK_CACHE="$se_cache" LANES_CHECK_CMD="/usr/bin/true" bash "$L/chk-run.sh" "$real_root/r" --query 2>&1); rc=$?
{ [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "何もしない BASH_ENV を外して問い合わせても（確認コマンドに渡らないため）reuse=yes" || ng "何もしない BASH_ENV を外した問い合わせが期待外 (rc=$rc): $o"
# 一方、最初の bash が読む BASH_ENV が除外対象外の環境変数を export していた場合は、BASH_ENV を外すとその変数が無くなるため input-changed
se_export_file="$real_root/export-startup.sh"
printf '%s\n' 'export DUMMY_FROM_BASH_ENV=1' > "$se_export_file"
se_cache2="$real_root/se-passed2.tsv"
o=$(env BASH_ENV="$se_export_file" CHK_CACHE="$se_cache2" LANES_CHECK_CMD="/usr/bin/true" bash "$L/chk-run.sh" "$real_root/r" 49999 "$real_root/out-se2" 2>&1); rc=$?
has "通常変数を export する BASH_ENV がある環境で記録できる" "$o" '^recorded='
o=$(env CHK_CACHE="$se_cache2" LANES_CHECK_CMD="/usr/bin/true" bash "$L/chk-run.sh" "$real_root/r" --query 2>&1); rc=$?
{ [ $rc = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "通常変数を足す BASH_ENV を外して問い合わせると input-changed" || ng "通常変数を足す BASH_ENV を外した問い合わせが期待外 (rc=$rc): $o"

# Issue #114・#117: chk-run.sh も固定 15 個と LANES_STRIP_ENV_FILE の名前を外してから回し（.lanes/check.sh と LANES_CHECK_CMD の両方）、
# 除外の後に BASH_ENV・ENV を消し、値を戻さずに照合が合い、一覧の名前の増減で古い記録を使い回さず、
# 呼び出し元の LANES_DIR と inside=false を確認コマンドに残し、環境変数の印や入れ子呼び出しでも除外を省かず、
# 外す前も補助シェルも PATH の偽 dirname・zsh・bash を起動しない
strip_repo="$real_root/r-strip"
strip_list="$real_root/chk-strip.list"
strip_cache="$real_root/chk-strip-passed.tsv"
strip_seen="$real_root/chk-strip-seen.txt"
printf '%s\n' 'DUMMY_CHK_STRIP' > "$strip_list"
mkdir -p "$strip_repo"
(
  cd "$strip_repo" || exit 1
  git init -q && lanes_test_assert_repo . && git config user.email s@s && git config user.name s
  echo s > a.txt && git add a.txt && git commit -qm init
)
# 1) LANES_CHECK_CMD の形 + inside=false（#117）+ 外部 LANES_DIR・cache_base・CHK_STRIPPED_NAMES の保持 + LANES_CHK_ENV_LOADED=1 耐性 + BASH_ENV 鍵再注入防止
revive_be="$real_root/revive-bashenv.sh"
revive_be_post_mark="$real_root/revive-bashenv-post.mark"
cat > "$revive_be" <<'SH_BE'
# 除外後（OPENAI_API_KEY が消えた後）に内部の bash や確認コマンドの bash がこのファイルを読んだときだけ印を残す
if [ -z "${OPENAI_API_KEY+x}" ] && [ -n "${TEST_REVIVE_POST_MARK:-}" ]; then
  printf 'post-strip-loaded\n' >> "$TEST_REVIVE_POST_MARK"
fi
export OPENAI_API_KEY="revived-by-bashenv-fixed"
export DUMMY_CHK_STRIP="revived-by-bashenv-listed"
SH_BE
strip_cmd='python3 -I -c '\''import json, os; keys=("OPENAI_API_KEY","DUMMY_CHK_STRIP","DUMMY_CHK_KEEP","inside","LANES_DIR","BASH_ENV","ENV","cache_base","cache_parent","cache_trimmed","stripped_key","CHK_STRIPPED_NAMES"); open(os.environ["TEST_CHK_SEEN"],"w",encoding="utf-8").write(json.dumps({k: os.environ.get(k) for k in keys}))'\'''
rm -f "$strip_seen" "$revive_be_post_mark"
o=$(env LANES_CHK_ENV_LOADED=1 BASH_ENV="$revive_be" ENV="$revive_be" TEST_REVIVE_POST_MARK="$revive_be_post_mark" \
  LANES_DIR="$real_root/not-lanes-dir" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="dummy-fixed-val" DUMMY_CHK_STRIP="dummy-listed-val" DUMMY_CHK_KEEP="keep-val" inside="false" \
  cache_base="X" cache_parent="P" cache_trimmed="T" stripped_key="S" CHK_STRIPPED_NAMES="Y" \
  TEST_CHK_SEEN="$strip_seen" LANES_CHECK_CMD="$strip_cmd" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-strip-cmd" 2>&1); rc=$?
[ $rc = 0 ] && has "LANES_CHECK_CMD: 外す対象・印・BASH_ENV 付きで成功" "$o" '^check=0（LANES_CHECK_CMD）$' || ng "LANES_CHECK_CMD: 失敗 (rc=$rc): $o"
if [ -f "$strip_seen" ] && python3 -I - "$strip_seen" "$real_root/not-lanes-dir" <<'PY_SEEN_CMD'
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d == {
    "OPENAI_API_KEY": None,
    "DUMMY_CHK_STRIP": None,
    "DUMMY_CHK_KEEP": "keep-val",
    "inside": "false",
    "LANES_DIR": sys.argv[2],
    "BASH_ENV": None,
    "ENV": None,
    "cache_base": "X",
    "cache_parent": "P",
    "cache_trimmed": "T",
    "stripped_key": "S",
    "CHK_STRIPPED_NAMES": "Y",
}, d
PY_SEEN_CMD
then
  ok "LANES_CHECK_CMD: 固定名・一覧名・BASH_ENV・ENV は届かず、LANES_DIR・inside=false・cache_base=X・CHK_STRIPPED_NAMES=Y 等は元の値のまま届く"
else
  ng "LANES_CHECK_CMD: 確認コマンドの環境が期待外: $(cat "$strip_seen" 2>/dev/null || true)"
fi
# 除外の後の内部 bash と確認の bash -c は BASH_ENV を一度も読まないこと（初回の除外前読込を成功条件にはしない）
if [ ! -e "$revive_be_post_mark" ]; then
  ok "BASH_ENV: 除外後の内部 bash と確認の bash -c は起動設定ファイルを読まない"
else
  ng "BASH_ENV: 除外後のシェルが起動設定を読んだ: $(cat "$revive_be_post_mark" 2>/dev/null || true)"
fi

# 内部入口（--_lanes-chk-internal）を直接呼んでも除外を省略できないこと（本実行は exit 2・確認コマンド未実行、問い合わせは state-error）
int_bypass_mark="$real_root/int-bypass-ran"
rm -f "$int_bypass_mark"
o=$(env CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="bypass-fixed-never-print" DUMMY_CHK_STRIP="bypass-listed-never-print" \
  LANES_CHECK_CMD="touch $int_bypass_mark" \
  bash "$L/chk-run.sh" --_lanes-chk-internal "$strip_repo" 49998 "$real_root/out-int-bypass" 2>&1); rc=$?
if [ $rc = 2 ] && [ ! -e "$int_bypass_mark" ] && [ -n "$o" ] \
  && ! printf '%s\n' "$o" | grep -qE 'bypass-fixed-never-print|bypass-listed-never-print'; then
  ok "内部引数直呼び出し（本実行）: 除外されていない環境では確認コマンドを実行せず理由を出して exit 2"
else
  ng "内部引数直呼び出し（本実行）が期待外 (rc=$rc): $o"
fi
o=$(env CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="bypass-fixed-never-print" DUMMY_CHK_STRIP="bypass-listed-never-print" \
  LANES_CHECK_CMD="touch $int_bypass_mark" \
  bash "$L/chk-run.sh" --_lanes-chk-internal "$L" "OPENAI_API_KEY" "$strip_repo" 49998 "$real_root/out-int-bypass2" 2>&1); rc=$?
if [ $rc = 2 ] && [ ! -e "$int_bypass_mark" ]; then
  ok "内部引数直呼び出し（偽の部品パス・集合引数付き）: exit 2 で確認コマンドを実行しない"
else
  ng "内部引数直呼び出し（偽引数付き）が期待外 (rc=$rc): $o"
fi
o=$(env CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_STRIP="bypass-listed-only-never-print" \
  LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" --_lanes-chk-internal "$strip_repo" --query 2>&1); rc=$?
if [ $rc = 1 ] && [ "$o" = "reuse=no reason=state-error" ] && [ ! -e "$int_bypass_mark" ]; then
  ok "内部引数直呼び出し（--query）: 一覧名が残っていれば reuse=no reason=state-error（exit 1）"
else
  ng "内部引数直呼び出し（--query）が期待外 (rc=$rc): $o"
fi
# 呼び出し元から compgen という名前の関数（空出力で成功する形・失敗する形の両方）を export した環境で内部入口を直接呼んでも、
# 変数展開による直接確認で必ず止まり、確認コマンドは一度も動かないこと
for cg_mode in noop fail; do
  rm -f "$int_bypass_mark"
  o=$(env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-$real_root}" \
    CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
    OPENAI_API_KEY="compgen-fn-fixed-never-print" DUMMY_CHK_STRIP="compgen-fn-listed-never-print" \
    LANES_CHECK_CMD="touch $int_bypass_mark" \
    CG_MODE="$cg_mode" TARGET_CHK="$L/chk-run.sh" TARGET_REPO="$strip_repo" TARGET_OUT="$real_root/out-cg-$cg_mode" \
    /bin/bash -c '
      if [ "$CG_MODE" = noop ]; then compgen() { :; }; else compgen() { return 1; }; fi
      export -f compgen
      unset CG_MODE
      exec /bin/bash "$TARGET_CHK" --_lanes-chk-internal "$TARGET_REPO" 49998 "$TARGET_OUT"
    ' 2>&1); rc=$?
  if [ $rc = 2 ] && [ ! -e "$int_bypass_mark" ] && [ -n "$o" ] \
    && ! printf '%s\n' "$o" | grep -qE 'compgen-fn-fixed-never-print|compgen-fn-listed-never-print'; then
    ok "内部引数直呼び出し + export 関数 compgen (${cg_mode}・本実行): 確認コマンドを実行せず値を出さずに exit 2"
  else
    ng "内部引数直呼び出し + export 関数 compgen (${cg_mode}・本実行) が期待外 (rc=$rc, mark=$( [ -e "$int_bypass_mark" ] && echo 1 || echo 0 )): $o"
  fi
  o=$(env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-$real_root}" \
    CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
    OPENAI_API_KEY="compgen-fn-fixed-never-print" DUMMY_CHK_STRIP="compgen-fn-listed-never-print" \
    LANES_CHECK_CMD="touch $int_bypass_mark" \
    CG_MODE="$cg_mode" TARGET_CHK="$L/chk-run.sh" TARGET_REPO="$strip_repo" \
    /bin/bash -c '
      if [ "$CG_MODE" = noop ]; then compgen() { :; }; else compgen() { return 1; }; fi
      export -f compgen
      unset CG_MODE
      exec /bin/bash "$TARGET_CHK" --_lanes-chk-internal "$TARGET_REPO" --query
    ' 2>&1); rc=$?
  if [ $rc = 1 ] && [ "$o" = "reuse=no reason=state-error" ] && [ ! -e "$int_bypass_mark" ]; then
    ok "内部引数直呼び出し + export 関数 compgen (${cg_mode}・--query): reuse=no reason=state-error（exit 1）"
  else
    ng "内部引数直呼び出し + export 関数 compgen (${cg_mode}・--query) が期待外 (rc=$rc): $o"
  fi
done

# 確認コマンドの中から別の chk-run.sh を入れ子で呼ぶ形でも、内側で固定名と一覧名が必ず外れること
nested_seen="$real_root/nested-chk-seen.txt"
nested_inner_script="$real_root/nested-inner.sh"
cat > "$nested_inner_script" <<'EOF_NESTED_INNER'
#!/bin/bash
exec python3 -I -c 'import json, os; keys=("OPENAI_API_KEY","DUMMY_CHK_STRIP","BASH_ENV","LANES_DIR"); open(os.environ["TEST_NESTED_SEEN"],"w",encoding="utf-8").write(json.dumps({k: os.environ.get(k) for k in keys}))'
EOF_NESTED_INNER
chmod +x "$nested_inner_script"
nested_outer_script="$real_root/nested-outer.sh"
cat > "$nested_outer_script" <<'EOF_NESTED_OUTER'
#!/bin/bash
export OPENAI_API_KEY="reinjected-inside-outer-check"
export DUMMY_CHK_STRIP="reinjected-listed-inside-outer-check"
export BASH_ENV="$TEST_NESTED_BE"
export LANES_CHK_ENV_LOADED=1
export LANES_DIR="$TEST_NESTED_CALLER_LANES_DIR"
export LANES_STRIP_ENV_FILE="$TEST_NESTED_STRIP_LIST"
export CHK_CACHE="$TEST_NESTED_CACHE"
export LANES_CHECK_CMD="$TEST_NESTED_INNER_CMD"
exec /bin/bash "$TEST_NESTED_KIT_L/chk-run.sh" "$TEST_NESTED_REPO" 49995 "$TEST_NESTED_OUTDIR"
EOF_NESTED_OUTER
chmod +x "$nested_outer_script"
rm -f "$nested_seen"
o=$(env CHK_CACHE="$strip_cache" LANES_CHECK_CMD="$nested_outer_script" \
  TEST_NESTED_SEEN="$nested_seen" \
  TEST_NESTED_BE="$revive_be" \
  TEST_NESTED_CALLER_LANES_DIR="$real_root/nested-caller-lanes-dir" \
  TEST_NESTED_STRIP_LIST="$strip_list" \
  TEST_NESTED_CACHE="$real_root/nested-cache.tsv" \
  TEST_NESTED_INNER_CMD="$nested_inner_script" \
  TEST_NESTED_KIT_L="$L" \
  TEST_NESTED_REPO="$strip_repo" \
  TEST_NESTED_OUTDIR="$real_root/out-nested-inner" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-nested-outer" --force 2>&1); rc=$?
if [ $rc = 0 ] && [ -f "$nested_seen" ] && python3 -I - "$nested_seen" "$real_root/nested-caller-lanes-dir" <<'PY_NESTED'
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d == {"OPENAI_API_KEY": None, "DUMMY_CHK_STRIP": None, "BASH_ENV": None, "LANES_DIR": sys.argv[2]}, d
PY_NESTED
then
  ok "入れ子: 確認コマンドの中から別の chk-run.sh を呼んでも除外が飛ばされず、内側の LANES_DIR は保持される"
else
  ng "入れ子: 確認コマンド内からの chk-run.sh 除外が期待外 (rc=$rc): $o / $(cat "$nested_seen" 2>/dev/null || true)"
fi

# 記録と、外した環境からの照合（値を戻さずに reuse=yes）、LANES_DIR・除外一覧・inside・他変数の変更で input-changed
rm -f "$strip_cache"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="dummy-fixed-val" DUMMY_CHK_STRIP="dummy-listed-val" DUMMY_CHK_KEEP="keep-val" inside="false" \
  LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-strip-rec" 2>&1); rc=$?
has "外す対象と LANES_DIR がある環境で記録する" "$o" '^recorded='
o=$(env -u OPENAI_API_KEY -u DUMMY_CHK_STRIP LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "照合: 同じ一覧と LANES_DIR で固定名・一覧名の値だけ外した環境から問い合わせると値を戻さずに reuse=yes" || ng "照合: 値を外した環境から reuse=yes にならない (rc=$rc): $o"
# LANES_DIR を変える（または外す）と照合で違いが分かる
o=$(env -u OPENAI_API_KEY -u DUMMY_CHK_STRIP LANES_DIR="$real_root/caller-lanes-b" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 呼び出し元の LANES_DIR の値を変えると input-changed" || ng "照合: LANES_DIR を変えたのに input-changed でない (rc=$rc): $o"
o=$(env -u OPENAI_API_KEY -u DUMMY_CHK_STRIP -u LANES_DIR CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 呼び出し元の LANES_DIR を外すと input-changed" || ng "照合: LANES_DIR を外したのに input-changed でない (rc=$rc): $o"
# 記録の後に一覧へ名前（元から指紋対象外の SSH_AUTH_SOCK）を足すと、問い合わせは reuse=no、回すときは skip=same-tree にならない
printf '%s\n%s\n' 'DUMMY_CHK_STRIP' 'SSH_AUTH_SOCK' > "$strip_list"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  SSH_AUTH_SOCK="/tmp/dummy-agent.sock" DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 記録の後に一覧へ SSH_AUTH_SOCK を足すと reuse=no reason=input-changed" || ng "照合: 一覧へ SSH_AUTH_SOCK を足したのに input-changed でない (rc=$rc): $o"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  SSH_AUTH_SOCK="/tmp/dummy-agent.sock" DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-strip-rec" 2>&1); rc=$?
hasnt "一覧へ SSH_AUTH_SOCK を足した後は skip=same-tree にならない" "$o" '^skip=same-tree'
has "一覧へ SSH_AUTH_SOCK を足した後は回し直して記録する" "$o" '^recorded='
# 固定の名前（OPENAI_API_KEY 等）を一覧へ重ねて書いても記録と同じ集合として reuse=yes で使い回せること
printf '%s\n%s\n%s\n' 'DUMMY_CHK_STRIP' 'OPENAI_API_KEY' 'ANTHROPIC_API_KEY' > "$strip_list"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "照合: 固定の名前を一覧に重ねて書いても同じ集合として reuse=yes" || ng "照合: 固定名の重複記載で reuse=yes にならない (rc=$rc): $o"
printf '%s\n' 'DUMMY_CHK_STRIP' > "$strip_list"
# strip_cache には前の DUMMY_CHK_STRIP だけの記録も残っているので一致するが、一覧自体を外すとどちらの記録とも合わず input-changed になる
o_nolist=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc_nolist=$?
{ [ $rc_nolist = 1 ] && [ "$o_nolist" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 一覧指定を外して外す名前の集合が減ると input-changed" || ng "照合: 一覧指定を外したのに input-changed でない (rc=$rc_nolist): $o_nolist"
o=$(env -u OPENAI_API_KEY -u DUMMY_CHK_STRIP LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="changed-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 外す対象でない環境変数を変えると input-changed" || ng "照合: 他の変数を変えたのに input-changed でない (rc=$rc): $o"
o=$(env -u OPENAI_API_KEY -u DUMMY_CHK_STRIP LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="keep-val" inside="true" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ $rc = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: inside の値を変えると input-changed（記録時に inside が true へ上書きされていない）" || ng "照合: inside を変えたのに input-changed でない (rc=$rc): $o"

# 公開入口が LANES_STRIP_ENV_PINNED から受け取って実際に外した名前も指紋の集合と内部入口の未除外検査に入ること（一覧は固定のまま）
pin_fp_cache="$real_root/chk-pin-fp-passed.tsv"
rm -f "$pin_fp_cache"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  LANES_STRIP_ENV_PINNED="DUMMY_PIN_A" DUMMY_PIN_A="dummy-pin-a-never-print" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-pin-fp" 2>&1); rc=$?
has "引き継ぎ名（DUMMY_PIN_A）付きで記録する" "$o" '^recorded='
o=$(env -u DUMMY_PIN_A LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  LANES_STRIP_ENV_PINNED="OPENAI_API_KEY DUMMY_PIN_A PATH CLAUDE_MODEL bad-name" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ "$rc" = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "照合: 一覧と実際に外した引き継ぎ名が同じ（固定名重複・無視名は不問）なら reuse=yes" || ng "照合: 同じ引き継ぎ名で reuse=yes にならない (rc=${rc}): ${o}"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  LANES_STRIP_ENV_PINNED="SSH_AUTH_SOCK" SSH_AUTH_SOCK="/tmp/dummy-pin-agent.sock" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ "$rc" = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 一覧は同じまま引き継ぎの名前だけを変えると reuse=no reason=input-changed" || ng "照合: 引き継ぎ名だけを変えたのに input-changed でない (rc=${rc}): ${o}"
o=$(env -u LANES_STRIP_ENV_PINNED LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ "$rc" = 1 ] && [ "$o" = "reuse=no reason=input-changed" ]; } \
  && ok "照合: 一覧は同じまま引き継ぎを外すと reuse=no reason=input-changed" || ng "照合: 引き継ぎを外したのに input-changed でない (rc=${rc}): ${o}"
o=$(env LANES_DIR="$real_root/caller-lanes-a" CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  LANES_STRIP_ENV_PINNED="SSH_AUTH_SOCK" SSH_AUTH_SOCK="/tmp/dummy-pin-agent.sock" \
  DUMMY_CHK_KEEP="keep-val" inside="false" LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-pin-fp" 2>&1); rc=$?
hasnt "一覧が同じでも引き継ぎ名が変われば skip=same-tree にならない" "$o" '^skip=same-tree'
has "一覧が同じでも引き継ぎ名が変われば回し直して記録する" "$o" '^recorded='
rm -f "$int_bypass_mark"
o=$(env CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  LANES_STRIP_ENV_PINNED="DUMMY_PIN_BYPASS" DUMMY_PIN_BYPASS="pin-bypass-never-print" \
  LANES_CHECK_CMD="touch $int_bypass_mark" \
  bash "$L/chk-run.sh" --_lanes-chk-internal "$strip_repo" 49998 "$real_root/out-pin-bypass" 2>&1); rc=$?
if [ "$rc" = 2 ] && [ ! -e "$int_bypass_mark" ] && [ -n "$o" ] \
  && ! printf '%s\n' "$o" | grep -qF 'pin-bypass-never-print'; then
  ok "内部引数直呼び出し（引き継ぎ名・本実行）: 引き継ぎ対象が環境に残っていれば確認コマンド未実行・値非表示で exit 2"
else
  ng "内部引数直呼び出し（引き継ぎ名・本実行）が期待外 (rc=${rc}): ${o}"
fi
o=$(env CHK_CACHE="$pin_fp_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  LANES_STRIP_ENV_PINNED="DUMMY_PIN_BYPASS" DUMMY_PIN_BYPASS="pin-bypass-never-print" \
  LANES_CHECK_CMD="/usr/bin/true" \
  bash "$L/chk-run.sh" --_lanes-chk-internal "$strip_repo" --query 2>&1); rc=$?
if [ "$rc" = 1 ] && [ "$o" = "reuse=no reason=state-error" ] && [ ! -e "$int_bypass_mark" ]; then
  ok "内部引数直呼び出し（引き継ぎ名・--query）: 引き継ぎ対象が環境に残っていれば reuse=no reason=state-error（exit 1）"
else
  ng "内部引数直呼び出し（引き継ぎ名・--query）が期待外 (rc=${rc}): ${o}"
fi

# /bin/bash が非 export で作り直す変数（HOSTNAME）を一覧に書いても exit 0 / reuse=yes になり、export された外し漏れは従来どおり止めること
host_strip_list="$real_root/chk-host-strip.list"
host_strip_cache="$real_root/chk-host-passed.tsv"
host_seen="$real_root/chk-host-seen.json"
printf '%s\n%s\n' 'DUMMY_CHK_STRIP' 'HOSTNAME' > "$host_strip_list"
host_check_cmd='python3 -I -c '\''import json, os; open(os.environ["TEST_HOST_SEEN"],"w",encoding="utf-8").write(json.dumps({"HOSTNAME": os.environ.get("HOSTNAME"), "DUMMY_CHK_STRIP": os.environ.get("DUMMY_CHK_STRIP")}))'\'''
rm -f "$host_strip_cache" "$host_seen"
o=$(env CHK_CACHE="$host_strip_cache" LANES_STRIP_ENV_FILE="$host_strip_list" \
  HOSTNAME="caller-host-never-pass" DUMMY_CHK_STRIP="caller-listed-never-pass" \
  TEST_HOST_SEEN="$host_seen" LANES_CHECK_CMD="$host_check_cmd" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-host-strip" 2>&1); rc=$?
if [ "$rc" = 0 ] && printf '%s\n' "$o" | grep -q '^recorded=' && [ -f "$host_seen" ] \
  && python3 -I -c 'import json, sys; d = json.loads(open(sys.argv[1], encoding="utf-8").read()); assert d == {"HOSTNAME": None, "DUMMY_CHK_STRIP": None}, d' "$host_seen"; then
  ok "一覧に HOSTNAME を書いても本実行は exit 0 で記録され、確認コマンドの子プロセスへ元の HOSTNAME は渡らない"
else
  ng "一覧に HOSTNAME を書いた本実行が期待外 (rc=${rc}): ${o} / $(cat "$host_seen" 2>/dev/null || true)"
fi
o=$(env CHK_CACHE="$host_strip_cache" LANES_STRIP_ENV_FILE="$host_strip_list" \
  HOSTNAME="caller-host-never-pass" TEST_HOST_SEEN="$host_seen" LANES_CHECK_CMD="$host_check_cmd" \
  bash "$L/chk-run.sh" "$strip_repo" --query 2>&1); rc=$?
{ [ "$rc" = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes'; } \
  && ok "一覧に HOSTNAME を書いた記録への問い合わせは state-error にならず reuse=yes" || ng "一覧に HOSTNAME を書いた問い合わせが期待外 (rc=${rc}): ${o}"
rm -f "$int_bypass_mark"
o=$(env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-$real_root}" \
  CHK_CACHE="$host_strip_cache" LANES_STRIP_ENV_FILE="$host_strip_list" \
  HOSTNAME="exported-host-never-print" LANES_CHECK_CMD="touch $int_bypass_mark" \
  TARGET_CHK="$L/chk-run.sh" TARGET_REPO="$strip_repo" TARGET_OUT="$real_root/out-host-bypass" \
  /bin/bash -c '
    compgen() { :; }; builtin() { :; }; export -f compgen builtin
    exec /bin/bash "$TARGET_CHK" --_lanes-chk-internal "$TARGET_REPO" 49998 "$TARGET_OUT"
  ' 2>&1); rc=$?
if [ "$rc" = 2 ] && [ ! -e "$int_bypass_mark" ] && [ -n "$o" ] \
  && ! printf '%s\n' "$o" | grep -qF 'exported-host-never-print'; then
  ok "内部引数直呼び出し（export された HOSTNAME・本実行）: export 関数があっても確認コマンド未実行・値非表示で exit 2"
else
  ng "内部引数直呼び出し（export された HOSTNAME・本実行）が期待外 (rc=${rc}): ${o}"
fi
o=$(env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-$real_root}" \
  CHK_CACHE="$host_strip_cache" LANES_STRIP_ENV_FILE="$host_strip_list" \
  HOSTNAME="exported-host-never-print" LANES_CHECK_CMD="/usr/bin/true" \
  TARGET_CHK="$L/chk-run.sh" TARGET_REPO="$strip_repo" \
  /bin/bash -c '
    compgen() { :; }; builtin() { :; }; export -f compgen builtin
    exec /bin/bash "$TARGET_CHK" --_lanes-chk-internal "$TARGET_REPO" --query
  ' 2>&1); rc=$?
if [ "$rc" = 1 ] && [ "$o" = "reuse=no reason=state-error" ] && [ ! -e "$int_bypass_mark" ]; then
  ok "内部引数直呼び出し（export された HOSTNAME・--query）: reuse=no reason=state-error（exit 1）"
else
  ng "内部引数直呼び出し（export された HOSTNAME・--query）が期待外 (rc=${rc}): ${o}"
fi

# 補助コマンドの監視（パスはスクリプトに埋め込まず環境変数で渡し、先に偽コマンドが実際に印を残せることを確認する）:
# - 外す前と内部処理では PATH の dirname・zsh・bash を起動しない（--query では 3 つとも未起動、本実行でも dirname・zsh は未起動）
# - 利用者の確認コマンド自体は外した後の PATH で見つかる bash で回る（LANES_CHECK_CMD と .lanes/check.sh の両方）
fake_wt_bin="$strip_repo/.venv/bin"
mkdir -p "$fake_wt_bin"
printf '.venv/\n' >> "$strip_repo/.git/info/exclude"
fake_mark_dir="$real_root/fake-wt-marks"
mkdir -p "$fake_mark_dir"
for fake_tool in dirname zsh bash; do
  cat > "$fake_wt_bin/$fake_tool" <<'EOF_FAKE_TOOL'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(basename);
my $d = $ENV{TEST_FAKE_MARK_DIR};
if (defined $d && open(my $fh, '>>', "$d/" . basename($0) . ".called")) {
  print $fh "called\n";
  close($fh);
}
exit 99;
EOF_FAKE_TOOL
  chmod +x "$fake_wt_bin/$fake_tool"
  TEST_FAKE_MARK_DIR="$fake_mark_dir" "$fake_wt_bin/$fake_tool" >/dev/null 2>&1 || true
  [ -f "$fake_mark_dir/$fake_tool.called" ] || ng "偽 $fake_tool の事前動作確認で印が付かない"
  rm -f "$fake_mark_dir/$fake_tool.called"
done
# --query では dirname・zsh・bash のどれも一度も起動されないこと（/ 無し起動を含む）
fake_path_cache="$real_root/fake-path-passed.tsv"
o=$(cd "$real_root" && env TEST_FAKE_MARK_DIR="$fake_mark_dir" PATH="$fake_wt_bin:$L:$PATH" CHK_CACHE="$fake_path_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="fp-fixed" DUMMY_CHK_STRIP="fp-listed" LANES_CHECK_CMD="/usr/bin/true" \
  /bin/bash chk-run.sh "$strip_repo" --query 2>&1); rc=$?
if [ $rc = 1 ] && [ "$o" = "reuse=no reason=no-record" ] \
  && [ ! -e "$fake_mark_dir/dirname.called" ] && [ ! -e "$fake_mark_dir/zsh.called" ] && [ ! -e "$fake_mark_dir/bash.called" ]; then
  ok "PATH 先頭の偽 dirname・zsh・bash + / 無し起動（--query）: どれも一度も起動されない"
else
  ng "PATH 先頭の偽ツール（--query）が期待外 (rc=$rc): $o / $(ls "$fake_mark_dir" 2>/dev/null || true)"
fi
rm -rf "$strip_repo/.venv"

# PATH の先頭に置いた別の bash（作業ツリーの外・印を残して /bin/bash へつなぐ）で LANES_CHECK_CMD が回り、
# その時点で鍵は除外済みであり、作業ツリー内の偽 dirname・zsh は一度も呼ばれないこと。
# テストする人の PATH に pyenv の shim（#!/usr/bin/env bash）があると、chk-run.sh の lanes_python_pin が shim を
# 起動したときにカスタム bash が動いて custom-bash.log に余計な起動が混ざるため、カスタム bash の直後に本物の python3
# へのシンボリックリンクだけを置いたフォルダを並べる
real_python_dir="$real_root/real-python-bin"
mkdir -p "$real_python_dir"
real_python_bin=$(python3 -I -c 'import sys; print(sys.executable)' </dev/null 2>/dev/null || true)
case "$real_python_bin" in
  *$'\n'*) real_python_bin="" ;;
  /*) [ -f "$real_python_bin" ] && [ -x "$real_python_bin" ] || real_python_bin="" ;;
  *) real_python_bin="" ;;
esac
if [ -z "$real_python_bin" ] && [ -f /usr/bin/python3 ] && [ -x /usr/bin/python3 ]; then
  real_python_bin=/usr/bin/python3
fi
if [ -n "$real_python_bin" ] && ln -s "$real_python_bin" "$real_python_dir/python3"; then
  :
else
  ng "本物の python3 へのシンボリックリンクを用意できない (real_python_bin=${real_python_bin:-empty})"
fi
custom_bash_dir="$real_root/custom-bash-bin"
mkdir -p "$custom_bash_dir" "$fake_wt_bin"
for fake_tool in dirname zsh; do
  cat > "$fake_wt_bin/$fake_tool" <<'EOF_FAKE_DZ'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(basename);
my $d = $ENV{TEST_FAKE_MARK_DIR};
if (defined $d && open(my $fh, '>>', "$d/" . basename($0) . ".called")) {
  print $fh "called\n";
  close($fh);
}
exit 99;
EOF_FAKE_DZ
  chmod +x "$fake_wt_bin/$fake_tool"
done
cat > "$custom_bash_dir/bash" <<'EOF_CUSTOM_BASH'
#!/usr/bin/perl
use strict;
use warnings;
my $d = $ENV{TEST_FAKE_MARK_DIR};
if (defined $d && open(my $fh, '>>', "$d/custom-bash.log")) {
  my $leak = (exists $ENV{OPENAI_API_KEY} || exists $ENV{DUMMY_CHK_STRIP} || exists $ENV{BASH_ENV} || exists $ENV{ENV}) ? "LEAK" : "CLEAN";
  my $mode = (@ARGV && $ARGV[0] eq '-c') ? "dash-c" : "script";
  print $fh "$leak:$mode\n";
  close($fh);
}
$ENV{CUSTOM_PATH_BASH_ACTIVE} = "1";
exec '/bin/bash', @ARGV;
die "exec failed: $!";
EOF_CUSTOM_BASH
chmod +x "$custom_bash_dir/bash"
rm -f "$fake_mark_dir/dirname.called" "$fake_mark_dir/zsh.called" "$fake_mark_dir/bash.called" "$fake_mark_dir/custom-bash.log"
o=$(cd "$L" && env TEST_FAKE_MARK_DIR="$fake_mark_dir" PATH="$custom_bash_dir:$real_python_dir:$fake_wt_bin:$L:$PATH" CHK_CACHE="$fake_path_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="fp-fixed" DUMMY_CHK_STRIP="fp-listed" LANES_CHECK_CMD='test "${CUSTOM_PATH_BASH_ACTIVE:-}" = 1' \
  /bin/bash chk-run.sh "$strip_repo" 49998 "$real_root/out-fake-path" 2>&1); rc=$?
if [ $rc = 0 ] && printf '%s\n' "$o" | grep -q '^recorded=' \
  && [ ! -e "$fake_mark_dir/dirname.called" ] && [ ! -e "$fake_mark_dir/zsh.called" ] \
  && [ -f "$fake_mark_dir/custom-bash.log" ] && [ "$(cat "$fake_mark_dir/custom-bash.log")" = "CLEAN:dash-c" ]; then
  ok "LANES_CHECK_CMD: 外した後の PATH 先頭の bash で確認コマンドが回り、偽 dirname・zsh は起動されない"
else
  ng "LANES_CHECK_CMD の PATH bash 検証が期待外 (rc=$rc): $o / log=$(cat "$fake_mark_dir/custom-bash.log" 2>/dev/null || true)"
fi
rm -f "$fake_mark_dir/custom-bash.log"
o=$(cd "$real_root" && env TEST_FAKE_MARK_DIR="$fake_mark_dir" PATH="$custom_bash_dir:$real_python_dir:$fake_wt_bin:$L:$PATH" CHK_CACHE="$fake_path_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="fp-fixed" DUMMY_CHK_STRIP="fp-listed" LANES_CHECK_CMD='test "${CUSTOM_PATH_BASH_ACTIVE:-}" = 1' \
  /bin/bash chk-run.sh "$strip_repo" --query 2>&1); rc=$?
if [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'reuse=yes' && [ ! -e "$fake_mark_dir/custom-bash.log" ]; then
  ok "同じカスタム bash の PATH から --query を呼ぶと（カスタム bash を起動せずに）reuse=yes"
else
  ng "カスタム bash PATH での --query が期待外 (rc=$rc): $o"
fi
rm -rf "$strip_repo/.venv"

# 2) .lanes/check.sh の形 + PATH 先頭の別の bash で動くこと + inside=false（#117）+ LANES_DIR・cache_base・CHK_STRIPPED_NAMES 保持 + BASH_ENV 非伝播
mkdir -p "$strip_repo/.lanes"
cat > "$strip_repo/.lanes/check.sh" <<'SH'
#!/bin/bash
[ -z "${OPENAI_API_KEY+set}" ] || exit 11
[ -z "${DUMMY_CHK_STRIP+set}" ] || exit 12
[ "${DUMMY_CHK_KEEP:-}" = "keep-val" ] || exit 13
[ "${inside:-}" = "false" ] || exit 14
[ "${LANES_DIR:-}" = "$EXPECTED_CALLER_LANES_DIR" ] || exit 15
[ -z "${BASH_ENV+set}" ] || exit 16
[ -z "${ENV+set}" ] || exit 17
[ "${cache_base:-}" = "X" ] || exit 18
[ "${CHK_STRIPPED_NAMES:-}" = "Y" ] || exit 19
[ "${CUSTOM_PATH_BASH_ACTIVE:-}" = "1" ] || exit 20
SH
chmod +x "$strip_repo/.lanes/check.sh"
git -C "$strip_repo" add .lanes/check.sh && git -C "$strip_repo" commit -qm "add check.sh"
rm -f "$fake_mark_dir/custom-bash.log"
o=$(env TEST_FAKE_MARK_DIR="$fake_mark_dir" PATH="$custom_bash_dir:$real_python_dir:$PATH" \
  LANES_CHK_ENV_LOADED=1 BASH_ENV="$revive_be" ENV="$revive_be" \
  LANES_DIR="$real_root/check-sh-lanes-dir" EXPECTED_CALLER_LANES_DIR="$real_root/check-sh-lanes-dir" \
  CHK_CACHE="$strip_cache" LANES_STRIP_ENV_FILE="$strip_list" \
  OPENAI_API_KEY="dummy-fixed-val" DUMMY_CHK_STRIP="dummy-listed-val" DUMMY_CHK_KEEP="keep-val" inside="false" \
  cache_base="X" CHK_STRIPPED_NAMES="Y" \
  bash "$L/chk-run.sh" "$strip_repo" 49998 "$real_root/out-strip-sh" 2>&1); rc=$?
if [ $rc = 0 ] && printf '%s\n' "$o" | grep -qx 'check=0（.lanes/check.sh）' \
  && [ -f "$fake_mark_dir/custom-bash.log" ] \
  && grep -qx 'CLEAN:dash-c' "$fake_mark_dir/custom-bash.log" \
  && grep -qx 'CLEAN:script' "$fake_mark_dir/custom-bash.log"; then
  ok ".lanes/check.sh: PATH 先頭の bash で回り、固定名・一覧名・BASH_ENV・ENV は届かず、LANES_DIR・inside・cache_base・CHK_STRIPPED_NAMES はそのまま届く"
else
  ng ".lanes/check.sh: 期待外 (rc=$rc): $o / log=$(cat "$fake_mark_dir/custom-bash.log" 2>/dev/null || true)"
fi

# 3) 一覧の設定の誤り（相対パス・無いファイル）・readonly 対象変数・readonly LC_ALL による集合計算失敗: 回すと exit 2、問い合わせは state-error（exit 1）
ro_chk_conf="$real_root/ro-chk.conf"
cat > "$ro_chk_conf" <<EOF_RO_CHK
readonly DUMMY_CHK_STRIP="ro-chk-secret-never-print"
LANES_STRIP_ENV_FILE="$strip_list"
EOF_RO_CHK
ro_lc_conf="$real_root/ro-lc-all.conf"
cat > "$ro_lc_conf" <<'EOF_RO_LC'
readonly LC_ALL=C
EOF_RO_LC
bad_chk_mark="$real_root/bad-chk-ran"
for bad_spec in "rel:LANES_STRIP_ENV_FILE=rel-strip.list" "missing:LANES_STRIP_ENV_FILE=$real_root/no-such.list" "readonly:LANES_CONF=$ro_chk_conf" "ro-lcall:LANES_CONF=$ro_lc_conf"; do
  bkind=${bad_spec%%:*}; benv=${bad_spec#*:}
  rm -f "$bad_chk_mark"
  o=$(env LANES_CHK_ENV_LOADED=1 "$benv" OPENAI_API_KEY="fixed-never-print" DUMMY_CHK_STRIP="listed-never-print" \
    CHK_CACHE="$strip_cache" LANES_CHECK_CMD="touch $bad_chk_mark" \
    bash "$L/chk-run.sh" "$real_root/r" 49998 "$real_root/out-bad-$bkind" 2>&1); rc=$?
  if [ $rc = 2 ] && [ ! -e "$bad_chk_mark" ] && [ -n "$o" ] \
    && ! printf '%s\n' "$o" | grep -qE 'ro-chk-secret-never-print|fixed-never-print|listed-never-print'; then
    ok "一覧・readonly 誤り ($bkind): 印付きでも本実行は理由を出して値を出さず確認コマンド未実行で exit 2"
  else
    ng "一覧・readonly 誤り ($bkind): 本実行が期待外 (rc=$rc): $o"
  fi
  o=$(env LANES_CHK_ENV_LOADED=1 "$benv" OPENAI_API_KEY="fixed-never-print" DUMMY_CHK_STRIP="listed-never-print" \
    CHK_CACHE="$strip_cache" LANES_CHECK_CMD="/usr/bin/true" \
    bash "$L/chk-run.sh" "$real_root/r" --query 2>&1); rc=$?
  if [ $rc = 1 ] && [ "$o" = "reuse=no reason=state-error" ]; then
    ok "一覧・readonly 誤り ($bkind): 印付きでも問い合わせは reuse=no reason=state-error（exit 1）"
  else
    ng "一覧・readonly 誤り ($bkind): 問い合わせが期待外 (rc=$rc): $o"
  fi
done
# 作業ツリーとして <リポ>/.git を渡すと、git は「作業ツリーの外」と答える（false・exit 0）。終了コードだけでなく答えを見て、使い方の誤り（exit 2）
o=$(bash "$L/chk-run.sh" "$real_root/r/.git" --query 2>&1); rc=$?
{ [ $rc = 2 ] && printf '%s\n' "$o" | grep -qF "git 作業ツリーではない: $real_root/r/.git" && ! printf '%s\n' "$o" | grep -q '^reuse='; } \
  && ok "問い合わせ: <リポ>/.git を渡したら exit 2" || ng "問い合わせ: <リポ>/.git を渡して exit $rc: $o"
o=$(bash "$L/chk-run.sh" "$real_root/r/.git" 49999 "$real_root/out-dotgit" 2>&1); rc=$?
{ [ $rc = 2 ] && printf '%s\n' "$o" | grep -qF "git 作業ツリーではない: $real_root/r/.git" && ! printf '%s\n' "$o" | grep -q '^head='; } \
  && ok "<リポ>/.git を渡して普通に回すと exit 2" || ng "<リポ>/.git を渡して普通に回して exit $rc: $o"
[ ! -e "$qmark" ] && ok "<リポ>/.git では確認コマンドを実行しない" || ng "<リポ>/.git で確認コマンドを実行した"
# git が答えを出した後に失敗したら、答えが true でも作業ツリーとして扱わない（終了コードと答えの両方を見る）。
# rev-parse --is-inside-work-tree のときだけ true を出して exit 3 で終わり、ほかは本物の git へつなぐ偽の git を、作業ツリーの外に置く
gf_bin="$real_root/fail-git-bin"; mkdir -p "$gf_bin"
cat > "$gf_bin/git" <<'SH'
#!/bin/sh
if [ "$#" = 2 ] && [ "$1" = rev-parse ] && [ "$2" = --is-inside-work-tree ]; then echo true; exit 3; fi
exec "$TEST_REAL_GIT" "$@"
SH
chmod +x "$gf_bin/git"
rm -f "$qmark"
o=$(env TEST_REAL_GIT="$se_real_git" PATH="$gf_bin:$PATH" bash "$L/chk-run.sh" "$real_root/r" --query 2>&1); rc=$?
{ [ $rc = 2 ] && printf '%s\n' "$o" | grep -qxF "git 作業ツリーではない: $real_root/r" && ! printf '%s\n' "$o" | grep -q '^reuse='; } \
  && ok "問い合わせ: git が true を出して失敗したら exit 2" || ng "問い合わせ: git が true を出して失敗したのに exit $rc: $o"
o=$(env TEST_REAL_GIT="$se_real_git" PATH="$gf_bin:$PATH" bash "$L/chk-run.sh" "$real_root/r" 49999 "$real_root/out-gitfail" 2>&1); rc=$?
{ [ $rc = 2 ] && printf '%s\n' "$o" | grep -qxF "git 作業ツリーではない: $real_root/r" && ! printf '%s\n' "$o" | grep -q '^head='; } \
  && ok "git が true を出して失敗したら、普通に回しても exit 2" || ng "git が true を出して失敗したのに、普通に回して exit $rc: $o"
[ ! -e "$qmark" ] && ok "git が true を出して失敗したら確認コマンドを実行しない" || ng "git が true を出して失敗したのに確認コマンドを実行した"
bash "$L/chk-run.sh" "$real_root/r" --query --force >/dev/null 2>&1; rc=$?; [ $rc = 2 ] && ok "問い合わせ: --force と組み合わせたら exit 2" || ng "問い合わせ: --force と組み合わせて exit $rc"
export LANES_CHECK_CMD="$saved_cmd"

# ---- 追加テスト 1: test-chk-run.sh の作成・移動失敗時に呼び出し元を汚さない ----
guard_dir="$real_root/caller-repo"
mkdir -p "$guard_dir"
(
  cd "$guard_dir" || exit 1
  git init -q && lanes_test_assert_repo . && git config user.email c@c && git config user.name c
  echo '{"name":"caller-original"}' > package.json
  git add package.json && git commit -qm init
)
before_head=$(git -C "$guard_dir" rev-parse HEAD)
before_pkg=$(cat "$guard_dir/package.json")
(
  cd "$guard_dir" && TEST_CHK_RUN_ROOT="$real_root/no-such-parent/sub" bash "$L/tests/test-chk-run.sh" >/dev/null 2>&1
)
guard_rc=$?
after_head=$(git -C "$guard_dir" rev-parse HEAD)
after_pkg=$(cat "$guard_dir/package.json")
if [ $guard_rc != 0 ] && [ "$before_head" = "$after_head" ] && [ "$before_pkg" = "$after_pkg" ]; then
  ok "作成・移動失敗時は即終了し呼び出し元を変更しない"
else
  ng "作成・移動失敗時の保護失敗 (rc=$guard_rc head=$before_head->$after_head pkg=$after_pkg)"
fi

# ---- 追加テスト 2: chk-run.sh 検証失敗時の終了コード伝播と Git 失敗伝播 ----
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"exit 7","test":"echo 3 件 OK","build":"echo build","smoke:iphone":"echo SMOKE_OK"}}
J
git commit -qam "tc fail"
o=$(run); rc=$?
has "確認失敗時は check=7 を出力" "$o" '^check=7（'
hasnt "tc 失敗時は recorded しない" "$o" '^recorded='
hasnt "tc 失敗時は「通ったが記録しない」の行を出さない" "$o" '^record=no'
[ $rc != 0 ] && ok "tc 失敗時は非 0 終了 (rc=$rc)" || ng "tc 失敗なのに exit 0"

o=$(run --merge non-existent-ref-xyz 2>&1); rc=$?
[ $rc != 0 ] && ok "--merge 失敗時は非 0 終了" || ng "--merge 失敗なのに exit 0"

# package.json を正常に戻し新しい変更を入れて記録を確認
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"echo tc","test":"echo 3 件 OK","build":"echo build","smoke:iphone":"echo SMOKE_OK"}}
J
echo recovered >> src/a.ts
git commit -qam "restore pkg"
o=$(run); has "復旧後は再度記録" "$o" '^recorded=.*full'
# 監督役が起動ごとに振る識別子や端末の接続 ID だけが違うなら、同じ入力として省略する。
o=$(LANES_PROCESS_TOKEN="run-$$-a" TERM_SESSION_ID="session-$$" run)
has "監督用の識別子が変わっても same-tree 省略する" "$o" '^skip=same-tree'

# ---- 追加テスト 3: 環境変数・導入済み依存・未追跡ファイルの変化で省略しない ----
o=$(EXTRA_VERIFY_ENV="changed-value" run)
hasnt "環境変数が変わったら same-tree 省略しない" "$o" '^skip=same-tree'

mkdir -p node_modules/fake-dep
echo "v1" > node_modules/fake-dep/index.js
o=$(run)
hasnt "node_modules が増えたら same-tree 省略しない" "$o" '^skip=same-tree'
rm -rf node_modules

echo "untracked" > src/untracked.ts
o=$(run)
hasnt "未追跡ファイルがあれば same-tree 省略しない" "$o" '^skip=same-tree'
hasnt "未追跡ファイルがあれば記録しない" "$o" '^recorded='
has  "未追跡ファイルで記録しない理由を出す" "$o" '^record=no reason=uncommitted（.*未 commit の変更か未追跡のファイルがある: src/untracked\.ts）$'
rm -f src/untracked.ts

# ---- 追加テスト 4: 確認コマンドの失敗・裏で立てたプロセスの回収・ポートの受け渡し ----
o=$(LANES_CHECK_CMD="false" run --force); rc=$?
has "確認コマンド失敗時は check=1" "$o" '^check=1（'
hasnt "確認コマンド失敗時は記録しない" "$o" '^recorded='
[ $rc != 0 ] && ok "確認コマンド失敗時は非 0 終了" || ng "確認コマンド失敗なのに exit 0"

# 秒数に自分の pid（$$）を混ぜて一意にする。並行して回る別のテスト（clone を並べた selftest など）の sleep を数えない
bg_secs="21.0$$7"
o=$(LANES_CHECK_CMD="(sleep $bg_secs &) ; npm run build" run --force); rc=$?
has "裏でプロセスを立てても確認コマンドの結果を返す" "$o" '^check=0（'
sleep 0.5; left=$(pgrep -f "^sleep ${bg_secs//./\\.}\$" 2>/dev/null | wc -l | tr -d ' ')
[ "$left" = 0 ] && ok "確認コマンドが裏で立てたプロセスを監督役が回収する" || ng "確認コマンドの孫が残った（${left} 件）"

o=$(LANES_CHECK_CMD='test "$LANES_CHECK_PORT" = 49999 && test -d "$LANES_CHECK_OUTDIR"' run --force); rc=$?
has "確認コマンドへ LANES_CHECK_PORT と LANES_CHECK_OUTDIR を渡す" "$o" '^check=0（'

# 出力先も再利用の条件に入る: 出力先 A でだけ通る確認を記録したあと、出力先 B では記録を流用せずに回す
mkdir -p "$real_root/out-b"
outdir_cmd='case "$LANES_CHECK_OUTDIR" in */out) exit 0 ;; *) exit 6 ;; esac'
o=$(LANES_CHECK_CMD="$outdir_cmd" run --force); has "出力先 A でだけ通る確認を記録" "$o" '^recorded=.*full'
o=$(LANES_CHECK_CMD="$outdir_cmd" run); has "同じ出力先 A なら飛ばす" "$o" '^skip=same-tree'
o=$(LANES_CHECK_CMD="$outdir_cmd" bash "$L/chk-run.sh" "$real_root/r" 49999 "$real_root/out-b"); rc=$?
hasnt "出力先を変えたら記録を流用しない" "$o" '^skip=same-tree'
has "出力先 B では回して失敗する" "$o" '^check=6（'
[ $rc != 0 ] && ok "出力先 B の失敗は非 0 終了" || ng "出力先 B で失敗なのに exit 0"
# 同じ出力先を別の書き方（末尾の / や ..）で渡しても、正規化して同じものとして扱う
o=$(LANES_CHECK_CMD="$outdir_cmd" bash "$L/chk-run.sh" "$real_root/r" 49999 "$real_root/out-b/../out/"); has "出力先は正規化して比べる" "$o" '^skip=same-tree'

# 設定が無ければ何も回さず exit 2 で設定方法を出す
o=$(LANES_CHECK_CMD='' run 2>&1); rc=$?
[ $rc = 2 ] && ok "確認コマンド未設定なら exit 2" || ng "確認コマンド未設定で exit $rc"
has "未設定時は設定方法を出す" "$o" 'LANES_CHECK_CMD'
has "未設定時は .lanes/check.sh の置き方も出す" "$o" '\.lanes/check\.sh'
hasnt "未設定時は確認を回さない" "$o" '^check='

# .lanes/check.sh があれば LANES_CHECK_CMD より優先する（無視対象に置けば未 commit 扱いにならない）
printf '.lanes/\n' >> .git/info/exclude
mkdir -p .lanes
printf 'echo FROM_REPO_CHECK\nexit 5\n' > .lanes/check.sh
o=$(LANES_CHECK_CMD="true" run --force); rc=$?
has ".lanes/check.sh を優先して回す" "$o" '^check=5（\.lanes/check\.sh）'
grep -q FROM_REPO_CHECK "$real_root/out/check.log" && ok ".lanes/check.sh の出力を check.log に残す" || ng ".lanes/check.sh の出力が check.log に無い"
rm -rf .lanes

# ---- 追加テスト 5: ビルドが読む Markdown を壊したときにビルドを省略しない ----
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"echo tc","test":"echo 3 件 OK","build":"grep -q GOOD_MD docs/a.md && echo build","smoke:iphone":"echo SMOKE_OK"}}
J
echo "GOOD_MD" > docs/a.md
git add -A && git commit -qm "build reads docs/a.md"
o=$(run); has "Markdown 参照ビルド初回成功" "$o" '^recorded=.*full'
echo "BROKEN_MD" > docs/a.md
git commit -qam "break docs/a.md"
o=$(run); rc=$?
hasnt "ビルドが読む Markdown 変更時は build を省略しない" "$o" '^check=0 SKIP'
has "壊れた Markdown で check=1" "$o" '^check=1（'
[ $rc != 0 ] && ok "壊れた Markdown で非 0 終了" || ng "壊れた Markdown なのに exit 0"

# ---- 追加テスト 5b: node_modules 内の実行ファイルの実行権限変更で省略しない ----
echo "node_modules/" > .gitignore
mkdir -p node_modules/.bin
cat > node_modules/.bin/fake-builder <<'SH'
#!/bin/sh
echo build
SH
chmod +x node_modules/.bin/fake-builder
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"echo tc","test":"echo 3 件 OK","build":"./node_modules/.bin/fake-builder","smoke:iphone":"echo SMOKE_OK"}}
J
echo "GOOD_MD" > docs/a.md
git add .gitignore package.json docs/a.md && git commit -qm "use fake-builder in node_modules"
o=$(run); rc=$?
has "fake-builder 初回成功を記録" "$o" '^recorded=.*full'
o=$(run)
has "fake-builder 権限同一なら same-tree 省略" "$o" '^skip=same-tree'
chmod -x node_modules/.bin/fake-builder
o=$(run); rc=$?
hasnt "fake-builder の chmod -x 後は same-tree 省略しない" "$o" '^skip=same-tree'
has "fake-builder の chmod -x 後は check=126" "$o" '^check=126（'
[ $rc != 0 ] && ok "fake-builder の chmod -x 後は非 0 終了" || ng "fake-builder の chmod -x 後なのに exit 0"
rm -rf node_modules

# ---- 追加テスト 5c: 本物の npm の形（node_modules/.bin/* が作業ツリー内へのシンボリックリンク）----
mkdir -p node_modules/fake-builder/bin node_modules/.bin
cat > node_modules/fake-builder/bin/cli.js <<'SH'
#!/bin/sh
echo build
SH
chmod +x node_modules/fake-builder/bin/cli.js
ln -s ../fake-builder/bin/cli.js node_modules/.bin/fake-builder
echo "GOOD_MD_5C" > docs/a.md
git commit -qam "5c: npm 形の .bin リンク"
o=$(run)
has "作業ツリー内を指す .bin リンクでも成功を記録する" "$o" '^recorded=.*full'
o=$(run)
has "作業ツリー内リンクの記録を同じ tree で使い回す" "$o" '^skip=same-tree'
qo=$(q 2>/dev/null)
has "作業ツリー内リンクの記録を問い合わせで使い回せる" "$qo" '^reuse=yes'
printf '#!/bin/sh\necho build changed\n' > node_modules/fake-builder/bin/cli.js
o=$(run)
hasnt "リンク先の中身が変わったら省略しない" "$o" '^skip=same-tree'
# 作業ツリーの外を指すリンクは今までどおり記録しない
outside_dir="$real_root/outside-5c"; mkdir -p "$outside_dir"
printf '#!/bin/sh\necho build\n' > "$outside_dir/cli.sh"; chmod +x "$outside_dir/cli.sh"
rm node_modules/.bin/fake-builder; ln -s "$outside_dir/cli.sh" node_modules/.bin/fake-builder
o=$(run --force)
has "外を指すリンクでも確認自体は通る" "$o" '^check=0（'
hasnt "作業ツリーの外を指すリンクは記録しない" "$o" '^recorded='
has  "外を指すリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*作業ツリーの外（か \.git の中）を指すリンク: node_modules/\.bin/fake-builder'
qo=$(q 2>/dev/null)
has "外を指すリンクがあれば問い合わせは reuse=no" "$qo" '^reuse=no'
# 行き先の無いリンクも記録しない
rm node_modules/.bin/fake-builder; ln -s ../fake-builder/bin/cli.js node_modules/.bin/fake-builder
ln -s ../nowhere/missing node_modules/.bin/dangling
o=$(run --force)
has "行き先の無いリンクでも確認自体は通る" "$o" '^check=0（'
hasnt "行き先の無いリンクがあれば記録しない" "$o" '^recorded='
has  "行き先の無いリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*行き先の無いリンク: node_modules/\.bin/dangling'
rm node_modules/.bin/dangling
# 中を指すディレクトリリンク（npm workspaces / pnpm の形）は記録して使い回す
mkdir -p packages/pkg; echo "PKG_V1" > packages/pkg/index.js
echo "packages/" >> .git/info/exclude
ln -s ../packages/pkg node_modules/pkg
o=$(run --force)
has "中を指すディレクトリリンクで記録する" "$o" '^recorded=.*full'
o=$(run)
has "中を指すディレクトリリンクで使い回す" "$o" '^skip=same-tree'
echo "PKG_V2" > packages/pkg/index.js
o=$(run)
hasnt "ディレクトリリンク先の中身が変わったら省略しない" "$o" '^skip=same-tree'
# その奥に外を指すリンクがあれば記録しない
ln -s "$outside_dir/cli.sh" packages/pkg/outside
o=$(run --force)
has "奥に外リンクがあっても確認自体は通る" "$o" '^check=0（'
hasnt "ディレクトリリンクの奥に外へのリンクがあれば記録しない" "$o" '^recorded='
rm packages/pkg/outside
# .git の中を指すリンク（大文字違いも）は記録しない
ln -s ../../.git/HEAD node_modules/.bin/githead
o=$(run --force)
has ".git の中を指すリンクでも確認自体は通る" "$o" '^check=0（'
hasnt ".git の中を指すリンクは記録しない" "$o" '^recorded='
rm node_modules/.bin/githead
if [ -e .GIT ]; then
  ln -s ../../.GIT/HEAD node_modules/.bin/githead
  o=$(run --force)
  has "大文字違いの .GIT を指すリンクでも確認自体は通る" "$o" '^check=0（'
  hasnt "大文字違いの .GIT を指すリンクも記録しない" "$o" '^recorded='
  rm node_modules/.bin/githead
fi
# ---- 追加テスト 5d: 生成物の中のリンク（ビルドが出力の中に依存へのリンクを作る構成。例: .next/node_modules/<名前> → ../../node_modules/<名前>）----
# 経緯: 生成物の中にリンクが 1 本でもあると、行き先に関係なく「通ったが記録しない」になり、レビューが親の記録を一度も使えなかった。
# 入力のリンク（5c）と同じ基準にする: 作業ツリーの中を指すなら記録して使い回す。外を指す・行き先が無いなら記録しない
echo "dist/" >> .git/info/exclude
mkdir -p dist/node_modules
echo built > dist/a.js
ln -s ../../node_modules/fake-builder dist/node_modules/fake-builder-0a1b2c   # 中を指すフォルダのリンク（依存へ）
ln -s a.js dist/b.js                                                          # 中を指すファイルのリンク（生成物どうし）
o=$(run --force)
has "生成物の中のリンクが作業ツリーの中を指すなら記録する" "$o" '^recorded=.*full'
hasnt "生成物の中のリンクが中を指すなら「通ったが記録しない」を出さない" "$o" '^record=no'
o=$(run)
has "生成物の中のリンクがあっても同じ tree で使い回す" "$o" '^skip=same-tree'
qo=$(q 2>/dev/null)
has "生成物の中のリンクがあっても問い合わせで使い回せる" "$qo" '^reuse=yes'
# リンクの向き先が変わったら、前の記録は使わない（生成物の指紋に向き先が入っている）
rm dist/node_modules/fake-builder-0a1b2c; ln -s ../../node_modules/pkg dist/node_modules/fake-builder-0a1b2c
o=$(run)
hasnt "生成物の中のリンクの向き先が変わったら省略しない" "$o" '^skip=same-tree'
qo=$(q 2>/dev/null)
has "向き先を変えた後の中身で記録し直せば、問い合わせで使い回せる" "$qo" '^reuse=yes'
o=$(run)
has "向き先を変えた後の中身で記録し直せば、また使い回す" "$o" '^skip=same-tree'
# リンクの行き先の中身が変わったら使い回さない（行き先は入力でもある）
echo "PKG_V3" > packages/pkg/index.js
qo=$(q 2>/dev/null)
has "生成物の中のリンクの行き先の中身が変わったら、問い合わせは reuse=no" "$qo" '^reuse=no'
o=$(run)
hasnt "生成物の中のリンクの行き先の中身が変わったら省略しない" "$o" '^skip=same-tree'
# 作業ツリーの外を指すリンクは記録しない（理由にどのリンクかを出す）
ln -s "$outside_dir/cli.sh" dist/outside-link
o=$(run --force)
has "生成物の中に外を指すリンクがあっても確認自体は通る" "$o" '^check=0（'
hasnt "生成物の中に外を指すリンクがあれば記録しない" "$o" '^recorded='
has  "生成物の中の外を指すリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*作業ツリーの外（か \.git の中）を指すリンク: dist/outside-link'
qo=$(q 2>/dev/null)
has "生成物の中に外を指すリンクがあれば問い合わせは reuse=no" "$qo" '^reuse=no'
rm dist/outside-link
# 行き先の無いリンクも記録しない
ln -s ./nowhere/missing dist/dangling
o=$(run --force)
has "生成物の中に行き先の無いリンクがあっても確認自体は通る" "$o" '^check=0（'
hasnt "生成物の中に行き先の無いリンクがあれば記録しない" "$o" '^recorded='
has  "生成物の中の行き先の無いリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*行き先の無いリンク: dist/dangling'
rm dist/dangling
# .git の中を指すリンクも記録しない
ln -s ../.git/HEAD dist/githead
o=$(run --force)
has "生成物の中に .git の中を指すリンクがあっても確認自体は通る" "$o" '^check=0（'
hasnt "生成物の中に .git の中を指すリンクがあれば記録しない" "$o" '^recorded='
has  "生成物の中の .git を指すリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*作業ツリーの外（か \.git の中）を指すリンク: dist/githead'
rm dist/githead
# 作業ツリーそのもの（親）を指すリンクは「外」の扱いで記録しない（作業ツリー全体を読みに行かずに終わる）
ln -s .. dist/self
o=$(run --force)
has "生成物の中に作業ツリー自身を指すリンクがあっても確認自体は通る" "$o" '^check=0（'
hasnt "生成物の中に作業ツリー自身を指すリンクがあれば記録しない" "$o" '^recorded='
has  "作業ツリー自身を指すリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*作業ツリーの外（か \.git の中）を指すリンク: dist/self'
rm dist/self
# 自分のフォルダを指すリンク（輪になる形）は、辿り続けずに記録する
ln -s . dist/loop
o=$(run --force)
has "生成物の中に自分のフォルダを指すリンクがあっても止まらずに記録する" "$o" '^recorded=.*full'
o=$(run)
has "自分のフォルダを指すリンクがあっても同じ tree で使い回す" "$o" '^skip=same-tree'
rm dist/loop
# スコープ付きの依存の深さ（例: .next/node_modules/@scope/<名前> → ../../../node_modules/@scope/<名前>）
mkdir -p node_modules/@scope/dep dist/node_modules/@scope
echo '{"name":"@scope/dep","version":"1.0.0"}' > node_modules/@scope/dep/package.json
ln -s ../../../node_modules/@scope/dep dist/node_modules/@scope/dep-9f8e7d
o=$(run --force)
has "スコープ付きの依存を指す生成物の中のリンクでも記録する" "$o" '^recorded=.*full'
# 行き先が、入力の指紋にも普通の生成物にも入らない場所（台帳に載ったランチャの記録）のとき: 行き先の中身は生成物の指紋に入る
# （入っていないと、行き先の中身が変わっても前の記録を使い回してしまう）
echo "logs/" >> .git/info/exclude
mkdir -p logs
printf 'label:lane5d\n' > logs/.lanes-records
echo "LOG_V1" > logs/lane5d.log
# 先に、リンクが無ければこの記録は入力に数えないことを確かめる（ここが崩れると、下の確認は入力の指紋の変化で通ってしまい、
# 行き先の中身が生成物の指紋に入っていることを確かめたことにならない）
o=$(run --force)
has "台帳に載ったランチャの記録があっても記録する" "$o" '^recorded=.*full'
echo "LOG_V0" > logs/lane5d.log
qo=$(q 2>/dev/null)
has "リンクが無ければ、ランチャの記録の中身が変わっても使い回せる（入力に数えない）" "$qo" '^reuse=yes'
echo "LOG_V1" > logs/lane5d.log
ln -s ../logs/lane5d.log dist/loglink
o=$(run --force)
has "ランチャの記録を指す生成物の中のリンクでも記録する" "$o" '^recorded=.*full'
qo=$(q 2>/dev/null)
has "ランチャの記録を指すリンクがあっても、中身が同じなら使い回せる" "$qo" '^reuse=yes'
echo "LOG_V2" > logs/lane5d.log
qo=$(q 2>/dev/null)
has "リンクの行き先（入力にも生成物にも入らない場所）の中身が変わったら、問い合わせは reuse=no" "$qo" '^reuse=no'
o=$(run)
hasnt "リンクの行き先（入力にも生成物にも入らない場所）の中身が変わったら省略しない" "$o" '^skip=same-tree'
rm dist/loglink; rm -rf logs
# 行き先が普通のファイルでもフォルダでもないリンク（名前付きパイプなど）は記録しない
if mkfifo packages/pkg/pipe 2>/dev/null; then
  ln -s ../packages/pkg/pipe dist/pipelink
  o=$(run --force)
  has "生成物の中のリンクの行き先が名前付きパイプでも確認自体は通る" "$o" '^check=0（'
  hasnt "生成物の中のリンクの行き先が普通のファイルでもフォルダでもなければ記録しない" "$o" '^recorded='
  has  "行き先が普通のファイルでもフォルダでもないリンクで記録しない理由を出す" "$o" '^record=no reason=unresolvable（.*行き先が普通のファイルでもフォルダでもないリンク: dist/pipelink'
  rm -f dist/pipelink packages/pkg/pipe
fi
# 片付けた後は、また記録できる
o=$(run --force)
has "駄目なリンクを消したら、また記録できる" "$o" '^recorded=.*full'
rm -rf dist
rm -rf node_modules packages "$outside_dir"

# ---- 追加テスト 5e: Cloudflare Workers + vinext の構成の標準の生成物 ----
# 経緯: 確認コマンド（型の生成・テスト・ビルド）が全部通ったのに、検証中に書いた次のもの（どれも git が無視している）を入力と数えて
# 「検証中に入力が変化したため記録しない」になり、記録が一度も残らなかった:
#   型の生成 = .cloudflare/types/index.d.ts・作業ツリー直下の next-env.d.ts・node_modules/.mf/（実行環境のまねをする道具のキャッシュ）
#   テスト = node_modules/.vitest-cache/（キャッシュを切っても書く）  ビルド = .cloudflare/output/・.vinext/cache/
# これらを生成物として扱う（検証の前後の照合から外し、使い回すときは今の中身が記録のときと同じであることを求める）。
# git が無視していないもの・追跡しているもの・node_modules のほかの中身・下の階層の next-env.d.ts は今までどおり入力
cat > .gitignore <<'G'
node_modules/
.cloudflare/*
!.cloudflare/keep.json
!.cloudflare/local.json
.vinext/
next-env.d.ts
G
mkdir -p .cloudflare scripts sub
echo '{"keep":1}' > .cloudflare/keep.json
cat > scripts/gen5e.sh <<'SH'
#!/bin/sh
# 確認コマンドが書く生成物をまねる（中身は回すたびに変わる）
set -e
v="$$-$(date +%s)"
mkdir -p .cloudflare/types .cloudflare/output/server/assets .vinext/cache node_modules/.vitest-cache/vitest node_modules/.mf \
  node_modules/.vite/deps node_modules/.cache/tool
echo "// $v" > .cloudflare/types/index.d.ts
echo "export default {} // $v" > .cloudflare/output/server/index.js
echo "/* $v */" > .cloudflare/output/server/assets/app.css
echo "$v" > .vinext/cache/.rscinfo
echo "/// <reference types=\"next\" /> // $v" > next-env.d.ts
echo "{\"v\":\"$v\"}" > node_modules/.vitest-cache/vitest/results.json
echo "{\"v\":\"$v\"}" > node_modules/.mf/cf.json
echo "{\"v\":\"$v\"}" > node_modules/.vite/deps/_metadata.json
echo "$v" > node_modules/.cache/tool/data
# 安全の確認用: GEN5E_TOUCH に書いた作業ツリーからの相対パスにも書く（入力を書き換えてしまう確認コマンドをまねる）
if [ -n "${GEN5E_TOUCH:-}" ]; then echo "$v" >> "$GEN5E_TOUCH"; fi
SH
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"sh scripts/gen5e.sh","test":"echo 3 件 OK","build":"echo build","smoke:iphone":"echo SMOKE_OK"}}
J
git add .gitignore .cloudflare/keep.json scripts/gen5e.sh package.json && git commit -qm "5e: Cloudflare Workers + vinext の構成"
# 入力のまま残るもの（git が無視しているが、生成物の定義の外）
mkdir -p node_modules/some-pkg; echo 'module.exports = 1' > node_modules/some-pkg/index.js
echo '/// <reference types="next" />' > sub/next-env.d.ts
o=$(run 2>&1)
has "Cloudflare Workers + vinext の生成物を書く確認でも記録する" "$o" '^recorded=.*full'
hasnt "生成物を書くだけなら「検証中に入力が変化」にしない" "$o" '検証中に入力が変化'
[ -f .cloudflare/output/server/index.js ] && [ -f node_modules/.vitest-cache/vitest/results.json ] && [ -f next-env.d.ts ] \
  && ok "確認コマンドが生成物を書いた（テストの前提）" || ng "確認コマンドが生成物を書いていない（テストの前提が崩れた）"
o=$(run)
has "生成物が記録のときと同じなら、同じ tree で使い回す" "$o" '^check=0 SKIP\(same-tree\)'
qo=$(q 2>/dev/null)
has "生成物が記録のときと同じなら、問い合わせで使い回せる" "$qo" '^reuse=yes$'
# 記録の後で生成物の中身が変わったら使い回さない（生成物の指紋に入っている）。回し直せば、また記録する
for f in .cloudflare/types/index.d.ts .cloudflare/output/server/assets/app.css .vinext/cache/.rscinfo next-env.d.ts \
  node_modules/.vitest-cache/vitest/results.json node_modules/.mf/cf.json node_modules/.vite/deps/_metadata.json node_modules/.cache/tool/data; do
  echo tampered >> "$f"
  qo=$(q 2>/dev/null)
  has "生成物 $f の中身が変わったら、問い合わせは reuse=no" "$qo" '^reuse=no reason=input-changed$'
  o=$(run 2>&1)
  hasnt "生成物 $f の中身が変わったら省略しない" "$o" '^skip=same-tree'
  has "生成物 $f が変わった後に回し直したら、また記録する" "$o" '^recorded=.*full'
done
# 確認コマンドが入力（追跡ファイル・.gitignore の例外で追跡している .cloudflare/ のファイル・git が無視していない .cloudflare/ のファイル・
# node_modules の中のパッケージの中身・下の階層の next-env.d.ts）を書き換えたら、今までどおり記録しない
for t in docs/a.md .cloudflare/keep.json .cloudflare/local.json node_modules/some-pkg/index.js sub/next-env.d.ts; do
  o=$(GEN5E_TOUCH="$t" run --force 2>&1)
  has "確認コマンドが $t を書き換えても確認自体は通る" "$o" '^check=0（'
  hasnt "確認コマンドが $t を書き換えたら記録しない" "$o" '^recorded='
  has "確認コマンドが $t を書き換えたら、検証中の入力の変化として記録しない" "$o" '検証中に入力が変化したため記録しない'
  case "$t" in
    docs/a.md|.cloudflare/keep.json) git checkout -q -- "$t" ;;
    .cloudflare/local.json) rm -f "$t" ;;
  esac
done
o=$(run --force)
has "入力を書き換えない確認に戻せば、また記録する" "$o" '^recorded=.*full'
rm -rf node_modules .vinext sub next-env.d.ts .cloudflare/types .cloudflare/output

# ---- 追加テスト 5f: 設定ファイル（LANES_CONF）でパッケージ配下の生成物フォルダを足す（Issue #24）----
# 前の節（5c・5d）が .git/info/exclude に足した packages/・dist/ は、フォルダごと無視して下の .gitignore の例外
# （!packages/*/dist/tracked.js）を効かなくする。この節の無視の範囲は下の .gitignore だけで決める
grep -vxE 'packages/|dist/' .git/info/exclude > "$real_root/exclude.5f" || true
mv "$real_root/exclude.5f" .git/info/exclude
cat > .gitignore <<'G'
node_modules/
packages/*/node_modules/
packages/*/dist/*
!packages/*/dist/tracked.js
!packages/*/dist/unignored.js
packages/*/*/dist/
apps/*/dist/
.lanes/
lanes.conf
G
mkdir -p packages/pkg-a/dist packages/pkg-a/node_modules/real-dep packages/a/b/dist apps/web/dist scripts
echo "export const keep = 1;" > packages/pkg-a/dist/tracked.js
cat > scripts/gen5f.sh <<'SH'
#!/bin/sh
set -e
# 環境変数で持ち込んだ生成物設定が子プロセス（確認コマンド）に渡っていないことも確かめる
if [ -n "${LANES_GENERATED_EXTRA_DIRS:-}" ] || [ -n "${LANES_GENERATED_DIRS:-}" ]; then
  echo "LEAKED_GENERATED_ENV" >&2
  exit 9
fi
v="$$-$(date +%s)"
mkdir -p packages/pkg-a/dist packages/pkg-a/node_modules/.vite/deps
echo "export default '$v';" > packages/pkg-a/dist/index.js
echo "{\"v\":\"$v\"}" > packages/pkg-a/node_modules/.vite/deps/_metadata.json
if [ -n "${GEN5F_TOUCH:-}" ]; then echo "$v" >> "$GEN5F_TOUCH"; fi
SH
cat > package.json <<'J'
{"name":"t","private":true,"scripts":{"typecheck":"sh scripts/gen5f.sh","test":"echo 3 件 OK","build":"echo build","smoke:iphone":"echo SMOKE_OK"}}
J
# 準備の commit が通らなければ、以下は未 commit の .gitignore を見るだけになるので止める
git add .gitignore packages/pkg-a/dist/tracked.js scripts/gen5f.sh package.json && git commit -qm "5f: モノレポのパッケージ配下の生成物" \
  || { echo "5f の準備の commit に失敗（.git/info/exclude か .gitignore の無視の範囲を見直す）" >&2; exit 1; }
[ -z "$(git status --porcelain --untracked-files=all)" ] || { echo "5f の準備の後に未 commit・未追跡のファイルが残った:" >&2; git status --porcelain --untracked-files=all >&2; exit 1; }
echo "module.exports = 1" > packages/pkg-a/node_modules/real-dep/index.js
echo "nested" > packages/a/b/dist/index.js
echo "web" > apps/web/dist/index.js

# 1) 既定（設定なし）ではパッケージ配下の dist/・node_modules/.vite/ は入力なので記録しない
rm -rf packages/pkg-a/dist/index.js packages/pkg-a/node_modules/.vite
o=$(run --force 2>&1)
hasnt "既定ではパッケージ配下の dist/・node_modules/.vite/ を書く確認を記録しない" "$o" '^recorded='
has "既定ではパッケージ配下の出力変化を入力の変化として検出する" "$o" '検証中に入力が変化したため記録しない'

# 2) 作業ツリー内のファイルや環境変数からは足せない（子プロセスにも渡さない）
mkdir -p .lanes
printf 'LANES_GENERATED_EXTRA_DIRS="packages/*/dist packages/*/node_modules/.vite"\n' > lanes.conf
cp lanes.conf .lanes/lanes.conf
o=$(LANES_GENERATED_EXTRA_DIRS="packages/*/dist packages/*/node_modules/.vite" LANES_GENERATED_DIRS="packages/*/dist" run --force 2>&1)
has "環境変数を付けても子プロセスへ漏らさず確認自体は通る" "$o" '^check=0（'
hasnt "作業ツリー内ファイルや環境変数ではパッケージ配下を生成物にできない" "$o" '^recorded='
rm -rf .lanes lanes.conf

# 3) キットの設定ファイル（LANES_CONF）で足すと記録・再利用でき、外からの環境変数上書きも効かない
mono_conf="$real_root/mono.conf"
printf 'LANES_GENERATED_EXTRA_DIRS="${LANES_GENERATED_EXTRA_DIRS:-packages/*/dist/\n  packages/*/node_modules/.vite}"\n' > "$mono_conf"
o=$(LANES_CONF="$mono_conf" LANES_GENERATED_EXTRA_DIRS="apps/*/dist" run --force 2>&1)
has "LANES_CONF でパッケージ配下の生成物を足すと記録する" "$o" '^recorded=.*full'
o=$(LANES_CONF="$mono_conf" run 2>&1)
has "LANES_CONF が同じなら same-tree で省略する" "$o" '^check=0 SKIP\(same-tree\)'
qo=$(LANES_CONF="$mono_conf" q 2>/dev/null)
has "LANES_CONF が同じなら問い合わせも reuse=yes" "$qo" '^reuse=yes$'

# 生成物の中身が変わったら使い回さない
echo tampered >> packages/pkg-a/dist/index.js
qo=$(LANES_CONF="$mono_conf" q 2>/dev/null)
has "パッケージ配下の生成物が変わったら問い合わせは reuse=no" "$qo" '^reuse=no reason=input-changed$'
o=$(LANES_CONF="$mono_conf" run 2>&1)
hasnt "パッケージ配下の生成物が変わったら省略しない" "$o" '^skip=same-tree'
has "パッケージ配下の生成物が変わった後に回し直せば再度記録する" "$o" '^recorded=.*full'

# 4) 設定ファイル（LANES_GENERATED_EXTRA_DIRS）を変えたら、該当ファイルが増えていなくても前の記録を使い回さない
mono_conf2="$real_root/mono2.conf"
printf 'LANES_GENERATED_EXTRA_DIRS="packages/*/dist packages/*/node_modules/.vite services/*/dist"\n' > "$mono_conf2"
# LANES_CONF のパス自体が同じでも、中身の LANES_GENERATED_EXTRA_DIRS が変われば指紋が変わることを確かめる
cp "$mono_conf2" "$mono_conf"
qo=$(LANES_CONF="$mono_conf" q 2>/dev/null)
has "同じ LANES_CONF パスでも設定値が変わったら問い合わせは reuse=no" "$qo" '^reuse=no reason=input-changed$'
o=$(LANES_CONF="$mono_conf" run 2>&1)
hasnt "設定値が変わったら前の記録を使い回さない" "$o" '^skip=same-tree'
has "新しい設定値で再度記録する" "$o" '^recorded=.*full'

# 5) 追跡ファイル・git が無視していない未追跡ファイル・2 段深いパス（* は 1 段のみ）・未指定の apps/*/dist・パッケージ本体は入力のまま
for t in packages/pkg-a/dist/tracked.js packages/pkg-a/dist/unignored.js packages/a/b/dist/index.js apps/web/dist/index.js packages/pkg-a/node_modules/real-dep/index.js; do
  o=$(LANES_CONF="$mono_conf" GEN5F_TOUCH="$t" run --force 2>&1)
  hasnt "設定があっても入力 $t が変わったら記録しない" "$o" '^recorded='
  has "設定があっても入力 $t の変化を検出する" "$o" '検証中に入力が変化したため記録しない'
  case "$t" in
    packages/pkg-a/dist/tracked.js) git checkout -q -- "$t" ;;
    packages/pkg-a/dist/unignored.js) rm -f "$t" ;;
  esac
done

# 5b) 先頭の段が * の定義（*/dist）を足しても、logs/ の中（logs/dist/x。git は 5d から logs/ を無視。ランチャの記録の台帳に無い名前）は
#     入力のまま。触らなければ記録し、確認コマンドが書き換えたら入力の変化として記録しない
star_conf="$real_root/star.conf"
printf 'LANES_GENERATED_EXTRA_DIRS="packages/*/dist packages/*/node_modules/.vite */dist"\n' > "$star_conf"
mkdir -p logs/dist && echo v0 > logs/dist/x
o=$(LANES_CONF="$star_conf" run --force 2>&1)
has "*/dist を足しても、logs/dist/x を触らなければ記録する" "$o" '^recorded=.*full'
o=$(LANES_CONF="$star_conf" GEN5F_TOUCH=logs/dist/x run --force 2>&1)
hasnt "*/dist を足しても、logs/dist/x が変わったら記録しない" "$o" '^recorded='
has "*/dist を足しても、logs/dist/x の変化を入力の変化として検出する" "$o" '検証中に入力が変化したため記録しない'
rm -rf logs/dist "$star_conf"

# 6) 不正な設定値（**・部分一致・* のみ・絶対パス・..・.git・logs・配列）は exit 2 で止まる
bad_conf="$real_root/bad-gen.conf"
for bad_line in \
  'LANES_GENERATED_EXTRA_DIRS="packages/**/dist"' \
  'LANES_GENERATED_EXTRA_DIRS="**"' \
  'LANES_GENERATED_EXTRA_DIRS="*"' \
  'LANES_GENERATED_EXTRA_DIRS="*/*"' \
  'LANES_GENERATED_EXTRA_DIRS="packages/pkg-*/dist"' \
  'LANES_GENERATED_EXTRA_DIRS="/abs/dist"' \
  'LANES_GENERATED_EXTRA_DIRS="../dist"' \
  'LANES_GENERATED_EXTRA_DIRS="packages/../dist"' \
  'LANES_GENERATED_EXTRA_DIRS=".git/objects"' \
  'LANES_GENERATED_EXTRA_DIRS="logs/sub"' \
  'LANES_GENERATED_EXTRA_DIRS=("packages/*/dist")'
do
  printf '%s\n' "$bad_line" > "$bad_conf"
  LANES_CONF="$bad_conf" run >/dev/null 2>&1; rc=$?
  [ $rc = 2 ] && ok "不正な生成物設定（${bad_line}）は通常実行で exit 2" || ng "不正な生成物設定（${bad_line}）で exit $rc"
  LANES_CONF="$bad_conf" q >/dev/null 2>&1; rc=$?
  [ $rc = 2 ] && ok "不正な生成物設定（${bad_line}）は --query でも exit 2" || ng "不正な生成物設定（${bad_line}）の --query で exit $rc"
  # 止まるのは生成物の定義を使う所だけ。_common.sh を読むほかの入口（ランチャ・lanes-status.sh など）は止めない
  # （ランチャの「設定の誤りは label の .done に残す」仕組みを素通りして、前回の DONE を返す取り違えを起こさない）
  o=$(LANES_CONF="$bad_conf" LANES_DIR="$L" zsh -fc 'source "$LANES_DIR/_common.sh" && print -r -- SOURCED_OK' 2>/dev/null); rc=$?
  [ $rc = 0 ] && [ "$o" = SOURCED_OK ] && ok "不正な生成物設定（${bad_line}）でも _common.sh を読むだけなら止まらない" \
    || ng "不正な生成物設定（${bad_line}）で _common.sh の読み込みが止まった（exit ${rc}）"
done
rm -rf packages apps "$mono_conf" "$mono_conf2" "$bad_conf"

# ---- 追加テスト 6: prepare-screen-qa.sh の URL 認証情報秘匿・IPv6 角括弧保持・ラベル検証 ----
qa_repo="$real_root/qa-repo"
mkdir -p "$qa_repo"
(
  cd "$qa_repo" || exit 1
  git init -q && lanes_test_assert_repo . && git config user.email q@q && git config user.name q
  echo q > a.txt && git add a.txt && git commit -qm init
  git remote add origin "https://user_placeholder:token_placeholder_123@example.com/org/unknown-repo.git?secret_param=999"
)
qa_err=$(zsh -f "$L/prepare-screen-qa.sh" "$qa_repo" valid-label --url "https://preview.example.com" 2>&1 >/dev/null)
hasnt "未知 origin 警告に認証情報を出さない" "$qa_err" 'token_placeholder_123|user_placeholder|secret_param'
has "未知 origin 警告に接続先名だけ出す" "$qa_err" 'example\.com/org/unknown-repo'

qa_v6_out=$(zsh -f "$L/prepare-screen-qa.sh" "$qa_repo" ipv6-label --url "http://[::1]:4173/check" 2>/dev/null)
has "IPv6 ポート付き URL の角括弧を保持する" "$qa_v6_out" '^preview=http://\[::1\]:4173/check$'
has "IPv6 URL が meta にも角括弧付きで書かれる" "$(cat "$qa_repo/logs/ipv6-label.meta.txt")" '^preview=http://\[::1\]:4173/check$'

qa_v6_noport=$(zsh -f "$L/prepare-screen-qa.sh" "$qa_repo" ipv6-noport --url "http://user_placeholder:token_placeholder_123@[2001:db8::1]/check?secret_param=1#frag" 2>/dev/null)
has "IPv6 ポートなし URL でも角括弧を保持し認証情報とクエリを除去する" "$qa_v6_noport" '^preview=http://\[2001:db8::1\]/check$'

git -C "$qa_repo" remote set-url origin "git@[::1]:org/unknown-repo.git"
qa_v6_origin_err=$(zsh -f "$L/prepare-screen-qa.sh" "$qa_repo" ipv6-origin --url "http://[::1]:4173/check" 2>&1 >/dev/null)
has "SCP 形式の IPv6 origin でも角括弧付き接続先名を出す" "$qa_v6_origin_err" '\[::1\]/org/unknown-repo'

zsh -f "$L/prepare-screen-qa.sh" "$qa_repo" "../escaped" --url "https://preview.example.com" >/dev/null 2>&1
qa_bad_rc=$?
if [ $qa_bad_rc != 0 ] && [ ! -e "$qa_repo/escaped.prompt.md" ]; then
  ok "prepare-screen-qa.sh は ../ ラベルを拒否し logs/ 外に書かない"
else
  ng "prepare-screen-qa.sh が不正ラベルを通した (rc=$qa_bad_rc)"
fi

# ---- 追加テスト 7: vercel_autoredeploy.py の再々デプロイ防止・途中失敗時の履歴保持・排他制御 ----
py_out=$(python3 - "$L" "$real_root" <<'PY'
import fcntl, os, sys, time
lanes_dir, root = sys.argv[1:3]
sys.path.insert(0, lanes_dir)
import vercel_autoredeploy as va

# 7z: LANES_VERCEL_PROJECT が空なら何もせず「無効」と出す（vercel を呼ばない）
va.PROJECT = ""
va._vc = lambda *a, **k: (_ for _ in ()).throw(AssertionError("無効なのに vercel を呼んだ"))
z_lines, z_wakes = va.run()
assert z_wakes == [] and len(z_lines) == 1 and "無効" in z_lines[0], f"disabled: {z_lines}"
va.PROJECT = "my-app"
va.SCOPE = "my-team"

va.STATE = os.path.join(root, "vercel-state.json")
now_ms = int(time.time() * 1000)

# 7a: 再デプロイ先が同じ Git information retrieval failed で ERROR になっても再々デプロイしない
redeploy_calls = []
deps_step1 = [
    {"url": "my-app-orig1-my-team.example.vercel.app", "state": "ERROR", "createdAt": now_ms - 60000, "target": "preview", "meta": {"githubCommitRef": "feat/x", "githubCommitSha": "1111111"}},
]
deps_step2 = [
    {"url": "my-app-retry1-my-team.example.vercel.app", "state": "ERROR", "createdAt": now_ms - 30000, "target": "preview", "meta": {"githubCommitRef": "feat/x", "githubCommitSha": "1111111"}},
    {"url": "my-app-orig1-my-team.example.vercel.app", "state": "ERROR", "createdAt": now_ms - 60000, "target": "preview", "meta": {"githubCommitRef": "feat/x", "githubCommitSha": "1111111"}},
]
current_deps = deps_step1
va._list = lambda: current_deps
va._inspect = lambda url: {"target": "preview", "status": "Error", "reason": va.GIT_FAIL}
def fake_vc(args, timeout=40):
    if args and args[0] == "redeploy":
        redeploy_calls.append(args[1])
        return 0, f"https://my-app-retry{len(redeploy_calls)}-my-team.example.vercel.app\n", ""
    return 0, "", ""
va._vc = fake_vc

lines1, wakes1 = va.run()
current_deps = deps_step2
lines2, wakes2 = va.run()
assert redeploy_calls == ["my-app-orig1-my-team.example.vercel.app"], f"unexpected redeploy_calls: {redeploy_calls}"

# 7b: 1件目の再デプロイ成功後に2件目の _inspect が例外で失敗しても、次回1件目を再実行しない
va.STATE = os.path.join(root, "vercel-state-2.json")
redeploy_calls.clear()
current_deps = [
    {"url": "my-app-d1-my-team.example.vercel.app", "state": "ERROR", "createdAt": now_ms - 50000, "target": "preview", "meta": {"githubCommitRef": "feat/a", "githubCommitSha": "2222222"}},
    {"url": "my-app-d2-my-team.example.vercel.app", "state": "ERROR", "createdAt": now_ms - 40000, "target": "preview", "meta": {"githubCommitRef": "feat/b", "githubCommitSha": "3333333"}},
]
def flaky_inspect(url):
    if "d2" in url:
        raise RuntimeError("inspect failed on d2")
    return {"target": "preview", "status": "Error", "reason": va.GIT_FAIL}
va._inspect = flaky_inspect
va.run()
assert redeploy_calls == ["my-app-d1-my-team.example.vercel.app"], f"step1 calls: {redeploy_calls}"
# 次回は d2 も正常応答になったとする -> d1 は再実行されず d2 だけ実行されること
va._inspect = lambda url: {"target": "preview", "status": "Error", "reason": va.GIT_FAIL}
va.run()
assert redeploy_calls == ["my-app-d1-my-team.example.vercel.app", "my-app-d2-my-team.example.vercel.app"], f"step2 calls: {redeploy_calls}"

# 7c: ロック保持中は同時実行を排除する
va.STATE = os.path.join(root, "vercel-state-3.json")
redeploy_calls.clear()
lock_fh = open(va.STATE + ".lock", "a+", encoding="utf-8")
fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
lines_locked, wakes_locked = va.run()
fcntl.flock(lock_fh.fileno(), fcntl.LOCK_UN)
lock_fh.close()
assert redeploy_calls == [] and lines_locked == [], f"should skip when locked: {redeploy_calls}"
# 7d: 再デプロイ先 URL は「プロジェクト名-識別子-スコープ」の形を優先して拾う（元の URL は選ばない）
picked = va._extract_redeploy_url("src https://my-app-orig1-my-team.example.vercel.app\nnew https://other-x.example.vercel.app", "my-app-orig1-my-team.example.vercel.app")
assert picked == "other-x.example.vercel.app", f"fallback pick: {picked}"
print("PY_TESTS_OK")
PY
)
has "vercel_autoredeploy.py の自己テスト成功" "$py_out" '^PY_TESTS_OK$'

sleep 1; left=$(pgrep -f "sleep 21.37" 2>/dev/null | wc -l | tr -d ' ')
echo "（確認コマンドが裏で立てた sleep の残り: ${left}）"
echo "---- $pass passed, $fail failed"
[ $fail = 0 ]
