# FrontierDoc v66.6.0 — OpenAPI Breaking-Change Compatibility Gate

Пакет Слоя II (0 правок в `src/`, Clean-Room MIT, схема `frontierdoc_pkg_manifest_v1`), блокирующий несовместимые изменения HTTP-контракта `/openapi.json` между релизами.

## Состав
- `contracts/openapi_baseline_v66_5_0.json` — канонический эталонный снимок `/openapi.json` релиза `v66.5.0` (`5d693da`).
- `scripts/verify_v66_6_0_openapi_compat.py` — детерминированный верификатор (только Python 3 stdlib):
  - статически извлекает актуальный `/openapi.json` из `lib/frontier_doc/web/router.ex` (`--repo-root .`), либо принимает файл (`--current`) / живой сервер (`--base-url`, с поддержкой `--bearer-token` / `FRONTIERDOC_BEARER_TOKEN`);
  - блокирует удаление маршрутов (`OPENAPI_PATH_REMOVED`), удаление HTTP-методов (`OPENAPI_METHOD_REMOVED`), удаление статус-кодов (`OPENAPI_RESPONSE_CODE_REMOVED`), добавление обязательных полей запроса (`OPENAPI_REQUIRED_FIELD_ADDED`), удаление обязательных полей ответа (`OPENAPI_RESPONSE_REQUIRED_FIELD_REMOVED`), несовместимую смену типа (`OPENAPI_FIELD_TYPE_CHANGED`) и сужение enum (`OPENAPI_ENUM_VALUE_REMOVED`);
  - допускает аддитивные расширения (новые пути, методы, опциональные поля);
  - включает `--self-test` с 6 негативными мутациями `RED → GREEN` + позитивным аддитивным тестом.

## Запуск
```bash
python3 scripts/verify_v66_6_0_openapi_compat.py --self-test
python3 scripts/verify_v66_6_0_openapi_compat.py --repo-root . --baseline contracts/openapi_baseline_v66_5_0.json
```
