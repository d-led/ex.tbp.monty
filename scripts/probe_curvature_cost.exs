# What one curvature fit of a patch costs, with the native kernel and without.
#
#   MIX_ENV=test mix run --no-start scripts/probe_curvature_cost.exs
#
# `SensorProcessing.principal_curvatures/4` is the sensor module's own call: a
# 64×64 patch of a bowl, its middle as the centre, and the surface normal there.
# The two answers are the same numbers; the cost is what the kernel exists for.
# Both are reported from one run — wall clock on this box is not evidence while
# other work runs, the reductions are.

alias Monty.Frameworks.Utils.SensorProcessing

width = 64
runs = 200
centre = div(width * width, 2) + div(width, 2)

patch =
  for row <- 0..(width - 1), column <- 0..(width - 1) do
    x = (column - div(width, 2)) * 0.002
    y = (row - div(width, 2)) * 0.002

    [x, y, 0.5 - 0.4 * x * x - 1.3 * y * y, 1.0]
  end

normal = [0.0, 0.0, 1.0]

measure = fn label ->
  answer = SensorProcessing.principal_curvatures(patch, centre, normal)
  {before, _} = :erlang.statistics(:reductions)

  {microseconds, _} =
    :timer.tc(fn ->
      for _ <- 1..runs, do: SensorProcessing.principal_curvatures(patch, centre, normal)
    end)

  {after_, _} = :erlang.statistics(:reductions)

  IO.puts(
    "#{label}: #{Float.round(microseconds / runs, 1)} µs, " <>
      "#{div(after_ - before, runs)} reductions, " <>
      "pc1 #{answer.pc1_curvature}, pc2 #{answer.pc2_curvature}"
  )
end

measure.("kernels on ")

Application.put_env(:ex_tbp_monty, :native_kernels?, false)
measure.("kernels off")
