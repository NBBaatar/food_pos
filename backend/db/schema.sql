-- food_pos — PostgreSQL schema (Prisma-гүй, шууд SQL)
-- `npm run db:setup` энэ файлыг нэг удаа ажиллуулна. Дахин ажиллуулж болно (idempotent).

CREATE TABLE IF NOT EXISTS departments (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL UNIQUE,
  code       text UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS units (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS positions (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Туслан гүйцэтгэгч компани (хэрэглэгчийг хамааруулна)
CREATE TABLE IF NOT EXISTS companies (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS companies_name_upper ON companies (upper(name));

CREATE TABLE IF NOT EXISTS users (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_no          text NOT NULL UNIQUE,
  first_name           text NOT NULL,
  last_name            text NOT NULL,
  email                text NOT NULL UNIQUE,
  phone                text,
  password_hash        text NOT NULL,
  role                 text NOT NULL DEFAULT 'USER' CHECK (role IN ('ADMIN', 'MANAGER', 'USER')),
  status               text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE')),
  can_login            boolean NOT NULL DEFAULT true,
  must_change_password boolean NOT NULL DEFAULT false,
  department_id        uuid REFERENCES departments (id),
  unit                 text,
  position             text,
  photo_url            text,
  last_login_at        timestamptz,
  failed_login_attempts integer NOT NULL DEFAULT 0,
  locked_until         timestamptz,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  deleted_at           timestamptz
);
CREATE INDEX IF NOT EXISTS users_department_id_idx ON users (department_id);
CREATE INDEX IF NOT EXISTS users_role_status_idx ON users (role, status);
-- Хуучин DB-д түгжээний баганыг нэмнэ (idempotent)
ALTER TABLE users ADD COLUMN IF NOT EXISTS failed_login_attempts integer NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS locked_until timestamptz;
ALTER TABLE users ADD COLUMN IF NOT EXISTS unit text;
ALTER TABLE users ADD COLUMN IF NOT EXISTS position text;
ALTER TABLE users ADD COLUMN IF NOT EXISTS photo_url text;
-- Системд нэвтрэх эрхтэй болон зөвхөн карт эзэмшигч хэрэглэгчийг ялгана
ALTER TABLE users ADD COLUMN IF NOT EXISTS can_login boolean NOT NULL DEFAULT true;
-- Хэрэглэгч нууц үгээ солихыг зөвлөж буйг тэмдэглэнэ (эрх хаахгүй, зөвхөн санамж)
ALTER TABLE users ADD COLUMN IF NOT EXISTS must_change_password boolean NOT NULL DEFAULT false;
-- Админы олгосон нэг удаагийн нэвтрэх код. Үндсэн password_hash-ыг хөндөхгүй:
-- зөвхөн нэг нэвтрэлтэд хэрэглэгдэж, үүссэн сесс logout хүртэл хүчинтэй.
ALTER TABLE users ADD COLUMN IF NOT EXISTS one_time_password_hash text;
ALTER TABLE users ADD COLUMN IF NOT EXISTS one_time_password_expires_at timestamptz;
-- Хэрэглэгчийг туслан гүйцэтгэгч компанид хамааруулна
ALTER TABLE users ADD COLUMN IF NOT EXISTS company_id uuid REFERENCES companies (id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS users_company_id_idx ON users (company_id);

-- Хуучин чөлөөт текст утгуудыг лавлах санд бүртгэж, дараа нь FK-ээр холбоно.
-- Ингэснээр нэгж/албан тушаалын нэрийг өөрчлөхөд хэрэглэгчдийн утга ON UPDATE CASCADE-аар шинэчлэгдэнэ.
INSERT INTO units (name)
SELECT DISTINCT btrim(unit) FROM users WHERE unit IS NOT NULL AND btrim(unit) <> ''
ON CONFLICT (name) DO NOTHING;
INSERT INTO positions (name)
SELECT DISTINCT btrim(position) FROM users WHERE position IS NOT NULL AND btrim(position) <> ''
ON CONFLICT (name) DO NOTHING;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'users_unit_name_fk' AND conrelid = 'users'::regclass
  ) THEN
    ALTER TABLE users
      ADD CONSTRAINT users_unit_name_fk
      FOREIGN KEY (unit) REFERENCES units (name) ON UPDATE CASCADE ON DELETE SET NULL;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'users_position_name_fk' AND conrelid = 'users'::regclass
  ) THEN
    ALTER TABLE users
      ADD CONSTRAINT users_position_name_fk
      FOREIGN KEY (position) REFERENCES positions (name) ON UPDATE CASCADE ON DELETE SET NULL;
  END IF;
END $$;

-- Рольоос гадна хэрэглэгч тус бүрийн нэмэх/хасах эрх
CREATE TABLE IF NOT EXISTS user_permissions (
  user_id         uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  permission_code text NOT NULL,
  allow           boolean NOT NULL,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, permission_code)
);

CREATE TABLE IF NOT EXISTS cards (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  -- Карт уншигч зөвхөн тоон UID уншдаг тул бүхэл тоо
  uid           bigint NOT NULL UNIQUE,
  label         text,
  status        text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'BLOCKED', 'LOST')),
  issued_at     timestamptz NOT NULL DEFAULT now(),
  blocked_at    timestamptz,
  blocked_by_id uuid REFERENCES users (id),
  block_reason  text,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);


