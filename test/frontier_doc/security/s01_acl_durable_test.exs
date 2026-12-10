defmodule FrontierDoc.Security.S01AclDurableTest do
  @moduledoc """
  S-01 search/lookup must be ACL-filtered over real stored documents, not
  hardcoded empty lists. Ensures 404 (never 403) for out-of-mandate actors.
  """

  use ExUnit.Case, async: true

  alias FrontierDoc.S01Registry.Domain.DocumentRegistry, as: S01

  @docs [
    %{"doc_id" => "doc-visible", "title" => "Общий устав", "status" => "signed"},
    %{"doc_id" => "doc-archived", "title" => "Архив", "status" => "archived"}
  ]

  test "get_by_id: без мандата — 404 даже для существующего документа" do
    assert {:error, 404, "DOCUMENT_NOT_FOUND"} =
             S01.get_by_id("doc-visible", "outsider", has_mandate: false, documents: @docs)

    assert {:ok, 200, %{"content_visible" => true}} =
             S01.get_by_id("doc-visible", "editor", has_mandate: true, documents: @docs)

    assert {:ok, 200, view} =
             S01.get_by_id("doc-archived", "archivist", has_mandate: false, documents: @docs)

    assert view["content_visible"] == false
    assert view["content_redacted_reason"] == "MANDATE_REQUIRED"
  end

  test "search: мандат открывает документы, архив скрыт по умолчанию" do
    assert {:ok, 200, []} = S01.search("doc", "outsider", has_mandate: false, documents: @docs)

    assert {:ok, 200, items} = S01.search("doc", "editor", has_mandate: true, documents: @docs)
    assert Enum.map(items, & &1["doc_id"]) == ["doc-visible"]

    assert {:ok, 200, all} =
             S01.search("doc", "editor", has_mandate: true, include_archived: true, documents: @docs)

    assert length(all) == 2
  end
end
