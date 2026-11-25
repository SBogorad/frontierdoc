# Пакет «Эгиды» для v57.0.0: Контур доверия WebRTC (Ed25519), честный E2EE и защита Dogfooding

Автор: Куратор-Верификатор «Эгида» (Clean-Room, MIT, 0 внешних зависимостей).
Реализует все 5 обязательных инвариантов безопасности из акта №162 без изменения замороженного Слоя I (`32 / 109 / 33 / 93`).

## Состав пакета
1. `lib/frontier_doc/security/v57_trust_guard.ex` — серверный модуль на чистом OTP `:crypto`:
   - `sign_sdp_envelope/2`, `verify_sdp_envelope/3`, `safety_code/2` — защита сигналинга SDP от MITM/replay (Ed25519 + 6-значный код сверки).
   - `transport_security_badge/2` — честный индикатор `P2P E2EE` vs `SFU (шифрование до узла)` vs `SFU E2EE (SFrame)`.
   - `sanitize_diagnostics/1` — санитайзер техлогов «Пульта самопроверки» (белый список + маскировка Bearer/IP).
   - `build_comment_record/2` — серверная подстановка `author_kind` строго из проверенного токена.
2. `test/v57_trust_guard_test.exs` — 5 ExUnit-тестов для `mix test`.
3. `priv/ui/v57_trust_guard.js` + `scripts/test_v57_trust_guard.mjs` — клиентский модуль + автотесты (`V57_TRUST_GUARD_TEST_OK 4/4`), включая preflight прав камеры/микрофона в Android WebView.
