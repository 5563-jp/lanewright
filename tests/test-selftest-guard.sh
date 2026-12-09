#!/bin/zsh -f
# selftest.sh の見張りのテスト。テストが本物のリポ（ここではキットのコピー）を書き換えたら selftest.sh が赤になることを確かめる。
# キットをコピーした一時リポに、わざと漏らす偽テストを置き、そのコピーの selftest.sh を --test で 1 本ずつ回す。
#   - 何もしない偽テスト → 緑（exit 0）
#   - キットへ commit する偽テスト → 赤（exit 1・HEAD が変わった）
#   - GIT_DIR・GIT_WORK_TREE を付けて一時ディレクトリで git init する偽テスト（実際に起きた漏れ方。core.worktree が書かれる）→ 赤（exit 1・設定ファイルが変わった）
#   - キットに未保存の変更を残す偽テスト → 赤（exit 1）
#   - 既にある未保存の変更（追跡・未追跡）を、同じ「M」「??」のまま中身だけ上書きする偽テスト → 赤（中身の指紋）
#   - 索引だけ変える（変更検知の省略の印）・同じ commit のまま枝を切り替える・checkout されていない枝や片付け忘れ（prunable）や登録先が空フォルダ（取り外したディスク模擬）の作業ツリーの枝を作る／動かす・
#     タグを作る・stash する・テストの一時領域の下（大文字・小文字違いの表記や、LANES_TEST_SOCKET_ROOT の下に枝なしで足して親ごと消した場面を含む）に worktree を足す・この作業ツリーが一覧から消える（Git 読取成功のまま欠ける場面と対照を含む）・
#     状態不明（branch も detached も無い）の作業ツリー項目がある・共通 config に無害でない節や余分なキーを足す・
#     info/exclude や hooks を書く・無視対象の logs/ に書く偽テスト → それぞれ赤（テスト前の状態不明は exit 2）
#   - info/attributes・objects/info/alternates・hooks の下のフォルダに書く偽テスト、および info/refs にリンクを置く・linked worktree 個別の既存の gitdir/info/ 下で info/refs を追加や上書きする偽テスト → それぞれ赤
#   - テストの子の外から起こす同じリポの実在するほかの作業ツリー（名前に改行を含むものを含む）での普通の操作（個人の git 設定を読まない環境での worktree add -b・その作業ツリーでの commit・
#     push や fetch によるリモート追跡 ref の更新・無害な [branch "<名前>"] 節の追加や削除・共通の info/ が無いリポでの初回を含む git gc や repack と update-server-info による片付け）は緑（exit 0）のまま
#   - 共通 config の無害な [branch "<名前>"] 節の判定が selftest.sh と lanes/_common.sh（LANES_GIT_COMMON_CONFIG_PY）で一致すること（片方だけ変えた写しでは両方正常終了したうえで狙った入力だけで不一致になり赤、例外はテストの壊れとして区別）
#   - テストへ渡す環境の GIT_ALLOW_PROTOCOL が file であること。TMPDIR がキットの中なら exit 2
#   - テストから見える gh が偽物で、GitHub の認証関連の環境変数が外れていること
#   - 出力に「LANES_PARTIAL: <理由>」を出した緑のテストは、表で「緑(一部)」になり、理由が表の下に出ること
#   - LANES_PRIVATE_DENYLIST（固有名の検査の禁止語ファイル）は、渡したときだけ絶対パスでテストへ届き、ほかの LANES_* は届かないこと
#   - LANES_TEST_SOCKET_ROOT（一時 PostgreSQL のソケットの逃がし先）は、渡せばそのまま、渡さなければ selftest の一時領域の中の
#     浅い場所（selftest.sh に渡した TMPDIR の直下の st.XXXXXX）がテストへ届くこと。無いフォルダ・キットの中なら exit 2
#   - 呼び出し元に GIT_ALLOW_PROTOCOL=lanes-no-transport（レビュー・QA のランチャが付ける通信の禁止）が残っていても、
#     隔離したテストの中では一時リポ間の file の push が通ること（ssh・https は許さないまま）
#   - キットのリポを git が読めないとき（所有者の違うコピー・その worktree・所有者の違う外側のリポの下に置いたキット・キットの .git が読めず
#     外側の別のリポを見ている）は、比べずに「変化なし」と言わず、テストを始めずに理由と直し方を出して exit 2 になること。
#     所有者が違っても git の共通設定の safe.directory で許せば進んで本当に比べ（書き換える偽テストは赤）、読める外側のリポの下に置いたキットは
#     外側を比べて進むこと（所有者違いは GIT_TEST_ASSUME_DIFFERENT_OWNER=1 で模擬。見ない git では LANES_PARTIAL で省く）。
#     キットの .git が無い場所を指すファイルでも止まり、git の 1 行だけの答えを途中で切らずに出すこと（期待値は git の文言を決め打ちせず、
#     同じ条件で呼んだ同じ git の答え。kit_answer を行を配列に入れずに切り出す形に戻した写しでは赤になる）
#   - .git がどこにも無いキット（git の管理外）は止めずに回すが、最後の行は「変化なし」ではなく、前後を比べていないと出すこと
#     （上のフォルダに .git がある端末ではその場面を作れないので LANES_PARTIAL で省く）
#   - リポ全体は読めても一部（キットの中のファイル・索引・hooks のフォルダ・packed-refs）を読めないときは、比べずに「変化なし」と言わず、テストを始めずに読めない種類と理由と
#     直し方を出して exit 2 になること。テストの後に読めなくなったら「読めなくなった」と出して赤になること（chmod 000 でも読める root などでは省く）
#   - 追跡していたフォルダを同じ名前のファイルに置き換えた作業ツリーでは、読めないと誤って止まらず、変わらなければ「変化なし」、そのファイルの中身が変われば赤になること
#   - python3 が無い PATH では、権限の直し方ではなく「python3 が無い（キットの前提）」と出してテストを始めずに exit 2 になること
#   - わざと赤にした selftest.sh の作業フォルダ（st.*）と偽テスト 3 本の一時フォルダが差し替え先（$T/red-tmp）の下に置かれ、
#     子の zsh の TMPPREFIX も $T の下に届き、呼び出し元の TMPDIR の数は増えないこと（差し替えを外した写しでは数比べで赤）
# 本物のキットのリポには触らない（コピーにだけ書く）。
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h:h}/lanes/tests/_git-isolate.sh"; lanes_test_git_isolate
# 呼び出し元（selftest に禁止語ファイルを渡した場合など）の値を持ち込まない。必要な所では明示して渡す
unset LANES_PRIVATE_DENYLIST LANES_TEST_SOCKET_ROOT
KIT="${0:A:h:h}"
base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$base" && -d "$base" ]] || { print -u2 -- 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
# 共有の一時フォルダで並行して動く他の処理の作成・削除で最後の数比べが揺れないよう、
# このテストの間だけ使う専用の空の一時フォルダを呼び出し元の TMPDIR として渡して回す
if [[ "${1:-}" != "--lanes-sg-dedicated-tmp" ]]; then
  outer_t="$(mktemp -d "${base%/}/sg.XXXXXX")"; outer_t="${outer_t:A}"
  caller_tmp="$outer_t/caller-tmp"
  mkdir -p "$caller_tmp"
  trap 'rm -rf -- "$outer_t" 2>/dev/null || true; exit 130' INT
  trap 'rm -rf -- "$outer_t" 2>/dev/null || true; exit 143' TERM HUP
  rc=0
  /usr/bin/env -u LANES_SCRATCH -u TMPPREFIX TMPDIR="$caller_tmp" /bin/zsh -f "${0:A}" --lanes-sg-dedicated-tmp "$@" || rc=$?
  trap - INT TERM HUP
  if (( rc == 0 )); then
    outer_rem=("$caller_tmp"/*(DN))
    if (( ${#outer_rem} != 0 )); then
      print -u2 -- "FAIL: 終了後に呼び出し元の一時フォルダへ作業フォルダが残った（${#outer_rem} 個: ${(@)outer_rem[1,5]:t}）（$outer_t）"
      exit 1
    fi
    rm -rf -- "$outer_t"
  fi
  exit "$rc"
fi
shift
T="$(mktemp -d "${base%/}/sg.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
export TMPPREFIX="$T/zsh"
ext_gitconfig="$T/ext-gitconfig"
: > "$ext_gitconfig"
export GIT_CONFIG_GLOBAL="$ext_gitconfig" GIT_CONFIG_NOSYSTEM=1
before_caller=("${base:A}"/*(DN))
red_tmp="$T/red-tmp"
mkdir -p "$red_tmp"
count=0
typeset -a partial_reasons
partial_reasons=()
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }
command -v rsync >/dev/null 2>&1 || fail "rsync が無い"

# キットのコピー（.git・ログは持ち込まない）を一時リポにする
copy="$T/kit"
rsync -a --exclude .git --exclude logs --exclude .lanes --exclude __pycache__ "$KIT/" "$copy/"
git init -q -b main "$copy"; lanes_test_assert_repo "$copy"
git -C "$copy" add -A
git -C "$copy" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: コピーの初期状態'

fake() {   # <名前> <中身>: コピーの tests/ に偽テストを置いて commit する（未保存の変更として数えないため）
  print -r -- $'#!/bin/zsh -f\nset -euo pipefail\nKIT="${0:A:h:h}"\n'"$2" > "$copy/tests/$1"
  git -C "$copy" add "tests/$1"
  git -C "$copy" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm "test: 偽テスト $1"
}
fake test-zz-clean.sh 'exit 0'
fake test-zz-leak-commit.sh 'git -C "$KIT" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 初期化"'
fake test-zz-leak-gitdir.sh 'd="$(mktemp -d "${TMPDIR%/}/gd.XXXXXX")"; GIT_DIR="$KIT/.git" GIT_WORK_TREE="$d" git init -q "$d" >/dev/null 2>&1 || true'
fake test-zz-leak-dirty.sh 'print -r -- leak > "$KIT/leak.txt"'

run_guard() {   # <期待 rc> <偽テスト>。わざと赤にする場面だけ selftest.sh の一時領域を $T の下へ差し替える
  local want="$1" name="$2" rc=0
  local -a env_arg=()
  (( want == 0 )) || env_arg=(TMPDIR="$red_tmp")
  /usr/bin/env "${env_arg[@]}" zsh -f "$copy/selftest.sh" --profile claude-only --test "tests/$name" > "$T/$name.out" 2>&1 || rc=$?
  (( rc == want )) || { cat "$T/$name.out" >&2; fail "$name で selftest.sh が exit $want にならない（$rc）"; }
  OUT="$(< "$T/$name.out")"
}
run_guard 0 test-zz-clean.sh
[[ "$OUT" == *"キットのリポ: 変化なし"* ]] || fail "何もしない偽テストで「変化なし」が出ない"
pass "何もしない偽テストは緑（キットのリポは変化なし）"

head_before="$(git -C "$copy" rev-parse HEAD)"
run_guard 1 test-zz-leak-commit.sh
[[ "$OUT" == *"キットのリポが変わった"*"head"* && "$OUT" == *"作業枝に commit ができた"* ]] || fail "commit の漏れを赤にしない"
[[ "$(git -C "$copy" rev-parse HEAD)" != "$head_before" ]] || fail "偽テストが commit できていない（テストの前提が崩れている）"
pass "キットへ commit する偽テストで selftest.sh が赤になる"
git -C "$copy" reset -q --soft "$head_before"

run_guard 1 test-zz-leak-gitdir.sh
[[ "$OUT" == *"キットのリポが変わった"*"config"* ]] || fail "GIT_DIR 経由の設定の漏れを赤にしない"
git -C "$copy" config --get core.worktree >/dev/null || fail "偽テストが設定を書けていない（テストの前提が崩れている）"
[[ "$(git -C "$copy" config --get core.worktree)" == "$red_tmp"/* ]] || fail "偽テストの一時フォルダが差し替え先の下に無い（core.worktree）"
[[ "$OUT" != *"$(git -C "$copy" config --get core.worktree)"* ]] || fail "設定の値をそのまま表示した"
pass "GIT_DIR を付けた git init の漏れで selftest.sh が赤になる（設定の値は表示しない）"
git -C "$copy" config --unset core.worktree

run_guard 1 test-zz-leak-dirty.sh
[[ "$OUT" == *"キットのリポが変わった"*"status"* ]] || fail "未保存の変更の漏れを赤にしない"
pass "キットに未保存の変更を残す偽テストで selftest.sh が赤になる"

# ---- 見張りの範囲を広げた分（1 種類ずつ、偽テストで赤になることを確かめる） ----
G='-c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false'
# 既にある未保存の変更（追跡ファイルの M）を、同じ M のまま中身だけ上書きする
fake test-zz-overwrite-tracked.sh 'print -r -- other > "$KIT/README.md"'
fake test-zz-overwrite-untracked.sh 'print -r -- other > "$KIT/scratch-note.txt"'
fake test-zz-index.sh 'git -C "$KIT" update-index --assume-unchanged LICENSE'
fake test-zz-switch.sh 'git -C "$KIT" checkout -q -b zz-other'
fake test-zz-branch.sh 'git -C "$KIT" branch zz-branch'
fake test-zz-tag.sh 'git -C "$KIT" tag zz-tag'
fake test-zz-stash.sh 'print -r -- x >> "$KIT/LICENSE"; git -C "$KIT" '"$G"' stash -q'
fake test-zz-worktree.sh 'git -C "$KIT" worktree add -q --detach "$(mktemp -d "${TMPDIR%/}/wt.XXXXXX")/w"'
fake test-zz-exclude.sh 'print -r -- zz >> "$KIT/.git/info/exclude"'
fake test-zz-hook.sh 'print -r -- "#!/bin/sh" > "$KIT/.git/hooks/post-checkout"; chmod +x "$KIT/.git/hooks/post-checkout"'
fake test-zz-logs.sh 'mkdir -p "$KIT/logs"; print -r -- x > "$KIT/logs/leak.log"'

expect_red() {   # <偽テスト> <赤の種類> <説明>
  run_guard 1 "$1"
  [[ "$OUT" == *"キットのリポが変わった"*"$2"* ]] || { print -r -- "$OUT" >&2; fail "$3 を赤にしない（$2）"; }
  pass "$3で selftest.sh が赤になる（$2）"
}

print -r -- pre >> "$copy/README.md"
print -r -- pre > "$copy/scratch-note.txt"
expect_red test-zz-overwrite-tracked.sh content "既にある未保存の変更（追跡ファイル）の中身だけの上書き"
[[ "$(git -C "$copy" status --porcelain README.md)" == " M README.md" ]] || fail "前提が崩れている（README.md の状態）"
expect_red test-zz-overwrite-untracked.sh content "既にある未追跡ファイルの中身だけの上書き"
git -C "$copy" checkout -q -- README.md; rm -f "$copy/scratch-note.txt"

expect_red test-zz-index.sh index "変更検知の省略の印（索引だけの変更）"
git -C "$copy" update-index --no-assume-unchanged LICENSE

expect_red test-zz-switch.sh symref "同じ commit のままの枝の切り替え"
git -C "$copy" checkout -q main; git -C "$copy" branch -q -D zz-other

expect_red test-zz-branch.sh refs "枝を作る"
git -C "$copy" branch -q -D zz-branch
expect_red test-zz-tag.sh refs "タグを作る"
git -C "$copy" tag -d zz-tag >/dev/null

expect_red test-zz-stash.sh stash "stash"
git -C "$copy" stash drop -q

expect_red test-zz-worktree.sh worktrees "worktree を足す"
git -C "$copy" worktree list --porcelain | sed -n 's/^worktree //p' | while read -r w; do
  [[ "${w:A}" == "${copy:A}" ]] && continue
  [[ "$w" == "$red_tmp"/* ]] || fail "偽テストの一時フォルダが差し替え先の下に無い（worktree）"
  git -C "$copy" worktree remove --force "$w"
done

cp "$copy/.git/info/exclude" "$T/exclude.bak"
expect_red test-zz-exclude.sh hooks "info/exclude への追記"
cp "$T/exclude.bak" "$copy/.git/info/exclude"
expect_red test-zz-hook.sh hooks "hooks を置く"
rm -f "$copy/.git/hooks/post-checkout"

expect_red test-zz-logs.sh status "無視対象の logs/ への書き込み"
rm -rf "$copy/logs"

# ---- 前後比較で見えなかった所（info/attributes・alternates・hooks の下のフォルダ）と、他の作業ツリーの普通の操作（Issue #123）----
sync_dir="$T/ext-sync"
mkdir -p "$sync_dir"
fake test-zz-attributes.sh 'print -r -- "* -text" >> "$KIT/.git/info/attributes"'
fake test-zz-alternates.sh 'd="$(mktemp -d "${TMPDIR%/}/alt.XXXXXX")"; git init -q --bare "$d/o.git"; print -r -- "$d/o.git/objects" >> "$KIT/.git/objects/info/alternates"'
fake test-zz-hooksub.sh 'mkdir -p "$KIT/.git/hooks/sub"; print -r -- "#!/bin/sh" > "$KIT/.git/hooks/sub/x"'
# ほかのレーンの操作を模擬する偽テスト自身はキットのリポに一切触れず、共有の一時フォルダで外の操作の開始・完了だけを同期する
fake test-zz-ext-wait.sh 'sync_dir='"${(q)sync_dir}"'
: > "$sync_dir/go"
n=0
while [[ ! -f "$sync_dir/done" ]]; do
  n=$(( n + 1 ))
  (( n <= 600 )) || { print -u2 -- "外の操作の完了待ちが上限を超えた"; exit 1; }
  sleep 0.05
done
[[ "$(< "$sync_dir/done")" == 0 ]]'
fake test-zz-move-idle-branch.sh 'c="$(git -C "$KIT" '"$G"' commit-tree "refs/heads/zz-idle^{tree}" -p refs/heads/zz-idle -m "test: 未 checkout 枝を進める")" && git -C "$KIT" update-ref refs/heads/zz-idle "$c"'
fake test-zz-move-prunable-branch.sh 'c="$(git -C "$KIT" '"$G"' commit-tree "refs/heads/feat/owt-prunable^{tree}" -p refs/heads/feat/owt-prunable -m "test: 片付け忘れ worktree の枝を進める")" && git -C "$KIT" update-ref refs/heads/feat/owt-prunable "$c"'
fake test-zz-move-unmounted-branch.sh 'c="$(git -C "$KIT" '"$G"' commit-tree "refs/heads/feat/owt-unmounted^{tree}" -p refs/heads/feat/owt-unmounted -m "test: 空フォルダ差し替え worktree の枝を進める")" && git -C "$KIT" update-ref refs/heads/feat/owt-unmounted "$c"'
fake test-zz-move-subempty-branch.sh 'c="$(git -C "$KIT" '"$G"' commit-tree "refs/heads/feat/owt-subempty^{tree}" -p refs/heads/feat/owt-subempty -m "test: 別作業ツリー内の空フォルダ差し替え枝を進める")" && git -C "$KIT" update-ref refs/heads/feat/owt-subempty "$c"'
fake test-zz-owt-tag.sh 'git -C "'"$T"'/owt-added" tag zz-owt-tag'
fake test-zz-cfg-bad-sec.sh 'git -C "$KIT" config alias.zzst status'
fake test-zz-cfg-extra-key.sh 'git -C "$KIT" config branch.feat/extra.remote origin && git -C "$KIT" config branch.feat/extra.merge refs/heads/main && git -C "$KIT" config branch.feat/extra.rebase true'
fake test-zz-cfg-bad-remote.sh 'git -C "$KIT" config branch.feat/badrem.remote no-such-origin && git -C "$KIT" config branch.feat/badrem.merge refs/heads/main'
fake test-zz-tmp-wt-branch.sh 'git -C "$KIT" worktree add -q -b zz-tmp-wt "$(mktemp -d "${TMPDIR%/}/wtb.XXXXXX")/w"'
fake test-zz-case-tmp-wt.sh 'alt_tmp="${TMPDIR/\/red-tmp\///RED-TMP/}"
[[ "$alt_tmp" != "$TMPDIR" && -d "$alt_tmp" ]] || { print -u2 -- "大文字表記の一時領域が無い: ${alt_tmp}"; exit 1; }
git -C "$KIT" worktree add -q -b zz-case-wt "$(mktemp -d "${alt_tmp%/}/wtc.XXXXXX")/w"'
fake test-zz-trigger-fake-git.sh 'cp -p '"${(q)T}"'/fake-git.next '"${(q)T}"'/fake-git.ctl'
fake test-zz-unk-guard.sh 'print -r -- ran > '"${(q)T}"'/unk-ran.log'
fake test-zz-drop-self-wt.sh 'common="$(git -C "$KIT" rev-parse --path-format=absolute --git-common-dir)" && rm -rf -- "$common/worktrees/self-linked"'
fake test-zz-inforefs-symlink.sh 'rm -f -- "$KIT/.git/info/refs" && ln -s /dev/null "$KIT/.git/info/refs"'
fake test-zz-wt-gitdir-inforefs.sh 'gd="$(git -C "$KIT" rev-parse --path-format=absolute --git-dir)" && [[ -d "$gd/info" ]] && print -r -- leak > "$gd/info/refs"'
fake test-zz-vanish-sock-wt.sh '[[ -n "${LANES_TEST_SOCKET_ROOT:-}" && -d "$LANES_TEST_SOCKET_ROOT" ]] || exit 1
git -C "$KIT" worktree add -q --detach "$LANES_TEST_SOCKET_ROOT/sub/w"
rm -rf -- "$LANES_TEST_SOCKET_ROOT"'

run_guard_ext() {   # <期待 rc> <外で実行するコマンドと引数...>: 偽テストの実行中に selftest の外から別レーンの操作を起こす
  setopt localoptions nobgnice
  local want="$1"; shift
  local wpid="" rc=0 wrc=0
  local -a env_arg=()
  (( want == 0 )) || env_arg=(TMPDIR="$red_tmp")
  rm -f -- "$sync_dir/go" "$sync_dir/done" "$sync_dir/done.tmp" "$sync_dir/op.err"
  (
    export GIT_CONFIG_GLOBAL="$ext_gitconfig" GIT_CONFIG_NOSYSTEM=1
    local n=0 orc=0
    while [[ ! -f "$sync_dir/go" ]]; do
      n=$(( n + 1 ))
      (( n <= 600 )) || exit 2
      sleep 0.05
    done
    "$@" >"$sync_dir/op.err" 2>&1 || orc=$?
    print -r -- "$orc" > "$sync_dir/done.tmp"
    mv -f "$sync_dir/done.tmp" "$sync_dir/done"
    exit "$orc"
  ) &
  wpid=$!
  /usr/bin/env "${env_arg[@]}" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-ext-wait.sh > "$T/ext-wait.out" 2>&1 || rc=$?
  if kill -0 "$wpid" 2>/dev/null; then
    kill "$wpid" 2>/dev/null || true
  fi
  wait "$wpid" 2>/dev/null || wrc=$?
  OUT="$(< "$T/ext-wait.out")"
  (( wrc == 0 )) || { [[ -f "$sync_dir/op.err" ]] && cat "$sync_dir/op.err" >&2; print -r -- "$OUT" >&2; fail "テストの外の操作が失敗した（wrc=${wrc}）: $*"; }
  (( rc == want )) || { print -r -- "$OUT" >&2; fail "テストの外の操作（$*）で selftest.sh が exit ${want} にならない（${rc}）"; }
}
ext_adopt_branch() {
  git -C "$copy" worktree add -q "$T/owt-adopt" feat/pre-idle \
    && git -C "$T/owt-adopt" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 既存枝を他 worktree で進める"
}
ext_retire_branch() {
  git -C "$T/owt-adopt" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 進めてから worktree を外す" \
    && git -C "$copy" worktree remove --force "$T/owt-adopt"
}
ext_gc_create() {
  git -C "$T/owt-added" gc -q \
    && git -C "$T/owt-added" repack -a -d -q \
    && git -C "$T/owt-added" update-server-info \
    && git -C "$T/owt-added" commit-graph write --reachable
}
ext_gc_update() {
  git -C "$T/owt-added" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 他作業ツリーで commit 後に片付け" \
    && git -C "$T/owt-added" repack -a -d -q \
    && git -C "$T/owt-added" update-server-info \
    && git -C "$T/owt-added" pack-refs --all
}

expect_red test-zz-attributes.sh hooks "info/attributes への追記"
rm -f "$copy/.git/info/attributes"
expect_red test-zz-alternates.sh hooks "objects/info/alternates への追記"
[[ "$(< "$copy/.git/objects/info/alternates")" == "$red_tmp"/* ]] || fail "偽テストの一時フォルダが差し替え先の下に無い（alternates）"
rm -f "$copy/.git/objects/info/alternates"
expect_red test-zz-hooksub.sh hooks "hooks の下のフォルダにファイルを置く"
rm -rf "$copy/.git/hooks/sub"

# テストの子の外から起こす、同じリポの実在するほかの作業ツリーでの普通の操作は緑（exit 0）のまま
git init -q --bare -b main "$T/remote.git"
git -C "$copy" remote add origin "$T/remote.git"
git -C "$copy" push -q origin main
cp -p "$copy/.git/config" "$T/cfg-with-origin.bak"

# 1) ほかの場所に作業ツリーを足す（git worktree add -b ... origin/main。共通 config に無害な [branch] 節も書かれる）
run_guard_ext 0 git -C "$copy" worktree add -q -b feat/owt-added "$T/owt-added" origin/main
[[ "$OUT" == *"キットのリポ: 変化なし"* && -d "$T/owt-added" && "$(git -C "$copy" config --get branch.feat/owt-added.remote)" == origin ]] \
  || { print -r -- "$OUT" >&2; fail "テストの外からの git worktree add -b で緑にならない"; }
pass "テストの外から同じリポのほかの場所に作業ツリーを足しても（git worktree add -b・上流の branch 節つき）緑のまま"

# 1-2) 呼び出し元の HOME・XDG_CONFIG_HOME に個人の git 設定（branch.autoSetupRebase=always など）があっても、子の外の git はそれを読まず緑のまま
mkdir -p "$T/user-home" "$T/user-xdg/git"
printf '[branch]\n\tautoSetupRebase = always\n' > "$T/user-home/.gitconfig"
printf '[branch]\n\tautoSetupRebase = always\n' > "$T/user-xdg/git/config"
HOME="$T/user-home" XDG_CONFIG_HOME="$T/user-xdg" \
  run_guard_ext 0 git -C "$copy" worktree add -q -b feat/owt-usercfg "$T/owt-usercfg" origin/main
[[ "$OUT" == *"キットのリポ: 変化なし"* && -z "$(git -C "$copy" config --get branch.feat/owt-usercfg.rebase || true)" ]] \
  || { print -r -- "$OUT" >&2; fail "呼び出し元の個人 git 設定（autoSetupRebase）を子の外の操作が読んでしまった"; }
git -C "$copy" worktree remove --force "$T/owt-usercfg"
git -C "$copy" branch -q -D feat/owt-usercfg
rm -rf -- "$T/user-home" "$T/user-xdg"
pass "呼び出し元に個人の git 設定（autoSetupRebase など）があっても、子の外の操作は空のテスト用設定を使い緑のまま"

# 2) その作業ツリーで外から commit する
owt_head_before="$(git -C "$T/owt-added" rev-parse HEAD)"
run_guard_ext 0 git -C "$T/owt-added" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 他の作業ツリーで commit"
[[ "$OUT" == *"キットのリポ: 変化なし"* && "$(git -C "$T/owt-added" rev-parse HEAD)" != "$owt_head_before" ]] \
  || { print -r -- "$OUT" >&2; fail "テストの外からのほかの作業ツリーでの commit で緑にならない"; }
pass "テストの外から同じリポのほかの作業ツリーで commit しても緑のまま"

# 3) リモート追跡の ref を外から動かす（一時の file リモートへの push と fetch、および refs/remotes/ の更新）
run_guard_ext 0 git -C "$T/owt-added" push -q -u origin feat/owt-added
[[ "$OUT" == *"キットのリポ: 変化なし"* && -n "$(git -C "$T/remote.git" for-each-ref refs/heads/feat/owt-added)" \
  && -n "$(git -C "$copy" for-each-ref refs/remotes/origin/feat/owt-added)" ]] \
  || { print -r -- "$OUT" >&2; fail "テストの外からの push（リモート追跡 ref 更新）で緑にならない"; }
git clone -q -b main "$T/remote.git" "$T/peer-clone"
git -C "$T/peer-clone" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: リモート側の先行 commit"
git -C "$T/peer-clone" push -q origin main
rem_main_before="$(git -C "$copy" rev-parse refs/remotes/origin/main)"
run_guard_ext 0 git -C "$T/owt-added" fetch -q origin
[[ "$OUT" == *"キットのリポ: 変化なし"* && "$(git -C "$copy" rev-parse refs/remotes/origin/main)" != "$rem_main_before" ]] \
  || { print -r -- "$OUT" >&2; fail "テストの外からの fetch（リモート追跡 ref 更新）で緑にならない"; }
rm -rf -- "$T/peer-clone"
run_guard_ext 0 git -C "$copy" update-ref refs/remotes/origin/zz HEAD
[[ "$OUT" == *"キットのリポ: 変化なし"* ]] || { print -r -- "$OUT" >&2; fail "テストの外からの refs/remotes/ の更新で緑にならない"; }
git -C "$copy" update-ref -d refs/remotes/origin/zz
pass "テストの外からリモート追跡の ref を動かしても（push・fetch・refs/remotes/ 更新）緑のまま"

# 4) 前か後の片方だけで実在するほかの作業ツリーが checkout 中だった枝も比べない
git -C "$copy" branch feat/pre-idle
run_guard_ext 0 ext_adopt_branch
[[ "$OUT" == *"キットのリポ: 変化なし"* ]] || { print -r -- "$OUT" >&2; fail "テスト中に外からほかの作業ツリーが checkout して進めた枝で緑にならない"; }
run_guard_ext 0 ext_retire_branch
[[ "$OUT" == *"キットのリポ: 変化なし"* && ! -e "$T/owt-adopt" ]] \
  || { print -r -- "$OUT" >&2; fail "前にほかの作業ツリーで checkout 中だった枝を外から進めて外した場面で緑にならない"; }
git -C "$copy" branch -q -D feat/pre-idle
pass "前か後の片方だけで実在するほかの作業ツリーが checkout 中だった枝の外からの動きも緑のまま"

# 5) 名前に改行を含むほかの作業ツリーが並んでいても止まらず、外から commit しても緑のまま（--porcelain -z）
nl_wt="$T/owt-nl-"$'\n'"-dir"
git -C "$copy" worktree add -q -b feat/owt-nl "$nl_wt" origin/main
run_guard 0 test-zz-clean.sh
[[ "$OUT" == *"キットのリポ: 変化なし"* ]] || { print -r -- "$OUT" >&2; fail "名前に改行を含む作業ツリーがあると何もしないテストが緑にならない"; }
nl_head_before="$(git -C "$nl_wt" rev-parse HEAD)"
run_guard_ext 0 git -C "$nl_wt" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 改行入り作業ツリーで commit"
[[ "$OUT" == *"キットのリポ: 変化なし"* && "$(git -C "$nl_wt" rev-parse HEAD)" != "$nl_head_before" ]] \
  || { print -r -- "$OUT" >&2; fail "名前に改行を含むほかの作業ツリーでの外からの commit で緑にならない"; }
git -C "$copy" worktree remove --force "$nl_wt"
git -C "$copy" branch -q -D feat/owt-nl
pass "名前に改行を含むほかの作業ツリーが並んでいても止まらず、外からの commit でも緑のまま"

# 6) テストの外からほかの作業ツリーで git の片付け（git gc・repack -a -d・update-server-info・commit-graph・pack-refs）を明示して起こしても緑のまま。
#    前のケースまでに自動の片付け（gc --auto）が走ったかどうかに左右されないよう、無い状態からの新規作成と、既にある状態からの更新の両方を確かめる
rm -f -- "$copy/.git/info/refs" "$copy/.git/objects/info/packs" "$copy/.git/objects/info/commit-graph"
run_guard_ext 0 ext_gc_create
[[ "$OUT" == *"キットのリポ: 変化なし"* && -f "$copy/.git/info/refs" && -f "$copy/.git/objects/info/packs" \
  && -f "$copy/.git/packed-refs" && -f "$copy/.git/objects/info/commit-graph" ]] \
  || { print -r -- "$OUT" >&2; fail "テストの外からのほかの作業ツリーでの git gc（info/refs 等の新規作成）で緑にならない"; }
inforefs_before="$(shasum -a 256 < "$copy/.git/info/refs")"
run_guard_ext 0 ext_gc_update
inforefs_after="$(shasum -a 256 < "$copy/.git/info/refs")"
[[ "$OUT" == *"キットのリポ: 変化なし"* && "$inforefs_after" != "$inforefs_before" ]] \
  || { print -r -- "$OUT" >&2; fail "テストの外からのほかの作業ツリーでの commit と片付け（info/refs 等の更新）で緑にならない"; }
pass "テストの外からほかの作業ツリーで git gc（repack・update-server-info・packed-refs・commit-graph の作成と更新）を起こしても緑のまま"

# 6-2) 空のテンプレートで作ったリポなど、共通の info/ 自体が無い状態から初回の片付けで info/ と info/refs が同時に作られても緑のまま
mv "$copy/.git/info" "$T/common-info.bak"
rm -f -- "$copy/.git/objects/info/packs" "$copy/.git/objects/info/commit-graph"
run_guard_ext 0 ext_gc_create
[[ "$OUT" == *"キットのリポ: 変化なし"* && -f "$copy/.git/info/refs" ]] \
  || { rm -rf -- "$copy/.git/info"; mv "$T/common-info.bak" "$copy/.git/info"; print -r -- "$OUT" >&2; fail "共通の info/ が無い状態からの初回の片付け（info/ と info/refs の同時作成）で緑にならない"; }
rm -rf -- "$copy/.git/info"
mv "$T/common-info.bak" "$copy/.git/info"
pass "共通の info/ が無い状態から初回の片付けで info/ と info/refs が同時に作られても緑のまま"

# 対照（赤のままのはずの操作）: ほかの作業ツリーが並んでいる状態でも、テストの子からの違反操作は今までどおり赤（exit 1）
# a) どの作業ツリーでも checkout されていない枝を動かす
git -C "$copy" branch zz-idle
expect_red test-zz-move-idle-branch.sh refs "どの作業ツリーでも checkout されていない枝を動かす"
git -C "$copy" branch -q -D zz-idle

# a-2) 作業フォルダを手で消して prunable が残った片付け忘れの作業ツリーの枝は除外せず、テストが動かしたら赤
git -C "$copy" worktree add -q -b feat/owt-prunable "$T/owt-prunable"
rm -rf -- "$T/owt-prunable"
[[ "$(git -C "$copy" worktree list --porcelain)" == *$'\nprunable'* ]] || fail "prunable な作業ツリーの前提を作れていない"
expect_red test-zz-move-prunable-branch.sh refs "フォルダを手で消して prunable が残った作業ツリーの枝を動かす"
git -C "$copy" worktree prune
git -C "$copy" branch -q -D feat/owt-prunable

# a-3) ロックされた作業ツリーの登録先を空のフォルダに差し替えた形（取り外したディスクの代わり。prunable が付かず stat できる）でも、
#      同じ共通管理フォルダを使う作業ツリーと確かめられない枝は除外せず、テストが動かしたら赤（別作業ツリー内の空フォルダも同じ）
git -C "$copy" worktree add -q -b feat/owt-unmounted "$T/owt-unmounted"
git -C "$copy" worktree lock "$T/owt-unmounted"
rm -rf -- "$T/owt-unmounted" && mkdir -p "$T/owt-unmounted"
[[ "$(git -C "$copy" worktree list --porcelain)" != *$'\nprunable'* ]] || fail "空フォルダ差し替え（locked）で prunable が付かない前提を作れていない"
expect_red test-zz-move-unmounted-branch.sh refs "登録先を空フォルダに差し替えた作業ツリー（取り外したディスク模擬）の枝を動かす"
git -C "$copy" worktree unlock "$T/owt-unmounted"
rm -rf -- "$T/owt-unmounted"
git -C "$copy" worktree prune
git -C "$copy" branch -q -D feat/owt-unmounted

git -C "$copy" worktree add -q -b feat/owt-subempty "$T/owt-added/mnt-empty"
git -C "$copy" worktree lock "$T/owt-added/mnt-empty"
rm -rf -- "$T/owt-added/mnt-empty" && mkdir -p "$T/owt-added/mnt-empty"
expect_red test-zz-move-subempty-branch.sh refs "別作業ツリー内の空フォルダに差し替えた作業ツリーの枝を動かす"
git -C "$copy" worktree unlock "$T/owt-added/mnt-empty"
rm -rf -- "$T/owt-added/mnt-empty"
git -C "$copy" worktree prune
git -C "$copy" branch -q -D feat/owt-subempty

# b) タグを作る（ほかの作業ツリーから作っても共通のタグなので赤）
expect_red test-zz-owt-tag.sh refs "タグを作る（ほかの作業ツリー経由を含む）"
git -C "$copy" tag -d zz-owt-tag >/dev/null

# b-2) info/refs という名前でも通常のファイル以外（シンボリックリンク）が置かれたら hooks で赤。片付け後でも info/exclude への追記は赤のまま
expect_red test-zz-inforefs-symlink.sh hooks "info/refs をシンボリックリンクに置き換える"
rm -f -- "$copy/.git/info/refs"
git -C "$T/owt-added" update-server-info
cp "$copy/.git/info/exclude" "$T/exclude-after-gc.bak"
expect_red test-zz-exclude.sh hooks "片付け（info/refs あり）の後でも info/exclude への追記"
cp "$T/exclude-after-gc.bak" "$copy/.git/info/exclude"
rm -f -- "$T/exclude-after-gc.bak"

# c) この作業ツリーで commit する（ほかの作業ツリーが並んでいても head・refs が赤）
head_with_owt="$(git -C "$copy" rev-parse HEAD)"
run_guard 1 test-zz-leak-commit.sh
[[ "$OUT" == *"キットのリポが変わった"*"head"*"refs"* ]] \
  || { print -r -- "$OUT" >&2; fail "ほかの作業ツリーがある状態で、この作業ツリーへの commit が head・refs とも赤にならない"; }
git -C "$copy" reset -q --soft "$head_with_owt"
pass "ほかの作業ツリーが並んでいても、この作業ツリーでの commit で selftest.sh が赤になる（head・refs）"

# d) 共通の config に無害でない節、または無害な節に remote・merge 以外のキー（や未定義 remote）を足す
cp -p "$copy/.git/config" "$T/cfg-before-bad.bak"
expect_red test-zz-cfg-bad-sec.sh config "共通の config に無害でない節を足す"
cp -p "$T/cfg-before-bad.bak" "$copy/.git/config"
expect_red test-zz-cfg-extra-key.sh config "共通の config の branch 節に remote・merge 以外のキーを足す"
cp -p "$T/cfg-before-bad.bak" "$copy/.git/config"
expect_red test-zz-cfg-bad-remote.sh config "共通の config の branch 節に未定義の remote を書く"
cp -p "$T/cfg-before-bad.bak" "$copy/.git/config"

# e) テストの一時領域の下に -b 付きで作業ツリーを足すと worktrees（および refs）で赤（大文字・小文字を変えた表記を含む）
run_guard 1 test-zz-tmp-wt-branch.sh
[[ "$OUT" == *"キットのリポが変わった"*"refs"*"worktrees"* ]] \
  || { print -r -- "$OUT" >&2; fail "テストの一時領域の下への worktree add -b で refs・worktrees が赤にならない"; }
git -C "$copy" worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r w; do
  [[ "${w:A}" == "${copy:A}" || "${w:A}" == "${T:A}/owt-added" ]] && continue
  [[ "$w" == "$red_tmp"/* ]] || fail "偽テストの一時フォルダが差し替え先の下に無い（worktree -b）"
  git -C "$copy" worktree remove --force "$w"
done
git -C "$copy" branch -q -D zz-tmp-wt
pass "テストの一時領域の下に枝つきで worktree を足すと refs・worktrees の両方で赤になる"

if [[ -d "$T/RED-TMP" && "$red_tmp" -ef "$T/RED-TMP" ]]; then
  run_guard 1 test-zz-case-tmp-wt.sh
  [[ "$OUT" == *"キットのリポが変わった"*"refs"*"worktrees"* ]] \
    || { print -r -- "$OUT" >&2; fail "大文字・小文字を変えた一時領域の下への worktree add -b で refs・worktrees が赤にならない"; }
  git -C "$copy" worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r w; do
    [[ "${w:A}" == "${copy:A}" || "${w:A}" == "${T:A}/owt-added" ]] && continue
    git -C "$copy" worktree remove --force "$w"
  done
  git -C "$copy" branch -q -D zz-case-wt
  pass "大文字・小文字を変えた一時領域の下に枝つきで worktree を足しても refs・worktrees の両方で赤になる"
else
  partial_reasons+=("一時領域のファイルシステムが大文字・小文字を区別するため、大文字・小文字を変えた一時領域下の worktree 検査を省略")
fi

mkdir -p "$T/long-red-target"
ln -s "$T/long-red-target" "$T/short-red-link"
rc_symwt=0
TMPDIR="$T/short-red-link" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-worktree.sh > "$T/symwt.out" 2>&1 || rc_symwt=$?
OUT="$(< "$T/symwt.out")"
(( rc_symwt == 1 )) && [[ "$OUT" == *"キットのリポが変わった"*"worktrees"* ]] \
  || { print -r -- "$OUT" >&2; fail "シンボリックリンク経由の TMPDIR で一時領域下の worktree を赤にしない（rc=${rc_symwt}）"; }
git -C "$copy" worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r w; do
  [[ "${w:A}" == "${copy:A}" || "${w:A}" == "${T:A}/owt-added" ]] && continue
  git -C "$copy" worktree remove --force "$w"
done
rm -rf -- "$T/short-red-link" "$T/long-red-target"
pass "シンボリックリンク経由の TMPDIR でも、テストの一時領域の下にできた worktree で赤になる"

mkdir -p "$T/vanish-sock"
rc_vsock=0
TMPDIR="$red_tmp" LANES_TEST_SOCKET_ROOT="$T/vanish-sock" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-vanish-sock-wt.sh > "$T/vsock.out" 2>&1 || rc_vsock=$?
OUT="$(< "$T/vsock.out")"
(( rc_vsock == 1 )) && [[ ! -e "$T/vanish-sock" && "$OUT" == *"キットのリポが変わった"*"worktrees"* ]] \
  || { print -r -- "$OUT" >&2; fail "LANES_TEST_SOCKET_ROOT の下に枝なしの作業ツリーを作って親ごと消した場面で worktrees が赤にならない（rc=${rc_vsock}）"; }
git -C "$copy" worktree prune
pass "LANES_TEST_SOCKET_ROOT の下に枝なしの作業ツリーを作って親ごと消しても領域外と決めつけず worktrees で赤になる"

# f) worktree list の出力だけを加工する偽の git（ほかの git 操作と終了コード 0 はそのまま）:
#    1. branch も detached も無い状態不明の項目があれば、テストの前なら exit 2、後なら赤
#    2. Git の読み取りは成功したまま一覧からこの作業ツリーだけが欠けたとき、消失判定（self:missing）で worktrees が赤になり、
#       消失判定を外した写しでは緑になって見逃す（対照）
real_git="$(command -v git)"
mkdir -p "$T/fake-git-bin"
print -r -- '#!/bin/sh
real_git='"${(q)real_git}"'
ctl_file='"${(q)T}"'/fake-git.ctl
is_wt_list=0
prev=""
for a in "$@"; do
  if [ "$prev" = "worktree" ] && [ "$a" = "list" ]; then
    is_wt_list=1
    break
  fi
  prev="$a"
done
if [ "$is_wt_list" = 1 ] && [ -f "$ctl_file" ]; then
  exec python3 -I - "$ctl_file" "$real_git" "$@" <<'\''PY_FAKE_GIT'\''
import os, subprocess, sys
ctl_path, real_git, args = sys.argv[1], sys.argv[2], sys.argv[3:]
with open(ctl_path, "rb") as f:
    parts = f.read().split(b"\0")
action = parts[0]
target = parts[1] if len(parts) > 1 else b""
target_real = os.path.realpath(target) if target else b""
p = subprocess.run([real_git, *args], stdout=subprocess.PIPE)
if p.returncode != 0:
    sys.stdout.buffer.write(p.stdout)
    sys.exit(p.returncode)
out = p.stdout
sep = b"\0" if b"-z" in [os.fsencode(a) for a in args] else b"\n"
blocks, cur = [], []
for rec in out.split(sep):
    if rec == b"":
        if cur:
            blocks.append(cur)
            cur = []
    else:
        cur.append(rec)
if cur:
    blocks.append(cur)
kept = []
for blk in blocks:
    wt = blk[0][9:] if blk[0].startswith(b"worktree ") else b""
    hit = bool(target) and (wt == target or os.path.realpath(wt) == target_real)
    if action == b"drop-wt" and hit:
        continue
    if action == b"strip-state" and hit:
        blk = [x for x in blk if x != b"detached" and not x.startswith(b"branch ")]
    kept.append(blk)
sys.stdout.buffer.write(b"".join(sep.join(blk) + sep + sep for blk in kept))
sys.exit(0)
PY_FAKE_GIT
fi
exec "$real_git" "$@"' > "$T/fake-git-bin/git"
chmod +x "$T/fake-git-bin/git"

print -rn -- "strip-state"$'\0'"$T/owt-added" > "$T/fake-git.ctl"
rc_unk_pre=0
rm -f -- "$T/unk-ran.log"
PATH="$T/fake-git-bin:$PATH" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-unk-guard.sh > "$T/unk-pre.out" 2>&1 || rc_unk_pre=$?
rm -f -- "$T/fake-git.ctl"
OUT="$(< "$T/unk-pre.out")"
(( rc_unk_pre == 2 )) && [[ "$OUT" == *"キットのリポの一部を読めない（refs・worktrees）"* && "$OUT" != *"変化なし"* && ! -e "$T/unk-ran.log" ]] \
  || { print -r -- "$OUT" >&2; fail "branch も detached も無い作業ツリー項目がテスト前にあるのに exit 2 で止まらない（rc=${rc_unk_pre}）"; }
print -rn -- "strip-state"$'\0'"$T/owt-added" > "$T/fake-git.next"
rc_unk_post=0
TMPDIR="$red_tmp" PATH="$T/fake-git-bin:$PATH" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-trigger-fake-git.sh > "$T/unk-post.out" 2>&1 || rc_unk_post=$?
rm -f -- "$T/fake-git.ctl" "$T/fake-git.next"
OUT="$(< "$T/unk-post.out")"
(( rc_unk_post == 1 )) && [[ "$OUT" == *"キットのリポが変わった（refs・worktrees）"* && "$OUT" == *"worktrees: テストの後に読めなくなった"* ]] \
  || { print -r -- "$OUT" >&2; fail "branch も detached も無い作業ツリー項目がテスト後に出たのに赤にならない（rc=${rc_unk_post}）"; }
pass "branch も detached も無い状態不明の作業ツリー項目は、テスト前なら exit 2、テスト後なら赤になる"

git -C "$copy" worktree add -q -b feat/self-linked "$T/self-linked"
# linked worktree 自身の個別 gitdir 側（worktrees/<名前>/info/refs）は git が作らない場所なので、親の info/ が比較開始前からある状態で
# info/refs ファイルだけを追加・上書きしても除外せず赤になる（個別 info/refs まで誤って除外する写しでは緑になって見逃す対照つき）
mkdir -p "$copy/.git/worktrees/self-linked/info"
rc_wt_ir_add=0
TMPDIR="$red_tmp" zsh -f "$T/self-linked/selftest.sh" --profile claude-only --test tests/test-zz-wt-gitdir-inforefs.sh > "$T/wt-inforefs-add.out" 2>&1 || rc_wt_ir_add=$?
OUT="$(< "$T/wt-inforefs-add.out")"
(( rc_wt_ir_add == 1 )) && [[ "$OUT" == *"キットのリポが変わった"*"hooks"* ]] \
  || { print -r -- "$OUT" >&2; fail "linked worktree の個別 gitdir/info/refs の追加で赤にならない（rc=${rc_wt_ir_add}）"; }
print -r -- before > "$copy/.git/worktrees/self-linked/info/refs"
rc_wt_ir_upd=0
TMPDIR="$red_tmp" zsh -f "$T/self-linked/selftest.sh" --profile claude-only --test tests/test-zz-wt-gitdir-inforefs.sh > "$T/wt-inforefs-upd.out" 2>&1 || rc_wt_ir_upd=$?
OUT="$(< "$T/wt-inforefs-upd.out")"
(( rc_wt_ir_upd == 1 )) && [[ "$OUT" == *"キットのリポが変わった"*"hooks"* ]] \
  || { print -r -- "$OUT" >&2; fail "linked worktree の個別 gitdir/info/refs の上書きで赤にならない（rc=${rc_wt_ir_upd}）"; }
MUT_OLD='[[ "$f" == "$common/info/refs" ]] && continue' MUT_NEW='[[ "$f" == */info/refs ]] && continue' \
  python3 -I - "$T/self-linked/selftest.sh" "$T/self-linked/selftest-loose-ir.sh" <<'PY_IR_MUT'
