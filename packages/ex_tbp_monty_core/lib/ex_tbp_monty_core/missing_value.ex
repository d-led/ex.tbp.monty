defmodule ExTbpMonty.Core.MissingValue do
  @moduledoc """
  The bytes of a missing value in a numeric kernel's column: the IEEE quiet NaN.

  Erlang has no NaN — the pattern is not a float the syntax can build — so this
  is the one way to write the value both sides agree means "no answer": a node
  with no feature, a comparison that produced nothing, evidence there is none of.

  It lives apart from `ExTbpMonty.Core.MatcherNif`, which also reads it, because
  a module attribute needs these bytes while compiling, before any native
  library is loaded.
  """

  @spec bytes() :: binary()
  def bytes, do: <<0x7FF8_0000_0000_0000::little-64>>
end
