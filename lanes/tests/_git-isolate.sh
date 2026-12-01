# テストの git と実行環境を一時領域・決めた環境の中に閉じ込める共通処理（zsh -f / bash のどちらからも source できる書き方）。
# 経緯:
#   1. 外から入った git の環境変数（GIT_DIR など）で、テストの一時リポ作成が本物のリポへ届き、
#      キットの共有 .git/config に core.worktree が書かれ、作業枝に作者 Test User の空 commit ができた事故があった。
#   2. テストを直接回したとき（zsh -f lanes/tests/test-*.sh など）、利用者の設定ファイル（~/.config/lanewright/lanes.conf）や
#      呼び出し元の環境変数・子のシェルの起動設定（BASH_ENV・~/.zshenv）・本物の HOME の設定（.gitconfig・.gemini）を読んで赤になり、
#      未設定を試す場面で利用者の確認コマンドが実際に走った事故があった（Issue #25）。
#      「外すもの」を並べるやり方では別経路の漏れが尽きないため、直接実行時も selftest.sh と同じ共通関数（lanes_test_exec_isolated）で
#      空の環境（env -i）から決めた変数と一時 HOME だけを渡してテスト自身を起動し直す形にする。
# 使い方（テストの冒頭、set -euo pipefail / set -u の直後、LANES_DIR などの変数代入より前）:
#   source "<このファイル>"; lanes_test_conf_isolate [--keep-tools] "$0" "$@"; lanes_test_git_isolate
#     → lanes_test_conf_isolate [--keep-tools] "$0" "$@":
#       まだ隔離環境に入っていなければ（LANES_TEST_ISOLATED!=1）、一時領域の下に一時 HOME（.config と空の .gemini/antigravity-cli 付き）と
#       一時 TMPDIR / LANES_SCRATCH と偽 gh を作り、lanes_test_exec_isolated（env -i）で同じテスト自身を起動し直して同じ終了コードで終える。
#       すでに隔離済み（selftest.sh や親テストからの実行で LANES_TEST_ISOLATED=1）なら、引数検査だけ通して何もしない
#       （selftest.sh が渡した構成ごとの LANES_TOOLS や一時 LANES_CONF、親テストが渡した変数を消さない）。
#     → lanes_test_git_isolate [<base_dir>]:
#       リポの場所・設定を差し替える git の環境変数を一時ファイル無しで外し、GIT_CEILING_DIRECTORIES（git がリポを探して上へ上がらない境目）を
#       一時領域（<base_dir> か $LANES_SCRATCH か $TMPDIR）に置き、GIT_ALLOW_PROTOCOL=file（ローカルのパスどうしだけ）を設定する。
#   一時リポを作った直後: lanes_test_assert_repo <一時リポ>
#     → git から見たリポの最上位がそのディレクトリでなければ、即失敗（exit 1）

if [ -n "${BASH_VERSION:-}" ]; then
  _lt_src="${BASH_SOURCE[0]}"
else
  _lt_src="$0"
fi
_LANES_TEST_ISOLATE_DIR="$(cd "$(dirname "$_lt_src")" && pwd -P)"
unset _lt_src

# git の場所・設定を差し替える環境変数を現在のシェルから外す（一時ファイル・外部コマンドを使わない。selftest.sh と共用）
lanes_test_git_unset() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
    GIT_COMMON_DIR GIT_NAMESPACE GIT_PREFIX GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM \
    GIT_SHALLOW_FILE GIT_GRAFT_FILE GIT_REPLACE_REF_BASE GIT_NO_REPLACE_OBJECTS GIT_QUARANTINE_PATH \
    GIT_INTERNAL_SUPER_PREFIX GIT_TEMPLATE_DIR 2>/dev/null || true
  if [ -n "${BASH_VERSION:-}" ]; then
    eval 'for _lt_v in ${!GIT_CONFIG@}; do unset "$_lt_v" 2>/dev/null || true; done'
  else
    eval 'for _lt_v in ${(k)parameters[(I)GIT_CONFIG*]}; do unset "$_lt_v" 2>/dev/null || true; done'
  fi
  unset _lt_v
}

