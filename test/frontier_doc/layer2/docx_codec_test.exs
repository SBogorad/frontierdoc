defmodule FrontierDoc.Layer2.DocxCodecTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Layer2.DocxCodec
  alias FrontierDoc.Layer2DocumentAndMandates

  @blocks [
    %{"text" => "Указ об отпуске"},
    %{"text" => "Действие: согласовать"},
    %{"text" => "Реквизиты: DIPLOMA-709"}
  ]

  test "export_docx собирает валидный OOXML ZIP с тремя обязательными частями" do
    assert {:ok, bytes} = DocxCodec.export_docx(@blocks)
    assert {:ok, files} = :zip.unzip(bytes, [:memory])

    names = Enum.map(files, fn {name, _} -> List.to_string(name) end)
    assert "[Content_Types].xml" in names
    assert "_rels/.rels" in names
    assert "word/document.xml" in names

    {_, xml} = List.keyfind(files, ~c"word/document.xml", 0)
    assert String.contains?(xml, "Указ об отпуске")
    assert String.contains?(xml, "<w:sectPr/>")
  end

  test "export -> edit -> import -> discrepancy flag (честная сверка, 3 выбора)" do
    assert {:ok, bytes} = DocxCodec.export_docx(@blocks)
    DocxCodec.set_current_blocks(@blocks)

    # Редактируем документ во внешнем редакторе: меняем один абзац.
    edited = [%{"text" => "Действие: отклонить"} | tl(@blocks)]
    assert {:ok, edited_zip} = DocxCodec.export_docx(edited)

    # Без выбора — честно NEEDS_USER_CHOICE, без тихой подмены.
    report = DocxCodec.import_docx(edited_zip, nil)
    assert report.status == :needs_user_choice
    assert report.silent_autofix == false
    assert report.choices == [:reject_import, :replace_working_copy, :mark_divergence]
    assert length(report.diffs) == 1

    # Явный флажок расхождения: разрешён, исходный текст не подменяется.
    marked = DocxCodec.import_docx(edited_zip, :mark_divergence)
    assert marked.status == :marked_divergence
    assert marked.divergence_flag == true
    assert marked.working_blocks == @blocks

    # Подписание с флажком разрешено.
    assert Layer2DocumentAndMandates.sign_allowed_with_discrepancy?(%{divergence_flag: true})
  end

  test "импорт без изменений даёт identical, а отказ сохраняет исходник" do
    assert {:ok, bytes} = DocxCodec.export_docx(@blocks)
    DocxCodec.set_current_blocks(@blocks)
    assert DocxCodec.import_docx(bytes).status == :identical

    edited = [%{"text" => "Другая редакция"} | tl(@blocks)]
    assert {:ok, edited_zip} = DocxCodec.export_docx(edited)
    rejected = DocxCodec.import_docx(edited_zip, :reject_import)
    assert rejected.status == :rejected
    assert rejected.working_blocks == @blocks
    assert rejected.divergence_flag == false
  end

  test "document_links: три списка связей и CHAIN_ISOLATED без утечки" do
    doc = %{mandate_mode: :isolate_current}

    links = [
      %{kind: :predecessor, doc_id: "UPR-1", restriction: :chain_isolated},
      %{kind: :related, doc_id: "REL-2"},
      %{kind: :successor, doc_id: "SLU-3"}
    ]

    result = Layer2DocumentAndMandates.document_links(doc, links)
    assert length(result.predecessors) == 1
    assert length(result.related) == 1
    assert length(result.successors) == 1
    assert hd(result.predecessors).access == :chain_isolated
    assert hd(result.successors).access == :allow

    inherited = Layer2DocumentAndMandates.document_links(%{mandate_mode: :inherit_chain}, links)
    assert hd(inherited.predecessors).access == :allow
  end

  test "import_docx на не-ZIP возвращает честную ошибку" do
    assert {:error, :invalid_docx, _} = DocxCodec.import_docx("не docx")
  end
end
