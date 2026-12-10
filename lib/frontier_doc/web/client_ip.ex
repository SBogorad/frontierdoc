defmodule FrontierDoc.Web.ClientIp do
  @moduledoc """
  Fail-safe client IP for quota keys (XFF-QUOTA, 2026-12-10).

  `X-Forwarded-For` is accepted ONLY when the immediate peer (`conn.remote_ip`)
  is an explicitly configured trusted proxy (`FRONTIERDOC_TRUSTED_PROXIES`
  or Application `:trusted_proxies`). With no proxy configured — fail-closed
  to `remote_ip`, so a directly reachable backend cannot spoof its quota key.
  """

  import Plug.Conn, only: [get_req_header: 2]

  @doc "Resolved IP string for quotas; never trusts unauthenticated XFF headers."
  @spec resolve(Plug.Conn.t()) :: binary()
  def resolve(conn) do
    case xff_client(conn) do
      {:ok, ip} -> ip
      :error -> format_ip(conn.remote_ip)
    end
  end

  @doc "True when XFF may be consulted for this connection."
  @spec trusted_peer?(Plug.Conn.t()) :: boolean()
  def trusted_peer?(%{remote_ip: remote_ip}) do
    remote_ip != nil and Enum.any?(trusted_proxies(), &matches?(&1, remote_ip))
  end

  def trusted_peer?(_), do: false

  defp xff_client(conn) do
    if trusted_peer?(conn) do
      case get_req_header(conn, "x-forwarded-for") do
        [value | _] ->
          candidate =
            value
            |> String.split(",", trim: true)
            |> List.first()
            |> to_string()
            |> String.trim()

          case parse_ip(candidate) do
            {:ok, _} -> {:ok, candidate}
            :error -> :error
          end

        _ ->
          :error
      end
    else
      :error
    end
  end

  defp trusted_proxies do
    configured =
      case System.get_env("FRONTIERDOC_TRUSTED_PROXIES") do
        nil -> Application.get_env(:frontier_doc, :trusted_proxies, [])
        raw -> String.split(raw, ",", trim: true)
      end

    case configured do
      list when is_list(list) -> Enum.map(list, &to_string/1)
      _ -> []
    end
  end

  defp matches?(entry, remote_ip) do
    entry = String.trim(entry)

    cond do
      entry == "" ->
        false

      String.contains?(entry, "/") ->
        cidr_matches?(entry, remote_ip)

      true ->
        case parse_ip(entry) do
          {:ok, parsed} -> parsed == remote_ip
          :error -> false
        end
    end
  end

  defp cidr_matches?(entry, remote_ip) do
    case String.split(entry, "/", parts: 2) do
      [base, bits] ->
        with {:ok, base_ip} <- parse_ip(base),
             {prefix, _rest} <- Integer.parse(bits),
             true <- ip_to_bits(base_ip) != nil,
             true <- ip_to_bits(remote_ip) != nil do
          base_bits = ip_to_bits(base_ip)
          remote_bits = ip_to_bits(remote_ip)
          size = tuple_size(base_ip) * 8

          prefix >= 0 and prefix <= size and
            bit_size_prefix(base_bits, remote_bits, prefix, size)
        else
          _ -> false
        end

      _ ->
        false
    end
  end

  defp bit_size_prefix(_base, _remote, 0, _size), do: true

  defp bit_size_prefix(base, remote, prefix, size) do
    mask = Bitwise.bsl(1, size - prefix) - 1

    Bitwise.band(Bitwise.bsr(base, size - prefix), mask) ==
      Bitwise.band(Bitwise.bsr(remote, size - prefix), mask)
  end

  defp parse_ip(value) when is_binary(value) do
    case :inet.parse_address(String.to_charlist(value)) do
      {:ok, ip} -> {:ok, ip}
      {:error, _} -> :error
    end
  end

  defp parse_ip(_), do: :error

  defp ip_to_bits(ip) when is_tuple(ip) do
    ip |> Tuple.to_list() |> Enum.reduce(0, fn part, acc -> Bitwise.bor(Bitwise.bsl(acc, 8), part) end)
  end

  defp ip_to_bits(_), do: nil

  defp format_ip({a, b, c, d}), do: "#{a}.#{b}.#{c}.#{d}"

  defp format_ip(ip) when is_tuple(ip) do
    ip |> Tuple.to_list() |> Enum.join(":")
  end

  defp format_ip(other), do: inspect(other)
end
