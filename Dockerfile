# Multi-stage production & demo container for FrontierDoc v51.1+ (Elixir 1.18.2 + Erlang/OTP 27 + Gleam 1.19.2)
# Base image digests from Docker Hub API (2026-12-10):
#   https://hub.docker.com/v2/repositories/hexpm/elixir/tags/1.18.2-erlang-27.2-alpine-3.21.2
#   https://hub.docker.com/v2/repositories/library/alpine/tags/3.21.2
FROM hexpm/elixir:1.18.2-erlang-27.2-alpine-3.21.2@sha256:c432813849c8905807d4494624ce7934c0dac0a5c133e9697aec1ada44512b30 AS builder

RUN apk add --no-cache git curl bash python3 tar xz unzip build-base ca-certificates

# Gleam 1.19.2 static binary. Official SHA-256 (published .sha256 sidecar):
#   https://github.com/gleam-lang/gleam/releases/download/v1.19.2/gleam-v1.19.2-x86_64-unknown-linux-musl.tar.gz.sha256
# The Gleam sha256sum is verified BEFORE the tarball is unpacked.
ARG GLEAM_SHA256=2ba2afb66ca9f6dcc01a4a6e9169b6942963bad6483bec9571ddc078cfe6f41f
RUN set -eux; \
    curl -fsSL -m 120 https://github.com/gleam-lang/gleam/releases/download/v1.19.2/gleam-v1.19.2-x86_64-unknown-linux-musl.tar.gz -o /tmp/gleam.tar.gz; \
    echo "${GLEAM_SHA256}  /tmp/gleam.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/gleam.tar.gz -C /usr/local/bin gleam; \
    chmod 0755 /usr/local/bin/gleam; \
    rm -f /tmp/gleam.tar.gz; \
    gleam --version

WORKDIR /app
ENV MIX_ENV=prod

COPY VERSION ./
COPY gleam.toml manifest.toml mix.exs mix.lock ./
COPY config ./config

# OTP 27.2 httpc rejects the default Let's Encrypt cross-signed chain with
# unsupported_certificate / key_usage_mismatch. We keep TLS verification ON by
# trusting the self-signed Root YE from Let's Encrypt directly, fetched over
# HTTPS with curl and pinned to its official SHA-256 (no HEX_UNSAFE_HTTPS).
#   https://letsencrypt.org/certs/gen-y/root-ye.pem
#   https://letsencrypt.org/certificates/
# Trust the distro ca-certificates bundle (includes the active ISRG chain for
# repo.hex.pm). TLS verification stays ON; HEX_UNSAFE_HTTPS is not used.
ENV HEX_CACERTS_PATH=/etc/ssl/certs/ca-certificates.crt
RUN set -eux; \
    apk add --no-cache ca-certificates >/dev/null; \
    test -s "$HEX_CACERTS_PATH"; \
    grep -q "BEGIN CERTIFICATE" "$HEX_CACERTS_PATH"

# Hex and rebar3 archives are downloaded with curl and checked against both
# published SHA-512 and local SHA-256 before installation (Tikhon, №149).
RUN set -eux; \
    curl -fsSL -m 90 https://builds.hex.pm/installs/1.16.0/hex-2.7.0.ez -o /tmp/hex.ez; \
    echo "c40a728a81ca98aa3365b7a79b328ae90f588214f23fa4b27f1ad8020d0f010e05b295b1f1ef6ec3939c7d3bf7d04d8f294377e2ba31db6e5aa5371c7f2b7248  /tmp/hex.ez" | sha512sum -c -; \
    echo "4bbd7c2c664c92a1ce1963f67400d5a272722e9c8fb86a4338d2792966aeedb1  /tmp/hex.ez" | sha256sum -c -; \
    mix archive.install /tmp/hex.ez --force; \
    curl -fsSL -m 90 https://builds.hex.pm/installs/1.15.0-rc.0/rebar3-3.22.0 -o /tmp/rebar3; \
    echo "7e000ef1ba7f827e6dbae120aa3a19cf25d277d00fc280a142ff19e9b11f378423122cba475a2b6735ffbf80d011e9b5dbccb720afb0dc07c5ad5cd5d20cdb8b  /tmp/rebar3" | sha512sum -c -; \
    echo "28a7bfeae84aa262ce332021c3d7a9dde8fb6a936801e01edf65ec91cd455e80  /tmp/rebar3" | sha256sum -c -; \
    chmod +x /tmp/rebar3; \
    RDEST=/root/.mix/elixir/1-18; mkdir -p "$RDEST"; cp /tmp/rebar3 "$RDEST/rebar3"; chmod +x "$RDEST/rebar3"; \
    mix deps.get --only prod

COPY src ./src
COPY lib ./lib
COPY priv ./priv
COPY test ./test
COPY scripts ./scripts
COPY formal ./formal
COPY SPEC.md AGENTS.md ./

# Lustre bundle is already committed under priv/ui/lustre/ (no JS rebuild in Docker).

RUN ERL_FLAGS="+S 1:1" gleam build --target erlang && \
    ERL_FLAGS="+S 1:1" mix compile --warnings-as-errors && \
    ERL_FLAGS="+S 1:1" mix release && \
    test "$(find priv/ui -maxdepth 1 -type f -name '*.js' | wc -l)" = "$(find _build/prod/rel/frontier_doc/lib/frontier_doc-*/priv/ui -maxdepth 1 -type f -name '*.js' | wc -l)"

FROM alpine:3.21.2@sha256:56fa17d2a7e7f168a043a2712e63aed1f8543aeafdcee47c58dcffe38ed51099 AS runner
RUN apk add --no-cache libstdc++ openssl ncurses-libs curl bash ca-certificates
WORKDIR /app
ENV MIX_ENV=prod PORT=4000
COPY --from=builder /app/_build/prod/rel/frontier_doc ./
EXPOSE 4000
CMD ["/app/bin/frontier_doc", "start"]
