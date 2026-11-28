defmodule FrontierDoc.AiFirewall.HomographGuard do
  @moduledoc """
  Обнаружение доменов-двойников и подмены похожих букв (кириллица/латиница, typosquatting)
  во входящих URL и email-адресах. Часть входного барьера M2 (v64.4.0).

  Не трогает Слой I и UI. Чистые функции, без состояния и без внешних зависимостей.
  """

  @homoglyphs %{
    ?а => ?a,
    ?А => ?A,
    ?в => ?b,
    ?В => ?B,
    ?с => ?c,
    ?С => ?C,
    ?е => ?e,
    ?Е => ?E,
    ?о => ?o,
    ?О => ?O,
    ?р => ?p,
    ?Р => ?P,
    ?х => ?x,
    ?Х => ?X,
    ?у => ?y,
    ?У => ?Y,
    ?і => ?i,
    ?І => ?I,
    ?ј => ?j,
    ?Ј => ?J,
    ?ѕ => ?s,
    ?Ѕ => ?S,
    ?һ => ?h,
    ?Н => ?H,
    ?к => ?k,
    ?К => ?K,
    ?м => ?m,
    ?М => ?M,
    ?т => ?t,
    ?Т => ?T,
    ?и => ?u,
    ?г => ?r,
    ?б => ?6,
    ?з => ?3,
    ?ч => ?4,
    ?д => ?g,
    ?п => ?n,
    ?ф => ?o,
    ?q => ?q
  }

  @default_trusted_domains [
    "frontierdoc.ru",
    "frontierdoc.org",
    "example.com",
    "example.org",
    "localhost"
  ]

  @url_regex ~r{(?:https?://|ftp://|www\.)[^\s<>"']+}iu
  @email_regex ~r/\b[A-Za-z0-9А-Яа-яЁё._%+-]+@[A-Za-z0-9А-Яа-яЁё.]+[.][A-Za-zА-Яа-яЁё]{2,}\b/u

  @doc "Домены по умолчанию, с которыми сравниваются входящие адреса."
  @spec default_trusted_domains() :: [String.t()]
  def default_trusted_domains, do: @default_trusted_domains

  @doc """
  Проверяет текст и возвращает список кодов `FW-I01` (гомоглиф), `FW-I02` (typosquatting),
  `FW-I03` (подмена в email) с деталями. Пустой список — чисто.
  """
  @spec inspect(String.t(), keyword()) :: [map()]
  def inspect(text, opts \\ []) when is_binary(text) do
    trusted = normalize_domains(Keyword.get(opts, :trusted_domains, @default_trusted_domains))
    urls = Regex.scan(@url_regex, text) |> Enum.map(&hd/1)
    emails = Regex.scan(@email_regex, text) |> Enum.map(&hd/1)

    url_findings =
      urls
      |> Enum.flat_map(fn url ->
        host = host_of(url)
        check_host(host, trusted, :url, url)
      end)

    email_findings =
      emails
      |> Enum.flat_map(fn email ->
        domain = email |> String.split("@", parts: 2) |> List.last() |> String.downcase()
        check_host(domain, trusted, :email, email)
      end)

    (url_findings ++ email_findings)
    |> Enum.uniq_by(&{&1.code, &1.value})
  end

  @doc "Детерминированная нормализация: кириллические гомоглифы → латиница, нижний регистр."
  @spec canonicalize(String.t()) :: String.t()
  def canonicalize(value) when is_binary(value) do
    value
    |> String.downcase()
    |> String.to_charlist()
    |> Enum.map(fn cp -> Map.get(@homoglyphs, cp, cp) end)
    |> List.to_string()
  end

  defp check_host(host, trusted, kind, value) do
    canon = canonicalize(host)

    cond do
      canon != String.downcase(host) ->
        [finding("FW-I01", kind, value, host, canon, "homograph_cyrillic_latin")]

      trusted_match?(canon, trusted) ->
        []

      true ->
        case closest_domain(canon, trusted) do
          closest ->
            if is_binary(closest) and distance(canon, closest) <= 2 do
              [finding("FW-I02", kind, value, host, closest, "typosquatting")]
            else
              []
            end
        end
    end
  end

  defp trusted_match?(canon, trusted), do: canon in trusted or Enum.any?(trusted, &(canonicalize(&1) == canon))

  defp closest_domain(canon, trusted) do
    trusted
    |> Enum.map(fn d -> {distance(canon, d), d} end)
    |> Enum.min_by(fn {d, _} -> d end, fn -> {99, nil} end)
    |> elem(1)
  end

  @doc "Редактирование Левенштейна с отсечением по порогу 3 (для typosquatting)."
  @spec distance(String.t(), String.t()) :: non_neg_integer()
  def distance(a, b) do
    a = String.to_charlist(a)
    b = String.to_charlist(b)
    levenshtein(a, b)
  end

  defp levenshtein(a, b) do
    Enum.reduce(a, Enum.to_list(0..length(b)), fn char, prev ->
      {row_rev, _} =
        Enum.with_index(b)
        |> Enum.map_reduce(hd(prev), fn {bchar, idx}, left ->
          cost = if char == bchar, do: 0, else: 1
          up = Enum.at(prev, idx + 1)
          diag = Enum.at(prev, idx)
          {min(min(up + 1, left + 1), diag + cost), min(min(up + 1, left + 1), diag + cost)}
        end)

      [hd(prev) + 1 | row_rev]
    end)
    |> List.last()
  end

  defp host_of(url) do
    url
    |> String.replace(~r/^[a-z]+:\/\//iu, "")
    |> String.replace(~r/^www\./iu, "")
    |> String.split(["/", "?", "#", ":", "@"], parts: 2)
    |> hd()
    |> String.downcase()
  end

  defp finding(code, kind, value, host, expected, reason) do
    %{
      code: code,
      kind: kind,
      value: value,
      host: host,
      expected: expected,
      reason: reason
    }
  end

  defp normalize_domains(domains) do
    Enum.map(domains, &canonicalize/1)
  end
end