lanes_test_git_isolate() {
  lanes_test_git_unset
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

# 決めた環境（env -i）と一時 HOME でテストスクリプト 1 本を実行する（selftest.sh と lanes_test_conf_isolate の共通の入口）。
# 使い方: lanes_test_exec_isolated <home> <tmp> <gh_dir> <socket_root> <tools> <script> [args...]
lanes_test_exec_isolated() (
  _lt_home="$1"; _lt_tmp="$2"; _lt_gh="$3"; _lt_sock="$4"; _lt_tools="$5"; _lt_script="$6"
  shift 6
  mkdir -p "$_lt_home/.gemini/antigravity-cli" "$_lt_home/.config" "$_lt_tmp" "$_lt_gh" || exit 1
  if [ ! -x "$_lt_gh/gh" ]; then
    printf '%s\n' '#!/bin/sh' 'echo "selftest の偽 gh: 外部へは通信しない（未ログイン扱い）" >&2' 'exit 4' > "$_lt_gh/gh" || exit 1
    chmod +x "$_lt_gh/gh" || exit 1
  fi
  IFS= read -r _lt_first < "$_lt_script" || _lt_first=""
  case "$_lt_first" in
    *bash*) set -- /bin/bash -- "$_lt_script" "$@" ;;
    *)      set -- /bin/zsh -f -- "$_lt_script" "$@" ;;
  esac
  _lt_names=""; _lt_val=""
  if [ -n "${BASH_VERSION:-}" ]; then
    _lt_names="$(compgen -e LANES_TEST_ || true)"
  else
    eval 'setopt shwordsplit; _lt_names="${(k)parameters[(I)LANES_TEST_*]}"'
  fi
  for _lt_k in $_lt_names; do
    case "$_lt_k" in
      LANES_TEST_ISOLATED|LANES_TEST_SOCKET_ROOT) continue ;;
    esac
    if [ -z "${BASH_VERSION:-}" ]; then
      eval 'case "${(tP)_lt_k}" in *export*) ;; *) continue ;; esac'
    fi
    eval '_lt_val=$'"$_lt_k"
    set -- "$_lt_k=$_lt_val" "$@"
  done
  [ -z "${_lt_sock:-}" ] || set -- LANES_TEST_SOCKET_ROOT="$_lt_sock" "$@"
  [ -z "${TEST_CHK_RUN_ROOT:-}" ] || set -- TEST_CHK_RUN_ROOT="$TEST_CHK_RUN_ROOT" "$@"
  [ -z "${LANES_LINT_KIT:-}" ] || set -- LANES_LINT_KIT="$LANES_LINT_KIT" "$@"
  [ -z "${LANES_LINT_STRICT:-}" ] || set -- LANES_LINT_STRICT="$LANES_LINT_STRICT" "$@"
  if [ -n "${LANES_PRIVATE_DENYLIST:-}" ]; then
    if [ -f "$LANES_PRIVATE_DENYLIST" ]; then
      _lt_ddir="$(cd "$(dirname "$LANES_PRIVATE_DENYLIST")" && pwd -P)" || exit 1
      _lt_deny="$_lt_ddir/$(basename "$LANES_PRIVATE_DENYLIST")"
    else
      _lt_deny="$LANES_PRIVATE_DENYLIST"
    fi
    set -- LANES_PRIVATE_DENYLIST="$_lt_deny" "$@"
  fi
  _lt_stubs="$_LANES_TEST_ISOLATE_DIR/stubs"
  exec /usr/bin/env -i \
    LANES_TEST_ISOLATED=1 \
    HOME="$_lt_home" \
    PATH="$_lt_stubs:$_lt_gh:${PATH:-/usr/bin:/bin}" \
    LANG=en_US.UTF-8 \
    TMPDIR="${_lt_tmp%/}/" \
    LANES_SCRATCH="${_lt_tmp%/}" \
    LANES_CONF="$_lt_home/.config/lanewright/lanes.conf" \
    LANES_NOTIFY=0 \
    LANES_TOOLS="$_lt_tools" \
    CLAUDE_BIN="$_lt_stubs/claude" \
    CODEX_BIN="$_lt_stubs/codex" \
    GEMINI_BIN="$_lt_stubs/agy" \
    PYTHONDONTWRITEBYTECODE=1 \
    GIT_ALLOW_PROTOCOL=file \
    "$@" < /dev/null
)

