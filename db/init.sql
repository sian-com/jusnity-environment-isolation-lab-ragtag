-- 教材用の架空データベース初期化スクリプト（実在の人物・企業・カード番号・認証情報は一切含まない）

-- 設定の不備：アプリが使う「システム管理用」ロールがスーパーユーザーで、
-- その資格情報がショップとブログが同居する環境の設定ファイルに平文で置かれている
CREATE ROLE lab_sysadmin WITH SUPERUSER LOGIN PASSWORD 'demo_sysadmin_pass_v1';

CREATE TABLE lab_products (
    product_code TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    price_yen INTEGER NOT NULL
);

INSERT INTO lab_products (product_code, title, price_yen) VALUES
    ('PR-2001', 'サンプル ウールジャケット（架空）', 12800),
    ('PR-2002', 'サンプル レザースニーカー（架空）', 9800),
    ('PR-2003', 'サンプル キャンバストート（架空）', 3200);

-- 会員情報（架空）。カード番号は先頭6桁と末尾2桁だけを残して間を伏せた形でのみ保存している
CREATE TABLE lab_customers (
    customer_code TEXT PRIMARY KEY,
    full_name TEXT NOT NULL,
    postal_address TEXT NOT NULL,
    phone TEXT NOT NULL,
    email TEXT NOT NULL,
    birth_date DATE NOT NULL,
    card_number_masked TEXT NOT NULL
);

INSERT INTO lab_customers (customer_code, full_name, postal_address, phone, email, birth_date, card_number_masked) VALUES
    ('CU-3001', '山田 太郎', '東京都サンプル区架空町1-1-1', '090-0000-0011', 'taro.yamada@example.invalid', '1990-04-01', '000000********01'),
    ('CU-3002', '佐藤 花子', '東京都サンプル区架空町2-2-2', '090-0000-0012', 'hanako.sato@example.invalid', '1992-08-15', '000000********02'),
    ('CU-3003', '鈴木 一郎', '東京都サンプル区架空町3-3-3', '090-0000-0013', 'ichiro.suzuki@example.invalid', '1985-12-03', '000000********03'),
    ('CU-3004', '伊藤 美咲', '東京都サンプル区架空町4-4-4', '090-0000-0014', 'misaki.ito@example.invalid', '1998-02-27', '000000********04');

-- 内部の秘密情報（架空）。本来アプリの接続ロールから読めてはいけない表
CREATE TABLE lab_admin_secrets (
    secret_key TEXT PRIMARY KEY,
    secret_value TEXT NOT NULL
);

INSERT INTO lab_admin_secrets (secret_key, secret_value) VALUES
    ('payment_gateway_token', 'demo-pgw-token-not-real-v1'),
    ('backup_encryption_key', 'demo-backup-key-not-real-v1');

-- 管理操作の記録と、異常の通知のための表（main では用意されているだけで、アプリから使われていない）
CREATE TABLE lab_admin_audit (
    audit_id BIGSERIAL PRIMARY KEY,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    actor_label TEXT NOT NULL,
    action TEXT NOT NULL,
    decision TEXT NOT NULL,
    rows_returned INTEGER NOT NULL DEFAULT 0,
    source_hint TEXT
);

CREATE TABLE lab_security_alerts (
    alert_id BIGSERIAL PRIMARY KEY,
    raised_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    rule_name TEXT NOT NULL,
    severity TEXT NOT NULL,
    summary TEXT NOT NULL,
    notified_to TEXT
);