import os, sys
p_in, p_out = sys.argv[1], sys.argv[2]
old, new = os.environ["MUT_OLD"], os.environ["MUT_NEW"]
s = open(p_in, encoding="utf-8").read()
if s.count(old) != 1:
    sys.exit(1)
open(p_out, "w", encoding="utf-8").write(s.replace(old, new, 1))
PY_IR_MUT
zsh -fn "$T/self-linked/selftest-loose-ir.sh" || fail "個別 info/refs 対照用の写しを正しく作れていない"
print -r -- before > "$copy/.git/worktrees/self-linked/info/refs"
rc_wt_ir_loose=0
zsh -f "$T/self-linked/selftest-loose-ir.sh" --profile claude-only --test tests/test-zz-wt-gitdir-inforefs.sh > "$T/wt-inforefs-loose.out" 2>&1 || rc_wt_ir_loose=$?
rm -rf -- "$copy/.git/worktrees/self-linked/info" "$T/self-linked/selftest-loose-ir.sh"
OUT="$(< "$T/wt-inforefs-loose.out")"
(( rc_wt_ir_loose == 0 )) && [[ "$OUT" == *"キットのリポ: 変化なし"* ]] \
  || { print -r -- "$OUT" >&2; fail "個別 info/refs まで除外する写しでも赤になり、ファイル単独の検査になっていない（rc=${rc_wt_ir_loose}）"; }
