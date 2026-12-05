# S-01 UI Context Bridge v1.0 (`v66.3.1`, Section 1 «Документы и подпись»)

Clean-Room MIT | Zero-PII | Строго вне замороженного Слоя I (`src/`, ADR-001) | Calm UI 4±1 (`0` новых кнопок, `<= 5` действий).

## Назначение
- **Онлайн (веб-консоль VPS):** подтягивает `ParentContextV1` и `context_sha256` с серверного `GET /api/registry/documents/:id/context` (Hermes №680), проверяет канонический SHA-256 и неотрицательность сумм P6d на клиенте и передаёт серверный контекст в `FrontierDocGraphBridge.verifyDocument`.
- **Fail-closed при подмене:** при несовпадении `context_sha256`, отрицательной/NaN сумме или `parent_legal_hold: true` немедленно блокирует подпись (`CONTEXT_SHA256_MISMATCH` / `INVALID_AMOUNT_NEGATIVE_OR_NAN` / `PARENT_LEGAL_HOLD_BLOCKED`) без тихого отката в офлайн.
- **Офлайн-APK / недоступность сервера (`503` / сеть):** честно сохраняет детерминированный офлайн-режим с явными пассивными DOM-маркерами `data-context-source="offline_local"` и `data-context-fallback-reason`.
- **ZIP ↔ APK паритет:** `priv/ui/s01_context_bridge.js` и `deploy/mobile/public/app/static/s01_context_bridge.js` побайтово идентичны.
