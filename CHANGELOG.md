# Changelog

## Unpublished

- Remove a subscription from the socket by its topic when the client completes it, rather than leaving
  it there
- Accept a `Pong` message from the client, which the protocol allows as a one-way heartbeat
- Close the socket with `4400` on a message that isn't JSON
- Close the socket with `4409` when a `Subscribe` reuses the id of an active subscription
- Close the socket with `4408` when the client sends no `ConnectionInit` within
  `connection_init_timeout`, which defaults to 30 seconds
- Pass the `Subscribe` message's `operationName` to Absinthe, to pick the operation in a document with
  several
- Use `Logger.warning/1` rather than the deprecated `Logger.warn/1`
- Default to Elixir's own `JSON` module, rather than Jason. This needs Elixir 1.18 or later
- Require Absinthe 1.7, Phoenix 1.7 and Elixir 1.18
- Run the tests on Bandit
- A socket no longer depends on its schema at compile time, so it isn't recompiled whenever something
  the schema uses changes. A socket without a `:schema` fails to compile, rather than warning
- Document the values `c:Absinthe.GraphqlWS.Socket.handle_init/2` may return, which the code handles
- Build `Absinthe.GraphqlWS.Client` on `Mint.WebSocket` rather than gun. It needs the
  `mint_web_socket` package in the project's dependencies

## 0.3.6

- Update development dependencies
- Update Elixir, Erlang versions for development
- Use internal module for UUID generation, based on `ecto`'s implementation

## 0.3.5

- Update `uuid` library -> `elixir_uuid`
- Fix `c:Absinthe.GraphqlWS.Socket.handle_init/2` docs
- Add examples to README

## 0.3.4

- Add `Absinthe.GraphqlWS.Client`

## 0.3.3

- Documentation fix.

## 0.3.2

- Bug fix: transient task started in the socket uses a name that will not conflict with Task.

## 0.3.1

- Allow configuration of alternate JSON encoder/decoder
  [pull/3](https://github.com/geometerio/absinthe_graphql_ws/pull/3).
- `Jason` is an optional dependency, so must be declared explicitly in the deps of a parent
  application.

## 0.2.2

- Fix error payloads to handle error array from Absinthe [pull/2](https://github.com/geometerio/absinthe_graphql_ws/pull/2)

## 0.2.1

- Logger statements use macros, so that inspect calls only execute when the log level is set to print
  the statement.
- Removes redundant `:queue_exit` message, since Cowboy already closes WebSocket processes when
  `{:close, code, reason}` is sent to a client.

## 0.2.0

- Adds `Ping` handler.
- Adds `c:Absinthe.GraphqlWS.Socket.handle_init/2` for custom handling of `ConnectionInit`.
- Close socket with `44xx` status code on abnormal client request
  - `4429` - Client sends a duplicate `ConnectionInit` message.
  - `4400` - Client sends a `Subscribe` message before `ConnectionInit`.
  - `4400` - Client sends an unexpected message.

## 0.1.1

- Fix incorrect `@spec` on `c:Absinthe.GraphqlWS.Socket.handle_message/2`.

## 0.1.0

- Initial release.
