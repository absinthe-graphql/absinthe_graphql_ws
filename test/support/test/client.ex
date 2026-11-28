defmodule Test.Client do
  @moduledoc """
  A raw websocket client for the tests, which sends and receives the protocol's messages as
  they are, so the tests can check exactly what the server does.
  """

  use GenServer
  require Logger

  defstruct [
    :conn,
    :ref,
    :websocket,
    :caller,
    :timeout_ref,
    connected?: false,
    reply_buffer: []
  ]

  def start(path \\ Test.Site.Endpoint.socket()), do: GenServer.start(__MODULE__, path)
  def start_link(path \\ Test.Site.Endpoint.socket()), do: GenServer.start_link(__MODULE__, path)

  def close(pid) do
    :ok = GenServer.call(pid, :close)
    GenServer.stop(pid, :normal)
  end

  def connected?(pid), do: GenServer.call(pid, :get_connected)

  # Returns the frames received since the last call, in the order they arrived. Waits up to a
  # second for one if none has arrived yet.
  def get_new_replies(pid), do: GenServer.call(pid, :get_new_replies, 5000)

  def push(pid, message), do: GenServer.call(pid, {:push, JSON.encode!(message)})

  # Sends the text as it is, without encoding it as JSON
  def push_text(pid, text), do: GenServer.call(pid, {:push, text})

  # Dialyzer on Erlang 29 decides from Mint.WebSocket's types that Mint.WebSocket.new/4 can never
  # succeed, so it flags the code that handles its success. The tests show it does.
  @dialyzer {:nowarn_function, init: 1, await_upgrade: 2, await_upgrade: 3}

  @impl GenServer
  def init(path) do
    headers = [{"sec-websocket-protocol", "graphql-transport-ws"}]

    with {:ok, conn} <- Mint.HTTP.connect(:http, Test.Site.host(), Test.Site.port(), protocols: [:http1]),
         {:ok, conn, ref} <- Mint.WebSocket.upgrade(:ws, conn, path, headers),
         {:ok, conn, websocket} <- await_upgrade(conn, ref) do
      {:ok, %__MODULE__{conn: conn, ref: ref, websocket: websocket, connected?: true}}
    else
      {:error, reason} -> {:stop, reason}
      {:error, _conn, reason} -> {:stop, reason}
    end
  end

  @impl GenServer
  def handle_call(:get_connected, _from, state), do: {:reply, state.connected?, state}

  def handle_call(:get_new_replies, from, %{caller: nil} = state) do
    if state.reply_buffer == [] do
      timeout_ref = Process.send_after(self(), :get_replies_timeout, 1000)
      {:noreply, %{state | caller: from, timeout_ref: timeout_ref}}
    else
      {:reply, {:ok, Enum.reverse(state.reply_buffer)}, %{state | reply_buffer: []}}
    end
  end

  def handle_call({:push, text}, _from, state) do
    {:reply, :ok, send_frame(state, {:text, text})}
  end

  def handle_call(:close, _from, state) do
    if state.connected?, do: Mint.HTTP.close(state.conn)
    {:reply, :ok, %{state | connected?: false}}
  end

  @impl GenServer
  def handle_info(:get_replies_timeout, %{caller: caller} = state) when not is_nil(caller) do
    GenServer.reply(caller, {:ok, Enum.reverse(state.reply_buffer)})
    {:noreply, %{state | caller: nil, reply_buffer: [], timeout_ref: nil}}
  end

  def handle_info(message, state) do
    case Mint.WebSocket.stream(state.conn, message) do
      {:ok, conn, responses} ->
        {:noreply, handle_responses(%{state | conn: conn}, responses)}

      # The server closed the connection
      {:error, conn, _reason, responses} ->
        state = handle_responses(%{state | conn: conn}, responses)
        {:noreply, %{state | connected?: false}}

      :unknown ->
        Logger.warning("[client@#{inspect(self())}] unhandled handle_info: #{inspect(message)}")
        {:noreply, state}
    end
  end

  defp handle_responses(state, responses) do
    Enum.reduce(responses, state, fn
      {:data, _ref, data}, state ->
        {:ok, websocket, frames} = Mint.WebSocket.decode(state.websocket, data)
        Enum.reduce(frames, %{state | websocket: websocket}, &receive_frame/2)

      _response, state ->
        state
    end)
  end

  # Ping frames are the server's keepalive, which a client answers with a pong frame
  defp receive_frame({:ping, data}, state), do: send_frame(state, {:pong, data})

  defp receive_frame(frame, %{caller: caller} = state) when not is_nil(caller) do
    Process.cancel_timer(state.timeout_ref)
    GenServer.reply(caller, {:ok, Enum.reverse([frame | state.reply_buffer])})
    %{state | caller: nil, reply_buffer: [], timeout_ref: nil}
  end

  defp receive_frame(frame, state) do
    %{state | reply_buffer: [frame | state.reply_buffer]}
  end

  defp send_frame(state, frame) do
    {:ok, websocket, data} = Mint.WebSocket.encode(state.websocket, frame)
    {:ok, conn} = Mint.WebSocket.stream_request_body(state.conn, state.ref, data)
    %{state | conn: conn, websocket: websocket}
  end

  # Waits for the server's reply to the upgrade request. A refusal is `{:error, status}`.
  defp await_upgrade(conn, ref, responses \\ []) do
    receive do
      message ->
        {:ok, conn, more} = Mint.WebSocket.stream(conn, message)
        responses = responses ++ more

        if {:done, ref} in responses do
          [status] = for {:status, ^ref, status} <- responses, do: status
          headers = Enum.flat_map(responses, fn response -> response_headers(response, ref) end)

          case Mint.WebSocket.new(conn, ref, status, headers) do
            {:ok, conn, websocket} -> {:ok, conn, websocket}
            {:error, _conn, _reason} -> {:error, status}
          end
        else
          await_upgrade(conn, ref, responses)
        end
    after
      5000 -> {:error, :timeout}
    end
  end

  defp response_headers({:headers, ref, headers}, ref), do: headers
  defp response_headers(_response, _ref), do: []
end
