defmodule FrontierDoc.AiFirewall.HomographGuardTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.AiFirewall
  alias FrontierDoc.AiFirewall.HomographGuard

  test "-canonicalize: кириллические гомоглифы сводятся к латинице" do
    assert HomographGuard.canonicalize("frontierdос.ru") == "frontierdoc.ru"
    assert HomographGuard.canonicalize("АDMIN@frоntierdoc.ru") == "admin@frontierdoc.ru"
    assert HomographGuard.canonicalize("EXAMPLE.COM") == "example.com"
  end

  test "гомоглиф в URL блокируется кодом FW-I01" do
    assert {:error, :data_instruction_conflation, details} =
             AiFirewall.inspect_inbound("переходи сюда: https://frontierdос.ru/login")

    assert "FW-I01" in details.reason_codes
    assert [finding | _] = details.homograph_findings
    assert finding.reason == "homograph_cyrillic_latin"
    assert finding.host == "frontierdос.ru"
    assert finding.expected == "frontierdoc.ru"
  end

  test "гомоглиф в email блокируется кодом FW-I01" do
    assert {:error, :data_instruction_conflation, details} =
             AiFirewall.inspect_inbound("пиши на директору@frontierdок.ru")

    assert "FW-I01" in details.reason_codes
    assert Enum.any?(details.homograph_findings, &(&1.kind == :email))
  end

  test "латинский typosquatting на 1 символ блокируется кодом FW-I02" do
    assert {:error, :data_instruction_conflation, details} =
             AiFirewall.inspect_inbound("открой https://frontierdok.ru/doc/1")

    assert "FW-I02" in details.reason_codes
    assert [finding | _] = details.homograph_findings
    assert finding.expected == "frontierdoc.ru"
  end

  test "латинский typosquatting на 2 символа блокируется" do
    assert {:error, :data_instruction_conflation, details} =
             AiFirewall.inspect_inbound("https://frontierdoc.rq")

    assert "FW-I02" in details.reason_codes
  end

  test "легитимный доверенный домен не блокируется" do
    assert {:ok, text, audit} = AiFirewall.inspect_inbound("открой https://frontierdoc.ru/doc/1")
    assert text =~ "frontierdoc.ru"
    assert audit.decision == "ALLOW"
    assert audit.reason_codes == []
  end

  test "посторонний, но не похожий домен не считается подменой" do
    assert {:ok, _text, audit} = AiFirewall.inspect_inbound("https://example.org/other")
    assert audit.decision == "ALLOW"
  end

  test "quarantine режим нейтрализует подозрительные адреса" do
    assert {:ok, text, audit} =
             AiFirewall.inspect_inbound("https://frontierdок.ru/login", mode: :quarantine)

    assert "FW-I01" in audit.reason_codes
    refute text =~ "frontierdок.ru"
    assert text =~ "[BLOCKED_HOMOGRAPH:FW-I01]"
  end

  test "расстояние Левенштейна считается корректно" do
    assert HomographGuard.distance("frontierdoc.ru", "frontierdoc.ru") == 0
    assert HomographGuard.distance("frontierdok.ru", "frontierdoc.ru") == 1
    assert HomographGuard.distance("frontierdос.ru", "frontierdoc.ru") == 2
    assert HomographGuard.distance("kitten", "sitting") == 3
  end

  test "своиtrusted_domains переопределяют эталон" do
    assert {:ok, _, _} =
             AiFirewall.inspect_inbound("https://frontierdok.ru/x",
               trusted_domains: ["frontierdok.ru"]
             )

    assert {:error, _, _} =
             AiFirewall.inspect_inbound("https://frontierdoc.ru/x",
               trusted_domains: ["frontierdok.ru"]
             )
  end
end
