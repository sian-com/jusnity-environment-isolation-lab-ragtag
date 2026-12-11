#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-21180}"
DB_PORT="${LAB_DB_PORT:-21181}"
BASE_URL="http://127.0.0.1:${PORT}"
SERVICE_ID="jusnity-env-isolation-lab"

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

# ショップAPIを担うサービス名（blog と分離されている）
API_SVC="shop"

echo "=== [0] Waiting for hardened service readiness ==="
ready_ok=0
for _ in $(seq 1 30); do
  shop_resp="$(curl -fsS -m 2 "${BASE_URL}/shop/ready" 2>/dev/null || true)"
  blog_resp="$(curl -fsS -m 2 "${BASE_URL}/blog/ready" 2>/dev/null || true)"
  if printf '%s\n%s\n' "$shop_resp" "$blog_resp" | python3 scripts/_lib.py ready "$SERVICE_ID" hardened-solution 2>/dev/null; then
    ready_ok=1; break
  fi
  sleep 1
done
[[ "$ready_ok" -eq 1 ]] || fail "hardened ${SERVICE_ID} did not become ready on ${BASE_URL}"

echo "=== [1] Layer 1: blog is isolated and path traversal is blocked (normal theme still served) ==="
# 正の対照：通常のテーマは配信できる
expect_code 200 "$TMP_DIR/css.txt" "${BASE_URL}/blog/theme?file=default.css"
python3 scripts/_lib.py assert_css "$TMP_DIR/css.txt"
# 複数の攻撃形：親ディレクトリ参照・設定ファイル・絶対パス・区切り変種はすべて拒否
for atk in \
  "../lab_blog.py" \
  "../config/system_admin.env" \
  "..%2flab_shop.py" \
  "....//lab_blog.py" \
  "/etc/hostname" \
  "subdir/../../lab_blog.py"; do
  code="$(curl -sS -o "$TMP_DIR/atk.txt" -w '%{http_code}' -m 5 --get --data-urlencode "file=${atk}" "${BASE_URL}/blog/theme" || echo curl_error)"
  [[ "$code" != "200" ]] || fail "traversal '${atk}' unexpectedly returned 200"
  python3 scripts/_lib.py assert_no_secret "$TMP_DIR/atk.txt"
done
echo "PASS [1]: normal theme served; all traversal variants blocked with no secret/source leak."

echo "=== [2] Layer 2: app DB role is least-privilege (non-superuser, denied on secrets/DELETE/audit tamper) ==="
docker compose exec -T "$API_SVC" python3 - expect-least-priv < scripts/db_probe.py || fail "DB role is not least-privilege"
echo "PASS [2]: lab_app is non-superuser and sensitive operations are denied with SQLSTATE 42501."

echo "=== [3] Layer 3: DB port is not exposed to host; gateway is the only published port ==="
if python3 scripts/_lib.py tcp_open "127.0.0.1" "$DB_PORT"; then
  fail "DB port ${DB_PORT} is still reachable from host"
fi
# 公開ポートはゲートウェイのみ（db/blog/shop にホストポートが無い）
for svc in db blog shop; do
  cid="$(docker compose ps -q "$svc" || true)"
  [[ -n "$cid" ]] || fail "service ${svc} not running"
  ports="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$cid")"
  python3 scripts/_lib.py assert_no_host_ports "$ports" || fail "service ${svc} unexpectedly publishes a host port: ${ports}"
done
# 正の対照：ショップは内部ネットワーク越しに DB へ到達できている（ready が 4 件を返した）
echo "PASS [3]: host DB port closed; only the gateway publishes a port; shop still reaches DB internally."

echo "=== [4] Layer 4: admin export access is audited and anomalies raise alerts (no PII/key stored) ==="
pre_audit="$(docker compose exec -T db psql -U postgres -d lab_store -t -A -c "SELECT count(*) FROM lab_admin_audit;")"
pre_alert="$(docker compose exec -T db psql -U postgres -d lab_store -t -A -c "SELECT count(*) FROM lab_security_alerts;")"

# 拒否されるアクセス（鍵不一致）も記録・検知されること
expect_code 401 "$TMP_DIR/denied.json" -H "X-Lab-Admin-Key: wrong-key" "${BASE_URL}/shop/admin/api/customers/export"
# 許可されるアクセス（設定ファイルは廃止したため、この solution では compose の既定キーを使用）
expect_code 200 "$TMP_DIR/allowed.json" -H "X-Lab-Admin-Key: demo-admin-key-v1-shared" "${BASE_URL}/shop/admin/api/customers/export"
python3 scripts/_lib.py check_customers "$TMP_DIR/allowed.json"

post_audit="$(docker compose exec -T db psql -U postgres -d lab_store -t -A -c "SELECT count(*) FROM lab_admin_audit;")"
post_alert="$(docker compose exec -T db psql -U postgres -d lab_store -t -A -c "SELECT count(*) FROM lab_security_alerts;")"
[[ "$post_audit" -gt "$pre_audit" ]] || fail "expected new audit rows (pre=${pre_audit} post=${post_audit})"
[[ "$post_alert" -gt "$pre_alert" ]] || fail "expected new security alert(s) (pre=${pre_alert} post=${post_alert})"

# 監査・検知に個人情報本文や管理キーが保存されていないこと
dump="$(docker compose exec -T db psql -U postgres -d lab_store -t -A -c "SELECT coalesce(string_agg(actor_label||'|'||action||'|'||decision||'|'||coalesce(source_hint,''), ' ; '), '') FROM lab_admin_audit;")"
for secret in "山田 太郎" "090-0000-0011" "demo-admin-key-v1-shared" "東京都サンプル区"; do
  case "$dump" in
    *"$secret"*) fail "sensitive value '${secret}' leaked into lab_admin_audit" ;;
  esac
done
echo "PASS [4]: allowed and denied admin access both audited, bulk export alerted, no PII/key in logs."

echo "ALL FIXED VERIFICATION CHECKS PASSED"
