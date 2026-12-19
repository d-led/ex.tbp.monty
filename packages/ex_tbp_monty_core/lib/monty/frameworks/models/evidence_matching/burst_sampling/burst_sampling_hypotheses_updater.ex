defmodule Monty.Frameworks.Models.EvidenceMatching.BurstSampling.BurstSamplingHypothesesUpdater do
  @moduledoc """
  Which hypotheses survive a step, and which new ones are worth trying.

  Mirrors
  `tbp/monty/frameworks/models/evidence_matching/burst_sampling.py::BurstSamplingHypothesesUpdater`,
  the sampling strategy Monty's evidence matching actually runs.

  The idea: when evidence stops moving, one more observation of the same
  hypotheses will not settle anything. So when the largest evidence slope falls
  to `burst_trigger_slope` or below — and no burst is already running — the
  updater spends `sampling_burst_duration` steps sampling fresh hypotheses
  around the best-matching nodes, and drops the ones whose evidence is falling
  faster than `deletion_trigger_slope`. A burst therefore explores without
  simply growing the hypothesis space.

  ## Two passes, both deterministic

    * **existing** hypotheses are filtered by slope, never sampled randomly, so
      two runs of an episode keep the same ones;
    * **new** hypotheses come from the top `count ÷ rotations_per_node` nodes by
      *this* observation's feature evidence, each tried with every rotation the
      sensed pose allows.

  A new hypothesis starts with its feature evidence and `possible?: false`: it
  has earned nothing yet, but it is the alternative the burst exists to try.
  """

  @behaviour Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater

  alias ExTbpMonty.Core.MatcherNif
  alias Monty.Frameworks.Models.EvidenceMatching.Channels
  alias Monty.Frameworks.Models.EvidenceMatching.EvidenceSlopeTracker
  alias Monty.Frameworks.Models.EvidenceMatching.EvidenceSlopeTracker.HypothesesSelection

  alias Monty.Frameworks.Models.EvidenceMatching.FeatureEvidence.Scorer.DefaultFeatureEvidenceScorer
  alias Monty.Frameworks.Models.EvidenceMatching.Hypotheses
  alias Monty.Frameworks.Models.EvidenceMatching.HypothesesDisplacer
  alias Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  alias Monty.Frameworks.Models.EvidenceMatching.LearningModule.InvalidEvidenceThresholdConfig
  alias Monty.Frameworks.Models.EvidenceMatching.PoseKind
  alias Monty.Frameworks.Models.GraphMatching.GraphMemory
  alias Monty.Frameworks.Utils.GraphMatchingUtils
  alias Monty.Frameworks.Utils.SpatialArithmetics
  alias Monty.Geometry.{OrientationMatrix, SurfacePoseVectors}
  alias Monty.Trace

  defstruct graph_memory: nil,
            displacer: nil,
            scorer: nil,
            initial_possible_poses: nil,
            umbilical_num_poses: 8,
            sampling_multiplier: 0.4,
            burst_trigger_slope: 1.0,
            sampling_burst_duration: 5,
            deletion_trigger_slope: 0.5,
            # Monty's `include_telemetry`, `False`: the whole hypothesis space
            # of every object — ages, slopes, added and removed ids — is one
            # number per hypothesis and nothing a step decides, so it is only
            # assembled when an experiment asks for it.
            include_telemetry: false,
            sampling_burst_steps: 0,
            evidence_slope_trackers: %{},
            # `nil` until a step has measured one; Monty's -inf, which no BEAM
            # float can hold.
            max_slope: nil

  @type t :: %__MODULE__{}

  @doc """
  An updater over `memory`.

  `:sampling_multiplier` is how many hypotheses per node a burst draws.
  `:initial_possible_poses` is `nil` for informed sampling — align each node's
  stored pose with what was sensed — or a list of 3×3 pose matrices for fixed
  poses. `:include_telemetry` is Monty's flag and Monty's default: `false`,
  because the whole hypothesis space of every object is what an analysis asks
  for, not what a step needs.
  """
  @spec new(GraphMemory.t(), keyword()) :: t()
  def new(%GraphMemory{} = memory, options) do
    threshold_config = Keyword.get(options, :evidence_threshold_config, "all")
    ensure_accepts_threshold!(threshold_config)

    multiplier = Keyword.get(options, :sampling_multiplier, 0.4)

    # Monty's constructor refuses this rather than carrying it: a negative
    # multiplier asks a burst for a negative number of hypotheses, and the
    # count is what decides how much of the space a burst explores.
    if multiplier < 0 do
      raise ArgumentError, "sampling_multiplier should be >= 0, got #{multiplier}"
    end

    %__MODULE__{
      graph_memory: memory,
      displacer: Keyword.fetch!(options, :displacer),
      scorer: Keyword.fetch!(options, :scorer),
      initial_possible_poses: Keyword.get(options, :initial_possible_poses),
      umbilical_num_poses: Keyword.get(options, :umbilical_num_poses, 8),
      sampling_multiplier: multiplier,
      burst_trigger_slope: Keyword.get(options, :burst_trigger_slope, 1.0),
      sampling_burst_duration: Keyword.get(options, :sampling_burst_duration, 5),
      deletion_trigger_slope: Keyword.get(options, :deletion_trigger_slope, 0.5),
      include_telemetry: Keyword.get(options, :include_telemetry, false)
    }
  end

  # Monty's burst sampler accepts only "all": hypotheses with decreasing
  # evidence are deleted rather than excluded from updating, so another rule
  # would describe a search this updater does not run.
  defp ensure_accepts_threshold!("all"), do: :ok

  defp ensure_accepts_threshold!(config) do
    raise InvalidEvidenceThresholdConfig,
      config: config,
      message:
        "evidence_threshold_config must be 'all' for BurstSamplingHypothesesUpdater, " <>
          "got #{inspect(config)}"
  end

  @doc "Forget what an episode learned, keeping the configuration."
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec reset(t()) :: t()
  def reset(%__MODULE__{} = updater),
    do: %{updater | sampling_burst_steps: 0, evidence_slope_trackers: %{}}

  @doc """
  This updater as one object of the memory it was built over.

  What a round of per-object updates hands a task: the library narrowed to the
  object the task updates (`GraphMemory.narrow/2`), the displacer and the scorer
  narrowed with it, and that object's slope tracker alone. Measured on the
  seventy-seven-object library after four steps, the state costs 3 048 µs to hand
  to a task as it is and 73 µs narrowed, and a step hands it to seventy-seven
  tasks.
  """
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec narrow(t(), GraphMemory.graph_id()) :: t()
  def narrow(%__MODULE__{} = updater, graph_id) do
    %{
      updater
      | graph_memory: GraphMemory.narrow(updater.graph_memory, graph_id),
        displacer: HypothesesDisplacer.narrow(updater.displacer, graph_id),
        scorer: DefaultFeatureEvidenceScorer.narrow(updater.scorer, graph_id),
        evidence_slope_trackers: Map.take(updater.evidence_slope_trackers, [graph_id])
    }
  end

  @doc """
  Prepare the step: measure the evidence slope and start a burst if it stalled.

  A burst starts when evidence has stopped moving, not while it is climbing —
  while it climbs, another observation is the cheaper way to settle things.
  """
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec begin_step(t()) :: t()
  def begin_step(%__MODULE__{} = updater) do
    max_slope = max_global_slope(updater)

    # Monty's maximum over nothing measurable is -inf, which is below every
    # trigger threshold; a BEAM float cannot hold it, so `nil` carries that
    # state. The burst-already-running guard is not part of the comparison:
    # Monty keeps it outside, and a burst that restarted itself whenever
    # nothing was measurable yet would never end.
    stalled? =
      updater.sampling_burst_steps == 0 and
        (is_nil(max_slope) or max_slope <= updater.burst_trigger_slope)

    # The number that decides both deletion and re-sampling, and the one thing a
    # run that never settles cannot be diagnosed without: a slope that stays at
    # or below the trigger keeps opening bursts, and one that stays above the
    # deletion threshold keeps every hypothesis alive. It is the experiment's
    # word rather than a log level's — one per step per module — so `Trace` says
    # it, and `MONTY_TRACE=1` is how a run that never settles is looked at.
    Trace.trace(fn ->
      "burst sampling: max slope #{inspect(max_slope)} against a trigger of " <>
        "#{updater.burst_trigger_slope}, #{updater.sampling_burst_steps} burst " <>
        "steps left"
    end)

    %{
      updater
      | max_slope: max_slope,
        sampling_burst_steps:
          if(stalled?, do: updater.sampling_burst_duration, else: updater.sampling_burst_steps)
    }
  end

  @doc "Count a burst step down once the step's update is done."
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec end_step(t()) :: t()
  def end_step(%__MODULE__{sampling_burst_steps: steps} = updater) when steps > 0,
    do: %{updater | sampling_burst_steps: steps - 1}

  def end_step(%__MODULE__{} = updater), do: updater

  @doc """
  Two halves of one step, each having updated different graphs.

  A graph's update writes that graph's slope tracker and nothing else — whether
  a burst is running and the step's largest slope were decided once, in
  `begin_step/1`, before either half existed, so both sides already agree on
  them. What is merged is the trackers: one half per graph.
  """
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec merge_step(t(), t(), t()) :: t()
  def merge_step(%__MODULE__{} = base, %__MODULE__{} = left, %__MODULE__{} = right),
    do: %{
      left
      | evidence_slope_trackers:
          HypothesesUpdater.merge_changed(
            base.evidence_slope_trackers,
            left.evidence_slope_trackers,
            right.evidence_slope_trackers
          )
    }

  @doc """
  Move every hypothesis by `displacement`, as its own orientation sees it.

  A no-op with no hypotheses or no movement — before the first step there is
  nothing to move by.
  """
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec displace_hypotheses(t(), Hypotheses.t(), [number()] | nil) :: Hypotheses.t()
  def displace_hypotheses(%__MODULE__{}, %Hypotheses{} = hypotheses, nil), do: hypotheses

  def displace_hypotheses(
        %__MODULE__{displacer: displacer},
        %Hypotheses{} = hypotheses,
        displacement
      ) do
    if Hypotheses.count(hypotheses) == 0 do
      hypotheses
    else
      HypothesesDisplacer.displace_hypotheses(displacer, hypotheses, displacement)
    end
  end

  @doc """
  Rebuild the hypothesis space for this observation and update its evidence.

  Returns `{updater, hypotheses, telemetry}`, with `hypotheses` and telemetry
  empty when the observation carries no channel this graph stores — the caller
  then has nothing to update rather than an empty space pretending to be one.
  """
  @impl Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater
  @spec update_evidence(
          t(),
          Hypotheses.t(),
          %{optional(String.t()) => map()},
          String.t(),
          float()
        ) ::
          {t(), Hypotheses.t() | nil, map()}
  def update_evidence(
        %__MODULE__{} = updater,
        hypotheses,
        features,
        graph_id,
        evidence_update_threshold
      ) do
    tracker = tracker_for(updater, graph_id)

    input_channels =
      Channels.all_usable_input_channels(
        features,
        GraphMemory.get_input_channels_in_graph(updater.graph_memory, graph_id)
      )

    if input_channels == [] do
      {updater, nil, %{}}
    else
      {selection, new_per_channel} =
        sample_count(updater, features, graph_id, input_channels, tracker)

      {existing, tracker} = sample_existing_hypotheses(selection, hypotheses, tracker)

      # What each stored node is worth decides two things in this step — where
      # new hypotheses are put, and what each existing one earns — and it is the
      # same comparison of the same graph and channel both times.
      node_evidence =
        Map.new(input_channels, fn channel ->
          {channel,
           HypothesesDisplacer.node_feature_evidence(
             updater.displacer,
             graph_id,
             channel,
             Map.fetch!(features, channel)
           )}
        end)

      {new_hypotheses, tracker} =
        sample_new_hypotheses(
          updater,
          features,
          graph_id,
          new_per_channel,
          tracker,
          node_evidence
        )

      {existing, prediction_error} =
        evidence_for(
          existing,
          selection,
          updater,
          features,
          evidence_update_threshold,
          graph_id,
          node_evidence
        )

      combined = Hypotheses.concatenate([existing, new_hypotheses])

      {:ok, tracker} =
        EvidenceSlopeTracker.update(tracker, Hypotheses.evidence_bytes(combined),
          num_channels: length(input_channels)
        )

      updater = put_in(updater.evidence_slope_trackers[graph_id], tracker)

      {updater, combined,
       telemetry(updater, combined, new_hypotheses, selection, tracker, prediction_error)}
    end
  end

  defp evidence_for(hypotheses, selection, updater, features, threshold, graph_id, node_evidence) do
    if HypothesesSelection.ids_to_retain(selection) == [] do
      {hypotheses, nil}
    else
      {updated, telemetry} =
        HypothesesDisplacer.compute_evidence(
          updater.displacer,
          features,
          threshold,
          graph_id,
          hypotheses,
          node_feature_evidence: node_evidence
        )

      {updated, telemetry.mlh_prediction_error}
    end
  end

  # Monty's two shapes, and only one of them is a step's own work. The
  # prediction error is what every step costs; the rest — one number per
  # hypothesis per object, plus a decode of every graph's slope column — is what
  # an analysis asks for with `include_telemetry`.
  defp telemetry(
         %__MODULE__{include_telemetry: false},
         _combined,
         _new_hypotheses,
         _selection,
         _tracker,
         prediction_error
       ),
       do: %{mlh_prediction_error: prediction_error}

  defp telemetry(updater, combined, new_hypotheses, selection, tracker, prediction_error) do
    count = Hypotheses.count(combined)
    first_new = count - Hypotheses.count(new_hypotheses)

    %{
      mlh_prediction_error: prediction_error,
      added_ids: Enum.to_list(first_new..(count - 1)//1),
      ages: EvidenceSlopeTracker.hyp_ages(tracker),
      evidence_slopes: EvidenceSlopeTracker.calculate_slopes(tracker),
      removed_ids: HypothesesSelection.ids_to_remove(selection),
      max_slope: updater.max_slope
    }
  end

  # A well-defined pose has a mirror twin; an undefined one is sampled around
  # the normal; fixed poses are however many the experiment named.
  # Monty's `_num_hyps_per_node`: a frame is a frame, so one; a well-defined
  # surface normal has a mirror twin, so two; an undefined one is sampled around
  # its normal. A pose the updater cannot use is named in the refusal.
  defp num_hyps_per_node(%__MODULE__{initial_possible_poses: nil} = updater, features) do
    case PoseKind.of(features) do
      :orientation_matrix ->
        1

      :surface_pose_vectors ->
        if features["pose_fully_defined"], do: 2, else: updater.umbilical_num_poses

      :unsupported ->
        raise ArgumentError, "Unsupported pose_vector type: #{inspect(features["pose_vectors"])}"
    end
  end

  defp num_hyps_per_node(%__MODULE__{initial_possible_poses: poses}, _features),
    do: length(poses)

  defp sample_count(updater, features, graph_id, input_channels, tracker) do
    new_per_channel =
      if updater.sampling_burst_steps > 0 do
        Map.new(input_channels, fn channel ->
          num_nodes =
            length(GraphMemory.get_locations_in_graph(updater.graph_memory, graph_id, channel))

          per_node = num_hyps_per_node(updater, Map.fetch!(features, channel))
          wanted = round(num_nodes * min(updater.sampling_multiplier, per_node))

          # Whole rotations only: half a set of poses is not a hypothesis set.
          {channel, wanted - rem(wanted, per_node)}
        end)
      else
        %{}
      end

    selection =
      if EvidenceSlopeTracker.total_size(tracker) > 0 do
        EvidenceSlopeTracker.select_hypotheses(tracker, updater.deletion_trigger_slope)
      else
        HypothesesSelection.new([])
      end

    {selection, new_per_channel}
  end

  defp sample_existing_hypotheses(selection, hypotheses, tracker) do
    case HypothesesSelection.ids_to_retain(selection) do
      [] ->
        {Hypotheses.empty(), EvidenceSlopeTracker.clear_hyp(tracker)}

      ids ->
        {Hypotheses.take(hypotheses, ids),
         EvidenceSlopeTracker.remove_hyp(tracker, HypothesesSelection.ids_to_remove(selection))}
    end
  end

  defp sample_new_hypotheses(updater, features, graph_id, new_per_channel, tracker, node_evidence) do
    sampled =
      new_per_channel
      |> Enum.reject(fn {_channel, count} -> count == 0 end)
      |> Enum.map(fn {channel, count} ->
        sample_from_channel(
          updater,
          Map.fetch!(features, channel),
          count,
          graph_id,
          channel,
          Map.fetch!(node_evidence, channel)
        )
      end)

    case sampled do
      [] ->
        {Hypotheses.empty(), tracker}

      sampled ->
        hypotheses = Hypotheses.concatenate(sampled)
        {hypotheses, EvidenceSlopeTracker.add_hyp(tracker, Hypotheses.count(hypotheses))}
    end
  end

  defp sample_from_channel(updater, features, count, graph_id, input_channel, node_evidence) do
    per_node = num_hyps_per_node(updater, features)

    top_indices = top_indices(node_evidence, div(count, per_node))

    # A top index is a position, and `Enum.at/2` walks a list to reach it: a few
    # hundred picks from a graph of thousands of nodes spent 13 µs each doing
    # the walk rather than the work, so the two per-node lists are tuples here.
    locations =
      updater.graph_memory
      |> GraphMemory.get_locations_in_graph(graph_id, input_channel)
      |> List.to_tuple()

    selected_locations = Enum.map(top_indices, &elem(locations, &1))

    # Only the chosen nodes' answers are read out of the column: a few hundred
    # values, not one per node.
    selected_evidence = Enum.map(top_indices, &evidence_at(node_evidence, &1))

    rotations = rotations(updater, graph_id, input_channel, features, top_indices, per_node)

    # One hypothesis per (rotation, node): the nodes and their evidence repeat
    # while the rotations run, so the block is copied rather than encoded over.
    Hypotheses.per_pose(
      locations: selected_locations,
      evidence: selected_evidence,
      poses: rotations
    )
  end

  # The ids of the nodes whose evidence is highest, lowest first among the
  # chosen ones — `argsort` from the far end, as Monty takes them.
  defp top_indices(_node_evidence, 0), do: []

  defp top_indices(node_evidence, count) do
    if MatcherNif.loaded?() and is_binary(node_evidence) do
      node_evidence
      |> MatcherNif.top_indices(count)
      |> then(fn chosen -> for <<index::unsigned-32-little <- chosen>>, do: index end)
    else
      reference_top_indices(node_evidence, count)
    end
  end

  @doc """
  The kernel's choice in Elixir, over the same answers.

  The kernel partitions the column at the boundary of the last `count` and sorts
  only that tail; this sorts everything and takes the end. Both are the order
  `Enum.sort_by(&{evidence, index})` defines, so the two answer the same list —
  which is what the parity test holds them to, and what a run with
  `config :ex_tbp_monty, native_kernels?: false` reads.
  """
  @spec reference_top_indices(binary() | [float()], non_neg_integer()) :: [non_neg_integer()]
  def reference_top_indices(node_evidence, count) do
    node_evidence
    |> evidence_column()
    |> Enum.with_index()
    |> Enum.sort_by(fn {evidence, index} -> {evidence, index} end)
    |> Enum.take(-count)
    |> Enum.map(fn {_evidence, index} -> index end)
  end

  defp evidence_column(column) when is_binary(column), do: MatcherNif.decode(column)
  defp evidence_column(column), do: column

  # Few values, not one per node: the column stays bytes until a caller asks for
  # a particular node's answer.
  defp evidence_at(node_evidence, index) when is_binary(node_evidence) do
    node_evidence
    |> binary_part(index * 8, 8)
    |> MatcherNif.decode()
    |> hd()
  end

  defp evidence_at(node_evidence, index), do: Enum.at(node_evidence, index)

  defp rotations(
         %__MODULE__{initial_possible_poses: nil} = updater,
         graph_id,
         input_channel,
         features,
         top_indices,
         per_node
       ) do
    # Only the picked nodes are read. Asking for every node's pose vectors and
    # keeping a few hundred built a row list and a tuple for the whole graph on
    # every step, per channel — most of what this function allocated.
    directions =
      GraphMemory.get_rotation_features_at_nodes(
        updater.graph_memory,
        graph_id,
        input_channel,
        top_indices
      )

    features
    |> sensed_pose_vectors()
    |> case do
      %OrientationMatrix{value: matrix} ->
        # A frame is already a set of directions: every node is turned onto it as
        # it stands, once.
        SpatialArithmetics.align_multiple_orthonormal_vectors_as_matrices(directions, matrix)

      %SurfacePoseVectors{} = sensed ->
        sensed
        |> GraphMatchingUtils.possible_sensed_directions(per_node)
        |> Enum.flat_map(fn turned ->
          # Matrices, not rotations: a stored frame is only nearly orthonormal and
          # Monty keeps that — see `align_multiple_orthonormal_vectors_as_matrices/2`.
          SpatialArithmetics.align_multiple_orthonormal_vectors_as_matrices(directions, turned)
        end)
    end
  end

  defp rotations(
         %__MODULE__{initial_possible_poses: poses},
         _graph_id,
         _input_channel,
         _features,
         top_indices,
         _per_node
       ) do
    Enum.flat_map(poses, fn pose -> List.duplicate(pose, length(top_indices)) end)
  end

  # The sensed pose as the type it arrived as — a struct a synthetic module built,
  # or the numbers an observation's selector flattened and recorded the type
  # beside (§2.50).
  defp sensed_pose_vectors(features) do
    case PoseKind.of(features) do
      kind when kind in [:surface_pose_vectors, :orientation_matrix] ->
        PoseKind.vectors(kind, Map.fetch!(features, "pose_vectors"))

      :unsupported ->
        raise ArgumentError, "Unsupported pose_vector type: #{inspect(features["pose_vectors"])}"
    end
  end

  defp tracker_for(updater, graph_id) do
    Map.get_lazy(updater.evidence_slope_trackers, graph_id, fn -> EvidenceSlopeTracker.new() end)
  end

  defp max_global_slope(updater) do
    updater.evidence_slope_trackers
    |> Map.values()
    |> Enum.reject(&(EvidenceSlopeTracker.total_size(&1) == 0))
    |> Enum.map(&EvidenceSlopeTracker.max_slope/1)
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      slopes -> Enum.max(slopes)
    end
  end
end
