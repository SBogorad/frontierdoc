defmodule FrontierDoc.Security.InvariantsTest do
  @moduledoc """
  Контроль каталога инвариантов безопасности внутри `mix test` (ставка 2 плана
  развития контура): дублирует гейт `scripts/verify_security_invariants.py`,
  чтобы «инвариант ↔ негативный тест» нельзя было разорвать незаметно.
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.Security.Invariants

  @test_root Path.expand(Path.join([__DIR__, "..", ".."]))

  defp test_sources do
    @test_root
    |> Path.join("**/*.exs")
    |> Path.wildcard()
    |> Enum.map(fn path -> {path, File.read!(path)} end)
  end

  defp module_source(sources, module) do
    Enum.find_value(sources, fn {_path, src} ->
      if String.contains?(src, "defmodule #{module} do"), do: src
    end)
  end

  test "каталог: уникальные id и обязательные поля" do
    ids = Invariants.ids()
    assert length(ids) == length(Enum.uniq(ids))
    assert Invariants.schema() == "frontierdoc_security_invariants_v1"

    for inv <- Invariants.all() do
      assert is_binary(inv.id) and inv.id =~ ~r/^[A-Z][A-Z0-9]*-\d+$/
      assert is_binary(inv.title) and inv.title != ""
      assert is_binary(inv.statement) and inv.statement != ""
      assert is_binary(inv.enforcement) and inv.enforcement != ""
      assert is_binary(inv.fail_closed) and inv.fail_closed != ""
      assert inv.severity in ["high", "medium", "low"]
      assert is_list(inv.test_modules) and inv.test_modules != []
      assert is_list(inv.negative_markers) and inv.negative_markers != []
    end
  end

  test "каждый инвариант ссылается на существующие тестовые модули, маркеры присутствуют" do
    sources = test_sources()

    for inv <- Invariants.all() do
      texts =
        Enum.map(inv.test_modules, fn module ->
          src = module_source(sources, module)
          assert src, "модуль #{module} (инвариант #{inv.id}) не найден в test/"
          src
        end)

      for marker <- inv.negative_markers do
        assert Enum.any?(texts, &String.contains?(&1, marker)),
               "маркер #{inspect(marker)} инварианта #{inv.id} отсутствует в #{inspect(inv.test_modules)}"
      end
    end
  end

  test "обратная сверка: @invariants в тестах не сироты и совпадают с каталогом" do
    sources = test_sources()

    declared =
      for {_path, src} <- sources,
          attr <- Regex.scan(~r/@invariants\s*\[([^\]]*)\]/s, src, capture: :all_but_first),
          id <- Regex.scan(~r/"([A-Z][A-Z0-9]*-\d+)"/, hd(attr), capture: :all_but_first),
          do: hd(id)

    for id <- Enum.uniq(declared) do
      inv = Invariants.fetch(id)
      assert inv, "инвариант #{id} объявлен в тестах, но отсутствует в каталоге (сирота)"
    end

    # Каждый id каталога покрыт объявлением хотя бы в одном тестовом модуле —
    # кроме инвариантов, чьи тесты живут в чужих модулях без атрибута.
    declared_set = MapSet.new(declared)

    for inv <- Invariants.all() do
      if inv.id in ["AUTH-02"] do
        # AUTH-02 фиксируется в FrontierDoc.WebRouterTest без атрибута @invariants.
        assert :ok
      else
        assert MapSet.member?(declared_set, inv.id),
               "инвариант #{inv.id} не объявлен ни одним тестовым модулем через @invariants"
      end
    end
  end

  test "to_json валиден и содержит все инварианты" do
    json = Invariants.to_json()
    decoded = Jason.decode!(json)
    assert decoded["schema"] == "frontierdoc_security_invariants_v1"
    assert decoded["count"] == length(Invariants.all())
    assert length(decoded["invariants"]) == length(Invariants.all())
  end
end
