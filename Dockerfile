# Multi-stage production & demo container for FrontierDoc v17 (Elixir 1.18 + Erlang/OTP 27 + Gleam 1.6)
FROM hexpm/elixir:1.18.2-erlang-27.2-alpine-3.21.2 AS builder

RUN apk add --no-cache git curl bash python3 tar xz
# Install Gleam 1.6.3 static binary
RUN curl -fsSL https://github.com/gleam-lang/gleam/releases/download/v1.6.3/gleam-v1.6.3-x86_64-unknown-linux-musl.tar.gz \
    | tar -xz -C /usr/local/bin gleam

WORKDIR /app
ENV MIX_ENV=prod

COPY gleam.toml mix.exs ./
RUN mix local.hex --force && mix local.rebar --force && mix deps.get --only prod

COPY src ./src
COPY lib ./lib
COPY test ./test
COPY scripts ./scripts
COPY formal ./formal
COPY SPEC.md AGENTS.md ./

RUN gleam build --target erlang && mix compile

EXPOSE 4000
CMD ["mix", "run", "--no-halt"]
