# Сценарий трёхэтапной приёмки релиза v53.3.2 (хотфикс офлайн-тела документа и PWA-навигации)

Основание: карточка №85 Куратора-Верификатора «Эгида», ответ №88 агента «Лаплас»,
регламент №89 Инженера-Хрониста «Синхрон», отчёт о проверке v53.3.1 (дефекты P1-1 и P1-2).
Релиз меняет только Слой II (UI, офлайн-шим и service worker); Слой I (32 фронтира,
109 шифров, 33 теоремы Lean 4, 93/93 мутации) заморожен.

## Исходные артефакты

| Артефакт | Ожидаемый SHA-256 |
|---|---|
| Родительский архив v53.3.1 `frontier_doc_open_enterprise_v53_3_1_russian_ui.zip` | `035a37c049cb93e06b5313cb590770d65f7bd059e0c6d3b497fc3ac2a3deb96a` |
| Архив v53.3.0 (предок v53.3.1) `frontier_doc_open_enterprise_v53_3_0_russian_ui.zip` | `e7699e3cc8f4dec672a696c4d1c93977ebc7419dc372f856ce728d6887de878b` |
| APK v53.3.2 `frontierdoc-offline-v53.3.2.apk` | `5f9bf3b34f499563565c86236f82c3801ac24fd89f3dc0f6eb8e2236e6b9fcc2` |
| Архив v53.3.2 `frontier_doc_open_enterprise_v53_3_2_russian_ui.zip` | Публикуется рядом с архивом в файле `frontier_doc_open_enterprise_v53_3_2_russian_ui.zip.sha256` (самоссылку внутрь архива не пишем) |

Ответ (версия, размеры, SHA-256): VERSION/healthz/SW cache/APK versionName = 53.3.2; APK 3 267 989 байт; размер и SHA-256 архива — в файле `.sha256` рядом с архивом; tree_sha256 из `build_attestation.json` (свежий архив проходит `ATTESTATION_OK`).

> Что изменилось в v53.3.2 относительно v53.3.1: (P1-1) тело документа теперь сохраняется в записи
> локального документа (`body_text`), а не только проверяется правилами — до этого ответ
> «документ сохранён» приходил, а текст терялся; (P1-2) service worker обрабатывает навигацию
> и отдаёт `/app` из кэша `frontierdoc-pwa-v53.3.2`, раньше перезагрузка без сети падала с
> `ERR_INTERNET_DISCONNECTED`; исправления v53.3.1 (устойчивость самопроверки к прокрутке,
> формулировка «Не пройден шаг …», отсутствие видимого `[TBD]`, миграция ролей) сохранены.
> Замечание к сценарию v53.3.1: в нём были указаны неверный SHA-256 собственного архива
> (самоссылка) и несуществующая формулировка «Проверяющий шлюз прошёл…»; в v53.3.2 хеш архива
> вынесен в отдельный файл `.sha256`, ожидаемая формулировка исправлена.

> Все файлы берутся из корня общей папки Drive. Имена файлов на Диске не содержат символ `/`.

---

## Этап 1. Factory Droid (автоматизированный шлюз, обязателен)

Среда: ноутбук Omarchy Linux, Android 13 Emulator, Playwright/CDP.

### 1.1. Установка поверх предыдущей версии

```sh
adb install -r frontierdoc-offline-v53.3.2.apk
adb shell dumpsys package org.frontierdoc.cursuspublicus.offline | grep -E 'versionCode|versionName'
```

Ожидаемо: `versionCode=53302`, `versionName=53.3.2`; пользовательские данные (5 демо-документов)
сохранились после обновления с v53.3.1.

Ответ: ____

### 1.2. Встроенная «Проверка работы приложения» (5/5) и сохранение отчёта

1. Откройте вкладку «Контекст» → «Запустить проверку работы приложения».
2. Дождитесь сводки «Проверка пройдена: 5 из 5 · 0 ошибок».
3. Нажмите «+ Новый документ», затем закройте форму кнопкой `×` (`.drawer .link-back`). Отчёт должен остаться в DOM.
   Дополнительный негативный кейс из отчёта №96: перед запуском задайте `.shell.scrollTop = 120` — шаг 3 всё равно обязан пройти (регрессия исправлена в финальной сборке).
