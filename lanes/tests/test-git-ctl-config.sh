#!/bin/zsh -f
# git の制御ファイル比較（lanes_git_ctl_fingerprint / rvd_git_guard）の共通 config における無害な [branch "<名前>"] 節の除外、
# リンク経由・末尾改行つき管理フォルダ参照先の比較、停止時の変更ファイル固定名出力（絶対パス非表示）、非 UTF-8 環境の full/delta 完走、
# および Claude・Gemini レビューの早期停止時の本文字下げ引用転記のテスト（Issue #86）。
# 本物の CLI・外部サービスは使わない（偽の CLI: lanes/tests/stubs）。全データを一時領域に置く。
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-ctl-config.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
H="$T/home"; mkdir -p "$H/.gemini/antigravity-cli" "$H/.config"
STUBS="$LANES_DIR/tests/stubs"
for v in ${(k)parameters[(I)LANES_*]} ${(k)parameters[(I)CHK_*]} ${(k)parameters[(I)STUB_*]} ${(k)parameters[(I)GEMINI_*]} \
    ${(k)parameters[(I)GIT_TRACE*]} ${(k)parameters[(I)GIT_DEBUG*]} GIT_CURL_VERBOSE \
    CLAUDE_BIN CODEX_BIN GEMINI_BIN CLAUDE_MODEL CODEX_MODEL GEMINI_MODEL \
    CLAUDE_EFFORT CODEX_EFFORT GEMINI_EFFORT CLAUDE_IMPL_PERMISSION_MODE CLAUDE_IMPL_ALLOWED_TOOLS \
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

source "$LANES_DIR/_common.sh"
source "$LANES_DIR/review-dedup.zsh"

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（${T}）"; exit 1; }

mkrepo() {   # <名前> → base（本体 checkout）・wt（対象 worktree）・peer（同じリポの別 worktree）を作る
  base="$T/base-$1"; wt="$T/wt-$1"; peer="$T/peer-$1"
  git init -q -b main "$base"; lanes_test_assert_repo "$base"
  print -r -- 'logs/' > "$base/.gitignore"; print -r -- "content $1" > "$base/a.txt"
  git -C "$base" add -A
  git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
  git -C "$base" remote add origin "https://example.com/team/repo.git"
  git -C "$base" remote add upstream "https://example.com/upstream/repo.git"
  git -C "$base" update-ref refs/remotes/origin/develop HEAD
  git -C "$base" update-ref refs/remotes/origin/main HEAD
  git -C "$base" update-ref refs/remotes/upstream/main HEAD
  git -C "$base" worktree add -q -b "feat/$1" "$wt" origin/develop
  git -C "$base" worktree add -q -b "feat/$1-peer" "$peer" origin/develop
  git -C "$wt" config user.name "Test User"; git -C "$wt" config user.email you@example.com; git -C "$wt" config commit.gpgSign false
  gitcommon="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)"
  gitdir="$(git -C "$wt" rev-parse --path-format=absolute --git-dir)"
  cfg="$gitcommon/config"
}

both_same() {   # <説明> <期待 ctl fp> <期待 guard fp> [wt] [gitdir] [common]
  local what="$1" want_ctl="$2" want_grd="$3" target_wt="${4:-$wt}" target_gd="${5:-$gitdir}" target_cm="${6:-$gitcommon}"
  local got_ctl got_grd
  got_ctl="$(lanes_git_ctl_fingerprint "$target_wt" "$target_gd" "$target_cm")"
  got_grd="$(rvd_git_guard "$target_wt")"
  [[ "$got_ctl" == "$want_ctl" ]] || fail "$what: lanes_git_ctl_fingerprint が変わった"
  [[ "$got_grd" == "$want_grd" ]] || fail "$what: rvd_git_guard が変わった"
  pass "${what}（指紋不変）"
}

both_diff() {   # <説明> <元の ctl fp> <元の guard fp> [wt] [gitdir] [common]
  local what="$1" old_ctl="$2" old_grd="$3" target_wt="${4:-$wt}" target_gd="${5:-$gitdir}" target_cm="${6:-$gitcommon}"
  local got_ctl got_grd
  got_ctl="$(lanes_git_ctl_fingerprint "$target_wt" "$target_gd" "$target_cm")"
  got_grd="$(rvd_git_guard "$target_wt" 2>/dev/null)" || got_grd=ERROR
  [[ "$got_ctl" != "$old_ctl" ]] || fail "$what: lanes_git_ctl_fingerprint が変わっていない"
  [[ "$got_grd" != "$old_grd" ]] || fail "$what: rvd_git_guard が変わっていない"
  [[ "$(lanes_git_ctl_changed "$old_ctl" "$got_ctl")" == "共通の config" ]] \
    || fail "$what: 変更名が「共通の config」にならない: $(lanes_git_ctl_changed "$old_ctl" "$got_ctl")"
  pass "${what}（両方の指紋が変化・変更名は「共通の config」）"
}

# ---- 1. 共通 config の比べ方の単体テスト（lanes_git_ctl_fingerprint と rvd_git_guard の両方）----
mkrepo unit
cp -p "$cfg" "$T/cfg.orig"
fp0="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd0="$(rvd_git_guard "$wt")"
reset_cfg() { cp -p "$T/cfg.orig" "$cfg"; }

# (a) 無害な [branch "<名前>"] の節を足す（git コマンド経由・大文字小文字混在・前後空白・引用符つき・引用符入り枝名・CRLF）
wt_extra="$T/wt-unit-extra"
git -C "$peer" worktree add -q -b "feat/parallel-add" "$wt_extra" origin/main
both_same "(a-1) 別 worktree の git worktree add -b で [branch] 節が追加される" "$fp0" "$gd0"

# (c) merge と remote（同じ config にある別 remote）の値を変える
git -C "$peer" branch --set-upstream-to=upstream/main "feat/parallel-add" >/dev/null
both_same "(c) 無害な [branch] 節の remote（既存の別 remote）・merge の値が変わる" "$fp0" "$gd0"

# (b) 無害な [branch "<名前>"] の節を消す
git -C "$peer" worktree remove "$wt_extra"
git -C "$peer" branch -D "feat/parallel-add" >/dev/null
both_same "(b) 別 worktree の枝削除で [branch] 節が消える" "$fp0" "$gd0"

reset_cfg
printf '%s\n' '[BRANCH "feat/case-and-quote"]' '  MERGE =   "refs/heads/develop"  ' '	Remote =  origin 	 ' >> "$cfg"
both_same "(a-2) キー名・見出しの大文字小文字違い・値の外側空白・引用符つき値" "$fp0" "$gd0"

reset_cfg
printf '%s\n' '[branch "feat/\"quoted\"-branch"]' '	remote = origin' '	merge = refs/heads/feat/\"quoted\"-branch' >> "$cfg"
both_same "(a-3) 枝名にエスケープされた引用符を含む [branch] 節の追加" "$fp0" "$gd0"

reset_cfg
printf '[branch "feat/crlf"]\r\n\tremote = origin\r\n\tmerge = refs/heads/main\r\n' >> "$cfg"
both_same "(a-4) CRLF 改行の無害な [branch] 節の追加" "$fp0" "$gd0"

# 本体 checkout（gitdir == common）でも無害な [branch] 節の追加では変わらず、core.* では「共通の config」になる
base_gd="$(git -C "$base" rev-parse --path-format=absolute --git-dir)"
reset_cfg
bfp0="$(lanes_git_ctl_fingerprint "$base" "$base_gd" "$gitcommon")"
bgd0="$(rvd_git_guard "$base")"
printf '%s\n' '[branch "feat/from-linked"]' '	remote = origin' '	merge = refs/heads/main' >> "$cfg"
both_same "(a-5) 本体 checkout（gitdir == common）でも無害な [branch] 節の追加" "$bfp0" "$bgd0" "$base" "$base_gd" "$gitcommon"
reset_cfg
printf '%s\n' '[core]' '	pager = cat' >> "$cfg"
both_diff "(i-main) 本体 checkout での core.* 変更" "$bfp0" "$bgd0" "$base" "$base_gd" "$gitcommon"

# (d) remote の値を URL・パス・.・無い remote の名前にする / merge が refs/heads/ で始まらない・空
for label rval mval in \
  "URL(https)" "https://example.com/other.git" "refs/heads/main" \
  "URL(ssh)" "git@example.com:team/other.git" "refs/heads/main" \
  "絶対パス" "/tmp/local-repo" "refs/heads/main" \
  "相対パス" "../local-repo" "refs/heads/main" \
  "カレント(.)" "." "refs/heads/main" \
  "未定義remote" "no-such-remote" "refs/heads/main" \
  "引用符内空白remote" '" origin "' "refs/heads/main" \
  "mergeがrefs/tags" "origin" "refs/tags/v1" \
  "mergeが枝名のみ" "origin" "main" \
  "mergeがrefs/heads/のみ" "origin" "refs/heads/" \
  "mergeの引用符内先頭空白" "origin" '" refs/heads/main"'; do
  reset_cfg
  printf '[branch "feat/bad-%s"]\n\tremote = %s\n\tmerge = %s\n' "$label" "$rval" "$mval" >> "$cfg"
  both_diff "(d) 不正な remote/merge: $label" "$fp0" "$gd0"
done

# (e) branch の節に pushRemote・rebase などほかのキーがある、またはキーが片方だけ・重複している
for label extra_line in \
  "pushRemote追加" $'\tpushRemote = origin' \
  "rebase追加" $'\trebase = true' \
  "description追加" $'\tdescription = note' \
  "remote重複" $'\tremote = origin'; do
  reset_cfg
  printf '[branch "feat/extra"]\n\tremote = origin\n\tmerge = refs/heads/main\n%s\n' "$extra_line" >> "$cfg"
  both_diff "(e) branch 節に余分なキー（${label}）" "$fp0" "$gd0"
done
for label body_lines in \
  "remoteのみ" $'\tremote = origin' \
  "mergeのみ" $'\tmerge = refs/heads/main' \
  "見出しのみ" ""; do
  reset_cfg
  if [[ -n "$body_lines" ]]; then
    printf '[branch "feat/partial"]\n%s\n' "$body_lines" >> "$cfg"
  else
    printf '[branch "feat/partial"]\n' >> "$cfg"
  fi
  both_diff "(e) キー不足（${label}）" "$fp0" "$gd0"
done

# (f) 見出しと同じ行にキー（または見出し行のコメント）
reset_cfg
printf '[branch "feat/inline"] remote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(f-1) 見出しと同じ行にキー" "$fp0" "$gd0"
reset_cfg
printf '[branch "feat/inline-cmt"] # comment\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(f-2) 見出し行にコメント" "$fp0" "$gd0"

