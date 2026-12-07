# _common.sh と lanes-doctor.sh の両方から source する API キー・追加一覧（LANES_STRIP_ENV_FILE）の無害化と lanes.env の読み込み。
# LANES_DIR が空・未設定ならこのファイルの置き場所を使い、設定されていればその値を使う。python3 を一切使わず zsh 組み込みだけで処理する。
if [ -z "${ZSH_VERSION:-}" ]; then
  printf '%s\n' 'ERROR: _strip-env.zsh は zsh から source すること' >&2
  return 2 2>/dev/null || exit 2
fi
[[ -n "${LANES_DIR:-}" ]] || typeset -g +x LANES_DIR="${${(%):-%x}:A:h}"

# lanes.env が LANES_DEFER_CONFIG_ERROR を消す前に、ランチャ・doctor からの保留指定（export されていない 1）と
# chk-run.sh からの一覧読み取り省略（export されていない LANES_STRIP_ENV_SKIP=1）を控える
typeset -g +x _lanes_strip_defer=0
[[ "${LANES_DEFER_CONFIG_ERROR:-}" == 1 && "${(t)LANES_DEFER_CONFIG_ERROR}" != *export* ]] && _lanes_strip_defer=1
_lanes_strip_skip=0
[[ "${LANES_STRIP_ENV_SKIP:-}" == 1 && "${(t)LANES_STRIP_ENV_SKIP}" != *export* ]] && _lanes_strip_skip=1
unset LANES_STRIP_ENV_SKIP

# ---- API キーと入口引き継ぎ名（LANES_STRIP_ENV_PINNED）の先行無害化（lanes.env を読む前）----
# サブスク限定ルール: API キー経由で起動させない（従量課金の API キーではなく、各 CLI のサブスクのログインで動かす）。
# 固定の 15 個（Claude の認証経路を API キー / 第三者基盤へ逸らす env と、接続先の ANTHROPIC_BASE_URL・OPENAI_BASE_URL を含む）と、
# レビューの入口（run-review.sh）が外して引き継いだ名前（LANES_STRIP_ENV_PINNED）は、lanes.env（lanes.conf）を読む前にここで外す。
# 外す前の値（export されていたものだけ）は、export しない連想配列 LANES_SAVED_AUTH_ENV に控える。
# LANES_STRIP_ENV_FILE で足す名前も、lanes.env 読込直後の lanes_strip_env_load で同じ集合に足す（名前を足すだけで、減らす道は作らない）。
unset LANES_AUTH_ENV_NAMES LANES_SAVED_AUTH_ENV _lanes_conf_keys _lanes_strip_ro _lanes_pre_unset
typeset -ga +x LANES_AUTH_ENV_NAMES=(OPENAI_API_KEY ANTHROPIC_API_KEY GEMINI_API_KEY GOOGLE_API_KEY RESEND_API_KEY XAI_API_KEY GROK_API_KEY
  ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY ANTHROPIC_PROFILE
  ANTHROPIC_BASE_URL OPENAI_BASE_URL)
typeset -gA LANES_SAVED_AUTH_ENV=() _lanes_conf_keys=()
if [[ -f "$LANES_DIR/lanes.env" ]]; then
  for _lanes_l in "${(@f)$(<"$LANES_DIR/lanes.env")}"; do
    [[ "$_lanes_l" == *=* ]] || continue
    _lanes_k="${_lanes_l%%=*}"
    [[ "$_lanes_k" == [ABCDEFGHIJKLMNOPQRSTUVWXYZ_]* && "$_lanes_k" != *[^ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]* ]] || continue
    [[ "$_lanes_l" == *"\${${_lanes_k}:"* || "$_lanes_l" == *"\${${_lanes_k}-"* ]] || continue
    _lanes_conf_keys[$_lanes_k]=1
  done
  for _lanes_k in "${LANES_AUTH_ENV_NAMES[@]}"; do
    (( ! ${+_lanes_conf_keys[$_lanes_k]} )) || unset "_lanes_conf_keys[$_lanes_k]"
  done
  unset _lanes_l _lanes_k
