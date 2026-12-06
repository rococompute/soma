# soma-builder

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

```sh
scripts/build-app path/to/app          # image and build log in path/to/app/_soma
```

`build-app` boots a fresh Kykeon shell guest with the builder overlay,
copies the project's files in through Kykeon's workspace protocol, runs
`soma build main.soma`, and takes the workspace back. It prints the end of
the build log and exits 0 when an image came back. `--command` runs another
command in the guest instead (for example `soma check web/server.soma`).

## Make the overlay

```sh
container system start
scripts/toolchain                      # writes _build/overlay
```

`scripts/toolchain` runs `toolchain/*.sh` in an Apple Container (Debian
trixie arm64), kept as `soma-builder-tc` between runs:

1. `linux.sh` builds Soma from the sibling checkout's committed HEAD
   (`SOMA_SOURCE`) and an OCaml 5.5.2 opam switch with the
   rococompute overlay's `solo5`, `ocaml-solo5` and `mirage`, the guest
   side of the Mac tender. Upstream Solo5 is newer, so the versions are pinned.
2. `prepare.sh` builds each program in `fixtures/` with opam, which
   configures its kind of Mirage project and fetches its dependencies, then
   builds it again the way the guest will: `SOMA_MIRAGE_PREFIX`, no opam.
3. `package.sh` stages the switch, the configured projects, Soma and the
   Debian programs and libraries they run, at the container's paths.

## What can block you

- **A program of a kind no fixture covers.** Each kind of program (no
  network, network, storage, Wasm, C or OCaml bindings) has its own Mirage
  project. The guest cannot fetch, so `soma build` says the project must
  already be configured. Add a fixture of that kind and rerun
  `scripts/toolchain`.
- **Kykeon without `#!` scripts.** Solo5's toolchain and the guest's `soma`
  are shell scripts. Use a Kykeon with the `shell-hashbang` change
  (`KYKEON=...`).
- **Workspace limits.** Kykeon's workspace protocol carries files of at
  most 8 MiB and 48 MiB in all.
