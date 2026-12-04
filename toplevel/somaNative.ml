(* Reusable native execution boundaries for Soma libraries. There is no
   project policy here: programs specify every primitive and continuation. *)
open Names

let loaded () =
  let name = DirPath.make (List.rev_map Id.of_string ["Soma"; "Native"]) in
  List.exists (DirPath.equal name) (Library.loaded_libraries ())

let extraction = {soma|
Extract Inductive Soma.Native.result => "Stdlib.result" [ "Stdlib.Ok" "Stdlib.Error" ].
Extract Inductive Soma.Native.triple => "Soma_effect.triple" [ "" ].
Extract Inductive Soma.Native.quadruple => "Soma_effect.quadruple" [ "" ].
Extract Inductive Soma.Native.quintuple => "( * )" [ "" ].
Extract Inductive Soma.Native.progress => "Soma_effect.progress"
 [ "Soma_effect.Continue" "Soma_effect.Finish" ].
Extract Inductive Soma.Native.callback => "Soma_effect.callback"
 [ "(fun _ -> failwith ""a native callback is made by New_callback"")"
   "(fun _ -> failwith ""a named callback requires a native declaration"")" ]
 "(fun _ _ _ -> failwith ""a native callback cannot be inspected"")".
Extract Inductive Soma.Native.native_handle => "Soma_effect.native_handle"
 [ "(fun _ -> failwith ""a native handle requires a native declaration"")" ]
 "(fun _ _ -> failwith ""a native handle cannot be inspected"")".
Extract Inductive Soma.Native.native_family => "Soma_effect.native_family"
 [ "(fun _ -> failwith ""a native family requires a native declaration"")" ]
 "(fun _ _ -> failwith ""a native family cannot be inspected"")".
Extract Inductive Soma.Native.vector => "Soma_effect.vector"
 [ "(fun _ _ -> failwith ""a native vector is made by Vector_of_list"")" ]
 "(fun _ _ -> failwith ""a native vector cannot be inspected"")".
Extract Inductive Soma.Native.text_buffer => "Soma_effect.text_buffer"
 [ "(fun _ -> failwith ""a native text buffer is made by New_text_buffer"")" ]
 "(fun _ _ -> failwith ""a native text buffer cannot be inspected"")".
Extract Inductive Soma.Native.table => "Soma_effect.table"
 [ "(fun _ -> failwith ""a native table is made by New_table"")" ]
 "(fun _ _ -> failwith ""a native table cannot be inspected"")".
Extract Inductive Soma.Native.program => "Soma_effect.t"
 [ "Soma_effect.return" "Soma_effect.invoke" "Soma_effect.bind"
   "Soma_effect.loop" "Soma_effect.protect" "Soma_effect.throw"
   "Soma_effect.promise_return" "Soma_effect.promise_map"
   "Soma_effect.promise_bind" "Soma_effect.promise_catch"
   "Soma_effect.promise_finally" "Soma_effect.promise_fold"
   "Soma_effect.promise_map_s" "Soma_effect.promise_fail"
   "Soma_effect.new_reference" "Soma_effect.read_reference"
   "Soma_effect.write_reference" "Soma_effect.assert_failure"
   "Soma_effect.filter" "Soma_effect.new_callback" "Soma_effect.call_callback"
   "Soma_effect.vector_of_list" "Soma_effect.vector_to_list" "Soma_effect.vector_length"
   "Soma_effect.vector_get" "Soma_effect.vector_set"
   "Soma_effect.new_text_buffer" "Soma_effect.text_buffer_append" "Soma_effect.text_buffer_char"
   "Soma_effect.text_buffer_contents" "Soma_effect.new_table" "Soma_effect.table_mem"
   "Soma_effect.table_find" "Soma_effect.table_find_opt" "Soma_effect.table_replace" "Soma_effect.table_remove"
   "Soma_effect.string_map" "Soma_effect.string_get" "Soma_effect.string_get_nat"
   "Soma_effect.word_decimal" "Soma_effect.nat_decimal" "Soma_effect.path_basename"
   "Soma_effect.path_dirname" "Soma_effect.path_concat" "Soma_effect.promise_apply"
   "Soma_effect.promise_map" "Soma_effect.promise_bind"
   "Soma_effect.new_deferred" "Soma_effect.force_deferred"
   "Soma_effect.string_substring" "Soma_effect.raise_not_found"
   "Soma_effect.string_length" "Soma_effect.vector_map"
   "Soma_effect.promise_both" "Soma_effect.raise_failure"
   "Soma_effect.new_callback2" "Soma_effect.new_callback6"
   "Soma_effect.promise_unit" "Soma_effect.promise_none"
   "Soma_effect.promise_settled" "Soma_effect.promise_pick" "Soma_effect.int64_of_int"
   "Soma_effect.raise_invalid_argument" "Soma_effect.promise_bind_borrowed" "Soma_effect.list_map" "Soma_effect.promise_map_borrowed"
   "Soma_effect.new_callback3" "Soma_effect.new_callback4" "Soma_effect.new_callback5" "Soma_effect.call_callback2" "Soma_effect.call_callback3" "Soma_effect.call_callback4" "Soma_effect.call_callback5" "Soma_effect.call_callback6" "Soma_effect.pure_callback" "Soma_effect.pure_callback2" "Soma_effect.borrowed_scope" ]
 "(fun _ _ -> failwith ""a native program cannot be inspected"")".
Extract Inductive Soma.Native.entry => "Soma_effect.entry"
 [ "Soma_effect.export" ]
 "(fun _ _ -> failwith ""a native entry cannot be inspected"")".
Extract Inductive Soma.Native.callback_group => "Soma_effect.entry"
 [ "(fun (before, next) -> let value = before () in next value)"
   "(fun (left, right, next) ->
       let rec first argument = left first second argument ()
       and second argument = right first second argument () in
       next first second ())"
   "(fun (left, right, next) ->
       let rec first a b c d = left first second a b c d ()
       and second a b c d = right first second a b c d () in
       next first second ())" ]
 "(fun _ _ -> failwith ""a native callback group cannot be inspected"")".
