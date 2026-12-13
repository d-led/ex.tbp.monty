defmodule Monty.Studio.RunLog do
  @moduledoc """
  What a run reports, in the shape a log, a page and the database all agree on.

  A timestep's report from the coordinator is rich and Elixir-shaped; a log line
  is text and the database wants JSON-safe maps. Both are derived here, so a
  headless `mix monty.run` and the studio page print the same line for the same
  step instead of two similar ones that drift, and the history row means the
  same thing whichever way the run was started.
  """

  alias Monty.Simulators.Synthetic.Camera
  alias Monty.Studio.{Duration, RunHistory, Setup, Summary}

  @doc """
  One timestep, as the database stores it.

  With `beliefs` — what each learning module held after the step — the entry also
  records the module's own numbers, which is what a run's page draws: the objects
  it had not ruled out, the hypothesis it believed most, and per object how many
  hypotheses were alive and how strong the best one was.

  The episode travels with the step. A run is every object of the experiment in
  every rotation, and the step counter restarts inside each episode, so
  `"step" => 0` alone says *when inside an episode* and not *when in the run* —
  which is exactly what a chart needs to keep the episodes apart.

  It is the run's own episode number, not the epoch's: every epoch counts its
  episodes from zero again, so a run of three training epochs and three
  evaluation ones has six episodes and only three epoch-indices. Keeping the
  index here would file the first evaluation episode with the first training one
  and a chart would draw them as a single episode — a line across the boundary
  where the evidence really did restart (`Jobs.Run.start_episode/5`).

  `:at` is the moment the step was taken. A step hands its report to the process
  that writes the record (`Monty.Studio.RunStream`), so the entry is built there
  and the moment has to travel with the report: read here instead, it would be
  when the record was written, which is indistinguishable on a quiet run and
  wrong on any other.
  """
  @spec entry(map(), map(), keyword()) :: map()
  def entry(info, beliefs \\ %{}, options \\ []) do
    %{
      "episode" => Keyword.get(options, :episode, 0),
      "step" => info.step,
      "at" => Keyword.get_lazy(options, :at, fn -> now().instant end),
      "percepts" => Enum.map(info.percept_ids, &to_string/1),
      "inputs" => Map.new(info.inputs, fn {module, count} -> {to_string(module), count} end),
      "votes" => %{"sent" => info.votes.sent, "used" => info.votes.used},
      "goals" => info.goals,
      "actions" => length(info.actions),
      "duration_us" => info.duration_us,
      # The same step split into its rounds: the sensors' percepts, the modules'
      # answers (a module's own compute is waited for here), and the rest. A run
      # whose steps are mostly the modules' round is doing work; one whose steps
      # are mostly the rest is doing bookkeeping around it.
      "sensors_us" => Map.get(info, :sensors_us, 0),
      "modules_us" => Map.get(info, :modules_us, 0),
      "await_us" => Map.get(info, :await_us, 0),
      "round_us" => Map.get(info, :round_us, 0),
      "motor_us" => Map.get(info, :motor_us, 0),
      # The round's own split: of vote, combine, deliver, goals, regions and
      # attention, which one the step spent itself on. A round is most of a step,
      # so "the round is slow" answers nothing on its own.
      "round_parts" => round_parts(Map.get(info, :round_parts, %{})),
      # The world steps the agent before the model sees anything, and that time
      # is not the model's: a step's own clock measures the modules only. Without
      # this the wall clock of a run cannot be split into the simulation it is
      # and the bookkeeping around it, which is how 772 s of one run came to be
      # blamed on the studio.
      "world_us" => Map.get(info, :world_us, 0)
    }
    |> put_beliefs(beliefs)
    |> put_still_believing(Map.get(info, :still_believing, %{}))
    |> put_part(Keyword.get(options, :part))
  end

  # What a module that ran out of steps was **voting** when the episode
  # closed, asked of the module in one round at the settle window's close
  # (`Monty.Runtime.Step`'s `ask_for_bets/2`). It is kept beside the beliefs
  # because it is the module's own answer: a belief is the hypothesis it happened
  # to hold, and a page that reads only beliefs is inferring a vote from it.
  #
  # A vote's shape is the module family's, and the two mean opposite things, so
  # they are two keys rather than one: an evidence-matching module answers with
  # the objects it still considers (`possible_states`, kept as `still_believing`),
  # and a graph-matching module answers with the **set of objects it ruled out**
  # (Monty's `send_out_vote`, kept as `ruled_out`). Both are names, a set as a
  # sorted list, because a record is JSON and a `MapSet` is not — which is how a
  # five-module run died at printing its step.
  defp put_still_believing(entry, votes) when map_size(votes) == 0, do: entry

  defp put_still_believing(entry, votes) do
    {believing, ruled_out} =
      votes
      |> Enum.reject(fn {_id, vote} -> is_nil(vote) end)
      |> Enum.reduce({%{}, %{}}, fn {id, vote}, {believing, ruled_out} ->
        case voted(vote) do
          {:believing, objects} -> {Map.put(believing, to_string(id), objects), ruled_out}
          {:ruled_out, objects} -> {believing, Map.put(ruled_out, to_string(id), objects)}
        end
      end)

    entry
    |> put_names("still_believing", believing)
    |> put_names("ruled_out", ruled_out)
  end

  defp put_names(entry, _key, votes) when map_size(votes) == 0, do: entry
  defp put_names(entry, key, votes), do: Map.put(entry, key, votes)

  # An evidence-matching vote names the objects it still considers; a graph-
  # matching one names the objects it excluded; a module that names one object
  # sends that name.
  defp voted(%{possible_states: states}), do: {:believing, names(Map.keys(states))}
  defp voted(%{"possible_states" => states}), do: {:believing, names(Map.keys(states))}
  defp voted(%MapSet{} = vote), do: {:ruled_out, vote |> MapSet.to_list() |> names()}
  defp voted(vote) when is_list(vote), do: {:believing, names(vote)}
  defp voted(vote), do: {:believing, to_string(vote)}

  defp names(objects), do: objects |> Enum.map(&to_string/1) |> Enum.sort()

  # Which part of a parallel run took a step, when the run has parts. A run of
  # several parts keeps one transcript — the parts' steps one after the other, in
  # part order — and this is what lets a page read one part's share of it back
  # after the run has settled and its live stream is gone.
  defp put_part(entry, nil), do: entry
  defp put_part(entry, part), do: Map.put(entry, "part", part)

  defp put_beliefs(entry, beliefs) when map_size(beliefs) == 0, do: entry

  # A belief goes in as the database will hand it back: string keys, all the way
  # down. It is Monty's record either way, but the JSON column rewrites keys
  # whether we do or not, and a run read from the history then has a different
  # shape from a run being watched. One shape, the stored one, so there is one
  # line — which is what `line/1` prints and a page replays.
  defp put_beliefs(entry, beliefs) do
    Map.put(
      entry,
      "beliefs",
      Map.new(beliefs, fn {id, belief} -> {to_string(id), stored(belief)} end)
    )
  end

  defp stored(%_{} = struct), do: struct |> Map.from_struct() |> stored()

  defp stored(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), stored(value)} end)

  defp stored(list) when is_list(list), do: Enum.map(list, &stored/1)
  defp stored(value), do: value

  @doc """
  One timestep's scene, as the database stores it.

  The log says what the modules made of a step; this says where the sensors were
  and what they reported. A sensor's observation is kept in Monty's own shape
  (`"location"` in metres), so a replay redraws the frame a run actually saw
  rather than a re-simulation of it: what is on the slider is history, not a
  guess.

  The camera's arrays are left out. They are one entry per pixel — on an
  experiment's own 64×64 camera, a megabyte per step across two sensors — and
  nothing reads them back: a replay draws a frame from where a sensor was. A
  step that stored them would make the history table the largest thing in the
  database to draw the same dot.
  """
  @spec moment(map() | non_neg_integer(), map()) :: map()
  def moment(%{step: step}, observations) when is_integer(step),
    do: moment(step, observations, %{})

  def moment(step, observations) when is_integer(step),
    do: moment(step, observations, %{})

  # Two shapes of one function. A step that has already had its pictures drawn
  # hands the images over; a step whose pictures are still to be drawn hands over
  # the function that answers where each of them will be kept.
  @doc """
  The same scene, with each picture named and still to be written.

  `name_of` answers where a sensor's picture will be, and is called with the
  sensor and the kind (`"depth"`, `"colour"`): a run's pictures are named by its
  own convention, so the name is known before the bytes are, and a step's record
  can be complete while the drawing is still queued somewhere else.

  The range a depth picture is drawn over is computed here — it is a number the
  record keeps — and the arrays are dropped exactly as they are in the other
  shapes, so the record does not grow a second way of saying what a sensor saw.
  """
  @spec moment(non_neg_integer(), map(), (String.t(), String.t() -> String.t())) :: map()
  def moment(step, observations, name_of)
      when is_integer(step) and is_function(name_of, 2) do
    %{
      "step" => step,
      "sensors" =>
        observations
        |> sensors_of()
        |> Map.new(fn {sensor_id, observation} ->
          {sensor_id, named(sensor_id, observation, name_of)}
        end)
    }
  end

  # The other shape: the pictures a step has already had drawn, as
  # `Camera.images/1` answered them. `RunStream` encodes once and hands them over
  # rather than having the same two PNGs drawn twice.
  @spec moment(non_neg_integer(), map(), %{optional(String.t()) => map()}) :: map()
  def moment(step, observations, images) when is_integer(step),
    do: moment(step, observations, images, nil)

  @typedoc """
  Where a picture goes, and the name it is asked for by afterwards.

  `nil` keeps the picture in the record as the PNG it already is. A run passes
  `&Artifacts.put_frame/5`, which writes the bytes under the run's own directory
  and answers `<place>/<sensor>-<kind>.png`, where the place is the step's place
  in the run.
  """
  @type store :: (String.t(), String.t(), String.t() -> {:ok, String.t()} | {:error, term()})

  @doc """
  The same scene, with each picture written where a run can serve it from.

  A step's two PNGs per sensor are ten kilobytes in the record, and a
  twenty-thousand-step run passes Postgres's ceiling on a jsonb value; the record
  keeps the name and the file keeps the bytes. `nil` is the record a test and a
  page without a run id want: the pictures stay inline.
  """
  @spec moment(non_neg_integer(), map(), %{optional(String.t()) => map()}, store() | nil) ::
          map()
  def moment(step, observations, images, store) when is_integer(step) do
    %{
      "step" => step,
      "sensors" =>
        observations
        |> sensors_of()
        |> Map.new(fn {sensor_id, observation} ->
          {sensor_id, drawn(sensor_id, observation, Map.get(images, sensor_id), store)}
        end)
    }
  end

  # The arrays a camera answers with, one entry per pixel.
  @camera_arrays ["depth", "rgba", "semantic", "semantic_3d", "sensor_frame_data"]

  @doc """
  A sensor's observation with its pictures drawn into it.

  The arrays a camera answers with are dropped on the way into a record — four
  thousand numbers a step, per sensor, is not something a history row should carry
  — and the two *pictures* they make are kept instead: a few kilobytes of PNG,
  which is what a page shows anyway. An observation that carries them is what
  `Camera.frame/3` draws without encoding anything, which is how a step that both
  records its pictures and shows them pays for one encoding rather than two.

  `images` is what `Camera.images/1` answered for the observation, or what
  `Camera.pictures/1` answered for planes a walk already made; `nil` draws them
  here.
  """
  @spec drawn(map(), map() | nil) :: map()
  def drawn(observation, images), do: drawn(nil, observation, images, nil)

  defp drawn(sensor_id, observation, images, store) do
    kept = Map.drop(observation, @camera_arrays)
    recorded = recorded(images || Camera.images(observation), sensor_id, store)

    if map_size(recorded) == 0,
      do: kept,
      else: Map.put(kept, "images", recorded)
  end

  # The shape a record keeps, and the shape `Camera.images/1` reads back: an
  # observation that carries `"images"` has already been drawn.
  defp recorded(images, sensor_id, store) do
    %{
      "depth" => picture(images.depth, "depth", sensor_id, store),
      "colour" => picture(images.colour, "colour", sensor_id, store),
      "range" => images.range && Tuple.to_list(images.range)
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp picture(nil, _kind, _sensor_id, _store), do: nil
  defp picture(base64, _kind, _sensor_id, nil), do: base64

  # A picture the filesystem would not take stays in the record rather than
  # disappearing: a run whose pictures cannot be written is still a run whose
  # replay shows what it saw, at the cost of a big row. Anything the store
  # answers that is not a name is the same answer as a refusal.
  defp picture(base64, kind, sensor_id, store) do
    case store.(sensor_id, kind, base64) do
      {:ok, name} -> name
      _refused -> base64
    end
  end

  # The shape a record keeps while the pictures are still to be written: their
  # names, and the range the depth picture is drawn over. An observation that
  # already carries drawn pictures keeps them as they stand — it was drawn once,
  # and a step is not drawn twice.
  defp named(sensor_id, observation, name_of) do
    kept = Map.drop(observation, @camera_arrays)

    case Map.get(observation, "images") do
      %{} = drawn ->
        Map.put(kept, "images", drawn)

      nil ->
        pictures =
          %{
            "depth" => named_picture(observation, "depth", "depth", sensor_id, name_of),
            "colour" => named_picture(observation, "rgba", "colour", sensor_id, name_of),
            "range" => observation |> Map.get("depth") |> Camera.depth_range() |> as_list()
          }
          |> Map.reject(fn {_key, value} -> is_nil(value) end)

        if map_size(pictures) == 0, do: kept, else: Map.put(kept, "images", pictures)
    end
  end

  # A picture that is there has a name; a sensor that sent no such array has
  # nothing to write and nothing to point at.
  defp named_picture(observation, array, kind, sensor_id, name_of) do
    if is_nil(Map.get(observation, array)), do: nil, else: name_of.(sensor_id, kind)
  end

  defp as_list(nil), do: nil
  defp as_list({low, high}), do: [low, high]

  @doc """
  One timestep, as a line of text.

  The line starts with the wall clock and ends with how long the step took: a
  log that only counts percepts says a run is alive without saying whether the
  last step took a millisecond or a minute, and "why is this slow" is the first
  question anyone asks a log.
  """
  @spec line(map()) :: String.t()
  def line(entry), do: clock(entry) <> text(entry)

  @doc """
  The line without its clock.

  A page shows the time in the reader's own zone, which a string cannot: it needs
  the instant, next to the words. The file on disk keeps `line/1`, which is the
  same words with the clock in front.
  """
  @spec text(map()) :: String.t()
  def text(entry) do
    inputs =
      entry
      |> Map.get("inputs", %{})
      |> Enum.map_join(" ", fn {module, count} -> "#{module}=#{count}" end)

    votes = Map.get(entry, "votes", %{})

    "step #{entry["step"]} · percepts #{Enum.join(Map.get(entry, "percepts", []), ",")} · " <>
      "inputs #{inputs} · votes #{votes["used"]}/#{votes["sent"]} · " <>
      "goals #{entry["goals"]} · #{Duration.humanize(Map.get(entry, "duration_us", 0))} · " <>
      "sensors #{Duration.humanize(Map.get(entry, "sensors_us", 0))} · " <>
      "await #{Duration.humanize(Map.get(entry, "await_us", 0))} · " <>
      "modules #{Duration.humanize(Map.get(entry, "modules_us", 0))} · " <>
      "round #{Duration.humanize(Map.get(entry, "round_us", 0))}" <>
      round_split(entry) <>
      " · motor #{Duration.humanize(Map.get(entry, "motor_us", 0))}" <> believed(entry)
  end

  # The round's split in the order the round runs them, so a log line reads like
  # the pipeline it is. A lagged round has only two of these parts and says so.
  @round_parts ~w(vote combine deliver receive settle goals regions attention)

  defp round_split(entry) do
    parts = Map.get(entry, "round_parts", %{})

    words =
      for name <- @round_parts, Map.has_key?(parts, name) do
        "#{name} #{Duration.humanize(Map.fetch!(parts, name))}"
      end

    case words do
      [] -> ""
      words -> " (" <> Enum.join(words, " · ") <> ")"
    end
  end

  defp round_parts(parts) when is_map(parts),
    do: Map.new(parts, fn {name, us} -> {to_string(name), us} end)

  alias Monty.Studio.LocalClock

  @doc """
  When the step happened: the instant it belongs to, and that instant as UTC.

  A line recorded before runs kept the time is history, not an error, so it
  answers `nil` and the page shows no clock rather than a wrong one.
  """
  @spec at(map()) :: %{instant: String.t(), clock: String.t()} | nil
  def at(entry) do
    with iso when is_binary(iso) <- Map.get(entry, "at"),
         {:ok, at, _offset} <- DateTime.from_iso8601(iso) do
      %{LocalClock.stamp(at) | instant: iso}
    else
      _missing -> nil
    end
  end

  @doc "Now, in the shape `at/1` answers, for a line this side of the log writes."
  @spec now() :: %{instant: String.t(), clock: String.t()}
  def now, do: LocalClock.now()

  defp clock(entry) do
    case at(entry) do
      nil -> ""
      %{clock: clock} -> clock <> " "
    end
  end

  # What each module believes, on the same line: a run that is watched through a
  # log is watched for this, and a line that only counts percepts says a run is
  # alive without saying whether it is getting anywhere.
  defp believed(entry) do
    case Map.get(entry, "beliefs") do
      nil ->
        ""

      beliefs ->
        " · " <>
          Enum.map_join(beliefs, " ", fn {id, belief} -> "#{id}: #{belief_line(belief)}" end)
    end
  end

  defp belief_line(belief) do
    case Map.get(belief, "mlh") do
      nil ->
        "nothing yet"

      mlh ->
        graphs = Map.get(belief, "graphs", %{})

        "#{mlh["graph_id"]} ev #{round_evidence(mlh["evidence"])}" <>
          " (#{hypotheses(graphs[mlh["graph_id"]])} hyps, " <>
          "#{length(Map.get(belief, "possible_matches", []))} possible)"
    end
  end

  defp hypotheses(nil), do: 0
  defp hypotheses(graph), do: graph["hypotheses"]

  defp round_evidence(evidence) when is_number(evidence), do: Float.round(evidence * 1.0, 3)
  defp round_evidence(_not_a_number), do: nil

  @doc """
  A finished run's summary, as the database stores it.

  `failure` is what stopped a run that did not finish — a sentence and the
  detail beside it, in the shape `Failure` writes. It joins the numbers, because
  the summary is the whole of what a page shows after the last step: a record
  that says "failed" in one column and nothing in the other is a page that says
  the run stopped without saying why.
  """
  @spec summary(Summary.t(), %{String.t() => String.t() | nil} | nil) :: map()
  def summary(%Summary{} = summary, failure \\ nil) do
    %{
      "steps" => summary.steps,
      "duration_us" => summary.duration_us,
      "world_us" => summary.world_us,
      "deadline_hits" => summary.deadline_hits,
      "goals" => summary.goals,
      "votes_sent" => summary.votes_sent,
      "votes_used" => summary.votes_used,
      "actions" => summary.actions,
      "inputs" => summary.inputs,
      "never_updated" => summary.never_updated,
      "sensor_timeouts" => Enum.map(summary.sensor_timeouts, &to_string/1),
      # What the last step concluded, with the module ids as strings: this is
      # what makes "stopped after one step because the module said no_match"
      # readable in the record, rather than looking like a run that gave up.
      "outcome" =>
        Map.new(summary.outcome, fn {id, terminal} ->
          {to_string(id), terminal && to_string(terminal)}
        end),
      # And what every episode concluded, counted: the number a reader compares
      # with Monty's own benchmark, which counts the same episodes. Absent for a
      # run that predates the tally, which is why it is not spelled out empty.
      "outcomes" =>
        Map.new(summary.outcomes, fn {id, per_module} ->
          {to_string(id), Map.new(per_module, fn {state, count} -> {to_string(state), count} end)}
        end)
    }
    |> Map.merge(failure || %{})
  end

  @doc """
  The attributes for a run that is starting.

  The config snapshot is the composed tree, and the inputs are what the run was
  given: the group choices, the seed, the budget, and the modules it addresses.

  `part` is what a run of a parallel batch was given
  (`Monty.Studio.Partition`), and empty for a run of the whole experiment: which
  part it is and of how many, the batch it belongs to, the episodes it takes per
  phase, and — for an evaluation wave — the merged memory its training wave built.
  The record keeps it because the worker that steps it may be another node, and
  because a page asks "which run is part 2 of 4" of the records rather than of
  the page that started them.
  """
  @spec attributes(
          map(),
          pos_integer(),
          non_neg_integer(),
          pos_integer(),
          pos_integer() | nil,
          map()
        ) ::
          map()
  def attributes(opened, steps, episode \\ 0, parallel \\ 1, episodes \\ nil, part \\ %{}) do
    %{
      experiment: opened.name,
      episode: episode,
      source: to_string(opened.source),
      steps: steps,
      seed: opened.setup.seed,
      config: opened.config,
      inputs:
        %{
          "groups" => opened.groups,
          "seed" => opened.setup.seed,
          "world" => to_string(opened.setup.world),
          "train_epochs" => opened.setup.epochs.train,
          "eval_epochs" => opened.setup.epochs.eval,
          # What this run is: every episode of the experiment (objects × rotations),
          # unless the caller asked for fewer. The record keeps it so a page can say
          # how far a run got without knowing the config.
          "episodes" => episodes || Setup.episodes(opened.setup),
          "sensors" => Setup.sensor_ids(opened.setup),
          "learning_modules" => Enum.map(opened.setup.learning_modules, & &1.id),
          # How many runs were started together: one episode each, the same
          # experiment side by side. A property of the run's record, not of the
          # page that started it.
          "parallel" => parallel
        }
        |> Map.merge(policy_input(opened.setup))
        |> Map.merge(plugin_input(opened))
        |> Map.merge(part_inputs(part))
        |> Map.merge(scheduling_input(part))
        |> Map.merge(settle_input(part))
        |> Map.merge(sensors_step_input(part))
        |> Map.merge(endless_input(part))
    }
  end

  # A run whose *definition* came from another node says that too: the experiment
  # is not one of our configs, so a reader who looks for its YAML will not find
  # it, and the version is what tells two answers apart.
  defp plugin_input(%{plugin: plugin}),
    do: %{"defined_by" => "#{plugin.name}@#{plugin.version} on #{plugin.node}"}

  defp plugin_input(_opened), do: %{}

  # A run whose body came from another node says so: the version is the whole
  # point of asking a plugin what it is, and a reader of a finished run has to be
  # able to tell two decision-makers apart.
  defp policy_input(%Setup{remote_policy: {:ok, policy}}),
    do: %{"motor_policy" => Monty.Studio.RemotePolicy.origin(policy)}

  defp policy_input(%Setup{}), do: %{}

  # The plan a parallel run was asked to carry out (`Monty.Studio.Partition`),
  # written into the record when the run starts: a page draws one card per part
  # before any part has taken a step, and the worker finds each part's stream by
  # the id kept here rather than by a second plan that might disagree.
  defp part_inputs(part) do
    case Map.fetch(part, :parts) do
      {:ok, parts} when is_list(parts) ->
        %{
          "parts" =>
            Enum.map(parts, fn part ->
              %{
                "index" => part.index,
                "of" => part.of,
                "phase" => to_string(part.phase),
                "stream" => part.stream,
                "phases" => %{to_string(part.phase) => part.episodes}
              }
            end)
        }

      _no_plan ->
        %{}
    end
  end

  # How this run's steps are scheduled, when the caller chose: `:wait_for_all` is
  # Monty's own order and `:one_step_behind` a deployment's measurement
  # (`docs/monty-differences.md` §2.30). A run started from the command line says
  # nothing here, and the deployment's own setting answers.
  defp scheduling_input(%{scheduling: scheduling}), do: %{"scheduling" => to_string(scheduling)}
  defp scheduling_input(_part), do: %{}
  # A settle window, when the caller asked for one: the steps an episode keeps
  # stepping after its criterion is satisfied, so a straggler's prediction still
  # counts. Absent when nobody asked, which is Monty's own rule.
  defp settle_input(%{settle: steps}) when is_integer(steps) and steps > 0,
    do: %{"settle" => steps}

  defp settle_input(_part), do: %{}

  # Whether a step served its sensors one after another or at once, when the
  # caller named it: `auto` is the port's own rule and is left out of the record
  # rather than written beside a run that made no choice.
  defp sensors_step_input(%{sensors: sensors}) when sensors in [:serial, :concurrent],
    do: %{"sensors_step" => to_string(sensors)}

  defp sensors_step_input(_part), do: %{}

  # An open-ended run — one with no termination condition, whose training can be
  # switched on and off while it steps (`Monty.Studio.Endless`). Written only
  # when asked for: a run that did not ask for it has no key, so its record is
  # the record this application always wrote.
  defp endless_input(%{endless: true} = levers),
    do: %{"endless" => true, "training" => Map.get(levers, :training, false)}

  defp endless_input(_part), do: %{}

  @doc "Appends a step to the record in hand, leaving it unwritten until `RunHistory.checkpoint/1`."
  @spec append_step(RunHistory.Run.t(), map(), map(), map(), keyword()) :: RunHistory.Run.t()
  def append_step(history, info, observations, beliefs \\ %{}, options \\ []) do
    append_steps(history, [
      step(history, info, observations, beliefs, steps_in(history), options)
    ])
  end

  @doc """
  One step, ready to append: what was reported and what was seen.

  The step's pictures are written here — the place is the step's place in the
  run, which is what names them — and the pixels stay in the writer's hands, so
  what travels on carries the observations and a name, not an image.

  A run that steps thousands of times does not append each step as it comes: a
  step appended to a list copies the list, so the transcript of an episode was
  copied four thousand times and the run died of the garbage that made (8 GB of
  heap at episode twenty-seven, 2026-12-13). It collects these and hands the
  episode over at once (`append_steps/2`).
  """
  @spec step(RunHistory.Run.t(), map(), map(), map(), non_neg_integer(), keyword()) ::
          {map(), map()}
  def step(history, info, observations, beliefs, place, options) do
    place = Integer.to_string(place)
    write_pictures(history, info, observations, place)

    {entry(info, beliefs, options), moment(info.step, observations, name_of(history, place))}
  end

  @doc """
  Appends steps this process measured, in the order they were stepped.

  One copy of the transcript per call rather than one per step: an episode is
  appended once, at its end.
  """
  @spec append_steps(RunHistory.Run.t(), [{map(), map()}]) :: RunHistory.Run.t()
  def append_steps(history, steps) do
    {entries, moments} = Enum.unzip(steps)
    RunHistory.append_many(history, entries, moments)
  end

  @doc "Records a step — what was reported, what was seen and what was believed — and returns the row."
  @spec record_step(RunHistory.Run.t(), map(), map(), map()) :: RunHistory.Run.t()
  def record_step(history, info, observations, beliefs \\ %{}, options \\ []) do
    place = place_in(history)
    write_pictures(history, info, observations, place)

    case RunHistory.record_step(
           history,
           entry(info, beliefs, options),
           moment(info.step, observations, name_of(history, place))
         ) do
      {:ok, history} -> history
      {:error, _changeset} -> history
    end
  end

  # A step's place in its run, which is what names its picture: every episode
  # numbers its steps from nought, so the step's own number is every episode's
  # fourth step at once. The record in hand holds the steps taken so far.
  defp place_in(history), do: Integer.to_string(steps_in(history))

  defp steps_in(%{log: log}), do: length(log || [])

  # The pictures themselves go to the writer the page's runs also use — one video
  # a sensor, appended — so the archive is one shape whichever way a run was
  # started. Nobody is watching a run recorded here, so nothing is drawn for a
  # page.
  defp write_pictures(history, info, observations, place) do
    Monty.Studio.RunStream.Pictures.drawn(
      %{
        number: info.step,
        episode: Map.get(info, :episode),
        part: Map.get(info, :part),
        observations: observations,
        sensor_ids: []
      },
      history.id,
      place,
      announce: false
    )
  end

  # Where a step's pictures are named: the video of one sensor, at the step's
  # place in its run. The name is all the record keeps — the pixels are the
  # writer's — so a step costs its observations, not its pictures.
  defp name_of(history, place) do
    fn sensor_id, kind ->
      Monty.Studio.Artifacts.frame_url(
        history.id,
        Monty.Studio.Artifacts.frame_name(place, sensor_id, kind)
      )
    end
  end

  defp agent_id, do: Monty.Simulators.Synthetic.Environment.agent_id()

  @doc """
  One step's observations, by sensor id, whichever way the world handed them over.

  A step is reported per agent — the stand-in scene wraps its sensors in the
  agent that holds them — and a MuJoCo step arrives keyed by sensor already. The
  record, the pictures and the log all want the sensors, so the unanswered
  question is asked here rather than three times: an agent id that is not there
  is a map that was never nested.
  """
  @spec sensors_of(map()) :: map()
  def sensors_of(observations) do
    case Map.get(observations, agent_id()) do
      %{} = by_agent -> by_agent
      _not_nested -> observations
    end
  end
end
