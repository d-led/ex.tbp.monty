defmodule ExTbpMontyWeb.SettingsLive do
  @moduledoc """
  The studio's settings, and the numbers this instance cannot be asked to change.

  The line down this page is the one worth drawing: a *setting* is read each time
  it is used, so saving it takes effect, and a *boot* value is read once when the
  application starts, so this page shows it and says where it comes from. Mixing
  the two is how a settings screen becomes a place where half the controls do
  nothing.

  Each setting shows the default it is measured against and the range that keeps
  the application sane, because "250" means nothing without knowing that 250 is
  what it already was and that one is not an option.
  """

  use ExTbpMontyWeb, :live_view

  require Logger

  alias ExTbpMonty.Cluster.Capabilities
  alias ExTbpMonty.Cluster.Connect
  alias ExTbpMonty.SamplePlugins
  alias Monty.Paths
  alias Monty.Studio.Artifacts
  alias Monty.Studio.{Settings, System}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign_page(:info) |> assign_connect()}
  end

  @impl true
  def handle_event("save", %{"settings" => params}, socket) do
    results = Enum.map(Settings.known(), &Settings.put(&1.key, params[&1.key]))

    case Enum.reject(results, &match?({:ok, _value}, &1)) do
      [] ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved. What you changed is used from the next page on.")
         |> assign_page(:info)}

      [{:error, message} | _] ->
        {:noreply,
         socket
         |> put_flash(:error, message)
         |> assign_page(:error)}
    end
  end

  # A node somebody typed. Gossip is what finds the peers on one machine or one
  # link and nothing else, so a **scaled worker** — a machine brought up for a run,
  # a peer across a network where multicast does not reach — is dialled here.
  @impl true
  def handle_event("connect", %{"connect" => %{"nodes" => typed}}, socket) do
    case Connect.parse(typed) do
      {:ok, names} ->
        {:noreply,
         socket |> assign(connect_error: nil) |> assign(connect_results: Connect.dial(names))}

      {:error, sentence} ->
        {:noreply, socket |> assign(connect_error: sentence) |> assign(connect_results: [])}
    end
  end

  # The two sample plugin nodes the window carries: the only control here that
  # starts processes, and the only one that is a *window's* rather than a
  # server's — `ExTbpMonty.SamplePlugins` is the seam, and a build without them
  # answers "this build carries none".
  @impl true
  def handle_event("start_sample_plugins", _params, socket) do
    {:noreply, assign(socket, plugins_answer: said(SamplePlugins.start()))}
  end

  def handle_event("stop_sample_plugins", _params, socket) do
    _ = SamplePlugins.stop()
    {:noreply, assign(socket, plugins_answer: "stopped the ones this window started")}
  end

  # A page never dies on an event it did not expect: a component's hook, a form
  # from a tab that was open before the page changed. That is a line in the log,
  # not a dead page — the run page learned this by taking its LiveView down on
  # every remount.
  def handle_event(event, params, socket) do
    Logger.warning(
      "the settings page got an event it does not handle: #{inspect(event)} " <>
        "#{inspect(params)}"
    )

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <section id="settings" class="space-y-4 py-2">
        <header class="space-y-1">
          <h1 class="text-lg font-semibold">Settings</h1>
          <p class="text-sm text-base-content/70">
            What this instance does while it runs. Values that are fixed when it
            boots are below, and are shown rather than offered.
          </p>
        </header>

        <.form for={@form} id="settings-form" phx-submit="save" class="space-y-3">
          <div :for={row <- Settings.known()} id={"setting-#{row.key}"} class="space-y-1">
            <label class="block text-sm font-medium" for={"settings_#{row.key}"}>
              {row.label}
            </label>
            <div class="flex items-center gap-2">
              <input
                type="number"
                id={"settings_#{row.key}"}
                name={"settings[#{row.key}]"}
                value={@form[String.to_atom(row.key)].value}
                min={row.range.first}
                max={row.range.last}
                step="1"
                class="input input-sm w-32 font-mono"
              />
              <span class="text-xs text-base-content/60">{row.unit}</span>
            </div>
            <p class="text-xs text-base-content/70">{row.help}</p>
            <p class="text-[11px] text-base-content/50">
              default {row.default} {row.unit} · between {row.range.first} and {row.range.last}
            </p>
          </div>

          <%!-- The two ceilings are read when a run starts — the heap flag by the
          process that steps it, the memory ceiling by the sampler that watches it
          — so a change made here is a change to the next run.
          `Monty.Studio.RunLimits` reads both at that moment, and nothing re-reads
          them while a run is stepping. --%>
          <p id="settings-when" class="text-[11px] text-base-content/60">
            A run reads these when it starts: a change applies to the next run,
            and a run that is already stepping keeps the ceilings it began with.
          </p>

          <button type="submit" id="settings-save" class="btn btn-sm btn-primary">Save</button>
        </.form>

        <section id="system" class="space-y-1 border-t border-base-300 pt-3">
          <h2 class="text-sm font-semibold">This instance</h2>
          <dl class="grid grid-cols-1 gap-x-4 gap-y-1 text-xs sm:grid-cols-[12rem_1fr]">
            <div
              :for={fact <- System.facts()}
              id={"system-" <> String.replace(fact.label, " ", "-")}
              class="contents"
            >
              <dt class="text-base-content/60">{fact.label}</dt>
              <dd class="font-mono">
                {fact.value}
                <span :if={fact.note} class="ml-1 font-sans text-base-content/50">— {fact.note}</span>
              </dd>
            </div>
          </dl>
        </section>

        <%!-- Which nodes there are, which build each one runs, and what each
        one can do — the nodes of this application and the nodes that bring
        plugins, as two chapters. A page cannot change any of it — the cluster is
        a start-up decision — so it is shown here rather than offered as a
        control. The list itself is a component because it changes while the page
        is open: a peer joining or leaving moves it without anybody reloading.
        What stays here is read once, at boot. --%>
        <section id="cluster" class="space-y-1 border-t border-base-300 pt-3">
          <h2 class="text-sm font-semibold">Cluster</h2>
          <.live_component module={ExTbpMontyWeb.ClusterNodes} id="cluster-nodes" />
          <p :if={@cluster.why_not} id="cluster-why-not" class="text-xs text-base-content/60">
            {@cluster.why_not}
          </p>
          <p id="cluster-capability-source" class="text-xs text-base-content/50">
            {@cluster.capability_source}
          </p>
          <p id="cluster-cookie" class="text-xs text-base-content/60">
            cookie: {@cluster.cookie}
          </p>
          <%!--
            The one thing a cluster cannot copy cheaply, said where the cluster
            is described: a part performed on another node leaves its steps,
            pictures and memory in this directory, and the node merging the parts
            reads them back. A directory of this node's own is therefore the
            reason a run's parts stay on one node today, and
            `MONTY_ARTIFACTS_DIR` is the lever that changes it.
          --%>
          <p id="cluster-artifacts" class="text-xs text-base-content/60">
            run files: {@cluster.artifacts}
          </p>

          <%!--
            The one control on this page that changes the cluster while it runs.
            Everything else above it is a boot value, which is why it is shown and
            not offered; a dialled peer is the exception — distribution connects,
            and `Node.connect/1` is what a peer that gossip cannot reach is reached
            with. It is not remembered: a peer list that survives a restart is
            `MONTY_SEEDS`, and a text box that quietly became configuration is the
            kind of setting nobody finds again.
          --%>
          <div class="space-y-1 pt-1">
            <p class="text-xs font-semibold text-base-content/90">Connect to a node</p>
            <.form
              for={@connect}
              id="cluster-connect-form"
              phx-submit="connect"
              class="flex flex-wrap items-end gap-2"
            >
              <.input
                field={@connect[:nodes]}
                type="text"
                label="Node address"
                placeholder="monty-studio-1a2b3c@10.0.0.7"
                class="input input-sm w-80 font-mono"
              />
              <button type="submit" id="cluster-connect" class="btn btn-sm">Connect</button>
            </.form>

            <p :if={@connect_error} id="cluster-connect-error" class="text-xs text-error">
              {@connect_error}
            </p>

            <ul
              :if={@connect_results != []}
              id="cluster-connect-results"
              class="space-y-0.5 text-xs"
            >
              <li
                :for={result <- @connect_results}
                id={"cluster-connect-result-" <> ExTbpMonty.Node.safe_name(result.name)}
                class={[
                  "flex flex-wrap gap-x-2",
                  result.outcome == :connected && "text-success",
                  result.outcome in [:unreachable, :no_name] && "text-warning"
                ]}
              >
                <span class="font-mono">{result.name}</span>
                <span class="text-base-content/70">{result.note}</span>
              </li>
            </ul>

            <div :if={@sample_plugins} id="cluster-sample-plugins" class="space-y-1 pt-1">
              <p class="text-xs text-base-content/50">
                This window carries two sample plugin nodes of its own. Start them and this
                list names three nodes.
              </p>
              <div class="flex gap-2">
                <button
                  type="button"
                  id="cluster-start-plugins"
                  phx-click="start_sample_plugins"
                  class="btn btn-xs"
                >
                  Start them
                </button>
                <button
                  type="button"
                  id="cluster-stop-plugins"
                  phx-click="stop_sample_plugins"
                  class="btn btn-xs btn-ghost"
                >
                  Stop them
                </button>
              </div>
              <p
                :if={@plugins_answer}
                id="cluster-plugins-answer"
                class="text-xs text-base-content/70"
              >
                {@plugins_answer}
              </p>
            </div>
          </div>
        </section>
      </section>
    </Layouts.app>
    """
  end

  defp assign_page(socket, _flash_kind) do
    assign(socket,
      page_title: "Settings",
      form: to_form(Settings.form_values(), as: :settings),
      cluster: cluster()
    )
  end

  # The dialog's own state, which a save must not clear: it is not a setting, and
  # the answers it last gave are what a reader is looking at.
  defp assign_connect(socket) do
    assign(socket,
      connect: to_form(%{"nodes" => ""}, as: :connect),
      connect_results: [],
      connect_error: nil,
      sample_plugins: SamplePlugins.available?(),
      plugins_answer: nil
    )
  end

  # What a press of the control is told: the nodes that are up, or the one
  # sentence about why none is.
  defp said({:ok, []}), do: "nothing started"
  defp said({:ok, names}), do: "started " <> Enum.join(names, ", ")
  defp said({:error, sentence}), do: sentence

  # What this page says about the cluster that is fixed at boot: whether this node
  # could be one at all, where its cookie came from, and where its own tags came
  # from. The list of nodes is not here — it changes while the page is open, and
  # `ExTbpMontyWeb.ClusterNodes` is the component that follows it.
  defp cluster do
    %{
      capability_source: capability_source(),
      why_not: ExTbpMonty.Node.why_not(),
      cookie: ExTbpMonty.Node.cookie_source(),
      artifacts: artifacts_source()
    }
  end

  # Where a run's files go, and whether anybody chose that place.
  #
  # The variable is the fact; "shared" is not. Whether two nodes really see one
  # directory is a deployment's business — a mount, a network share, one path —
  # and this page can only say what it knows: the root, and whether it came from
  # `MONTY_ARTIFACTS_DIR` rather than this node's own folder. That is the part a
  # reader can act on, because a shared directory is what a part performed on
  # another node needs (`docs/cluster.md`).
  defp artifacts_source do
    if Paths.artifacts_from_environment?() do
      "#{Artifacts.root()} — from MONTY_ARTIFACTS_DIR, so every node has to see it"
    else
      "#{Artifacts.root()} — this node's own; MONTY_ARTIFACTS_DIR is what several nodes can be pointed at"
    end
  end

  # Where the tags came from, which is the part a reader can act on when a tag
  # they expected is not in the list above: the built-in one is not a setting,
  # and the rest arrive through one variable that has to be spelled exactly.
  defp capability_source do
    case Capabilities.from_environment() do
      [] ->
        "every node advertises monty; MONTY_CAPABILITIES adds what a machine has"

      tags ->
        "this node adds " <> Enum.join(tags, ", ") <> " through MONTY_CAPABILITIES"
    end
  end
end
