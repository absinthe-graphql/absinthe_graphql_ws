defmodule AbsintheGraphqlWS.MixProject do
  use Mix.Project

  @version "0.3.6"
  def project do
    [
      app: :absinthe_graphql_ws,
      deps: deps(),
      description: "Add graphql-ws websocket transport for Absinthe",
      dialyzer: dialyzer(),
      docs: docs(),
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      homepage_url: "https://github.com/absinthe-graphql/absinthe_graphql_ws",
      name: "AbsintheGrahqlWS",
      package: package(),
      source_url: "https://github.com/absinthe-graphql/absinthe_graphql_ws",
      start_permanent: Mix.env() == :prod,
      version: @version
    ]
  end

  def cli do
    [preferred_envs: [credo: :test, dialyzer: :test]]
  end

  def application do
    [
      extra_applications: [:crypto, :logger]
    ]
  end

  defp deps do
    [
      {:absinthe, "~> 1.7"},
      {:absinthe_phoenix, "~> 2.0"},
      {:bandit, "~> 1.5", only: :test},
      {:benchee, "~> 1.3", only: :bench},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:eljiffy, "~> 1.3", only: :bench},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:jason, "~> 1.4", optional: true},
      {:markdown_formatter, "~> 0.6", only: :dev, runtime: false},
      {:mint_web_socket, "~> 1.0", optional: true},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:phoenix, "~> 1.7"}
    ]
  end

  defp dialyzer do
    [
      plt_add_apps: [:ex_unit, :mix],
      plt_add_deps: :app_tree,
      plt_file: {:no_warn, "priv/plts/dialyzer.plt"}
    ]
  end

  defp docs do
    [
      extras: [
        "guides/overview.md",
        "guides/installation.md",
        "guides/benchmarks.md",
        "guides/changelog.md",
        "README.md"
      ],
      groups_for_modules: docs_module_groups(),
      main: "overview",
      source_ref: "v#{@version}"
    ]
  end

  defp docs_module_groups do
    [
      Socket: [
        Absinthe.GraphqlWS.Socket,
        Absinthe.GraphqlWS.Transport,
        Absinthe.GraphqlWS.Util
      ],
      Messages: [
        Absinthe.GraphqlWS.Message.ConnectionAck,
        Absinthe.GraphqlWS.Message.Complete,
        Absinthe.GraphqlWS.Message.Error,
        Absinthe.GraphqlWS.Message.Next,
        Absinthe.GraphqlWS.Message.Pong
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp package do
    [
      licenses: ["MIT", "Apache-2.0"],
      maintainers: ["Geometer"],
      links: %{"GitHub" => "https://github.com/absinthe-graphql/absinthe_graphql_ws"}
    ]
  end
end
