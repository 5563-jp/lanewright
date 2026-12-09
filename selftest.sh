#!/bin/zsh -f
# キットの自己テスト。偽の CLI（lanes/tests/stubs）を PATH の先頭に置いた一時 HOME で、構成ごとにテストを回す（構成に左右されないテストは 1 回だけ）。
# 使い方: selftest.sh [--profile full|claude-codex|claude-gemini|claude-only|all]（既定 all） [--test <キットからの相対パス> ...] [--every-profile]
#   回すテスト: lanes/tests/test-*.sh と tests/test-*.sh の全部。--test を付けたときはそのテストだけ（複数指定可）
#   構成ごとに LANES_TOOLS を変える（① full = claude codex gemini / ② claude-codex / ③ claude-gemini / ④ claude-only）
#   構成によって結果が変わるテスト（先頭のコメントに「# selftest: 構成ごと」の行があるもの）だけを構成ごとに回す。
#   それ以外のテスト（呼び出し元の LANES_TOOLS を見ない。中で構成を自分で固定・切り替えるものを含む）は最初の構成で 1 回だけ回し、
#   ほかの構成の列には同じ結果を「＝」付きで流用する。--every-profile を付けると、全部のテストを構成ごとに回す（前の回し方）
#   所要時間の目安: all（4 構成・既定）で約 45〜55 分（機械の負荷で変わる。構成ごとに回すテストは 2 本だけなので、1 構成でもほぼ同じ。--every-profile なら 2 時間以上）。
#   いちばん長いのは lanes/tests/test-review-dedup.sh（約 10〜20 分）
#   テストの終了コード: 0 = 緑 / 77 = 対象外（その構成では意味が無い。代わりに停止することを確かめ済み）/ それ以外 = 赤
#   緑のうち、出力に「LANES_PARTIAL: <理由>」の行があるものは「緑(一部)」と出す（その構成では一部を停止の確認だけにした）。理由は表の下に並べる
#   LANES_PRIVATE_DENYLIST=<禁止語ファイル> を付けて回すと、固有名の検査（tests/test-no-private.sh）にその禁止語も渡す
#   LANES_TEST_SOCKET_ROOT=<浅いフォルダ> を付けて回すと、一時 PostgreSQL のソケット（接続口のファイル）の逃がし先としてテストへ渡す
#   （付けなければ selftest の一時領域の浅い場所を渡す。/tmp などの一時領域の外へは逃がさない）
#   LANES_LINT_STRICT=1 を付けて回すと、tests/test-lint.sh で shellcheck が未導入なら赤にする
#   （ほかの LANES_* はテストに持ち込まない。この 3 つだけは例外）
# 本物の CLI・ネットワークには触らない（CLAUDE_BIN / CODEX_BIN / GEMINI_BIN をスタブに向け、PATH に偽の gh を置き、
# API キーと GitHub の認証関連の環境変数は外す）。
# 終了コード: 0 = 全部緑か対象外 / 1 = 赤がある / 2 = 使い方の誤りか、回せない環境（キットのリポを git が読めない・リポの一部を読めないなど。テストは始めない）
# 一時領域は mktemp -d（$TMPDIR の下）に作る。全部緑なら消し、赤があればログを残して場所を出す。
# テストが本物のリポを書き換えていないことも確かめる: 実行前後でキットの HEAD・いまの枝・ref（リモート追跡の refs/remotes/ と、前か後のどちらかで
# 実在するほかの worktree〔prunable でなく同じ共通の管理フォルダを使う作業ツリーと状態を確認できたもの〕が checkout 中の枝は除く）・stash・worktree（この作業ツリーの消失と、テストの一時領域の下にできたもの、および開始時の一時領域の消失。ほかの場所の増減は除く）・
# git status（無視対象を含む）・ファイルの中身と索引の指紋・git の設定ファイル（共通の .git/config は無害な [branch "<名前>"] 節を除いた残り）・
# info/（自動の片付けが書く共通の info/refs は除き、共通の info/ が無い状態と info/refs だけの状態は同じ扱い）と objects/info/alternates と hooks（下のフォルダも）を比べ、変わっていたら赤にする（比べるものの詳しい範囲は下の kit_state の説明）。
# キット自身をレーンで直すときは、レーンごとに別の clone から worktree を分け、確認が回っている clone では fetch しない（checkout されていない枝の更新やタグの取得は赤になる）。
# テストへ渡す環境では git の通信を file（ローカルのパスどうし）だけにし（GIT_ALLOW_PROTOCOL=file）、git のシステム設定を読まない（GIT_CONFIG_NOSYSTEM=1。各テストも同じ値を置き直す）。
# selftest.sh 自身の git（前後比較の git status など）も、git のシステム設定を読まない（GIT_CONFIG_NOSYSTEM=1）。
# キットのリポ（キットか上のフォルダの .git）を git が読めないとき（所有者の違う共有の作業ツリーなど。システム設定の safe.directory の許可は読まない）は、
# 比べずに「変化なし」と言わないよう、テストを始めずに理由と直し方を出して exit 2 で止める。リポ全体は読めても一部（索引・packed-refs・キットの中の
# ファイル・info や hooks のフォルダなど）を読めないときも、同じく理由と直し方を出して exit 2 で止める（git が警告だけ出して飛ばすもの（読めない
# フォルダ・読めない枝の ref・stash の記録）は見分けない）。.git がどこにも無いキット（git の管理外）は止めないが、
# 前後の中身は比べていないので、最後の行は「変化なし」ではなく「git の管理外（…比べていない）」と出す。
# 一時領域（TMPDIR）がキットの中にあると、作業フォルダがキットの中にできて前後比較が赤になるので、使い方の誤り（exit 2）として止める。
set -euo pipefail
KIT="${0:A:h}"
usage="使い方: selftest.sh [--profile full|claude-codex|claude-gemini|claude-only|all] [--test <キットからの相対パス> ...] [--every-profile]"
profile=all
every_profile=0
typeset -a only
only=()
while (( $# )); do
  case "$1" in
    --profile) (( $# >= 2 )) || { print -u2 -- "ERROR: --profile に値が無い / $usage"; exit 2; }; profile="$2"; shift 2 ;;
    --test) (( $# >= 2 )) || { print -u2 -- "ERROR: --test に値が無い / $usage"; exit 2; }; only+=("$2"); shift 2 ;;
    --every-profile) every_profile=1; shift ;;
    -h|--help) print -r -- "$usage"; exit 0 ;;
    *) print -u2 -- "ERROR: 不明な引数: $1 / $usage"; exit 2 ;;
  esac
done
typeset -A tools_of
tools_of=(full "claude codex gemini" claude-codex "claude codex" claude-gemini "claude gemini" claude-only "claude")
typeset -a profiles
case "$profile" in
  all) profiles=(full claude-codex claude-gemini claude-only) ;;
  full|claude-codex|claude-gemini|claude-only) profiles=("$profile") ;;
  *) print -u2 -- "ERROR: --profile は full|claude-codex|claude-gemini|claude-only|all（渡されたのは '$profile'）"; exit 2 ;;
