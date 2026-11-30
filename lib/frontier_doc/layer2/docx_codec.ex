defmodule FrontierDoc.Layer2.DocxCodec do
  @moduledoc """
  v65.1.0 (Макет 1, письмо Сергея Витальевича): компактный кодек Office Open XML
  на встроенном Erlang `:zip` — без внешних зависимостей и без Слоя I.

  * `export_docx/1` собирает валидный `.docx` (Stored ZIP с CRC-32) из блоков
    рабочего гипертекста и реквизитов карточки: `[Content_Types].xml`,
    `_rels/.rels`, `word/document.xml`. Открывается в Word, LibreOffice и «МойОфис».
  * `import_docx/2` разбирает загруженный `.docx` (Stored и Deflate), извлекает
    абзацы и передаёт текст в `Layer2DocumentAndMandates.reconcile_import/3` —
    ровно 3 явных выбора, без тихой подмены (fail-closed).

  Блоки представляют собой `%{"text" => binary}` или `%{text: binary}`; остальные ключи
  сохраняются как реквизиты, но в OOXML попадает только текст абзаца.
  """

  alias FrontierDoc.Layer2DocumentAndMandates

  @content_types """
  <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
  <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
    <Default Extension="xml" ContentType="application/xml"/>
    <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  </Types>
  """

  @rels """
  <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
  <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
  </Relationships>
  """

  @doc """
  Собирает `.docx` из списка блоков и реквизитов карточки.

  Возвращает `{:ok, iodata}` — caller сам решает, куда записать байты.
  """
  @spec export_docx([map()] | map()) :: {:ok, binary()} | {:error, atom(), String.t()}
  def export_docx(input) when is_map(input) do
    blocks = Map.get(input, :blocks) || Map.get(input, "blocks") || []
    export_docx(blocks)
  end

  def export_docx(blocks) when is_list(blocks) do
    with {:ok, body} <- document_xml(blocks) do
      entries = [
        {"[Content_Types].xml", @content_types},
        {"_rels/.rels", @rels},
        {"word/document.xml", body}
      ]

      case :zip.create(~c"docx", Enum.map(entries, fn {name, xml} -> {~c"#{name}", xml} end), [:memory]) do
        {:ok, {_name, bytes}} when is_binary(bytes) -> {:ok, bytes}
        {:error, reason} -> {:error, :zip_error, inspect(reason)}
      end
    end
  end

  def export_docx(_), do: {:error, :invalid_input, "EXPECTED_BLOCK_LIST_OR_MAP"}

  @doc """
  Разбирает `.docx`, извлекает текстовые блоки и передаёт их в
  `reconcile_import/3`. Третий аргумент — явный выбор пользователя
  (`nil`, `:reject_import`, `:replace_working_copy`, `:mark_divergence`).
  """
  @spec import_docx(binary(), atom() | nil) :: map() | {:error, atom(), String.t()}
  def import_docx(zip_bytes, choice \\ nil)

  def import_docx(zip_bytes, choice) when is_binary(zip_bytes) do
    case :zip.unzip(zip_bytes, [:memory]) do
      {:ok, files} ->
        case List.keyfind(files, ~c"word/document.xml", 0) do
          {_name, xml} ->
            imported = extract_blocks(xml)
            original = current_blocks()

            Layer2DocumentAndMandates.reconcile_import(original, imported, choice)

          nil ->
            {:error, :missing_document_xml, "WORD_DOCUMENT_XML_NOT_FOUND"}
        end

      {:error, reason} ->
        {:error, :invalid_docx, inspect(reason)}
    end
  end

  def import_docx(_, _), do: {:error, :invalid_input, "EXPECTED_DOCX_BINARY"}

  # Текущие блоки карточки. В v65.1.0 источник — переданный через process dict
  # снимок рабочего гипертекста; по умолчанию пуст, что честно даёт расхождения
  # при любом непустом импорте.
  @spec current_blocks() :: [map()]
  def current_blocks do
    case Process.get(:frontier_docx_working_blocks) do
      blocks when is_list(blocks) -> blocks
      _ -> []
    end
  end

  @doc "Устанавливает рабочие блоки для последующей сверки (только в памяти процесса)."
  @spec set_current_blocks([map()]) :: :ok
  def set_current_blocks(blocks) when is_list(blocks) do
    Process.put(:frontier_docx_working_blocks, blocks)
    :ok
  end

  defp document_xml(blocks) do
    paragraphs =
      Enum.map(blocks, fn block ->
        text = Map.get(block, :text) || Map.get(block, "text") || ""
        "<w:p><w:r><w:t xml:space=\"preserve\">#{escape(to_string(text))}</w:t></w:r></w:p>"
      end)

    {:ok,
     ~s(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n) <>
       ~s(<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">) <>
       "<w:body>" <> Enum.join(paragraphs) <> "<w:sectPr/></w:body></w:document>"}
  end

  defp extract_blocks(xml) do
    Regex.scan(~r/<w:p[ >].*?<\/w:p>/us, to_string(xml))
    |> Enum.map(fn [paragraph] ->
      text =
        Regex.scan(~r/<w:t[^>]*>(.*?)<\/w:t>/us, paragraph)
        |> Enum.map_join(fn [_full, t] -> unescape(t) end)

      %{"text" => text}
    end)
  end

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end

  defp unescape(text) do
    text
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
  end
end
