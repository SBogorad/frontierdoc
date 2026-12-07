defmodule FrontierDoc.Security.Invariants do
  @moduledoc """
  Каталог инвариантов безопасности backend (ставка 2 плана развития контура
  Hermes: «инвариант ↔ негативный тест», 0 потерь).

  Каждый инвариант — это утверждение вида «при нарушении условия система
  отказывает заранее заданным образом (fail-closed)», плюс модули тестов,
  которые это фиксируют, и `negative_markers` — строки, которые обязаны
  присутствовать в исходниках этих тестов (то есть негативный сценарий
  действительно написан, а не только упомянут).

  Гейт `scripts/verify_security_invariants.py` проверяет:
    * каждый инвариант ссылается на существующие тестовые модули;
    * каждый `negative_marker` встречается хотя бы в одном из них;
    * каждый id, объявленный в тестах через `@invariants`, есть в каталоге
      (нет «сирот»).

  Тот же контроль продублирован в `test/frontier_doc/security/invariants_test.exs`,
  поэтому он выполняется и внутри `mix test`.

  Каталог — источник истины для приёмки: «Эгида» может сверять покрытие
  инвариантов, не читая код.
  """

  @schema "frontierdoc_security_invariants_v1"

  @invariants [
    %{
      id: "ACL-01",
      title: "Ролевой порог админ/критических маршрутов",
      statement:
        "Запрос к /api/admin/*, /api/demo/reset, /api/security/t37/reset с ролью ниже admin получает 403 ACL_ROLE_INSUFFICIENT",
      enforcement: "FrontierDoc.Web.AclPlug",
      fail_closed: "403 ACL_ROLE_INSUFFICIENT",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["ACL_ROLE_INSUFFICIENT", "403"]
    },
    %{
      id: "ACL-02",
      title: "Порог всех мутаций (Вариант A)",
      statement:
        "Любой мутирующий запрос (POST/PUT/PATCH/DELETE) с ролью ниже tester получает 403 scope=mutation_floor",
      enforcement: "FrontierDoc.Web.AclPlug",
      fail_closed: "403 mutation_floor",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["mutation_floor", "403"]
    },
    %{
      id: "ACL-03",
      title: "Неизвестная роль — уровень 0",
      statement: "Роль вне иерархии не проходит ни один порог (fail-closed)",
      enforcement: "FrontierDoc.Web.AclPlug",
      fail_closed: "role_level/1 == 0",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["ghost", "role_level"]
    },
    %{
      id: "OWN-01",
      title: "Сброс KILL_SWITCH только по Ed25519-подписи владельца",
      statement:
        "POST /api/security/t37/reset без валидной подписи зарегистрированного ключа владельца получает 403; булево human_signed не доверяется",
      enforcement: "FrontierDoc.Security.OwnerSignature",
      fail_closed: "403 owner_signature_required",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["human_signed", "owner_signature_required"]
    },
    %{
      id: "OWN-02",
      title: "Одноразовый nonce (защита от replay)",
      statement: "Повторное использование nonce отклоняется",
      enforcement: "FrontierDoc.Security.OwnerSignature",
      fail_closed: "403 owner_nonce_replay",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["owner_nonce_replay"]
    },
    %{
      id: "OWN-03",
      title: "Окно timestamp ±60 с",
      statement: "Подпись с timestamp вне окна ±60 с отклоняется",
      enforcement: "FrontierDoc.Security.OwnerSignature",
      fail_closed: "403 owner_clock_skew",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["owner_clock_skew"]
    },
    %{
      id: "OWN-04",
      title: "Ключ владельца обязан быть явно active",
      statement: "Запись реестра без status=active (включая отсутствие поля status) не считается активным ключом",
      enforcement: "FrontierDoc.Security.OwnerSignature",
      fail_closed: "403 owner_key_revoked",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["owner_key_revoked"]
    },
    %{
      id: "OWN-05",
      title: "Непрочитанное тело запроса — fail-closed",
      statement: "Если тело не прочитано (превышен лимит), подпись не считается покрывающей запрос",
      enforcement: "FrontierDoc.Web.Router",
      fail_closed: "403 owner_signature_required",
      severity: "medium",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["raw_body", "owner_signature_required"]
    },
    %{
      id: "OWN-06",
      title: "Явный пустой реестр владельцев = нет ключей",
      statement: "owner_keys: [] не откатывается на файл; неизвестный key_id отклоняется",
      enforcement: "FrontierDoc.Security.OwnerSignature",
      fail_closed: "403 owner_key_unknown",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["owner_key_unknown"]
    },
    %{
      id: "CSP-01",
      title: "Строгий CSP на ответах веб-консоли",
      statement:
        "Ответы / и /app содержат Content-Security-Policy с default-src 'self', object-src 'none', frame-ancestors 'none' и без внешних CDN",
      enforcement: "FrontierDoc.Web.Router",
      fail_closed: "заголовок отсутствует",
      severity: "medium",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["content-security-policy", "frame-ancestors"]
    },
    %{
      id: "OWN-07",
      title: "Срок жизни ключа владельца обязателен",
      statement:
        "Запись реестра без expires_at, с неразбираемым значением или с истёкшим сроком (now >= expires_at) не считается действующим ключом",
      enforcement: "FrontierDoc.Security.OwnerSignature",
      fail_closed: "403 owner_key_no_expiry | owner_key_expiry_invalid | owner_key_expired",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["owner_key_expired", "owner_key_no_expiry", "owner_key_expiry_invalid"]
    },
    %{
      id: "AUTH-03",
      title: "Единый предикат аутентификации",
      statement:
        "auth_required? определён ровно в одном месте (RouterHelpers); роутер и AclPlug не имеют собственных копий политики",
      enforcement: "FrontierDoc.Web.RouterHelpers",
      fail_closed: "расхождение копий политики",
      severity: "medium",
      test_modules: ["FrontierDoc.Web.RouterHelpersAuthTest"],
      negative_markers: ["auth_required?", "acl_enforced?"]
    },
    %{
      id: "S16-01",
      title: "Идентичность процесса — внешний код; дубль кода отклоняет импорт",
      statement:
        "Импорт с повторяющимся code, связью на неизвестный процесс или пустым code отклоняется целиком, состояние графа не меняется",
      enforcement: "FrontierDoc.S16.Import",
      fail_closed: "{:error, :duplicate_code | :unknown_process | :empty_code, detail}",
      severity: "high",
      test_modules: ["FrontierDoc.S16.GraphTest"],
      negative_markers: ["duplicate_code", "unknown_process", "empty_code"]
    },
    %{
      id: "S16-02",
      title: "Ошибочная книга Excel не меняет граф",
      statement:
        "Смысловую ошибку в .xlsx (дубль кода во внешней системе) адаптер передаёт в Import, и граф отклоняет импорт без изменения состояния",
      enforcement: "FrontierDoc.S16.ExcelImport",
      fail_closed: "Graph.import → {:error, _}, state_sha256 не меняется",
      severity: "high",
      test_modules: ["FrontierDoc.S16.ExcelToGraphTest"],
      negative_markers: ["duplicate_code", "state_sha256"]
    },
    %{
      id: "S16-03",
      title: "Ридер .xlsx fail-closed",
      statement:
        "Не ZIP, отсутствие обязательных частей, битый XML, ссылка на несуществующую общую строку и превышение лимитов дают ошибку, а не частичный разбор",
      enforcement: "FrontierDoc.S16.Xlsx",
      fail_closed: "{:error, :xlsx_invalid | :xlsx_too_large}",
      severity: "medium",
      test_modules: ["FrontierDoc.S16.XlsxTest"],
      negative_markers: ["xlsx_invalid", "xlsx_too_large"]
    },
    %{
      id: "S16-04",
      title: "Адаптер Excel fail-closed по структуре",
      statement:
        "Отсутствие листа процессов, обязательной колонки или дубликат колонки отклоняют разбор; лишние колонки не теряются молча (ignored_columns)",
      enforcement: "FrontierDoc.S16.ExcelImport",
      fail_closed: "{:error, :sheet_missing | :column_missing | :duplicate_column, detail}",
      severity: "medium",
      test_modules: ["FrontierDoc.S16.ExcelImportTest"],
      negative_markers: ["sheet_missing", "column_missing", "duplicate_column"]
    },
    %{
      id: "S16-09",
      title: "Все 35 элементов каталога BPMN имеют detail-эндпоинт",
      statement:
        "Каждый id из /api/bpms/historical/catalog (28 актов + 7 профилей) возвращает HTTP 200, валидный XML и x-bpmn-sha256 на detail-роуте",
      enforcement: "FrontierDoc.Web.Handlers.HistoricalBpmn",
      fail_closed: "404/400 при отсутствии маршрута профиля",
      severity: "high",
      test_modules: ["FrontierDoc.Web.HistoricalBpmnRouterTest"],
      negative_markers: ["profile_id", "x-bpmn-sha256", "invalid_pszri_number"]
    },
    %{
      id: "AUTH-01",
      title: "Мутации /api/* без токена — 401",
      statement: "При включённой аутентификации запрос без валидного Bearer-токена получает 401",
      enforcement: "FrontierDoc.Web.Router",
      fail_closed: "401 unauthorized",
      severity: "high",
      test_modules: [
        "FrontierDoc.WebRouterTest",
        "FrontierDoc.Web.HistoricalBpmnRouterTest"
      ],
      negative_markers: ["401", "unauthorized"]
    },
    %{
      id: "AUTH-02",
      title: "Fail-closed при неконфигурированных токенах",
      statement: "Аутентификация включена, но ни одного токена не задано — 503 auth_not_configured",
      enforcement: "FrontierDoc.Web.Router",
      fail_closed: "503 auth_not_configured",
      severity: "high",
      test_modules: ["FrontierDoc.WebRouterTest"],
      negative_markers: ["auth_not_configured", "503"]
    },
    %{
      id: "T37-01",
      title: "KILL_SWITCH блокирует security-мутации, но не сброс",
      statement:
        "При сработавшем T37 мутации /api/security/* получают 503; сброс по валидной подписи владельца остаётся доступен (200)",
      enforcement: "FrontierDoc.Security.AgentKyaPlug",
      fail_closed: "503 t37_kill_switch",
      severity: "high",
      test_modules: ["FrontierDoc.Web.AclRbacT37Test"],
      negative_markers: ["tripped", "200"]
    },
    %{
      id: "BPMN-01",
      title: "Исторические схемы BPMN — только чтение",
      statement: "Маршруты /api/bpms/historical/* не изменяют состояние; порог мутаций к GET не применяется",
      enforcement: "FrontierDoc.Web.Handlers.HistoricalBpmn",
      fail_closed: "GET-only, отказ по роли не применяется",
      severity: "low",
      test_modules: ["FrontierDoc.Web.HistoricalBpmnRouterTest"],
      negative_markers: ["read-only", "ACL_ROLE_INSUFFICIENT"]
    }
  ]

  @doc "Схема каталога."
  @spec schema() :: binary()
  def schema, do: @schema

  @doc "Все инварианты каталога."
  @spec all() :: [map()]
  def all, do: @invariants

  @doc "Идентификаторы инвариантов."
  @spec ids() :: [binary()]
  def ids, do: Enum.map(@invariants, & &1.id)

  @doc "Инвариант по id (nil, если такого нет)."
  @spec fetch(binary()) :: map() | nil
  def fetch(id) when is_binary(id), do: Enum.find(@invariants, &(&1.id == id))
  def fetch(_), do: nil

  @doc "Каталог в виде детерминированного JSON (для гейта и приёмки)."
  @spec to_json() :: binary()
  def to_json do
    Jason.encode!(
      %{
        schema: @schema,
        count: length(@invariants),
        invariants:
          Enum.map(@invariants, fn inv ->
            %{
              id: inv.id,
              title: inv.title,
              statement: inv.statement,
              enforcement: inv.enforcement,
              fail_closed: inv.fail_closed,
              severity: inv.severity,
              test_modules: inv.test_modules,
              negative_markers: inv.negative_markers
            }
          end)
      },
      pretty: true
    )
  end
end
