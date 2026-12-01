# テストの git と設定・環境変数を一時領域の中に閉じ込める共通処理（zsh -f / bash のどちらからも source できる書き方）。
# 経緯:
#   1. 外から入った git の環境変数（GIT_DIR など）で、テストの一時リポ作成が本物のリポへ届き、
#      キットの共有 .git/config に core.worktree が書かれ、作業枝に作者 Test User の空 commit ができた事故があった。
#   2. テストを直接回したとき（zsh -f lanes/tests/test-*.sh など）、利用者の設定ファイル（~/.config/lanewright/lanes.conf）や
#      呼び出し元の設定環境変数を読んで赤になり、未設定を試す場面で利用者の確認コマンドが実際に走った事故があった（Issue #25）。
# 使い方（テストの冒頭、set -euo pipefail の直後、LANES_DIR などの変数代入より前）:
#   source "<このファイル>"; lanes_test_git_isolate; lanes_test_conf_isolate [--keep-tools]
#     → lanes_test_git_isolate:
#       リポの場所を差し替える git の環境変数を外し、GIT_CEILING_DIRECTORIES（git がリポを探して上へ上がらない境目）を
#       一時領域（$LANES_SCRATCH か $TMPDIR）に置く。テストの一時ディレクトリはその直下に作るので、その親が境目になる。
#       git の通信の制限（GIT_ALLOW_PROTOCOL）は file（ローカルのパスどうし）だけに置き直す。レビュー・QA のランチャの中から
#       テストが回ると lanes-no-transport（すべて拒否）が残り、一時リポ間の push・clone まで失敗するため。
#       ssh・https は許さない（テストは外へ通信しない）。push を止めることを確かめるテストは、ランチャが付け直す値を見る。
#     → lanes_test_conf_isolate [--keep-tools]:
#       LANES_CONF を実在し得ないパス（/dev/null/lanes.conf）へ向けて利用者の設定ファイルを読ませず（HOME は変えない）、
#       呼び出し元の設定・CLI・認証・状態の環境変数（selftest.sh と共通の一覧）を外す。
#       テスト制御用の変数（LANES_SCRATCH・LANES_TEST_*・LANES_PRIVATE_DENYLIST・LANES_LINT_STRICT・LANES_LINT_KIT、
#       および --keep-tools 指定時の LANES_TOOLS）は残し、LANES_NOTIFY=0 と偽 CLI（CLAUDE_BIN / CODEX_BIN / GEMINI_BIN）を設定する。
#   一時リポを作った直後: lanes_test_assert_repo <一時リポ>
#     → git から見たリポの最上位がそのディレクトリでなければ、即失敗（exit 1）
# Python のテストの subprocess も、このシェルの環境（外した後）をそのまま受け継ぐ。

if [ -n "${BASH_VERSION:-}" ]; then
  _lt_src="${BASH_SOURCE[0]}"
else
  _lt_src="$0"
fi
_LANES_TEST_ISOLATE_DIR="$(cd "$(dirname "$_lt_src")" && pwd -P)"
unset _lt_src

# git の場所・設定を差し替える環境変数の名前一覧（1 行 1 件。値は出さない。selftest.sh と共用）
lanes_test_git_drop_names() {
  printf '%s\n' \
    GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
    GIT_COMMON_DIR GIT_NAMESPACE GIT_PREFIX GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM \
    GIT_SHALLOW_FILE GIT_GRAFT_FILE GIT_REPLACE_REF_BASE GIT_NO_REPLACE_OBJECTS GIT_QUARANTINE_PATH \
    GIT_INTERNAL_SUPER_PREFIX GIT_TEMPLATE_DIR
  # GIT_CONFIG / GIT_CONFIG_GLOBAL / GIT_CONFIG_SYSTEM / GIT_CONFIG_NOSYSTEM / GIT_CONFIG_PARAMETERS /
  # GIT_CONFIG_COUNT / GIT_CONFIG_KEY_<n> / GIT_CONFIG_VALUE_<n> など（名前だけを取り出す。値は表示しない）
  /usr/bin/env | LC_ALL=C /usr/bin/sed -En 's/^(GIT_CONFIG[A-Za-z0-9_]*)=.*/\1/p'
}

