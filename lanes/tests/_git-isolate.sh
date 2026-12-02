# テストの git と実行環境を一時領域・決めた環境の中に閉じ込める共通処理（zsh -f / bash のどちらからも source できる書き方）。
# 経緯:
#   1. 外から入った git の環境変数（GIT_DIR など）で、テストの一時リポ作成が本物のリポへ届き、
#      キットの共有 .git/config に core.worktree が書かれ、作業枝に作者 Test User の空 commit ができた事故があった。
#   2. テストを直接回したとき（zsh -f lanes/tests/test-*.sh など）、利用者の設定ファイル（~/.config/lanewright/lanes.conf）や
#      呼び出し元の環境変数・子のシェルの起動設定（BASH_ENV・~/.zshenv）・本物の HOME の設定（.gitconfig・.gemini）・git のシステム設定を読んで赤になり、
#      未設定を試す場面で利用者の確認コマンドが実際に走った事故があった（Issue #25）。
#      「外すもの」を並べるやり方では別経路の漏れが尽きないため、テストは selftest.sh と同じ共通関数（lanes_test_exec_isolated）で
#      空の環境（env -i）から決めた変数と一時 HOME だけを渡して自分自身を起動し直す形にする。
#   3. 「隔離済みの親の下なら起動し直しを省く」判定を、環境変数や HOME の中の証票で作ると、呼び出し元が残した・似せた値で省かれた
#      （受け継いだ印・親が落ちた後の証票・無関係な生きている番号）。省く判定は持たず、どこから起動されても（直接・selftest.sh・親テストの子）
#      毎回起動し直す。起動し直した子だけは、先頭の内部用の引数（_LANES_TEST_REEXEC_ARG）で自分がそれだと分かる。
#      引数は環境変数・HOME・ファイルからは入らず、孫へも受け継がれない（子は冒頭の shift で外す）。
# 使い方（テストの冒頭、set -euo pipefail / set -u の直後、引数を読む前・LANES_DIR などの変数代入より前。1 行で書く）:
#   source "<このファイル>"; lanes_test_conf_isolate [--keep-tools] "$0" "$@"; shift; lanes_test_git_isolate
#     → lanes_test_conf_isolate [--keep-tools] "$0" "$@":
#       テストの最初の引数が内部用の引数なら（自分が起動し直した子なら）、何もせずに戻る。続く shift でその引数を外す。
#       そうでなければ、一時領域の下に lt.XXXXXX/{h,t,g}（.config・空の .gemini/antigravity-cli を持つ一時 HOME・一時 TMPDIR / TMPPREFIX /
#       LANES_SCRATCH・偽 gh）を作り、lanes_test_exec_isolated --reexec（env -i）で同じテスト自身を内部用の引数付きで起動し直し、
#       同じ終了コードで終える。利用者が内部用の引数を手で付けて起動した場合は隔離しない（内部の入口を意図して使った扱い）。
#       構成（LANES_TOOLS）: --keep-tools なら呼び出し元の LANES_TOOLS、無ければ LANES_TEST_TOOLS（selftest.sh が構成ごとに付け、子へ引き継ぐ
#       テスト用の名前）、どちらも無ければ claude codex gemini。利用者の端末に残った LANES_TOOLS で --keep-tools の無いテストの構成は変わらない。
#       後片付け: 終了コード 0 なら lt.XXXXXX を丸ごと消す。0 以外か、呼び出し元が LANES_TEST_KEEP_TMP=1 を付けたとき（親テストが、成功した
#       子テストの調査ログを後から読むとき）は、一時 HOME と偽 gh だけを消し、テストが一時領域に残したものは残す。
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
# 起動し直した子に付ける内部用の引数（テストの最初の引数）
_LANES_TEST_REEXEC_ARG="--lanes-internal-reexec"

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

