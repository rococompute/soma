#!/bin/sh
# Runs inside the toolchain container after linux.sh. Builds one program of
# each supported kind with opam, which configures its Mirage project under
# $SOMA_MIRAGE_DIR and fetches its duniverse, then builds the same programs
# again with SOMA_MIRAGE_PREFIX and no opam on PATH: the way the builder guest
# will, so a project the guest cannot build fails here first.
set -eu
export HOME=/root OPAMROOT=/opt/opam OPAMYES=1 OPAMROOTISOK=1
export SOMA_MIRAGE_DIR=/opt/soma-mirage XDG_CACHE_HOME=/opt/soma-cache
soma=/opt/soma-src/_build/install/default/bin/soma
soma_lib=$(opam var --switch=soma lib)
prefix=$(opam var --switch=mirage prefix)
fixtures=/in/fixtures

# A fresh copy of a fixture in its own directory, so nothing left from an
# earlier run (or a directory that cannot be removed) is built instead.
fresh() { d=$(mktemp -d /tmp/fixture.XXXXXX); cp -r "$1/." "$d"; echo "$d"; }

run_soma() { OCAMLPATH=$soma_lib "$soma" "$@"; }

for kind in "$fixtures"/*/; do
  name=$(basename "$kind")
  printf '\n== configure %s (opam)\n' "$name"
  work=$(fresh "$kind")
  (cd "$work" && SOMA_MIRAGE_SWITCH=mirage run_soma build main.soma)
done

for kind in "$fixtures"/*/; do
  name=$(basename "$kind")
  printf '\n== rebuild %s (SOMA_MIRAGE_PREFIX, no opam)\n' "$name"
  work=$(fresh "$kind")
  (cd "$work" &&
   env -i HOME=/root PATH=/usr/bin:/bin OCAMLPATH="$soma_lib" XDG_CACHE_HOME=/tmp/soma-cache \
     SOMA_MIRAGE_DIR="$SOMA_MIRAGE_DIR" SOMA_MIRAGE_PREFIX="$prefix" "$soma" build main.soma &&
   ls -l main.hvt)
done
printf '\n== prepared kinds\n'; ls "$SOMA_MIRAGE_DIR"
