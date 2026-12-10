defmodule FrontierDoc.Stage1.DlpTokenizer do
  @moduledoc """
  Server-side 152-FZ tokenizer. Runs before retrieval, prompt assembly and any
  LLM call. Supported classes: FIO, INN, passport, SNILS, RU phone and email.
  Tokens have the contract format `[PII_<TYPE>_<N>]`.
  """

  @patterns [
    {"SNILS", ~r/\b\d{3}-\d{3}-\d{3}[ -]?\d{2}\b/u},
    {"INN", ~r/\b\d{12}\b/u},
    {"PASSPORT", ~r/\b\d{4}[ -]?\d{6}\b/u},
    {"EMAIL", ~r/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/u},
    {"PHONE", ~r/(?:\+7|8)[\s\-(]*\d{3}[\s\-)]*\d{3}[\s\-]*\d{2}[\s\-]*\d{2}\b/u},
    {"FIO", ~r/\b[А-ЯЁ][а-яёА-ЯЁ-]+ [А-ЯЁ][а-яёА-ЯЁ-]+(?: [А-ЯЁ][а-яёА-ЯЁ-]+)?\b/u}
  ]

  @token ~r/\[PII_[A-Z]+_\d+\]/u

  @doc "Tokenizes raw PII; returns the safe text and the token index."
  def tokenize(text) when is_binary(text) do
    {safe, tokens} =
      Enum.reduce(@patterns, {text, %{}}, fn {type, regex}, {acc, index} ->
        replace_type(acc, regex, type, index)
      end)

    {:ok, safe, tokens}
  end

  def tokenize(_), do: {:ok, "", %{}}

  @doc "True when raw (not already tokenized) PII is still present."
  def raw_pii?(text) when is_binary(text) do
    stripped = Regex.replace(@token, text, "")
    Enum.any?(@patterns, fn {_type, regex} -> Regex.match?(regex, stripped) end)
  end

  def raw_pii?(_), do: false

  @doc "Tokenizes a list of retrieved chunks without leaking raw PII."
  def tokenize_all(chunks) when is_list(chunks) do
    Enum.reduce(chunks, {[], %{}}, fn chunk, {acc, index} ->
      {:ok, safe, fresh} = tokenize(chunk)
      merged = Map.merge(index, fresh, fn _type, old, new -> old + new end)
      {acc ++ [safe], merged}
    end)
  end

  defp replace_type(text, regex, type, index) do
    matches =
      Regex.scan(regex, text)
      |> Enum.map(fn [match | _] -> match end)
      |> Enum.uniq()

    Enum.reduce(matches, {text, index}, fn match, {acc, acc_index} ->
      next = Map.get(acc_index, type, 0) + 1
      token = "[PII_" <> type <> "_" <> Integer.to_string(next) <> "]"
      {String.replace(acc, match, token), Map.put(acc_index, type, next)}
    end)
  end
end
