defmodule Absinthe.GraphqlWS.ClientTest do
  # Not async, as the tests share the test site's server
  use ExUnit.Case
  alias Absinthe.GraphqlWS.Client

  @things_query """
  query {
    things {
      id
      name
    }
  }
  """

  describe "start" do
    test "connects and is acknowledged" do
      assert {:ok, client} = Client.start(Test.Site.socket_url())
      assert :ok = Client.close(client)
    end

    test "returns the close code when the server closes the socket" do
      {:ok, client} = Client.start(Test.Site.socket_url())
      ref = Process.monitor(client)

      ExUnit.CaptureLog.capture_log(fn ->
        assert {:error, 4429, "Too many initialisation requests"} = Client.push(client, %{type: "connection_init", payload: %{}})
        assert_receive({:DOWN, ^ref, :process, _object, :server_closed})
      end)
    end
  end

  describe "query" do
    setup do
      {:ok, client} = Client.start(Test.Site.socket_url())
      on_exit(fn -> if Process.alive?(client), do: Client.close(client) end)
      [client: client]
    end

    test "returns the data you asked for", %{client: client} do
      assert {:ok, %{"data" => %{"things" => [%{"id" => 1, "name" => "one"}, %{"id" => 2, "name" => "two"}]}}} =
               Client.query(client, @things_query)
    end

    test "passes the variables", %{client: client} do
      gql = """
      query Thing($name: String!) {
        thing(name: $name) {
          name
        }
      }
      """

      assert {:ok, %{"data" => %{"thing" => %{"name" => "two"}}}} = Client.query(client, gql, %{name: "two"})
    end

    test "returns errors when there is a problem", %{client: client} do
      gql = """
      mutation ChangeThing($id: Int! $name: String!) {
        change_thing(id: $id, name: $name) {
          id
          name
        }
      }
      """

      assert {:ok,
              [
                %{"locations" => [%{"column" => 16, "line" => 2}], "message" => "In argument \"id\": Expected type \"Int!\", found null."},
                %{"locations" => [%{"column" => 25, "line" => 2}], "message" => "In argument \"name\": Expected type \"String!\", found null."},
                %{"locations" => [%{"column" => 22, "line" => 1}], "message" => "Variable \"id\": Expected non-null, found null."},
                %{"locations" => [%{"column" => 32, "line" => 1}], "message" => "Variable \"name\": Expected non-null, found null."}
              ]} = Client.query(client, gql)
    end

    test "answers several queries in a row", %{client: client} do
      assert {:ok, %{"data" => %{"things" => [_, _]}}} = Client.query(client, @things_query)
      assert {:ok, %{"data" => %{"things" => [_, _]}}} = Client.query(client, @things_query)
    end
  end

  describe "subscribe" do
    setup do
      {:ok, client} = Client.start(Test.Site.socket_url())
      on_exit(fn -> if Process.alive?(client), do: Client.close(client) end)
      [client: client]
    end

    test "sends each update to the handler", %{client: client} do
      gql = """
      subscription ThingChanges($id: Int!) {
        thing_changes(id: $id) {
          id
          name
        }
      }
      """

      assert {:ok, id} = Client.subscribe(client, gql, %{id: 2}, self())

      # The server handles a socket's messages in order, so the subscription is registered once
      # a later query is answered
      {:ok, _} = Client.query(client, @things_query)

      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "blue"}, thing_changes: "2")
      assert_receive {:subscription, ^id, %{"data" => %{"thing_changes" => %{"id" => 2, "name" => "blue"}}}}

      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "green"}, thing_changes: "2")
      assert_receive {:subscription, ^id, %{"data" => %{"thing_changes" => %{"id" => 2, "name" => "green"}}}}
    end
  end
end
