# テストの git と実行環境を一時領域・決めた環境の中に閉じ込める共通処理（zsh -f / bash のどちらからも source できる書き方）。
# 経緯:
#   1. 外から入った git の環境変数（GIT_DIR など）で、テストの一時リポ作成が本物のリポへ届き、
#      キットの共有 .git/config に core.worktree が書かれ、作業枝に作者 Test User の空 commit ができた事故があった。
#   2. テストを直接回したとき（zsh -f lanes/tests/test-*.sh など）、利用者の設定ファイル（~/.config/lanewright/lanes.conf）や
#      呼び出し元の環境変数・子のシェルの起動設定（BASH_ENV・~/.zshenv）・本物の HOME の設定（.gitconfig・.gemini）・git のシステム設定を読んで赤になり、
#      未設定を試す場面で利用者の確認コマンドが実際に走った事故があった（Issue #25）。
#      「外すもの」を並べるやり方では別経路の漏れが尽きないため、直接実行時も selftest.sh と同じ共通関数（lanes_test_exec_isolated）で
#      空の環境（env -i）から決めた変数と一時 HOME だけを渡してテスト自身を起動し直す形にする。
# 使い方（テストの冒頭、set -euo pipefail / set -u の直後、LANES_DIR などの変数代入より前）:
#   source "<このファイル>"; lanes_test_conf_isolate [--keep-tools] "$0" "$@"; lanes_test_git_isolate
#     → lanes_test_conf_isolate [--keep-tools] "$0" "$@":
#       今も動いている隔離の親の下（下の lanes_test_isolation_alive が真）でなければ、一時領域の下に一時 HOME（.config・空の
#       .gemini/antigravity-cli・証票ファイル付き）と一時 TMPDIR / TMPPREFIX / LANES_SCRATCH と偽 gh を作り、lanes_test_exec_isolated（env -i）で
#       同じテスト自身を起動し直して同じ終了コードで終える（外から受け継いだ環境変数だけ・証票ファイルがあるだけ・親が落ちた後の残骸では省略しない）。
#       今も動いている隔離の親の下（selftest.sh や隔離済みの親テストからの実行）なら、引数検査だけ通して何もしない
#       （selftest.sh が渡した構成ごとの LANES_TOOLS や一時 LANES_CONF、親テストが渡した変数を消さない）。
#     → lanes_test_git_isolate [<base_dir>]:
#       リポの場所・設定を差し替える git の環境変数を一時ファイル無しで外し、GIT_CEILING_DIRECTORIES（git がリポを探して上へ上がらない境目）を
#       一時領域（<base_dir> か $LANES_SCRATCH か $TMPDIR）に置き、GIT_ALLOW_PROTOCOL=file（ローカルのパスどうしだけ）と
#       GIT_CONFIG_NOSYSTEM=1（git のシステム設定を読まない）を設定する。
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
  GIT_CONFIG_NOSYSTEM="1"
  export GIT_ALLOW_PROTOCOL GIT_CONFIG_NOSYSTEM
  _lt_base="${1:-${LANES_SCRATCH:-${TMPDIR:-}}}"
  if [ -z "$_lt_base" ] || [ ! -d "$_lt_base" ]; then
    echo "FAIL: git を閉じ込める境目（LANES_SCRATCH か TMPDIR の既存ディレクトリ）が無い" >&2
    exit 1
  fi
  GIT_CEILING_DIRECTORIES="$(cd "$_lt_base" && pwd -P)"
  export GIT_CEILING_DIRECTORIES
  unset _lt_base
}

