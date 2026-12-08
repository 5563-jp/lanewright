#!/bin/zsh -f
# Gemini ランチャの回帰テスト。本物の agy と外部サービスは使わず、全データを scratch に置く。
# selftest: 構成ごと
# 構成（LANES_TOOLS、未指定なら full）に gemini が無いときは停止だけ確かめて exit 77（対象外）。
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate --keep-tools "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-/tmp}}"
[[ -d "$scratch_base" ]] || { print -u2 '一時領域の親ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-gemini.XXXXXX")"
trap 'st=$?; [[ $st -ne 0 && $st -ne 77 ]] || rm -rf -- "$T"' EXIT
export LANES_TOOLS="${LANES_TOOLS:-claude codex gemini}" LANES_CONF="$T/no-such.conf"
export LANES_SCRATCH_ROOT="$T/scratch" LANES_NOTIFY=0 GEMINI_POLL_SEC=1 GEMINI_IDLE_GRACE=1 GEMINI_IDLE_RESUME_GRACE=1 GEMINI_NOOUTPUT_SEC=20
typeset -a partial_reasons
partial_reasons=()
export GEMINI_BIN="$T/agy-stub" GEMINI_PRINT_TIMEOUT=20s
mkdir -p "$T/bin"
# push はテストの失敗にする。ほかは実物の Git で使い捨て repo を検査する（特定の失敗条件の注入にも対応）。
export GEM_TEST_GIT="$(command -v git)"
cat > "$T/bin/git" <<'SH'
#!/bin/zsh -f
sub=""; i=1
while (( i <= $# )); do
  arg="${@[i]}"
  case "$arg" in
    --) i=$((i + 1)); (( i <= $# )) && sub="${@[i]}"; break ;;
    -C|-c|--git-dir|--work-tree|--namespace|--super-prefix|--config-env|--attr-source) i=$((i + 2)) ;;
    -C*|-c*|--*=*|-*) i=$((i + 1)) ;;
    *) sub="$arg"; break ;;
  esac
done
if [[ "$sub" == push ]]; then print -r -- push >> "$GEM_TEST_PUSH"; exit 99; fi
if [[ -n "${GEM_TEST_RECORD_NOSYS:-}" && ( "$sub" == init || "$sub" == add || "$sub" == commit ) ]]; then
  print -r -- "${GIT_CONFIG_NOSYSTEM-unset}|${GIT_ALLOW_PROTOCOL-unset}" >> "$GEM_TEST_RECORD_NOSYS"
fi
if [[ -n "${GEM_TEST_FAIL_ADD_AT:-}" && " $* " == *" --pathspec-from-file=- "* ]]; then
  n=0; [[ -f "$GEM_TEST_ADD_COUNT" ]] && n="$(< "$GEM_TEST_ADD_COUNT")"
  n=$((n + 1)); print -r -- "$n" > "$GEM_TEST_ADD_COUNT"
  if [[ "$n" == "$GEM_TEST_FAIL_ADD_AT" ]]; then exit 128; fi
fi
if [[ -n "${GEM_TEST_FORCE_SWAP_DIR:-}" && " $* " == *" --force "* && " $* " == *" --pathspec-from-file=- "* ]]; then
  rm -f -- "$GEM_TEST_FORCE_SWAP_DIR"
  mkdir -p "$GEM_TEST_FORCE_SWAP_DIR"
  print -r -- '未確認の無視対象' > "$GEM_TEST_FORCE_SWAP_DIR/extra.ign"
fi
if [[ -n "${GEM_TEST_STAGE_AFTER_PRECHECK_AT:-}" && -f "${GEM_TEST_STARTED:-}" && "$sub" == status && " $* " == *" --porcelain=v1 "* ]]; then
  n=0; [[ -f "$GEM_TEST_STATUS_COUNT" ]] && n="$(< "$GEM_TEST_STATUS_COUNT")"
  n=$((n + 1)); print -r -- "$n" > "$GEM_TEST_STATUS_COUNT"
  if [[ "$n" == "$GEM_TEST_STAGE_AFTER_PRECHECK_AT" ]]; then
    print -r -- '利用者ステージ' > "$GEM_TEST_STAGE_FILE"
    "$GEM_TEST_GIT" -C "${GEM_TEST_STAGE_FILE:h}" --literal-pathspecs add -- "${GEM_TEST_STAGE_FILE:t}"
  fi
fi
if [[ "${GEM_TEST_FAIL_COMMIT:-0}" == 1 && " $* " == *" commit "* && " $* " == *" -F "* ]]; then
  exit 128
fi
exec "$GEM_TEST_GIT" "$@"
SH
chmod +x "$T/bin/git"
cat > "$T/bin/uname" <<'SH'
#!/bin/zsh -f
if [[ "$GEM_TEST_CASE" == unsupported_platform ]]; then print Linux; else exec /usr/bin/uname "$@"; fi
SH
chmod +x "$T/bin/uname"
cat > "$T/bin/date" <<'SH'
#!/bin/zsh -f
set -euo pipefail
if [[ "${GEM_TEST_CASE:-}" == active_test && $# -eq 1 && "$1" == '+%s' && "${GEM_TEST_IDLE_EPOCH:-}" == <-> ]]; then
  base="$GEM_TEST_IDLE_EPOCH"
  if [[ -f "${GEM_TEST_LOG:-}" ]] && grep -q 'agy が idle' "$GEM_TEST_LOG" 2>/dev/null; then
    if [[ ! -e "$GEM_TEST_IDLE_STEP" ]]; then
      : > "$GEM_TEST_IDLE_STEP"
      print -r -- $(( base + 10 ))
    else
      : > "$GEM_TEST_IDLE_RELEASE"
      print -r -- $(( base + 1 ))
    fi
  else
    print -r -- "$base"
  fi
  exit 0
fi
exec /bin/date "$@"
SH
chmod +x "$T/bin/date"
# 偽の npm / pnpm（依存の自動用意の呼ばれ方を記録するだけ。外へは通信しない）
for pm in npm pnpm; do
  print -r -- '#!/bin/zsh -f'$'\n''print -r -- "'"$pm"' $* @ $PWD" >> "${GEM_TEST_DEPS:-/dev/null}"' > "$T/bin/$pm"
  chmod +x "$T/bin/$pm"
done
export PATH="$T/bin:$PATH"
cat > "$GEMINI_BIN" <<'PY'
#!/usr/bin/env python3
import json, os, subprocess, sys, time
from pathlib import Path
case = os.environ['GEM_TEST_CASE']
if '--help' in sys.argv:
    print('--sandbox' if case == 'unsupported' else '--sandbox --settings')
    sys.exit(0)
started = Path(os.environ['GEM_TEST_STARTED'])
started_tmp = started.with_name(started.name + '.tmp')
started_tmp.write_text(' '.join(
    f'{k}={os.environ.get(v, "")}' for k, v in (
        ('poll', 'GEMINI_POLL_SEC'), ('idle', 'GEMINI_IDLE_GRACE'),
        ('resume', 'GEMINI_IDLE_RESUME_GRACE'), ('noout', 'GEMINI_NOOUTPUT_SEC'),
        ('timeout', 'GEMINI_PRINT_TIMEOUT'))))
os.replace(started_tmp, started)
settings = json.loads(sys.argv[sys.argv.index('--settings') + 1])
assert '--sandbox' in sys.argv
assert settings['permissions']['deny'][0] == 'mcp(*)' and len(settings['permissions']['deny']) == 30 and all(d.startswith('command(') and d.endswith(')') for d in settings['permissions']['deny'][1:])
# 作業場所の外は、スキルのフォルダを読むだけ（read_file(<フォルダ>) の並び）。書き込み・端末の許可は足さない
allow = settings['permissions']['allow']
assert isinstance(allow, list) and all(isinstance(a, str) and a.startswith('read_file(/') and a.endswith(')') for a in allow), allow
if os.environ.get('GEM_TEST_ALLOW_OUT'): Path(os.environ['GEM_TEST_ALLOW_OUT']).write_text(json.dumps(allow))
assert settings['allowNonWorkspaceAccess'] is False
assert settings['enableTerminalSandbox'] is True
assert settings['toolPermission'] == 'proceed-in-sandbox'
assert os.environ['ANTIGRAVITY_HEADLESS'] == 'true'
assert not any(k in os.environ for k in ('GEMINI_API_KEY', 'GOOGLE_API_KEY', 'AGY_ADC_AUTH'))
scr = Path(os.environ['LANES_SCRATCH'])
DROP_GIT_ENV = {
    'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR',
    'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES',
    'GIT_NAMESPACE', 'GIT_PREFIX', 'GIT_SUPER_PREFIX', 'GIT_INTERNAL_SUPER_PREFIX',
    'GIT_SHALLOW_FILE', 'GIT_GRAFT_FILE', 'GIT_REPLACE_REF_BASE',
    'GIT_NO_REPLACE_OBJECTS', 'GIT_QUARANTINE_PATH',
}
def event(value):
    print(json.dumps(value), flush=True)
def result(status='SUCCESS'):
    r = {'status':status, 'response':'検証用の応答'}
    if case == 'denied_bad_shape':
        r['denied_actions'] = {'action':'read_file'}   # 配列でない（形がおかしい）
    if case == 'denied_error_text':
        # 応答は空・error に文字がある・断られた操作あり（error で「空でない」と見なさない）
        r['response'] = ''; r['error'] = '道具の許可で断られた'; r['denied_actions'] = [{'action':'read_file'}]
    if case in ('denied_empty', 'denied_with_response', 'denied_with_change', 'denied_change_empty'):
        # 道具の許可で断られた（ヘッドレスでは承認を聞けない）。変更なし・応答なしは成功にしない
        r['denied_actions'] = [{'action':'read_file', 'display_name':'ReadFile'}]
        if case in ('denied_empty', 'denied_change_empty'): r['response'] = ''
        elif case == 'denied_with_response': r['response'] = '対象ファイルを確認します。'
    event({'event':'result', 'result':r})
def message():
    (scr/'COMMIT_MSG.txt').write_text('fix: テスト用の変更\n\n担当ファイルを修正\n')
def change():
    Path('owned.txt').write_text('更新\n')
def write_event(path):
    event({'event':'step_update', 'step_update':{'step_type':'tool', 'tool_name':'write_file',
            'tool_info':{'parameters':{'Path':path}}}})
if case == 'empty':
    sys.exit(0)
event({'event':'init'})
if case == 'active_test':
    t = int(os.environ['GEM_TEST_IDLE_EPOCH'])
    child = subprocess.Popen(
        [sys.executable, '-I', '-c',
         'import os, sys, time\nsys.stdout.buffer.write(b"1"); sys.stdout.buffer.flush()\n'
         'dl = time.monotonic() + 60\n'
         'while not os.path.exists(os.environ["GEM_TEST_IDLE_RELEASE"]):\n'
         '    if time.monotonic() >= dl: sys.exit(2)\n'
         '    time.sleep(0.05)\n'],
        stdout=subprocess.PIPE)
    assert child.stdout.read(1) == b'1'
    child.stdout.close()
    os.utime(1, (t, t))
    print('root agent idle', file=sys.stderr, flush=True)
    os.utime(2, (t, t))
    assert child.wait() == 0
    Path(os.environ['GEM_TEST_CHILD']).write_text('completed')
elif case in ('change', 'py_pinned_executable', 'push_captured', 'verify_fail', 'verify_fail_preserves_orig_head', 'prestage_reject_preserves_index', 'verify_outside_revert_staged', 'verify_staged_outside_only', 'verify_head_changed_revert_staged', 'verify_edits_allowed', 'verify_commit_fail_revert_staged', 'verify_sigterm_revert', 'verify_logdir_tamper_revert', 'verify_gitdir_pinned', 'verify_gitdir_swap_pass', 'verify_unstage_fail_note', 'stage_ignore_errors', 'submod_staged_in_verify', 'idle_change', 'idle_stale', 'error_change', 'nonzero_success', 'message_symlink', 'bad_json_change', 'noout', 'denied_with_change', 'denied_change_empty'):
    change()
    if case != 'idle_stale':
        message()
    if case == 'message_symlink':
        (scr/'COMMIT_MSG.txt').unlink()
        (scr/'COMMIT_MSG.txt').symlink_to(Path(os.environ['GEM_TEST_MSG']))
elif case == 'py_isolated_workdir':
    mark = os.environ['GEM_TEST_PY_HIJACK']
    payload = f"import builtins\nbuiltins.open({mark!r}, 'w').write('hijacked\\n')\nraise RuntimeError('worktree module imported')\n"
    for mod in ('tempfile.py', 'json.py', 'subprocess.py'):
        Path(mod).write_text(payload)
    message()
elif case in ('submod_update', 'submod_verify_fail'):
    sub_env = {k: v for k, v in os.environ.items() if k not in DROP_GIT_ENV}
    subprocess.run(['git', '-C', 'vendor/sub', 'checkout', '-q', os.environ['GEM_TEST_SUBMOD_V2']], env=sub_env, check=True)
    message()
elif case == 'verify_fail_reverts_all_staged':
    Path('owned.txt').write_text('更新\n')
    Path(':literal.txt').write_text('特殊パス更新\n')
    Path('space name.txt').unlink()
    Path('lane new.txt').write_text('レーン新規\n')
    message()
elif case == 'verify_head_committed_staged':
    Path('owned.txt').write_text('更新\n')
    Path('space name.txt').unlink()
    Path('added.txt').write_text('新規追加\n')
    Path(':literal.txt').write_text('未コミット更新\n')
    message()
elif case == 'prestage_second_add_fail':
    Path('owned.txt').unlink()
    Path('added.txt').write_text('新規追加\n')
    message()
elif case in ('nested_repo_untracked', 'nested_repo_empty', 'nested_repo_replace_tracked'):
    nested_env = {k: v for k, v in os.environ.items() if k not in DROP_GIT_ENV}
    if case == 'nested_repo_replace_tracked':
        sub = Path('owned.txt')
        sub.unlink()
        sub.mkdir()
    else:
        sub = Path('vendor/lib')
        sub.mkdir(parents=True)
    subprocess.run(['git', 'init', '--template=', '-q', '-b', 'main', str(sub)], env=nested_env, check=True)
    if case == 'nested_repo_untracked':
        subprocess.run(['git', '-C', str(sub), 'config', 'user.name', 'Test User'], env=nested_env, check=True)
        subprocess.run(['git', '-C', str(sub), 'config', 'user.email', 'you@example.com'], env=nested_env, check=True)
        (sub/'sub.txt').write_text('入れ子の内容\n')
        subprocess.run(['git', '-C', str(sub), 'add', 'sub.txt'], env=nested_env, check=True)
        subprocess.run(
            ['git', '-C', str(sub), '-c', 'commit.gpgSign=false', '-c', f'core.hooksPath={scr}/no-hooks',
             'commit', '-qm', 'test: 入れ子'],
            env=nested_env, check=True)
    message()
elif case == 'prestage_ignore_errors':
    change()
    Path('added.txt').write_text('読めない新規\n')
    os.chmod('added.txt', 0)
    message()
elif case == 'prestage_delete_ignore_errors':
    Path('owned.txt').unlink()
    Path('added.txt').write_text('読めない新規\n')
    os.chmod('added.txt', 0)
    message()
elif case == 'delete_tracked_ignored_dir':
    Path('igndir/kept.txt').unlink()
    message()
elif case in ('recreate_tracked_ignored', 'recreate_tracked_as_dir', 'stage_force_ignore_errors', 'stage_second_add_fail', 'stage_force_dir_race'):
    Path('tracked.ign').unlink()
    if Path('igndir/kept.txt').exists():
        Path('igndir/kept.txt').unlink()
    message()
elif case in ('delete_ls_files', 'idle_delete_ls_files'):
    Path('owned.txt').unlink(); message()
elif case == 'add_ls_files':
    Path('added.txt').write_text('新規追加\n'); message()
elif case in ('verify_fail_revert_staged', 'error_verify_fail_revert_staged'):
    Path('owned.txt').unlink()
    Path(':literal.txt').write_text('特殊パス更新\n')
    Path('space new.txt').write_text('空白入り新規\n')
    message()
elif case == 'staged_inside':
    Path('owned.txt').write_text('既にステージ済み\n')
    subprocess.run(['git', 'add', 'owned.txt'], check=True)
    Path('owned.txt').write_text('作業ツリー側\n')
    message()
elif case == 'ita_inside':
    Path('added.txt').write_text('ita\n')
    subprocess.run(['git', 'add', '-N', 'added.txt'], check=True)
    message()
elif case in ('outside_scope', 'staged_outside'):
    change(); Path('other.txt').write_text('範囲外\n'); message()
    if case == 'staged_outside': subprocess.run(['git','add','other.txt'],check=True)
elif case == 'literal_paths':
    Path(':literal.txt').write_text('変更\n'); Path('space name.txt').write_text('変更\n'); message()
elif case in ('directory_scope', 'existing_directory_scope'):
    Path('src').mkdir(exist_ok=True); Path('src/new.txt').write_text('変更\n'); message()
elif case == 'newfile_scope':
    Path('newfile').write_text('新規\n'); message()
elif case in ('newdir_no_slash', 'newdir_created_scope'):
    Path('newdir').mkdir(); Path('newdir/new.txt').write_text('新規\n'); message()
elif case == 'dir_symlink_scope':
    Path('dir_link').unlink(); Path('dir_link').symlink_to('src/nested'); message()
elif case == 'rename':
    Path('owned.txt').rename('renamed.txt'); message()
elif case == 'gitlink':
    # サンドボックスの外で走る git の入口（.git ファイル）の書き換えを模擬する。
    Path('.git').write_text('gitdir: ' + os.environ['GEM_TEST_OUTSIDE'] + '.gitdir\n'); change(); message()
elif case == 'head_changed':
    subprocess.run(['git','commit','--allow-empty','-qm','test: 禁止操作の模擬'],check=True)
elif case == 'tracked_log':
    Path('logs/tracked.txt').write_text('更新\n'); message()
elif case == 'symlink_change':
    Path('owned.txt').unlink(); Path('owned.txt').symlink_to(os.environ['GEM_TEST_OUTSIDE']); message()
elif case == 'plain_path':
    write_event('owned.txt'); change(); message()
elif case == 'alias':
    write_event('alias.txt')
elif case == 'outside_missing':
    write_event(os.environ['GEM_TEST_OUTSIDE'] + '.missing')
elif case == 'move_source':
    event({'event':'step_update', 'step_update':{'step_type':'tool','tool_name':'move_file',
           'tool_info':{'parameters':{'Source':os.environ['GEM_TEST_OUTSIDE'], 'Destination':'owned.txt'}}}})
elif case == 'bad_tool':
    event({'event':'step_update', 'step_update':{'step_type':'tool','tool_name':'write_file','tool_info':{}}})
elif case == 'missing_tool_name':
    event({'event':'step_update', 'step_update':{'step_type':'tool',
           'tool_info':{'parameters':{'Path':os.environ['GEM_TEST_OUTSIDE']}}}})
elif case == 'audit_injection':
    print('{broken', flush=True)
    event({'event':'result', 'result':{'status':'SUCCESS','num_turns':'0\naudit_ok=1'}})
    sys.exit(0)
elif case == 'missing_result':
    sys.exit(0)
elif case == 'invalid_utf8':
    sys.stdout.buffer.write(b'\xff\n'); sys.stdout.buffer.flush()
elif case == 'scalar':
    event([])
elif case == 'malformed_result':
    event({'event':'result', 'result':[]}); sys.exit(0)
elif case == 'scratch_links':
    # ランチャが子の後に scratch へ書くファイルを、外のファイルへの symlink にしておく（辿って上書きさせる試み）
    change(); message()
    for name in ('gemini-response.txt', 'gemini-audit.txt', 'wip.patch', 'wip.status'):
        (scr/name).unlink(missing_ok=True); (scr/name).symlink_to(os.environ['GEM_TEST_OUTSIDE'])
elif case == 'noout_links':
    change()
    for name in ('wip.patch', 'wip.status'):
        (scr/name).unlink(missing_ok=True); (scr/name).symlink_to(os.environ['GEM_TEST_OUTSIDE'])
elif case == 'log_link_idle':
    # 実行中に logs/<label>.log を外向きの symlink にして、見張りの追記を外へ向けさせる試み
    Path('logs/test.log').unlink(missing_ok=True); Path('logs/test.log').symlink_to(os.environ['GEM_TEST_OUTSIDE'])
elif case == 'retry':
    count = scr/'attempt'
    if not count.exists():
        count.write_text('1'); message()
        print('UNAVAILABLE 503',file=sys.stderr)
        result('ERROR'); sys.exit(1)
    change()
    # 再試行前に退避されたメッセージを利用せず、書かないまま終了する。
if case in ('noout', 'noout_links'):
    time.sleep(15); sys.exit(0)
result('ERROR' if case in ('idle_nochange', 'idle_change', 'idle_delete_ls_files', 'idle_stale', 'error_change', 'error_verify_fail_revert_staged', 'log_link_idle') else 'SUCCESS')
if case == 'active_test': os.utime(1, (t, t))
if case in ('idle_nochange', 'idle_change', 'idle_delete_ls_files', 'idle_stale', 'log_link_idle'):
    print('root agent idle', file=sys.stderr, flush=True); time.sleep(8)
if case in ('bad_json','bad_json_change'): print('{broken',flush=True)
if case == 'blank': print('',flush=True)
if case == 'missing_log': Path('logs/test.json').unlink()
if case in ('error_change','error_verify_fail_revert_staged','nonzero_success'): sys.exit(1)
PY
chmod +x "$GEMINI_BIN"
print -r -- '担当の修正だけを行う。' > "$T/prompt.md"
count=0

# 構成（LANES_TOOLS）に gemini が無いときは本体のテストは対象外。代わりに「run-gemini.sh が exit 2 で止まり、
# agy を起動せず .done を残す」ことだけを確かめ、終了コード 77（対象外）で終わる。
# 出力を先に変数へ受ける。パイプで grep -q に渡すと、grep が先に終わったとき書き手が SIGPIPE（読み手の終了による書き込み失敗）で
# 141 になり、pipefail 下で「gemini あり」の構成を「なし」と誤判定する
roles_env="$(LANES_CONF="$T/no-such.conf" zsh -f "$LANES_DIR/lanes-roles.sh" --env)"
if ! grep -qx 'LANES_ROLE_IMPL="claude gemini"' <<< "$roles_env"; then
  export GEM_TEST_CASE=change GEM_TEST_STARTED="$T/off-started"
  base="$T/repo-off"; repo="$T/wt-off"
  git init -q -b main "$base"; lanes_test_assert_repo "$base"
  git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm 'test: 本体の初期化'
  git -C "$base" worktree add -q -b fix/off "$repo"
  actual=0
  zsh "$LANES_DIR/run-gemini.sh" "$repo" "$T/prompt.md" off --verify 'true' --allow-path owned.txt --no-push > "$T/off.log" 2>&1 || actual=$?
  [[ "$actual" == 2 ]] || { print -u2 -- "FAIL: gemini の無い構成で exit 2 にならない（$actual）"; exit 1; }
  grep -q 'この構成では使えない' "$T/off.log" || { print -u2 -- 'FAIL: 代わりの入口を案内しない'; exit 1; }
  [[ ! -e "$GEM_TEST_STARTED" ]] || { print -u2 -- 'FAIL: gemini の無い構成で agy を起動した'; exit 1; }
  grep -q '^EXIT:2$' "$repo/logs/off.done" || { print -u2 -- 'FAIL: .done（EXIT:2）が無い'; exit 1; }
  print -r -- "ok 1 run-gemini.sh は gemini の無い構成で exit 2・agy 未起動・.done あり"
  print -r -- "SKIP: gemini の無い構成なので Gemini ランチャ本体のテストは対象外（停止の確認だけ実施）"
  exit 77
fi
fail() { print -u2 -- "FAIL: $GEM_TEST_CASE / $*（$T）"; exit 1; }
setup() {
  export GEM_TEST_CASE="$1"
  # ランチャは専用の linked worktree だけを受け付ける。本体 checkout は base、作業場所は repo。
  base="$T/repo-$1"; repo="$T/wt-$1"
  git init -q -b main "$base"; lanes_test_assert_repo "$base"
  git -C "$base" config user.name "Test User"
  git -C "$base" config user.email you@example.com
  git -C "$base" config commit.gpgSign false
  git -C "$base" config core.hooksPath "$T/no-hooks"
  git -C "$base" commit --allow-empty -qm 'test: 本体の初期化'
  git -C "$base" worktree add -q -b fix/test "$repo"
  print -r -- '元の内容' > "$repo/owned.txt"
  print -r -- '範囲外の元の内容' > "$repo/other.txt"
  print -r -- '元の内容' > "$repo/:literal.txt"
  print -r -- '元の内容' > "$repo/space name.txt"
  mkdir -p "$repo/logs"
  print -r -- '追跡ログ' > "$repo/logs/tracked.txt"
  export GEM_TEST_OUTSIDE="$T/$1-outside.txt" GEM_TEST_STARTED="$T/$1-started" GEM_TEST_CHILD="$T/$1-child"
  export GEM_TEST_MSG="$T/$1-message" GEM_TEST_PUSH="$T/$1-push" GEM_TEST_LOG="$repo/logs/test.log"
  export GEM_TEST_IDLE_EPOCH=4102444800 GEM_TEST_IDLE_STEP="$T/$1-idle-step" GEM_TEST_IDLE_RELEASE="$T/$1-idle-release"
  print -r -- '外側の内容' > "$GEM_TEST_OUTSIDE"
  print -r -- 'fix: リンク先の古い文面' > "$GEM_TEST_MSG"
  ln -s "$GEM_TEST_OUTSIDE" "$repo/alias.txt"
  git -C "$repo" add --all
  git -C "$repo" commit -qm 'test: 初期状態'
  before="$(git -C "$repo" rev-parse HEAD)"
  verify_cmd='printf verified > "$LANES_SCRATCH/verified"'
  scope=(--allow-path owned.txt)
  scratch="$LANES_SCRATCH_ROOT/${base:t}/test"
}
run() {
  local expected="$1"; shift
  local -a push_args
  push_args=(--no-push)
  # 異常終了からの救済は、既定の push 有効状態でもローカル保存だけに留まる。
  case "$GEM_TEST_CASE" in idle_change|idle_delete_ls_files|error_change|error_verify_fail_revert_staged|nonzero_success|denied_change_empty|push_captured) push_args=() ;; esac
  actual=0
  rm -f -- "$GEM_TEST_STARTED" "$GEM_TEST_STARTED.tmp"
  zsh "$LANES_DIR/run-gemini.sh" "$repo" "$T/prompt.md" test --verify "$verify_cmd" "${scope[@]}" "${push_args[@]}" "$@" > "$T/$GEM_TEST_CASE.log" 2>&1 || actual=$?
  [[ "$actual" == "$expected" ]] || fail "終了コード expected=$expected actual=$actual"
  if [[ "$GEM_TEST_CASE" == push_captured ]]; then
    [[ -f "$GEM_TEST_PUSH" ]] || fail '共通オプション付きの push が偽 Git で捕捉されなかった'
  else
    [[ ! -e "$GEM_TEST_PUSH" ]] || fail 'push が呼ばれた'
  fi
  if [[ -e "$GEM_TEST_STARTED" || ( "$expected" != 2 && "$expected" != 8 ) ]]; then
    local want_timers='poll=1 idle=1 resume=1 noout=20 timeout=20s' actual_timers=''
    case "$GEM_TEST_CASE" in
      active_test)       want_timers='poll=1 idle=10 resume=1 noout=20 timeout=20s' ;;
      noout|noout_links) want_timers='poll=1 idle=1 resume=1 noout=2 timeout=20s' ;;
    esac
    if [[ -f "$GEM_TEST_STARTED" ]]; then actual_timers="$(< "$GEM_TEST_STARTED")"; fi
    [[ "$actual_timers" == "$want_timers" ]] \
      || fail "時間の見張り値が想定と違う: actual=${actual_timers:-（未記録）} expected=$want_timers"
  fi
  count=$((count + 1)); print -r -- "ok $count $GEM_TEST_CASE EXIT:$actual"
}
unchanged() { [[ "$(git -C "$repo" rev-parse HEAD)" == "$before" ]] || fail 'commit された'; }
committed() { [[ "$(git -C "$repo" rev-parse HEAD)" != "$before" ]] || fail 'commit されなかった'; }

