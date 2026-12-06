#!/bin/zsh -f
# 後片付けの破壊的経路を、使い捨て repo / 共有先だけで再現する。
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
SOURCE_DIR="${0:A:h:h}"
T="$(mktemp -d "${LANES_SCRATCH:-$TMPDIR}/cleanup-safety.XXXXXX")"
export LANES_SCRATCH_ROOT="$T/scratch" LANES_ARCHIVE_ROOT="$T/archive" LANES_NOTIFY=0
export TEST_DOWNLOADS="$T/downloads"
mkdir -p "$T/lanes" "$T/bin"
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,cleanup-after-merge.sh,cleanup-merged-worktrees.sh} "$T/lanes/"
python3 - "$T/lanes/cleanup-after-merge.sh" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1]); p.write_text(p.read_text().replace('local dl="$HOME/Downloads"', 'local dl="$TEST_DOWNLOADS"'))
PY
count=0; sleeper=""
finish() { if [[ -n "$sleeper" ]]; then kill "$sleeper" 2>/dev/null || true; wait "$sleeper" 2>/dev/null || true; fi; cd /; rm -rf "$T"; }
trap finish EXIT
fail() { print -u2 -- "FAIL: $*（ログ: $T/out）"; cat "$T/out"; exit 1; }
ok() { count=$((count + 1)); print -- "ok $count $*"; }
new_case() {
  local name="$1"
  case_root="$T/$name"; repo="$case_root/repo"; wt="$case_root/wt"
  git init -q --bare "$case_root/origin.git"
  git init -q -b develop "$repo"; lanes_test_assert_repo "$repo"
  git -C "$repo" config user.name you; git -C "$repo" config user.email you@example.com
  print -- 'logs/\nlocal-data/\nnode_modules/' > "$repo/.gitignore"
  print initial > "$repo/a"; git -C "$repo" add .; git -C "$repo" commit -qm 'test: 初期化'
  git -C "$repo" checkout -qb feature
  print feature > "$repo/a"; git -C "$repo" commit -qam 'test: 変更'
  git -C "$repo" checkout -q develop; git -C "$repo" merge -q --ff-only feature
  git -C "$repo" remote add origin "$case_root/origin.git"; git -C "$repo" push -q origin develop feature
  git -C "$repo" worktree add -q "$wt" feature
  d="$LANES_SCRATCH_ROOT/$name/lane"; mkdir -p "$d"
  printf 'worktree=%s\nlabel=lane\n' "$wt" > "$d/.lane"
  cd "$T"
}
cleanup() { zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --apply > "$T/out" 2>&1; }
new_case active
sleep 600 & sleeper=$!
started="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sleeper" | sed 's/^ *//; s/ *$//')"
mkdir -p "$wt/logs"
printf 'pid=%s\nlstart=%s\n' "$sleeper" "$started" > "$wt/logs/live.pid"
rc=0; cleanup || rc=$?
[[ "$rc" == 7 && -d "$wt" && -f "$wt/logs/live.pid" && -d "$d" ]] || fail '生存レーンで全体停止しない'
ok '実行中レーンで worktree / 監視 / scratch を保全'
# 外部の操作で worktree が消えた状態を再現し、退避した生存記録で止まることを確認する。
git -C "$repo" worktree remove --force "$wt"
rc=0; cleanup || rc=$?
[[ "$rc" == 7 && -d "$d" ]] || fail 'worktree 消失後の再実行で scratch が消えた'
ok '第2段階でも退避した生存記録で停止'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
rc=0; cleanup || rc=$?
[[ "$rc" == 8 && -d "$d" ]] || fail 'worktree が無いのに古い記録だけで削除した'
grep -qF "$d" "$T/out" || fail '保全した scratch を知らせない'
ok 'worktree 消失後は古い記録の終了だけで削除を許可しない（保全して終了コード 8）'

# 旧形式・開始時刻の欠落・ps 障害は終了済みとして削除しない。
for field in pid child_pid; do
  new_case "legacy-$field"
  sleep 600 & sleeper=$!
  mkdir -p "$wt/logs"
  printf '%s=%s\n' "$field" "$sleeper" > "$wt/logs/live.pid"
  print 'EXIT:0' > "$wt/logs/live.done"
  rc=0; cleanup || rc=$?
  [[ "$rc" == 7 && -d "$wt" && -d "$d" ]] && kill -0 "$sleeper" || fail "開始時刻なし: $field"
  kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
  ok "開始時刻なしの $field は終了記録があっても保全"
done

new_case generation
sleep 600 & sleeper=$!
started="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sleeper" | sed 's/^ *//; s/ *$//')"
mkdir -p "$wt/logs"
printf 'pid=%s\nlstart=%s\n' "$sleeper" "$started" > "$wt/logs/live.pid"
rc=0; cleanup || rc=$?
[[ "$rc" == 7 ]] || fail '旧世代の記録保存に失敗'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true
sleep 600 & sleeper=$!
started="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sleeper" | sed 's/^ *//; s/ *$//')"
printf 'pid=%s\nlstart=%s\n' "$sleeper" "$started" > "$wt/logs/live.pid"
git -C "$repo" worktree remove --force "$wt"
rc=0; cleanup || rc=$?
[[ "$rc" == 8 && -d "$d" ]] && kill -0 "$sleeper" || fail '旧世代の記録で新世代の scratch を消した'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
ok '古い記録と新しいレーンの世代取り違えを拒否'

new_case missing_unknown
# 初回の後片付け前に監視情報ごと消えた場合、旧 scratch は停止済みと判断しない。
git -C "$repo" worktree remove --force "$wt"
rc=0; cleanup || rc=$?
[[ "$rc" == 8 && -d "$d" ]] || fail '記録の無い旧 scratch を削除した'
ok '初回から worktree/生存情報が無い scratch は保全'

new_case guards
# 生存情報の控え: 記録したプロセスが終了済みのものだけ、後片付けの完了時に消す。生存中・書き込み直後は残す。
groot="$LANES_SCRATCH_ROOT/.cleanup-guards"; mkdir -p "$groot/dead" "$groot/live" "$groot/fresh"
sleep 600 & sleeper=$!
started="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sleeper" | sed 's/^ *//; s/ *$//')"
printf 'pid=%s\nlstart=%s\n' "$sleeper" "$started" > "$groot/live/a.pid"
printf 'pid=99999999\nlstart=Thu Jan  1 00:00:00 2026\n' > "$groot/dead/a.pid"
cp -p "$groot/dead/a.pid" "$groot/fresh/a.pid"
touch -t 202601010000 "$groot/dead/a.pid" "$groot/live/a.pid"
cleanup || fail "控えがあると後片付けが完了しない: $(cat "$T/out")"
[[ ! -e "$groot/dead" && -f "$groot/live/a.pid" && -f "$groot/fresh/a.pid" ]] || fail '控えの後片付けが不正'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
ok '終了済みの生存情報の控えだけを片付ける'

new_case child
sleep 600 & sleeper=$!
started="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$sleeper" | sed 's/^ *//; s/ *$//')"
mkdir -p "$wt/logs"
printf 'pid=99999999\nchild_pid=%s\nchild_lstart=%s\n' "$sleeper" "$started" > "$wt/logs/live.pid"
print 'EXIT:0' > "$wt/logs/live.done"
rc=0; cleanup || rc=$?
[[ "$rc" == 7 && -d "$wt" ]] || fail 'done のある生存子を見落とした'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
ok '終了印があっても生存子で停止'