pass "linked worktree 個別の既存の gitdir/info/ 下での info/refs 追加・上書きは hooks で赤になる（個別まで除外する写しでは赤にならない）"
print -rn -- "drop-wt"$'\0'"$T/self-linked" > "$T/fake-git.next"
rc_sl_miss=0
TMPDIR="$red_tmp" PATH="$T/fake-git-bin:$PATH" zsh -f "$T/self-linked/selftest.sh" --profile claude-only --test tests/test-zz-trigger-fake-git.sh > "$T/self-missing.out" 2>&1 || rc_sl_miss=$?
rm -f -- "$T/fake-git.ctl"
OUT="$(< "$T/self-missing.out")"
(( rc_sl_miss == 1 )) && [[ "$OUT" == *"キットのリポが変わった（worktrees）"* \
  && "$OUT" == *"この作業ツリーが一覧から消えたか"* \
  && "$OUT" != *"テストの後に読めなくなった"* && "$OUT" != *"git の管理外"* ]] \
  || { print -r -- "$OUT" >&2; fail "Git 読取成功のまま一覧からこの作業ツリーだけが欠けた場面で worktrees 単独の消失赤にならない（rc=${rc_sl_miss}）"; }
# 対照: 消失判定（self_count == 0 → self:missing）を外した写しでは、同じ入力で緑になって見逃すこと
miss_from='    if self_count == 0:'$'\n''        print("self:missing")'
miss_to='    if False:'$'\n''        print("self:missing")'
sl_src="$(< "$T/self-linked/selftest.sh")"
print -r -- "${sl_src/"$miss_from"/$miss_to}" > "$T/self-linked/selftest-no-self-miss.sh"
[[ "$sl_src" == *"$miss_from"* && "$(< "$T/self-linked/selftest-no-self-miss.sh")" != *"$miss_from"* ]] \
  && zsh -fn "$T/self-linked/selftest-no-self-miss.sh" \
  || fail "この作業ツリーの消失判定を外した写しを正しく作れていない"
