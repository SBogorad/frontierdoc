defmodule FrontierDoc.Web.SecurityIdentity do
  @moduledoc """
  Server-side identity derivation for the 2026-12-10 security sprint.

  Было: роль из Bearer-токана молча подменялась доменной ролью `caesar`/`gallia`
  через `Map.get(..., default)`, а участник сообщений брался из query/body.
  Теперь: каждый authenticated claim явно разбирается и явно отображается в
  доменную роль; неизвестная роль или отсутствующий participant дают fail-closed
  отказ. Клиентские заголовки `x-actor`/`x-mandate`/`x-participant` никогда не
  являются источником полномочий.

  Формат env-строки: `token:acl_role[:participant][:mandate]` (participant —
  явный Subject/Actor claim токена; `mandate=1` — серверный MCHD-003 мандат).
  Старый формат `token:role` продолжает работать для не-domain сценариев, но
  такой токен не получает participant и не может отправлять/читать сообщения.
  """

  # ACL-роль -> доменная роль (явный least-privilege список; всё остальное — 403).
  @acl_to_domain %{
    "owner" => "caesar",
    "admin" => "agrippa",
    "builder" => "gallia_limited",
    "tester" => "gallia_limited",
    "gallia" => "gallia",
    "hispania" => "hispania",
    "syria" => "syria",
    "aegyptus" => "aegyptus"
  }

  # Демо-контур без токена: фиксированная серверная роль с ограниченным
  # лимитом (не caesar), чтобы сохранить легальные сценарии без аутентификации.
  @demo_domain_role "agrippa"

  # Доменные роли, которые разрешены в явно выключенном demo-контуре.
  @demo_domain_roles MapSet.new(["agrippa", "caesar", "gallia_limited", "gallia"])

  @doc "Явное отображение ACL-роли в доменную; неизвестная роль — fail-closed."
  @spec domain_role_for(binary() | nil) :: {:ok, binary()} | {:error, :domain_role_unmapped}
  def domain_role_for(role) when is_binary(role) do
    case Map.fetch(@acl_to_domain, String.trim(role)) do
      {:ok, domain_role} -> {:ok, domain_role}
      :error -> {:error, :domain_role_unmapped}
    end
  end

  def domain_role_for(_), do: {:error, :domain_role_unmapped}

  @doc """
  Доменная роль для запроса без Bearer-токена (только при явном demo-opt-out).
  Клиентское поле `role_id` здесь не участвует: роль фиксирована сервером.
  """
  @spec demo_domain_role() :: {:ok, binary()}
  def demo_domain_role, do: {:ok, @demo_domain_role}

  @doc "Проверка, что доменная роль допустима в demo-контуре."
  @spec demo_domain_role?(binary()) :: boolean()
  def demo_domain_role?(role) when is_binary(role), do: MapSet.member?(@demo_domain_roles, role)
  def demo_domain_role?(_), do: false

  @doc "ACL-роль -> роль S01 (аудит); по умолчанию минимальная `outsider`."
  @spec s01_role(binary() | nil) :: binary()
  def s01_role("owner"), do: "owner"
  def s01_role("admin"), do: "editor"
  def s01_role("builder"), do: "editor"
  def s01_role("tester"), do: "editor"
  def s01_role(role) when is_binary(role), do: role
  def s01_role(_), do: "outsider"

  @doc "Разбор `FRONTIERDOC_API_TOKENS`: token -> %{role:, subject:, mandate:}."
  @spec parse_token_pairs(binary()) :: map()
  def parse_token_pairs(raw) when is_binary(raw) do
    raw
    |> String.split(",", trim: true)
    |> Enum.reduce(%{}, fn pair, acc ->
      case String.split(pair, ":", parts: 4) |> Enum.map(&String.trim/1) do
        [token, role, subject, mandate] when byte_size(token) > 0 and byte_size(role) > 0 ->
          Map.put(acc, token, identity(role, subject, mandate))

        [token, role, subject] when byte_size(token) > 0 and byte_size(role) > 0 ->
          Map.put(acc, token, identity(role, subject, nil))

        [token, role] when byte_size(token) > 0 and byte_size(role) > 0 ->
          Map.put(acc, token, identity(role, nil, nil))

        _ ->
          acc
      end
    end)
  end

  @doc "Приведение значения token config (строка или map) к структуре identity."
  @spec normalize_identity(map() | binary() | nil) :: map() | nil
  def normalize_identity(%{} = map) do
    role = fetch_first(map, ["role", :role, "acl_role", :acl_role])
    subject = fetch_first(map, ["participant", :participant, "subject", :subject])
    mandate = fetch_first(map, ["mandate", :mandate, "has_mandate", :has_mandate])

    if is_binary(role) and byte_size(role) > 0 do
      %{
        role: role,
        subject: normalize_subject(subject),
        mandate: mandate_flag(mandate)
      }
    else
      nil
    end
  end

  def normalize_identity(role) when is_binary(role) and byte_size(role) > 0 do
    %{role: role, subject: nil, mandate: false}
  end

  def normalize_identity(_), do: nil

  @doc "Токен с ролью, но без participant-claim не имеет права отправлять сообщения."
  @spec participant(map() | nil) :: {:ok, binary()} | {:error, :participant_unmapped}
  def participant(%{subject: subject}) when is_binary(subject) and byte_size(subject) > 0,
    do: {:ok, subject}

  def participant(_), do: {:error, :participant_unmapped}

  defp identity(role, subject, mandate) do
    %{
      role: role,
      subject: normalize_subject(subject),
      mandate: mandate_flag(mandate)
    }
  end

  defp normalize_subject(value) when is_binary(value) do
    value = String.trim(value)
    if byte_size(value) > 0, do: value, else: nil
  end

  defp normalize_subject(_), do: nil

  defp mandate_flag(value) when value in [true, "1", "true", "mandate", :mandate], do: true
  defp mandate_flag(_), do: false

  defp fetch_first(map, keys) do
    Enum.find_value(keys, fn key -> Map.get(map, key) end)
  end
end
