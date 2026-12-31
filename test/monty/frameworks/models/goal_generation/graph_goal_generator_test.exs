defmodule Monty.Frameworks.Models.GoalGeneration.GraphGoalGeneratorTest do
  use ExUnit.Case, async: true

  alias Monty.Cmp.{Goal, Message}
  alias Monty.Frameworks.Models.Buffer.FeatureAtLocationBuffer
  alias Monty.Frameworks.Models.GoalGeneration.{GraphGoalGenerator, ParentLMNotProvided}

  defp generator(options \\ []), do: GraphGoalGenerator.new(options)

  # A goal in the only shape this class understands: somewhere to be.
  defp goal(location), do: %Goal{sender_id: "LM_0", sender_type: :lm, location: location}

  defp percept(channel, location) do
    {:ok, message} =
      Message.new(
        location: location,
        morphological_features: %{
          "pose_vectors" =>
            Monty.Geometry.SurfacePoseVectors.new([0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [
              0.0,
              1.0,
              0.0
            ]),
          "pose_fully_defined" => true,
          "on_object" => true
        },
        non_morphological_features: %{},
        confidence: 1.0,
        pass_message: true,
        process_features_in_lm: true,
        sender_id: channel,
        sender_type: :sm
      )

    message
  end

  describe "belonging to a learning module" do
    test "a generator without one says so rather than answering nil" do
      assert_raise ParentLMNotProvided, fn -> GraphGoalGenerator.parent_lm(generator()) end
    end

    test "being given one starts from no goals" do
      parent = %{buffer: FeatureAtLocationBuffer.new()}

      generator =
        generator()
        |> GraphGoalGenerator.set_driving_goal(goal([1.0, 0.0, 0.0]))
        |> GraphGoalGenerator.put_parent_lm(parent)

      assert GraphGoalGenerator.parent_lm(generator) == generator.parent_lm
      assert GraphGoalGenerator.output_goals(generator) == []
      assert generator.driving_goal == nil
    end
  end

  describe "what a generator outputs" do
    test "nothing, until it generates a goal" do
      assert GraphGoalGenerator.output_goals(generator()) == []
    end

    test "the goal it holds, once it holds one" do
      held = goal([0.1, 0.2, 0.3])

      assert GraphGoalGenerator.output_goals(%{
               generator()
               | output_goal: held
             }) == [held]
    end
  end

  describe "whether two messages have distinct locations" do
    test "an undefined message says nothing, so it is not a difference" do
      refute GraphGoalGenerator.messages_have_distinct_locations?(
               nil,
               percept("patch", [0.0, 0.0, 0.0]),
               0.015
             )

      refute GraphGoalGenerator.messages_have_distinct_locations?(
               percept("patch", [0.0, 0.0, 0.0]),
               nil,
               0.015
             )
    end

    test "a message in the same place is not a difference" do
      refute GraphGoalGenerator.messages_have_distinct_locations?(
               percept("patch", [0.0, 0.0, 0.0]),
               percept("patch", [0.005, 0.0, 0.0]),
               0.015
             )
    end

    test "a message further away than the tolerance is" do
      assert GraphGoalGenerator.messages_have_distinct_locations?(
               percept("patch", [0.0, 0.0, 0.0]),
               percept("patch", [0.05, 0.0, 0.0]),
               0.015
             )
    end

    test "a message with no location is not a difference" do
      # `_check_messages_have_distinct_locations` compares locations and
      # nothing else: a message that carries none cannot have moved.
      refute GraphGoalGenerator.messages_have_distinct_locations?(
               %{percept("patch", [0.0, 0.0, 0.0]) | location: nil},
               percept("patch", [0.05, 0.0, 0.0]),
               0.015
             )
    end
  end

  describe "whether the goal in hand was achieved" do
    # The buffer already holds this step's percept when the generator runs, so
    # the previous step's is the one before last — which is what Monty compares
    # against.
    defp holding_a_goal(previous, current) do
      buffer =
        FeatureAtLocationBuffer.new()
        |> FeatureAtLocationBuffer.append_input_percepts([previous])
        |> FeatureAtLocationBuffer.append_input_percepts([current])

      buffer = %{buffer | channel_sender_types: %{"patch" => :sm}}

      %{
        generator()
        | parent_lm: %{buffer: buffer},
          output_goal: goal([0.0, 0.0, 0.0])
      }
    end

    defp holding_a_goal(previous), do: holding_a_goal(previous, percept("patch", [0.0, 0.0, 0.0]))

    test "nothing is achieved when no goal was ever output" do
      refute GraphGoalGenerator.output_goal_achieved?(
               generator(),
               [percept("patch", [0.1, 0.0, 0.0])]
             )
    end

    test "the input moving says the agent went somewhere" do
      assert GraphGoalGenerator.output_goal_achieved?(
               holding_a_goal(percept("patch", [0.0, 0.0, 0.0])),
               [percept("patch", [0.1, 0.0, 0.0])]
             )
    end

    test "the input staying put says it did not" do
      refute GraphGoalGenerator.output_goal_achieved?(
               holding_a_goal(percept("patch", [0.0, 0.0, 0.0])),
               [percept("patch", [0.001, 0.0, 0.0])]
             )
    end

    test "a previous percept from another channel says nothing" do
      refute GraphGoalGenerator.output_goal_achieved?(
               holding_a_goal(percept("view", [0.0, 0.0, 0.0])),
               [percept("patch", [0.1, 0.0, 0.0])]
             )
    end
  end
end
