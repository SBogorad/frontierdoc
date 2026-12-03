# Исходник Rust/WASM-движка маршрутов (v54.1.0)

## Откуда взялся код

`wasm/board-core/` содержит подлинный Rust-исходник движка, чей скомпилированный WASM с v54.0.0:

- `src/lib.rs`, SHA-256 `ab9d90f31eebab3e6987df7005a41005972b676515b8a8a456d016cc84be1ab5`;
- `board_core.js`, SHA-256 `d4611131031933e2b416f2a4b14f15820830bdce1dbc2211d27df7ad712d0003` (в v54.0.0 и при пересборке — побайтово то же);
- WASM v54.0.0: `ab60ca4faf675303f9655dc6082a67d28bc5f6d7e010fa0052a33a1c11427850`;
- WASM, пересобранный в v54.1 из этого исходника: `d3c25f5408a0cd4377771335a33068bb2187064709e8d6b551f2f599bf76871e` — он и установлен в `priv/ui/board-core`.

Источник — проект **MiroBoard v0.15.0** (соседний проект `miroboard`, MIT — путь относительно домашнего каталога разработчика), где этот же crate собирается и покрывается 32 модульными тестами. WASM и JS из MiroBoard и FrontierDoc v54.0.0 были побайтово одинаковы. Перенос сделан в отдельной ветке `release/v54.1.0`, чтобы не ломать подпись v54.0.0; в v54.1 движок заново собран из исходника.

## Состав

- `Cargo.toml` — crate `board-core` 0.15.0 (`cdylib` + `rlib`), зависимости `serde`, `serde_json`, `wasm-bindgen`, `quick-xml`.
- `Cargo.lock` — зафиксированные версии зависимостей.
- `src/lib.rs` — валидатор BPMN, детерминированный runner с AND/XOR, симулятор Monte Carlo, календарь, очереди ресурсов, импорт/экспорт BPMN XML; 32 встроенных теста.

## Сборка

Инструменты, на которых проверялось (2026-11-23): `rustc 1.100.0`, `wasm-pack 0.15.1`, target `wasm32-unknown-unknown`.

```sh
rustup target add wasm32-unknown-unknown
cargo install wasm-pack --locked
sh scripts/build_board_core.sh            # собрать в _tmp/ и показать хеши
sh scripts/build_board_core.sh --install  # заменить priv/ui/board-core
```

Скрипт проверяет наличие восьми экспортов: `clamp_scale`, `snap_to_grid`, `validate_bpmn`, `run_bpmn`, `simulate_bpmn`, `simulate_bpmn_seed_string`, `export_bpmn_xml`, `import_bpmn_xml`. Gleam-обвязка FrontierDoc использует пять из них через `ui/src/board_core_ffi.mjs`.

Пересобранный WASM отличается от v54.0.0 из-за версии `rustc`/`wasm-bindgen`, но экспорты и 32 детерминированных теста совпадают. После `--install` обязательно заново собирать `app.js`, APK и аттестацию — иначе подпись останется старой.

## Ограничения в движке

Не более 10 000 узлов, 20 000 потоков, длительность до 30 суток, ёмкость ресурса до 1000. Защита от зацикливания: лимит переходов `nodes × flows × 4 × instances`, превышение — видимая ошибка, а не зависший браузер. Seed строковый, только цифры (`"1720"`, `"42"`).

## Целостность

Каталог `wasm/` добавлен в `INCLUDED_TOP` скрипта `scripts/source_tree_hash.py`, поэтому исходник покрыт `tree_sha256` и попадает в release-архив.