new_case ignored
mkdir -p "$wt/local-data"; print 手動メモ > "$wt/local-data/manual-notes.txt"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -f "$wt/local-data/manual-notes.txt" && -d "$d" ]] || fail '除外ファイルが消えた'
ok '未知の除外ファイルを保全'
rm "$wt/local-data/manual-notes.txt"
print 改行メモ > "$wt/local-data/"$'line\nbreak.txt'
rc=0; cleanup || rc=$?
[[ "$rc" == 4 ]] || fail '改行入り除外パスを見落とした'
ok '改行を含むパスも停止対象'
rm -rf "$wt/local-data"
mkdir -p "$wt/node_modules"; print generated > "$wt/node_modules/cache"
cleanup || fail '既知の生成物を消せない'
[[ ! -d "$wt" ]] || fail 'worktree が残った'
ok '許可した生成物だけ削除'

# 後片付けは、フォルダ名が .lane の label（ずらしたときは label-<数>）と合う scratch だけ消す
new_case label-match
d2="$LANES_SCRATCH_ROOT/label-match/lane-2"; mkdir -p "$d2"; printf 'worktree=%s\nlabel=lane\n' "$wt" > "$d2/.lane"
d3="$LANES_SCRATCH_ROOT/label-match/docs"; mkdir -p "$d3"; printf 'worktree=%s\nlabel=lane\n' "$wt" > "$d3/.lane"; print 手動 > "$d3/keep.txt"
d4="$LANES_SCRATCH_ROOT/label-match/nolabel"; mkdir -p "$d4"; printf 'worktree=%s\n' "$wt" > "$d4/.lane"
rc=0; cleanup || rc=$?
[[ "$rc" == 0 && ! -d "$d" && ! -d "$d2" ]] || fail "label の合う scratch（lane・lane-2）を消さない（rc=$rc）"
[[ -f "$d3/keep.txt" && -d "$d4" ]] || fail '.lane の label とフォルダ名が合わない scratch を消した'
ok '後片付けは .lane の label とフォルダ名が合う scratch だけ消す'

# .lane の無い既存のフォルダ（LANES_SCRATCH_ROOT を広い場所にしたときの同名のフォルダ）は scratch として使わずにずらす
new_case scratch-shift
sp() { (cd "$T" && LANES_DIR="$T/lanes" zsh -fc 'set -euo pipefail; source "$LANES_DIR/_common.sh"; lanes_scratch_path "$1" "$2"' _ "$1" "$2"); }
sroot="$LANES_SCRATCH_ROOT/$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir | xargs dirname | xargs basename)"
mkdir -p "$sroot/docs"; print 本物の文書 > "$sroot/docs/readme.txt"
got="$(sp "$wt" docs)"
[[ "$got" == "$sroot/docs-2" ]] || fail ".lane の無い既存フォルダを scratch に使った: $got"
print -r -- x > "$sroot/notes"; got="$(sp "$wt" notes)"
[[ "$got" == "$sroot/notes-2" ]] || fail "既存のファイルと同名の scratch を選んだ: $got"
mkdir -p "$sroot/mine"; printf 'worktree=%s\nlabel=mine\n' "${wt:A}" > "$sroot/mine/.lane"; got="$(sp "$wt" mine)"
[[ "$got" == "$sroot/mine" ]] || fail "自分の .lane があるフォルダを使い直さない: $got"
mkdir -p "$sroot/other"; printf 'worktree=/Users/you/else\nlabel=other\n' > "$sroot/other/.lane"; got="$(sp "$wt" other)"
[[ "$got" == "$sroot/other-2" ]] || fail "別 worktree の scratch をずらさない: $got"
[[ -f "$sroot/docs/readme.txt" && ! -e "$sroot/docs/.lane" ]] || fail '既存フォルダの中身を変えた'
ok '.lane の無い既存のもの・別 worktree の scratch は使わずに -2 へずらし、自分の scratch は使い直す'

# モノレポの各パッケージ配下の依存（apps/web/node_modules/ 等）も生成物として扱う。
# 除外されていない（.gitignore に無い）同名ディレクトリや、パッケージ配下の任意の除外物は従来どおり止める。
new_case nested_generated
mkdir -p "$wt/apps/web/node_modules/.bin"; print generated > "$wt/apps/web/node_modules/.bin/tool"
mkdir -p "$wt/apps/web/local-data"; print keep > "$wt/apps/web/local-data/notes"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -d "$wt" ]] && grep -q 'apps/web/local-data/notes' "$T/out" && ! grep -q 'node_modules' "$T/out" || fail 'パッケージ配下の依存を止めた／任意の除外物を見落とした'
rm -rf "$wt/apps/web/local-data"
cleanup || fail 'パッケージ配下の依存があると後片付けできない'
[[ ! -d "$wt" ]] || fail 'worktree が残った'
ok 'パッケージ配下の node_modules も生成物として削除し、任意の除外物では止める'

# 確認コマンド（chk-run.sh）のビルドが残した ignore 済みの生成物（dist/ build/ out/）は、残骸と同じく退避して後片付けを続ける。
# 生成物の定義は _common.sh の LANES_GENERATED_DIRS / LANES_GENERATED_SUFFIXES / LANES_GENERATED_FILES の 1 か所で、chk-run.sh と同じものを使う。
# 依存・キャッシュ（*.tsbuildinfo など）は今までどおり退避せずに消す。symlink は辿らずリンクのまま退避する
new_case generated_dist
mkdir -p "$repo/.git/info"; print -- 'dist/\nbuild/\nout/\n*.tsbuildinfo' >> "$repo/.git/info/exclude"
gen_outside="$T/generated-outside.txt"; print -r -- '外の中身' > "$gen_outside"
mkdir -p "$wt/dist/assets" "$wt/build" "$wt/out" "$wt/logs"
print built > "$wt/dist/gen-index.js"; print asset > "$wt/dist/assets/gen-a.css"; ln -s "$gen_outside" "$wt/dist/gen-link.js"
print b > "$wt/build/gen-b.js"; print o > "$wt/out/gen-o.html"
print info > "$wt/tsconfig.tsbuildinfo"; print log > "$wt/logs/gen-x.log"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -f "$wt/dist/gen-index.js" ]] && grep -q 'ignore 済み残骸 1 件 + ignore 済みの生成物 5 件を退避' "$T/out" \
  || fail "dry-run が ignore 済みの生成物を退避対象に数えない（rc=$rc）"