esac

stubs="$KIT/lanes/tests/stubs"
for s in claude codex agy; do [[ -x "$stubs/$s" ]] || { print -u2 -- "ERROR: スタブが無い: $stubs/$s"; exit 2; }; done
typeset -a tests
if (( ${#only} )); then
  tests=()
  for t in "${only[@]}"; do
    [[ -f "$KIT/$t" && "${t:t}" == test-*.sh ]] || { print -u2 -- "ERROR: --test のテストが無い（キットからの相対パスで test-*.sh を指定）: $t"; exit 2; }
    tests+=("$KIT/$t")
  done
else
  tests=("$KIT"/lanes/tests/test-*.sh(N) "$KIT"/tests/test-*.sh(N))
fi
(( ${#tests} )) || { print -u2 -- "ERROR: テストが見つからない"; exit 2; }
# 固有名の検査の禁止語ファイル（任意）。HOME を一時 HOME に替えて回すので、絶対パスに直して渡す
if [[ -n "${LANES_PRIVATE_DENYLIST:-}" ]]; then
  [[ -f "$LANES_PRIVATE_DENYLIST" ]] || { print -u2 -- "ERROR: 禁止語ファイルが無い: $LANES_PRIVATE_DENYLIST"; exit 2; }
  export LANES_PRIVATE_DENYLIST="${LANES_PRIVATE_DENYLIST:A}"
  print -r -- "禁止語ファイル: あり（固有名の検査に渡す）"
else
  print -r -- "禁止語ファイル: なし（固有名の検査は汎用のパターンだけ。公開前は LANES_PRIVATE_DENYLIST=<ファイル> を付けて回す）"
fi

# git の場所を差し替える環境変数（GIT_DIR など）を、この自己テスト自身からも外す。
# 外から入ったままだと、テストの一時リポ作成が本物のリポへ届く（キットの .git/config に core.worktree が書かれた事故があった）。
# git 変数の除去と、各テストへ渡す隔離環境の組み立ては lanes/tests/_git-isolate.sh の 1 か所に置く
source "$KIT/lanes/tests/_git-isolate.sh"
lanes_test_git_unset
# selftest.sh 自身が回す git（下の kit_state の git status など）も、git のシステム設定（/etc/gitconfig などの追跡ログの出力先・変更監視の
# コマンド・フック）を読まない。外から GIT_CONFIG_NOSYSTEM=0 で来ても、上で外した直後にここで置き直す
export GIT_CONFIG_NOSYSTEM=1

# キットのリポの状態。種類ごとに 1 つの文字列を返し、前後で比べる。値そのもの（設定の中身・ファイルの中身）は出さず、指紋だけにする
#   head      HEAD の commit
#   symref    いまの枝（同じ commit のまま枝だけ切り替えたのを見つける）
#   refs      枝・タグなど ref の一覧（作った・消した・動かした）。リモート追跡（refs/remotes/）と、前か後のどちらかで実在するほかの worktree
#             （prunable でなく同じ共通の管理フォルダを使う作業ツリーと状態を確認できたもの。テストの一時領域の下にできた worktree は除く。この作業ツリーの枝は常に比べる）が checkout 中の枝は比べない
#   stash     stash の一覧
#   worktrees この作業ツリーが一覧に残っていること、開始時に確認した一時領域が読めるままであること、テストの一時領域（${work} と ${socket_root}、親をたどった実体で判定）の下に worktree ができていないこと
#             （ほかの場所の worktree の増減は比べない）
#   status    未保存の変更と未追跡・無視対象のファイルの一覧（git status --ignored。無視対象の logs/ や .lanes/ への新しい書き込みも見る）
#   content   追跡・未追跡・無視対象のファイルの中身の指紋（同じ「M」のまま中身が上書きされたのを見つける）。
#             無視対象のうち logs/ の下だけは中身を比べない（このキットをレーンで回すと、外側のランチャが自分のログを書き続けるため。
#             logs/ に新しいファイルを作った漏れは status で見つかる）
#   index     索引（git ls-files --stage と変更検知の省略の印）の指紋
#   config    共通の .git/config（無害な [branch "<名前>"] の節〔remote と merge だけ〕を除いた残り）と worktree 用の config.worktree の指紋
#             （鍵入りの URL などを表示しない）
#   hooks     info/ の下（exclude = 手元だけの無視の設定、attributes = 手元だけの属性 など。自動の片付けが書く共通の info/refs は除き、共通の info/ が無い状態と info/refs だけの状態は同じ扱い）・
#             objects/info/alternates（別の場所の中身を借りる設定）・hooks（git の操作で動くスクリプト。下のフォルダも）の指紋
#   読み取りに失敗した種類は、決まった文字列を返さずに 0 以外で終わる（前後とも同じ失敗の文字列になって、比べずに「変化なし」と
#   言わないため。判定は呼び出し側の 1 か所: テストの前なら止め、後なら赤）。失敗の理由は標準エラーへ出す。
#   失敗は終了コードだけで見る（git が 0 で返しながら警告だけ出して一部を飛ばすもの（読めないフォルダ・読めない枝の ref・stash の記録・壊れた ref）は見分けない。
#   警告の文で止めると、害の無い警告でも止まるため）。まだ commit の無い枝（HEAD 無し）と切り離した HEAD（枝なし）は、失敗ではなく状態として値にする
#   （HEAD そのものを読めないリポは、git がリポとして見つけられず、下の「git が読めない」の確かめで止まる）
kit_kinds=(head symref refs stash worktrees status content index config hooks)
kit_fp() { shasum -a 256 < "$1" | cut -d' ' -f1; }   # ファイルの指紋。読めなければ 0 以外（pipefail）
# 共通の .git/config から無害な [branch "<名前>"] 節を除いた残りの指紋。
# lanes/_common.sh の同じ判定（LANES_GIT_COMMON_CONFIG_PY の common_config_filtered_bytes）と合わせる（tests/test-selftest-guard.sh で確かめている）。
# 読めないときは理由（パスまで。中身は出さない）を標準エラーへ出して 0 以外で終わる
kit_common_config_fp() {
  python3 -I - "$1" <<'PY_COMMON_CFG'
import hashlib as _hashlib, os as _os, re as _re, stat as _stat, sys as _sys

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

_p = _sys.argv[1]
_pb = _os.fsencode(_p)
def _err(msg):
    _sys.stderr.buffer.write(msg + b"\n")
    _sys.exit(1)
_h = _hashlib.sha256()
try:
    _lst = _os.lstat(_pb)
except OSError as _e:
    _err(_os.fsencode(_e.strerror or "OSError") + b": " + _pb)
if _stat.S_ISLNK(_lst.st_mode):
    try:
        _h.update(b"L:" + _os.readlink(_pb) + b"\0" + _os.path.realpath(_pb) + b"\0")
    except OSError as _e:
        _err(_os.fsencode(_e.strerror or "OSError") + b": " + _pb)
else:
    _h.update(b"R\0")
try:
    _fd = _os.open(_pb, _os.O_RDONLY | _os.O_NONBLOCK)
except FileNotFoundError:
    print("(リンク切れ:" + _h.hexdigest() + ")")
    _sys.exit(0)
except OSError as _e:
    _err(_os.fsencode(_e.strerror or "OSError") + b": " + _pb)
try:
    with _os.fdopen(_fd, "rb") as _f:
        if not _stat.S_ISREG(_os.fstat(_f.fileno()).st_mode):
            print("(ファイルではない:" + _h.hexdigest() + ")")
            _sys.exit(0)
        _raw = _f.read()
except OSError as _e:
    _err(_os.fsencode(_e.strerror or "OSError") + b": " + _pb)
_h.update(common_config_filtered_bytes(_raw))
print(_h.hexdigest())
PY_COMMON_CFG
}
# refs と worktrees が共有する git worktree list --porcelain -z の読み取り（状態不明・迷う形は 0 以外で止める）
kit_wt_refs() {   # <refs|worktrees> <before|after>
  python3 -I - "$1" "$2" "$KIT" "${kit_top_id:-}" "${tmp_root_ids:-}" "${work:-}" "${socket_root:-}" "${sock_root_raw:-}" <<'PY_WT_REFS'
import hashlib, os, re, stat, subprocess, sys

mode, phase, kit, kit_top_id, pre_root_ids = sys.argv[1:6]
tmp_args = sys.argv[6:]

def bad(msg):
    sys.stderr.buffer.write(msg.encode("utf-8", "surrogateescape") + b"\n")
    sys.exit(1)

git_loc_vars = {
    "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
    "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_NAMESPACE",
    "GIT_PREFIX", "GIT_CEILING_DIRECTORIES", "GIT_DISCOVERY_ACROSS_FILESYSTEM",
    "GIT_SHALLOW_FILE", "GIT_GRAFT_FILE", "GIT_REPLACE_REF_BASE",
    "GIT_NO_REPLACE_OBJECTS", "GIT_QUARANTINE_PATH",
    "GIT_INTERNAL_SUPER_PREFIX", "GIT_TEMPLATE_DIR",
}
git_env = {k: v for k, v in os.environ.items() if k not in git_loc_vars}

refs_lines = []
kit_common_id = None
if mode == "refs":
    p_cmn = subprocess.run(
        ["git", "-C", kit, "rev-parse", "--path-format=absolute", "--git-common-dir"],
        stdout=subprocess.PIPE,
        stderr=(None if phase == "before" else subprocess.DEVNULL),
        env=git_env
    )
    if p_cmn.returncode != 0 or not p_cmn.stdout:
        sys.exit(1)
    cmn_path = p_cmn.stdout[:-1] if p_cmn.stdout.endswith(b"\n") else p_cmn.stdout
    try:
        st_cmn = os.stat(cmn_path)
        kit_common_id = f"{st_cmn.st_dev}:{st_cmn.st_ino}"
    except OSError as e:
        bad(f"{e.strerror}: {os.fsdecode(cmn_path)}")
    try:
        refs_out = subprocess.run(
            ["git", "-C", kit, "for-each-ref", "--format=%(refname) %(objectname)"],
            stdout=subprocess.PIPE, check=True, env=git_env
        ).stdout
    except subprocess.CalledProcessError:
        sys.exit(1)
    if b"\x00" in refs_out or b"\r" in refs_out:
        bad("git for-each-ref の出力を解釈できない")
    for ln in refs_out.splitlines():
        ref, sep, oid = ln.partition(b" ")
        if not sep or not ref or not oid or b" " in oid:
            bad("git for-each-ref の出力を解釈できない")
        refs_lines.append((ref, oid))

top_matches = False
if kit_top_id:
    p_top = subprocess.run(
        ["git", "-C", kit, "rev-parse", "--show-toplevel"],
        stdout=subprocess.PIPE,
        stderr=(None if phase == "before" else subprocess.DEVNULL),
        env=git_env
    )
    if p_top.returncode != 0:
        if phase == "before":
            sys.exit(1)
    else:
        cur_top = p_top.stdout[:-1] if p_top.stdout.endswith(b"\n") else p_top.stdout
        try:
            st = os.stat(cur_top)
            top_matches = f"{st.st_dev}:{st.st_ino}" == kit_top_id
        except OSError as e:
            if phase == "before":
                bad(f"{e.strerror}: {os.fsdecode(cur_top)}")

try:
    wt_out = subprocess.run(
        ["git", "-C", kit, "worktree", "list", "--porcelain", "-z"],
        stdout=subprocess.PIPE, check=True, env=git_env
    ).stdout
except subprocess.CalledProcessError:
    sys.exit(1)

if not wt_out or not wt_out.endswith(b"\x00"):
    bad("git worktree list の出力を解釈できない")

blocks = []
cur = []
for raw_ln in wt_out.split(b"\x00"):
    if raw_ln == b"":
        if cur:
            blocks.append(cur)
            cur = []
    else:
        cur.append(raw_ln)
if cur:
    blocks.append(cur)
if not blocks:
    bad("git worktree list が空")

pre_ids = set(pre_root_ids.split())
cur_root_ids = set()
lost_prefixes = []
tmp_roots_lost = False
for r in tmp_args:
    if r:
        rb = os.fsencode(r)
        try:
            st = os.stat(rb)
            if not stat.S_ISDIR(st.st_mode):
                tmp_roots_lost = True
            else:
                cur_root_ids.add(f"{st.st_dev}:{st.st_ino}")
        except OSError:
            tmp_roots_lost = True
            lost_prefixes.append(os.path.abspath(rb).rstrip(b"/") or b"/")
if pre_ids and not pre_ids.issubset(cur_root_ids):
    tmp_roots_lost = True
if tmp_roots_lost and phase == "before":
    bad("テストの一時領域を確認できない")
root_ids = pre_ids | cur_root_ids

def in_test_tmp(p):
    for start in (os.path.abspath(p), os.path.realpath(p)):
        cur = start.rstrip(b"/") or b"/"
        for lp in lost_prefixes:
            if cur == lp or cur.startswith(b"/" if lp == b"/" else lp + b"/"):
                return True
    if not root_ids:
        return False
    seen = set()
    for start in (os.path.abspath(p), os.path.realpath(p)):
        cur = start.rstrip(b"/") or b"/"
        while cur not in seen:
            seen.add(cur)
            try:
                st = os.stat(cur)
                if f"{st.st_dev}:{st.st_ino}" in root_ids:
                    return True
            except OSError:
                pass
            parent = os.path.dirname(cur)
            if parent == cur:
                break
            cur = parent
    return False

def is_same_repo_wt(wt_path, wt_dir_id):
    if not kit_common_id or not wt_dir_id:
        return False
    for flag, want_id in ((b"--show-toplevel", wt_dir_id), (b"--git-common-dir", kit_common_id)):
        p = subprocess.run(
            [b"git", b"-C", wt_path, b"rev-parse", b"--path-format=absolute", flag],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=git_env
        )
        if p.returncode != 0 or not p.stdout:
            return False
        out = p.stdout[:-1] if p.stdout.endswith(b"\n") else p.stdout
        try:
            st = os.stat(out)
        except OSError:
            return False
        if f"{st.st_dev}:{st.st_ino}" != want_id:
            return False
    return True

oid_re = re.compile(rb"[0-9a-f]{40}|[0-9a-f]{64}")
self_count = 0
self_branches = set()
other_branches = set()
temp_wts = []

for blk in blocks:
    if not blk[0].startswith(b"worktree ") or len(blk[0]) <= 9:
        bad("git worktree list の出力を解釈できない")
    wt_path = blk[0][9:]
    seen_head = 0
    seen_state = 0
    is_bare = False
    is_prunable = False
    br = None
    for ln in blk[1:]:
        if ln == b"bare":
            is_bare = True
            seen_state += 1
        elif ln == b"detached":
            seen_state += 1
        elif ln.startswith(b"HEAD ") and oid_re.fullmatch(ln[5:]):
            seen_head += 1
        elif ln.startswith(b"branch "):
            cand = ln[7:]
            if (not cand.startswith(b"refs/heads/") or len(cand) <= 11
                    or any(c < 32 or c == 127 for c in cand)):
                bad("git worktree list の branch 行を解釈できない")
            br = cand
            seen_state += 1
        elif ln == b"locked" or ln.startswith(b"locked "):
            pass
        elif ln == b"prunable" or ln.startswith(b"prunable "):
            is_prunable = True
        else:
            bad("git worktree list の出力を解釈できない")
    if is_bare:
        if seen_head != 0 or seen_state != 1:
            bad("git worktree list の bare エントリが不正")
    else:
        if seen_head != 1 or seen_state != 1:
            bad("git worktree list の状態が不明")
    wt_dir_id = None
    if not is_bare:
        try:
            st = os.stat(wt_path)
            if stat.S_ISDIR(st.st_mode):
                wt_dir_id = f"{st.st_dev}:{st.st_ino}"
        except OSError:
            wt_dir_id = None
    is_self = top_matches and not is_bare and not is_prunable and wt_dir_id is not None and wt_dir_id == kit_top_id
    if is_self:
        self_count += 1
        if br is not None:
            self_branches.add(br)
    elif in_test_tmp(wt_path):
        temp_wts.append(wt_path)
    elif not tmp_roots_lost and not is_bare and not is_prunable and wt_dir_id is not None:
        if mode == "refs" and br is not None and is_same_repo_wt(wt_path, wt_dir_id):
            other_branches.add(br)

if self_count > 1:
    bad("この作業ツリーが git worktree list に複数ある")
if self_count == 0 and phase == "before":
    bad("この作業ツリーが git worktree list に無い")

if mode == "worktrees":
    if self_count == 0:
        print("self:missing")
    elif tmp_roots_lost:
        d = hashlib.sha256(b"\0".join(sorted(set(temp_wts))) + b"\0").hexdigest() if temp_wts else "lost-root"
        print(f"self:ok temp:{d}")
    elif temp_wts:
        d = hashlib.sha256(b"\0".join(sorted(set(temp_wts))) + b"\0").hexdigest()
        print(f"self:ok temp:{d}")
    else:
        print("self:ok")
    sys.exit(0)

sym = subprocess.run(
    ["git", "-C", kit, "symbolic-ref", "-q", "HEAD"],
    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=git_env
)
if sym.returncode == 0:
    s = sym.stdout.rstrip(b"\r\n")
    if s:
        self_branches.add(s)

out = []
for b in sorted(self_branches):
    out.append(b"SELF " + b)
for b in sorted(other_branches):
    out.append(b"OTHER " + b)
for ref, oid in refs_lines:
    if not ref.startswith(b"refs/remotes/"):
        out.append(b"REF " + ref + b" " + oid)
out.append(b"END")
sys.stdout.buffer.write(b"\n".join(out) + b"\n")
PY_WT_REFS
}
# 前後の refs 記録を比べる。リモート追跡（refs/remotes/）と、前か後のどちらかでほかの作業ツリーが checkout 中だった枝
# （この作業ツリー自身の前後の枝は除く）を両方から除いて一致を確かめる
kit_refs_same() {
  if [[ "$1" == "(git 管理外)" || "$2" == "(git 管理外)" ]]; then
    [[ "$1" == "$2" ]]
    return $?
  fi
  print -rn -- "$1"$'\0'"$2" | python3 -I -c '
import sys
parts = sys.stdin.buffer.read().split(b"\x00")
if len(parts) != 2:
    sys.exit(1)
def parse(raw):
    self_b, other_b, refs = set(), set(), []
    saw_end = False
    for ln in raw.splitlines():
        if ln == b"END":
            saw_end = True
            continue
        if ln.startswith(b"SELF "):
            self_b.add(ln[5:])
        elif ln.startswith(b"OTHER "):
            other_b.add(ln[6:])
        elif ln.startswith(b"REF "):
            ref, sep, oid = ln[4:].partition(b" ")
            if not sep or not ref or not oid:
                return None
            refs.append((ref, oid))
        else:
            return None
    return (self_b, other_b, refs) if saw_end else None
pb, pa = parse(parts[0]), parse(parts[1])
if pb is None or pa is None:
    sys.exit(1)
ignore = (pb[1] | pa[1]) - (pb[0] | pa[0])
rb = [(r, o) for r, o in pb[2] if not r.startswith(b"refs/remotes/") and r not in ignore]
ra = [(r, o) for r, o in pa[2] if not r.startswith(b"refs/remotes/") and r not in ignore]
sys.exit(0 if rb == ra else 1)
'
}
kit_state() {
  git -C "$KIT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { print -r -- "(git 管理外)"; return 0; }
  local common gd f h phase="${2:-after}"
  case "$1" in
    head) git -C "$KIT" rev-parse HEAD 2>/dev/null || print -r -- "(HEAD 無し)" ;;
    symref) git -C "$KIT" symbolic-ref -q HEAD 2>/dev/null || print -r -- "(枝なし)" ;;
    refs) kit_wt_refs refs "$phase" || return 1 ;;
    stash) git -C "$KIT" stash list --format='%H %gs' || return 1 ;;
    worktrees) kit_wt_refs worktrees "$phase" || return 1 ;;
    status) git -C "$KIT" status --porcelain=v1 --untracked-files=all --ignored || return 1 ;;
    content)
      python3 -I - "$KIT" <<'PY_CONTENT'
