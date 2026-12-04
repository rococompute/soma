#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
export PATH="${BIN:-$root/_build/install/default/bin}:$PATH"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
cat >main.soma <<'SOMA'
From Soma Require Import Native.
Definition delayed (f g : Native.callback bool bool) v :=
  Native.Bind (Native.Call_callback f v) (fun x =>
  Native.Bind (Native.Call_callback g x) (fun y => Native.Return (x,y))).
Definition eager_argument (f : Native.callback bool bool) (arg : unit -> bool) :=
  Native.Bind (Native.Call_callback f (arg tt)) (fun x => Native.Return x).
Definition run (f g : Native.callback bool bool) v := Native.Export (delayed f g v).
Definition main := (delayed,eager_argument,run).
SOMA
soma extract main.soma -no-soma-prelude -o native
cd native
cat >check.ml <<'ML'
let () =
  let calls = ref [] in
  let f x = calls := "f" :: !calls; not x in
  let g x = calls := "g" :: !calls; not x in
  let pending = Prog.delayed f g true in
  assert (!calls = []);
  assert (pending () = (false,true));
  assert (pending () = (false,true));
  assert (Prog.run f g false = (true,false));
  assert (List.rev !calls = ["f";"g";"f";"g";"f";"g"]);
  calls := [];
  let pending = Prog.eager_argument f (fun () -> calls := ["arg"]; true) in
  assert (!calls = ["arg"]);
  assert (not (pending ()));
  assert (!calls = ["f";"arg"]);
  let token = Failure "callback" in
  try ignore (Prog.run (fun _ -> raise token) (fun _ -> assert false) true);
      assert false
  with e -> assert (e == token)
ML
for backend in ocamlc ocamlopt; do
  ocamlfind "$backend" -w -20 -package lwt -linkpkg soma_nat.ml soma_effect.ml soma_handles.ml uint63.ml soma_word64.ml float64.ml prog.mli prog.ml check.ml -o check
  ./check
done
