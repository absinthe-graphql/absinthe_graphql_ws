# Mint.WebSocket is an optional dependency, so the client only exists when it's there
if Code.ensure_loaded?(Mint.WebSocket) do
  defmodule Absinthe.GraphqlWS.Client do
    @moduledoc """
    A client for a server that speaks the graphql-ws protocol, built on `Mint.WebSocket`.
    Add `{:mint_web_socket, "~> 1.0"}` to your dependencies to use it.

        {:ok, client} = Client.start("ws://localhost:4000/graphql")
        {:ok, %{"data" => data}} = Client.query(client, "query { things { name } }")

        # The handler process receives {:subscription, id, payload} for each update
        {:ok, id} = Client.subscribe(client, "subscription { thingChanges { name } }", %{}, self())

        :ok = Client.close(client)
    """

    use GenServer
    alias Absinthe.GraphqlWS.{Util, Uuid}
    require Logger

    defstruct [
      :conn,
      :ref,
      :websocket,
      listeners: %{},
      queries: %{}
    ]

    @doc """
    Connects to the server at `endpoint`, a `ws://` or `wss://` URL, and sends `connection_init`
    with `init_payload`.
    """
    def start(endpoint, init_payload \\ %{}) do
      {:ok, client} = GenServer.start(__MODULE__, endpoint)
      {:ok, %{"type" => "connection_ack"}} = push(client, %{type: "connection_init", payload: init_payload})
      {:ok, client}
    end

    def close(pid) do
      :ok = GenServer.call(pid, :close)
      GenServer.stop(pid, :normal)
    end

    @doc """
    Sends a message as it is. The reply to a message with an `id` is the server's first message
    with that id, and the reply to `connection_init` is `connection_ack`.
    """
    def push(pid, message), do: GenServer.call(pid, {:push, message})

    def query(pid, gql, variables \\ %{}) do
      case GenServer.call(pid, {:query, gql, variables}) do
        {:ok, %{"payload" => payload}} -> {:ok, payload}
        result -> result
      end
    end

    @doc """
    Subscribes, and returns the subscription's id. The `handler` process receives
    `{:subscription, id, payload}` for each update.
    """
    def subscribe(pid, gql, variables, handler) do
      GenServer.call(pid, {:subscribe, gql, variables, handler})
    end

    # Dialyzer on Erlang 29 decides from Mint.WebSocket's types that Mint.WebSocket.new/4 can
    # never succeed, so it flags the code that handles its success. The tests show it does.
    @dialyzer {:nowarn_function, init: 1, upgrade: 3}

    @impl GenServer
    def init(endpoint) do
      uri = URI.parse(endpoint)
      {http_scheme, ws_scheme} = if uri.scheme in ["wss", "https"], do: {:https, :wss}, else: {:http, :ws}
      headers = [{"sec-websocket-protocol", "graphql-transport-ws"}]

      with {:ok, conn} <- Mint.HTTP.connect(http_scheme, uri.host, uri.port, protocols: [:http1]),
           {:ok, conn, ref} <- Mint.WebSocket.upgrade(ws_scheme, conn, uri.path || "/", headers),
           {:ok, conn, websocket, frames_data} <- await_upgrade(conn, ref) do
        case handle_data(%__MODULE__{conn: conn, ref: ref, websocket: websocket}, frames_data) do
          {:ok, state} -> {:ok, state}
          {:stop, reason, _state} -> {:stop, reason}
        end
      else
        {:error, reason} -> {:stop, reason}
        {:error, _conn, reason} -> {:stop, reason}
      end
    end

    @impl GenServer
    def handle_call({:push, %{type: "connection_init"} = message}, from, state) do
      send_and_cache("connection_init", from, message, state)
    end

    def handle_call({:push, %{id: id} = message}, from, state) do
      send_and_cache(id, from, message, state)
    end

    def handle_call({:query, gql, variables}, from, state) do
      id = Uuid.generate()
      send_and_cache(id, from, make_message(id, gql, variables), state)
    end

    def handle_call({:subscribe, gql, variables, handler}, _from, state) do
      id = Uuid.generate()
      state = send_message(state, make_message(id, gql, variables))
      {:reply, {:ok, id}, %{state | listeners: Map.put(state.listeners, id, handler)}}
    end

    def handle_call(:close, _from, state) do
      state = send_frame(state, {:close, 1000, ""})
      {:ok, conn} = Mint.HTTP.close(state.conn)
      {:reply, :ok, %{state | conn: conn}}
    end

    @impl GenServer
    def handle_info(message, state) do
      case Mint.WebSocket.stream(state.conn, message) do
        {:ok, conn, responses} ->
          handle_responses(%{state | conn: conn}, responses)

        {:error, conn, reason, responses} ->
          with {:noreply, state} <- handle_responses(%{state | conn: conn}, responses) do
            {:stop, reason, state}
          end

        :unknown ->
          warn("unhandled handle_info: #{inspect(message)}")
          {:noreply, state}
      end
    end

    defp handle_responses(state, responses) do
      data = for {:data, _ref, data} <- responses, into: "", do: data

      case handle_data(state, data) do
        {:ok, state} -> {:noreply, state}
        {:stop, reason, state} -> {:stop, reason, state}
      end
    end

    defp handle_data(state, ""), do: {:ok, state}

    defp handle_data(state, data) do
      {:ok, websocket, frames} = Mint.WebSocket.decode(state.websocket, data)
      Enum.reduce_while(frames, {:ok, %{state | websocket: websocket}}, &handle_frame/2)
    end

    defp handle_frame({:text, payload}, {:ok, state}) do
      {:cont, {:ok, handle_message(Util.json_library().decode!(payload), state)}}
    end

    # Ping frames are the server's keepalive, which a client answers with a pong frame
    defp handle_frame({:ping, data}, {:ok, state}) do
      {:cont, {:ok, send_frame(state, {:pong, data})}}
    end

    defp handle_frame({:close, code, reason}, {:ok, state}) do
      Enum.each(state.queries, fn {_id, from} -> GenServer.reply(from, {:error, code, reason}) end)
      {:halt, {:stop, :server_closed, %{state | queries: %{}}}}
    end

    defp handle_frame(_frame, acc), do: {:cont, acc}

    defp handle_message(%{"id" => id, "type" => "complete"}, state) do
      %{state | listeners: Map.delete(state.listeners, id), queries: Map.delete(state.queries, id)}
    end

    defp handle_message(%{"id" => id} = message, state) do
      cond do
        Map.has_key?(state.listeners, id) ->
          send(Map.fetch!(state.listeners, id), {:subscription, id, message["payload"]})

        Map.has_key?(state.queries, id) ->
          GenServer.reply(Map.fetch!(state.queries, id), {:ok, message})

        true ->
          warn("message for an unknown id: #{inspect(message)}")
      end

      state
    end

    defp handle_message(%{"type" => "connection_ack"} = message, state) do
      {from, queries} = Map.pop!(state.queries, "connection_init")
      GenServer.reply(from, {:ok, message})
      %{state | queries: queries}
    end

    defp handle_message(message, state) do
      warn("unhandled message: #{inspect(message)}")
      state
    end

    defp make_message(id, gql, variables) do
      %{
        id: id,
        type: "subscribe",
        payload: %{
          query: gql,
          variables: Map.new(variables)
        }
      }
    end

    defp send_and_cache(id, from, message, state) do
      state = send_message(state, message)
      {:noreply, %{state | queries: Map.put(state.queries, id, from)}}
    end

    defp send_message(state, message) do
      send_frame(state, {:text, Util.json_library().encode!(message)})
    end

    defp send_frame(state, frame) do
      {:ok, websocket, data} = Mint.WebSocket.encode(state.websocket, frame)
      {:ok, conn} = Mint.WebSocket.stream_request_body(state.conn, state.ref, data)
      %{state | conn: conn, websocket: websocket}
    end

    # Waits for the server's reply to the upgrade request. Returns any data that arrived after
    # the reply, which holds the server's first frames.
    defp await_upgrade(conn, ref, responses \\ []) do
      receive do
        message ->
          case Mint.WebSocket.stream(conn, message) do
            {:ok, conn, more} ->
              responses = responses ++ more

              if {:done, ref} in responses do
                upgrade(conn, ref, responses)
              else
                await_upgrade(conn, ref, responses)
              end

            {:error, _conn, reason, _responses} ->
              {:error, reason}

            :unknown ->
              await_upgrade(conn, ref, responses)
          end
      after
        5000 -> {:error, :timeout}
      end
    end

    defp upgrade(conn, ref, responses) do
      [status] = for {:status, ^ref, status} <- responses, do: status
      headers = Enum.flat_map(responses, fn response -> response_headers(response, ref) end)
      data = for {:data, ^ref, data} <- responses, into: "", do: data

      case Mint.WebSocket.new(conn, ref, status, headers) do
        {:ok, conn, websocket} -> {:ok, conn, websocket, data}
        {:error, _conn, reason} -> {:error, reason}
      end
    end

    defp response_headers({:headers, ref, headers}, ref), do: headers
    defp response_headers(_response, _ref), do: []

    defp warn(msg), do: Logger.warning("[client@#{inspect(self())}] #{msg}")
  end
end