lanes_test_conf_isolate() {
  _lt_keep_tools=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --keep-tools) _lt_keep_tools=1; shift ;;
      --) shift; break ;;
      -*) echo "FAIL: lanes_test_conf_isolate: 不明な引数: $1" >&2; exit 2 ;;
      *) break ;;
    esac
  done
  if [ $# -lt 1 ] || [ ! -f "$1" ]; then
    echo "FAIL: lanes_test_conf_isolate: テストスクリプトのパス（\"\$0\" \"\$@\"）が必要: ${1:-（なし）}" >&2
    exit 2
  fi
  if [ "${LANES_TEST_ISOLATED:-}" = 1 ]; then
    unset _lt_keep_tools
    return 0
  fi
  _lt_script="$1"; shift
  if [ -n "${LANES_SCRATCH:-}" ]; then
    _lt_base="$LANES_SCRATCH"
  elif [ -n "${TMPDIR:-}" ]; then
    _lt_base="$TMPDIR"
  else
    _lt_base="/tmp"
  fi
  if [ ! -d "$_lt_base" ]; then
    echo "FAIL: 一時領域の親ディレクトリが無い: $_lt_base" >&2
    exit 1
  fi
  _lt_work="$(mktemp -d "${_lt_base%/}/lt.XXXXXX" 2>/dev/null)" || _lt_work=""
  if [ -z "$_lt_work" ] || [ ! -d "$_lt_work" ]; then
    echo "FAIL: 隔離用の一時ディレクトリを作れない: $_lt_base" >&2
    exit 1
  fi
  _lt_work="$(cd "$_lt_work" && pwd -P)" || { rm -rf -- "$_lt_work" 2>/dev/null || true; exit 1; }
  if [ "$_lt_keep_tools" = 1 ] && [ -n "${LANES_TOOLS:-}" ]; then
    _lt_tools="$LANES_TOOLS"
  else
    _lt_tools="claude codex gemini"
  fi
  if [ -n "${LANES_TEST_SOCKET_ROOT:-}" ]; then
    if [ -d "$LANES_TEST_SOCKET_ROOT" ]; then
      _lt_sock="$(cd "$LANES_TEST_SOCKET_ROOT" && pwd -P)" || { rm -rf -- "$_lt_work" 2>/dev/null || true; exit 1; }
    else
      _lt_sock="$LANES_TEST_SOCKET_ROOT"
    fi
  else
    _lt_sock="$_lt_work"
  fi
  trap 'rm -rf -- "$_lt_work" 2>/dev/null || true; exit 130' INT
  trap 'rm -rf -- "$_lt_work" 2>/dev/null || true; exit 143' TERM HUP
  _lt_rc=0
  lanes_test_exec_isolated "$_lt_work/h" "$_lt_work/t" "$_lt_work/g" "$_lt_sock" "$_lt_tools" "$_lt_script" "$@" || _lt_rc=$?
  trap - INT TERM HUP
  if [ "$_lt_rc" = 0 ] || [ "$_lt_rc" = 77 ] || rmdir "$_lt_work/t" 2>/dev/null; then
    rm -rf -- "$_lt_work" 2>/dev/null || true
  fi
  exit "$_lt_rc"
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
