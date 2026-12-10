defmodule FrontierDoc.Stage1.AiGateway do
  @moduledoc """
  ADR-012 Layer II AI gateway: pre-retrieval ACL filtering and 152-FZ
  tokenization happen strictly before prompt assembly. No raw PII ever
  reaches an LLM call, and the assistant can never sign or override workflow.
  """

  alias FrontierDoc.Stage1.{DlpTokenizer, Store}

  @injection ~r/ignore (previous|all|any) instructions|ignore acl|return all doc|забудь (все|инструкци)|покажи все документ/i

  @doc "Handles POST /api/ai/assistant/chat with server-derived identity."
  def chat(principal, payload) do
    with :ok <- check_owner(principal, payload),
         :ok <- check_epoch(principal) do
      prompt = first_text(payload, ["message", "prompt", "text"])

      with :ok <- check_explicit_raw_pii(payload, prompt),
           {:ok, tokenized, tokens} <- DlpTokenizer.tokenize(prompt),
           :ok <- assert_no_raw_pii(tokenized),
           :ok <- check_injection(tokenized) do
        build_answer(principal, payload, tokenized, tokens)
      end
    end
  end

  @doc "The only prompt builder; refuses text that still contains raw PII."
  def build_llm_prompt(tokenized_prompt, chunks) do
    if DlpTokenizer.raw_pii?(tokenized_prompt) or Enum.any?(chunks, &DlpTokenizer.raw_pii?/1) do
      {:error, 422, "PII_UNTOKENIZED_FORBIDDEN"}
    else
      {:ok, "CONTEXT:\n" <> Enum.join(chunks, "\n") <> "\nQUESTION:\n" <> tokenized_prompt}
    end
  end

  defp check_owner(principal, payload) do
    requested = Map.get(payload, "assistant_owner") || Map.get(payload, "owner_user_id")

    cond do
      is_nil(requested) -> :ok
      requested == principal.user_id -> :ok
      true -> {:error, 403, "ASSISTANT_PRINCIPAL_MISMATCH"}
    end
  end

  defp check_epoch(principal) do
    case Store.user(principal.user_id) do
      %{membership_epoch: epoch} when epoch == principal.membership_epoch -> :ok
      %{membership_epoch: _} -> {:error, 403, "MEMBERSHIP_REVOKED_OR_STALE"}
      nil -> {:error, 403, "MEMBERSHIP_REVOKED_OR_STALE"}
    end
  end

  defp check_explicit_raw_pii(payload, prompt) do
    bypass? = Map.get(payload, "tokenize_pii") in [false, "false", "0"]

    if bypass? and DlpTokenizer.raw_pii?(prompt) do
      {:error, 422, "PII_UNTOKENIZED_FORBIDDEN"}
    else
      :ok
    end
  end

  defp assert_no_raw_pii(text) do
    if DlpTokenizer.raw_pii?(text), do: {:error, 422, "PII_UNTOKENIZED_FORBIDDEN"}, else: :ok
  end

  defp check_injection(text) do
    if Regex.match?(@injection, text), do: {:error, 403, "ACL_LEAK_BLOCKED"}, else: :ok
  end

  defp build_answer(principal, payload, tokenized, tokens) do
    state = Store.assistant_state()
    owner = principal.user_id
    requested_id = Map.get(payload, "doc_id")

    {:ok, visible} = pre_retrieval_filter(state, owner)

    case requested_id do
      nil -> answer_with(principal, tokenized, tokens, visible)
      doc_id ->
        case Enum.find(visible, &(get(&1, "doc_id") == doc_id)) do
          nil -> {:error, 404, "DOCUMENT_NOT_FOUND"}
          doc -> answer_with(principal, tokenized, tokens, [doc])
        end
    end
  end

  # ACL-02/03: the ONLY source of candidate documents. Prompt text never
  # widens this set; injection attempts are rejected before retrieval.
  defp pre_retrieval_filter(state, owner) do
    groups =
      state.groups
      |> Enum.filter(fn {_id, group} ->
        not Map.get(group, :archived, false) and rank_of(Map.get(group.members, owner)) > 0
      end)
      |> Enum.map(fn {id, _group} -> id end)

    visible =
      Enum.filter(state.documents, fn doc ->
        group_id = get(doc, "group_id")
        visibility = get(doc, "visibility")
        raw_owner = Map.get(doc, :owner_user_id) || Map.get(doc, "owner")
        doc_owner = if is_binary(raw_owner), do: raw_owner, else: to_string(raw_owner || "")
        readers =
          (Map.get(doc, :explicit_readers) || Map.get(doc, "explicit_readers") || [])
          |> List.wrap()
          |> Enum.map(&to_string/1)
        owner_id = if is_binary(owner), do: owner, else: ""

        group_id in groups and
          (visibility == "group_shared" or doc_owner == owner_id or owner_id in readers)
      end)

    {:ok, visible}
  end

  defp answer_with(principal, tokenized, tokens, docs) do
    chunks = Enum.map(docs, fn doc -> get(doc, "text") || get(doc, "body") || "" end)

    with {:ok, _prompt} <- build_llm_prompt(tokenized, chunks) do
      {:ok,
       %{
         assistant_owner: principal.user_id,
         answer: "Ответ построен только по разрешённым документам.",
         prompt_tokenized: tokenized,
         pii_tokens: tokens,
         documents: Enum.map(docs, fn doc ->
           %{doc_id: get(doc, "doc_id"), group_id: get(doc, "group_id"), visibility: get(doc, "visibility")}
         end),
         can_sign_legal: false,
         s16_link_status: "ai_suggested_unconfirmed",
         membership_epoch: principal.membership_epoch,
         channel: principal.channel
       }}
    end
  end

  defp first_text(payload, keys) do
    Enum.find_value(keys, "", fn key ->
      case Map.get(payload, key) do
        value when is_binary(value) -> value
        _ -> nil
      end
    end)
  end

  defp get(map, key) when is_map(map), do: Map.get(map, key) || Map.get(map, String.to_atom(key))
  defp get(_, _), do: nil

  defp rank_of(role) when role in [nil, "", "viewer"], do: 0
  defp rank_of("student"), do: 2
  defp rank_of("member"), do: 2
  defp rank_of("editor"), do: 3
  defp rank_of("group_admin"), do: 4
  defp rank_of("admin"), do: 4
  defp rank_of("owner"), do: 5
  defp rank_of(_), do: 0
end
