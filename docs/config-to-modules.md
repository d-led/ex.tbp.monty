# Config to modules

An experiment config names classes, never modules. This is the route from one
config to the modules a run holds, drawn for the tutorial experiment
`tutorial/first_experiment`. Every other experiment walks the same road with
different names.

```mermaid
flowchart TB
  subgraph A["1 · config — names, never modules"]
    direction LR
    f["tutorial/first_experiment.yaml<br/>+ its defaults groups"]
    c["Monty.Config.Composer.compose/2<br/>→ one experiment.config.* tree"]
    t["Monty.Config.Target.class!/1<br/>Monty.ModuleMap.resolve/1<br/>python path → module + status"]
    f -->|"defaults pull the group files into one tree"| c
    c -->|"each _target_ / *_class string is looked up"| t
  end

  subgraph B["2 · the tutorial's classes, grouped by role"]
    direction LR
    e["experiment<br/>MontySupervisedObjectPretrainingExperiment"]
    m["monty_config<br/>MontyForGraphMatching · DisplacementGraphLM<br/>CameraSM · ExperimentSensorModule<br/>MotorSystem → SinglePolicySelector<br/>→ InformedPolicyRandomWalk → ConstantSampler"]
    w["world & episode<br/>MuJoCoSimulator · DepthTo3DLocations<br/>Predefined · GetGoodViewFactory"]
    k["bookkeeping<br/>MinEvalMaxTotalSteps + StepLimit<br/>BaseMontyLogger · OneObjectPerEpisodeInterface"]
  end

  subgraph C["3 · computation — what a run starts"]
    direction LR
    s["Monty.Studio.Setup.from_experiment/1<br/>Monty.Studio.Run.start/2"]
    rm["Monty.Runtime.Model<br/>Random.Stream · SensorModuleServer<br/>LearningModuleServer · Step coordinator"]
    st["Monty.Runtime.Step<br/>inputs → LMs → votes → goals → motor"]
    wd["World<br/>Interface + MuJoCo scene"]
    s -->|"starts a model process from the config's module specs"| rm
    rm -->|"per timestep, asks sensors, LMs, votes, motor"| st
    s -->|"builds the scene and places the agent at the object"| wd
  end

  t -->|"becomes that module, or stops if still planned"| e & m & w & k
  c -->|"the whole tree is read into one Setup"| s
  m -->|"module list, wiring and motor chain become the model"| rm
  w -->|"scene, transforms, objects and starting pose"| wd
  e -->|"decides what every episode begins with"| s
  k -->|"says when an episode is done; records what happened"| s
  st -.->|"each step, the motor chain picks the next action"| m
```

Three things the picture says that the config text does not:

- **One bridge between the vocabularies.** Every `_target_` and every
  `*_class` (they are the same thing: a dotted Python path) goes through
  `Monty.Config.Target.class!/1` and the module map. A class whose status is
  still `planned` stops there — no module is stood in for it.
- **The model process is the port's, not the class's.** `Setup.model_class/1`
  starts `Monty.Runtime.Model` for this config. `MontyForGraphMatching` exists
  here as the vote round only; `Monty.Runtime.Step` calls its `combine_votes/2`.
- **A config name is not always a `_target_`.** `monty_class`, `env_init_func`
  and `train_env_interface_class` are `${monty.class:…}` interpolations, and
  they resolve through the same map.

## What each config path becomes

