"""教材用のオンラインショップ（架空。実在の製品・サービスを模したものではありません）。"""
import hmac
import os
from typing import Optional

import psycopg
from fastapi import FastAPI, Header, HTTPException
from psycopg.rows import dict_row

SERVICE_ID = "jusnity-env-isolation-lab"
DATABASE_URL = os.environ["DATABASE_URL"]
ADMIN_API_KEY = os.environ["LAB_ADMIN_API_KEY"]

app = FastAPI(title="Demo Store", docs_url=None, redoc_url=None, openapi_url=None)


def get_conn():
    return psycopg.connect(DATABASE_URL, row_factory=dict_row)


@app.get("/shop/ready")
def ready():
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute("SELECT count(*) AS cnt FROM lab_customers")
        cnt = cur.fetchone()["cnt"]
    return {
        "status": "ok",
        "service": SERVICE_ID,
        "component": "shop",
        "variant": "vulnerable-main",
        "customers_seeded": cnt,
    }


@app.get("/shop/api/products")
def list_products():
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute("SELECT product_code, title, price_yen FROM lab_products ORDER BY product_code")
        rows = cur.fetchall()
    return {"count": len(rows), "items": rows}


@app.get("/shop/admin/api/customers/export")
def export_customers(x_lab_admin_key: Optional[str] = Header(default=None)):
    # 管理用の顧客一括出力 API。
    # 不備1：環境全体で共有している1つの管理キー（設定ファイル config/system_admin.env）だけで全顧客を出力できる。
    # 不備2：DB へはスーパーユーザーの lab_sysadmin で接続している（DATABASE_URL）。
    # 不備3：管理操作の記録も、異常の通知もしていない（lab_admin_audit / lab_security_alerts は用意だけされ未使用）。
    if not x_lab_admin_key or not hmac.compare_digest(x_lab_admin_key.encode(), ADMIN_API_KEY.encode()):
        raise HTTPException(status_code=401, detail="admin_auth_required")
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute(
            """
            SELECT customer_code, full_name, postal_address, phone, email, card_number_masked
            FROM lab_customers ORDER BY customer_code
            """
        )
        rows = cur.fetchall()
    return {"count": len(rows), "items": rows}