# 決めた環境（env -i）と一時 HOME・証票でテストスクリプト 1 本を実行する（selftest.sh と lanes_test_conf_isolate の共通の入口）。
# 使い方: lanes_test_exec_isolated [--direct-vars] <home> <tmp> <gh_dir> <socket_root> <tools> <script> [args...]
#   selftest.sh は --direct-vars 無しで呼び、外から引き継ぐのは README の 3 つ（LANES_TEST_SOCKET_ROOT・LANES_PRIVATE_DENYLIST・LANES_LINT_STRICT）だけ。
#   直接実行（lanes_test_conf_isolate）は --direct-vars 付きで呼び、単体実行用の明示 3 変数（TEST_CHK_RUN_ROOT・LANES_TEST_PGBIN・LANES_TEST_SOCKET_LIMIT）も渡す。
lanes_test_exec_isolated() (
  _lt_direct=0
  if [ "${1:-}" = "--direct-vars" ]; then
    _lt_direct=1
    shift
  fi
  _lt_home="$1"; _lt_tmp="$2"; _lt_gh="$3"; _lt_sock="$4"; _lt_tools="$5"; _lt_script="$6"
  shift 6
  mkdir -p "$_lt_home/.gemini/antigravity-cli" "$_lt_home/.config" "$_lt_tmp" "$_lt_gh" || exit 1
  _lt_home_real="$(cd "$_lt_home" && pwd -P)" || exit 1
  # 証票: 一時 HOME の直下に「lanes-isolated:<でたらめな値>:<隔離の親の番号>」。印（_LANES_TEST_ISOLATED）は「<証票の名前>:<でたらめな値>」。
  # 親の番号はサブシェルの中の $$（bash・zsh とも呼び出したシェル自身 = 子の終了を待つ selftest.sh か直接実行の外側）。照合は lanes_test_isolation_alive
  _lt_nonce="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')" || exit 1
  case "$_lt_nonce" in
    ????????????????????????????????) case "$_lt_nonce" in *[!0-9a-f]*) exit 1 ;; esac ;;
    *) exit 1 ;;
  esac
  _lt_stamp="$(mktemp "$_lt_home_real/.lanes-iso.XXXXXX")" || exit 1
  _lt_tok="${_lt_stamp##*/}"
  printf '%s\n' "lanes-isolated:$_lt_nonce:$$" > "$_lt_stamp" || { rm -f -- "$_lt_stamp"; exit 1; }
  if [ ! -x "$_lt_gh/gh" ]; then
    printf '%s\n' '#!/bin/sh' 'echo "selftest の偽 gh: 外部へは通信しない（未ログイン扱い）" >&2' 'exit 4' > "$_lt_gh/gh" || { rm -f -- "$_lt_stamp"; exit 1; }
    chmod +x "$_lt_gh/gh" || { rm -f -- "$_lt_stamp"; exit 1; }
  fi
  IFS= read -r _lt_first < "$_lt_script" || _lt_first=""
  case "$_lt_first" in
    *bash*) set -- /bin/bash -- "$_lt_script" "$@" ;;
    *)      set -- /bin/zsh -f -- "$_lt_script" "$@" ;;
  esac
  if [ "$_lt_direct" = 1 ]; then
    [ -z "${TEST_CHK_RUN_ROOT:-}" ] || set -- TEST_CHK_RUN_ROOT="$TEST_CHK_RUN_ROOT" "$@"
    [ -z "${LANES_TEST_PGBIN:-}" ] || set -- LANES_TEST_PGBIN="$LANES_TEST_PGBIN" "$@"
    [ -z "${LANES_TEST_SOCKET_LIMIT:-}" ] || set -- LANES_TEST_SOCKET_LIMIT="$LANES_TEST_SOCKET_LIMIT" "$@"
  fi
  [ -z "${_lt_sock:-}" ] || set -- LANES_TEST_SOCKET_ROOT="$_lt_sock" "$@"
  [ -z "${LANES_LINT_STRICT:-}" ] || set -- LANES_LINT_STRICT="$LANES_LINT_STRICT" "$@"
  if [ -n "${LANES_PRIVATE_DENYLIST:-}" ]; then
    if [ -f "$LANES_PRIVATE_DENYLIST" ]; then
      _lt_ddir="$(cd "$(dirname "$LANES_PRIVATE_DENYLIST")" && pwd -P)" || { rm -f -- "$_lt_stamp"; exit 1; }
      _lt_deny="$_lt_ddir/$(basename "$LANES_PRIVATE_DENYLIST")"
    else
      _lt_deny="$LANES_PRIVATE_DENYLIST"
    fi
    set -- LANES_PRIVATE_DENYLIST="$_lt_deny" "$@"
  fi
  _lt_stubs="$_LANES_TEST_ISOLATE_DIR/stubs"
  exec /usr/bin/env -i \
    _LANES_TEST_ISOLATED="$_lt_tok:$_lt_nonce" \
    HOME="$_lt_home_real" \
    PATH="$_lt_stubs:$_lt_gh:${PATH:-/usr/bin:/bin}" \
    LANG=en_US.UTF-8 \
    TMPDIR="${_lt_tmp%/}/" \
    TMPPREFIX="${_lt_tmp%/}/zsh" \
    LANES_SCRATCH="${_lt_tmp%/}" \
    LANES_CONF="$_lt_home_real/.config/lanewright/lanes.conf" \
    LANES_NOTIFY=0 \
    LANES_TOOLS="$_lt_tools" \
    CLAUDE_BIN="$_lt_stubs/claude" \
    CODEX_BIN="$_lt_stubs/codex" \
    GEMINI_BIN="$_lt_stubs/agy" \
    PYTHONDONTWRITEBYTECODE=1 \
    GIT_ALLOW_PROTOCOL=file \
    GIT_CONFIG_NOSYSTEM=1 \
    "$@" < /dev/null
)

