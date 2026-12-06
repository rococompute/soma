#!/bin/sh
# Runs inside a Debian trixie arm64 container (scripts/toolchain). Builds the
# Linux arm64 programs the builder guest runs: Soma itself, and an OCaml 5.5.2
# switch with the Solo5/MirageOS cross toolchain from the rococompute overlay.
# Each step is skipped when its result already exists, so a failed run resumes.
set -eu
export HOME=/root OPAMROOT=/opt/opam OPAMYES=1 OPAMROOTISOK=1 OPAMJOBS=${JOBS:-8}
overlay=${OVERLAY:-git+https://github.com/rococompute/mirage-mac-opam-repository.git}
SOLO5=${SOLO5:-0.13.0+hvf.6} OCAML_SOLO5=${OCAML_SOLO5:-1.3.4+hvf.2} MIRAGE=${MIRAGE:-4.11.2+hvf.2}

step() { printf '\n== %s\n' "$*"; }

if [ ! -f /opt/.apt-done ] || ! dpkg -s libseccomp-dev >/dev/null 2>&1; then
  step "Debian packages"
  apt-get update -qq
  apt-get install -y -qq opam ocaml ocaml-findlib libfindlib-ocaml-dev git gcc g++ make python3 \
    libc6-dev libgmp-dev pkg-config m4 ca-certificates rsync patch bzip2 unzip curl xz-utils \
    libseccomp-dev linux-libc-dev
  touch /opt/.apt-done
fi

[ -d "$OPAMROOT" ] || { step "opam root"; opam init --bare --disable-sandboxing -n; }

# Soma, built the way mini-soma-agent's guest checker is: Debian's OCaml.
rev=$(cat /in/soma.rev)
if [ ! -x /opt/soma-src/_build/install/default/bin/soma ] ||
   [ "$(cat /opt/.soma-built-rev 2>/dev/null)" != "$rev" ]; then
  step "Soma from /in/soma.tar"
  opam switch list --short | grep -qx soma || opam switch create soma ocaml-system
  eval "$(opam env --switch=soma --set-switch)"
  rm -rf /opt/soma-src && mkdir -p /opt/soma-src && tar xf /in/soma.tar -C /opt/soma-src
  cd /opt/soma-src
  opam install --deps-only ./soma-runtime.opam
  export OCAMLPATH="$(opam var lib)"
  make dunestrap
  dune build --profile release -j "$OPAMJOBS" soma-runtime.install soma-core.install
  printf '%s\n' "$rev" > /opt/.soma-built-rev
  cd /
fi

# The image switch: what Soma's Mirage build runs under (SOMA_MIRAGE_SWITCH).
if ! opam switch list --short | grep -qx mirage; then
  step "mirage switch (OCaml 5.5.2 + rococompute overlay)"
  opam switch create mirage ocaml-base-compiler.5.5.2 \
    --repositories="rococompute-mirage-mac=$overlay,default" --no-switch
fi
if ! opam list --switch=mirage --installed --short 2>/dev/null | grep -qx ocaml-solo5; then
  step "solo5, ocaml-solo5, mirage, opam-monorepo"
  # The overlay's versions: the guest side of the Mac tender (user memory,
  # W^X). Upstream solo5 is newer, so opam would otherwise prefer it.
  opam install --switch=mirage --confirm-level=unsafe-yes \
    "solo5=$SOLO5" "ocaml-solo5=$OCAML_SOLO5" "mirage=$MIRAGE" ocamlfind opam-monorepo dune
fi
step "toolchain ready"
opam list --switch=mirage --installed --short | tr '\n' ' '; echo