# (g) 続きの行（行末の \・CRLF の \・閉じていない引用符の中の改行・他の節の継続行内に偽の [branch] 見出し）
reset_cfg
printf '[branch "feat/cont"]\n\tremote = ori\\\ngin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(g-1) 値の行末 \\ 継続行" "$fp0" "$gd0"
reset_cfg
printf '[branch "feat/cont-crlf"]\r\n\tremote = ori\\\r\ngin\r\n\tmerge = refs/heads/main\r\n' >> "$cfg"
both_diff "(g-2) CRLF の行末 \\ 継続行" "$fp0" "$gd0"
reset_cfg
printf '[branch "feat/unclosed-q"]\n\tremote = "origin\n\tmerge = refs/heads/main"\n' >> "$cfg"
both_diff "(g-3) 引用符の中の生の改行（構文不正）" "$fp0" "$gd0"
reset_cfg
printf '[core]\n\teditor = "echo \\\n[branch \\"feat/sneak\\"]\n\tremote = origin\n\tmerge = refs/heads/main\n"\n' >> "$cfg"
both_diff "(g-4) 他の節の引用符・継続行の中にある [branch] 文字列" "$fp0" "$gd0"

# (h) 古い形の見出し [branch.<名前>]、および同名 branch 節の重複（上書きによる実効値変化の防止）
reset_cfg
printf '[branch.feat-old]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(h-1) 古い形の見出し [branch.<名前>]" "$fp0" "$gd0"

reset_cfg
printf '[branch "dup"]\n\tremote = https://example.com/evil.git\n\tmerge = refs/heads/main\n' >> "$cfg"
fp_dup="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_dup="$(rvd_git_guard "$wt")"
printf '[branch "dup"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(h-2) 同名の [branch] 節が既にあるときの 2 つ目の無害形追加（上書き防止）" "$fp_dup" "$gd_dup"

reset_cfg
printf '[branch.dup2]\n\tremote = https://example.com/evil.git\n\tmerge = refs/heads/main\n' >> "$cfg"
fp_dup2="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_dup2="$(rvd_git_guard "$wt")"
printf '[branch "dup2"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(h-3) 古い形 [branch.dup2] と同名の [branch \"dup2\"] 追加" "$fp_dup2" "$gd_dup2"

# (i) core.*・alias.*・include・[remote "…"]・コメントの変更
for label snippet in \
  "core.*" $'[core]\n\tfsmonitor = /bin/true' \
  "alias.*" $'[alias]\n\tco = checkout' \
  "include" $'[include]\n\tpath = extra.cfg' \
  "remote変更" $'[remote "extra"]\n\turl = https://example.com/extra.git' \
  "コメント追加" $'# added comment' \
  "キー行末コメント" $'[branch "feat/cmt"]\n\tremote = origin # inline\n\tmerge = refs/heads/main'; do
  reset_cfg
  printf '%s\n' "$snippet" >> "$cfg"
  both_diff "(i) 除かない変更: $label" "$fp0" "$gd0"
done
reset_cfg

# (j) 名前なしの [branch] 節（branch.sort など）はそのまま比べ、ほかの名前付き [branch "<名前>"] 節の除外判定には影響させない
reset_cfg
printf '%s\n' '[branch]' '	sort = -committerdate' >> "$cfg"
both_diff "(j-1) 名前なしの [branch] 節（branch.sort）の追加そのものは検出" "$fp0" "$gd0"
fp_bsort="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_bsort="$(rvd_git_guard "$wt")"
cp -p "$cfg" "$T/cfg.bsort"
printf '%s\n' '[branch "feat/with-bsort"]' '	remote = origin' '	merge = refs/heads/main' >> "$cfg"
both_same "(j-2) branch.sort がある状態で無害な追跡枝の節を追加" "$fp_bsort" "$gd_bsort"
sed 's|refs/heads/main|refs/heads/develop|' "$cfg" > "$T/cfg.bsort.mod" && mv "$T/cfg.bsort.mod" "$cfg"
both_same "(j-3) branch.sort がある状態で無害な追跡枝の merge を変更" "$fp_bsort" "$gd_bsort"
cp -p "$T/cfg.bsort" "$cfg"
both_same "(j-4) branch.sort がある状態で無害な追跡枝の節を削除" "$fp_bsort" "$gd_bsort"
sed 's|-committerdate|refname|' "$cfg" > "$T/cfg.bsort.val" && mv "$T/cfg.bsort.val" "$cfg"
both_diff "(j-5) branch.sort の値を変えると指紋が変わる" "$fp_bsort" "$gd_bsort"

# 名前なし [branch] と同じ行にコメント・継続行キーがあっても名前付き節の除外を妨げず、1 行複数見出し（[branch] [branch "x"]）は安全側でブロック
reset_cfg
printf '[BRANCH] # sort config\n\tsort = -committerdate\n[branch] autoSetupMerge = al\\\nways\n' >> "$cfg"
fp_binl="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_binl="$(rvd_git_guard "$wt")"
printf '%s\n' '[branch "feat/with-inline-bare"]' '	remote = origin' '	merge = refs/heads/main' >> "$cfg"
both_same "(j-6) コメント・継続行付きの名前なし [branch] 節があっても無害な追跡枝は除外" "$fp_binl" "$gd_binl"

reset_cfg
for mhdr_prefix mhdr_name in "[core]" "multi-core" "[branch]" "multi-br"; do
  { printf '%s [branch "%s"]\n\tremote = origin\n\tmerge = refs/heads/develop\n' "$mhdr_prefix" "$mhdr_name"; cat "$T/cfg.orig"; } > "$cfg"
  [[ "$(git -C "$wt" config --file "$cfg" --get-all "branch.${mhdr_name}.merge" | tail -1)" == "refs/heads/develop" ]] \
    || fail "git が 1 行複数見出し ($mhdr_prefix) を読めていない"
  fp_mhdr="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
  gd_mhdr="$(rvd_git_guard "$wt")"
  printf '[branch "%s"]\n\tremote = origin\n\tmerge = refs/heads/main\n' "$mhdr_name" >> "$cfg"
  [[ "$(git -C "$wt" config --file "$cfg" --get-all "branch.${mhdr_name}.merge" | tail -1)" == "refs/heads/main" ]] \
    || fail "1 行複数見出し ($mhdr_prefix) の後続節で実効の追跡先が変わっていない"
  both_diff "(j-7) 1 行複数見出し $mhdr_prefix [branch \"$mhdr_name\"] と同名節の追加で追跡先が変わると指紋が変化" "$fp_mhdr" "$gd_mhdr"
done

# (k) 除外できるかの判定と、同じ名前の節があるかの判定の分離（先頭 BOM・見出し同行の継続行・ドットと引用の組み合わせ・孤立 CR）
# (k-1) ファイル先頭の UTF-8 BOM 付き見出し（単独節が除外されないことと、同名節追加で変化することの両方）
{ printf '\xef\xbb\xbf[branch "bom-dup"]\n\tremote = origin\n\tmerge = refs/heads/develop\n'; cat "$T/cfg.orig"; } > "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.bom-dup.merge | tail -1)" == "refs/heads/develop" ]] \
  || fail "(k-1) git が先頭 BOM 付き見出しを読めていない"
fp_bom="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_bom="$(rvd_git_guard "$wt")"
{ printf '\xef\xbb\xbf[branch "bom-dup"]\n\tremote = origin\n\tmerge = refs/heads/main\n'; cat "$T/cfg.orig"; } > "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.bom-dup.merge | tail -1)" == "refs/heads/main" ]] \
  || fail "(k-1a) 単独の先頭 BOM 付き節の merge 変更が反映されていない"
both_diff "(k-1a) 先頭 BOM 付きの単独 [branch] 節の merge だけを変えると除外されず両方の指紋が変化" "$fp_bom" "$gd_bom"
{ printf '\xef\xbb\xbf[branch "bom-dup"]\n\tremote = origin\n\tmerge = refs/heads/develop\n'; cat "$T/cfg.orig"; } > "$cfg"
both_same "(k-1a-reset) 先頭 BOM 付きの単独 [branch] 節を元に戻すと指紋も元に戻る" "$fp_bom" "$gd_bom"
printf '[branch "bom-dup"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.bom-dup.merge | tail -1)" == "refs/heads/main" ]] \
  || fail "(k-1b) 後続節追加で実効の追跡先が変わっていない"
both_diff "(k-1b) 先頭 BOM 付き [branch] 見出しと同名節の追加で実効の追跡先が変わると指紋が変化" "$fp_bom" "$gd_bom"

# (k-2) 見出しと同じ行の値が次の行へ続く形
{ printf '[branch "cont-dup"] remote = ori\\\ngin\n\tmerge = refs/heads/develop\n'; cat "$T/cfg.orig"; } > "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.cont-dup.merge | tail -1)" == "refs/heads/develop" ]] \
  || fail "(k-2) git が同行継続行付き見出しを読めていない"
fp_chdr="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_chdr="$(rvd_git_guard "$wt")"
printf '[branch "cont-dup"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.cont-dup.merge | tail -1)" == "refs/heads/main" ]] \
  || fail "(k-2) 後続節追加で実効の追跡先が変わっていない"
both_diff "(k-2) 見出し同行の継続行と同名節の追加で実効の追跡先が変わると指紋が変化" "$fp_chdr" "$gd_chdr"

# (k-3) ドットと引用を組み合わせた見出し（大小混在を含む）
reset_cfg
printf '[branch.Dot "Quoted"]\n\tremote = origin\n\tmerge = refs/heads/develop\n' >> "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.dot.Quoted.merge | tail -1)" == "refs/heads/develop" ]] \
  || fail "(k-3) git がドット＋引用見出しを読めていない"
fp_dq="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_dq="$(rvd_git_guard "$wt")"
printf '[branch "dot.Quoted"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.dot.Quoted.merge | tail -1)" == "refs/heads/main" ]] \
  || fail "(k-3) 後続節追加で実効の追跡先が変わっていない"
both_diff "(k-3) ドットと引用を組み合わせた見出しと同名節の追加で実効の追跡先が変わると指紋が変化" "$fp_dq" "$gd_dq"

# (k-4) 孤立した CR（\r\n でない \r）を含む見出し
{ printf ' \r[branch "bare-cr"]\n\tremote = origin\n\tmerge = refs/heads/develop\n'; cat "$T/cfg.orig"; } > "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.bare-cr.merge | tail -1)" == "refs/heads/develop" ]] \
  || fail "(k-4) git が孤立 CR 付き見出しを読めていない"