CREATE TABLE IF NOT EXISTS card_assignments (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  card_id        uuid NOT NULL REFERENCES cards (id) ON DELETE CASCADE,
  user_id        uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  assigned_at    timestamptz NOT NULL DEFAULT now(),
  released_at    timestamptz,
  assigned_by_id uuid
);
CREATE INDEX IF NOT EXISTS card_assignments_card_id_idx ON card_assignments (card_id);
CREATE INDEX IF NOT EXISTS card_assignments_user_id_idx ON card_assignments (user_id);
-- Нэг карт дээр нэг л идэвхтэй оноолт
CREATE UNIQUE INDEX IF NOT EXISTS card_assignments_one_active_per_card
  ON card_assignments (card_id) WHERE released_at IS NULL;
-- Нэг хэрэглэгч дээр нэг л идэвхтэй карт
CREATE UNIQUE INDEX IF NOT EXISTS card_assignments_one_active_per_user
  ON card_assignments (user_id) WHERE released_at IS NULL;

CREATE TABLE IF NOT EXISTS meal_periods (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code             text NOT NULL UNIQUE CHECK (code IN ('BREAKFAST', 'LUNCH', 'DINNER', 'NIGHT')),
  name             text NOT NULL,
  start_time       text NOT NULL,
  end_time         text NOT NULL,
  crosses_midnight boolean NOT NULL DEFAULT false,
  is_active        boolean NOT NULL DEFAULT true,
  sort_order       integer NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS devices (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code         text NOT NULL UNIQUE,
  name         text NOT NULL,
  location     text,
  api_key_hash text,
  status       text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE')),
  last_seen_at timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS locations (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL,
  status     text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE')),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS locations_name_upper ON locations (upper(name));

-- Хэрэглэгч аль байршилд карт уншуулж болох вэ.
-- Мөр байхгүй = бүх байршилд зөвшөөрнө.
CREATE TABLE IF NOT EXISTS user_locations (
  user_id     uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  location_id uuid NOT NULL REFERENCES locations (id) ON DELETE CASCADE,
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, location_id)
);
CREATE INDEX IF NOT EXISTS user_locations_location_id_idx ON user_locations (location_id);

CREATE TABLE IF NOT EXISTS scan_events (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  idempotency_key text UNIQUE,
  device_id       uuid REFERENCES devices (id),
  location_id     uuid REFERENCES locations (id),
  card_uid        bigint NOT NULL,
  card_id         uuid REFERENCES cards (id),
  user_id         uuid REFERENCES users (id),
  scanned_at      timestamptz(3) NOT NULL,
  received_at     timestamptz(3) NOT NULL DEFAULT now(),
  business_date   date NOT NULL,
  period_id       uuid REFERENCES meal_periods (id),
  decision        text NOT NULL CHECK (decision IN (
                    'ACCEPTED', 'ALREADY_SCANNED', 'UNKNOWN_CARD', 'BLOCKED_CARD',
                    'INACTIVE_USER', 'OUT_OF_WINDOW', 'NO_ACTIVE_CARD', 'WRONG_LOCATION')),
  reason          text,
  clock_skew_ms   integer,
  raw_payload     jsonb
);
CREATE INDEX IF NOT EXISTS scan_events_business_date_period_id_idx ON scan_events (business_date, period_id);
CREATE INDEX IF NOT EXISTS scan_events_user_id_business_date_idx ON scan_events (user_id, business_date);
CREATE INDEX IF NOT EXISTS scan_events_card_uid_idx ON scan_events (card_uid);

-- UID нь зөвхөн тоон утгатай (карт уншигч цифр уншдаг). Хуучин текст баганыг
-- bigint болгоно. Тоон бус (жишээ нь хуучин seed-ийн hex) UID-д давтагдашгүй
-- шинэ тоо олгож, уншилтын түүхтэй холбоог нь хадгална.
DO $$
DECLARE
  next_uid bigint;
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = current_schema()
       AND table_name = 'cards' AND column_name = 'uid' AND data_type <> 'bigint'
  ) THEN
    DROP INDEX IF EXISTS cards_uid_upper;
    SELECT GREATEST(
             COALESCE(MAX(NULLIF(regexp_replace(uid, '\D', '', 'g'), '')::bigint), 0),
             9000000000
           ) + 1
      INTO next_uid
      FROM cards;
    CREATE TEMP TABLE legacy_card_uid ON COMMIT DROP AS
      SELECT id,
             uid AS old_uid,
             (next_uid + row_number() OVER (ORDER BY created_at, id))::bigint AS new_uid
        FROM cards
       WHERE uid !~ '^\d+$';
    UPDATE scan_events s
       SET card_uid = m.new_uid::text
      FROM legacy_card_uid m
     WHERE s.card_uid = m.old_uid;
    UPDATE cards c
       SET uid = m.new_uid::text
      FROM legacy_card_uid m
     WHERE c.id = m.id;
    ALTER TABLE cards ALTER COLUMN uid TYPE bigint USING uid::bigint;
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = current_schema()
       AND table_name = 'scan_events' AND column_name = 'card_uid' AND data_type <> 'bigint'
  ) THEN
    -- Цифргүй хуучин утгыг (жишээ нь гараар оруулсан үсэг) md5-ээр тогтвортой тоо болгоно
    ALTER TABLE scan_events
      ALTER COLUMN card_uid TYPE bigint
      USING COALESCE(
        NULLIF(regexp_replace(card_uid, '\D', '', 'g'), '')::bigint,
        ('x' || substr(md5(card_uid), 1, 15))::bit(60)::bigint
      );
  END IF;
