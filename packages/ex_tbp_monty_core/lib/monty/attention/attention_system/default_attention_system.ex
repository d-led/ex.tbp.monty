defmodule Monty.Attention.AttentionSystem.DefaultAttentionSystem do
  @moduledoc """
  Attention that learns where looking has paid off: Monty's
  `attention/attention_system.py::DefaultAttentionSystem`.

  Each step it turns the sensor's proposed regions into a sparse grid of weights,
  lets the previous grid decay, drops the voxels that have faded to nothing, and
  merges the new grid into the old one. The merged grid is then what the percept
  filter and the goal filter read, so an entry is weighed against everything
  attention has seen, not just against this step's proposal.

  The pipeline, in Monty's order:

      proposed = regions → voxels → one pooled weight per voxel
      step:  decay(grid) → expire
      filter_sm_percepts:  proposed → telemetry → merge(grid, proposed) → telemetry
                           percept_filter(grid, percept) → percepts
      filter_goals:        proposed → telemetry → merge(grid, proposed) → telemetry
                           goal_filter(grid, goals) → goals

  `expire/1` is the part that makes the grid a memory rather than an
  accumulator: a weight whose magnitude has decayed below `1e-6` is dropped, so a
  place that has not been looked at for long enough stops being a voxel at all.
  It runs in `step/1`, before any filtering, so a step's proposals are weighed
  against a grid that is one step older.

  The collaborators — `weight_pooler`, `decay`, `merge`, `goal_filter`,
  `percept_filter` — are functions, which is this port's form of Monty's
  one-method protocols; `new/1` turns a decay value into one for you.
  `telemetry` is a value it threads, because telemetry is the one collaborator
  with state of its own.
  """

  @behaviour Monty.Attention.AttentionSystem

  alias Monty.Attention.{Decay, Filter, VoxelGrid, WeightPooler}

  alias Monty.Attention.AttentionSystem.FilteredGoals
  alias Monty.Attention.Decay.LinearWeightDecay
  alias Monty.Attention.Merge.Union
  alias Monty.Attention.Telemetry.NoopAttentionSystemTelemetry
  alias Monty.Cmp.{AttentionRegion, Goal, Message}

  # Monty's default: a 5 mm voxel, so an attention point can name a part of an
  # object rather than a region of a table.
  @default_voxel_size 0.005

  @weight_expiration_tolerance 1.0e-6

  @enforce_keys [
    :voxel_size,
    :weight_pooler,
    :decay,
    :merge,
    :goal_filter,
    :percept_filter,
    :telemetry,
    :grid
  ]
  defstruct [
    :voxel_size,
    :weight_pooler,
    :decay,
    :merge,
    :goal_filter,
    :percept_filter,
    :telemetry,
    :grid
  ]

  @typedoc """
  A weight pooler: many weights about one voxel in, one weight out.
  """
  @type weight_pooler :: ([number()] -> number())

  @typedoc "A decay: a grid in, the same grid one step closer to zero out."
  @type decay :: (VoxelGrid.t() -> VoxelGrid.t())

  @typedoc "A merge: two grids in, one grid out."
  @type merge :: (VoxelGrid.t(), VoxelGrid.t() -> VoxelGrid.t())

  @typedoc "A goal filter: what attention knows, and the goals, in; goals to pursue, out."
  @type goal_filter :: (VoxelGrid.t(), [Goal.t()] -> [Goal.t()])

  @typedoc "A percept filter: what attention knows, and the percepts, in; percepts to keep, out."
  @type percept_filter :: (VoxelGrid.t(), [Message.t()] -> [Message.t()])

  @type t :: %__MODULE__{
          voxel_size: float(),
          weight_pooler: weight_pooler(),
          decay: decay(),
          merge: merge(),
          goal_filter: goal_filter(),
          percept_filter: percept_filter(),
          telemetry: term(),
          grid: VoxelGrid.t()
        }

  @doc """
  A system that has learned nothing yet.

  Defaults are Monty's: 5 mm voxels, `negative_priority_max_pool`, linear decay at
  Monty's default rate, `Union`, `HardFilter` for goals, `NoopFilter` for
  percepts, and telemetry that records nothing.
  """
  @spec new(keyword()) :: t()
  def new(options \\ []) do
    voxel_size = Keyword.get(options, :voxel_size, @default_voxel_size)

    %__MODULE__{
      voxel_size: voxel_size,
      weight_pooler:
        Keyword.get(options, :weight_pooler, &WeightPooler.negative_priority_max_pool/1),
      decay: options |> Keyword.get(:decay, default_decay()) |> as_decay(),
      merge: Keyword.get(options, :merge, &Union.merge/2),
      goal_filter: Keyword.get(options, :goal_filter, &Filter.HardFilter.filter/2),
      percept_filter: Keyword.get(options, :percept_filter, &Filter.NoopFilter.filter/2),
      telemetry: Keyword.get(options, :telemetry, %NoopAttentionSystemTelemetry{}),
      grid: VoxelGrid.empty(voxel_size)
    }
  end

  defp default_decay,
    do: %LinearWeightDecay{rate: Decay.default_linear_weight_decay_rate()}

  # Monty's bound `__call__`: a decay value becomes a function of one grid.
  defp as_decay(%module{} = decay), do: fn grid -> module.decay(decay, grid) end
  defp as_decay(decay) when is_function(decay, 1), do: decay

  @doc "The weight magnitude below which a voxel is dropped from the grid."
  @spec weight_expiration_tolerance() :: float()
  def weight_expiration_tolerance, do: @weight_expiration_tolerance

  @doc """
  Decay the grid and drop the voxels that have faded, before anything is
  filtered.
  """
  @impl Monty.Attention.AttentionSystem
  def step(%__MODULE__{} = system) do
    %{system | grid: system.grid |> system.decay.() |> expire()}
  end

  @doc """
  Learn where the sensors looked, and keep the percepts the percept filter
  accepts.

  The filter runs after the merge, so a percept is weighed against the memory
  including this step's proposals; a sensor module whose percept is filtered out
  is removed from the map.
  """
  @impl Monty.Attention.AttentionSystem
  def filter_sm_percepts(%__MODULE__{} = system, sm_percepts, regions) do
    proposed = attention_grid(system, regions)
    telemetry = record(system.telemetry, :proposed_grid, proposed)

    grid = system.merge.(system.grid, proposed)
    system = %{system | grid: grid, telemetry: record(telemetry, :grid, grid)}

    {system, filter_percept_map(system, sm_percepts)}
  end

  defp filter_percept_map(%__MODULE__{} = system, percepts_by_sender) do
    Enum.reduce(percepts_by_sender, %{}, fn {sender_id, percept}, kept_by_sender ->
      case system.percept_filter.(system.grid, [percept]) do
        [] -> kept_by_sender
        [kept | _rest] -> Map.put(kept_by_sender, sender_id, kept)
      end
    end)
  end

  @doc """
  Learn where the sensors looked, and say which goals survive.

  Answers the system to use next step plus the goals worth pursuing, grouped by
  sender. The goals go through the goal filter after the merge, so they are
  judged against the memory including this step's proposals; a sender whose
  goals are all filtered out is removed from the map.
  """
  @impl Monty.Attention.AttentionSystem
  def filter_goals(%__MODULE__{} = system, sm_goals, lm_goals, regions) do
    proposed = attention_grid(system, regions)
    telemetry = record(system.telemetry, :proposed_grid, proposed)

    grid = system.merge.(system.grid, proposed)
    system = %{system | grid: grid, telemetry: record(telemetry, :grid, grid)}

    filtered = %FilteredGoals{
      sm_goals: filter_goal_map(system, sm_goals),
      lm_goals: filter_goal_map(system, lm_goals)
    }

    {system, filtered}
  end

  defp filter_goal_map(%__MODULE__{} = system, goals_by_sender) do
    Enum.reduce(goals_by_sender, %{}, fn {sender_id, goals}, kept_by_sender ->
      case system.goal_filter.(system.grid, Enum.to_list(goals)) do
        [] -> kept_by_sender
        kept -> Map.put(kept_by_sender, sender_id, kept)
      end
    end)
  end

  @doc "Forget every voxel and everything the telemetry recorded."
  @impl Monty.Attention.AttentionSystem
  def reset(%__MODULE__{} = system) do
    %{
      system
      | grid: VoxelGrid.empty(system.voxel_size),
        telemetry: record(system.telemetry, :reset)
    }
  end

  @doc "The grid attention has built, and what the telemetry recorded."
  @impl Monty.Attention.AttentionSystem
  def state_dict(%__MODULE__{} = system) do
    %{grid: system.grid, telemetry: record(system.telemetry, :state_dict)}
  end

  @doc """
  The grid without the voxels whose weight has faded below the tolerance.

  A weight whose magnitude is under `1e-6` says nothing worth remembering, and
  keeping it would keep the grid growing forever.
  """
  @spec expire(VoxelGrid.t()) :: VoxelGrid.t()
  def expire(%VoxelGrid{} = grid) do
    remembered =
      grid.weights
      |> Enum.reject(fn {_voxel, weight} -> abs(weight) < @weight_expiration_tolerance end)
      |> Map.new()

    %{grid | weights: remembered}
  end

  # Monty's `_voxelize_attention_regions`: the regions as one grid, one pooled
  # weight per voxel.
  defp attention_grid(%__MODULE__{voxel_size: voxel_size} = system, regions) do
    region = AttentionRegion.concat(regions)

    if region.locations == [] do
      VoxelGrid.empty(voxel_size)
    else
      {voxels, weights} =
        voxel_size
        |> VoxelGrid.voxelize_and_bin_points(region.locations, region.weights)
        |> pool(system.weight_pooler)
        |> Enum.unzip()

      VoxelGrid.new(voxel_size, voxels, weights)
    end
  end

  # Monty's `_pool_weights`: a group per voxel, aggregated by the pooler. Sorted by
  # voxel, which is what pandas' groupby does and what makes a grid reproducible.
  defp pool(pairs, weight_pooler) do
    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {voxel, weights} -> {voxel, weight_pooler.(weights)} end)
  end

  defp record(telemetry, event), do: apply(telemetry.__struct__, event, [telemetry])
  defp record(telemetry, event, grid), do: apply(telemetry.__struct__, event, [telemetry, grid])
end
