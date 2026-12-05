defmodule FrontierDoc.AuditChain.HashFormatTest do
  @moduledoc """
  Golden vectors и инварианты канонического формата хеша (v66.3.1, отчёт №709).

  Формат 2 обязан быть **детерминированным по данным**: одинаковый набор полей
  даёт одинаковые байты на любой VM, при любом порядке вставки в map и при
  любом порядке атомов. Любое изменение кодировки ломает эти тесты — формат не
  может «тихо поехать», потому что от него зависит переносимость всей цепи.
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.AuditChain.HashFormat

  @genesis String.duplicate("0", 64)

  # Golden vectors: зафиксированы, чтобы изменение кодировки было замечено.
  # Пересчитывать их вручную нельзя — только вместе с версией формата.
  @gv1 "2814a2b1054c21020076c29741ce775944d352a7481061e9071a78341955cb83"
  @gv2 "111dee8793a79ab620b2d9646f9bbfc4b2da9e3710ab1fedd997e7d1b7b81fbd"
  @gv3 "e6e94ee51d604866cf00ae5537d94730922a0f44a4ea3962e58e1bc2731a0cf8"

  @details %{
    fingerprint: "16:DIR-1|353:Указ|70|6",
    signature: "18ff",
    targets: ["PROV-GALLIA"],
    parent_doc_id: nil
  }

  describe "формат 2: golden vectors" do
    test "боевая форма записи seq=1 (плоская details из 4 ключей)" do
      assert HashFormat.hash(1, @genesis, "DISPATCH_BROADCASTED", "DIR-1", "Секретарь", @details) ==
               @gv1
    end

    test "пустая details" do
      assert HashFormat.hash(2, "aa", "X", "D", "A", %{}) == @gv2
    end

    test "все поддерживаемые типы: integer, float, bool, list, вложенная map" do
      details = %{n: -7, f: 1.5, t: true, l: [1, "s", nil], m: %{"b" => 2, "a" => 1}}

      assert HashFormat.hash(3, "bb", "Y", "D", "A", details) == @gv3
    end

    test "payload начинается с домена и версии формата" do
      assert "FDAC\x02" <> _ = HashFormat.payload(1, @genesis, "E", "D", "A", %{})
    end
  end

  describe "формат 2: независимость от порядка" do
    test "порядок вставки ключей в map не влияет на хеш" do
      pairs = [signature: "18ff", targets: ["PROV-GALLIA"], parent_doc_id: nil, fingerprint: "16:x"]

      forward = HashFormat.hash(1, @genesis, "E", "D", "A", Map.new(pairs))
      backward = HashFormat.hash(1, @genesis, "E", "D", "A", Map.new(Enum.reverse(pairs)))
      # Map.new/1 ещё и схлопывает дубли, поэтому сверяем и сам размер
      assert map_size(Map.new(pairs)) == 4
      assert forward == backward
    end

    test "вложенная map тоже канонизируется по байтам ключей" do
      a = HashFormat.hash(1, @genesis, "E", "D", "A", %{inner: Map.new([{"z", 1}, {"a", 2}])})
      b = HashFormat.hash(1, @genesis, "E", "D", "A", %{inner: Map.new([{"a", 2}, {"z", 1}])})
      assert a == b
    end
  end

  describe "формат 2: типы не склеиваются" do
    test "разные типы с одинаковым содержимым дают разные байты" do
      variants = [
        nil,
        1,
        "1",
        :"1",
        [1],
        {1},
        %{1 => nil},
        true
      ]

      payloads = Enum.map(variants, &HashFormat.payload(&1, nil, nil, nil, nil, nil))
      assert length(Enum.uniq(payloads)) == length(variants)
    end

    test "короткая и вложенная структуры не дают одинаковый payload" do
      refute HashFormat.payload(["ab", "c"], nil, nil, nil, nil, nil) ==
               HashFormat.payload(["a", "bc"], nil, nil, nil, nil, nil)
    end

    test "неподдерживаемый тип — явная ошибка, а не тихий хеш" do
      assert_raise ArgumentError, ~r/не входит в каноническую кодировку/, fn ->
        HashFormat.hash(1, @genesis, "E", "D", "A", %{pid: self()})
      end
    end
  end

  describe "проверка формата 1 (перебор порядков ключей)" do
    test "находит порядок, которым запись была создана" do
      order = [:signature, :targets, :parent_doc_id, :fingerprint]
      stored = HashFormat.legacy_hash_with_order(1, @genesis, "E", "D", "A", @details, order)

      assert {:ok, ^order} =
               HashFormat.legacy_keyorder_match(1, @genesis, "E", "D", "A", @details, stored)
    end

    test "подмена значения details не объясняется ни одним порядком" do
      stored = HashFormat.legacy_hash(1, @genesis, "E", "D", "A", @details)
      tampered = %{@details | signature: "18fe"}

      assert HashFormat.legacy_keyorder_match(1, @genesis, "E", "D", "A", tampered, stored) == :no
    end

    test "подмена prev_hash не объясняется ни одним порядком" do
      stored = HashFormat.legacy_hash(1, @genesis, "E", "D", "A", @details)

      assert HashFormat.legacy_keyorder_match(1, "cc", "E", "D", "A", @details, stored) == :no
    end

    test "вложенная map — :unsupported, а не «наверное, цело»" do
      nested = %{inner: %{a: 1}}
      stored = HashFormat.legacy_hash(1, @genesis, "E", "D", "A", nested)

      assert HashFormat.legacy_keyorder_match(1, @genesis, "E", "D", "A", nested, stored) ==
               :unsupported
    end

    test "больше 7 ключей — :unsupported (перебор не выполняется)" do
      wide = Map.new(1..8, fn i -> {:"k#{i}", i} end)
      stored = HashFormat.legacy_hash(1, @genesis, "E", "D", "A", wide)

      assert HashFormat.legacy_keyorder_match(1, @genesis, "E", "D", "A", wide, stored) ==
               :unsupported
    end

    test "details не map — :no" do
      assert HashFormat.legacy_keyorder_match(1, @genesis, "E", "D", "A", [1, 2], "00") == :no
    end
  end
end