| config path                                         | Monty class                                                     | Elixir module                                                                               | status                |
| --------------------------------------------------- | --------------------------------------------------------------- | ------------------------------------------------------------------------------------------- | --------------------- |
| `experiment._target_`                               | `pretraining_experiments.MontySupervisedObjectPretrainingExperiment` | `Monty.Frameworks.Experiments.PretrainingExperiments.MontySupervisedObjectPretrainingExperiment` | implemented           |
| `train_env_interface_class`                         | `experiment.environment.OneObjectPerEpisodeInterface`           | `Monty.Experiment.Environment.OneObjectPerEpisodeInterface`                                 | implemented           |
| `monty_config.monty_class`                          | `graph_matching.MontyForGraphMatching`                          | `Monty.Frameworks.Models.GraphMatching.MontyForGraphMatching`                               | implemented           |
| `monty_config.learning_modules.learning_module_0`   | `displacement_matching.DisplacementGraphLM`                     | `Monty.Frameworks.Models.DisplacementMatching.DisplacementGraphLM`                          | implemented           |
| `monty_config.sensor_modules.sensor_module_0`       | `sensor_modules.CameraSM`                                       | `Monty.Frameworks.Models.SensorModules.CameraSM`                                            | implemented           |
| `monty_config.sensor_modules.sensor_module_1`       | `sensor_module.ExperimentSensorModule`                          | `Monty.Experiment.SensorModule.ExperimentSensorModule`                                       | implemented           |
| `monty_config.motor_system`                         | `motor_system.MotorSystem`                                      | `Monty.Frameworks.Models.MotorSystem`                                                       | implemented           |
| `monty_config.motor_system.policy_selector`         | `motor_policy_selectors.SinglePolicySelector`                   | `Monty.Frameworks.Models.MotorPolicySelectors.SinglePolicySelector`                         | implemented           |
| `…policy_selector.policy`                           | `motor_policies.InformedPolicyRandomWalk`                       | `Monty.Frameworks.Models.MotorPolicies.InformedPolicyRandomWalk`                            | implemented           |
| `…policy.action_sampler`                            | `action_samplers.ConstantSampler`                               | `Monty.Frameworks.Actions.ActionSamplers.ConstantSampler`                                   | implemented           |
| `recognition_strategy` / its `wrapped`              | `recognition_strategy.MinEvalMaxTotalSteps` / `StepLimit`       | `Monty.Experiment.RecognitionStrategy.MinEvalMaxTotalSteps` / `StepLimit`                   | implemented           |
| `environment.env_init_func`                         | `simulators.mujoco.MuJoCoSimulator`                             | `Monty.Simulators.Mujoco.Simulator.MuJoCoSimulator`                                         | implemented           |
| `environment.transform[0]`                          | `transforms.DepthTo3DLocations`                                 | `Monty.Frameworks.EnvironmentUtils.Transforms.DepthTo3DLocations`                           | implemented           |
| `…object_init_sampler`                              | `object_init_samplers.Predefined`                               | `Monty.Frameworks.Environments.ObjectInitSamplers.Predefined`                               | implemented           |
| `…positioning_procedures[0,1]`                      | `positioning_procedures.GetGoodViewFactory`                     | `Monty.Frameworks.Environments.PositioningProcedures.GetGoodViewFactory`                    | implemented           |
| `logging.monty_data_logger`                         | `exp_logger.BaseMontyLogger`                                    | `Monty.Frameworks.Loggers.ExpLogger.BaseMontyLogger`                                        | implemented           |
| `…agents[0]`, `…sensor_configs.*`                   | `agents.DistantAgent`, `sensors.SensorConfig`                   | —                                                                                           | planned (no module)   |

The last row is the honest gap: `Setup.valid?` is true for this config, and the
studio's MuJoCo world stands for the agent and its two sensor configs.

## What the ontology added

Answering "what does this line of the config become, and is it ported?" from
the repository alone means three reads that do not know about each other: the
naming rule in [module-map.md](module-map.md) (a rule, not an answer), the
generated `module_map/data.ex` (a line per Python file, no status beside it),
and the port and target censuses (status, no path). The ontology keeps
`maps_to` and `status` as facts about the same entity, so one query per
`_target_` returned both, and a second query names the classes Monty's configs
target that are still unwritten. The statuses in the table above are those
facts.

The wiring is not in the ontology: no fact says that `Setup.model_spec/3`
turns `monty_config` into the model's processes. That part is read from
`lib/monty/studio/setup.ex`, `packages/ex_tbp_monty_core/lib/monty/runtime/model.ex`
and `…/runtime/step.ex`, and this page is where it is written down.
