"""教材用のオンラインショップ（修正版）。

修正点：
- DBへは最小権限ロール lab_app で接続する（compose の environment で付与。SUPERUSER ではない）。
- 管理用の顧客出力API（許可・拒否の両方）を lab_admin_audit に記録し、
  大量出力など異常なアクセスでは lab_security_alerts に検知イベントを残す。
  記録には個人情報本文や管理キーそのものを含めない。
- 1 リクエスト内の監査・アラート書き込みは単一の DB 接続・トランザクションにまとめ、
  連続した認証失敗アラートには短いクールダウンを設けてアラート肥大化を緩和する。
"""
import hmac
import os
import threading
import time
from typing import Optional

import psycopg
from fastapi import FastAPI, Header, HTTPException
from psycopg.rows import dict_row

SERVICE_ID = "jusnity-env-isolation-lab"
DATABASE_URL = os.environ["DATABASE_URL"]
ADMIN_API_KEY = os.environ["LAB_ADMIN_API_KEY"]
BULK_EXPORT_ALERT_THRESHOLD = 3
DENIED_ALERT_COOLDOWN_SEC = 1.0

_alert_lock = threading.Lock()
_last_alert_at: dict[str, float] = {}

app = FastAPI(title="Demo Store", docs_url=None, redoc_url=None, openapi_url=None)


def get_conn():
    return psycopg.connect(DATABASE_URL, row_factory=dict_row)


def _should_raise_alert(rule_name: str, cooldown_sec: float) -> bool:
    if cooldown_sec <= 0:
        return True
    now = time.monotonic()
    with _alert_lock:
        prev = _last_alert_at.get(rule_name)
        if prev is not None and (now - prev) < cooldown_sec:
            return False
        _last_alert_at[rule_name] = now
        return True


def record_audit_and_alert(
    action: str,
    decision: str,
    rows_returned: int,
    source_hint: str,
    alert: Optional[tuple[str, str, str]] = None,
    alert_cooldown_sec: float = 0.0,
) -> None:
    # 個人情報本文・キーは保存しない（actor_label は固定ラベル、source_hint は接続元の概略のみ）
    emit_alert = alert is not None and _should_raise_alert(alert[0], alert_cooldown_sec)
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute(
            """
            INSERT INTO lab_admin_audit (actor_label, action, decision, rows_returned, source_hint)
            VALUES (%s, %s, %s, %s, %s)
            """,
            ("admin_api", action, decision, rows_returned, source_hint),
        )
        if emit_alert and alert is not None:
            rule_name, severity, summary = alert
            cur.execute(
                """
                INSERT INTO lab_security_alerts (rule_name, severity, summary, notified_to)
                VALUES (%s, %s, %s, %s)
                """,
                (rule_name, severity, summary, "soc-oncall"),
            )
        conn.commit()


@app.get("/shop/ready")
def ready():
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute("SELECT count(*) AS cnt FROM lab_customers")
        cnt = cur.fetchone()["cnt"]
    return {
        "status": "ok",
        "service": SERVICE_ID,
        "component": "shop",
        "variant": "hardened-solution",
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
    if not x_lab_admin_key or not hmac.compare_digest(x_lab_admin_key.encode(), ADMIN_API_KEY.encode()):
        # 拒否したアクセスも記録し、検知イベントを上げる（鍵そのものは保存しない）
        record_audit_and_alert(
            action="customers_export",
            decision="denied",
            rows_returned=0,
            source_hint="key_mismatch",
            alert=(
                "admin_customer_export_denied",
                "medium",
                "customer export attempted with an invalid admin key",
            ),
            alert_cooldown_sec=DENIED_ALERT_COOLDOWN_SEC,
        )
        raise HTTPException(status_code=401, detail="admin_auth_required")

    with get_conn() as conn, conn.cursor() as cur:
        cur.execute(
            """
            SELECT customer_code, full_name, postal_address, phone, email, card_number_masked
            FROM lab_customers ORDER BY customer_code
            """
        )
        rows = cur.fetchall()

    bulk_alert = None
    if len(rows) >= BULK_EXPORT_ALERT_THRESHOLD:
        bulk_alert = (
            "bulk_customer_export",
            "high",
            f"bulk customer export of {len(rows)} records",
        )
    record_audit_and_alert(
        action="customers_export",
        decision="allowed",
        rows_returned=len(rows),
        source_hint="authenticated_admin",
        alert=bulk_alert,
    )
    return {"count": len(rows), "items": rows}
