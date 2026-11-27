defmodule FrontierDoc.EASD.SemanticTemplateEngine do
  @moduledoc """
  Движок структурированного авторства без ручного форматирования (`Zero-Formatting Structured Content Authoring`)
  и автоматической подстановки реквизитов и справочных данных ИИ-агентами из `SyntheticMasterRegistry`.
  Вызывает Фронтир #28 (`structured_authoring_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует смысловое AST-дерево документа и компилирует его в выходные представления без ручной вёрстки"
  def evaluate_structured_authoring(params \\ %{}) do
    doc_id = Map.get(params, :doc_id, Map.get(params, "doc_id", "DOC-2026-90100-SCA"))
    raw_style_tags = Map.get(params, :raw_style_tags_count, Map.get(params, "raw_style_tags_count", 0))

    manual_layout_tokens =
      Map.get(params, :manual_layout_tokens_count, Map.get(params, "manual_layout_tokens_count", 0))

    auto_populated =
      Map.get(params, :auto_populated_by_template, Map.get(params, "auto_populated_by_template", true)) != false

    manual_overrides = Map.get(params, :manual_header_overrides, Map.get(params, "manual_header_overrides", 0))
    agent_refs = Map.get(params, :agent_ref_blocks_count, Map.get(params, "agent_ref_blocks_count", 3))
    unverified_refs = Map.get(params, :unverified_agent_refs, Map.get(params, "unverified_agent_refs", 0))
    thesis_chars = Map.get(params, :thesis_chars, Map.get(params, "thesis_chars", 148))
    decision_blocks = Map.get(params, :decision_blocks_count, Map.get(params, "decision_blocks_count", 2))

    gate_res =
      FrontierGate.verify_structured_authoring_sca_gate(
        doc_id,
        raw_style_tags,
        manual_layout_tokens,
        auto_populated,
        manual_overrides,
        agent_refs,
        unverified_refs,
        thesis_chars,
        decision_blocks
      )

    %{
      doc_id: doc_id,
      zero_formatting_ast: %{
        raw_style_tags_count: raw_style_tags,
        manual_layout_tokens_count: manual_layout_tokens,
        pure_semantics_only: raw_style_tags == 0 and manual_layout_tokens == 0
      },
      auto_header_envelope: %{
        auto_populated_by_template: auto_populated,
        manual_header_overrides: manual_overrides,
        generated_targets: ["PDF/A-1a (ГОСТ)", "Web Card (Lustre)", "Mobile RMR Digest", "JSON AST API"]
      },
      agent_reference_grounding: %{
        agent_ref_blocks_count: agent_refs,
        unverified_agent_refs: unverified_refs,
        registry_node: "NODE-NORTH-90100 (Узел Северный-Синтез)"
      },
      frontier_28_status: gate_res
    }
  end
end
