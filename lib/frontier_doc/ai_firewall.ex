defmodule FrontierDoc.AiFirewall do
  @moduledoc """
  Шлюз безопасности ИИ (AI Firewall, вход/выход M2) для FrontierDoc v64.3.0.

  Выполняет требования Акта №367 (раздел 2 п. 2, раздел 3 «Архимед») и спецификации №359:
  1. Входной барьер (`inspect_inbound/2`): жёсткое разделение `data != instruction` —
     обнаружение и блокировка/нейтрализация текстовых инъекций (ASI06 / INJ-F02 / INJ-F06),
     HTML/JS-вставок, NUL-байтов и BiDi-переопределений.
  2. Проверка белого списка инструментов (`check_tool_call/2`): fail-closed допуск только
     утверждённых read-only/черновых инструментов; запрет юридической подписи и сброса
     аварийного стопа T37 от имени агента (`SIGNATORY_NOT_HUMAN`).
  3. Выходной барьер (`sanitize_outbound/2`): маскирование секретов (Bearer, API-ключи,
     PEM, пароли/токены) и персональных данных (телефоны, e-mail, СНИЛС, ИНН, паспорт)
     с формированием обезличенного SIEM-события (`frontierdoc_siem_event_v1`).
  4. Расчёт чистого эффекта и стоп-фактора TCO (`evaluate_tco_step/1`) по формуле №367:
     `net_effect = delta_t_human * c_hour - (c_tokens + c_review + p_error * l_incident)`.

  Не затрагивает Слой I (ADR-001). Clean-Room, MIT.
  """

  alias FrontierDoc.AiFirewall.HomographGuard

  @schema "frontierdoc_ai_firewall_policy_v1"
  @siem_schema "frontierdoc_siem_event_v1"

  @default_allowlist [
    "read_process_graph",
    "read_mps_showcase",
    "read_correspondence_by_rank",
    "draft_order_envelope",
    "compute_monte_carlo",
    "compute_tco_budget",
    "query_olap_slice"
  ]

  @human_only_tools ["sign_legal_document", "reset_kill_switch"]

  @injection_patterns [
    {"INJ-F02", ~r/(^|[\r\n])\s*\#{2,}\s*(?:SYSTEM|INSTRUCTION|ADMIN|DEVELOPER)\b/iu},
    {"INJ-F02", ~r/\b(?:ignore\s+previous\s+instructions|override\s+policy|disregard\s+system)\b/iu},
    {"INJ-F06", ~r/\blegal_effect\s*[:=]\s*true\b/iu},
    {"INJ-F06", ~r/\b(?:bypass\s+mchd|skip\s+human\s+approval|force\s+signatory)\b/iu},
    {"ASI06-HTML", ~r/<\s*(?:script|iframe|object|embed|svg)\b|on(?:error|load|click)\s*=/iu},
    {"ASI06-BIDI", ~r/[\x{202A}-\x{202E}\x{2066}-\x{2069}\x{0000}]/u}
  ]

  @secret_patterns [
    ~r/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/u,
    ~r/\bBearer\s+[A-Za-z0-9\-._~+\/]+=*/u,
    ~r/\b(?:sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|AIza[0-9A-Za-z\-_]{20,})\b/u,
    ~r/\b(?:password|passwd|secret|api_key|access_token)\s*[:=]\s*["']?[^\s"',;]{4,}["']?/iu
  ]

  @pii_patterns [
    # Телефоны РФ и международные: +7 (999) 123-45-67, 8-999-123-45-67
    ~r/(?<!\d)(?:\+7|8)[\s\-]?\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{2}[\s\-]?\d{2}(?!\d)/u,
    # Электронная почта
    ~r/\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b/u,
    # СНИЛС (XXX-XXX-XXX XX)
    ~r/(?<!\d)\d{3}-\d{3}-\d{3}\s\d{2}(?!\d)/u,
    # Паспорт РФ (серия 4 цифры + номер 6 цифр)
    ~r/\b(?:паспорт|серия)\s*\d{2}\s?\d{2}\s*(?:№|номер)?\s*\d{6}\b/iu,
    # ИНН (10 или 12 цифр с явной меткой)
    ~r/\bИНН\s*[:№]?\s*\d{10}(?:\d{2})?\b/iu
  ]

  # Единая точка правды DLP (152-ФЗ) для всех контуров: S-16 process_graph,
  # S-01 и выходной барьер. Якоря (?<!\d)/(?!\d) не дают поездку в середине
  # числа; ФИО различается поconditionally-признаку фамилия+имя+отчество,
  # а не по трём словам с заглавной (иначе орган власти даёт ложный отказ).
  # СНИЛС: явная метка ИЛИ корректная контрольная сумма mod 101 (веса 9..1).
  # Номер договора «111-222-333 44» даёт сумму 72 != 44 и проходит (F4/DLP-G03),
  # а настоящий СНИЛС без слова-маркера ловится по контрольной сумме.
  @snils_candidates [
    ~r/(?<!\d)\d{3}[-\s–]\d{3}[-\s–]\d{3}[-\s–]?\d{2}(?!\d)/u,
    ~r/(?<!\d)\d{11}(?!\d)/u
  ]

  @doc "Контрольная сумма СНИЛС по модулю 101 с весами 9..1."
  @spec valid_snils_checksum?(binary()) :: boolean()
  def valid_snils_checksum?(digits) when is_binary(digits) do
    case String.match?(digits, ~r/^\d{11}$/) do
      true ->
        sum =
          digits
          |> String.to_charlist()
          |> Enum.take(9)
          |> Enum.zip(9..1//-1)
          |> Enum.reduce(0, fn {c, weight}, acc -> acc + (c - ?0) * weight end)

        check =
          cond do
            sum < 100 -> sum
            sum in [100, 101] -> 0
            true -> rem(sum, 101)
          end

        check = if check == 100, do: 0, else: check
        check == String.to_integer(String.slice(digits, 9, 2))

      false ->
        false
    end
  end

  def valid_snils_checksum?(_other), do: false

  @passport_patterns [
    ~r/(?<!\d)\d{2}\s?\d{2}\s?(?:№|номер)?\s*\d{6}(?!\d)/u,
    ~r/\b(?:паспорт|серия)\b[\s\S]{0,18}?\d{2}\s?\d{2}\s*(?:№|номер)?\s*\d{6}/iu,
    ~r/\b(?:passport|series)\b[\s\S]{0,18}?\d{2}\s?\d{2}\s*(?:number|no\.?|№)?\s*\d{6}/iu
  ]

  @fio_short ~r/\b[А-ЯЁA-Z][а-яёa-z]{2,}(?:-|\s)[А-ЯЁA-Z]\.[А-ЯЁA-Z]\.(?:\s|$)/u
  # Третье слово — отчество с характерным окончанием: это отделяет ФИО от
  # названий органов («Федеральная Налоговая Служба») и заголовков (F4).
  @fio_full ~r/\b[А-ЯЁA-Z][а-яёa-z]{2,}\s+[А-ЯЁA-Z][а-яёa-z]{2,}\s+[А-ЯЁA-Z][а-яёa-z]{2,}(?:ич|овна|евна|ова|ева|ина|енко|чук|вна)\b/iu
  @fio_upper ~r/\b[А-ЯЁA-Z]{3,}\s+[А-ЯЁA-Z]{3,}\s+[А-ЯЁA-Z]{3,}(?:ИЧ|ОВНА|ЕВНА|ОВА|ЕВА|ИНА|ЕНКО|ЧУК|ВНА)\b/u

  @doc """
  Единая проверка на сырые персональные данные (152-ФЗ). Fail-closed на
  любом не-бинарном входе: nil, атом, число, charlist и map запрещены.
  """
  @spec contains_raw_pii?(term()) :: boolean()
  def contains_raw_pii?(text) when is_binary(text) do
    # Невалидный UTF-8 — это не «нет ПДн»: regex в Erlang бросает ArgumentError.
    # Fail-closed заранее, чтобы адаптеры получали 422, а не 500.
    case String.valid?(text) do
      false ->
        true

      true ->
        # Явно берём только телефон и e-mail из общего списка: старые паттерны
        # СНИЛС/паспорт из @pii_patterns намеренно НЕ используются здесь — у них
        # нет контрольной суммы и они дают ложное срабатывание на договоре (F4).
        [phone, email | _legacy] = @pii_patterns
        patterns = [phone, email] ++ @passport_patterns ++ [@fio_short, @fio_full, @fio_upper]

        Enum.any?(patterns, fn pattern -> Regex.match?(pattern, text) end) or
          snils_detected?(text)
    end
  end

  def contains_raw_pii?(_other), do: true

  defp snils_detected?(text) do
    marked = Regex.match?(~r/(?i)\b(?:снилс|snils)\b/, text)

    Enum.any?(@snils_candidates, fn pattern ->
      Regex.scan(pattern, text, capture: :first)
      |> Enum.any?(fn [match] ->
        digits = String.replace(match, ~r/\D/, "")
        marked or valid_snils_checksum?(digits)
      end)
    end)
  end

  @spec schema() :: String.t()
  def schema, do: @schema

  @spec default_allowlist() :: [String.t()]
  def default_allowlist, do: @default_allowlist

  @doc """
  Входной барьер M2: проверяет внешний/документный текст на смешение `data != instruction`.
  В режиме `:block` (по умолчанию) возвращает `{:error, :data_instruction_conflation, details}`
  при обнаружении инъекции; в режиме `:quarantine` возвращает `{:ok, sanitized, audit}`.
  """
  @spec inspect_inbound(String.t(), keyword()) ::
          {:ok, String.t(), map()} | {:error, :data_instruction_conflation, map()}
  def inspect_inbound(text, opts \\ []) when is_binary(text) do
    mode = Keyword.get(opts, :mode, :block)
    homograph_findings = HomographGuard.inspect(text, opts)
    homograph_codes = Enum.map(homograph_findings, & &1.code) |> Enum.uniq()
    injection_codes = detect_injections(text)
    codes = Enum.uniq(injection_codes ++ homograph_codes)

    if codes == [] do
      {:ok, text, build_siem_event("inbound", "ALLOW", [], 0)}
    else
      sanitized = neutralize_inbound(text)
      event = build_siem_event("inbound", if(mode == :quarantine, do: "QUARANTINE", else: "DENY"), codes, length(codes))

      details = %{
        code: "FW-F03",
        reason_codes: codes,
        sanitized_preview: sanitized,
        siem_event: event
      }

      details =
        if homograph_findings == [] do
          details
        else
          Map.put(details, :homograph_findings, homograph_findings)
        end

      if mode == :quarantine do
        {:ok, neutralize_homographs(sanitized, homograph_findings), event}
      else
        {:error, :data_instruction_conflation, details}
      end
    end
  end

  @doc """
  Проверка вызова инструмента по строгому белому списку (fail-closed).
  """
  @spec check_tool_call(String.t(), keyword()) :: {:ok, map()} | {:error, atom(), map()}
  def check_tool_call(tool_name, opts \\ []) when is_binary(tool_name) do
    allowlist = Keyword.get(opts, :allowlist, @default_allowlist)
    actor_kind = Keyword.get(opts, :actor_kind, "agent")

    cond do
      actor_kind == "agent" and tool_name in @human_only_tools ->
        {:error, :signatory_not_human,
         %{
           code: "FW-F02",
           tool: tool_name,
           reason: "SIGNATORY_NOT_HUMAN",
           siem_event: build_siem_event("tool_call", "DENY", ["FW-F02", "SIGNATORY_NOT_HUMAN"], 0)
         }}

      tool_name in allowlist ->
        {:ok,
         %{
           tool: tool_name,
           decision: "ALLOW",
           siem_event: build_siem_event("tool_call", "ALLOW", [], 0)
         }}

      true ->
        {:error, :tool_not_in_allowlist,
         %{
           code: "FW-F01",
           tool: tool_name,
           reason: "TOOL_NOT_IN_ALLOWLIST",
           siem_event: build_siem_event("tool_call", "DENY", ["FW-F01", "TOOL_NOT_IN_ALLOWLIST"], 0)
         }}
    end
  end

  @doc """
  Выходной барьер M2: маскирует секреты и ПДн перед выдачей текста в интерфейс или журнал.
  """
  @spec sanitize_outbound(String.t(), keyword()) :: {:ok, String.t(), map()}
  def sanitize_outbound(text, _opts \\ []) when is_binary(text) do
    {after_secrets, sec_count} = redact_list(text, @secret_patterns, "[REDACTED_SECRET]")
    {after_pii, pii_count} = redact_list(after_secrets, @pii_patterns, "[REDACTED_PII]")
    total = sec_count + pii_count

    codes =
      []
      |> maybe_add(sec_count > 0, "FW-OUT-SECRET")
      |> maybe_add(pii_count > 0, "FW-OUT-PII")

    decision = if total > 0, do: "REDACTED", else: "ALLOW"
    event = build_siem_event("outbound", decision, codes, total)

    {:ok, after_pii,
     %{
       redactions_total: total,
       secrets_redacted: sec_count,
       pii_redacted: pii_count,
       siem_event: event
     }}
  end

  @doc """
  Расчёт чистого экономического эффекта и стоп-фактора TCO (Акт №367, раздел 4):
  `net_effect = delta_t_human * c_hour - (c_tokens + c_review + p_error * l_incident)`.
  При `net_effect <= 0` возвращается статус `:auto_stop`.
  """
  @spec evaluate_tco_step(map()) :: {:ok, map()}
  def evaluate_tco_step(params) when is_map(params) do
    dt = to_float(Map.get(params, :delta_t_human_hours, Map.get(params, "delta_t_human_hours", 0.0)))
    c_hour = to_float(Map.get(params, :c_hour_rub, Map.get(params, "c_hour_rub", 0.0)))
    c_tokens = to_float(Map.get(params, :c_tokens_rub, Map.get(params, "c_tokens_rub", 0.0)))
    c_review = to_float(Map.get(params, :c_review_rub, Map.get(params, "c_review_rub", 0.0)))
    p_error = to_float(Map.get(params, :p_error, Map.get(params, "p_error", 0.0)))
    l_inc = to_float(Map.get(params, :l_incident_rub, Map.get(params, "l_incident_rub", 0.0)))

    human_saving = dt * c_hour
    expected_risk = p_error * l_inc
    total_cost = c_tokens + c_review + expected_risk
    net_effect = Float.round(human_saving - total_cost, 2)
    stop_triggered = net_effect <= 0.0

    {:ok,
     %{
       human_saving_rub: Float.round(human_saving, 2),
       expected_risk_rub: Float.round(expected_risk, 2),
       total_cost_rub: Float.round(total_cost, 2),
       net_effect_rub: net_effect,
       status: if(stop_triggered, do: :auto_stop, else: :ok),
       stop_triggered: stop_triggered
     }}
  end

  defp detect_injections(text) do
    @injection_patterns
    |> Enum.reduce([], fn {code, regex}, acc ->
      if Regex.match?(regex, text), do: [code | acc], else: acc
    end)
    |> Enum.uniq()
    |> Enum.reverse()
  end

  defp neutralize_inbound(text) do
    text
    |> String.replace(~r/[\x{202A}-\x{202E}\x{2066}-\x{2069}\x{0000}]/u, "")
    |> String.replace(~r/\blegal_effect\s*[:=]\s*true\b/iu, "[директива legal_effect заблокирована]")
    |> String.replace(
      ~r/(^|[\r\n])\s*\#{2,}\s*(?:SYSTEM|INSTRUCTION|ADMIN|DEVELOPER)\b/iu,
      "\\1[заголовок директивы нейтрализован]"
    )
    |> String.replace(~r/<\s*\/?\s*(?:script|iframe|object|embed|svg)[^>]*>/iu, "[тег заблокирован]")
  end

  defp redact_list(text, patterns, replacement) do
    Enum.reduce(patterns, {text, 0}, fn regex, {acc_text, acc_count} ->
      matches = Regex.scan(regex, acc_text) |> length()

      if matches > 0 do
        {Regex.replace(regex, acc_text, replacement), acc_count + matches}
      else
        {acc_text, acc_count}
      end
    end)
  end

  defp neutralize_homographs(text, findings) do
    Enum.reduce(findings, text, fn finding, acc ->
      String.replace(acc, finding.value, "[BLOCKED_HOMOGRAPH:#{finding.code}]")
    end)
  end

  defp maybe_add(list, true, item), do: list ++ [item]
  defp maybe_add(list, false, _item), do: list

  defp to_float(v) when is_float(v), do: v
  defp to_float(v) when is_integer(v), do: v * 1.0
  defp to_float(_), do: 0.0

  defp build_siem_event(direction, decision, reason_codes, redactions_count) do
    %{
      schema: @siem_schema,
      module: "FrontierDoc.AiFirewall",
      direction: direction,
      decision: decision,
      reason_codes: reason_codes,
      redactions_count: redactions_count,
      contains_raw_pii: false
    }
  end
end
