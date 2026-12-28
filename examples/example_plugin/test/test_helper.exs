# The core's registry, which the episode stream registers in. A plugin node
# runs no models, so it starts no core supervisor of its own; the suite does.
{:ok, _core} = ExTbpMonty.Core.Supervisor.start_link()

ExUnit.start()
