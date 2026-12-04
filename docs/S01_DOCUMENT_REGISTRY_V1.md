# S-01 DocumentRegistry v1.0 (Layer II Gleam + Canonical Contract for v66.3.0 / DEC-002)

Clean-Room MIT | Zero-PII | Строго вне замороженного Слоя I (`src/`, ADR-001) и вне хотфикса `v66.2.3`.

## Состав пакета
- `contracts/s01_document_registry_v1.json` — канонический контракт (`DocumentRecordV1`, `ParentContextV1`, `TransitionCommandV1`, матрица допустимых переходов, 3 предохранителя №499, явный список исключений, 2 золотых вектора `context_sha256`).
- `packages/v66_document_registry/` — чистый Gleam-пакет Слоя II (BEAM + JS, 0 FFI, 0 C-комментариев):
  - `src/frontier_doc/registry_types.gleam` (`DocumentKind`, `LifecycleStatus`, `TransitionVerdict`, непрозрачные `SafeAmount`, `Guid`, `PiiToken`, `MchdFingerprint`, `BitemporalWindow`, `ParentContext`);
  - `src/frontier_doc/context_sha256.gleam` (чистый Gleam SHA-256 переменной длины для `context_sha256`, сверен с `node:crypto` и Python `hashlib`);
  - `src/frontier_doc/document_registry.gleam` (`build_parent_context`, `validate_context_children_strict`, `evaluate_transition`);
  - `test/v66_document_registry_test.gleam` (`gleeunit`).
- `scripts/verify_v66_3_s01_document_registry.py` — автономный верификатор (7-польный `manifest.json`, сверка JS SHA-256 в Node.js, `12/12` мутаций `RED -> GREEN`).
- `manifest.json` — ровно 7 верхнеуровневых полей.