Extract Inductive Soma.Native.function_group => "Soma_effect.entry"
 [ "(fun (before, next) -> let value = before () in next value)"
   "(fun (left, right, next) ->
       let rec first a b c = left first second a b c
       and second a b c = right first second a b c in
       next first second)" ]
 "(fun _ _ -> failwith ""a native function group cannot be inspected"")".
Extract Inductive Soma.Native.preparation => "Soma_effect.entry"
 [ "(fun (before, next) -> let value = before () in next value)" ]
 "(fun _ _ -> failwith ""a native preparation cannot be inspected"")".
Extract Inductive Soma.Native.function_knot => "Soma_effect.entry"
 [ "(fun (prepare, body1, body2, body3, body4, body5, next) ->
       let environment = ref None in
       let current () = match !environment with Some value -> value
         | None -> invalid_arg ""recursive functions cannot run during preparation"" in
       let rec first a b c d = body1 (current ()) a b c d
       and second a b c d = body2 (current ()) a b c d
       and third a b c d = body3 (current ()) a b c d
       and fourth a b c d = body4 (current ()) a b c d
       and fifth a b c d = body5 (current ()) a b c d in
       let value = prepare first second third fourth fifth in
       environment := Some value;
       next value)" ]
 "(fun _ _ -> failwith ""a native function knot cannot be inspected"")".
Extract Inlined Constant Soma.Native.lexical_callback2 =>
 "(fun body () -> fun a b -> body a b ())".
Extract Inlined Constant Soma.Native.lexical_callback3 =>
 "(fun body () -> fun a b c -> body a b c ())".
Extract Inlined Constant Soma.Native.lexical_callback5 =>
 "(fun body () -> fun a b c d e -> body a b c d e ())".
Extract Inlined Constant Soma.Native.lexical_callback6 =>
 "(fun body () -> fun a b c d e f -> body a b c d e f ())".
Extract Constant Soma.Native.opaque => "Sys.opaque_identity".
Extract Constant Soma.Native.ordinary => "Fun.id".
Extract Constant Soma.Native.loop_then => "Soma_effect.loop_then".
(* Inline this lowering only in consumers. Existing consumers keep the same
   shared runtime artifact and do not gain an unused loop helper. *)
Extract Constant Soma.Native.loop_values =>
 "(fun step finish initial () -> let rec loop state = match finish state with None -> loop (step state) | Some result -> result in loop initial)".
