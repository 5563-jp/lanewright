# zsh から source する共通処理（bash では使わない）。LANES_DIR が空・未設定ならこのファイルの置き場所を使い、設定されていればその値を使う（ランチャは set -euo pipefail 済みで読む）。
# 役割: 設定読み込み / 構成（使える道具）の点検 / サブスク確認 / API キー無害化 / ログ回転 / git 要約
# zsh 固有の構文や設定を読み込む前に、別のシェルからの読み込みを止める。
if [ -z "${ZSH_VERSION:-}" ]; then
  printf '%s\n' 'ERROR: _common.sh は zsh から source すること' >&2
  return 2 2>/dev/null || exit 2
fi
[[ -n "${LANES_DIR:-}" ]] || typeset -g +x LANES_DIR="${${(%):-%x}:A:h}"
# API キー・引き継ぎ名（LANES_STRIP_ENV_PINNED）の先行除外、lanes.env の読み込み、追加一覧（LANES_STRIP_ENV_FILE）の 1 回読み取りと除外は
# lanes/_strip-env.zsh に集約する（python3 が使えない lanes-doctor.sh も同じ処理を通す）。関数の外で source し、失敗は if/else でそのまま返す
if [[ "${zsh_eval_context:-}" == *file* ]]; then
  if source "$LANES_DIR/_strip-env.zsh"; then :; else return $?; fi
else
  if source "$LANES_DIR/_strip-env.zsh"; then :; else exit $?; fi
fi

# 値（パスや渡された引数）に含まれる \ を特殊文字として読まないよう、print -r で出す
lanes_die() { print -ru2 -- "ERROR: $*"; lanes_record_early_failure "$*"; exit 2; }

# ---- 生成物（確認コマンドの型の生成・ビルド・テストが作る出力）の定義 ----
# chk-run.sh（成功の記録の指紋）と cleanup-after-merge.sh（マージ後の後片付け）が同じ定義を使う。直すのはここ 1 か所だけ。
# 対象は git が無視しているもの（追跡しているもの・無視されていない未追跡のものは、ここに当たっても入力のまま）のうち:
#   LANES_GENERATED_DIRS     … 作業ツリー直下から見たこのフォルダの中（どの深さのファイルも）。/ を含むものは作業ツリー直下からのパス
#                              （node_modules/.vite なら作業ツリー直下の node_modules の中のそのフォルダだけ。既定では apps/web/node_modules/.vite は外）。
#                              モノレポでパッケージ配下の出力も生成物にするなら、キットの設定ファイル（LANES_CONF）に
#                              LANES_GENERATED_EXTRA_DIRS="packages/*/dist apps/*/node_modules/.vite" のように * を 1 段ずつ使う相対パスを並べる（** は不可）
#   LANES_GENERATED_SUFFIXES … この語尾のファイル（どの深さでも）
#   LANES_GENERATED_FILES    … 作業ツリー直下のこの名前のファイルそのもの（語尾の一致ではない。sub/next-env.d.ts は外）
# node_modules の中は、道具が自分のキャッシュを書くフォルダだけを並べる（パッケージの中身・package.json・.package-lock.json は入力のまま。
# node_modules 全体を生成物にはしない）: .vitest-cache（テストがキャッシュを切っても書く）・.mf（Workers の実行環境のまねをする道具の
# キャッシュ）・.vite（Vite の依存の事前変換）・.cache（いろいろな道具のキャッシュの置き場）。
# .cloudflare（Cloudflare Workers 向けのビルドの出力と型の生成）・.vinext（Next.js 互換の Vite の枠組みのキャッシュ）・next-env.d.ts
# （Next.js 互換の枠組みが型の生成のたびに書き直す）は、Cloudflare Workers + vinext の構成の確認コマンドが毎回書くもの。
# 名前に空白を入れない（chk-run.sh へスペース区切りで渡す）。環境変数からは読まず、子にも渡さない（LANES_CONF に書いた値だけを使う）。
# LANES_GENERATED_EXTRA_DIRS は、ここ（読み込みの時点）では値を取り出すだけにする。確かめて足すのは lanes_generated_load
# （lanes_generated_def が呼ぶ）。読み込みの時点では止めない。誤りで止まるのは、生成物の定義を使う所（chk-run.sh・cleanup-after-merge.sh）と、
# 設定を点検する lanes-doctor.sh（ランチャの起動前点検を含む）。lanes-status.sh などほかの入口は、この設定の誤りでは止まらない
# （読み込みの時点で止めると、ランチャの「設定の誤りは .done に残す」仕組みを素通りさせてしまう）
unset _lanes_gen_extra _lanes_gen_err
typeset -g +x _lanes_gen_extra="" _lanes_gen_err=""
typeset _lanes_gen_rc=0
if [[ "${parameters[LANES_GENERATED_EXTRA_DIRS]-}" == *export* ]]; then
  # 呼び出し元の環境から持ち込まれた値は使わない。設定ファイルを、その値を外した子シェルで読み直す（${…:-既定} の書き方でも効かせない）
  _lanes_gen_extra="$(
    unset LANES_GENERATED_EXTRA_DIRS
    if [[ -f "${LANES_CONF:-}" ]]; then source "$LANES_CONF" >/dev/null 2>&1 || exit 2; fi
    [[ -z "${parameters[LANES_GENERATED_EXTRA_DIRS]-}" || "${(t)LANES_GENERATED_EXTRA_DIRS}" == scalar* ]] || exit 3
    print -r -- "${LANES_GENERATED_EXTRA_DIRS:-}"
  )" || _lanes_gen_rc=$?
  if (( _lanes_gen_rc == 3 )); then
    _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS はスペース区切りの文字列で書く（配列は不可）"
  elif (( _lanes_gen_rc != 0 )); then
    # lanes.env が 1 回読めた設定ファイルを、ここで 2 回目に読んで失敗した（readonly の行など、2 回読むと失敗する書き方）。
    # 環境変数を外せば読み直さないので直る
    _lanes_gen_err="設定ファイルを読み直せない: ${LANES_CONF}（環境変数 LANES_GENERATED_EXTRA_DIRS の値を使わないよう、外して読み直したときに失敗した。readonly の行などは 2 回目の読み込みで失敗する。環境変数 LANES_GENERATED_EXTRA_DIRS を外すと直る）"
  fi
elif [[ -n "${parameters[LANES_GENERATED_EXTRA_DIRS]-}" ]]; then
  if [[ "${(t)LANES_GENERATED_EXTRA_DIRS}" != scalar* ]]; then
    _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS はスペース区切りの文字列で書く（配列は不可）"
  else
    _lanes_gen_extra="$LANES_GENERATED_EXTRA_DIRS"
  fi
fi
unset LANES_GENERATED_DIRS LANES_GENERATED_SUFFIXES LANES_GENERATED_FILES LANES_GENERATED_EXTRA_DIRS LANES_GENERATED_EXTRA _lanes_gen_rc
typeset -ga LANES_GENERATED_DIRS=(dist build out .next .turbo coverage test-results playwright-report .cloudflare .vinext
  node_modules/.vitest-cache node_modules/.mf node_modules/.vite node_modules/.cache)
