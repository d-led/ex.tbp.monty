# Splits one `depth_to_3d/7` call into what it costs with nothing to answer and
# what the answer itself costs, so a bytes-out unprojection can be judged before
# it is written.
#
# The same 64x64 image is unprojected twice. With an all-zero mask every pixel is
# off the surface, so the kernel decodes the same two images and walks the same
# pixels but pushes nothing: that call is the floor. With every pixel on the
# surface the kernel answers 4096 rows of four f64. The difference is the price
# of building the answer as Elixir terms.
#
# The third number is what it costs in Elixir to read the same answer back out of
# one flat binary, which is what a bytes-out kernel would return instead.
#
# Run: mix run scripts/probe_unprojection_split.exs [size] [runs]
size = System.argv() |> Enum.at(0, "64") |> String.to_integer()
runs = System.argv() |> Enum.at(1, "40") |> String.to_integer()

unless ExTbpMonty.Core.MatcherNif.loaded?() do
  raise "the kernels are not loaded — this probe prices the native path"
end

row = List.duplicate(1.0, size)
depth = List.duplicate(row, size)
off_surface = List.duplicate(List.duplicate(0.0, size), size)
on_surface = List.duplicate(List.duplicate(1.0, size), size)

rule = {0, 0.0, false}

# Warm up: the first call of a fresh path pays for the module's code.
_ = ExTbpMonty.Core.MatcherNif.depth_to_3d(depth, off_surface, 1.0, 1.0, nil, false, rule)
_ = ExTbpMonty.Core.MatcherNif.depth_to_3d(depth, on_surface, 1.0, 1.0, nil, false, rule)

time = fn fun ->
  {micros, _} = :timer.tc(fn -> for _ <- 1..runs, do: fun.() end)
  micros / runs
end

floor_us =
  time.(fn ->
    ExTbpMonty.Core.MatcherNif.depth_to_3d(depth, off_surface, 1.0, 1.0, nil, false, rule)
  end)

full_us =
  time.(fn ->
    ExTbpMonty.Core.MatcherNif.depth_to_3d(depth, on_surface, 1.0, 1.0, nil, false, rule)
  end)

# The answer a bytes-out kernel would return: four f64 a point, no lists.
answer = :binary.copy(<<1.0::float-64-little>>, size * size * 4)

decode_us =
  time.(fn ->
    for <<point::binary-size(32) <- answer>>,
        do: for(<<value::float-64-little <- point>>, do: value)
  end)

points = size * size

IO.puts("""
#{size}x#{size} = #{points} pixels, #{runs} runs each, µs a call
  floor (same inputs, nothing to answer)   #{Float.round(floor_us, 1)}
  full  (every pixel answered)             #{Float.round(full_us, 1)}
  the answer itself                        #{Float.round(full_us - floor_us, 1)}\
""")

IO.puts("  reading it back out of one binary        #{Float.round(decode_us, 1)}")

IO.puts("""
  words of the answer, as Elixir terms      #{4 * points + points} + cons cells
  a step unprojects twice                  #{Float.round(2 * (full_us - floor_us) / 1000, 2)} ms \
of output it would not have to build
""")
