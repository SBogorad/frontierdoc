# Реестр проверяющих актов приёмки (Ed25519).

Отдельный файл, чтобы **ключ владельца не пересекался с ключом агента-проверяющего**.
Ключ агента `zed` остаётся в `acceptance/trusted_keys.json` и подписывает
`build_attestation.json`; здесь — только те, кто подписывает акты приёмки.

- Приватный ключ проверяющего хранится **вне репозитория**:
  `~/.config/frontier_doc/droid_ed25519.key` (режим 0600), переопределяется
  `FRONTIERDOC_ACCEPTANCE_KEY`.
- Записи добавляет `scripts/acceptance_record.py create`; вручную править
  публичные ключи не нужно.
- Проверка: `scripts/acceptance_record.py verify --file acceptance/<версия>-acceptance.json`.

```json
{ "verifiers": [] }
```
