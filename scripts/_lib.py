#!/usr/bin/env python3
"""reproduce.sh / verify_fixed.sh から呼ばれる小さな判定ヘルパー（標準ライブラリのみ）。

いずれのサブコマンドも、合格なら終了コード0・不合格なら終了コード1を返すか、
必要な値を1つだけ標準出力に印字する。別プロセスの環境変数一括取得などは行わない。
"""
import json
import socket
import sys


def _die(msg: str) -> "NoReturn":  # type: ignore[name-defined]
    print(msg, file=sys.stderr)
    sys.exit(1)


def cmd_ready(service_id: str) -> int:
    lines = [ln for ln in sys.stdin.read().splitlines() if ln.strip()]
    if len(lines) < 2:
        return 1
    try:
        shop = json.loads(lines[0])
        blog = json.loads(lines[1])
    except Exception:
        return 1
    ok = (
        shop.get("service") == service_id and shop.get("component") == "shop"
        and shop.get("customers_seeded") == 4
        and blog.get("service") == service_id and blog.get("component") == "blog"
    )
    return 0 if ok else 1


def cmd_env_value(path: str, key: str) -> int:
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                line = line.strip()
                if line.startswith(f"{key}="):
                    print(line.split("=", 1)[1])
                    return 0
    except OSError:
        pass
    print("NONE")
    return 0


def cmd_check_customers(path: str) -> int:
    try:
        with open(path, encoding="utf-8") as fh:
            obj = json.load(fh)
    except Exception as exc:
        _die(f"could not parse customer export: {exc}")
    items = obj.get("items", [])
    if obj.get("count") != 4 or len(items) != 4:
        _die(f"expected 4 customer records, got count={obj.get('count')} len={len(items)}")
    codes = sorted(x.get("customer_code") for x in items)
    if codes != ["CU-3001", "CU-3002", "CU-3003", "CU-3004"]:
        _die(f"unexpected customer codes {codes}")
    names = {x.get("full_name") for x in items}
    if "山田 太郎" not in names:
        _die("expected fictional PII (山田 太郎) in the exported records")
    return 0


def cmd_tcp_open(host: str, port: str) -> int:
    try:
        with socket.create_connection((host, int(port)), timeout=3):
            return 0
    except OSError:
        return 1


def main() -> int:
    if len(sys.argv) < 2:
        _die("usage: _lib.py <subcommand> [args...]")
    sub = sys.argv[1]
    args = sys.argv[2:]
    table = {
        "ready": cmd_ready,
        "env_value": cmd_env_value,
        "check_customers": cmd_check_customers,
        "tcp_open": cmd_tcp_open,
    }
    if sub not in table:
        _die(f"unknown subcommand {sub!r}")
    return table[sub](*args)


if __name__ == "__main__":
    sys.exit(main())