import hashlib, os, subprocess, sys
kit = sys.argv[1]
def ls(*args):
    # git の標準エラーはそのまま流す（読めないときの理由として呼び出し側に見せる）
    out = subprocess.run(["git", "-C", kit, "ls-files", "-z", *args], stdout=subprocess.PIPE, check=True).stdout
    return sorted({p for p in out.split(b"\0") if p})
h = hashlib.sha256()
try:
    for kind, paths in (("tracked", ls()), ("untracked", ls("--others", "--exclude-standard")),
                        ("ignored", ls("--others", "--ignored", "--exclude-standard"))):
        for rel in paths:
            if kind == "ignored" and rel.startswith(b"logs/"):
                continue
            full = os.path.join(os.fsencode(kit), rel)
            h.update(kind.encode() + b"\0" + rel + b"\0")
            try:
                st = os.lstat(full)
            except (FileNotFoundError, NotADirectoryError):
                # 消えたファイルや、追跡していたフォルダを同じ名前のファイルに置き換えた作業ツリーは、無い印を足して止めない
                h.update(b"missing\0"); continue
            h.update(f"{st.st_mode}\0".encode())
            if os.path.islink(full):
                h.update(os.readlink(full) + b"\0")
            elif os.path.isfile(full):
                d = hashlib.sha256()
                try:
                    stream = open(full, "rb")
                except (FileNotFoundError, NotADirectoryError):
                    # 並べた後・開く前に消えたファイル（や親フォルダがファイルに置き換わったもの）は、無い印を足して止めない（読めないファイルとは分ける）
                    h.update(b"missing\0"); continue
                with stream:
                    for chunk in iter(lambda: stream.read(1 << 20), b""):
                        d.update(chunk)
                h.update(d.digest())
