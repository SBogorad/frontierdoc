defmodule FrontierDoc.Storage.Adapter.PostgresAdapter do
  @moduledoc """
  Контур Tier 3: PostgreSQL 16+ через `Postgrex`.

  Активируется `FRONTIER_STORAGE=postgres`. Реализует:

    * двухтемпоральные записи (`edms_bitemporal_ast_nodes`) — оси valid/sys
      плюс NLVK-поля `source_observed_at`, `owner_role`, `status`;
    * Off-Chain хранилище ПДн (`edms_pii_vault`) с физическим `DELETE`
      по ст. 21 152-ФЗ — цепь Меркла при этом не затрагивается.

  **Fail-Closed:** если `FRONTIER_STORAGE=postgres`, но `DATABASE_URL` не задан
  или БД недоступна, все операции возвращают `{:error, :postgres_unavailable}`.
  Тихий откат на `:ets` запрещён — иначе данные молча терялись бы.
  """

  @behaviour FrontierDoc.Storage.Adapter

  require Logger

  # ─── Поведение Adapter ─────────────────────────────────────────────────────

  @impl true
  def put(doc_id, record) do
    with {:ok, conn} <- checkout() do
      id = to_string(doc_id)

      # Одна транзакция: закрываем активную ревизию и вставляем следующую.
      # Без этого повторная запись падала бы с EXCLUDE 23P01, потому что
      # (doc_id, revision, valid_period) пересекались бы с активной строкой.
      Postgrex.transaction(
        conn,
        fn tx ->
          prev =
            case Postgrex.query(
                   tx,
                   """
                   SELECT revision FROM edms_bitemporal_ast_nodes
                   WHERE doc_id = $1 AND status = 'ACTIVE'
                   ORDER BY revision DESC LIMIT 1
                   """,
                   [id]
                 ) do
              {:ok, %{rows: [[rev]]}} -> rev
              _ -> 0
            end

          # Закрываем активную ревизию по оси системного времени.
          Postgrex.query!(
            tx,
            """
            UPDATE edms_bitemporal_ast_nodes
            SET sys_period = tstzrange(lower(sys_period), now(), '[)'),
                status = 'SUPERSEDED'
            WHERE doc_id = $1 AND status = 'ACTIVE'
            """,
            [id]
          )

          started = System.system_time(:second)

          Postgrex.query!(
            tx,
            """
            INSERT INTO edms_bitemporal_ast_nodes
              (doc_id, revision, ast_payload, valid_period, source_observed_at, owner_role, status)
            VALUES ($1, $2, $3, daterange($4::date, $5::date), $6, $7, $8)
            """,
            [
              id,
              prev + 1,
              Jason.encode!(drop_terms(record)),
              to_date(Map.get(record, :valid_from, started)),
              to_date(Map.get(record, :valid_to, started + 365 * 86_400)),
              Map.get(record, :source_observed_at, DateTime.utc_now()),
              to_string(Map.get(record, :owner_role, "registrar")),
              "ACTIVE"
            ]
          )
        end
      )
      |> case do
        {:ok, _} -> :ok
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @impl true
  def get(doc_id) do
    with {:ok, conn} <- checkout() do
      case Postgrex.query(
             conn,
             """
             SELECT doc_id, revision, ast_payload, lower(valid_period), upper(valid_period),
                    source_observed_at, owner_role, status
             FROM edms_bitemporal_ast_nodes
             WHERE doc_id = $1 AND status <> 'VOIDED'
             ORDER BY revision DESC
             LIMIT 1
             """,
             [to_string(doc_id)]
           ) do
        {:ok, %{rows: []}} ->
          {:error, :not_found}

        {:ok, %{rows: [row]}} ->
          {:ok, row_to_record(row)}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  @impl true
  def list_all do
    case checkout() do
      {:ok, conn} ->
        case Postgrex.query(
               conn,
               """
               SELECT doc_id, revision, ast_payload, lower(valid_period), upper(valid_period),
                      source_observed_at, owner_role, status
               FROM edms_bitemporal_ast_nodes
               WHERE status <> 'VOIDED'
               ORDER BY doc_id, revision DESC
               """,
               []
             ) do
          {:ok, %{rows: rows}} -> Enum.map(rows, &row_to_record/1)
          {:error, _} -> []
        end

      _ ->
        []
    end
  end

  @impl true
  def health do
    with {:ok, conn} <- checkout() do
      case Postgrex.query(conn, "SELECT 1", []) do
        {:ok, _} -> :ok
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # ─── PII vault (ст. 21 152-ФЗ) ─────────────────────────────────────────────

  @doc "Кладёт ПДн в Off-Chain хранилище под солёным токеном."
  def put_pii(pii_token, ciphertext, key_id, linked_doc_ids \\ []) do
    with {:ok, conn} <- checkout() do
      Postgrex.query(
        conn,
        """
        INSERT INTO edms_pii_vault (pii_token, ciphertext, key_id, linked_doc_ids)
        VALUES ($1, $2, $3, $4)
        ON CONFLICT (pii_token) DO UPDATE
          SET ciphertext = EXCLUDED.ciphertext,
              key_id = EXCLUDED.key_id,
              linked_doc_ids = EXCLUDED.linked_doc_ids
        """,
        [pii_token, ciphertext, key_id, linked_doc_ids]
      )
      |> case do
        {:ok, _} -> :ok
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc """
  Физическое удаление ПДн по требованию субъекта (ст. 21 152-ФЗ).
  Цепь Меркла не затрагивается: в журнале остаётся только токен.
  """
  def delete_pii(pii_token) do
    with {:ok, conn} <- checkout() do
      case Postgrex.query(conn, "DELETE FROM edms_pii_vault WHERE pii_token = $1", [pii_token]) do
        {:ok, %{num_rows: n}} -> {:ok, n}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc "Считает оставшиеся записи ПДн (для проверок удаления)."
  def count_pii do
    with {:ok, conn} <- checkout() do
      case Postgrex.query(conn, "SELECT count(*) FROM edms_pii_vault", []) do
        {:ok, %{rows: [[n]]}} -> {:ok, n}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc "Доступен ли драйвер Postgrex в сборке."
  def driver_available? do
    case Code.ensure_loaded(Postgrex) do
      {:module, Postgrex} -> true
      _ -> false
    end
  end

  # ─── Внутреннее ────────────────────────────────────────────────────────────

  defp checkout do
    cond do
      not driver_available?() ->
        {:error, :postgres_unavailable}

      is_nil(System.get_env("DATABASE_URL")) ->
        {:error, :postgres_unavailable}

      Process.whereis(FrontierDoc.PostgresPool) != nil ->
        # Пул поднят в дереве Application — берём соединение из него.
        {:ok, FrontierDoc.PostgresPool}

      true ->
        # DATABASE_URL вида postgres://user:pass@host:port/db
        uri = URI.parse(System.get_env("DATABASE_URL"))

        # URI.parse отдаёт логин/пароль одной строкой userinfo "user:pass".
        {username, password} =
          case blank_to(uri.userinfo, "") do
            "" ->
              {"postgres", "postgres"}

            userinfo ->
              case String.split(userinfo, ":", parts: 2) do
                [u, p] -> {u, p}
                [u] -> {u, "postgres"}
              end
          end

        opts = [
          hostname: blank_to(uri.host, "localhost"),
          port: uri.port || 5432,
          username: username,
          password: password,
          database: blank_to(uri.path, "/postgres") |> String.trim_leading("/")
        ]

        case Postgrex.start_link(opts) do
          {:ok, pid} -> {:ok, pid}
          {:error, _} -> {:error, :postgres_unavailable}
        end
    end
  end

  defp blank_to(nil, default), do: default
  defp blank_to("", default), do: default
  defp blank_to(value, _default) when is_binary(value), do: value

  defp row_to_record([doc_id, revision, payload, valid_from, valid_to, observed, owner, status]) do
    decoded =
      case Jason.decode(payload) do
        {:ok, map} -> map
        _ -> %{}
      end

    %{
      doc_id: doc_id,
      revision: revision,
      payload: decoded,
      valid_from: valid_from,
      valid_to: valid_to,
      source_observed_at: observed,
      owner_role: owner,
      status: status
    }
  end

  # Даты для daterange: принимаем Date, DateTime, unix-секунды.
  defp to_date(%Date{} = d), do: d
  defp to_date(%DateTime{} = dt), do: DateTime.to_date(dt)
  defp to_date(unix) when is_integer(unix), do: DateTime.from_unix!(unix) |> DateTime.to_date()
  defp to_date(_), do: Date.utc_today()

  # Postgrex не умеет кодировать произвольные Elixir-термы — оставляем JSON-совместимое.
  defp drop_terms(map) when is_map(map) do
    map
    |> Enum.reject(fn {_k, v} -> is_function(v) or is_pid(v) or is_reference(v) end)
    |> Map.new(fn {k, v} -> {to_string(k), safe_json(v)} end)
  end

  defp safe_json(v) when is_map(v), do: drop_terms(v)
  defp safe_json(v) when is_list(v), do: Enum.map(v, &safe_json/1)
  defp safe_json(v) when is_tuple(v), do: v |> Tuple.to_list() |> Enum.map(&safe_json/1)
  defp safe_json(v) when is_atom(v) and v not in [nil, true, false], do: Atom.to_string(v)
  defp safe_json(v), do: v
end