Extract Constant Soma.Native.loop_values_then =>
 "(let[@inline never] run step finish next initial =
     let rec loop state = match finish state with
       | None -> loop (step state)
       | Some result -> next result ()
     in loop initial
   in fun step finish initial next () -> run step finish next initial)".
Extract Constant Soma.Native.call_then => "Soma_effect.call_then".
Extract Constant Soma.Native.tail_invoke => "Soma_effect.tail_invoke".
Extract Constant Soma.Native.word_length => "String.length".
Extract Constant Soma.Native.checked_byte => "(fun text index -> String.unsafe_get text index)".
Extract Constant Soma.Native.checked_substring => "(fun text start size -> String.sub text start size)".
Extract Constant Soma.Native.direct_nat_cases => "(fun value -> value)".
Extract Constant Soma.Native.vector_size => "Array.length".
Extract Constant Soma.Native.vector_word_size => "Array.length".
|soma}

let ml = {soma|(* Generated by Soma: shared execution primitives for native libraries. *)
type 'a t = unit -> 'a
type 'a entry = 'a
type ('a, 'b) callback = 'a -> 'b
type ('a, 'b, 'c) triple = 'a * 'b * 'c
type ('a, 'b, 'c, 'd) quadruple = 'a * 'b * 'c * 'd
type native_handle = unit
type 'a native_family = unit
type 'a vector = 'a array
type text_buffer = Buffer.t
type ('k, 'v) table = ('k, 'v) Hashtbl.t
type ('s, 'a) progress = Continue of 's | Finish of 'a
let return value () = value
(* Fully enter a worker before the provider call. A partially applied thunk
   otherwise shares its closure environment with the still-live continuation,
   retaining the provider through callbacks it tailcalls. *)
let[@inline never] run_invoke primitive next = let value = primitive () in next value ()
let invoke (primitive, next) () = run_invoke primitive next
let tail_invoke primitive () = primitive ()
let bind (before, next) () = let value = before () in next value ()
let[@inline never] run_borrowed_scope _owner before next =
  let value = before () in next value ()
let borrowed_scope (owner, before, next) () = run_borrowed_scope owner before next
let[@inline never] run_call_then body argument next =
  let value = body argument in next value ()
let call_then body argument next () = run_call_then body argument next
let loop (step, initial) () =
  let rec advance state = match step state () with
    | Continue state -> advance state
    | Finish value -> value in
  advance initial
(* Fully enter the worker before constructing its recursive closure; only
   step/next remain captured, and the initial input can be consumed. *)
let[@inline never] run_loop_then step next initial =
  let rec advance state = match step state () with
    | Continue state -> advance state
    | Finish value -> next value () in
  advance initial
let loop_then step initial next () = run_loop_then step next initial
let protect (body, recover) () = try body () with error -> recover error ()
let throw error () = raise error
let export body = body ()
let promise_return value () = Lwt.return value
let[@inline never] run_map body next = let pending = body () in Lwt.map next pending
let promise_map (body, next) () = run_map body next
let[@inline never] run_map_borrowed _owner body next =
  let pending = body () in Lwt.map next pending
let promise_map_borrowed (owner, body, next) () = run_map_borrowed owner body next
let[@inline never] run_bind body next = let pending = body () in Lwt.bind pending next
let promise_bind (body, next) () = run_bind body next
(* Match a direct provider/bind call's argument frame. The owner has no
   logical use: native liveness drops it, while bytecode keeps the incoming
   argument slot through the provider call and releases it at the bind. *)
let[@inline never] run_bind_borrowed _owner body next =
  let pending = body () in Lwt.bind pending next
let promise_bind_borrowed (owner, body, next) () = run_bind_borrowed owner body next
let promise_catch (body, recover) () = Lwt.catch body recover
let promise_finally (body, cleanup) () = Lwt.finalize body cleanup
let promise_fold (step, initial, items) () = Lwt_list.fold_left_s step initial items
let promise_map_s (step, items) () = Lwt_list.map_s step items
let promise_fail error () = Lwt.fail error
let promise_both (left, right) () = Lwt.both left right
let raise_failure message () = failwith message
let new_reference value () = ref value
let read_reference location () = !location
let write_reference (location, value) () = location := value
(* The caller may supply a shared literal location block. Borrow that exact
   tuple instead of allocating a reconstructed diagnostic on every raise. *)
let assert_failure diagnostic () = raise (Assert_failure diagnostic)
(* Tailcall the list primitive after unpacking the effect, so its original
   input spine is not pinned while the primitive consumes it. *)
let[@inline never] run_filter predicate items = List.filter predicate items
let filter (predicate, items) () = run_filter predicate items
let[@inline never] run_list_map mapper items = List.map mapper items
let list_map (mapper, items) () = run_list_map mapper items
let promise_unit () = Lwt.return_unit
let promise_none () = Lwt.return_none
let promise_settled pending () =
  match Lwt.state pending with Lwt.Sleep -> false | Lwt.Return _ | Lwt.Fail _ -> true
let promise_pick pending () = Lwt.pick pending
let int64_of_int value () = Int64.of_int value
let raise_invalid_argument message () = invalid_arg message
let pure_callback body () = body
let pure_callback2 body () = body
let new_callback body () =
  let rec self argument = export (body self argument) in self
let new_callback2 body () =
  let rec self a b = export (body self a b) in self
let new_callback6 body () =
  let rec self a b c d e f = export (body self a b c d e f) in self
let[@inline never] run_callback body argument = body argument
let call_callback (body, argument) () = run_callback body argument
let new_callback3 body () =
  let rec self a b c = export (body self a b c) in self
let new_callback4 body () =
  let rec self a b c d = export (body self a b c d) in self
let new_callback5 body () =
  let rec self a b c d e = export (body self a b c d e) in self
let[@inline never] run_callback2 body a b = body a b
let call_callback2 (body, a, b) () = run_callback2 body a b
let[@inline never] run_callback3 body a b c = body a b c
let call_callback3 (body, a, b, c) () = run_callback3 body a b c
let[@inline never] run_callback4 body a b c d = body a b c d
let call_callback4 (body, a, b, c, d) () = run_callback4 body a b c d
let[@inline never] run_callback5 body a b c d e = body a b c d e
let call_callback5 (body, a, b, c, d, e) () = run_callback5 body a b c d e
let[@inline never] run_callback6 body a b c d e f = body a b c d e f
let call_callback6 (body, a, b, c, d, e, f) () = run_callback6 body a b c d e f
let vector_of_list items () = Array.of_list items
let vector_to_list items () = Array.to_list items
let vector_length items () = Array.length items
let vector_get (items, index) () = Array.get items index
let vector_set (items, index, value) () = Array.set items index value
let new_text_buffer capacity () = Buffer.create capacity
let text_buffer_append (buffer, text) () = Buffer.add_string buffer text
let text_buffer_char (buffer, character) () = Buffer.add_char buffer character
let text_buffer_contents buffer () = Buffer.contents buffer
let new_table capacity () = Hashtbl.create capacity
let table_mem (entries, key) () = Hashtbl.mem entries key
let table_find (entries, key) () = Hashtbl.find entries key
let table_find_opt (entries, key) () = Hashtbl.find_opt entries key
let table_replace (entries, key, value) () = Hashtbl.replace entries key value
let table_remove (entries, key) () = Hashtbl.remove entries key
let[@inline never] run_string_map mapper text = String.map mapper text
let string_map (mapper, text) () = run_string_map mapper text
let string_get (text, index) () = String.get text index
let string_get_nat (text, index) () = String.get text index
let word_decimal value () = string_of_int value
let nat_decimal value () = string_of_int value
let path_basename path () = Filename.basename path
let path_dirname path () = Filename.dirname path
let path_concat (directory, file) () = Filename.concat directory file
let promise_apply body () = Lwt.apply body ()
let new_deferred body () = lazy (body ())
let force_deferred body () = Lazy.force body
let string_substring (text, offset, count) () = String.sub text offset count
let raise_not_found () = raise Not_found
let string_length text () = String.length text
(* Enter a fully applied worker before Array.map. The effect's unpacked
   argument tuple must not pin an extra input/mapper root through callbacks. *)
let[@inline never] run_vector_map mapper items = Array.map mapper items
let vector_map (mapper, items) () = run_vector_map mapper items
|soma}