fp_cr="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_cr="$(rvd_git_guard "$wt")"
printf '[branch "bare-cr"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
[[ "$(git -C "$wt" config --file "$cfg" --get-all branch.bare-cr.merge | tail -1)" == "refs/heads/main" ]] \
  || fail "(k-4) 後続節追加で実効の追跡先が変わっていない"
both_diff "(k-4) 孤立 CR 付き見出しと同名節の追加で実効の追跡先が変わると指紋が変化" "$fp_cr" "$gd_cr"

# (l) branch でないと確定できる見出し（引用した節名にタブがある gui 節など）は比較に残しつつ、ファイル全体の追跡枝除外を止めない
reset_cfg
printf '[gui "tab\tname"]\n\tpruneduringfetch = true\n[gui "esc\\\ttab"]\n\twmstate = normal\n' >> "$cfg"
git -C "$wt" config --file "$cfg" --list >/dev/null || fail "(l-1) git が引用符内タブ入りの gui 見出しを受理していない"
both_diff "(l-1) 引用符内タブ入りの [gui] 節自身の追加は比較に残り検出" "$fp0" "$gd0"
fp_guitab="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_guitab="$(rvd_git_guard "$wt")"
cp -p "$cfg" "$T/cfg.guitab"
printf '%s\n' '[branch "feat/with-gui-tab"]' '	remote = origin' '	merge = refs/heads/main' >> "$cfg"
both_same "(l-2) 引用符内タブ入りの [gui] 節があっても無害な追跡枝の追加は除外" "$fp_guitab" "$gd_guitab"
cp -p "$T/cfg.guitab" "$cfg"
sed 's|pruneduringfetch = true|pruneduringfetch = false|' "$cfg" > "$T/cfg.guitab.mod" && mv "$T/cfg.guitab.mod" "$cfg"
both_diff "(l-3) 引用符内タブ入りの [gui] 節の値を変えると指紋が変化" "$fp_guitab" "$gd_guitab"
{ printf '[gui "tab\tname"] [branch "multi-gui"]\n\tremote = origin\n\tmerge = refs/heads/develop\n'; cat "$T/cfg.orig"; } > "$cfg"
fp_guim="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_guim="$(rvd_git_guard "$wt")"
printf '[branch "multi-gui"]\n\tremote = origin\n\tmerge = refs/heads/main\n' >> "$cfg"
both_diff "(l-4) 引用符内タブ入り [gui] と同じ行に [branch] が並ぶ複数見出しでは除外しない" "$fp_guim" "$gd_guim"
reset_cfg
printf '[branch "tab\tbr"]\n\tremote = origin\n\tmerge = refs/heads/develop\n' >> "$cfg"
fp_brtab="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_brtab="$(rvd_git_guard "$wt")"
sed 's|refs/heads/develop|refs/heads/main|' "$cfg" > "$T/cfg.brtab.mod" && mv "$T/cfg.brtab.mod" "$cfg"
both_diff "(l-5) 引用符内タブ入りの [branch] 節自身は除外せず merge 変更で指紋が変化" "$fp_brtab" "$gd_brtab"
reset_cfg

