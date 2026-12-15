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
rm -rf "$out"
mkdir -p "$out"
prefix=$(opam var --switch=mirage prefix)
soma_lib=$(opam var --switch=soma lib)

copy() { # copy PATH... into the overlay, keeping their absolute paths
  for path in "$@"; do cp -a --parents "$path" "$out"; done
}

printf '== image switch %s\n' "$prefix"
copy "$prefix"
rm -rf "$out$prefix"/{doc,man,share/doc,.opam-switch/sources,.opam-switch/backup,.opam-switch/build}

# The guest uses a fixed switch prefix. Avoid the wrapper's realpath/xargs
# pipeline during assembly and linking.
for wrapper in "$out$prefix"/bin/*-solo5-none-static-{cc,ld,objcopy}; do
  sed -i "s@\$(realpath \$0 | xargs dirname)/\.\.@$prefix@g" "$wrapper"
done

printf '== configured projects\n'
copy /opt/soma-mirage
rm -f "$out"/opt/soma-mirage/*/build.log
for configured in /opt/soma-mirage/*/dune-project; do
  project=${configured%/dune-project}
  PATH="$prefix/bin:$PATH" python3 /in/guest-build.py "$project" "$out$project"
done
# Ship compiled dependencies, but require the guest to link the final program.
find "$out/opt/soma-mirage" -type f \( -name '*.hvt' -o -path '*/_build/solo5/main.exe' \) -delete

printf '== soma\n'
src=/opt/soma-src/_build/install/default
mkdir -p "$out/opt/soma/bin" "$out/opt/soma/lib"
cp -L "$src/bin/soma" "$out/opt/soma/bin/"
for from in "$(/usr/bin/ocamlc -where)" "$soma_lib" "$src/lib"; do
  (cd "$from" && find . \( -type f -o -type l \) \
    \( -name META -o -name 'META.*' -o -name '*.cmxs' -o -name '*.vo' -o -name rocqworker \) \
    ! -path './soma-core/*' -exec cp -L --parents -t "$out/opt/soma/lib" {} +)
done
test -f "$out/opt/soma/lib/soma-runtime/plugins/ltac/ltac_plugin.cmxs"
test -f "$out/opt/soma/lib/coq/theories/Init/Prelude.vo"
printf '%s\n' 'path="/opt/soma/lib"' 'destdir="/opt/soma/lib"' > "$out/opt/soma/lib/findlib.conf"

# What an agent in the guest reads first: /opt/soma-builder/AGENTS.md, and
# the language guide and examples of the same Soma revision.
mkdir -p "$out/opt/soma/doc" "$out/opt/soma-builder"
tar -xf /in/soma.tar -C "$out/opt/soma/doc" README.md GRADUAL.md examples
cp /in/AGENTS.md "$out/opt/soma-builder/AGENTS.md"

printf '== Debian programs\n'
programs="/usr/bin/make /bin/sh /bin/bash /usr/bin/gcc /usr/bin/cc /usr/bin/as /usr/bin/ld /usr/bin/ld.bfd \
  /usr/bin/ar /usr/bin/ranlib /usr/bin/objcopy /usr/bin/nm /usr/bin/strip /usr/bin/readelf \
  /usr/bin/cmp /usr/bin/cp /usr/bin/mv /usr/bin/rm /usr/bin/mkdir /usr/bin/cat /usr/bin/sed /usr/bin/env \
  /usr/bin/uname /usr/bin/tr /usr/bin/dirname /usr/bin/basename"
# Debian merges /bin and /lib into /usr; the guest has separate trees.
# Install the requested runtime pathname even when an ancestor is a symlink.
copy_runtime() { install -D -p -m "$(stat -Lc %a "$1")" "$(readlink -f "$1")" "$out$1"; }
for p in $programs; do copy_runtime "$p"; done
# gcc's own programs, specs, crt objects, headers and libgcc
copy /usr/lib/gcc /usr/libexec/gcc 2>/dev/null || copy /usr/lib/gcc
copy /usr/include /usr/lib/aarch64-linux-gnu/crt1.o /usr/lib/aarch64-linux-gnu/crti.o \
  /usr/lib/aarch64-linux-gnu/crtn.o /usr/lib/aarch64-linux-gnu/Scrt1.o \
  /usr/lib/aarch64-linux-gnu/libc.so /usr/lib/aarch64-linux-gnu/libc_nonshared.a
copy_runtime /usr/lib/aarch64-linux-gnu/libgcc_s.so.1
# Debian's multiarch asm headers link into the linux-libc-dev UAPI tree.
if [ -d /usr/lib/linux/uapi ]; then copy /usr/lib/linux/uapi; fi
test -r "$out/usr/include/$(gcc -print-multiarch)/asm/socket.h"
gcc_triple_bin=$(ls -d /usr/bin/aarch64-linux-gnu-* 2>/dev/null || true)
for p in $gcc_triple_bin; do copy "$p" "$(readlink -f "$p")"; done

printf '== shared libraries\n'
find "$out" -type f -perm -u+x -print0 | while IFS= read -r -d '' f; do
  head -c4 "$f" | grep -q ELF || continue
  { ldd "$f" 2>/dev/null || true; } | awk '/=> \// {print $3} /^\t\/lib/ {print $1}'
done | sort -u | while read -r lib; do
  copy_runtime "$lib"
done
copy_runtime /lib/ld-linux-aarch64.so.1
# Kykeon's guests run with LANG=C.UTF-8; without glibc's C.utf8 locale,
# bash warns "setlocale: LC_ALL: cannot change locale" on every command.
if [ -d /usr/lib/locale/C.utf8 ]; then copy /usr/lib/locale/C.utf8; fi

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
