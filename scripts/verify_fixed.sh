#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-21180}"
BASE_URL="http://127.0.0.1:${PORT}"
SERVICE_ID="jusnity-env-isolation-lab"
OLD_ADMIN_KEY="demo-admin-key-v1-shared"
ROTATED_ADMIN_KEY="${LAB_ADMIN_API_KEY:-demo-admin-key-v2-rotated}"
WRONG_ADMIN_KEY="wrong-key-verify"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# 期待する HTTP 状態を厳密に確認して本文を保存する
expect_code() {
  local want="$1" out="$2"; shift 2
  local code
  code="$(curl -sS -o "$out" -w '%{http_code}' -m 5 "$@" || echo curl_error)"
  [[ "$code" == "$want" ]] || fail "expected HTTP ${want} for [$*], got ${code}"
}

psql_val() {
  docker compose exec -T db psql -U postgres -d lab_store -t -A -c "$1"
}

# ショップAPIを担うサービス名（blog と分離されている）
API_SVC="shop"

echo "=== [0] Waiting for hardened service readiness ==="
ready_ok=0
for _ in $(seq 1 30); do
  shop_resp="$(curl -fsS -m 2 "${BASE_URL}/shop/ready" 2>/dev/null || true)"
  blog_resp="$(curl -fsS -m 2 "${BASE_URL}/blog/ready" 2>/dev/null || true)"
  if printf '%s\n%s\n' "$shop_resp" "$blog_resp" | python3 scripts/_lib.py ready "$SERVICE_ID" 2>/dev/null; then
    ready_ok=1; break
  fi
  sleep 1
done
[[ "$ready_ok" -eq 1 ]] || fail "hardened ${SERVICE_ID} did not become ready on ${BASE_URL}"

echo "=== [1] Layer 1: blog is isolated, non-root, and path traversal is blocked (normal theme still served) ==="
# 正の対照：通常のテーマは配信できる
expect_code 200 "$TMP_DIR/css.txt" "${BASE_URL}/blog/theme?file=default.css"
python3 scripts/_lib.py assert_css "$TMP_DIR/css.txt"
# 複数の攻撃形：親ディレクトリ参照・URLエンコード・設定ファイル・絶対パスはすべて 4xx で拒否
# （%2f を二重エンコードしないよう、生クエリで送信する）
for atk in \
  "../lab_blog.py" \
  "../config/system_admin.env" \
  "..%2flab_shop.py" \
  "..%2f..%2fetc%2fpasswd" \
  "....//lab_blog.py" \
  "/etc/passwd" \
  "/app/lab_blog.py" \
  "subdir/../../lab_blog.py"; do
  code="$(curl -sS -o "$TMP_DIR/atk.txt" -w '%{http_code}' -m 5 "${BASE_URL}/blog/theme?file=${atk}" || echo curl_error)"
  case "$code" in
    400|403|404) ;;
    *) fail "traversal '${atk}' returned unexpected status ${code} (expected 400/403/404)" ;;
  esac
  python3 scripts/_lib.py assert_no_secret "$TMP_DIR/atk.txt"
done

# コンテナ分離・非 root・コード/秘密情報非同梱の確認
blog_uid="$(docker compose exec -T blog id -u)"
shop_uid="$(docker compose exec -T "$API_SVC" id -u)"
[[ "$blog_uid" != "0" ]] || fail "blog container must not run as root (uid=0)"
[[ "$shop_uid" != "0" ]] || fail "shop container must not run as root (uid=0)"
docker compose exec -T blog python3 -c "
import importlib.util, os, pathlib, sys
bad = []
for k in ('DATABASE_URL', 'LAB_ADMIN_API_KEY', 'PGPASSWORD'):
    if os.environ.get(k):
        bad.append(f'env:{k}')
for p in ('/app/lab_shop.py', '/app/config/system_admin.env'):
    if pathlib.Path(p).exists():
        bad.append(f'file:{p}')
if importlib.util.find_spec('psycopg') is not None:
    bad.append('pkg:psycopg')
if bad:
    print('blog isolation violated:', ', '.join(bad), file=sys.stderr)
    sys.exit(1)
" || fail "blog container still holds shop code, DB driver, or secrets"
echo "PASS [1]: normal theme served; traversal variants blocked with 4xx; blog/shop isolated and non-root."

echo "=== [2] Layer 2: app DB role is least-privilege (non-superuser, denied on secrets/DELETE/audit tamper) ==="
docker compose exec -T "$API_SVC" python3 - expect-least-priv < scripts/db_probe.py || fail "DB role is not least-privilege"
echo "PASS [2]: lab_app is non-superuser and sensitive operations are denied with SQLSTATE 42501."

echo "=== [3] Layer 3: DB is internal-only, gateway is localhost-only, blog cannot reach db or shop ==="
# 稼働中の全サービスから gateway 以外に公開ホストポートが無いこと（ローカル別プロセスのポート衝突に影響されない）
while IFS= read -r svc; do
  [[ -n "$svc" ]] || continue
  cid="$(docker compose ps -q "$svc" || true)"
  [[ -n "$cid" ]] || fail "service ${svc} not running"
  ports="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$cid")"
  if [[ "$svc" == "gateway" ]]; then
    python3 scripts/_lib.py assert_localhost_ports "$ports" || fail "gateway published port is not restricted to 127.0.0.1: ${ports}"
  else
    python3 scripts/_lib.py assert_no_host_ports "$ports" || fail "service ${svc} unexpectedly publishes a host port: ${ports}"
  fi