rc=0; cleanup || rc=$?
[[ "$rc" == 0 && ! -d "$wt" ]] || fail "ignore 済みの生成物（dist/ など）で後片付けが止まった（rc=$rc）"
for f in dist/gen-index.js dist/assets/gen-a.css build/gen-b.js out/gen-o.html logs/gen-x.log; do
  [[ -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/$f(N.))" ]] || fail "生成物・残骸を退避していない: $f"
done
link="$(print -l "$LANES_ARCHIVE_ROOT"/**/dist/gen-link.js(N))"
[[ -n "$link" && -L "$link" && "$(< "$gen_outside")" == '外の中身' ]] || fail '生成物の中の symlink をリンクのまま退避していない'
[[ -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/tsconfig.tsbuildinfo(N))" ]] || fail '依存・キャッシュ（*.tsbuildinfo）まで退避した'
ok 'ignore 済みの生成物（dist/ build/ out/）は残骸と同じく退避して、後片付けを続ける'

# 無視されていない dist/ の未追跡ファイルは、作業中かもしれないので今までどおり止まる（生成物として扱うのは ignore 済みだけ）
new_case generated_untracked
mkdir -p "$wt/dist"; print wip > "$wt/dist/wip.js"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -f "$wt/dist/wip.js" ]] && grep -q 'dist/wip.js' "$T/out" || fail "無視されていない dist/ の未追跡ファイルで止まらない（rc=$rc）"
ok '無視されていない dist/ の未追跡ファイルでは、今までどおり止まる'

# 生成物があっても、知らない除外ファイルがあれば止まる（止める理由に出すのは知らない物だけ）
new_case generated_with_unknown
mkdir -p "$repo/.git/info"; print -- 'dist/' >> "$repo/.git/info/exclude"
mkdir -p "$wt/dist" "$wt/local-data"; print built > "$wt/dist/x.js"; print 手動メモ > "$wt/local-data/notes.txt"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -f "$wt/dist/x.js" && -f "$wt/local-data/notes.txt" ]] && grep -q 'local-data/notes.txt' "$T/out" && ! grep -q 'dist/x.js' "$T/out" \
  || fail "生成物と知らない除外ファイルが混ざったときの止まり方が違う（rc=$rc）"
ok '生成物があっても、知らない除外ファイルがあれば止まる（生成物は止める理由に数えない）'

# 生成物の定義は chk-run.sh と同じく作業ツリー直下のフォルダだけ。パッケージ配下の dist/ は定義の外なので、今までどおり止まる
new_case generated_nested_dist
mkdir -p "$repo/.git/info"; print -- 'dist/' >> "$repo/.git/info/exclude"
mkdir -p "$wt/apps/web/dist"; print built > "$wt/apps/web/dist/x.js"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -f "$wt/apps/web/dist/x.js" ]] && grep -q 'apps/web/dist/x.js' "$T/out" || fail "パッケージ配下の dist/ を生成物として扱った（rc=$rc）"
ok 'パッケージ配下の dist/（作業ツリー直下でない）は生成物の定義の外で、今までどおり止まる'

# 本体 checkout の生成物は退避も削除もしない（残骸だけ退避して消す）
new_case generated_main
mkdir -p "$repo/.git/info"; print -- 'dist/' >> "$repo/.git/info/exclude"
mkdir -p "$repo/dist" "$repo/logs"; print built > "$repo/dist/gen-main.js"; print log > "$repo/logs/gen-main.log"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$repo" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -f "$repo/dist/gen-main.js" && ! -e "$repo/logs/gen-main.log" ]] || fail "本体 checkout の生成物を消した・残骸を消していない（rc=$rc）"
grep -q 'ignore 済みの生成物 1 件は触らない' "$T/out" || fail '本体 checkout の生成物を触らない旨を出さない'
[[ -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/dist/gen-main.js(N))" && -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/logs/gen-main.log(N.))" ]] \
  || fail '本体 checkout の生成物を退避した・残骸を退避していない'
ok '本体 checkout の生成物は退避も削除もしない（残骸だけ退避して消す）'

# Cloudflare Workers + vinext の構成で確認コマンドが残すもの（生成物の定義は chk-run.sh と同じ）:
#   .cloudflare/（ビルドの出力と型の生成）と作業ツリー直下の next-env.d.ts は、dist/ と同じく退避して続ける。ビルドの出力は千件を超えるので、件数が多くても止まらないこと
#   .vinext/（フレームワークのキャッシュ）は、.next/ と同じく退避せずに worktree ごと消す（パッケージ配下の apps/web/.vinext/ も）
#   node_modules/.vitest-cache/ などの道具のキャッシュは、もともと依存（node_modules/）として退避せずに消すもので、動きは変わらない
new_case generated_cloudflare
mkdir -p "$repo/.git/info"; print -- '.cloudflare/\n.vinext/\nnext-env.d.ts' >> "$repo/.git/info/exclude"
mkdir -p "$wt/.cloudflare/types" "$wt/.vinext/cache" "$wt/apps/web/.vinext/cache" "$wt/node_modules/.vitest-cache/vitest" "$wt/node_modules/.mf" \
  "$wt/node_modules/.vite/deps" "$wt/node_modules/.cache/tool"
print types > "$wt/.cloudflare/types/index.d.ts"
for i in {0..13}; do
  mkdir -p "$wt/.cloudflare/output/assets-$i"
  for j in {1..100}; do print -r -- "chunk $i-$j" > "$wt/.cloudflare/output/assets-$i/chunk-$j.js"; done
done
print '/// <reference types="next" />' > "$wt/next-env.d.ts"
print rsc > "$wt/.vinext/cache/.rscinfo"; print rsc > "$wt/apps/web/.vinext/cache/.rscinfo"
print '{}' > "$wt/node_modules/.vitest-cache/vitest/results.json"; print '{}' > "$wt/node_modules/.mf/cf.json"
print '{}' > "$wt/node_modules/.vite/deps/_metadata.json"; print x > "$wt/node_modules/.cache/tool/data"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -f "$wt/next-env.d.ts" ]] && grep -q 'ignore 済みの生成物 1402 件を退避' "$T/out" \
  || fail "dry-run が .cloudflare/ と next-env.d.ts を生成物として数えない（rc=$rc）"
