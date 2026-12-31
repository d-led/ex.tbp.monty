# Config to modules

A Monty experiment is described by a config — a YAML file that names Python
classes and never says which Elixir code runs. This page follows one config, the
tutorial `tutorial/first_experiment`, from the names it holds to the processes a
run is made of. Every other experiment goes the same way with different names.

A few words as this page uses them:

- **config** — YAML naming the pieces of one experiment: which experiment,
  which learning module, which simulator.
- **Monty class** — a Python class in Monty's source; these are what a config
  names. Elixir has no classes: the code in this repository is modules.
- **`_target_`** — Hydra's key for "build this class here": a dotted path to a
  Monty Python class. A `*_class` key or a `${monty.class:…}` string names a
  Monty class too.
- **module map** — this port's generated list, one row per Monty Python file,
  saying which Elixir module is its counterpart here and what state that
  module is in: `implemented` (it is here), `planned` (Monty has the Python
  class, and the Elixir module for it has not been written here yet),
  `partial` (some of it is here) or `excluded` (deliberately not ported).

```mermaid
flowchart TB
  subgraph A["1 · the config — it names Python classes, not Elixir modules"]
    direction LR
    f["tutorial/first_experiment.yaml<br/>plus the groups its defaults pull in"]
    c["Monty.Config.Composer.compose/2<br/>→ one experiment.config.* tree"]
    t["the lookup<br/>Monty.Config.Target.class!/1<br/>Monty.ModuleMap.resolve/1<br/>each Monty Python class → the Elixir module written here for it, and its status"]
    f -->|"the defaults lists collect the group files into one tree"| c
    c -->|"every Monty class the tree names goes through this lookup"| t
  end

  subgraph B["2 · the Elixir modules for the classes this config names, grouped by role"]
    direction LR
    e["experiment<br/>MontySupervisedObjectPretrainingExperiment"]
    m["monty_config<br/>MontyForGraphMatching · DisplacementGraphLM<br/>CameraSM · ExperimentSensorModule<br/>MotorSystem → SinglePolicySelector<br/>→ InformedPolicyRandomWalk → ConstantSampler"]
    w["world & episode<br/>MuJoCoSimulator · DepthTo3DLocations<br/>Predefined · GetGoodViewFactory"]
    k["bookkeeping<br/>MinEvalMaxTotalSteps + StepLimit<br/>BaseMontyLogger · OneObjectPerEpisodeInterface"]
  end

  subgraph C["3 · what a run is made of"]
    direction LR
    s["Monty.Studio.Setup.from_experiment/1<br/>Monty.Studio.Run.start/2"]
    rm["Monty.Runtime.Model<br/>Random.Stream · SensorModuleServer<br/>LearningModuleServer · Step coordinator"]
    st["Monty.Runtime.Step<br/>inputs → LMs → votes → goals → motor"]
    wd["World<br/>Interface + MuJoCo scene"]
    s -->|"starts the model's processes from the modules the config named"| rm
    rm -->|"each step: ask the sensors, the learning modules, the votes, the motor"| st
    s -->|"builds the scene and places the agent at the object"| wd
  end

  t --> e & m & w & k
  c -->|"the whole tree is read into one setup for the run"| s
  m -->|"the modules, how they are wired and the motor chain become the model"| rm
  w -->|"builds the scene, its objects and where the agent starts"| wd
  e -->|"decides what every episode starts with"| s
  k -->|"says when an episode is done; records what happened"| s
  st -.->|"each step, the motor chain picks the next action"| m
```

Block 2 names each module by its last segment, the name you search the code for;
the table further down gives each one's full path alongside the Python class the
config names.

Three things the picture shows that the config text does not:

- **One lookup gives both answers.** A config speaks Python; a run is Elixir.
  Every Monty class a config names — as a `_target_`, as a `*_class` key or
  inside a `${monty.class:…}` interpolation — is looked up in one place: the
  module map. The map answers two things: which Elixir module is that Python
  class's counterpart here, and whether that module has been written. A
  `planned` class has no Elixir module yet, so the experiment is refused
  before it starts — the finding names the Python class, and nothing stands in
  for it.
- **The matching model is the port's own process.** In Python the model class
  runs the matching loop itself. Here `Setup.model_class/1` starts
  `Monty.Runtime.Model` instead; `MontyForGraphMatching` exists only as the step
  that combines votes (`Monty.Runtime.Step` calls its `combine_votes/2`).
- **A config names a Monty class in more than one way.** `monty_class`,
  `env_init_func` and `train_env_interface_class` are `${monty.class:…}`
  interpolations rather than `_target_` values — and they go through the same
  map.

## What each config path becomes

