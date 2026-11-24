defmodule FrontierDoc.Meetings.CostMeter do
  @moduledoc """
  Чистый калькулятор стоимости совещаний М6 (прикладной Слой II, без новых фронтиров).

  Стоимость считается только по грейдам подтвердивших участников:

      cost_rub = round(elapsed_sec / 3600 * SUM(grade_hourly_rate_rub))

  Ставки грейдов включают ФОТ, страховые и накладные расходы. В расчёт не попадают
  персональные оклады, фамилии и темы повестки: персональная идентификация возможна
  только через непрозрачный `pii_token`. Решение `preflight/1` тоже оперирует
  только агрегатами (число подтверждений, грейды, длительность).

  `zero_meeting_saving_rub` — полная расчётная стоимость совещания на весь
  регламент при текущем составе грейдов, то есть сумма, которую экономит
  отмена совещания. `meeting_roi` = эффект / стоимость; `nil` означает,
  что эффект связанных резолюций не задан или длительность равна нулю.
  """

  @grade_rates %{"G-16" => 48_000, "G-14" => 34_000, "G-13" => 24_100}

  @doc "Ставки грейдов в рублях за час (без персональных окладов)."
  @spec grade_rates() :: %{optional(String.t()) => pos_integer()}
  def grade_rates, do: @grade_rates

  @doc "Возвращает ставку грейда в рублях за час; неизвестный грейд даёт 0."
  @spec grade_rate_rub(binary() | atom() | nil) :: non_neg_integer()
  def grade_rate_rub(code) when is_atom(code) and not is_nil(code),
    do: code |> Atom.to_string() |> grade_rate_rub()

  def grade_rate_rub(code) when is_binary(code),
    do: Map.get(@grade_rates, String.trim(code), 0)

  def grade_rate_rub(_), do: 0

  @doc "Почасовая ставка одного участника по его грейду."
  @spec hourly_rate_rub(map()) :: non_neg_integer()
  def hourly_rate_rub(participant) when is_map(participant),
    do: grade_rate_rub(participant_grade(participant))

  @doc "Сумма почасовых ставок только подтвердивших участников."
  @spec total_hourly_rate_rub([map()]) :: non_neg_integer()
  def total_hourly_rate_rub(participants) when is_list(participants) do
    Enum.reduce(participants, 0, fn participant, acc ->
      if confirmed?(participant), do: acc + hourly_rate_rub(participant), else: acc
    end)
  end

  @doc "Стоимость минуты совещания в рублях (округление до рубля)."
  @spec burn_rate_per_min_rub([map()]) :: non_neg_integer()
  def burn_rate_per_min_rub(participants),
    do: round(total_hourly_rate_rub(participants) / 60)

  @doc "Текущая стоимость совещания за `elapsed_seconds`, рубли."
  @spec current_cost_rub([map()], integer()) :: non_neg_integer()
  def current_cost_rub(participants, elapsed_seconds) when is_list(participants),
    do: cost_from_rates(total_hourly_rate_rub(participants), elapsed_seconds)

  @doc """
  Метрики М6 для ответа `GET /api/meetings`: регламент, длительность, темп,
  текущая стоимость, признак переработки, эффект резолюций и ROI.
  """
  @spec meeting_metrics([map()], integer(), integer(), integer() | nil) :: map()
  def meeting_metrics(participants, elapsed_seconds, reglament_seconds, effect_rub)
      when is_list(participants),
      do:
        metrics_from_rates(
          total_hourly_rate_rub(participants),
          elapsed_seconds,
          reglament_seconds,
          effect_rub
        )

  @doc """
  Чистое решение «нулевое совещание» по обезличенным агрегатам.

  Принимает карту с ключами `confirmed`, `required`, `duplicates`, `agenda`,
  `elapsed_seconds`, `reglament_seconds`, `grade_codes` (список или строка через
  запятую) и необязательным `linked_resolutions_effect_rub`. Если кворум уже
  собран, нет повторных подтверждений, есть повестка и нет переработки или
  проблемы с ROI, совещание можно не проводить: `need_meeting: false`.
  """
  @spec preflight(map()) :: map()
  def preflight(input) when is_map(input) do
    confirmed = non_negative(Map.get(input, :confirmed, 0))
    required = non_negative(Map.get(input, :required, 0))
    duplicates = non_negative(Map.get(input, :duplicates, 0))
    agenda? = Map.get(input, :agenda, false) == true
    elapsed_seconds = non_negative(Map.get(input, :elapsed_seconds, 0))
    reglament_seconds = non_negative(Map.get(input, :reglament_seconds, 1800))
    effect_rub = Map.get(input, :linked_resolutions_effect_rub)
    total_rate = input |> Map.get(:grade_codes, []) |> normalize_codes() |> rates_sum()
    metrics = metrics_from_rates(total_rate, elapsed_seconds, reglament_seconds, effect_rub)

    {need_meeting, reason_code, reason} =
      cond do
        confirmed < required ->
          {true, "КВОРУМ_НЕ_СОБРАН",
           "Кворум ещё не собран: подтверждений меньше требуемого числа."}

        duplicates > 0 ->
          {true, "ПОВТОРНЫЕ_ПОДТВЕРЖДЕНИЯ",
           "Есть повторные подтверждения: уточните список участников."}

        not agenda? ->
          {true, "ПОВЕСТКА_НЕ_ГОТОВА",
           "Повестка не подготовлена: спокойно добавьте темы до начала."}

        metrics.overtime ->
          {true, "РЕГЛАМЕНТ_ПРЕВЫШЕН",
           "Регламент превышен: зафиксируйте решения и завершите встречу."}

        roi_problem?(effect_rub, metrics.current_cost_rub) ->
          {true, "НИЗКАЯ_ОТДАЧА", "Ожидаемый эффект ниже стоимости: нужна оценка человека."}

        true ->
          {false, "УСЛОВИЯ_УЖЕ_СХОДЯТСЯ",
           "Условия уже сходятся автоматически. Совещание можно не проводить."}
      end

    %{
      meeting_id: Map.get(input, :meeting_id, "СВ-2026-001"),
      need_meeting: need_meeting,
      reason_code: reason_code,
      reason: reason,
      cost_rub: metrics.current_cost_rub,
      burn_rate_per_min_rub: metrics.burn_rate_per_min_rub,
      overtime: metrics.overtime,
      zero_meeting_saving_rub: cost_from_rates(total_rate, reglament_seconds),
      meeting_roi: metrics.meeting_roi,
      linked_resolutions_effect_rub: effect_rub,
      confirmed: confirmed,
      required: required,
      duplicates: duplicates,
      agenda_present: agenda?,
      reglament_seconds: reglament_seconds,
      elapsed_seconds: elapsed_seconds
    }
  end

  @doc """
  Чистое превью стоимости М6 по длительности и обезличенным грейдам.

  `participants` — список кодов грейдов уже подтвердивших участников либо список
  карт с `grade_code` и `status` (учитываются только `"confirmed"`). Без явных
  аргументов `elapsed_seconds` равен регламенту, а эффект резолюций равен нулю.
  """
  @spec preview(pos_integer(), [String.t() | map()]) :: map()
  def preview(duration_minutes, participants) when is_list(participants) do
    reglament_seconds = non_negative(duration_minutes) * 60
    preview(duration_minutes, participants, reglament_seconds, 0)
  end

  @doc "Превью с явными `elapsed_seconds` и эффектом связанных резолюций."
  @spec preview(integer(), [String.t() | map()], integer(), number() | nil) :: map()
  def preview(duration_minutes, participants, elapsed_seconds, effect_rub)
      when is_list(participants) do
    reglament_seconds = non_negative(duration_minutes) * 60
    elapsed = non_negative(elapsed_seconds)
    grades = confirmed_grades(participants)
    total_rate = rates_sum(grades)
    cost = cost_from_rates(total_rate, elapsed)
    effect = normalize_effect(effect_rub)

    %{
      cost_rub: cost,
      burn_rate_per_min_rub: round(total_rate / 60),
      reglament_seconds: reglament_seconds,
      elapsed_seconds: elapsed,
      overtime: elapsed > reglament_seconds,
      linked_resolutions_effect_rub: effect,
      meeting_roi: preview_roi(effect, cost),
      participant_grades: grades
    }
  end

  @doc """
  Решение только по кворуму для `POST /api/meetings/preflight`: стоимость в него
  не входит ни прямо, ни через эффект резолюций. Порядок кодов детерминирован.
  """
  @spec call_decision(map()) :: %{call_needed: boolean(), reason_codes: [String.t()]}
  def call_decision(input) when is_map(input) do
    confirmed = fetch_non_negative(input, :confirmed)
    required = fetch_non_negative(input, :required)
    duplicates = fetch_non_negative(input, :duplicates)
    agenda? = fetch_value(input, :agenda) in [true, "true"]

    reason_codes =
      [
        {required >= 1 and confirmed >= required, "QUORUM_NOT_READY"},
        {duplicates == 0, "DUPLICATE_RSVP"},
        {agenda?, "NO_AGENDA"}
      ]
      |> Enum.reject(fn {satisfied, _code} -> satisfied end)
      |> Enum.map(fn {_satisfied, code} -> code end)

    %{call_needed: reason_codes != [], reason_codes: reason_codes}
  end

  defp metrics_from_rates(total_rate, elapsed_seconds, reglament_seconds, effect_rub) do
    elapsed = non_negative(elapsed_seconds)
    reglament = non_negative(reglament_seconds)
    cost = cost_from_rates(total_rate, elapsed)

    %{
      reglament_seconds: reglament,
      elapsed_seconds: elapsed,
      burn_rate_per_min_rub: round(total_rate / 60),
      current_cost_rub: cost,
      overtime: elapsed > reglament,
      linked_resolutions_effect_rub: effect_rub,
      meeting_roi: roi(effect_rub, cost)
    }
  end

  defp cost_from_rates(total_rate, seconds), do: round(non_negative(seconds) * total_rate / 3_600)

  defp rates_sum(codes), do: Enum.reduce(codes, 0, fn code, acc -> acc + grade_rate_rub(code) end)

  defp normalize_codes(codes) when is_binary(codes),
    do: codes |> String.split(",", trim: true) |> normalize_codes()

  defp normalize_codes(codes) when is_list(codes),
    do: Enum.map(codes, fn code -> if is_binary(code), do: String.trim(code), else: code end)

  defp normalize_codes(_), do: []

  defp participant_grade(participant),
    do: Map.get(participant, :grade_code) || Map.get(participant, "grade_code")

  # В разных источниках ДО статус подтверждения пишется как "confirmed" или "подтвердил".
  defp confirmed?(participant) do
    status =
      Map.get(participant, :status) || Map.get(participant, "status") ||
        Map.get(participant, :rsvp_status) || Map.get(participant, "rsvp_status")

    status in ["confirmed", "подтвердил"]
  end

  defp roi(nil, _cost), do: nil

  defp roi(effect_rub, cost) when is_number(effect_rub) do
    if cost > 0, do: Float.round(effect_rub / cost, 2), else: nil
  end

  defp roi(_, _), do: nil

  defp roi_problem?(nil, _cost), do: false
  defp roi_problem?(effect_rub, cost) when is_number(effect_rub), do: cost > effect_rub
  defp roi_problem?(_, _), do: false

  defp non_negative(value) when is_integer(value), do: max(value, 0)
  defp non_negative(_), do: 0

  # Список кодов подтвердивших участников: строкарные коды уже представляют
  # подтверждённых; в картах проверяется статус.
  defp confirmed_grades(participants) do
    Enum.reduce(participants, [], fn participant, acc ->
      grade =
        cond do
          is_binary(participant) ->
            String.trim(participant)

          is_map(participant) and confirmed?(participant) ->
            grade_code(participant_grade(participant))

          true ->
            nil
        end

      if is_binary(grade) and grade != "", do: [grade | acc], else: acc
    end)
    |> Enum.reverse()
  end

  defp grade_code(code) when is_binary(code), do: String.trim(code)
  defp grade_code(code) when is_atom(code) and not is_nil(code), do: Atom.to_string(code)
  defp grade_code(_), do: nil

  defp fetch_value(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp fetch_non_negative(map, key) do
    case fetch_value(map, key) do
      value when is_integer(value) -> max(value, 0)
      _ -> 0
    end
  end

  defp normalize_effect(value) when is_number(value) and value >= 0, do: value
  defp normalize_effect(_), do: 0

  defp preview_roi(_effect, cost) when cost <= 0, do: 0.0
  defp preview_roi(effect, _cost) when effect == 0, do: 0.0
  defp preview_roi(effect, cost), do: round(effect / cost * 100) / 100
end