typeset -ga LANES_GENERATED_SUFFIXES=(.tsbuildinfo)
typeset -ga LANES_GENERATED_FILES=(next-env.d.ts)
# 設定ファイルから読んで確かめた追加の定義（末尾の / を外した形・書いた順）。lanes-doctor.sh の表示用で、判定には使わない
typeset -ga LANES_GENERATED_EXTRA=()
# 設定ファイルの LANES_GENERATED_EXTRA_DIRS を確かめて LANES_GENERATED_DIRS に足す（足すのは 1 回だけ。2 回目からは何もしない）。
# 受け付けるのは作業ツリー直下からの相対パスで、* は 1 段の名前全体だけ（packages/*/dist・apps/*/node_modules/.vite）。
# ** ・部分一致（pkg-* ? [..] \）・絶対パス・空の段・. ・.. ・* だけの指定・先頭が .git か logs・制御文字は誤り。
# 誤りなら何も足さずに ERROR を出して 2 を返す（呼び出し側が止まる）。読めた定義は LANES_GENERATED_EXTRA にも入れる
lanes_generated_load() {
  setopt localoptions noglob
  local item p seg has_lit
  local -a items segs add
  if [[ -z "$_lanes_gen_err" && -n "$_lanes_gen_extra" ]]; then
    if [[ "$_lanes_gen_extra" == *[$'\000'-$'\010'$'\013'$'\014'$'\016'-$'\037'$'\177']* ]]; then
      _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS に制御文字がある"
    fi
    items=("${(@ps: :)${_lanes_gen_extra//[$'\t\r\n']/ }}")
    items=("${(@)items:#}")
    for item in "${items[@]}"; do
      [[ -z "$_lanes_gen_err" ]] || break
      if [[ "$item" == /* || "$item" == *//* ]]; then
        _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS の値が不正: '$item'（作業ツリー直下からの相対パスで書く）"; break
      fi
      p="${item%/}"
      segs=("${(@s:/:)p}")
      if [[ "${segs[1]}" == ".git" || "${segs[1]}" == "logs" ]]; then
        _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS に .git と logs は指定できない: '$item'"; break
      fi
      has_lit=0
      for seg in "${segs[@]}"; do
        if [[ -z "$seg" || "$seg" == "." || "$seg" == ".." ]]; then
          _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS の値が不正: '$item'（. や .. は使えない）"; break 2
        fi
        if [[ "$seg" != "*" ]]; then
          if [[ "$seg" == *[\*\?\[\]\\]* ]]; then
            _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS の値が不正: '$item'（* は 1 段の名前だけに使い、** や部分一致は使えない）"; break 2
          fi
          has_lit=1
        fi
      done
      if (( ! has_lit )); then
        _lanes_gen_err="LANES_GENERATED_EXTRA_DIRS の値が不正: '$item'（* だけの指定はできない）"; break
      fi
      add+=("$p")
    done
    if [[ -z "$_lanes_gen_err" ]]; then
      for p in "${add[@]}"; do (( ${LANES_GENERATED_DIRS[(Ie)$p]} )) || LANES_GENERATED_DIRS+=("$p"); done
      LANES_GENERATED_EXTRA=("${add[@]}")
      _lanes_gen_extra=""
    fi
  fi
  # 誤った値（a\b/dist など）の \ を特殊文字として読まないよう、print -r で出す
  [[ -z "$_lanes_gen_err" ]] || { print -ru2 -- "ERROR: $_lanes_gen_err"; return 2; }
  return 0
}
# 定義を chk-run.sh（bash と Python）へ渡す形で出す。1 行目 = LANES_GENERATED_DIRS、2 行目 = LANES_GENERATED_SUFFIXES、
# 3 行目 = LANES_GENERATED_FILES（どれもスペース区切り）。渡し方もここ 1 か所（chk-run.sh とテストはこれを呼ぶ）。
# 設定ファイルの LANES_GENERATED_EXTRA_DIRS に誤りがあれば、何も出さずに 2 を返す
lanes_generated_def() {
  lanes_generated_load || return 2
  print -r -- "${LANES_GENERATED_DIRS[*]}"
  print -r -- "${LANES_GENERATED_SUFFIXES[*]}"
  print -r -- "${LANES_GENERATED_FILES[*]}"
}

# ---- マージ済みの判定（cleanup-after-merge.sh と after-develop-merge.sh が同じものを使う。直すのはここ 1 か所だけ）----
# --merged-commit の値（マージ結果の commit。40 桁の 16 進）を確かめ、小文字に揃えて REPLY に入れる。違えば exit 2
lanes_merged_commit_arg() {
  [[ "${1:-}" =~ '^[0-9a-fA-F]{40}$' ]] || lanes_die "--merged-commit は 40 桁の 16 進の commit SHA で指定する: ${1:-}"
  typeset -g REPLY="${1:l}"
}
# <リポ> <SHA>: その SHA がリポに実在する commit であること。注釈付き tag・tree・blob・不在は使い方の誤り（exit 2）。統合先を fetch した後に呼ぶ
lanes_require_merged_commit() {
  [[ "$(git -C "$1" cat-file -t "$2" 2>/dev/null || true)" == commit ]] || lanes_die "--merged-commit が実在する commit ではない: $2"
}
# <リポ> <統合先（commit か ref）> <対象 commit> [<マージ結果の commit M>]: 対象の中身が統合先に取り込まれているか（0 = 済み / 1 = 未マージ）。
#   1. 対象が統合先の祖先なら済み（通常のマージ・fast-forward。M の有無に関わらない。M を渡さなければ、この判定だけ）
#   2. M が統合先の祖先でなければ未マージ
#   3. 1 段の取り込み（squash・1 commit の rebase）: P = M^1 の木が M の木と違い、git merge-tree で P に対象を取り込んだ木が M の木と一致
#   4. 複数 commit の rebase: 作業枝の k 個（2〜100。マージ commit なし）が P = M~k の上に 1 つずつ積み直された形で、
#      各段 i について P に作業枝の i 番目を取り込んだ木が、積み直した i 番目の木と一致（末尾から比べ、違えばすぐ抜ける）
# 3・4 で済みにするときは「P は M の祖先・M は統合先の祖先・merge-tree(P, 対象) == M の木」が必ず成り立つ。競合なしでこの木になるのは、
# 対象が足した変更が全部 M に入っているときだけ（統合先の先頭・後の commit・空 commit・別の PR・積み直し途中の commit を渡しても、
# 中身が入っていなければ未マージ）。手で競合を別の内容に解いた squash・PR の上で足した別の commit など、木が一致しないものも未マージ（安全側）
lanes_merged_into() {
  local repo="$1" into="$2" target="$3" mc="${4:-}" m_tree p p_tree t mb k i
  local -a f_commits m_commits
  git -C "$repo" merge-base --is-ancestor "$target" "$into" 2>/dev/null && return 0
  [[ -n "$mc" ]] || return 1
  git -C "$repo" merge-base --is-ancestor "$mc" "$into" 2>/dev/null || return 1
  m_tree="$(git -C "$repo" rev-parse --verify -q "${mc}^{tree}" 2>/dev/null)" || return 1
  # 1 段の取り込み（対象が P・M の祖先なら 1 で済みになっているので、ここでは対象の変更が P に無い形だけが残る）
  if p="$(git -C "$repo" rev-parse --verify -q "${mc}^1^{commit}" 2>/dev/null)" \
    && p_tree="$(git -C "$repo" rev-parse --verify -q "${p}^{tree}" 2>/dev/null)" && [[ "$p_tree" != "$m_tree" ]] \
    && t="$(git -C "$repo" merge-tree --write-tree --no-messages "$p" "$target" 2>/dev/null)" && [[ "$t" == "$m_tree" ]]; then
    return 0
  fi
  # 複数 commit の rebase: 作業枝 mb..対象 の k 個が、1 つずつ P..M に積み直された形
  mb="$(git -C "$repo" merge-base "$mc" "$target" 2>/dev/null)" || return 1
  [[ -z "$(git -C "$repo" rev-list --merges "$mb..$target" 2>/dev/null)" ]] || return 1
  f_commits=("${(@f)$(git -C "$repo" rev-list --reverse "$mb..$target" 2>/dev/null)}"); f_commits=("${(@)f_commits:#}")
  k=${#f_commits}
  (( k >= 2 && k <= 100 )) || return 1
  p="$(git -C "$repo" rev-parse --verify -q "${mc}~${k}^{commit}" 2>/dev/null)" || return 1
  git -C "$repo" merge-base --is-ancestor "$mb" "$p" 2>/dev/null || return 1
  [[ -z "$(git -C "$repo" rev-list --merges "$p..$mc" 2>/dev/null)" ]] || return 1
  p_tree="$(git -C "$repo" rev-parse --verify -q "${p}^{tree}" 2>/dev/null)" || return 1
  [[ "$p_tree" != "$m_tree" ]] || return 1
  m_commits=("${(@f)$(git -C "$repo" rev-list --reverse "$p..$mc" 2>/dev/null)}"); m_commits=("${(@)m_commits:#}")
  (( ${#m_commits} == k )) || return 1
  for (( i = k; i >= 1; i-- )); do
    t="$(git -C "$repo" merge-tree --write-tree --no-messages "$p" "${f_commits[$i]}" 2>/dev/null)" || return 1
    [[ "$t" == "$(git -C "$repo" rev-parse --verify -q "${m_commits[$i]}^{tree}" 2>/dev/null)" ]] || return 1
  done
  return 0
}
# <リポ> <M> <行頭>: --merged-commit を渡したのに lanes_merged_into で取り込みを確かめられなかったとき（exit 5 で止まるとき）の、
# 止まった理由と片付け方を標準出力に出す（cleanup-after-merge.sh と after-develop-merge.sh が同じ文言を出す。判定は変えない）。
# M は lanes_require_merged_commit で実在を確かめた後に渡す。git 2.38 より前は git merge-tree --write-tree が無く照合できないので、
# M どうしの取り込みが通るかで先に見分け、別の文言にする。通るときに照合できない形（作業枝に merge commit がある rebase マージ・
# 作業枝の commit が 101 個以上・差分が打ち消し合って 0 になる枝）は、間違った M を渡したときと見分けが付かないので、形を並べて案内する
lanes_merged_evidence_hint() {
  local repo="$1" mc="$2" pre="${3:-}"
  if ! git -C "$repo" merge-tree --write-tree --no-messages "$mc" "$mc" >/dev/null 2>&1; then
    print -r -- "${pre}この git では git merge-tree --write-tree が動かないので、--merged-commit ${mc[1,12]} での取り込みを確かめられない（squash・rebase マージの照合には git 2.38 以上が要る。git --version で確かめる）"
    print -r -- "${pre}git を 2.38 以上に上げてから、もう一度実行する"
    return 0
  fi
  print -r -- "${pre}--merged-commit ${mc[1,12]} で取り込みを確認できない（統合先に無いか、取り込んだ木が一致しない）"
  print -r -- "${pre}マージ結果の commit（rebase マージなら積み直された最後の commit）を渡したか確かめる。次の形はこの照合では確かめられないので、"
  print -r -- "${pre}作業枝の中身が統合先に入っていることを確かめてから手で片付ける（lanes/README.md 9 章）: rebase マージで作業枝に merge commit がある・作業枝の commit が 101 個以上・差分が打ち消し合って 0 になる枝"
}

# ---- 秘密を画面へ出す形の拒否一覧と、Claude のレビュー・QA の読み取り専用の担保（外から上書きできない部分）----
# 仕事で使う安全な形（printenv X | wc -c・set -e・env -i …・typeset -x FOO=1・pgrep -f <名前>・ps -o pid,stat,etime,comm -p <番号>）を
# 巻き込まない形だけを道具ごとの書き方で持つ。呼び出し元の環境変数や設定ファイルでは外せず、子プロセスにも export しない。
unset LANES_GEMINI_SECRET_DENY LANES_CLAUDE_SECRET_DENY LANES_CLAUDE_IMPL_DENY LANES_CLAUDE_REVIEW_DENY_BASE
# agy 用（run-gemini.sh・run-gemini-review.sh の permissions.deny に足す。語の先頭一致のためまとめ書き -lf 等も並べる）
typeset -ga LANES_GEMINI_SECRET_DENY=(
  'command(pgrep -l)' 'command(pgrep -a)' 'command(pgrep -fl)' 'command(pgrep -lf)'
  'command(pgrep -al)' 'command(pgrep -la)' 'command(pgrep -fa)' 'command(pgrep -af)'
  'command(ps aux)' 'command(ps auxww)' 'command(ps -ef)' 'command(ps -e)' 'command(ps -A)'
  'command(ps ax)' 'command(ps -ax)' 'command(ps -eo)' 'command(ps -o args)' 'command(ps -o command)'
  'command(declare -p)' 'command(typeset -p)'
  'command(security find-generic-password)' 'command(security find-internet-password)' 'command(op)'
  'command(claude mcp)' 'command(codex mcp)' 'command(agy mcp)'
  'command(gemini mcp)' 'command(cursor-agent mcp)' 'command(grok mcp)'
)
# Claude 用（* 無しは完全一致、* 付きは先頭の文字一致。実装の run-claude.sh にはこれだけを渡し、編集系の拒否は足さない）
typeset -ga LANES_CLAUDE_SECRET_DENY=(
  'Bash(env)' 'Bash(printenv)' 'Bash(set)' 'Bash(export)' 'Bash(export -p)'
  'Bash(typeset -x)' 'Bash(typeset -p)' 'Bash(declare -x)' 'Bash(declare -p)'
  'Bash(pgrep -l*)' 'Bash(pgrep -a*)' 'Bash(pgrep -fl*)' 'Bash(pgrep -af*)' 'Bash(pgrep -fa*)'
  'Bash(ps aux*)' 'Bash(ps -ef*)' 'Bash(ps -e*)' 'Bash(ps -A*)' 'Bash(ps ax*)' 'Bash(ps -ax*)'
  'Bash(ps -eo*)' 'Bash(ps -o args*)' 'Bash(ps -o command*)'
  'Bash(declare -p *)' 'Bash(typeset -p *)'
  'Bash(security find-generic-password*)' 'Bash(security find-internet-password*)' 'Bash(op *)'
  'Bash(claude mcp*)' 'Bash(codex mcp*)' 'Bash(agy mcp*)'
  'Bash(gemini mcp*)' 'Bash(cursor-agent mcp*)' 'Bash(grok mcp*)'
)
typeset -g +x LANES_CLAUDE_IMPL_DENY="${(j:,:)LANES_CLAUDE_SECRET_DENY}"
# Claude のレビュー・QA の拒否の固定の一覧。lanes.env の CLAUDE_REVIEW_DENY は「足す」ものだけで、外からは外せない。
# 編集系ツール・サブエージェント・Bash 経由の履歴操作・別エージェントの起動・秘密の取得と表示・作業ツリーの外への副作用
# （PR のマージ・デプロイ・DB の push・ref の操作・publish）。既にある項目（Bash(claude *) 等）と重なるものは 1 つにまとめる
typeset -a _lanes_rev_only _lanes_rev_all
_lanes_rev_raw='Task,Edit,Write,MultiEdit,NotebookEdit,Agent,Bash(git commit*),Bash(git push*),Bash(git stash*),Bash(git reset*),Bash(git rebase*),Bash(git merge*),Bash(git switch*),Bash(git worktree add*),Bash(git worktree remove*),Bash(git worktree prune*),Bash(git worktree move*),Bash(git worktree lock*),Bash(git worktree unlock*),Bash(git worktree repair*),Bash(git clean*),Bash(git checkout -b*),Bash(git checkout -B*),Bash(git branch -D*),Bash(git branch -d*),Bash(git branch -m*),Bash(git branch --delete*),Bash(git branch --move*),Bash(git branch -f*),Bash(git cherry-pick*),Bash(git revert*),Bash(git apply*),Bash(git am*),Bash(claude *),Bash(codex *),Bash(grok *),Bash(cursor *),Bash(agy *),Bash(op *),Bash(git tag*),Bash(git update-ref*),Bash(git config*),Bash(git remote add*),Bash(git remote remove*),Bash(git remote rm*),Bash(git remote rename*),Bash(git remote set-url*),Bash(git remote prune*),Bash(git notes*),Bash(git branch --force*),Bash(git replace*),Bash(gh pr merge*),Bash(gh pr close*),Bash(gh pr create*),Bash(gh pr edit*),Bash(gh pr ready*),Bash(gh release*),Bash(gh repo*),Bash(gh api*),Bash(vercel *),Bash(supabase db push*),Bash(supabase db reset*),Bash(supabase migration up*),Bash(supabase link*),Bash(npm publish*),Bash(pnpm publish*)'
_lanes_rev_only=("${(@s:,:)_lanes_rev_raw}")
_lanes_rev_all=("${_lanes_rev_only[@]}")
for _lanes_item in "${LANES_CLAUDE_SECRET_DENY[@]}"; do
  _lanes_covered=0
  for _lanes_ex in "${_lanes_rev_only[@]}"; do
    if [[ "$_lanes_ex" == "$_lanes_item" ]]; then _lanes_covered=1; break; fi
    if [[ "$_lanes_ex" == Bash\(*\*\) && "$_lanes_item" == Bash\(*\) ]]; then
      _lanes_pre="${${_lanes_ex#Bash\(}%\*\)}"
      _lanes_body="${${${_lanes_item#Bash\(}%\)}%\*}"
      if [[ "$_lanes_body" == "$_lanes_pre"* ]]; then _lanes_covered=1; break; fi
    fi
  done
  (( _lanes_covered )) || _lanes_rev_all+=("$_lanes_item")
done
typeset -g +x LANES_CLAUDE_REVIEW_DENY_BASE="${(j:,:)_lanes_rev_all}"
unset _lanes_rev_raw _lanes_rev_only _lanes_rev_all _lanes_item _lanes_ex _lanes_pre _lanes_body _lanes_covered
# 使えるツールの集合に入れてはいけないもの（入っていたら起動しない）
typeset -ga LANES_CLAUDE_REVIEW_TOOLS_FORBIDDEN=(Edit Write MultiEdit NotebookEdit Agent Task)
# CLAUDE_REVIEW_TOOLS を確かめ、渡す値を LANES_CLAUDE_REVIEW_TOOLS / LANES_CLAUDE_REVIEW_DENY に入れる。
# 使えるツール: カンマ区切りのツール名（英数字と _）だけ。編集系・サブエージェントが入っていたら lanes_die（exit 2）。
# 拒否: 固定の一覧 + CLAUDE_REVIEW_DENY（重ねて書いたものは 1 つにまとめる）
lanes_claude_review_resolve() {
  setopt localoptions extendedglob
  local -a tools extra deny
  local t
  tools=("${(@s:,:)${CLAUDE_REVIEW_TOOLS:-Bash,Read,Glob,Grep}}")
  tools=("${(@)tools##[[:space:]]##}"); tools=("${(@)tools%%[[:space:]]##}"); tools=(${tools:#})
  (( ${#tools} )) || lanes_die "CLAUDE_REVIEW_TOOLS が空"
  for t in "${tools[@]}"; do
    [[ "$t" =~ '^[A-Za-z][A-Za-z0-9_]*$' ]] || lanes_die "CLAUDE_REVIEW_TOOLS にツール名でないものがある: '$t'（カンマ区切りのツール名だけ書く）"
    (( ${LANES_CLAUDE_REVIEW_TOOLS_FORBIDDEN[(Ie)$t]} == 0 )) || lanes_die "CLAUDE_REVIEW_TOOLS に編集系かサブエージェントのツールがある: ${t}（レビュー・QA は読み取り専用。外して起動し直す）"
  done
  deny=("${(@s:,:)LANES_CLAUDE_REVIEW_DENY_BASE}")
  extra=("${(@s:,:)${CLAUDE_REVIEW_DENY:-}}")
  extra=("${(@)extra##[[:space:]]##}"); extra=("${(@)extra%%[[:space:]]##}"); extra=(${extra:#})
  for t in "${extra[@]}"; do
    (( ${deny[(Ie)$t]} )) || deny+=("$t")
  done
  typeset -g LANES_CLAUDE_REVIEW_TOOLS="${(j:,:)tools}" LANES_CLAUDE_REVIEW_DENY="${(j:,:)deny}"
}

# ---- 排他を取る前の誤りも「今回の失敗」として残す ----
# 引数の誤り・--base の形の誤りなどで lanes_mark_start（label の排他）より前に止まると、同じ label の前回の .done が残ったままになり、
# lanes-status.sh が前回の DONE を返して、起動していないのに成功と取り違える。
# ランチャは label が決まった時点で lanes_early_target を呼ぶ。以後 lanes_mark_start までの lanes_die は、
# その label の排他を取れたときだけ .pid / .done を回転して今回の .done（EXIT:2・VERDICT: NONE・note=起動前の誤り）を書く。
# 排他を取れない（同じ label が実行中）・前回の子が生きているときは、その旨を出して前回の記録には触らない。
# logs/ が無い（worktree が無い・一度も起動していない）ときは前回の記録も無いので何も作らない。dry-run は記録しない。
# 下の内部の変数は外から持ち込ませない（呼び出し元の環境に同じ名前があっても、この起動の誤りとして扱わない）
unset LANES_DEFERRED_ERROR LANES_EARLY_LABEL LANES_EARLY_LOGDIR LANES_CHECKS_PRESENT
# 1 = 必須検証（typecheck / lint / unit）は親の chk-run.sh の記録で済んでいる（レビューランチャが問い合わせて決める）。
# 判定（lanes_parse_review）へ引数で渡す。環境から持ち込ませない（export しない・ここで 0 に戻す）
typeset -g +x LANES_REVIEW_CHECKS_REUSED=0
lanes_defer_die() {   # 引数の誤りを label が決まるまで保留する（最初の 1 件だけ覚える）
  [[ -n "${LANES_DEFERRED_ERROR:-}" ]] || typeset -g LANES_DEFERRED_ERROR="$*"
}
# 設定値の誤り（lanes.env が LANES_CONFIG_ERROR に残したもの。ランチャから読んだときだけ）も同じく保留し、
# label が決まった時点で今回の失敗（EXIT:2）として .done に残す
[[ -z "${LANES_CONFIG_ERROR:-}" ]] || lanes_defer_die "設定の誤り: $LANES_CONFIG_ERROR"
lanes_unknown_opt_width() {   # <不明なオプション> [次の語...]。読み捨てる語の数（1 か 2）を REPLY に入れる
  # label は指示書の直後に置くきまり。値を取るつもりの書き方（--mode full）の値 full を label と取り違えないよう、
  # 次の語が - で始まらなければ、そのオプションの値として一緒に読み捨てる（--name=value の形は値が同じ語にあるので読み捨てない）
  typeset -g REPLY=1
  if [[ "$1" != *=* ]] && (( $# >= 2 )) && [[ "$2" != -* ]]; then REPLY=2; fi
}
lanes_early_target() {   # <worktree> <label> <dry-run なら 1>。保留中の引数の誤りがあれば、ここで止める（記録してから exit 2）
  local wt="$1" label="$2" dry="${3:-0}"
  # 親の補助処理の Python を、この作業ツリーの外のものに固定し直す（記録を書くより前。固定できなければ記録せずに止める）
  [[ -z "$wt" ]] || lanes_python_require "$wt"
  if [[ "$dry" != 1 && "$label" =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$' && -n "$wt" && -d "$wt/logs" && ! -L "$wt/logs" ]]; then
    typeset -g LANES_EARLY_LOGDIR="${wt:A}/logs" LANES_EARLY_LABEL="$label"
  fi
  [[ -z "${LANES_DEFERRED_ERROR:-}" ]] || lanes_die "$LANES_DEFERRED_ERROR"
}
lanes_record_early_failure() {
  (( ZSH_SUBSHELL )) && return 0
  [[ -n "${LANES_EARLY_LABEL:-}" && -n "${LANES_EARLY_LOGDIR:-}" ]] || return 0
  [[ -z "${LANES_DONEFILE:-}" ]] || return 0   # 排他を取った後は TRAPEXIT が .done を書く
  local logdir="$LANES_EARLY_LOGDIR" label="$LANES_EARLY_LABEL" msg="${1//$'\n'/ }" fd=""
  unset LANES_EARLY_LABEL LANES_EARLY_LOGDIR   # ここから先の lanes_die で再び記録しない
  local pidfile="$logdir/$label.pid" donefile="$logdir/$label.done"
  [[ -d "$logdir" && ! -L "$logdir" ]] || return 0
  # logs/ の中に外を指すファイル（symlink・ハードリンクなど）があれば、辿って書かないよう記録をあきらめる
  lanes_logdir_entries_ok "$logdir" 2>/dev/null || { print -u2 -- "NOTE: logs/ の中に symlink などがあるので、失敗の記録（$label.done）は書かない"; return 0; }
  zmodload zsh/system 2>/dev/null || return 0
  # この label の記録（.lock・.done）を書く前に、ランチャの記録の台帳へ載せる
  lanes_records_claim "$logdir" "label:$label" 2>/dev/null
  ( : >> "$logdir/$label.lock" ) 2>/dev/null || return 0
  if ! zsystem flock -t 0 -f fd "$logdir/$label.lock" 2>/dev/null; then
    print -u2 -- "NOTE: 同じ label が実行中のため、前回の記録（$label.done）には触らない。lanes-status.sh はその実行の状態を返す"
    return 0
  fi
  if [[ -f "$pidfile" ]] && { lanes_pid_alive "$pidfile" || lanes_child_alive "$pidfile"; }; then
    print -u2 -- "NOTE: 同じ label の前回のプロセスが生きているため、前回の記録（$label.done）には触らない"
    return 0
  fi
  lanes_rotate_log "$pidfile"; lanes_rotate_log "$donefile"
  {
    print -- "EXIT:2"
    print -- "VERDICT: NONE"
    print -- "finished=$(lanes_now)"
    print -- "elapsed_min=0"
    print -- "note=起動前の誤り: $msg"
  } > "$donefile"
  print -u2 -- "NOTE: 今回の失敗を $donefile に残した（lanes-status.sh は FAILED を返す）"
}
lanes_now() { date '+%Y-%m-%d %H:%M:%S %Z'; }

# ---- 親の補助処理に使う Python（作業ツリーの外のもの）----
# 親の補助処理（指紋・監査・記録の読み書き・子の監督）は "$LANES_PY" -I で動かす。-I はカレントフォルダ・PYTHON* の環境変数・
# 利用者の site を読まないが、PATH から選んだ python3 そのものが作業ツリーの中の仮想環境（.venv を有効にしたシェル）だと、
# その環境の起動時の処理（pyvenv.cfg・site-packages の .pth・sitecustomize）を読む。そこで使う python3 を起動時に 1 つに固定する:
#   PATH の絶対パスのフォルダを前から見て、最初にある実行できる python3（. などの相対パスのフォルダは見ない）。
#   lanes_python_pin <worktree> は、フォルダか python3 の実パスがその作業ツリーの中にあるものも飛ばし、残った候補を
#   作業ツリーの外のフォルダだけの PATH で一度呼んで実体（sys.executable の実パス）を確かめ、その実体を固定する
#   （pyenv の shim のように、呼ばれるたびに PATH から Python を選び直すプログラムを固定しない。
#   ランチャは lanes_early_target と lanes_require_worktree で呼ぶ。chk-run.sh も同じ関数で決める）。
#   作業ツリーの外に無ければ止める（中の python3 には倒さない）。
# zsh -f は .zshrc を読まないので PATH は起動元の継承だけ。値は export しない（子にも、chk-run.sh の環境の指紋にも入れない）
# 入口で 1 回だけ決める: 入口（run-review.sh・run-impl.sh）が作業ツリーを知った時点で決めた python3 の絶対パスを、振り分け先・
# 起動前点検（lanes-doctor.sh）・必須検証の問い合わせ（chk-run.sh --query）へ LANES_PY_FIXED で渡す（設定キーではない）。
# 渡されたら PATH から選び直さず、作業ツリーの外の実在する実行ファイルであることだけ確かめる（作業ツリーの中・実行できないなら
# 使わずに止める）。受け取ったらすぐ環境から外す（CLI の子にも、chk-run.sh の環境の指紋にも入れない）
unset LANES_PY _LANES_PY_PINNED _LANES_INIT_GIT
typeset -g +x LANES_PY="" _LANES_PY_PINNED=0 _LANES_INIT_GIT="$(command -v git 2>/dev/null || true)"
typeset -g +x LANES_PY_GIVEN="${LANES_PY_FIXED:-}"
unset LANES_PY_FIXED
# <python3 のパス> <末尾 / を除いた実パスの最上位...>: 親フォルダまたは実体がどれかの最上位の中なら 0（中）、すべて外なら 1（外）
_lanes_py_in_roots() {
  local py_dir="${1:h:A}" py_real="${1:A}" r; shift
  for r in "$@"; do
    if [[ "$py_dir/" == "$r/"* || "$py_real/" == "$r/"* ]]; then return 0; fi
  done
  return 1
}
# Git の参照先を変える環境変数を外して git を呼ぶ（問い合わせの中だけ外し、呼び出し元の環境は変えない）
_lanes_git_no_env() {
  local gbin
  gbin="$(command -v git 2>/dev/null || true)"
  [[ -n "$gbin" ]] || gbin="${_LANES_INIT_GIT:-git}"
  /usr/bin/env \
    -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE \
    -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE \
    "$gbin" "$@"
}
# <パス>: Python 除外用の最上位を Git だけで求めて REPLY に入れる（Python は使わない）。
# フォルダは在るのに最上位を求められないときは候補の Python を起動する前に lanes_die で止め、フォルダが無いときは絶対パスを使う。
lanes_python_root() {
  local target="${1:-}" top="" env_top="" gd="" env_gd="" cm="" env_cm="" gbin="" caller=""
  [[ -n "$target" ]] || lanes_die "作業ツリーのパスが空"
  if [[ ! -d "$target" ]]; then
    typeset -g REPLY="${target:A}"
    return 0
  fi
  if top="$(_lanes_git_no_env -C "$target" rev-parse --path-format=absolute --show-toplevel 2>/dev/null && print -n .)"; then
    top="${top%.}"
    top="${top%$'\n'}"
  else
    top=""
  fi
  [[ -n "$top" && -d "$top" ]] || lanes_die "git 作業ツリーの最上位を確かめられない（git 作業ツリーではない）: ${target:A}"
  if (( ${+GIT_DIR} || ${+GIT_WORK_TREE} || ${+GIT_COMMON_DIR} || ${+GIT_INDEX_FILE} || ${+GIT_OBJECT_DIRECTORY} || ${+GIT_ALTERNATE_OBJECT_DIRECTORIES} || ${+GIT_NAMESPACE} )); then
    caller="${${funcfiletrace[-1]:-}%:<->}"
    # run-gemini.sh は lanes_early_target の直後に全 Git 環境変数を .done 記録・変数名案内付きで拒否するため、その拒否へ進める
    if [[ -n "${LANES_EARLY_LOGDIR:-}" || ! -f "$LANES_DIR/run-gemini.sh" || ! "$caller" -ef "$LANES_DIR/run-gemini.sh" ]]; then
      gbin="$(command -v git 2>/dev/null || true)"
      [[ -n "$gbin" ]] || gbin="${_LANES_INIT_GIT:-git}"
      if env_top="$("$gbin" -C "$top" rev-parse --path-format=absolute --show-toplevel 2>/dev/null && print -n .)" \
        && env_gd="$("$gbin" -C "$top" rev-parse --path-format=absolute --git-dir 2>/dev/null && print -n .)" \
        && env_cm="$("$gbin" -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null && print -n .)" \
        && gd="$(_lanes_git_no_env -C "$top" rev-parse --path-format=absolute --git-dir 2>/dev/null && print -n .)" \
        && cm="$(_lanes_git_no_env -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null && print -n .)"; then
        env_top="${${env_top%.}%$'\n'}"; env_gd="${${env_gd%.}%$'\n'}"; env_cm="${${env_cm%.}%$'\n'}"
        gd="${${gd%.}%$'\n'}"; cm="${${cm%.}%$'\n'}"
      else
        env_top=""
      fi
      if [[ -z "$env_top" || ! "$env_top" -ef "$top" || ! "$env_gd" -ef "$gd" || ! "$env_cm" -ef "$cm" ]]; then
        lanes_die "Git の場所の環境変数が、渡した作業ツリーと別の場所を指している。外してから回す"
      fi
    fi
  fi
  typeset -g REPLY="$top"
}
lanes_python_pin() {   # [worktree...] → 0 = LANES_PY を固定した / 1 = 使える python3 が無い（LANES_PY は空）
  local arg r dir py exe probe skip
  local -aU roots
  local -a outside
  for arg in "$@"; do
    [[ -n "$arg" ]] || continue
    roots+=("${${arg:A}%/}")
  done
  LANES_PY=""
  _LANES_PY_PINNED=0
  if [[ -n "$LANES_PY_GIVEN" ]]; then
    py="$LANES_PY_GIVEN"
    [[ "$py" == /* && -f "$py" && -x "$py" ]] || return 1
    if (( ${#roots} )) && _lanes_py_in_roots "$py" "${roots[@]}"; then return 1; fi
    LANES_PY="$py"
    (( ! ${#roots} )) || _LANES_PY_PINNED=1
    return 0
  fi
  # 作業ツリーを知っているときは、PATH の python3 が使う Python を選び直すプログラム（pyenv の shim など）でも、後で元の PATH
  # （作業ツリーの中の .venv/bin など）から選び直さないよう、実体の絶対パスを確かめてから固定する。確かめるときは作業ツリーの
  # 外の絶対パスのフォルダだけの PATH・cd /・PYENV_VERSION / PYENV_DIR なしで呼ぶ（作業ツリーの中の python3 や .python-version を
  # 選ばせない）。実体（sys.executable の実パス）が作業ツリーの外の実行ファイルでなければ、その候補は使わない
  if (( ${#roots} )); then
    for dir in "${path[@]}"; do
      [[ "$dir" == /* ]] || continue
      probe="$dir/python3"
      skip=0
      for r in "${roots[@]}"; do
        # 探索先の python3 が作業ツリー内の実行ファイルへのリンクなら、このフォルダも使わない
        # （pyenv の振り分けプログラムが、実体を確かめる前にそのプログラムを動かさない）
        if [[ "${dir:A}/" == "$r/"* ]] || [[ -e "$probe" && "${probe:A}/" == "$r/"* ]]; then
          skip=1; break
        fi
      done
      (( ! skip )) || continue
      outside+=("$dir")
    done
  fi
  for dir in "${path[@]}"; do
    [[ "$dir" == /* ]] || continue
    py="$dir/python3"
    [[ -f "$py" && -x "$py" ]] || continue
    if (( ${#roots} )) && _lanes_py_in_roots "$py" "${roots[@]}"; then continue; fi
    if (( ${#roots} )); then
      exe="$( unset PYENV_VERSION PYENV_DIR; path=("${outside[@]}"); cd / && "$py" -I -c 'import sys; print(sys.executable)' < /dev/null 2>/dev/null )" || continue
      [[ "$exe" == /* ]] || continue
      py="${exe:A}"
      [[ -f "$py" && -x "$py" ]] && ! _lanes_py_in_roots "$py" "${roots[@]}" || continue
    fi
    LANES_PY="$py"
    (( ! ${#roots} )) || _LANES_PY_PINNED=1
    return 0
  done
  return 1
}
lanes_python_require() {   # <worktree> [<worktree>...]: 作業ツリーの外の python3 に固定する（固定済み・入口指定時は外にあることだけ確かめる）
  (( $# )) || lanes_die "作業ツリーのパスが空"
  local arg prev_py="$LANES_PY" label_wt="${(j:, :)@}"
  local -aU resolved roots
  for arg in "$@"; do
    lanes_python_root "$arg"
    resolved+=("$REPLY")
    roots+=("${${REPLY:A}%/}")
  done
  if (( _LANES_PY_PINNED )) && [[ -n "$prev_py" ]]; then
    if [[ "$prev_py" == /* && -f "$prev_py" && -x "$prev_py" ]] && { (( ! ${#roots} )) || ! _lanes_py_in_roots "$prev_py" "${roots[@]}"; }; then
      return 0
    fi
    LANES_PY=""
    _LANES_PY_PINNED=0
    [[ -z "$LANES_PY_GIVEN" ]] || lanes_die "入口から渡された python3 が、作業ツリーの外の実行ファイルではない（選び直さずに止める）: ${LANES_PY_GIVEN}（作業ツリー: ${label_wt}）"
    lanes_die "固定済みの python3 が、作業ツリーの外の実行ファイルではない（選び直さずに止める）: ${prev_py}（作業ツリー: ${label_wt}）"
  fi
  lanes_python_pin "${resolved[@]}" && return 0
  [[ -z "$LANES_PY_GIVEN" ]] || lanes_die "入口から渡された python3 が、作業ツリーの外の実行ファイルではない（選び直さずに止める）: ${LANES_PY_GIVEN}（作業ツリー: ${label_wt}）"
  lanes_die "作業ツリーの外に python3 が無い（作業ツリーの中の python3 は親の補助処理に使わない。PATH の、作業ツリーの外の絶対パスのフォルダに python3 を置く）: ${label_wt}"
}
lanes_python_pin || lanes_die "使える python3 が無い（PATH の絶対パスのフォルダに置く。入口から渡された python3 が実行できないときも止める）"

# バイナリが無ければ PATH から探す
lanes_resolve_bin() {
  local var="$1" name="$2"
  # -x はフォルダでも真になるので、ふつうのファイルであることも確かめる
  if [[ -z "${(P)var}" || ! -f "${(P)var}" || ! -x "${(P)var}" ]]; then
    local found; found="$(command -v "$name" 2>/dev/null || true)"
    [[ -n "$found" ]] || lanes_die "$name が見つからない（${var} にも PATH にも無い）。入れてから lanes-doctor.sh で確かめる"
    typeset -g "$var"="$found"
  fi
}

# 環境変数の effort が、設定ファイル（無ければ既定）と違う値で勝っているときだけ、注意を 1 行出す（stderr）。
# <キー> = CLAUDE_EFFORT / CODEX_EFFORT / GEMINI_EFFORT。各ランチャが、自分の使うキーについて起動時に 1 回呼ぶ。
# 経緯: アプリから起動したシェルが CLAUDE_EFFORT を環境変数として持っていて、設定ファイルに書いた値が黙って負けたことがあった。
# 勝つ順番（環境変数 > 設定ファイル > 既定）は変えない。知らせるだけで、CLI に渡す値も子の環境も変えない
lanes_effort_override_note() {
  local key="$1" now conf_value
  (( ${+LANES_EFFORT_FROM_ENV[$key]} )) || return 0   # 環境変数で渡されていない（lanes.env が控えを作る）
  now="${(P)key}"
  # 環境変数が無かったら何になるか（設定ファイル、無ければ既定）を、子シェルで設定を読み直して確かめる。今のシェルの値は変えない
  conf_value="$( { unset CLAUDE_EFFORT CODEX_EFFORT GEMINI_EFFORT LANES_DEFER_CONFIG_ERROR
                   source "$LANES_DIR/lanes.env" && print -r -- "value:${(P)key}" } 2>/dev/null )" || return 0
  conf_value="${conf_value##*$'\n'}"   # 設定ファイルが何か出力していても、最後の 1 行だけを見る
  [[ "$conf_value" == value:* ]] || return 0
  conf_value="${conf_value#value:}"
  [[ "$now" != "$conf_value" ]] || return 0
  # 子シェルの中で出す。zsh はスクリプトの実行中に、閉じた stderr へ print -u2 するとそのシェルごと止まる（|| true でも続かない）。
  # 注意を出せなくても起動は止めない
  ( print -u2 -- "注意: $key は環境変数の値「${now:-（空＝付けない）}」で動く。設定ファイル（無ければ既定）の値「${conf_value:-（空＝付けない）}」は使われない（環境変数が設定ファイルより勝つ）。設定の値に固定するなら、設定ファイルに $key=\"$conf_value\" と値をそのまま書く（docs/config.md）" ) || true
  return 0
}

# 今の構成（LANES_TOOLS）にこの道具が入っているか。入っていなければ代わりの入口を案内して止める（exit 2）。
# mark_start の後に呼べば TRAPEXIT が .done（EXIT:2）を残す。<tool>=claude|codex|gemini <launcher>=呼び出し元の名前
lanes_require_tool() {
  local tool="$1" launcher="${2:-このランチャ}"
  # 役割の判定は使うときだけ読み込む（_common.sh だけを使うスクリプトに lanes-roles.sh を要求しない）
  if (( ! ${+functions[lanes_roles_resolve]} )); then
    [[ -f "$LANES_DIR/lanes-roles.sh" ]] || lanes_die "lanes-roles.sh が無い: $LANES_DIR"
    source "$LANES_DIR/lanes-roles.sh"
  fi
  lanes_roles_resolve || lanes_die "$LANES_ROLES_ERROR"
  lanes_roles_has_tool "$tool" && return 0
  lanes_die "この構成では使えない: $launcher は $tool を使うが、構成 ${LANES_PROFILE}（LANES_TOOLS=\"$LANES_TOOLS_NORMALIZED\"）に $tool が無い。代わりに run-impl.sh（実装）/ run-review.sh（レビュー）を使う"
}

# 入口（run-impl.sh / run-review.sh）から来たときだけ、構成全体の起動前点検（lanes-doctor.sh --quiet）をする。
# 入口は LANES_ENTRY_PREFLIGHT=1 を付けて振り分け先へ exec し、振り分け先が lanes_mark_start の後にこれを呼ぶ。
# こうすると点検の失敗も今回の .done（EXIT:2）として残り、同じ label の前回の成功（DONE）と取り違えない。
# 直接ランチャを呼んだときは何もしない（そのランチャ自身の道具の点検だけが走る）。子の CLI へ引き継がないよう外す。
# 点検には、このランチャが固定した python3（LANES_PY_FIXED）と対象の作業ツリーを渡す（点検は選び直さず、作業ツリーの外の
# 実行ファイルであることだけ確かめる。ログイン状態の解析もこの python3 で行う）
lanes_entry_preflight() {   # <worktree>
  [[ "${LANES_ENTRY_PREFLIGHT:-0}" == 1 ]] || return 0
  unset LANES_ENTRY_PREFLIGHT
  [[ -n "${1:-}" && -n "$LANES_PY" ]] || lanes_die "起動前点検に作業ツリーと固定した python3 を渡せない → 起動しない"
  [[ -f /bin/zsh && -x /bin/zsh ]] || lanes_die "/bin/zsh が無い → 起動しない"
  LANES_PY_FIXED="$LANES_PY" /bin/zsh -f "$LANES_DIR/lanes-doctor.sh" --quiet "$1" || lanes_die "起動前点検（lanes-doctor.sh）で足りないものがある → 起動しない"
}

# ---- 共通の git config から無害な [branch "<名前>"] の節だけを除いて比べる部品 ----
# lanes_git_ctl_fingerprint と review-dedup.zsh の rvd_git_guard の両方が、この 1 か所の Python 処理を使う（git は呼ばない）。
# 除く節は次の形すべてを満たすものだけ（迷う形・構文が壊れているファイルは除かず止める側に倒す）:
#   - 見出しが [branch "<名前>"] だけの単一行（先頭 BOM 無し・同じ行にキーやコメントや継続行が無い・節名にタブ等の制御文字を含まない。古い形 [branch.<名前>] やドットと引用の組み合わせは除かない。
#     名前なしの [branch] 節や引用符内タブ等を含む非 branch 節はそのまま比べ、ほかの名前付き節の判定には影響させない。変則見出しを含む同名の branch 節がほかにあるかもしれないときは両方とも除かない）
#   - 見出し直後のキーが remote と merge の 2 行だけ（大文字小文字は区別しない。値の前後の空白は git と同じ扱い。継続行・行末コメント・未知エスケープは除かない）
#   - remote の値が、同じ config に [remote "<その名前>"] の節がある名前（/ と : を含まない）。merge の値が refs/heads/<非空>
# 除いたあとの残り（ほかの節・コメント・空行・名前なしの [branch] 節・除かなかった branch 節）は元のバイト列のまま残す（1 バイトでも変われば指紋が変わる）
unset LANES_GIT_COMMON_CONFIG_PY
typeset -g +x LANES_GIT_COMMON_CONFIG_PY='
import hashlib as _hashlib, os as _os, re as _re, stat as _stat

_SECTION_HDR_RE = _re.compile(
    rb"^[ \t]*\[([A-Za-z0-9.-]+)(?:[ \t]+\"((?:[^\"\\\x00\r\n]|\\[^\x00\r\n])*)\")?\](.*)$"
)
_REMOTE_HDR_RE = _re.compile(rb"^[ \t]*\[[Rr][Ee][Mm][Oo][Tt][Ee][ \t]+\"([^\"\\/: \t\x00-\x1f\x7f]+)\"\][ \t]*(?:[#;].*)?$")
_KEY_VAL_RE = _re.compile(rb"^[ \t]*([A-Za-z][A-Za-z0-9-]*)[ \t]*=(.*)$")
_BLANK_OR_COMMENT_RE = _re.compile(rb"^[ \t]*(?:[#;].*)?$")

def _unescape_subsec(bs):
    out = bytearray()
    i, n = 0, len(bs)
    while i < n:
        if bs[i] == 92 and i + 1 < n:
            i += 1
        out.append(bs[i])
        i += 1
    return bytes(out)

def _split_git_config_lines(raw):
    if b"\x00" in raw or b"\r" in raw.replace(b"\r\n", b""):
        return None
    lines = []
    i = 3 if raw.startswith(b"\xef\xbb\xbf") else 0
    n, start = len(raw), 0
    at_head, in_hdr, in_q, in_cmt, esc, multi = True, False, False, False, False, False
    while i < n:
        b = raw[i]
        if at_head:
            if b in (32, 9):
                i += 1
                continue
            at_head = False
            if b == 91:
                in_hdr = True
                i += 1
                continue
        if in_hdr:
            if esc:
                if b in (10, 13):
                    return None
                esc = False
            elif in_q:
                if b == 92:
                    esc = True
                elif b == 34:
                    in_q = False
                elif b == 10:
                    return None
            else:
                if b == 34:
                    in_q = True
                elif b == 93:
                    in_hdr = False
                elif b == 10:
                    return None
            i += 1
            continue
        if in_cmt:
            if b == 10:
                lines.append((raw[start:i + 1], multi))
                start = i + 1
                at_head, in_cmt, multi = True, False, False
            i += 1
            continue
        if esc:
            esc = False
            if b == 10:
                multi = True
                i += 1
                continue
            if b == 13 and i + 1 < n and raw[i + 1] == 10:
                multi = True
                i += 2
                continue
            i += 1
            continue
        if b == 92:
            esc = True
        elif b == 34:
            in_q = not in_q
        elif b in (35, 59) and not in_q:
            in_cmt = True
        elif b == 10:
            if in_q:
                return None
            lines.append((raw[start:i + 1], multi))
            start = i + 1
            at_head, multi = True, False
        i += 1
    if start < n:
        if in_hdr or in_q or esc:
            return None
        lines.append((raw[start:n], multi))
    return lines

def _strip_eol(line):
    if line.endswith(b"\r\n"):
        return line[:-2]
    if line.endswith(b"\n"):
        return line[:-1]
    return line

def _parse_git_simple_value(rhs):
    s = rhs.lstrip(b" \t")
    out = bytearray()
    spaces = bytearray()
    in_q = False
    i, n = 0, len(s)
    while i < n:
        b = s[i]
        if not in_q and b in (32, 9):
            spaces.append(b)
            i += 1
            continue
        if not in_q and b in (35, 59):
            return None
        if spaces:
            out.extend(spaces)
            spaces.clear()
        if b == 34:
            in_q = not in_q
        elif b == 92:
            i += 1
            if i >= n or s[i] not in (92, 34):
                return None
            out.append(s[i])
        else:
            out.append(b)
        i += 1
    if in_q:
        return None
    val = bytes(out)
    if any(c < 32 or c == 127 for c in val):
        return None
    return val

def common_config_filtered_bytes(raw):
    lines = _split_git_config_lines(raw)
    if lines is None:
        return raw
    has_bom = raw.startswith(b"\xef\xbb\xbf")
    remotes = set()
    branch_counts = {}
    taint_all = False
    headers = []
    for idx, (line, multi) in enumerate(lines):
        raw_body = _strip_eol(line)
        body = raw_body[3:] if (idx == 0 and has_bom) else raw_body
        if not body.lstrip(b" \t").startswith(b"["):
            continue
        if not multi:
            mr = _REMOTE_HDR_RE.match(body)
            if mr and mr.group(1) not in (b".", b".."):
                remotes.add(mr.group(1))
        first_phys = body.split(b"\n", 1)[0]
        mh = _SECTION_HDR_RE.match(first_phys)
        bname = None
        if not mh:
            taint_all = True
        else:
            raw_sec, q_raw, after = mh.groups()
            sec_part, dot, dot_sub = raw_sec.partition(b".")
            sec = sec_part.lower()
            after_s = after.lstrip(b" \t")
            after_ok = (
                not after_s
                or after_s[:1] in (b"#", b";")
                or (65 <= after_s[0] <= 90)
                or (97 <= after_s[0] <= 122)
            )
            if not sec or not after_ok:
                taint_all = True
            elif sec == b"branch":
                if not dot and q_raw is None:
                    pass
                else:
                    q_sub = None if q_raw is None else _unescape_subsec(q_raw)
                    if not dot:
                        sub = q_sub
                    elif q_sub is None:
                        sub = dot_sub
                    else:
                        sub = dot_sub + b"." + q_sub
                    k = sub.lower()
                    if (
                        not (idx == 0 and has_bom)
                        and not multi
                        and not dot
                        and q_sub
                        and not any(c < 32 or c == 127 for c in q_sub)
                        and not after_s
                    ):
                        bname = q_sub
                        branch_counts[k] = branch_counts.get(k, 0) + 1
                    else:
                        branch_counts[k] = branch_counts.get(k, 0) + 2
        headers.append((idx, bname))
    if taint_all or not headers or not remotes:
        return raw
    drop_indices = set()
    for h_pos, (start_idx, bname) in enumerate(headers):
        if bname is None or branch_counts.get(bname.lower(), 0) != 1:
            continue
        end_idx = headers[h_pos + 1][0] if h_pos + 1 < len(headers) else len(lines)
        if end_idx - start_idx < 3:
            continue
        kv = {}
        ok = True
        for k_idx in (start_idx + 1, start_idx + 2):
            k_line, k_multi = lines[k_idx]
            k_body = _strip_eol(k_line)
            if k_multi or any((c < 32 and c != 9) or c == 127 for c in k_body):
                ok = False
                break
            mk = _KEY_VAL_RE.match(k_body)
            if not mk:
                ok = False
                break
            key = mk.group(1).lower()
            if key not in (b"remote", b"merge") or key in kv:
                ok = False
                break
            val = _parse_git_simple_value(mk.group(2))
            if val is None:
                ok = False
                break
            kv[key] = val
        if not ok or len(kv) != 2:
            continue
        rval, mval = kv[b"remote"], kv[b"merge"]
        if (rval not in remotes or b"/" in rval or b":" in rval
                or not mval.startswith(b"refs/heads/") or len(mval) <= len(b"refs/heads/")):
            continue
        for rest_idx in range(start_idx + 3, end_idx):
            r_line, r_multi = lines[rest_idx]
            r_body = _strip_eol(r_line)
            if r_multi or not _BLANK_OR_COMMENT_RE.match(r_body):
                ok = False
                break
        if ok:
            drop_indices.update((start_idx, start_idx + 1, start_idx + 2))
    if not drop_indices:
        return raw
    return b"".join(line for idx, (line, _) in enumerate(lines) if idx not in drop_indices)

def safe_hook_rel(rel_bytes):
    s = rel_bytes.decode("utf-8", errors="replace")
    clean = "".join(ch if ("0" <= ch <= "9" or "A" <= ch <= "Z" or "a" <= ch <= "z" or ch in "._/-") else "?" for ch in s)
    return clean[:80]

_CTL_KEY_LABELS = {
    b"dotgit": ".git",
    b"gitdir/commondir": "commondir",
    b"commondir": "commondir",
    b"gitdir/gitdir": "gitdir",
    b"gitdir": "gitdir",
    b"gitdir/config": "gitdir の config",
    b"gitdir/config.worktree": "config.worktree",
    b"common/config": "共通の config",
    b"common/config.worktree": "config.worktree",
    b"info/attributes": "info/attributes",
    b"refs/tags": "refs/tags",
    b"stash": "stash",
    b"hooks": "hooks/",
}

def ctl_key_label(raw_key):
    lbl = _CTL_KEY_LABELS.get(raw_key)
    if lbl is not None:
        return lbl
    if raw_key.startswith(b"hooks/"):
        return "hooks/" + safe_hook_rel(raw_key[6:])
    return None

def ctl_file_digest(p, is_common_cfg=False):
    h = _hashlib.sha256()
    kind = "O"
    try:
        st = _os.lstat(p)
        if _stat.S_ISLNK(st.st_mode):
            kind = "L"
            raw_p = _os.fsencode(p)
            h.update(b"link:" + _os.readlink(raw_p))
            try:
                rp = _os.path.realpath(raw_p)
                h.update(b":real:" + rp)
                rst = _os.lstat(rp)
                if _stat.S_ISREG(rst.st_mode):
                    fd = _os.open(rp, _os.O_RDONLY | _os.O_NONBLOCK | _os.O_NOFOLLOW)
                    with _os.fdopen(fd, "rb") as f:
                        fst = _os.fstat(f.fileno())
                        if _stat.S_ISREG(fst.st_mode):
                            data = f.read()
                            if is_common_cfg:
                                data = common_config_filtered_bytes(data)
                            h.update(b":target_file:" + str(fst.st_mode).encode() + b":" + data)
                        else:
                            h.update(b":target_nonreg")
                elif _stat.S_ISDIR(rst.st_mode):
                    h.update(b":target_dir")
                else:
                    h.update(b":target_other")
            except OSError:
                h.update(b":target_missing")
        elif _stat.S_ISREG(st.st_mode):
            fd = _os.open(p, _os.O_RDONLY | _os.O_NONBLOCK | _os.O_NOFOLLOW)
            with _os.fdopen(fd, "rb") as f:
                fst = _os.fstat(f.fileno())
                if _stat.S_ISREG(fst.st_mode):
                    kind = "F"
                    data = f.read()
                    if is_common_cfg:
                        data = common_config_filtered_bytes(data)
                    h.update(b"file:" + str(fst.st_mode).encode() + b":" + data)
                else:
                    h.update(b"unreadable")
        elif _stat.S_ISDIR(st.st_mode):
            kind = "D"
            h.update(b"directory")
        else:
            h.update(b"missing")
    except FileNotFoundError:
        kind = "M"
        h.update(b"missing")
    except OSError:
        h.update(b"unreadable")
    return f"{kind}:{h.hexdigest()}"

def _read_ctl_small_reg(p, limit=65536):
    try:
        rp = _os.path.realpath(p)
        fd = _os.open(rp, _os.O_RDONLY | _os.O_NONBLOCK | _os.O_NOFOLLOW)
        with _os.fdopen(fd, "rb") as f:
            if not _stat.S_ISREG(_os.fstat(f.fileno()).st_mode):
                return None, None
            data = f.read(limit + 1)
            if len(data) > limit:
                return None, None
            return rp, data
    except OSError:
        return None, None

def _is_real_dir(p):
    try:
        return _stat.S_ISDIR(_os.lstat(p).st_mode)
    except OSError:
        return False

def _parse_gitfile_target(dot_cand):
    try:
        rp = _os.path.realpath(dot_cand)
        st = _os.lstat(rp)
    except OSError:
        return None
    if _stat.S_ISDIR(st.st_mode):
        return rp
    if not _stat.S_ISREG(st.st_mode):
        return None
    real_f, data = _read_ctl_small_reg(rp)
    if data is None:
        return None
    body = data.rstrip(b"\r\n")
    if b"\x00" in body or b"\n" in body or b"\r" in body or not body.startswith(b"gitdir: "):
        return None
    rel = body[8:]
    if not rel:
        return None
    cand = rel if _os.path.isabs(rel) else _os.path.join(_os.path.dirname(real_f), rel)
    try:
        gd = _os.path.realpath(cand)
    except OSError:
        return None
    return gd if _is_real_dir(gd) else None

def resolve_git_dirs_no_git(wt_b, exp_gd_b):
    if b"GIT_DIR" in _os.environb:
        raw_gd = _os.environb[b"GIT_DIR"]
        cur_gd = _parse_gitfile_target(raw_gd if _os.path.isabs(raw_gd) else _os.path.join(wt_b, raw_gd)) if raw_gd else None
    else:
        ceilings = set()
        raw_ceil = _os.environb.get(b"GIT_CEILING_DIRECTORIES", b"")
        if raw_ceil:
            for c in raw_ceil.split(_os.pathsep.encode()):
                if c and _os.path.isabs(c):
                    try:
                        ceilings.add(_os.path.realpath(c))
                    except OSError:
                        pass
        try:
            cur = _os.path.realpath(wt_b)
        except OSError:
            cur = None
        cur_gd = None
        while cur is not None:
            dot = _os.path.join(cur, b".git")
            if _os.path.lexists(dot):
                cur_gd = _parse_gitfile_target(dot)
                break
            parent = _os.path.dirname(cur)
            if parent == cur or parent in ceilings:
                break
            cur = parent
    if b"GIT_COMMON_DIR" in _os.environb:
        raw_cm = _os.environb[b"GIT_COMMON_DIR"]
        if not raw_cm:
            cur_cm = None
        else:
            try:
                cand_cm = _os.path.realpath(raw_cm if _os.path.isabs(raw_cm) else _os.path.join(wt_b, raw_cm))
                cur_cm = cand_cm if _is_real_dir(cand_cm) else None
            except OSError:
                cur_cm = None
    else:
        base_gd = cur_gd if cur_gd is not None else exp_gd_b
        comm_entry = _os.path.join(base_gd, b"commondir")
        if not _os.path.lexists(comm_entry):
            cur_cm = base_gd if _is_real_dir(base_gd) else None
        else:
            _, data = _read_ctl_small_reg(comm_entry)
            if data is None:
                cur_cm = None
            else:
                body = data.rstrip(b"\r\n")
                if not body or b"\x00" in body or b"\n" in body or b"\r" in body:
                    cur_cm = None
                else:
                    cand_cm = body if _os.path.isabs(body) else _os.path.join(base_gd, body)
                    try:
                        rcm = _os.path.realpath(cand_cm)
                        cur_cm = rcm if _is_real_dir(rcm) else None
                    except OSError:
                        cur_cm = None
    return cur_gd, cur_cm
'

# <worktree> <--git-dir|--git-common-dir> → git rev-parse の絶対パス出力から区切りの LF 1 個だけを除いて REPLY に入れる（パス末尾の改行を消さない）
lanes_git_abs_dir() {
  local out
  out="$(git -C "$1" rev-parse --path-format=absolute "$2" 2>/dev/null && print -n .)" || return 1
  out="${out%.}"
  typeset -g REPLY="${out%$'\n'}"
}

# <worktree> <gitdir> <共通の管理フォルダ> → git の制御ファイルの指紋（子の実行の前後で比べる。1 行 1 項目）。
# 子の実行中に書き換えられると、ランチャがサンドボックス（閉じ込め）の外で回す git（status・後の push・cleanup）が
# 任意のコマンドを動かし得るファイルと参照先（リンクを含む）が対象: worktree の .git ファイル・現在の gitdir / commondir 解決先・
# gitdir の commondir / gitdir / config / config.worktree、共通の config（上の無害な [branch "<名前>"] 節を除いた残り）/
# config.worktree・hooks の中身（下のフォルダも）。
# git は呼ばない（呼ぶ前に比べるため）。中身・値・節名・パスは出さず、英数字（16 進）の項目識別子と指紋（純 ASCII）だけを並べる。
# gitdir と共通の管理フォルダは、子を起動する前に git で確かめた値を渡し、現在の参照経路をたどった実パスとも照合する
lanes_git_ctl_fingerprint() {
  "$LANES_PY" -I -c "$LANES_GIT_COMMON_CONFIG_PY"'
import hashlib, os, pathlib, stat, sys
wt_b = os.fsencode(sys.argv[1])
dotgit = pathlib.Path(sys.argv[1]) / ".git"
gitdir, common = pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
exp_gd = os.path.realpath(os.fsencode(sys.argv[2]))
exp_cm = os.path.realpath(os.fsencode(sys.argv[3]))
cur_gd, cur_cm = resolve_git_dirs_no_git(wt_b, exp_gd)
gd_tok = ("F:" + hashlib.sha256(cur_gd).hexdigest()) if (cur_gd is not None and cur_gd == exp_gd) else ("U:" + os.urandom(16).hex())
cm_tok = ("F:" + hashlib.sha256(cur_cm).hexdigest()) if (cur_cm is not None and cur_cm == exp_cm) else ("U:" + os.urandom(16).hex())
try:
    same_dir = os.path.samefile(gitdir, common)
except OSError:
    same_dir = exp_gd == exp_cm

for raw_k, tok in (
    (b"dotgit", ctl_file_digest(dotgit, False)),
    (b"gitdir", gd_tok),
    (b"gitdir/commondir", ctl_file_digest(gitdir / "commondir", False)),
    (b"commondir", cm_tok),
):
    print(f"{raw_k.hex()}\t{tok}")
items = [
    (b"gitdir/gitdir", gitdir / "gitdir", False),
]
if not same_dir:
    items.extend([
        (b"gitdir/config", gitdir / "config", False),
        (b"gitdir/config.worktree", gitdir / "config.worktree", False),
    ])
items.extend([
    (b"common/config", common / "config", True),
    (b"common/config.worktree", common / "config.worktree", False),
    (b"hooks", common / "hooks", False),
])
for key, p, is_cfg in items:
    print(f"{key.hex()}\t{ctl_file_digest(p, is_cfg)}")
hooks = common / "hooks"
try:
    hooks_st = os.lstat(hooks)
    walk_hooks = stat.S_ISDIR(hooks_st.st_mode)
except OSError:
    walk_hooks = False
if walk_hooks:
    hooks_b = os.fsencode(hooks)
    for root_dir, dirs, files in os.walk(hooks_b):
        dirs.sort()
        for name in sorted(dirs + files):
            full = os.path.join(root_dir, name)
            rel = os.path.relpath(full, hooks_b).replace(os.sep.encode(), b"/")
            key = b"hooks/" + rel
            print(f"{key.hex()}\t{ctl_file_digest(full)}")
' "$1" "$2" "$3"
}

# <前の指紋> <後の指紋> → 変わった制御ファイル・管理フォルダ項目の名前（.git・commondir・gitdir・gitdir の config・config.worktree・
# 共通の config・hooks/…・info/attributes・refs/tags・stash）を・区切りで返す（中身・値・キー・節名・パスは出さない。後の指紋を取得できなかったときは「確認失敗」）。
# hooks 配下のファイルが多くても OS の引数上限（ARG_MAX）に当たらないよう、前後の指紋一覧（ASCII 識別子）は標準入力（NUL 区切り）で渡し、表示名は UTF-8 バイト列で出す。
lanes_git_ctl_changed() {
  print -rn -- "${1-}"$'\0'"${2-}" | "$LANES_PY" -I -c "$LANES_GIT_COMMON_CONFIG_PY"'
import sys

def out(msg):
    sys.stdout.buffer.write((msg + "\n").encode("utf-8"))
    sys.exit(0)

def parse(text):
    if not text or text == "ERROR":
        return None
    rows, order = {}, []
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) != 2 or ":" not in parts[1]:
            return None
        khex, val = parts
        try:
            raw_key = bytes.fromhex(khex)
        except ValueError:
            return None
        label = ctl_key_label(raw_key)
        if label is None:
            return None
        kind = val.split(":", 1)[0]
        rows[raw_key] = (val, kind, label)
        order.append(raw_key)
    return rows, order

chunks = sys.stdin.buffer.read().split(b"\x00")
if len(chunks) != 2:
    out("確認失敗")
try:
    b_text, a_text = chunks[0].decode("ascii"), chunks[1].decode("ascii")
except UnicodeDecodeError:
    out("確認失敗")
b_parsed, a_parsed = parse(b_text), parse(a_text)
if b_parsed is None or a_parsed is None:
    out("確認失敗")
b_rows, b_order = b_parsed
a_rows, a_order = a_parsed
seen = set()
order = []
for k in b_order + a_order:
    if k not in seen:
        seen.add(k)
        order.append(k)
diff = [k for k in order if b_rows.get(k, (None,))[0] != a_rows.get(k, (None,))[0]]
if not diff:
    out("不明")
# hooks フォルダ（や下のサブフォルダ）が不在↔通常フォルダに変わっただけで、その配下に具体的な変更項目があるときは親フォルダ名を省く。
# また worktree の .git ファイル自体が変わったときは、そこから派生する参照先不一致（gitdir、および gitdir/commondir 未変更時の commondir）を .git にまとめる
diff_set = set(diff)
filtered = []
for k in diff:
    if b"dotgit" in diff_set and (k == b"gitdir" or (k == b"commondir" and b"gitdir/commondir" not in diff_set)):
        continue
    b_kind = b_rows[k][1] if k in b_rows else "M"
    a_kind = a_rows[k][1] if k in a_rows else "M"
    if (k == b"hooks" or k.startswith(b"hooks/")) and b_kind in ("M", "D") and a_kind in ("M", "D"):
        prefix = k + b"/"
        if any(other.startswith(prefix) for other in diff):
            continue
    filtered.append(k)
labels = []
for k in (filtered or diff):
    lbl = (a_rows.get(k) or b_rows.get(k))[2]
    if lbl not in labels:
        labels.append(lbl)
if len(labels) > 5:
    labels = labels[:5] + [f"ほか {len(labels) - 5} 件"]
out("・".join(labels))
'
}

# 制御ファイルの変更で早期停止するとき、git を呼ばずに実行の記録（.json）から最後の応答本文を取り出し、
# 閉じていないコード囲みや判定行と紛れないよう各行の頭に「    > 」を付けて .log へ追記する（取れなければ何もしない）。
# <claude|gemini> <src_json> <dst_log>
lanes_quote_last_response() {
  "$LANES_PY" -I - "$1" "$2" "$3" <<'PY_QUOTE_RESP' 2>/dev/null || true
import fcntl, json, os, re, stat, sys
kind, src, dst = sys.argv[1:4]
fd = os.open(src, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
with os.fdopen(fd, "rb") as f:
    if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
        sys.exit(0)
    raw = f.read().decode("utf-8", errors="replace")
resp = ""
if kind == "gemini":
    for line in raw.splitlines():
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if isinstance(d, dict) and d.get("event") == "result":
            r = d.get("result")
            if isinstance(r, dict) and isinstance(r.get("response"), str):
                resp = r["response"]
else:
    result = None
    for line in raw.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if isinstance(d, dict) and d.get("type") == "result":
            result = d
    if result is None:
        try:
            d = json.loads(raw)
            if isinstance(d, dict) and "result" in d:
                result = d
        except ValueError:
            pass
    if isinstance(result, dict) and isinstance(result.get("result"), str):
        resp = result["result"]
if resp.strip():
    quoted = "\n".join("    > " + l for l in re.split(r"\r\n|\r|\n", resp.rstrip("\r\n")))
    parent, name = os.path.split(dst)
    dfd = os.open(parent or ".", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        wfd = os.open(name, os.O_WRONLY | os.O_APPEND | os.O_NOFOLLOW | os.O_NONBLOCK, 0o666, dir_fd=dfd)
    finally:
        os.close(dfd)
    with os.fdopen(wfd, "wb") as out:
        st = os.fstat(out.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1:
            sys.exit(0)
        fcntl.fcntl(out.fileno(), fcntl.F_SETFL, fcntl.fcntl(out.fileno(), fcntl.F_GETFL) & ~os.O_NONBLOCK)
        out.write(("----\n" + quoted + "\n").encode("utf-8"))
PY_QUOTE_RESP
}

# レビュー・QA の子プロセスから git の通信（push・fetch）をできなくする。読み取り専用の役なので通信は要らない。
# GIT_ALLOW_PROTOCOL に実在しない名前だけを入れると、git はすべての通信方式（ssh・https・ローカルのパスの file など）を拒否する。
# この環境変数は git の設定（-c protocol.allow=always など）より優先される。リモート名や pushurl の有無に関係なく効く。
# 子が環境変数そのものを外して git を動かす操作までは防げない（うっかりの push を止めるための仕組み）。
lanes_block_git_transport() {
  export GIT_ALLOW_PROTOCOL="lanes-no-transport"
}

lanes_require_worktree() {
  local wt="$1"
  lanes_python_require "$wt"   # 親の補助処理の Python を作業ツリーの外のものに固定する（上の lanes_python_pin）
  [[ -d "$wt" ]] || lanes_die "worktree が無い: $wt"
  git -C "$wt" rev-parse --is-inside-work-tree >/dev/null 2>&1 || lanes_die "git 作業ツリーじゃない: $wt"
  git -C "$wt" rev-parse --verify -q HEAD >/dev/null 2>&1 || lanes_die "commit が 1 つも無い（HEAD 無し）: $wt"
}

# 指示書が実在する普通のファイルかの判定結果（ok / missing / notreg / unreadable）を受け取り、非 ok なら理由を出して 2 を返す。
lanes_require_prompt_regular_ok() {
  case "$1" in
    ok) return 0 ;;
    missing) ( print -ru2 -- "ERROR: 指示書が無い: $2" ) || true ;;
    notreg)  ( print -ru2 -- "ERROR: 指示書が普通のファイルではない: $2" ) || true ;;
    *)       ( print -ru2 -- "ERROR: 指示書の名前の確認に失敗: $2" ) || true ;;
  esac
  return 2
}

# 渡された指示書から親のリンクを先にたどった実際のパスを 1 回決め、このランチャが logs/ に書く・回転する記録とのぶつかりと、
# 指示書が実在する普通のファイルであることを、どの記録も作る前に確かめて REPLY に実際のパスを入れる（Issue #107）。
# <logdir> <label> <元の prompt 引数> [追加の拡張子 または file:<logs/ 直下の名前>...]
# 共通で確かめる記録: .lanes-records と <label>.{log,evidence.md,pid,done,lock}（prompt.md / dry-run.prompt.md は書くランチャだけで渡す）
# ファイルを open せず（FIFO でも止まらない）、実在時は識別番号（st_dev, st_ino）、未作成時は親を realpath でたどったパスで照合する。
# ぶつかったとき・指示書が無いまたは普通のファイルでないときは、.done を含めファイルを 1 つも作らず・動かさず EXIT:2 で止める。
lanes_require_prompt_name() {
  local logdir="$1" label="$2" raw="$3"; shift 3
  local out="" hit="" state="" rest=""
  if ! out="$("$LANES_PY" -I - "$logdir" "$label" "$raw" "$@" <<'PY'
import errno, os, stat, sys
logdir, label, raw = sys.argv[1:4]
COMMON = ("log", "evidence.md", "pid", "done", "lock")
names = [f"{label}.{s}" for s in COMMON] + [".lanes-records"]
for arg in sys.argv[4:]:
    names.append(arg[5:] if arg.startswith("file:") else f"{label}.{arg}")
names = list(dict.fromkeys(names))
def leaf_path(p):
    s = p.rstrip(os.sep)
    if not s or p.endswith(os.sep):
        return os.path.realpath(p)
    parent, base = os.path.split(s)
    if base in ("", ".", ".."):
        return os.path.realpath(p)
    return os.path.join(os.path.realpath(parent or "."), base)
def inspect_path(p):
    try:
        st = os.stat(p)
        real = (st.st_dev, st.st_ino)
    except OSError:
        real = None
    paths, links, seen, cur = set(), set(), set(), p
    for _ in range(40):
        leaf = leaf_path(cur)
        paths.add(leaf)
        try:
            lst = os.lstat(leaf)
        except OSError:
            break
        key = (lst.st_dev, lst.st_ino)
        links.add(key)
        if key in seen or not stat.S_ISLNK(lst.st_mode):
            break
        seen.add(key)
        try:
            target = os.readlink(leaf)
        except OSError:
            break
        cur = target if os.path.isabs(target) else os.path.join(os.path.dirname(leaf), target)
    final = os.path.realpath(cur)
    paths.add(final)
    return real, links, paths, final
def top_info(p):
    leaf = leaf_path(p)
    try:
        lst = os.lstat(leaf)
        return leaf, (lst.st_dev, lst.st_ino)
    except OSError:
        return leaf, None
def collides(a, b):
    if a[0] is not None and b[0] is not None:
        return a[0] == b[0] or bool(a[1] & b[1])
    return bool((a[1] & b[1]) or (a[2] & b[2]))
p_info = inspect_path(raw)
p_leaf, p_lk = top_info(raw)
direct = None
hits = []
for name in names:
    cand = os.path.join(logdir, name)
    c_info = inspect_path(cand)
    if collides(p_info, c_info):
        hits.append(name)
        if direct is None:
            c_leaf, c_lk = top_info(cand)
            if (c_lk is not None and p_lk is not None and c_lk == p_lk) or (c_lk is None and p_lk is None and c_leaf == p_leaf):
                direct = name
if hits:
    chosen = direct if direct in hits else hits[0]
    sys.stdout.buffer.write(os.fsencode(f"HIT:{chosen}"))
    sys.exit(0)
resolved = p_info[3]
try:
    st = os.stat(raw)
except FileNotFoundError:
    try:
        os.lstat(raw)
        state = "notreg"
    except OSError:
        state = "missing"
except NotADirectoryError:
    state = "missing"
except OSError as e:
    state = "notreg" if e.errno == errno.ELOOP else "unreadable"
else:
    if not stat.S_ISREG(st.st_mode):
        state = "notreg"
    else:
        try:
            rst = os.stat(resolved)
        except OSError:
            state = "unreadable"
        else:
            state = "ok" if stat.S_ISREG(rst.st_mode) and (rst.st_dev, rst.st_ino) == (st.st_dev, st.st_ino) else "unreadable"
sys.stdout.buffer.write(os.fsencode(f"{state}:{resolved}."))
PY
)"; then
    ( print -ru2 -- "ERROR: 指示書の名前の確認に失敗: $raw" ) || true
    exit 2
  fi
  if [[ "$out" == HIT:* ]]; then
    hit="${out#HIT:}"
    ( print -ru2 -- "ERROR: 指示書の名前がランチャの記録（logs/${hit}）とぶつかっている: $raw — 別の名前にする（例: logs/$label-brief.md）" ) || true
    exit 2
  fi
  [[ "$out" == *:* && "$out" == *. ]] || { ( print -ru2 -- "ERROR: 指示書の名前の確認に失敗: $raw" ) || true; exit 2; }
  state="${out%%:*}"; rest="${out#*:}"
  typeset -g REPLY="${rest%.}"
  lanes_require_prompt_regular_ok "$state" "$raw" || exit 2
}

lanes_require_prompt() {
  local p="$1"
  [[ -s "$p" ]] || lanes_die "プロンプトが無いか空: $p"
  local bytes; bytes=$(wc -c < "$p" | tr -d ' ')
  # lanes.env が確かめ済みだが、計算に入れる直前にも数字だけかを見る（lanes.env を差し替えた環境でも値の中身を実行しない）
  [[ "${LANES_PROMPT_MAX_BYTES:-}" == <-> ]] || lanes_die "LANES_PROMPT_MAX_BYTES は整数で書く"
  (( bytes < LANES_PROMPT_MAX_BYTES )) || lanes_die "プロンプトが大きすぎる（${bytes} bytes）。diff を埋め込まず『自分で読め』と指示する"
}

# 既存ログを <name>.prev-<日時>.<ext> に退避。失敗したら止める（黙って上書きしない）
lanes_rotate_log() {
  local f="$1"; [[ -f "$f" || -L "$f" ]] || return 0
  local base="${f:t}" dir="${f:h}" ts dest n=0; ts="$(date +%Y%m%d-%H%M%S)"
  if [[ "$base" == *.* ]]; then dest="$dir/${base%.*}.prev-$ts.${base##*.}"; else dest="$f.prev-$ts"; fi
  while [[ -e "$dest" ]]; do n=$(( n + 1 )); if [[ "$base" == *.* ]]; then dest="$dir/${base%.*}.prev-$ts-$n.${base##*.}"; else dest="$f.prev-$ts-$n"; fi; done   # 同一秒でも上書きしない
  mv "$f" "$dest" || lanes_die "ログ回転に失敗: $f"
}

# ---- ログイン状態の判定（本文はエラー・引数・ログへ一切転記しない。結果は決まった語だけ）----
# Codex: subscription（ChatGPT でログイン）/ apikey（API キーでログイン）/ none（未ログイン）/ unknown（確認できない）
lanes_codex_auth_state() {
  local s rc=0; s="$("$CODEX_BIN" login status < /dev/null 2>&1)" || rc=$?
  # status には API キーの断片が含まれうる。完全一致だけを合格にする。
  if (( rc == 0 )) && [[ "$s" == "Logged in using ChatGPT" ]]; then print subscription
  elif [[ "$s" == *"API key"* || "$s" == *"api key"* || "$s" == *"API Key"* ]]; then print apikey
  elif [[ "$s" == *"Not logged in"* || "$s" == *"not logged in"* ]]; then print none
  else print unknown
  fi
}

# Claude: subscription（claude.ai サブスク）/ apikey（ほかの認証方式）/ none（未ログイン）/ unknown（確認できない）
lanes_claude_auth_state() {
  local s rc=0; s="$("$CLAUDE_BIN" auth status < /dev/null 2>/dev/null)" || rc=$?
  # JSON 本文をプロセス引数へ渡さず、標準入力だけで検査する。
  print -r -- "$s" | "$LANES_PY" -I -c '
import json, sys
rc = int(sys.argv[1])
try:
    d = json.load(sys.stdin)
except Exception:
    print("unknown"); sys.exit(0)
if not isinstance(d, dict):
    print("unknown")
elif d.get("loggedIn") is False:
    print("none")
elif rc != 0 or d.get("loggedIn") is not True:
    print("unknown")
elif d.get("authMethod") == "claude.ai":
    print("subscription")
else:
    print("apikey")
' "$rc" || print unknown
}

# Gemini（agy）: ログインを確かめるサブコマンドが無いので、ログイン情報の置き場所の有無で見る（中身は読まない）
lanes_gemini_auth_state() {
  if [[ -d "$HOME/.gemini/antigravity-cli" ]]; then print subscription; else print none; fi
}

# Gemini（agy）に渡す「読むだけの許可」（permissions.allow）を JSON の配列で出す。引数: 作業ツリー
# 端末の道具をサンドボックスの中だけにした（toolPermission）ので、作業場所の外を読むには承認が要る。ヘッドレスでは承認を聞けず、
# agy はそこで応答なしに終わる。利用者が入れたスキル（~/.gemini/antigravity-cli/skills の直下）だけは読めるようにする。
# - 許可は symlink をたどった実体の場所で判定されるので、実体のフォルダを read_file(<フォルダ>) で書く（その中だけに効く。agy 1.5.20 で確かめた）
# - 入れるのは、実体がフォルダで、直下に SKILL.md があるものだけ。実体が / ・ホーム・agy の設定のフォルダ・スキルのフォルダ・作業ツリーを
#   中に含むもの（広すぎる）、~/.gemini の中でスキルのフォルダの下ではないもの、名前に ( ) , や制御文字があるもの（許可の書き方を壊す）は
#   入れない。比べるのは実体の本当の名前で、大文字・小文字は区別しない（外す側に倒す）。多くても 200 個
# - スキルのフォルダが無い・読めないときは空の配列（今までどおり）
lanes_gemini_read_allow() {
  "$LANES_PY" -I - "$HOME" "${1:-}" <<'PY' || print -r -- '[]'
import fcntl, json, os, sys
def canon(p):   # 実体の本当の名前（macOS では大文字・小文字も実体どおり）。聞けなければ realpath
    try:
        fd = os.open(p, os.O_RDONLY)
        try:
            return os.fsdecode(fcntl.fcntl(fd, fcntl.F_GETPATH, bytes(1024)).split(b"\0", 1)[0])
        finally:
            os.close(fd)
    except (OSError, AttributeError, ValueError):
        return os.path.realpath(p)
def under(child, parent):   # child が parent と同じか、その中か（大文字・小文字は区別しない = 外す側に倒す）
    c, q = child.casefold(), parent.casefold().rstrip(os.sep)
    return c == q or c.startswith(q + os.sep)
home = canon(sys.argv[1]); wt = canon(sys.argv[2]) if sys.argv[2] else ""
gem = canon(os.path.join(home, ".gemini"))
agy = canon(os.path.join(home, ".gemini", "antigravity-cli"))
skills = os.path.join(home, ".gemini", "antigravity-cli", "skills")
skills_real = canon(skills)
rules = []
try:
    names = sorted(os.listdir(skills))
except OSError:
    names = []
for name in names:
    real = canon(os.path.join(skills, name))
    if not os.path.isdir(real) or not os.path.isfile(os.path.join(real, "SKILL.md")):
        continue
    if any(c in real for c in "(),") or any(ord(c) < 32 or ord(c) == 127 for c in real):
        continue
    # 広すぎるもの（/・ホーム・agy の設定のフォルダ・スキルのフォルダ・作業ツリーを含む）と、
    # ~/.gemini の中でスキルのフォルダの下ではないもの（ログインの情報などがある）は入れない
    if real == os.sep or under(home, real) or under(agy, real) or under(skills_real, real) or (wt and under(wt, real)):
        continue
    if under(real, gem) and not under(real, skills_real):
        continue
    rule = f"read_file({real})"
    if rule not in rules:
        rules.append(rule)
    if len(rules) >= 200:
        break
sys.stdout.buffer.write((json.dumps(rules, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))
PY
}

# Codex: ChatGPT サブスクでログインしているときだけ通す
lanes_check_codex_subscription() {
  lanes_resolve_bin CODEX_BIN codex
  [[ "$(lanes_codex_auth_state)" == subscription ]] || lanes_die "Codex の ChatGPT サブスク認証を確認できない → 起動禁止（codex login で ChatGPT にログインする。API キーは不可）"
}

# Claude: claude.ai サブスクでログインしているときだけ通す
lanes_check_claude_subscription() {
  lanes_resolve_bin CLAUDE_BIN claude
  local st; st="$(lanes_claude_auth_state)"
  [[ "$st" == unknown ]] && lanes_die "Claude のサブスク認証を確認できない → 起動禁止"
  [[ "$st" == subscription ]] || lanes_die "Claude が claude.ai サブスクでログインしていない → 起動禁止"
}

# <worktree>: 実行場所の設定も含めて列挙し、全 MCP を無効化する引数配列を返す。
# 呼び出し: lanes_codex_no_mcp_args "$wt"; cmd=("$CODEX_BIN" exec "${LANES_CODEX_NO_MCP_ARGS[@]}" ...)
# 設定本文と stderr はメモリ内でのみ扱う。失敗時は詳細を転記せず起動を拒否する。
lanes_codex_no_mcp_args() {
  (( $# == 1 )) && [[ -d "$1" ]] || lanes_die "MCP の確認対象 worktree を 1 つ指定すること"
  lanes_resolve_bin CODEX_BIN codex
  local overrides item
  overrides="$("$LANES_PY" -I - "$CODEX_BIN" "$1" <<'PY'
import json, re, subprocess, sys
def servers(args):
    p = subprocess.run([sys.argv[1], *args, "mcp", "list", "--json"],
                       cwd=sys.argv[2], stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=30)
    if p.returncode:
        raise ValueError()
    result = json.loads(p.stdout)
    if not isinstance(result, list) or any(
        not isinstance(s, dict) or not isinstance(s.get("name"), str)
        or not re.fullmatch(r"[A-Za-z0-9_-]+", s["name"])
        or not isinstance(s.get("enabled"), bool)
        or not isinstance(s.get("transport"), dict)
        or s["transport"].get("type") not in ("stdio", "streamable_http") for s in result
    ):
        raise ValueError()
    return result
try:
    values = ["features.apps=false"]
    base = servers(["-c", values[0]])
    for server in base:
        prefix = "mcp_servers." + server["name"]
        values.append(prefix + ".enabled=false")
        # 動的追加された stdio 接続は enabled だけだと不完全な設定になる。
        # 元のコマンド・引数・接続情報は転記せず、安全なダミーで設定の型を満たす。
        if server["transport"]["type"] == "stdio":
            values.append(prefix + '.command="/usr/bin/false"')
    args = [part for value in values for part in ("-c", value)]
    if any(s["enabled"] for s in servers(args)):
        raise ValueError()
    print("\n".join(values))
except Exception:
    sys.exit(1)
PY
)" || lanes_die "Codex の MCP 無効化を確認できない → 起動禁止"
  typeset -ga LANES_CODEX_NO_MCP_ARGS=()
  for item in "${(@f)overrides}"; do LANES_CODEX_NO_MCP_ARGS+=(-c "$item"); done
}

# Gemini（Antigravity CLI / agy）: サブスクのアカウントログインだけで動かす。
# API キー・ADC（アプリケーションのデフォルト認証）経由へ逸らす env を外し、ログイン情報の有無を確かめる（中身は読まない）
lanes_check_gemini_subscription() {
  lanes_resolve_bin GEMINI_BIN agy
  unset AGY_ADC_AUTH GOOGLE_APPLICATION_CREDENTIALS GOOGLE_GENAI_USE_VERTEXAI GOOGLE_CLOUD_PROJECT
  [[ "$(lanes_gemini_auth_state)" == subscription ]] || lanes_die "agy のログイン情報が無い（~/.gemini/antigravity-cli）→ 起動禁止。対話モードの agy でサブスクのアカウントにログインする"
}

# 「枝 @ HEAD (origin/<統合先の枝> @ SHA)」。統合先は LANES_BASE_BRANCH
lanes_git_summary() {
  local wt="$1" br head base ref="origin/${LANES_BASE_BRANCH:-develop}"
  br="$(git -C "$wt" branch --show-current 2>/dev/null)"; [[ -n "$br" ]] || br="(detached)"
  head="$(git -C "$wt" rev-parse --short=12 HEAD 2>/dev/null || echo '?')"
  base="$(git -C "$wt" rev-parse --short=12 --end-of-options "$ref" 2>/dev/null || echo '?')"
  print -- "$br @ $head ($ref @ $base)"
}

# 判定・指摘数は同じ解析器で読む。コード例・引用・表を判定として採用しない。
# P0/P1（P2 も従来どおり）は CLEAN より優先。自由文だけの「問題なし」は完了の証拠にならない。
# NONE の呼び出し側は EXIT:3 等の非正常終了へ変換する（解析関数自体は文字列を返す）。
# 対象の作業ツリーに、必須検証（typecheck / lint / unit）の仕組みがあるかを機械的に見る。
# レビュー役が「該当なし（未導入）」（NA）と書いても、仕組みがある項目なら判定でその NA を受け付けない（自己申告だけを根拠にしない）。
# 出力（スペース区切り）: typecheck / lint / unit … package.json の scripts にその項目がある
#                        all … LANES_CHECK_CMD が設定されているか .lanes/check.sh がある（3 項目すべてを NA にはできない）
# 判定の呼び出し（lanes_parse_review）の前に LANES_CHECKS_PRESENT へ入れて渡す。中身（scripts の本文）は出さない
lanes_checks_present() {   # <worktree>
  "$LANES_PY" -I - "$1" <<'PYCHECKS'
import json, os, sys
wt = sys.argv[1]
try:
    with open(os.path.join(wt, "package.json"), encoding="utf-8") as f:
        scripts = json.load(f).get("scripts") or {}
except (OSError, ValueError, AttributeError):
    scripts = {}
if not isinstance(scripts, dict):
    scripts = {}
def has(*names):
    # npm init の既定（"no test specified" で失敗するだけの test）は仕組みとして数えない
    return any(isinstance(scripts.get(n), str) and scripts[n].strip() and "no test specified" not in scripts[n] for n in names)
out = []
if has("typecheck", "type-check", "typecheck:all", "check-types", "tsc"): out.append("typecheck")
if has("lint"): out.append("lint")
if has("test", "test:unit", "unit", "test:ci"): out.append("unit")
if os.environ.get("LANES_CHECK_CMD", "").strip() or os.path.isfile(os.path.join(wt, ".lanes", "check.sh")): out.append("all")
print(" ".join(out))
PYCHECKS
}

# review は extract と同じ判定に「整形前の元の本文の最後の空でない行が VERDICT 行そのものでなければ NONE」を足したもの（Claude・Gemini のレビューランチャが使う。
# Codex のレビューは完了証明が最終判断の代わりなので codex を使う。実装・QA の自己申告は extract のまま）
lanes_parse_review() {   # <log> <extract|review|infer|codex|checks|resolved|resolved_blocking|followups|P0|P1|P2|P3> [完了証明]
  "$LANES_PY" -I - "$1" "$2" "${3:-}" "${LANES_REVIEW_CHECKS_REUSED:-0}" <<'PYREVIEW'
import hashlib, json, os, pathlib, re, sys
mode = sys.argv[2]
# 必須検証を親の chk-run.sh の記録で済ませたレビュー。未実施・省略の報告は不足に数えず、失敗の報告だけ不足にする
reused = len(sys.argv) > 4 and sys.argv[4] == "1"
# 完了証明のハッシュは書き手（codex-review-output.py）と同じくバイト列で取る。
# read_text の改行変換（\r → \n）を挟むと、完了していても照合が外れる。
try:
    raw_bytes = pathlib.Path(sys.argv[1]).read_bytes()
    raw = raw_bytes.decode("utf-8")
except (OSError, UnicodeError):
    raw_bytes, raw = b"", ""
# 本文の入口の規約（判定・指摘数・解消宣言・検証結果のすべてに効く。決めるのはここ 1 か所）:
# - 行は \n・\r\n・\r だけで分ける（Markdown と同じ。splitlines は \v・\f・U+2028 なども区切りにするので、
#   字下げしたコード例の行の途中から、判定行が始まったように見えてしまう）
# - 字下げの幅は、空白を 1 桁、タブを次の 4 の倍数の桁までとして数え、幅 4 以上の行はコード例として解析しない
#   （「空白 2 個＋タブ」も 4 桁。空白を除いた中身が判定行に見えても採用しない。前後 1〜3 個の空白なら今までどおり読む）
raw_lines = re.split(r"\r\n|\r|\n", raw)
def indent_width(line):
    w = 0
    for ch in line:
        if ch == " ":
            w += 1
        elif ch == "\t":
            w += 4 - w % 4
        else:
            break
    return w
def advance_cols(text, col=0):
    for ch in text:
        if ch == " ":
            col += 1
        elif ch == "\t":
            col += 4 - col % 4
        else:
            break
    return col
lines, validation_lines, accepted_at, in_fence, fence, width, fence_indent = [], [], [], {}, None, 0, 0
for i, line in enumerate(raw_lines):
    stripped = line.strip()
    marker = re.match(r"^(`{3,}|~{3,})(.*)$", stripped)
    if marker:
        token, suffix = marker.groups()
        if fence is None:
            fence, width, fence_indent = token[0], len(token), indent_width(line)
        elif token[0] == fence and len(token) >= width and not suffix.strip():
            fence = None
        else:
            in_fence[i] = fence_indent
        continue
    if fence is not None:
        in_fence[i] = fence_indent
        continue
    if indent_width(line) >= 4 or stripped.startswith(">"):
        continue
    if stripped.startswith("|"):
        # 表の判定文字列は採用しないが、テンプレ指定の検証結果表は不足の判定に使う。
        cells = [cell.strip().strip("*`") for cell in stripped.strip("|").split("|")]
        if len(cells) >= 2:
            validation_lines.append(cells[0] + ": " + " ".join(cells[1:]))
        continue
    if stripped:
        lines.append(stripped)
        validation_lines.append(stripped)
        accepted_at.append(i)
findings = [0, 0, 0, 0]
verdicts = []
blocks = []
block = None
sev_pat = "(?P<mark>" + "|".join(
    rf"{o}P[0-3](?:-[0-9]+)?(?:[・:：\s（]\s*[^{c}`\s][^{c}`]*)?{c}"
    for o, c in ((r"\[", r"\]"), ("［", "］"), ("【", "】"))
) + "|P[0-3])"
# 行内コードは CommonMark と同じく、開きのバッククォートの並びと同じ長さの並び（直後に ` が続かないもの）だけを閉じとし、
# 中身の前後に空白が 1 つずつあるときだけそれを外す。重大度の形は ` を含まないので、重大度（と空白 1 つ）の直後が開きと同じ長さの
# 並びでなければ、中身にほかの文字や ` が混ざるか閉じが無いかのどちらかで、どちらも数えない（後ろを探し回らない）
code_sev_re = re.compile(r"^(?P<tick>`+)(?P<pad> ?)" + sev_pat + r"(?P=pad)(?P=tick)(?!`)")
plain_sev_re = re.compile(r"^" + sev_pat)
wrap_re = re.compile(r"^[*_]*")
alnum_re = re.compile(r"^[A-Za-z0-9]")
in_sev_re = re.compile(r"^P[0-3](?:-[0-9]+)?")
none_words = ("該当なし", "指摘なし", "なし", "無し", "None", "none", "0 件", "0件")
def skip_ws(s, pos):
    n = len(s)
    while pos < n and s[pos].isspace():
        pos += 1
    return pos
def read_paren(s, pos):
    # 開き丸括弧（半角 (・全角 （）から同じ種類の閉じまでをスタックで 1 回だけ読む。
    # 対にならない場合や、中に空白・丸括弧以外の文字が無い空括弧（none() など）は注記としない。
    stack = [")" if s[pos] == "(" else "）"]
    has_body = False
    i = pos + 1
    n = len(s)
    while i < n:
        ch = s[i]
        if ch == "(":
            stack.append(")")
        elif ch == "（":
            stack.append("）")
        elif ch in (")", "）"):
            if stack[-1] != ch:
                return None
            stack.pop()
            if not stack:
                return i + 1 if has_body else None
        elif not ch.isspace():
            has_body = True
        i += 1
    return None
def read_none_post(s, pos, has_dot=False, has_note=False):
    # 語の後ろの句点（。・.）高々 1 個と丸括弧の注記高々 1 個を順不同で読む。
    n = len(s)
    for _ in range(2):
        if not has_dot and pos < n and s[pos] in ("。", "."):
            pos += 1
            has_dot = True
            continue
        j = skip_ws(s, pos)
        if not has_note and j < n and s[j] in ("(", "（"):
            end = read_paren(s, j)
            if end is None:
                return None
            pos = end
            has_note = True
            continue
        break
    return pos, has_dot, has_note
def consume_close(s, pos, close_need):
    # 未閉鎖の強調（内側から外側の順）のうち現在位置で閉じた内側の対だけを消費し、残りの開きを後ろへ引き継ぐ。
    # ただし末尾に消費した _ の連続の直後が ASCII 英数字（_none など）のときは識別子の一部として消費しない。
    n = len(s)
    k = 0
    limit = min(len(close_need), n - pos)
    while k < limit and s[pos + k] == close_need[k]:
        k += 1
    if k > 0 and s[pos + k - 1] == "_":
        u = pos + k
        while u < n and s[u] == "_":
            u += 1
        if u < n and alnum_re.match(s[u]):
            while k > 0 and s[pos + k - 1] == "_":
                k -= 1
    return pos + k, close_need[k:]
def parse_none_body(s, pos, lead_close, allow_dot_sep=False):
    # 区切り → 語の前の強調開き → 語 → 句点・注記（順不同で各々高々 1 個）→ 残りの対の強調閉じ → 空白 → 終端を 1 回で読む。
    n = len(s)
    if allow_dot_sep and pos < n and s[pos] == "・":
        pos = skip_ws(s, pos + 1)
    else:
        pos = skip_ws(s, pos)
        if pos < n and s[pos] in (":", "："):
            pos, lead_close = consume_close(s, pos + 1, lead_close)
            pos = skip_ws(s, pos)
    em_start = pos
    while pos < n and s[pos] in ("*", "_"):
        pos += 1
    word_open = s[em_start:pos]
    matched = ""
    for w in none_words:
        if s.startswith(w, pos):
            matched = w
            break
    if not matched:
        return None
    pos += len(matched)
    res = read_none_post(s, pos, False, False)
    if res is None:
        return None
    pos, has_dot, has_note = res
    need_close = word_open[::-1] + lead_close
    if not s.startswith(need_close, pos):
        return None
    pos = skip_ws(s, pos + len(need_close))
    return (has_dot, has_note) if pos == n else None
def is_none_marker(lead, inner, tail):
    lead_close = lead[::-1]
    if inner:
        res = parse_none_body(inner, 0, "", allow_dot_sep=True)
        if res is None:
            return False
        has_dot, has_note = res
        pos, lead_close = consume_close(tail, 0, lead_close)
        res2 = read_none_post(tail, pos, has_dot, has_note)
        if res2 is None:
            return False
        pos, _, _ = res2
        if not tail.startswith(lead_close, pos):
            return False
        return skip_ws(tail, pos + len(lead_close)) == len(tail)
    pos, lead_close = consume_close(tail, 0, lead_close)
    return parse_none_body(tail, pos, lead_close, allow_dot_sep=False) is not None
head_re = re.compile(r"^(#{1,6})\s+")
end_scope_re = re.compile(r"^(?:[-*+]\s+)?(?:VERDICT:|----)")
# 各行の重大度を決めたうえで、「重大度の印があった」事実（markeds）は残したまま、「なし」の印（語と高々 1 個ずつの句点・丸括弧注記・
# 対の強調閉じだけの行）と、まとめの見出し（同じか浅い見出し・VERDICT:・----・本文末尾までの範囲に同じ重大度として数える行が他にある見出し）を
# 件数と新しい後回し塊の開始（levels）から除外する。
levels = []
markeds = []
active_headings = []
for idx, line in enumerate(lines):
    hm = head_re.match(line)
    if hm:
        depth = len(hm[1])
        while active_headings and active_headings[-1][1] >= depth:
            active_headings.pop()
    elif end_scope_re.match(line):
        active_headings.clear()
    # 箇条書き・番号・見出し（#〜######）を外した行頭から強調の開き（*・_）を 1 回だけ切り出し、続けて ` があれば、開きと同じ長さの
    # バッククォートの並びで閉じるまでを行内コードとして文字どおりに扱う（中身がちょうど P0〜P3 または括弧つき重大度のときだけ採用し、
    # `P2*`・`_P1`・`[P2]``field` などの型名や識別子は数えない）。
    # 括弧つき（[P0]〜[P3]・［P0］〜［P3］・【P0】〜【P3】、および -数字 の番号や区切り ・ : ： 空白 （ と説明が続く形）はそのまま、角括弧なしの P0〜P3 は
    # 閉じ強調（*・_）を 1 回切り出した直後がコロン :・：（先頭に強調が無いときは閉じ強調も無し）か対応する太字の閉じ **・__ のときだけ数える。
    # ただし閉じ強調が _ だけでできていて（__・___）、その直後に英数字が続くもの（__P2__internal など）は識別子の続きとして数えない
    # （閉じ強調に * が入る形は数える。件数と followups の塊を同じ 1 か所の判定で決める）。
    content = re.sub(r"^(?:[-*+]|[0-9]+[.)]|#{1,6})\s+", "", line)
    lead = wrap_re.match(content)[0]
    rest = content[len(lead):]
    tag = (code_sev_re if rest.startswith("`") else plain_sev_re).match(rest)
    level = None
    marked = False
    if tag:
        mark, tail = tag["mark"], rest[tag.end():]
        inner = ""
        if len(mark) > 2:
            level = int(mark[2])
            inner = mark[1 + in_sev_re.match(mark[1:-1]).end():-1]
        else:
            close = wrap_re.match(tail)[0]
            after = tail[len(close):]
            if ((after[:1] in (":", "：") and (lead or not close))
                    or ("**" in lead and "**" in close)
                    or ("__" in lead and "__" in close and ("*" in close or not alnum_re.match(after)))):
                level = int(mark[1])
        if level is not None:
            marked = True
            if is_none_marker(lead, inner, tail):
                level = None
    if level is not None:
        for h_idx, _, h_level in active_headings:
            if h_level == level:
                levels[h_idx] = None
    levels.append(level)
    markeds.append(marked)
    if hm and level is not None:
        active_headings.append((idx, len(hm[1]), level))
# 合格の候補（CLEAN・PASS）は、元の行に空白とタブ以外の空白類（\v・\f・U+2028・U+2029 などの行区切り文字や、
# 全角空白・ノーブレークスペースなど）があれば採用しない（「VERDICT:」と「CLEAN」の間・行頭・行末・飾りの前後と内側のどれでも、
# 同じ 1 つの条件で外し、review 経路の空白規則と揃える）。ただし「候補があった」事実は元の行番号とともに残し（None）、
# 成功文からの CLEAN 推定と末尾の照合をすり抜けさせない。
# 候補の検出自体は line.strip() で行い、NEEDS_FIX は行区切りの文字や全角空白等で囲まれていても今までどおり拾う（厳しい側の仕様）。
for line, at, level, marked in zip(lines, accepted_at, levels, markeds):
    if level is not None:
        findings[level] += 1
        if block is not None:
            block[1] = at
        if level >= 2:
            block = [at, len(raw_lines)]
            blocks.append(block)
        else:
            block = None
    elif block is not None and (marked or re.match(r"^(?:[-*+]\s+)?(?:VERDICT:|#{1,6}\s|----)", line)):
        block[1] = at
        block = None
    # 番号付きリストの判定例は採用しない。従来の箇条書き・太字・行内コードは許可する。
    candidate = re.sub(r"^[-*+]\s+", "", line)
    for wrapper in ("**", "`"):
        if candidate.startswith(wrapper) and candidate.endswith(wrapper):
            candidate = candidate[len(wrapper):-len(wrapper)].strip()
    match = re.fullmatch(r"VERDICT:\s*(CLEAN|NEEDS_FIX|PASS)", candidate)
    if match:
        rejected = match[1] != "NEEDS_FIX" and any(ch.isspace() and ch not in " \t" for ch in raw_lines[at])
        verdicts.append((at, None if rejected else ("CLEAN" if match[1] == "PASS" else match[1])))
if re.fullmatch(r"P[0-3]", mode):
    print(findings[int(mode[1])])
    sys.exit(0)
if mode == "followups":
    # 塊の始まりと終わりは判定と同じ行番号で決め、中身は元の行（字下げ・入れ子・コードの囲み・引用・表・途中の空行）から写す。
    # - 箇条書きの指摘は、囲みの外で空行の後にその項目の本文開始桁（元の本文の桁）より浅い空でない行が来たら、その手前で写すのをやめる。
    # - 1 行目が 1〜3 桁字下げされていれば塊全体を左へ寄せる。このとき 1 行目と囲みの外の箇条書き行（箇条書き指摘で元の字下げが項目本文の桁+4
    #   以上のコード行を除く）は、記号直後の空白・タブを元の本文の桁で数えた幅の空白に直してから左へ寄せ、項目本文の開始桁が「元の桁 - drop」に
    #   なるようにする（drop=0 と囲みの中の行は変えない）。
    #   コードの囲みの中はその開きの字下げ幅までを外側、その先をコード自身として分けて外側だけを max(0, 外側の幅 - drop) にそろえる。
    # - 判定側ではその塊の終わりで囲みが閉じているのに、票に書く行（切り詰め・左寄せ・末尾空行除去の後）の上で開きより 4 桁以上深い閉じ記号を
    #   閉じに数えない数え方（箇条書き指摘では、項目の中で開いた囲みはその項目の本文開始桁より浅い空でない行で項目ごと閉じたと数える）で
    #   開いたままなら、その開き行と同じ字下げ・同じ記号と長さの閉じ行を 1 行足す。
    if not blocks:
        sys.exit(1)
    bullet_re = re.compile(r"^([ \t]*)([-*+]|[0-9]+[.)])([ \t]+)(.*)$")
    def dedent(i, drop, item_col=None, is_first=False):
        s = raw_lines[i]
        if not drop:
            return s.strip() if is_first else s
        limit = in_fence.get(i)
        if limit is None:
            m = bullet_re.match(s)
            if m:
                lead, mk, ws, rest = m.groups()
                w0 = advance_cols(lead)
                if is_first or item_col is None or w0 < item_col + 4:
                    col = w0 + len(mk)
                    end_col = advance_cols(ws, col)
                    if is_first:
                        rest = rest.rstrip()
                    return " " * max(0, w0 - drop) + mk + " " * (end_col - col) + rest
            return s.strip() if is_first else " " * max(0, indent_width(s) - drop) + s.lstrip(" \t")
        w = carry = pos = 0
        while pos < len(s) and w < limit:
            if s[pos] == " ":
                w += 1
            elif s[pos] == "\t":
                step = 4 - w % 4
                if w + step <= limit:
                    w += step
                else:
                    carry = w + step - limit
                    w = limit
            else:
                break
            pos += 1
        return " " * (max(0, w - drop) + carry) + s[pos:]
    saved = []
    for start, end in blocks:
        s0 = raw_lines[start]
        drop = indent_width(s0)
        m0 = bullet_re.match(s0)
        item_col = advance_cols(m0[3], advance_cols(m0[1]) + len(m0[2])) if m0 else None
        cut = end
        if item_col is not None:
            saw_blank = False
            for i in range(start + 1, end):
                if i in in_fence:
                    continue
                if not raw_lines[i].strip(" \t"):
                    saw_blank = True
                elif saw_blank and indent_width(raw_lines[i]) < item_col:
                    cut = i
                    break
                else:
                    saw_blank = False
        body = [dedent(start, drop, item_col, True)] + [dedent(i, drop, item_col) for i in range(start + 1, cut)]
        while len(body) > 1 and not body[-1].strip():
            body.pop()
        if cut < len(raw_lines) or fence is None:
            body_col = None if item_col is None else item_col - drop
            dfence, dwidth, dindent, dlead, dshallow = None, 0, 0, "", False
            for k, ln in enumerate(body[1:], 1):
                w = indent_width(ln)
                mk = re.match(r"^(`{3,}|~{3,})(.*)$", ln.strip())
                if dfence is not None:
                    if mk and mk[1][0] == dfence and len(mk[1]) >= dwidth and not mk[2].strip():
                        if w < dindent + 4 or dshallow:
                            dfence = None
                        continue
                    if body_col is not None and dindent >= body_col and ln.strip(" \t") and w < body_col:
                        if (start + k) not in in_fence:
                            dfence = None
                        else:
                            dshallow = True
                if dfence is None and mk:
                    dfence, dwidth, dindent, dlead, dshallow = mk[1][0], len(mk[1]), w, re.match(r"[ \t]*", ln)[0], False
            if dfence is not None and not dshallow:
                body.append(dlead + dfence * dwidth)
        saved.append("\n".join(body))
    sys.stdout.buffer.write(("\n\n".join(saved) + "\n").encode("utf-8"))
    sys.exit(0)
# 前回の未解決指摘の解消宣言は、コードの囲み・引用・表の外の独立行だけを採用する。
# 同じ宣言の NO が 1 行でもある場合や、コードの囲みが閉じていない場合は解消扱いにしない。
if mode in ("resolved", "resolved_blocking"):
    tag = "RESOLVED_PREVIOUS_FINDINGS" if mode == "resolved" else "RESOLVED_PREVIOUS_BLOCKING"
    matches = [re.fullmatch(rf"{tag}:[ \t]*(YES|NO)", line) for line in lines]
    decls = [m[1] for m in matches if m]
    print("YES" if decls and all(v == "YES" for v in decls) and fence is None else "NO")
    sys.exit(0)
text = "\n".join(lines)
# 「確認できなかった点はない」のように、直後で否定された言い回しはレビュー不能の報告として扱わない。
# 「…ないとは言えない」「…ないわけではない」「…ないか」のような打ち消し・疑問は否定として扱わない（安全側）。
ja_negated = (r"(?![ \t]*(?:点|こと|もの|箇所|項目|部分|範囲)?[ \t]*(?:は|も)?[ \t]*(?:ない|無い|なし|無し|ありません|ございません)"
              r"(?![ \t]*(?:とは|と言|といえ|わけ|か|かも|のでは)))")
unavailable = re.search(
    r"(?:レビュー|review).{0,40}(?:できません|できなかった|できない|できず|行えません|行えなかった|行えない|未実施|未完了)" + ja_negated +
    r"|(?:unable to|could not|cannot|failed to)\s+(?:complete |perform |run )?(?:the )?review"
    r"|review (?:was not|not) (?:performed|completed)"
    r"|review (?:was )?(?:interrupted|aborted|incomplete)"
    r"|(?:レビュー|review).{0,40}(?:中断|途中終了)" + ja_negated, text, re.I)
# 指摘の重大度とは別に、必須検証が完了したかを判定する。
# build はレビュー段階では回さない（統合先（LANES_BASE_BRANCH）に入れる直前の最終 head の chk-run と CI で 1 回だけ担保）。
# build だけの「未実施・省略」は正当な報告として受理し、build の「失敗」と、他の項目の未実施は従来どおり不足とする。
# 対象リポジトリにその仕組み自体が無い項目は、成功行で NA（該当なし（未導入））として受理する。本文の「該当なし（未導入）」は未実施に数えない。
build_name = r"(?:build|ビルド)"
check_name = r"(?:typecheck|型検査|型チェック|lint|unit(?:[ \t]+tests?)?|単体テスト|build|ビルド)"
check_group = check_name + r"(?:[ \t]*(?:[/・、,&]|and)[ \t]*" + check_name + r")*"
not_checked = r"(?:未実施|未実行|未完了|未検証|省略|できません|できなかった|できない|できず|行っていない|実行していない|失敗|not (?:run|performed|executed|completed)|skip(?:ped)?|fail(?:ed)?|pending|blocked)"
build_failed = r"(?:失敗|fail(?:ed)?)"
# 指摘の説明（例: ビルド失敗時の処理）や、省略を許可された E2E は状態報告と区別する。
missing_re = re.compile(
    r"^(?:[-*+][ \t]+)?(?P<group>" + check_group + r"|必須検証|検証)[ \t]*(?:は|が|を|に)?[ \t]*[:：]?[ \t]*"
    + r"(?P<state>" + not_checked + r")(?=[ \t]*(?:[。.!（(]|$))"
    + r"|^(?:[-*+][ \t]+)?(?:did not|could not|cannot|unable to)[ \t]+(?:run|execute|complete)[ \t]+(?P<name>" + check_name + r")",
    re.I | re.M)
def is_build_only(names):
    parts = [p for p in re.split(r"[ \t]*(?:[/・、,&]|and)[ \t]*", names or "", flags=re.I) if p]
    return bool(parts) and all(re.fullmatch(build_name, p, re.I) for p in parts)
def counts_as_missing(m):
    if reused:
        return m["group"] is not None and re.fullmatch(build_failed, m["state"], re.I) is not None
    if m["group"] is not None:
        return not (is_build_only(m["group"]) and not re.fullmatch(build_failed, m["state"], re.I))
    return not is_build_only(m["name"])
# 項目名の太字・行内コード（`**lint**: 未実施`、`` `lint`: 該当なし ``）は、表のセルと同じく飾りを外してから判定する。
validation_text = "\n".join(re.sub(r"\*\*|`", "", line) for line in validation_lines)
checks_missing = any(counts_as_missing(m) for m in missing_re.finditer(validation_text))
check_lines = [line for line in lines if line.startswith("CHECKS:")]
# 該当なし（NA）の自己申告を、ランチャが機械的に見た仕組みの有無（LANES_CHECKS_PRESENT。lanes_checks_present）と突き合わせる。
# 仕組みがある項目の NA、汎用の仕組み（LANES_CHECK_CMD・.lanes/check.sh）があるのに 3 項目すべて NA は、未実施と同じ扱い。
present = set(os.environ.get("LANES_CHECKS_PRESENT", "").split())
def canon(name):
    if re.fullmatch(r"typecheck|型検査|型チェック", name, re.I): return "typecheck"
    if re.fullmatch(r"lint", name, re.I): return "lint"
    if re.fullmatch(r"unit(?:[ \t]+tests?)?|単体テスト", name, re.I): return "unit"
    return ""
na_items = set()
for line in check_lines:
    na_items |= set(re.findall(r"\b(typecheck|lint|unit)=NA\b", line))
na_re = re.compile(r"^(?:[-*+][ \t]+)?(?P<group>" + check_group + r")[ \t]*(?:は|が)?[ \t]*[:：]?[ \t]*(?:該当なし|N/?A\b|未導入|導入されていない|導入していない|仕組みが(?:無い|ない|ありません))", re.I | re.M)
for m in na_re.finditer(validation_text):
    for part in re.split(r"[ \t]*(?:[/・、,&]|and)[ \t]*", m["group"], flags=re.I):
        if canon(part): na_items.add(canon(part))
na_blocked = bool(na_items & present) or ("all" in present and {"typecheck", "lint", "unit"} <= na_items)
checks_complete = (len(check_lines) == 1
                   and re.fullmatch(r"CHECKS: typecheck=(?:PASS|NA) lint=(?:PASS|NA) unit=(?:PASS|NA) build=(?:PASS|SKIP)", check_lines[0]) is not None
                   and not checks_missing and not na_blocked and fence is None)
if reused:
    # 成功行は求めない（記録で済んでいる）。NA の自己申告も問わない。成功行に FAIL があれば失敗の報告として扱う
    checks_missing = checks_missing or any(re.search(r"=FAIL\b", line) for line in check_lines)
    na_blocked = False
    checks_complete = not checks_missing and fence is None
if mode == "checks":
    print("COMPLETE" if checks_complete else "INCOMPLETE")
    sys.exit(0)
completed = False
if mode == "codex" and sys.argv[3]:
    try:
        proof = json.loads(pathlib.Path(sys.argv[3]).read_text(encoding="utf-8"))
        completed = isinstance(proof, dict) and proof.get("completed") is True and proof.get("sha256") == hashlib.sha256(raw_bytes).hexdigest()
    except (OSError, ValueError, AttributeError):
        pass
# Codex は完了イベントと最終本文を別々に返す。肯定の成功文も両方揃う場合だけ採用する。
success = re.search(
    r"\bno (?:actionable )?(?:issues|bugs|findings) (?:were )?(?:found|identified)\b"
    r"|\bdid not find any (?:discrete, actionable )?(?:bugs|issues)\b"
    r"|(?:修正が必要な(?:具体的な)?(?:不具合|問題)|新たな不具合|変更に問題|不具合|問題)は?"
    r"(?:確認できなかった|見つかりませんでした|見つからなかった)", text, re.I)
explicit = bool(verdicts) and verdicts[-1][1] is not None and verdicts[-1][0] == accepted_at[-1]
# Codex の CLI は、指摘があると、本文（判定行で終わる）の後ろへ自分で見出しと指摘一覧を付ける（Issue #108）。
# 見出しは指摘の数で決まり、1 件だけなら「Review comment:」、2 件以上なら「Full review comments:」。
# 完了証明と一致した本文で（completed。証明つきの codex だけ）、判定行の候補が本文全体に 1 つだけ・その元の行がちょうど VERDICT: CLEAN・その後ろが
# 本文の終わりまで決まった形の P3 だけの一覧であるときに限り、判定行が最後の行にあるのと同じに扱う。形が少しでも違えば認めない（今までどおり NONE）。
# - 見出し: 項目の数に合うほうだけ。合わなければ、一覧が欠けたか別の文章が混ざった疑いとして認めない
# - 項目: 「- [P3] 題 — パス:開始-終了」の 1 行と、空白ちょうど 2 個で始まる普通の文が 1 行以上。項目の間は空行 1 つ。
#   囲み・引用・表・字下げ 4 以上は上の解析が読み飛ばす（重い指摘や判定が隠れうる）ので認めない。箇条書き・番号・見出しで始まる説明も、別の指摘と紛れるので認めない
# - 一覧の中に、合否の材料として読む印（VERDICT:・CHECKS:・RESOLVED_PREVIOUS_・括弧つきの P0〜P2）があれば、行の途中でも認めない
p3_item_re = re.compile(r"- \[P3\] \S(?:[^\n]*\S)? — \S[^\n—]*:[0-9]+-[0-9]+"
                        r"(?:\n  (?!```|~~~|[>|]|(?:[-*+]|[0-9]+[.)]|#{1,6})\s)\S[^\n]*)+")
list_mark_re = re.compile(r"(?i:verdict)[*_`\s]*[:：]|CHECKS:|RESOLVED_PREVIOUS_|[\[［【]P[0-2]")
listed = False
if completed and len(verdicts) == 1:
    head, _, rest = "\n".join(raw_lines[verdicts[0][0]:]).rstrip("\n").partition("\n\n")
    title, _, body = rest.partition("\n\n")
    items = body.split("\n\n")
    listed = (head == "VERDICT: CLEAN" and title == ("Review comment:" if len(items) == 1 else "Full review comments:")
              and list_mark_re.search(body) is None and all(p3_item_re.fullmatch(item) for item in items))
# レビュー役（Claude・Gemini）の最終判断は、整形前の元の本文の最後の空でない行が
# `VERDICT: CLEAN` か `VERDICT: NEEDS_FIX` そのもの（前後に付けてよいのは空白とタブだけ）であるときだけ（判定はここ 1 か所）。
# その行は、本文解析で採用した行そのもの（行番号で照合する）でなければならない。コード例（字下げ幅 4 以上）・引用・表・
# コードの囲みの中の行が最後なら、空白を除いた中身が判定行に見えても採用しない。
# 加えて、本文解析で採用できる判定行が末尾にあること（explicit）も求める（v0.1.8 と同じ強さ。弱めない）。
# 空行として飛ばすのは、空白とタブだけの行に限る（全角空白・ノーブレークスペース・改ページなどだけの行が後ろにあれば、
# それが最後の行になり、判定行ではないので NONE。判定行の後ろには何も書かない約束）。
last_raw_i = next((i for i in range(len(raw_lines) - 1, -1, -1) if raw_lines[i].strip(" \t")), None)
same_line = last_raw_i is not None and explicit and last_raw_i == verdicts[-1][0]
final_line = re.fullmatch(r"[ \t]*VERDICT: (CLEAN|NEEDS_FIX)[ \t]*", raw_lines[last_raw_i]) if same_line else None
if unavailable or fence is not None:
    verdict = "NONE"
elif mode == "codex" and sys.argv[3] and not completed:
    verdict = "NONE"
elif mode == "review" and (final_line is None or not explicit):
    # 最後の行が判定行でなければ、指摘の重大度から推定しない
    # （推定した NEEDS_FIX が round 3 以降の後回し・昇格で CLEAN に化けないよう、ここで判定なしにする）
    verdict = "NONE"
elif checks_missing or na_blocked or (check_lines and not checks_complete):
    verdict = "NEEDS_FIX"
elif any(findings[:3]):
    verdict = "NEEDS_FIX"
elif mode == "review":
    verdict = "NEEDS_FIX" if any(v == "NEEDS_FIX" for _, v in verdicts) else final_line[1]
elif mode != "infer" and (explicit or listed):
    verdict = "NEEDS_FIX" if any(v == "NEEDS_FIX" for _, v in verdicts) else verdicts[-1][1]
elif completed and success and not verdicts:
    verdict = "CLEAN"
else:
    verdict = "NONE"
print("VERDICT: " + verdict)
PYREVIEW
}
lanes_extract_verdict() { lanes_parse_review "$1" extract; }
lanes_review_verdict() { lanes_parse_review "$1" review; }
lanes_count_findings() { lanes_parse_review "$1" "$2"; }
lanes_infer_verdict() { lanes_parse_review "$1" infer; }
lanes_codex_verdict() { lanes_parse_review "$1" codex "${2:-}"; }
# Codex レビューの「判定なしの理由」に出してよい固定語の一覧（書き手の fail(...) の語 + 読む側が足す語）。
typeset -ga +x LANES_CODEX_NONE_REASONS=(
  event-after-completed duplicate-turn turn-failed error-event malformed unicode
  no-turn-completed rc-nonzero empty-body
  no-completion-proof incomplete-proof sha256-mismatch no-verdict-in-body
  previous-record-unreadable followups-write-failed proof-read-error
)
# Codex の完了証明（<label>.completion.json）と本文から、判定なしの固定語の理由と警告の 1 行を取り出す。
# 出力は reason=<カンマ区切り固定語> と warning=<Codex の警告 N 件（種類: ...）> の 2 行（lanes_state_value で読む）。
lanes_codex_proof_meta() {   # <body_log> <proof> [child_rc] [extra_reasons]
  "$LANES_PY" -I - "$1" "${2:-}" "${3:-0}" "${4:-}" "${(j: :)LANES_CODEX_NONE_REASONS}" <<'PYPROOF'
import hashlib, json, os, stat, sys
KNOWN_WARNING_KINDS = ("project-doc-over-limit", "other")
def read_reg(path):
    if not path:
        return None
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        with os.fdopen(fd, "rb") as f:
            return f.read() if stat.S_ISREG(os.fstat(f.fileno()).st_mode) else None
    except OSError:
        return None
try:
    body_path, proof_path = sys.argv[1], sys.argv[2]
    try:
        child_rc = int(sys.argv[3] or 0)
    except ValueError:
        child_rc = 1
    extra_raw = sys.argv[4]
    known = set(sys.argv[5].split())
    extra_valid = [r for r in extra_raw.split(",") if r in known]
    raw_body = read_reg(body_path)
    raw_proof = read_reg(proof_path)
    proof = None
    if raw_proof is not None:
        try:
            obj = json.loads(raw_proof.decode("utf-8"))
            if isinstance(obj, dict):
                proof = obj
        except (UnicodeError, ValueError):
            pass
    reasons = []
    def add(r):
        if isinstance(r, str) and r in known and r not in reasons:
            reasons.append(r)
    if proof is None:
        add("no-completion-proof")
        if child_rc != 0:
            add("rc-nonzero")
    elif proof.get("completed") is not True:
        raw_reasons = proof.get("reasons")
        if isinstance(raw_reasons, list):
            for r in raw_reasons:
                add(r)
        if not reasons:
            add("incomplete-proof")
        if child_rc != 0:
            add("rc-nonzero")
    else:
        body_sha = hashlib.sha256(raw_body).hexdigest() if raw_body is not None else None
        if body_sha is None or proof.get("sha256") != body_sha:
            add("sha256-mismatch")
        if child_rc != 0:
            add("rc-nonzero")
        if not reasons and not extra_valid:
            add("no-verdict-in-body")
    for r in extra_valid:
        add(r)
    warn_line = ""
    raw_w = proof.get("warnings") if proof is not None else None
    n = raw_w if type(raw_w) is int and raw_w >= 0 else 0
    if n > 0:
        kinds = []
        raw_kinds = proof.get("warning_kinds")
        if isinstance(raw_kinds, list):
            for k in raw_kinds:
                if isinstance(k, str) and k in KNOWN_WARNING_KINDS and k not in kinds:
                    kinds.append(k)
        warn_line = f"Codex の警告 {n} 件（種類: {','.join(kinds)}）" if kinds else f"Codex の警告 {n} 件"
    sys.stdout.buffer.write(("reason=" + ",".join(reasons) + "\nwarning=" + warn_line + "\n").encode("utf-8"))
except Exception:
    sys.stdout.buffer.write(b"reason=proof-read-error\nwarning=\n")
PYPROOF
}

# ---- 普通のファイルだけを読み書きする部品（FIFO で止まらない・リンクを辿って書かない）----
# logs/・chk-run.sh の出力先・状態ファイル（.pid・scratch の .lane）は、子（エージェント・確認コマンド）や前の実行が、名前付きパイプ（FIFO）や
# リンクに差し替えうる。シェルの > や sed で開くと、FIFO なら相手が現れるまで止まり、symlink ならその先を書き換える。そこで待たずに開き
# （O_NONBLOCK）、開いた後の記述子で普通のファイルかを確かめてから使う（名前で確かめてから開くまでの隙を作らない。chk-run.sh の
# 指紋づくり・台帳（lanes_records_claim）・detach-run.sh の起動ログと同じ形）。普通のファイルの読み書きには O_NONBLOCK は効かない。
#   write <path>           … 標準入力を <path> に書く（> と同じく中身を置き換える。無ければ作る）
#   write <path> <cmd...>  … <path> を標準出力と標準エラー（> file 2>&1 と同じ 1 つの開き口）にして <cmd> を exec する（終了コードは <cmd> のもの。
#                            pid と開始時刻も同じなので、bash の $! や監督役の照合はそのまま使える）
#   read <path>            … <path> の中身を標準出力へ出す
# 書くとき: 親のフォルダも書く先の名前も symlink を辿らない。書く先が普通のファイルでない（FIFO・フォルダなど）か、ハードリンク（リンク数 2 以上）なら、
#   開けたときも中身に触らず、理由を出して 2 で終わる（安全な側。標準入力から書く形では、入力を読み捨ててから終わる）。
#   切り詰めは確かめた後（O_TRUNC で開くとハードリンクの先を先に消してしまう）。
#   exec の前に SIGPIPE・SIGXFSZ を既定に戻す（Python は起動時にこれらを無視にし、無視は exec の後も残るため。subprocess と同じ 2 つ）。
# 読むとき: symlink は今までの [[ -f ]] と同じく辿る。普通のファイルでなければ何も出さず 1 で終わる（呼び出し元の「無い・読めない」と同じ扱い）。
# bash の chk-run.sh も、この文字列を受け取って使う（LANES_PROCESS_GUARD と同じ渡し方）
# 呼び出し側は `{ … } | lanes_write_file <path>` を `||` で受けない: zsh は `||` の左のパイプの中（左の { } も）で set -e を効かせないので、
# 左の途中のコマンド（前置きの cat など）が失敗しても止まらずに書いてしまう。そのままの形なら、左の途中の失敗も、部品が断った 2 も、
# 今までの `{ … } > <path>` と同じく set -e（TRAPZERR）で止まる（断った理由は部品が出す）
typeset -g LANES_REGULAR_IO='
import errno, fcntl, os, signal, stat, sys
op, path, cmd = sys.argv[1], sys.argv[2], sys.argv[3:]
if op == "read":
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                sys.exit(1)
            data = f.read()
    except OSError:
        sys.exit(1)
    sys.stdout.buffer.write(data)
    sys.exit(0)
if op != "write":
    sys.exit(2)
parent, name = os.path.split(path)
try:
    dfd = os.open(parent or ".", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o666, dir_fd=dfd)
    finally:
        os.close(dfd)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1:
            raise OSError(errno.EINVAL, "普通のファイルではない")
        fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) & ~os.O_NONBLOCK)
        os.ftruncate(fd, 0)
    except BaseException:
        os.close(fd)
        raise
except OSError:
    print("ERROR: 書き込み先が普通のファイルではない（FIFO・symlink・ハードリンク・フォルダなど。親のフォルダが symlink のときも）か、開けないので書かない: " + path, file=sys.stderr)
    if not cmd:
        # 書かない中身も読み捨ててから終わる（パイプの左（Python の結合など）が閉じたパイプへ書いて、壊れたパイプの例外を重ねて出さないように）
        try:
            while os.read(0, 1 << 16):
                pass
        except OSError:
            pass
    sys.exit(2)
if not cmd:
    with os.fdopen(fd, "wb") as f:
        for chunk in iter(lambda: sys.stdin.buffer.read(1 << 16), b""):
            f.write(chunk)
    sys.exit(0)
for sig in ("SIGPIPE", "SIGXFSZ"):
    if hasattr(signal, sig):
        signal.signal(getattr(signal, sig), signal.SIG_DFL)
os.dup2(fd, 1)
os.dup2(fd, 2)
if fd > 2:
    os.close(fd)
try:
    os.execvp(cmd[0], cmd)
except OSError:
    print("ERROR: コマンドを起動できない: " + cmd[0], file=sys.stderr)
    sys.exit(127)
'
lanes_write_file() { "$LANES_PY" -I -c "$LANES_REGULAR_IO" write "$@"; }   # <path> [cmd...]
lanes_state_read() { "$LANES_PY" -I -c "$LANES_REGULAR_IO" read "$1"; }    # <path> → 中身（普通のファイルでなければ 1）
# 状態ファイルの中身（lanes_state_read の出力）から、<キー>= で始まる最初の行の値を出す（sed -n 's/^<キー>=//p' | head -1 と同じ）
lanes_state_value() {   # <中身> <キー>
  local line
  for line in "${(@f)1}"; do
    if [[ "$line" == "$2="* ]]; then print -r -- "${line#"$2="}"; return 0; fi
  done
  return 0
}

# API キー・引き継ぎ名・LANES_STRIP_ENV_FILE の無害化は先頭の _strip-env.zsh にある

# ---- ランチャの記録の台帳（logs/.lanes-records）----
# chk-run.sh は、ランチャの記録（logs/ の直下の .pid・ログ・証跡・起動ログなど）を入力の指紋から外す。レーンを起動するたびに増えるので、
# 数えると「chk-run.sh の直後にレビューを起動する」だけで確認済みの記録と合わなくなるため。
# ただし名前だけで外すと、確認コマンドが読む logs/input.json のような「記録に似た名前の入力」まで外れ、中身を変えても気づけない。
# そこでランチャは、logs/ に何かを書く前に、書く名前の持ち主をこの台帳に 1 行ずつ載せる。chk-run.sh が外すのは、台帳に載っている
# 持ち主の決まった名前のファイルだけ（台帳に無い名前は、記録に似ていても入力のまま）。
#   label:<label>  その label のランチャの記録（<label>.pid / .done / .log など。名前の組は chk-run.sh の LANE_LABEL_SUFFIXES）
#   file:<名前>    label では決まらない記録（レビューの系列の .<系列>.review-state と <系列>.followups.md、.review-reuse-blocked、
#                  qa-case.md、qa-deps-<名前>.log、detach-run.sh の起動ログ）
# 行は足すだけ（消さない・並べ替えない）。同じ行は足さない。detach-run.sh も同じ形で載せる（_common.sh を読まないので、同じ書き方を中に持つ）。
# 台帳は logs/ の中に置く（worktree と一緒に動き、後片付けで一緒に退避される。別の場所に対応表を持たない）。
# 書き方: logs/ を symlink を辿らずに開き、その中の台帳を O_NOFOLLOW と O_NONBLOCK で開いて追記する。台帳が symlink・ハードリンク・
# 普通のファイルでない（FIFO など）ときは書かない（子が置いたリンクを辿って外へ書かない。FIFO を開こうとして待ち続けない。
# 種別は開いた後で確かめるので、開くところで待たないようにする。普通のファイルの読み書きには影響しない）。
# 限界: 台帳は子も書ける場所（logs/）にあるので、worktree に書ける者が行を足せば、外す範囲を広げられる。入力の指紋は「うっかり古い成功を
# 使い回す」のを防ぐ仕組みで、意図的な細工までは防がない（確認コマンド自体を書き換えられるのと同じ前提。lanes/README.md の 7 章）。
# 載せられなくても起動は止めない（chk-run.sh がこのランチャの記録を入力として数え、確認済みの記録を使い回せなくなるだけ。安全側）。
# 知らせて 0 を返す（set -e の下で呼び出し元を止めない）
lanes_records_claim() {   # <logdir> <label:名前|file:名前>...
  local logdir="$1"; shift
  "$LANES_PY" -I -c 'import os, stat, sys
d, entries = sys.argv[1], sys.argv[2:]
lines = []
for entry in entries:
    kind, sep, name = entry.partition(":")
    if kind not in ("label", "file") or not name or name in (".", "..") or any(c in name for c in "/\n\r\0"):
        sys.exit(1)
    lines.append(entry.encode("utf-8", "surrogateescape"))
try:
    dfd = os.open(d, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    fd = os.open(".lanes-records", os.O_RDWR | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o666, dir_fd=dfd)
    st = os.fstat(fd)
    if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1:
        sys.exit(1)
    with os.fdopen(fd, "r+b") as f:
        data = f.read()
        have = set(data.split(b"\n"))
        add = [line for line in dict.fromkeys(lines) if line not in have]
        if not data:
            add.insert(0, "# ランチャの記録の台帳。ランチャが logs/ に書く名前の持ち主を載せる（chk-run.sh が入力の指紋から外す）。手で書き換えない".encode("utf-8"))
        if add:
            # 1 回の追記で書く（並行して起動した別の label の行と混ざらない）
            f.write((b"" if not data or data.endswith(b"\n") else b"\n") + b"\n".join(add) + b"\n")
except OSError:
    sys.exit(1)' "$logdir" "$@" 2>/dev/null && return 0
  # 子シェルの中で出す（閉じた stderr へ print -u2 すると、そのシェルごと止まるため）
  ( print -u2 -- "NOTE: ランチャの記録の台帳（logs/.lanes-records）に載せられない（symlink・ハードリンク・FIFO などになっている、または書けない）。起動は続けるが、chk-run.sh はこのランチャの記録を入力として数える（確認済みの記録を使い回せない）: $logdir" ) || true
  return 0
}

# ---- 起動の事実と生死をファイルで残す（lanes-status.sh が読む）----
# <label>.pid  : 起動時。pid= / lstart=（プロセス開始時刻。pid 再利用の誤判定防止）/ started= / started_epoch= / lane= / worktree= / model= / effort=（空＝CLI の既定）/ child_pid=
# <label>.done : 終了時。EXIT:n / VERDICT: ... / finished= / elapsed_min= / note=
# ランチャは worktree 確認の直後（プロンプト・サブスク等の前提チェックより前）に mark_start する。
# 以後どこで落ちても TRAPEXIT が .done を書くので、同じ label の古い DONE が status に残らない

# label を省略したときの名前を、渡された指示書から決めて REPLY に入れる（リンクをたどった先の拡張子なしファイル名）
lanes_default_label() {
  typeset -g REPLY="${${1:A}:t:r}"
}

# label は英数と . _ - だけ（logs/ の外に書かせない）
lanes_require_label() {
  [[ "$1" =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$' ]] || lanes_die "label は英数と . _ - のみ（先頭は英数。渡されたのは '$1'）。第 3 引数で label を指定する"
}

# プロセス開始時刻。ps の lstart は TZ とロケールで表記が変わるので固定して取る（起動側と status 側で環境が違っても一致させる）
lanes_ps_lstart() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'; }

# 同一性不明は終了済みと区別する。削除・再起動は止め、停止信号は送らない。
lanes_process_state() {
  "$LANES_PY" -I - "$1" "$2" <<'PY'
import os, subprocess, sys
try:
    pid = int(sys.argv[1])
    if pid <= 1:
        print("dead"); sys.exit()
    os.kill(pid, 0)
except ProcessLookupError:
    print("dead"); sys.exit()
except (ValueError, PermissionError, OSError):
    print("unknown"); sys.exit()
try:
    p = subprocess.run(["ps", "-o", "lstart=,stat=", "-p", str(pid)],
                       env={**os.environ, "LC_ALL": "C", "TZ": "UTC"},
                       capture_output=True, text=True, timeout=3)
    fields = p.stdout.split()
    if p.returncode or len(fields) != 6:
        raise ValueError()
    current, state = " ".join(fields[:5]), fields[5]
    expected = " ".join(sys.argv[2].split())
    print("dead" if state.startswith("Z") or (expected and expected != current)
          else "alive" if expected else "unknown")
except (ValueError, OSError, subprocess.SubprocessError):
    print("unknown")
PY
}
lanes_process_alive() {
  [[ "$(lanes_process_state "$1" "$2")" != dead ]]
}
# .pid の中身は、名前で確かめた後に FIFO へ差し替えられても止まらないよう、待たずに開いて 1 回だけ読む（lanes_state_read）。
# 開いた物が普通のファイルでなければ、読めなかったとき（今までの sed が失敗したとき）と同じく中身を空として扱う
# （pid が空 → lanes_pid_alive は同一性不明 = 生きている側、lanes_child_alive は子の記録なし）。[[ -f ]] は無いときの早道
lanes_pid_alive() {
  local f="$1" s
  [[ -f "$f" ]] || return 1
  s="$(lanes_state_read "$f")" || s=""
  lanes_process_alive "$(lanes_state_value "$s" pid)" "$(lanes_state_value "$s" lstart)"
}
lanes_child_alive() {
  local f="$1" s pid
  [[ -f "$f" ]] || return 1
  s="$(lanes_state_read "$f")" || s=""
  pid="$(lanes_state_value "$s" child_pid)"
  [[ -n "$pid" ]] && lanes_process_alive "$pid" "$(lanes_state_value "$s" child_lstart)"
}

# ランチャが子を起動した直後に呼ぶ。開始時刻はメモリにも保持する。
# .pid に子の記録を書く。子は起動直後から logs/ を触れるので、.pid をパスのまま追記しない。
# 起動時に書いた中身（LANES_PIDFILE_BASE）＋子の記録を、名前の分からない一時ファイルに書いてから置き換える
# （置き換えは名前の付け替えなので、.pid が symlink に差し替えられていてもその先は書き換えない）。再実行でも今の子だけが残る
lanes_record_child() {
  typeset -g LANES_CHILD_LSTART="$(lanes_ps_lstart "$1" || true)"
  [[ -n "${LANES_PIDFILE:-}" ]] || return 0
  # logs/ を symlink を辿らずに開き、その中で一時ファイルを O_EXCL|O_NOFOLLOW で作って開いたまま書き、
  # 名前の付け替え（rename）で .pid を置き換える。パスで開き直さないので、作ってから書くまでの隙に差し替えられても外へ書かない。
  # rename は宛先の symlink を辿らず、その名前ごと置き換える（mv と違い、宛先がフォルダへのリンクでもその中へ移さない）
  print -r -- "${LANES_PIDFILE_BASE:-}"$'\n'"child_pid=$1"$'\n'"child_lstart=$LANES_CHILD_LSTART" \
    | "$LANES_PY" -I -c 'import os,sys
d=os.open(sys.argv[1], os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
name=sys.argv[2]; tmp=f".{name}.{os.getpid()}.{os.urandom(6).hex()}.tmp"
fd=os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o666, dir_fd=d)
try:
    with os.fdopen(fd, "wb") as f: f.write(sys.stdin.buffer.read())
    os.replace(tmp, name, src_dir_fd=d, dst_dir_fd=d)
except BaseException:
    try: os.unlink(tmp, dir_fd=d)
    except OSError: pass
    raise' "${LANES_PIDFILE:h}" "${LANES_PIDFILE:t}" || lanes_die "子の記録を .pid に書けない"
}

# 専用のプロセス集団を監督する。監督役が最後まで残るので、親コマンド終了後の孫も回収できる。
# 通常は番号・親番号・集団番号・開始時刻・状態を追跡し、独立した孫は環境の識別子を内部照合する。
# 環境本文は出力・保存しない。送る直前に取った一覧でも開始時刻を照合する。
# 子の環境: supervise（lanes_start_child）は、呼び出し元のシェルの環境変数を fd 3 のパイプで受け取り、子にはそれだけ＋識別子を渡す
# （python3 の入口が足した・書き換えた環境変数を子へ渡さない。受け取れなければ子を起動しない）。
# supervise-state（chk-run.sh が直に呼ぶ）は、今までどおりこの python3 から見えた環境変数を渡す。
LANES_PROCESS_GUARD='
import json, os, pathlib, re, signal, stat, subprocess, sys, time, uuid

def snapshot():
    p = subprocess.Popen(["ps", "-axo", "pid=,ppid=,pgid=,lstart=,stat="],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace",
                         env={**os.environ, "LC_ALL": "C", "TZ": "UTC"})
    try:
        output, _ = p.communicate(timeout=3)
    except subprocess.TimeoutExpired:
        p.kill()
        p.communicate()
        raise RuntimeError("プロセス一覧を取得できない")
    if p.returncode:
        raise RuntimeError("プロセス一覧を取得できない")
    result = {}
    for line in output.splitlines():
        fields = line.split()
        if len(fields) == 9 and int(fields[0]) != p.pid:
            result[int(fields[0])] = (int(fields[1]), int(fields[2]), " ".join(fields[3:8]), fields[8])
    if os.getpid() not in result:
        raise RuntimeError("プロセス一覧が不完全")
    return result

def same(table, pid, start):
    row = table.get(pid)
    return row is not None and row[2] == start and not row[3].startswith("Z")

def same_one(pid, start):
    # 1 つの pid だけを問い合わせる（全プロセスの一覧を取らない。Issue #64）。True = 開始時刻の合う同じプロセスが生きている /
    # False = 終わった（番号が空いた・別の開始時刻のプロセスに使い回された・ゾンビ）/ 例外 = 確かめられない。
    # ps -p は、番号が無いときも失敗のときも 0 以外で終わるので、番号が空いたことは OS に直接聞く（ps の失敗を「終わった」と読まない）。
    # pid 0 と負の数は、kill がプロセス集団への問い合わせになるので使わない
    if pid <= 1:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass   # 別の利用者のプロセスが番号を使っている。開始時刻で見分ける
    p = subprocess.run(["ps", "-o", "lstart=,stat=", "-p", str(pid)],
                       capture_output=True, text=True, errors="replace", timeout=3,
                       env={**os.environ, "LC_ALL": "C", "TZ": "UTC"})
    fields = p.stdout.split()
    if p.returncode or len(fields) != 6:
        raise RuntimeError("プロセスを確かめられない")
    return " ".join(fields[:5]) == start and not fields[5].startswith("Z")

def caller_environ():
    # 呼び出し元のシェルの環境変数（lanes_start_child が fd 3 のパイプで渡す「名前=値」の NUL 区切り。最後に空の 1 件を置くので、
    # 終わりが NUL 2 つなら最後まで読めた）。読めない・途中で切れている・形が違うときは None。値はメモリに置くだけで、出力・保存しない
    try:
        with os.fdopen(3, "rb") as stream:
            data = stream.read()
    except OSError:
        return None
    if data == b"\0":
        return {}
    if not data.endswith(b"\0\0"):
        return None
    env = {}
    for record in data[:-2].split(b"\0"):
        name, sep, value = record.partition(b"=")
        if not sep or not name:
            return None
        env[name] = value
    return env

def reap_finished():
    # fd 3 を作ったプロセス置換は、この python3 の子として終わる。子を起動する前に片付ける（監督の間、ゾンビを残さない）。
    # 子が無ければすぐ戻る。終わりきるのを最大 2 秒待ち、それでも残るものはそのままにする
    end = time.monotonic() + 2
    while time.monotonic() < end:
        try:
            pid, _ = os.waitpid(-1, os.WNOHANG)
        except ChildProcessError:
            return
        if not pid:
            time.sleep(0.01)

class Family:
    def __init__(self, root, start, exclude=0, token=None, baseline=None):
        self.root, self.exclude = root, exclude
        self.known = {root: " ".join(start.split())}
        self.token = token
        self.checked = {pid: row[2] for pid, row in (baseline or {}).items()}
    def members(self, fresh):
        # 別集団へ移って親を失った子も、継承した識別子で見つける。新しく現れたプロセス（{番号: 開始時刻}）を ps 1 回でまとめて確かめる
        # （1 つずつ ps を呼ぶと、負荷の下で見回りが遅くなり、外側の待ちが先に切れる。Issue #57）。
        # 開始時刻も同じ行で照合する。合わない・出てこないものは、元のプロセスが終わったもの（番号の使い回しを取り違えない）。
        # 環境の本文はメモリ内で照合するだけで、出力・保存・例外への転記をしない。
        p = subprocess.run(["ps", "eww", "-p", ",".join(str(pid) for pid in fresh), "-o", "pid=,lstart=,command="],
                           capture_output=True, text=True, errors="replace", timeout=3,
                           env={**os.environ, "LC_ALL": "C", "TZ": "UTC"})
        mark = re.compile(r"(?:^|\s)LANES_PROCESS_TOKEN=" + re.escape(self.token) + r"(?:\s|$)")
        seen, found = set(), set()
        for line in p.stdout.splitlines():
            fields = line.split(None, 6)
            if len(fields) < 6 or not fields[0].isdecimal() or fresh.get(int(fields[0])) != " ".join(fields[1:6]):
                continue
            seen.add(int(fields[0]))
            if len(fields) == 7 and mark.search(fields[6]):
                found.add(int(fields[0]))
        missing = [pid for pid in fresh if pid not in seen]
        if missing and p.returncode:
            # 自然終了と取得障害を区別する（ps は、1 つも見つからないときも失敗を返す）。生存中の取得失敗は未確認のまま保持する。
            table = snapshot()
            if any(same(table, pid, fresh[pid]) for pid in missing):
                raise RuntimeError("子の所属を確認できない")
        return found
    def collect(self):
        table = snapshot()
        live = {pid for pid, start in self.known.items() if same(table, pid, start)}
        # 自分が作った集団だけを取り込む。既知の生存者がない集団番号は信用しない。
        anchored = any(table[pid][1] == self.root for pid in live)
        if anchored:
            for pid, row in table.items():
                if row[1] == self.root and pid not in self.known:
                    self.known[pid] = row[2]
                    live.add(pid)
        changed = True
        while changed:
            changed = False
            for pid, row in table.items():
                if row[0] in live and pid not in self.known:
                    self.known[pid] = row[2]
                    live.add(pid)
                    changed = True
        if self.token:
            fresh = {pid: row[2] for pid, row in table.items()
                     if pid not in live and self.checked.get(pid) != row[2] and not row[3].startswith("Z")}
            if fresh:
                for pid in self.members(fresh):
                    self.known[pid] = fresh[pid]
                    live.add(pid)
                self.checked.update(fresh)
        return {pid: self.known[pid] for pid in live if pid > 1 and pid != self.exclude}
    def send(self, sig):
        targets = self.collect()
        if not targets:
            return
        # 一覧取得から送信までに終了・番号再利用されていたら送らない。送る直前に 1 回取った一覧で照合する
        # （メンバーごとに ps を呼ばない。照合の中身は同じ）。
        table = snapshot()
        for pid, start in targets.items():
            if same(table, pid, start):
                try:
                    os.kill(pid, sig)
                except ProcessLookupError:
                    pass
    def stop(self, child=None):
        self.send(signal.SIGTERM)
        deadline = time.monotonic() + 5
        while self.collect() and time.monotonic() < deadline:
            if child is not None:
                child.poll()
            time.sleep(0.1)
        self.send(signal.SIGKILL)
        if child is not None:
            child.wait()
        # 最後の判定は、毎回の所属の確認の結果をそのまま使う（直後にもう一度確かめない。間に待ちも信号も無く、同じ確認を繰り返すだけで
        # ps が増えるので。Issue #64）。上限の時点でメンバーが残っていれば False（監督役は再試行して回収を確かめてから 3）
        deadline = time.monotonic() + 2
        while self.collect():
            if time.monotonic() >= deadline:
                return False
            self.send(signal.SIGKILL)
            time.sleep(0.1)
        return True

def main():
    if sys.argv[1] == "owns-child":
        root, start = int(sys.argv[2]), " ".join(sys.argv[3].split())
        table = snapshot()
        # 状態ファイルは待たずに開き、開いた後の記述子で普通のファイルかを確かめる（FIFO に差し替えられていても止まらない。
        # 普通のファイルでなければ、読めないときと同じく例外 → 回収を確認できない扱い）
        fd = os.open(sys.argv[4], os.O_RDONLY | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as stream:
            if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                raise OSError("普通のファイルではない")
            state = json.loads(stream.read())
        if not same(table, root, start) or state.get("root") != root or state.get("phase") != "running":
            return 1
        # 監督役が内部で起動した ps をサーバー本体と数えない。
        return 0 if same(table, state["pid"], state["start"]) else 1
    if sys.argv[1] == "owns-port":
        root, start, port = int(sys.argv[2]), " ".join(sys.argv[3].split()), sys.argv[4]
        table = snapshot()
        if not same(table, root, start):
            return 1
        p = subprocess.run(["lsof", "-nP", "-iTCP:" + port, "-sTCP:LISTEN", "-t"],
                           capture_output=True, text=True, timeout=3)
        listeners = [int(pid) for pid in p.stdout.split()]
        if p.returncode or not listeners:
            return 1
        for pid in listeners:
            seen, cur = set(), pid
            while cur != root and cur in table and cur not in seen:
                seen.add(cur)
                cur = table[cur][0]
            if cur != root or not same(snapshot(), pid, table[pid][2]):
                return 1
        return 0
    if sys.argv[1] == "stop-supervisor":
        root, start = int(sys.argv[2]), " ".join(sys.argv[3].split())
        # 監督役だけが、既に独立した孫の追跡情報も持っている。外側から KILL せず、開始時刻が合うと確かめてから TERM を 1 回送り、終わるのを待つ。
        # 待ちの上限は、平常時は 12 秒。監督役の停止 1 回は、TERM の猶予 5 秒・KILL の確認 2 秒と ps 20 回ほどなので、ps が遅い（機械が混んでいる）
        # ときは、その分だけ延ばす: 12 秒 + 40 × ここで測った ps 1 回の時間の最長（3 秒で頭打ち。どんなに遅くても 132 秒であきらめる。Issue #57）。
        # ps が一時的に失敗しても、すぐにはあきらめない。上限の時点で、生きている・確かめられないなら 3（回収を確かめられない）。
        # 0.1 秒ごとに聞くのは監督役 1 つだけ（全プロセスの一覧を取らない。番号が空けば ps も呼ばない。Issue #64）。
        # ただし 1 つの pid の ps は、監督役が使う全プロセスの一覧の ps よりずっと軽く、それだけでは監督役の遅さを測れない。
        # 上限に着いても終わらないときだけ、一覧を 1 回取って重さを測り（結果は使わない）、上限を延ばせるなら待ち続ける（着くたびに測り直す）
        began, slowest, signalled = time.monotonic(), 0.0, False
        while True:
            asked = time.monotonic()
            try:
                alive = same_one(root, start)
            except Exception:
                alive = None
            slowest = max(slowest, min(time.monotonic() - asked, 3.0))
            if alive is False:
                return 0
            if alive and not signalled:
                signalled = True
                try:
                    os.kill(root, signal.SIGTERM)
                except ProcessLookupError:
                    return 0
            if time.monotonic() - began >= 12 + 40 * slowest:
                asked = time.monotonic()
                try:
                    snapshot()
                except Exception:
                    pass
                slowest = max(slowest, min(time.monotonic() - asked, 3.0))
                if time.monotonic() - began >= 12 + 40 * slowest:
                    return 3
            time.sleep(0.1)
    if sys.argv[1] == "stop":
        root, start = int(sys.argv[2]), " ".join(sys.argv[3].split())
        if not same(snapshot(), root, start):
            return 0
        return 0 if Family(root, start).stop() else 3
    os.setsid()
    requested = []
    def stopping(sig, frame):
        if not requested:
            requested.append(sig)
    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, stopping)
    root = os.getpid()
    # supervise: 子を起動する前に、呼び出し元のシェルの環境変数を受け取る。受け取れなければ、この python3 の環境に倒さず起動しない
    caller_env = None
    if sys.argv[1] == "supervise":
        caller_env = caller_environ()
        reap_finished()
        if caller_env is None:
            print("ERROR: 呼び出し元の環境変数を受け取れないので、子を起動しない", file=sys.stderr, flush=True)
            return 3
    baseline = snapshot()
    token = uuid.uuid4().hex
    family = Family(root, baseline[root][2], exclude=root, token=token, baseline=baseline)
    child = None
    failed = False
    state_path = pathlib.Path(sys.argv[2]) if sys.argv[1] == "supervise-state" else None
    command = sys.argv[3:] if state_path else sys.argv[2:]
    def record_state(phase):
        if state_path:
            row = snapshot().get(child.pid) if child is not None and phase == "running" else None
            temporary = state_path.with_name(state_path.name + ".tmp." + str(root))
            temporary.write_text(json.dumps(dict(root=root, phase=phase,
                                                pid=child.pid if child else 0,
                                                start=row[2] if row else "")) + "\n")
            os.replace(temporary, state_path)
    try:
        if requested:
            return 128 + requested[0]
        record_state("starting")
        # 識別子は上書きする（呼び出し元が別の監督役の下にいても、この起動の印を渡す）。受け取った環境は名前が bytes なので、印の名前も
        # bytes にそろえる（str と混ぜると同じ名前が 2 つ並ぶ）
        if caller_env is not None:
            child_env = {**caller_env, b"LANES_PROCESS_TOKEN": token.encode()}
        else:
            child_env = {**os.environ, "LANES_PROCESS_TOKEN": token}
        child = subprocess.Popen(command, env=child_env)
        record_state("running")
        # ps の一時失敗（高負荷時の 3 秒タイムアウト等）で健全な子まで止めない。
        # 取り逃した孫は継承した識別子で後から見つかるので、連続失敗が長く続くときだけ打ち切る。
        failing_since = None
        while child.poll() is None and not requested:
            try:
                family.collect()
                failing_since = None
            except Exception:
                now = time.monotonic()
                if failing_since is None:
                    failing_since = now
                elif now - failing_since > 60:
                    raise
            # 平常時の見回り間隔。ps -axo は 1 回あたりの CPU が重く、0.1 秒間隔だと並列レーンで常時負荷になる。
            # 親を失った孫は継承した識別子で後から見つかるので、0.5 秒でも取り逃さない（停止処理中の確認は 0.1 秒のまま）。
            time.sleep(0.5)
    except Exception:
        failed = True
    finally:
        try:
            record_state("stopping")
        except Exception:
            failed = True
        # 一覧取得障害で監督役だけ消えると、実子・独立した孫を見失う。
        # 回収を証明できるまで監督役と .pid の生存情報を保持して再試行する。
        warned = False
        while True:
            try:
                cleaned = family.stop(child)
                if cleaned:
                    break
            except Exception:
                pass
            failed = True
            if not warned:
                print("ERROR: 子の回収未確認。監督を維持して再確認する", file=sys.stderr, flush=True)
                warned = True
            time.sleep(0.5)
    if failed:
        return 3
    if not cleaned:
        return 3
    if requested:
        return 128 + requested[0]
    return child.returncode if child.returncode >= 0 else 128 - child.returncode

try:
    sys.exit(main())
except Exception:
    # コマンド引数や例外本文には秘密が入りうるため、固定文言だけを出す。
    print("ERROR: 子プロセスの起動・回収を確認できない", file=sys.stderr)
    sys.exit(3)
'

# このシェルが export している変数（= ここから直に起動したコマンドへ渡る環境変数。関数に前置きした代入も含む）を
# 「名前=値」の NUL 区切りで出し、最後に空の 1 件（NUL だけ）を置く（detach-run.sh の detach_env_dump と同じ形）。
# 名前の付いた変数を使わない（同じ名前の環境変数を local で隠すと一覧から落ち、代入すると値が変わる）
lanes_env_dump() {
  set -- "${(@k)parameters[(R)*export*]}"
  while (( $# )); do print -rn -- "$1=${(P)1}"$'\0'; shift; done
  print -n -- $'\0'
}

# 呼び出し元の標準入出力を保って背景起動する。LANES_CHILD を wait すれば孫の回収まで完了する。
# 子には、このシェルの環境変数をそのまま渡す（監督役の python3 の入口が足した・書き換えた分は渡さない。Issue #9）。
# 環境の写しは fd 3 のパイプで監督役へ渡す（値をファイル・引数に書かない）。子は fd 3 を受け継がない（監督役が閉じてから起動する）
lanes_start_child() {
  "$LANES_PY" -I -c "$LANES_PROCESS_GUARD" supervise "$@" <&0 3< <(lanes_env_dump) &
  typeset -g LANES_CHILD=$!
  typeset -g LANES_MANAGED_CHILD_PID="$LANES_CHILD"
  lanes_record_child "$LANES_CHILD"
}

# 記録用: このレーンが CLI に渡す設定のモデルと effort（考える深さ）を LANES_REC_MODEL / LANES_REC_EFFORT に入れる。
# <lane> = lanes_mark_start に渡す名前（claude / claude-review / qa / codex / codex-review / gemini / gemini-review）。知らない名前は 1 を返す。
# 空（引数を付けない＝CLI の既定に任せる）は空のまま。後から「どの設定で回したか」を集計できるように .pid と証跡に残す。
# 値は設定を読み終えた時点のもの（ランチャが CLI に渡す値と同じ変数）。改行は 1 行の記録を壊すので空白にする
lanes_lane_model_effort() {
  local m e
  case "$1" in
    claude|claude-review|qa) m="${CLAUDE_MODEL:-}"; e="${CLAUDE_EFFORT:-}" ;;
    codex|codex-review)      m="${CODEX_MODEL:-}";  e="${CODEX_EFFORT:-}" ;;
    gemini|gemini-review)    m="${GEMINI_MODEL:-}"; e="${GEMINI_EFFORT:-}" ;;
    *) return 1 ;;
  esac
  typeset -g LANES_REC_MODEL="${${m//$'\n'/ }//$'\r'/ }" LANES_REC_EFFORT="${${e//$'\n'/ }//$'\r'/ }"
}

# 証跡（<label>.evidence.md）に足す 1 行。<lane> は上と同じ。知らない名前なら何も出さない
lanes_model_effort_evidence() {
  lanes_lane_model_effort "$1" || return 0
  print -r -- "- モデル: ${LANES_REC_MODEL:-(CLI の既定)} / effort ${LANES_REC_EFFORT:-(CLI の既定)}"
}

# 同じ label が実行中なら起動しない（ログとマーカーが混ざる）。前回の .pid / .done は .prev-<日時> に回転
# <logdir> <label> <lane> <worktree> [台帳に一緒に載せる名前（file:<名前>）...]
# この label を、何かを書く前にランチャの記録の台帳へ載せる。5 つ目以降は、label では決まらない記録の名前（レビューの系列の記録など）
lanes_mark_start() {
  local logdir="$1" label="$2" lane="$3" wt="$4"
  local -a claims; claims=("label:$label" "${@:5}")
  local pidfile="$logdir/$label.pid" donefile="$logdir/$label.done"
  # ここから先の誤りは自分で理由（実行中など）を出し、排他を取った後の失敗は TRAPEXIT が .done に残す
  unset LANES_EARLY_LABEL LANES_EARLY_LOGDIR
  # 作る前に検査する（logs が symlink・FIFO・普通のファイルなら、mkdir の失敗（exit 1）ではなく理由を出して exit 2）。作った後にもう一度
  # （作る間に差し替えられた分を拾う）
  lanes_logdir_require "$logdir"
  mkdir -p "$logdir"
  lanes_logdir_require "$logdir"
  # 本物のフォルダと確かめた logs/ の識別子（dev:inode）を覚える（子の後に差し替えられていないかを比べる）
  typeset -g LANES_LOGDIR="$logdir" LANES_LOGDIR_ID="$(lanes_logdir_id "$logdir")"
  [[ -n "$LANES_LOGDIR_ID" ]] || lanes_die "logs/ の識別子を取れない: $logdir"
  # .lock を含め、この label の記録を書く前に台帳へ載せる（chk-run.sh が外すのは台帳に載っている持ち主の記録だけ）
  lanes_records_claim "$logdir" "${claims[@]}"
  # ファイルを消すと別 inode に別のロックを取れてしまうため、.lock は削除・回転しない。
  # カーネルがシェル終了時に解放するので、強制終了後の残骸も次回起動を妨げない。
  [[ -z "${LANES_LOCK_FD:-}" ]] || lanes_die "このランチャは既に label を取得している"
  zmodload zsh/system || lanes_die "排他ロックを利用できない → 起動禁止"
  ( : >> "$logdir/$label.lock" ) || lanes_die "ロックファイルを作れない"
  typeset -g LANES_LOCK_FD
  zsystem flock -t 0 -f LANES_LOCK_FD "$logdir/$label.lock" || lanes_die "同じ label が実行中（排他ロック取得不可）: $label"
  if [[ -f "$pidfile" ]] && lanes_pid_alive "$pidfile"; then
    lanes_die "同じ label が実行中（pid $(lanes_state_value "$(lanes_state_read "$pidfile")" pid)）。別 label にするか終了を待つ: $pidfile"
  fi
  # ランチャが止まっていても前回の子（codex / claude）が生きていれば二重走行になるので拒否（.done の有無に関係なく）
  if lanes_child_alive "$pidfile"; then
    lanes_die "前回の子 pid $(lanes_state_value "$(lanes_state_read "$pidfile")" child_pid) が生存または同一性不明。所有者と終了を確認してから再起動: $pidfile"
  fi
  lanes_rotate_log "$pidfile"; lanes_rotate_log "$donefile"
  # .pid を書く前にグローバルを用意する（.pid が存在する時点からシグナルが来ても .done を書けるように）
  typeset -g LANES_PIDFILE="$pidfile" LANES_DONEFILE="$donefile" LANES_DONE_WRITTEN=0 LANES_LABEL="$label" LANES_T0="$(date +%s)"
  typeset -g LANES_PIDFILE_BASE="pid=$$
lstart=$(lanes_ps_lstart $$)
started=$(lanes_now)
started_epoch=$LANES_T0
lane=$lane
worktree=$wt"
  # このレーンが使うモデルと effort（空＝CLI の既定）。読む側は行の名前で拾うので、行が増えても影響しない
  if lanes_lane_model_effort "$lane"; then
    LANES_PIDFILE_BASE+=$'\n'"model=$LANES_REC_MODEL"$'\n'"effort=$LANES_REC_EFFORT"
  fi
  print -r -- "$LANES_PIDFILE_BASE" > "$pidfile"
}

# 子が書ける場所（scratch など）にランチャが書く前に呼ぶ。前からある物（子や前回の実行が置いた symlink・ハードリンク）を消し、
# 続く `>` が必ず新しい普通のファイルを作るようにする。子が生きている間に使うと、消してから書くまでの隙に置き直されうるので、
# 子の起動前か、子（と孫）の回収が済んだ後だけで使う
lanes_fresh_file() {
  rm -f -- "$1" 2>/dev/null || true
  [[ ! -e "$1" && ! -L "$1" ]] || lanes_die "書き込み先を空けられない（フォルダなど）: $1"
}

# logs/ の識別子（dev:inode）。symlink は辿らない
lanes_logdir_id() {
  "$LANES_PY" -I -c 'import os,sys
s=os.lstat(sys.argv[1]); print(f"{s.st_dev}:{s.st_ino}")' "$1" 2>/dev/null
}

# logs/ の直下に、ランチャが辿ってしまう物（symlink・ハードリンク（リンク数 2 以上の普通のファイル）・FIFO などの特殊ファイル）が無いか。
# 0 = 無い。1 = ある（名前を stderr に出す）。ランチャは子の後に logs/<label>.* をパスのまま書くので、
# ファイル 1 つでも外を指していると、サンドボックスの外にいるランチャが外のファイルを書き換えてしまう
lanes_logdir_entries_ok() {
  "$LANES_PY" -I -c 'import os,stat,sys
bad=[]
with os.scandir(sys.argv[1]) as it:
    for e in it:
        s=e.stat(follow_symlinks=False)
        if stat.S_ISLNK(s.st_mode) or (stat.S_ISREG(s.st_mode) and s.st_nlink > 1) or not (stat.S_ISREG(s.st_mode) or stat.S_ISDIR(s.st_mode)):
            bad.append(e.name)
for n in sorted(bad): print("  logs/" + n, file=sys.stderr)
sys.exit(1 if bad else 0)' "$1"
}

# logs/ に何かを書く前の検査（本物の起動は lanes_mark_start が、dry-run と prepare-screen-qa.sh はそれぞれが書く前に呼ぶ）。
# logs/ が symlink なら記録をリポの外へ書いてしまうので止める。中に symlink・ハードリンク・FIFO などの特殊ファイルがあれば止める
# （ランチャは logs/<label>.* をパスのまま書き、後の読み込みもパスのまま開くので、外を指す物があれば外を書き換え、FIFO があれば止まる）。
# logs/ が無ければ何もしない（作らない。作るのは呼び出し元）
lanes_logdir_require() {   # <logdir>
  local logdir="$1"
  [[ -e "$logdir" || -L "$logdir" ]] || return 0
  [[ -d "$logdir" && ! -L "$logdir" ]] || lanes_die "logs/ が本物のフォルダではない（symlink など）→ 起動禁止: $logdir"
  lanes_logdir_entries_ok "$logdir" || lanes_die "logs/ の中に symlink・ハードリンク・特殊ファイルがある（上に一覧）→ 起動禁止。中身を確かめてから消す: $logdir"
}

# 子（エージェント・確認コマンド）が logs/ を symlink や別のフォルダに差し替えていないか、中に外を指すファイルを置いていないか。
# 0 = 起動時と同じ本物のフォルダで、中身も安全
lanes_logdir_intact() {
  [[ -n "${LANES_LOGDIR:-}" ]] || return 0
  [[ -d "$LANES_LOGDIR" && ! -L "$LANES_LOGDIR" && "$(lanes_logdir_id "$LANES_LOGDIR")" == "${LANES_LOGDIR_ID:-}" ]] || return 1
  lanes_logdir_entries_ok "$LANES_LOGDIR"
}

# 子が終わった直後に呼ぶ。差し替えられていたら、そこへは何も書かずに止める（.done も書かない → lanes-status は DEAD）
lanes_logdir_check() {
  lanes_logdir_intact && return 0
  print -u2 -- "error: 実行中に logs/ が差し替えられた（logs/ 自体の symlink・別フォルダ、または中の symlink・ハードリンク・特殊ファイル）。記録を書かずに止める: $LANES_LOGDIR"
  LANES_DONE_WRITTEN=1
  exit 5
}

# 終了を記録。$1=終了コード $2=VERDICT 行 $3=補足（任意）。二重書きしない。
# zsh は関数形式の TRAPEXIT を `$(...)` の子シェル終了時にも走らせるので、子シェル（ZSH_SUBSHELL>0）からは絶対に書かない
lanes_mark_done() {
  local rc="$1" verdict="${2:-VERDICT: NONE}" note="${3:-}"
  (( ZSH_SUBSHELL )) && return 0
  [[ -n "${LANES_DONEFILE:-}" ]] || return 0
  (( ${LANES_DONE_WRITTEN:-1} )) && return 0
  LANES_DONE_WRITTEN=1
  if ! lanes_logdir_intact; then
    print -u2 -- "error: logs/ が差し替えられているので .done を書かない: $LANES_LOGDIR"
    return 0
  fi
  local elapsed=$(( ($(date +%s) - LANES_T0) / 60 ))
  {
    print -- "EXIT:$rc"
    print -- "$verdict"
    print -- "finished=$(lanes_now)"
    print -- "elapsed_min=$elapsed"
    [[ -n "$note" ]] && print -- "note=$note"
  } > "$LANES_DONEFILE"
  lanes_notify "$rc" "$verdict"
}

# ランチャが途中で死んでも .done を残す（DEAD と FAILED を区別する）。kill -9 だけは残せない → lanes-status は DEAD と出す
# zsh の注意: (1) 関数内の `trap ... EXIT` は関数終了時に発火する → トップレベル（この source 時）に TRAPxxx 関数で定義する
#            (2) 関数形式の TRAPEXIT は `$(...)` の子シェル終了時にも走る → ZSH_SUBSHELL で弾く（lanes_mark_done 側でも弾く）
#            (3) 関数内で set -e が発火すると TRAPEXIT は走らない → TRAPZERR も定義する
#            (4) `(( n++ ))` は n=0 で rc=1（set -e で死ぬ）。`n=$(( n + 1 ))` を使う
# シグナル時は記録した開始時刻を照合し、子とその配下へ TERM → 最大 5 秒 → KILL を送る。
# さらに最大 2 秒、消滅を確認してから .done を書く。lanes_start_child は通常終了でも同じ回収を行う。
lanes_kill_child() {
  [[ "${LANES_CHILD:-}" == <-> ]] || return 0
  local started="${LANES_CHILD_LSTART:-}"
  if [[ -z "$started" && -f "${LANES_PIDFILE:-}" ]]; then
    started="$(lanes_state_value "$(lanes_state_read "$LANES_PIDFILE")" child_lstart)"
  fi
  [[ -n "$started" ]] || { [[ "$(lanes_process_state "$LANES_CHILD" "")" == dead ]]; return $?; }
  local mode=stop
  [[ "${LANES_MANAGED_CHILD_PID:-}" == "$LANES_CHILD" ]] && mode=stop-supervisor
  "$LANES_PY" -I -c "$LANES_PROCESS_GUARD" "$mode" "$LANES_CHILD" "$started" || return $?
}

lanes_finish_after_stop() {
  typeset -g LANES_FINISH_RC="$1"
  local note="$2"
  if ! lanes_kill_child; then
    LANES_FINISH_RC=3
    note+=" / 子の回収未確認（生存確認してから再起動）"
  fi
  lanes_mark_done "$LANES_FINISH_RC" "VERDICT: NONE" "$note"
}
TRAPEXIT() { local st=$?; (( ZSH_SUBSHELL )) && return 0; lanes_finish_after_stop "$st" "ランチャが途中終了（EXIT trap）"; }
# 関数の中で set -e が発火すると zsh は TRAPEXIT を走らせない（zsh 5.9 実測）。ERR_EXIT で exit する直前に走る ZERR で .done を書く
# （`|| true` / `if` / `&&` / `wait || rc=$?` では走らない。二重書きは lanes_mark_done のガードで防ぐ）
TRAPZERR() { local st=$?; (( ZSH_SUBSHELL )) && return 0; lanes_finish_after_stop "$st" "ランチャが途中終了（set -e: 直前のコマンドが rc=${st}）"; }
TRAPHUP()  { (( ZSH_SUBSHELL )) && exit 129; lanes_finish_after_stop 129 "SIGHUP（起動元シェルが終了）"; exit "$LANES_FINISH_RC"; }
TRAPTERM() { (( ZSH_SUBSHELL )) && exit 143; lanes_finish_after_stop 143 "SIGTERM"; exit "$LANES_FINISH_RC"; }
TRAPINT()  { (( ZSH_SUBSHELL )) && exit 130; lanes_finish_after_stop 130 "SIGINT"; exit "$LANES_FINISH_RC"; }

# macOS 通知（失敗してもランチャは止めない。チャットへの自動投稿はしない）
lanes_notify() {
  [[ "${LANES_NOTIFY:-0}" == <-> ]] && (( LANES_NOTIFY )) || return 0
  command -v osascript >/dev/null 2>&1 || return 0
  local rc="$1" verdict="$2" state="完了"; (( rc != 0 )) && state="失敗"
  local msg="${LANES_LABEL:-lane} EXIT:$rc $verdict"; msg="${msg//[\"\\]/}"
  osascript -e "display notification \"$msg\" with title \"lanes $state\"" >/dev/null 2>&1 || true
}

# ---- レーン専用の作業場所（scratch）----
# レビュー役が自分の検証で ~/Downloads に一時 DB・ビルド・ログを置いた事故があった（置き場所の指示が届いていなかった）。
# ランチャごとに <LANES_SCRATCH_ROOT>/<repo>/<label>/ を作り、TMPDIR と LANES_SCRATCH をそこへ向け、プロンプトでも明示する。
# 中に .lane（worktree= / branch= / label= / lane=）を置き、cleanup-after-merge.sh はこれで「そのレーンの scratch」を見つけて消す。
lanes_scratch_guard() {   # 消してよい scratch パスか（root 配下 2 段以上・$HOME/Downloads 等ではない）
  local d="${1:A}" root="${LANES_SCRATCH_ROOT:A}"
  [[ -n "$root" && "$root" != "/" && "$root" != "${HOME:A}" && "$root" != "${HOME:A}/Downloads"* ]] || return 1
  [[ "$d" == "$root"/?*/?* ]] || return 1
  return 0
}
lanes_scratch_toplevel() { local t; t="$(git -C "$1" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)" || t="$1"; print -r -- "${t:A}"; }
lanes_scratch_repo() { local c; c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || c=""; c="${${c:h}:t}"; print -r -- "${c:-misc}"; }
# <wt> <label> → 使う scratch パスを表示（作らない。dry-run 用）
lanes_scratch_path() {
  local top base d n=1
  top="$(lanes_scratch_toplevel "$1")"
  base="$LANES_SCRATCH_ROOT/$(lanes_scratch_repo "$1")/$2"; d="$base"
  # 同じ label を別 worktree が使っていたら -2, -3 … にずらす（他レーンの scratch を消さない）。
  # .lane の無い既存のもの（LANES_SCRATCH_ROOT を広い場所にしたときの、レーンと関係ない同名のフォルダ・ファイル）も使わずにずらす。
  # 使うと .lane を書き込み、後片付けがそのフォルダを消してしまう。
  # .lane は子も書ける scratch の中にあるので、待たずに開いて読む（確かめた後に FIFO へ差し替わっても止まらない。読めなければ使わずにずらす）
  while [[ -e "$d" || -L "$d" ]] && ! [[ -d "$d" && ! -L "$d" && -f "$d/.lane" && ! -L "$d/.lane" \
      && "$(lanes_state_value "$(lanes_state_read "$d/.lane")" worktree)" == "$top" ]]; do n=$(( n + 1 )); d="$base-$n"; done
  print -r -- "$d"
}
# <wt> <label> <lane>: scratch を作り、LANES_SCRATCH / TMPDIR を export。.pid にも scratch= を残す
lanes_scratch_prepare() {
  local wt="$1" label="$2" lane="$3" d top br
  d="$(lanes_scratch_path "$wt" "$label")"
  lanes_scratch_guard "$d" || lanes_die "scratch の置き場所が不正: ${d}（LANES_SCRATCH_ROOT=${LANES_SCRATCH_ROOT}）"
  mkdir -p "$d" || lanes_die "scratch を作れない: $d"
  top="$(lanes_scratch_toplevel "$wt")"
  br="$(git -C "$wt" branch --show-current 2>/dev/null)"; [[ -n "$br" ]] || br="detached"
  # 同じ label の前回の実行が scratch に symlink などを残していても辿らない（子の起動前なので消してから書けば安全）
  lanes_fresh_file "$d/.lane"
  { print -r -- "worktree=$top"; print -r -- "branch=$br"; print -r -- "label=$label"; print -r -- "lane=$lane"; print -r -- "updated=$(lanes_now)"; } > "$d/.lane"
  typeset -gx LANES_SCRATCH="$d" TMPDIR="$d/"
  if [[ -n "${LANES_PIDFILE:-}" && -f "${LANES_PIDFILE:-}" ]]; then
    typeset -g LANES_PIDFILE_BASE="${LANES_PIDFILE_BASE:-}
scratch=$d"
    print -r -- "scratch=$d" >> "$LANES_PIDFILE"
  fi
  return 0
}
# プロンプトに足す置き場所の指示（Codex は developer_instructions、Claude はプロンプト先頭）
lanes_scratch_rule() {
  local d="$1"
  cat <<EOT
# 一時ファイルの置き場所（絶対）
- 検証で作るものは全部 \`$d\` の下に置く（環境変数 \`\$LANES_SCRATCH\` と \`\$TMPDIR\` も同じ場所）。対象: 一時 DB（initdb のデータ・ソケット）、ビルド出力、ログ、diff / patch、CSV、スクショ、clone・コピーした作業ツリー。
- \`mktemp -d\` はパスを付けずに使う（\`\$TMPDIR\` に作られる）。\`~/Downloads\`・\`\$HOME\` 直下・デスクトップ・\`/tmp\` には絶対に置かない。
- 一時 PostgreSQL は \`-k "\$LANES_SCRATCH"\` 等でソケットもこの下に置き、終わったら \`pg_ctl -D <データ> stop -m fast\` で止める（消すのは後片付けで自動）。
- このフォルダは ${LANES_BASE_BRANCH:-develop} へのマージ後の後片付けで丸ごと消える。残したい結論は最終報告に書く。
EOT
}