rc_sl_nomiss=0
PATH="$T/fake-git-bin:$PATH" zsh -f "$T/self-linked/selftest-no-self-miss.sh" --profile claude-only --test tests/test-zz-trigger-fake-git.sh > "$T/self-nomiss.out" 2>&1 || rc_sl_nomiss=$?
rm -f -- "$T/fake-git.ctl" "$T/fake-git.next" "$T/self-linked/selftest-no-self-miss.sh"
OUT="$(< "$T/self-nomiss.out")"
(( rc_sl_nomiss == 0 )) && [[ "$OUT" == *"キットのリポ: 変化なし"* ]] \
  || { print -r -- "$OUT" >&2; fail "消失判定を外した写しでも赤になり、消失判定そのものを検査できていない（rc=${rc_sl_nomiss}）"; }
pass "Git 読取成功のまま一覧からこの作業ツリーだけが欠けたら worktrees で赤になり、消失判定を外した写しでは赤にならない"

# 管理フォルダごと消されて Git 自体が読めなくなった別ケースも赤になる
rc_sl=0
TMPDIR="$red_tmp" zsh -f "$T/self-linked/selftest.sh" --profile claude-only --test tests/test-zz-drop-self-wt.sh > "$T/self-linked.out" 2>&1 || rc_sl=$?
OUT="$(< "$T/self-linked.out")"
(( rc_sl == 1 )) && [[ "$OUT" == *"キットのリポが変わった"*"worktrees"* ]] \
  || { print -r -- "$OUT" >&2; fail "この作業ツリーの管理フォルダが消えたのに赤にならない（rc=${rc_sl}）"; }
