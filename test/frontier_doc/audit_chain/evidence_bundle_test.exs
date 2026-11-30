defmodule FrontierDoc.AuditChain.EvidenceBundleTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.AuditChain.EvidenceBundle

  defp entries do
    [
      %{seq: 1, event: "DISPATCH_BROADCASTED", prev_hash: String.duplicate("0", 64), entry_hash: "a"},
      %{seq: 2, event: "DISPATCH_APPROVED", prev_hash: "a", entry_hash: "b"}
    ]
  end

  defp unpack(bytes) do
    {:ok, files} = :zip.unzip(bytes, [:memory])
    Map.new(files, fn {name, body} -> {List.to_string(name), body} end)
  end

  test "пакет содержит 5 обязательных файлов и честный паспорт" do
    doc = %{uuid: "DIPLOMA-709", divergence_flag: false}
    {:ok, bytes} = EvidenceBundle.build(doc, %{status: :ok}, %{key_status: "active"}, entries())
    files = unpack(bytes)

    assert Map.keys(files) |> Enum.sort() ==
             [
               "document.json",
               "mandate.json",
               "manifest.json",
               "wal_segment.json",
               "bundle.sha256"
             ]
             |> Enum.sort()

    manifest = Jason.decode!(files["manifest.json"])
    assert manifest["schema"] == "frontierdoc.evidence_bundle_v1"
    assert manifest["chain_status"] == "ok"
    assert manifest["honest"] == true
    assert manifest["document_id"] == "DIPLOMA-709"
  end

  test "degraded_legacy НЕ подменяется на ok" do
    doc = %{doc_id: "DIPLOMA-709"}
    {:ok, bytes} = EvidenceBundle.build(doc, %{status: :degraded_legacy}, %{}, entries())
    manifest = Jason.decode!(unpack(bytes)["manifest.json"])

    assert manifest["chain_status"] == "degraded_legacy"
    assert manifest["note"] == "LEGACY_UNVERIFIABLE"
    refute manifest["chain_status"] == "ok"
  end

  test "флаг расхождения импорта явно отражается в паспорте" do
    {:ok, clean} = EvidenceBundle.build(%{divergence_flag: false}, %{status: :ok}, %{}, entries())
    {:ok, marked} = EvidenceBundle.build(%{divergence_flag: true}, %{status: :degraded_legacy}, %{}, entries())

    assert Jason.decode!(unpack(clean)["manifest.json"])["divergence_flag"] == false
    marked_manifest = Jason.decode!(unpack(marked)["manifest.json"])
    assert marked_manifest["divergence_flag"] == true
    assert marked_manifest["chain_status"] == "degraded_legacy"
  end

  test "подмена пакета детектируется через bundle.sha256" do
    {:ok, bytes} = EvidenceBundle.build(%{uuid: "D-1"}, %{status: :ok}, %{}, entries())
    files = unpack(bytes)
    declared = String.trim(files["bundle.sha256"])

    actual =
      files
      |> Map.drop(["bundle.sha256"])
      |> Jason.encode!()
      |> then(&:crypto.hash(:sha256, &1))
      |> Base.encode16(case: :lower)

    assert actual == declared

    # Подменяем содержимое manifest.json, сохраняя валидный ZIP.
    tampered_files =
      files
      |> Map.put("manifest.json", Jason.encode!(%{chain_status: "ok", honest: false}))

    tampered_hash =
      tampered_files
      |> Map.drop(["bundle.sha256"])
      |> Jason.encode!()
      |> then(&:crypto.hash(:sha256, &1))
      |> Base.encode16(case: :lower)

    refute tampered_hash == declared,
           "подмена паспорта не должна сохранять контрольный хеш"
  end

  test "linkage проверяет сцепку, а не пересчёт хеша" do
    {:ok, bytes} = EvidenceBundle.build(%{doc_id: "D-1"}, %{status: :ok}, %{}, entries())
    segment = Jason.decode!(unpack(bytes)["wal_segment.json"])

    assert segment["linkage"]["linked_pairs"] == 1
    assert segment["linkage"]["broken_pairs"] == 0
    assert segment["linkage"]["method"] == "linkage_not_recompute"
  end

  test "разорванная сцепка честно показывается как broken" do
    broken = [hd(entries()), %{seq: 2, event: "X", prev_hash: "wrong", entry_hash: "b"}]
    {:ok, bytes} = EvidenceBundle.build(%{doc_id: "D-1"}, %{status: :ok}, %{}, broken)
    segment = Jason.decode!(unpack(bytes)["wal_segment.json"])
    assert segment["linkage"]["broken_pairs"] == 1
  end
end