END $$;
-- Хуучин DB-д байршлын холбоосыг нэмнэ (idempotent)
ALTER TABLE scan_events ADD COLUMN IF NOT EXISTS location_id uuid REFERENCES locations (id);
-- Шинэ decision утгыг хуучин CHECK-тэй DB-д ч зөвшөөрнө
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid = 'scan_events'::regclass
       AND conname = 'scan_events_decision_check'
       AND pg_get_constraintdef(oid) NOT LIKE '%WRONG_LOCATION%'
  ) THEN
    ALTER TABLE scan_events DROP CONSTRAINT scan_events_decision_check;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid = 'scan_events'::regclass
       AND conname = 'scan_events_decision_check'
  ) THEN
    ALTER TABLE scan_events ADD CONSTRAINT scan_events_decision_check CHECK (decision IN (
      'ACCEPTED', 'ALREADY_SCANNED', 'UNKNOWN_CARD', 'BLOCKED_CARD',
      'INACTIVE_USER', 'OUT_OF_WINDOW', 'NO_ACTIVE_CARD', 'WRONG_LOCATION'));
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS scan_events_received_at_idx ON scan_events (received_at);
CREATE INDEX IF NOT EXISTS scan_events_location_received_idx ON scan_events (location_id, received_at DESC);

CREATE TABLE IF NOT EXISTS meal_records (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  scan_event_id bigint NOT NULL UNIQUE REFERENCES scan_events (id) ON DELETE CASCADE,
  user_id       uuid NOT NULL REFERENCES users (id),
  card_id       uuid NOT NULL REFERENCES cards (id),
  period_id     uuid NOT NULL REFERENCES meal_periods (id),
  business_date date NOT NULL,
  scanned_at    timestamptz(3) NOT NULL,
  source        text NOT NULL DEFAULT 'KIOSK',
  voided_at     timestamptz(3),
  voided_by_id  uuid,
  void_reason   text,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS meal_records_business_date_idx ON meal_records (business_date);
CREATE INDEX IF NOT EXISTS meal_records_business_date_period_id_idx ON meal_records (business_date, period_id);
CREATE INDEX IF NOT EXISTS meal_records_user_id_business_date_idx ON meal_records (user_id, business_date);
-- Нэг карт нэг бизнес өдрийн нэг хоолонд зөвхөн нэг удаа (цуцлагдаагүй бол)
CREATE UNIQUE INDEX IF NOT EXISTS meal_records_active_card_period
  ON meal_records (card_id, business_date, period_id) WHERE voided_at IS NULL;
-- Нэг хэрэглэгч нэг хоолонд зөвхөн нэг удаа (карт солигдсон ч)
CREATE UNIQUE INDEX IF NOT EXISTS meal_records_active_user_period
  ON meal_records (user_id, business_date, period_id) WHERE voided_at IS NULL;

CREATE TABLE IF NOT EXISTS refresh_tokens (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  ip         text,
  user_agent text,
  -- Нэг удаагийн кодоор эхэлсэн сесс. Сессийн туршид роль дээрх эрх хэвээр
  -- үйлчилж, зөвхөн нууц үг солихдоо одоогийн нууц үг шаардахгүй.
  one_time_session boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS one_time_session boolean NOT NULL DEFAULT false;
CREATE INDEX IF NOT EXISTS refresh_tokens_user_id_idx ON refresh_tokens (user_id);

CREATE TABLE IF NOT EXISTS audit_logs (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_id   uuid REFERENCES users (id),
  action     text NOT NULL,
  entity     text NOT NULL,
  entity_id  text,
  before     jsonb,
  after      jsonb,
  ip         text,
  user_agent text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS audit_logs_created_at_idx ON audit_logs (created_at);

CREATE TABLE IF NOT EXISTS settings (
  key        text PRIMARY KEY,
  value      jsonb NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
