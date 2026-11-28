defmodule Absinthe.GraphqlWS.SocketTest do
  use ExUnit.Case

  defp setup_client(_context) do
    assert {:ok, client} = Test.Client.start()
    on_exit(fn -> Test.Client.close(client) end)
    [client: client]
  end

  def send_connection_init(%{client: client}) do
    :ok = Test.Client.push(client, %{type: "connection_init"})

    assert_json_received(client, %{"type" => "connection_ack", "payload" => %{}})

    :ok
  end

  def assert_connected(client) do
    assert Test.Client.connected?(client)
  end

  def assert_socket_closed(client, code, payload) do
    assert {:ok, [{:close, ^code, ^payload}]} = Test.Client.get_new_replies(client)

    Test.Retry.retry_for(5000, fn ->
      refute Test.Client.connected?(client)
    end)
  end

  defp assert_json_received(client, payload) do
    assert {:ok, [{:text, json}]} = Test.Client.get_new_replies(client)
    # Compared decoded, as the order of the keys in the JSON isn't fixed
    assert JSON.decode!(json) == payload
  end

  describe "initialization" do
    test "starts and stops" do
      assert {:ok, client} = Test.Client.start()
      Test.Client.close(client)
    end
  end

  describe "use Absinthe.GraphqlWS.Socket" do
    test "requires a schema" do
      assert_raise ArgumentError, ~r/must specify `:schema`/, fn ->
        Code.compile_string("""
        defmodule Test.SocketWithoutSchema do
          use Absinthe.GraphqlWS.Socket
        end
        """)
      end
    end
  end

  describe "on ConnectionInit" do
    setup :setup_client

    test "replies with ConnectionAck", %{client: client} do
      :ok = Test.Client.push(client, %{type: "connection_init"})

      assert_json_received(client, %{
        "payload" => %{},
        "type" => "connection_ack"
      })
    end

    test "closes the socket with an error if received multiple times", %{client: client} do
      :ok = Test.Client.push(client, %{type: "connection_init"})
      assert {:ok, [{:text, _}]} = Test.Client.get_new_replies(client)

      assert_connected(client)

      :ok = Test.Client.push(client, %{type: "connection_init"})
      assert_socket_closed(client, 4429, "Too many initialisation requests")
    end
  end

  describe "without a ConnectionInit" do
    test "closes the socket with 4408 once the timeout passes" do
      assert {:ok, client} = Test.Client.start(Test.Site.Endpoint.short_init_timeout_socket())
      on_exit(fn -> Test.Client.close(client) end)

      assert_socket_closed(client, 4408, "Connection initialisation timeout")
    end

    test "keeps the socket open after the timeout once ConnectionInit was sent" do
      assert {:ok, client} = Test.Client.start(Test.Site.Endpoint.short_init_timeout_socket())
      on_exit(fn -> Test.Client.close(client) end)
      send_connection_init(%{client: client})

      Process.sleep(200)

      :ok = Test.Client.push(client, %{type: "ping"})
      assert_json_received(client, %{"type" => "pong", "payload" => %{}})
    end
  end

  describe "on a message that isn't JSON" do
    setup [:setup_client, :send_connection_init]

    test "closes the socket with 4400", %{client: client} do
      :ok = Test.Client.push_text(client, "not json")
      assert_socket_closed(client, 4400, "Invalid message received")
    end
  end

  describe "on Pong" do
    setup [:setup_client, :send_connection_init]

    test "keeps the socket open, as a client may send one as a heartbeat", %{client: client} do
      :ok = Test.Client.push(client, %{type: "pong"})
      assert {:ok, []} = Test.Client.get_new_replies(client)

      :ok = Test.Client.push(client, %{type: "ping"})
      assert_json_received(client, %{"type" => "pong", "payload" => %{}})
    end
  end

  describe "on Ping" do
    setup [:setup_client, :send_connection_init]

    test "replies with Pong", %{client: client} do
      :ok = Test.Client.push(client, %{type: "ping", payload: %{}})

      assert_json_received(client, %{
        "payload" => %{},
        "type" => "pong"
      })
    end
  end

  describe "on message receipt that does not follow the spec" do
    setup [:setup_client, :send_connection_init]

    test "closes the socket with 4400", %{client: client} do
      :ok = Test.Client.push(client, %{type: "made_up"})
      assert_socket_closed(client, 4400, "Unhandled message from client")
    end
  end

  describe "on Subscribe if ConnectionInit has not been sent" do
    setup :setup_client

    test "closes the socket with 4400", %{client: client} do
      id = "query-before-init"

      query = """
      query {
        things {
          name
        }
      }
      """

      :ok = Test.Client.push(client, %{id: id, type: "subscribe", payload: %{query: query}})
      assert_socket_closed(client, 4400, "Subscribe message received before ConnectionInit")
    end
  end

  describe "on Subscribe with a query" do
    setup [:setup_client, :send_connection_init]

    test "passes the query to Absinthe and responds with Next + Complete", %{client: client} do
      id = "simple query"

      query = """
      query {
        things {
          name
        }
      }
      """

      :ok = Test.Client.push(client, %{id: id, type: "subscribe", payload: %{query: query}})

      assert_json_received(client, %{
        "payload" => %{
          "data" => %{
            "things" => [
              %{"name" => "one"},
              %{"name" => "two"}
            ]
          }
        },
        "type" => "next",
        "id" => id
      })

      assert_json_received(client, %{
        "payload" => %{},
        "type" => "complete",
        "id" => id
      })
    end
  end

  describe "on Subscribe with a document of several operations" do
    setup [:setup_client, :send_connection_init]

    test "runs the operation named by operationName", %{client: client} do
      id = "named-operation"

      query = """
      query One {
        thing(name: "one") {
          name
        }
      }

      query Two {
        thing(name: "two") {
          name
        }
      }
      """

      :ok =
        Test.Client.push(client, %{
          id: id,
          type: "subscribe",
          payload: %{query: query, operationName: "Two"}
        })

      assert_json_received(client, %{
        "payload" => %{"data" => %{"thing" => %{"name" => "two"}}},
        "type" => "next",
        "id" => id
      })
    end
  end

  describe "on Subscribe with a mutation" do
    setup [:setup_client, :send_connection_init]

    test "passes variables to Absinthe", %{client: client} do
      id = "mutation-with-variables"

      :ok =
        Test.Client.push(client, %{
          id: id,
          type: "subscribe",
          payload: %{
            query: """
            mutation ChangeThing($id: Int! $name: String!) {
              change_thing(id: $id, name: $name) {
                id
                name
              }
            }
            """,
            variables: %{id: 1, name: "another one"}
          }
        })

      assert_json_received(client, %{
        "payload" => %{
          "data" => %{
            "change_thing" => %{"id" => 1, "name" => "another one"}
          }
        },
        "type" => "next",
        "id" => id
      })

      assert_json_received(client, %{
        "payload" => %{},
        "type" => "complete",
        "id" => id
      })
    end
  end

  describe "on Subscribe with a subscription" do
    setup [:setup_client, :send_connection_init]

    test "pushes Next messages for the subscription topic, as they are published", %{client: client} do
      id = "subscription"

      :ok =
        Test.Client.push(client, %{
          id: id,
          type: "subscribe",
          payload: %{
            query: """
            subscription ThingChanges($id: Int!) {
              thing_changes(id: $id) {
                id
                name
              }
            }
            """,
            variables: %{id: 2}
          }
        })

      assert {:ok, []} = Test.Client.get_new_replies(client)

      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "blue"}, thing_changes: "2")

      assert_json_received(client, %{
        "payload" => %{
          "data" => %{"thing_changes" => %{"id" => 2, "name" => "blue"}}
        },
        "type" => "next",
        "id" => id
      })

      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "fun"}, thing_changes: "1")

      assert {:ok, []} = Test.Client.get_new_replies(client)
    end

    test "stops a subscription when client sends a Complete", %{client: client} do
      id = "subscription-to-be-cancelled"

      :ok =
        Test.Client.push(client, %{
          id: id,
          type: "subscribe",
          payload: %{
            query: """
            subscription ThingChanges($id: Int!) {
              thing_changes(id: $id) {
                id
                name
              }
            }
            """,
            variables: %{id: 2}
          }
        })

      assert {:ok, []} = Test.Client.get_new_replies(client)
      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "blue"}, thing_changes: "2")

      assert_json_received(client, %{
        "payload" => %{
          "data" => %{"thing_changes" => %{"id" => 2, "name" => "blue"}}
        },
        "type" => "next",
        "id" => id
      })

      :ok = Test.Client.push(client, %{id: id, type: "complete"})
      assert {:ok, []} = Test.Client.get_new_replies(client)

      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "true"}, thing_changes: "2")
      assert {:ok, []} = Test.Client.get_new_replies(client)
    end

    test "closes the socket with 4409 when the id is already subscribed", %{client: client} do
      id = "subscribed-twice"

      message = %{
        id: id,
        type: "subscribe",
        payload: %{
          query: """
          subscription ThingChanges($id: Int!) {
            thing_changes(id: $id) {
              id
              name
            }
          }
          """,
          variables: %{id: 2}
        }
      }

      :ok = Test.Client.push(client, message)
      assert {:ok, []} = Test.Client.get_new_replies(client)

      :ok = Test.Client.push(client, message)
      assert_socket_closed(client, 4409, "Subscriber for subscribed-twice already exists")
    end

    test "lets the client reuse an id once it has completed that subscription", %{client: client} do
      id = "subscribed-again"

      message = %{
        id: id,
        type: "subscribe",
        payload: %{
          query: """
          subscription ThingChanges($id: Int!) {
            thing_changes(id: $id) {
              id
              name
            }
          }
          """,
          variables: %{id: 2}
        }
      }

      :ok = Test.Client.push(client, message)
      :ok = Test.Client.push(client, %{id: id, type: "complete"})
      :ok = Test.Client.push(client, message)
      assert {:ok, []} = Test.Client.get_new_replies(client)

      Absinthe.Subscription.publish(Test.Site.Endpoint, %{name: "blue"}, thing_changes: "2")

      assert_json_received(client, %{
        "payload" => %{
          "data" => %{"thing_changes" => %{"id" => 2, "name" => "blue"}}
        },
        "type" => "next",
        "id" => id
      })
    end

    test "correct error payload for subscription failure", %{client: client} do
      id = "subscription-with-error"

      :ok =
        Test.Client.push(client, %{
          id: id,
          type: "subscribe",
          payload: %{
            query: """
            subscription HandleError {
              handleError {
                id
                name
              }
            }
            """
          }
        })

      assert_json_received(
        client,
        %{
          "id" => "subscription-with-error",
          "payload" => [%{"locations" => [%{"column" => 3, "line" => 2}], "message" => "subscribe error"}],
          "type" => "error"
        }
      )
    end
  end

  describe "handle_message callbacks" do
    setup [:setup_client, :send_connection_init]

    test "are called when the socket receives &handle_info/2 with a message not caught by graphql-ws", %{client: client} do
      id = "handle-message-callback"

      Test.Site.TestPubSub.subscribe(:handle_message_callback)

      :ok =
        Test.Client.push(client, %{
          id: id,
          type: "subscribe",
          payload: %{
            query: """
            subscription HandleMessage($subscriptionParam: String!) {
              handle_message(subscriptionParam: $subscriptionParam)
            }
            """,
            variables: %{subscriptionParam: "boo"}
          }
        })

      assert {:ok, []} = Test.Client.get_new_replies(client)

      assert_receive({:subscription, %{}} = reply)
      assert reply == {:subscription, %{subscription_param: "boo"}}
    end
  end
end
