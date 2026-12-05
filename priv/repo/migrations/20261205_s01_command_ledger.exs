-- S-01 CommandLedger + DocumentRegistry: PostgreSQL Tier 3 (v66.3.2)
-- Контракт: frontierdoc_archimedes_v66_3_2_command_ledger_and_worm_contract_v1_0.zip
-- schema_version: s01_command_ledger_and_worm_anchor_v1
-- Идемпотентно: IF NOT EXISTS, Слой I (src/) не трогается.

CREATE TABLE IF NOT EXISTS processed_commands (
  command_id        TEXT PRIMARY KEY,
  doc_id            UUID NOT NULL,
  payload_sha256    CHAR(64) NOT NULL,
  status            TEXT NOT NULL CHECK (status IN ('in_flight', 'committed')),
  result_version    BIGINT,
  saved_reason_code TEXT,
  response_json     JSONB,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS entity_versions (
  doc_id     UUID PRIMARY KEY,
  version    BIGINT NOT NULL DEFAULT 0 CHECK (version >= 0),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS worm_anchor_watermarks (
  anchor_seq             BIGSERIAL PRIMARY KEY,
  pg_last_seq            BIGINT NOT NULL CHECK (pg_last_seq >= 0),
  pg_merkle_root         CHAR(64) NOT NULL,
  snapshot_payload_sha256 CHAR(64) NOT NULL,
  raw_input_sha256       CHAR(64) NOT NULL,
  c2sp_origin            TEXT NOT NULL,
  c2sp_tree_size         BIGINT NOT NULL CHECK (c2sp_tree_size >= 0),
  anchored_at            TIMESTAMPTZ NOT NULL DEFAULT now()
);