# 決めた環境（env -i）と一時 HOME でテストスクリプト 1 本を実行する（selftest.sh と lanes_test_conf_isolate の共通の入口）。
# 使い方: lanes_test_exec_isolated [--reexec] <home> <tmp> <gh_dir> <socket_root> <tools> <script> [args...]
# 子へ渡す名前は、ここ 1 か所に固定する（ほかの名前は env -i で全部落ちる）:
#   - 隔離が決める値: HOME・PATH（スタブと偽 gh を先頭に）・LANG・TMPDIR / TMPPREFIX / LANES_SCRATCH・LANES_CONF（一時 HOME の中の無いファイル）・
#     LANES_NOTIFY=0・CLAUDE_BIN / CODEX_BIN / GEMINI_BIN（スタブ）・PYTHONDONTWRITEBYTECODE=1・GIT_ALLOW_PROTOCOL=file・GIT_CONFIG_NOSYSTEM=1
#   - 構成: LANES_TOOLS と LANES_TEST_TOOLS（どちらも <tools>）。ソケットの逃がし先: LANES_TEST_SOCKET_ROOT=<socket_root>（空なら空のまま）
#   - selftest.sh が外から受け取る値: LANES_PRIVATE_DENYLIST（絶対パスに直す）・LANES_LINT_STRICT（呼び出し元に空でない値があれば）
#   - --reexec のときだけ: テストの制御の値（下の for の名前。呼び出し元にあれば、空でもそのまま）と、テストの先頭の内部用の引数
# selftest.sh は --reexec 無しで呼ぶ（外から受け取るのは README の 3 つだけ。テストは中で自分を起動し直す）。
# 利用者の設定の値（LANES_CHECK_CMD・呼び出し元の LANES_CONF・BASH_ENV・ZDOTDIR・認証の変数・GIT_CONFIG* など）は名前を挙げて引き継がない。
lanes_test_exec_isolated() (
  _lt_reexec=0
  if [ "${1:-}" = "--reexec" ]; then
    _lt_reexec=1
    shift
  fi
  _lt_home="$1"; _lt_tmp="$2"; _lt_gh="$3"; _lt_sock="$4"; _lt_tools="$5"; _lt_script="$6"
  shift 6
  mkdir -p "$_lt_home/.gemini/antigravity-cli" "$_lt_home/.config" "$_lt_tmp" "$_lt_gh" || exit 1
  _lt_home_real="$(cd "$_lt_home" && pwd -P)" || exit 1
  if [ ! -x "$_lt_gh/gh" ]; then
    printf '%s\n' '#!/bin/sh' 'echo "selftest の偽 gh: 外部へは通信しない（未ログイン扱い）" >&2' 'exit 4' > "$_lt_gh/gh" || exit 1
    chmod +x "$_lt_gh/gh" || exit 1
  fi
  [ "$_lt_reexec" = 0 ] || set -- "$_LANES_TEST_REEXEC_ARG" "$@"
  IFS= read -r _lt_first < "$_lt_script" || _lt_first=""
  case "$_lt_first" in
    *bash*) set -- /bin/bash -- "$_lt_script" "$@" ;;
    *)      set -- /bin/zsh -f -- "$_lt_script" "$@" ;;
  esac
  if [ "$_lt_reexec" = 1 ]; then
    # テストの制御の値（直接実行で 1 本だけ回すときの指定と、親テストが子テストへ渡す値）。名前はテスト用のものだけ
    for _lt_v in TEST_CHK_RUN_ROOT LANES_TEST_PGBIN LANES_TEST_SOCKET_LIMIT LANES_TEST_PG_FAILURE_EXPECTED PG_TEST_FAILURE FAKE_PY_GROW FAKE_PY_DIR; do
      _lt_has='' _lt_val=''
      eval "_lt_has=\${$_lt_v+1}"
      if [ -n "$_lt_has" ]; then
        eval "_lt_val=\${$_lt_v}"
        set -- "$_lt_v=$_lt_val" "$@"
      fi
    done
  fi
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
    HOME="$_lt_home_real" \
    PATH="$_lt_stubs:$_lt_gh:${PATH:-/usr/bin:/bin}" \
    LANG=en_US.UTF-8 \
    TMPDIR="${_lt_tmp%/}/" \
    TMPPREFIX="${_lt_tmp%/}/zsh" \
    LANES_SCRATCH="${_lt_tmp%/}" \
    LANES_CONF="$_lt_home_real/.config/lanewright/lanes.conf" \
    LANES_NOTIFY=0 \
    LANES_TOOLS="$_lt_tools" \
    LANES_TEST_TOOLS="$_lt_tools" \
    LANES_TEST_SOCKET_ROOT="$_lt_sock" \
    CLAUDE_BIN="$_lt_stubs/claude" \
    CODEX_BIN="$_lt_stubs/codex" \
    GEMINI_BIN="$_lt_stubs/agy" \
    PYTHONDONTWRITEBYTECODE=1 \
    GIT_ALLOW_PROTOCOL=file \
    GIT_CONFIG_NOSYSTEM=1 \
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
  # 自分が起動し直した子（テストの最初の引数が内部用の引数）なら、何もせずに戻る。呼び出し元は続けて shift でその引数を外す。
  # 環境変数・HOME の中のファイル・親から受け継いだ値は見ない（呼び出し元が残した・似せた値で隔離を省かない）
  if [ "${2-}" = "$_LANES_TEST_REEXEC_ARG" ]; then
    unset _lt_keep_tools
    return 0
  fi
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
  elif [ -n "${LANES_TEST_TOOLS:-}" ]; then
    _lt_tools="$LANES_TEST_TOOLS"
  else
    _lt_tools="claude codex gemini"
  fi
  # ソケットの逃がし先: 呼び出し元にあれば空でもそのまま（親テストが「未指定」を試すため空を区別する）。無ければ元の浅い一時領域。
  # 絶対パスはリンクを展開せずに渡す（selftest.sh が渡す短いリンク側のパスを、起動し直すたびに長い実体へ延ばさない）。
  # 相対パスだけ、今の作業場所（リンクは展開しない）を前に付けて絶対パスにする
  if [ -n "${LANES_TEST_SOCKET_ROOT+x}" ]; then
    case "$LANES_TEST_SOCKET_ROOT" in
      ''|/*) _lt_sock="$LANES_TEST_SOCKET_ROOT" ;;
      *)     _lt_sock="$(pwd)/$LANES_TEST_SOCKET_ROOT" ;;
    esac
  elif [ "$_lt_has_base" = 1 ]; then
    _lt_sock="$_lt_base_real"
  else
    _lt_sock="$_lt_work"
  fi
  trap 'rm -rf -- "$_lt_work" 2>/dev/null || true; exit 130' INT
  trap 'rm -rf -- "$_lt_work" 2>/dev/null || true; exit 143' TERM HUP
  _lt_rc=0
  lanes_test_exec_isolated --reexec "$_lt_work/h" "$_lt_work/t" "$_lt_work/g" "$_lt_sock" "$_lt_tools" "$_lt_script" "$@" || _lt_rc=$?
  trap - INT TERM HUP
  # 後片付け: 成功（終了コード 0）なら作業フォルダを丸ごと消す（直接実行の後に一時領域へ何も残さない）。
  # 失敗（0 以外。77 を含む）のときと、呼び出し元が LANES_TEST_KEEP_TMP=1 を付けたとき（親のテストが、成功で終わった子のテストの
  # 調査ログを後から読むとき）は、隔離が作った一時 HOME と偽 gh だけを消し、テストが一時領域に残したもの（調査ログなど）は残す
  # （一時領域と作業フォルダは空なら消す）。この値は後片付けにだけ効き、起動し直しは省かない。子へも引き継がない
  if [ "$_lt_rc" = 0 ] && [ "${LANES_TEST_KEEP_TMP:-}" != 1 ]; then
    rm -rf -- "$_lt_work" 2>/dev/null || true
  else
    rm -rf -- "$_lt_work/h" "$_lt_work/g" 2>/dev/null || true
    rmdir "$_lt_work/t" 2>/dev/null || true
    rmdir "$_lt_work" 2>/dev/null || true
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
