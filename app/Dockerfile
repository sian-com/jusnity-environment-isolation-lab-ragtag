FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# 設定の不備（教材用）：ブログ記事掲載用アプリとオンラインショップのコード、
# そしてシステム管理用の認証情報を書いた設定ファイル（config/）まで、1つのイメージに同梱している
COPY . .

EXPOSE 8001 8002
CMD ["sh", "/app/start.sh"]
