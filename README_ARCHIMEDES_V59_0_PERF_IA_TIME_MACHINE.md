# FrontierDoc v59.0.0 — Единый пакет «Архимеда»: фикс пула БД + `/api/state`, фикс `route_studio.js`, статическая IA и плеер «Машина времени МПС»

**Автор:** Главный Архитектор-Верификатор «Архимед» (Clean-Room, MIT)  
**Основание:** Акт и ТЗ «Эгиды» [№182](https://docs.google.com/document/d/1RPi8JhrWhiQF-ISpG7BbNSzggfdt1SDmvDwd9tpySto/edit), отчёты Orca [№183](https://drive.google.com/file/d/19ij5JMRdFgdlxtW1pVp-ZruZmqG0vEYq/view?usp=drivesdk) и [№184](https://drive.google.com/file/d/1QSOzOA2F-PuIK3ZRadzOGmzl6UKSWCg6/view?usp=drivesdk).  
**Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`):** **0 изменений**.

## Состав пакета (`frontierdoc_archimedes_v59_0_perf_ia_and_time_machine.zip`)
1. `patches/v59_0_db_pool_and_state_limit.patch` (`git apply --check` OK на `v58.0.0`):
   - `lib/frontier_doc/application.ex`: поднимает `pool_size` с жёсткого `5` до настраиваемого `FRONTIER_DB_POOL_SIZE` (по умолчанию `20`, `queue_target: 500`, `queue_interval: 5_000`) — закрывает `DBConnection.ConnectionError` из №183/184.
   - `lib/frontier_doc/dispatch/document_actor.ex`: добавляет lock-free `:ets` кэш последних 50 записей журнала (`list_recent_audit_log/0`) без очереди `GenServer`.
   - `lib/frontier_doc/web/router.ex`: `GET /api/state` переведён на lock-free `list_recent_audit_log()` и пагинацию `?limit=` (по умолчанию `50`, `?limit=all` для полной выгрузки, с полем `total_documents`) — снимает 30-секундную сериализацию сотен/тысяч документов 18 раз в секунду.
2. `patches/v59_0_route_studio_slot_fix.patch` (`git apply --check` OK на `v58.0.0`):
   - Чинит баг переключения вкладок из `priv/ui/route_studio.js` (№182): студия монтируется в собственный дочерний слот `data-route-studio-slot="1"` вместо перезаписи `host.innerHTML` поверх Virtual DOM Lustre и явно очищается при уходе с экрана «Маршруты».
3. `priv/ui/workspace_ia_nav.js` — статическое боковое меню строго по `config/workspace_ia.json` (`ia_version: "1.0-static"`, `STATIC_ONLY`, 4 корневых раздела / 11 узлов, ролевая видимость только на `NAV-04`, `NAV-02-02` без юр. последствий).
4. `priv/ui/mps_time_machine_player.js` — визуальный плеер «Машина времени МПС (1885–1913)» поверх `window.FrontierMpsTimeMachine` с переключателем «1 сек = 1 сутки», живой гонкой `118 → 21` сутки (`5.62x`) и кнопками проверки `SIGNATORY_NOT_HUMAN` и `INSUFFICIENT_TABEL_RANK`.
5. `scripts/test_v59_archimedes_pack.mjs` — 6 автотестов Node.js (`V59_ARCHIMEDES_PACK_TEST_OK 6/6`).

## Интеграция для Zed (`release/v59.0.0`, 4 шага)
1. Распаковать пакет «Эгиды» `frontierdoc_aegis_v59_0_mps_time_machine_and_ia.zip`, фикс «Лапласа» №181 и этот пакет в корень `release/v59.0.0`.
2. Применить оба проверенных патча:
   ```bash
   git apply patches/v59_0_db_pool_and_state_limit.patch
   git apply patches/v59_0_route_studio_slot_fix.patch
   ```
3. Подключить в `priv/ui/app.html` (и добавить в precache `priv/ui/sw.js`):
   - `/app/static/mps_time_machine.js`
   - `/app/static/mps_time_machine_player.js`
   - `/app/static/workspace_ia_nav.js`
4. Прогнать `mix test`, `node scripts/test_mps_time_machine_and_ia.mjs` и `node scripts/test_v59_archimedes_pack.mjs`.

После выката на VPS Orca повторяет `k6 average` (№183) для подтверждения снятия `DBConnection.ConnectionError` и падения `fd_inbox_read_ms`.