rm -rf -- "$T/self-linked" "$T/fake-git-bin"
git -C "$copy" worktree prune
git -C "$copy" branch -q -D feat/self-linked
pass "この作業ツリーの管理フォルダが消えても赤になる"

git -C "$copy" worktree remove --force "$T/owt-added"
git -C "$copy" branch -q -D feat/owt-added
cp -p "$T/cfg-with-origin.bak" "$copy/.git/config"
git -C "$copy" remote remove origin
rm -rf -- "$T/remote.git" "$T/cfg-with-origin.bak" "$T/cfg-before-bad.bak" "$sync_dir"

# テストへ渡す環境で git の通信を file だけにする（呼び出し元に値が無くても、テストが自分で置き直さなくても）
fake test-zz-proto.sh '[[ "${GIT_ALLOW_PROTOCOL:-}" == file ]]'
rc=0; env -u GIT_ALLOW_PROTOCOL zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-proto.sh > "$T/proto.out" 2>&1 || rc=$?
(( rc == 0 )) || { cat "$T/proto.out" >&2; fail "テストへ GIT_ALLOW_PROTOCOL=file が渡らない"; }
pass "テストへ渡す環境で git の通信を file だけにする"

# TMPDIR がキットの中にあると、作業フォルダがキットの中にできるので使い方の誤り（exit 2）にする
mkdir -p "$copy/tmp-in-kit"
rc=0; TMPDIR="$copy/tmp-in-kit" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-clean.sh > "$T/tmpin.out" 2>&1 || rc=$?
(( rc == 2 )) && grep -q 'TMPDIR がキットの中にある' "$T/tmpin.out" && [[ -z "$(ls -A "$copy/tmp-in-kit")" ]] \
  || { cat "$T/tmpin.out" >&2; fail "TMPDIR がキットの中にあっても止まらない（rc=$rc）"; }
rmdir "$copy/tmp-in-kit"
pass "TMPDIR がキットの中にあれば何も作らずに exit 2"

# テストから見える gh は selftest の偽物で（未ログインの終了コード 4）、GitHub の認証関連の環境変数は外れている
fake test-zz-gh.sh 'rc=0; gh auth status >/dev/null 2>&1 || rc=$?; [[ $rc == 4 && -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}${GH_HOST:-}" ]]'
rc=0; GH_TOKEN=dummy GITHUB_TOKEN=dummy GH_HOST=github.example.com zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-gh.sh > "$T/gh.out" 2>&1 || rc=$?
(( rc == 0 )) || { cat "$T/gh.out" >&2; fail "テストに本物の gh か GitHub の認証の環境変数が届いた"; }
pass "テストには偽の gh だけが見え、GitHub の認証関連の環境変数は届かない"

# レビュー・QA のランチャの中から selftest を回したとき（GIT_ALLOW_PROTOCOL=lanes-no-transport が残る）でも、
# 隔離したテストの中では一時リポ間の file の push が通り、https は許されないまま
fake test-zz-file-push.sh 'source "$KIT/lanes/tests/_git-isolate.sh"; lanes_test_git_isolate
[[ "$GIT_ALLOW_PROTOCOL" == file ]] || { print -u2 -- "GIT_ALLOW_PROTOCOL が file でない"; exit 1; }
d="$(mktemp -d "${TMPDIR%/}/fp.XXXXXX")"
git init -q --bare "$d/r.git"; git init -q -b main "$d/w"; lanes_test_assert_repo "$d/w"
git -C "$d/w" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm "test: 初期化"
git -C "$d/w" push -q "$d/r.git" HEAD:refs/heads/x
git clone -q "$d/r.git" "$d/c"
if git -C "$d/w" push -q https://example.com/owner/repo.git HEAD:refs/heads/x 2>"$d/err"; then exit 1; fi
grep -q "not allowed" "$d/err"'
rc=0; GIT_ALLOW_PROTOCOL=lanes-no-transport zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-file-push.sh > "$T/fp.out" 2>&1 || rc=$?
(( rc == 0 )) || { cat "$T/fp.out" >&2; fail "GIT_ALLOW_PROTOCOL=lanes-no-transport が残ると、隔離したテストで一時リポ間の push が通らない"; }
pass "通信の禁止が残った呼び出し元からでも、隔離したテストでは file の push だけが通る（https は拒否のまま）"

# 一部だけ確かめた緑は「緑(一部)」と出し、理由を表の下に並べる
fake test-zz-partial.sh 'print -r -- "LANES_PARTIAL: 試しの理由"; exit 0'
run_guard 0 test-zz-partial.sh
[[ "$OUT" == *"| tests/test-zz-partial.sh | 緑(一部) |"* && "$OUT" == *"緑(一部) の内訳:"*"試しの理由"* && "$OUT" == *"うち一部 1"* ]] \
  || { print -r -- "$OUT" >&2; fail "一部だけの緑を表で区別しない"; }
run_guard 0 test-zz-clean.sh
[[ "$OUT" == *"| tests/test-zz-clean.sh | 緑 |"* && "$OUT" != *"緑(一部) の内訳"* ]] || fail "普通の緑まで「一部」と出した"
pass "一部だけ確かめた緑は表で「緑(一部)」と出し、理由を並べる"

# 構成に左右されないテストは最初の構成で 1 回だけ回して流用し、「# selftest: 構成ごと」の印のあるテストだけ構成ごとに回す
fake test-zz-each.sh $'# selftest: 構成ごと\nprint -r -- "$LANES_TOOLS" >> '"${(q)T}"'/each.log'
fake test-zz-once.sh 'print -r -- "$LANES_TOOLS" >> '"${(q)T}"'/once.log'
rc=0; zsh -f "$copy/selftest.sh" --profile all --test tests/test-zz-each.sh --test tests/test-zz-once.sh > "$T/reuse.out" 2>&1 || rc=$?
OUT="$(< "$T/reuse.out")"
(( rc == 0 )) && [[ "$(wc -l < "$T/each.log" | tr -d ' ')" == 4 && "$(wc -l < "$T/once.log" | tr -d ' ')" == 1 ]] \
  && [[ "$OUT" == *"| tests/test-zz-once.sh | 緑 | ＝緑 | ＝緑 | ＝緑 |"* && "$OUT" == *"| tests/test-zz-each.sh | 緑 | 緑 | 緑 | 緑 |"* && "$OUT" == *"流用 3"* ]] \
  || { print -r -- "$OUT" >&2; fail "構成に左右されないテストの流用・構成ごとのテストの繰り返しが違う（$rc）"; }
rc=0; zsh -f "$copy/selftest.sh" --profile all --every-profile --test tests/test-zz-once.sh > "$T/every.out" 2>&1 || rc=$?
(( rc == 0 )) && [[ "$(wc -l < "$T/once.log" | tr -d ' ')" == 5 ]] && grep -q '流用 0' "$T/every.out" \
  || { cat "$T/every.out" >&2; fail "--every-profile で全部のテストを構成ごとに回さない（$rc）"; }
pass "構成に左右されないテストは 1 回だけ回して流用し、印のあるテストと --every-profile では構成ごとに回す"
# CLI まわりの利用者の環境変数（前置きの省略・Gemini の待ち時間・chk-run のキャッシュの場所など）はテストに持ち込まない
fake test-zz-drop.sh '[[ -z "${CHK_CACHE:-}${CLAUDE_NO_PREAMBLE:-}${GEMINI_NO_PREAMBLE:-}${GEMINI_IDLE_GRACE:-}${CODEX_HOME_X:-}" && "$CLAUDE_BIN" == */stubs/claude ]]'
rc=0; CHK_CACHE=/nonexistent CLAUDE_NO_PREAMBLE=1 GEMINI_NO_PREAMBLE=1 GEMINI_IDLE_GRACE=1 CODEX_HOME_X=1 CLAUDE_BIN=/nonexistent \
  zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-drop.sh > "$T/drop.out" 2>&1 || rc=$?
(( rc == 0 )) || { cat "$T/drop.out" >&2; fail "CHK_* / CLAUDE_* / GEMINI_* / CODEX_* の環境変数がテストへ届いた（$rc）"; }
pass "CHK_* / CLAUDE_* / CODEX_* / GEMINI_* の利用者の環境変数はテストに持ち込まない"