rc=0; cleanup || rc=$?
[[ "$rc" == 0 && ! -d "$wt" ]] || fail "Cloudflare Workers + vinext の構成の生成物で後片付けが止まった（rc=$rc）"
archived=("$LANES_ARCHIVE_ROOT"/**/.cloudflare/**/*(N.D))
(( ${#archived} == 1401 )) || fail ".cloudflare/ の生成物を全部は退避していない（${#archived} 件）"
[[ -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/.cloudflare/output/assets-13/chunk-100.js(N.))" && -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/next-env.d.ts(N.))" ]] \
  || fail '.cloudflare/ の出力・next-env.d.ts を退避していない'
[[ -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/.vinext(DN) "$LANES_ARCHIVE_ROOT"/**/node_modules(DN))" ]] || fail 'キャッシュ（.vinext/・node_modules/ の中）まで退避した'
ok 'Cloudflare Workers + vinext の構成の生成物: .cloudflare/ と next-env.d.ts は退避（千件超でも）、.vinext/ と node_modules の中のキャッシュは消す'

# 定義の外は今までどおり止まる: git が無視していない .cloudflare/ と next-env.d.ts
new_case generated_cloudflare_untracked
mkdir -p "$wt/.cloudflare"; print wip > "$wt/.cloudflare/wip.json"; print wip > "$wt/next-env.d.ts"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -f "$wt/.cloudflare/wip.json" ]] && grep -q '\.cloudflare/wip\.json' "$T/out" && grep -q 'next-env\.d\.ts' "$T/out" \
  || fail "git が無視していない .cloudflare/・next-env.d.ts の未追跡ファイルで止まらない（rc=$rc）"
ok 'git が無視していない .cloudflare/・next-env.d.ts の未追跡ファイルでは、今までどおり止まる'

# 定義の外は今までどおり止まる: 下の階層の next-env.d.ts と、パッケージ配下の .cloudflare/（どちらも git は無視している）
new_case generated_cloudflare_nested
mkdir -p "$repo/.git/info"; print -- '.cloudflare/\nnext-env.d.ts' >> "$repo/.git/info/exclude"
mkdir -p "$wt/apps/web/.cloudflare/output"; print built > "$wt/apps/web/.cloudflare/output/x.js"; print ref > "$wt/apps/web/next-env.d.ts"
rc=0; cleanup || rc=$?
[[ "$rc" == 4 && -f "$wt/apps/web/next-env.d.ts" ]] && grep -q 'apps/web/\.cloudflare/output/x\.js' "$T/out" && grep -q 'apps/web/next-env\.d\.ts' "$T/out" \
  || fail "下の階層の next-env.d.ts・パッケージ配下の .cloudflare/ を生成物として扱った（rc=$rc）"
ok '下の階層の next-env.d.ts・パッケージ配下の .cloudflare/ は生成物の定義の外で、今までどおり止まる'

# 本体 checkout の .cloudflare/・next-env.d.ts・.vinext/ は退避も削除もしない
new_case generated_cloudflare_main
mkdir -p "$repo/.git/info"; print -- '.cloudflare/\n.vinext/\nnext-env.d.ts' >> "$repo/.git/info/exclude"
mkdir -p "$repo/.cloudflare/output" "$repo/.vinext/cache"
print built > "$repo/.cloudflare/output/index.js"; print rsc > "$repo/.vinext/cache/.rscinfo"; print ref > "$repo/next-env.d.ts"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$repo" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -f "$repo/.cloudflare/output/index.js" && -f "$repo/.vinext/cache/.rscinfo" && -f "$repo/next-env.d.ts" ]] \
  || fail "本体 checkout の .cloudflare/・.vinext/・next-env.d.ts を消した（rc=$rc）"
grep -q 'ignore 済みの生成物 2 件は触らない' "$T/out" || fail '本体 checkout の .cloudflare/・next-env.d.ts を触らない旨を出さない'
[[ -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/.cloudflare/output/index.js(N))" ]] || fail '本体 checkout の生成物を退避した'
ok '本体 checkout の .cloudflare/・.vinext/・next-env.d.ts は退避も削除もしない'

new_case pg_identity
sleep 600 & sleeper=$!
mkdir -p "$d/pg"
printf '%s\n%s\n1\n' "$sleeper" "$d/pg" > "$d/pg/postmaster.pid"
rc=0; cleanup || rc=$?
[[ "$rc" == 7 && -d "$wt" && -d "$d" ]] && kill -0 "$sleeper" || fail 'PID 再利用で別処理を停止/削除した'
ok 'PostgreSQL と照合できない PID を停止しない'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
cleanup || fail '古い停止済み PID を片付けられない'
ok '死亡済み PID は片付け可能'

new_case pg_hidden
sleep 600 & sleeper=$!
mkdir -p "$d/.pg"
printf '%s\n%s\n1\n' "$sleeper" "$d/.pg" > "$d/.pg/postmaster.pid"
rc=0; cleanup || rc=$?
[[ "$rc" == 7 && -d "$wt" && -d "$d/.pg" ]] && kill -0 "$sleeper" || fail '隠し PG を見落とした'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""
ok '隠しディレクトリの DB も停止確認の対象'

new_case pg_forged
# postgres という実行名だけ一致してもデータ領域/開始時刻/所有者で拒否する。
sleep 600 & sleeper=$!
export PG_TEST_PID="$sleeper" PG_TEST_DATA="$d/pg" PG_TEST_START="$(date +%s)" PG_TEST_MODE=data
export REAL_PS="$(command -v ps)" REAL_LSOF="$(command -v lsof)"
cat > "$T/bin/ps" <<'MOCK'
#!/bin/zsh -f
if [[ "$*" == *"-p $PG_TEST_PID"* ]]; then
  case "$2" in
    uid=) if [[ "$PG_TEST_MODE" == owner ]]; then print 98765; else id -u; fi ;;
    comm=) print postgres ;;
    lstart=) if [[ "$PG_TEST_MODE" == time ]]; then print 'Mon Jan 01 00:00:00 2001'; else LC_ALL=C TZ=UTC date -r "$PG_TEST_START" '+%a %b %d %H:%M:%S %Y'; fi ;;
    *) exec "$REAL_PS" "$@" ;;
  esac
else exec "$REAL_PS" "$@"; fi
MOCK
cat > "$T/bin/lsof" <<'MOCK'
#!/bin/zsh -f
if [[ "$PG_TEST_MODE" == data ]]; then print n/wrong-data; else print -r -- "n$PG_TEST_DATA"; fi
MOCK
cat > "$T/bin/pg_ctl" <<'MOCK'
#!/bin/zsh -f
print invoked >> "$TEST_PG_CALLS"
exit 1
MOCK
chmod +x "$T/bin/"*
export TEST_PG_CALLS="$T/pg-calls"
mkdir -p "$d/pg"; printf '%s\n%s\n%s\n' "$sleeper" "$d/pg" "$PG_TEST_START" > "$d/pg/postmaster.pid"
for PG_TEST_MODE in data time owner; do
  export PG_TEST_MODE
  rc=0; PATH="$T/bin:$PATH" cleanup || rc=$?
  [[ "$rc" == 7 && ! -e "$TEST_PG_CALLS" && -d "$wt" ]] && kill -0 "$sleeper" || fail "PG 実体照合: $PG_TEST_MODE"
  ok "PG 実体照合: $PG_TEST_MODE 不一致で停止/削除を拒否"
done
PG_TEST_MODE=match; export PG_TEST_MODE
rc=0; PATH="$T/bin:$PATH" cleanup || rc=$?
[[ "$rc" == 7 && -f "$TEST_PG_CALLS" && -d "$d" ]] && kill -0 "$sleeper" || fail 'pg_ctl 失敗後に直接 TERM した'
ok 'pg_ctl 失敗後は直接停止せず全体停止'
kill "$sleeper"; wait "$sleeper" 2>/dev/null || true; sleeper=""

new_case remote_race
export REAL_GIT="$(command -v git)" RACE_ORIGIN="$case_root/origin.git"
git -C "$repo" checkout -qb extra; print extra > "$repo/extra"; git -C "$repo" add extra; git -C "$repo" commit -qm 'test: 未マージの追加'
export RACE_SHA="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" push -q origin extra; git -C "$repo" checkout -q develop
cat > "$T/bin/git" <<'MOCK'
#!/bin/zsh -f
if [[ "$*" == *'push --force-with-lease='* ]]; then
  "$REAL_GIT" --git-dir="$RACE_ORIGIN" update-ref refs/heads/feature "$RACE_SHA"
