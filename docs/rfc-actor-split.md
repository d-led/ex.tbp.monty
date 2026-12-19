# Draft: an actor split for Monty experiments

Status: a discussion draft, not an upstream RFC. It describes what a BEAM port
of Monty has run and what Monty's maintainers might take from it.

## Problem

Monty's experiment loop is a synchronous object graph. `MontyBase.step` calls
each module in a fixed order, the modules mutate their own state through that
call, and a vote round is a loop over the voting modules. That shape is simple
and easy to read, and it has served Monty well. It also makes three things hard:

- **Seeing a step while it runs.** A dashboard can only show what the loop has
  already returned; a slow module is invisible until it finishes.
- **Stopping a module that cannot answer.** A vote is a call, so a deadline has
  no natural place until the call returns.
- **Changing the loop's topology.** Trying two sensors concurrently, or a module
  that lives on another machine, changes the loop rather than one module.

The port separates the arithmetic from the scheduling and keeps Monty's
arithmetic unchanged. That separation is small enough to describe as a proposal.

## Proposal

1. **The arithmetic stays a pure function.** Each mapped class has a plain-data
   counterpart in the port: inputs and state in, next state and outputs out.
   Behaviour, names, units, tolerances and the order of operations follow
   Monty's source, so a reader can put the two side by side.
2. **Processes are an outer shell.** A model runs its sensor modules, learning
   modules and coordinator as processes. The coordinator routes
   `Monty.Context` to each module, waits for the answers a step needs, and
   publishes the result. A GenServer callback that computes an algorithm is a
   bug; the process owns state and message ordering, not mathematics.
3. **A vote round has a deadline.** The expected voters are known before the
   round starts. The coordinator waits for all of them or for the deadline,
   records which answers arrived and reports a short round as short
   (`votes_used`, `deadline_hit?`). A deadline decides whether a step is alive;
   it never silently decides what the step concluded. A module that cannot
   answer is reported, not replaced by a guess.
4. **One random stream per episode.** Monty threads one mutable `RandomState`
   through its modules. The port makes that stream a process, reached as
   `ctx.rng`, and reseeds it from the episode seed. The order of draws is the
   module-stepping order; a concurrent round that would let the scheduler choose
   who draws first is refused.
5. **A studio reads the same model.** The port's UI is not a separate runner:
   it reads the model's state and the step report, so the graphs and frames a
   person sees while a run is live are the values the modules actually hold.

## The vote-deadline experiment

The experiment is a comparison, not a new recognition rule: run the same
experiment with the synchronous vote loop and with a bounded vote round, and
record the conclusion, the step count, the wall time per step and the share of
rounds that hit the deadline. The deadline must be long enough that a normal
vote is unchanged; a configuration that loses votes at the deadline is a
reported result, not a reason to lower the bar. The port's speed page and
validation page record what has been measured on the BEAM side.

## What the port is for

The port is a test bed for the loop around Monty's mathematics: process
isolation, deadlines, parallel episodes, live inspection and a single browser
page over a run. It is not a replacement for Monty's Habitat and MuJoCo
experiments, and it does not change Monty's config files or its class names.
When a number disagrees with Monty, the port's default is to check the
arithmetic first; a deliberate difference is written down with its reason.

## Questions for Monty's maintainers

- Would a pure-function boundary around modules make Monty's own tests easier to
  read, or would it move too much code away from the existing classes?
- Is a bounded vote round useful for long runs on a cluster, or should votes stay
  a synchronous loop and deadlines remain a runner concern?
- What would make a dashboard of live module state useful to a Monty developer,
  rather than another view of the same logger output?
