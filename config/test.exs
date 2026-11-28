import Config

config :phoenix, :json_library, JSON
config :logger, level: :error

config :absinthe_graphql_ws, Test.Site.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  http: [port: 29_876],
  pubsub_server: Test.Site.EndpointPubSub,
  secret_key_base: String.duplicate("abcdefgh", 8),
  server: true,
  url: [host: "localhost"]