fi
exec "$REAL_GIT" "$@"
MOCK
chmod +x "$T/bin/git"
rc=0; PATH="$T/bin:$PATH" cleanup || rc=$?
[[ "$rc" == 7 && "$(git --git-dir="$RACE_ORIGIN" rev-parse refs/heads/feature)" == "$RACE_SHA" ]] || fail '照会後の更新を削除した'
ok 'リモート削除の先端一致条件で競合を拒否'
new_case orphan_race
git -C "$repo" worktree remove "$wt"
git -C "$repo" branch orphan feature
git -C "$repo" checkout -qb extra; print extra > "$repo/extra"; git -C "$repo" add extra; git -C "$repo" commit -qm 'test: 未マージの追加'
export RACE_SHA="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" checkout -q develop
cat > "$T/bin/git" <<'MOCK'
#!/bin/zsh -f
if [[ "$*" == *'update-ref -d refs/heads/orphan '* ]]; then
  "$REAL_GIT" -C "$2" update-ref refs/heads/orphan "$RACE_SHA"
fi
exec "$REAL_GIT" "$@"
MOCK
chmod +x "$T/bin/git"
rc=0; PATH="$T/bin:$PATH" zsh "$T/lanes/cleanup-merged-worktrees.sh" "$repo" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" != 0 && "$(git -C "$repo" rev-parse refs/heads/orphan)" == "$RACE_SHA" ]] || fail '孤立した枝の更新を削除/成功扱いした'
ok '一括後片付けでも未マージの更新を保全し失敗を返す'
# 退避してよい残骸の名前: キットが作る名前（ログ・指示書・レビュー出力・パッチ）は退避して片付ける。
# キットが作らない名前（以前の運用の名残を含む）は「知らない物」として止まる（消さない側に倒れる）。
for extra in TRACKER-NOTE.md .bot-note.txt bot-review-1.out; do
  new_case "residue-${extra//[^a-zA-Z0-9]/-}"
  print -r -- x > "$wt/$extra"
  rc=0; cleanup || rc=$?
  [[ "$rc" == 4 && -d "$wt" && -f "$wt/$extra" ]] || fail "キットが作らない名前 $extra で止まらない（rc=$rc）"
  grep -qF -- "$extra" "$T/out" || fail "止めた理由に $extra を出さない"
  ok "キットが作らない名前 $extra は退避せず後片付けを止める"
done
new_case residue-kit
mkdir -p "$wt/logs" "$wt/prompts"
for f in logs/x.log prompts/p.md run-x.sh x.log IMPLEMENTATION_DONE review-1.md a.prompt.md a.patch .claude-task-a.md .check-a.sh .launch-a.sh .ci-fix-a.md .login-a.md; do
  print -r -- x > "$wt/$f"
done
rc=0; cleanup || rc=$?
[[ "$rc" == 0 && ! -d "$wt" ]] || fail "キットが作る残骸だけなのに片付けない（rc=$rc）"
[[ -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/review-1.md(N))" && -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/.launch-a.sh(DN))" ]] || fail "キットが作る残骸を退避しない"
ok "キットが作る残骸（ログ・指示書・レビュー出力・パッチ）は退避して片付ける"
# 同じ日・同じ枝の後片付けを繰り返しても、前回退避した symlink を辿って外のファイルを書き換えない
# （1 回目: logs/x.log が外向きの symlink → リンクのまま退避。2 回目: 同じ名前の普通のファイル → 退避先は新しいフォルダ）
outside="$T/archive-outside.txt"; print -r -- '外の元の中身' > "$outside"
new_case redo-1; mkdir -p "$wt/logs"; ln -s "$outside" "$wt/logs/x.log"
rc=0; cleanup || rc=$?; (( rc == 0 )) || fail "1 回目の後片付けが失敗（rc=$rc）"
new_case redo-2; mkdir -p "$wt/logs"; print -r -- '2 回目の中身' > "$wt/logs/x.log"
rc=0; cleanup || rc=$?; (( rc == 0 )) || fail "2 回目の後片付けが失敗（rc=$rc）"
[[ "$(< "$outside")" == '外の元の中身' ]] || fail '2 回目の退避が、前回退避した symlink を辿って外のファイルを書き換えた'
[[ -n "$(grep -l '2 回目の中身' "$LANES_ARCHIVE_ROOT"/**/logs/x.log(N.) 2>/dev/null)" ]] || fail '2 回目の残骸が退避されていない'
ok "同じ日の後片付けを繰り返しても、前回退避した symlink を辿らない（退避先は新しいフォルダ）"
# 統合先の枝は設定キー LANES_BASE_BRANCH で変えられる。既定（develop）のままだと別名の枝へのマージを確かめられず止まる。
case_root="$T/base-branch"; repo="$case_root/repo"; wt="$case_root/wt"
git init -q --bare "$case_root/origin.git"
git init -q -b trunk "$repo"; lanes_test_assert_repo "$repo"
git -C "$repo" config user.name you; git -C "$repo" config user.email you@example.com
print -- 'logs/' > "$repo/.gitignore"
print initial > "$repo/a"; git -C "$repo" add .; git -C "$repo" commit -qm 'test: 初期化'
git -C "$repo" checkout -qb feature
print feature > "$repo/a"; git -C "$repo" commit -qam 'test: 変更'
git -C "$repo" checkout -q trunk; git -C "$repo" merge -q --ff-only feature
git -C "$repo" remote add origin "$case_root/origin.git"; git -C "$repo" push -q origin trunk feature
git -C "$repo" worktree add -q "$wt" feature
cd "$T"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" != 0 && -d "$wt" ]] || fail '統合先の枝が無いのに worktree を消した'
ok '既定の統合先（develop）が無ければ消さずに止まる'
rc=0; LANES_BASE_BRANCH='bad..name' zsh "$T/lanes/cleanup-after-merge.sh" "$wt" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 2 && -d "$wt" ]] || fail '不正な LANES_BASE_BRANCH を通した'
ok '枝名として不正な LANES_BASE_BRANCH は exit 2'
rc=0; LANES_BASE_BRANCH=trunk zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && ! -d "$wt" ]] || fail 'LANES_BASE_BRANCH=trunk でマージ済みの worktree を片付けない'
git -C "$repo" show-ref -q --verify refs/heads/trunk || fail '統合先の枝 trunk を消した'
git -C "$repo" show-ref -q --verify refs/heads/feature && fail 'マージ済みのローカル枝が残った'
git -C "$case_root/origin.git" show-ref -q --verify refs/heads/trunk || fail 'リモートの統合先の枝を消した'
ok 'LANES_BASE_BRANCH の枝を基準に片付け、その枝は永久枝として残す'

# ---- Issue #24: LANES_CONF の LANES_GENERATED_EXTRA_DIRS でパッケージ配下の生成物を扱う ----
new_case generated_extra_conf
mkdir -p "$repo/.git/info"
print -- 'packages/*/dist/*\n!packages/*/dist/unignored.js\npackages/*/*/dist/' >> "$repo/.git/info/exclude"
mkdir -p "$wt/packages/pkg-a/dist/assets" "$wt/packages/pkg-a/node_modules/.vite/deps" "$wt/logs"
print built > "$wt/packages/pkg-a/dist/index.js"
print css > "$wt/packages/pkg-a/dist/assets/app.css"
print '{}' > "$wt/packages/pkg-a/node_modules/.vite/deps/_metadata.json"
print log > "$wt/logs/mono.log"
# 環境変数からは足せない（止まった理由がパッケージ配下の出力であることまで確かめる。ほかの未知のファイルで止まったのと見分ける）
rc=0; LANES_GENERATED_EXTRA_DIRS="packages/*/dist packages/*/node_modules/.vite" cleanup || rc=$?
[[ "$rc" == 4 && -d "$wt" ]] && grep -q 'packages/pkg-a/dist/index.js' "$T/out" || fail "環境変数でパッケージ配下を生成物扱いした（rc=$rc）"
ok '環境変数からは生成物フォルダを足せない'

