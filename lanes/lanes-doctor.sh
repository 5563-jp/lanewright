#!/bin/zsh -f
# 起動前点検（doctor = 健康診断）。今の構成（LANES_TOOLS）で使う道具がそろっているかを確かめる。
# 使い方: lanes-doctor.sh [--quiet] [<worktree>]
#   --quiet     問題が無ければ何も出さない（run-impl.sh / run-review.sh が起動前に使う）。問題があれば同じ一覧を出す
#   <worktree>  （任意）レーンを走らせる作業ツリー。渡すと、ランチャが書く logs/ が git に無視されているかも見る
#               （無視されていなければ注意だけ。未追跡の logs/ が残り、誤って commit される原因になる）。
#               ログイン状態の解析に使う python3 も、その作業ツリーの外のものにする（ランチャと同じ決め方）
#   入口・ランチャからの起動前点検では、ランチャが固定した python3 が LANES_PY_FIXED で渡る。渡されたら選び直さず、
#   作業ツリーの外の実行ファイルであることだけ確かめる（作業ツリーの中なら NG）。単独で回したときだけ PATH から選ぶ
# 見るもの:
#   - 構成: LANES_TOOLS が正しいか（lanes-roles.sh と同じ判定）
#   - 必須の道具: python3 / git / zsh。任意: gh（GitHub の CLI。無ければ注意だけ）と、detach-run.sh が切り離しに使う python3
#     （detach-run.sh と同じ 2 つの決まった場所だけを見る。無ければ注意だけ）
#   - 構成に入っている CLI ごとに「入っているか」「サブスクでログインしているか（API キーでのログインは不可）」
#       Claude: claude auth status が claude.ai のサブスク
#       Codex : codex login status が ChatGPT でのログイン
#       Gemini: agy にはログイン確認のサブコマンドが無いので、ログイン情報の置き場所（~/.gemini/antigravity-cli）の有無
#               （確認は弱いので、通っても注意を出す）。あわせて端末サンドボックス（/usr/bin/sandbox-exec）を有効にできるか
#   - ANTHROPIC_API_KEY / OPENAI_API_KEY / GEMINI_API_KEY 等が設定されていても、ランチャは起動時に外す（表示だけ。失敗にはしない）
# 設定値の誤り（lanes.env が見つけたもの）も NG の 1 行として並べる（誤った値は既定に戻して残りを点検する）。
# 足りないものは全部並べてから exit 2。全部そろえば exit 0。ログイン状態の本文（鍵の断片が混ざりうる）は表示しない。
set -euo pipefail
LANES_DIR="${0:A:h}"
usage="使い方: lanes-doctor.sh [--quiet] [<worktree>]"
quiet=0
worktree=""
while (( $# )); do
  case "$1" in
    --quiet) quiet=1; shift ;;
    -h|--help) print -r -- "$usage"; exit 0 ;;
    -*) print -ru2 -- "ERROR: 不明なオプション: $1 / $usage"; exit 2 ;;
    *)
      [[ -z "$worktree" ]] || { print -u2 -- "ERROR: 作業ツリーは 1 つだけ渡す / $usage"; exit 2; }
      worktree="$1"; shift ;;
  esac
done

typeset -a ok_lines ng_lines note_lines
ok()   { ok_lines+=("ok   $*"); }
ng()   { ng_lines+=("NG   $*"); }
note() { note_lines+=("注意 $*"); }

# API キーの有無は _common.sh が外す前に記録する（値は見ない・出さない）
typeset -a keys_set
for k in ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN OPENAI_API_KEY GEMINI_API_KEY GOOGLE_API_KEY GOOGLE_APPLICATION_CREDENTIALS AGY_ADC_AUTH; do
  [[ -n "${(P)k:-}" ]] && keys_set+=("$k")
done

# ---- 必須・任意の道具 ----
have_python=0
for t in python3 git zsh; do
  if command -v "$t" >/dev/null 2>&1; then
    ok "$t"
    [[ "$t" == python3 ]] && have_python=1
  else
    ng "$t が PATH に無い（必須。入れてから再実行する）"
  fi