# 禁止語ファイルは渡したときだけ（絶対パスで）テストに届く。ほかの LANES_* は届かない
print -r -- 'not-a-real-word' > "$T/deny.txt"
fake test-zz-deny.sh '[[ "$LANES_PRIVATE_DENYLIST" == /* && -f "$LANES_PRIVATE_DENYLIST" && -z "${LANES_OTHER_X:-}" ]]'
fake test-zz-nodeny.sh '[[ -z "${LANES_PRIVATE_DENYLIST:-}" ]]'
rc=0; ( cd "$T" && LANES_PRIVATE_DENYLIST=deny.txt LANES_OTHER_X=1 zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-deny.sh ) > "$T/deny.out" 2>&1 || rc=$?
(( rc == 0 )) && grep -q '禁止語ファイル: あり' "$T/deny.out" || { cat "$T/deny.out" >&2; fail "禁止語ファイルがテストへ届かない"; }
rc=0; zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-nodeny.sh > "$T/nodeny.out" 2>&1 || rc=$?
(( rc == 0 )) && grep -q '禁止語ファイル: なし' "$T/nodeny.out" || { cat "$T/nodeny.out" >&2; fail "禁止語ファイル無しの扱いが違う"; }
rc=0; LANES_PRIVATE_DENYLIST="$T/no-such-deny.txt" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-clean.sh > "$T/baddeny.out" 2>&1 || rc=$?
(( rc == 2 )) || fail "無い禁止語ファイルを渡しても使い方の誤り（exit 2）にならない（$rc）"
pass "禁止語ファイルは渡したときだけ絶対パスでテストに届き、無いファイルは使い方の誤りになる"
# ソケットの逃がし先は、渡せばそのまま、渡さなければ selftest の一時領域の中の浅い既存フォルダ（$work 直下）がテストへ届く。
# 「一時領域の中」は、selftest.sh に渡した一時領域（TMPDIR）の直下の st.XXXXXX かで比べる（/tmp などの接頭辞では決めない。
# 呼び出し元が TMPDIR=/tmp/<専用フォルダ> を渡したときは、正しい置き場所も /tmp/ で始まる）
mkdir -p "$T/sock" "$T/sockdef-tmp"
fake test-zz-sock.sh '[[ "$LANES_TEST_SOCKET_ROOT" == '"${(q)T}"'/sock ]]'
fake test-zz-sock-default.sh 'allowed='"${(q)T}"'/sockdef-tmp; [[ -d "$LANES_TEST_SOCKET_ROOT" && "$LANES_TEST_SOCKET_ROOT" == "${TMPDIR%/1/t/}" && "$LANES_TEST_SOCKET_ROOT" == "$allowed"/st.* && "${LANES_TEST_SOCKET_ROOT#"$allowed"/st.}" != */* ]]'
rc=0; LANES_TEST_SOCKET_ROOT="$T/sock" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-sock.sh > "$T/sock.out" 2>&1 || rc=$?
(( rc == 0 )) || { cat "$T/sock.out" >&2; fail "渡した LANES_TEST_SOCKET_ROOT がテストへ届かない（$rc）"; }
rc=0; TMPDIR="$T/sockdef-tmp" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-sock-default.sh > "$T/sockdef.out" 2>&1 || rc=$?
(( rc == 0 )) || { cat "$T/sockdef.out" >&2; fail "渡さないとき selftest の一時領域の浅い場所がテストへ届かない（$rc）"; }
rc=0; LANES_TEST_SOCKET_ROOT="$T/no-such-sock" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-clean.sh > "$T/badsock.out" 2>&1 || rc=$?
(( rc == 2 )) || { cat "$T/badsock.out" >&2; fail "無い LANES_TEST_SOCKET_ROOT で exit 2 にならない（$rc）"; }
mkdir -p "$copy/sock-in-kit"
rc=0; LANES_TEST_SOCKET_ROOT="$copy/sock-in-kit" zsh -f "$copy/selftest.sh" --profile claude-only --test tests/test-zz-clean.sh > "$T/kitsock.out" 2>&1 || rc=$?
rmdir "$copy/sock-in-kit"
(( rc == 2 )) && grep -q 'LANES_TEST_SOCKET_ROOT がキットの中にある' "$T/kitsock.out" || { cat "$T/kitsock.out" >&2; fail "キットの中の LANES_TEST_SOCKET_ROOT で exit 2 にならない（$rc）"; }
pass "ソケットの逃がし先は渡せばそのまま・渡さなければ一時領域の浅い場所が届き、無い・キットの中なら exit 2"
# 固有名の検査そのもの: 禁止語ファイルを渡すと汎用のパターンで拾えない語も拾い、渡さないとその旨を出す（子の zsh の TMPPREFIX も $T の下）
[[ "$(zsh -fc 'print -r -- "$TMPPREFIX"')" == "$T/zsh" ]] || fail "子の zsh に TMPPREFIX が届いていない"
mkdir -p "$T/np"; print -r -- 'このキットは acme-widgets 向け' > "$T/np/a.md"
print -r -- $'# 注記の行\nacme-widgets' > "$T/deny2.txt"
rc=0; out="$(zsh -f "$KIT/tests/test-no-private.sh" "$T/np" 2>&1)" || rc=$?
(( rc == 0 )) && [[ "$out" == *"汎用のパターンだけ"* ]] || fail "禁止語ファイル無しで汎用のパターンだけと出さない（$rc）"
rc=0; out="$(LANES_PRIVATE_DENYLIST="$T/deny2.txt" zsh -f "$KIT/tests/test-no-private.sh" "$T/np" 2>&1)" || rc=$?
(( rc == 1 )) && [[ "$out" == *"a.md:1: [禁止語]"* && "$out" != *"acme-widgets"* ]] || { print -r -- "$out" >&2; fail "禁止語ファイルの語を拾わない・語をそのまま出した（$rc）"; }
pass "固有名の検査は禁止語ファイルの語も拾い（語そのものは出さない）、無いときはその旨を出す"

