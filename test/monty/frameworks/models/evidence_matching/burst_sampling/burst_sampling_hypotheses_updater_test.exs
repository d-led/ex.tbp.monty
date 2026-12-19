defmodule Monty.Frameworks.Models.EvidenceMatching.BurstSampling.BurstSamplingHypothesesUpdaterTest do
  use ExUnit.Case, async: true

  alias Monty.Frameworks.Models.EvidenceMatching.BurstSampling.BurstSamplingHypothesesUpdater

  alias Monty.Frameworks.Models.EvidenceMatching.EvidenceSlopeTracker
  alias Monty.Frameworks.Models.EvidenceMatching.EvidenceSlopeTracker.HypothesesSelection

  alias Monty.Frameworks.Models.EvidenceMatching.FeatureEvidence.Scorer.DefaultFeatureEvidenceScorer

  alias Monty.Frameworks.Models.EvidenceMatching.Hypotheses
  alias Monty.Frameworks.Models.EvidenceMatching.HypothesesDisplacer
  alias Monty.Frameworks.Models.EvidenceMatching.PoseKind
  alias Monty.Frameworks.Models.GraphMatching.GraphMemory
  alias Monty.Frameworks.Models.ObjectModel.GraphObjectModel
  alias Monty.Geometry
  alias Monty.Geometry.Rotation

  @pose [0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0]
  @identity Rotation.to_matrix(Rotation.identity())

  # Four nodes a decimetre apart, all facing the same way, curvature stored.
  defp memory do
    locations = for index <- 0..3//1, do: [index / 10, 0.0, 0.0]

    features = %{
      "rgba" => Enum.map(locations, fn [x | _] -> [x] end),
      # A trained graph stores whether each node's pose is well defined; a step
      # that has to say what a node's pose *is* reads it.
      "pose_fully_defined" => List.duplicate(true, 4),
      "pose_vectors" => List.duplicate(@pose, 4)
    }

    model =
      GraphObjectModel.new("mug")
      |> GraphObjectModel.build_model(locations, features, nil, nil)

    GraphMemory.new(features_to_use: %{"patch" => ["rgba", "pose_fully_defined", "pose_vectors"]})
    |> GraphMemory.add_graph_to_memory(%{"patch" => model}, "mug")
    |> GraphMemory.initialize_feature_arrays()
  end

  defp updater(options \\ []), do: updater_for(memory(), options)

  defp updater_for(graph_memory, options) do
    # The cases in this file read the whole hypothesis-space telemetry — the
    # added and removed ids, the ages, the slopes — which Monty's updater only
    # assembles when it is built with `include_telemetry`. They ask for it here;
    # the shape of an updater that does not is its own case below.
    options = Keyword.put_new(options, :include_telemetry, true)

    {stalled, options} = Keyword.pop(options, :stalled_tracker, false)
    {tracker, options} = Keyword.pop(options, :tracker)

    {scorer_weights, options} =
      Keyword.pop(options, :scorer_feature_weights, %{"patch" => %{"rgba" => 1.0}})

    scorer =
      DefaultFeatureEvidenceScorer.new(graph_memory,
        feature_weights: scorer_weights,
        tolerances: %{"patch" => %{"rgba" => 0.1}}
      )

    displacer =
      HypothesesDisplacer.new(graph_memory,
        feature_weights: %{"patch" => %{"pose_vectors" => [1.0, 1.0, 1.0], "rgba" => 1.0}},
        max_match_distance: 0.5,
        tolerances: %{"patch" => %{"rgba" => 0.1}},
        feature_evidence_scorer: scorer
      )

    updater =
      BurstSamplingHypothesesUpdater.new(
        graph_memory,
        Keyword.merge([displacer: displacer, scorer: scorer], options)
      )

    trackers =
      case {stalled, tracker} do
        {true, _} -> stalled_tracker()
        {false, nil} -> nil
        {false, {first, next}} -> tracker_from(first, next)
      end

    if trackers, do: %{updater | evidence_slope_trackers: %{"mug" => trackers}}, else: updater
  end

  # Monty's tests write initial poses as Euler angles and invert them before
  # handing them to the updater; the upstream conversion does the same.
  defp inverse_rotation(euler_degrees) do
    {:ok, rotation} = Rotation.from_euler_degrees(euler_degrees)

    rotation |> Rotation.invert() |> Rotation.to_matrix()
  end

  # Monty's tests hand the updater a tracker whose slopes sit below the burst
  # trigger so that the next step is stalled by construction.
  defp stalled_tracker, do: tracker_from([0.0, 0.0, 0.0], [0.5, 0.5, 0.5])

  defp tracker_from(first, next) do
    tracker = EvidenceSlopeTracker.new(min_age: 0) |> EvidenceSlopeTracker.add_hyp(length(first))
    {:ok, tracker} = EvidenceSlopeTracker.update(tracker, first)
    {:ok, tracker} = EvidenceSlopeTracker.update(tracker, next)
    tracker
  end

  # A rotation keeps its own inverse as its transpose, which is what makes it a
  # rotation rather than any other 3x3 matrix.
  defp rotation?(matrix) do
    transpose = matrix |> Enum.zip() |> Enum.map(&Tuple.to_list/1)
    product = for row <- matrix, do: for(column <- transpose, do: dot(row, column))

    product
    |> List.flatten()
    |> Enum.with_index()
    |> Enum.all?(fn {value, index} ->
      expected = if rem(index, 4) == 0, do: 1.0, else: 0.0
      abs(value - expected) < 1.0e-9
    end)
  end

  defp dot(left, right), do: Enum.zip_with(left, right, &(&1 * &2)) |> Enum.sum()

  # A memory of two objects, so a state narrowed to one of them can be told from
  # the whole: the other object's nodes are there to be read by mistake.
  defp two_object_memory do
    GraphMemory.new(features_to_use: %{"patch" => ["rgba", "pose_fully_defined", "pose_vectors"]})
    |> GraphMemory.add_graph_to_memory(%{"patch" => graph_model("mug", 4)}, "mug")
    |> GraphMemory.add_graph_to_memory(%{"patch" => graph_model("cup", 6)}, "cup")
    |> GraphMemory.initialize_feature_arrays()
  end

  # `count` nodes a decimetre apart, all facing the same way.
  defp graph_model(object_id, count) do
    locations = for index <- 0..(count - 1)//1, do: [index / 10, 0.0, 0.0]

    features = %{
      "rgba" => Enum.map(locations, fn [x | _] -> [x] end),
      "pose_fully_defined" => List.duplicate(true, count),
      "pose_vectors" => List.duplicate(@pose, count)
    }

    GraphObjectModel.new(object_id)
    |> GraphObjectModel.build_model(locations, features, nil, nil)
  end

  # Five nodes a decimetre apart, of which the second and the fourth carry the
  # colour the observation senses: the graph's two best nodes, known before the
  # burst runs.
  defp two_matching_nodes_memory do
    locations = for index <- 0..4//1, do: [index / 10, 0.0, 0.0]

    model =
      GraphObjectModel.new("mug")
      |> GraphObjectModel.build_model(
        locations,
        %{
          "rgba" => [[0.9], [0.2], [0.7], [0.2], [0.5]],
          "pose_fully_defined" => List.duplicate(true, 5),
          "pose_vectors" => List.duplicate(@pose, 5)
        },
        nil,
        nil
      )

    GraphMemory.new(features_to_use: %{"patch" => ["rgba", "pose_fully_defined", "pose_vectors"]})
    |> GraphMemory.add_graph_to_memory(%{"patch" => model}, "mug")
    |> GraphMemory.initialize_feature_arrays()
  end

  # One burst step of one object: the hypotheses it proposes, as the updater
  # answers them.
  defp burst(updater, graph_id) do
    updater = Map.put(updater, :sampling_burst_steps, 5)

    {_updater, sampled, _telemetry} =
      BurstSamplingHypothesesUpdater.update_evidence(
        updater,
        Hypotheses.empty(),
        features(),
        graph_id,
        0.0
      )

    sampled
  end

  defp features(pose_fully_defined \\ true) do
    %{
      "patch" => %{
        "pose_vectors" => @pose,
        "pose_fully_defined" => pose_fully_defined,
        "rgba" => [0.2]
      }
    }
  end

  # The same graph, with its frames measured the way a real model measures them:
  # unit and perpendicular to a few parts in a thousand, and not a rotation.
  defp measured_memory do
    locations = [[0.0, 0.0, 0.0]]

    features = %{
      "rgba" => [[0.2]],
      "pose_vectors" => [
        [
          0.195_484,
          0.098_572,
          0.975_740,
          -0.334_766,
          -0.928_469,
          0.160_865,
          0.921_854,
          -0.357_946,
          -0.148_527
        ]
      ]
    }

    model =
      GraphObjectModel.new("mug")
      |> GraphObjectModel.build_model(locations, features, nil, nil)

    GraphMemory.new(features_to_use: %{"patch" => ["rgba", "pose_vectors"]})
    |> GraphMemory.add_graph_to_memory(%{"patch" => model}, "mug")
    |> GraphMemory.initialize_feature_arrays()
  end

  defp hypotheses do
    Hypotheses.new(
      evidence: [1.0, 0.5],
      locations: [[0.0, 0.0, 0.0], [0.3, 0.0, 0.0]],
      poses: [@identity, @identity],
      possible: [true, true]
    )
  end

  # Two fixed poses per node, which is what makes a burst propose whole sets and
  # what lets it sample without reading the graph's rotations.
  defp two_poses, do: [inverse_rotation([0, 0, 0]), inverse_rotation([0, 0, 30])]

  # One step of a burst, against `memory/0`, with the observation `features/0`
  # reads: 0.2 of `rgba` at every node that stored any.
  defp update(updater) do
    BurstSamplingHypothesesUpdater.update_evidence(updater, hypotheses(), features(), "mug", 0.0)
  end

  # One step of a burst, against `memory/0`, with the observation `features/0`
  # reads: 0.2 of `rgba` at every node that stored any.
  defp sample(options) do
    updater =
      memory()
      |> updater_for(Keyword.put(options, :initial_possible_poses, two_poses()))
      |> Map.put(:sampling_burst_steps, 5)

    {updater, sampled, _telemetry} =
      BurstSamplingHypothesesUpdater.update_evidence(
        updater,
        Hypotheses.empty(),
        features(),
        "mug",
        0.0
      )

    {updater, sampled}
  end

  describe "starting and ending a burst" do
    test "a burst starts when evidence has stalled" do
      assert BurstSamplingHypothesesUpdater.begin_step(updater(sampling_burst_duration: 3)).sampling_burst_steps ==
               3
    end

    test "no burst starts while one is already running" do
      started = BurstSamplingHypothesesUpdater.begin_step(updater(sampling_burst_duration: 3))
      again = BurstSamplingHypothesesUpdater.begin_step(started)

      assert again.sampling_burst_steps == 3
    end

    test "each step of a burst counts down, and the count never goes below zero" do
      counted =
        Enum.reduce(1..3, updater(sampling_burst_duration: 1), fn _step, updater ->
          updater
          |> BurstSamplingHypothesesUpdater.begin_step()
          |> BurstSamplingHypothesesUpdater.end_step()
        end)

      assert counted.sampling_burst_steps == 0
    end
  end

  describe "what a step reports" do
    test "the prediction error, and nothing else, unless the updater was built to report more" do
      # Translated from Monty's `include_telemetry` branch: ages, slopes and the
      # added and removed ids are a number per hypothesis per object, and nothing
      # a step decides, so they are assembled only when an experiment asks.
      {_updater, _updated, telemetry} = update(updater(include_telemetry: false))

      assert Map.keys(telemetry) == [:mlh_prediction_error]
    end

    test "the whole hypothesis space when it was built to" do
      {_updater, updated, telemetry} = update(updater(include_telemetry: true))

      assert telemetry |> Map.keys() |> Enum.sort() ==
               [
                 :added_ids,
                 :ages,
                 :evidence_slopes,
                 :max_slope,
                 :mlh_prediction_error,
                 :removed_ids
               ]

      assert length(telemetry.ages) == Hypotheses.count(updated)
      assert length(telemetry.evidence_slopes) == Hypotheses.count(updated)
    end
  end

  describe "the poses a burst puts its hypotheses in" do
    test "a named set of poses is tiled across the selected nodes" do
      # Translated from `test_sample_new_hypotheses_with_initial_poses_set`.
      # A fixed pose set is the experiment saying where the object may be
      # turned; a burst may only use those, once per node it puts them on.
      nodes = length(GraphMemory.get_locations_in_graph(memory(), "mug", "patch"))
      poses = for angle <- [0.0, 120.0], do: inverse_rotation([0.0, 0.0, angle])

      updater =
        updater(sampling_multiplier: 2.0, initial_possible_poses: poses)
        |> Map.put(:sampling_burst_steps, 3)

      {_updater, updated, telemetry} =
        BurstSamplingHypothesesUpdater.update_evidence(
          updater,
          Hypotheses.empty(),
          features(),
          "mug",
          0.0
        )

      added = Enum.take(Hypotheses.poses(updated), -length(telemetry.added_ids))

      assert length(added) == nodes * length(poses)
      assert Enum.all?(added, &(&1 in poses))

      for pose <- poses do
        assert Enum.count(added, &(&1 == pose)) == nodes
      end
    end

    test "with no named poses, a burst derives them from the graph's rotations" do
      # Translated from `test_sample_new_hypotheses_with_initial_possible_poses_informed`:
      # "informed" is Monty's default — a pose per node, built from the stored
      # surface frame — and every one of them has to be a rotation.
      nodes = length(GraphMemory.get_locations_in_graph(memory(), "mug", "patch"))

      updater =
        updater(sampling_multiplier: 2.0)
        |> Map.put(:sampling_burst_steps, 3)

      {_updater, updated, telemetry} =
        BurstSamplingHypothesesUpdater.update_evidence(
          updater,
          Hypotheses.empty(),
          features(),
          "mug",
          0.0
        )

      added = Enum.take(Hypotheses.poses(updated), -length(telemetry.added_ids))

      # Two poses per node: a well-defined normal has a mirror twin.
      assert length(added) == nodes * 2
      assert Enum.all?(added, &rotation?/1)
    end
  end

  describe "which graph the tracker belongs to" do
    test "a graph met for the first time gets its own tracker" do
      # Translated from `test_update_hypotheses_creates_tracker_for_new_graph_id`.
      # The tracker is what a burst measures evidence movement with, so a graph
      # without one would be sampled every step as if it had just stalled.
      updater = %{updater() | evidence_slope_trackers: %{}}

      {updater, _hypotheses, _telemetry} =
        BurstSamplingHypothesesUpdater.update_evidence(
          updater,
          hypotheses(),
          features(),
          "mug",
          0.0
        )

      assert Map.has_key?(updater.evidence_slope_trackers, "mug")
    end
  end

  describe "the maximum slope the burst decision reads" do
    test "a tracker with no hypotheses does not drag the maximum down" do
      # Translated from `test_max_global_slope_skips_empty_trackers`: 1.0 from
      # the tracker that has evidence, not 0.0 from the one that has none.
      updater =
        %{
          updater()
          | evidence_slope_trackers: %{
              "mug" => tracker_from([0.0, 0.0, 0.0], [1.0, 1.0, 1.0]),
              "cleared" => EvidenceSlopeTracker.new(min_age: 0)
            }
        }
        |> BurstSamplingHypothesesUpdater.begin_step()

      assert updater.max_slope == 1.0
    end

    test "one observation is not a slope, so the maximum stays unmeasured" do
      # Translated from `test_max_global_slope_skips_trackers_with_nan_slopes`:
      # a tracker with a single update has no two consecutive observations to
      # difference, and Monty's maximum over nothing is -inf — `nil` here.
      tracker = EvidenceSlopeTracker.new() |> EvidenceSlopeTracker.add_hyp(3)
      {:ok, tracker} = EvidenceSlopeTracker.update(tracker, [1.0, 2.0, 3.0])

      updater =
        %{updater() | evidence_slope_trackers: %{"mug" => tracker}}
        |> BurstSamplingHypothesesUpdater.begin_step()

      assert updater.max_slope == nil
    end

    test "when nothing at all is retained, every hypothesis is reported removed" do
      # Translated from
      # `test_sample_existing_hypotheses_returns_empty_when_no_hypotheses_retained`.
      # Monty's case stops before the new hypotheses are concatenated and asserts
      # the empty subset plus a cleared tracker; here the two happen in one call,
      # so the visible form of "nothing retained" is every id in `removed_ids`.
      tracker = tracker_from([0.0, 0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0])

      hypotheses =
        Hypotheses.new(
          evidence: [1.0, 2.0, 3.0, 4.0, 5.0],
          locations: for(index <- 0..4, do: [index * 1.0, 0.0, 0.0]),
          poses: List.duplicate(Enum.chunk_every(@pose, 3), 5),
          possible: List.duplicate(true, 5)
        )

      {_updater, updated, telemetry} =
        %{updater() | evidence_slope_trackers: %{"mug" => tracker}}
        |> BurstSamplingHypothesesUpdater.update_evidence(hypotheses, features(), "mug", 0.0)

      assert telemetry.removed_ids == [0, 1, 2, 3, 4]
      assert Hypotheses.count(updated) == 0
    end
  end

  describe "how many hypotheses a burst proposes" do
    test "nothing is proposed outside a burst, whatever the multiplier" do
      # Translated from `test_sample_count_returns_zero_count_when_not_in_burst`;
      # its inside-a-burst twin `test_sample_new_hypotheses_returns_empty_when_count_zero`
      # is the multiplier-0 row of the case below. The multiplier only has a
      # meaning inside a burst; between bursts the space is refined by evidence
      # on the hypotheses already there.
      for multiplier <- [0.0, 0.5, 1.0, 2.0] do
        updater = updater(sampling_multiplier: multiplier)
        assert updater.sampling_burst_steps == 0

        {_updater, _hypotheses, telemetry} =
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            Hypotheses.empty(),
            features(),
            "mug",
            0.0
          )

        assert telemetry.added_ids == []
      end
    end

    test "a burst proposes whole pose sets, and no more of them than the graph holds" do
      # Translated from `test_sample_count_returns_positive_count_during_burst`,
      # a property over multiplier and whether the sensed pose is well defined.
      # A set is what a node can be turned onto: two poses when the normal is
      # known, the umbilical count when it is not.
      nodes = length(GraphMemory.get_locations_in_graph(memory(), "mug", "patch"))

      for multiplier <- [0.0, 0.5, 1.0, 2.0], pose_fully_defined <- [true, false] do
        poses_per_node = if pose_fully_defined, do: 2, else: 8

        updater =
          updater(sampling_multiplier: multiplier)
          |> Map.put(:sampling_burst_steps, 3)

        {_updater, _hypotheses, telemetry} =
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            Hypotheses.empty(),
            features(pose_fully_defined),
            "mug",
            0.0
          )

        proposed = length(telemetry.added_ids)

        assert proposed >= 0
        assert rem(proposed, poses_per_node) == 0
        assert proposed <= nodes * poses_per_node
      end
    end
  end

  describe "what a new hypothesis starts with" do
    # Monty's `test_sample_new_hypotheses_without_feature_matching` and
    # `..._with_feature_matching`, driven through `update_evidence/5` rather
    # than the private `_sample_new_hypotheses`: a burst is what asks for new
    # hypotheses, so a step of one is the entry point a caller has.
    #
    # Monty mocks the selector; here the real one is asked, twice — a channel
    # with no feature weights, and a channel weighted on `rgba` against a graph
    # whose nodes hold 0.0, 0.1, 0.2 and 0.3 of it while the observation reads
    # 0.2.
    test "a channel matched on no features gives a new hypothesis no evidence" do
      {_updater, sampled} = sample(scorer_feature_weights: %{}, sampling_multiplier: 1.0)

      # Sampling still happens; it is the evidence that is nothing.
      assert Hypotheses.count(sampled) == 4
      assert Enum.uniq(Hypotheses.evidence(sampled)) == [0.0]
    end

    test "a channel matched on features draws from the nodes that match best" do
      {_updater, sampled} = sample(sampling_multiplier: 1.0)

      assert Hypotheses.count(sampled) == 4

      drawn =
        sampled
        |> Hypotheses.locations()
        |> Enum.map(fn [x | _] -> Float.round(x, 6) end)
        |> Enum.uniq()
        |> Enum.sort()

      # Two nodes of the four, and the node the observation does not match at
      # all is not one of them.
      refute 0.0 in drawn
      assert length(drawn) == 2
      assert Enum.all?(drawn, &(&1 >= 0.1))

      # What each new hypothesis starts with is the node's match, not nothing.
      assert Enum.any?(Hypotheses.evidence(sampled), &(&1 > 0.0))
    end
  end

  describe "dropping hypotheses" do
    test "the values follow their hypotheses when a subset survives" do
      # Translated from `test_update_hypotheses_ids_map_correctly`. Monty mocks
      # a tracker to drop three of five and flags the second and third
      # differently; here a real tracker reaches that selection — only
      # hypotheses 1 and 2 climb — and the assertion is the same: the flags and
      # the places come back in their own order, not shifted.
      tracker =
        EvidenceSlopeTracker.new(min_age: 0)
        |> EvidenceSlopeTracker.add_hyp(5)
        |> then(&elem(EvidenceSlopeTracker.update(&1, [0.0, 0.0, 0.0, 0.0, 0.0]), 1))
        |> then(&elem(EvidenceSlopeTracker.update(&1, [0.0, 10.0, 10.0, 0.0, 0.0]), 1))

      assert tracker
             |> EvidenceSlopeTracker.select_hypotheses(0.5)
             |> HypothesesSelection.ids_to_retain() == [1, 2]

      hypotheses =
        Hypotheses.new(
          evidence: [0.0, 1.0, 2.0, 3.0, 4.0],
          locations: for(index <- 0..4, do: [index * 1.0, 0.0, 0.0]),
          poses: List.duplicate(Enum.chunk_every(@pose, 3), 5),
          possible: [false, true, false, false, false]
        )

      {_updater, updated, _telemetry} =
        %{updater() | evidence_slope_trackers: %{"mug" => tracker}}
        |> BurstSamplingHypothesesUpdater.update_evidence(hypotheses, features(), "mug", 0.0)

      assert Enum.map(Hypotheses.locations(updated), fn [x | _] -> round(x) end) == [1, 2]
      assert updated.possible == [true, false]
    end
  end

  describe "when a burst starts and how long it lasts" do
    test "a first step with nothing measured is stalled, whatever the trigger slope" do
      # Monty's `test_burst_triggers_on_first_step_with_no_trackers` (a property
      # over every duration) and `test_max_global_slope_returns_inf_when_no_trackers`:
      # with no slopes measurable the maximum is -inf, which is below every
      # trigger threshold, so a burst opens. A BEAM float cannot hold -inf, so
      # this port says `nil` for "nothing measurable" and counts that as stalled.
      for duration <- 1..10 do
        updater =
          updater(sampling_burst_duration: duration)
          |> BurstSamplingHypothesesUpdater.begin_step()

        assert updater.max_slope == nil
        assert updater.sampling_burst_steps == duration
      end
    end

    test "a slope at or below the threshold opens a burst and is what gets recorded" do
      # Translated from `test_burst_triggers_when_max_slope_at_or_below_threshold`:
      # slopes 0.25, 0.3 and -0.2, so the maximum is 0.3, under the 1.0 trigger.
      updater =
        updater(
          burst_trigger_slope: 1.0,
          sampling_burst_duration: 5,
          tracker: {[0.0, 0.2, 0.1], [0.25, 0.5, -0.1]}
        )
        |> BurstSamplingHypothesesUpdater.begin_step()

      assert_in_delta updater.max_slope, 0.3, 1.0e-9
      assert updater.sampling_burst_steps == 5
    end

    test "a slope above the threshold opens nothing" do
      # Translated from `test_burst_does_not_trigger_when_max_slope_above_threshold`:
      # every slope is 2.0, twice the trigger, so there is evidence still to be
      # had from another observation.
      updater =
        updater(
          burst_trigger_slope: 1.0,
          sampling_burst_duration: 5,
          tracker: {[0.0, 0.0, 0.0], [2.0, 2.0, 2.0]}
        )
        |> BurstSamplingHypothesesUpdater.begin_step()

      assert_in_delta updater.max_slope, 2.0, 1.0e-9
      assert updater.sampling_burst_steps == 0
    end

    test "a burst already under way is not restarted" do
      # Translated from `test_burst_does_not_trigger_when_already_in_burst`. The
      # count is what a burst has left, so restarting it would stretch the burst
      # and sample more hypotheses than Monty does.
      updater =
        updater(
          burst_trigger_slope: 1.0,
          sampling_burst_duration: 5,
          stalled_tracker: true
        )
        |> Map.put(:sampling_burst_steps, 3)
        |> BurstSamplingHypothesesUpdater.begin_step()

      assert updater.sampling_burst_steps == 3
    end

    test "ending a burst step counts it down, and a finished burst stays finished" do
      # Translated from `test_sampling_burst_steps_decrements_in_exit` and
      # `test_sampling_burst_steps_does_not_go_negative`.
      assert %{sampling_burst_steps: 2} =
               updater()
               |> Map.put(:sampling_burst_steps, 3)
               |> BurstSamplingHypothesesUpdater.end_step()

      assert %{sampling_burst_steps: 0} =
               updater()
               |> Map.put(:sampling_burst_steps, 0)
               |> BurstSamplingHypothesesUpdater.end_step()
    end

    test "a burst lasts exactly its duration, then stops" do
      # Translated from `test_burst_lasts_exactly_sampling_burst_duration_steps`.
      # Entering is Monty's `__enter__`, ending its `__exit__`; re-triggering is
      # prevented while a burst is under way, so the count only falls.
      updater =
        updater(burst_trigger_slope: 1.0, sampling_burst_duration: 5, stalled_tracker: true)

      {history, updater} =
        Enum.map_reduce(1..5, updater, fn _step, updater ->
          updater = BurstSamplingHypothesesUpdater.begin_step(updater)
          {updater.sampling_burst_steps, BurstSamplingHypothesesUpdater.end_step(updater)}
        end)

      assert history == [5, 4, 3, 2, 1]
      assert updater.sampling_burst_steps == 0
    end
  end

  describe "what it refuses" do
    test "a threshold config other than all, as Monty's constructor does" do
      # Translated from `test_init_fails_when_passed_invalid_evidence_threshold_config`.
      alias Monty.Frameworks.Models.EvidenceMatching.LearningModule.InvalidEvidenceThresholdConfig

      assert_raise InvalidEvidenceThresholdConfig, ~r/must be 'all'/, fn ->
        updater(evidence_threshold_config: "invalid")
      end
    end

    test "a negative sampling multiplier, as Monty's constructor does" do
      # Monty's `test_init_fails_when_sampling_multiplier_is_negative`. A
      # negative multiplier asks a burst for a negative number of hypotheses,
      # which is not a count anyone can act on.
      assert_raise ArgumentError, ~r/sampling_multiplier should be >= 0/, fn ->
        updater(sampling_multiplier: -1.0)
      end
    end
  end

  describe "displacing" do
    test "with nothing to move by, nothing moves" do
      assert BurstSamplingHypothesesUpdater.displace_hypotheses(updater(), hypotheses(), nil) ==
               hypotheses()
    end

    test "with no hypotheses yet there is nothing to displace" do
      empty = Hypotheses.empty()

      assert BurstSamplingHypothesesUpdater.displace_hypotheses(updater(), empty, [0.1, 0.0, 0.0]) ==
               empty
    end

    test "otherwise every hypothesis moves by the step, as its pose sees it" do
      moved =
        BurstSamplingHypothesesUpdater.displace_hypotheses(updater(), hypotheses(), [
          0.1,
          0.0,
          0.0
        ])

      assert Enum.at(Enum.at(Hypotheses.locations(moved), 0), 0) |> Float.round(6) == 0.1
    end
  end

  describe "updating evidence" do
    test "a stalled update samples new hypotheses from the best-matching nodes" do
      # The multiplier is Monty's 0.4 by default, which over a three-node graph
      # asks for fewer than one hypothesis per pose set and so for none at all:
      # a burst is asked for here at a multiplier that a small graph can satisfy.
      {updater, updated, telemetry} =
        updater(sampling_multiplier: 3.0)
        |> BurstSamplingHypothesesUpdater.begin_step()
        |> then(fn updater ->
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            hypotheses(),
            features(),
            "mug",
            0.0
          )
        end)

      assert Hypotheses.count(updated) > Hypotheses.count(hypotheses())
      assert telemetry.added_ids != []
      assert updater.sampling_burst_steps > 0
    end

    test "a burst asks for whole pose sets, one per pose on every node" do
      # Monty's `test_sample_count_proportional_multi_channel`, through the public
      # step: with P initial poses and a multiplier capped at P, a burst proposes
      # `nodes * min(multiplier, P)` hypotheses, floored to a multiple of P —
      # half a set of poses is not a hypothesis set.
      poses = for index <- 0..2, do: inverse_rotation([0.0, 0.0, index * 120.0])

      {_updater, _updated, telemetry} =
        updater(initial_possible_poses: poses, sampling_multiplier: 2.0)
        |> BurstSamplingHypothesesUpdater.begin_step()
        |> then(fn updater ->
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            Hypotheses.empty(),
            features(),
            "mug",
            0.0
          )
        end)

      # Translated from `test_num_hyps_per_node_with_initial_possible_poses`:
      # a named pose set means one hypothesis per pose, not the two an exposed
      # normal would have. Four nodes, a multiplier of two and three poses: 8
      # wanted, floored to 6.
      assert length(telemetry.added_ids) == 6
      assert rem(length(telemetry.added_ids), 3) == 0
    end

    test "a multiplier larger than the pose set is capped at one set per node" do
      # Monty's `min(sampling_multiplier, num_hyps_per_node)`: asking for ten when
      # the experiment named three poses still proposes three per node.
      poses = for index <- 0..2, do: inverse_rotation([0.0, 0.0, index * 120.0])

      {_updater, _updated, telemetry} =
        updater(initial_possible_poses: poses, sampling_multiplier: 10.0)
        |> BurstSamplingHypothesesUpdater.begin_step()
        |> then(fn updater ->
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            Hypotheses.empty(),
            features(),
            "mug",
            0.0
          )
        end)

      assert length(telemetry.added_ids) == 4 * 3
    end

    test "an observation no channel of the graph carries updates nothing" do
      {_updater, updated, telemetry} =
        BurstSamplingHypothesesUpdater.update_evidence(
          updater(),
          hypotheses(),
          %{"depth" => %{}},
          "mug",
          0.0
        )

      assert updated == nil
      assert telemetry == %{}
    end

    test "the first update resamples, because there is no evidence history to keep" do
      {_updater, updated, _telemetry} =
        updater()
        |> BurstSamplingHypothesesUpdater.begin_step()
        |> then(fn updater ->
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            hypotheses(),
            features(),
            "mug",
            0.0
          )
        end)

      # Nothing in the tracker yet means nothing is retained: Monty rebuilds the
      # space from the observation, and evidence starts accumulating from there.
      refute Enum.take(Hypotheses.locations(updated), 2) == Hypotheses.locations(hypotheses())
      assert Enum.all?(Hypotheses.locations(updated), fn [x | _] -> x <= 0.3 end)
    end

    test "the slope tracker follows the hypotheses from one step to the next" do
      {updater, _updated, _telemetry} =
        updater()
        |> BurstSamplingHypothesesUpdater.begin_step()
        |> then(fn updater ->
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            hypotheses(),
            features(),
            "mug",
            0.0
          )
        end)

      assert map_size(updater.evidence_slope_trackers) == 1
    end

    # A sampled hypothesis is placed where a node of the model could be, and
    # turned onto it: the pose is the product that maps the sensed frame onto the
    # stored one. A stored frame is measured, not constructed — unit and
    # perpendicular only to a few parts in a thousand — so the product is only
    # nearly a rotation, and Monty keeps it that way. Rounding it into a rotation
    # instead turns the sensed surface normal onto a normal the model does not
    # hold, an error of hundredths of a radian in every later step's pose
    # evidence.
    test "a sampled pose turns the sensed surface normal onto the stored one exactly" do
      updater = updater_for(measured_memory(), sampling_multiplier: 3.0, umbilical_num_poses: 2)

      {_updater, sampled, _telemetry} =
        updater
        |> BurstSamplingHypothesesUpdater.begin_step()
        |> then(fn updater ->
          BurstSamplingHypothesesUpdater.update_evidence(
            updater,
            Hypotheses.empty(),
            features(),
            "mug",
            0.0
          )
        end)

      # The normal of the one stored node, as the model measured it, and the
      # sensed normal the observation reports.
      stored_normal = [0.195_484, 0.098_572, 0.975_740]
      sensed_normal = Enum.take(@pose, 3)

      assert Hypotheses.poses(sampled) != []

      assert Enum.all?(Hypotheses.poses(sampled), fn pose ->
               Geometry.apply(pose, sensed_normal) == stored_normal
             end)
    end
  end

  describe "the state one object's update needs" do
    test "a burst over one object earns it what the whole memory's burst would" do
      whole = updater_for(two_object_memory(), initial_possible_poses: two_poses())
      one = BurstSamplingHypothesesUpdater.narrow(whole, "mug")

      from_whole = burst(whole, "mug")
      from_one = burst(one, "mug")

      assert from_one == from_whole
    end

    test "what it keeps is that object's tracker, and the memory is one object's" do
      both_objects = %{"mug" => stalled_tracker(), "cup" => stalled_tracker()}

      whole =
        updater_for(two_object_memory(), initial_possible_poses: two_poses())
        |> Map.put(:evidence_slope_trackers, both_objects)

      one = BurstSamplingHypothesesUpdater.narrow(whole, "mug")

      assert Map.keys(one.evidence_slope_trackers) == ["mug"]
      assert GraphMemory.get_memory_ids(one.graph_memory) == ["mug"]
    end
  end

  # Monty's `BurstSamplingNumHypsPerNodeTest`: how many hypotheses a node starts
  # with. Monty drives the private `_num_hyps_per_node` with a mocked updater and
  # asserts the number it returns; here the number is asked of the space the
  # first step actually builds, which is the same question with something to
  # count — and the pose type it branches on is carried beside the pose's
  # numbers, as Monty's feature dict carries it in the object (§2.50).
  describe "the number of hypotheses a node starts with" do
    # test_returns_len_initial_possible_poses_if_not_none
    test "a named pose set wins over what the pose allows" do
      poses = for index <- 0..2, do: inverse_rotation([0.0, 0.0, index * 120.0])

      assert started_with(
               starting_updater(initial_possible_poses: poses),
               features()
             ) ==
               nodes() * length(poses)
    end

    # test_returns_one_if_pose_vector_is_orientation_matrix
    test "an object orientation starts one hypothesis a node, because a frame is a frame" do
      assert started_with(starting_updater(), orientation_features()) == nodes()
    end

    # test_returns_two_if_pose_vector_is_surface_pose_vector_and_pose_fully_defined
    test "a defined surface pose starts two, because a normal has a mirror twin" do
      assert started_with(starting_updater(), surface_features(true)) == nodes() * 2
    end

    # test_returns_umbilical_num_poses_if_pose_vector_is_surface_pose_vector_and_pose_not_fully_defined
    test "an undefined surface pose is sampled around its normal, umbilical_num_poses times" do
      assert started_with(
               starting_updater(umbilical_num_poses: 3),
               surface_features(false)
             ) ==
               nodes() * 3
    end

    # test_raises_type_error_if_pose_vector_is_unsupported
    test "a pose the updater cannot use is named in the refusal" do
      features = %{
        "patch" => %{
          "pose_vectors" => :not_a_pose,
          "pose_fully_defined" => true,
          "rgba" => [0.2]
        }
      }

      assert_raise ArgumentError, ~r/Unsupported pose_vector type/, fn ->
        started_with(starting_updater(), features)
      end
    end
  end

  # test_sample_new_hypotheses_with_feature_matching
  # Five nodes, two of which carry the sensed colour. A burst that wants four
  test "new hypotheses are placed on the nodes whose features match" do
    # hypotheses takes two a node from the two best — the ones that match.
    updater =
      updater_for(two_matching_nodes_memory(), sampling_multiplier: 0.8)
      |> Map.put(:sampling_burst_steps, 5)

    {_updater, updated, telemetry} =
      BurstSamplingHypothesesUpdater.update_evidence(
        updater,
        Hypotheses.empty(),
        features(),
        "mug",
        0.0
      )

    added = Enum.take(Hypotheses.locations(updated), -length(telemetry.added_ids))

    assert length(added) == 4
    assert added |> Enum.uniq() |> Enum.sort() == [[0.1, 0.0, 0.0], [0.3, 0.0, 0.0]]
  end

  # test_calls_possible_sensed_direction_for_surface_pose_vectors
  test "a surface pose is sampled around its normal, so a node starts on both sides" do
    # Monty asserts that `possible_sensed_directions` was called; the directions
    # it answers with are the observable half of that: the stored frame and the
    # one turned half a turn about its normal — the same normal, the opposite
    # curvature direction.
    {_updater, updated, telemetry} =
      starting_updater()
      |> BurstSamplingHypothesesUpdater.update_evidence(
        Hypotheses.empty(),
        features(),
        "mug",
        0.0
      )

    poses = Enum.take(Hypotheses.poses(updated), -length(telemetry.added_ids))

    # Four nodes, two poses each: the stored frame and the one turned half a turn
    # about its normal — the same normal, the opposite curvature direction.
    assert length(poses) == 8
    assert [first, second] = Enum.uniq(poses)
    refute first == second

    # The two poses share exactly one row — the normal — and differ in the
    # curvature directions, which are the side of the surface they were seen
    # from.
    assert Enum.count(first, &(&1 in second)) == 1
  end

  # A burst wide enough that the per-node count is never capped by the
  # multiplier: Monty's case asks `_num_hyps_per_node` itself, so nothing else
  # may bind. The burst is set on the struct, which is how the rest of this file
  # puts the updater into a burst.
  defp starting_updater(options \\ []) do
    updater(Keyword.merge([sampling_multiplier: 10.0], options))
    |> Map.put(:sampling_burst_steps, 5)
  end

  defp nodes, do: length(GraphMemory.get_locations_in_graph(memory(), "mug", "patch"))

  # The hypothesis space a burst starts, as a count: Monty asks for the number a
  # node starts with, and this is that number with something to count.
  defp started_with(updater, features) do
    {_updater, updated, _telemetry} =
      BurstSamplingHypothesesUpdater.update_evidence(
        updater,
        Hypotheses.empty(),
        features,
        "mug",
        0.0
      )

    Hypotheses.count(updated)
  end

  defp surface_features(pose_fully_defined) do
    %{
      "patch" => %{
        "pose_vectors" => @pose,
        "pose_fully_defined" => pose_fully_defined,
        "rgba" => [0.2],
        PoseKind.key() => :surface_pose_vectors
      }
    }
  end

  defp orientation_features do
    %{
      "patch" => %{
        "pose_vectors" => List.flatten(@identity),
        "pose_fully_defined" => true,
        "rgba" => [0.2],
        PoseKind.key() => :orientation_matrix
      }
    }
  end
end
