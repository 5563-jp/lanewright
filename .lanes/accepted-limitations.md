# 受け入れ済みの限界

- **直接 `bash` で起動した `chk-run.sh` の最初の `bash` が読む `BASH_ENV`**: 呼び出し元が環境変数 `BASH_ENV` を設定した状態で `chk-run.sh` を直接 `bash` で起動すると、その最初の `bash` はスクリプトの 1 行目を実行する前に、外す前の環境のまま `BASH_ENV` のファイルを 1 回読む（その後 `chk-run.sh` が固定の 15 個・`LANES_STRIP_ENV_FILE` の一覧の名前・`BASH_ENV`・`ENV` を外すため、内部の `bash` と確認コマンドには渡らず再読込もされない。キット自身の `review-dedup.zsh` からの `chk-run.sh --query` 呼び出しは、`bash` を起動する前の `zsh` サブシェルで `BASH_ENV`・`ENV` を外すため起動設定を一度も読まない）。`bash` 自体の起動時の動作はスクリプトのコードより前に走るためキット側からは止められない。起動設定に外す前の環境を見せたくない場合は、`env -u BASH_ENV` などで `BASH_ENV` を外した環境から `chk-run.sh` を呼ぶ。