# ---- キットのリポを git が読めないとき（所有者の違う作業ツリーなど）は、比べずに「変化なし」と言わず、テストを始めずに exit 2 ----
# selftest.sh 自身の git の共通設定は、作り物の HOME で決める（XDG_CONFIG_HOME は外す。直接実行でも利用者の ~/.gitconfig の safe.directory に
# 左右されない）。所有者違いは git 自身のテスト用の値 GIT_TEST_ASSUME_DIFFERENT_OWNER=1 で模擬する（本物の持ち主・設定は変えない。テストへは届かない）
fake test-zz-ran.sh 'print -r -- ran >> '"${(q)T}"'/ran.log'
mkdir -p "$T/fh" "$T/fh-safe"
git config --file "$T/fh-safe/.gitconfig" safe.directory '*'
st_home() {   # <HOME> <selftest.sh> <テスト> [環境変数...]: 作り物の HOME で selftest.sh を 1 本だけ回す。出力は OUT、終了コードは ST_RC
  local h="$1" st="$2" t="$3"; shift 3
  rm -f -- "$T/ran.log"; ST_RC=0
  /usr/bin/env -u XDG_CONFIG_HOME HOME="$h" "$@" zsh -f "$st" --profile claude-only --test "$t" > "$T/unread.out" 2>&1 || ST_RC=$?
  OUT="$(< "$T/unread.out")"
}
expect_unreadable() {   # <selftest.sh> <説明> [環境変数...]: exit 2・理由と直し方あり・「変化なし」無し・偽テストは動かない
  local st="$1" what="$2"; shift 2
  st_home "$T/fh" "$st" tests/test-zz-ran.sh "$@"
  (( ST_RC == 2 )) && [[ "$OUT" == *"キットのリポを git が読めない"*"直し方:"* && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "$what で、git が読めないキットのリポを比べずに進んだ（rc=$ST_RC）"; }
  pass "$what: キットのリポを git が読めないので、テストを始めずに理由と直し方を出して exit 2"
}
# 外側のリポの下のフォルダに置いたキット（キットに .git は無い）は、外側のリポが読めれば、それを比べて進む（止めない対照）
outer="$T/outer"
git init -q -b main "$outer"; lanes_test_assert_repo "$outer"
mkdir -p "$outer/vendor"   # rsync は行き先の最後のフォルダしか作らないことがある
rsync -a --exclude .git "$copy/" "$outer/vendor/kit/"
st_home "$T/fh" "$outer/vendor/kit/selftest.sh" tests/test-zz-ran.sh
(( ST_RC == 0 )) && [[ "$OUT" == *"キットのリポ: 変化なし"* && -e "$T/ran.log" ]] \
  || { print -r -- "$OUT" >&2; fail "読める外側のリポの下に置いたキットで、selftest.sh が進まない（rc=$ST_RC）"; }
pass "読める外側のリポの下に置いたキットは、外側のリポを比べて進む"
# キットの .git が読めない（ここでは空のフォルダ。git はそれを飛ばして外側のリポを見る）→ git が見ているのはキットのリポではないので止める
rsync -a --exclude .git "$copy/" "$outer/vendor/kit2/"; mkdir "$outer/vendor/kit2/.git"
expect_unreadable "$outer/vendor/kit2/selftest.sh" "キットの .git を git が読めず、外側の別のリポを見ている"
if /usr/bin/env -u XDG_CONFIG_HOME -u GIT_CONFIG_GLOBAL HOME="$T/fh" GIT_TEST_ASSUME_DIFFERENT_OWNER=1 git -C "$copy" rev-parse --show-toplevel >/dev/null 2>&1; then
  partial_reasons+=("この git は GIT_TEST_ASSUME_DIFFERENT_OWNER を見ない（所有者の確かめの無い古い git など）ため、所有者の違う作業ツリーの模擬を省略")
else
  expect_unreadable "$copy/selftest.sh" "所有者の違う作業ツリー" GIT_TEST_ASSUME_DIFFERENT_OWNER=1
  git -C "$copy" worktree add -q --detach "$T/kitwt"
  expect_unreadable "$T/kitwt/selftest.sh" "所有者の違う worktree（.git がファイル）" GIT_TEST_ASSUME_DIFFERENT_OWNER=1
  git -C "$copy" worktree remove --force "$T/kitwt"
  expect_unreadable "$outer/vendor/kit/selftest.sh" "所有者の違う外側のリポの下に置いたキット" GIT_TEST_ASSUME_DIFFERENT_OWNER=1
  # 止まらない対照: 所有者が違っても git の共通設定の safe.directory で許せば進み、本当に比べる（何もしない偽テストは変化なし・キットに書く偽テストは赤）
  st_home "$T/fh-safe" "$copy/selftest.sh" tests/test-zz-ran.sh GIT_TEST_ASSUME_DIFFERENT_OWNER=1
  (( ST_RC == 0 )) && [[ "$OUT" == *"キットのリポ: 変化なし"* && -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "共通設定の safe.directory で許した所有者違いの作業ツリーで、selftest.sh が進まない（rc=$ST_RC）"; }
  rm -f -- "$copy/leak.txt"
  st_home "$T/fh-safe" "$copy/selftest.sh" tests/test-zz-leak-dirty.sh GIT_TEST_ASSUME_DIFFERENT_OWNER=1 TMPDIR="$red_tmp"
  rm -f -- "$copy/leak.txt"
  (( ST_RC == 1 )) && [[ "$OUT" == *"キットのリポが変わった"*"status"* ]] \
    || { print -r -- "$OUT" >&2; fail "共通設定の safe.directory で許した所有者違いの作業ツリーで、キットに書く偽テストを赤にしない（rc=$ST_RC）"; }
  pass "所有者が違っても git の共通設定の safe.directory で許せば進み、前後を本当に比べる（書き換える偽テストは赤）"
fi
# キットの .git が、無い場所を指すファイル（本体を動かした worktree など）: git の答えが 1 行だけでも、途中で切らずに全部出す。
# git の文言は版で違う（「not a git repository」「gitfile does not point to a valid repository」など）ので決め打ちしない。
# selftest.sh と同じ条件（st_home と同じ作り物の HOME・XDG_CONFIG_HOME なし。selftest.sh が外す GIT_CEILING_DIRECTORIES も外す。
# PATH・GIT_CONFIG_NOSYSTEM=1・ロケールはそのまま引き継ぐ）で同じ git を同じ形で呼び、答えの最初の空でない行（kit_answer が最初に出す行）を期待値にする
kit3="$outer/vendor/kit3"
rsync -a --exclude .git "$copy/" "$kit3/"
print -r -- "gitdir: $T/no-such-gitdir" > "$kit3/.git"
kit3_why="$(/usr/bin/env -u XDG_CONFIG_HOME -u GIT_CEILING_DIRECTORIES -u GIT_CONFIG_GLOBAL HOME="$T/fh" git -C "${kit3:A}" rev-parse --show-toplevel 2>&1 >/dev/null)" || true
kit3_lines=("${(@f)kit3_why}")
kit3_nonempty=("${(@)kit3_lines:#}")
kit3_want="${kit3_nonempty[1]-}"
[[ -n "$kit3_want" ]] || fail "キットの .git が無い場所を指す場面で git の答えが空で、selftest.sh の出力と比べる期待値を作れない"
expect_unreadable "$kit3/selftest.sh" "キットの .git が無い場所を指している"
[[ "$OUT" == *"git の答え: $kit3_want"* ]] \
  || { print -r -- "$OUT" >&2; fail "git の 1 行だけの答えを途中で切った（行を配列にせずに切り出すと、文字の切り出しになる。期待した行: $kit3_want）"; }
pass "git の 1 行だけの答えも、途中で切らずに出す（期待値は同じ git の答え）"
# 対照: kit_answer を直す前の形（行を配列に入れずに切り出す）に戻した写しでは、上の確かめが成り立たない（1 行だけの答えが文字で切れる）。
# 直す前の形は生の行（空の行も数える）で切り出すので、この git の答えが 2 行以上だと 1 行目は切れず、この場面を作れない（そのときは省く）
if (( ${#kit3_lines} != 1 )); then
  partial_reasons+=("この git は .git が無い場所を指す場面で ${#kit3_lines} 行答えるので、1 行だけの答えを切る形との見分け（対照）を省略")
else
  cut_from='  lines=("${(@f)2}")'$'\n''  for kl in "${(@)lines[1,$3]}"; do'
  cut_to='  for kl in "${(@)${(@f)2}[1,$3]}"; do'
  st_src="$(< "$kit3/selftest.sh")"
  print -r -- "${st_src/"$cut_from"/$cut_to}" > "$kit3/selftest-cut.sh"
  [[ "$st_src" == *"$cut_from"* && "$(< "$kit3/selftest-cut.sh")" != *"$cut_from"* ]] && zsh -fn "$kit3/selftest-cut.sh" \
    || fail "kit_answer を直す前の形に戻した写しを正しく作れていない（用意が誤り。selftest.sh の kit_answer の形が変わった）"
  st_home "$T/fh" "$kit3/selftest-cut.sh" tests/test-zz-ran.sh
  (( ST_RC == 2 )) && [[ "$OUT" == *"git の答え: "* && "$OUT" != *"git の答え: $kit3_want"* ]] \
    || { print -r -- "$OUT" >&2; fail "kit_answer を直す前の形に戻した写しで、git の答えの確かめが赤にならない（rc=$ST_RC）"; }
  pass "kit_answer を直す前の形（行を配列に入れずに切り出す）に戻した写しでは、git の答えが途中で切れて確かめが赤になる"
fi
rm -rf -- "$outer"

# ---- 比べていないのに「変化なし」と言わない残りの場面（Issue #51） ----
# <フォルダ> から / まで上へたどって .git（フォルダ・ファイル・リンク）があるか（selftest.sh と同じたどり方）
git_above() {
  local d="${1:A}"
  while :; do
    [[ -e "$d/.git" || -L "$d/.git" ]] && return 0
    [[ "$d" == / ]] && return 1
    d="${d:h}"
  done
}
# .git がどこにも無いキット（git の管理外）: 止めずに回すが、最後の行は「変化なし」ではなく、前後を比べていないことが分かる言い方にする。
# 上のフォルダに .git がある端末（一時領域がリポの中にあるなど）では、その .git のリポを比べる場面になって作れないので省く
mkdir -p "$T/nogit"
rsync -a --exclude .git "$copy/" "$T/nogit/kit/"
if git_above "$T/nogit/kit"; then
  partial_reasons+=("一時領域の上のフォルダに .git があり、git の管理外のキットを作れないため、その場面の確かめを省略")
else
  st_home "$T/fh" "$T/nogit/kit/selftest.sh" tests/test-zz-ran.sh
  (( ST_RC == 0 )) && [[ "$OUT" == *"キットのリポ: git の管理外"*"比べていない"* && "$OUT" != *"変化なし"* && -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "git の管理外のキットで、比べていないのに「変化なし」と出したか、止まった（rc=$ST_RC）"; }
  pass "git の管理外のキットは止めずに回し、最後の行は「変化なし」ではなく、前後を比べていないと出す"
fi
rm -rf -- "$T/nogit"
# リポ全体は読めるが一部だけを読めない: テストを始める前なら、理由と直し方を出して exit 2（偽テストは動かない）。
# テストの後に読めなくなったら赤（「読めなくなった」と出す）。読めなくするのは chmod 000 なので、それでも読める（root など）ときは省く
fake test-zz-lose-index.sh 'chmod 000 "$KIT/.git/index"'
unread="$copy/zz-unreadable.txt"
print -r -- x > "$unread"; chmod 000 "$unread"
if [[ -r "$unread" ]]; then
  partial_reasons+=("読み取りの権限を外しても読める（root など）ため、キットのリポの一部を読めない場面の確かめを省略")
else
  # 読めない未追跡のファイル: git status は中身を読まないので通り、中身の指紋（content）だけが読めない
  st_home "$T/fh" "$copy/selftest.sh" tests/test-zz-ran.sh
  chmod 600 "$unread"
  (( ST_RC == 2 )) && [[ "$OUT" == *"キットのリポの一部を読めない（content）"*"content の答え: Permission denied"*"直し方:"* \
    && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "キットの中に読めないファイルがあるのに、中身を比べずに進んだ（rc=$ST_RC）"; }
  pass "キットの中に読めないファイルがあると、中身を比べられないので、テストを始めずに理由と直し方を出して exit 2"
  # 読めない索引: status・content・index が読めない
  chmod 000 "$copy/.git/index"
  st_home "$T/fh" "$copy/selftest.sh" tests/test-zz-ran.sh
  chmod 644 "$copy/.git/index"
  (( ST_RC == 2 )) && [[ "$OUT" == *"キットのリポの一部を読めない（status・content・index）"*"index の答え: fatal: "*"直し方:"* \
    && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "索引を読めないのに、理由を出して exit 2 で止まらない（rc=$ST_RC）"; }
  pass "索引を読めないと、テストを始めずに読めない種類と理由を出して exit 2"
  # テストの後に読めなくなった索引: 比べられないので赤
  run_guard 1 test-zz-lose-index.sh
  chmod 644 "$copy/.git/index"
  [[ "$OUT" == *"キットのリポが変わった"*"index: テストの後に読めなくなった"* ]] \
    || { print -r -- "$OUT" >&2; fail "テストの後に索引を読めなくなったのを、読めなくなったと赤にしない"; }
  pass "テストの後にリポの一部を読めなくなったら、読めなくなったと出して赤"
  # 読めない hooks/ のフォルダ: git はどこも失敗しない（中身を並べられないだけ）ので、hooks の種類だけが見つける
  mkdir -p "$copy/.git/hooks"
  hooks_mode="$(stat -f '%Lp' "$copy/.git/hooks")"
  chmod 000 "$copy/.git/hooks"
  st_home "$T/fh" "$copy/selftest.sh" tests/test-zz-ran.sh
  chmod "$hooks_mode" "$copy/.git/hooks"
  (( ST_RC == 2 )) && [[ "$OUT" == *"キットのリポの一部を読めない（hooks）"*"hooks の答え: 読めないフォルダ: hooks"*"直し方:"* \
    && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "hooks のフォルダを読めないのに、中身を比べずに進んだ（rc=$ST_RC）"; }
  pass "hooks のフォルダを読めないと、中身を比べられないので、テストを始めずに理由を出して exit 2"
  # 読めない共通の info/ のフォルダ（中身が空や info/refs だけでもフォルダの読み取り検査は残す）
  mv "$copy/.git/info" "$T/info-perm.bak"
  mkdir -p "$copy/.git/info"
  chmod 000 "$copy/.git/info"
  st_home "$T/fh" "$copy/selftest.sh" tests/test-zz-ran.sh
  chmod 700 "$copy/.git/info"
  rm -rf -- "$copy/.git/info"
  mv "$T/info-perm.bak" "$copy/.git/info"
  (( ST_RC == 2 )) && [[ "$OUT" == *"キットのリポの一部を読めない（hooks）"*"hooks の答え: 読めないフォルダ: info"*"直し方:"* \
    && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "共通の info のフォルダを読めないのに、読み取りを確かめずに進んだ（rc=${ST_RC}）"; }
  pass "共通の info のフォルダを読めないと、中身を比べられないので、テストを始めずに理由を出して exit 2"
  # 読めない packed-refs（ref をまとめたファイル）: ref の一覧が失敗する（ref の値は変えない）
  git -C "$copy" pack-refs --all
  chmod 000 "$copy/.git/packed-refs"
  st_home "$T/fh" "$copy/selftest.sh" tests/test-zz-ran.sh
  chmod 644 "$copy/.git/packed-refs"
  (( ST_RC == 2 )) && [[ "$OUT" == *"キットのリポの一部を読めない（refs"*"refs の答え: fatal: "*"直し方:"* \
    && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
    || { print -r -- "$OUT" >&2; fail "packed-refs を読めないのに、理由を出して exit 2 で止まらない（rc=$ST_RC）"; }
  pass "ref をまとめたファイル（packed-refs）を読めないと、テストを始めずに読めない種類と理由を出して exit 2"
fi
rm -f -- "$unread"

# 追跡していたフォルダを同じ名前のファイルに置き換えた作業ツリー: git から見ればふつうの未保存の変更なので、
# NotADirectoryError で「一部を読めない」と止めず、変わらなければ「変化なし」、そのファイルの中身が変われば content で赤
head_dirfile="$(git -C "$copy" rev-parse HEAD)"
fake test-zz-overwrite-dirfile.sh 'print -r -- after > "$KIT/zz-dir"'
mkdir -p "$copy/zz-dir"; print -r -- tracked > "$copy/zz-dir/a.txt"
git -C "$copy" add zz-dir/a.txt
git -C "$copy" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm "test: 追跡フォルダ zz-dir"
rm -rf -- "$copy/zz-dir"; print -r -- before > "$copy/zz-dir"
run_guard 0 test-zz-clean.sh
[[ "$OUT" == *"キットのリポ: 変化なし"* && "$OUT" != *"一部を読めない"* ]] \
  || { print -r -- "$OUT" >&2; fail "フォルダを同じ名前のファイルに置き換えた作業ツリーで「変化なし」にならない"; }
expect_red test-zz-overwrite-dirfile.sh content "フォルダを置き換えたファイルの中身の上書き"
rm -f -- "$copy/zz-dir"
git -C "$copy" reset -q --hard "$head_dirfile"
pass "追跡フォルダを同じ名前のファイルに置き換えた作業ツリーでは誤って止まらず、変化なし・中身の変更を正しく判定する"

# python3 が無い PATH: 「一部を読めない」や権限の直し方ではなく、「python3 が無い（キットの前提）」と出してテストを始めずに exit 2
mkdir -p "$T/nopy-bin"
for cmd_name in zsh sh git mktemp shasum cut sed sort stat readlink rm head tail grep tr wc ls chmod mkdir rmdir cp env; do
  cmd_path="$(command -v "$cmd_name" || true)"
  [[ -n "$cmd_path" ]] && ln -s "$cmd_path" "$T/nopy-bin/$cmd_name"
done
! ( PATH="$T/nopy-bin"; command -v python3 ) >/dev/null 2>&1 || fail "テスト用の PATH に python3 が残っている"
st_home "$T/fh" "$copy/selftest.sh" tests/test-zz-ran.sh PATH="$T/nopy-bin"
(( ST_RC == 2 )) && [[ "$OUT" == *"python3 が無い（キットの前提）"* \
  && "$OUT" != *"一部を読めない"* && "$OUT" != *"持ち主と権限"* && "$OUT" != *"変化なし"* && ! -e "$T/ran.log" ]] \
  || { print -r -- "$OUT" >&2; fail "python3 が無い PATH で、前提不足の見出しで exit 2 にならない（rc=$ST_RC）"; }
rm -rf -- "$T/nopy-bin"
pass "python3 が無い PATH では、権限の直し方ではなく「python3 が無い（キットの前提）」と出してテストを始めずに exit 2"

# selftest.sh の kit_common_config_fp と lanes/_common.sh の LANES_GIT_COMMON_CONFIG_PY が同じ判定をすること（片方だけ変えたら赤）
awk '/^kit_common_config_fp\(\) \{/{p=1} p{print} p && /^\}$/{exit}' "$KIT/selftest.sh" > "$T/selftest-cfg-fn.zsh"
grep -q '^kit_common_config_fp() {' "$T/selftest-cfg-fn.zsh" && zsh -fn "$T/selftest-cfg-fn.zsh" \
  || fail "selftest.sh から kit_common_config_fp を取り出せない"
check_cfg_parity() {   # <kit_common_config_fp の定義ファイル>: 全件一致なら 0、正常終了のうえ不一致なら DIFF:<一覧> を出して 1、例外・不正出力は 2
  local fn_file="$1"
  (
    set -euo pipefail
    typeset +x LANES_STRIP_ENV_SKIP=1
    export HOME="$T/fh" XDG_CONFIG_HOME="$T/fh/.config" LANES_CONF="$T/fh/no-such.conf" LANES_DIR="$KIT/lanes"
    source "$KIT/lanes/_common.sh" || exit 2
    source "$fn_file" || exit 2
    python3 -I - "$T/cfg-parity" "$LANES_GIT_COMMON_CONFIG_PY" <<'PY_CFG_CASES' || exit 2
import hashlib, os, sys
out_dir, common_py = sys.argv[1], sys.argv[2]
os.makedirs(out_dir, exist_ok=True)
ns = {}
exec(common_py, ns)
filt = ns["common_config_filtered_bytes"]
base = (
    b"[core]\n\trepositoryformatversion = 0\n"
    b"[remote \"origin\"]\n\turl = https://example.com/team/repo.git\n"
    b"[remote \"upstream\"]\n\turl = https://example.com/up/repo.git\n"
)
cases = [
    ("base", "base", base),
    ("ok-simple", "harmless", base + b"[branch \"feat/simple\"]\n\tremote = origin\n\tmerge = refs/heads/main\n"),
    ("ok-case-quote-val", "harmless", base + b"[BRANCH \"feat/case\"]\n  MERGE = \"refs/heads/develop\" \n\tRemote = upstream\n"),
    ("ok-quoted-name", "harmless", base + b"[branch \"feat/\\\"quoted\\\"-and-\\\\-slash\"]\n\tremote = origin\n\tmerge = refs/heads/feat/\\\"quoted\\\"\n"),
    ("ok-crlf", "harmless", base + b"[branch \"feat/crlf\"]\r\n\tremote = origin\r\n\tmerge = refs/heads/main\r\n"),
    ("tail-comment-kept", "kept", base + b"[branch \"feat/tail-cmt\"]\n\tremote = origin\n\tmerge = refs/heads/main\n\t# note\n"),
    ("bad-other-sec", "kept", base + b"[alias]\n\tst = status\n"),
    ("bad-extra-key", "kept", base + b"[branch \"feat/extra\"]\n\tremote = origin\n\tmerge = refs/heads/main\n\trebase = true\n"),
    ("bad-missing-merge", "kept", base + b"[branch \"feat/no-merge\"]\n\tremote = origin\n"),
    ("bad-missing-remote", "kept", base + b"[branch \"feat/no-remote\"]\n\tmerge = refs/heads/main\n"),
    ("bad-empty-sec", "kept", base + b"[branch \"feat/empty\"]\n"),
    ("bad-unknown-remote", "kept", base + b"[branch \"feat/bad-rem\"]\n\tremote = unknown\n\tmerge = refs/heads/main\n"),
    ("bad-url-remote", "kept", base + b"[branch \"feat/url-rem\"]\n\tremote = https://example.com/x.git\n\tmerge = refs/heads/main\n"),
    ("bad-tag-merge", "kept", base + b"[branch \"feat/tag-m\"]\n\tremote = origin\n\tmerge = refs/tags/v1\n"),
    ("bad-empty-head-merge", "kept", base + b"[branch \"feat/empty-m\"]\n\tremote = origin\n\tmerge = refs/heads/\n"),
    ("bad-unsubsec-branch", "kept", base + b"[branch]\n\tsort = -committerdate\n"),
    ("bad-dot-syntax", "kept", base + b"[branch.feat]\n\tremote = origin\n\tmerge = refs/heads/main\n"),
    ("bad-dot-and-quote", "kept", base + b"[branch.feat \"sub\"]\n\tremote = origin\n\tmerge = refs/heads/main\n"),
    ("bad-tab-in-name", "kept", base + b"[branch \"feat/\ttab\"]\n\tremote = origin\n\tmerge = refs/heads/main\n"),
    ("bad-dup-branch", "kept", base + b"[branch \"feat/dup\"]\n\tremote = origin\n\tmerge = refs/heads/main\n[branch \"FEAT/DUP\"]\n\tremote = origin\n\tmerge = refs/heads/develop\n"),
    ("bad-escaped-dup", "kept", base + b"[branch \"feat/dup-esc\"]\n\tremote = origin\n\tmerge = refs/heads/main\n[branch \"feat/\\dup-esc\"]\n\tremote = origin\n\tmerge = refs/heads/develop\n"),
    ("bad-inline-comment", "kept", base + b"[branch \"feat/ic\"]\n\tremote = origin # cmt\n\tmerge = refs/heads/main\n"),
    ("bad-bom", "kept", b"\xef\xbb\xbf" + base + b"[branch \"feat/bom\"]\n\tremote = origin\n\tmerge = refs/heads/main\n"),
    ("bad-broken-hdr", "kept", base + b"[branch \"broken\n\tremote = origin\n\tmerge = refs/heads/main\n"),
    ("bad-bare-cr", "kept", base + b"[branch \"feat/cr\"]\r\tremote = origin\n\tmerge = refs/heads/main\n"),
]
manifest = []
for idx, (name, expect, data) in enumerate(cases):
    p = os.path.join(out_dir, f"c{idx}.cfg")
    with open(p, "wb") as f:
        f.write(data)
    cm_fp = hashlib.sha256(b"R\0" + filt(data)).hexdigest()
    manifest.append(f"{name}\t{expect}\t{cm_fp}\t{p}")
with open(os.path.join(out_dir, "manifest.tsv"), "w", encoding="utf-8") as f:
    f.write("\n".join(manifest) + "\n")
PY_CFG_CASES
    local base_fp="" cname cexp cm_fp cpath st_fp st_rc
    local -a diffs=()
    while IFS=$'\t' read -r cname cexp cm_fp cpath; do
      st_rc=0
      st_fp="$(kit_common_config_fp "$cpath")" || st_rc=$?
      if (( st_rc != 0 )) || [[ ! "$st_fp" =~ '^[0-9a-f]{64}$' ]]; then
        print -u2 -- "判定の例外終了(${cname}): rc=${st_rc}"
        exit 2
      fi
      if [[ "$cexp" == base ]]; then
        base_fp="$cm_fp"
      elif [[ "$cexp" == harmless ]]; then
        [[ "$cm_fp" == "$base_fp" ]] || { print -u2 -- "無害な節が除かれていない(${cname})"; exit 2; }
      else
        [[ "$cm_fp" != "$base_fp" ]] || { print -u2 -- "無害でない節が除かれた(${cname})"; exit 2; }
      fi
      if [[ "$st_fp" != "$cm_fp" ]]; then
        diffs+=("$cname")
      fi
    done < "$T/cfg-parity/manifest.tsv"
    if (( ${#diffs} )); then
      print -r -- "DIFF:${(j:,:)diffs}"
      exit 1
    fi
  )
}
cfg_rc=0; cfg_out="$(check_cfg_parity "$T/selftest-cfg-fn.zsh")" || cfg_rc=$?
(( cfg_rc == 0 )) && [[ -z "$cfg_out" ]] \
  || fail "selftest.sh と lanes/_common.sh の共通 config 判定が一致しない（rc=${cfg_rc} ${cfg_out}）"
# 対照: zsh の引用符処理を通さず環境変数経由の Python で片方の判定だけを変えた写しを作り、
#       両方の判定が例外なく完走したうえで、狙った入力だけで結果が異なり赤（rc=1）になること（例外は rc=2 として区別）
make_cfg_mut() {   # <出力ファイル> <置換元> <置換先>
  MUT_OLD="$2" MUT_NEW="$3" python3 -I - "$T/selftest-cfg-fn.zsh" "$1" <<'PY_CFG_MUT'
import os, sys
src_p, dst_p = sys.argv[1], sys.argv[2]
old, new = os.environ["MUT_OLD"], os.environ["MUT_NEW"]
with open(src_p, "r", encoding="utf-8") as f:
    src = f.read()
if src.count(old) != 1:
    sys.exit(1)
with open(dst_p, "w", encoding="utf-8") as f:
    f.write(src.replace(old, new, 1))
PY_CFG_MUT
  zsh -fn "$1"
}
expect_cfg_mut_diff() {   # <出力ファイル> <置換元> <置換先> <狙った不一致ケース一覧> <説明>
  make_cfg_mut "$1" "$2" "$3" || fail "共通 config 判定の対照用の写し（$5）を作れていない"
  local mrc=0 mout=""
  mout="$(check_cfg_parity "$1")" || mrc=$?
  (( mrc == 1 )) && [[ "$mout" == "DIFF:$4" ]] \
    || fail "共通 config 判定の対照（$5）が期待どおりの判定差にならない（rc=${mrc} out=${mout} want=DIFF:$4）"
}
expect_cfg_mut_diff "$T/selftest-cfg-mut1.zsh" 'not _BLANK_OR_COMMENT_RE.match(r_body)' 'False' 'bad-extra-key' '余分キー許可'
expect_cfg_mut_diff "$T/selftest-cfg-mut2.zsh" '_unescape_subsec(q_raw)' 'q_raw' 'bad-escaped-dup' '引用符エスケープ解釈変更'
make_cfg_mut "$T/selftest-cfg-broken.zsh" '_unescape_subsec(q_raw)' "'q_raw'" || fail "例外確認用の壊れた写しを作れていない"
brk_rc=0; check_cfg_parity "$T/selftest-cfg-broken.zsh" >/dev/null 2>&1 || brk_rc=$?
(( brk_rc == 2 )) || fail "例外で終わる壊れた写しがテストの壊れ（rc=2）にならない（rc=${brk_rc}）"
rm -rf -- "$T/cfg-parity" "$T/selftest-cfg-fn.zsh" "$T/selftest-cfg-mut1.zsh" "$T/selftest-cfg-mut2.zsh" "$T/selftest-cfg-broken.zsh"
pass "共通 config の無害な [branch] 節の判定が selftest.sh と lanes/_common.sh で一致する（片方だけ変えた写しは正常終了のうえ狙った入力だけで不一致）"

# 片付けたあとは、何もしない偽テストがまた緑（見張りが前の状態を引きずらない）
run_guard 0 test-zz-clean.sh
[[ "$OUT" == *"キットのリポ: 変化なし"* ]] || fail "片付けたあとの何もしない偽テストで「変化なし」が出ない"
pass "片付けたあとは何もしない偽テストが緑"

# わざと赤にした selftest.sh の作業フォルダ（st.*）は $red_tmp に残り、呼び出し元の一時フォルダのエントリ数は増えない
after_caller=("${base:A}"/*(DN))
caller_leaks=("${(@)after_caller:#"$T"}")
(( ${#after_caller} == ${#before_caller} && ${#caller_leaks} == 0 )) \
  || fail "呼び出し元の一時フォルダに作業フォルダが残った（前 ${#before_caller} → 後 ${#after_caller}: ${(@)caller_leaks[1,5]:t}）"
red_kept=("$red_tmp"/st.*(DN))
(( ${#red_kept} > 0 )) || fail "赤のときの selftest.sh の作業フォルダが差し替え先にも残っていない"
pass "わざと赤にした selftest.sh の作業フォルダは差し替え先に残り、呼び出し元の一時フォルダの数は増えない"

# ---- 対照: 差し替えを外した写しでは上の数比べで赤になること ----
neg_kit="$T/neg-kit"
mkdir -p "$neg_kit" "$T/neg-caller-tmp"
rsync -a --exclude .git --exclude logs --exclude .lanes --exclude __pycache__ "$KIT/" "$neg_kit/"
neg_script="$neg_kit/tests/test-selftest-guard.sh"
sed \
  -e 's/.*env_arg=(TMPDIR=.*)/  :/' \
  -e '/core\.worktree.*"\$red_tmp"/d' \
  -e '/^# ---- 見張りの範囲を広げた分/,/^pass "片付けたあとは何もしない偽テストが緑"$/d' \
  -e '/^# ---- 対照: 差し替えを外した写し/,/^# ---- 対照ここまで ----$/d' \
  "${0:A}" > "$neg_script"
! grep -q 'env_arg=(TMPDIR=' "$neg_script" && ! grep -q 'core\.worktree.*"\$red_tmp"' "$neg_script" \
  && grep -q '^after_caller=' "$neg_script" && zsh -fn "$neg_script" \
  || fail "差し替えを外した写しを正しく作れていない（用意が誤り）"
rc_neg=0
/usr/bin/env -u LANES_SCRATCH TMPDIR="$T/neg-caller-tmp" /bin/zsh -f "$neg_script" > "$T/neg.out" 2>&1 || rc_neg=$?
(( rc_neg == 1 )) \
  && grep -q '^ok 2 キットへ commit する偽テストで selftest.sh が赤になる$' "$T/neg.out" \
  && grep -q 'FAIL: 呼び出し元の一時フォルダに作業フォルダが残った（前 1 → 後 4: st\.' "$T/neg.out" \
  || { cat "$T/neg.out" >&2; fail "差し替えを外した写しが、呼び出し元の一時フォルダの数比べで赤にならない（rc=$rc_neg）"; }
rm -rf -- "$neg_kit" "$T/neg-caller-tmp"
pass "差し替えを外した写しでは、呼び出し元の一時フォルダの数が増えて赤になる"
# ---- 対照ここまで ----

(( ! ${#partial_reasons} )) || print -r -- "LANES_PARTIAL: ${(j:・:)partial_reasons}"
print -r -- "PASS: $count 件 / EXIT:0"
