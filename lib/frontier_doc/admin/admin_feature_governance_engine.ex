defmodule FrontierDoc.Admin.AdminFeatureGovernanceEngine do
  @moduledoc """
  Движок Админ-панели СЭД Открытая СЭД Корпорация «Синтез» (Релиз v31, Фронтир №25 `admin_feature_governance_frontier`):
  - Живое управление включением и отключением прикладных функций СЭД (`Feature Flags`) с персистентностью в `:ets` (`:frontier_doc_admin_flags`) и записью в `:disk_log`;
  - Детерминированная защита неотключаемых базовых инвариантов (`ADMIN-CORE-FRONTIER-NONBYPASS`);
  - Контроль полномочий администратора и запрет самовольного отключения проверок ИИ-агентом (`ADMIN-FEATURE-TOGGLE-DUAL-AUTH`);
  - Матрица временного замещения руководителей (И.О. на время отпуска/командировки по МЧД 003 — `ADMIN-SUBSTITUTION-MCHD-CONTINUITY`);
  - Справочник Номенклатуры дел, конструктор типовых маршрутов согласования и масок нумераторов РК по Типовому регламенту СЭД (ГОСТ Р 7.0.97-2016 / ISO 15489).
  """

  alias FrontierDoc.Pipeline.FrontierGate
  alias FrontierDoc.Storage.StorageEngine

  @ets_flags_table :frontier_doc_admin_flags

  @default_feature_flags [
    %{
      id: "FF-AI-COPILOT",
      title: "ИИ-референт РМР и черновики резолюций",
      category: "Прикладные модули СЭД",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #12 / #18",
      norm_basis: "Открытая СЭД РМР / NIST AI RMF 1.0",
      description:
        "Генерация сводок документов, проектов резолюций и предзаполнения реквизитов с обязательной верификацией человеком."
    },
    %{
      id: "FF-STRICT-APPROVAL-QUORUM",
      title: "Строгий кворум параллельного визирования (ЦД / ДЛ-02 / НЮ)",
      category: "Согласование и ОРД",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #18",
      norm_basis: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 2.37",
      description:
        "Запрет передачи проекта распоряжения на подпись до снятия всех замечаний согласующих причастных служб."
    },
    %{
      id: "FF-EXEMPLAR-HASH-LOCK",
      title: "Криптографическая идентичность бумажного и электронного экземпляра",
      category: "Согласование и ОРД",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #19",
      norm_basis: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 4.34",
      description: "Сверка SHA-256 отпечатка текста и реквизитов перед отправкой по указателю рассылки (УР)."
    },
    %{
      id: "FF-SHIFT-BRIEFING-BLOCK",
      title: "Блокировка явки бригад АСОУ/АРМ-Персонала при неквитированном ТРА",
      category: "Безопасность движения",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #20",
      norm_basis: "Стандарт предсменного допуска (ISO 45001)",
      description:
        "Автоматический запрет допуска локомотивной бригады к рейсу при отсутствии квитанции по экстренному извещению."
    },
    %{
      id: "FF-SMART-PARAM-VERIFY",
      title: "Машиночитаемый SMART-контроль параметров (ОЦ-2 Узел-90100 = 80.5)",
      category: "Инженерный нормоконтроль",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #21",
      norm_basis: "ГОСТ Р 7.0.97-2016 / Регламент оперативного согласования SLA",
      description:
        "Автоматическая проверка таблиц целевых показателей и контрольных сумм прямо внутри текста распоряжения."
    },
    %{
      id: "FF-WORKLOAD-WIP-GUARD",
      title: "Защита от перегрузки исполнителей и аномалии «100 задач в одни руки»",
      category: "Ресурсный баланс",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #22",
      norm_basis: "ТК РФ ст. 91 / ГОСТ Р ИСО 11064",
      description:
        "Проверка WIP-лимита активных поручений (<= 10) и баланса часового фонда перед назначением ответственного."
    },
    %{
      id: "FF-GOALSEEK-AUTOBALANCE",
      title: "Обратный решатель Goal-Seek для автобалансировки очереди задач",
      category: "Ресурсный баланс",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #23",
      norm_basis: "Lean 4 Theorem #20 / ГОСТ Р ИСО 11064",
      description: "Автоматический расчёт параметров декомпозиции, делегирования и сдвига SLA при перегрузке отдела."
    },
    %{
      id: "FF-EXTERNAL-MEDO-B2B-ELS",
      title: "Внешний шлюз МЭДО 2.7.1 / ФНС УПД 5.03 / АС B2B-Клиринг ЕЛС № 4.1",
      category: "Межведомственный обмен",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #24",
      norm_basis: "ПП РФ № 754 / Приказ ФНС № 970@ / ЕЛС-Клиринг",
      description: "Сквозной контроль внешних транспортных контейнеров, лимитов МЧД 003 в ЦПРР ФНС и клиринга ЕЛС."
    },
    %{
      id: "FF-AUTO-SUBSTITUTION",
      title: "Автоматическая маршрутизация на И.О. по матрице замещения (Отпуска/Командировки)",
      category: "Администрирование СЭД",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #25",
      norm_basis: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 5.39 / МЧД 003",
      description:
        "Автоматический перевод входящих РК и листа визирования на замещающего руководителя при наличии передоверенной МЧД."
    },
    %{
      id: "FF-ARCHIVAL-EPK-GUARD",
      title: "Архивный контроль ЭПК, описей дел и актов о выделении к уничтожению",
      category: "Архивное делопроизводство",
      enabled: true,
      core_locked: false,
      frontier_ref: "Frontier #26",
      norm_basis: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) разд. 6 / ISO 15489",
      description:
        "Блокировка досрочного уничтожения дел, проверка протокола ЭПК и 100% хэш-сверка годовых разделов описей."
    },
    %{
      id: "FF-CORE-CONSTITUTIONAL-GUARD",
      title: "Ядро безопасности: УКЭП ГОСТ Р 34.10-2012 + МЧД + Merkle :disk_log + Запрет ИИ-автоподписи",
      category: "Неотключаемое ядро (Core Lock)",
      enabled: true,
      core_locked: true,
      frontier_ref: "Frontiers #01..#26",
      norm_basis: "ФЗ № 63-ФЗ / Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 5.38",
      description:
        "Конституционный контур криптозащиты и журналирования. Отключение заблокировано правилом ADMIN-CORE-FRONTIER-NONBYPASS."
    }
  ]

  @default_substitutions [
    %{
      id: "SUB-2026-01",
      principal_name: "Захаров В. П.",
      principal_role: "Начальник дирекции управления движением (Д)",
      principal_rank: 4,
      deputy_name: "Громов И. С.",
      deputy_role: "Первый зам. начальника дирекции (Д-1)",
      deputy_rank: 4,
      period: "18.11.2026 — 02.12.2026 (Командировка в ЦД Москва)",
      mchd_guid: "d84f92a0-7b1e-4f33-9a21-003f78e91011",
      order_ref: "Приказ Дирекция-Восток № 418/к от 15.11.2026",
      active: true
    },
    %{
      id: "SUB-2026-02",
      principal_name: "Воронов А. К.",
      principal_role: "Начальник ОЦ-2 (Красноярский центр)",
      principal_rank: 3,
      deputy_name: "Соколов Д. М.",
      deputy_role: "Главный инженер ОЦ-2",
      deputy_rank: 3,
      period: "20.11.2026 — 04.12.2026 (Ежегодный отпуск)",
      mchd_guid: "3c19e840-5a2b-4d19-8c44-918273645522",
      order_ref: "Распоряжение ОЦ-2 № 89/р от 16.11.2026",
      active: true
    },
    %{
      id: "SUB-2026-03",
      principal_name: "Лебедева Е. В.",
      principal_role: "Начальник юридической службы (НЮ)",
      principal_rank: 4,
      deputy_name: "Морозов П. А.",
      deputy_role: "Зам. начальника службы (НЮ-1)",
      deputy_rank: 4,
      period: "Резервное замещение (по вызову)",
      mchd_guid: "7a55b120-9c44-4e81-b012-445566778833",
      order_ref: "Приказ НЮ № 112/р от 01.10.2026",
      active: false
    }
  ]

  @default_nomenclature [
    %{
      index: "01-04",
      title: "Приказы и распоряжения начальника железной дороги (Н) по основной деятельности",
      mask: "№ Дирекция-Восток-{YYYY}/{SEQ}-р",
      retention: "Постоянно (ст. 19а Перечня Росархива)",
      storage_contour: "Открытая СЭД Архив ОРД + КХД (Фронтир №26)",
      auto_registration: true
    },
    %{
      index: "02-11",
      title: "Оперативные телеграммы и указания ЦД / Д / ОЦ по безопасности движения",
      mask: "№ ТЛГ-ОЦ2-{SEQ}/{MM}",
      retention: "5 лет ЭПК (Типовой регламент СЭД (ГОСТ Р 7.0.97-2016))",
      storage_contour: "Открытая СЭД + Шлюз АСОУ/АРМ-Персонала (Фронтир №20)",
      auto_registration: true
    },
    %{
      index: "03-08",
      title: "Техническо-распорядительные акты (ТРА) железнодорожных станций и приложения",
      mask: "№ ТРА-{STATION}-{YYYY}",
      retention: "До замены новыми (после замены — 10 лет)",
      storage_contour: "Реестр ТРА ОЦ-2 + Архив НБД (Фронтир №26)",
      auto_registration: true
    },
    %{
      index: "04-15",
      title: "Первичные учётные документы ФНС (УПД 5.03), акты ГУ-22 / ФДУ-92 и ведомости ГУ-46",
      mask: "ON_NSCHFDOPPR_{YYYYMMDD}_{GUID}",
      retention: "10 лет (ФЗ № 402-ФЗ «О бухгалтерском учёте»)",
      storage_contour: "Шлюз ФНС ЭДО / АС B2B-Клиринг ЕЛС № 4.1 (Фронтир №24)",
      auto_registration: true
    }
  ]

  @default_approval_routes [
    %{
      route_id: "ROUTE-ORD-55",
      doc_type: "Распоряжение по основной деятельности (ОРД)",
      stages: [
        "1. ИИ-референт (Нормоконтроль Gleam)",
        "2. ЦД / ДЭиФ (Параллельное визирование)",
        "3. НЮ (Правовая экспертиза)",
        "4. РМР Начальник дороги (УКЭП + МЧД 003)"
      ],
      sla_hours: 24,
      sod_verified: true
    },
    %{
      route_id: "ROUTE-URGENT-BRIEFING",
      doc_type: "Экстренная телеграмма «Инструктаж» (ISO-45001)",
      stages: [
        "1. Ревизор по безопасности движения (РБ)",
        "2. Главный инженер ОЦ / ПД",
        "3. Автошлюз АСОУ / АРМ Персонала (Блокировка явки)"
      ],
      sla_hours: 4,
      sod_verified: true
    },
    %{
      route_id: "ROUTE-ARCH-EPK",
      doc_type: "Акт о выделении к уничтожению дел (Раздел 6 № 55)",
      stages: [
        "1. Архивариус (Сверка сроков Номенклатуры)",
        "2. Служба контроля поручений (0 открытых)",
        "3. Протокол ЭПК железной дороги",
        "4. Утверждение Начальником дороги (УКЭП)"
      ],
      sla_hours: 48,
      sod_verified: true
    }
  ]

  def default_feature_flags, do: @default_feature_flags
  def default_substitutions, do: @default_substitutions
  def default_nomenclature, do: @default_nomenclature
  def default_approval_routes, do: @default_approval_routes

  defp ensure_ets_flags_table do
    case :ets.whereis(@ets_flags_table) do
      :undefined ->
        try do
          :ets.new(@ets_flags_table, [:named_table, :public, :set, {:read_concurrency, true}])
          :ets.insert(@ets_flags_table, {:feature_flags, @default_feature_flags})
          :ets.insert(@ets_flags_table, {:substitutions, @default_substitutions})
          :ets.insert(@ets_flags_table, {:approval_routes, @default_approval_routes})
        rescue
          _ -> :ok
        end

      _ ->
        :ok
    end
  end

  def get_live_feature_flags do
    ensure_ets_flags_table()

    case :ets.lookup(@ets_flags_table, :feature_flags) do
      [{:feature_flags, flags}] -> flags
      _ -> @default_feature_flags
    end
  end

  @doc """
  Выполняет проверку операции переключения функции СЭД или настройки замещения через Gleam Фронтир №25 (`FrontierGate`)
  и при успехе сохраняет обновлённое состояние в `:ets` и неизменяемый журнал `:disk_log`.
  """
  def verify_governance(params) when is_map(params) do
    ensure_ets_flags_table()

    toggle_id = Map.get(params, "toggle_id", Map.get(params, :toggle_id, "FF-AI-COPILOT"))

    core_disabled =
      Map.get(params, "core_mandatory_frontiers_disabled", Map.get(params, :core_mandatory_frontiers_disabled, 0))

    has_admin_sig = Map.get(params, "has_admin_signature", Map.get(params, :has_admin_signature, true))
    toggled_by_ai = Map.get(params, "toggled_by_ai", Map.get(params, :toggled_by_ai, false))
    reason = Map.get(params, "audit_reason", Map.get(params, :audit_reason, "Распоряжение ЦИТ № 4096-адм"))

    reason_chars =
      Map.get(params, "audit_reason_chars", Map.get(params, :audit_reason_chars, String.length(to_string(reason))))

    sub_active = Map.get(params, "substitution_active", Map.get(params, :substitution_active, true))
    p_rank = Map.get(params, "principal_clearance_rank", Map.get(params, :principal_clearance_rank, 4))
    d_rank = Map.get(params, "deputy_clearance_rank", Map.get(params, :deputy_clearance_rank, 4))
    has_mchd = Map.get(params, "has_delegation_mchd", Map.get(params, :has_delegation_mchd, true))
    same_person = Map.get(params, "principal_same_as_deputy", Map.get(params, :principal_same_as_deputy, false))

    gate_res =
      FrontierGate.verify_admin_feature_governance_gate(
        toggle_id,
        core_disabled,
        toggled_by_ai,
        has_admin_sig,
        reason_chars,
        sub_active,
        has_mchd,
        p_rank,
        d_rank,
        same_person
      )

    {status, diagnostics} =
      case gate_res do
        :ok ->
          updated_flags =
            get_live_feature_flags()
            |> Enum.map(fn f ->
              if f.id == toggle_id and not f.core_locked and Map.has_key?(params, "enabled") do
                %{f | enabled: Map.get(params, "enabled") == true}
              else
                f
              end
            end)

          :ets.insert(@ets_flags_table, {:feature_flags, updated_flags})

          StorageEngine.append_merkle_disk_log(%{
            event: "ADMIN_FEATURE_FLAG_VERIFIED",
            toggle_id: toggle_id,
            reason: reason,
            ts_unix: System.system_time(:second)
          })

          {"allowed", []}

        {:quarantine, errs} ->
          mapped_errs =
            Enum.map(errs, fn e ->
              %{
                code: e.regulation_code,
                severity: "error",
                message: e.description,
                clause: e.clause,
                context: toggle_id
              }
            end)

          {"blocked", mapped_errs}
      end

    %{
      status: status,
      frontier_25_status: if(status == "allowed", do: "ok", else: "quarantine"),
      frontier: "Frontier #25 (admin_feature_governance_frontier.gleam)",
      toggle_id: toggle_id,
      audit_reason: reason,
      ets_persisted: status == "allowed",
      diagnostics: diagnostics,
      feature_flags: get_live_feature_flags(),
      substitutions: @default_substitutions,
      nomenclature: @default_nomenclature,
      approval_routes: @default_approval_routes
    }
  end
end
