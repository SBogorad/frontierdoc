-- Tier 3: двухтемпоральные узлы AST СЭД (SQL:2011 System-Versioned).
-- Оси времени: valid_period (когда факт действовал в реальности) и
-- sys_period (когда запись существовала в системе).
--
-- Поля NLVK (Том 44, Legal Control Plane):
--   source_observed_at — момент наблюдения первоисточника,
--   owner_role         — роль-владелец записи,
--   status             — жизненный цикл, включая PENDING_EFFECT (теневая репетиция).

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE IF NOT EXISTS edms_bitemporal_ast_nodes (
    node_id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    doc_id              text        NOT NULL,
    revision            integer     NOT NULL,
    ast_payload         jsonb       NOT NULL,

    -- Ось действительности (Valid Time)
    valid_period        daterange   NOT NULL,

    -- Ось системного времени (Transaction Time)
    sys_period          tstzrange   NOT NULL DEFAULT tstzrange(now(), NULL, '[)'),

    -- NLVK / Legal Control Plane (Том 44)
    source_observed_at  timestamptz NOT NULL,
    owner_role          text        NOT NULL,
    status              text        NOT NULL DEFAULT 'ACTIVE'
                        CHECK (status IN ('PENDING_EFFECT', 'ACTIVE', 'SUPERSEDED', 'VOIDED')),

    -- Целостность: та же связка (doc_id, revision) не может быть
    -- активна дважды на пересекающихся интервалах действительности.
    CONSTRAINT edms_bitemporal_no_overlap
        EXCLUDE USING gist (doc_id WITH =, revision WITH =, valid_period WITH &&)
);

-- Горячий путь: «состояние документа на дату» (AS OF Valid Time).
CREATE INDEX IF NOT EXISTS edms_bitemporal_doc_valid_idx
    ON edms_bitemporal_ast_nodes USING gist (doc_id, valid_period);

-- Горячий путь: «что система знала на момент» (AS OF System Time).
CREATE INDEX IF NOT EXISTS edms_bitemporal_sys_idx
    ON edms_bitemporal_ast_nodes USING gist (sys_period);

-- Отложенные эффекты (теневая репетиция) — отдельный частичный индекс.
CREATE INDEX IF NOT EXISTS edms_bitemporal_pending_idx
    ON edms_bitemporal_ast_nodes (source_observed_at)
    WHERE status = 'PENDING_EFFECT';

COMMENT ON TABLE edms_bitemporal_ast_nodes IS
    'Двухтемпоральные узлы AST СЭД (valid/sys period), NLVK-поля по Тому 44';
