defmodule Monty.Runtime.SensorModuleServer do
  @moduledoc """
  One sensor module, one process.

  The process holds the module's state and nothing else: every decision is a
  callback on the pure module (`Monty.Frameworks.Models.AbstractMontyClasses.SensorModule`).
  That split is what lets a sensor module be tested with a plain function call
  and still be supervised, restarted and inspected at runtime.

  The client API below is the only way in. It is deliberately separate from
  the callbacks, so call sites read as `SensorModuleServer.step(server, ...)`
  rather than as raw GenServer messages, and every entry point carries a
  typespec. The server registers itself in `Monty.Runtime.Registry` under
  `{:sensor_module, model_id, id}`: after a restart the name points at the new
  process and no stored pid goes stale.
  """

  use GenServer

  alias Monty.Cmp.{AttentionRegion, Goal, Message}
  alias Monty.Runtime.Registry

  @type id :: atom() | String.t()

  @type spec :: %{
          required(:id) => id(),
          required(:model_id) => id(),
          required(:module) => module(),
          required(:state) => term()
        }

  @type server :: GenServer.server()

  # -- client API -----------------------------------------------------------

  @spec start_link(spec()) :: GenServer.on_start()
  def start_link(%{id: id, model_id: model_id} = spec) do
    GenServer.start_link(__MODULE__, spec, name: Registry.via({:sensor_module, model_id, id}))
  end

  def child_spec(%{id: id, model_id: model_id} = spec) do
    %{
      id: {:sensor_module, model_id, id},
      start: {__MODULE__, :start_link, [spec]},
      restart: :permanent,
      type: :worker
    }
  end

  @doc """
  Records the sensor's pose and turns one observation into a percept.

  One round trip rather than two: `update_state` exists for the module's sake,
  not for the caller's.
  """
  @spec step(server(), map(), map(), Monty.Context.t(), boolean()) :: Message.t() | nil
  def step(server, observation, agent_state, ctx, motor_only? \\ false) do
    GenServer.call(server, {:step, observation, agent_state, ctx, motor_only?}, :infinity)
  end

  @doc """
  Sends one step request and returns before the module answers.

  The request goes straight from the caller's mailbox to the module's, with no
  process in between, so a concurrent round pays one copy of the observation
  per sensor instead of a copy into a worker and then into the module. Await it
  with `await_step/2`.
  """
  @spec request_step(server(), map(), map(), Monty.Context.t(), boolean()) ::
          :gen_server.request_id()
  def request_step(server, observation, agent_state, ctx, motor_only? \\ false) do
    :gen_server.send_request(server, {:step, observation, agent_state, ctx, motor_only?})
  end

  @doc """
  Waits for the answer to `request_step/5`.

  A module that is gone, shutting down, or slower than the deadline answers
  `:timed_out`, which is how the step records it — the same answer as a
  request that never had a process to run in. A module that crashed takes the
  caller down with `{:request_crashed, reason}`: a bug is not a missing
  contribution. On timeout the request is abandoned, so a late reply cannot
  arrive in the caller's mailbox.
  """
  @spec await_step(:gen_server.request_id(), timeout()) :: {:ok, Message.t() | nil} | :timed_out
  def await_step(request, timeout) do
    case :gen_server.receive_response(request, timeout) do
      {:reply, percept} -> {:ok, percept}
      :timeout -> :timed_out
      {:error, {reason, _server}} -> missing_or_crashed(reason)
    end
  end

  defp missing_or_crashed(reason) when reason in [:noproc, :normal, :shutdown], do: :timed_out
  defp missing_or_crashed({:shutdown, _details}), do: :timed_out
  defp missing_or_crashed({:noproc, _details}), do: :timed_out
  defp missing_or_crashed(reason), do: exit({:request_crashed, reason})

  @spec propose_goals(server()) :: [Goal.t()]
  def propose_goals(server), do: GenServer.call(server, :propose_goals, :infinity)

  @spec propose_region(server()) :: AttentionRegion.t()
  def propose_region(server), do: GenServer.call(server, :propose_region, :infinity)

  @spec reset(server()) :: :ok
  def reset(server), do: GenServer.call(server, :reset, :infinity)

  @doc """
  Drops the observations this sensor kept, keeping what it has learnt.

  What a run without episode boundaries asks when the object under the sensor
  changes: Monty's `_reset_modules_buffers`.
  """
  @spec clear_buffers(server()) :: :ok
  def clear_buffers(server), do: GenServer.call(server, :clear_buffers, :infinity)

  @doc "The module's own state, for tests and the run inspector."
  @spec state(server()) :: term()
  def state(server), do: GenServer.call(server, :state, :infinity)

  # -- callbacks ------------------------------------------------------------

  @impl true
  def init(spec) do
    {:ok, %{module: spec.module, state: spec.state, id: spec.id}}
  end

  @impl true
  def handle_call({:step, observation, agent_state, ctx, motor_only?}, _from, server) do
    %{module: module, state: state} = server
    state = module.update_state(agent_state, state)
    {percept, state} = module.step(observation, motor_only?, ctx, state)

    {:reply, percept, %{server | state: state}}
  end

  def handle_call(:propose_goals, _from, server) do
    {goals, state} = server.module.propose_goals(server.state)
    {:reply, goals, %{server | state: state}}
  end

  def handle_call(:propose_region, _from, server) do
    {region, state} = server.module.propose_region(server.state)
    {:reply, region, %{server | state: state}}
  end

  def handle_call(:reset, _from, server) do
    {:reply, :ok, %{server | state: server.module.reset(server.state)}}
  end

  def handle_call(:clear_buffers, _from, server) do
    {:reply, :ok, %{server | state: server.module.clear_buffers(server.state)}}
  end

  def handle_call(:state, _from, server), do: {:reply, server.state, server}
end
