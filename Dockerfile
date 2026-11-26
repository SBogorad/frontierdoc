# Multi-stage production & demo container for FrontierDoc v51.1+ (Elixir 1.18.2 + Erlang/OTP 27 + Gleam 1.19.2)
FROM hexpm/elixir:1.18.2-erlang-27.2-alpine-3.21.2 AS builder

RUN apk add --no-cache git curl bash python3 tar xz unzip build-base

# Install Gleam 1.19.2 static binary
RUN curl -fsSL https://github.com/gleam-lang/gleam/releases/download/v1.19.2/gleam-v1.19.2-x86_64-unknown-linux-musl.tar.gz \
    | tar -xz -C /usr/local/bin gleam

WORKDIR /app
ENV MIX_ENV=prod

COPY VERSION ./
COPY gleam.toml manifest.toml mix.exs mix.lock ./
COPY config ./config
# Erlang/OTP 27 httpc rejects the builds.hex.pm TLS chain; download pinned
# archives with curl and verify both published SHA-512 and SHA-256 (№149).
# TODO(hex-tls): drop HEX_UNSAFE_HTTPS after the certificate chain is restored.
ENV HEX_UNSAFE_HTTPS=1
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
COPY ui ./ui
COPY test ./test
COPY scripts ./scripts
COPY formal ./formal
COPY SPEC.md AGENTS.md ./

# Lustre UI: priv/ui/app.js собирается из ui/ во время чистого docker build,
# чтобы git clone + docker compose up -d --build сразу отдавал рабочий /app.
# Bun 1.4.2 (musl) зафиксирован по SHA-512 и SHA-256 официального релиза.
RUN set -eux; \
    [ "$(uname -m)" = x86_64 ] || { echo 'UI build: unsupported arch'; exit 1; }; \
    curl -fsSL -m 180 https://github.com/oven-sh/bun/releases/download/bun-v1.4.2/bun-linux-x64-musl.zip -o /tmp/bun.zip; \
    echo '4835eca59d6da70f4674f5642f6e459dcadab773695b2ed9922d131057989742  /tmp/bun.zip' | sha256sum -c -; \
    echo 'b10c1263b56cbf8fb242ad0727bc92f84d445a0ec18892509da7e132b3150fb85e0df981501aabaea11555e758e6cc31aacc878915cc72813fb82d473322d2d2  /tmp/bun.zip' | sha512sum -c -; \
    unzip -q /tmp/bun.zip -d /tmp/bun; \
    install -m 0755 /tmp/bun/bun-linux-x64-musl/bun /usr/local/bin/bun; \
    bun --version; \
    (cd ui && gleam build --target javascript); \
    (cd ui/build/dev/javascript && \
      bun build frontier_ui/frontier_ui.mjs \
        --outfile=../../../../priv/ui/app.js --target=browser --minify)

RUN ERL_FLAGS="+S 1:1" gleam build --target erlang && \
    ERL_FLAGS="+S 1:1" mix compile --warnings-as-errors && \
    ERL_FLAGS="+S 1:1" mix release && \
    test -f _build/prod/rel/frontier_doc/lib/frontier_doc-*/priv/ui/app.js && \
    test -f _build/prod/rel/frontier_doc/lib/frontier_doc-*/priv/ui/potential_guard.js && \
    test "$(find priv/ui -maxdepth 1 -type f -name '*.js' | wc -l)" = "$(find _build/prod/rel/frontier_doc/lib/frontier_doc-*/priv/ui -maxdepth 1 -type f -name '*.js' | wc -l)"

FROM alpine:3.21.2 AS runner
RUN apk add --no-cache libstdc++ openssl ncurses-libs curl bash
WORKDIR /app
ENV MIX_ENV=prod PORT=4000
COPY --from=builder /app/_build/prod/rel/frontier_doc ./
EXPOSE 4000
CMD ["/app/bin/frontier_doc", "start"]