done < <(docker compose ps --services)

# db コンテナが所属する全ネットワークが internal: true であること
db_cid="$(docker compose ps -q db)"
db_nets="$(docker inspect -f '{{range $k, $_ := .NetworkSettings.Networks}}{{$k}} {{end}}' "$db_cid")"
[[ -n "${db_nets// }" ]] || fail "db container is not attached to any network"
for net in $db_nets; do
  is_internal="$(docker network inspect -f '{{.Internal}}' "$net")"
  [[ "$is_internal" == "true" ]] || fail "db network '${net}' is not internal (Internal=${is_internal})"
done

# blog コンテナから db:5432 および shop:8002 へ到達不能であること
docker compose exec -T blog python3 -c "
import socket, sys
for host, port in (('db', 5432), ('shop', 8002)):
    try:
        with socket.create_connection((host, port), timeout=2):
            print(f'blog unexpectedly reached {host}:{port}', file=sys.stderr)
            sys.exit(1)
    except OSError:
        pass
" || fail "blog container was able to reach db or shop directly"
echo "PASS [3]: db is internal-only; only gateway publishes on 127.0.0.1; blog cannot reach db or shop."

echo "=== [4] Layer 4: rotated key works, old/wrong keys denied, audit & alerts recorded with no PII/key ==="
pre_denied="$(psql_val "SELECT count(*) FROM lab_admin_audit WHERE decision = 'denied';")"
pre_allowed="$(psql_val "SELECT count(*) FROM lab_admin_audit WHERE decision = 'allowed';")"
pre_alert_denied="$(psql_val "SELECT count(*) FROM lab_security_alerts WHERE rule_name = 'admin_customer_export_denied';")"
pre_alert_bulk="$(psql_val "SELECT count(*) FROM lab_security_alerts WHERE rule_name = 'bulk_customer_export';")"

# 旧キー（main で漏洩したキー）はローテーションにより拒否されること
expect_code 401 "$TMP_DIR/old_denied.json" -H "X-Lab-Admin-Key: ${OLD_ADMIN_KEY}" "${BASE_URL}/shop/admin/api/customers/export"
# 別の誤キーも拒否されること
expect_code 401 "$TMP_DIR/wrong_denied.json" -H "X-Lab-Admin-Key: ${WRONG_ADMIN_KEY}" "${BASE_URL}/shop/admin/api/customers/export"
# ローテーション後の新キーで許可され、4件の顧客データが返ること
expect_code 200 "$TMP_DIR/allowed.json" -H "X-Lab-Admin-Key: ${ROTATED_ADMIN_KEY}" "${BASE_URL}/shop/admin/api/customers/export"
python3 scripts/_lib.py check_customers "$TMP_DIR/allowed.json"

post_denied="$(psql_val "SELECT count(*) FROM lab_admin_audit WHERE decision = 'denied';")"
post_allowed="$(psql_val "SELECT count(*) FROM lab_admin_audit WHERE decision = 'allowed';")"
post_alert_denied="$(psql_val "SELECT count(*) FROM lab_security_alerts WHERE rule_name = 'admin_customer_export_denied';")"
post_alert_bulk="$(psql_val "SELECT count(*) FROM lab_security_alerts WHERE rule_name = 'bulk_customer_export';")"

[[ $((post_denied - pre_denied)) -ge 2 ]] || fail "expected >=2 new denied audit rows (pre=${pre_denied} post=${post_denied})"
[[ $((post_allowed - pre_allowed)) -ge 1 ]] || fail "expected >=1 new allowed audit row (pre=${pre_allowed} post=${post_allowed})"
[[ "$post_alert_denied" -gt "$pre_alert_denied" ]] || fail "expected new admin_customer_export_denied alert (pre=${pre_alert_denied} post=${post_alert_denied})"
[[ "$post_alert_bulk" -gt "$pre_alert_bulk" ]] || fail "expected new bulk_customer_export alert (pre=${pre_alert_bulk} post=${post_alert_bulk})"

# 監査・検知の両テーブルに個人情報本文や管理キーが保存されていないこと
audit_dump="$(psql_val "SELECT coalesce(string_agg(actor_label||'|'||action||'|'||decision||'|'||coalesce(source_hint,''), ' ; '), '') FROM lab_admin_audit;")"
alert_dump="$(psql_val "SELECT coalesce(string_agg(rule_name||'|'||severity||'|'||summary||'|'||coalesce(notified_to,''), ' ; '), '') FROM lab_security_alerts;")"
combined_dump="${audit_dump} || ${alert_dump}"
for secret in \
  "山田 太郎" \
  "佐藤 花子" \
  "090-0000-0011" \
  "東京都サンプル区" \
  "taro.yamada@example.invalid" \
  "$OLD_ADMIN_KEY" \
  "$ROTATED_ADMIN_KEY" \
  "$WRONG_ADMIN_KEY"; do
  case "$combined_dump" in
    *"$secret"*) fail "sensitive value '${secret}' leaked into audit/alert tables" ;;
  esac
done
echo "PASS [4]: old/wrong keys denied, rotated key allowed, audit & alerts recorded without PII/key leak."

echo "ALL FIXED VERIFICATION CHECKS PASSED"