mono_conf="$T/mono-gen.conf"
print 'LANES_GENERATED_EXTRA_DIRS="packages/*/dist/ packages/*/node_modules/.vite"' > "$mono_conf"
# ** などの不正な設定値は exit 2 で止まる
bad_conf="$T/bad-gen.conf"
print 'LANES_GENERATED_EXTRA_DIRS="packages/**/dist"' > "$bad_conf"
rc=0; LANES_CONF="$bad_conf" cleanup || rc=$?
[[ "$rc" == 2 && -d "$wt" ]] || fail "不正な LANES_GENERATED_EXTRA_DIRS で exit 2 にならない（rc=$rc）"
ok '不正な LANES_GENERATED_EXTRA_DIRS（** など）は後片付けを始めず exit 2'
# 誤った値の \ を特殊文字として読まず、そのまま表示する（a\b/dist の \b が後退の文字に崩れない）
print -r -- "LANES_GENERATED_EXTRA_DIRS='a\\b/dist'" > "$bad_conf"
rc=0; LANES_CONF="$bad_conf" cleanup || rc=$?
[[ "$rc" == 2 && -d "$wt" ]] && grep -qF "'a\\b/dist'" "$T/out" || fail "誤った値のバックスラッシュを崩して表示した（rc=$rc）"
ok '誤った LANES_GENERATED_EXTRA_DIRS の値（\ を含む）を崩さずに表示して exit 2'
# 環境変数を export したまま readonly の行がある設定を読むと、環境変数の値を捨てるための読み直しが失敗して止まる（exit 2）。
# 環境変数を外せば直ると案内し、外せば同じ設定で止まらない
ro_conf="$T/ro-gen.conf"
print -r -- 'readonly LANES_TEST_RO_KEY=1' > "$ro_conf"
print -r -- 'LANES_GENERATED_EXTRA_DIRS="packages/*/dist/ packages/*/node_modules/.vite"' >> "$ro_conf"
rc=0; LANES_CONF="$ro_conf" LANES_GENERATED_EXTRA_DIRS="apps/*/dist" cleanup || rc=$?
[[ "$rc" == 2 && -d "$wt" ]] && grep -q '環境変数 LANES_GENERATED_EXTRA_DIRS を外すと直る' "$T/out" \
  || fail "読み直しの失敗で、環境変数を外すと直ると案内しない（rc=$rc）"
rc=0; LANES_CONF="$ro_conf" zsh "$T/lanes/cleanup-after-merge.sh" "$wt" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -d "$wt" ]] || fail "環境変数が無いのに readonly の行のある設定で止まった（rc=$rc）"
ok '環境変数を export したままの読み直しの失敗は exit 2 で、環境変数を外すと直ると出す（外せば止まらない）'

# 2 段深いパス（* は 1 段のみ）や git が無視していないファイルがあれば exit 4 で止まる
mkdir -p "$wt/packages/a/b/dist"; print deep > "$wt/packages/a/b/dist/x.js"
rc=0; LANES_CONF="$mono_conf" cleanup || rc=$?
[[ "$rc" == 4 && -d "$wt" ]] && grep -q 'packages/a/b/dist/x.js' "$T/out" || fail "2 段深いパスまで * が一致した（rc=$rc）"
rm -rf "$wt/packages/a"
print wip > "$wt/packages/pkg-a/dist/unignored.js"
rc=0; LANES_CONF="$mono_conf" cleanup || rc=$?
[[ "$rc" == 4 && -d "$wt" ]] && grep -q 'packages/pkg-a/dist/unignored.js' "$T/out" || fail "無視されていないファイルで止まらない（rc=$rc）"
rm -f "$wt/packages/pkg-a/dist/unignored.js"
ok '設定があっても * が 2 段にまたがるパスや未無視ファイルでは exit 4 で止まる'

# 正しい設定なら: packages/*/dist は退避、packages/*/node_modules/.vite は退避せず削除して完了
rc=0; LANES_CONF="$mono_conf" zsh "$T/lanes/cleanup-after-merge.sh" "$wt" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -d "$wt" ]] && grep -q 'ignore 済み残骸 1 件 + ignore 済みの生成物 2 件を退避' "$T/out" \
  || fail "dry-run がパッケージ配下の生成物を数えない（rc=$rc）"
rc=0; LANES_CONF="$mono_conf" cleanup || rc=$?
[[ "$rc" == 0 && ! -d "$wt" && ! -d "$d" ]] || fail "LANES_CONF でパッケージ配下の生成物がある worktree を片付けない（rc=$rc）"
[[ -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/packages/pkg-a/dist/index.js(N.))" && -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/packages/pkg-a/dist/assets/app.css(N.))" ]] \
  || fail 'パッケージ配下の dist/ を退避していない'
[[ -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/node_modules(DN))" ]] || fail 'パッケージ配下の node_modules/.vite まで退避した'
ok 'LANES_CONF で足したパッケージ配下の dist/ は退避し、node_modules/.vite/ は削除して片付ける'

# 本体 checkout では設定で足した生成物も触らない（退避も削除もしない）
new_case generated_extra_main
mkdir -p "$repo/.git/info"; print -- 'packages/*/dist/' >> "$repo/.git/info/exclude"
mkdir -p "$repo/packages/pkg-a/dist" "$repo/logs"
print built > "$repo/packages/pkg-a/dist/main.js"; print log > "$repo/logs/main-mono.log"
rc=0; LANES_CONF="$mono_conf" zsh "$T/lanes/cleanup-after-merge.sh" "$repo" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -f "$repo/packages/pkg-a/dist/main.js" && ! -e "$repo/logs/main-mono.log" ]] || fail "本体 checkout のパッケージ配下生成物を消した（rc=$rc）"
grep -q 'ignore 済みの生成物 1 件は触らない' "$T/out" || fail '本体 checkout で触らない旨を出さない'
ok '本体 checkout では設定で足した生成物も退避・削除しない'

# ---- Issue #21: --merged-commit による squash・rebase・通常マージの後片付けと証拠照合 ----
new_squash_or_rebase_env() {
  local name="$1"
  case_root="$T/$name"; repo="$case_root/repo"; wt="$case_root/wt"
  git init -q --bare "$case_root/origin.git"
  git init -q -b develop "$repo"; lanes_test_assert_repo "$repo"
  git -C "$repo" config user.name you; git -C "$repo" config user.email you@example.com
  print -- 'logs/\nnode_modules/' > "$repo/.gitignore"
  print v0 > "$repo/x.txt"; print base0 > "$repo/base.txt"
  git -C "$repo" add .; git -C "$repo" commit -qm 'test: B0'
  b0_sha="$(git -C "$repo" rev-parse HEAD)"
}

