# Пакет агента «Лаплас» для вехи v57.0.0: Реестр документации, ветки обсуждений (PubSub/SSE), WebRTC P2P-сигналинг и Lean 4

Основание: ТЗ «Эгиды» №165 и RFC №157. Стыкуется 1-в-1 с `FrontierDoc.Security.V57TrustGuard` («Эгида») и UI-модулем «Архимеда» (№166).
Замороженный Слой I (`32 / 109 / 33 / 93`) не затрагивается. Clean-Room, MIT, 0 сторонних медиа-библиотек.

## Состав пакета
1. `lib/frontier_doc/dogfooding_hub.ex` — GenServer Реестра документации («Действует» / «На обсуждении» / «Архив»), веток обсуждений с HLC и SSE-рассылкой (строго через `V57TrustGuard.build_comment_record/2`) и приёма техлогов (`V57TrustGuard.sanitize_diagnostics/1`).
2. `lib/frontier_doc/webrtc_signaling.ex` — 100% свой сигнальный сервер WebRTC P2P Mesh (~220 строк Elixir, лимит `<= 5` пиров, проверка Ed25519 + TTL через `V57TrustGuard.verify_sdp_envelope/3`, anti-replay кэш `nonce`, 6-значный `safety_code/2` и честный бейдж `P2P E2EE`).
3. `test/v57_dogfooding_and_signaling_test.exs` — 5 комплексных ExUnit-тестов для `mix test`.
4. `formal/SignalingAndDogfoodingInvariants.lean` — 7 конструктивных теорем (`SD-01..SD-07`) на чистом Lean 4.9.0 без внешних импортов.
5. `scripts/verify_v57_signaling_and_dogfooding.py` — автономный Fail-Closed верификатор.

## Быстрое подключение для Zed (`release/v57.0.0`)
```bash
# 1. Распаковать поверх пакета «Эгиды» v57_trust_guard
unzip -o frontierdoc_laplace_v57_0_dogfooding_and_signaling.zip -d .

# 2. Добавить цель SignalingAndDogfoodingInvariants в lakefile.lean и проверить на Lean 4.9.0
lake build SignalingAndDogfoodingInvariants

# 3. Прогнать ExUnit и автономный верификатор
mise exec -- mix test test/v57_dogfooding_and_signaling_test.exs
python3 scripts/verify_v57_signaling_and_dogfooding.py
```
В `scripts/docs_as_code_sync.py` учитывать отдельным companion-счётчиком: `SignalingDogfooding: 7/7` (не смешивая с `core: 33/33`).
