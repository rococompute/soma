# Soma offline unikernel builder

Builds Soma unikernel applications inside a Kykeon unikernel.

An application here is a Soma program whose `main.soma` requires `Sandbox`:
its `main : io unit` is what a MirageOS unikernel does, served over Solo5.
The builder compiles such a program into its `.hvt` image in a guest that
has no network and no opam, so neither the build nor the program it
produces runs on the host. The image then runs in its own unikernel, with
only the devices its program uses.

Only unikernel programs are built: the guest holds Soma, the OCaml/Solo5
cross toolchain and the Mirage projects configured for each kind of
program, and nothing that links an ordinary executable.

## Build an application

Run the examples from the `builder/` directory of the Soma checkout. The
launcher defaults to `builder/_build/overlay` and a Kykeon checkout beside
Soma. For a separate installation, set `SOMA_BUILDER_OVERLAY` to the prepared
overlay directory and `KYKEON` to the Kykeon checkout.

```sh
soma build-app fixtures/hello
solo5-hvt --mem=32 -- fixtures/hello/_soma/main.hvt
```

`build-app` boots a fresh Kykeon shell guest with the builder overlay,
copies the project's files in through Kykeon's workspace protocol, runs
`soma build main.soma`, and takes the workspace back. It prints the end of
the build log and exits 0 when an image came back. `--command` runs another
command in the guest instead (for example `soma check web/server.soma`).
The hello image prints `hello from a unikernel built in a unikernel` and exits
with status 0. The same build command accepts a project directory such as
`fixtures/counter_server`. To boot that image with its network device, use
`solo5-vmnet -- solo5-hvt --mem=32 -- fixtures/counter_server/_soma/main.hvt`.

The offline guest reuses the application objects bundled with its prepared
Mirage project. It compares extracted source contents, rebuilds changed
modules and their dependents, and links when needed. Repeating the same
native build in a running guest skips compilation and linking. Each new
`build-app` guest starts with the prepared objects for its device configuration.
An interrupted native build retries the full set of application rules.

Application boots and previews default to 32 MiB of guest RAM. For a larger
application, set e.g. `SOMA_APP_MEMORY_MIB=128` when running
`scripts/build-app --boot` or `scripts/serve-preview`. The build guest has
its own memory setting.

The verified launcher is the sibling Kykeon checkout with `KYKEON_IMAGE`
pointing to a shell-hashbang build of `unikernel/dist/agent.hvt`. The
unpacked overlay occupies about 1.4 GiB. Allow about 3 GiB of temporary
space for Kykeon to stage and archive it, or set `TMPDIR` to a volume with
that capacity.

## Have a coding agent work on an application

```sh
scripts/build-app fixtures/counter_server -o _build/try --agent codex --boot \
  --task 'Add a /health endpoint that answers 200 with the body ok.'
```

`--agent` boots a Kykeon coding agent (`codex`, `claude`, `grok`,
`mini-soma-agent`, or `pi`, `opencode`, `prime`, `muse`) in the same
offline guest, with the builder overlay under its tools. The agent gets the task
and a pointer to `/opt/soma-builder/AGENTS.md` (from
[toolchain/AGENTS.md](toolchain/AGENTS.md)), which explains how to check
and build here. Its model calls go through Kykeon's host broker, and the guest
reaches nothing else. The agent edits, runs `soma check`, and finishes with
`soma build main.soma`. When the guest exits, the whole workspace comes back:

- `OUT/workspace/`: the edited project (the original is not changed)
- `OUT/main.hvt`: the image the agent built
- `OUT/agent.log`: the agent's console

`--boot` then boots `OUT/main.hvt` in its own unikernel. It uses
`solo5-hvt`, or `solo5-vmnet` when the image has a network device, and
prints the console. The agent cannot boot the image inside its own guest.

When `KYKEON` is a worktree, `build-app` adds its run token to the broker of
the main checkout (`../kykeon/build`) instead of starting a second broker.
A second broker would replace the one that running agents depend on. Set
`KYKEON_BROKER_HOME` to choose another broker.

### Test the loop

```sh
scripts/test-agents                                       # codex claude grok mini-soma-agent
scripts/test-agents --app counter claude                  # one agent, one app
```

For each agent and app, `test-agents` runs `build-app --agent` on a copy of
a fixture and checks the result outside the agent's guest:

- **hello:** the task names a phrase that changes on every run. The
  returned image must boot under `solo5-hvt` and print that phrase.
- **counter:** the task adds a `/health` endpoint and a theorem about it in
  `web/server.exp`. A fresh guest runs `soma check web/server.soma` on the
  returned workspace. The returned image then boots under `solo5-vmnet`.
  The host gets `/health` (must be 200 `ok`) and `/?count=41` (must still
  set `count=41`).