setup no_verify
actual=0
zsh "$LANES_DIR/run-gemini.sh" "$repo" "$T/prompt.md" test --allow-path owned.txt --no-push > "$T/no_verify.log" 2>&1 || actual=$?
[[ "$actual" == 2 && ! -e "$GEM_TEST_STARTED" ]] || fail '--verify なしで起動'
count=$((count + 1)); print -r -- "ok $count no_verify EXIT:$actual"
setup no_scope; scope=(); run 2; unchanged
setup blank_verify; verify_cmd='  '; run 2; unchanged
setup invalid_scope; scope=(--allow-path ../outside); run 2; unchanged
setup reserved_logs_scope; scope=(--allow-path logs); run 2; unchanged
grep -q -- '--allow-path が不正' "$T/reserved_logs_scope.log" && ! grep -q '末尾に / を付ける' "$T/reserved_logs_scope.log" \
  || fail 'logs に末尾 / の誤案内を出した'
# 既存のフォルダを末尾 / 無しで渡したら、agy を起動せず EXIT:2 で案内して止める（通常・--dry-run・ネスト・空フォルダとも）
for dcase in existing_dir_no_slash existing_dir_dry existing_nested_dir_no_slash existing_empty_dir_no_slash; do
  setup "$dcase"
  mkdir -p "$repo/src/nested" "$repo/empty_dir"
  print -r -- '既存' > "$repo/src/nested/f.txt"
  git -C "$repo" add --all; git -C "$repo" commit -qm 'test: 既存のフォルダ'; before="$(git -C "$repo" rev-parse HEAD)"
  case "$dcase" in
    existing_dir_no_slash)        scope=(--allow-path src); run 2 ;;
    existing_dir_dry)             scope=(--allow-path src); run 2 --dry-run ;;
    existing_nested_dir_no_slash) scope=(--allow-path src/nested); run 2 ;;
    existing_empty_dir_no_slash)  scope=(--allow-path empty_dir); run 2 ;;
  esac
  unchanged
  [[ ! -e "$GEM_TEST_STARTED" ]] || fail "$dcase: 既存のフォルダ（末尾 / 無し）で agy を起動"
  grep -q 'git が記録する綴りに合わせて末尾に / を付ける' "$T/$dcase.log" && ! grep -qF "${scope[-1]}/" "$T/$dcase.log" \
    || fail "$dcase: 末尾 / の案内が想定と違う"
  [[ "$dcase" == existing_dir_dry ]] || grep -q '^EXIT:2$' "$repo/logs/test.done" || fail "$dcase: .done（EXIT:2）が無い"
