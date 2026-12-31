# Voting

Grounded in the ontology (`Term` "Voting" → `docs/overview/glossary.md`; the
`PythonClass` → Elixir mapping for `GraphLM`, `EvidenceGraphLM`,
`MontyForGraphMatching`, `MontyForEvidenceGraphMatching`, and `FeatureGraphLM`'s
`partial` reason) and the code in `runtime/step.ex`, `runtime/step/state.ex`,
`runtime/learning_module_server.ex` and the models' vote modules.

```mermaid
flowchart TB
  subgraph CFG["1 · config — is there a vote round at all?"]
    c1["monty_config.lm_to_lm_vote_matrix<br/>which LMs each LM hears"]
    c2["Monty.Studio.Setup.vote_wiring/1<br/>→ model_spec.lm_to_lm_vote"]
    c3["Monty.Runtime.Step.State<br/>lm_to_lm_vote: the matrix, or nil"]
    c1 -->|"the matrix becomes the model spec's routing table"| c2
    c2 -->|"the spec builds the step's state"| c3
  end

  subgraph ROUND["2 · Monty.Runtime.Step — one matching step, default schedule :wait_for_all"]
    r1["step_learning_modules/3<br/>LearningModuleServer.hand_off/5 + await/3"]
    r2["vote_and_pass_goals/3 → collect_messages/2<br/>LearningModuleServer.messages/2"]
    r3["vote_round/2<br/>Step.State.combine_votes/2"]
    r4["deliver_votes/2<br/>Barrier.run/2 → LearningModuleServer.receive_votes/2"]
    r5["LearningModuleServer.update_stats_after_vote/1"]
    r1 -->|"every LM has finished the step, so its vote exists"| r2
    r2 -->|"one vote per LM: LM id → vote"| r3
    r3 -->|"per receiver: what it heard"| r4
    r4 -->|"after every receiver has answered"| r5
  end

  subgraph FAM["3 · the vote's two shapes — the data picks the calculation"]
    g1["GraphLM.send_out_vote/1<br/>MapSet of object ids ruled out"]
    g2["MontyForGraphMatching.combine_votes/2<br/>union of each receiver's sources"]
    g3["GraphLM.receive_votes/2<br/>delete the ruled-out ids from possible_matches"]
    e1["EvidenceGraphLM.send_out_vote/1<br/>possible_states + sensed_pose_rel_body"]
    e2["MontyForEvidenceGraphMatching.combine_votes/2<br/>move each vote Message into the receiver's frame"]
    e3["EvidenceGraphLM.receive_votes/2<br/>weigh the voted hypotheses into evidence"]
    g1 -->|"a set: the graph calculation"| g2
    g2 -->|"what this receiver hears"| g3
    e1 -->|"a map: the evidence calculation"| e2
    e2 -->|"what this receiver hears"| e3
  end

  subgraph OUT["4 · outside the round"]
    o1["episode time-out: Step.ask_for_bets/2<br/>LearningModuleServer.query/2 → module.send_out_vote/1<br/>and the last report's vote is the bet of a module that never reported"]
  end

  c3 -->|"the step reads the matrix"| r2
  r2 -->|"each LM's send/2 calls its send_out_vote/1"| g1
  r2 -->|"the other family's send/2"| e1
  r3 -->|"a set is coming: graph combiner"| g2
  r3 -->|"a map is coming: evidence combiner"| e2
  r4 -->|"calls the LM's receive_votes/2"| g3
  r4 -->|"calls the LM's receive_votes/2"| e3
  r5 -->|"when the episode ends first, the bet is asked of each undecided LM"| o1
```

## Modules in the picture

| role                       | module                                                                                                                                                     | file                                                                                                                         |
| -------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| the round                  | `Monty.Runtime.Step` (`vote_and_pass_goals/3`, `vote_round/2`, `deliver_votes/2`)                                                                          | `packages/ex_tbp_monty_core/lib/monty/runtime/step.ex`                                                                       |
| routing table + dispatcher | `Monty.Runtime.Step.State` (`combine_votes/2`, `graph_votes?/1`)                                                                                           | `…/runtime/step/state.ex`                                                                                                    |
| per-LM process             | `Monty.Runtime.LearningModuleServer` (`messages/2`, `send_out_vote/1`, `receive_votes/2`, `update_stats_after_vote/1`, `deliver_votes/3`)                  | `…/runtime/learning_module_server.ex`                                                                                        |
| the barrier                | `Monty.Runtime.Barrier.run/2`                                                                                                                              | `…/runtime/barrier.ex`                                                                                                       |
| graph family               | `Monty.Frameworks.Models.GraphMatching.GraphLM` + `MontyForGraphMatching`                                                                                  | `…/models/graph_matching/graph_lm.ex`, `…/monty_for_graph_matching.ex`                                                       |
| evidence family            | `Monty.Frameworks.Models.EvidenceMatching.LearningModule.EvidenceGraphLM` + `Monty.Frameworks.Models.EvidenceMatching.Model.MontyForEvidenceGraphMatching` | `…/evidence_matching/learning_module/evidence_graph_lm.ex`, `…/evidence_matching/model/monty_for_evidence_graph_matching.ex` |
| same callbacks, other LMs  | `…DisplacementMatching.DisplacementGraphLM`, `…FeatureLocationMatching.FeatureGraphLM` (**partial**), `…NoResetEvidenceMatching.NoResetEvidenceGraphLM`    | each its own file                                                                                                            |
| config → spec              | `Monty.Studio.Setup` (`vote_wiring/1`)                                                                                                                     | `lib/monty/studio/setup.ex`                                                                                                  |

