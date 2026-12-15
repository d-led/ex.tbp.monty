defmodule Monty.Frameworks.Models.MotorPolicies.MotorPolicyParityTest do
  @moduledoc """
  The motor half answers what Monty's answers: which goal, what turn, what pitch.

  `scripts/record_monty_motor_policy.py` asked Monty's own `LookAtGoal`,
  `highest_confidence_goal`, `SinglePolicySelector` and `DistantPolicySelector`
  over four agent poses and five goal locations, and wrote down the actions they
  produced. These replay them. The salience parity test covers where a view
  finder *wants* to look; this covers what the body is told to do about it, which
  is the last hand-written arithmetic before an action leaves the system.

  Poses arrive as quaternions, not as Euler angles: a rotation vector and a
  sequence of Euler angles are different rotations in general, and what is being
  compared here is `LookAtGoal`, not two ways of reading a pose.
  """

  use ExUnit.Case, async: true

  alias Monty.Cmp.{Goal, Message}
  alias Monty.Frameworks.Actions.{ActionSamplers.ConstantSampler, LookUp, MoveForward, TurnLeft}
  alias Monty.Frameworks.Models.MotorPolicies

  alias Monty.Frameworks.Models.MotorPolicies.{
    BasePolicy,
    InformedPolicy,
    InformedPolicyRandomWalk,
    JumpToObserveGoal,
    MotorPolicyResult
  }

  alias Monty.Frameworks.Models.MotorPolicySelectors
  alias Monty.Frameworks.Models.MotorPolicySelectors.{DistantPolicySelector, SinglePolicySelector}
  alias Monty.Frameworks.Models.MotorSystemState.{AgentState, SensorState}
  alias Monty.Frameworks.Models.Salience.MotorPolicy.{GoalCollocatedWithSensor, LookAtGoal}
  alias Monty.Geometry.{Rotation, SurfaceNormal}

  @fixture Path.expand("../../../../fixtures/monty_motor_policy.json", __DIR__)

  # Degrees, well below anything a body could resolve; the recording is float64
  # arithmetic on float64 input.
  @degrees 1.0e-9

  @agent "agent_id_0"
  @sensor "camera_id_0"

  setup_all do
    {:ok, fixture: @fixture |> File.read!() |> Jason.decode!()}
  end

  test "a hypothesis jump poses the agent and its undo puts it back", %{fixture: fixture} do
    %{"pre_jump" => pre_jump, "goal" => recorded_goal, "steps" => steps} = fixture["jump"]

    state = jump_state(pre_jump)

    # The recording was taken before v0.62, when a goal was already the pose to
    # jump to and stated the gaze; v0.62 makes the goal the surface point and
    # moves the 1.5x stand-off into the policy. Restating the recorded goal in
    # the new form has to reproduce the recorded action exactly, which is what
    # this case checks about the split.
    distance = 0.025
    gaze = recorded_goal["direction"]
    normal = Enum.map(gaze, &(-1.0 * &1))
    surface_point = Enum.zip_with(recorded_goal["location"], gaze, &(&1 + 1.5 * distance * &2))

    policy =
      InformedPolicy.new(
        agent_id: @agent,
        action_sampler: ConstantSampler.new(actions: [MoveForward], translation_distance: 0.05),
        use_goal_driven_actions: true,
        desired_object_distance: distance
      )

    goal =
      goal(surface_point, 1.0, :gsg)
      |> Map.put(:morphological_features, %{"pose_vectors" => %SurfaceNormal{value: normal}})

    # The goal is only needed for the first step; the second judges where the
    # jump landed, and the third finishes the recovery.
    Enum.reduce(steps, policy, fn %{"step" => label, "actions" => expected}, policy ->
      observations = %{@agent => %{"view_finder" => %{"depth" => depth(label)}}}
      goal = if label == "a hypothesis jump", do: goal, else: nil

      {result, policy} =
        InformedPolicy.call(policy, context(), observations, state, percept(true), goal)

      assert_close_records(Enum.map(result.actions, &action_fields/1), expected, label)
      policy
    end)
  end

  test "an informed walk steps onto the object and back off it", %{fixture: fixture} do
    %{"translation_distance" => distance, "steps" => steps} = fixture["random_walk"]

    policy =
      InformedPolicyRandomWalk.new(
        agent_id: @agent,
        action_sampler:
          ConstantSampler.new(actions: [MoveForward], translation_distance: distance)
      )

    Enum.reduce(steps, policy, fn %{
                                    "on_object" => on_object,
                                    "actions" => expected,
                                    "undo_action" => expected_undo
                                  },
                                  policy ->
      {result, policy} =
        InformedPolicyRandomWalk.call(
          policy,
          context(),
          nil,
          nil,
          percept(on_object),
          nil
        )

      assert Enum.map(result.actions, &action_fields/1) == expected,
             "on_object #{on_object}: #{inspect(Enum.map(result.actions, &action_fields/1))}"

      assert undo_of(policy) == expected_undo
      policy
    end)
  end

  test "an action is undone by itself with its amount negated", %{fixture: fixture} do
    for %{"action" => recorded, "undo" => expected} <- fixture["undo"] do
      undo = MotorPolicies.undo_last_action(action_from(recorded))

      assert action_fields(undo) == expected,
             "undoing #{recorded["action"]} gave #{inspect(action_fields(undo))}"
    end
  end

  test "an action an informed policy cannot sample has no inverse", %{fixture: fixture} do
    %{"action" => "OrientHorizontal"} = fixture["not_undoable"]

    assert_raise ArgumentError, fn ->
      MotorPolicies.undo_last_action(action_from(fixture["not_undoable"]))
    end
  end

  test "of several goals, the most confident is pursued", %{fixture: fixture} do
    for %{"confidences" => confidences, "chosen" => chosen} <- fixture["highest_confidence_goal"] do
      goals =
        confidences
        |> Enum.with_index()
        |> Enum.map(fn {confidence, index} -> goal([0.0, 0.0, -1.0 - index], confidence) end)

      assert MotorPolicySelectors.highest_confidence_goal(goals) == Enum.at(goals, chosen)
    end
  end

  test "the turn and the pitch are Monty's", %{fixture: fixture} do
    for recorded <- fixture["look_at_goal"] do
      pose_name = recorded["pose"]
      location = recorded["goal"]

      {result, _policy} = look_at(pose(fixture, pose_name), goal(location))

      assert_close(
        actions(result),
        expected_actions(recorded),
        "pose #{pose_name}, goal #{inspect(location)}"
      )
    end
  end

  test "a goal on the sensor is refused", %{fixture: fixture} do
    %{"pose" => pose_name, "goal" => location, "raises" => "GoalCollocatedWithSensor"} =
      fixture["collocated"]

    assert_raise GoalCollocatedWithSensor, fn ->
      look_at(pose(fixture, pose_name), goal(location))
    end
  end

  test "a single policy selector pursues the most confident goal, whatever its sender", %{
    fixture: fixture
  } do
    %{"goals" => recorded, "actions" => expected} = fixture["single_policy_selector"]

    {result, _selector} =
      SinglePolicySelector.call(
        single(),
        context(),
        nil,
        pose(fixture, "looking straight ahead"),
        nil,
        goals(recorded)
      )

    assert_close(actions(result), expected_actions(%{"actions" => expected}))
  end

  test "a distant agent looks at a sensor module's most confident goal", %{fixture: fixture} do
    %{"goals" => recorded, "actions" => expected} =
      fixture["distant_policy_selector"]["sm_goals"]

    {result, selector} =
      DistantPolicySelector.call(
        distant(),
        context(),
        nil,
        pose(fixture, "turned thirty degrees"),
        nil,
        goals(recorded)
      )

    assert_close(actions(result), expected_actions(%{"actions" => expected}))
    assert selector.selected_policies == [LookAtGoal]
  end

  test "with no goals the distant agent falls back to its default policy", %{fixture: fixture} do
    %{"consulted_default" => 1, "actions" => []} =
      fixture["distant_policy_selector"]["no_goals"]

    {result, selector} =
      DistantPolicySelector.call(
        distant(),
        context(),
        nil,
        pose(fixture, "turned thirty degrees"),
        nil,
        []
      )

    assert selector.selected_policies == [BasePolicy]
    assert selector.selected_goals == [nil]
    assert [%MoveForward{}] = result.actions
  end

  # -- fixtures --------------------------------------------------------------

  # The pose Monty was given, rebuilt from the quaternions it was recorded with.
  defp pose(fixture, name) do
    %{
      "agent_position" => position,
      "agent_rotation_wxyz" => agent_rotation,
      "sensor_position" => sensor_position,
      "sensor_rotation_wxyz" => sensor_rotation
    } = Enum.find(fixture["poses"], &(&1["name"] == name))

    %{
      @agent => %AgentState{
        position: position,
        rotation: rotation(agent_rotation),
        sensors: %{
          @sensor => %SensorState{
            position: sensor_position,
            rotation: rotation(sensor_rotation)
          }
        }
      }
    }
  end

  defp rotation(quaternion) do
    {:ok, rotation} = Rotation.from_quaternion(List.to_tuple(quaternion))
    rotation
  end

  defp goal(location, confidence \\ 0.5, sender_type \\ :sm) do
    {:ok, goal} =
      Goal.new(
        location: location,
        confidence: confidence,
        pass_message: false,
        process_features_in_lm: false,
        sender_id: sender_id(sender_type),
        sender_type: sender_type
      )

    goal
  end

  defp sender_id(:sm), do: @sensor
  defp sender_id(:lm), do: "LM_0"
  defp sender_id(:gsg), do: "LM_0"

  defp goals(records),
    do: Enum.map(records, &goal(&1["location"], &1["confidence"], sender_type(&1["sender_type"])))

  defp sender_type("SM"), do: :sm
  defp sender_type("LM"), do: :lm
  defp sender_type("GSG"), do: :gsg

  # The agent a jump starts from, with the two sensors a distant agent carries
  # sharing one orientation, which is what a jump restores.
  defp jump_state(%{
         "agent_position" => position,
         "agent_rotation_wxyz" => agent_rotation,
         "sensor_position" => sensor_position,
         "sensor_rotation_wxyz" => sensor_rotation
       }) do
    %{
      @agent => %AgentState{
        position: position,
        rotation: rotation(agent_rotation),
        sensors: %{
          "view_finder" => %SensorState{
            position: sensor_position,
            rotation: rotation(sensor_rotation)
          },
          "patch" => %SensorState{
            position: sensor_position,
            rotation: rotation(sensor_rotation)
          }
        }
      }
    }
  end

  # `_should_undo_jump` reads the centre pixel: 1.0 and up means nothing was
  # there, so the jump is taken back.
  defp depth("nothing visible where it landed"), do: List.duplicate(List.duplicate(1.5, 4), 4)
  defp depth(_visible), do: List.duplicate(List.duplicate(0.5, 4), 4)

  defp percept(on_object?) do
    {:ok, message} =
      Message.new(
        location: nil,
        morphological_features: %{"on_object" => on_object?},
        non_morphological_features: %{},
        confidence: 1.0,
        pass_message: true,
        sender_id: "patch",
        sender_type: :sm,
        process_features_in_lm: false
      )

    message
  end

  defp undo_of(%InformedPolicyRandomWalk{undo_action: nil}), do: nil
  defp undo_of(%InformedPolicyRandomWalk{undo_action: action}), do: action_fields(action)

  # These policies draw from the episode's stream, so every call is given a
  # context that carries one — the same context a run gives them.
  defp context, do: Monty.EpisodeStream.context(0)

  defp look_at(state, goal) do
    LookAtGoal.call(
      LookAtGoal.new(agent_id: @agent, sensor_id: @sensor),
      context(),
      nil,
      state,
      nil,
      goal
    )
  end

  defp single do
    SinglePolicySelector.new(policy: LookAtGoal.new(agent_id: @agent, sensor_id: @sensor))
  end

  defp distant do
    DistantPolicySelector.new(
      jump_to_observe_goal:
        JumpToObserveGoal.new(agent_id: @agent, sensor_id: @sensor, desired_object_distance: 0.03),
      look_at_goal: LookAtGoal.new(agent_id: @agent, sensor_id: @sensor),
      default:
        BasePolicy.new(
          agent_id: @agent,
          action_sampler: ConstantSampler.new(actions: [MoveForward], translation_distance: 0.05)
        )
    )
  end

  # -- comparing -------------------------------------------------------------

  defp actions(%MotorPolicyResult{actions: actions}),
    do: Enum.map(actions, &{&1.__struct__, &1.rotation_degrees})

  defp expected_actions(%{"actions" => expected}) do
    Enum.map(expected, fn %{"action" => name, "rotation_degrees" => degrees} ->
      {action(name), degrees}
    end)
  end

  defp action("TurnLeft"), do: TurnLeft
  defp action("LookUp"), do: LookUp

  # An action as the fixture records it: the struct, and the fields that tell one
  # action from another.
  defp action_from(%{"action" => name} = record) do
    module = module_of(name)
    known = struct(module)

    attributes =
      record
      |> Map.take([
        "agent_id",
        "rotation_degrees",
        "constraint_degrees",
        "distance",
        "direction",
        "left_distance",
        "forward_distance"
      ])
      |> Enum.map(fn {key, value} -> {String.to_existing_atom(key), value} end)
      |> Enum.filter(fn {key, _value} -> Map.has_key?(known, key) end)

    struct!(module, attributes)
  end

  defp action_fields(action) do
    %{
      "action" => action.__struct__ |> Module.split() |> List.last(),
      "agent_id" => action.agent_id,
      "rotation_degrees" => Map.get(action, :rotation_degrees),
      "constraint_degrees" => Map.get(action, :constraint_degrees),
      "distance" => Map.get(action, :distance),
      "direction" => Map.get(action, :direction),
      "location" => Map.get(action, :location),
      "rotation_quat" => quaternion_list(Map.get(action, :rotation_quat))
    }
  end

  defp quaternion_list(nil), do: nil
  defp quaternion_list({w, x, y, z}), do: [w, x, y, z]

  defp module_of(name) do
    [__MODULE__, Monty.Frameworks.Actions]
    |> Enum.map(&Module.concat(&1, name))
    |> Enum.find(&Code.ensure_loaded?/1)
    |> case do
      nil -> raise ArgumentError, "no Elixir action named #{name}"
      module -> module
    end
  end

  defp assert_close_records(actual, expected, label) do
    assert length(actual) == length(expected),
           "#{label}: expected #{length(expected)} actions, got #{length(actual)}"

    Enum.zip(actual, expected)
    |> Enum.each(fn {got, want} ->
      assert map_size(got) == map_size(want), "#{label}: records differ in shape"

      for {key, want_value} <- want do
        assert_value(Map.fetch!(got, key), want_value, "#{label}.#{key}")
      end
    end)
  end

  # Quaternions and poses are computed on both sides from the same inputs, so a
  # billionth is a difference in how the maths was written, not in the answer.
  defp assert_value(got, want, label) when is_number(got) and is_number(want),
    do: assert_in_delta(got, want, @degrees, label)

  defp assert_value(got, want, label) when is_list(got) and is_list(want) do
    assert length(got) == length(want), label

    Enum.zip(got, want)
    |> Enum.each(fn {got_value, want_value} -> assert_value(got_value, want_value, label) end)
  end

  defp assert_value(got, want, label),
    do: assert(got == want, "#{label}: #{inspect(got)} is not #{inspect(want)}")

  defp assert_close(actual, expected, label \\ "") do
    assert length(actual) == length(expected),
           "#{label}: expected #{length(expected)} actions, got #{length(actual)}"

    Enum.zip(actual, expected)
    |> Enum.each(fn {{got_action, got_degrees}, {want_action, want_degrees}} ->
      assert got_action == want_action,
             "#{label}: #{inspect(got_action)} is not #{inspect(want_action)}"

      assert_in_delta got_degrees,
                      want_degrees,
                      @degrees,
                      "#{label}: #{got_degrees} is not #{want_degrees}"
    end)
  end
end
