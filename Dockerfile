# Multi-stage production & demo container for FrontierDoc v51.1+ (Elixir 1.18.2 + Erlang/OTP 27 + Gleam 1.19.2)
FROM hexpm/elixir:1.18.2-erlang-27.2-alpine-3.21.2 AS builder

RUN apk add --no-cache git curl bash python3 tar xz build-base

# Install Gleam 1.19.2 static binary
RUN curl -fsSL https://github.com/gleam-lang/gleam/releases/download/v1.19.2/gleam-v1.19.2-x86_64-unknown-linux-musl.tar.gz \
    | tar -xz -C /usr/local/bin gleam

WORKDIR /app
ENV MIX_ENV=prod

COPY gleam.toml manifest.toml mix.exs mix.lock ./
COPY config ./config
RUN mix local.hex --force && mix local.rebar --force && mix deps.get --only prod

COPY src ./src
COPY lib ./lib
COPY priv ./priv
COPY ui ./ui
COPY test ./test
COPY scripts ./scripts
COPY formal ./formal
COPY SPEC.md AGENTS.md ./

RUN gleam build --target erlang && mix compile --warnings-as-errors && mix release

FROM alpine:3.21.2 AS runner
RUN apk add --no-cache libstdc++ openssl ncurses-libs curl bash
WORKDIR /app
ENV MIX_ENV=prod PORT=4000
COPY --from=builder /app/_build/prod/rel/frontier_doc ./
EXPOSE 4000
CMD ["/app/bin/frontier_doc", "start"]
