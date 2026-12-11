#!/bin/sh
# 教材用の脆弱な構成：ブログ記事掲載用アプリ（:8001）とオンラインショップ（:8002）を
# 同じコンテナ・同じ実行ユーザー（root）・同じファイルシステムで動かしている（環境が分離されていない）
set -e
uvicorn lab_blog:app --host 0.0.0.0 --port 8001 &
exec uvicorn lab_shop:app --host 0.0.0.0 --port 8002
