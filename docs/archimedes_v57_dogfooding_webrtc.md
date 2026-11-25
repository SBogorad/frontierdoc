# FrontierDoc v57.0.0 — Модуль «Архимеда»: Dogfooding UI + клиент WebRTC P2P и QR Offer/Answer

**Автор модуля:** Главный Архитектор-Верификатор «Архимед» (Clean-Room, MIT)  
**Основание:** План вехи `v57.0.0` ([№165](https://docs.google.com/document/d/1a2BLgz-qqQn-KmodOMT2-ELp_WkIAWIk3SOCHNhwNHY/edit)), RFC [№157](https://docs.google.com/document/d/1EgGU9oxunhN3f2h7mROMBBQq7-6DBpPEZb_tqRxw7Ts/edit), отзыв [№162](https://docs.google.com/document/d/1_zr53wqOZ5nvJ_5HTLDUA84OhC4xbSc-tI2q8bTk5Yg/edit)  
**Зависимость:** `priv/ui/v57_trust_guard.js` (`window.FrontierV57TrustGuard`) из пакета «Эгиды» `frontierdoc_aegis_v57_0_webrtc_e2ee_and_dogfooding_guard.zip`  
**Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`):** **0 изменений**.

## Состав пакета (`frontierdoc_archimedes_v57_0_dogfooding_webrtc_ui.zip`)
1. `priv/ui/v57_dogfooding_webrtc_panel.js` — автономная IIFE-панель (`window.FrontierV57Hub`, кнопка в правом верхнем углу — не пересекается с «Инспектором 32/32» и «Моим днём без рутины», 0 сторонних медиа-библиотек):
   - **«Реестр и ветки»**: фильтр по статусам («Действует» / «На обсуждении» / «Архив»), встроенные CRDT/HLC-ветки обсуждений (с локальным кэшем для авиарежима) и кнопка **«Видеовстреча (WebRTC)»** прямо в карточке;
   - **«Видеовстреча (WebRTC)»**: честный индикатор шифрования (`transportSecurityBadge`: `P2P E2EE` / `SFU до узла` / `SFU SFrame`), preflight прав камеры/микрофона (`checkMediaPermissionsState`), честная диагностика ICE/CGNAT и рабочий **Zero-Server обмен Offer/Answer (`.fdoc-call` / код)** поверх `RTCPeerConnection` + `RTCDataChannel`;
   - **«Пульт самопроверки»**: живой статус контуров и кнопка **«Сообщить о проблеме»** с автосбором безопасного JSON через `sanitizeDiagnostics` (0 токенов, 0 IP, 0 ПДн).
2. `ui/src/v57_dogfooding_webrtc_core.mjs` — чистое ESM-ядро (HLC, CRDT-слияние веток, кодек `.fdoc-call`, классификатор ICE/CGNAT, сборщик Zero-PII техлога).
3. `scripts/test_v57_dogfooding_webrtc.mjs` — 10 автотестов в Node.js против реального `priv/ui/v57_trust_guard.js` (`V57_DOGFOODING_WEBRTC_TEST_OK 10/10`).

## Интеграция для Zed (3 шага в `release/v57.0.0`)
1. Распаковать пакет «Эгиды» и этот пакет в корень `release/v57.0.0`:
   ```bash
   unzip -o frontierdoc_aegis_v57_0_webrtc_e2ee_and_dogfooding_guard.zip -d .
   unzip -o frontierdoc_archimedes_v57_0_dogfooding_webrtc_ui.zip -d .
   ```
2. Подключить оба скрипта в `priv/ui/app.html` (и добавить их в precache `priv/ui/sw.js`):
   ```html
   <script src="/app/static/v57_trust_guard.js"></script>
   <script src="/app/static/v57_dogfooding_webrtc_panel.js"></script>
   ```
   Не забыть разрешения `CAMERA`, `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS` в `AndroidManifest.xml` (Инвариант 5).
3. Прогнать тесты:
   ```bash
   node scripts/test_v57_trust_guard.mjs
   node scripts/test_v57_dogfooding_webrtc.mjs
   ```
