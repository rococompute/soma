# Soma unikernel applications in this guest

This Kykeon guest can check and build Soma unikernel applications. It has
no network, so nothing can be downloaded or installed here.

An application is a Soma program whose `main.soma` begins with
`Require Import Sandbox.`. Its `main : io unit` is what the unikernel does.
The smallest one is:

```
Require Import Sandbox.
main := print "hello".
```

- `soma check FILE.soma` type-checks a file, and checks the proofs in
  `FILE.exp` next to it if there is one. Run it after every edit.
- `soma build main.soma` compiles the application into `./main.hvt`, a
  Solo5 unikernel image, and prints that name. It takes a few seconds.
  When this guest exits, its workspace goes back to whoever started it,
  and they boot `main.hvt` in a unikernel of its own.
- You cannot boot `main.hvt` here. Read the program and its proofs
  instead, and leave a successful `soma build` as the last step.
- Each kind of program has a Mirage project prepared ahead of time, under
  `/opt/soma-mirage` (for example `plain` with no devices, `net` with a
  network). The guest cannot prepare another kind. If `soma build` reports
  that a project "must already be configured", the program needs a device
  this builder doesn't have yet. Report that error rather than working
  around it.

Language reference:

- `/opt/soma/doc/GRADUAL.md`: the language, the `soma` command, projects,
  Sandbox (MirageOS) programs, and proofs (`.exp` files). Search it with
  `grep -n Sandbox /opt/soma/doc/GRADUAL.md`.
- `/opt/soma/doc/examples/`: small programs and projects, with proofs.
