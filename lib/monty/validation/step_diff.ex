defmodule Monty.Validation.StepDiff do
  @moduledoc """
  Compare the state a learning module holds after a step with what Monty
  recorded for the same step.

  A recording names the fields a module's conclusion depends on: the possible
  matches, the most likely hypothesis and where it sits, each graph's evidence
  space, and the pose-uniqueness numbers behind an episode's ending. Two
  implementations that agree on a conclusion can still have parted earlier, at
  one of these fields. `first_difference/2` walks them in the order the recorder
  writes them and names the first one that is not the same, so a probe can say
  *where* the two runs leave each other instead of only that they do.

  `snapshot/2` puts the port's `EvidenceGraphLM` into the same shape as the
  recording's `state` map — with the recorder's own field names — so the two can
  be compared as the same thing. Floats are compared to one part in a billion:
  a quaternion or a direction that agrees to the last digit of a float32
  computation is the same decision, while a difference a step's arithmetic
  makes is not. A parity test of one function stays exact; this tool is for
  finding the first field a whole step disagrees on.
  """

  @tolerance 1.0e-9

  alias Monty.Frameworks.Models.Buffer.FeatureAtLocationBuffer
  alias Monty.Frameworks.Models.EvidenceMatching.Hypotheses
  alias Monty.Frameworks.Models.EvidenceMatching.LearningModule.EvidenceGraphLM
  alias Monty.Geometry
  alias Monty.Geometry.Rotation

  @state_fields [
    "terminal_state",
    "possible_matches",
    "detected_object",
    "mlh",
    "graphs",
    "symmetry_evidence",
    "unique_poses"
  ]

  @mlh_fields ["graph_id", "mlh_id", "location", "rotation_quaternion", "evidence"]

  @graph_fields [
    "hypotheses",
    "max_evidence",
    "within_x_percent",
    "top_evidence",
    "evidence_all",
    "locations_all",
    "poses_all"
  ]

  @unique_fields [
    "poses",
    "ids",
    "unique",
    "path_similarity_threshold",
    "pose_similarity_threshold",
    "spread",
    "turn"
  ]

  @type difference :: %{field: String.t(), port: term(), monty: term()}

  @doc """
  The learning module's state after a step, in the recorder's field names.

  With `full: true`, each graph also carries every hypothesis' evidence,
  location and pose, the shape a recording made with `MONTY_RECORD_EVIDENCE=1`
  holds.
  """
  @spec snapshot(EvidenceGraphLM.t(), keyword()) :: map()
  def snapshot(%EvidenceGraphLM{} = lm, options \\ []) do
    full = Keyword.get(options, :full, false)

    %{
      "terminal_state" => terminal_state(lm.terminal_state),
      "possible_matches" => lm.possible_matches,
      "detected_object" => lm.detected_object,
      "mlh" => mlh(lm),
      "graphs" => graphs(lm, full),
      "symmetry_evidence" => lm.symmetry_evidence,
      "unique_poses" => unique_poses(lm)
    }
  end

  @doc """
  The first field where the port's snapshot and Monty's recorded state differ,
  or `nil` when they agree.

  Top-level fields are visited in the recorder's order; maps below them in their
  recorded field order, with graph ids sorted. A field present on one side only
  is a difference, with `:missing` on the side that lacks it. `possible_matches`
  is compared as the set of objects that can still be the answer: the order of
  that list is memory order, and the MLH field is where a tie it broke shows.
  """
  @spec first_difference(map(), map()) :: difference() | nil
  def first_difference(port, monty) when is_map(port) and is_map(monty) do
    compare_map("", port, monty, @state_fields)
  end

  defp compare_map(path, port, monty, ordered) do
    keys = ordered ++ Enum.sort((Map.keys(port) ++ Map.keys(monty)) -- ordered)

    Enum.find_value(Enum.uniq(keys), fn key ->
      field = join(path, key)

      case {Map.fetch(port, key), Map.fetch(monty, key)} do
        {{:ok, value}, {:ok, value}} ->
          nil

        {{:ok, port_value}, {:ok, monty_value}} ->
          compare_value(field, port_value, monty_value)

        {{:ok, port_value}, :error} ->
          %{field: field, port: port_value, monty: :missing}

        {:error, {:ok, monty_value}} ->
          %{field: field, port: :missing, monty: monty_value}

        {:error, :error} ->
          nil
      end
    end)
  end

  defp compare_value("possible_matches", port, monty)
       when is_list(port) and is_list(monty) do
    if Enum.sort(port) == Enum.sort(monty),
      do: nil,
      else: %{field: "possible_matches", port: port, monty: monty}
  end

  defp compare_value(field, port, monty) when is_map(port) and is_map(monty) do
    compare_map(field, port, monty, field_order(field))
  end

  defp compare_value(field, port, monty) do
    if same?(port, monty), do: nil, else: %{field: field, port: port, monty: monty}
  end

  defp field_order("mlh"), do: @mlh_fields
  defp field_order("unique_poses"), do: @unique_fields
  defp field_order("graphs"), do: []
  defp field_order("graphs." <> _graph_id), do: @graph_fields
  defp field_order(_path), do: []

  defp same?(port, monty) when is_list(port) and is_list(monty) do
    length(port) == length(monty) and
      Enum.zip(port, monty) |> Enum.all?(fn {p, m} -> same?(p, m) end)
  end

  defp same?(port, monty) when is_number(port) and is_number(monty),
    do: abs(port - monty) <= @tolerance

  defp same?(port, monty), do: port === monty

  defp join("", key), do: key
  defp join(path, key), do: "#{path}.#{key}"

  defp terminal_state(nil), do: nil
  defp terminal_state(state) when is_atom(state), do: Atom.to_string(state)
  defp terminal_state(state), do: state

  defp mlh(lm) do
    mlh = EvidenceGraphLM.get_current_mlh(lm)

    %{
      "graph_id" => mlh.graph_id,
      "mlh_id" => mlh.mlh_id,
      "location" => mlh.location,
      "rotation_quaternion" => mlh.rotation |> Rotation.to_quaternion() |> Tuple.to_list(),
      "evidence" => mlh.evidence
    }
  end

  defp graphs(lm, full) do
    lm.hypotheses
    |> Enum.filter(fn {_graph_id, hypotheses} -> Hypotheses.count(hypotheses) > 0 end)
    |> Map.new(fn {graph_id, hypotheses} ->
      scores = Hypotheses.evidence(hypotheses)
      best = Hypotheses.max_evidence(hypotheses)

      summary = %{
        "hypotheses" => Hypotheses.count(hypotheses),
        "max_evidence" => best,
        "within_x_percent" => within_x_percent(scores, best, lm.x_percent_threshold),
        "top_evidence" => scores |> Enum.sort(:desc) |> Enum.take(5)
      }

      {graph_id, if(full, do: Map.merge(summary, full_graph(hypotheses)), else: summary)}
    end)
  end

  defp full_graph(hypotheses) do
    %{
      "evidence_all" => Hypotheses.evidence(hypotheses),
      "locations_all" => Hypotheses.locations(hypotheses),
      "poses_all" => Hypotheses.poses(hypotheses)
    }
  end

  defp within_x_percent(_scores, best, _percentage) when not is_number(best) or best <= 0,
    do: 0

  defp within_x_percent(scores, best, percentage) do
    threshold = best - best / 100 * percentage

    Enum.count(scores, fn score -> is_number(score) and score > threshold end)
  end

  # Monty's recorder wraps `_check_for_unique_poses` and writes down the two
  # maxima it compared, and `get_unique_pose_if_available` is the only caller.
  # This port asks the same question at the same place; the snapshot computes
  # the two numbers again from the public hypothesis space and the module's
  # thresholds, so a probe can compare the pose test itself rather than only
  # the episode ending it produced.
  defp unique_poses(lm) do
    with [object_id] <- lm.possible_matches,
         true <- FeatureAtLocationBuffer.get_num_observations_on_object(lm.buffer) > 0 do
      ids = EvidenceGraphLM.get_possible_hypothesis_ids(lm, object_id)

      if ids == [] do
        nil
      else
        hypotheses = Map.fetch!(lm.hypotheses, object_id)
        mlh = EvidenceGraphLM.get_current_mlh(lm)
        locations = Enum.map(ids, &Hypotheses.location(hypotheses, &1))
        centre = Enum.zip_with(locations, &Monty.Math.mean/1)
        spread = locations |> Enum.map(&distance(&1, centre)) |> Enum.max()
        most_likely = Rotation.to_matrix(mlh.rotation)

        turns =
          Enum.map(ids, fn id ->
            pose = Hypotheses.pose(hypotheses, id)
            cosine = (trace(Geometry.mul(Geometry.transpose(most_likely), pose)) - 1) / 2
            :math.acos(Monty.Math.clip(cosine, -1.0, 1.0))
          end)

        turn = Enum.max(turns)

        %{
          "poses" => length(ids),
          "ids" => if(length(ids) <= 32, do: ids, else: nil),
          "unique" =>
            spread < lm.path_similarity_threshold and turn <= lm.pose_similarity_threshold,
          "path_similarity_threshold" => lm.path_similarity_threshold,
          "pose_similarity_threshold" => lm.pose_similarity_threshold,
          "spread" => spread,
          "turn" => turn
        }
      end
    else
      _no_single_object_or_nothing_observed -> nil
    end
  end

  defp distance(a, b) do
    a
    |> Enum.zip(b)
    |> Enum.map(fn {x, y} -> (x - y) * (x - y) end)
    |> Enum.sum()
    |> :math.sqrt()
  end

  defp trace([[a, _b, _c], [_d, e, _f], [_g, _h, i]]), do: a + e + i
end
