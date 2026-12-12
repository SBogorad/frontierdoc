defmodule FrontierDoc.Web.Handlers.S01S16Api do
  @moduledoc """
  HTTP-адаптер 15 маршрутов `/api/s01/*` и `/api/s16/*` по
  `contracts/s01_s16_http_api_contract_v1.json`.

  Domain layer stays pure; the handler owns parsing, envelope and HTTP status
  mapping. Every refusal returns `state_unchanged: true`.
  """

  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.S01Registry.Domain.DocumentRegistry, as: S01
  alias FrontierDoc.S16ProcessGraph.Domain.ProcessGraph, as: S16
  alias FrontierDoc.Web.S01S16Store
  alias FrontierDoc.Web.SecurityIdentity

  @schema "s01_s16_http_api_contract_v1"

  def ok(conn, status, data, audit_id \\ "audit-#{System.unique_integer([:positive])}") do
    json_resp(conn, status, %{
      ok: true,
      schema_version: @schema,
      data: data,
      audit_id: audit_id
    })
  end

  def fail(conn, status, code, message) do
    json_resp(conn, status, %{
      ok: false,
      schema_version: @schema,
      error: %{code: code, http_status: status, message: message, state_unchanged: true}
    })
  end

  # ── S-01: 11 маршрутов ──────────────────────────────────────────────

  def create_document(conn, params) do
    case resolve_create_group_id(conn, params) do
      {:error, :group_forbidden} ->
        fail(conn, 403, "GROUP_ACCESS_DENIED", "caller is not a member of group_id")

      {:ok, group_id} ->
        doc_id =
          Map.get(params, "doc_id") ||
            "doc-" <> (:crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false))

        owner_user_id = stage1_user_id(conn)
        allow_ai = Map.get(params, "agent_processing_allowed", false) in [true, "true", "1"]

        doc = %{
          "doc_id" => doc_id,
          "title" => Map.get(params, "title", ""),
          "doc_type" => Map.get(params, "doc_type", "letter"),
          "status" => "draft",
          "version" => 1,
          "signed_by_human_mchd_003" => false,
          "agent_processing_allowed" => allow_ai,
          "body" => Map.get(params, "body", ""),
          "owner_user_id" => owner_user_id,
          "group_id" => group_id
        }

        S01S16Store.put_doc(doc)

        ok(conn, 201, %{
          doc_id: doc_id,
          title: doc["title"],
          version: 1,
          status: "draft",
          signed_by_human_mchd_003: false,
          owner_user_id: owner_user_id,
          group_id: group_id,
          message: "Документ сохранён."
        })
    end
  end

  def documents(conn, params) do
    q = to_string(Map.get(params, "q", ""))
    archived = Map.get(params, "include_archived", "false") in [true, "true", "1"]

    {visible_docs, effective_mandate} =
      case conn.assigns[:stage1_principal] do
        %{} = principal ->
          docs =
            S01S16Store.all_docs()
            |> Enum.filter(&stage1_can_access_doc?(principal, &1, mandate?(conn)))

          {docs, true}

        _ ->
          {S01S16Store.all_docs(), mandate?(conn)}
      end

    {:ok, 200, items} =
      S01.search(q, role(conn),
        has_mandate: effective_mandate,
        include_archived: archived,
        documents: visible_docs
      )

    ok(conn, 200, %{items: items, total: length(items)})
  end

  def document(conn, %{"doc_id" => doc_id}) do
    case conn.assigns[:stage1_principal] do
      %{} = principal ->
        case fetch_accessible_doc(conn, doc_id) do
          {:ok, doc} ->
            case S01.get_by_id(doc_id, role(conn), has_mandate: true, documents: [doc]) do
              {:error, 404, code} -> fail(conn, 404, code, "document not visible")
              {:ok, 200, view} ->
                view =
                  view
                  |> Map.put("owner_user_id", Map.get(doc, "owner_user_id"))
                  |> Map.put("group_id", Map.get(doc, "group_id"))

                ok(conn, 200, view)
            end

          :not_found ->
            _ = principal
            fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")
        end

      _ ->
        case S01.get_by_id(doc_id, role(conn),
               has_mandate: mandate?(conn),
               documents: S01S16Store.all_docs()
             ) do
          {:error, 404, code} -> fail(conn, 404, code, "document not visible")
          {:ok, 200, view} -> ok(conn, 200, view)
        end
    end
  end

  def update_body(conn, %{"doc_id" => doc_id} = params) do
    case {fetch_accessible_doc_or_nil(conn, doc_id), Map.get(params, "expected_version")} do
      {nil, _} ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      {_doc, nil} ->
        fail(conn, 409, "VERSION_CONFLICT", "expected_version required")

      {doc, _expected} ->
        case S01.execute(doc, "edit_body", role(conn), params, now()) do
          {:ok, 200, updated, _audit} ->
            S01S16Store.put_doc(updated)

            ok(conn, 200, %{
              doc_id: doc_id,
              version: Map.get(updated, "version"),
              status: Map.get(updated, "status"),
              body_sha256: Map.get(updated, "body_sha256")
            })

          {:error, status, code, _doc} ->
            fail(conn, status, code, "command refused")
        end
    end
  end

  def add_attachment(conn, %{"doc_id" => doc_id} = params) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        case S01.execute(doc, "add_attachment", role(conn), params, now()) do
          {:ok, 200, updated, _audit} ->
            S01S16Store.put_doc(updated)

            ok(conn, 201, %{
              doc_id: doc_id,
              attachment_count: map_size(Map.get(updated, "attachments", %{}))
            })

          {:error, status, code, _doc} ->
            fail(conn, status, code, "command refused")
        end
    end
  end

  def revoke(conn, %{"doc_id" => doc_id} = params) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        case S01.execute(doc, "revoke_signature", role(conn), params, now()) do
          {:ok, 200, updated, audit} ->
            S01S16Store.put_doc(updated)

            ok(
              conn,
              200,
              %{
                doc_id: doc_id,
                status: Map.get(updated, "status"),
                version: Map.get(updated, "version")
              },
              to_string(audit.type)
            )

          {:error, status, code, _doc} ->
            fail(conn, status, code, "command refused")
        end
    end
  end

  def register(conn, %{"doc_id" => doc_id}) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        case S01.register(doc, role(conn), now()) do
          {:ok, 200, updated, _audit} ->
            S01S16Store.put_doc(updated)

            ok(conn, 200, %{
              doc_id: doc_id,
              registration_number: Map.get(updated, "registration_number")
            })

          {:error, status, code, _doc} ->
            fail(conn, status, code, "command refused")
        end
    end
  end

  def resolve_branch(conn, %{"doc_id" => doc_id, "branch_id" => branch_id} = params) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        {:ok, 200, merged} =
          S01.resolve_conflict(doc, role(conn), Map.get(params, "resolved_value", ""), now())

        S01S16Store.put_doc(merged)

        ok(conn, 200, %{
          doc_id: doc_id,
          branch_id: branch_id,
          version: Map.get(merged, "version")
        })
    end
  end

  def discard_branch(conn, %{"doc_id" => doc_id, "branch_id" => branch_id}) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        case S01.discard_branch(doc, branch_id, role(conn)) do
          {:ok, 200, updated} ->
            S01S16Store.put_doc(updated)

            ok(conn, 200, %{doc_id: doc_id, branch_id: branch_id, status: "discarded"})

          {:error, status, code, _doc} ->
            fail(conn, status, code, "command refused")
        end
    end
  end

  # S01-EP-09: unconditional guard, even for an unknown id. Never leaks
  # existence and never physically removes a document.
  def delete_document(conn, _params) do
    fail(conn, 405, "PHYSICAL_DELETE_FORBIDDEN", "physical delete is forbidden")
  end

  def archive(conn, %{"doc_id" => doc_id}) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        case S01.archive_document(doc, role(conn), now()) do
          {:ok, 200, updated, audit} ->
            S01S16Store.put_doc(updated)

            ok(conn, 200, %{
              doc_id: doc_id,
              version: Map.get(updated, "version"),
              status: Map.get(updated, "status"),
              archived_at: Map.get(updated, "archived_at")
            }, to_string(audit.type))

          {:error, status, code, _doc} ->
            fail(conn, status, code, "archive refused")
        end
    end
  end

  def restore(conn, %{"doc_id" => doc_id}) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        {:ok, 200, restored} = S01.restore_from_archive(doc, role(conn), now())
        S01S16Store.put_doc(restored)

        ok(conn, 200, %{
          doc_id: doc_id,
          status: Map.get(restored, "status"),
          version: Map.get(restored, "version")
        })
    end
  end

  def agent_processing(conn, %{"doc_id" => doc_id} = params) do
    case fetch_accessible_doc_or_nil(conn, doc_id) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "document not visible")

      doc ->
        value = Map.get(params, "allowed", false) in [true, "true", "1"]

        {:ok, 200, updated, _entry} =
          S01.set_agent_processing_allowed(doc, role(conn), value, now())

        S01S16Store.put_doc(updated)
        ok(conn, 200, %{doc_id: doc_id, agent_processing_allowed: value})
    end
  end

  # ── S-16: 4 маршрута ────────────────────────────────────────────────

  def graph_import(conn, params) do
    nodes = Map.get(params, "nodes", [])
    edges = Map.get(params, "edges", [])
    updated = S16.from_spec(nodes, edges)
    S01S16Store.put_graph(updated)

    ok(conn, 200, %{
      node_count: S16.node_count(updated),
      edge_count: length(updated.edges),
      graph_state_sha256: graph_digest(updated)
    })
  end

  def graph_node(conn, %{"code" => code} = params) do
    graph = S01S16Store.graph()

    case Map.get(graph.nodes, code) do
      nil ->
        fail(conn, 404, "DOCUMENT_NOT_FOUND", "node not found")

      node ->
        updated =
          S16.manual_edit_node(graph, code, Map.get(params, "name", Map.get(node, :name)))

        S01S16Store.put_graph(updated)

        ok(conn, 200, %{
          code: code,
          origin: "manual",
          graph_state_sha256: graph_digest(updated)
        })
    end
  end

  def graph_state(conn, _params) do
    graph = S01S16Store.graph()

    ok(conn, 200, %{
      nodes: graph.nodes,
      edges: graph.edges,
      graph_state_sha256: graph_digest(graph)
    })
  end

  def analyze(conn, params) do
    case Map.get(params, "text") do
      nil ->
        analyze_graph(conn, params)

      text ->
        case S16.evaluate_guarded(has_s01_access: s01_content_access?(conn, params), text: text) do
          {:ok, 200, %{dlp_passed: true}} -> analyze_graph(conn, params)
          {:error, status, code} -> fail(conn, status, code, "DLP gate refused")
        end
    end
  end

  defp analyze_graph(conn, params) do
    graph = S01S16Store.graph()

    opts = %{
      doc_id: Map.get(params, "doc_id", "unknown"),
      stage: Map.get(params, "stage", :approval),
      seed_codes: Map.get(params, "seed_codes", [])
    }

    case S16.analyze_with_audit(graph, opts, now()) do
      {:ok, response, audit} -> ok(conn, 200, Map.put(response, :audit, audit))
      _ -> fail(conn, 422, "INVALID_ANALYSIS", "analysis refused")
    end
  end

  # ── helpers ─────────────────────────────────────────────────────────

  # S01-AUTHZ (2026-12-10): client X-Actor/X-Mandate are never an authority source.
  # Domain role is explicitly mapped; mandate comes only from server-side token
  # claim or server-side config (Hermes s16-acl hardening).
  defp role(conn) do
    conn.assigns[:authenticated_role]
    |> SecurityIdentity.s01_role()
  end

  defp mandate?(conn) do
    token_mandate = conn.assigns[:authenticated_mandate] == true

    config_mandate =
      Application.get_env(:frontier_doc, :s01_mandates, %{})
      |> Map.get(conn.assigns[:authenticated_role], false)
      |> Kernel.==(true)

    token_mandate or config_mandate
  end

  # Hermes: document access is derived from the real document, never hardcoded.
  defp s01_content_access?(conn, params) do
    doc_id = Map.get(params, "doc_id", "unknown")

    case conn.assigns[:stage1_principal] do
      %{} ->
        match?({:ok, _doc}, fetch_accessible_doc(conn, doc_id))

      _ ->
        case S01.get_by_id(doc_id, conn.assigns[:authenticated_role],
               has_mandate: mandate?(conn),
               documents: S01S16Store.all_docs()
             ) do
          {:ok, 200, %{"content_visible" => true}} -> true
          _ -> false
        end
    end
  end

  defp stage1_user_id(conn) do
    case conn.assigns[:stage1_principal] do
      %{user_id: uid} when is_binary(uid) and byte_size(uid) > 0 -> uid
      _ -> nil
    end
  end

  defp resolve_create_group_id(conn, params) do
    raw = Map.get(params, "group_id")

    case {stage1_user_id(conn), raw} do
      {_, nil} ->
        {:ok, nil}

      {_, ""} ->
        {:ok, nil}

      {nil, group_id} when is_binary(group_id) ->
        {:ok, group_id}

      {uid, group_id} when is_binary(uid) and is_binary(group_id) ->
        if group_id in FrontierDoc.Stage1.Auth.group_ids_for(uid) do
          {:ok, group_id}
        else
          {:error, :group_forbidden}
        end

      _ ->
        {:ok, nil}
    end
  end

  defp fetch_accessible_doc_or_nil(conn, doc_id) do
    case fetch_accessible_doc(conn, doc_id) do
      {:ok, doc} -> doc
      :not_found -> nil
    end
  end

  defp fetch_accessible_doc(conn, doc_id) do
    case S01S16Store.get_doc(doc_id) do
      nil ->
        :not_found

      doc ->
        case conn.assigns[:stage1_principal] do
          %{} = principal ->
            if stage1_can_access_doc?(principal, doc, mandate?(conn)), do: {:ok, doc}, else: :not_found

          _ ->
            {:ok, doc}
        end
    end
  end

  defp stage1_can_access_doc?(%{user_id: uid}, doc, has_mandate) when is_map(doc) do
    owner = Map.get(doc, "owner_user_id")
    group_id = Map.get(doc, "group_id")

    cond do
      is_binary(owner) and owner == uid ->
        true

      is_binary(group_id) and byte_size(group_id) > 0 ->
        group_id in FrontierDoc.Stage1.Auth.group_ids_for(uid)

      is_nil(owner) and has_mandate ->
        true

      true ->
        false
    end
  end

  defp now, do: DateTime.utc_now() |> DateTime.to_iso8601()

  defp graph_digest(graph) do
    :crypto.hash(:sha256, :erlang.term_to_binary(graph)) |> Base.encode16()
  end
end
