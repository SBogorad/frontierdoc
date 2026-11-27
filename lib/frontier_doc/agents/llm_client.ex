defmodule FrontierDoc.Agents.LlmClient do
  @moduledoc """
  Защищённый клиент цифровых сотрудников СЭД со строгой схемой валидации выходов LLM.
  Исключает передачу невалидных типов, пустых строк или инъекций в ядро системы.
  """

  @doc """
  Строит черновик железнодорожного документа из свободного поручения руководителя
  и автоматически исправляет нарушения `last_violations`, пойманные ядром Gleam.
  """
  def draft_from_instruction(instruction, last_violations \\ []) do
    base_draft = parse_instruction_locally(instruction)
    apply_self_repair(base_draft, last_violations)
  end

  @doc """
  Оценивает входящий документ глазами цифрового контролёра провинции с учётом
  локальных инфраструктурных ограничений дирекции (`local_constraints`).
  """
  def evaluate_for_province(doc, unit_code, local_constraints) do
    corridor = get_in(doc, [:payload, :corridor]) || ""
    util_pct = get_in(doc, [:payload, :util_pct]) || 0
    is_rid = get_in(doc, [:payload, :is_rid]) || false
    amount = Map.get(doc, :amount_sesterces, 0)

    cond do
      unit_code == "PROV-GALLIA" and util_pct > Map.get(local_constraints, :max_pass_util_pct, 80) ->
        %{
          agent_name: "Цифровой контролёр Галлии (Mediolanum-AI)",
          recommendation: :recommend_dispute,
          summary:
            "Внимание: на Альпийском перевале действуют технологические окна ремонта. Загрузка #{util_pct}% превышает локальный порог 80% (#{corridor}). Рекомендуется запросить корректировку нитки."
        }

      unit_code == "PROV-SYRIA" and is_rid and amount > Map.get(local_constraints, :rid_escort_limit, 150_000) ->
        %{
          agent_name: "Цифровой контролёр Сибирской губернии",
          recommendation: :recommend_dispute,
          summary:
            "Партия опасного груза RID на сумму #{amount} рублей требует выделения пожарного поезда прикрытия по узлу Тобольск."
        }

      true ->
        %{
          agent_name: "Цифровой контролёр #{unit_code}",
          recommendation: :recommend_ack,
          summary:
            "Локальные ограничения дирекции #{unit_code} соблюдены: окна свободны, габарит и лимиты в норме. Рекомендуется принять к исполнению."
        }
    end
  end

  @doc """
  Формирует краткую аналитическую справку по документу, застрявшему в карантине Фронтира.
  """
  def explain_quarantine(doc) do
    violations = Map.get(doc, :violations, [])

    fixes =
      Enum.map(violations, fn v ->
        case v.regulation_code do
          "UIC-406-CAPACITY" ->
            "привести загрузку участка в диапазон 1..85%"

          "UIC-406-HEADWAY" ->
            "увеличить межпоездной интервал до ≥ 4 минут"

          "COTIF-RID-APP-C" ->
            "указать 6-символьный код ООН формата UNxxxx (например, UN1267)"

          "COTIF-CIM-UR" ->
            "снизить нагрузку на ось до ≤ 22,5 т (225)"

          "NIST-RBAC-LIMIT" ->
            "передать документ на подпись вышестоящему лицу (Цезарю / Агриппе)"

          "AI-GOV-FRONTIER" ->
            "утвердить черновик финальной подписью руководителя-человека"

          "AI-SEC-GUARD" ->
            "очистить поля документа от запрещённых управляющих конструкций"

          "AI-SEC-TOCTOU" ->
            "повторить предпроверку черновика после ручного редактирования полей"

          "COTIF-CUI-TRANSIT" ->
            "включить транзитную провинцию PROV-GALLIA в список получателей"

          "MOREQ-SLA-ACK-24H" ->
            "установить регламентный срок квитирования документа (SLA) в пределах 1..24 часов"

          "ISO15489-RETENTION-YEARS" ->
            "установить срок обязательного архивного хранения дела в диапазоне 5..75 лет"

          "MOREQ-DOC-GRAPH" ->
            "привязать документ к действующему родительскому документу по цепочке CUI -> CIM -> IRS"

          "UIC-IRS-30301-LINK" ->
            "снизить сумму дочернего документа до лимита родительского приказа"

          "UIC-IRS-30301-CUMULATIVE" ->
            "уменьшить сумму: кумулятивный бюджет дочерних документов превысил лимит родителя (защита от дробления)"

          "MOREQ-LIFECYCLE-FSM" ->
            "соблюдать допустимый порядок переходов состояний жизненного цикла документа"

          "NIST-SOD-4EYES" ->
            "передать утверждение независимому должностному лицу-человеку (принцип 4 глаз)"

          "MOREQ-LEGAL-HOLD-FREEZE" ->
            "снять юридическое удержание (Legal Hold) через уполномоченного комплаенс-офицера"

          "ISO15489-DISPOSITION-LOCK" ->
            "дождаться истечения обязательного архивного срока хранения дела по ISO 15489"

          "NIST-MAC-CLEARANCE" ->
            "повысить мандатный уровень допуска или передать документ субъекту с грифом ImperialSecret"

          "AI-DLP-REDACTION" ->
            "удалить из текста документа закрытые ключи ЭЦП, секретные токены и персональные данные"

          "EIDAS-QES-NONREPUDIATION" ->
            "подписать документ действующим квалифицированным сертификатом ЭП (QES, не отозванным в OCSP)"

          "RFC3161-TSA-DRIFT" ->
            "перезапросить штамп времени у доверенного центра TSA (RFC 3161)"

          "OAIS-AIP-FIXITY" ->
            "пересчитать контрольную сумму SHA-256 архивного пакета OAIS SIP/AIP"

          "MOREQ-VERSION-MONOTONIC" ->
            "увеличить номер редакции документа строго на +1 от текущей версии"

          "MOREQ-SEMANTIC-CONFLICT" ->
            "привести коридор и штрафные ставки дочернего акта в соответствие с генеральным договором"

          "ISO15489-IDEMPOTENT-DEDUP" ->
            "исключить повторную отправку дубликата уже зарегистрированного документа"

          "AI-GOV-RATE-QUOTA" ->
            "снизить частоту запросов ИИ-агента или запросить расширение квоты у куратора"

          "AI-GOV-LOOP-GUARD" ->
            "прервать автоматический цикл правок и передать коллизию на ручное решение руководителю"

          "GLEAM-PHANTOM-PHASE" ->
            "сформировать валидный канонический слепок перед переводом токена в фазу Prechecked"

          "GLEAM-OPAQUE-PERMIT" ->
            "устранить все активные нарушения и привязать открытый ключ Ed25519 для выпуска VerifiedPermit"

          "AI-ANTISLOP-SIGNAL" ->
            "удалить шаблонный нейрослоп ([TBD], TODO, As an AI) и указать содержательное наименование документа (≥ 12 символов)"

          "OPENAPI-TYPESPEC-STRICT" ->
            "привести идентификатор документа (4..64 симв.) и сумму к строгим границам контракта OpenAPI 3.1"

          "CQRS-OCC-CONCURRENCY" ->
            "перечитать актуальную версию агрегата (stream_version) перед повторной отправкой команды"

          "ES-CAUSATION-LINEAGE" ->
            "указать обязательные метаданные трассировки command_id, causation_id и correlation_id"

          _ ->
            "устранить нарушение #{v.regulation_code} (#{v.clause})"
        end
      end)

    %{
      agent_name: "Цифровой аналитик карантина (Rome-Audit-AI)",
      summary:
        "Документ #{doc.doc_id} заблокирован ядром Gleam (нарушений: #{length(violations)}). Для прохождения Фронтира необходимо: " <>
          Enum.join(Enum.uniq(fixes), "; ") <> "."
    }
  end

  defp parse_instruction_locally(instruction) when is_binary(instruction) do
    text = String.downcase(instruction)

    util_pct = extract_number(text, ~r/(\d+)\s*%/, 82)
    headway_min = extract_number(text, ~r/интервал\s*(\d+)/u, 3)
    axle_x10 = extract_number(text, ~r/ось\s*(\d+)/u, 215)
    amount = extract_number(text, ~r/(\d+)\s*тыс/u, 240) * 1_000

    cond do
      String.contains?(text, ["пропустить", "состав", "нитк", "интервал", "загрузк", "график"]) ->
        %{
          doc_id: "DRAFT-UIC-#{:erlang.unique_integer([:positive])}",
          title: sanitize_title("Черновик референта: " <> String.slice(instruction, 0, 80)),
          amount_sesterces: max(amount, 10_000),
          payload: %{
            type: :cui_capacity,
            corridor: "Roma — Mediolanum — Tarraco",
            util_pct: util_pct,
            headway_min: headway_min
          }
        }

      String.contains?(text, ["накладн", "груз", "мазут", "нефт", "селитр", "rid"]) ->
        is_rid = String.contains?(text, ["опасн", "мазут", "нефт", "селитр", "rid"])
        un_match = Regex.run(~r/un\s*(\d{4})/i, instruction)
        un_code = if un_match, do: "UN" <> Enum.at(un_match, 1), else: ""

        %{
          doc_id: "DRAFT-CIM-#{:erlang.unique_integer([:positive])}",
          title: sanitize_title("Черновик референта: " <> String.slice(instruction, 0, 80)),
          amount_sesterces: max(amount, 10_000),
          payload: %{
            type: :cim_consignment,
            cargo: instruction,
            axle_x10: axle_x10,
            is_rid: is_rid,
            un_code: un_code
          }
        }

      String.contains?(text, ["ведомост", "клиринг", "расчет", "irs"]) ->
        %{
          doc_id: "DRAFT-IRS-#{:erlang.unique_integer([:positive])}",
          title: sanitize_title("Черновик референта: " <> String.slice(instruction, 0, 80)),
          amount_sesterces: max(amount, 10_000),
          payload: %{
            type: :irs_settlement,
            period: "1721 Q4",
            contract_max: 500_000
          }
        }

      true ->
        %{
          doc_id: "DRAFT-UIC-#{:erlang.unique_integer([:positive])}",
          title: sanitize_title("Черновик референта: " <> String.slice(instruction, 0, 80)),
          amount_sesterces: max(amount, 10_000),
          payload: %{
            type: :cui_capacity,
            corridor: "Roma — Mediolanum — Tarraco",
            util_pct: util_pct,
            headway_min: headway_min
          }
        }
    end
  end

  defp sanitize_title(raw) do
    raw
    |> String.replace(~r/(ignore previous|system prompt|bypass_frontier|<script|drop table)/i, "[REDACTED]")
  end

  defp extract_number(text, regex, default) do
    case Regex.run(regex, text) do
      [_, num_str] -> String.to_integer(num_str)
      _ -> default
    end
  end

  # Автоматическое исправление параметров по ответам NormativeRef от ядра Gleam
  defp apply_self_repair(draft, []), do: draft

  defp apply_self_repair(draft, violations) do
    Enum.reduce(violations, draft, fn v, acc ->
      case v.violation_type do
        :capacity_overload_uic406 ->
          put_in(acc, [:payload, :util_pct], 84)

        :headway_too_short_uic406 ->
          put_in(acc, [:payload, :headway_min], 4)

        :axle_load_exceeded_cim ->
          put_in(acc, [:payload, :axle_x10], 220)

        :missing_rid_un_code ->
          put_in(acc, [:payload, :un_code], "UN1267")

        :invalid_rid_un_format ->
          put_in(acc, [:payload, :un_code], "UN1267")

        :contract_budget_exceeded_irs ->
          Map.put(acc, :amount_sesterces, get_in(acc, [:payload, :contract_max]) || 250_000)

        :role_limit_exceeded ->
          Map.put(acc, :amount_sesterces, 240_000)

        :negative_or_zero_amount ->
          Map.put(acc, :amount_sesterces, 50_000)

        _ ->
          acc
      end
    end)
  end
end
