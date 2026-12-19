defmodule Monty.Frameworks.Utils.EdgeDetectionMontyTest do
  @moduledoc """
  The port's edge detector answers Monty's own recorded edge features.

  `scripts/record_monty_edge_detection.py` runs Monty's `EdgeDetector` over six
  16×16 patches — uniform, off-centre, texture and geometric edges, a vertical
  edge and a strict strength threshold — and records the RGBA and depth arrays
  with Monty's `EdgeFeatures`. The port is fed the same arrays and must answer
  the same angle, strength, coherence and two verdicts.

  The float tolerance is `1.0e-5`: Monty runs its grayscale, Sobel and Gaussian
  steps in float32 through OpenCV, while the port's arithmetic is in f64, so the
  last digits of the aggregate differ. The two verdicts and the no-edge answers
  are compared exactly.

  `async: true`: the fixture is read-only and unlike the native-depth tests no
  application switch is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Frameworks.Utils.EdgeDetection.EdgeDetector

  @fixture Path.expand("../../../fixtures/monty_edge_detection.json", __DIR__)
  @tolerance 1.0e-5

  test "the recorded patches answer the edge features Monty answered" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"name" => name, "detector" => options, "rgba" => rgba, "depth" => depth} = c <-
          cases do
      features = EdgeDetector.detect(detector(options), %{"rgba" => rgba, "depth" => depth})
      expected = c["expected"]

      assert features.has_edge == expected["has_edge"], "#{name}: has_edge"
      assert features.is_geometric_edge == expected["is_geometric_edge"], "#{name}: geometric"
      assert_close(features.strength, expected["strength"], "#{name}: strength")
      assert_close(features.coherence, expected["coherence"], "#{name}: coherence")
      assert_angle(features.angle, expected["angle"], "#{name}: angle")
    end
  end

  defp detector(options) do
    options
    |> Enum.map(fn {key, value} -> {String.to_existing_atom(key), value} end)
    |> then(&EdgeDetector.new/1)
  end

  defp assert_angle(nil, nil, _path), do: :ok

  defp assert_angle(actual, expected, path) when is_number(actual) and is_number(expected) do
    assert_in_delta actual, expected, @tolerance, path
  end

  defp assert_angle(actual, expected, path) do
    assert actual == expected, "#{path}: #{inspect(actual)} is not Monty's #{inspect(expected)}"
  end

  defp assert_close(actual, expected, path) do
    assert_in_delta actual, expected, @tolerance, "#{path}: #{actual} vs #{expected}"
  end
end
