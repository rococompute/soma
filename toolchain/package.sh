#!/bin/bash
# Runs inside the toolchain container after prepare.sh. Stages everything the
# builder guest needs under /out/overlay, at the paths the container used, so
# the absolute paths baked into the switch, findlib and dune stay valid:
#   /opt/opam/mirage      the image switch (OCaml, ocaml-solo5, solo5, mirage)
#   /opt/soma-mirage      configured Mirage projects with their duniverse and _build
#   /opt/soma             the Soma compiler and the libraries it loads
#   /usr/bin, /lib, ...   Debian programs the build runs, and their shared libraries
set -euo pipefail
export OPAMROOT=/opt/opam
out=/out/overlay
rm -rf "$out" && mkdir -p "$out"
prefix=$(opam var --switch=mirage prefix)
soma_lib=$(opam var --switch=soma lib)

copy() { # copy PATH... into the overlay, keeping their absolute paths
  for path in "$@"; do cp -a --parents "$path" "$out"; done
}

printf '== image switch %s\n' "$prefix"
copy "$prefix"
rm -rf "$out$prefix"/{doc,man,share/doc,.opam-switch/sources,.opam-switch/backup,.opam-switch/build}

printf '== configured projects\n'
copy /opt/soma-mirage
rm -f "$out"/opt/soma-mirage/*/build.log

printf '== soma\n'
src=/opt/soma-src/_build/install/default
mkdir -p "$out/opt/soma/bin" "$out/opt/soma/lib"
cp -L "$src/bin/soma" "$out/opt/soma/bin/"
for from in "$(/usr/bin/ocamlc -where)" "$soma_lib" "$src/lib"; do
  (cd "$from" && find . \( -type f -o -type l \) \
    \( -name META -o -name 'META.*' -o -name '*.cmxs' -o -name '*.vo' -o -name rocqworker \) \
    ! -path './soma-core/*' -exec cp -L --parents -t "$out/opt/soma/lib" {} +)
done
printf '%s\n' 'path="/opt/soma/lib"' 'destdir="/opt/soma/lib"' > "$out/opt/soma/lib/findlib.conf"

printf '== Debian programs\n'
programs="/usr/bin/make /bin/bash /usr/bin/gcc /usr/bin/cc /usr/bin/as /usr/bin/ld /usr/bin/ld.bfd \
  /usr/bin/ar /usr/bin/ranlib /usr/bin/objcopy /usr/bin/nm /usr/bin/strip /usr/bin/readelf \
  /usr/bin/cp /usr/bin/mv /usr/bin/rm /usr/bin/mkdir /usr/bin/cat /usr/bin/sed /usr/bin/env \
  /usr/bin/uname /usr/bin/tr /usr/bin/dirname /usr/bin/basename"
for p in $programs; do [ -e "$p" ] && copy "$(readlink -f "$p")" && [ -L "$p" ] && copy "$p" || true; done
# gcc's own programs, specs, crt objects, headers and libgcc
copy /usr/lib/gcc /usr/libexec/gcc 2>/dev/null || copy /usr/lib/gcc
copy /usr/include /usr/lib/aarch64-linux-gnu/crt1.o /usr/lib/aarch64-linux-gnu/crti.o \
  /usr/lib/aarch64-linux-gnu/crtn.o
gcc_triple_bin=$(ls -d /usr/bin/aarch64-linux-gnu-* 2>/dev/null || true)
for p in $gcc_triple_bin; do copy "$p" "$(readlink -f "$p")"; done

printf '== shared libraries\n'
find "$out" -type f -perm -u+x -print0 | while IFS= read -r -d '' f; do
  head -c4 "$f" | grep -q ELF || continue
  ldd "$f" 2>/dev/null | awk '/=> \// {print $3} /^\t\/lib/ {print $1}'
done | sort -u | while read -r lib; do
  copy "$lib" "$(readlink -f "$lib")"
done
copy /lib/ld-linux-aarch64.so.1 "$(readlink -f /lib/ld-linux-aarch64.so.1)"

printf '== guest entry\n'
mkdir -p "$out/usr/bin"
cat > "$out/usr/bin/soma" <<WRAPPER
#!/bin/sh
export OCAMLFIND_CONF=/opt/soma/lib/findlib.conf OCAMLPATH=/opt/soma/lib
export ROCQLIB=/opt/soma/lib/coq ROCQRUNTIMELIB=/opt/soma/lib/soma-runtime
export XDG_CACHE_HOME=\${XDG_CACHE_HOME:-/tmp/soma-cache}
export SOMA_MIRAGE_PREFIX=$prefix SOMA_MIRAGE_DIR=/opt/soma-mirage
exec /opt/soma/bin/soma "\$@"
WRAPPER
chmod +x "$out/usr/bin/soma"
du -sh "$out"; du -sh "$out"/opt/* "$out"/usr "$out"/lib 2>/dev/null
