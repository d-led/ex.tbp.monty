defmodule Monty.Test.RaisingHypothesesUpdater do
  @moduledoc """
  An updater whose per-object evidence update raises.

  The stand-in for Monty's `patch.object(graph_lm, "_update_evidence", ...)`:
  what one object's update looks like when it fails inside the round a learning
  module updates its objects in.

  The state is the updater it stands in for, with the module that owns it, so
  everything but `update_evidence/5` is that updater's own answer.
  """

  alias Monty.Frameworks.Models.EvidenceMatching.HypothesesUpdater

  @behaviour HypothesesUpdater

  @impl true
  def reset({module, state}), do: {module, module.reset(state)}

  @impl true
  def begin_step({module, state}), do: {module, module.begin_step(state)}

  @impl true
  def end_step({module, state}), do: {module, module.end_step(state)}

  @impl true
  def narrow({module, state}, graph_id), do: {module, module.narrow(state, graph_id)}

  @impl true
  def displace_hypotheses({module, state}, hypotheses, displacement),
    do: module.displace_hypotheses(state, hypotheses, displacement)

  # It never answers: the failure is the answer, which is what the round it
  # runs in reports. The spec says so, so the types job reads the raise as the
  # double's contract rather than a function that forgot to return.
  @impl true
  @spec update_evidence(term(), term(), term(), term(), term()) :: no_return()
  def update_evidence(_updater, _hypotheses, _features, _graph_id, _threshold),
    do: raise(RuntimeError, "thread error")

  @impl true
  def merge_step({module, base}, {module, left}, {module, right}),
    do: {module, module.merge_step(base, left, right)}
end
