-- Tier 3: Off-Chain хранилище персональных данных (ст. 21 152-ФЗ).
--
-- В цепь Меркла попадает только солёный токен (pii_token). Сами ПДн лежат
-- здесь и могут быть физически удалены по требованию субъекта ПДн без
-- разрушения криптографической цепи.

CREATE TABLE IF NOT EXISTS edms_pii_vault (
    pii_token       text        PRIMARY KEY,
    -- Зашифрованное содержимое ПДн (ФИО, СНИЛС и т.п.). Шифрование на стороне
    -- приложения; здесь хранится только шифртекст.
    ciphertext      bytea       NOT NULL,
    -- Идентификатор ключа шифрования (ротация без перезаписи строки).
    key_id          text        NOT NULL,
    -- Ссылка на документ/узлы, где встречается токен (для аудита).
    linked_doc_ids  text[]      NOT NULL DEFAULT '{}',
    created_at      timestamptz NOT NULL DEFAULT now(),
    -- Срок, после которого запись обязана быть удалена (минимизация данных).
    erase_after     timestamptz
);

CREATE INDEX IF NOT EXISTS edms_pii_vault_erase_idx
    ON edms_pii_vault (erase_after)
    WHERE erase_after IS NOT NULL;

CREATE INDEX IF NOT EXISTS edms_pii_vault_docs_idx
    ON edms_pii_vault USING gin (linked_doc_ids);

COMMENT ON TABLE edms_pii_vault IS
    'Off-Chain ПДн по ст. 21 152-ФЗ: физическое DELETE возможно без разрушения Меркла';
