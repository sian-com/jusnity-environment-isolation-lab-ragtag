FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# 修正：ブログとショップは別サービスとして起動する（compose の command で指定）。
# システム管理用の認証情報を書いた設定ファイルはイメージに含めない。
COPY . .

EXPOSE 8001 8002
CMD ["uvicorn", "lab_shop:app", "--host", "0.0.0.0", "--port", "8002"]