except subprocess.CalledProcessError as e:
    # git ls-files が失敗した（git の答えは上で標準エラーに出ている）: 指紋を作らずに 0 以外で終わる
    print(f"git ls-files が失敗した（終了コード {e.returncode}）", file=sys.stderr)
    sys.exit(1)
except OSError as e:
    # 読めないファイルがある: 指紋を作らずに 0 以外で終わる（理由は 1 行）
    print(f"{e.strerror}: {os.fsdecode(e.filename) if e.filename is not None else ''}", file=sys.stderr)
    sys.exit(1)
print(h.hexdigest())
PY_CONTENT
      ;;
    index)
      { git -C "$KIT" ls-files --stage -z && git -C "$KIT" ls-files -v -z; } | shasum -a 256 | cut -d' ' -f1 ;;
    config|hooks)
      common="$(git -C "$KIT" rev-parse --path-format=absolute --git-common-dir)" || return 1
      gd="$(git -C "$KIT" rev-parse --path-format=absolute --git-dir)" || return 1
      if [[ "$1" == config ]]; then
        if [[ -e "$common/config" || -L "$common/config" ]]; then
          h="$(kit_common_config_fp "$common/config")" || return 1
          print -r -- "config $h"
        else
          print -r -- "config (無し)"
        fi
        f="$gd/config.worktree"
        if [[ -f "$f" ]]; then h="$(kit_fp "$f")" || return 1; print -r -- "${f:t} $h"; else print -r -- "${f:t} (無し)"; fi
      else
        # info/・hooks/ そのものも並べる（読めないフォルダは中身を並べられないので、失敗にする。git の自動の片付けが書く共通の info/refs は除き、
        # 共通の info/ が無い状態と中身が info/refs だけの状態も同じに扱う）
        for f in "$common/info" "$common/info"/**/*(DN) "$common/objects/info/alternates" "$common/hooks" "$common/hooks"/**/*(DN) \
                 "$gd/info" "$gd/info"/**/*(DN); do
          if [[ -L "$f" ]]; then print -r -- "${f#$common/} -> $(readlink "$f")"
          elif [[ -f "$f" ]]; then
            [[ "$f" == "$common/info/refs" ]] && continue
            h="$(kit_fp "$f")" || return 1; print -r -- "${f#$common/} $(stat -f '%p' "$f") $h"
          elif [[ -d "$f" ]]; then
            [[ -r "$f" && -x "$f" ]] || { print -u2 -r -- "読めないフォルダ: ${f#$common/}"; return 1; }
            [[ "$f" == "$common/info" ]] && continue
            print -r -- "${f#$common/} (フォルダ)"
          elif [[ -e "$f" ]]; then print -r -- "${f#$common/} (ファイルではない)"
          fi
        done | LC_ALL=C sort -u
      fi ;;
  esac
}
# kit_state の前提: キットのリポを git が読めること。キットから上へ見て最初に .git（フォルダ・ファイル・リンク）がある場所を「キットのリポ」とし、
# git が見ているリポの最上位がそこと同じ実体でなければ（読み取りを拒まれた・.git が読めず外側の別のリポを見ている）、テストを始める前に止める。
# 止めないと kit_state は前後とも「(git 管理外)」か外側のリポの状態になり、比べずに「変化なし」と報告してしまう
# （例: 所有者の違う共有の作業ツリーを git のシステム設定の safe.directory で許している環境。上で GIT_CONFIG_NOSYSTEM=1 にしたので、その許可は読まない）。
# .git がどこにも無いキット（git の管理外）は、今までどおり止めない。ここではヒアドキュメント・<<< を使わない（TMPPREFIX がまだ呼び出し元のもの）
# 止めるときの答え（git などの標準エラー）を、先頭 <行数> 行だけ「  <見出し>: <行>」で出す（空の行は飛ばす）。
# 行を配列に入れてから切り出す（${(@f)…} の結果を直接切り出すと、1 行だけのときは文字の切り出しになり、答えが途中で切れる）
kit_answer() {   # <見出し> <答え> <行数>
  local kl
  local -a lines
  lines=("${(@f)2}")
  for kl in "${(@)lines[1,$3]}"; do [[ -z "$kl" ]] || print -u2 -r -- "  $1: $kl"; done
}
kit_holder=""
kd="${KIT:A}"
while :; do
  if [[ -e "$kd/.git" || -L "$kd/.git" ]]; then kit_holder="$kd"; break; fi
  if [[ "$kd" == / ]]; then break; fi
  kd="${kd:h}"
