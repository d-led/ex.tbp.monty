defmodule Monty.TestDoubles.Test do
  # Monty's own test doubles (`tests/unit/frameworks/models/fakes/`), and the two
  # things the port has to do with them: build the class a fixture config names,
  # and place that class in the module map — which is generated from Monty's
  # `src/` and therefore knows nothing about `tests/`.

  use ExUnit.Case, async: true

  alias Monty.ModuleMap
  alias Monty.TestDoubles.{FakeLearningModule, FakeSensorModule}

  @sensor_class "tests.unit.frameworks.models.fakes.sensor_modules.FakeSensorModule"
  @learning_class "tests.unit.frameworks.models.fakes.learning_modules.FakeLearningModule"

  describe "the fake sensor module" do
    test "is built by the class a fixture config names" do
      assert {:ok, %FakeSensorModule{}} =
               FakeSensorModule.from_config(%{"_target_" => @sensor_class}, [])
    end

    test "refuses a class that is not itself" do
      assert {:error, {:unsupported_sensor_module, _other}} =
               FakeSensorModule.from_config(
                 %{"_target_" => "tbp.monty.frameworks.models.sensor_modules.CameraSM"},
                 []
               )
    end

    test "an identity frame at the origin, whatever it was shown" do
      {:ok, sensor} = FakeSensorModule.from_config(%{"_target_" => @sensor_class}, [])

      {message, _sensor} = FakeSensorModule.step(%{"depth" => [[1.0]]}, false, nil, sensor)

      assert message.location == [0.0, 0.0, 0.0]
      assert message.confidence == 1.0
      assert message.sender_type == :sm
      assert message.morphological_features["pose_fully_defined"] == true
      assert message.non_morphological_features == %{"depth" => [[1.0]]}
    end
  end

  describe "the fake learning module" do
    test "is built by the class a fixture config names" do
      assert {:ok, %FakeLearningModule{}} =
               FakeLearningModule.from_config(%{"_target_" => @learning_class}, [])
    end

    test "decides nothing: no vote, no conclusion, no goal" do
      module = FakeLearningModule.new()

      assert {nil, ^module} = FakeLearningModule.send_out_vote(module)
      assert FakeLearningModule.conclusion(module) == nil
      assert {[], ^module} = FakeLearningModule.propose_goals(module)
      assert {^module, nil} = FakeLearningModule.update_terminal_condition(module)
    end

    test "reports the two attributes a test reads back" do
      assert FakeLearningModule.state_dict(FakeLearningModule.new()) == %{
               test_attr_1: true,
               test_attr_2: true
             }
    end
  end

  describe "the map places a double" do
    test "a test double resolves to the module written here" do
      assert {:ok, %{status: :implemented, elixir: "Monty.TestDoubles.FakeSensorModule"}} =
               ModuleMap.resolve(@sensor_class)

      assert ModuleMap.implemented?(@learning_class)
    end

    test "a class under tests/ that is not in the table stays unknown" do
      assert ModuleMap.resolve("tests.unit.frameworks.models.fakes.something.Elsewhere") == :error
    end
  end
end
