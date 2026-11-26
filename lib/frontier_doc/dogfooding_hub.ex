defmodule FrontierDoc.DogfoodingHub do
  @moduledoc """
  Слой II (v57.0.0): Серверный контур Dogfooding — единый «Реестр документации»
  (статусы «Действует» / «На обсуждении» / «Архив»), ветки обсуждений в карточках
  с монотонными HLC-метками и PubSub/SSE-подпиской, а также приём обезличенных
  техлогов «Пульта самопроверки».

  Обязательно использует `FrontierDoc.Security.V57TrustGuard`:
  - `build_comment_record/2` (серверный `author_kind` строго из проверенного токена);
  - `sanitize_diagnostics/1` (белый список полей и маскировка Bearer/IP).

  Замороженный Слой I не затрагивается. Clean-Room, MIT, 0 внешних зависимостей.
  """

  use GenServer

  alias FrontierDoc.Security.V57TrustGuard

  @valid_statuses [:in_review, :active, :archived]

  @status_labels %{
    in_review: "На обсуждении",
    active: "Действует",
    archived: "Архив"
  }

  # ---------------------------------------------------------------------------
  # Публичный API
  # ---------------------------------------------------------------------------

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Регистрирует документ в Реестре документации со статусом (:in_review | :active | :archived)."
  def register_document(server \\ __MODULE__, attrs) when is_map(attrs) do
    GenServer.call(server, {:register_document, attrs})
  end

  @doc "Переводит статус документа (архивная версия не может вернуться в :active на месте, SD-06)."
  def transition_status(server \\ __MODULE__, doc_id, next_status) do
    GenServer.call(server, {:transition_status, to_string(doc_id), normalize_status(next_status)})
  end

  @doc "Возвращает список документов Реестра (с опциональным фильтром status)."
  def list_documents(server \\ __MODULE__, status_filter \\ :all) do
    GenServer.call(server, {:list_documents, status_filter})
  end

  @doc """
  Добавляет комментарий в ветку карточки строго через `V57TrustGuard.build_comment_record/2`,
  присваивает монотонную HLC-метку и рассылает событие всем SSE/PubSub-подписчикам.
  """
  def add_comment(server \\ __MODULE__, verified_auth, raw_params)
      when is_map(verified_auth) and is_map(raw_params) do
    GenServer.call(server, {:add_comment, verified_auth, raw_params})
  end

  @doc "Возвращает хронологическую ветку обсуждений карточки по HLC."
  def list_comments(server \\ __MODULE__, doc_id) do
    GenServer.call(server, {:list_comments, to_string(doc_id)})
  end

  @doc "Принимает и очищает техлог «Пульта самопроверки» через `V57TrustGuard.sanitize_diagnostics/1`."
  def submit_diagnostic(server \\ __MODULE__, raw_diag) when is_map(raw_diag) do
    GenServer.call(server, {:submit_diagnostic, raw_diag})
  end

  @doc "Возвращает последние очищенные техлоги."
  def list_diagnostics(server \\ __MODULE__) do
    GenServer.call(server, :list_diagnostics)
  end

  @doc "Подписывает процесс (например, SSE-обработчик) на живые события Dogfooding."
  def subscribe(server \\ __MODULE__, pid \\ self()) when is_pid(pid) do
    GenServer.call(server, {:subscribe, pid})
  end

  def unsubscribe(server \\ __MODULE__, pid \\ self()) when is_pid(pid) do
    GenServer.call(server, {:unsubscribe, pid})
  end

  # ---------------------------------------------------------------------------
  # GenServer Callbacks
  # ---------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    {:ok,
     %{
       documents: %{},
       comments: %{},
       diagnostics: [],
       hlc: %{physical_ms: 0, logical: 0},
       subscribers: MapSet.new()
     }}
  end

  @impl true
  def handle_call({:register_document, attrs}, _from, state) do
    doc_id = attrs |> get_field(:doc_id, "") |> to_string() |> String.trim()
    title = attrs |> get_field(:title, "") |> to_string() |> String.trim()
    status = normalize_status(get_field(attrs, :status, :in_review))
    version = attrs |> get_field(:version, "1.0.0") |> to_string()

    cond do
      doc_id == "" or title == "" ->
        {:reply, {:error, :invalid_document}, state}

      status not in @valid_statuses ->
        {:reply, {:error, :invalid_status}, state}

      true ->
        {hlc, state} = advance_hlc(state)

        record = %{
          doc_id: doc_id,
          title: title,
          version: version,
          status: status,
          status_label: Map.fetch!(@status_labels, status),
          owner_role: to_string(get_field(attrs, :owner_role, "architect")),
          hlc: hlc
        }

        new_docs = Map.put(state.documents, doc_id, record)
        new_state = %{state | documents: new_docs}
        broadcast(new_state, {:dogfooding_event, :document_registered, record})
        {:reply, {:ok, record}, new_state}
    end
  end

  @impl true
  def handle_call({:transition_status, doc_id, next_status}, _from, state) do
    case Map.fetch(state.documents, doc_id) do
      :error ->
        {:reply, {:error, :not_found}, state}

      {:ok, doc} ->
        if transition_allowed?(doc.status, next_status) do
          {hlc, state} = advance_hlc(state)

          updated = %{
            doc
            | status: next_status,
              status_label: Map.fetch!(@status_labels, next_status),
              hlc: hlc
          }

          new_state = %{state | documents: Map.put(state.documents, doc_id, updated)}
          broadcast(new_state, {:dogfooding_event, :document_status_changed, updated})
          {:reply, {:ok, updated}, new_state}
        else
          {:reply, {:error, :invalid_status_transition}, state}
        end
    end
  end

  @impl true
  def handle_call({:list_documents, filter}, _from, state) do
    docs =
      state.documents
      |> Map.values()
      |> then(fn list ->
        if filter == :all do
          list
        else
          target = normalize_status(filter)
          Enum.filter(list, &(&1.status == target))
        end
      end)
      |> Enum.sort_by(& &1.doc_id)

    {:reply, docs, state}
  end

  @impl true
  def handle_call({:add_comment, verified_auth, raw_params}, _from, state) do
    case V57TrustGuard.build_comment_record(verified_auth, raw_params) do
      {:error, reason} ->
        {:reply, {:error, reason}, state}

      {:ok, safe_comment} ->
        doc_id = safe_comment.doc_id

        if doc_id == "" do
          {:reply, {:error, :missing_doc_id}, state}
        else
          {hlc, state} = advance_hlc(state)

          entry =
            safe_comment
            |> Map.put(:comment_id, "CMT-#{hlc.physical_ms}-#{hlc.logical}")
            |> Map.put(:hlc, hlc)

          existing = Map.get(state.comments, doc_id, [])
          new_comments = Map.put(state.comments, doc_id, existing ++ [entry])
          new_state = %{state | comments: new_comments}
          broadcast(new_state, {:dogfooding_event, :comment_added, entry})
          {:reply, {:ok, entry}, new_state}
        end
    end
  end

  @impl true
  def handle_call({:list_comments, doc_id}, _from, state) do
    list =
      state.comments
      |> Map.get(doc_id, [])
      |> Enum.sort_by(fn c -> {c.hlc.physical_ms, c.hlc.logical, c.comment_id} end)

    {:reply, list, state}
  end

  @impl true
  def handle_call({:submit_diagnostic, raw_diag}, _from, state) do
    clean = V57TrustGuard.sanitize_diagnostics(raw_diag)
    {hlc, state} = advance_hlc(state)
    record = Map.put(clean, :hlc, hlc)
    new_diags = Enum.take([record | state.diagnostics], 200)
    new_state = %{state | diagnostics: new_diags}
    broadcast(new_state, {:dogfooding_event, :diagnostic_submitted, record})
    {:reply, {:ok, record}, new_state}
  end

  @impl true
  def handle_call(:list_diagnostics, _from, state) do
    {:reply, Enum.reverse(state.diagnostics), state}
  end

  @impl true
  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, %{state | subscribers: MapSet.put(state.subscribers, pid)}}
  end

  @impl true
  def handle_call({:unsubscribe, pid}, _from, state) do
    {:reply, :ok, %{state | subscribers: MapSet.delete(state.subscribers, pid)}}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    {:noreply, %{state | subscribers: MapSet.delete(state.subscribers, pid)}}
  end

  # ---------------------------------------------------------------------------
  # Внутренние функции (HLC и переходы)
  # ---------------------------------------------------------------------------

  defp advance_hlc(state) do
    wall = System.system_time(:millisecond)
    cur = state.hlc

    next =
      if cur.physical_ms < wall do
        %{physical_ms: wall, logical: 0}
      else
        %{physical_ms: cur.physical_ms, logical: cur.logical + 1}
      end

    {next, %{state | hlc: next}}
  end

  defp broadcast(state, msg) do
    Enum.each(state.subscribers, fn pid -> send(pid, msg) end)
  end

  defp transition_allowed?(:in_review, :active), do: true
  defp transition_allowed?(:in_review, :archived), do: true
  defp transition_allowed?(:active, :archived), do: true
  defp transition_allowed?(_, _), do: false

  defp normalize_status(:active), do: :active
  defp normalize_status("active"), do: :active
  defp normalize_status("Действует"), do: :active
  defp normalize_status(:in_review), do: :in_review
  defp normalize_status("in_review"), do: :in_review
  defp normalize_status("На обсуждении"), do: :in_review
  defp normalize_status(:archived), do: :archived
  defp normalize_status("archived"), do: :archived
  defp normalize_status("Архив"), do: :archived
  defp normalize_status(_), do: :invalid

  defp get_field(map, atom_key, default) do
    case Map.fetch(map, atom_key) do
      {:ok, v} -> v
      :error -> Map.get(map, Atom.to_string(atom_key), default)
    end
  end
end
