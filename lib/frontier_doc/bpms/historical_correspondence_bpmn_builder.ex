defmodule FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder do
  @moduledoc """
  Детерминированный генератор BPMN 2.0 XML из исторического реестра переписки
  (ТЗ №813, Контур 1, v66.5.0).

  Источники (встраиваются на этапе компиляции, чтобы сборка была чистой
  функцией входных данных и не зависела от файловой системы в рантайме):
    * `priv/historical_1885/correspondence_by_rank_v64_3.json` — 28 указов, 11 ролей
      Табеля о рангах, атрибуты `sender_role_id`, `recipient_role_ids`,
      `signatory_role_id`, `required_min_class`, `copy_or_review_role_ids`,
      `monte_carlo_profile_id`, `source_ref`;
    * `config/mps_monte_carlo_profiles_v62.json` — 7 профилей Монте-Карло с
      параметрами распределения задержек (эмпирические квантили, PERT,
      логнормальные `mu`/`sigma`).

  Топология (для каждого `pszri_number`):
      startEvent (инициация от `sender_role_id`)
        -> цепочка userTask/serviceTask (рассмотрение составом `recipient_role_ids`)
        -> exclusiveGateway (валидация права подписи по порогу `required_min_class`)
           ├─ SIGNATURE_ALLOWED: подпись `signatory_role_id`
           │    -> веерная рассылка по `copy_or_review_role_ids`
           │       (при ≥2 адресатах — parallelGateway fork/join)
           │    -> endEvent
           └─ INSUFFICIENT_TABEL_RANK (default flow): эскалация вышестоящему чину
                -> endEvent

  Дорожки (`laneSet`) — строго по ролям каталога `rank_catalog`, отсортированы
  по `(class_num, role_id)`; каждый узел привязан ровно к одной дорожке.

  Метаданные: в `documentation` и `extensionElements` (namespace
  `urn:frontierdoc:bpms:historical:meta:v1`) КАЖДОГО узла фиксируются
  `source_ref` (URN акта ПСЗРИ), `approval_date`, `publication_date`,
  `monte_carlo_profile_id` и параметры распределения задержек профиля.

  Детерминизм: идентификаторы выводятся из `pszri_number` и `role_id`, порядок
  узлов/потоков/дорожек фиксирован, временные метки и случайные значения не
  используются — повторная сборка даёт побайтово идентичный XML (и тот же
  SHA-256).

  Связка с `FrontierDoc.BPMS.BpmnActorEngine`: `node_ids/1` отдаёт идентификаторы
  узлов процесса, `record_step/3` фиксирует прохождение узла в тепловой карте
  движка (валидируя, что узел принадлежит именно этому процессу).
  """

  alias FrontierDoc.BPMS.BpmnActorEngine

  @bpmn_ns "http://www.omg.org/spec/BPMN/20100524/MODEL"
  @xsi_ns "http://www.w3.org/2001/XMLSchema-instance"
  @fd_ns "urn:frontierdoc:bpms:historical:meta:v1"
  @exporter "FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder"
  @exporter_version "66.5.0"
  @catalog_schema "frontierdoc_historical_bpmn_catalog_v1"

  @correspondence_path Path.join([
                         __DIR__,
                         "..",
                         "..",
                         "..",
                         "priv",
                         "historical_1885",
                         "correspondence_by_rank_v64_3.json"
                       ])
  @external_resource @correspondence_path
  @correspondence Jason.decode!(File.read!(@correspondence_path))

  @profiles_path Path.join([__DIR__, "..", "..", "..", "config", "mps_monte_carlo_profiles_v62.json"])
  @external_resource @profiles_path
  @profiles Jason.decode!(File.read!(@profiles_path))["profiles"]

  @ranks Map.new(@correspondence["rank_catalog"], &{&1["role_id"], &1})
  @documents @correspondence["documents"]
  @documents_by_number Map.new(@documents, &{&1["pszri_number"], &1})

  # ─── Публичный доступ к данным ─────────────────────────────────────────────

  @doc "Все 28 документов реестра (как в JSON, строковые ключи)."
  @spec documents() :: [map()]
  def documents, do: @documents

  @doc "Каталог ролей Табеля о рангах (11 записей)."
  @spec rank_catalog() :: [map()]
  def rank_catalog, do: @correspondence["rank_catalog"]

  @doc "Профили Монте-Карло (карта `profile_id => параметры`)."
  @spec profiles() :: map()
  def profiles, do: @profiles

  @doc "Идентификаторы профилей по алфавиту."
  @spec profile_ids() :: [binary()]
  def profile_ids, do: @profiles |> Map.keys() |> Enum.sort()

  @doc "Номера указов в порядке реестра."
  @spec pszri_numbers() :: [integer()]
  def pszri_numbers, do: Enum.map(@documents, & &1["pszri_number"])

  # ─── Сборка ─────────────────────────────────────────────────────────────────

  @doc """
  Собирает BPMN 2.0 XML для указа `pszri_number`.

  Возвращает `{:ok, %{xml: binary, sha256: hex, metadata: map}}` либо
  `{:error, :not_found | :invalid_number | {:unknown_role, id} | {:unknown_profile, id}}`.
  """
  @spec build(integer() | binary() | term()) :: {:ok, map()} | {:error, term()}
  def build(number) when is_integer(number) do
    case Map.fetch(@documents_by_number, number) do
      {:ok, doc} -> render_document(doc)
      :error -> {:error, :not_found}
    end
  end

  def build(number) when is_binary(number) do
    case Integer.parse(number) do
      {parsed, ""} -> build(parsed)
      _ -> {:error, :invalid_number}
    end
  end

  def build(_), do: {:error, :invalid_number}

  @doc """
  Собирает сводный процесс профиля Монте-Карло (все указы профиля в одном
  процессе; метаданные содержат `source_ref` каждого акта — 0 потерь).
  """
  @spec build_profile(binary() | term()) :: {:ok, map()} | {:error, term()}
  def build_profile(profile_id) when is_binary(profile_id) do
    case Map.fetch(@profiles, profile_id) do
      {:ok, profile} -> render_profile(profile_id, profile)
      :error -> {:error, :not_found}
    end
  end

  def build_profile(_), do: {:error, :invalid_profile}

  @doc """
  Каталог в виде детерминированного JSON (ключи объектов отсортированы).

  `Jason.encode!/1` обходит карты в порядке, который в OTP 27 не отсортирован и
  может различаться между запусками VM — для статического комплекта APK и
  побайтовых сверок это недопустимо. Здесь порядок ключей фиксирован.
  """
  @spec catalog_json() :: binary()
  def catalog_json do
    catalog() |> encode_sorted() |> IO.iodata_to_binary()
  end

  @doc "Каталог: 28 актов (с SHA-256 и счётчиками) + 7 профилей Монте-Карло."
  @spec catalog() :: map()
  def catalog do
    acts =
      Enum.map(@documents, fn doc ->
        {:ok, built} = render_document(doc)
        meta = built.metadata

        %{
          pszri_number: meta.pszri_number,
          title: meta.title,
          approval_date: meta.approval_date,
          publication_date: meta.publication_date,
          monte_carlo_profile_id: meta.monte_carlo_profile_id,
          source_ref: meta.source_ref,
          sender_role_id: meta.sender_role_id,
          recipient_role_ids: meta.recipient_role_ids,
          signatory_role_id: meta.signatory_role_id,
          required_min_class: meta.required_min_class,
          copy_or_review_role_ids: meta.copy_or_review_role_ids,
          lane_count: meta.lane_count,
          node_count: meta.node_count,
          flow_count: meta.flow_count,
          sha256: built.sha256,
          bytes: meta.bytes,
          bpmn_path: "pszri_#{meta.pszri_number}.bpmn"
        }
      end)

    profiles =
      Enum.map(profile_ids(), fn id ->
        {:ok, built} = build_profile(id)
        meta = built.metadata
        params = meta.profile_params

        %{
          profile_id: id,
          title_ru: params.title_ru,
          sample_size_n: params.sample_size_n,
          p50_days: params.p50_days,
          p90_days: params.p90_days,
          p95_days: params.p95_days,
          lognormal_mu: params.lognormal_mu,
          lognormal_sigma: params.lognormal_sigma,
          pert_optimistic_days: params.pert_optimistic_days,
          pert_most_likely_days: params.pert_most_likely_days,
          pert_pessimistic_days: params.pert_pessimistic_days,
          acts: meta.acts,
          acts_count: length(meta.acts),
          lane_count: meta.lane_count,
          node_count: meta.node_count,
          flow_count: meta.flow_count,
          sha256: built.sha256,
          bytes: meta.bytes,
          bpmn_path: "profile_#{id}.bpmn"
        }
      end)

    %{
      schema: @catalog_schema,
      version: @exporter_version,
      generator: @exporter,
      bpmn_namespace: @bpmn_ns,
      metadata_namespace: @fd_ns,
      count_acts: length(acts),
      count_profiles: length(profiles),
      acts: acts,
      profiles: profiles
    }
  end

  @doc "Идентификаторы узлов процесса указа (для тепловой карты движка)."
  @spec node_ids(integer() | binary()) :: {:ok, [binary()]} | {:error, term()}
  def node_ids(number) do
    with {:ok, model} <- model_for(number) do
      {:ok, Enum.map(model.nodes, & &1.id)}
    end
  end

  @doc """
  Фиксирует прохождение узла процесса в тепловой карте `BpmnActorEngine`.

  Узел обязан принадлежать указанному процессу — иначе `{:error, :unknown_node}`
  (fail-closed: чужой идентификатор в карту не попадает).
  """
  @spec record_step(integer() | binary(), binary(), integer()) :: :ok | {:error, term()}
  def record_step(number, node_id, duration_ms)
      when is_binary(node_id) and is_integer(duration_ms) do
    with {:ok, ids} <- node_ids(number) do
      if node_id in ids do
        BpmnActorEngine.record_step_transition(node_id, duration_ms)
      else
        {:error, :unknown_node}
      end
    end
  end

  def record_step(_number, _node_id, _duration_ms), do: {:error, :invalid_arguments}

  # ─── Модель процесса указа ──────────────────────────────────────────────────

  defp model_for(number) when is_integer(number) do
    case Map.fetch(@documents_by_number, number) do
      {:ok, doc} -> document_model(doc)
      :error -> {:error, :not_found}
    end
  end

  defp model_for(number) when is_binary(number) do
    case Integer.parse(number) do
      {parsed, ""} -> model_for(parsed)
      _ -> {:error, :invalid_number}
    end
  end

  defp model_for(_), do: {:error, :invalid_number}

  defp document_model(doc) do
    with :ok <- check_roles(doc),
         {:ok, params} <- fetch_profile_params(doc["monte_carlo_profile_id"]) do
      n = doc["pszri_number"]
      sender = doc["sender_role_id"]
      recipients = doc["recipient_role_ids"] || []
      signatory = doc["signatory_role_id"]
      copies = doc["copy_or_review_role_ids"] || []
      min_class = doc["required_min_class"]
      escalation = escalation_role(signatory)

      review_nodes =
        Enum.map(recipients, fn rid ->
          node(
            "Review_#{n}_#{rid}",
            task_kind(rid),
            "Рассмотрение: #{label(rid)}",
            rid,
            "review",
            basis_for(doc["recipient_basis"], rid)
          )
        end)

      copy_nodes =
        Enum.map(copies, fn rid ->
          node(
            "Copy_#{n}_#{rid}",
            task_kind(rid),
            "Рассылка: #{label(rid)}",
            rid,
            "copy",
            basis_for(doc["copy_basis"], rid)
          )
        end)

      fork? = length(copies) >= 2

      core_nodes =
        [
          node(
            "Start_#{n}",
            "startEvent",
            "Инициация: #{label(sender)}",
            sender,
            "initiation",
            basis_for_single(doc["sender_basis"])
          ),
          node(
            "Gateway_#{n}_signature",
            "exclusiveGateway",
            "Проверка права подписи: required_min_class=#{min_class}",
            signatory,
            "signature_gate",
            basis_for_single(doc["signatory_basis"])
          ),
          node(
            "Sign_#{n}",
            task_kind(signatory),
            "Подпись: #{label(signatory)}",
            signatory,
            "signature",
            basis_for_single(doc["signatory_basis"])
          )
        ] ++
          if(fork?,
            do: [
              node("Fork_#{n}_copy", "parallelGateway", "Веерная рассылка", signatory, "copy_fork", nil)
            ],
            else: []
          ) ++
          copy_nodes ++
          if(fork?,
            do: [
              node("Join_#{n}_copy", "parallelGateway", "Сборка рассылки", sender, "copy_join", nil)
            ],
            else: []
          ) ++
          [
            node(
              "Escalate_#{n}",
              task_kind(escalation),
              "Эскалация: #{label(escalation)}",
              escalation,
              "escalation",
              nil
            ),
            node("End_#{n}", "endEvent", "Завершение", sender, "completion", nil)
          ]

      nodes = [hd(core_nodes)] ++ review_nodes ++ tl(core_nodes)

      flows = build_flows(n, nodes, review_nodes, copy_nodes, fork?, signatory, min_class, doc)

      roles =
        ([sender | recipients] ++ [signatory] ++ copies ++ [escalation])
        |> Enum.uniq()
        |> Enum.sort_by(&{class_of(&1), &1})

      {:ok,
       %{
         kind: :act,
         key: n,
         title: doc["title"],
         source_ref: doc["source_ref"],
         approval_date: doc["approval_date"],
         publication_date: doc["publication_date"],
         profile_id: doc["monte_carlo_profile_id"],
         profile_params: params,
         sender_role_id: sender,
         recipient_role_ids: recipients,
         signatory_role_id: signatory,
         required_min_class: min_class,
         copy_or_review_role_ids: copies,
         escalation_role_id: escalation,
         nodes: nodes,
         flows: flows,
         roles: roles
       }}
    end
  end

  defp build_flows(n, _nodes, review_nodes, copy_nodes, fork?, signatory, min_class, doc) do
    {flows, _idx} =
      {[], 1}

    gateway = "Gateway_#{n}_signature"
    sign = "Sign_#{n}"
    escalate = "Escalate_#{n}"
    end_id = "End_#{n}"
    start = "Start_#{n}"

    signatory_class = class_of(signatory)
    can_sign = can_sign_legal?(signatory)

    condition =
      "${signatoryClassNum <= #{min_class} && signatoryCanSignLegal} " <>
        "/* signatory=#{signatory} class=#{signatory_class} required_min_class=#{min_class} " <>
        "can_sign_legal=#{can_sign} */"

    # 1. start -> цепочка рассмотрения -> шлюз
    chain_targets = Enum.map(review_nodes, & &1.id) ++ [gateway]

    {flows, idx} =
      Enum.reduce(chain_targets, {flows, 1}, fn target, {acc, i} ->
        source = if i == 1, do: start, else: Enum.at(chain_targets, i - 2)
        {acc ++ [flow(n, i, source, target, "рассмотрение")], i + 1}
      end)

    # 2. шлюз -> подпись (SIGNATURE_ALLOWED, условие по required_min_class)
    flows = flows ++ [flow(n, idx, gateway, sign, "SIGNATURE_ALLOWED", condition)]
    idx = idx + 1

    # 3. подпись -> рассылка -> end
    {flows, idx} =
      cond do
        fork? ->
          fork_id = "Fork_#{n}_copy"
          join_id = "Join_#{n}_copy"

          {flows ++ [flow(n, idx, sign, fork_id, "рассылка")], idx + 1}
          |> then(fn {f, i} ->
            {f2, i2} =
              Enum.reduce(copy_nodes, {f, i}, fn cn, {acc, k} ->
                {acc ++ [flow(n, k, fork_id, cn.id, "рассылка")], k + 1}
              end)

            {f3, i3} =
              Enum.reduce(copy_nodes, {f2, i2}, fn cn, {acc, k} ->
                {acc ++ [flow(n, k, cn.id, join_id, "сборка")], k + 1}
              end)

            {f3 ++ [flow(n, i3, join_id, end_id, "завершение")], i3 + 1}
          end)

        copy_nodes == [] ->
          {flows ++ [flow(n, idx, sign, end_id, "завершение")], idx + 1}

        true ->
          [single] = copy_nodes

          {flows ++ [flow(n, idx, sign, single.id, "рассылка"), flow(n, idx + 1, single.id, end_id, "завершение")],
           idx + 2}
      end

    # 4. шлюз -> эскалация (INSUFFICIENT_TABEL_RANK, default flow) -> end
    flows =
      flows ++
        [
          flow(n, idx, gateway, escalate, "INSUFFICIENT_TABEL_RANK"),
          flow(n, idx + 1, escalate, end_id, "завершение")
        ]

    _ = doc
    flows
  end

  defp flow(n, index, source, target, name, condition \\ nil) do
    %{
      id: "Flow_#{n}_#{index |> Integer.to_string() |> String.pad_leading(2, "0")}",
      source: source,
      target: target,
      name: name,
      condition: condition
    }
  end

  # ─── Сводный процесс профиля ────────────────────────────────────────────────

  defp render_profile(profile_id, profile) do
    acts = Enum.filter(@documents, &(&1["monte_carlo_profile_id"] == profile_id))

    with :ok <- check_roles_list(Enum.flat_map(acts, &roles_of/1)),
         {:ok, params} <- fetch_profile_params(profile_id) do
      min_class = acts |> Enum.map(& &1["required_min_class"]) |> Enum.min()

      signatory =
        acts
        |> Enum.map(& &1["signatory_role_id"])
        |> Enum.uniq()
        |> Enum.sort_by(&{class_of(&1), &1})
        |> hd()

      copies =
        acts
        |> Enum.flat_map(&(&1["copy_or_review_role_ids"] || []))
        |> Enum.uniq()
        |> Enum.sort_by(&{class_of(&1), &1})

      recipients =
        acts
        |> Enum.flat_map(&(&1["recipient_role_ids"] || []))
        |> Enum.uniq()
        |> Enum.sort_by(&{class_of(&1), &1})

      sender = "senate"
      escalation = escalation_role(signatory)
      key = "profile_#{profile_id}"
      fork? = length(copies) >= 2

      review_nodes =
        Enum.map(recipients, fn rid ->
          node("Review_#{key}_#{rid}", task_kind(rid), "Рассмотрение: #{label(rid)}", rid, "review", nil)
        end)

      copy_nodes =
        Enum.map(copies, fn rid ->
          node("Copy_#{key}_#{rid}", task_kind(rid), "Рассылка: #{label(rid)}", rid, "copy", nil)
        end)

      nodes =
        [
          node("Start_#{key}", "startEvent", "Инициация: #{label(sender)}", sender, "initiation", nil)
        ] ++
          review_nodes ++
          [
            node(
              "Gateway_#{key}_signature",
              "exclusiveGateway",
              "Проверка права подписи: required_min_class=#{min_class}",
              signatory,
              "signature_gate",
              nil
            ),
            node("Sign_#{key}", task_kind(signatory), "Подпись: #{label(signatory)}", signatory, "signature", nil)
          ] ++
          if(fork?,
            do: [
              node("Fork_#{key}_copy", "parallelGateway", "Веерная рассылка", signatory, "copy_fork", nil)
            ],
            else: []
          ) ++
          copy_nodes ++
          if(fork?,
            do: [
              node("Join_#{key}_copy", "parallelGateway", "Сборка рассылки", sender, "copy_join", nil)
            ],
            else: []
          ) ++
          [
            node(
              "Escalate_#{key}",
              task_kind(escalation),
              "Эскалация: #{label(escalation)}",
              escalation,
              "escalation",
              nil
            ),
            node("End_#{key}", "endEvent", "Завершение", sender, "completion", nil)
          ]

      flows = profile_flows(key, review_nodes, copy_nodes, fork?, signatory, min_class)

      roles =
        ([sender] ++ recipients ++ [signatory] ++ copies ++ [escalation])
        |> Enum.uniq()
        |> Enum.sort_by(&{class_of(&1), &1})

      source_refs = Enum.map(acts, & &1["source_ref"])

      model = %{
        kind: :profile,
        key: key,
        title: "Сводный процесс профиля #{profile_id}: #{profile["title_ru"]}",
        source_ref: "urn:frontierdoc:bpms:historical:profile:#{profile_id}",
        source_refs: source_refs,
        approval_date: nil,
        publication_date: nil,
        profile_id: profile_id,
        profile_params: params,
        sender_role_id: sender,
        recipient_role_ids: recipients,
        signatory_role_id: signatory,
        required_min_class: min_class,
        copy_or_review_role_ids: copies,
        escalation_role_id: escalation,
        acts: Enum.map(acts, & &1["pszri_number"]),
        nodes: nodes,
        flows: flows,
        roles: roles
      }

      {:ok, render(model)}
    end
  end

  defp profile_flows(key, review_nodes, copy_nodes, fork?, signatory, min_class) do
    start = "Start_#{key}"
    gateway = "Gateway_#{key}_signature"
    sign = "Sign_#{key}"
    escalate = "Escalate_#{key}"
    end_id = "End_#{key}"

    condition =
      "${signatoryClassNum <= #{min_class} && signatoryCanSignLegal} " <>
        "/* signatory=#{signatory} class=#{class_of(signatory)} required_min_class=#{min_class} */"

    chain_targets = Enum.map(review_nodes, & &1.id) ++ [gateway]

    {flows, idx} =
      Enum.reduce(chain_targets, {[], 1}, fn target, {acc, i} ->
        source = if i == 1, do: start, else: Enum.at(chain_targets, i - 2)
        {acc ++ [flow(key, i, source, target, "рассмотрение")], i + 1}
      end)

    flows = flows ++ [flow(key, idx, gateway, sign, "SIGNATURE_ALLOWED", condition)]
    idx = idx + 1

    {flows, idx} =
      cond do
        fork? ->
          fork_id = "Fork_#{key}_copy"
          join_id = "Join_#{key}_copy"
          f = flows ++ [flow(key, idx, sign, fork_id, "рассылка")]
          i = idx + 1

          {f2, i2} =
            Enum.reduce(copy_nodes, {f, i}, fn cn, {acc, k} ->
              {acc ++ [flow(key, k, fork_id, cn.id, "рассылка")], k + 1}
            end)

          {f3, i3} =
            Enum.reduce(copy_nodes, {f2, i2}, fn cn, {acc, k} ->
              {acc ++ [flow(key, k, cn.id, join_id, "сборка")], k + 1}
            end)

          {f3 ++ [flow(key, i3, join_id, end_id, "завершение")], i3 + 1}

        copy_nodes == [] ->
          {flows ++ [flow(key, idx, sign, end_id, "завершение")], idx + 1}

        true ->
          [single] = copy_nodes

          {flows ++
             [
               flow(key, idx, sign, single.id, "рассылка"),
               flow(key, idx + 1, single.id, end_id, "завершение")
             ], idx + 2}
      end

    flows ++
      [
        flow(key, idx, gateway, escalate, "INSUFFICIENT_TABEL_RANK"),
        flow(key, idx + 1, escalate, end_id, "завершение")
      ]
  end

  # ─── Рендер XML ─────────────────────────────────────────────────────────────

  defp render_document(doc) do
    with {:ok, model} <- document_model(doc) do
      {:ok, render(model)}
    end
  end

  defp render(model) do
    xml = render_xml(model)
    sha = :crypto.hash(:sha256, xml) |> Base.encode16(case: :lower)

    metadata = %{
      kind: model.kind,
      key: model.key,
      pszri_number: if(model.kind == :act, do: model.key, else: nil),
      title: model.title,
      source_ref: model.source_ref,
      source_refs: Map.get(model, :source_refs, [model.source_ref]),
      approval_date: model.approval_date,
      publication_date: model.publication_date,
      monte_carlo_profile_id: model.profile_id,
      profile_params: model.profile_params,
      sender_role_id: model.sender_role_id,
      recipient_role_ids: model.recipient_role_ids,
      signatory_role_id: model.signatory_role_id,
      required_min_class: model.required_min_class,
      copy_or_review_role_ids: model.copy_or_review_role_ids,
      escalation_role_id: model.escalation_role_id,
      acts: Map.get(model, :acts, [model.key]),
      lanes: model.roles,
      lane_count: length(model.roles),
      nodes: Enum.map(model.nodes, & &1.id),
      node_count: length(model.nodes),
      flows:
        Enum.map(model.flows, fn f ->
          %{id: f.id, source: f.source, target: f.target, name: f.name, condition: f.condition}
        end),
      flow_count: length(model.flows),
      branches: ["SIGNATURE_ALLOWED", "INSUFFICIENT_TABEL_RANK"],
      bpmn_namespace: @bpmn_ns,
      metadata_namespace: @fd_ns,
      bytes: byte_size(xml),
      sha256: sha
    }

    %{xml: xml, sha256: sha, metadata: metadata}
  end

  defp render_xml(model) do
    key = model.key
    params = model.profile_params

    head = [
      ~s(<?xml version="1.0" encoding="UTF-8"?>\n),
      ~s(<definitions xmlns="#{@bpmn_ns}" xmlns:xsi="#{@xsi_ns}" xmlns:fd="#{@fd_ns}" ),
      ~s(id="Definitions_#{key}" targetNamespace="urn:frontierdoc:bpms:historical:#{key}" ),
      ~s(exporter="#{@exporter}" exporterVersion="#{@exporter_version}">\n),
      ~s(  <process id="Process_#{key}" name="#{attr(model.title)}" isExecutable="false">\n),
      "    <documentation>#{text(process_doc_line(model))}</documentation>\n",
      process_extension(model, params),
      render_lanes(model),
      render_nodes(model, params),
      render_flows(model),
      "  </process>\n",
      "</definitions>\n"
    ]

    IO.iodata_to_binary(head)
  end

  defp process_doc_line(model) do
    base =
      "kind=#{model.kind}; key=#{model.key}; source_ref=#{model.source_ref}; " <>
        "approval_date=#{model.approval_date || "n/a"}; " <>
        "publication_date=#{model.publication_date || "n/a"}; " <>
        "monte_carlo_profile_id=#{model.profile_id}; " <>
        "required_min_class=#{model.required_min_class}; " <>
        "signatory_role_id=#{model.signatory_role_id}; " <>
        "escalation_role_id=#{model.escalation_role_id}; " <>
        "lanes=#{length(model.roles)}; nodes=#{length(model.nodes)}; flows=#{length(model.flows)}"

    case Map.get(model, :source_refs) do
      refs when is_list(refs) and refs != [] ->
        base <> "; acts_source_refs=" <> Enum.join(refs, "|")

      _ ->
        base
    end
  end

  defp process_extension(model, params) do
    [
      "    <extensionElements>\n",
      "      <fd:processMeta kind=\"#{attr(to_string(model.kind))}\" key=\"#{attr(to_string(model.key))}\" ",
      "source_ref=\"#{attr(model.source_ref)}\" ",
      "approval_date=\"#{attr(model.approval_date || "n/a")}\" ",
      "publication_date=\"#{attr(model.publication_date || "n/a")}\" ",
      "monte_carlo_profile_id=\"#{attr(model.profile_id)}\" ",
      "required_min_class=\"#{attr(to_string(model.required_min_class))}\" ",
      "signatory_role_id=\"#{attr(model.signatory_role_id)}\" ",
      "signatory_class_num=\"#{attr(to_string(class_of(model.signatory_role_id)))}\" ",
      "escalation_role_id=\"#{attr(model.escalation_role_id)}\" ",
      profile_attrs(params),
      "/>\n",
      acts_refs(model),
      "    </extensionElements>\n"
    ]
  end

  defp acts_refs(model) do
    case Map.get(model, :source_refs) do
      refs when is_list(refs) and refs != [] ->
        Enum.map(refs, fn ref ->
          "      <fd:actRef source_ref=\"#{attr(ref)}\"/>\n"
        end)

      _ ->
        []
    end
  end

  defp profile_attrs(params) do
    [
      "p50_days=\"#{attr(fmt(params.p50_days))}\" ",
      "p90_days=\"#{attr(fmt(params.p90_days))}\" ",
      "p95_days=\"#{attr(fmt(params.p95_days))}\" ",
      "mean_days=\"#{attr(fmt(params.mean_days))}\" ",
      "std_days=\"#{attr(fmt(params.std_days))}\" ",
      "lognormal_mu=\"#{attr(fmt(params.lognormal_mu))}\" ",
      "lognormal_sigma=\"#{attr(fmt(params.lognormal_sigma))}\" ",
      "pert_optimistic_days=\"#{attr(fmt(params.pert_optimistic_days))}\" ",
      "pert_most_likely_days=\"#{attr(fmt(params.pert_most_likely_days))}\" ",
      "pert_pessimistic_days=\"#{attr(fmt(params.pert_pessimistic_days))}\" ",
      "profile_sample_size_n=\"#{attr(fmt(params.sample_size_n))}\""
    ]
  end

  defp render_lanes(model) do
    [
      "    <laneSet id=\"LaneSet_#{model.key}\">\n",
      Enum.map(model.roles, fn role_id ->
        refs =
          model.nodes
          |> Enum.filter(&(&1.role_id == role_id))
          |> Enum.map(&"      <flowNodeRef>#{&1.id}</flowNodeRef>\n")

        [
          "      <lane id=\"Lane_#{role_id}\" name=\"#{attr(label(role_id))}\">\n",
          "        <documentation>rank_catalog role_id=#{role_id}; class_num=#{class_of(role_id)}; " <>
            "is_human=#{human?(role_id)}; can_sign_legal=#{can_sign_legal?(role_id)}</documentation>\n",
          refs,
          "      </lane>\n"
        ]
      end),
      "    </laneSet>\n"
    ]
  end

  defp render_nodes(model, params) do
    Enum.map(model.nodes, fn nd ->
      extra =
        case nd.kind do
          "exclusiveGateway" ->
            default_flow =
              Enum.find(model.flows, &(&1.name == "INSUFFICIENT_TABEL_RANK"))

            ~s( default="#{default_flow.id}")

          _ ->
            ""
        end

      [
        ~s(    <#{nd.kind} id="#{nd.id}" name="#{attr(nd.name)}") <> extra <> ">\n",
        "      <documentation>#{text(node_doc_line(model, nd))}</documentation>\n",
        "      <extensionElements>\n",
        "        <fd:nodeMeta pszri_key=\"#{attr(to_string(model.key))}\" ",
        "source_ref=\"#{attr(model.source_ref)}\" ",
        "approval_date=\"#{attr(model.approval_date || "n/a")}\" ",
        "publication_date=\"#{attr(model.publication_date || "n/a")}\" ",
        "monte_carlo_profile_id=\"#{attr(model.profile_id)}\" ",
        "node_kind=\"#{attr(nd.node_kind)}\" ",
        "role_id=\"#{attr(nd.role_id)}\" ",
        "role_label_ru=\"#{attr(label(nd.role_id))}\" ",
        "role_class_num=\"#{attr(to_string(class_of(nd.role_id)))}\" ",
        "required_min_class=\"#{attr(to_string(model.required_min_class))}\" ",
        "basis_kind=\"#{attr(nd.basis_kind)}\" ",
        "verified_in_text=\"#{attr(nd.verified_in_text)}\" ",
        profile_attrs(params),
        "/>\n",
        "      </extensionElements>\n",
        "    </#{nd.kind}>\n"
      ]
    end)
  end

  defp node_doc_line(model, nd) do
    "source_ref=#{model.source_ref}; approval_date=#{model.approval_date || "n/a"}; " <>
      "publication_date=#{model.publication_date || "n/a"}; " <>
      "monte_carlo_profile_id=#{model.profile_id}; node_kind=#{nd.node_kind}; " <>
      "role_id=#{nd.role_id}; role_class_num=#{class_of(nd.role_id)}; " <>
      "required_min_class=#{model.required_min_class}"
  end

  defp render_flows(model) do
    Enum.map(model.flows, fn f ->
      condition =
        case f.condition do
          nil ->
            []

          expr ->
            [
              "      <conditionExpression xsi:type=\"tFormalExpression\">",
              text(expr),
              "</conditionExpression>\n"
            ]
        end

      [
        "    <sequenceFlow id=\"#{f.id}\" name=\"#{attr(f.name)}\" sourceRef=\"#{f.source}\" targetRef=\"#{f.target}\">\n",
        "      <documentation>source_ref=#{text(model.source_ref)}; monte_carlo_profile_id=#{text(model.profile_id)}</documentation>\n",
        "      <extensionElements>\n",
        "        <fd:flowMeta source_ref=\"#{attr(model.source_ref)}\" monte_carlo_profile_id=\"#{attr(model.profile_id)}\" ",
        "branch=\"#{attr(f.name)}\" condition=\"#{attr(f.condition || "none")}\"/>\n",
        "      </extensionElements>\n",
        condition,
        "    </sequenceFlow>\n"
      ]
    end)
  end

  # ─── Вспомогательное ────────────────────────────────────────────────────────

  defp node(id, kind, name, role_id, node_kind, basis) do
    %{
      id: id,
      kind: kind,
      name: name,
      role_id: role_id,
      node_kind: node_kind,
      basis_kind: (basis && basis["basis_kind"]) || "n/a",
      verified_in_text: fmt_boolean((basis && basis["verified_in_text"]) || nil)
    }
  end

  defp basis_for(list, role_id) when is_list(list) do
    Enum.find(list, &(&1["role_id"] == role_id))
  end

  defp basis_for(_list, _role_id), do: nil

  defp basis_for_single(map) when is_map(map), do: map
  defp basis_for_single(_), do: nil

  defp task_kind(role_id), do: if(human?(role_id), do: "userTask", else: "serviceTask")

  defp label(role_id) do
    case Map.fetch(@ranks, role_id) do
      {:ok, role} -> role["label_ru"] || role_id
      :error -> role_id
    end
  end

  defp class_of(role_id) do
    case Map.fetch(@ranks, role_id) do
      {:ok, role} -> role["class_num"]
      :error -> nil
    end
  end

  defp human?(role_id) do
    case Map.fetch(@ranks, role_id) do
      {:ok, role} -> role["is_human"] == true
      :error -> false
    end
  end

  defp can_sign_legal?(role_id) do
    case Map.fetch(@ranks, role_id) do
      {:ok, role} -> role["can_sign_legal"] == true
      :error -> false
    end
  end

  # Эскалация: ближайший вышестоящий чин (меньший class_num) из каталога.
  # Если подписант уже I класса — эскалация адресуется ему же (верх иерархии).
  defp escalation_role(signatory) do
    signatory_class = class_of(signatory)

    candidates =
      @ranks
      |> Map.values()
      |> Enum.filter(
        &(&1["is_human"] == true and is_integer(&1["class_num"]) and
            &1["class_num"] < signatory_class)
      )

    case candidates do
      [] ->
        signatory

      list ->
        list
        |> Enum.sort_by(&{&1["class_num"], &1["role_id"]})
        |> List.last()
        |> Map.get("role_id")
    end
  end

  defp roles_of(doc) do
    [doc["sender_role_id"], doc["signatory_role_id"]] ++
      (doc["recipient_role_ids"] || []) ++ (doc["copy_or_review_role_ids"] || [])
  end

  defp check_roles(doc), do: check_roles_list(roles_of(doc))

  defp check_roles_list(role_ids) do
    case Enum.find(role_ids, &(not Map.has_key?(@ranks, &1))) do
      nil -> :ok
      unknown -> {:error, {:unknown_role, unknown}}
    end
  end

  defp fetch_profile_params(profile_id) do
    case Map.fetch(@profiles, profile_id) do
      {:ok, p} ->
        empirical = p["empirical_days"] || %{}
        lognormal = p["lognormal"] || %{}
        pert = p["pert_historical_paper"] || %{}

        {:ok,
         %{
           profile_id: profile_id,
           title_ru: p["title_ru"],
           sample_size_n: p["sample_size_n"],
           p50_days: empirical["p50"],
           p90_days: empirical["p90"],
           p95_days: empirical["p95"],
           mean_days: empirical["mean"],
           std_days: empirical["std"],
           lognormal_mu: lognormal["mu"],
           lognormal_sigma: lognormal["sigma"],
           pert_optimistic_days: pert["optimistic_days"],
           pert_most_likely_days: pert["most_likely_days"],
           pert_pessimistic_days: pert["pessimistic_days"]
         }}

      :error ->
        {:error, {:unknown_profile, profile_id}}
    end
  end

  defp fmt(nil), do: "n/a"
  defp fmt(value) when is_binary(value), do: value
  defp fmt(value) when is_integer(value), do: Integer.to_string(value)
  defp fmt(value) when is_float(value), do: Float.to_string(value)
  defp fmt(value), do: to_string(value)

  # Детерминированный JSON: ключи объектов сортируются по строковому
  # представлению (см. catalog_json/0).
  defp encode_sorted(map) when is_map(map) do
    pairs =
      map
      |> Map.to_list()
      |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
      |> Enum.map(fn {key, value} ->
        [Jason.encode!(to_string(key)), ":", encode_sorted(value)]
      end)
      |> Enum.intersperse(",")

    ["{", pairs, "}"]
  end

  defp encode_sorted(list) when is_list(list) do
    ["[", list |> Enum.map(&encode_sorted/1) |> Enum.intersperse(","), "]"]
  end

  defp encode_sorted(value) when is_binary(value), do: Jason.encode!(value)
  defp encode_sorted(value) when is_integer(value), do: Integer.to_string(value)
  defp encode_sorted(value) when is_float(value), do: Float.to_string(value)
  defp encode_sorted(true), do: "true"
  defp encode_sorted(false), do: "false"
  defp encode_sorted(nil), do: "null"
  defp encode_sorted(value) when is_atom(value), do: Jason.encode!(to_string(value))

  defp fmt_boolean(nil), do: "n/a"
  defp fmt_boolean(true), do: "true"
  defp fmt_boolean(false), do: "false"
  defp fmt_boolean(other), do: to_string(other)

  defp attr(value), do: value |> to_string() |> escape(true)
  defp text(value), do: value |> to_string() |> escape(false)

  defp escape(string, quotes?) do
    string
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> then(fn s -> if quotes?, do: s |> String.replace("\"", "&quot;") |> String.replace("'", "&apos;"), else: s end)
  end
end
