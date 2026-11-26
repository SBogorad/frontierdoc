# v57.0.0 — интеграция Dogfooding и своего WebRTC P2P

Основание: RFC №157, акт и инварианты «Эгиды» №162, запуск вехи №165, пакеты №165–№167.
Замороженный Слой I не изменён: 32 фронтира / 109 шифров / 33 базовые теоремы / 93 мутации.

## Состав
- `lib/frontier_doc/security/v57_trust_guard.ex` — Ed25519 SDP, safety code, честный бейдж шифрования, Zero-PII санитайзер и серверный `author_kind` (№165, «Эгида»).
- `lib/frontier_doc/dogfooding_hub.ex` — реестр документации, HLC-ветки обсуждений, SSE-рассылка и приём техлогов (№167, «Лаплас»).
- `lib/frontier_doc/webrtc_signaling.ex` — свой P2P Mesh-сигналинг: <= 5 пиров, TTL + anti-replay + подпись SDP (№167, «Лаплас»).
- `priv/ui/v57_trust_guard.js`, `priv/ui/v57_dogfooding_webrtc_panel.js`, `ui/src/v57_dogfooding_webrtc_core.mjs` — панель «Реестр и ветки», «Видеовстреча» и «Пульт самопроверки» с QR Offer/Answer без сервера (№166, «Архимед»).
- `formal/SignalingAndDogfoodingInvariants.lean` — 7 базовых теорем SD-01..SD-07 отдельным companion-счётчиком; ядро 33/33 не тронуто.

## Серверные ручки
- `GET /api/v1/dogfooding/documents`, `POST /api/v1/dogfooding/documents`
- `GET|POST /api/v1/dogfooding/documents/:doc_id/discussions`, `POST /api/v1/dogfooding/diagnostics`
- `GET /api/v1/dogfooding/events/stream` (SSE)
- `GET /api/v1/webrtc/rooms/:room_id/events` (SSE), `POST .../sdp/offer`, `POST .../sdp/answer`

`author_kind` вычисляется только на сервере из Bearer-роли (`FRONTIERDOC_V57_AI_ROLES`, по умолчанию `laplace,agent_zed,zed,droid`); поле `author_kind` в теле запроса игнорируется. SDP проверяется через `V57TrustGuard.verify_sdp_envelope/3` с серверным временем и кэшем nonce.

## Проверки
```sh
node scripts/test_v57_trust_guard.mjs
node scripts/test_v57_dogfooding_webrtc.mjs
python3 scripts/verify_v57_signaling_and_dogfooding.py
lake build SignalingAndDogfoodingInvariants
mise exec -- mix test test/v57_trust_guard_test.exs test/v57_dogfooding_and_signaling_test.exs test/v57_router_test.exs
```
В AndroidManifest добавлены `CAMERA`, `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS` (инвариант 5); UI-скрипты включены в `priv/ui/app.html`, `priv/ui/sw.js` и APK через `scripts/sync_zero_server_assets.py`.
