"""Record what Monty's recognition policies decide, state by state.

The recognition policy is what turns "the learning modules have said something"
into "this episode is over". It is pure decision logic, so it can be compared
exactly: every policy is asked the same questions of the same states, and the
port must answer the same three booleans.

    python3 scripts/record_monty_recognition_strategy.py --out test/fixtures/...json

Nothing here needs a simulator or a trained model: a stub model carries the four
things the policies read.

Sections of the output:

    policies:  one entry per policy and its configuration
    refusals:  the ValueError each bad configuration raises, verbatim
    decisions: one line per (policy, state, counter), with Monty's three
               booleans and, for the wrapped policies, the inner policy's answer
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

from monty_provenance import record  # noqa: E402

from tbp.monty.experiment.match_criteria import AnyLMsMatch, NamedLMsMatch
from tbp.monty.experiment.recognition_strategy import (
    Any,
    MaxTotalSteps,
    MaximumSteps,
    MinEvalMaxTotalSteps,
    MinimumLMs,
    MontyBaseSetStepTypeAndCheckIfDone,
    MontyForGraphMatchingSetStepTypeAndCheckIfDone,
    NaiveScan,
    ObjectRecognition,
    RecognitionContext,
    StepLimit,
    StepType,
)
from tbp.monty.experiment.recognition_strategy import (
    MatchCriterion as MatchCriterionStrategy,
)
from tbp.monty.experiment.recognition_status import (
    RecognitionConclusion,
    RecognitionStatus,
)
from tbp.monty.frameworks.experiments.mode import ExperimentMode


class StubStatus:
    """Just the field `MinimumLMs` reads."""

    def __init__(self, conclusion):
        self.conclusion = conclusion


class StubBuffer:
    """Just the field `_check_if_any_lms_updated` reads."""

    def __init__(self, processed):
        self._processed = processed

    def get_last_obs_processed(self):
        return self._processed


class StubLM:
    def __init__(self, learning_module_id, conclusion, terminal_state, processed):
        self.learning_module_id = learning_module_id
        self.recognition_status = StubStatus(conclusion)
        self.terminal_state = terminal_state
        self.buffer = StubBuffer(processed)

    def update_terminal_condition(self):
        """Monty's graph-matching strategy asks each module to settle.

        A module's own answer is the one it already holds: what a real update
        changes is symmetry evidence and the pose, neither of which a strategy
        reads.
        """


def _terminal_states(matched_lms):
    """Three module ids, `matched_lms` of which recognised the object.

    The module after the last one that matched has timed out and the rest have
    not concluded — the mix a match criterion has to tell apart. `"no_match"`
    is the other ending worth asking about: every module gave up, which the
    graph-matching strategy ends an episode on before any step minimum.
    """
    if matched_lms == "no_match":
        return {f"lm_{index}": "no_match" for index in range(3)}

    return {
        f"lm_{index}": (
            "match"
            if index < matched_lms
            else "time_out"
            if index == matched_lms
            else None
        )
        for index in range(3)
    }


class StubModel:
    """What a recognition strategy is allowed to look at."""

    def __init__(
        self, is_done, is_exploring, matching_steps, matched_lms, processed, criterion
    ):
        self.is_done = is_done
        self.is_exploring = is_exploring
        self.step_type = "exploratory_step" if is_exploring else "matching_step"
        self.matching_steps = matching_steps
        self.learning_modules = [
            StubLM(
                module_id,
                # `GraphLM.recognition_status` is
                # `RecognitionConclusion(self.terminal_state)` whenever there is
                # a terminal state, so a timed-out module has concluded too.
                RecognitionConclusion(state) if state is not None else None,
                state,
                processed,
            )
            for module_id, state in _terminal_states(matched_lms).items()
        ]
        self._match_criterion = criterion


def _states():
    """The states worth asking about: every branch and every boundary.

    A full product of these dimensions would be thousands of rows that repeat
    each other; these are chosen so that each policy's branches are crossed at
    least once, at the step and count they turn on. Every row is asked twice,
    with and without a module having processed the step: the two step-type
    strategies end an episode only on a step a module processed.
    """
    rows = [
        # (is_done, is_exploring, matching, exploring, step, mode, matched_lms)
        (False, False, 0, 0, 0, "EVAL", 0),
        (False, False, 0, 0, 1, "EVAL", 0),
        (False, False, 5, 0, 19, "EVAL", 0),
        (False, False, 5, 0, 20, "EVAL", 0),
        # The same state while training: a wrapper that holds an episode open
        # for minimum evaluation must not hold a training episode open.
        (False, False, 5, 0, 20, "TRAIN", 0),
        (False, False, 19, 0, 19, "EVAL", 0),
        (False, False, 20, 0, 20, "EVAL", 0),
        (False, False, 499, 0, 499, "EVAL", 0),
        (False, False, 500, 0, 500, "EVAL", 0),
        (False, False, 999, 0, 999, "EVAL", 0),
        (False, False, 1000, 0, 1000, "EVAL", 0),
        (False, False, 10, 0, 72, "EVAL", 0),
        (False, False, 10, 0, 73, "EVAL", 0),
        (False, False, 10, 0, 5999, "EVAL", 0),
        (False, False, 10, 0, 6000, "EVAL", 0),
        (False, False, 10, 0, 8010, "EVAL", 0),
        (False, False, 10, 0, 8011, "EVAL", 0),
        (True, False, 0, 0, 0, "EVAL", 0),
        (True, False, 1, 0, 1, "EVAL", 0),
        (False, False, 19, 0, 19, "TRAIN", 0),
        (False, False, 20, 0, 20, "TRAIN", 0),
        (False, False, 999, 0, 999, "TRAIN", 0),
        (False, False, 1000, 0, 1000, "TRAIN", 0),
        (False, True, 0, 0, 5, "EVAL", 0),
        (False, True, 0, 99, 99, "EVAL", 0),
        (False, True, 0, 100, 100, "EVAL", 0),
        (True, True, 0, 100, 100, "EVAL", 0),
        (False, True, 0, 0, 10, "TRAIN", 0),
        (False, True, 0, 50, 50, "TRAIN", 3),
        (False, False, 10, 0, 10, "EVAL", 1),
        (False, False, 10, 0, 10, "EVAL", 3),
        # Every module gave up: an ending that owes no step minimum.
        (False, False, 0, 0, 0, "EVAL", "no_match"),
        (False, False, 20, 0, 20, "TRAIN", "no_match"),
        (True, True, 0, 100, 100, "TRAIN", 3),
    ]

    for processed in (True, False):
        for is_done, is_exploring, matching, exploring, step, mode, matched in rows:
            yield {
                "model": {
                    "is_done": is_done,
                    "is_exploring": is_exploring,
                    "matching_steps": matching,
                    "matched_lms": matched,
                    "processed": processed,
                    "terminal_states": _terminal_states(matched),
                },
                "counter": {
                    "step": step,
                    "matching_steps": matching,
                    "exploring_steps": exploring,
                    "mode": mode,
                },
            }


def _policies():
    """The strategies the shipped configs use, and the ones they wrap.

    Each is recorded with the criterion its model carries: the default for
    every one of them, so that `MatchCriteria` reads it and the rest ignore it.
    """
    object_recognition = ObjectRecognition(
        max_train_steps=1000, max_eval_steps=500, max_total_steps=6000
    )
    strategies = {
        "MaxTotalSteps(20)": MaxTotalSteps(max_total_steps=20),
        "MaximumSteps(1000, 500)": MaximumSteps(
            max_train_steps=1000, max_eval_steps=500
        ),
        "StepLimit(20, 100, 1000, 500)": StepLimit(
            min_train_steps=20,
            num_exploring_steps=100,
            max_train_steps=1000,
            max_eval_steps=500,
        ),
        "MinimumLMs(1)": MinimumLMs(min_lms=1),
        "MinimumLMs(3)": MinimumLMs(min_lms=3),
        "NaiveScan(1)": NaiveScan(fixed_amount=1),
        "NaiveScan(5)": NaiveScan(fixed_amount=5),
        "NaiveScan(90)": NaiveScan(fixed_amount=90),
        "ObjectRecognition(1000, 500, 6000)": object_recognition,
        "Any([MaximumSteps, MaxTotalSteps])": Any(
            [MaximumSteps(max_train_steps=1000, max_eval_steps=500), MaxTotalSteps(6000)]
        ),
        "MinEvalMaxTotalSteps(ObjectRecognition, 20, 6000)": MinEvalMaxTotalSteps(
            object_recognition, min_eval_steps=20, max_total_steps=6000
        ),
        "MinEvalMaxTotalSteps(MaxTotalSteps(20), 20, 6000)": MinEvalMaxTotalSteps(
            MaxTotalSteps(max_total_steps=20), min_eval_steps=20, max_total_steps=6000
        ),
        "Any([MinEvalMaxTotalSteps, StepLimit])": Any(
            [
                MinEvalMaxTotalSteps(
                    object_recognition, min_eval_steps=20, max_total_steps=6000
                ),
                StepLimit(),
            ]
        ),
    }

    # The two strategies that carry the step-type and terminal-condition rules,
    # with the numbers the shipped termination groups configure (min train, min
    # eval, steps exploring). Two eval minimums, because an evaluation ends only
    # once the matching count has passed that minimum.
    criteria = AnyLMsMatch(count=1)
    strategies["MontyForGraphMatchingSetStepTypeAndCheckIfDone(20, 20, 100)"] = (
        MontyForGraphMatchingSetStepTypeAndCheckIfDone(
            match_criterion=criteria,
            min_train_steps=20,
            min_eval_steps=20,
            num_exploratory_steps=100,
        )
    )
    strategies["MontyForGraphMatchingSetStepTypeAndCheckIfDone(20, 500, 100)"] = (
        MontyForGraphMatchingSetStepTypeAndCheckIfDone(
            match_criterion=criteria,
            min_train_steps=20,
            min_eval_steps=500,
            num_exploratory_steps=100,
        )
    )
    strategies["MontyBaseSetStepTypeAndCheckIfDone(20, 20, 100)"] = (
        MontyBaseSetStepTypeAndCheckIfDone(
            min_train_steps=20, min_eval_steps=20, num_exploratory_steps=100
        )
    )

    default_criterion = AnyLMsMatch(count=1)
    named_criterion = NamedLMsMatch(ids=["lm_2"])

    entries = {
        name: (strategy, default_criterion, "AnyLMsMatch(1)")
        for name, strategy in strategies.items()
    }
    # `MatchCriterion` carries the criterion itself (it used to read the
    # model's), so the two rows differ in the strategy, not only in the model.
    entries["MatchCriterion"] = (
        MatchCriterionStrategy(default_criterion),
        default_criterion,
        "AnyLMsMatch(1)",
    )
    entries["MatchCriterion(NamedLMsMatch[lm_2])"] = (
        MatchCriterionStrategy(named_criterion),
        named_criterion,
        "NamedLMsMatch([lm_2])",
    )

    return entries


REFUSALS = [
    ("MaxTotalSteps", lambda: MaxTotalSteps(max_total_steps=0)),
    ("MaximumSteps", lambda: MaximumSteps(max_train_steps=0, max_eval_steps=500)),
    ("MaximumSteps.eval", lambda: MaximumSteps(max_train_steps=1000, max_eval_steps=0)),
    ("MinimumLMs", lambda: MinimumLMs(min_lms=0)),
    ("NaiveScan", lambda: NaiveScan(fixed_amount=0)),
    ("Any", lambda: Any([])),
    (
        "ObjectRecognition.total",
        lambda: ObjectRecognition(
            max_train_steps=1000, max_eval_steps=500, max_total_steps=0
        ),
    ),
    (
        "StepLimit.min",
        lambda: StepLimit(min_train_steps=-1, max_train_steps=1000, max_eval_steps=500),
    ),
    (
        "StepLimit.exploring",
        lambda: StepLimit(num_exploring_steps=-1, max_train_steps=1000, max_eval_steps=500),
    ),
    (
        "MinEvalMaxTotalSteps.min",
        lambda: MinEvalMaxTotalSteps(MaxTotalSteps(max_total_steps=20), min_eval_steps=-1),
    ),
    (
        "MinEvalMaxTotalSteps.total",
        lambda: MinEvalMaxTotalSteps(MaxTotalSteps(max_total_steps=20), max_total_steps=0),
    ),
    (
        "MinEvalMaxTotalSteps.order",
        lambda: MinEvalMaxTotalSteps(
            MaxTotalSteps(max_total_steps=20), min_eval_steps=500, max_total_steps=20
        ),
    ),
]


def _result(result):
    return {
        "is_done": bool(result.is_done),
        "time_out_lms": bool(result.time_out_lms),
        "start_exploring": bool(result.start_exploring),
        "global_time_out": bool(result.global_time_out),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    arguments = parser.parse_args()

    policies = _policies()

    decisions = []
    for name, (strategy, criterion, criterion_name) in policies.items():
        for state in _states():
            model_state = state["model"]
            model = StubModel(
                is_done=model_state["is_done"],
                is_exploring=model_state["is_exploring"],
                matching_steps=model_state["matching_steps"],
                matched_lms=model_state["matched_lms"],
                processed=model_state["processed"],
                criterion=criterion,
            )
            counter_state = state["counter"]
            ctx = RecognitionContext(
                step=counter_state["step"],
                matching_steps=counter_state["matching_steps"],
                exploring_steps=counter_state["exploring_steps"],
                mode=ExperimentMode[counter_state["mode"]],
            )
            step_type = (
                StepType.EXPLORING
                if model_state["is_exploring"]
                else StepType.MATCHING
            )
            decisions.append(
                {
                    "policy": name,
                    "model": {**model_state, "criterion": criterion_name},
                    "counter": counter_state,
                    "result": _result(
                        strategy(ctx, model.learning_modules, step_type)
                    ),
                }
            )

    refusals = {}
    for name, build in REFUSALS:
        try:
            build()
        except ValueError as error:
            refusals[name] = {"raises": "ValueError", "message": str(error)}

    output = {
        "monty": "tbp.monty.experiment.recognition_strategy",
        "policies": sorted(policies),
        "recognition_status": {
            "conclusions": [member.value for member in RecognitionConclusion],
            "default": {"conclusion": RecognitionStatus().conclusion},
        },
        "refusals": refusals,
        "decisions": decisions,
    }

    path = Path(arguments.out)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(output, indent=1) + "\n")
    print(f"{len(decisions)} decisions over {len(policies)} policies -> {path}")
    record(__file__, path)


if __name__ == "__main__":
    main()