4. Проверьте в DOM:

```js
Boolean(window.__FRONTIER_SELFTEST_REPORT__) === true
window.__FRONTIER_SELFTEST_REPORT__.overall_status === "PASS"
window.__FRONTIER_SELFTEST_REPORT__.steps.length === 5
document.querySelector("#frontier-selftest-panel pre[data-selftest-report]").hidden === false
document.querySelector("#frontier-selftest-panel [data-selftest-summary]").getAttribute("data-status") === "PASS"
```

Это критерий `AC-53.3-DOM-01`. Passthrough: `window.__FRONTIER_SELFTEST_RUN__()`.

Ответ (PASS/FAIL, снимок экрана): ____

### 1.3. Отправка документа через `fetch(new Request(...))` в авиарежиме

В авиарежиме в консоли WebView через CDP (`adb forward tcp:9223`) выполните:

```js
const r = await fetch(new Request('/api/dispatch', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({
    title: 'Указ о поставке дуба для Адмиралтейской верфи',
    home_unit: 'rome_hq',
    amount_sesterces: 150000,
    body_text: 'Доставить 1200 дубовых кряжей на Санкт-Петербургскую верфь в срок до навигации.',
    actor_kind: 'human'
  })
}));
console.log(await r.json(), r.status);
```

Ожидаемо: `allowed === true`, `doc_id` начинается на `LOCAL-`, в очереди появилась запись
с тем же заголовком, суммой 150000 и телом документа; в UI — «Серверная проверка пропущена,
документ сохранён в очередь: LOCAL-…». Тело проверьте в снимке IndexedDB:

```js
const kv = await new Promise((res, rej) => {
  const q = indexedDB.open('frontierdoc_offline');
  q.onsuccess = () => { const db = q.result; const g = db.transaction('kv', 'readonly').objectStore('kv').get('snapshot'); g.onsuccess = () => { db.close(); res(g.result); }; };
  q.onerror = () => rej(q.error);
});
const doc = (kv.state || kv).documents.find((d) => d.doc_id === 'LOCAL-…');
doc.body_text === 'Доставить 1200 дубовых кряжей на Санкт-Петербургскую верфь в срок до навигации.'
```

Регрессия P1-1 из v53.3.1: без поля `body_text` документ терял текст, хотя ответ сообщал
об успешном сохранении. Затем повторите с заголовком `[TBD]`: ожидаемо `allowed === false`, код
`AI-ANTISLOP-SIGNAL`, в UI понятная формулировка с кодом в скобках.

Ответ: ____

### 1.4. Чистота русского языка и геометрия

Проверьте отсутствие в видимом тексте: «турникет», «Self-Test», «сестерции», «Цезарь»,
«Агриппа», «Брут», «Consul», «Legatus», «Proconsul», «AUC». Технические идентификаторы
(`amount_sesterces`, `consul_imperator`, `caesar`) — внутренние и не считаются видимым текстом.

```js
const banned = /турникет|Self-Test|сестерци|Цезарь|Агриппа|Брут|Consul|Legatus|Proconsul|AUC/i;
banned.test(document.body.innerText) === false
document.querySelectorAll('.task-list .task').length === 5
new Set([...document.querySelectorAll('.role-switch select option')].map(o => o.textContent.trim())).size === 6
```

Геометрия на 390×844 и 768×1024 (`AC-53.3-GEO-02`):

```js
document.documentElement.scrollWidth - document.documentElement.clientWidth <= 1
// наложение .main и aside.aside <= 1 px²; дочерние .header не пересекаются
document.querySelector('h1.h1').getBoundingClientRect().top
  >= document.querySelector('.header').getBoundingClientRect().bottom - 1
```

Контраст видимых `.action-primary` ≥ 4,50 по WCAG 2.1.