# テストに持ち込まない設定・CLI・認証・状態の環境変数の名前一覧（1 行 1 件。値は出さない。selftest.sh と共用）
lanes_test_conf_drop_names() {
  printf '%s\n' \
    XDG_CONFIG_HOME XDG_STATE_HOME \
    ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN \
    CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY ANTHROPIC_PROFILE ANTHROPIC_BASE_URL \
    OPENAI_API_KEY OPENAI_BASE_URL \
    GEMINI_API_KEY GOOGLE_API_KEY GOOGLE_APPLICATION_CREDENTIALS AGY_ADC_AUTH \
    XAI_API_KEY GROK_API_KEY RESEND_API_KEY \
    GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST GH_CONFIG_DIR GH_REPO \
    PYTHONPYCACHEPREFIX
  /usr/bin/env | LC_ALL=C /usr/bin/sed -En 's/^((LANES|CLAUDE|CODEX|GEMINI|CHK|STUB|LM)_[A-Za-z0-9_]*)=.*/\1/p'
}

lanes_test_git_isolate() {
  while IFS= read -r _lt_v; do
    [ -n "$_lt_v" ] && { unset "$_lt_v" 2>/dev/null || true; }
  done <<EOF_GIT_DROP
$(lanes_test_git_drop_names)
EOF_GIT_DROP
  unset _lt_v
  GIT_ALLOW_PROTOCOL="file"
  export GIT_ALLOW_PROTOCOL
  _lt_base="${1:-${LANES_SCRATCH:-${TMPDIR:-}}}"
  if [ -z "$_lt_base" ] || [ ! -d "$_lt_base" ]; then
    echo "FAIL: git を閉じ込める境目（LANES_SCRATCH か TMPDIR の既存ディレクトリ）が無い" >&2
    exit 1
  fi
  GIT_CEILING_DIRECTORIES="$(cd "$_lt_base" && pwd -P)"
  export GIT_CEILING_DIRECTORIES
  unset _lt_base
}

lanes_test_conf_isolate() {
  _lt_keep_tools=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --keep-tools) _lt_keep_tools=1; shift ;;
      *) echo "FAIL: lanes_test_conf_isolate: 不明な引数: $1" >&2; exit 2 ;;
    esac
  done
  while IFS= read -r _lt_v; do
    [ -n "$_lt_v" ] || continue
    case "$_lt_v" in
      LANES_SCRATCH|LANES_TEST_*|LANES_PRIVATE_DENYLIST|LANES_LINT_STRICT|LANES_LINT_KIT) continue ;;
      LANES_TOOLS) [ "$_lt_keep_tools" = 1 ] && continue ;;
    esac
    unset "$_lt_v" 2>/dev/null || true
  done <<EOF_CONF_DROP
$(lanes_test_conf_drop_names)
EOF_CONF_DROP
  unset _lt_v _lt_keep_tools
  # /dev/null は文字デバイスなので通常ファイルとして存在し得ず、TMPDIR=/tmp でも他人が設定ファイルを置けない
  LANES_CONF="/dev/null/lanes.conf"
  LANES_NOTIFY="0"
  CLAUDE_BIN="$_LANES_TEST_ISOLATE_DIR/stubs/claude"
  CODEX_BIN="$_LANES_TEST_ISOLATE_DIR/stubs/codex"
  GEMINI_BIN="$_LANES_TEST_ISOLATE_DIR/stubs/agy"
  export LANES_CONF LANES_NOTIFY CLAUDE_BIN CODEX_BIN GEMINI_BIN
}

# <dir>: そこが git から見たリポの最上位であること（上位の別リポや、環境変数で差し替えたリポではないこと）
lanes_test_assert_repo() {
  _lt_want="$(cd "$1" 2>/dev/null && pwd -P)" || { echo "FAIL: 一時リポが無い: $1" >&2; exit 1; }
  _lt_top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || _lt_top=""
  [ -n "$_lt_top" ] && _lt_top="$(cd "$_lt_top" && pwd -P)"
  if [ "$_lt_top" != "$_lt_want" ]; then
    echo "FAIL: 一時リポの外の git に届いている（期待: $_lt_want / git の最上位: ${_lt_top:-なし}）。テストを止める" >&2
    exit 1
  fi
  unset _lt_want _lt_top
}
