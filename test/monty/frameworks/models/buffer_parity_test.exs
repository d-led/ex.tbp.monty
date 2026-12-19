defmodule Monty.Frameworks.Models.BufferParityTest do
  @moduledoc """
  The feature-at-location buffer answers the values Monty recorded.

  `scripts/record_monty_buffer.py` feeds three steps — two sensor channels and a
  learning-module channel, a channel that goes silent, and a last step off the
  object — through Monty's `FeatureAtLocationBuffer`, then records its fixed
  reads: locations, displacements, both current poses (one stale), the feature
  table with NaN padding, step 0's indexed row, and the statistics getters after
  two updates.

  Monty's NaN padding is the port's `nil`. Numbers compare to `1.0e-12`;
  dimensions, booleans, `nil` and the step-0 row shape are exact.

  `async: true`: the fixture is read-only and no application setting is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Cmp.Message
  alias Monty.Frameworks.Models.Buffer.FeatureAtLocationBuffer
  alias Monty.Geometry.SurfacePoseVectors

  @fixture Path.expand("../../../fixtures/monty_buffer.json", __DIR__)
  @tolerance 1.0e-12

  test "the port answers Monty's feature-at-location buffer" do
    %{"percepts" => percepts, "stats_updates" => stats_updates, "cases" => cases} =
      @fixture |> File.read!() |> Jason.decode!()

    buffer =
      percepts
      |> Enum.reduce(FeatureAtLocationBuffer.new(), fn step, buffer ->
        {:ok, buffer} = FeatureAtLocationBuffer.append(buffer, Enum.map(step, &message/1))
        buffer
      end)
      |> apply_stats(stats_updates)

    for %{"operation" => operation, "args" => args, "expected" => expected} <- cases do
      actual = call(buffer, operation, args)
      assert_close(actual, expected, "#{operation}#{inspect(args)}")
    end
  end

  defp message(spec) do
    morphological_features =
      Map.new(spec["morphological_features"], fn
        {"pose_vectors", matrix} -> {"pose_vectors", %SurfacePoseVectors{value: matrix}}
        {key, value} -> {key, value}
      end)

    attributes = %{
      sender_id: spec["sender_id"],
      sender_type: sender_type(spec["sender_type"]),
      location: spec["location"],
      morphological_features: morphological_features,
      non_morphological_features: spec["non_morphological_features"],
      process_features_in_lm: spec["process_features_in_lm"]
    }

    attributes =
      if spec["displacement"] == nil,
        do: attributes,
        else: Map.put(attributes, :displacement, %{"displacement" => spec["displacement"]})

    {:ok, message} = Message.new(attributes)
    message
  end

  defp sender_type("SM"), do: :sm
  defp sender_type("LM"), do: :lm

  defp apply_stats(buffer, updates) do
    Enum.reduce(updates, buffer, fn update, buffer ->
      FeatureAtLocationBuffer.update_stats(buffer, update, update_time: false)
    end)
  end

  defp call(buffer, "size", []), do: FeatureAtLocationBuffer.size(buffer)
  defp call(buffer, "current_location", []), do: FeatureAtLocationBuffer.current_location(buffer)

  defp call(buffer, "get_all_locations_on_object", []),
    do: FeatureAtLocationBuffer.get_all_locations_on_object(buffer)

  defp call(buffer, "get_currently_on_object", []),
    do: FeatureAtLocationBuffer.get_currently_on_object(buffer)

  defp call(buffer, "current_displacement", []),
    do: FeatureAtLocationBuffer.current_displacement(buffer)

  defp call(buffer, "first_displacement_len", []),
    do: FeatureAtLocationBuffer.first_displacement_len(buffer)

  defp call(buffer, "get_current_pose", [channel]) do
    {:ok, pose} = FeatureAtLocationBuffer.get_current_pose(buffer, channel)
    pose
  end

  defp call(buffer, "get_all_features_on_object", []),
    do: FeatureAtLocationBuffer.get_all_features_on_object(buffer)

  defp call(buffer, "get_last_obs_processed", []),
    do: FeatureAtLocationBuffer.get_last_obs_processed(buffer)

  defp call(buffer, "get_num_processed_steps", []),
    do: FeatureAtLocationBuffer.get_num_processed_steps(buffer)

  defp call(buffer, "get_num_goals_generated", []),
    do: FeatureAtLocationBuffer.get_num_goals_generated(buffer)

  defp call(buffer, "get_matching_step_when_output_goal_set", []),
    do: FeatureAtLocationBuffer.get_matching_step_when_output_goal_set(buffer)

  defp call(buffer, "get_num_steps_post_output_goal_generated", []),
    do: FeatureAtLocationBuffer.get_num_steps_post_output_goal_generated(buffer)

  defp call(buffer, "at", [index]), do: FeatureAtLocationBuffer.at(buffer, index)

  defp assert_close(actual, expected, path) when is_map(actual) and is_map(expected) do
    assert Enum.sort(Map.keys(actual)) == Enum.sort(Map.keys(expected)),
           "#{path}: keys #{inspect(Map.keys(actual))} vs #{inspect(Map.keys(expected))}"

    for key <- Map.keys(expected) do
      assert_close(Map.fetch!(actual, key), Map.fetch!(expected, key), "#{path}.#{key}")
    end
  end

  defp assert_close(actual, expected, path) when is_list(actual) and is_list(expected) do
    assert length(actual) == length(expected),
           "#{path}: length #{length(actual)} vs #{length(expected)}"

    Enum.zip_with(actual, expected, fn a, e -> assert_close(a, e, path) end)
  end

  defp assert_close(actual, expected, path) when is_number(actual) and is_number(expected) do
    assert_in_delta actual, expected, @tolerance, "#{path}: #{actual} vs #{expected}"
  end

  defp assert_close(actual, expected, path) do
    assert actual == expected, "#{path}: #{inspect(actual)} vs #{inspect(expected)}"
  end
end