# 今も動いている隔離の親の下か（隔離を省略してよいか）を 1 か所で判定する。次の全部がそろうときだけ真。迷ったら偽（隔離する側）:
#   1. 印 _LANES_TEST_ISOLATED が「<.lanes-iso. で始まる名前>:<値>」で、どちらも [A-Za-z0-9._-] だけ（/ や : を含まない）
#   2. 現在の HOME の実パスの直下に、その名前の通常ファイル（シンボリックリンクではない）がある
#   3. その 1 行目が「lanes-isolated:<印の値>:<番号>」と完全に一致し、番号は 0 始まりでない数字だけ（kill -0 0 はプロセスグループ宛てに成功するため）
#   4. kill -0 <番号> が成功する（隔離の親が今いる。親が kill -9 などで落ちて証票だけ残った場合は省略しない。/bin/ps は使わない）
lanes_test_isolation_alive() {
  _lt_iso="${_LANES_TEST_ISOLATED:-}"
  case "$_lt_iso" in .lanes-iso.?*:?*) ;; *) return 1 ;; esac
  _lt_iso_tok="${_lt_iso%%:*}"
  _lt_iso_val="${_lt_iso#*:}"
  case "$_lt_iso_tok$_lt_iso_val" in *[!A-Za-z0-9._-]*) return 1 ;; esac
  [ -n "${HOME:-}" ] && [ -d "$HOME" ] || return 1
  _lt_cur_home="$(cd "$HOME" 2>/dev/null && pwd -P)" || return 1
  _lt_stamp="$_lt_cur_home/$_lt_iso_tok"
  [ -f "$_lt_stamp" ] && [ ! -L "$_lt_stamp" ] || return 1
  IFS= read -r _lt_line < "$_lt_stamp" 2>/dev/null || return 1
  _lt_pid="${_lt_line##*:}"
  case "$_lt_pid" in ''|0*|*[!0-9]*) return 1 ;; esac
  [ "$_lt_line" = "lanes-isolated:$_lt_iso_val:$_lt_pid" ] || return 1
  kill -0 "$_lt_pid" 2>/dev/null
}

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
  if lanes_test_isolation_alive; then
    unset _lt_keep_tools _lt_iso _lt_iso_tok _lt_iso_val _lt_cur_home _lt_stamp _lt_line _lt_pid
    return 0
  fi
  unset _lt_iso _lt_iso_tok _lt_iso_val _lt_cur_home _lt_stamp _lt_line _lt_pid
  _lt_script="$1"; shift
  _lt_has_base=1
  if [ -n "${LANES_SCRATCH:-}" ]; then
    _lt_base="$LANES_SCRATCH"
  elif [ -n "${TMPDIR:-}" ]; then
    _lt_base="$TMPDIR"
  else
    _lt_base="/tmp"
    _lt_has_base=0
  fi
  if [ ! -d "$_lt_base" ]; then
    echo "FAIL: 一時領域の親ディレクトリが無い: $_lt_base" >&2
    exit 1
  fi
  _lt_base_real="$(cd "$_lt_base" 2>/dev/null && pwd -P)" || {
    echo "FAIL: 一時領域の親ディレクトリを解決できない: $_lt_base" >&2
    exit 1
  }
  _lt_work="$(mktemp -d "${_lt_base_real%/}/lt.XXXXXX" 2>/dev/null)" || _lt_work=""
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
  elif [ "$_lt_has_base" = 1 ]; then
    _lt_sock="$_lt_base_real"
  else
    _lt_sock="$_lt_work"
  fi
  trap 'rm -rf -- "$_lt_work" 2>/dev/null || true; exit 130' INT
  trap 'rm -rf -- "$_lt_work" 2>/dev/null || true; exit 143' TERM HUP
  _lt_rc=0
  lanes_test_exec_isolated --direct-vars "$_lt_work/h" "$_lt_work/t" "$_lt_work/g" "$_lt_sock" "$_lt_tools" "$_lt_script" "$@" || _lt_rc=$?
  trap - INT TERM HUP
  if [ "$_lt_rc" = 0 ] || rmdir "$_lt_work/t" 2>/dev/null; then
    rm -rf -- "$_lt_work" 2>/dev/null || true
  else
    rm -rf -- "$_lt_work/h" "$_lt_work/g" 2>/dev/null || true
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
