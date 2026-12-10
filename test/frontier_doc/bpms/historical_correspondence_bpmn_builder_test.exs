defmodule FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilderTest do
  @moduledoc """
  v66.5.0 (ТЗ №813, Контур 1): тесты детерминированного генератора BPMN 2.0 XML
  на всех 28 указах реестра correspondence_by_rank_v64_3.json и 7 профилях
  Монте-Карло.

  Проверяются: валидность XML (разбор xmerl, корень definitions, namespace
  BPMN 2.0), детерминизм (побайтовое совпадение повторной сборки), laneSet
  (дорожки строго из rank_catalog, каждый узел ровно в одной дорожке), шлюз
  required_min_class (SIGNATURE_ALLOWED / INSUFFICIENT_TABEL_RANK), связность
  sequenceFlow и полнота source_ref (0 потерь атрибутов).
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder, as: Builder

  @bpmn_ns "http://www.omg.org/spec/BPMN/20100524/MODEL"
  @node_kinds ~w(startEvent endEvent userTask serviceTask exclusiveGateway parallelGateway)

  defp parse!(xml) do
    {element, _rest} = :xmerl_scan.string(:binary.bin_to_list(xml))
    element
  end

  defp node_block(xml, node_id) do
    re =
      ~r/<(#{Enum.join(@node_kinds, "|")}) id="#{Regex.escape(node_id)}"(.*?)<\/\1>/s

    case Regex.run(re, xml) do
      [_, kind, body] -> {kind, body}
      nil -> nil
    end
  end

  defp count(xml, needle), do: length(String.split(xml, needle)) - 1

  describe "все 28 указов" do
    test "реестр содержит ровно 28 указов и 11 ролей" do
      assert length(Builder.pszri_numbers()) == 28
      assert length(Builder.rank_catalog()) == 11
      assert Builder.pszri_numbers() |> Enum.uniq() |> length() == 28
    end

    test "валидный XML: разбор xmerl, корень definitions, namespace BPMN 2.0" do
      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        element = parse!(built.xml)
        assert elem(element, 0) == :xmlElement
        assert elem(element, 1) == :definitions
        # xmerl отдаёт namespace атомом — сравниваем через to_string/1.
        assert to_string(elem(elem(element, 4), 1)) == @bpmn_ns
        assert String.starts_with?(built.xml, ~s(<?xml version="1.0" encoding="UTF-8"?>))
        assert byte_size(built.xml) == built.metadata.bytes
      end
    end

    test "детерминизм: повторная сборка побайтово идентична, SHA-256 совпадает" do
      for n <- Builder.pszri_numbers() do
        {:ok, first} = Builder.build(n)
        {:ok, second} = Builder.build(n)
        assert first.xml == second.xml
        assert first.sha256 == second.sha256

        expected = :crypto.hash(:sha256, first.xml) |> Base.encode16(case: :lower)
        assert first.sha256 == expected
      end
    end

    test "laneSet: дорожки строго из rank_catalog, каждый узел ровно в одной дорожке" do
      catalog_ids = Builder.rank_catalog() |> Enum.map(& &1["role_id"]) |> MapSet.new()

      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        meta = built.metadata

        assert count(built.xml, "<laneSet ") == 1
        assert count(built.xml, "<lane ") == meta.lane_count
        assert MapSet.subset?(MapSet.new(meta.lanes), catalog_ids)

        refs = Regex.scan(~r/<flowNodeRef>([^<]+)<\/flowNodeRef>/, built.xml, capture: :all_but_first)
        ref_ids = Enum.map(refs, &hd/1)

        # Каждый узел процесса привязан ровно к одной дорожке.
        assert Enum.sort(ref_ids) == Enum.sort(meta.nodes)

        for lane <- meta.lanes do
          assert built.xml =~ ~s(<lane id="Lane_#{lane}")
        end
      end
    end

    test "source_ref, approval_date, publication_date и monte_carlo_profile_id в каждом узле (0 потерь)" do
      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        meta = built.metadata

        for node_id <- meta.nodes do
          assert {kind, body} = node_block(built.xml, node_id)
          assert kind in @node_kinds

          # extensionElements + documentation каждого узла.
          assert body =~ ~s(source_ref="#{meta.source_ref}")
          assert body =~ ~s(approval_date="#{meta.approval_date}")
          assert body =~ ~s(publication_date="#{meta.publication_date}")
          assert body =~ ~s(monte_carlo_profile_id="#{meta.monte_carlo_profile_id}")
          assert body =~ "source_ref=#{meta.source_ref}"
          assert body =~ "<fd:nodeMeta"
        end
      end
    end

    test "параметры распределения задержек профиля присутствуют в метаданных каждого узла" do
      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        meta = built.metadata
        params = meta.profile_params

        assert params.profile_id == meta.monte_carlo_profile_id
        assert is_integer(params.p50_days) and params.p50_days > 0
        assert is_integer(params.p90_days) and params.p90_days > 0
        assert is_number(params.lognormal_mu)
        assert is_number(params.lognormal_sigma)

        for node_id <- meta.nodes do
          {_kind, body} = node_block(built.xml, node_id)
          assert body =~ ~s(p50_days="#{params.p50_days}")
          assert body =~ ~s(p90_days="#{params.p90_days}")
          assert body =~ ~s(lognormal_mu="#{params.lognormal_mu}")
          assert body =~ ~s(lognormal_sigma="#{params.lognormal_sigma}")
        end
      end
    end

    test "шлюз required_min_class: exclusiveGateway с SIGNATURE_ALLOWED и default INSUFFICIENT_TABEL_RANK" do
      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        meta = built.metadata

        assert count(built.xml, "<exclusiveGateway ") == 1
        gateway_id = "Gateway_#{n}_signature"
        {kind, body} = node_block(built.xml, gateway_id)
        assert kind == "exclusiveGateway"
        assert body =~ "required_min_class=#{meta.required_min_class}"

        default_flow = Enum.find(meta.flows, &(&1.name == "INSUFFICIENT_TABEL_RANK"))
        allowed_flow = Enum.find(meta.flows, &(&1.name == "SIGNATURE_ALLOWED"))
        assert default_flow != nil and allowed_flow != nil
        assert default_flow.source == gateway_id
        assert allowed_flow.source == gateway_id
        assert allowed_flow.condition =~ "required_min_class=#{meta.required_min_class}"

        assert built.xml =~ ~s(default="#{default_flow.id}")
        assert built.xml =~ "<conditionExpression"
      end
    end

    test "топология: один startEvent, endEvent, связность потоков без изолированных узлов" do
      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        meta = built.metadata

        assert count(built.xml, "<startEvent ") == 1
        assert count(built.xml, "<endEvent ") >= 1
        assert count(built.xml, "<sequenceFlow ") == meta.flow_count

        start = "Start_#{n}"
        graph = Enum.group_by(meta.flows, & &1.source, & &1.target)
        reachable = reachable(graph, [start], MapSet.new())

        assert MapSet.equal?(reachable, MapSet.new(meta.nodes)),
               "недостижимые узлы указа #{n}: #{inspect(MapSet.difference(MapSet.new(meta.nodes), reachable))}"

        # Все потоки ссылаются на существующие узлы.
        for f <- meta.flows do
          assert f.source in meta.nodes
          assert f.target in meta.nodes
        end
      end
    end

    test "подписант проходит порог required_min_class; эскалация — вышестоящий чин" do
      catalog = Map.new(Builder.rank_catalog(), &{&1["role_id"], &1})

      for n <- Builder.pszri_numbers() do
        {:ok, built} = Builder.build(n)
        meta = built.metadata

        signatory_class = catalog[meta.signatory_role_id]["class_num"]
        assert signatory_class <= meta.required_min_class

        esc_class = catalog[meta.escalation_role_id]["class_num"]
        assert esc_class <= signatory_class
      end
    end

    test "неизвестный номер и нечисловой вход — честные ошибки" do
      assert {:error, :not_found} = Builder.build(999_999)
      assert {:error, :not_found} = Builder.build("999999")
      assert {:error, :invalid_number} = Builder.build("abc")
      assert {:error, :invalid_number} = Builder.build(nil)
      assert {:error, :invalid_profile} = Builder.build_profile(nil)
      assert {:error, :not_found} = Builder.build_profile("no_such_profile")
    end
  end

  describe "сводные процессы профилей Монте-Карло" do
    test "7 профилей: валидный XML, детерминизм, все source_ref актов сохранены" do
      assert length(Builder.profile_ids()) == 7

      for id <- Builder.profile_ids() do
        {:ok, built} = Builder.build_profile(id)
        {:ok, again} = Builder.build_profile(id)
        meta = built.metadata

        element = parse!(built.xml)
        assert elem(element, 1) == :definitions
        assert built.xml == again.xml
        assert meta.acts != []
        assert length(meta.source_refs) == length(meta.acts)

        for ref <- meta.source_refs do
          assert built.xml =~ ~s(source_ref="#{ref}")
        end

        assert count(built.xml, "<startEvent ") == 1
        assert count(built.xml, "<endEvent ") >= 1
        assert count(built.xml, "<exclusiveGateway ") == 1
      end
    end
  end

  describe "каталог" do
    test "28 актов и 7 профилей, SHA-256 актов совпадает с пересборкой" do
      catalog = Builder.catalog()

      assert catalog.schema == "frontierdoc_historical_bpmn_catalog_v1"
      assert catalog.count_acts == 28
      assert catalog.count_profiles == 7
      assert length(catalog.acts) == 28
      assert length(catalog.profiles) == 7
      assert catalog.bpmn_namespace == @bpmn_ns

      for act <- catalog.acts do
        {:ok, built} = Builder.build(act.pszri_number)
        assert act.sha256 == built.sha256
        assert act.bpmn_path == "pszri_#{act.pszri_number}.bpmn"
      end

      # 28 актов покрывают 7 профилей без потерь.
      total = catalog.profiles |> Enum.map(& &1.acts_count) |> Enum.sum()
      assert total == 28
    end
  end

  describe "детерминированный JSON каталога и офлайн-статика" do
    test "catalog_json: ключи отсортированы, JSON валиден и равен catalog/0" do
      json = Builder.catalog_json()

      # Верхний уровень и объекты актов начинаются с алфавитно первых ключей.
      assert String.starts_with?(json, ~s({"acts":[{"approval_date":))
      assert Jason.decode!(json) == Jason.decode!(Jason.encode!(Builder.catalog()))
      assert Builder.catalog_json() == json
    end

    test "офлайн-статика priv/historical_1885/bpmn/ побайтово равна генератору (36 файлов)" do
      dir = static_dir()
      catalog = Builder.catalog()

      for act <- catalog.acts do
        {:ok, built} = Builder.build(act.pszri_number)
        assert File.read!(Path.join(dir, act.bpmn_path)) == built.xml
      end

      for prof <- catalog.profiles do
        {:ok, built} = Builder.build_profile(prof.profile_id)
        assert File.read!(Path.join(dir, prof.bpmn_path)) == built.xml
      end

      assert File.read!(Path.join(dir, "historical_catalog.json")) == Builder.catalog_json() <> "\n"
      assert length(File.ls!(dir)) == 36
    end
  end

  describe "связка с BpmnActorEngine" do
    test "record_step принимает только узлы своего процесса" do
      {:ok, ids} = Builder.node_ids(3055)
      assert "Gateway_3055_signature" in ids

      assert :ok = Builder.record_step(3055, "Gateway_3055_signature", 42)
      assert {:error, :unknown_node} = Builder.record_step(3055, "Gateway_999_signature", 42)
      assert {:error, :not_found} = Builder.record_step(999_999, "Gateway_3055_signature", 42)
      assert {:error, :invalid_arguments} = Builder.record_step(3055, "Gateway_3055_signature", "42")
    end
  end

  defp static_dir do
    app = Application.app_dir(:frontier_doc, "priv/historical_1885/bpmn")
    if File.dir?(app), do: app, else: Path.join([File.cwd!(), "priv", "historical_1885", "bpmn"])
  end

  defp reachable(_graph, [], seen), do: seen

  defp reachable(graph, [node | rest], seen) do
    if MapSet.member?(seen, node) do
      reachable(graph, rest, seen)
    else
      targets = Map.get(graph, node, [])
      reachable(graph, targets ++ rest, MapSet.put(seen, node))
    end
  end
end