fi
# 追加で外してよい環境変数名か（0 = 可 / 1 = 形が違うか、守る名前・lanes.env の設定キー）
_lanes_strip_name_ok() {
  local _lanes_name="${1:-}"
  [[ -n "$_lanes_name" && "$_lanes_name" == [ABCDEFGHIJKLMNOPQRSTUVWXYZ_]* && "$_lanes_name" != *[^ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]* ]] || return 1
  case "$_lanes_name" in
    PATH|HOME|USER|LOGNAME|SHELL|TMPDIR|TERM|LANG|PWD|LC_*|LANES_*) return 1 ;;
  esac
  (( ! ${+_lanes_conf_keys[$_lanes_name]} ))
}
if [[ -n "${LANES_STRIP_ENV_PINNED:-}" && "${(t)LANES_STRIP_ENV_PINNED}" == scalar* ]]; then
  for _lanes_k in ${(s: :)${LANES_STRIP_ENV_PINNED//[$'\t\r\n']/ }}; do
    [[ -z "$_lanes_k" ]] && continue
    _lanes_strip_name_ok "$_lanes_k" || continue
    (( ${LANES_AUTH_ENV_NAMES[(Ie)$_lanes_k]} )) || LANES_AUTH_ENV_NAMES+=("$_lanes_k")
  done
  unset _lanes_k
fi
unset LANES_STRIP_ENV_PINNED
typeset -ga +x _lanes_strip_ro=() _lanes_pre_unset=()
for _lanes_k in "${LANES_AUTH_ENV_NAMES[@]}"; do
  if [[ "${parameters[$_lanes_k]-}" == *readonly* ]]; then
    typeset -g +x -- "$_lanes_k"
    _lanes_strip_ro+=("$_lanes_k")
  else
    [[ "${parameters[$_lanes_k]-}" == *export* ]] && LANES_SAVED_AUTH_ENV[$_lanes_k]="${(P)_lanes_k}"
    _lanes_pre_unset+=("$_lanes_k")
  fi
done
(( ! ${#_lanes_pre_unset} )) || unset "${_lanes_pre_unset[@]}"
unset _lanes_k _lanes_pre_unset

# lanes.env は関数の外（トップレベル）で source する（無名関数で囲むと LANES_CONF 内の readonly / typeset が関数ローカルになって消える）。
# また、|| 連鎖の途中で return すると zsh の noerrexit が外側の source 復帰時まで残って set -e を素通りさせるため、if/else の通常文の位置で return する
if [[ "${zsh_eval_context:-}" == *file* ]]; then
  if source "$LANES_DIR/lanes.env"; then
    unset LANES_STRIP_ENV_PINNED
  else
    () { unset LANES_STRIP_ENV_PINNED _lanes_strip_defer _lanes_strip_skip _lanes_strip_ro; return "$1" } "$?"
    return $?
  fi
else
  if source "$LANES_DIR/lanes.env"; then
    unset LANES_STRIP_ENV_PINNED
  else
    exit $?
  fi
fi

# ---- 追加一覧（LANES_STRIP_ENV_FILE）の読み取りと無害化（zsh 組み込みだけで 1 回だけ読む）----
# zsh/system の sysopen（-r -o nonblock）で待たずに開き、zsh/stat の zstat -f <fd> で普通のファイルかつ上限 64 KiB 以下と確かめてから
# sysread で読む（リンクは辿る・FIFO やフォルダでは待たずに失敗・途中で 64 KiB を超えても失敗）。外部の stat を隠さないよう zstat だけを読み込む
_lanes_strip_read_file() {   # <path> → 0（_lanes_strip_buf に中身）/ 1 = 読めない・普通のファイルでない・64 KiB 超過
  setopt localoptions extendedglob nomultibyte
  local _lanes_f="$1" _lanes_fd="" _lanes_chunk="" _lanes_raw=""
  local -i _lanes_rc=0 _lanes_nread=0 _lanes_total=0 _lanes_max=65536
  local -A _lanes_st=()
  [[ -n "$_lanes_f" && "$_lanes_f" != *$'\0'* ]] || return 1
  zmodload zsh/system 2>/dev/null && zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  sysopen -r -o nonblock -u _lanes_fd -- "$_lanes_f" 2>/dev/null || return 1
  {
    zstat -s -H _lanes_st -f "$_lanes_fd" 2>/dev/null || return 1
    [[ "${_lanes_st[mode]-}" == -* ]] && (( ${_lanes_st[size]:-0} >= 0 && ${_lanes_st[size]:-0} <= _lanes_max )) || return 1
    while true; do
      _lanes_rc=0; _lanes_nread=0
      sysread -i "$_lanes_fd" -s $(( _lanes_max + 1 - _lanes_total )) -c _lanes_nread _lanes_chunk 2>/dev/null || _lanes_rc=$?
      if (( _lanes_rc == 0 )); then
        (( _lanes_nread > 0 )) || return 1
        _lanes_total=$(( _lanes_total + _lanes_nread ))
        (( _lanes_total <= _lanes_max )) || return 1
        _lanes_raw+="$_lanes_chunk"
      elif (( _lanes_rc == 5 )); then
        _lanes_strip_buf="$_lanes_raw"
        return 0
      else
        return 1
      fi
    done
  } always {
    exec {_lanes_fd}<&-
  }
}

lanes_strip_env_load() {   # <保留するなら 1> → 0 = 成功または保留 / 2 = 設定の誤りで停止
  setopt localoptions extendedglob nomultibyte
  local _lanes_defer="${1:-0}" _lanes_strip_buf="" _lanes_line _lanes_f="" _lanes_k
  local -i _lanes_n=0
  local -a _lanes_lines _lanes_unset_names=() _lanes_ro_names=()
  (( ! ${+_lanes_strip_ro} )) || _lanes_ro_names=("${_lanes_strip_ro[@]}")
  unset LANES_STRIP_ENV_EXTRA LANES_STRIP_ENV_IGNORED LANES_STRIP_ENV_ERROR
  typeset -ga +x LANES_STRIP_ENV_EXTRA=() LANES_STRIP_ENV_IGNORED=()
  typeset -g +x LANES_STRIP_ENV_ERROR=""
  if [[ -n "${parameters[LANES_STRIP_ENV_FILE]-}" && "${(t)LANES_STRIP_ENV_FILE}" != scalar* ]]; then
    LANES_STRIP_ENV_ERROR="LANES_STRIP_ENV_FILE は絶対パスの文字列で指定する（配列は不可）"
  else
    _lanes_f="${LANES_STRIP_ENV_FILE:-}"
    if [[ -n "$_lanes_f" ]]; then
      if [[ "$_lanes_f" != /* ]]; then
        LANES_STRIP_ENV_ERROR="LANES_STRIP_ENV_FILE は絶対パスで指定する: ${${_lanes_f//$'\n'/ }//$'\0'/?}"
      elif _lanes_strip_read_file "$_lanes_f"; then
        if [[ -n "$_lanes_strip_buf" ]]; then
          [[ "$_lanes_strip_buf" == *$'\n' ]] && _lanes_strip_buf="${_lanes_strip_buf%$'\n'}"
          _lanes_lines=("${(@ps:\n:)_lanes_strip_buf}")
          for _lanes_line in "${_lanes_lines[@]}"; do
            _lanes_n=$(( _lanes_n + 1 ))
            _lanes_line="${_lanes_line%%\#*}"
            _lanes_line="${_lanes_line##[$' \t\r']##}"
            _lanes_line="${_lanes_line%%[$' \t\r']##}"
            [[ -z "$_lanes_line" ]] && continue
            if ! _lanes_strip_name_ok "$_lanes_line"; then
              LANES_STRIP_ENV_IGNORED+=("$_lanes_n")
              continue
            fi
            (( ${LANES_STRIP_ENV_EXTRA[(Ie)$_lanes_line]} )) || LANES_STRIP_ENV_EXTRA+=("$_lanes_line")
            (( ${LANES_AUTH_ENV_NAMES[(Ie)$_lanes_line]} )) || LANES_AUTH_ENV_NAMES+=("$_lanes_line")
          done
        fi
      else
        LANES_STRIP_ENV_ERROR="LANES_STRIP_ENV_FILE を読めない（ファイルが無い・普通のファイルでない・大きすぎる・権限がない）: ${${_lanes_f//$'\n'/ }//$'\0'/?}"
      fi
    fi
  fi
  for _lanes_k in "${LANES_AUTH_ENV_NAMES[@]}"; do
    if [[ "${parameters[$_lanes_k]-}" == *readonly* ]]; then
      typeset -g +x -- "$_lanes_k"
      (( ${_lanes_ro_names[(Ie)$_lanes_k]} )) || _lanes_ro_names+=("$_lanes_k")
    else
      if [[ "${parameters[$_lanes_k]-}" == *export* ]] && (( ! ${+LANES_SAVED_AUTH_ENV[$_lanes_k]} )); then
        LANES_SAVED_AUTH_ENV[$_lanes_k]="${(P)_lanes_k}"
      fi
      _lanes_unset_names+=("$_lanes_k")
    fi
  done
  (( ! ${#_lanes_unset_names} )) || unset "${_lanes_unset_names[@]}"
  if (( ${#_lanes_ro_names} )) && [[ -z "$LANES_STRIP_ENV_ERROR" ]]; then
    LANES_STRIP_ENV_ERROR="外す対象の変数が読み取り専用（readonly）のため外せない: ${(j:, :)_lanes_ro_names}"
  fi
  if [[ -n "$LANES_STRIP_ENV_ERROR" ]]; then
    if (( _lanes_defer )); then
      [[ -n "${LANES_CONFIG_ERROR:-}" ]] || typeset -g LANES_CONFIG_ERROR="$LANES_STRIP_ENV_ERROR"
      return 0
    fi
    print -ru2 -- "ERROR: $LANES_STRIP_ENV_ERROR"
    return 2
  fi
  return 0
}

# 外す前の環境に戻す（今のシェルで export する。exec の直前か、$(...) / ( ) の子シェルの中だけで使う。CLI の子には使わない）
lanes_restore_caller_auth_env() {
  local _lanes_k
  for _lanes_k in "${(@k)LANES_SAVED_AUTH_ENV}"; do export "$_lanes_k=${LANES_SAVED_AUTH_ENV[$_lanes_k]}"; done
}
# 外す前の環境に戻してコマンドを実行する（同じく子シェルの中で使う）
lanes_with_caller_auth_env() { lanes_restore_caller_auth_env; "$@"; }

unset LANES_STRIP_ENV_EXTRA LANES_STRIP_ENV_IGNORED LANES_STRIP_ENV_ERROR
typeset -ga +x LANES_STRIP_ENV_EXTRA=() LANES_STRIP_ENV_IGNORED=()
typeset -g +x LANES_STRIP_ENV_ERROR=""
if (( ! _lanes_strip_skip )); then
  if ! lanes_strip_env_load "$_lanes_strip_defer"; then
    unset _lanes_strip_defer _lanes_strip_skip _lanes_strip_ro
    if [[ "${zsh_eval_context:-}" == *file* ]]; then return 2; else exit 2; fi
  fi
fi
unset _lanes_strip_defer _lanes_strip_skip _lanes_strip_ro