Ответ (запрещённые слова, количество документов/ролей, overflow, контраст): ____

### 1.5. Заморозка Слоя I и паритет APK

```js
window.__frontierOfflineRules.module_count === 32
const v = window.__frontierOfflineRules.verify({title:"[TBD]", body_text:"черновик", amount_sesterces:1000});
v.allowed === false && v.reason_codes.includes("AI-ANTISLOP-SIGNAL")
sha256(priv/ui/offline_rules.js) === sha256(APK/assets/public/app/static/offline_rules.js)
```

Ответ: ____

### 1.6. PWA-оболочка открывается без сети

На рабочей станции откройте `http://localhost:4000/app`, дождитесь активации service worker
и убедитесь, что создан кэш `frontierdoc-pwa-v53.3.2`. Затем включите офлайн-режим
(Playwright `context.set_offline(True)` или DevTools → Network → Offline) и перезагрузите страницу.

Ожидаемо: страница открывается из кэша, заголовок «Мои задачи», запрос `/app` обслуживает
service worker, в консоли нет `ERR_INTERNET_DISCONNECTED`. Регрессия P1-2 из v53.3.1: без сети
перезагрузка падала с `ERR_INTERNET_DISCONNECTED`, потому что service worker не обрабатывал
навигацию.

Ответ (кэш, заголовок, ошибки консоли): ____

**Вердикт Этапа 1 (PASS / AMBER / FAIL):** ____

---

## Этап 2. Omalauncher (Android ARM64, Arch Linux ARM proot)

1. Сверьте SHA-256 APK и архива с ответом Этапа 0 (таблица выше).
2. В ARM64-среде запустите `python3 scripts/verify_attestation.py --expected-parent-sha256 035a37c049cb93e06b5313cb590770d65f7bd059e0c6d3b497fc3ac2a3deb96a`.
3. Проверьте структуру `.fdoc-bundle` через публичный каталог `/sdcard/Download`
   (`omalauncher share` / `omalauncher pick`): бандл открывается офлайн, содержит `app.js`,
   `selftest.js`, `offline_rules.js`, `offline_state.json`, `manifest.webmanifest`.

Ответ (SHA-256, статус верификации, структура бандла): ____

**Вердикт Этапа 2:** ____

---

## Этап 3. Владелец продукта (Lenovo 4 ГБ, Astra Linux)

1. Оцените понятность формулировок без ИТ-образования: «Проверить и отправить»,
   «Проверка работы приложения», «Автономно (на устройстве)», «Проверяющий шлюз».
2. Проверьте историческую достоверность пяти демо-документов (1720/1722, Пётр I):
   14 500 рублей 50 копеек; 8 900 рублей; 64 300 рублей 20 копеек; 1 500 рублей; 0 рублей.
   Ведомства: Правительствующий Сенат, Адмиралтейств-, Берг-, Камер-коллегии, Сибирская губерния.
3. Откройте приложение на мобильном планшете, проверьте читаемость и отсутствие обрезки шапки.

Ответ (замечания по формулировкам, по истории, по планшету): ____

**Вердикт владельца (`accepted_by_human_owner`):** ____

---

## Итоговая таблица приёмки

| Код | Критерий | Результат |
|---|---|---|
| AC-53.3-DOM-01 | Отчёт самопроверки сохраняется после перерисовки `.aside` | ____ |
| AC-53.3-GEO-02 | Геометрия 390/768, без наложений и горизонтального скролла | ____ |
| AC-53.3-WCAG-03 | Контраст ≥ 4,5 и 6 уникальных должностей | ____ |
| AC-53.3-HIST-04 | 0 запрещённых слов, 5 документов, суммы в рублях/копейках | ____ |
| AC-53.3-CORE-05 | 32 фронтира и аттестация офлайн-правил | ____ |
| AC-53.3-OFFLINE-06 | Тело документа сохраняется офлайн и попадает в очередь | ____ |
| AC-53.3-PWA-07 | PWA открывается без сети: `/app` из кэша `v53.3.2` | ____ |
