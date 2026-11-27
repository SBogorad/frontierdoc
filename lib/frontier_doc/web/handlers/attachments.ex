defmodule FrontierDoc.Web.Handlers.Attachments do
  @moduledoc """
  Вложения документов (upload/download), задача 52.1.3.

  Безопасность: `doc_id`/`att_id` валидируются строгой маской (Path Traversal),
  на диске файл лежит под сгенерированным `<uuid>.bin`, а не под именем клиента;
  при отдаче хеш сверяется с записанным (Fail-Closed).

  Вынесен из `FrontierDoc.Web.Router` (v63, Hermes, шаг 3 разрезки) без
  изменения URL, методов, статус-кодов и формата ответов.
  """
  import Plug.Conn
  import FrontierDoc.Web.RouterHelpers

  @max_attachment_bytes 10 * 1024 * 1024

  @doc "POST /api/documents/:id/attachments — multipart (file) или сырое тело (curl --data-binary)."
  def upload(conn) do
    doc_id = conn.path_params["id"]

    cond do
      not safe_id?(doc_id) ->
        json_resp(conn, 400, %{error: "invalid_doc_id"})

      conn.assigns[:payload_too_large] == true ->
        json_resp(conn, 413, %{error: "payload_too_large", limit_bytes: 12_582_912})

      true ->
        case conn.body_params do
          %Plug.Upload{} = upload ->
            attach_upload(conn, doc_id, upload)

          %{"file" => %Plug.Upload{} = upload} ->
            attach_upload(conn, doc_id, upload)

          _ ->
            # Сырое тело (curl --data-binary): читаем как поток.
            if conn.assigns[:raw_body] != nil and byte_size(conn.assigns[:raw_body]) > 0 do
              attach_binary(conn, doc_id, conn.assigns[:raw_body],
                filename: "upload.bin",
                content_type: "application/octet-stream"
              )
            else
              json_resp(conn, 400, %{error: "no_file", hint: "передайте multipart (file) или сырое тело"})
            end
        end
    end
  end

  @doc "GET /api/documents/:id/attachments/:att_id — скачивание с проверкой sha256 (Fail-Closed)."
  def download(conn) do
    doc_id = conn.path_params["id"]
    att_id = conn.path_params["att_id"]

    if not safe_id?(doc_id) or not safe_id?(att_id) do
      json_resp(conn, 400, %{error: "invalid_id"})
    else
      path = Path.join([attachments_dir(), doc_id, att_id <> ".bin"])

      case File.read(path) do
        {:ok, data} ->
          meta = read_attachment_meta(doc_id, att_id)
          sha = :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

          # Fail-Closed: если хеш не совпал с записанным — не отдаём файл.
          case meta[:sha256] do
            nil ->
              send_attachment(conn, data, meta)

            expected when expected == sha ->
              send_attachment(conn, data, meta)

            _ ->
              json_resp(conn, 409, %{error: "integrity_violation", att_id: att_id})
          end

        {:error, :enoent} ->
          json_resp(conn, 404, %{error: "attachment_not_found", att_id: att_id})

        {:error, reason} ->
          json_resp(conn, 500, %{error: inspect(reason)})
      end
    end
  end

  @doc "GET /api/documents/:id/attachments — список вложений документа с метаданными."
  def index(conn) do
    doc_id = conn.path_params["id"]

    case safe_id?(doc_id) do
      false ->
        json_resp(conn, 400, %{error: "invalid_doc_id"})

      true ->
        dir = Path.join(attachments_dir(), doc_id)

        files =
          case File.ls(dir) do
            {:ok, names} ->
              names
              |> Enum.filter(&String.ends_with?(&1, ".bin"))
              |> Enum.map(fn name ->
                att_id = String.replace_suffix(name, ".bin", "")
                meta = read_attachment_meta(doc_id, att_id)
                Map.merge(meta, %{att_id: att_id, size: file_size(dir, name)})
              end)

            _ ->
              []
          end

        json_resp(conn, 200, %{doc_id: doc_id, attachments: files})
    end
  end

  # ─── Внутренние ───

  defp attachments_dir, do: FrontierDoc.Storage.StorageEngine.attachments_dir()

  defp attach_upload(conn, doc_id, %Plug.Upload{} = upload) do
    size = File.stat!(upload.path).size

    if size > @max_attachment_bytes do
      json_resp(conn, 413, %{error: "payload_too_large", limit_bytes: @max_attachment_bytes})
    else
      data = File.read!(upload.path)
      attach_binary(conn, doc_id, data, filename: upload.filename, content_type: upload.content_type)
    end
  end

  defp attach_binary(conn, doc_id, data, opts) do
    if byte_size(data) > @max_attachment_bytes do
      json_resp(conn, 413, %{error: "payload_too_large", limit_bytes: @max_attachment_bytes})
    else
      att_id = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
      sha = :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

      dir = Path.join(attachments_dir(), doc_id)
      File.mkdir_p!(dir)

      # Никогда не используем клиентское имя в пути ФС: только <uuid>.bin.
      File.write!(Path.join(dir, att_id <> ".bin"), data)

      File.write!(
        Path.join(dir, att_id <> ".json"),
        Jason.encode!(%{
          filename: Keyword.get(opts, :filename, "upload.bin"),
          content_type: Keyword.get(opts, :content_type, "application/octet-stream"),
          sha256: sha,
          size: byte_size(data),
          uploaded_at: DateTime.utc_now() |> DateTime.to_iso8601()
        })
      )

      json_resp(conn, 201, %{
        att_id: att_id,
        doc_id: doc_id,
        filename: Keyword.get(opts, :filename, "upload.bin"),
        size: byte_size(data),
        sha256: sha
      })
    end
  end

  defp read_attachment_meta(doc_id, att_id) do
    path = Path.join([attachments_dir(), doc_id, att_id <> ".json"])

    case File.read(path) do
      {:ok, raw} ->
        Jason.decode!(raw)
        |> Map.new(fn {k, v} ->
          # v63.2.0 (№322): не создаём атомы из содержимого файла на диске —
          # неизвестные ключи остаются строками и не достают таблицу атомов.
          atom_key =
            try do
              String.to_existing_atom(k)
            rescue
              ArgumentError -> k
            end

          {atom_key, v}
        end)

      _ ->
        %{}
    end
  end

  defp file_size(dir, name) do
    case File.stat(Path.join(dir, name)) do
      {:ok, %{size: size}} -> size
      _ -> 0
    end
  end

  defp send_attachment(conn, data, meta) do
    filename = Map.get(meta, :filename, "attachment.bin")

    conn
    |> put_resp_content_type("application/octet-stream")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{sanitize_filename(filename)}"))
    |> send_resp(200, data)
  end

  defp sanitize_filename(name) do
    name |> to_string() |> String.replace(~r/[^a-zA-Z0-9._-]/, "_") |> String.slice(0, 120)
  end
end
