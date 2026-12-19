defmodule Monty.Validation.AcceptanceLadderTest do
  @moduledoc """
  The acceptance ladder, held digit for digit.

  `mix monty.run base_config_10distinctobj_dist_agent --episodes 1 --steps 8
  --no-record --world synthetic --pretrained-dir <models>/pretrained_ycb_v10`
  steps the hot path end to end. The test below runs the same command twice —
  once with the native kernels and once with the Elixir reference — and compares
  each step's goals, evidence, hypothesis count and possible count, and the
  run's summary, with `test/fixtures/acceptance_ladder.json`.

  The library is the exported `pretrained_ycb_v10` memory, which CI fetches from
  the same archive, so the digits are a property of the code and not of the
  machine. The synthetic stand-in is the deterministic world for the golden
  fixture: a MuJoCo image is rasterised by the machine's GL driver, so its last
  digits differ between platforms. A separate case runs the same ladder over
  `ex_mujoco` with both kernels and holds those two answers equal to each other.
  Timings are left out: the step line's clock is not a decision.
  """

  use ExTbpMonty.DataCase, async: false

  alias Monty.Test.Tmp

  @fixture Path.expand("../../fixtures/acceptance_ladder.json", __DIR__)
  @experiment "base_config_10distinctobj_dist_agent"
  @pretrained "pretrained_ycb_v10"
  @golden_world "synthetic"
  @mujoco_world "ex_mujoco"

  @moduletag timeout: 120_000

  setup do
    Mix.shell(Mix.Shell.Process)

    _libraries = Tmp.libraries("acceptance-ladder-libraries")

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      Monty.Test.PrerequisiteDownloads.stop_all()
      Application.delete_env(:ex_tbp_monty, :native_kernels?)
    end)

    {:ok, expected: @fixture |> File.read!() |> Jason.decode!(), pretrained_dir: pretrained_dir()}
  end

  test "the native kernels answer the golden ladder", %{expected: expected, pretrained_dir: dir} do
    assert ladder(dir, @golden_world) == expected
  end

  test "the reference kernels answer the same golden ladder", %{
    expected: expected,
    pretrained_dir: dir
  } do
    Application.put_env(:ex_tbp_monty, :native_kernels?, false)

    assert ladder(dir, @golden_world) == expected
  end

  test "the native and reference kernels step the same MuJoCo world identically", %{
    pretrained_dir: dir
  } do
    Application.put_env(:ex_tbp_monty, :native_kernels?, true)
    native = ladder(dir, @mujoco_world)

    Application.put_env(:ex_tbp_monty, :native_kernels?, false)
    reference = ladder(dir, @mujoco_world)

    assert reference == native
  end

  defp ladder(pretrained_dir, world) do
    output =
      run_and_capture([
        @experiment,
        "--episodes",
        "1",
        "--steps",
        "8",
        "--no-record",
        "--world",
        world,
        "--pretrained-dir",
        pretrained_dir
      ])

    %{
      "experiment" => @experiment,
      "pretrained" => @pretrained,
      "world" => world,
      "steps" => step_lines(output),
      "summary" => summary_line(output)
    }
  end

  # The fetch task unpacks models under `MONTY_MODELS` (`~/tbp/results/monty/pretrained_models`
  # when the environment does not set it), not under this application's own
  # data folder. CI fetches the release there, so the test must name that root.
  defp pretrained_dir, do: Path.join(Monty.Prerequisites.root_path("MONTY_MODELS"), @pretrained)

  defp run_and_capture(args) do
    Mix.Tasks.Monty.Run.run(args)
    collect([])
  end

  defp collect(lines) do
    receive do
      {:mix_shell, level, [line]} when level in [:info, :error] ->
        collect([line | lines])
    after
      0 -> lines |> Enum.reverse() |> Enum.join("\n")
    end
  end

  defp step_lines(output) do
    output
    |> String.split("\n")
    |> Enum.filter(&(&1 =~ ~r/\bstep \d+ ·/ and String.contains?(&1, "learning_module_0: ")))
    |> Enum.map(fn line ->
      [_, step] = Regex.run(~r/\bstep (\d+) ·/, line)
      [_, goals] = Regex.run(~r/ · goals (\d+) ·/, line)
      [_, module] = Regex.run(~r/learning_module_0: (.+)$/, line)

      %{
        "step" => String.to_integer(step),
        "goals" => String.to_integer(goals),
        "module" => String.trim(module)
      }
    end)
  end

  defp summary_line(output) do
    [_, steps, votes, goals, hits] =
      Regex.run(
        ~r/(\d+) steps: .* · votes ([0-9]+\/[0-9]+) · goals (\d+) · deadline hits (\d+)/,
        output
      )

    %{
      "steps" => String.to_integer(steps),
      "votes" => votes,
      "goals" => String.to_integer(goals),
      "deadline_hits" => String.to_integer(hits)
    }
  end
end
