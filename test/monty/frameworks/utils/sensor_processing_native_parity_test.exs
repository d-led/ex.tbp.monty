defmodule Monty.Frameworks.Utils.SensorProcessingNativeParityTest do
  @moduledoc """
  The native curvature fit answers what the reference answers.

  One patch's principal curvatures are asked for twice — once with the kernels on
  and once with them off — and the two answers have to be the same numbers. The
  fit is six coefficients solved from a patch of points, so a difference in the
  last bit is a difference in what was computed, not noise: the same patch in
  units of its largest offset, the same weighted moments summed over the same
  points in the same order, the same Jacobi sweeps for the rank test, the same
  elimination with the same tolerance, the same Cholesky reduction of the two
  fundamental forms.

  The patches are deliberately awkward: a curved surface, a patch that is partly
  off the object, an unweighted fit, an umbilical surface whose two curvatures are
  equal, one where the middle pixel is off it entirely, one with too few pixels on
  the object for a fit of six unknowns, and a sample of noisy surfaces.

  `async: false`, because the switch is application configuration and a
  concurrently running test would read it while this one holds it.
  """

  use ExUnit.Case, async: false

  alias ExTbpMonty.Core.MatcherNif
  alias Monty.Frameworks.Utils.SensorProcessing

  @width 16
  @centre div(@width * @width, 2) + div(@width, 2)
  @normal [0.0, 0.0, 1.0]

  setup do
    on_exit(fn -> Application.delete_env(:ex_tbp_monty, :native_kernels?) end)
    :ok
  end

  test "the kernel is loaded on this machine" do
    assert MatcherNif.loaded?()
  end

  test "a curved patch has the same curvatures either way" do
    patch = paraboloid(@width, {0.4, 1.3}, fn _row, _column -> true end)

    native = SensorProcessing.principal_curvatures(patch, @centre, @normal)

    assert native ==
             with_reference(fn ->
               SensorProcessing.principal_curvatures(patch, @centre, @normal)
             end)

    # The surface curves differently along x and y, so the two curvatures it is
    # fitted from are different numbers rather than one repeated.
    assert %{pc1_curvature: pc1, pc2_curvature: pc2} = native
    refute pc1 == pc2
  end

  test "a patch hanging off the object has the same curvatures either way" do
    # Only the lower half of the patch is on the object, so the weights are
    # normalised over pixels the fit does not use — which is what the reference
    # does and the kernel has to do too.
    patch = paraboloid(@width, {0.7, 0.7}, fn row, _column -> row >= div(@width, 2) end)
    normal = [0.1, 0.2, 0.97]

    assert SensorProcessing.principal_curvatures(patch, @centre, normal) ==
             with_reference(fn ->
               SensorProcessing.principal_curvatures(patch, @centre, normal)
             end)
  end

  test "an unweighted fit answers the same either way" do
    patch = paraboloid(@width, {0.5, 0.2}, fn _row, _column -> true end)
    options = [weighted: false]

    assert SensorProcessing.principal_curvatures(patch, @centre, @normal, options) ==
             with_reference(fn ->
               SensorProcessing.principal_curvatures(patch, @centre, @normal, options)
             end)
  end

  test "an umbilical patch has the same curvatures and the same frame either way" do
    # A bowl that bends the same way in every direction: the two curvatures are
    # one number answered twice, so the direction the reduction leaves is the
    # arithmetic's own and has to be the reference's own too.
    patch = paraboloid(@width, {0.6, 0.6}, fn _row, _column -> true end)

    native = SensorProcessing.principal_curvatures(patch, @centre, @normal)

    assert native ==
             with_reference(fn ->
               SensorProcessing.principal_curvatures(patch, @centre, @normal)
             end)

    assert %{pc1_curvature: pc1, pc2_curvature: pc2} = native
    assert_in_delta pc1, pc2, 1.0e-12
  end

  test "noisy surfaces have the same curvatures either way" do
    :rand.seed(:exsss, {101, 102, 103})

    for _ <- 1..20 do
      patch = noisy_paraboloid(@width, :rand.uniform() * 2.0, :rand.uniform() * 2.0)

      assert SensorProcessing.principal_curvatures(patch, @centre, @normal) ==
               with_reference(fn ->
                 SensorProcessing.principal_curvatures(patch, @centre, @normal)
               end)
    end
  end

  test "a middle pixel off the object has no curvatures either way" do
    patch = paraboloid(@width, {0.4, 0.4}, fn row, column -> row < 4 and column < 4 end)

    answer = SensorProcessing.principal_curvatures(patch, @centre, @normal)

    assert answer == nil

    assert answer ==
             with_reference(fn ->
               SensorProcessing.principal_curvatures(patch, @centre, @normal)
             end)
  end

  test "too few pixels on the object is no fit, either way" do
    # Three points cannot pin six unknowns, and a system with no solution is no
    # curvatures rather than a row of NaNs.
    patch = paraboloid(@width, {0.4, 0.4}, fn row, column -> row == 8 and column < 3 end)

    answer = SensorProcessing.principal_curvatures(patch, @centre, @normal)

    assert answer == nil

    assert answer ==
             with_reference(fn ->
               SensorProcessing.principal_curvatures(patch, @centre, @normal)
             end)
  end

  defp with_reference(fun) do
    Application.put_env(:ex_tbp_monty, :native_kernels?, false)
    answer = fun.()
    Application.delete_env(:ex_tbp_monty, :native_kernels?)
    answer
  end

  # A patch of a paraboloid, `[x, y, z, mask]` a pixel, with the background where
  # `on_object?` says it is not. Two curvatures, because a surface that curves
  # the same way in both directions has one curvature answered twice.
  defp paraboloid(width, {curvature_x, curvature_y}, on_object?) do
    centre = div(width, 2)

    for row <- 0..(width - 1), column <- 0..(width - 1) do
      x = (column - centre) * 0.002
      y = (row - centre) * 0.002
      mask = if on_object?.(row, column), do: 1.0, else: 0.0

      [x, y, 0.5 - curvature_x * x * x - curvature_y * y * y, mask]
    end
  end

  # The same bowl with a little depth noise on every pixel — the patch a real
  # sensor hands over — and a pixel now and then off the object beside the middle.
  defp noisy_paraboloid(width, curvature_x, curvature_y) do
    centre = div(width, 2)

    for row <- 0..(width - 1), column <- 0..(width - 1) do
      x = (column - centre) * 0.002
      y = (row - centre) * 0.002
      noise = (:rand.uniform() - 0.5) * 1.0e-5
      mask = if :rand.uniform() < 0.05 and {row, column} != {centre, centre}, do: 0.0, else: 1.0

      [x, y, 0.5 - curvature_x * x * x - curvature_y * y * y + noise, mask]
    end
  end
end
