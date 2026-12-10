# Wave A1–A2 r2: `toolchain_probe` + единый `contracts/gates_registry_v1.json` и удаление `laplace_shared_gates_registry_v1.json`

База: `dev/v0.1.0 @ 44ca1dea48162980f60f5cbd41e123939ee8586d` поверх `frontierdoc_laplace_dev_v0_1_0_supply_security_r2_1.zip` (`sha256: f36b61147ee7bb7e36d7820c8de6f19275e28677c3b61d4f666ad4ddcd3ad33c`).
Заменяет: `frontierdoc_laplace_dev_v0_1_0_wave_a1_a2_r1.zip` (`sha256: 262671329609f99c3f7bcb8d06d15e9d2a05e2e83e85b83f6044465474d8b0d9`).
Ограничения: `0` правок в `lib/`, `priv/ui/`, `src/`; `BUILD_APK=0`; Clean-Room MIT.

## Состав пакета

1. **`scripts/toolchain_probe.py` (Wave A1):**
   - Читает единственный контракт `mise.toml` (запрещает дубликат `.mise.toml`), `lean-toolchain`, `manifest.toml`, `mix.lock` и сверяет паритет версий с `Dockerfile`.
   - Поддерживает профили `--profile sandbox|local|vps|ci`, `--json-out` и `--self-test` (`5/5` RED_OK).
2. **`contracts/gates_registry_v1.json` + `contracts/gates_registry_v1.schema.json` (Wave A2):**
   - Каталогизирует **100%** `scripts/verify_*.py` и `scripts/audit_*.py` (68 базовых скриптов + `verify_laplace_supply_security_r2.py` r2_1 8/8 + `audit_gates_registry.py` + `toolchain_probe.py` + `run_all_laplace_gates.py` + мигрированный `sync_site_release_ssot.py`, итого 73 гейта).
   - Мигрирует все 8 записей из `contracts/laplace_shared_gates_registry_v1.json` (с `shared_runner: true`, `package_zip`, `expected_marker`, `self_test_count`).
   - Структурированный `argv` (`shell=False`), `env_allowlist`, маркировка `negative_control` (`MEASURED` vs `UNMEASURED`), `ratchet_baseline_commit` закреплён на `44ca1dea48162980f60f5cbd41e123939ee8586d`.
3. **`scripts/audit_gates_registry.py` (Wave A2):**
   - Блокирует незарегистрированные скрипты, shell-инъекции в `argv`, не удалённый `contracts/laplace_shared_gates_registry_v1.json` (`LEGACY_REGISTRY_NOT_REMOVED`) и любое ослабление/удаление гейта относительно `44ca1dea48162980f60f5cbd41e123939ee8586d` без waiver владельца проекта (`6/6` RED_OK).

## Интеграция для Zed (после выкатки S0)

```bash
git rm contracts/laplace_shared_gates_registry_v1.json
python3 -O scripts/toolchain_probe.py --self-test
python3 -O scripts/toolchain_probe.py --repo-root . --profile vps   # или --profile ci
python3 -O scripts/audit_gates_registry.py --self-test
python3 -O scripts/audit_gates_registry.py --repo-root .
```
