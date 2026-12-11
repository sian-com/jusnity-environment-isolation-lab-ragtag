FROM python:3.12-slim AS base

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# 修正：非 root の最小権限ユーザーを作成（UID 10001）
RUN groupadd -r -g 10001 appuser && useradd -r -u 10001 -g appuser -s /usr/sbin/nologin appuser
WORKDIR /app

# ブログ用イメージ：lab_blog.py とテーマのみを含め、ショップのコードや DB ドライバ（psycopg）は同梱しない
FROM base AS blog
COPY requirements-blog.txt .
RUN pip install --no-cache-dir -r requirements-blog.txt
COPY --chown=appuser:appuser lab_blog.py ./
COPY --chown=appuser:appuser blog_themes ./blog_themes
USER appuser
EXPOSE 8001
CMD ["uvicorn", "lab_blog:app", "--host", "0.0.0.0", "--port", "8001"]

# ショップ用イメージ：lab_shop.py のみを含め、管理設定ファイル（config/）はイメージに含めない
FROM base AS shop
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY --chown=appuser:appuser lab_shop.py ./
USER appuser
EXPOSE 8002
CMD ["uvicorn", "lab_shop:app", "--host", "0.0.0.0", "--port", "8002"]
