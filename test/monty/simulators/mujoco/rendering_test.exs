defmodule Monty.Simulators.Mujoco.RenderingTest do
  @moduledoc """
  The scene's rendering settings, read from the compiled MuJoCo model.

  Monty disables shadow maps and multisample antialiasing on the offscreen
  buffer (`MuJoCoSimulator._configure_rendering`): the YCB textures already
  carry their shadows, and software rendering pays for both. The settings live
  on the compiled model, so they are applied after every compile — a model
  recompiled by `add_object` must keep them.
  """

  use ExUnit.Case, async: false

  @world_path :ex_tbp_monty |> :code.priv_dir() |> Path.join("monty_py") |> to_string()

  test "shadow maps and MSAA are off, before and after a recompile" do
    code = """
    import json
    import sys

    search_path = json.loads(search_path)

    if search_path not in sys.path:
        sys.path.insert(0, search_path)

    from world import MuJoCoSimulator

    simulator = MuJoCoSimulator(agents=[])
    initial = (
        int(simulator.model.vis.quality.shadowsize),
        int(simulator.model.vis.quality.offsamples),
    )
    simulator.add_object("box")
    recompiled = (
        int(simulator.model.vis.quality.shadowsize),
        int(simulator.model.vis.quality.offsamples),
    )
    json.dumps({"initial": initial, "recompiled": recompiled})
    """

    {result, _globals} = Pythonx.eval(code, %{"search_path" => Jason.encode!(@world_path)})

    assert result |> Pythonx.decode() |> Jason.decode!() == %{
             "initial" => [0, 0],
             "recompiled" => [0, 0]
           }
  end
end