## What the code says that the diagram compresses

- **No matrix, no voting.** `vote_and_pass_goals/3` has a clause for
  `lm_to_lm_vote: nil` that skips `vote_round` entirely — the tutorial
  `first_experiment` (`lm_to_lm_vote_matrix: null`) therefore never votes;
  voting appears with configs that wire LMs to each other
  (`lm_to_lm_vote_matrix` in `monty/connectivity/*`).
- **The calculation is chosen by the data, not the model class.**
  `Step.State.combine_votes/2` branches on the vote's shape (`MapSet` → graph,
  map → evidence), and an empty round (everyone silent) is read as evidence;
  its moduledoc says this is why one runtime step drives both families.
- **Two votes, two semantics.** Graph modules send _negative_ votes (what they
  know is impossible); evidence modules send _positive_ hypotheses as `Message`s
  with a sensed pose, and the combiner does the frame arithmetic
  (rotate/translate into the receiver's sensor frame) before delivery.
- **After delivery every LM is asked to settle**, not only those that heard
  something (`update_stats_after_vote/1`) — a module that heard nothing is the
  one that can conclude `:no_match`.
- **No separate vote deadline is in force.** `vote_timeout` is declared in
  `Step.State` (default `:infinity`) but nothing reads it; delivery waits on
  `call_timeout`, also `:infinity` in a run. A bounded vote round is a draft
  only (`docs/rfc-actor-split.md`).
- `FeatureGraphLM` is marked **partial** in the ontology for exactly this
  neighbourhood: its location/rotation votes are not ported.

## One step behind — the round that is not step-wise

The default schedule is `:wait_for_all`: a step hands its modules the work and
waits for all of them, so the vote round begins only once every module has
finished the step it votes on. `:one_step_behind`
(`docs/monty-differences.md` §2.30) runs the round for epoch _n − 1_ while the
modules work on epoch _n_: it hands the step over without waiting, reads the
vote, goals and region the modules reported when they finished epoch _n − 1_,
and hands the combined votes over instead of delivering them — a module applies
them at its own next boundary. The sensors are not lagged in either mode.

```mermaid
flowchart TB
  subgraph SCH["0 · which schedule a run takes"]
    s1["Monty.Runtime.Step.State.scheduling<br/>:wait_for_all — default, the diagram above<br/>:one_step_behind — this diagram"]
    s2["Monty.Studio.Jobs.scheduling/1<br/>the box beside the episode count, or MONTY_STUDIO_SCHEDULING<br/>recorded on the run as inputs.scheduling"]
    s3["Monty.Runtime.Model.init/1<br/>report_votes: true on every LearningModuleServer"]
    s2 -->|"chosen for a run"| s1
    s1 -->|"only in :one_step_behind"| s3
  end

  subgraph STEP["step n — the call that hands work over and returns later"]
    a1["Monty.Runtime.Step.handle_call {:step, …}<br/>sensors asked as usual — never lagged"]
    a2["step_learning_modules/3<br/>LearningModuleServer.hand_off/5 for epoch n, no await/3"]
    a3["park_step/3<br/>the call is parked until epoch n-1 is reported"]
    a1 -->|"percepts in hand"| a2
    a2 -->|"not waiting for the modules"| a3
  end

  subgraph LM["each learning module — its own pace"]
    m1["LearningModuleServer finishes epoch e<br/>notify_coordinator: cast {:voted, id, e, report}<br/>report = vote, goals, region, output"]
    m2["handle_cast {:deliver_votes, e, votes}<br/>buffered in pending_votes"]
    m3["finishes epoch e+1: apply_votes/2<br/>module.receive_votes/2, then update_stats_after_vote/1"]
    m2 -->|"the boundary for epoch e arrives"| m3
  end

  subgraph PARKED["the parked step's round — for epoch n-1, from the reports"]
    r1["handle_cast {:voted, …} → finish_parked_step/1<br/>when reported?/2: every LM reported epoch n-1"]
    r2["resume_step/3 → finish_step/2<br/>round_and_goals/2, the :one_step_behind clause"]
    r3["deliver_lagged_votes/3<br/>votes = report.vote of each LM<br/>Step.State.combine_votes/2 — the same two combiners"]
    r4["LearningModuleServer.deliver_votes/3 (cast)<br/>not receive_votes/2: nothing is asked of a module<br/>already working on epoch n"]
    r1 -->|"every report for epoch n-1 is in hand"| r2
    r2 -->|"votes already travelled in the reports"| r3
    r3 -->|"handed over, not delivered"| r4
  end

  s1 -->|"this is the path"| a1
  a3 -->|"waits for"| r1
  m1 -->|"the last report wakes it"| r1
  r4 -->|"cast to each receiver"| m2
  m3 -->|"the module's next report is for epoch e+1"| m1
```

What this buys, and what it costs: on `tutorial/dist_agent_5lm_2obj_eval` the
round is most of a step, and running one behind cut model time and wall clock
by roughly an order of magnitude — while producing a _different_ episode (a
step-behind module's goals are an epoch older than its percepts), which is why
`:wait_for_all` stays the default and the numbers live with their conditions
in `docs/monty-differences.md` §2.30.

## Where Monty documents it

- Glossary term `Voting` — `docs/overview/glossary.md`.
- `docs/how-monty-works/learning-module/learning-module-outputs.md`,
  `…/evidence-based-learning-module.md` (§ Voting With Evidence),
  `…/connecting-lms-into-a-heterarchy.md`;
  `docs/future-work/voting-improvements/vote-on-state.md` for what is still
  open upstream.