done
setup unsupported; run 2; unchanged
setup unsupported_platform; run 2; unchanged
for kind in dirty_tracked dirty_staged dirty_untracked dirty_logs; do
  setup "$kind"
  case "$kind" in
    dirty_tracked) print -r -- '前からの変更' >> "$repo/owned.txt" ;;
    dirty_staged) print -r -- '前からの変更' >> "$repo/owned.txt"; git -C "$repo" add owned.txt ;;
    dirty_untracked) print -r -- '前からの変更' > "$repo/new.txt" ;;
    dirty_logs) print -r -- '前からの変更' >> "$repo/logs/tracked.txt" ;;
  esac
  old_status="$(git -C "$repo" status --porcelain --untracked-files=all | grep -v '^?? logs/')"
  run 2; unchanged
  [[ ! -e "$GEM_TEST_STARTED" ]] || fail '開始前の変更を無視して起動'
  [[ "$(git -C "$repo" status --porcelain --untracked-files=all | grep -v '^?? logs/')" == "$old_status" ]] || fail '開始前の変更を改変'
done
setup main_checkout; repo="$base"; before="$(git -C "$repo" rev-parse HEAD)"; run 2; unchanged
[[ ! -e "$GEM_TEST_STARTED" ]] || fail '本体 checkout で agy を起動'
setup gitlink; run 4
[[ "$(git -C "$base" rev-parse fix/test)" == "$before" ]] || fail 'commit された'
[[ ! -e "$scratch/verified" ]] && grep -q 'agy の実行中に変わった' "$T/gitlink.log" || fail '.git の書き換え後に検証・git へ進んだ'
setup nochange; run 0; unchanged; [[ -f "$scratch/verified" ]] || fail '差分なしで検証を省略'
# 道具の許可で断られて変更なし（宣言の 1 行などの応答ありを含む）、または応答なしで終わったら成功にしない（EXIT:3）。
# 断られた後に別のやり方で変更とメッセージと応答を残して SUCCESS なら今までどおり成功
setup denied_empty; run 3; unchanged; [[ ! -e "$scratch/verified" ]] || fail '断られて空で終わったのに検証へ進んだ'
grep -q '道具の許可で断られて（read_file）、応答なしで終わった' "$repo/logs/test.done" \
  && grep -q '道具の許可で断られて（read_file）、応答なしで終わった' "$T/denied_empty.log" || fail '断られた理由（応答なし）が記録に無い'
