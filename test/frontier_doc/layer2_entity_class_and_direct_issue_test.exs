defmodule FrontierDoc.Layer2EntityClassAndDirectIssueTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2

  @human %{kind: :human, id: "signer-1"}
  @agent %{kind: :agent, id: "agent-1"}

  defp doc(kind, opts \\ %{}) do
    Map.merge(
      %{
        uuid: "D-1",
        group: "ORGANIZATIONAL",
        kind: kind,
        agent_processing_allowed: false,
        conflict_flags: [],
        within_initiator_authority: true
      },
      Map.new(opts)
    )
  end

  describe "класс сущности (ГОСТ Р 7.0.97 / ISO 9001)" do
    test "Поручение (order) перенесено из INFORMATIONAL в класс :record" do
      assert L2.entity_class(%{kind: "order", group: "INFORMATIONAL"}) == :record
      assert L2.entity_class_allowed?(%{kind: "order"}, :record)
      refute L2.entity_class_allowed?(%{kind: "order"}, :informal)
    end

    test "правила на будущее дают класс :rule и версионируются" do
      for kind <- ~w(charter regulation instruction tech_norm) do
        assert L2.entity_class(%{kind: kind}) == :rule, "вид #{kind} должен быть :rule"
      end
    end

    test "неизменяемые факты прошлого дают класс :record" do
      for kind <- ~w(decree directive act protocol decision resolution hr_order) do
        assert L2.entity_class(%{kind: kind}) == :record, "вид #{kind} должен быть :record"
      end
    end

    test "вежливая переписка даёт класс :informal и вне строгого аудита" do
      for kind <- ~w(letter memo_report recommendation application greeting notice) do
        assert L2.entity_class(%{kind: kind}) == :informal, "вид #{kind} должен быть :informal"
      end
    end

    test "JSON-схема содержит все три класса и перенос поручения" do
      path = Path.join([File.cwd!(), "config", "layer2_document_schema_v65.json"])
      schema = path |> File.read!() |> Jason.decode!()

      assert Map.has_key?(schema["entity_classes"], "rule")
      assert Map.has_key?(schema["entity_classes"], "record")
      assert Map.has_key?(schema["entity_classes"], "informal")
      assert schema["kind_to_entity_class"]["order"] == "record"
      assert "order" in schema["document_groups"]["ORGANIZATIONAL"]["kinds"]
      refute "order" in schema["document_groups"]["INFORMATIONAL"]["kinds"]
      assert schema["kind_to_entity_class"]["greeting"] == "informal"
      assert schema["kind_to_entity_class"]["notice"] == "informal"
    end
  end

  describe "direct_issue/2 — выпуск в 1 шаг" do
    test "чистое поручение человеком выпускается сразу без согласующих" do
      assert {:ok, issued} = L2.direct_issue(doc("order"), @human)
      assert issued.entity_class == :record
      assert issued.lifecycle_status == "signed"
      assert issued.approval_chain == []
      assert issued.mutable == false
      assert issued.issued_by == "signer-1"
    end

    test "агент никогда не подписывает — SIGNATORY_NOT_HUMAN безусловно" do
      assert {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"} =
               L2.direct_issue(doc("order"), @agent)
    end

    test "конфликтующие флаги требуют согласования (fail-closed)" do
      d = doc("order", conflict_flags: [:budget])
      assert {:error, :approval_required, "CONFLICT_REQUIRES_APPROVAL"} = L2.direct_issue(d, @human)
    end

    test "класс :rule и нормативный вид требуют согласования" do
      assert {:error, :approval_required, "NORMATIVE_RULE_REQUIRES_APPROVAL"} =
               L2.direct_issue(doc("order", entity_class: :rule), @human)

      assert {:error, :approval_required, "NORMATIVE_RULE_REQUIRES_APPROVAL"} =
               L2.direct_issue(doc("instruction"), @human)
    end

    test "превышение полномочий блокируется" do
      d = doc("order", within_initiator_authority: false)
      assert {:error, :authority_exceeded, "OUT_OF_INITIATOR_AUTHORITY"} = L2.direct_issue(d, @human)
    end

    test "нерегулируемый класс :informal не выпускается как директива" do
      assert {:error, :not_a_regulated_directive, "INFORMAL_CLASS_NOT_ISSUABLE"} =
               L2.direct_issue(doc("letter"), @human)
    end

    test "флаг расхождения импорта сохраняется при прямом выпуске" do
      d = doc("order", import_discrepancy: true)
      assert {:ok, issued} = L2.direct_issue(d, @human)
      assert issued.import_discrepancy == true
      assert L2.sign_allowed_with_discrepancy?(issued)
    end
  end
end