# 1) Squash マージ（2 commit の作業枝 + 統合先の先行・後続 commit あり）と不一致の網羅
new_squash_or_rebase_env squash-case
git -C "$repo" checkout -qb feat/sq "$b0_sha"
print v1 > "$repo/x.txt"; print s > "$repo/sq.txt"; git -C "$repo" add .; git -C "$repo" commit -qm 'test: sq 1'
print v2 > "$repo/x.txt"; git -C "$repo" commit -qam 'test: sq 2'
sq_head="$(git -C "$repo" rev-parse HEAD)"
# 統合先に未マージの別枝
git -C "$repo" checkout -qb feat/unmerged "$b0_sha"
print unmerged > "$repo/u.txt"; git -C "$repo" add u.txt; git -C "$repo" commit -qm 'test: unmerged'
unmerged_sha="$(git -C "$repo" rev-parse HEAD)"
# 統合先に別の PR の squash
git -C "$repo" checkout -q develop
print base1 > "$repo/base.txt"; git -C "$repo" commit -qam 'test: B1'
b1_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" merge -q --squash feat/sq
git -C "$repo" commit -qm 'test: feat/sq の squash 取り込み'
sq_merged_sha="$(git -C "$repo" rev-parse HEAD)"
# 木が違う squash commit 用の別履歴（統合先に入れるが中身を手直ししたもの）
git -C "$repo" checkout -qb feat/altered "$b0_sha"
print altered > "$repo/alt.txt"; git -C "$repo" add alt.txt; git -C "$repo" commit -qm 'test: altered'
git -C "$repo" checkout -q develop
git -C "$repo" merge -q --squash feat/altered
git -C "$repo" commit -qm 'test: 別 PR の squash'
other_pr_sha="$(git -C "$repo" rev-parse HEAD)"
# 後続の通常 commit と空 commit
print after > "$repo/after.txt"; git -C "$repo" add after.txt; git -C "$repo" commit -qm 'test: after'
after_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" commit -q --allow-empty -m 'test: empty after'
empty_after_sha="$(git -C "$repo" rev-parse HEAD)"
# commit でないオブジェクト（tree・blob・注釈付き tag・存在しない 40 桁）
tree_sha="$(git -C "$repo" rev-parse "${sq_merged_sha}^{tree}")"
blob_sha="$(git -C "$repo" rev-parse "${sq_merged_sha}:x.txt")"
git -C "$repo" tag -a -m 'annotated' v-tag "$sq_merged_sha"
tag_sha="$(git -C "$repo" rev-parse v-tag)"
zero_sha="$(printf '0%.0s' {1..40})"

git -C "$repo" remote add origin "$case_root/origin.git"
git -C "$repo" push -q origin develop feat/sq
git -C "$repo" worktree add -q "$wt" feat/sq
mkdir -p "$wt/logs"; print sq-log > "$wt/logs/sq.log"
d="$LANES_SCRATCH_ROOT/repo/lane-sq"; mkdir -p "$d"
printf 'worktree=%s\nlabel=lane-sq\n' "$wt" > "$d/.lane"
cd "$T"

# 引数なしでは従来どおり未マージ（exit 5）で何も消さない・退避もしない
rc=0; cleanup || rc=$?
[[ "$rc" == 5 && -d "$wt" && -d "$d" && -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/sq.log(N))" ]] || fail "引数なしで squash 枝を消した／exit 5 でない（rc=$rc）"
ok 'squash マージは --merged-commit 無しなら従来どおり exit 5 で保全'

# 40 桁でない・オプション誤り・commit でないオブジェクトは使い方の誤り（exit 2）
for bad_arg in "abc1234" "${sq_merged_sha[1,39]}" "${sq_merged_sha}0" "${sq_merged_sha[1,39]}g" "-bad" "$zero_sha" "$tree_sha" "$blob_sha" "$tag_sha"; do
  rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$bad_arg" --apply > "$T/out" 2>&1 || rc=$?
  [[ "$rc" == 2 && -d "$wt" && -d "$d" ]] || fail "--merged-commit '$bad_arg' で exit 2 にならない（rc=$rc）"
done
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 2 && -d "$wt" ]] || fail '--merged-commit 値なしで exit 2 にならない'
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$sq_merged_sha" --merged-commit "$sq_merged_sha" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 2 && -d "$wt" ]] || fail '--merged-commit 二重指定で exit 2 にならない'
ok '40 桁でない値・commit でない値（不在・tree・blob・注釈 tag）・二重指定は exit 2 で拒否'