Each run's agent log, workspace, image and boot console are kept in
`_build/test-agents/RUN/AGENT-APP`.

On 2026-12-06 every run passed. With Kykeon `844a23b` and Soma `c893613`,
Codex, Claude, Grok and mini-soma-agent passed both apps. pi (on ChatGPT),
opencode, prime and muse passed hello. Most runs took 30 to 150 s. Claude's
counter runs took 5 to 13 minutes, because it checks its own work
at length. Agora gives a guest 240 s, so allow more time for a turn like that.

## Make the overlay

```sh
container system start
scripts/toolchain                      # writes _build/overlay
```

`scripts/toolchain` runs `toolchain/*.sh` in an Apple Container (Debian
trixie arm64), kept as `soma-integrated-builder-tc` between runs:

1. `linux.sh` builds Soma from the Soma checkout's committed HEAD
   (`SOMA_SOURCE`) and an OCaml 5.5.2 opam switch with the
   rococompute overlay's `solo5`, `ocaml-solo5` and `mirage`, the guest
   side of the Mac tender. Upstream Solo5 is newer, so the versions are pinned.
2. `prepare.sh` builds each program in `fixtures/` with opam, which
   configures its kind of Mirage project and fetches its dependencies, then
   builds it again the way the guest will: `SOMA_MIRAGE_PREFIX`, no opam.
3. `package.sh` stages the switch, the configured projects, Soma and the
   Debian programs and libraries they run, at the container's paths.
   It exports Dune's release-mode compile and link commands for each fixture
   kind. The guest runs those commands on the OCaml generated from the supplied
   Soma source. This avoids starting Dune's Unix-domain RPC listener in
   Kykeon. The overlay excludes prepared application images and final executables.

## What can block you

- **A program of a kind no fixture covers.** Each kind of program (no
  network, network, storage, Wasm, C or OCaml bindings) has its own Mirage
  project. The guest cannot fetch, so `soma build` says the project must
  already be configured. Add a fixture of that kind and rerun
  `scripts/toolchain`.
- **Kykeon without `#!` scripts.** Solo5's toolchain and the guest's `soma`
  are shell scripts. Kykeon's dummy shell runs them from commit `61ae727`
  on, so build the Kykeon guest from `main` at that commit or later and set
  `KYKEON_IMAGE` to the built image. Agents whose commands go through bash
  (Codex, Claude, mini-soma-agent) are not affected, because bash runs a
  script itself when the kernel won't.
- **Workspace limits.** Kykeon's workspace protocol carries files of at
  most 8 MiB and 48 MiB in all. The image comes back through it, so an image
  over 8 MiB does not come back. The counter's image is 7.7 MiB.
- **The model provider.** Agents reach their models only through Kykeon's
  broker, which uses the host's logins. A refused or rate-limited login shows
  up as an agent run with no image; its reason is in `OUT/agent.log`. For
  example, pi on the Anthropic route got `429 rate_limit_error`, and
  `KYKEON_PI_PROVIDER=chatgpt` worked.
- **Agora markets.** Agora launches each guest with its worker's
  environment. Setting `KYKEON_ROOTFS_DIR` to this `_build/overlay` gives
  every guest the builder. That variable needs Kykeon's `soma-builder-agents`
  branch (`844a23b`). The market's agents then need the guide in their
  prompts, or a request that points them at `/opt/soma-builder/AGENTS.md`.

### Browser QA

`scripts/serve-preview IMAGE --endpoint-file FILE` runs a built HTTP HVT
until stopped and publishes its vmnet IPv4 address and port once the service
accepts connections. The default port is 8080. The preview guest uses a
server-only egress rule. Set `KYKEON_VMNET` to the rebuilt solo5-vmnet
binary and put solo5-hvt on PATH. Give a standalone builder agent the same
preview with `scripts/build-app PROJECT --agent NAME --task TASK --browser-preview IPv4:PORT`.

With the counter fixture built, `scripts/test-browser-preview` exercises
two Kykeon shell guests, their two Chromium guests, and one counter HVT.
Each guest passes the WebSocket URI printed by `browser` to a test client that
clicks the counter through CDP. The guests exchange endpoints through their
Market fixture inboxes and check that each browser refuses its peer.
This test requires the CDP-enabled browser HVT, its rootfs, Zig, Cargo and the Rust `aarch64-unknown-linux-musl` target.
It runs locally without creating a Market market or using model credentials.

From the workspace containing the sibling checkouts, a local test using
a separately linked CDP browser image can be repeated with:

```sh
PATH="$HOME/.opam/kykeon/bin:$PATH" \
KYKEON_VMNET="$PWD/solo5-mac/solo5/tenders/vmnet/solo5-vmnet" \
BROWSER_IMAGE="$PWD/unikernel-browser/_build/browser-qa.hvt" \
soma/builder/scripts/test-browser-preview
```