setup denied_with_response; run 3; unchanged; [[ ! -e "$scratch/verified" ]] || fail '断られて変更なしで終わったのに検証へ進んだ'
grep -q '道具の許可で断られて（read_file）、変更なしで終わった' "$repo/logs/test.done" \
  && grep -q '道具の許可で断られて（read_file）、変更なしで終わった' "$T/denied_with_response.log" || fail '断られた理由（変更なし）が記録に無い'
setup denied_with_change; run 0; committed; [[ -f "$scratch/verified" ]] || fail '断られた後に変更を残したのに検証していない'
setup denied_change_empty; run 3; committed; [[ -f "$scratch/verified" ]] || fail '断られて応答なしの変更ありで救済検証していない'
grep -q '道具の許可で断られて（read_file）、応答なしで終わった.*救済 commit' "$repo/logs/test.done" || fail '断られて応答なしの救済記録が無い'
setup denied_error_text; run 3; unchanged; [[ ! -e "$scratch/verified" ]] || fail 'error の文字で、応答なしを見逃した'
setup denied_bad_shape; run 4; unchanged; [[ ! -e "$scratch/verified" ]] || fail '形のおかしい断られた操作の記録を見逃した'
# ランチャを通して、スキルのフォルダの読むだけの許可が実際に agy へ渡る（作り物のホーム。空の配列では通らない）
setup allow_e2e
EH="$T/home-e2e"; mkdir -p "$EH/.gemini/antigravity-cli/skills" "$T/e2e-real/s1"; print -r -- '# スキル' > "$T/e2e-real/s1/SKILL.md"
ln -s "$T/e2e-real/s1" "$EH/.gemini/antigravity-cli/skills/s1"
HOME="$EH" GEM_TEST_ALLOW_OUT="$T/allow_e2e.out" run 0; unchanged
want="[\"read_file($(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$T/e2e-real/s1"))\"]"
[[ "$(< "$T/allow_e2e.out")" == "$want" ]] || fail "ランチャを通した読むだけの許可が違う: $(< "$T/allow_e2e.out" 2>/dev/null)（期待: $want）"
setup nochange_verify_fail; verify_cmd='exit 9'; run 7; unchanged
git -C "$repo" diff --cached --quiet || fail 'nochange_verify_fail で index が汚れた'
setup change; run 0; committed
[[ "$(git -C "$repo" show --pretty= --name-only HEAD)" == owned.txt ]] || fail '無関係な変更を保存'
setup verify_fail; verify_cmd='exit 9'; run 7; unchanged
[[ "$(git -C "$repo" show :owned.txt)" == '元の内容' ]] && git -C "$repo" diff --cached --quiet \
  || fail 'verify_fail でランチャが入れた変更が index から戻っていない'
[[ "$(< "$repo/owned.txt")" == '更新' ]] || fail 'verify_fail で作業ツリーの変更が失われた'
setup outside_scope; run 4; unchanged
setup staged_outside; run 4; unchanged
setup verify_outside; verify_cmd='printf changed > other.txt'; run 4; unchanged
setup head_changed; run 4
# 本体の初期化・初期状態・stub の commit の 3 件だけ（ランチャが追加で保存していない）。
[[ "$(git -C "$repo" rev-list --count HEAD)" == 3 ]] || fail 'HEAD 変更後も保存した'
setup tracked_log; run 4; unchanged
setup symlink_change; run 4; unchanged
setup literal_paths; scope=(--allow-path :literal.txt --allow-path 'space name.txt'); run 0; committed
setup directory_scope; scope=(--allow-path src/); run 0; committed
setup existing_directory_scope
mkdir -p "$repo/src"; print -r -- '既存' > "$repo/src/old.txt"
git -C "$repo" add --all; git -C "$repo" commit -qm 'test: 既存の src'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path src/); run 0; committed
setup newfile_scope; scope=(--allow-path newfile); run 0; committed
setup newdir_no_slash; scope=(--allow-path newdir); run 4; unchanged
setup newdir_created_scope; scope=(--allow-path newdir --allow-path newdir/new.txt); run 0; committed
[[ "$(git -C "$repo" show --pretty= --name-only HEAD)" == newdir/new.txt ]] || fail '新規フォルダ配下の明示ファイルを保存できていない'
setup dir_symlink_scope
mkdir -p "$repo/src/nested"; print -r -- '既存' > "$repo/src/nested/f.txt"; ln -s src "$repo/dir_link"
git -C "$repo" add --all; git -C "$repo" commit -qm 'test: フォルダへのリンク'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path dir_link); run 0; committed
setup rename; scope=(--allow-path owned.txt --allow-path renamed.txt); run 0; committed
setup plain_path; run 0; committed
for kind in bad_json bad_json_change blank empty missing_log invalid_utf8 scalar malformed_result missing_result bad_tool missing_tool_name audit_injection alias outside_missing move_source; do
  setup "$kind"; run 4; unchanged; [[ ! -e "$scratch/verified" ]] || fail '監査失敗後に検証へ進んだ'