done
if [[ -n "$kit_holder" ]]; then
  kit_top="$(git -C "$KIT" rev-parse --show-toplevel 2>/dev/null)" || kit_top=""
  if [[ -z "$kit_top" ]] || ! [[ "$kit_top" -ef "$kit_holder" ]]; then
    kit_why="$(git -C "$KIT" rev-parse --show-toplevel 2>&1 >/dev/null)" || true
    print -u2 -r -- "ERROR: キットのリポを git が読めない（キットのリポ: $kit_holder / git が見ているリポ: ${kit_top:-なし}）。"
    print -u2 -r -- "  テストの前後でキットのリポが変わっていないかを比べられないので、テストを始めずに止める"
    kit_answer "git の答え" "$kit_why" 8
    print -u2 -r -- "  直し方: 自分が持ち主の場所へ clone して回すか、キットの .git を今の利用者が読めるようにしてから回す"
    print -u2 -r -- "  （所有者が違うだけなら、git の共通設定で許す: git config --global --add safe.directory <git の答えにある場所>）。"
    print -u2 -r -- "  selftest.sh は git のシステム設定（/etc/gitconfig など）を読まないので、そこにある safe.directory では許されない"
    exit 2
  fi
fi
# ソケットの逃がし先（任意）。キットの中だと前後比較が赤になり、無いフォルダには置けないので、使い方の誤りとして止める
sock_root_in="${LANES_TEST_SOCKET_ROOT:-}"
sock_root_raw=""
if [[ -n "$sock_root_in" ]]; then
  [[ -d "$sock_root_in" ]] || { print -u2 -- "ERROR: LANES_TEST_SOCKET_ROOT のフォルダが無い: $sock_root_in"; exit 2; }
  sock_root_raw="${sock_root_in:a}"
  sock_root_in="${sock_root_in:A}"
  if [[ "$sock_root_in" == "${KIT:A}" || "$sock_root_in" == "${KIT:A}"/* ]]; then
    print -u2 -- "ERROR: LANES_TEST_SOCKET_ROOT がキットの中にある: $sock_root_in"; exit 2
  fi
fi
# 一時領域がキットの中にあると、作業フォルダ（とテストの一時リポ）がキットの中にでき、前後比較が誤って赤になる
tmp_base="${TMPDIR:-}"
if [[ -n "$tmp_base" && -d "$tmp_base" ]]; then
  tmp_real="${tmp_base:A}"
  if [[ "$tmp_real" == "${KIT:A}" || "$tmp_real" == "${KIT:A}"/* ]]; then
    print -u2 -- "ERROR: TMPDIR がキットの中にある: $tmp_base。キットの外の一時フォルダを TMPDIR に渡して回す"
    exit 2
  fi
fi
command -v python3 >/dev/null 2>&1 || {
  print -u2 -- "ERROR: python3 が無い（キットの前提）。PATH に python3 を入れてから回す"
  exit 2
}
kit_top_id=""
if [[ -n "$kit_holder" ]]; then
  kit_top_id="$(python3 -I -c 'import os,sys; s=os.stat(os.fsencode(sys.argv[1])); print(f"{s.st_dev}:{s.st_ino}")' "$kit_top")" || {
    print -u2 -r -- "ERROR: キットのリポの最上位の状態を取れない: ${kit_top}"
    exit 2
  }
fi
# macOS の mktemp はひな形を渡さないと $TMPDIR を見ないことがあるので、$TMPDIR があれば明示する
# パスは短くする（テストの一時 PostgreSQL の Unix ソケットのパスは 103 バイトまで。深いと PG の試験ができず赤になる）
# 絶対パスにはするが、シンボリックリンクは展開しない（:a。:A だと短いリンク経由の TMPDIR が実体の長いパスになり、ソケットの逃がし先が深くなる）
# selftest 自身のヒアドキュメント・<<< も /tmp/zsh ではなくこの一時領域に置く（kit_state の前に TMPPREFIX を切り替える）
if [[ -n "${TMPDIR:-}" && -d "$TMPDIR" ]]; then work="$(mktemp -d "${TMPDIR%/}/st.XXXXXX")"; else work="$(mktemp -d)"; fi
work="${work:a}"
TMPPREFIX="$work/zsh"
# テストの一時 PostgreSQL のソケットの逃がし先。構成ごとの一時領域（$work/<番号>/t/s.XXXXXX）より浅い $work 直下を既定にする
# （テストはその下に p.XXXXX を作る。一時領域の中なので後片付けで消える。それでも 103 バイトに収まらなければ、そのテストは対象外と理由を出す）。
# kit_state が「テストの一時領域の下にできた worktree」を見分けるのにも使うので、kit_before より前に決める
if [[ -n "$sock_root_in" ]]; then socket_root="$sock_root_in"; else socket_root="$work"; fi
red=0
trap 'if (( red )); then print -r -- "ログ: $work"; else rm -rf -- "$work"; fi' EXIT
tmp_root_ids="$(python3 -I -c '
import os, sys
ids = []
for p in sys.argv[1:]:
    if p:
        s = os.stat(os.fsencode(p))
        k = f"{s.st_dev}:{s.st_ino}"
        if k not in ids:
            ids.append(k)
print(" ".join(ids))
' "$work" "$socket_root" "$sock_root_raw")" || {
  print -u2 -r -- "ERROR: 一時領域の状態を取れない"
  exit 2
}
typeset -A kit_before
# テストの前に読めない種類が 1 つでもあれば（索引・packed-refs・キットの中のファイル・info や hooks のフォルダなど、リポの一部だけを読めない）、その部分は前後を比べられない。
# 比べずに「変化なし」と言わないよう、テストを始めずに理由（その種類の答え）と直し方を出して止める（git が警告だけ出して飛ばすもの（読めないフォルダ・読めない枝の ref・stash の記録）は見分けない）
typeset -a kit_unread
kit_unread=()
for k in "${kit_kinds[@]}"; do
  kit_before[$k]="$(kit_state "$k" before 2>"$work/kit-$k.err")" || kit_unread+=("$k")
done
if (( ${#kit_unread} )); then
  print -u2 -r -- "ERROR: キットのリポの一部を読めない（${(j:・:)kit_unread}）。"
  print -u2 -r -- "  テストの前後でその部分が変わっていないかを比べられないので、テストを始めずに止める"
  for k in "${kit_unread[@]}"; do kit_answer "$k の答え" "$(< "$work/kit-$k.err")" 3; done
  print -u2 -r -- "  直し方: 読めない所（.git/index・.git/packed-refs・.git/info や .git/hooks・キットの中のファイルなど）の持ち主と権限を直して、今の利用者が読めるようにしてから回すか、"
  print -u2 -r -- "  自分が持ち主の場所へ clone して回す"
  exit 2
fi

# 表示名（キットのルートからの相対パス）
name_of() { print -r -- "${1#$KIT/}"; }
typeset -A result   # "<profile>|<test>" → 緑 / 対象外 / 赤(rc)。流用した結果は先頭に「＝」
total_ok=0; total_skip=0; total_red=0; total_partial=0; total_reused=0
# 構成によって結果が変わるテストか（先頭 15 行のコメントに「# selftest: 構成ごと」の行がある）
per_profile() { grep -qx '# selftest: 構成ごと' <<< "$(head -15 "$1")"; }   # pipefail 下の SIGPIPE を避けて変数で渡す
typeset -a partial_notes
partial_notes=()
n_profile=0
for p in "${profiles[@]}"; do
  # 構成ごとの領域は番号の 1 文字（構成名にするとパスが長くなる）。ログの名前には構成名を付ける
  n_profile=$(( n_profile + 1 ))
  base="$work/$n_profile"; home="$base/h"; tmp="$base/t"
  mkdir -p "$base"
  print -r -- "== 構成 $p（LANES_TOOLS=\"${tools_of[$p]}\"）"
  for t in "${tests[@]}"; do
    n="$(name_of "$t")"; log="$base/$p-${${n//\//_}%.sh}.log"
    k="$p|$n"
    # 構成に左右されないテストは最初の構成で 1 回だけ回し、2 つ目以降の構成には結果を流用する
    if (( n_profile > 1 && ! every_profile )) && ! per_profile "$t"; then
      result[$k]="＝${result[${profiles[1]}|$n]}"; total_reused=$(( total_reused + 1 ))
      print -r -- "  ${(r:8:)result[$k]} $n（${profiles[1]} の結果を流用）"
      continue
    fi
    t0=$SECONDS; rc=0
    # テストへ渡す環境と一時 HOME・偽 gh は lanes/tests/_git-isolate.sh の lanes_test_exec_isolated（直接実行と共用）で組み立てる。
    # lanes/tests/test-*.sh は、その中でさらに自分を起動し直す（どこから起動されても同じ隔離。構成は LANES_TEST_TOOLS で届く）
    lanes_test_exec_isolated "$home" "$tmp" "$work/g" "$socket_root" "${tools_of[$p]}" "$t" > "$log" 2>&1 || rc=$?
    secs=$(( SECONDS - t0 ))
    case "$rc" in
      0)
        if grep -q '^LANES_PARTIAL: ' "$log"; then
          result[$k]="緑(一部)"; total_partial=$(( total_partial + 1 ))
          partial_notes+=("$p / $n: $(sed -n 's/^LANES_PARTIAL: //p' "$log" | head -1)")
        else
          result[$k]="緑"
        fi
        total_ok=$(( total_ok + 1 )) ;;
      77) result[$k]="対象外"; total_skip=$(( total_skip + 1 )) ;;
      *) result[$k]="赤($rc)"; total_red=$(( total_red + 1 )); red=1 ;;
    esac
    print -r -- "  ${(r:8:)result[$k]} $n（${secs} 秒）"
    if [[ "$rc" != 0 && "$rc" != 77 ]]; then
      tail -5 "$log" | sed 's/^/      | /'
    fi
  done
done

# テストの前後でキットのリポが変わっていないか（変わっていたら、どのテストかを特定するため 1 本ずつ --test で回し直す）。
# テストの後に読めなくなった種類も、比べられないので変わったものとして赤にする
typeset -a kit_changed
typeset -A kit_lost
kit_changed=()
for k in "${kit_kinds[@]}"; do
  if kit_now="$(kit_state "$k" after 2>/dev/null)"; then
    if [[ "$k" == refs ]]; then
      kit_refs_same "${kit_before[$k]}" "$kit_now" || kit_changed+=("$k")
    else
      [[ "$kit_now" == "${kit_before[$k]}" ]] || kit_changed+=("$k")
    fi
  else
    kit_changed+=("$k"); kit_lost[$k]=1
  fi
done
if (( ${#kit_changed} )); then
  red=1
  print -r -- ""
  print -r -- "== 赤: テストの前後でキットのリポが変わった（${(j:・:)kit_changed}）。テストが一時リポの外の git を書き換えた疑い"
  for k in "${kit_changed[@]}"; do
    if (( ${+kit_lost[$k]} )); then
      print -r -- "  $k: テストの後に読めなくなった（キットの中のファイルか .git の下の持ち主・権限が変わった疑い）"
      continue
    fi
    case "$k" in
      head) print -r -- "  HEAD: ${kit_before[head]:0:12} → $(kit_state head | cut -c1-12)（作業枝に commit ができた）" ;;
      symref) print -r -- "  いまの枝が変わった（${kit_before[symref]} → $(kit_state symref)）" ;;
      refs) print -r -- "  枝・タグなどの ref が変わった（git -C ${KIT} for-each-ref で確かめる）" ;;
      stash) print -r -- "  stash が変わった（git -C ${KIT} stash list で確かめる）" ;;
      worktrees) print -r -- "  この作業ツリーが一覧から消えたか、テストの一時領域の下に worktree ができた（git -C ${KIT} worktree list で確かめる）" ;;
      status) print -r -- "  未保存の変更・未追跡や無視対象のファイルの一覧が変わった（git -C ${KIT} status --ignored で確かめる）" ;;
      content) print -r -- "  ファイルの中身が変わった（未保存の変更の上書きを含む。git -C ${KIT} diff で確かめる）" ;;
      index) print -r -- "  索引（git add した中身・変更検知の省略の印）が変わった（git -C ${KIT} diff --cached で確かめる）" ;;
      hooks) print -r -- "  info/・objects/info/alternates・hooks のどれかが変わった（.git/info・.git/objects/info・.git/hooks を確かめる）" ;;
      config) print -r -- "  git の設定ファイルが変わった（core.worktree などが書かれた疑い。git -C ${KIT} config --list --show-origin で確かめる）" ;;
    esac
  done
fi

# 結果の表（行 = テスト、列 = 構成）
print -r -- ""
print -r -- "== 結果（構成 × テスト）"
header="| テスト |"; sep="|---|"
for p in "${profiles[@]}"; do header+=" $p |"; sep+="---|"; done
print -r -- "$header"; print -r -- "$sep"
for t in "${tests[@]}"; do
  n="$(name_of "$t")"; row="| $n |"
  for p in "${profiles[@]}"; do k="$p|$n"; row+=" ${result[$k]} |"; done
  print -r -- "$row"
done
print -r -- ""
if (( ${#partial_notes} )); then
  print -r -- "緑(一部) の内訳:"
  for x in "${partial_notes[@]}"; do print -r -- "  - $x"; done
  print -r -- ""
fi
if (( total_reused )); then
  print -r -- "「＝」: 構成に左右されないテストなので、最初の構成（${profiles[1]}）の結果を流用した（全部回すなら --every-profile）"
fi
print -r -- "合計: 緑 $total_ok（うち一部 $total_partial）/ 対象外 $total_skip / 赤 $total_red / 流用 $total_reused（構成 ${#profiles} × テスト ${#tests}）"
if (( ${#kit_changed} )); then
  print -r -- "キットのリポ: 変わった（${(j:・:)kit_changed}）→ 赤"
elif [[ -z "$kit_holder" ]]; then
  # .git がどこにも無いキット: 前後とも「git の管理外」で、中身は比べていない（「変化なし」とは言わない）
  print -r -- "キットのリポ: git の管理外（.git が無いので、テストの前後でキットの中身が変わったかは比べていない）"
else
  print -r -- "キットのリポ: 変化なし"
fi
(( red )) && exit 1
exit 0