done
if command -v gh >/dev/null 2>&1; then ok "gh（任意）"; else note "gh（GitHub の CLI）が無い。PR の作成・確認を手でやるなら無くてよい"; fi
# detach-run.sh（呼び出し元から切り離して起動する入口。--tmux も）が切り離しに使う python3。detach-run.sh と同じ 2 つの場所を、
# 同じ順で見る（PATH からは探さない。動かさない）。detach-run.sh を使わない起動には要らないので、無くても注意だけにする
detach_py=""
for detach_py_candidate in /Library/Developer/CommandLineTools/usr/bin/python3 /usr/bin/python3; do
  if [[ -f "$detach_py_candidate" && -x "$detach_py_candidate" ]]; then detach_py="$detach_py_candidate"; break; fi
done
if [[ -n "$detach_py" ]]; then
  ok "detach-run.sh の python3: $detach_py"
else
  note "detach-run.sh が切り離しに使う python3 が、決まった場所（/Library/Developer/CommandLineTools/usr/bin/python3・/usr/bin/python3）に無い。detach-run.sh（--tmux も）は exit 2 で起動しない（ランチャを直に起動するなら要らない。Mac は xcode-select --install、Linux は OS の python3 を入れる）"
fi

# ---- 設定と構成 ----
# 設定値の誤りがあってもここで止めず、NG の 1 行として並べ、ほかの不足も全部並べてから exit 2 にする。
# 誤った値は lanes.env が既定に戻すので、残りの点検は既定値で続ける。export しない変数で頼む（lanes.env「設定の誤りの扱い」）。
# python3 が使えれば _common.sh をここで 1 回だけ読み、LANES_STRIP_ENV_FILE の結果も表示と CLI 起動可否の両方に使う
py_ng_msg=""
can_source_common=0
if (( have_python )); then
  if [[ -n "${LANES_PY_FIXED:-}" ]]; then
    if [[ "$LANES_PY_FIXED" == /* && -f "$LANES_PY_FIXED" && -x "$LANES_PY_FIXED" ]] \
       && { [[ -z "$worktree" ]] || [[ "${LANES_PY_FIXED:h:A}/" != "${worktree:A}/"* && "${LANES_PY_FIXED:A}/" != "${worktree:A}/"* ]]; }; then
      can_source_common=1
    else
      py_ng_msg="python3: 作業ツリーの外の python3 を決められない（渡された python3 が作業ツリーの中にある・実行できない。PATH の、作業ツリーの外の絶対パスのフォルダに python3 を置く）${worktree:+: $worktree}"
      have_python=0
      unset LANES_PY_FIXED
    fi
  else
    for _doc_d in "${path[@]}"; do
      if [[ "$_doc_d" == /* && -f "$_doc_d/python3" && -x "$_doc_d/python3" ]]; then
        can_source_common=1
        break
      fi
    done
    unset _doc_d
    if (( ! can_source_common )); then
      py_ng_msg="python3: PATH の絶対パスのフォルダに python3 が無い"
      have_python=0
    fi
  fi
fi

strip_ok=1
if (( can_source_common )); then
  typeset +x LANES_DEFER_CONFIG_ERROR=1
  source "$LANES_DIR/_common.sh"
  # 点検の途中で止まっても .done 等を書かない（_common.sh の終了処理はランチャ用）
  unfunction TRAPEXIT TRAPZERR 2>/dev/null || true
  # 作業ツリーを渡されたら、ログイン状態の解析に使う python3 をその外のものに決める（一覧が読めなかったときは子を起動しない）
  if [[ -z "${LANES_STRIP_ENV_ERROR:-}" && -n "$worktree" ]]; then
    _doc_prev_py="$LANES_PY"
    if ! lanes_python_pin "$worktree"; then
      py_ng_msg="python3: 作業ツリーの外の python3 を決められない（${LANES_PY_GIVEN:+渡された python3 が作業ツリーの中にある・実行できない。}PATH の、作業ツリーの外の絶対パスのフォルダに python3 を置く）: $worktree"
      have_python=0
    elif [[ -n "$_doc_prev_py" && -n "${_lanes_strip_file_orig:-}" && ( "${_doc_prev_py:h:A}/" == "${worktree:A}/"* || "${_doc_prev_py:A}/" == "${worktree:A}/"* ) ]]; then
      LANES_STRIP_ENV_FILE="$_lanes_strip_file_orig"
      lanes_strip_env_load 1
    fi
    unset _doc_prev_py
  fi
else
  typeset +x LANES_DEFER_CONFIG_ERROR=1
  source "$LANES_DIR/lanes.env"
  if [[ -n "${LANES_STRIP_ENV_FILE:-}" ]]; then
    strip_ok=0
    if [[ "$LANES_STRIP_ENV_FILE" != /* ]]; then
      LANES_STRIP_ENV_ERROR="LANES_STRIP_ENV_FILE は絶対パスで指定する: ${LANES_STRIP_ENV_FILE//$'\n'/ }"
    else
      LANES_STRIP_ENV_ERROR="LANES_STRIP_ENV_FILE を読めない（使える python3 が無い）: ${LANES_STRIP_ENV_FILE//$'\n'/ }"
    fi
    [[ -n "${LANES_CONFIG_ERROR:-}" ]] || LANES_CONFIG_ERROR="$LANES_STRIP_ENV_ERROR"
    LANES_STRIP_ENV_FILE=""
  fi
fi

strip_ok_line=""
strip_extra_ng=""
if [[ -n "${LANES_STRIP_ENV_ERROR:-}" ]]; then
  strip_ok=0
  [[ "${LANES_CONFIG_ERROR:-}" == "$LANES_STRIP_ENV_ERROR" ]] || strip_extra_ng="$LANES_STRIP_ENV_ERROR"
elif (( can_source_common )) && [[ -n "${LANES_STRIP_ENV_FILE:-}" ]]; then
  strip_path="${LANES_STRIP_ENV_FILE//$'\n'/ }"
  if (( ${#LANES_STRIP_ENV_IGNORED} > 0 )); then
    strip_ok_line="外す名前の一覧: ${strip_path}（${#LANES_STRIP_ENV_EXTRA} 件。無視した行 ${#LANES_STRIP_ENV_IGNORED} 件: 行番号 ${(j:, :)LANES_STRIP_ENV_IGNORED}）"
  else
    strip_ok_line="外す名前の一覧: ${strip_path}（${#LANES_STRIP_ENV_EXTRA} 件）"
  fi
fi
[[ -z "${LANES_CONFIG_ERROR:-}" ]] || ng "設定の誤り: $LANES_CONFIG_ERROR（誤った値は既定に戻して残りを点検した。直してから再実行する）"
[[ -z "$strip_extra_ng" ]] || ng "設定の誤り: $strip_extra_ng（誤った値は既定に戻して残りを点検した。直してから再実行する）"
if [[ -f "$LANES_CONF" ]]; then ok "設定ファイル: $LANES_CONF"; else note "設定ファイルが無い（既定値で動く）: $LANES_CONF"; fi
[[ -z "$strip_ok_line" ]] || ok "$strip_ok_line"
# 生成物の追加（LANES_GENERATED_EXTRA_DIRS）の書き方。確かめは _common.sh の 1 か所。設定が無ければ何も出さない。
# _common.sh を読めない（python3 が無いなど）ときも出さない（その原因の NG が並ぶ）
if (( can_source_common )); then
  gen_rc=0
  gen_out="$(lanes_generated_load 2>&1 && print -r -- "${LANES_GENERATED_EXTRA[*]}")" || gen_rc=$?
  if (( gen_rc == 2 )); then
    ng "生成物の追加（LANES_GENERATED_EXTRA_DIRS）の誤り: ${gen_out#ERROR: }（chk-run.sh と cleanup-after-merge.sh が exit 2 で止まる）"
  elif (( gen_rc == 0 )) && [[ -n "$gen_out" ]]; then
    ok "生成物の追加（LANES_GENERATED_EXTRA_DIRS）: $gen_out"
  fi
fi
# 司令塔（LANES_COMMANDER）は運用の印。ランチャや判定の動きは変えず、監視の回し方の案内だけを変える
case "$LANES_COMMANDER" in
  grok) ok "司令塔: grok（外の Bot。5 分ごとのルーティンで lanes-monitor.sh を回すか、lanes-watch.sh を detach-run.sh で 1 本だけ常駐させる。docs/commander-grok.md）" ;;
  claude) ok "司令塔: claude（Claude デスクトップの Code タブ。lanes-watch.sh --until-wake をバックグラウンドで回し、WAKE: で起きて次工程をつなぐ。docs/commander-claude.md）" ;;
  *) note "司令塔の値が grok / claude のどちらでもない: LANES_COMMANDER=\"$LANES_COMMANDER\"（動きは変わらないが、監視の回し方の案内が出ない。docs/config.md）" ;;
esac
source "$LANES_DIR/lanes-roles.sh"
roles_ok=1
if lanes_roles_resolve; then
  ok "構成: $LANES_PROFILE（LANES_TOOLS=\"$LANES_TOOLS_NORMALIZED\" / 実装 $LANES_ROLE_IMPL / レビュー $LANES_ROLE_REVIEW）"
  (( LANES_REVIEW_INDEPENDENT )) || note "レビューが実装と同じ系統の道具（Claude）なので独立性が弱い（lanes-roles.sh --print で詳しく）"
else
  roles_ok=0
  ng "$LANES_ROLES_ERROR"
fi

# ---- CLI ごとの点検 ----
if (( roles_ok )); then
  [[ -z "$py_ng_msg" ]] || ng "$py_ng_msg"
  # <tool> <変数名> <コマンド名> <ログインのやり直し方>
  check_cli() {
    local tool="$1" var="$2" name="$3" howto="$4" bin st
    bin="${(P)var:-}"
    # -x はフォルダでも真になるので、ふつうのファイルであることも確かめる
    if [[ -z "$bin" || ! -f "$bin" || ! -x "$bin" ]]; then
      bin="$(command -v "$name" 2>/dev/null || true)"
    fi
    if [[ -z "$bin" ]]; then
      ng "$tool: $name が見つからない（$var にも PATH にも無い）。入れるか $var にパスを書く"
      return 0
    fi
    typeset -g "$var"="$bin"
    if (( ! strip_ok )); then
      note "$tool: $bin あり（外す名前の一覧を読めないのでログイン確認は省略）"
      return 0
    fi
    if (( ! have_python )); then
      ng "$tool: python3 が無いのでログインを確かめられない"
      return 0
    fi
    st="$(lanes_${tool}_auth_state 2>/dev/null)" || st=unknown
    case "$st" in
      subscription)
        if [[ "$tool" == gemini ]]; then
          ok "$tool: $bin（ログイン情報の置き場所あり）"
          note "gemini: ログインの確認は弱い（~/.gemini/antigravity-cli の有無だけを見ている。ログアウト後もフォルダが残っていれば通る）。起動に失敗したら agy を対話で起動してログインし直す"
        else
          ok "$tool: $bin（サブスクでログイン済み）"
        fi ;;
      apikey) ng "$tool: API キーでログインしている（サブスクのログインだけ使える）。$howto" ;;
      none) ng "$tool: ログインしていない。$howto" ;;
      *) ng "$tool: ログイン状態を確かめられない（本文は表示しない）。$howto" ;;
    esac
  }
  for tool in ${(s: :)LANES_TOOLS_NORMALIZED}; do
    case "$tool" in
      claude) check_cli claude CLAUDE_BIN claude "claude を対話で起動して /login で claude.ai のサブスクにログインする" ;;
      codex)  check_cli codex CODEX_BIN codex "codex login で ChatGPT にログインする（--with-api-key は使わない）" ;;
      gemini)
        check_cli gemini GEMINI_BIN agy "agy を対話で起動してサブスクのアカウントにログインする"
        # run-gemini.sh は Mac の端末サンドボックス（sandbox-exec。書き込みなどを制限して動かす仕組み）を必須にしている。
        # 同じ確かめ（macOS か・あるか・実際に有効にできるか）をここでもして、起動の前に気づけるようにする
        sandbox_bin=/usr/bin/sandbox-exec
        if (( ! strip_ok )); then
          [[ -f "$sandbox_bin" && -x "$sandbox_bin" ]] || ng "gemini: 端末サンドボックス（$sandbox_bin）が無い。run-gemini.sh は macOS の sandbox-exec が無いと起動しない"
        elif [[ "$(uname -s)" != Darwin || ! -f "$sandbox_bin" || ! -x "$sandbox_bin" ]]; then
          ng "gemini: 端末サンドボックス（$sandbox_bin）が無い。run-gemini.sh は macOS の sandbox-exec が無いと起動しない"
        elif ! "$sandbox_bin" -p '(version 1)(allow default)(deny file-write*)' /usr/bin/true 2>/dev/null; then
          ng "gemini: 端末サンドボックス（$sandbox_bin）を有効にできない。run-gemini.sh も起動しない"
        else
          ok "gemini: 端末サンドボックス（$sandbox_bin）を有効にできる"
        fi ;;
    esac
  done
  # 環境変数の effort が、設定ファイル（無ければ既定）と違う値で勝っているときは知らせる（ランチャも起動時に同じ注意を 1 行出す）
  if (( strip_ok && ${+functions[lanes_effort_override_note]} )); then
    for tool in ${(s: :)LANES_TOOLS_NORMALIZED}; do
      effort_note="$(lanes_effort_override_note "${(U)tool}_EFFORT" 2>&1)" || effort_note=""
      [[ -z "$effort_note" ]] || note "${effort_note#注意: }"
    done
  fi
fi

# ---- 作業ツリー（任意）: ランチャが書く logs/ が git に無視されているか ----
if [[ -n "$worktree" ]]; then
  if [[ ! -d "$worktree" ]] || { (( ! strip_ok )) && [[ ! -e "$worktree/.git" ]]; } || { (( strip_ok )) && ! git -C "$worktree" rev-parse --is-inside-work-tree >/dev/null 2>&1; }; then
    ng "作業ツリーが git の作業ツリーではない: $worktree"
  elif (( strip_ok )); then
    if git -C "$worktree" check-ignore -q --no-index logs/lanes-doctor.probe 2>/dev/null; then
      ok "作業ツリーの logs/ は git に無視されている: $worktree"
    else
      note "作業ツリーの logs/ が git に無視されていない: $worktree。ランチャの記録（logs/）が未追跡で残るので、対象リポジトリの .gitignore に logs/ を足して commit する"
    fi
  fi
fi

if (( ${#keys_set} )); then
  note "API キー系の環境変数が設定されている: ${(j:, :)keys_set}。ランチャは起動時にこれらを外してサブスクのログインで動かす（値は表示しない）"
fi

failed=${#ng_lines}
if (( quiet && ! failed )); then exit 0; fi
print -r -- "== lanes-doctor（起動前点検）"
(( ${#ok_lines} )) && print -rl -- "${ok_lines[@]}"
(( failed )) && print -rl -- "${ng_lines[@]}"
(( ${#note_lines} )) && print -rl -- "${note_lines[@]}"
if (( failed )); then
  print -r -- "結果: 足りないもの ${failed} 件 → 起動しない（上の NG を直してから再実行）"
  exit 2
fi
print -r -- "結果: そろっている"
exit 0