| line in the config                                | Monty's Python class                                                 | the Elixir module here                                                                           | status here         |
| ------------------------------------------------- | -------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ | ------------------- |
| `experiment._target_`                             | `pretraining_experiments.MontySupervisedObjectPretrainingExperiment` | `Monty.Frameworks.Experiments.PretrainingExperiments.MontySupervisedObjectPretrainingExperiment` | implemented         |
| `train_env_interface_class`                       | `experiment.environment.OneObjectPerEpisodeInterface`                | `Monty.Experiment.Environment.OneObjectPerEpisodeInterface`                                      | implemented         |
| `monty_config.monty_class`                        | `graph_matching.MontyForGraphMatching`                               | `Monty.Frameworks.Models.GraphMatching.MontyForGraphMatching`                                    | implemented         |
| `monty_config.learning_modules.learning_module_0` | `displacement_matching.DisplacementGraphLM`                          | `Monty.Frameworks.Models.DisplacementMatching.DisplacementGraphLM`                               | implemented         |
| `monty_config.sensor_modules.sensor_module_0`     | `sensor_modules.CameraSM`                                            | `Monty.Frameworks.Models.SensorModules.CameraSM`                                                 | implemented         |
| `monty_config.sensor_modules.sensor_module_1`     | `sensor_module.ExperimentSensorModule`                               | `Monty.Experiment.SensorModule.ExperimentSensorModule`                                           | implemented         |
| `monty_config.motor_system`                       | `motor_system.MotorSystem`                                           | `Monty.Frameworks.Models.MotorSystem`                                                            | implemented         |
| `monty_config.motor_system.policy_selector`       | `motor_policy_selectors.SinglePolicySelector`                        | `Monty.Frameworks.Models.MotorPolicySelectors.SinglePolicySelector`                              | implemented         |
| `…policy_selector.policy`                         | `motor_policies.InformedPolicyRandomWalk`                            | `Monty.Frameworks.Models.MotorPolicies.InformedPolicyRandomWalk`                                 | implemented         |
| `…policy.action_sampler`                          | `action_samplers.ConstantSampler`                                    | `Monty.Frameworks.Actions.ActionSamplers.ConstantSampler`                                        | implemented         |
| `recognition_strategy` / its `wrapped`            | `recognition_strategy.MinEvalMaxTotalSteps` / `StepLimit`            | `Monty.Experiment.RecognitionStrategy.MinEvalMaxTotalSteps` / `StepLimit`                        | implemented         |
| `environment.env_init_func`                       | `simulators.mujoco.MuJoCoSimulator`                                  | `Monty.Simulators.Mujoco.Simulator.MuJoCoSimulator`                                              | implemented         |
| `environment.transform[0]`                        | `transforms.DepthTo3DLocations`                                      | `Monty.Frameworks.EnvironmentUtils.Transforms.DepthTo3DLocations`                                | implemented         |
| `…object_init_sampler`                            | `object_init_samplers.Predefined`                                    | `Monty.Frameworks.Environments.ObjectInitSamplers.Predefined`                                    | implemented         |
| `…positioning_procedures[0,1]`                    | `positioning_procedures.GetGoodViewFactory`                          | `Monty.Frameworks.Environments.PositioningProcedures.GetGoodViewFactory`                         | implemented         |
| `logging.monty_data_logger`                       | `exp_logger.BaseMontyLogger`                                         | `Monty.Frameworks.Loggers.ExpLogger.BaseMontyLogger`                                             | implemented         |
| `…agents[0]`, `…sensor_configs.*`                 | `agents.DistantAgent`, `sensors.SensorConfig`                        | —                                                                                                | planned (no module) |

The last row is the one place this tutorial is still incomplete: the config is
accepted as it is (`Setup.valid?` is true) and the run starts, but the agent and
its two sensor settings have no Elixir module here yet — the studio's built-in
MuJoCo world takes their place in this tutorial.

`status here` is the word from the module map: `implemented` means the Elixir
module exists in this repository, `planned` means Monty has the class and this
port has not written it yet.

## What the ontology added

Answering "what does this line of the config become, and is it ported?" used to
take three reads that never met on one page: the naming rule in
[module-map.md](module-map.md) (a rule, not an answer), the generated
`module_map/data.ex` (one line per Python file, with no status beside it), and
the port and target censuses (a status, but no path). The
[ontology](../ontology/schema.json) keeps `maps_to` and `status` as facts about
the same thing, so one query for a class named in a config returns both answers
— and a second query lists the classes Monty's configs name that have no module
here yet. The statuses in the table above are those facts.

What the ontology does not hold is the wiring: no fact there says that
`Setup.model_spec/3` turns `monty_config` into the model's processes. That part
is read from `lib/monty/studio/setup.ex`,
`packages/ex_tbp_monty_core/lib/monty/runtime/model.ex` and
`…/runtime/step.ex`, and this page is where it is written down.
