# Нативный Lustre-клиент FrontierDoc

Это не «ещё один HTML-макет», а настоящий Gleam-модуль на Lustre (MVU),
собранный и проверенный компилятором. В [screenshot.png](screenshot.png) —
реальный рендер приложения в Chromium, а не рисунок.

## Что реализовано в `src/frontier_ui.gleam`

- `Model` / `Message` / `update` — чистая MVU-логика без единой строчки JavaScript;
- 5 экранов: `Tasks`, `Decision`, `Processes`, `Search`, `Observe`;
- ролевой переключатель (5 ролей), фильтры, выбор задачи, панель контекста;
- экран решения с маршрутом, проверками и 3 действиями (Согласовать / Замечания / Вернуть);
- командная палитра вместо 14 вкладок меню;
- три зоны (`data-zone="1|2|3"`) и ровно 2 кнопки в шапке — инварианты считаются из DOM;
- клавиатура: `J/K` выбор задачи, `1–4` разделы, `Esc` закрыть палитру.

Бизнес-правила в клиенте **отсутствуют**: все проверки остаются в Gleam-фронтирах
на сервере. Клиент только отображает `Result` и отправляет команды.

## Проверка

```bash
cd docs/ui/lustre
mise trust --yes && mise install --yes          # Gleam 1.19.2 из mise.toml
mise x gleam@1.19.2 -- gleam format --check src/frontier_ui.gleam   # OK
mise x gleam@1.19.2 -- gleam build --target javascript              # Compiled
```

Скриншот получен запуском собранного `frontier_ui.mjs` в headless Chromium
через локальный http-сервер (ES-модули не грузятся с `file://`).

## Как встроить в реальный проект

Рекомендуемая раскладка (вариант 1 из `f3.md`, «нативный» путь):

```
frontier-doc/                    # текущий репозиторий v43
├── packages/
│   ├── server/                  # Elixir/OTP + Gleam-фронтиры (остаётся как есть)
│   ├── shared/                  # общие ADT: Role, DocStatus, Task, ApiError
│   │   └── src/frontier_shared.gleam   # компилируется под erlang И javascript
│   └── client/                  # ← сюда кладём frontier_ui.gleam + app.css
└── scripts/...
```

Шаги:

1. Перенести `src/frontier_ui.gleam` в `packages/client/src/`, `app.css` — в `packages/client/priv/static/`.
2. Вынести `Role`, `Screen`, `Filter`, `Task` в `packages/shared` и импортировать
   их и сервером, и клиентом — тогда смена статуса документа не сможет «разъехаться»
   между бэкендом и UI (это главный выигрыш нативного пути).
3. Подключить типизированный RPC **Libero** (`MsgFromClient` / `MsgFromServer`)
   вместо «голого» `fetch`: команды `Approve`, `Sign`, `Acknowledge` станут
   такими же проверяемыми типами, как фронтиры.
4. Заменить монолитный HTML-рендер в `lib/frontier_doc/web/router.ex` на раздачу
   пустой оболочки `<div id="app"></div>` + статику клиента. 21 REST-маршрут остаётся.
5. Обновить Gleam в основном проекте до 1.19.2 (в `mise.toml` репозитория) и оставить в конвейере требование приёмки v43: компиляция Elixir **до** Gleam-тестов.

## Почему Lustre, а не React

- Сквозная типизация: доменные ADT разделимы между сервером и клиентом, ошибка
  `ApiError` обязана быть обработана — компилятор не даст забыть.
- Один язык и один MVU-подход на frontend и в правилах фронтиров.
- Никакого дрейфа `@target`: Gleam-модули уже собираются в `javascript`
  (цель клиента) и `erlang` (цель сервера).
- Команда палитра, роли и проверки — это тот же smallest set of components,
  который описан в `02-proposal.md` §5.

Ограничение честно указано в `f3.md`: готовых виджетов меньше, чем в экосистеме React.
Для PDF/redline и виртуализированных таблиц на 10k строк планируются
**веб-компоненты как FFI-граница** — но ядро интерфейса остаётся нативным Lustre.
