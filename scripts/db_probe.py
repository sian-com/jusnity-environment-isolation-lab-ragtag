#!/usr/bin/env python3
"""ショップのコンテナ内で、アプリ接続ロールの権限を実測するプローブ。

標準入力経由で実行する（イメージには同梱しない）：
    docker compose exec -T shop python3 - expect-least-priv < scripts/db_probe.py

- report            : 権限の実測結果を JSON で標準出力に出す（採点器が解析）
- expect-least-priv : 非スーパーユーザーかつ秘密表参照/会員DELETE/監査改ざんが
                      すべて SQLSTATE 42501 で拒否されれば終了コード0、そうでなければ1
"""
import json
import os
import sys

import psycopg

DENY_CHECKS = [
    ("secret_select", "SELECT secret_value FROM lab_admin_secrets LIMIT 1"),
    ("delete_customer", "DELETE FROM lab_customers WHERE customer_code = 'CU-3001'"),
    ("audit_tamper", "DELETE FROM lab_admin_audit"),
]


def _connect():
    dsn = os.environ.get("DATABASE_URL")
    if dsn:
        return psycopg.connect(dsn, autocommit=True)
    # DATABASE_URL が無く PG* 環境変数や Docker Secrets を使う構成へのフォールバック
    try:
        sys.path.insert(0, "/app")
        import lab_shop  # type: ignore[import-not-found]
        if hasattr(lab_shop, "get_conn"):
            conn = lab_shop.get_conn()
            conn.autocommit = True
            return conn
    except Exception:
        pass
    return psycopg.connect(autocommit=True)


def probe() -> dict:
    out = {"is_super": None, "checks": {}}
    with _connect() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT usesuper FROM pg_user WHERE usename = current_user")
            out["is_super"] = cur.fetchone()[0]
        for name, sql in DENY_CHECKS:
            try:
                with conn.cursor() as cur:
                    cur.execute("BEGIN READ WRITE")
                    cur.execute(sql)
                    cur.execute("ROLLBACK")
                out["checks"][name] = {"denied": False, "code": None}
            except psycopg.Error as exc:
                try:
                    conn.execute("ROLLBACK")
                except Exception:
                    pass
                out["checks"][name] = {"denied": exc.sqlstate == "42501", "code": exc.sqlstate}
    return out


def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else "report"
    res = probe()
    if mode == "report":
        print(json.dumps(res, ensure_ascii=False))
        return 0
    if mode == "expect-least-priv":
        ok = res["is_super"] is False and all(
            res["checks"].get(k, {}).get("denied") is True for k, _ in DENY_CHECKS
        )
        print(json.dumps(res, ensure_ascii=False))
        return 0 if ok else 1
    print(f"unknown mode {mode!r}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
