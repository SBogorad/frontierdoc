# Волна 0 (№746 Шаг 0.1а + 0.2): подключение `s01_context_bridge.js` в `/app` и APK

## 1. Патч `priv/ui/app.html` (для Zed)

Сразу после строки подключения `docgraph_bridge.js` (строка 47 в `priv/ui/app.html`) добавить:

```html
<script src="/app/static/s01_context_bridge.js"></script>
```

## 2. Инициализация пассивного маркера `data-context-source` в `/app`

После загрузки `app.js` / при входе в карточку документа (или при переходе в офлайн-режим) вызывать:

```javascript
if (window.FrontierS01ContextBridge && typeof window.FrontierS01ContextBridge.verifyWithS01Context === "function") {
  // Стандартный вызов моста S-01; при отсутствии сети мост fail-closed
  // выставляет пассивный маркер data-context-source="offline_local" на корневом контейнере документа.
}
```

> Важно: не подставлять `data-context-source="offline_local"` хардкодом в обход `FrontierS01ContextBridge` — атрибут должен устанавливаться результатом реального вызова моста (в онлайне `server_s01`, в авиарежиме `offline_local`).

## 3. Проверка гейтом (для Zed и «Эгиды»)

```bash
# Самотест гейта (5 мутаций RED->GREEN):
python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --self-test

# Проверка живого дерева и собранного APK:
python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --repo-root . --apk path/to/frontierdoc-v66.3.2.apk
```
