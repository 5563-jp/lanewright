## 秘密の値の扱い
- プロセスの引数（コマンドライン）や環境変数を出す形は使わない: `-o` の無い `ps`（`ps -p <番号>`・引数なしの `ps`）、`ps aux`・`ps -ef`・`ps -e`・`ps -eo`・`ps -o args`・`ps -o command`・`ps -E`、`pgrep -l`・`pgrep -a`・`pgrep -fl`・`pgrep -af`、`/proc` など（ほかの道具の鍵が引数に乗っていることがある）。
- 環境変数・シェル変数の一覧や値を出す形は使わない: 引数なしの `env`・`printenv`・`set`・`export`、`export -p`・`declare -p`・`typeset -p`、引数なしの `declare -x`・`typeset -x`、および `printenv X` のような値の直接表示。
- 秘密の変数を `echo`・`printf` で画面へ出さない（長さだけなら `printenv X | wc -c`）。
- 鍵管理や MCP 設定の参照は使わない: `security find-generic-password`・`security find-internet-password`・`op`、`claude mcp`・`codex mcp`・`agy mcp`・`gemini mcp`・`cursor-agent mcp`・`grok mcp`（展開済みの秘密値が出ることがある）。
- 安全な形: プロセス確認は `pgrep -f <名前>` で番号だけを取り `ps -o pid,stat,etime,comm -p <番号>`、変数の長さだけ見るなら `printenv X | wc -c`、鍵をヘッダで渡すときは `curl -K -`（設定を標準入力から渡し、引数に鍵を書かない）。
- `.env`・`.env.*`・鍵ファイル・トークンを読まない・出力しない。秘密らしい値を見つけたら、値を書かずに「どのファイルの何行目」だけ報告する。
- **`.env.example`・`.env.sample` などの見本のファイルも含めて、`.env*` を grep・cat・rg・head・sed で開かない。行を絞った grep もしない。** 必要な変数の名前は、ソースの `process.env.XXX` や README から拾う。