done
setup idle_nochange; run 3; unchanged; [[ ! -e "$scratch/verified" ]] || fail 'idle 差分なしを救済した'
setup idle_change; run 3; committed; [[ -f "$scratch/verified" ]] || fail '未検証の救済保存'
setup idle_stale
# 前回の同じレーンの scratch を模す。.lane（所有情報）が無い既存フォルダはランチャが他人の物とみなして使わないため、
# ランチャと同じ形（git が返す worktree の最上位を実パスにしたもの）で worktree= を書いておく
mkdir -p "$scratch"; print -r -- 'fix: 前回の文面' > "$scratch/COMMIT_MSG.txt"
print -r -- "worktree=${$(git -C "$repo" rev-parse --path-format=absolute --show-toplevel):A}" > "$scratch/.lane"
run 3; unchanged
[[ ! -e "$scratch/COMMIT_MSG.txt" ]] || fail '古いメッセージが残存'
archived=("$scratch"/COMMIT_MSG.prev-*.txt(N))
[[ ${#archived} == 1 ]] || fail '前回のメッセージが退避されていない'
setup error_change; run 3; committed
setup nonzero_success; run 3; committed
setup message_symlink; run 5; unchanged
[[ "$(git -C "$repo" show :owned.txt)" == '元の内容' ]] && git -C "$repo" diff --cached --quiet \
  && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'message_symlink で変更が index から戻っていないか作業ツリーが失われた'
setup retry; run 5; unchanged
[[ -f "$repo/logs/test.try1.json" && ! -e "$scratch/COMMIT_MSG.txt" ]] || fail '再試行の古いメッセージを再利用'
# 時計と両ログの更新時刻を同じ固定基準にそろえ、子が生きたまま idle 猶予（10 秒）超過の停止判定を 1 回通してから解放する
setup active_test; GEMINI_IDLE_GRACE=10 run 0; unchanged
[[ -f "$GEM_TEST_CHILD" ]] && grep -q 'agy が idle' "$GEM_TEST_LOG" && ! grep -q 'idle のまま' "$GEM_TEST_LOG" \
  || fail '実行中のテストを idle で停止、または idle 監視を通っていない'
# 依存の自動用意: worktree の直下・apps/*/・packages/*/ のロックファイルを見て、node_modules/.bin が無い所だけ入れる
deps_setup() {
  setup "$1"
  export GEM_TEST_DEPS="$T/$1-deps"
  print -r -- 'node_modules/' > "$repo/.gitignore"
  local d
  for d in "$@[2,-1]"; do mkdir -p "$repo/${d:h}"; print -r -- '{}' > "$repo/$d"; done
  git -C "$repo" add --all; git -C "$repo" commit -qm 'test: ロックファイル'
  before="$(git -C "$repo" rev-parse HEAD)"
}
deps_setup deps package-lock.json apps/web/package-lock.json packages/lib/package-lock.json packages/ready/package-lock.json \
  tools/deep/package-lock.json apps/web/nested/package-lock.json apps/yarnapp/yarn.lock
mkdir -p "$repo/packages/ready/node_modules/.bin"
GEM_TEST_CASE=nochange run 0; unchanged
want="npm ci --silent @ ${repo:A}
npm ci --silent @ ${repo:A}/apps/web
npm ci --silent @ ${repo:A}/packages/lib"
[[ "$(sed 's|@ /private/|@ /|' "$GEM_TEST_DEPS" | LC_ALL=C sort)" == "$(print -r -- "$want" | sed 's|@ /private/|@ /|' | LC_ALL=C sort)" ]] \
  || { cat "$GEM_TEST_DEPS" >&2; fail '依存の自動用意の場所が違う（直下・apps/*・packages/* だけ。.bin のある所と 2 段下は除く）'; }
grep -q 'yarn.lock の依存は自動では入れない.*apps/yarnapp' "$T/nochange.log" || fail 'yarn.lock だけの所の案内が無い'
deps_setup deps_pnpm pnpm-lock.yaml
GEM_TEST_CASE=nochange run 0; unchanged
grep -q '^pnpm install --frozen-lockfile --silent @ ' "$GEM_TEST_DEPS" || fail 'pnpm-lock.yaml の所で pnpm install --frozen-lockfile しない'
unset GEM_TEST_DEPS
setup noout; GEMINI_NOOUTPUT_SEC=2 run 8; unchanged
[[ -e "$scratch/wip.patch" && ! -e "$scratch/verified" ]] || fail '無出力停止で検証・保存した'
# ランチャが scratch へ書くファイル（応答本文・監査・wip.*）が外向きの symlink にされていても、外のファイルは書き換えない
outside_unchanged() { [[ "$(< "$GEM_TEST_OUTSIDE")" == '外側の内容' ]] || fail "外のファイルが書き換えられた: $*"; }
setup scratch_links; run 0; committed; outside_unchanged 'scratch の symlink を辿った'
for f in gemini-response.txt gemini-audit.txt; do [[ -f "$scratch/$f" && ! -L "$scratch/$f" ]] || fail "$f が新しい普通のファイルとして作られていない"; done
setup noout_links; GEMINI_NOOUTPUT_SEC=2 run 8; unchanged; outside_unchanged 'wip.* の symlink を辿った'
[[ -f "$scratch/wip.patch" && ! -L "$scratch/wip.patch" ]] || fail 'wip.patch が新しい普通のファイルとして作られていない'
# 実行中に logs/<label>.log を外向きの symlink にされても、見張りの追記は外へ届かず、子の後の確認で止まる（EXIT:5）
setup log_link_idle; run 5; unchanged; outside_unchanged '見張りの追記が symlink を辿った'
# 依存の導入先（packages/ など）が worktree の外を指す symlink なら、外で npm ci を動かさずに止める
setup deps_outside
export GEM_TEST_DEPS="$T/deps_outside-deps"
mkdir -p "$T/deps_outside-pkgs/lib"; print -r -- '{}' > "$T/deps_outside-pkgs/lib/package-lock.json"
ln -s "$T/deps_outside-pkgs" "$repo/packages"
git -C "$repo" add --all; git -C "$repo" commit -qm 'test: 外向きの packages'; before="$(git -C "$repo" rev-parse HEAD)"
run 2; unchanged
[[ ! -e "$GEM_TEST_DEPS" ]] || { cat "$GEM_TEST_DEPS" >&2; fail '外向きの packages/ で依存の導入を動かした'; }
grep -q '依存の導入先が worktree の外' "$T/deps_outside.log" || fail '止めた理由が出ていない'
unset GEM_TEST_DEPS
# Issue #80: 必須検証の前に許可範囲の変更を index に入れ、未 commit 時は index を現在の HEAD に戻す
setup dry_run_order
actual=0
zsh "$LANES_DIR/run-gemini.sh" "$repo" "$T/prompt.md" test --verify 'true' --allow-path owned.txt --no-push --dry-run > "$T/dry_run_order.log" 2>&1 || actual=$?
[[ "$actual" == 0 && ! -e "$GEM_TEST_STARTED" ]] || fail "dry_run_order: EXIT:$actual"
grep -q '\[dry-run\] 終了後: .*許可範囲の変更を index に入れる → 必須検証（未保存時は index を HEAD に戻す）.*commit' "$T/dry_run_order.log" \
  || fail 'dry-run の終了後手順が新しい順番（index に入れる → 必須検証（未保存時は index を HEAD に戻す） → commit）になっていない'
count=$((count + 1)); print -r -- "ok $count dry_run_order EXIT:$actual"

# Git の参照先を変える環境変数が起動時に設定されていれば、値を出さず理由（変数名）を出して EXIT:2 で止める
for gvar in GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_NAMESPACE GIT_SHALLOW_FILE GIT_GRAFT_FILE GIT_REPLACE_REF_BASE GIT_QUARANTINE_PATH; do
  setup "reject_env_${gvar:l}"
  actual=0
  env "$gvar=$T/never-print-git-redirect-secret" zsh "$LANES_DIR/run-gemini.sh" "$repo" "$T/prompt.md" test --verify 'true' --allow-path owned.txt --no-push > "$T/reject_$gvar.log" 2>&1 || actual=$?
  [[ "$actual" == 2 && ! -e "$GEM_TEST_STARTED" ]] || fail "$gvar: EXIT:2・agy 未起動になっていない（actual=$actual）"
  unchanged
  grep -qF "$gvar" "$T/reject_$gvar.log" && grep -q '^EXIT:2$' "$repo/logs/test.done" \
    || fail "$gvar: 拒否した変数名の案内または .done（EXIT:2）が無い"
  ! grep -qF 'never-print-git-redirect-secret' "$T/reject_$gvar.log" "$repo/logs/test.done" \
    || fail "$gvar: 環境変数の値が出力または .done に漏れた"
  count=$((count + 1)); print -r -- "ok $count reject_env_${gvar:l} EXIT:$actual"
done
setup reject_env_empty_index
GIT_INDEX_FILE="" run 2; unchanged
[[ ! -e "$GEM_TEST_STARTED" ]] && grep -qF 'GIT_INDEX_FILE' "$T/reject_env_empty_index.log" \
  || fail 'reject_env_empty_index: 空文字列の GIT_INDEX_FILE を拒否していない'
setup reject_env_dry_run
GIT_OBJECT_DIRECTORY="$T/never-print-dry" run 2 --dry-run; unchanged
! grep -qF 'never-print-dry' "$T/reject_env_dry_run.log" \
  || fail 'reject_env_dry_run: --dry-run 時に環境変数の値が漏れた'

# ステージ・監査の Python は固定実体の隔離モード（-I）で動き、作業ツリー直下の同名モジュール（tempfile.py 等）を読まない
setup py_isolated_workdir
export GEM_TEST_PY_HIJACK="$T/py_hijack_mark"
scope=(--allow-path tempfile.py --allow-path json.py --allow-path subprocess.py)
run 0; committed
unset GEM_TEST_PY_HIJACK
[[ ! -e "$T/py_hijack_mark" ]] || fail 'py_isolated_workdir: 作業ツリー直下の同名 Python モジュールが読み込まれた'
[[ "$(git -C "$repo" ls-tree --name-only HEAD -- json.py subprocess.py tempfile.py | wc -l | tr -d ' ')" == 3 ]] \
  || fail 'py_isolated_workdir: 同名モジュールファイルが commit されていない'

# 事前ステージ・最終ステージ・書き込み監査のいずれも、PATH の python3 ではなく LANES_PY に固定した実行ファイルを -I 付きで使う
setup py_pinned_executable
real_py="$(command -v python3)"
pinned_py="$T/pinned-python-entry"
pinned_log="$T/pinned-python.log"
cat > "$pinned_py" <<SH
#!/bin/zsh -f
if [[ "\${1:-}" == "-I" && "\${2:-}" == "-" ]]; then
  if [[ "\${3:-}" == */gemini-audit.txt ]]; then
    print -r -- "audit" >> ${(q)pinned_log}
  elif [[ "\${5:-}" == (initial|precheck|prestage|check|stage) ]]; then
    print -r -- "changes:\$5" >> ${(q)pinned_log}
  fi
fi
exec ${(q)real_py} "\$@"
SH
chmod +x "$pinned_py"
export LANES_PY_FIXED="$pinned_py"
run 0
unset LANES_PY_FIXED
committed
grep -qx 'changes:prestage' "$pinned_log" \
  && grep -qx 'changes:stage' "$pinned_log" \
  && grep -qx 'audit' "$pinned_log" \
  || fail 'py_pinned_executable: 事前ステージ・最終ステージ・書き込み監査のいずれかが固定した LANES_PY（-I）を通っていない'

# テストの偽 Git が --git-dir / --work-tree / -C / -c の後の push も捕捉する（単体と run-gemini.sh 経由の両方）
setup push_stub_unit
rm -f -- "$GEM_TEST_PUSH"
rc_p1=0; "$T/bin/git" --git-dir="$repo/.git" --work-tree="$repo" push -q origin HEAD:fix/test >/dev/null 2>&1 || rc_p1=$?
rc_p2=0; "$T/bin/git" -C "$repo" -c protocol.allow=always push origin HEAD:fix/test >/dev/null 2>&1 || rc_p2=$?
[[ "$rc_p1" == 99 && "$rc_p2" == 99 && "$(wc -l < "$GEM_TEST_PUSH" | tr -d ' ')" == 2 ]] \
  || fail "push_stub_unit: 共通オプション付きの push を偽 Git が捕捉していない（rc1=$rc_p1 rc2=$rc_p2）"
count=$((count + 1)); print -r -- "ok $count push_stub_unit"
setup push_captured; run 6; committed

ls_files_open_all='python3 -I -c "import os, subprocess; [open(os.fsdecode(p), \"rb\").close() for p in subprocess.check_output([\"git\", \"ls-files\", \"-z\"]).split(b\"\\0\") if p]"'
setup delete_ls_files; verify_cmd="$ls_files_open_all"; run 0; committed
[[ ! -e "$repo/owned.txt" ]] && ! git -C "$repo" ls-tree -r --name-only HEAD | grep -qx 'owned.txt' \
  || fail '削除したファイルが commit で消えていない'
setup idle_delete_ls_files; verify_cmd="$ls_files_open_all"; run 3; committed
! git -C "$repo" ls-tree -r --name-only HEAD | grep -qx 'owned.txt' \
  || fail '救済保存で削除したファイルが commit で消えていない'

setup add_ls_files; scope=(--allow-path added.txt); verify_cmd='git ls-files --error-unmatch added.txt >/dev/null'; run 0; committed
[[ "$(git -C "$repo" show --pretty= --name-only HEAD)" == added.txt ]] || fail '新規ファイルが commit に入っていない'

verify_check_staged_then_fail='
  ! git ls-files --error-unmatch owned.txt >/dev/null 2>&1 || exit 21
  git ls-files --error-unmatch "space new.txt" >/dev/null 2>&1 || exit 22
  ! git --literal-pathspecs diff --cached --quiet -- :literal.txt || exit 23
  : > "$LANES_SCRATCH/saw_staged"
  exit 9
'
for rv_case in verify_fail_revert_staged error_verify_fail_revert_staged; do
  setup "$rv_case"
  scope=(--allow-path owned.txt --allow-path :literal.txt --allow-path 'space new.txt')
  verify_cmd="$verify_check_staged_then_fail"
  want_rc=7; [[ "$rv_case" == error_verify_fail_revert_staged ]] && want_rc=3
  run "$want_rc"; unchanged
  [[ -f "$scratch/saw_staged" ]] || fail "$rv_case: 検証中に変更が index に入っていなかった"
  git -C "$repo" diff --cached --quiet || fail "$rv_case: ランチャが入れた変更が index から戻っていない"
  [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' && "$(git -C "$repo" show ':0::literal.txt')" == '元の内容' ]] \
    && ! git -C "$repo" ls-files --error-unmatch 'space new.txt' >/dev/null 2>&1 \
    || fail "$rv_case: index の各項目が書き換え前へ戻っていない"
  [[ ! -e "$repo/owned.txt" && "$(< "$repo/:literal.txt")" == '特殊パス更新' && "$(< "$repo/space new.txt")" == '空白入り新規' ]] \
    || fail "$rv_case: 作業ツリーの変更が保たれていない"
done

# 検証コマンドが自分でステージした変更（再更新・削除・新規追加・intent-to-add）も含め、失敗時は index が現在の HEAD に戻り作業ツリーは残る
setup verify_fail_reverts_all_staged
scope=(--allow-path owned.txt --allow-path :literal.txt --allow-path 'space name.txt' --allow-path 'lane new.txt' --allow-path vnew.txt --allow-path vita.txt)
verify_cmd='
  [[ "$(git show :owned.txt)" == "更新" ]] || exit 21
  [[ "$(git show ":0::literal.txt")" == "特殊パス更新" ]] || exit 22
  ! git ls-files --error-unmatch "space name.txt" >/dev/null 2>&1 || exit 23
  git ls-files --error-unmatch "lane new.txt" >/dev/null 2>&1 || exit 24
  printf "検証で整形\n" > owned.txt
  rm -f :literal.txt
  printf "検証新規\n" > vnew.txt
  printf "検証追加予定\n" > vita.txt
  git --literal-pathspecs add -A -- owned.txt :literal.txt vnew.txt
  git add -N -- vita.txt
  exit 9
'
run 7; unchanged
git -C "$repo" diff --cached --quiet \
  && [[ -z "$(git -C "$repo" ls-files -- 'lane new.txt' vnew.txt vita.txt)" ]] \
  && [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' && "$(git -C "$repo" show ':0::literal.txt')" == '元の内容' && "$(git -C "$repo" show ':0:space name.txt')" == '元の内容' ]] \
  || fail 'verify_fail_reverts_all_staged: 検証失敗後に index が現在の HEAD へ戻っていない'
[[ "$(< "$repo/owned.txt")" == '検証で整形' && ! -e "$repo/:literal.txt" && ! -e "$repo/space name.txt" \
   && "$(< "$repo/lane new.txt")" == 'レーン新規' && "$(< "$repo/vnew.txt")" == '検証新規' && "$(< "$repo/vita.txt")" == '検証追加予定' ]] \
  || fail 'verify_fail_reverts_all_staged: 作業ツリーの内容が変わった'
[[ ! -e "$scratch/gemini-staged.json" ]] || fail 'verify_fail_reverts_all_staged: 廃止した控えファイルが作られた'

# 失敗時の後始末は index だけを HEAD に戻し、直前のマージ等の目印（ORIG_HEAD）や MERGE_HEAD を上書き・削除しない
setup verify_fail_preserves_orig_head
git -C "$repo" checkout -qb side-merge
print -r -- '別枝の変更' > "$repo/side.txt"
git -C "$repo" add side.txt
git -C "$repo" commit -qm 'test: マージ用の別枝'
git -C "$repo" checkout -q fix/test
pre_merge_head="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" merge -q --no-ff side-merge -m 'test: 直前のマージ'
before="$(git -C "$repo" rev-parse HEAD)"
orig_head_before="$(git -C "$repo" rev-parse ORIG_HEAD)"
[[ "$orig_head_before" == "$pre_merge_head" && "$orig_head_before" != "$before" ]] \
  || fail 'verify_fail_preserves_orig_head: 前提の ORIG_HEAD がマージ前の HEAD を指していない'
orig_gitdir="$(git -C "$repo" rev-parse --path-format=absolute --git-dir)"
verify_cmd="printf '%s\n' ${(q)pre_merge_head} > ${(q)orig_gitdir}/MERGE_HEAD && exit 9"
run 7; unchanged
[[ "$(git -C "$repo" rev-parse ORIG_HEAD)" == "$orig_head_before" ]] \
  && [[ -f "$orig_gitdir/MERGE_HEAD" && "$(< "$orig_gitdir/MERGE_HEAD")" == "$pre_merge_head" ]] \
  || fail 'verify_fail_preserves_orig_head: 後始末が ORIG_HEAD または MERGE_HEAD を書き換えた'
rm -f -- "$orig_gitdir/MERGE_HEAD"
git -C "$repo" diff --cached --quiet \
  && [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' && "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'verify_fail_preserves_orig_head: index が HEAD に戻っていないか作業ツリーの変更が失われた'

# 検証側が削除をステージした後に git commit が失敗した場合も、index は現在の HEAD に戻り作業ツリーの変更は残る
setup verify_commit_fail_revert_staged
scope=(--allow-path owned.txt --allow-path 'space name.txt')
verify_cmd='rm -f "space name.txt" && git add -u -- "space name.txt"'
GEM_TEST_FAIL_COMMIT=1 run 5; unchanged
git -C "$repo" diff --cached --quiet \
  && [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' && "$(git -C "$repo" show ':0:space name.txt')" == '元の内容' ]] \
  && [[ "$(< "$repo/owned.txt")" == '更新' && ! -e "$repo/space name.txt" ]] \
  || fail 'verify_commit_fail_revert_staged: commit 失敗後に index が HEAD へ戻っていないか作業ツリーが崩れた'

setup verify_outside_revert_staged; verify_cmd='! git diff --cached --quiet -- owned.txt && printf changed > other.txt'; run 4; unchanged
git -C "$repo" diff --cached --quiet && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'verify_outside_revert_staged: 検証後の範囲外停止で index が戻っていないか作業ツリーが消えた'

setup verify_staged_outside_only; verify_cmd='printf changed > other.txt && git add other.txt'; run 4; unchanged
git -C "$repo" diff --cached --quiet \
  && [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' && "$(git -C "$repo" show :other.txt)" == '範囲外の元の内容' ]] \
  && [[ "$(< "$repo/owned.txt")" == '更新' && "$(< "$repo/other.txt")" == 'changed' ]] \
  || fail 'verify_staged_outside_only: 範囲外ステージ停止で index が HEAD へ戻っていないか作業ツリーが崩れた'

setup verify_head_changed_revert_staged; verify_cmd='git commit --only --allow-empty -qm "test: 検証中の HEAD 変更"'; run 4
[[ "$(git -C "$repo" rev-list --count HEAD)" == 3 ]] || fail 'verify_head_changed_revert_staged: HEAD 変更後に保存した'
git -C "$repo" diff --cached --quiet && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'verify_head_changed_revert_staged: 空 commit での HEAD 変更停止で未取り込みのステージが戻っていない'

# 検証が実際に変更（更新・削除・新規）を commit したとき、その commit に入った項目は逆向きにならず、未 commit のステージ項目だけが戻る
setup verify_head_committed_staged
scope=(--allow-path owned.txt --allow-path 'space name.txt' --allow-path added.txt --allow-path :literal.txt)
verify_cmd='git commit --only -qm "test: 検証中の実 commit" -- owned.txt "space name.txt" added.txt'
run 4
[[ "$(git -C "$repo" rev-list --count HEAD)" == 3 ]] || fail 'verify_head_committed_staged: HEAD 変更後に保存した'
git -C "$repo" diff --cached --quiet || fail 'verify_head_committed_staged: 検証中の commit を逆向きにステージしたか未取り込み分が残った'
[[ "$(git -C "$repo" show HEAD:owned.txt)" == '更新' && "$(git -C "$repo" show HEAD:added.txt)" == '新規追加' ]] \
  && ! git -C "$repo" ls-tree -r --name-only HEAD | grep -qx 'space name.txt' \
  && [[ "$(< "$repo/:literal.txt")" == '未コミット更新' ]] \
  || fail 'verify_head_committed_staged: commit 済み内容または未 commit の作業ツリーが崩れた'

# 途中終了（シグナル SIGTERM、および logs/ 差し替え検出による exit 5）でも事前ステージが戻る
setup verify_sigterm_revert
verify_cmd='
  [[ "$(git show :owned.txt)" == "更新" ]] || exit 21
  : > "$LANES_SCRATCH/saw_staged"
  lpid="$(sed -n "s/^pid=//p" logs/test.pid | head -1)"
  kill -TERM "$lpid"
'
run 143; unchanged
[[ -f "$scratch/saw_staged" ]] && grep -q 'SIGTERM' "$repo/logs/test.done" \
  || fail 'verify_sigterm_revert: 事前ステージ後の SIGTERM 終了になっていない'
git -C "$repo" diff --cached --quiet && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'verify_sigterm_revert: SIGTERM 途中終了で index が戻っていないか作業ツリーが消えた'

setup verify_logdir_tamper_revert
verify_cmd='
  [[ "$(git show :owned.txt)" == "更新" ]] || exit 21
  : > "$LANES_SCRATCH/saw_staged"
  ln -s "$GEM_TEST_OUTSIDE" logs/tamper_link
'
run 5; unchanged; outside_unchanged 'logs/ 差し替え時の途中終了で外へ書いた'
[[ -f "$scratch/saw_staged" && ! -e "$repo/logs/test.done" ]] \
  || fail 'verify_logdir_tamper_revert: 差し替えられた logs/ に .done を書いた'
git -C "$repo" diff --cached --quiet && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'verify_logdir_tamper_revert: logs/ 差し替え途中終了で index が戻っていない'

# 検証中に作業ツリーの .git が別リポを指すように変わっても、起動時に確定した Git 管理領域だけを戻す
setup verify_gitdir_pinned
other_repo="$T/other-pinned-repo"
git init -q -b main "$other_repo"; lanes_test_assert_repo "$other_repo"
git -C "$other_repo" config user.name "Test User"; git -C "$other_repo" config user.email you@example.com
git -C "$other_repo" config commit.gpgSign false
print -r -- '別リポ初期' > "$other_repo/owned.txt"
git -C "$other_repo" add owned.txt; git -C "$other_repo" commit -qm 'test: 別リポ'
print -r -- '別リポステージ済み' > "$other_repo/owned.txt"; git -C "$other_repo" add owned.txt
orig_gitdir="$(git -C "$repo" rev-parse --path-format=absolute --git-dir)"
other_gitdir="$(git -C "$other_repo" rev-parse --path-format=absolute --git-dir)"
verify_cmd="printf 'gitdir: %s\n' ${(q)other_gitdir} > .git && exit 9"
run 7
[[ "$(git -C "$other_repo" show :owned.txt)" == '別リポステージ済み' ]] \
  || fail 'verify_gitdir_pinned: 別リポの index を書き換えた'
git --git-dir="$orig_gitdir" --work-tree="$repo" diff --cached --quiet \
  || fail 'verify_gitdir_pinned: 起動時の Git 管理領域の index が戻っていない'

# 検証中に .git が別リポへ差し替えられた後、検証コマンドが exit 0 で成功しても EXIT:4 で拒否し、どちらのリポにも commit しない
setup verify_gitdir_swap_pass
other_repo2="$T/other-swap-pass-repo"
git init -q -b main "$other_repo2"; lanes_test_assert_repo "$other_repo2"
git -C "$other_repo2" config user.name "Test User"; git -C "$other_repo2" config user.email you@example.com
git -C "$other_repo2" config commit.gpgSign false
print -r -- '別リポ初期' > "$other_repo2/owned.txt"
git -C "$other_repo2" add owned.txt; git -C "$other_repo2" commit -qm 'test: 別リポ'
other_before2="$(git -C "$other_repo2" rev-parse HEAD)"
print -r -- '別リポステージ済み' > "$other_repo2/owned.txt"; git -C "$other_repo2" add owned.txt
orig_gitdir2="$(git -C "$repo" rev-parse --path-format=absolute --git-dir)"
other_gitdir2="$(git -C "$other_repo2" rev-parse --path-format=absolute --git-dir)"
verify_cmd="printf 'gitdir: %s\n' ${(q)other_gitdir2} > .git"
run 4
[[ "$(git --git-dir="$orig_gitdir2" rev-parse HEAD)" == "$before" ]] \
  && [[ "$(git -C "$other_repo2" rev-parse HEAD)" == "$other_before2" ]] \
  || fail 'verify_gitdir_swap_pass: .git 差し替え後にいずれかのリポジトリへ commit された'
[[ "$(git -C "$other_repo2" show :owned.txt)" == '別リポステージ済み' ]] \
  || fail 'verify_gitdir_swap_pass: 別リポの index を書き換えた'
git --git-dir="$orig_gitdir2" --work-tree="$repo" diff --cached --quiet \
  && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'verify_gitdir_swap_pass: 起動時の Git 管理領域の index が戻っていないか作業ツリーが崩れた'
grep -qF '検証中に .git ファイルが変わった' "$repo/logs/test.done" \
  || fail 'verify_gitdir_swap_pass: .git 変更検出の理由が .done に無い'

# 戻しに失敗したときは、値や中身を出さずに note と標準エラーへ記録する
setup verify_unstage_fail_note
orig_gitdir="$(git -C "$repo" rev-parse --path-format=absolute --git-dir)"
verify_cmd=": > ${(q)orig_gitdir}/index.lock && exit 9"
run 7
rm -f -- "$orig_gitdir/index.lock"
unchanged
grep -qF 'index の戻しに失敗' "$repo/logs/test.done" \
  && grep -qF 'index の戻しに失敗' "$T/verify_unstage_fail_note.log" \
  || fail 'verify_unstage_fail_note: 戻し失敗が note と標準エラーに記録されていない'

setup verify_edits_allowed; verify_cmd='! git diff --cached --quiet -- owned.txt && printf "整形済み\n" > owned.txt'; run 0; committed
[[ "$(git -C "$repo" show HEAD:owned.txt)" == '整形済み' ]] || fail '検証コマンドが許可範囲内を書き換えた差分が commit に入っていない'

setup staged_inside; run 4; unchanged
[[ ! -e "$scratch/verified" ]] || fail '検証前の index に変更がある前提崩れで検証へ進んだ'
[[ "$(git -C "$repo" show :owned.txt)" == '既にステージ済み' && "$(< "$repo/owned.txt")" == '作業ツリー側' ]] \
  || fail '前提崩れ時に既存の index または作業ツリーを書き換えた'

setup ita_inside; scope=(--allow-path added.txt); run 4; unchanged
[[ ! -e "$scratch/verified" ]] || fail '検証前の intent-to-add を検出せず検証へ進んだ'

# 最初の範囲検査（precheck）の後・事前ステージ（prestage）の git add 開始前に別処理がファイルをステージして止まったときは、利用者の index を戻さない
setup prestage_reject_preserves_index
export GEM_TEST_STATUS_COUNT="$T/prestage_reject_status_count"
export GEM_TEST_STAGE_AFTER_PRECHECK_AT=2
export GEM_TEST_STAGE_FILE="$repo/:literal.txt"
scope=(--allow-path owned.txt --allow-path :literal.txt)
run 4; unchanged
unset GEM_TEST_STATUS_COUNT GEM_TEST_STAGE_AFTER_PRECHECK_AT GEM_TEST_STAGE_FILE
[[ ! -e "$scratch/verified" ]] || fail 'prestage_reject_preserves_index: 前提違反後に検証へ進んだ'
[[ "$(git -C "$repo" show ':0::literal.txt')" == '利用者ステージ' ]] \
  && [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' ]] \
  && [[ "$(< "$repo/owned.txt")" == '更新' ]] \
  || fail 'prestage_reject_preserves_index: 書き込み前の拒否で利用者がステージしたファイルが取り消されたか作業ツリーが崩れた'
grep -q 'index に開始時以外の変更がある' "$T/prestage_reject_preserves_index.log" \
  || fail 'prestage_reject_preserves_index: 事前ステージの前提違反理由が出ていない'

# 未追跡の入れ子のリポジトリが許可範囲にあれば、黙って読み飛ばさず検証の前に理由を出して止める（隔離用の GIT_CONFIG_NOSYSTEM 等は保つ）
for nrcase in nested_repo_untracked nested_repo_empty; do
  setup "$nrcase"
  scope=(--allow-path vendor/)
  export GEM_TEST_RECORD_NOSYS="$T/$nrcase-nosys.log"
  run 4
  unset GEM_TEST_RECORD_NOSYS
  [[ -s "$T/$nrcase-nosys.log" ]] && ! grep -vx '1|file' "$T/$nrcase-nosys.log" >/dev/null \
    || fail "$nrcase: 入れ子リポジトリ作成時に GIT_CONFIG_NOSYSTEM=1 / GIT_ALLOW_PROTOCOL=file が維持されていない"
  [[ -d "$repo/vendor/lib/.git" ]] || fail "$nrcase: 入れ子のリポジトリ（vendor/lib/.git）ができていない"
  lanes_test_assert_repo "$repo/vendor/lib"
  unchanged
  git -C "$repo" diff --cached --quiet || fail "$nrcase: 外側の index が書き換えられた"
  if [[ "$nrcase" == nested_repo_untracked ]]; then
    git -C "$repo/vendor/lib" rev-parse --verify -q HEAD >/dev/null || fail "$nrcase: 入れ子のリポジトリに commit が無い"
  else
    ! git -C "$repo/vendor/lib" rev-parse --verify -q HEAD >/dev/null 2>&1 || fail "$nrcase: 空の入れ子リポジトリに commit がある"
  fi
  [[ ! -e "$scratch/verified" ]] || fail "$nrcase: 入れ子のリポジトリで検証へ進んだ"
  grep -q '未追跡の入れ子のリポジトリ' "$T/$nrcase.log" || fail "$nrcase: 入れ子のリポジトリで止めた理由が出ていない"
done
setup nested_repo_replace_tracked
scope=(--allow-path owned.txt --allow-path owned.txt/)
export GEM_TEST_RECORD_NOSYS="$T/nested_repo_replace_tracked-nosys.log"
run 4
unset GEM_TEST_RECORD_NOSYS
[[ -s "$T/nested_repo_replace_tracked-nosys.log" ]] && ! grep -vx '1|file' "$T/nested_repo_replace_tracked-nosys.log" >/dev/null \
  || fail 'nested_repo_replace_tracked: 入れ子リポジトリ作成時に GIT_CONFIG_NOSYSTEM=1 / GIT_ALLOW_PROTOCOL=file が維持されていない'
[[ -d "$repo/owned.txt/.git" ]] || fail 'nested_repo_replace_tracked: 入れ子のリポジトリ（owned.txt/.git）ができていない'
lanes_test_assert_repo "$repo/owned.txt"
unchanged
git -C "$repo" diff --cached --quiet || fail 'nested_repo_replace_tracked: 外側の index が書き換えられた'
[[ ! -e "$scratch/verified" ]] && grep -q '未追跡の入れ子のリポジトリ' "$T/nested_repo_replace_tracked.log" \
  || fail 'nested_repo_replace_tracked: 追跡ファイルを置き換えた入れ子リポジトリで検証前に理由を出して止まっていない'

# 複数回の git add のうち 2 回目だけが失敗したとき、1 回目で入れた分も同じ仕組みで戻る（検証前・保存直前の両方）
setup prestage_second_add_fail
export GEM_TEST_ADD_COUNT="$T/prestage_add_count"
scope=(--allow-path owned.txt --allow-path added.txt)
GEM_TEST_FAIL_ADD_AT=2 run 4; unchanged
unset GEM_TEST_ADD_COUNT
[[ ! -e "$scratch/verified" ]] || fail 'prestage_second_add_fail: 検証前ステージ失敗後に検証へ進んだ'
git -C "$repo" diff --cached --quiet && [[ "$(git -C "$repo" show :owned.txt)" == '元の内容' ]] \
  || fail 'prestage_second_add_fail: 2 回目の git add 失敗時に 1 回目の削除が戻っていない'
[[ ! -e "$repo/owned.txt" && "$(< "$repo/added.txt")" == '新規追加' ]] \
  || fail 'prestage_second_add_fail: 作業ツリーの変更が失われた'

setup stage_second_add_fail
print -rl -- '*.ign' > "$repo/.gitignore"
print -r -- '初期の追跡ファイル' > "$repo/tracked.ign"
git -C "$repo" add -f .gitignore tracked.ign
git -C "$repo" commit -qm 'test: 追跡済みの無視ファイル'; before="$(git -C "$repo" rev-parse HEAD)"
export GEM_TEST_ADD_COUNT="$T/stage_add_count"
scope=(--allow-path tracked.ign --allow-path added.txt)
verify_cmd='printf "検証追加\n" > added.txt && printf "再生成\n" > tracked.ign'
# 1 回目 = prestage の削除 (-u)、2 回目 = stage の通常追加 (-A)、3 回目 = stage の強制再追加 (-A --force) を失敗させる
GEM_TEST_FAIL_ADD_AT=3 run 4; unchanged
unset GEM_TEST_ADD_COUNT
git -C "$repo" diff --cached --quiet && [[ "$(git -C "$repo" show :tracked.ign)" == '初期の追跡ファイル' ]] \
  && [[ -z "$(git -C "$repo" ls-files -- added.txt)" ]] \
  || fail 'stage_second_add_fail: 保存直前の 2 回目の git add 失敗時に先行ステージが戻っていない'

# --force で確認済みのファイル以外（直前に置き換わった同名フォルダ配下の無視対象）が入ったら戻して EXIT:4 で止める
setup stage_force_dir_race
print -rl -- '*.ign' > "$repo/.gitignore"
print -r -- '初期の追跡ファイル' > "$repo/tracked.ign"
git -C "$repo" add -f .gitignore tracked.ign
git -C "$repo" commit -qm 'test: --force フォルダ置換レース前提'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path tracked.ign --allow-path tracked.ign/)
verify_cmd='printf "再生成\n" > tracked.ign'
GEM_TEST_FORCE_SWAP_DIR="$repo/tracked.ign" run 4; unchanged
git -C "$repo" diff --cached --quiet \
  && ! git -C "$repo" ls-files | grep -q '^tracked\.ign/' \
  && [[ "$(git -C "$repo" show :tracked.ign)" == '初期の追跡ファイル' ]] \
  || fail 'stage_force_dir_race: --force で混入した未確認ファイルと事前ステージが戻っていない'
grep -q 'ステージ結果が確認済みの対象と一致しない' "$T/stage_force_dir_race.log" \
  || fail 'stage_force_dir_race: 一致確認での停止理由が出ていない'

# add.ignoreErrors=true 設定時でも読めないファイルがあれば部分ステージせず止まり、先行分も戻る。
# 読めなくするのは chmod 000 なので、それでも読める（root など）環境では理由を出して省略する
unread_probe="$T/unreadable-probe"
print -r -- x > "$unread_probe"; chmod 000 "$unread_probe"
if [[ -r "$unread_probe" ]]; then
  partial_reasons+=("読み取りの権限を外しても読める（root など）ため、chmod 000 で読めないファイルを作る確かめを省略")
else
  setup prestage_ignore_errors
  git -C "$repo" config add.ignoreErrors true
  git -C "$repo" config add.ignore-errors true
  scope=(--allow-path owned.txt --allow-path added.txt)
  run 4
  chmod 644 "$repo/added.txt" 2>/dev/null || true
  unchanged
  [[ ! -e "$scratch/verified" ]] || fail 'prestage_ignore_errors: 検証前ステージ失敗後に検証へ進んだ'
  git -C "$repo" diff --cached --quiet || fail 'prestage_ignore_errors: add.ignoreErrors=true で部分的に index へ入った'

  setup prestage_delete_ignore_errors
  git -C "$repo" config add.ignoreErrors true
  scope=(--allow-path owned.txt --allow-path added.txt)
  run 4
  chmod 644 "$repo/added.txt" 2>/dev/null || true
  unchanged
  [[ ! -e "$scratch/verified" ]] || fail 'prestage_delete_ignore_errors: 検証前ステージ失敗後に検証へ進んだ'
  git -C "$repo" diff --cached --quiet || fail 'prestage_delete_ignore_errors: 削除と読めない新規が混ざるときに削除が残った'

  setup stage_ignore_errors
  git -C "$repo" config add.ignoreErrors true
  scope=(--allow-path owned.txt --allow-path added.txt --allow-path unreadable.txt)
  verify_cmd='printf "検証追加\n" > added.txt && printf "読めない\n" > unreadable.txt && chmod 000 unreadable.txt'
  run 4
  chmod 644 "$repo/unreadable.txt" 2>/dev/null || true
  unchanged
  git -C "$repo" diff --cached --quiet \
    && [[ -z "$(git -C "$repo" ls-files -- added.txt unreadable.txt)" ]] \
    || fail 'stage_ignore_errors: 保存直前ステージ失敗後に index が戻っていない'

  setup stage_force_ignore_errors
  print -rl -- '*.ign' > "$repo/.gitignore"
  print -r -- '初期の追跡ファイル' > "$repo/tracked.ign"
  git -C "$repo" add -f .gitignore tracked.ign
  git -C "$repo" commit -qm 'test: 追跡済みの無視ファイル'; before="$(git -C "$repo" rev-parse HEAD)"
  git -C "$repo" config add.ignoreErrors true
  scope=(--allow-path tracked.ign --allow-path added.txt)
  verify_cmd='printf "検証追加\n" > added.txt && printf "読めない再生成\n" > tracked.ign && chmod 000 tracked.ign'
  run 4
  chmod 644 "$repo/tracked.ign" 2>/dev/null || true
  unchanged
  git -C "$repo" diff --cached --quiet \
    && [[ -z "$(git -C "$repo" ls-files -- added.txt)" ]] \
    && [[ "$(git -C "$repo" show :tracked.ign)" == '初期の追跡ファイル' ]] \
    || fail 'stage_force_ignore_errors: 通常追加と --force 追加が混ざるときの失敗後に index が戻っていない'
fi
rm -f -- "$unread_probe"

# 起動時の HEAD で追跡していたファイルをレーンが消し、検証が同じ場所に作り直した場合は保存でき、未追跡の無視対象は入らない
setup recreate_tracked_ignored
mkdir -p "$repo/igndir"
print -rl -- '*.ign' 'igndir/' > "$repo/.gitignore"
print -r -- '元の追跡1' > "$repo/tracked.ign"
print -r -- '元の追跡2' > "$repo/igndir/kept.txt"
git -C "$repo" add -f .gitignore tracked.ign igndir/kept.txt
git -C "$repo" commit -qm 'test: 追跡済みの無視対象'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path tracked.ign --allow-path untracked.ign --allow-path igndir/)
verify_cmd='
  ! git ls-files --error-unmatch tracked.ign >/dev/null 2>&1 || exit 31
  ! git ls-files --error-unmatch igndir/kept.txt >/dev/null 2>&1 || exit 32
  mkdir -p igndir
  printf "再生成1\n" > tracked.ign
  printf "再生成2\n" > igndir/kept.txt
  printf "未追跡無視1\n" > untracked.ign
  printf "未追跡無視2\n" > igndir/untracked.txt
'
run 0; committed
[[ "$(git -C "$repo" show HEAD:tracked.ign)" == '再生成1' && "$(git -C "$repo" show HEAD:igndir/kept.txt)" == '再生成2' ]] \
  || fail 'recreate_tracked_ignored: 削除後に再生成された追跡ファイルが保存されていない'
! git -C "$repo" ls-tree -r --name-only HEAD | grep -qxE 'untracked\.ign|igndir/untracked\.txt' \
  || fail 'recreate_tracked_ignored: 起動時に追跡していなかった無視対象のファイルまで保存された'

# 無視の設定に当たるフォルダの中の追跡済みファイルを消し、空のフォルダが残っていても削除が保存される
setup delete_tracked_ignored_dir
mkdir -p "$repo/igndir"
print -rl -- 'igndir/' > "$repo/.gitignore"
print -r -- '元の追跡' > "$repo/igndir/kept.txt"
git -C "$repo" add -f .gitignore igndir/kept.txt
git -C "$repo" commit -qm 'test: 無視フォルダ内の追跡ファイル'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path igndir/)
verify_cmd='true'
run 0; committed
[[ -d "$repo/igndir" && ! -e "$repo/igndir/kept.txt" ]] \
  && ! git -C "$repo" ls-tree -r --name-only HEAD | grep -qx 'igndir/kept.txt' \
  || fail 'delete_tracked_ignored_dir: 空の無視フォルダを残した削除が commit に入っていない'

setup recreate_tracked_as_dir
print -rl -- 'tracked.ign' '*.ign' > "$repo/.gitignore"
print -r -- '元の追跡ファイル' > "$repo/tracked.ign"
git -C "$repo" add -f .gitignore tracked.ign
git -C "$repo" commit -qm 'test: ファイルからフォルダへの置き換え前提'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path tracked.ign --allow-path tracked.ign/)
verify_cmd='mkdir -p tracked.ign && printf "フォルダ内の無視対象\n" > tracked.ign/inner.ign'
run 0; committed
! git -C "$repo" ls-tree -r --name-only HEAD | grep -q '^tracked\.ign' \
  || fail 'recreate_tracked_as_dir: 削除されたファイルの削除が保存されていない、または同名フォルダ内の無視ファイルが混入した'

# 作業ツリーに差の無い追跡済みサブモジュールのステージ済み更新を、最終ステージの一致確認で不一致にしない（初期化済み・未初期化の両方）
submod_src="$T/submod-src"
git init -q -b main "$submod_src"; lanes_test_assert_repo "$submod_src"
git -C "$submod_src" config user.name "Test User"; git -C "$submod_src" config user.email you@example.com
git -C "$submod_src" config commit.gpgSign false
print -r -- 'v1' > "$submod_src/sub.txt"; git -C "$submod_src" add sub.txt; git -C "$submod_src" commit -qm 'test: sub v1'
sub_v1="$(git -C "$submod_src" rev-parse HEAD)"
print -r -- 'v2' > "$submod_src/sub.txt"; git -C "$submod_src" add sub.txt; git -C "$submod_src" commit -qm 'test: sub v2'
sub_v2="$(git -C "$submod_src" rev-parse HEAD)"

setup submod_update
git -C "$repo" submodule add -q "$submod_src" vendor/sub
git -C "$repo/vendor/sub" checkout -q "$sub_v1"
git -C "$repo" add -A; git -C "$repo" commit -qm 'test: サブモジュール追加'; before="$(git -C "$repo" rev-parse HEAD)"
export GEM_TEST_SUBMOD_V2="$sub_v2"
scope=(--allow-path vendor/)
verify_cmd='[[ "$(git rev-parse :vendor/sub)" == "$GEM_TEST_SUBMOD_V2" ]]'
run 0; committed
[[ "$(git -C "$repo" rev-parse HEAD:vendor/sub)" == "$sub_v2" ]] \
  || fail 'submod_update: 追跡済みサブモジュールの更新が commit されていない'

setup submod_verify_fail
git -C "$repo" submodule add -q "$submod_src" vendor/sub
git -C "$repo/vendor/sub" checkout -q "$sub_v1"
git -C "$repo" add -A; git -C "$repo" commit -qm 'test: サブモジュール失敗戻し前提'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path vendor/)
verify_cmd='[[ "$(git rev-parse :vendor/sub)" == "$GEM_TEST_SUBMOD_V2" ]] && exit 9'
run 7; unchanged
grep -qF '検証が失敗（EXIT:9）' "$repo/logs/test.done" \
  && grep -qF 'EXIT:9（' "$repo/logs/test.evidence.md" \
  || fail 'submod_verify_fail: 検証結果に EXIT:9 が残っていない'
git -C "$repo" diff --cached --quiet \
  && [[ "$(git -C "$repo/vendor/sub" rev-parse HEAD)" == "$sub_v2" ]] \
  || fail 'submod_verify_fail: 検証失敗時に親 index が戻っていないか作業ツリー側のサブモジュール HEAD が失われた'

setup submod_staged_in_verify
mkdir -p "$repo/vendor/sub"
git -C "$repo" update-index --add --cacheinfo "160000,$sub_v1,vendor/sub"
git -C "$repo" commit -qm 'test: 未初期化 gitlink 追加'; before="$(git -C "$repo" rev-parse HEAD)"
scope=(--allow-path owned.txt --allow-path vendor/)
verify_cmd='git update-index --cacheinfo "160000,$GEM_TEST_SUBMOD_V2,vendor/sub"'
run 0; committed
unset GEM_TEST_SUBMOD_V2
[[ "$(git -C "$repo" show HEAD:owned.txt)" == '更新' && "$(git -C "$repo" rev-parse HEAD:vendor/sub)" == "$sub_v2" ]] \
  || fail 'submod_staged_in_verify: 未初期化サブモジュールのステージ済み更新が最終ステージで不一致になった'
# 読むだけの許可（lanes_gemini_read_allow）: 作り物のホームで、スキルの形をした実体のフォルダだけが入る
H="$T/home"; SK="$H/.gemini/antigravity-cli/skills"; RL="$T/real"
mkdir -p "$SK" "$RL/good" "$RL/nofile" "$RL/a(b)" "$H/.gemini" "$T/wtparent/wt"
for d in "$RL/good" "$RL/a(b)" "$H" "$T/wtparent"; do print -r -- '# スキル' > "$d/SKILL.md"; done
ln -s "$RL/good" "$SK/good"; ln -s "$RL/good" "$SK/dup"; ln -s "$RL/nofile" "$SK/nofile"; ln -s "$H" "$SK/tohome"
ln -s / "$SK/toroot"; ln -s "$RL/a(b)" "$SK/paren"; ln -s "$H/.gemini" "$SK/togem"; ln -s "$T/wtparent" "$SK/towt"
print -r -- '# スキル' > "$H/.gemini/SKILL.md"
# agy の設定のフォルダ・スキルのフォルダそのもの・~/.gemini の中のスキル以外・大文字小文字を変えたホームは入れない。スキルのフォルダの中の実体のフォルダは入れる
mkdir -p "$H/.gemini/other" "$SK/inner"
for d in "$H/.gemini/antigravity-cli" "$SK" "$H/.gemini/other" "$SK/inner"; do print -r -- '# スキル' > "$d/SKILL.md"; done
ln -s "$H/.gemini/antigravity-cli" "$SK/toagy"; ln -s "$SK" "$SK/toskills"; ln -s "$H/.gemini/other" "$SK/toother"
ln -s "${H:u}" "$SK/tocase"
got="$(HOME="$H" zsh -fc 'source "$1/_common.sh" >/dev/null 2>&1; lanes_gemini_read_allow "$2"' _ "$LANES_DIR" "$T/wtparent/wt")"
want="[\"read_file($(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$RL/good"))\",\"read_file($(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$SK/inner"))\"]"
[[ "$got" == "$want" ]] || { GEM_TEST_CASE=read_allow; fail "読むだけの許可が違う: $got（期待: $want）"; }
count=$((count + 1)); print -r -- "ok $count read_allow（スキルの形の実体だけ・ホーム・/・~/.gemini・作業ツリーの親・括弧・SKILL.md なし・重なりは入れない）"
got="$(HOME="$T/nohome" zsh -fc 'source "$1/_common.sh" >/dev/null 2>&1; lanes_gemini_read_allow ""' _ "$LANES_DIR")"
[[ "$got" == '[]' ]] || { GEM_TEST_CASE=read_allow_none; fail "スキルのフォルダが無いのに許可がある: $got"; }
count=$((count + 1)); print -r -- "ok $count read_allow_none（スキルのフォルダが無ければ空）"
(( ! ${#partial_reasons} )) || print -r -- "LANES_PARTIAL: ${(j:・:)partial_reasons}"
print -r -- "PASS: $count 件 / EXIT:0"
