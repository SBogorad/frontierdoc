defmodule FrontierDoc.AtomParityTest do
  @moduledoc """
  Паритет атомов Gleam <-> Elixir.

  Gleam кодирует конструкторы типов в Erlang-атомы по схеме snake_case, и эта
  схема меняется между версиями компилятора: в Gleam 1.19.2 `RomeHQ` стал
  `rome_h_q` вместо `rome_hq` (акронимы разбиваются по заглавным буквам).
  Компилятор об этом не предупреждает — Elixir получает `CaseClauseError`
  только в рантайме.

  Этот тест прогоняет все конструкторы, которые Elixir передаёт в ядро Gleam,
  и падает, если кодирование изменилось.
  """

  use ExUnit.Case, async: true

  @org :frontier_rules@domain@organization

  # Подразделения (OrgUnit) — именно здесь случился RomeHQ -> rome_h_q.
  @units [
    {:rome_h_q, "ROME-HQ"},
    {:rome_dispatch, "ROME-DISPATCH"},
    {:prov_gallia, "PROV-GALLIA"},
    {:prov_hispania, "PROV-HISPANIA"},
    {:prov_syria, "PROV-SYRIA"},
    {:prov_aegyptus, "PROV-AEGYPTUS"}
  ]

  # Роли подписантов (OfficialRole).
  @roles [
    {:consul_imperator, 999_999_999},
    {:praefectus_vehiculorum, 1_000_000},
    {:praefectus_aegypti, 500_000},
    {:proconsul, 300_000},
    {:legatus_pro_praetore, 250_000}
  ]

  describe "unit_code/1 — кодирование OrgUnit" do
    test "все подразделения возвращают ожидаемый код без CaseClauseError" do
      for {atom, expected} <- @units do
        assert apply(@org, :unit_code, [atom]) == expected,
               "unit_code(#{inspect(atom)}) вернул не #{expected} — " <>
                 "изменилась схема кодирования конструкторов Gleam"
      end
    end
  end

  describe "role_limit_sesterces/1 — кодирование OfficialRole" do
    test "все роли возвращают лимит" do
      for {atom, expected} <- @roles do
        assert apply(@org, :role_limit_sesterces, [atom]) == expected,
               "role_limit_sesterces(#{inspect(atom)}) изменился"
      end
    end
  end

  describe "actor_kind_code/1 — кодирование ActorKind" do
    test "человек и цифровой сотрудник" do
      assert apply(@org, :actor_kind_code, [:human_official]) == "human"

      assert apply(@org, :actor_kind_code, [{:digital_employee, :consul_imperator, 500_000}]) ==
               "ai_agent"
    end
  end

  describe "полный путь через шлюз" do
    test "precheck_draft проходит без CaseClauseError на всех подразделениях" do
      doc = %{
        doc_id: "PARITY-DOC-01",
        title: "Приказ о выделении нитки графика для проверки кодирования атомов",
        amount_sesterces: 100_000,
        payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 75, headway_min: 5}
      }

      for {home_unit, _code} <- @units do
        mandate = %{
          mandate_id: "DIPLOMA-PARITY-001",
          signer_name: "Гай Юлий Цезарь",
          role: :consul_imperator,
          home_unit: home_unit,
          actor_kind: :human,
          evectio_valid: true
        }

        assert {:ok, _receipt} = FrontierDoc.Pipeline.FrontierGate.precheck_draft(mandate, doc),
               "precheck_draft упал для home_unit=#{inspect(home_unit)}"
      end
    end
  end
end
