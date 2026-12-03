defmodule FrontierDoc.Security.FormalTautologyAudit do
  @moduledoc """
  v66.2, аудит формальных теорем по замечанию Першина С.В. (сообщение от 02.12.2026).

  Слой I (formal/*.lean) заморожен — этот модуль **не меняет** theorem'ы, а даёт
  машино-проверяемый гейт, который находит подозрительно пустые доказательства:
    * theorem без посылок, чья цель — арифметическая тавтология (`n < n+1`);
    * theorem, где `unfold predicate at h` и `omega` просто возвращают конъюнкты
      того же предиката (проекция def → theorem без дополнительного условия).

  Гейт не объявляет такие theorem'ы ошибочными автоматически: он помечает их
  `suspicious: true` и требует, чтобы в пакете был `control/negative` сценарий —
  иначе «146 теорем, 0 sorry» — самообман (-cls «Учение Маркса всесильно»).

  100% @spec, Clean-Room, 0 внешних зависимостей.
  """

  @type finding :: %{
          theorem: String.t(),
          file: String.t(),
          reason: atom(),
          suspicious: boolean()
        }

  @doc "Ищет theorem-блоки с body, про которое нельзя сказать, что оно что-то доказывает."
  @spec audit(String.t()) :: [finding()]
  def audit(source) when is_binary(source) do
    source
    |> String.split("theorem ")
    |> Enum.drop(1)
    |> Enum.map(&audit_block/1)
    |> Enum.reject(&is_nil/1)
  end

  def audit(_), do: []

  defp audit_block(block) do
    name = extract_name(block)
    body = block
    file = "formal/*.lean"

    cond do
      arithmetic_tautology?(body) ->
        %{theorem: name, file: file, reason: :bare_arithmetic_identity, suspicious: true}

      unfold_then_omega?(body) and projection_only?(body) ->
        %{theorem: name, file: file, reason: :def_conjunct_projection, suspicious: true}

      true ->
        nil
    end
  end

  defp extract_name(block) do
    case Regex.run(~r/^\s*([A-Za-z0-9_?!]+)/, block) do
      [_, n] -> n
      _ -> "<unnamed>"
    end
  end

  defp arithmetic_tautology?(body) do
    Regex.match?(~r/omega/, body) and Regex.match?(~r/\b([a-zA-Z_][a-zA-Z0-9_]*)\s*<\s*\1\s*\+\s*1\b/, body)
  end

  defp unfold_then_omega?(body) do
    Regex.match?(~r/unfold\s+\w+\s+at\s+\w+/, body) and Regex.match?(~r/omega/, body)
  end

  # v66.2.3 (акт Эгиды №665): старый список тактик ложно помечал полноценные
  # двусторонние theorem с constructor/split/injection/subst/contradiction/rfl.
  defp projection_only?(body) do
    # `exact ⟨...⟩` — проекция конъюнктов (настоящая тавтология из жалобы
    # Першина), поэтому не входит в белый список. `exact hgt` — нормальный шаг.
    structural = Regex.replace(~r/exact\s*⟨[^⟩]*⟩/, body, "")

    not Regex.match?(
      ~r/\b(apply|exact|have|induction|cases|rw|constructor|split|injection|subst|contradiction|rfl|intro|rename_i)\b/,
      structural
    )
  end
end