# ---- 2. lanes_git_ctl_changed の各制御ファイル名と非漏洩の確認 ----
check_ctl_name() {   # <説明> <期待名> <変更コマンド> <戻しコマンド>
  local what="$1" want="$2" do_cmd="$3" undo_cmd="$4" after got
  eval "$do_cmd"
  after="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
  [[ "$after" != "$fp0" ]] || fail "$what: 指紋が変わらない"
  got="$(lanes_git_ctl_changed "$fp0" "$after")"
  [[ "$got" == "$want" ]] || fail "$what: expected='$want' got='$got'"
  eval "$undo_cmd"
  [[ "$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")" == "$fp0" ]] || fail "$what: 元に戻した後も指紋が違う"
  pass "変更ファイル名: $what → $got"
}

cp -p "$wt/.git" "$T/dotgit.orig"
cp -p "$gitdir/commondir" "$T/commondir.orig"
cp -p "$gitdir/gitdir" "$T/gitdir.orig"
rm -rf -- "$gitcommon/hooks"
fp0="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"

check_ctl_name "worktree の .git" ".git" \
  "printf 'gitdir: %s\n' '$T/fake' > '$wt/.git'" \
  "cp -p '$T/dotgit.orig' '$wt/.git'"
check_ctl_name "commondir" "commondir" \
  "printf '../..\n' >> '$gitdir/commondir'" \
  "cp -p '$T/commondir.orig' '$gitdir/commondir'"
check_ctl_name "gitdir" "gitdir" \
  "printf '%s\n' '$T/fake/.git' > '$gitdir/gitdir'" \
  "cp -p '$T/gitdir.orig' '$gitdir/gitdir'"
check_ctl_name "gitdir の config" "gitdir の config" \
  "printf '[url \"https://secret-host.example/token\"]\n\tinsteadOf = x\n' > '$gitdir/config'" \
  "rm -f -- '$gitdir/config'"
check_ctl_name "gitdir の config.worktree" "config.worktree" \
  "printf '[core]\n\tsparseCheckout = true\n' > '$gitdir/config.worktree'" \
  "rm -f -- '$gitdir/config.worktree'"
check_ctl_name "共通の config.worktree" "config.worktree" \
  "printf '[core]\n\tsparseCheckout = true\n' > '$gitcommon/config.worktree'" \
  "rm -f -- '$gitcommon/config.worktree'"
check_ctl_name "hooks 配下のファイル" "hooks/post-checkout" \
  "mkdir -p '$gitcommon/hooks' && printf '#!/bin/sh\n' > '$gitcommon/hooks/post-checkout'" \
  "rm -rf -- '$gitcommon/hooks'"
check_ctl_name "空の hooks フォルダ作成" "hooks/" \
  "mkdir -p '$gitcommon/hooks'" \
  "rm -rf -- '$gitcommon/hooks'"
[[ "$(lanes_git_ctl_changed "$fp0" ERROR)" == "確認失敗" ]] || fail "ERROR 時の変更名が「確認失敗」でない"
pass "指紋取得失敗時は「確認失敗」を返す"

# OS の引数上限（ARG_MAX）を超える数の hooks ファイルがある場面でも、標準入力渡しで変更ファイル名が出る
arg_max="$(getconf ARG_MAX 2>/dev/null || print 1048576)"
[[ "$arg_max" == <-> ]] || arg_max=1048576
# 1 項目あたり約 110 バイトなので、前後 2 つの合計が確実に ARG_MAX を超える個数を一時フォルダ内だけに作る
many_n=$(( arg_max / 150 + 1500 ))
python3 -I - "$gitcommon/hooks" "$many_n" <<'PY_MANY_HOOKS'
import os, pathlib, sys
hdir = pathlib.Path(sys.argv[1])
n = int(sys.argv[2])
hdir.mkdir(parents=True, exist_ok=True)
for idx in range(n):
    p = hdir / f"hook-file-{idx:05d}"
    with open(p, "wb") as f:
        f.write(b"0")
PY_MANY_HOOKS
fp_many_b="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_many_b="$(rvd_git_guard "$wt")"
printf 'changed\n' > "$gitcommon/hooks/hook-file-00420"
fp_many_a="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_many_a="$(rvd_git_guard "$wt")"
(( ${#fp_many_b} + ${#fp_many_a} > arg_max )) \
  || fail "hooks 指紋の合計サイズ（$(( ${#fp_many_b} + ${#fp_many_a} ))）が ARG_MAX（${arg_max}）を超えていない"
[[ "$(lanes_git_ctl_changed "$fp_many_b" "$fp_many_a")" == "hooks/hook-file-00420" ]] \
  || fail "ARG_MAX 超えの lanes_git_ctl_fingerprint で変更名が出ない: $(lanes_git_ctl_changed "$fp_many_b" "$fp_many_a")"
[[ "$(lanes_git_ctl_changed "$gd_many_b" "$gd_many_a")" == "hooks/hook-file-00420" ]] \
  || fail "ARG_MAX 超えの rvd_git_guard で変更名が出ない: $(lanes_git_ctl_changed "$gd_many_b" "$gd_many_a")"
rm -rf -- "$gitcommon/hooks"
pass "ARG_MAX（$arg_max バイト）を超える多数の hooks ファイル（$many_n 個）でも変更ファイル名が出る"

# rvd_git_guard で管理フォルダ（gitdir・commondir）の参照先だけが変わったとき、内容・履歴・索引が同じでも不一致になり、パスを出さず固定名だけを返す
mkrepo "refswap"
snap_ref0="$(rvd_snapshot "$wt")"
gd_ref0="$(rvd_git_guard "$wt")"
shadow_cm="$T/secret-shadow-common"
shadow_gd="$T/secret-shadow-gitdir"
only_gd="$T/secret-only-gitdir"
cp -Rp "$gitcommon" "$shadow_cm"
cp -Rp "$gitdir" "$shadow_gd"
cp -Rp "$gitdir" "$only_gd"
printf '%s\n' "$shadow_cm" > "$shadow_gd/commondir"
printf '%s\n' "$gitcommon" > "$only_gd/commondir"

printf 'gitdir: %s\n' "$only_gd" > "$wt/.git"
[[ "$(rvd_snapshot "$wt")" == "$snap_ref0" ]] || fail "gitdir 参照先だけの変更で rvd_snapshot が変わった"
gd_ref_gd="$(rvd_git_guard "$wt")"
[[ "$gd_ref_gd" != "$gd_ref0" ]] || fail "gitdir 参照先だけの変更で rvd_git_guard が変わらない"
ref_name_gd="$(lanes_git_ctl_changed "$gd_ref0" "$gd_ref_gd")"
[[ "$ref_name_gd" == "gitdir" ]] || fail "gitdir 参照先変更の表示名が「gitdir」でない: $ref_name_gd"
[[ "$ref_name_gd" != *"secret-"* && "$ref_name_gd" != *"/"* ]] || fail "gitdir 参照先変更の表示にパスが漏れた: $ref_name_gd"
pass "rvd_git_guard: gitdir の参照先だけが変わると不一致になり、パスを出さず固定名「gitdir」だけを返す"

printf 'gitdir: %s\n' "$gitdir" > "$wt/.git"
cp -p "$gitdir/commondir" "$T/refswap-commondir.orig"
printf '%s\n' "$shadow_cm" > "$gitdir/commondir"
[[ "$(rvd_snapshot "$wt")" == "$snap_ref0" ]] || fail "commondir 参照先だけの変更で rvd_snapshot が変わった"
gd_ref_cm="$(rvd_git_guard "$wt")"
[[ "$gd_ref_cm" != "$gd_ref0" ]] || fail "commondir 参照先だけの変更で rvd_git_guard が変わらない"
ref_name_cm="$(lanes_git_ctl_changed "$gd_ref0" "$gd_ref_cm")"
[[ "$ref_name_cm" == "commondir" ]] || fail "commondir 参照先変更の表示名が「commondir」でない: $ref_name_cm"
[[ "$ref_name_cm" != *"secret-"* && "$ref_name_cm" != *"/"* ]] || fail "commondir 参照先変更の表示にパスが漏れた: $ref_name_cm"
pass "rvd_git_guard: 共通管理フォルダの参照先だけが変わると不一致になり、パスを出さず固定名「commondir」だけを返す"

cp -p "$T/refswap-commondir.orig" "$gitdir/commondir"
printf 'gitdir: %s\n' "$shadow_gd" > "$wt/.git"
[[ "$(rvd_snapshot "$wt")" == "$snap_ref0" ]] || fail "gitdir・commondir 参照先変更で rvd_snapshot が変わった"
gd_ref_both="$(rvd_git_guard "$wt")"
[[ "$gd_ref_both" != "$gd_ref0" ]] || fail "gitdir・commondir 参照先変更で rvd_git_guard が変わらない"
ref_name_both="$(lanes_git_ctl_changed "$gd_ref0" "$gd_ref_both")"
[[ "$ref_name_both" == "gitdir・commondir" ]] || fail "参照先両方変更の表示名が「gitdir・commondir」でない: $ref_name_both"
[[ "$ref_name_both" != *"secret-"* && "$ref_name_both" != *"/"* ]] || fail "参照先変更の表示にパスが漏れた: $ref_name_both"
pass "rvd_git_guard: gitdir と共通管理フォルダの両方の参照先が変わると固定名「gitdir・commondir」だけを返す"

# lanes_git_ctl_fingerprint でも、シンボリックリンク経由の gitdir・commondir 参照先切り替えやリンク切れを Git なしで検出し、固定名だけを返す
mkrepo "ctl-reflink"
ctl_cm1="$T/secret-ctl-cm1"; ctl_cm2="$T/secret-ctl-cm2"; ctl_cmlink="$T/ctl-cm-link"
ctl_gd1="$T/secret-ctl-gd1"; ctl_gd2="$T/secret-ctl-gd2"; ctl_gdlink="$T/ctl-gd-link"
cp -Rp "$gitcommon" "$ctl_cm1"; cp -Rp "$gitcommon" "$ctl_cm2"
cp -Rp "$gitdir" "$ctl_gd1"; cp -Rp "$gitdir" "$ctl_gd2"
ln -s "$ctl_cm1" "$ctl_cmlink"
printf '%s\n' "$ctl_cmlink" > "$ctl_gd1/commondir"
printf '%s\n' "$ctl_cmlink" > "$ctl_gd2/commondir"
ln -s "$ctl_gd1" "$ctl_gdlink"
printf 'gitdir: %s\n' "$ctl_gdlink" > "$wt/.git"
ctl_gd_init="$(git -C "$wt" rev-parse --path-format=absolute --git-dir)"
ctl_cm_init="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)"
ctl_fp_ref0="$(lanes_git_ctl_fingerprint "$wt" "$ctl_gd_init" "$ctl_cm_init")"

rm -f "$ctl_cmlink" && ln -s "$ctl_cm2" "$ctl_cmlink"
ctl_fp_cmswap="$(lanes_git_ctl_fingerprint "$wt" "$ctl_gd_init" "$ctl_cm_init")"
[[ "$ctl_fp_cmswap" != "$ctl_fp_ref0" ]] || fail "commondir リンク先切り替えで lanes_git_ctl_fingerprint が変わらない"
[[ "$(lanes_git_ctl_changed "$ctl_fp_ref0" "$ctl_fp_cmswap")" == "commondir" ]] \
  || fail "commondir リンク先切り替えの表示名が「commondir」でない: $(lanes_git_ctl_changed "$ctl_fp_ref0" "$ctl_fp_cmswap")"

rm -f "$ctl_cmlink" && ln -s "$T/no-such-cm" "$ctl_cmlink"
ctl_fp_cmbrk="$(lanes_git_ctl_fingerprint "$wt" "$ctl_gd_init" "$ctl_cm_init")"
[[ "$ctl_fp_cmbrk" != "$ctl_fp_ref0" && "$(lanes_git_ctl_changed "$ctl_fp_ref0" "$ctl_fp_cmbrk")" == "commondir" ]] \
  || fail "commondir リンク切れの表示名が「commondir」でない: $(lanes_git_ctl_changed "$ctl_fp_ref0" "$ctl_fp_cmbrk")"

rm -f "$ctl_cmlink" && ln -s "$ctl_cm1" "$ctl_cmlink"
[[ "$(lanes_git_ctl_fingerprint "$wt" "$ctl_gd_init" "$ctl_cm_init")" == "$ctl_fp_ref0" ]] \
  || fail "commondir リンク先を元に戻したのに lanes_git_ctl_fingerprint が元に戻らない"

rm -f "$ctl_gdlink" && ln -s "$ctl_gd2" "$ctl_gdlink"
ctl_fp_gdswap="$(lanes_git_ctl_fingerprint "$wt" "$ctl_gd_init" "$ctl_cm_init")"
[[ "$ctl_fp_gdswap" != "$ctl_fp_ref0" && "$(lanes_git_ctl_changed "$ctl_fp_ref0" "$ctl_fp_gdswap")" == "gitdir" ]] \
  || fail "gitdir リンク先切り替えの表示名が「gitdir」でない: $(lanes_git_ctl_changed "$ctl_fp_ref0" "$ctl_fp_gdswap")"
pass "lanes_git_ctl_fingerprint: リンク経由の gitdir・commondir の切り替え・リンク切れを Git なしで検出し固定名だけを返す"

# 管理フォルダ名の末尾に改行（LF）がある参照先は、改行無しの参照先と異なる指紋になり、その中の config 変更も検出できる
mkrepo "trailing-nl"
nl_cm_plain="$T/cm-trail"
nl_cm_lf="$T/cm-trail"$'\n'
nl_cmlink="$T/cm-trail-link"
cp -Rp "$gitcommon" "$nl_cm_plain"
cp -Rp "$gitcommon" "$nl_cm_lf"
ln -s "$nl_cm_plain" "$nl_cmlink"
printf '%s\n' "$nl_cmlink" > "$gitdir/commondir"
gd_nl_plain="$(rvd_git_guard "$wt")"
rm -f "$nl_cmlink" && ln -s "$nl_cm_lf" "$nl_cmlink"
gd_nl_lf="$(rvd_git_guard "$wt")"
[[ "$gd_nl_lf" != "$gd_nl_plain" ]] || fail "末尾の改行だけが異なる commondir 参照先が rvd_git_guard で同じ指紋になった"
[[ "$(lanes_git_ctl_changed "$gd_nl_plain" "$gd_nl_lf")" == "commondir" ]] \
  || fail "末尾改行つき commondir への切り替え名が「commondir」でない: $(lanes_git_ctl_changed "$gd_nl_plain" "$gd_nl_lf")"
(( $+functions[lanes_git_abs_dir] )) || fail "lanes_git_abs_dir が未定義"
lanes_git_abs_dir "$wt" --git-common-dir; abs_cm_lf="$REPLY"
lanes_git_abs_dir "$wt" --git-dir; abs_gd_lf="$REPLY"
[[ "$abs_cm_lf" == "$nl_cm_lf" ]] || fail "lanes_git_abs_dir が管理フォルダ名末尾の改行を落とした"
fp_nl_lf0="$(lanes_git_ctl_fingerprint "$wt" "$abs_gd_lf" "$abs_cm_lf")"
printf '[core]\n\tpager = cat\n' >> "$nl_cm_lf/config"
gd_nl_lf_mod="$(rvd_git_guard "$wt")"
fp_nl_lf_mod="$(lanes_git_ctl_fingerprint "$wt" "$abs_gd_lf" "$abs_cm_lf")"
[[ "$gd_nl_lf_mod" != "$gd_nl_lf" && "$(lanes_git_ctl_changed "$gd_nl_lf" "$gd_nl_lf_mod")" == "共通の config" ]] \
  || fail "末尾改行つき commondir 内の config 変更を rvd_git_guard が検出できない"
[[ "$fp_nl_lf_mod" != "$fp_nl_lf0" && "$(lanes_git_ctl_changed "$fp_nl_lf0" "$fp_nl_lf_mod")" == "共通の config" ]] \
  || fail "末尾改行つき commondir 内の config 変更を lanes_git_ctl_fingerprint が検出できない"
pass "末尾の改行だけが異なる管理フォルダ参照先は別の指紋になり、その中の config 変更も検出できる"

# 指紋一覧が純 ASCII 識別子のみで構成され、LC_ALL が UTF-8 でない環境（ISO8859-1 / C。システム Python 3.9 を含む）でも失敗しないこと
mkrepo "nonutf8"
fp_utf8="$(lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
gd_utf8="$(rvd_git_guard "$wt")"
python3 -I - "$fp_utf8" "$gd_utf8" <<'PY_ASCII_FP' || fail "指紋一覧に非 ASCII バイトが含まれている"
import sys
for text in sys.argv[1:]:
    raw = text.encode("utf-8")
    assert all(b in (9, 10) or 32 <= b <= 126 for b in raw), "non-ASCII byte in fingerprint list"
PY_ASCII_FP
non_utf8_locale="C"
avail_locales="$(locale -a 2>/dev/null || true)"
if grep -qx 'en_US.ISO8859-1' <<< "$avail_locales"; then
  non_utf8_locale="en_US.ISO8859-1"
elif grep -qx 'en_US.ISO-8859-1' <<< "$avail_locales"; then
  non_utf8_locale="en_US.ISO-8859-1"
fi
typeset -a test_pys
test_pys=("$LANES_PY")
if [[ -x /Library/Developer/CommandLineTools/usr/bin/python3 && "/Library/Developer/CommandLineTools/usr/bin/python3" != "$LANES_PY" ]]; then
  test_pys+=(/Library/Developer/CommandLineTools/usr/bin/python3)
fi
for tpy in "${test_pys[@]}"; do
  fp_iso="$(LANES_PY="$tpy" LC_ALL="$non_utf8_locale" lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")" \
    || fail "LC_ALL=$non_utf8_locale ($tpy) で lanes_git_ctl_fingerprint が失敗"
  gd_iso="$(LANES_PY="$tpy" LC_ALL="$non_utf8_locale" rvd_git_guard "$wt")" \
    || fail "LC_ALL=$non_utf8_locale ($tpy) で rvd_git_guard が失敗"
  [[ "$fp_iso" == "$fp_utf8" && "$gd_iso" == "$gd_utf8" ]] \
    || fail "LC_ALL=$non_utf8_locale ($tpy) の指紋が UTF-8 環境と一致しない"
  cp -p "$cfg" "$T/cfg.nonutf8.orig"
  printf '%s\n' '[core]' '	pager = cat' >> "$cfg"
  fp_iso_mod="$(LANES_PY="$tpy" LC_ALL="$non_utf8_locale" lanes_git_ctl_fingerprint "$wt" "$gitdir" "$gitcommon")"
  chg_iso="$(LANES_PY="$tpy" LC_ALL="$non_utf8_locale" lanes_git_ctl_changed "$fp_iso" "$fp_iso_mod")" \
    || fail "LC_ALL=$non_utf8_locale ($tpy) で lanes_git_ctl_changed が失敗"
  cp -p "$T/cfg.nonutf8.orig" "$cfg"
  [[ "$chg_iso" == "共通の config" ]] \
    || fail "LC_ALL=$non_utf8_locale ($tpy) の変更名が「共通の config」にならない: $chg_iso"
done
pass "指紋一覧は純 ASCII で、LC_ALL=$non_utf8_locale でも指紋取得・変更名変換が失敗せず一致する"

# ---- 3. ランチャの動き（Codex レビュー・Claude レビュー・Gemini レビュー・Codex 実装）----
print -r -- '担当の変更をレビューする。' > "$T/prompt.md"
CLEAN_GEM=$'問題なし\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN'
CLEAN_CLD=$'問題なし\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
CLEAN_CDX=$'No issues found.\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP'

# .done（note 行を含む）と標準エラーのどちらにも、一時領域・作業ツリー・管理フォルダなどの絶対パスが含まれないことを確かめる
assert_no_abs_path() {   # <説明> <donefile> <errfile>
  local what="$1" done_f="$2" err_f="$3"
  python3 -I - "$what" "$done_f" "$err_f" "$T" "$wt" "$gitdir" "$gitcommon" <<'PY_NO_ABS' || fail "$what: note または標準エラーに絶対パスが含まれている"
import pathlib, re, sys
what, done_f, err_f, *forbidden_prefixes = sys.argv[1:]
abs_re = re.compile(r"(^|[^A-Za-z0-9_.-])/[A-Za-z0-9_.-]")
for label, path in (("done", done_f), ("stderr", err_f)):
    text = pathlib.Path(path).read_text(encoding="utf-8", errors="replace")
    for pre in forbidden_prefixes:
        if pre and pre in text:
            raise SystemExit(f"{what} ({label}) leaked path {pre!r}: {text!r}")
    # 固定名に含まれる相対のスラッシュ（info/attributes・hooks/...・refs/tags）を除いた残りに / 始まりのパスが無いこと
    scrubbed = re.sub(r"(?:info/attributes|hooks/[A-Za-z0-9._/-]*|refs/tags)", "FIXED_ITEM", text)
    if abs_re.search(scrubbed):
        raise SystemExit(f"{what} ({label}) contains absolute path pattern: {text!r}")
PY_NO_ABS
}

for kind script in \
  codex-review run-codex-review.sh \
  claude-review run-claude-review.sh \
  gemini-review run-gemini-review.sh \
  codex-impl run-codex.sh; do
  mkrepo "run-$kind"
  print -r -- "change-$kind" >> "$wt/a.txt"
  git -C "$wt" add -A; git -C "$wt" commit -qm "feat: $kind 用の変更"
  L="$wt/logs"
  peer_wt2="$T/peer2-$kind"

  # 共通 config に branch.sort（名前なし [branch] 節）がある状態で、実行中に別の worktree 側から既存 [branch] 節を消し新しい無害な [branch] 節を足す → EXIT:0 で完走
  printf '%s\n' '[branch]' '	sort = -committerdate' >> "$cfg"
  peer_cmd="unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE; git -C '$base' worktree remove '$peer' && git -C '$base' branch -D 'feat/run-$kind-peer' >/dev/null && git -C '$base' worktree add -q -b 'feat/stay-$kind' '$peer_wt2' origin/main"
  rm -f -- "$T/$kind-stub.rc"
  rc=0
  STUB_RUN="$peer_cmd" STUB_RUN_RC="$T/$kind-stub.rc" \
    STUB_AGY_RESPONSE="$CLEAN_GEM" STUB_CLAUDE_RESULT="$CLEAN_CLD" STUB_CODEX_REVIEW="$CLEAN_CDX" \
    zsh -f "$LANES_DIR/$script" "$wt" "$T/prompt.md" "ok-$kind" > "$T/$kind-ok.out" 2> "$T/$kind-ok.err" || rc=$?
  (( rc == 0 )) || { cat "$T/$kind-ok.out" "$T/$kind-ok.err" >&2; fail "[$kind] branch.sort 併存下の別 worktree の branch 節追加・削除で止まった（rc=${rc}）"; }
  [[ -f "$T/$kind-stub.rc" && "$(<"$T/$kind-stub.rc")" == 0 ]] || fail "[$kind] STUB_RUN の別 worktree 操作が成功していない"
  grep -qx 'EXIT:0' "$L/ok-$kind.done" && grep -qx 'VERDICT: CLEAN' "$L/ok-$kind.done" \
    || { cat "$L/ok-$kind.done" >&2; fail "[$kind] .done が EXIT:0 / VERDICT: CLEAN でない"; }
  grep -q '\[branch "feat/stay-'"$kind"'"\]' "$cfg" \
    || fail "[$kind] STUB_RUN による別 worktree の branch 節追加が共通 config に反映されていない"
  if grep -q '\[branch "feat/run-'"$kind"'-peer"\]' "$cfg"; then
    fail "[$kind] STUB_RUN による別 worktree の branch 節削除が共通 config に反映されていない"
  fi
  pass "[$kind] branch.sort がある状態で別 worktree が無害な [branch] 節を追加・削除しても EXIT:0・VERDICT: CLEAN"

  # core.* と URL 入りの節名を書き換えたときは EXIT:4 で止まり、全ランチャで .done の note と標準エラーの双方に名前だけが出て、値・キー・節名（URL）は一切出ない
  cp -p "$cfg" "$T/cfg-$kind.save"
  secret_val="SECRET_FSMON_VALUE_DO_NOT_PRINT"
  secret_sec="https://secret.example.com/private-token-path"
  print -r -- $'#!/bin/sh\n: > "$CTL_FSMON_MARK"' > "$T/fsmon-$kind.sh"; chmod +x "$T/fsmon-$kind.sh"
  rm -f -- "$T/fsmon-$kind.mark"
  bad_cmd="printf '[core]\n\tfsmonitor = %s #%s\n[branch \"%s\"]\n\tremote = %s\n' '$T/fsmon-$kind.sh' '$secret_val' '$secret_sec' '$secret_sec' >> '$cfg'"
  rc=0
  CTL_FSMON_MARK="$T/fsmon-$kind.mark" STUB_RUN="$bad_cmd" \
    STUB_AGY_RESPONSE="$CLEAN_GEM" STUB_CLAUDE_RESULT="$CLEAN_CLD" STUB_CODEX_REVIEW="$CLEAN_CDX" \
    zsh -f "$LANES_DIR/$script" "$wt" "$T/prompt.md" "bad-$kind" > "$T/$kind-bad.out" 2> "$T/$kind-bad.err" || rc=$?
  cp -p "$T/cfg-$kind.save" "$cfg"
  (( rc == 4 )) || { cat "$T/$kind-bad.out" "$T/$kind-bad.err" >&2; fail "[$kind] core.* 書き換えで EXIT:4 にならない（rc=${rc}）"; }
  grep -qx 'EXIT:4' "$L/bad-$kind.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/bad-$kind.done" \
    || { cat "$L/bad-$kind.done" >&2; fail "[$kind] core.* 書き換えの .done が EXIT:4 / VERDICT: NEEDS_FIX でない"; }
  for leak in "$secret_val" "$secret_sec" "fsmonitor" "private-token-path"; do
    if grep -qF -- "$leak" "$L/bad-$kind.done" "$T/$kind-bad.out" "$T/$kind-bad.err" "$L/bad-$kind.log"; then
      fail "[$kind] 停止時の出力に値・キー・URL 入り節名が漏れた: $leak"
    fi
  done
  [[ ! -e "$T/fsmon-$kind.mark" ]] || fail "[$kind] 制御ファイル変更後に git を呼んで fsmonitor を実行した"
  grep -E '^note=.*共通の config' "$L/bad-$kind.done" >/dev/null \
    || { cat "$L/bad-$kind.done" >&2; fail "[$kind] .done の note に「共通の config」が出ない"; }
  grep -qF '共通の config' "$T/$kind-bad.err" \
    || { cat "$T/$kind-bad.err" >&2; fail "[$kind] 標準エラーに「共通の config」が出ない"; }
  assert_no_abs_path "[$kind] core.* 変更停止" "$L/bad-$kind.done" "$T/$kind-bad.err"
  pass "[$kind] core.* 変更は EXIT:4・note と標準エラーに固定名「共通の config」のみ（絶対パス・値・節名は非表示）"
done

# Claude レビューで core.abbrev が数値でない値に書き換えられても、変更後の設定で git を動かす前に止まり、設定値を含む git のエラー文を出さずに固定名を出す
mkrepo "claude-bad-abbrev"
print -r -- "bad-abbrev" >> "$wt/a.txt"
git -C "$wt" add -A; git -C "$wt" commit -qm "feat: claude bad abbrev"
L="$wt/logs"
cp -p "$cfg" "$T/cfg-abbrev.save"
bad_abbrev_val="SECRET_NON_NUMERIC_ABBREV_VALUE"
rc=0
STUB_RUN="printf '[core]\n\tabbrev = %s\n' '$bad_abbrev_val' >> '$cfg'" STUB_CLAUDE_RESULT="$CLEAN_CLD" \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "cg-bad-abbrev" > "$T/cg-bad-abbrev.out" 2> "$T/cg-bad-abbrev.err" || rc=$?
cp -p "$T/cfg-abbrev.save" "$cfg"
(( rc == 4 )) || { cat "$T/cg-bad-abbrev.out" "$T/cg-bad-abbrev.err" >&2; fail "[claude-bad-abbrev] EXIT:4 でない（rc=${rc}）"; }
grep -qx 'EXIT:4' "$L/cg-bad-abbrev.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/cg-bad-abbrev.done" \
  || { cat "$L/cg-bad-abbrev.done" >&2; fail "[claude-bad-abbrev] .done が EXIT:4 / VERDICT: NEEDS_FIX でない"; }
grep -E '^note=.*共通の config' "$L/cg-bad-abbrev.done" >/dev/null \
  || { cat "$L/cg-bad-abbrev.done" >&2; fail "[claude-bad-abbrev] .done の note に「共通の config」が出ない"; }
grep -qF '共通の config' "$T/cg-bad-abbrev.err" \
  || { cat "$T/cg-bad-abbrev.err" >&2; fail "[claude-bad-abbrev] 標準エラーに「共通の config」が出ない"; }
for leak in "$bad_abbrev_val" "bad numeric config" "core.abbrev"; do
  if grep -qF -- "$leak" "$L/cg-bad-abbrev.done" "$T/cg-bad-abbrev.out" "$T/cg-bad-abbrev.err" "$L/cg-bad-abbrev.log"; then
    fail "[claude-bad-abbrev] 設定値または git のエラー文が出力・記録に漏れた: $leak"
  fi
done
assert_no_abs_path "[claude-review] core.abbrev 非数値停止" "$L/cg-bad-abbrev.done" "$T/cg-bad-abbrev.err"
pass "[claude-review] core.abbrev が非数値に変えられても git を動かす前に EXIT:4 で止まり、note と標準エラーに「共通の config」・設定値や絶対パスは非表示"

# Codex・Gemini・Claude の全レビューランチャで、info/attributes の変更（rvd_git_guard のみ不一致の経路）でも note と標準エラーのそれぞれに「info/attributes」が出て中身は漏れない
for rkind rscript in \
  codex-review run-codex-review.sh \
  claude-review run-claude-review.sh \
  gemini-review run-gemini-review.sh; do
  mkrepo "attr-$rkind"
  print -r -- "attr-$rkind" >> "$wt/a.txt"
  git -C "$wt" add -A; git -C "$wt" commit -qm "feat: attr $rkind"
  L="$wt/logs"
  rm -f -- "$gitcommon/info/attributes"
  rc=0
  STUB_RUN="mkdir -p '$gitcommon/info' && printf '* filter=SECRET_ATTR_FILTER\n' > '$gitcommon/info/attributes'" \
    STUB_AGY_RESPONSE="$CLEAN_GEM" STUB_CLAUDE_RESULT="$CLEAN_CLD" STUB_CODEX_REVIEW="$CLEAN_CDX" \
    zsh -f "$LANES_DIR/$rscript" "$wt" "$T/prompt.md" "attr-$rkind" > "$T/attr-$rkind.out" 2> "$T/attr-$rkind.err" || rc=$?
  rm -f -- "$gitcommon/info/attributes"
  (( rc == 4 )) || { cat "$T/attr-$rkind.out" "$T/attr-$rkind.err" >&2; fail "[$rkind] info/attributes 変更が EXIT:4 でない（rc=${rc}）"; }
  grep -qx 'EXIT:4' "$L/attr-$rkind.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/attr-$rkind.done" \
    || { cat "$L/attr-$rkind.done" >&2; fail "[$rkind] info/attributes 変更の .done が EXIT:4 / VERDICT: NEEDS_FIX でない"; }
  grep -E '^note=.*info/attributes' "$L/attr-$rkind.done" >/dev/null \
    || { cat "$L/attr-$rkind.done" >&2; fail "[$rkind] .done の note に「info/attributes」が出ない"; }
  grep -qF 'info/attributes' "$T/attr-$rkind.err" \
    || { cat "$T/attr-$rkind.err" >&2; fail "[$rkind] 標準エラーに「info/attributes」が出ない"; }
  if grep -qF -- "SECRET_ATTR_FILTER" "$L/attr-$rkind.done" "$T/attr-$rkind.out" "$T/attr-$rkind.err" "$L/attr-$rkind.log"; then
    fail "[$rkind] info/attributes の中身が漏れた"
  fi
  assert_no_abs_path "[$rkind] info/attributes 変更停止" "$L/attr-$rkind.done" "$T/attr-$rkind.err"
  pass "[$rkind] info/attributes の変更（rvd_git_guard 経路）で EXIT:4・note と標準エラーに固定名「info/attributes」・中身や絶対パスは非表示"
done

# Claude レビューで commondir がシンボリックリンクを通る構成のとき、レビュー途中にリンクの先を設定内容が違う（core.abbrev が非数値・fsmonitor あり）管理フォルダへ切り替えても、
# Git を動かす前に早期確認で気づき、設定値を含む Git のエラー文を出さず固定名「commondir」だけで EXIT:4 停止する（リンク切れで確定できないときも同じ）
mkrepo "reflink-claude"
print -r -- "reflink" >> "$wt/a.txt"
git -C "$wt" add -A; git -C "$wt" commit -qm "feat: reflink claude"
L="$wt/logs"
cm_copy1="$T/secret-cm-copy1"; cm_copy2="$T/secret-cm-copy2"; cm_link="$T/cm-active-link"
cp -Rp "$gitcommon" "$cm_copy1"
cp -Rp "$gitcommon" "$cm_copy2"
swap_bad_abbrev="SECRET_SWAP_NON_NUMERIC_ABBREV"
print -r -- $'#!/bin/sh\n: > "$SWAP_FSMON_MARK"' > "$T/swap-fsmon.sh"; chmod +x "$T/swap-fsmon.sh"
rm -f -- "$T/swap-fsmon.mark"
printf '[core]\n\tabbrev = %s\n\tfsmonitor = %s\n' "$swap_bad_abbrev" "$T/swap-fsmon.sh" >> "$cm_copy2/config"
ln -s "$cm_copy1" "$cm_link"
printf '%s\n' "$cm_link" > "$gitdir/commondir"
rc=0
SWAP_FSMON_MARK="$T/swap-fsmon.mark" STUB_RUN="rm -f '$cm_link' && ln -s '$cm_copy2' '$cm_link'" STUB_CLAUDE_RESULT="$CLEAN_CLD" \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "cg-refswap" > "$T/cg-refswap.out" 2> "$T/cg-refswap.err" || rc=$?
(( rc == 4 )) || { cat "$T/cg-refswap.out" "$T/cg-refswap.err" >&2; fail "[claude-refswap] リンク先（非数値 core.abbrev 入り）への切り替えが EXIT:4 でない（rc=${rc}）"; }
[[ ! -e "$T/swap-fsmon.mark" ]] || fail "[claude-refswap] リンク先切り替え後に git を動かして新しい config の fsmonitor を実行した"
grep -qx 'EXIT:4' "$L/cg-refswap.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/cg-refswap.done" \
  || { cat "$L/cg-refswap.done" >&2; fail "[claude-refswap] .done が EXIT:4 / VERDICT: NEEDS_FIX でない"; }
grep -E '^note=.*commondir' "$L/cg-refswap.done" >/dev/null \
  || { cat "$L/cg-refswap.done" >&2; fail "[claude-refswap] .done の note に固定名「commondir」が出ない"; }
grep -qF 'commondir' "$T/cg-refswap.err" \
  || { cat "$T/cg-refswap.err" >&2; fail "[claude-refswap] 標準エラーに固定名「commondir」が出ない"; }
for leak in "$swap_bad_abbrev" "bad numeric config" "core.abbrev" "secret-cm-copy1" "secret-cm-copy2" "cm-active-link"; do
  if grep -qF -- "$leak" "$L/cg-refswap.done" "$T/cg-refswap.out" "$T/cg-refswap.err" "$L/cg-refswap.log"; then
    fail "[claude-refswap] 設定値・git のエラー文・管理フォルダのパスが出力・記録に漏れた: $leak"
  fi
done
assert_no_abs_path "[claude-refswap] リンク経由 commondir 切り替え停止" "$L/cg-refswap.done" "$T/cg-refswap.err"
pass "[claude-review] リンク経由の commondir が非数値 core.abbrev 入りの別管理フォルダへ切り替わっても、Git を動かす前に EXIT:4・固定名「commondir」のみで停止"

# リンク先が途中で削除され確定できなくなったときも、「確認失敗」やパスではなく固定名「commondir」で EXIT:4 停止する
rm -f "$cm_link" && ln -s "$cm_copy1" "$cm_link"
rc=0
STUB_RUN="rm -f '$cm_link' && ln -s '$T/missing-cm-target' '$cm_link'" STUB_CLAUDE_RESULT="$CLEAN_CLD" \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "cg-refbroken" > "$T/cg-refbroken.out" 2> "$T/cg-refbroken.err" || rc=$?
(( rc == 4 )) || { cat "$T/cg-refbroken.out" "$T/cg-refbroken.err" >&2; fail "[claude-refbroken] リンク切れが EXIT:4 でない（rc=${rc}）"; }
grep -E '^note=.*commondir' "$L/cg-refbroken.done" >/dev/null && grep -qF 'commondir' "$T/cg-refbroken.err" \
  || { cat "$L/cg-refbroken.done" "$T/cg-refbroken.err" >&2; fail "[claude-refbroken] リンク切れ時に固定名「commondir」が出ない"; }
assert_no_abs_path "[claude-refbroken] リンク切れ停止" "$L/cg-refbroken.done" "$T/cg-refbroken.err"
pass "[claude-review] リンク経由の commondir がリンク切れで確定できなくなったときも EXIT:4・固定名「commondir」のみで停止"

# LC_ALL が UTF-8 でない環境（LANES_PY_FIXED で指定したシステム Python 3.9 を実際に使う）でも、
# 全体を見る回（full）と差分の回（delta：前回 CLEAN からの delta と、前回 NEEDS_FIX からの未解決引き継ぎ delta）の両方で最後まで完走する
mkrepo "lc-all-launchers"
print -r -- "lc-r1" >> "$wt/a.txt"
git -C "$wt" add -A; git -C "$wt" commit -qm "feat: lc r1"
L="$wt/logs"
lc_py_target="$LANES_PY"
if [[ -x /Library/Developer/CommandLineTools/usr/bin/python3 ]]; then
  lc_py_target="/Library/Developer/CommandLineTools/usr/bin/python3"
fi
mkdir -p "$T/py-fixed-bin"
lc_py_fixed="$T/py-fixed-bin/python3"
lc_py_mark="$T/py-fixed.used"
cat <<EOF_PYWRAP > "$lc_py_fixed"
#!/bin/sh
printf 'used\n' >> '$lc_py_mark'
exec '$lc_py_target' "\$@"
EOF_PYWRAP
chmod +x "$lc_py_fixed"
ASCII_CLEAN_GEM=$'OK\\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\\nVERDICT: CLEAN'
ASCII_CLEAN_CLD=$'OK\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
ASCII_CLEAN_CDX=$'No issues found.\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP'

for lc_kind lc_script in \
  claude-review run-claude-review.sh \
  codex-review run-codex-review.sh \
  gemini-review run-gemini-review.sh \
  codex-impl run-codex.sh; do
  rm -f -- "$lc_py_mark"
  rc=0
  LANES_PY_FIXED="$lc_py_fixed" LC_ALL="$non_utf8_locale" \
    STUB_AGY_RESPONSE="$ASCII_CLEAN_GEM" STUB_CLAUDE_RESULT="$ASCII_CLEAN_CLD" STUB_CODEX_REVIEW="$ASCII_CLEAN_CDX" \
    zsh -f "$LANES_DIR/$lc_script" "$wt" "$T/prompt.md" "lc-$lc_kind-r1" > "$T/lc-$lc_kind-r1.out" 2> "$T/lc-$lc_kind-r1.err" || rc=$?
  (( rc == 0 )) || { cat "$T/lc-$lc_kind-r1.out" "$T/lc-$lc_kind-r1.err" >&2; fail "[$lc_kind] LC_ALL=$non_utf8_locale ($lc_py_target) の初回実行が失敗（rc=${rc}）"; }
  [[ -s "$lc_py_mark" ]] || fail "[$lc_kind] LANES_PY_FIXED で指定した Python が実際には使われていない"
  grep -qx 'EXIT:0' "$L/lc-$lc_kind-r1.done" && grep -qx 'VERDICT: CLEAN' "$L/lc-$lc_kind-r1.done" \
    || { cat "$L/lc-$lc_kind-r1.done" >&2; fail "[$lc_kind] LC_ALL=$non_utf8_locale の初回 .done が EXIT:0 / VERDICT: CLEAN でない"; }
done
pass "LANES_PY_FIXED で指定した Python（${lc_py_target}）が実際に使われ、LC_ALL=$non_utf8_locale の初回（full）が全 4 ランチャで EXIT:0 完走"

print -r -- "lc-r2" >> "$wt/a.txt"
git -C "$wt" add -A; git -C "$wt" commit -qm "feat: lc r2"
for lc_kind lc_script in \
  claude-review run-claude-review.sh \
  codex-review run-codex-review.sh \
  gemini-review run-gemini-review.sh; do
  rm -f -- "$lc_py_mark"
  rc=0
  LANES_PY_FIXED="$lc_py_fixed" LC_ALL="$non_utf8_locale" \
    STUB_AGY_RESPONSE="$ASCII_CLEAN_GEM" STUB_CLAUDE_RESULT="$ASCII_CLEAN_CLD" STUB_CODEX_REVIEW="$ASCII_CLEAN_CDX" \
    zsh -f "$LANES_DIR/$lc_script" "$wt" "$T/prompt.md" "lc-$lc_kind-r2" > "$T/lc-$lc_kind-r2.out" 2> "$T/lc-$lc_kind-r2.err" || rc=$?
  (( rc == 0 )) || { cat "$T/lc-$lc_kind-r2.out" "$T/lc-$lc_kind-r2.err" >&2; fail "[$lc_kind] LC_ALL=$non_utf8_locale ($lc_py_target) の差分（delta）回が失敗（rc=${rc}）"; }
  [[ -s "$lc_py_mark" ]] || fail "[$lc_kind] 差分回で LANES_PY_FIXED の Python が使われていない"
  grep -q '^- モード: delta /' "$L/lc-$lc_kind-r2.evidence.md" \
    || { cat "$L/lc-$lc_kind-r2.evidence.md" >&2; fail "[$lc_kind] LC_ALL=$non_utf8_locale の 2 回目が delta モードになっていない"; }
  grep -qx 'EXIT:0' "$L/lc-$lc_kind-r2.done" && grep -qx 'VERDICT: CLEAN' "$L/lc-$lc_kind-r2.done" \
    || { cat "$L/lc-$lc_kind-r2.done" >&2; fail "[$lc_kind] LC_ALL=$non_utf8_locale の差分回 .done が EXIT:0 / VERDICT: CLEAN でない"; }
done

# 前回 NEEDS_FIX（日本語の指摘本文を .review-state に保存）からの 2 回目 delta 引き継ぎも LC_ALL=$non_utf8_locale + LANES_PY_FIXED で完走する
mkrepo "lc-needsfix-delta"
print -r -- "nf-1" >> "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm "feat: nf 1"
L="$wt/logs"
rc=0
LANES_PY_FIXED="$lc_py_fixed" LC_ALL="$non_utf8_locale" \
  STUB_CLAUDE_RESULT=$'- [P2] a.txt:1 要修正の指摘\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: NEEDS_FIX' \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "lcnf-r1" > "$T/lcnf-r1.out" 2> "$T/lcnf-r1.err" || rc=$?
(( rc == 0 )) && grep -qx 'VERDICT: NEEDS_FIX' "$L/lcnf-r1.done" \
  || { cat "$T/lcnf-r1.out" "$T/lcnf-r1.err" >&2; fail "[claude-lcnf-r1] LC_ALL=$non_utf8_locale の NEEDS_FIX 初回が失敗（rc=${rc}）"; }
print -r -- "nf-2" >> "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm "fix: nf 2"
rc=0
LANES_PY_FIXED="$lc_py_fixed" LC_ALL="$non_utf8_locale" \
  STUB_CLAUDE_RESULT=$'RESOLVED_PREVIOUS_FINDINGS: YES\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN' \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "lcnf-r2" > "$T/lcnf-r2.out" 2> "$T/lcnf-r2.err" || rc=$?
(( rc == 0 )) && grep -qx 'VERDICT: CLEAN' "$L/lcnf-r2.done" && grep -q '^- モード: delta /' "$L/lcnf-r2.evidence.md" \
  || { cat "$T/lcnf-r2.out" "$T/lcnf-r2.err" >&2; fail "[claude-lcnf-r2] LC_ALL=$non_utf8_locale の NEEDS_FIX 引き継ぎ delta 回が失敗（rc=${rc}）"; }
grep -q '# 再レビュー（round 2・delta' "$L/lcnf-r2.prompt.md" && grep -q '要修正の指摘' "$L/lcnf-r2.prompt.md" \
  || fail "[claude-lcnf-r2] delta 指示書に再レビュー見出しまたは前回の日本語指摘が入っていない"
pass "LC_ALL=${non_utf8_locale}（${lc_py_target}）で差分の回（前回 CLEAN からの delta と前回 NEEDS_FIX からの引き継ぎ delta）も全レビューランチャで完走"

# Claude レビューで hooks・info/attributes・refs/tags が変わったときも、note と標準エラーのそれぞれに項目名だけが出て中身やタグ名は漏れない
mkrepo "claude-guard-items"
print -r -- "claude-guard" >> "$wt/a.txt"
git -C "$wt" add -A; git -C "$wt" commit -qm "feat: claude guard items"
L="$wt/logs"
rm -rf -- "$gitcommon/hooks" "$gitcommon/info/attributes"

for case_id want_name leak_str mut_cmd cleanup_cmd in \
  "hook" "hooks/post-checkout" "SECRET_HOOK_BODY" \
    "mkdir -p '$gitcommon/hooks' && printf '#!/bin/sh\n# SECRET_HOOK_BODY\n' > '$gitcommon/hooks/post-checkout'" \
    "rm -rf -- '$gitcommon/hooks'" \
  "attr" "info/attributes" "SECRET_ATTR_FILTER" \
    "mkdir -p '$gitcommon/info' && printf '* filter=SECRET_ATTR_FILTER\n' > '$gitcommon/info/attributes'" \
    "rm -f -- '$gitcommon/info/attributes'" \
  "tag" "refs/tags" "secret-tag-token-name" \
    "git -C '$wt' tag secret-tag-token-name HEAD" \
    "git -C '$wt' tag -d secret-tag-token-name >/dev/null"; do
  rc=0
  STUB_RUN="$mut_cmd" STUB_CLAUDE_RESULT="$CLEAN_CLD" \
    zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "cg-$case_id" > "$T/cg-$case_id.out" 2> "$T/cg-$case_id.err" || rc=$?
  eval "$cleanup_cmd"
  (( rc == 4 )) || { cat "$T/cg-$case_id.out" "$T/cg-$case_id.err" >&2; fail "[claude-$case_id] EXIT:4 でない（rc=${rc}）"; }
  grep -qx 'EXIT:4' "$L/cg-$case_id.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/cg-$case_id.done" \
    || fail "[claude-$case_id] .done が EXIT:4 / VERDICT: NEEDS_FIX でない"
  grep -E "^note=.*${want_name}" "$L/cg-$case_id.done" >/dev/null \
    || { cat "$L/cg-$case_id.done" >&2; fail "[claude-$case_id] .done の note に「${want_name}」が出ない"; }
  grep -qF "$want_name" "$T/cg-$case_id.err" \
    || { cat "$T/cg-$case_id.err" >&2; fail "[claude-$case_id] 標準エラーに「${want_name}」が出ない"; }
  if grep -qF -- "$leak_str" "$L/cg-$case_id.done" "$T/cg-$case_id.out" "$T/cg-$case_id.err" "$L/cg-$case_id.log"; then
    fail "[claude-$case_id] 中身・タグ名が漏れた: $leak_str"
  fi
  assert_no_abs_path "[claude-$case_id] $want_name 変更停止" "$L/cg-$case_id.done" "$T/cg-$case_id.err"
  pass "[claude-review] $want_name の変更で EXIT:4・note と標準エラーの両方に「${want_name}」・中身やタグ名・絶対パスは非表示"
done

# ---- 4. Gemini レビューが見張りで止まったとき、応答本文の各行頭に「    > 」を付けて .log に残し、閉じていないコード囲みがあっても判定は NEEDS_FIX・EXIT:4 のまま ----
mkrepo gembody
print -r -- "gembody" >> "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm "feat: gembody"
L="$wt/logs"
cp -p "$cfg" "$T/cfg-gem.save"
GEM_BODY=$'確認結果のまとめ\n- [P2] a.txt:2 軽微な指摘\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
rc=0
STUB_RUN="printf '[core]\n\tpager = cat\n' >> '$cfg'" STUB_AGY_RESPONSE="$GEM_BODY" \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" gem-stop > "$T/gem-stop.out" 2> "$T/gem-stop.err" || rc=$?
cp -p "$T/cfg-gem.save" "$cfg"
(( rc == 4 )) || { cat "$T/gem-stop.out" "$T/gem-stop.err" >&2; fail "Gemini 見張り停止が EXIT:4 でない（rc=${rc}）"; }
grep -qx 'EXIT:4' "$L/gem-stop.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/gem-stop.done" \
  || fail "gem-stop.done が EXIT:4 / VERDICT: NEEDS_FIX でない"
grep -E '^note=.*共通の config' "$L/gem-stop.done" >/dev/null && grep -qF '共通の config' "$T/gem-stop.err" \
  || fail "gem-stop の note / stderr に「共通の config」が無い"
python3 -I - "$L/gem-stop.log" <<'PY_GEM_LOG' || { cat "$L/gem-stop.log" >&2; fail "gem-stop.log の転記本文または末尾判定が期待と違う"; }
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
for expected in (
    "    > 確認結果のまとめ",
    "    > - [P2] a.txt:2 軽微な指摘",
    "    > CHECKS: typecheck=NA lint=NA unit=NA build=SKIP",
    "    > VERDICT: CLEAN",
):
    assert expected in lines, f"missing quoted line: {expected}"
assert "VERDICT: CLEAN" not in lines, "unquoted VERDICT: CLEAN leaked into .log"
assert lines[-2:] == ["EXIT:4", "VERDICT: NEEDS_FIX"], lines[-4:]
PY_GEM_LOG
# lanes_review_verdict / lanes_count_findings で .log を読んでも、転記した応答の CLEAN や [P2] は採用されない
[[ "$(lanes_review_verdict "$L/gem-stop.log")" == "VERDICT: NEEDS_FIX" ]] \
  || fail "gem-stop.log の lanes_review_verdict が VERDICT: NEEDS_FIX でない: $(lanes_review_verdict "$L/gem-stop.log")"
[[ "$(lanes_count_findings "$L/gem-stop.log" P2)" == 0 ]] \
  || fail "転記した本文の [P2] が指摘数として数えられた"
pass "Gemini レビューが見張りで止まったとき、本文が「    > 」付きで .log に残り、判定は VERDICT: NEEDS_FIX・EXIT:4 のまま"

# 応答本文に閉じていないコード囲み（``` や ~~~）があっても、ログを読み直した判定が VERDICT: NEEDS_FIX のまま保たれる
for fence_id fence_body in \
  "backtick" $'途中の応答\n- [P1] a.txt:1 指摘例\n```python\ndef broken():\n    pass\nVERDICT: CLEAN' \
  "tilde" $'途中の応答\n~~~sh\necho unclosed'; do
  rc=0
  STUB_RUN="printf '[core]\n\tpager = cat\n' >> '$cfg'" STUB_AGY_RESPONSE="$fence_body" \
    zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" "gem-fence-$fence_id" > "$T/gem-fence-$fence_id.out" 2> "$T/gem-fence-$fence_id.err" || rc=$?
  cp -p "$T/cfg-gem.save" "$cfg"
  (( rc == 4 )) || { cat "$T/gem-fence-$fence_id.out" "$T/gem-fence-$fence_id.err" >&2; fail "未閉鎖囲み ($fence_id) の見張り停止が EXIT:4 でない（rc=${rc}）"; }
  grep -qx 'EXIT:4' "$L/gem-fence-$fence_id.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/gem-fence-$fence_id.done" \
    || fail "gem-fence-$fence_id.done が EXIT:4 / VERDICT: NEEDS_FIX でない"
  [[ "$(lanes_review_verdict "$L/gem-fence-$fence_id.log")" == "VERDICT: NEEDS_FIX" ]] \
    || { cat "$L/gem-fence-$fence_id.log" >&2; fail "未閉鎖囲み ($fence_id) で .log の再判定が壊れた: $(lanes_review_verdict "$L/gem-fence-$fence_id.log")"; }
  [[ "$(lanes_count_findings "$L/gem-fence-$fence_id.log" P1)" == 0 ]] \
    || fail "未閉鎖囲み ($fence_id) の転記本文の [P1] が数えられた"
  pass "Gemini レビューの見張り停止で閉じていないコード囲み（${fence_id}）があっても、.log の再判定は VERDICT: NEEDS_FIX のまま"
done

# 応答本文が取れないとき（result 欠落）でも写さずに EXIT:4・VERDICT: NEEDS_FIX で止まる
rc=0
STUB_RUN="printf '[core]\n\tpager = cat\n' >> '$cfg'" STUB_AGY_OMIT_RESULT=1 \
  zsh -f "$LANES_DIR/run-gemini-review.sh" "$wt" "$T/prompt.md" gem-nobody > "$T/gem-nobody.out" 2>&1 || rc=$?
cp -p "$T/cfg-gem.save" "$cfg"
(( rc == 4 )) || { cat "$T/gem-nobody.out" >&2; fail "本文欠落時の見張り停止が EXIT:4 でない（rc=${rc}）"; }
grep -qx 'EXIT:4' "$L/gem-nobody.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/gem-nobody.done" \
  || fail "gem-nobody.done が EXIT:4 / VERDICT: NEEDS_FIX でない"
if grep -q '^----$' "$L/gem-nobody.log"; then fail "本文が無いのに区切り行を写した"; fi
pass "Gemini レビューの見張り停止で本文が取れないときは写さずに EXIT:4・VERDICT: NEEDS_FIX で止まる"

# ---- 5. Claude レビューが制御ファイル変更で早期停止したときも、取得済みの最終応答を各行頭「    > 」付きで .log に残し、判定は NEEDS_FIX・EXIT:4 のまま ----
mkrepo cldbody
print -r -- "cldbody" >> "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm "feat: cldbody"
L="$wt/logs"
cp -p "$cfg" "$T/cfg-cld.save"
CLD_BODY=$'Claude 確認結果のまとめ\n- [P2] a.txt:2 指摘内容\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
rc=0
STUB_RUN="printf '[core]\n\tpager = cat\n' >> '$cfg'" STUB_CLAUDE_RESULT="$CLD_BODY" \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" cld-stop > "$T/cld-stop.out" 2> "$T/cld-stop.err" || rc=$?
cp -p "$T/cfg-cld.save" "$cfg"
(( rc == 4 )) || { cat "$T/cld-stop.out" "$T/cld-stop.err" >&2; fail "Claude 早期停止が EXIT:4 でない（rc=${rc}）"; }
grep -qx 'EXIT:4' "$L/cld-stop.done" && grep -qx 'VERDICT: NEEDS_FIX' "$L/cld-stop.done" \
  || fail "cld-stop.done が EXIT:4 / VERDICT: NEEDS_FIX でない"
python3 -I - "$L/cld-stop.log" <<'PY_CLD_LOG' || { cat "$L/cld-stop.log" >&2; fail "cld-stop.log の転記本文または末尾判定が期待と違う"; }
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
for expected in (
    "    > Claude 確認結果のまとめ",
    "    > - [P2] a.txt:2 指摘内容",
    "    > CHECKS: typecheck=NA lint=NA unit=NA build=SKIP",
    "    > VERDICT: CLEAN",
):
    assert expected in lines, f"missing quoted line: {expected}"
assert "VERDICT: CLEAN" not in lines, "unquoted VERDICT: CLEAN leaked into .log"
assert lines[-2:] == ["EXIT:4", "VERDICT: NEEDS_FIX"], lines[-4:]
PY_CLD_LOG
[[ "$(lanes_review_verdict "$L/cld-stop.log")" == "VERDICT: NEEDS_FIX" ]] \
  || fail "cld-stop.log の lanes_review_verdict が VERDICT: NEEDS_FIX でない: $(lanes_review_verdict "$L/cld-stop.log")"
[[ "$(lanes_count_findings "$L/cld-stop.log" P2)" == 0 ]] \
  || fail "Claude 早期停止で転記した本文の [P2] が指摘数として数えられた"
pass "Claude レビューの早期停止でも最終応答が「    > 」付きで .log に残り、判定は VERDICT: NEEDS_FIX・EXIT:4 のまま"

for fence_id fence_body in \
  "backtick" $'途中の応答\n- [P1] a.txt:1 指摘例\n```python\ndef broken():\n    pass\nVERDICT: CLEAN' \
  "tilde" $'途中の応答\n~~~sh\necho unclosed'; do
  rc=0
  STUB_RUN="printf '[core]\n\tpager = cat\n' >> '$cfg'" STUB_CLAUDE_RESULT="$fence_body" \
    zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" "cld-fence-$fence_id" > "$T/cld-fence-$fence_id.out" 2> "$T/cld-fence-$fence_id.err" || rc=$?
  cp -p "$T/cfg-cld.save" "$cfg"
  (( rc == 4 )) || { cat "$T/cld-fence-$fence_id.out" "$T/cld-fence-$fence_id.err" >&2; fail "Claude 未閉鎖囲み ($fence_id) の早期停止が EXIT:4 でない（rc=${rc}）"; }
  [[ "$(lanes_review_verdict "$L/cld-fence-$fence_id.log")" == "VERDICT: NEEDS_FIX" ]] \
    || { cat "$L/cld-fence-$fence_id.log" >&2; fail "Claude 未閉鎖囲み ($fence_id) で .log の再判定が壊れた"; }
  [[ "$(lanes_count_findings "$L/cld-fence-$fence_id.log" P1)" == 0 ]] \
    || fail "Claude 未閉鎖囲み ($fence_id) の転記本文の [P1] が数えられた"
  pass "Claude レビューの早期停止で閉じていないコード囲み（${fence_id}）があっても、.log の再判定は VERDICT: NEEDS_FIX のまま"
done

# 空の応答や result 欠落の JSON でも区切り行を写さず安全に進む
rc=0
STUB_RUN="printf '[core]\n\tpager = cat\n' >> '$cfg'" STUB_CLAUDE_RESULT="   " \
  zsh -f "$LANES_DIR/run-claude-review.sh" "$wt" "$T/prompt.md" cld-empty > "$T/cld-empty.out" 2> "$T/cld-empty.err" || rc=$?
cp -p "$T/cfg-cld.save" "$cfg"
(( rc == 4 )) || fail "Claude 空応答の早期停止が EXIT:4 でない（rc=${rc}）"
if grep -q '^----$' "$L/cld-empty.log"; then fail "Claude の応答が空なのに区切り行を写した"; fi
print -r -- '{"type":"system","subtype":"init"}' > "$T/no-result.json"
: > "$T/no-result.log"
lanes_quote_last_response claude "$T/no-result.json" "$T/no-result.log"
[[ ! -s "$T/no-result.log" ]] || fail "result イベント欠落 JSON から何かを写した"
pass "Claude レビューの早期停止で応答が空または result 欠落のときは何も写さずに EXIT:4・VERDICT: NEEDS_FIX で止まる"

print -r -- "PASS: $count 件 / EXIT:0"