# 証拠の不一致（統合先に無い commit・前の commit・後の commit・空 commit・別 PR の squash＝木が違う）は exit 5
for wrong_mc in "$sq_head" "$unmerged_sha" "$b0_sha" "$b1_sha" "$other_pr_sha" "$after_sha" "$empty_after_sha"; do
  rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$wrong_mc" --apply > "$T/out" 2>&1 || rc=$?
  [[ "$rc" == 5 && -d "$wt" && -d "$d" && -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/sq.log(N))" ]] \
    || fail "不一致の --merged-commit $wrong_mc で exit 5 にならない／何か消した（rc=$rc）"
done
# 作業枝の一部だけ＋手直しで木が違う squash commit も exit 5
git -C "$repo" checkout -q develop
print tampered > "$repo/x.txt"; git -C "$repo" commit -qam 'test: 木が違う手直し commit'
tampered_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" push -q origin develop
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$tampered_sha" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 5 && -d "$wt" && -d "$d" ]] || fail "木が違う commit で exit 5 にならない（rc=$rc）"
# 照合が止まったときは、この照合で確かめられない形（手で片付ける形）を案内する。本物の git では「git 2.38 以上が要る」は出さない
grep -q '手で片付ける' "$T/out" && ! grep -q '2.38 以上が要る' "$T/out" || fail '照合できないときに手で片付ける形を案内しない'
ok '証拠の不一致（統合先に無い commit・別の commit・空 commit・木が違う commit）はすべて exit 5 で保全'

# git 2.38 より前（git merge-tree --write-tree が無い）のまね: 正しい --merged-commit でも照合できない。何も消さずに exit 5 で、
# 別の文言（git 2.38 以上が要る）を出す。ほかの git の呼び出しは本物へ渡す
real_git="$(command -v git)"
oldgit_bin="$T/oldgit-bin"; mkdir -p "$oldgit_bin"
{ print -r -- '#!/bin/sh'
  print -r -- 'for a in "$@"; do [ "$a" = --write-tree ] && { echo "error: unknown option write-tree" >&2; exit 129; }; done'
  print -r -- "exec '$real_git' \"\$@\""
} > "$oldgit_bin/git"; chmod +x "$oldgit_bin/git"
rc=0; PATH="$oldgit_bin:$PATH" zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$sq_merged_sha" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 5 && -d "$wt" && -d "$d" && -z "$(print -l "$LANES_ARCHIVE_ROOT"/**/sq.log(N))" ]] || fail "古い git で squash 枝を消した／exit 5 でない（rc=$rc）"
grep -q 'git 2.38 以上が要る' "$T/out" && ! grep -q '手で片付ける' "$T/out" || fail '古い git のときに git 2.38 以上が要ると出さない'
ok '古い git（merge-tree --write-tree なし）は、正しい --merged-commit でも何も消さずに exit 5 で、git 2.38 以上が要ると出す'

# dry-run は exit 0 で何も消さない → --apply で退避・scratch・worktree・ローカル枝・リモート枝まで削除
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$sq_merged_sha" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && -d "$wt" && -d "$d" ]] || fail "squash の dry-run が失敗または削除した（rc=$rc）"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --apply --merged-commit "$sq_merged_sha" > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && ! -d "$wt" && ! -d "$d" ]] || fail "正しい --merged-commit で squash 枝を片付けない（rc=$rc）"
[[ -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/logs/sq.log(N.))" ]] || fail 'squash 後片付けで残骸を退避していない'
git -C "$repo" show-ref -q --verify refs/heads/feat/sq && fail 'squash 後にローカル枝が残った'
git --git-dir="$case_root/origin.git" show-ref -q --verify refs/heads/feat/sq && fail 'squash 後にマージ済みのリモート枝が残った'
ok 'squash マージは正しい --merged-commit で退避・scratch・worktree・ローカル枝・リモート枝をすべて片付ける'

# リモート枝に未マージの追加 commit が push されていた場合は、リモート枝は消さない
new_squash_or_rebase_env squash-remote-ahead
git -C "$repo" checkout -qb feat/sq-rem "$b0_sha"
print s1 > "$repo/sq.txt"; git -C "$repo" add sq.txt; git -C "$repo" commit -qm 'test: sq-rem 1'
git -C "$repo" checkout -q develop
git -C "$repo" merge -q --squash feat/sq-rem; git -C "$repo" commit -qm 'test: sq-rem squash'
sq_rem_mc="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" remote add origin "$case_root/origin.git"
git -C "$repo" push -q origin develop feat/sq-rem
git -C "$repo" worktree add -q "$wt" feat/sq-rem
# リモート側の feat/sq-rem だけ先に進める
git -C "$repo" checkout -qb tmp-ahead feat/sq-rem
print ahead > "$repo/ahead.txt"; git -C "$repo" add ahead.txt; git -C "$repo" commit -qm 'test: remote ahead'
ahead_remote_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" push -q origin "tmp-ahead:refs/heads/feat/sq-rem"
git -C "$repo" checkout -q develop
cd "$T"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$sq_rem_mc" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && ! -d "$wt" ]] || fail "ローカルがマージ済みなのに失敗した（rc=$rc）"
[[ "$(git --git-dir="$case_root/origin.git" rev-parse refs/heads/feat/sq-rem)" == "$ahead_remote_sha" ]] || fail '未マージ commit のあるリモート枝を消した'
ok 'リモート枝に未マージの追加 commit があれば、--merged-commit でもリモート枝は消さない'

# 2) Rebase マージ（同一行更新 + 追加ファイルの打ち消しを含む 3 commit を積み直した形）
new_squash_or_rebase_env rebase-case
git -C "$repo" checkout -qb feat/rb "$b0_sha"
print r1 > "$repo/x.txt"; print temp > "$repo/temp.txt"; git -C "$repo" add .; git -C "$repo" commit -qm 'test: rb 1'
print r2 > "$repo/x.txt"; git -C "$repo" commit -qam 'test: rb 2（同じ行を更新）'
git -C "$repo" rm -q temp.txt; git -C "$repo" commit -qm 'test: rb 3（追加したファイルを戻す）'
rb_head="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" checkout -q develop
print base1 > "$repo/base.txt"; git -C "$repo" commit -qam 'test: develop 先行'
git -C "$repo" cherry-pick "${rb_head}~2" "${rb_head}~1" "$rb_head" >/dev/null
rb_mid_sha="$(git -C "$repo" rev-parse HEAD~1)"
rb_last_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" remote add origin "$case_root/origin.git"
git -C "$repo" push -q origin develop feat/rb
git -C "$repo" worktree add -q "$wt" feat/rb
mkdir -p "$wt/logs"; print rb-log > "$wt/logs/rb.log"
d="$LANES_SCRATCH_ROOT/repo/lane-rb"; mkdir -p "$d"
printf 'worktree=%s\nlabel=lane-rb\n' "$wt" > "$d/.lane"
cd "$T"

# 引数なし・積み直し途中の commit は exit 5 で保全
rc=0; cleanup || rc=$?
[[ "$rc" == 5 && -d "$wt" && -d "$d" ]] || fail "引数なしで rebase 枝を消した（rc=$rc）"
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$rb_mid_sha" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 5 && -d "$wt" && -d "$d" ]] || fail "積み直し途中の commit で rebase 枝を消した（rc=$rc）"
# 積み直された最後の commit（大文字表記も確認）を渡せばすべて片付ける
rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "${rb_last_sha:u}" --apply > "$T/out" 2>&1 || rc=$?
[[ "$rc" == 0 && ! -d "$wt" && ! -d "$d" ]] || fail "積み直された最後の commit で rebase 枝を片付けない（rc=$rc）"
[[ -n "$(print -l "$LANES_ARCHIVE_ROOT"/**/logs/rb.log(N.))" ]] || fail 'rebase 後片付けで残骸を退避していない'
git -C "$repo" show-ref -q --verify refs/heads/feat/rb && fail 'rebase 後にローカル枝が残った'
git --git-dir="$case_root/origin.git" show-ref -q --verify refs/heads/feat/rb && fail 'rebase 後にリモート枝が残った'
ok '複数 commit の rebase マージも積み直された最後の commit で片付け、途中 commit は exit 5 で拒否'

# 3) 通常のマージ（--no-ff マージコミット と fast-forward）は、--merged-commit に実在する commit なら何を渡しても祖先として片付ける
#    （--merged-commit は祖先でない squash・rebase のときの証拠。競合を手で解いたマージ commit を渡しても止めない）
for mode in no-ff ff; do
  new_squash_or_rebase_env "normal-$mode"
  git -C "$repo" checkout -qb "feat/$mode" "$b0_sha"
  print "$mode" > "$repo/m.txt"; git -C "$repo" add m.txt; git -C "$repo" commit -qm "test: $mode"
  git -C "$repo" checkout -q develop
  if [[ "$mode" == no-ff ]]; then
    git -C "$repo" merge -q --no-ff "feat/$mode" -m "test: merge $mode"
  else
    git -C "$repo" merge -q --ff-only "feat/$mode"
  fi
  mc_norm="$(git -C "$repo" rev-parse HEAD)"
  git -C "$repo" commit -q --allow-empty -m 'test: empty after normal'
  empty_norm="$(git -C "$repo" rev-parse HEAD)"
  git -C "$repo" remote add origin "$case_root/origin.git"
  git -C "$repo" push -q origin develop "feat/$mode"
  git -C "$repo" worktree add -q "$wt" "feat/$mode"
  cd "$T"
  # no-ff は後の無関係な空 commit、ff はマージ結果そのものを渡す。どちらも祖先なので片付ける
  mc_pass="$mc_norm"; [[ "$mode" != no-ff ]] || mc_pass="$empty_norm"
  rc=0; zsh "$T/lanes/cleanup-after-merge.sh" "$wt" --merged-commit "$mc_pass" --apply > "$T/out" 2>&1 || rc=$?
  [[ "$rc" == 0 && ! -d "$wt" ]] || fail "通常マージ（$mode）を --merged-commit 付きで片付けない（rc=$rc）"
  git --git-dir="$case_root/origin.git" show-ref -q --verify "refs/heads/feat/$mode" && fail "通常マージ（$mode）のリモート枝が残った"
  ok "通常のマージ（$mode）は --merged-commit に実在する commit なら何を渡しても祖先として片付ける"
done

print -- "PASS: $count 件"
