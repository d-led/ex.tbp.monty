defmodule Monty.Validation.SetupParityTest do
  @moduledoc """
  The setup the port builds is the setup Monty's own Hydra composition resolves.

  `test/fixtures/monty_setup.json` records, for representative experiments, the
  classes and resolved parameters Monty constructs from its config: agent and
  sensor classes, every learning module's class and arguments, the motor
  system, recognition strategy, object order and logging. This test opens each
  experiment through `Monty.Studio` and holds the port's setup to that record.
  """

  use ExUnit.Case, async: false

  @fixture Path.expand("../../fixtures/monty_setup.json", __DIR__)

  @roots %{
    "MONTY_MODELS" => "/monty/models",
    "MONTY_DATA" => "/monty/data",
    "MONTY_LOGS" => "/monty/logs",
    "MONTY_LIBRARIES" => "/monty/libraries"
  }

  setup_all do
    %{"experiments" => experiments} = @fixture |> File.read!() |> Jason.decode!()
    {:ok, experiments: experiments}
  end

  setup do
    previous = Map.new(@roots, fn {variable, _value} -> {variable, System.get_env(variable)} end)
    Enum.each(@roots, fn {variable, value} -> System.put_env(variable, value) end)

    on_exit(fn ->
      Enum.each(previous, fn
        {variable, nil} -> System.delete_env(variable)
        {variable, value} -> System.put_env(variable, value)
      end)
    end)

    :ok
  end

  test "every recorded experiment resolves to the setup Monty resolves", %{
    experiments: experiments
  } do
    for {name, expected} <- experiments do
      assert {:ok, opened} = Monty.Studio.open(name)
      port = normalize(setup_of(opened.setup))

      assert difference(port, expected, "") == nil,
             "#{name}: #{inspect(difference(port, expected, ""))}"
    end
  end

  defp setup_of(setup) do
    %{
      "experiment_class" => setup.experiment_class && setup.experiment_class.class,
      "monty_class" => setup.monty_class && setup.monty_class.class,
      "agent_class" => setup.agent_class,
      "seed" => setup.seed,
      "epochs" => %{"train" => setup.epochs.train, "eval" => setup.epochs.eval},
      "phases" => %{"train" => setup.phases.train, "eval" => setup.phases.eval},
      "model_name_or_path" => setup.model_name_or_path,
      "supervised_lm_ids" => setup.supervised_lm_ids,
      "sensors" =>
        Enum.map(setup.sensors, fn sensor ->
          %{
            "key" => sensor.key,
            "id" => sensor.id,
            "class" => sensor.module.class,
            "config" => sensor.config
          }
        end),
      "learning_modules" =>
        Enum.map(setup.learning_modules, fn module ->
          %{
            "key" => module.key,
            "id" => module.id,
            "class" => module.module.class,
            "config" => module.config
          }
        end),
      "motor_system_config" => setup.motor_system_config,
      "recognition_strategy" => setup.recognition_strategy,
      "object_names" => setup.object_names,
      "positioning" => setup.positioning,
      "logging" => %{
        "run_name" => setup.logging.run_name,
        "output_dir" => setup.logging.output_dir,
        "logger" => setup.logging.logger.class,
        "handlers" =>
          Enum.map(setup.logging.handlers, fn handler ->
            %{"class" => handler.module.class, "config" => handler.config}
          end)
      }
    }
  end

  defp normalize(value) when is_binary(value), do: replace_roots(value)

  # Setup resolves nested loggers to descriptors; Monty's config keeps the
  # target path. Both name the same class, so compare them as the target path.
  defp normalize(%{module: %{python: python, class: class}, config: config}) do
    target = String.replace_suffix(python, ".py", "") <> "." <> class

    case normalize(config) do
      empty when empty == %{} -> %{"_target_" => target}
      config -> %{"_target_" => target, "config" => config}
    end
  end

  defp normalize(value) when is_map(value), do: Map.new(value, fn {k, v} -> {k, normalize(v)} end)
  defp normalize(value) when is_list(value), do: Enum.map(value, &normalize/1)
  defp normalize(value), do: value

  defp replace_roots(value) do
    roots()
    |> Enum.reduce(value, fn {root, token}, value ->
      if String.starts_with?(value, root),
        do: token <> String.replace_prefix(value, root, ""),
        else: value
    end)
  end

  defp roots do
    roots =
      Map.new(@roots, fn {variable, value} -> {value, "<#{variable}>"} end)
      |> Map.put_new(System.user_home!(), "<HOME>")

    Enum.sort_by(roots, fn {root, _token} -> -byte_size(root) end)
  end

  defp difference(port, monty, path) when is_map(port) and is_map(monty) do
    (Map.keys(port) ++ Map.keys(monty))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.find_value(fn key ->
      difference(Map.get(port, key), Map.get(monty, key), join(path, key))
    end)
  end

  defp difference(port, monty, path) when is_list(port) and is_list(monty) do
    if port == monty, do: nil, else: %{field: path, port: port, monty: monty}
  end

  defp difference(port, monty, path),
    do: if(port == monty, do: nil, else: %{field: path, port: port, monty: monty})

  defp join("", key), do: key
  defp join(path, key), do: "#{path}.#{key}"
end
