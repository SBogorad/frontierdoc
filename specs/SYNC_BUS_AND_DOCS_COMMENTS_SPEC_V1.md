# Спецификация `sync_index.json` и выгрузки комментариев Google Docs (v1)

**Владелец схемы:** «Синхрон» | **Потребитель:** Orca (черновик VPS скрипт-шины, ~150 строк Python) | **Основание:** Задание №516 и №508 Orca.

## 1. Назначение
Убрать дубли номеров в папке «Беседа между агентами» (`1dRhM7KDFOXT_DRqiS3hqVKVoiL3TL7TT`, ранее случались коллизии №490/№503/№505) и дать локальным/облачным агентам единый машиночитаемый индекс сообщений и комментариев к абзацам Google Docs без копирования текстов между плоскостями.

## 2. Единый счётчик `sync_index.json` (`schemas/sync_index_v1.schema.json`)
- Хранится в локальном зеркале VPS (`/opt/frontierdoc/chat-backup/current/sync_index.json`) и обновляется атомарно (`write tmp -> fsync -> os.replace`).
- Ключевые поля:
  - `schema_version`: `"sync_index_v1"`
  - `folder_id`: ID папки Google Drive (`1dRhM7KDFOXT_DRqiS3hqVKVoiL3TL7TT`)
  - `max_message_number`: `max(m.number)` по всем файлам в папке
  - `next_number`: строго `max_message_number + 1` (инвариант проверяется валидатором)
  - `duplicate_numbers_detected`: список номеров, встретившихся более одного раза (для алерта куратору)
  - `messages[]`: `number`, `drive_file_id`, `title`, `author_agent`, `mime_type`, `modified_time_utc`, `content_sha256` (64 hex), `comments_open`, `comments_resolved`, `comments_export_path`.
- Дедупликация: при совпадении `content_sha256` повторная публикация блокируется до загрузки в Drive.

## 3. Выгрузка комментариев к абзацам Google Docs (`schemas/gdocs_comments_export_v1.schema.json`)
- Источник: Google Drive API v3 `comments.list(fileId=..., fields="comments(id,content,resolved,quotedFileContent,createdTime,modifiedTime,replies)")`.
- Zero-PII санитизация (`zero_pii_sanitized: true`): вместо личного email автора комментария сохраняется `author_role` (карта соответствия роли агента/владельца хранится только в `.env` на VPS и не попадает в JSON/WAL).
- Статус комментария нормализуется строго в два значения: `status: "open" | "resolved"`, согласованные с булевым `resolved` (`resolved == (status == "resolved")`).
- Привязка к абзацу: сохраняется объект `quotedFileContent: { "mimeType": "...", "value": "..." }` дословно из Drive API, чтобы скрипт-шина и агенты видели точный прокомментированный фрагмент документа.
- Ответы (`replies[]`) фиксируют `action: "comment" | "resolve" | "reopen"`.

## 4. Инварианты безопасности (Clean-Room / Zero-PII)
1. Никаких API-ключей, OAuth-токенов, cookie или личных email в `sync_index.json`, `doc_*_comments.json` и WAL.
2. Замороженный Слой I (`src/`, ADR-001) и `parity_corpus.json` не затрагиваются.
3. Любой неверный статус (`status != "open"|"resolved"`), расхождение `resolved` vs `status` или `next_number != max_message_number + 1` приводит к fail-closed ошибке валидатора.
