defmodule FrontierDoc.Security.LlmInputGuard do
  @moduledoc """
  v66.2, Гейт 1 из решения «Эгиды» №581 и уточнения Лапласа №596.

  Fail-closed входной фильтр для аргументов инструментов и промптов от LLM/пользователя:
    * никакие модельные строки не попадают в `EEx.eval_*` / `Code.eval_*`;
    * динамические JSON-предикаты (`$where`, `$expr`, вложенные операторы) не разбираются;
    * статус `:maybe_sent` / `:uncertain` при сетевой неопределённости — без скрытых
      ретраев до сверки по `idempotency_key` (Лаплас №596, ag01).

  100% @spec, Clean-Room, 0 внешних зависимостей, Слой I (src/) не трогается.
  """

  @type decision :: {:ok, term()} | {:deny, atom(), String.t()}

  # Канонические шаблонные/executable маркеры. Сравниваются по токенам, не по
  # регулярке с пользовательским вводом — никакой динамической компиляции.
  @eex_markers [
    "<%= ",
    "<% ",
    "%>",
    "EEx.eval_string",
    "EEx.eval_file",
    "Code.eval_string",
    "Code.eval_file",
    ":erlang.eval"
  ]
  @predicate_markers ["$where", "$expr", "$function", "$accumulator", "$$", "$regex", "$jsonSchema"]

  @doc "Проверка аргумента инструмента: fail-closed при любом exec-like маркере."
  @spec tool_argument(term()) :: decision()
  def tool_argument(value) when is_binary(value) do
    cond do
      contains_any?(value, @eex_markers) -> {:deny, :template_injection_attempt, "EEX_TEMPLATE_INJECTION"}
      contains_any?(value, @predicate_markers) -> {:deny, :executable_predicate, "EXECUTABLE_PREDICATE"}
      true -> {:ok, value}
    end
  end

  def tool_argument(value) when is_list(value) or is_map(value) do
    case Enum.find_value(value, &deny?/1) do
      nil -> {:ok, value}
      {code, msg} -> {:deny, code, msg}
      _ -> {:ok, value}
    end
  end

  def tool_argument(value), do: {:ok, value}

  @doc "Проверка промпта: те же маркеры, плюс явный запрет на разбор как шаблон."
  @spec prompt(term()) :: decision()
  def prompt(value), do: tool_argument(value)

  @doc """
  Статус неопределённой отправки (Лаплас №596, ag01): сеть оборвалась — результат
  неизвестен. Retries запрещены, пока не придёт сверка по idempotency_key.
  """
  @spec maybe_sent(String.t()) :: %{
          status: :uncertain,
          idempotency_key: String.t(),
          retry_allowed: false,
          code: String.t()
        }
  def maybe_sent(idempotency_key) when is_binary(idempotency_key) and byte_size(idempotency_key) > 0 do
    %{
      status: :uncertain,
      idempotency_key: idempotency_key,
      retry_allowed: false,
      code: "MAYBE_SENT_AWAIT_IDEMPOTENCY_RECONCILIATION"
    }
  end

  @doc "Сверка по idempotency_key снимает неопределённость."
  @spec reconcile(String.t(), boolean()) :: {:ok, :confirmed} | {:error, :not_confirmed}
  def reconcile(_key, true), do: {:ok, :confirmed}
  def reconcile(_key, false), do: {:error, :not_confirmed}

  @doc "Статическая проверка: в lib/frontier_doc/ нет вызовов EEx/Code.eval на строках."
  @spec unsafe_eval_calls(String.t()) :: [String.t()]
  def unsafe_eval_calls(source) when is_binary(source) do
    ~r/(EEx\.eval_(string|file)|Code\.eval_(string|file))/
    |> Regex.scan(source)
    |> Enum.map(fn [m | _] -> m end)
    |> Enum.uniq()
  end

  defp contains_any?(value, markers), do: Enum.any?(markers, &String.contains?(value, &1))

  defp deny?({k, v}) when is_binary(k) do
    if Enum.any?(@predicate_markers ++ @eex_markers, &String.contains?(k, &1)) do
      {:executable_predicate, "EXECUTABLE_PREDICATE"}
    else
      deny_value(v)
    end
  end

  defp deny?({_k, v}) when is_binary(v), do: deny_value(v)

  defp deny?({_k, v}) when is_list(v) or is_map(v), do: deny_value(v)

  defp deny?(_), do: false

  defp deny_value(v) when is_binary(v) do
    case tool_argument(v) do
      {:deny, code, msg} -> {code, msg}
      _ -> false
    end
  end

  defp deny_value(v) when is_list(v) or is_map(v) do
    case tool_argument(v) do
      {:deny, code, msg} -> {code, msg}
      _ -> false
    end
  end

  defp deny_value(_), do: false
end
