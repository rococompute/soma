(************************************************************************)
(*         *      The Rocq Prover / The Rocq Development Team           *)
(*  v      *         Copyright INRIA, CNRS and contributors             *)
(* <O___,, * (see version control and CREDITS file for authors & dates) *)
(*   \VV/  **************************************************************)
(*    //   *    This file is distributed under the terms of the         *)
(*         *     GNU Lesser General Public License Version 2.1          *)
(*         *     (see LICENSE file for the text of the license)         *)
(************************************************************************)

(*s Production of Ocaml syntax. *)

open Pp
open CErrors
open Util
open Names
open ModPath
open Table
open Miniml
open Mlutil
open Modutil
open Common


(*s Some utility functions. *)

let pp_tvar id = str ("'" ^ Id.to_string id)

let pp_abst = function
  | [] -> mt ()
  | l  ->
      str "fun " ++ prlist_with_sep (fun () -> str " ") Id.print l ++
      str " ->" ++ spc ()

let pp_parameters l =
  (pp_boxed_tuple pp_tvar l ++ space_if (not (List.is_empty l)))

let pp_string_parameters l =
  (pp_boxed_tuple str l ++ space_if (not (List.is_empty l)))

let pp_letin pat def body =
  let fstline = str "let " ++ pat ++ str " =" ++ spc () ++ def in
  hv 0 (hv 0 (hov 2 fstline ++ spc () ++ str "in") ++ spc () ++ hov 0 body)

(*s Ocaml renaming issues. *)

let keywords =
  List.fold_right (fun s -> Id.Set.add (Id.of_string s))
  [ "and"; "as"; "assert"; "begin"; "class"; "constraint"; "do"; "done";
    "downto"; "effect"; "else"; "end"; "exception"; "external"; "false";
    "for"; "fun"; "function"; "functor"; "if"; "in"; "include";
    "inherit"; "initializer"; "lazy"; "let"; "match"; "method";
    "module"; "mutable"; "new"; "nonrec"; "object"; "of"; "open"; "or";
    "parser"; "private"; "rec"; "sig"; "struct"; "then"; "to"; "true";
    "try"; "type"; "val"; "virtual"; "when"; "while"; "with"; "mod";
    "land"; "lor"; "lxor"; "lsl"; "lsr"; "asr" ; "unit" ; "_" ; "__";
    "Gradual_rt"; shared_gradual_runtime_module;
    "Soma_shared_dependency_requires_reextraction" ]
  Id.Set.empty

(* Note: do not shorten [str "foo" ++ fnl ()] into [str "foo\n"],
   the '\n' character interacts badly with the Format boxing mechanism *)

let pp_open table dp = str ("open "^ string_of_modfile (State.get_table table) dp) ++ fnl ()

let pp_comment s = str "(* " ++ hov 0 s ++ str " *)"

let pp_header_comment = function
  | None -> mt ()
  | Some com -> pp_comment com ++ fnl2 ()

let then_nl pp = if Pp.ismt pp then mt () else pp ++ fnl ()

let pp_tdummy usf =
  if usf.tdummy || usf.tunknown then str "type __ = Obj.t" ++ fnl () else mt ()

let pp_mldummy usf =
  if usf.mldummy then
    str "let __ = let rec f _ = Obj.repr f in Obj.repr f" ++ fnl ()
  else mt ()

(* The runtime of gradual casts (gradual_rt.ml), printed line by line since
   '\n' interacts badly with Format boxes. *)
let pp_gradual_rt table usf =
  if usf.gradual_rt then
    if State.get_modular table then
      str ("module Gradual_rt = " ^ shared_gradual_runtime_module) ++ fnl ()
    else
    let lines = String.split_on_char '\n' Gradual_rt_source.source in
    str "module Gradual_rt = struct" ++ fnl () ++
    prlist (fun l -> str l ++ fnl ()) lines ++
    str "end" ++ fnl ()
  else mt ()

let pp_shared_dependency_checks table usf =
  let used_modules = Common.used_libraries table in
  if not (State.get_modular table && usf.gradual_rt) || DirPath.Set.is_empty used_modules then mt () else
  str "(* Re-extract dependencies with Separate Extraction or Recursive Extraction Library under Gradual. *)" ++ fnl () ++
  str "module type Soma_shared_dependency_requires_reextraction = sig" ++ fnl () ++
  str "  module Gradual_rt : sig val shared_runtime_token : unit Stdlib.ref end" ++ fnl () ++
  str "end" ++ fnl () ++
  prlist (fun dir ->
      let name = Common.pp_module table (MPfile dir) in
      str ("module _ : Soma_shared_dependency_requires_reextraction = " ^ name) ++ fnl () ++
      str ("let () = if Stdlib.( != ) " ^ name ^ ".Gradual_rt.shared_runtime_token Gradual_rt.shared_runtime_token then") ++ fnl () ++
      str ("  Stdlib.failwith " ^ Printf.sprintf "%S"
          ("Shared gradual runtime mismatch for " ^ name ^
           ": re-extract dependencies with Separate Extraction or Recursive Extraction Library.")) ++ fnl ())
    (DirPath.Set.elements used_modules)

let preamble table _ comment used_modules usf =
  pp_header_comment comment ++
  then_nl (prlist (fun o -> pp_open table o) (DirPath.Set.elements used_modules)) ++
  then_nl (pp_tdummy usf ++ pp_mldummy usf) ++
  then_nl (pp_gradual_rt table usf) ++
  then_nl (pp_shared_dependency_checks table usf)

let pp_gradual_rt_sig table usf =
  if usf.gradual_rt then
    if State.get_modular table then
      str ("module Gradual_rt = " ^ shared_gradual_runtime_module) ++ fnl ()
    else
    str "module Gradual_rt : sig" ++ fnl () ++
    str "  exception Cast_error of string" ++ fnl () ++
    str "  exception Unknown_term of string" ++ fnl () ++
    str "  val check : 'a -> 'a" ++ fnl () ++
    str "  val force : 'a -> 'a" ++ fnl () ++
    str "  val is_unknown : 'a -> bool" ++ fnl () ++
    str "  val is_error : 'a -> bool" ++ fnl () ++
    str "end" ++ fnl ()
  else mt ()

let sig_preamble table _ comment used_modules usf =
  pp_header_comment comment ++
  then_nl (prlist (fun o -> pp_open table o) (DirPath.Set.elements used_modules)) ++
  then_nl (pp_tdummy usf) ++
  then_nl (pp_gradual_rt_sig table usf)

(*s The pretty-printer for Ocaml syntax*)

(* Beware of the side-effects of [pp_global] and [pp_modname].
   They are used to update table of content for modules. Many [let]
   below should not be altered since they force evaluation order.
*)

let str_global_with_key table k key r =
  if is_inline_custom r then find_custom r else Common.pp_global_with_key table k key r

let str_global table k r = str_global_with_key table k (repr_of_r r) r

let pp_global_with_key table k key r = str (str_global_with_key table k key r)

let pp_global table k r = str (str_global table k r)

let pp_global_name table k r = str (Common.pp_global table k r)

let pp_modname table mp = str (Common.pp_module table mp)

(* Brands use ordinary OCaml object identity, exported alongside each
   informative inductive. The backend prefix is reserved by Common's name
   mangler. Qualifying through the type's own renamed path also handles
   functor parameters/results and module aliases without static string IDs. *)
let brand_name name =
  match String.rindex_opt name '.' with
  | None -> "__soma_brand_" ^ name
  | Some i -> String.sub name 0 (i + 1) ^ "__soma_brand_" ^
      String.sub name (i + 1) (String.length name - i - 1)

let pp_brand table r = str (brand_name (Common.pp_global table Type r))

(* grammar from OCaml 4.06 manual, "Prefix and infix symbols" *)

let infix_symbols =
  ['=' ; '<' ; '>' ; '@' ; '^' ; ';' ; '&' ; '+' ; '-' ; '*' ; '/' ; '$' ; '%' ]
let operator_chars =
  [ '!' ; '$' ; '%' ; '&' ; '*' ; '+' ; '-' ; '.' ; '/' ; ':' ; '<' ; '=' ; '>' ; '?' ; '@' ; '^' ; '|' ; '~' ]

(* infix ops in OCaml, but disallowed by preceding grammar *)

let builtin_infixes =
  [ "::" ; "," ]

let substring_all_opchars s start stop =
  let rec check_char i =
    if i >= stop then true
    else
      List.mem s.[i] operator_chars && check_char (i+1)
  in
  check_char start

let is_infix r =
  is_inline_custom r &&
  (let s = find_custom r in
   let len = String.length s in
   len >= 3 &&
   (* parenthesized *)
   (s.[0] == '(' && s.[len-1] == ')' &&
      let inparens = String.trim (String.sub s 1 (len - 2)) in
      let inparens_len = String.length inparens in
      (* either, begins with infix symbol, any remainder is all operator chars *)
      (List.mem inparens.[0] infix_symbols && substring_all_opchars inparens 1 inparens_len) ||
      (* or, starts with #, at least one more char, all are operator chars *)
      (inparens.[0] == '#' && inparens_len >= 2 && substring_all_opchars inparens 1 inparens_len) ||
      (* or, is an OCaml built-in infix *)
      (List.mem inparens builtin_infixes)))

let get_infix r =
  let s = find_custom r in
  String.sub s 1 (String.length s - 2)

let get_ind r = let open GlobRef in match r.glob with
  | IndRef _ -> r
  | ConstructRef (ind,_) -> { glob = IndRef ind; inst = r.inst }
  | _ -> assert false

let kn_of_ind r = let open GlobRef in match r.glob with
  | IndRef (kn,_) -> MutInd.user kn
  | _ -> assert false

let pp_one_field table r i = function
  | Some r' -> pp_global_with_key table Term (kn_of_ind (get_ind r)) r'
  | None -> pp_global table Type (get_ind r) ++ str "__" ++ int i

let pp_field table r fields i = pp_one_field table r i (List.nth fields i)

let pp_fields table r fields = List.map_i (pp_one_field table r) 0 fields

(*s Pretty-printing of types. [par] is a boolean indicating whether parentheses
    are needed or not. *)

let pp_type table par vl t =
  let rec pp_rec par = function
    | Tmeta _ | Tvar' _ | Taxiom -> assert false
    | Tvar i -> (try pp_tvar (List.nth vl (pred i))
                 with Failure _ -> (str "'a" ++ int i))
    | Tglob (r,([_;_;_;_;_] as fields))
        when Rocqlib.check_ref "soma.native.quintuple" r.glob &&
             is_inline_custom r && String.equal (find_custom r) "( * )" ->
        pp_par par (prlist_with_sep (fun () -> str " * ") (pp_rec true) fields)
    | Tglob (r,[a1;a2]) when is_infix r ->
        pp_par par (pp_rec true a1 ++ str (get_infix r) ++ pp_rec true a2)
    | Tglob (r,[]) -> pp_global table Type r
    | Tglob (gr,l)
        when not (keep_singleton ()) && Rocqlib.check_ref sig_type_name gr.glob ->
        pp_tuple_light pp_rec l
    | Tglob (r,l) ->
        pp_tuple_light pp_rec l ++ spc () ++ pp_global table Type r
    | Tarr (t1,t2) ->
        pp_par par
          (pp_rec true t1 ++ spc () ++ str "->" ++ spc () ++ pp_rec false t2)
    | Tdummy _ -> str "__"
    | Tunknown -> str "__"
  in
  hov 0 (pp_rec par t)

(*s Pretty-printing of expressions. [par] indicates whether
    parentheses are needed or not. [env] is the list of names for the
    de Bruijn variables. [args] is the list of collected arguments
    (already pretty-printed). *)

let is_bool_patt p s =
  try
    let r = match p with
      | Pusual r -> r
      | Pcons (r,[]) -> r
      | _ -> raise Not_found
    in
    String.equal (find_custom r) s
  with Not_found -> false


let is_ifthenelse = function
  | [|([],p1,_);([],p2,_)|] -> is_bool_patt p1 "true" && is_bool_patt p2 "false"
  | _ -> false

let expr_needs_par = function
  | MLlam _  -> true
  | MLcase (_,_,[|_|]) -> false
  | MLcase (_,_,pv) -> not (is_ifthenelse pv)
  | MLif _ -> true
  | _        -> false

(* Under the exact standard nat-to-int mapping, a closed constructor spine
   is a machine integer literal. Leaving it as succ calls prevents bytecode
   from sharing otherwise constant tuples (notably assertion locations).
   Other inductives and user-provided constructor mappings stay untouched. *)
let native_nat_literal expression =
  let rec count value = function
    | MLcons (_, r, []) when Rocqlib.check_ref "num.nat.O" r.glob &&
        String.equal (find_custom r) "0" &&
        String.equal (find_custom (get_ind r)) "int" -> Some value
    | MLcons (_, r, [next]) when Rocqlib.check_ref "num.nat.S" r.glob &&
        String.equal (find_custom r) "Stdlib.Int.succ" &&
        String.equal (find_custom (get_ind r)) "int" -> count (value + 1) next
    | _ -> None
  in
  if not (Rocqlib.has_ref "num.nat.O" && Rocqlib.has_ref "num.nat.S") then None
  else try count 0 expression with Not_found -> None

(* Lower literal or global bodies lexically. For other expressions the
   standard custom mapping evaluates the callback's body at creation time. *)
let lexical_callback_arity r =
  if not (is_inline_custom r) then None else
  List.find_map (fun arity ->
      let key = "soma.native.lexical_callback" ^ string_of_int arity in
      if Rocqlib.has_ref key && Rocqlib.check_ref key r.glob then Some arity else None)
    [2; 3; 5; 6]

(* Explicit Source scope only: avoid allocating nat eliminator handlers while
   retaining the actual checked branch bodies. The guards intentionally match
   the complete standard realization, never a user's custom eliminator. *)
let direct_nat_case_scope = ref false

let direct_nat_case_annotation r =
  let key = "soma.native.direct_nat_cases" in
  Rocqlib.has_ref key && Rocqlib.check_ref key r.glob && is_custom r &&
  String.equal (find_custom r) "(fun value -> value)"

let standard_native_nat_case branches =
  let matches key constructor target =
    Rocqlib.has_ref key && Rocqlib.check_ref key constructor.glob &&
    String.equal (find_custom constructor) target &&
    String.equal (find_custom (get_ind constructor)) "int" in
  try match branches with
  | [| ([], Pusual zero, _); ([_], Pusual successor, _) |] ->
      matches "num.nat.O" zero "0" && matches "num.nat.S" successor "Stdlib.Int.succ" &&
      String.equal (find_custom_match branches)
        "(fun fO fS n -> if n=0 then fO () else fS (n-1))"
  | _ -> false
  with Not_found -> false

(* A callback and its argument can be loaded at execution time when both
   are already values. Preserve construction-time evaluation otherwise. *)
let rec native_bound_value = function
  | MLrel _ -> true
  | MLglob r -> not (is_inline_custom r)
  | MLcons (_, r, []) ->
    Rocqlib.has_ref "core.unit.tt" && Rocqlib.check_ref "core.unit.tt" r.glob &&
    is_custom r && String.equal (find_custom r) "()"
  | MLmagic term -> native_bound_value term
  | _ -> false

let native_effect_constructor r runtime =
  let ind = get_ind r in
  Rocqlib.has_ref "soma.native.program" &&
  Rocqlib.check_ref "soma.native.program" ind.glob &&
  is_custom r && String.equal (find_custom r) runtime &&
  is_custom ind && String.equal (find_custom ind) "Soma_effect.t"

let native_callback_bind = function
  | MLcons (_, bind, [MLcons (_, call, [fn; arg]); MLlam (name, next)])
    when native_effect_constructor bind "Soma_effect.bind" &&
         native_effect_constructor call "Soma_effect.call_callback" &&
         native_bound_value fn && native_bound_value arg ->
    Some (fn, arg, name, next)
  | _ -> None

let rec pp_expr table par env args =
  let apply st = pp_apply st par args
  and apply2 st = pp_apply2 st par args in
  function
    | MLrel n ->
        let id = get_db_name n env in
        (* Try to survive to the occurrence of a Dummy rel.
           TODO: we should get rid of this hack (cf. #592) *)
        let id = if Id.equal id dummy_name then Id.of_string "__" else id in
        apply (Id.print id)
    | MLapp (MLglob r, [body]) when direct_nat_case_annotation r ->
        let previous = !direct_nat_case_scope in
        direct_nat_case_scope := true;
        Fun.protect ~finally:(fun () -> direct_nat_case_scope := previous)
          (fun () -> pp_expr table par env args body)
    | MLapp (((MLglob r | MLmagic (MLglob r)) as head), [body])
        when Option.has_some (lexical_callback_arity r) ->
        let arity = Option.get (lexical_callback_arity r) in
        let thunk = str "fun () -> " in
        let execute = str "()" in
        let emit callback =
          let program = thunk ++ callback in
          match head with
          | MLmagic _ -> apply2 (str "Obj.magic (" ++ program ++ str ")")
          | _ -> apply2 program in
        let fallback () =
          pp_expr table par env (pp_expr table true env [] body :: args) head in
        (match body with
         | MLlam _ ->
             let binders, residual = collect_lams body in
             if List.length binders <> arity then fallback () else
             let names, body_env = push_vars (List.map id_of_mlid binders) env in
             emit (pp_abst (List.rev names) ++
               pp_apply2 (pp_expr table false body_env [] residual) true [execute])
         | (MLglob body_ref | MLmagic (MLglob body_ref)) when not (is_inline_custom body_ref) ->
             let binders = List.init arity (fun i -> Id.of_string ("argument" ^ string_of_int i)) in
             let names, body_env = push_vars binders env in
             emit (pp_abst names ++
               pp_expr table false body_env (List.map Id.print names @ [execute]) body)
         | _ -> fallback ())
    | MLapp (f,args') ->
        let stl = List.map (pp_expr table true env []) args' in
        pp_expr table par env (stl @ args) f
    | MLlam _ as a ->
        let fl,a' = collect_lams a in
        let fl = List.map id_of_mlid fl in
        let fl,env' = push_vars fl env in
        let st = pp_abst (List.rev fl) ++ pp_expr table false env' [] a' in
        apply2 st
    | MLletin (id,a1,a2) ->
        let i,env' = push_vars [id_of_mlid id] env in
        let pp_id = Id.print (List.hd i)
        and pp_a1 = pp_expr table false env [] a1
        and pp_a2 = pp_expr table (not par && expr_needs_par a2) env' [] a2 in
        hv 0 (apply2 (pp_letin pp_id pp_a1 pp_a2))
    | MLglob r -> apply (pp_global table Term r)
    | MLbrand r -> apply (pp_brand table r)
    | MLfix (i,ids,defs) ->
        let ids',env' = push_vars (List.rev (Array.to_list ids)) env in
        pp_fix table par env' i (Array.of_list (List.rev ids'),defs) args
    | MLexn s ->
        (* An [MLexn] may be applied, but I don't really care. *)
        pp_par par (str "assert false" ++ spc () ++ str ("(* "^s^" *)"))
    | MLdummy k ->
        (* An [MLdummy] may be applied, but I don't really care. *)
        (match msg_of_implicit k with
         | "" -> str "__"
         | s -> str "__" ++ spc () ++ str ("(* "^s^" *)"))
    | MLmagic a ->
        pp_apply (str "Obj.magic") par (pp_expr table true env [] a :: args)
    | MLaxiom s ->
        pp_par par (str "failwith \"AXIOM TO BE REALIZED (" ++ str s ++ str ")\"")
    | MLraw s -> pp_apply (str s) par args
    | MLif (c, a, b) ->
        let pp = pp_expr table false env [] in
        apply2 (hv 0 (hov 2 (str "if" ++ spc () ++ pp c) ++ spc () ++
                      hov 2 (str "then" ++ spc () ++ pp a) ++ spc () ++
                      hov 2 (str "else" ++ spc () ++ pp b)))
    | MLcons (_, export, [body])
      when Rocqlib.has_ref "soma.native.entry" &&
           Rocqlib.check_ref "soma.native.entry" (get_ind export).glob &&
           is_custom export && String.equal (find_custom export) "Soma_effect.export" &&
           is_custom (get_ind export) && String.equal (find_custom (get_ind export)) "Soma_effect.entry" ->
        apply2 (pp_callback_sequence table env body)
    | MLcons _ as term when Option.has_some (native_callback_bind term) ->
        (* Fuse adjacent callback binds into ordinary ordered local bindings.
           The resulting program remains a thunk until its caller runs it. *)
        apply2 (str "fun () -> " ++ pp_callback_sequence table env term)
    | MLcons (_, bind, [before; MLlam (name, next)])
      when native_effect_constructor bind "Soma_effect.bind" ->
        (* The first program may do work while it is being constructed.
           Retain that program across executions of the enclosing thunk. *)
        let temporary, _ = push_vars [Id.of_string "native_before"] env in
        let bound = Id.print (List.hd temporary) in
        let names, body_env = push_vars [id_of_mlid name] env in
        if List.mem (List.hd temporary) names then
          apply2 (pp_global table Cons bind ++ spc () ++
            pp_tuple (pp_expr table true env []) [before; MLlam (name,next)])
        else
          apply2 (str "let " ++ bound ++ str " = " ++ pp_expr table false env [] before ++
            str " in fun () -> let " ++ Id.print (List.hd names) ++ str " = " ++
            bound ++ str " () in " ++ pp_callback_sequence table body_env next)
    | MLcons (_,r,a) as c ->
        assert (List.is_empty args);
        (match native_nat_literal c with
        | Some value -> pp_par (par && value < 0) (str (string_of_int value))
        | None ->
        begin match a with
          | _ when is_native_char c -> pp_native_char c
          | _ when is_native_string c -> pp_native_string c
          | [a1;a2] when is_infix r ->
            let pp = pp_expr table true env [] in
            pp_par par (pp a1 ++ str (get_infix r) ++ pp a2)
          | _ when is_coinductive (State.get_table table) r ->
            let ne = not (List.is_empty a) in
            let tuple = space_if ne ++ pp_tuple (pp_expr table true env []) a in
            pp_par par (str "lazy " ++ pp_par ne (pp_global table Cons r ++ tuple))
          | [] -> pp_global table Cons r
          | _ ->
            let fds = get_record_fields (State.get_table table) r in
            if not (List.is_empty fds) then
              pp_record_pat (pp_fields table r fds, List.map (pp_expr table true env []) a)
            else
              let tuple = pp_tuple (pp_expr table true env []) a in
              if String.is_empty (str_global table Cons r) (* hack Extract Inductive prod *)
              then tuple
              else pp_par par (pp_global table Cons r ++ spc () ++ tuple)
        end)
    | MLtuple l ->
        assert (List.is_empty args);
        pp_boxed_tuple (pp_expr table true env []) l
    | MLcase (_, t, pv) when !direct_nat_case_scope && standard_native_nat_case pv ->
        let _, _, zero = pv.(0) in
        let predecessors, _, successor = pv.(1) in
        let temporary, _ = push_vars [Id.of_string "native_nat_case"] env in
        let temporary = Id.print (List.hd temporary) in
        let names, branch_env = push_vars (List.rev_map id_of_mlid predecessors) env in
        let branch = pp_letin (Id.print (List.hd names)) (temporary ++ str " - 1")
          (pp_expr table false branch_env [] successor) in
        let conditional = str "if " ++ temporary ++ str " = 0 then" ++ spc () ++
          pp_expr table true env [] zero ++ spc () ++ str "else" ++ spc () ++ branch in
        apply2 (hv 0 (pp_letin temporary (pp_expr table false env [] t) conditional))
    | MLcase (_, t, pv) when is_custom_match pv ->
        if not (is_regular_match pv) then
          user_err Pp.(str "Cannot mix yet user-given match and general patterns.");
        let mkfun (ids,_,e) =
          if not (List.is_empty ids) then named_lams (List.rev ids) e
          else dummy_lams (ast_lift 1 e) 1
        in
        let pp_branch tr = pp_expr table true env [] (mkfun tr) ++ fnl () in
        let inner =
          str (find_custom_match pv) ++ fnl () ++
          prvect pp_branch pv ++
          pp_expr table true env [] t
        in
        apply2 (hov 2 inner)
    | MLcase (typ, t, pv) ->
        let head =
          if not (is_coinductive_type (State.get_table table) typ) then pp_expr table false env [] t
          else (str "Lazy.force" ++ spc () ++ pp_expr table true env [] t)
        in
        (* First, can this match be printed as a mere record projection ? *)
        (try pp_record_proj table par env typ t pv args
         with Impossible ->
           (* Second, can this match be printed as a let-in ? *)
           if Int.equal (Array.length pv) 1 then
             let s1,s2 = pp_one_pat table env pv.(0) in
             hv 0 (apply2 (pp_letin s1 head s2))
           else
             (* Third, can this match be printed as [if ... then ... else] ? *)
             (try apply2 (pp_ifthenelse table env head pv)
              with Not_found ->
                (* Otherwise, standard match *)
                apply2
                  (v 0 (str "match " ++ head ++ str " with" ++ fnl () ++
                        pp_pat table env pv))))
    | MLuint i ->
        assert (args=[]);
        str "(" ++ str (Uint63.compile i) ++ str ")"
    | MLfloat f ->
        assert (args=[]);
        str "(" ++ str (Float64.compile f) ++ str ")"
    | MLstring s ->
        assert (args=[]);
        str "(" ++ str (Pstring.compile s) ++ str ")"
    | MLparray(t,def) ->
      assert (args=[]);
      let tuple = prlist_with_sep pr_semicolon (pp_expr table true env []) (Array.to_list t) in
      let def = pp_expr table true env [] def in
      str "(ExtrNative.of_array [|" ++ tuple ++ str "|]" ++ spc () ++ def ++ str")"


and pp_callback_sequence table env term =
  match term with
  | MLletin (name, value, next) ->
    let names, body_env = push_vars [id_of_mlid name] env in
    str "let " ++ Id.print (List.hd names) ++ str " = " ++
    pp_expr table false env [] value ++ str " in" ++ spc () ++
    pp_callback_sequence table body_env next
  | MLcons (_, bind, [before; MLlam (name, next)])
    when native_effect_constructor bind "Soma_effect.bind" ->
    let names, body_env = push_vars [id_of_mlid name] env in
    str "let " ++ Id.print (List.hd names) ++ str " = " ++
    pp_callback_sequence table env before ++ str " in" ++ spc () ++
    pp_callback_sequence table body_env next
  | MLcons (_, call, [fn; arg])
    when native_effect_constructor call "Soma_effect.call_callback" ->
    pp_expr table true env [] fn ++ spc () ++ pp_expr table true env [] arg
  | MLcons (_, return, [value])
    when native_effect_constructor return "Soma_effect.return" ->
    pp_expr table true env [] value
  | _ -> pp_apply2 (pp_expr table false env [] term) true [str "()"]

and pp_record_proj table par env typ t pv args =
  (* Can a match be printed as a mere record projection ? *)
  let fields = record_fields_of_type (State.get_table table) typ in
  if List.is_empty fields then raise Impossible;
  if not (Int.equal (Array.length pv) 1) then raise Impossible;
  if has_deep_pattern pv then raise Impossible;
  let (ids,pat,body) = pv.(0) in
  let n = List.length ids in
  let no_patvar a = not (List.exists (ast_occurs_itvl 1 n) a) in
  let rel_i,a = match body with
    | MLrel i | MLmagic(MLrel i) when i <= n -> i,[]
    | MLapp(MLrel i, a) | MLmagic(MLapp(MLrel i, a))
      | MLapp(MLmagic(MLrel i), a) when i<=n && no_patvar a -> i,a
    | _ -> raise Impossible
  in
  let magic =
    match body with MLmagic _ | MLapp(MLmagic _, _) -> true | _ -> false
  in
  let rec lookup_rel i idx = function
    | Prel j :: l -> if Int.equal i j then idx else lookup_rel i (idx+1) l
    | Pwild :: l -> lookup_rel i (idx+1) l
    | _ -> raise Impossible
  in
  let r,idx = match pat with
    | Pusual r -> r, n-rel_i
    | Pcons (r,l) -> r, lookup_rel rel_i 0 l
    | _ -> raise Impossible
  in
  if is_infix r then raise Impossible;
  let env' = snd (push_vars (List.rev_map id_of_mlid ids) env) in
  let pp_args = (List.map (pp_expr table true env' []) a) @ args in
  let pp_head = pp_expr table true env [] t ++ str "." ++ pp_field table r fields idx
  in
  if magic then
    pp_apply (str "Obj.magic") par (pp_head :: pp_args)
  else
    pp_apply pp_head par pp_args

and pp_record_pat (fields, args) =
   str "{ " ++
   prlist_with_sep (fun () -> str ";" ++ spc ())
     (fun (f,a) -> f ++ str " =" ++ spc () ++ a)
     (List.combine fields args) ++
   str " }"

and pp_cons_pat table r ppl =
  if is_infix r && Int.equal (List.length ppl) 2 then
    List.hd ppl ++ str (get_infix r) ++ List.hd (List.tl ppl)
  else
    let fields = get_record_fields (State.get_table table) r in
    if not (List.is_empty fields) then pp_record_pat (pp_fields table r fields, ppl)
    else if String.is_empty (str_global table Cons r) then
      pp_boxed_tuple identity ppl (* Hack Extract Inductive prod *)
    else
      pp_global table Cons r ++ space_if (not (List.is_empty ppl)) ++ pp_boxed_tuple identity ppl

and pp_gen_pat table ids env = function
  | Pcons (r, l) -> pp_cons_pat table r (List.map (pp_gen_pat table ids env) l)
  | Pusual r -> pp_cons_pat table r (List.map Id.print ids)
  | Ptuple l -> pp_boxed_tuple (pp_gen_pat table ids env) l
  | Pwild -> str "_"
  | Prel n -> Id.print (get_db_name n env)

and pp_ifthenelse table env expr pv = match pv with
  | [|([],tru,the);([],fal,els)|] when
      (is_bool_patt tru "true") && (is_bool_patt fal "false")
      ->
      hv 0 (hov 2 (str "if " ++ expr) ++ spc () ++
            hov 2 (str "then " ++
                   hov 2 (pp_expr table (expr_needs_par the) env [] the)) ++ spc () ++
            hov 2 (str "else " ++
                   hov 2 (pp_expr table (expr_needs_par els) env [] els)))
  | _ -> raise Not_found

and pp_one_pat table env (ids,p,t) =
  let ids',env' = push_vars (List.rev_map id_of_mlid ids) env in
  pp_gen_pat table (List.rev ids') env' p,
  pp_expr table (expr_needs_par t) env' [] t

and pp_pat table env pv =
  prvecti
    (fun i x ->
       let s1,s2 = pp_one_pat table env x in
       hv 2 (hov 4 (str "| " ++ s1 ++ str " ->") ++ spc () ++ hov 2 s2) ++
       if Int.equal i (Array.length pv - 1) then mt () else fnl ())
    pv

and pp_function table env t =
  let bl,t' = collect_lams t in
  let bl,env' = push_vars (List.map id_of_mlid bl) env in
  match t' with
    | MLcase(Tglob(r,_),MLrel 1,pv) when
        not (is_coinductive (State.get_table table) r) && List.is_empty (get_record_fields (State.get_table table) r) &&
        not (is_custom_match pv) ->
        if not (ast_occurs 1 (MLcase(Tunknown,MLaxiom "",pv))) then
          pr_binding (List.rev (List.tl bl)) ++
          str " = function" ++ fnl () ++
          v 0 (pp_pat table env' pv)
        else
          pr_binding (List.rev bl) ++
          str " = match " ++ Id.print (List.hd bl) ++ str " with" ++ fnl () ++
          v 0 (pp_pat table env' pv)
    | _ ->
          pr_binding (List.rev bl) ++
          str " =" ++ fnl () ++ str "  " ++
          hov 2 (pp_expr table false env' [] t')

(*s names of the functions ([ids]) are already pushed in [env],
    and passed here just for convenience. *)

and pp_fix table par env i (ids,bl) args =
  pp_par par
    (v 0 (str "let rec " ++
          prvect_with_sep
            (fun () -> fnl () ++ str "and ")
            (fun (fi,ti) -> Id.print fi ++ pp_function table env ti)
            (Array.map2 (fun id b -> (id,b)) ids bl) ++
          fnl () ++
          hov 2 (str "in " ++ pp_apply (Id.print ids.(i)) false args)))

(* Ad-hoc double-newline in v boxes, with enough negative whitespace
   to avoid indenting the intermediate blank line *)

let cut2 () = brk (0,-100000) ++ brk (0,0)

let pp_val table e typ =
  hov 4 (str "(** val " ++ e ++ str " :" ++ spc () ++ pp_type table false [] typ ++
  str " **)")  ++ cut2 ()

(*s Pretty-printing of [Dfix] *)

let pp_Dfix table (rv,c,t) =
  let names = Array.map
    (fun r -> if is_inline_custom r then mt () else pp_global_name table Term r) rv
  in
  let rec pp init i =
    if i >= Array.length rv then mt ()
    else
      let void = is_inline_custom rv.(i) ||
        (not (is_custom rv.(i)) &&
         match c.(i) with MLexn "UNUSED" -> true | _ -> false)
      in
      if void then pp init (i+1)
      else
        let def =
          if is_custom rv.(i) then str " = " ++ str (find_custom rv.(i))
          else pp_function table (empty_env table ()) c.(i)
        in
        (if init then mt () else cut2 ()) ++
        pp_val table names.(i) t.(i) ++
        str (if init then "let rec " else "and ") ++ names.(i) ++ def ++
        pp false (i+1)
  in pp true 0

(*s Pretty-printing of inductive types declaration. *)

let pp_equiv table param_list name inst = function
  | NoEquiv, _ -> mt ()
  | Equiv kn, i ->
    let r = { glob = GlobRef.IndRef (MutInd.make1 kn, i); inst } in
    str " = " ++ pp_parameters param_list ++ pp_global table Type r
  | RenEquiv ren, _  ->
      str " = " ++ pp_parameters param_list ++ str (ren^".") ++ name


let pp_reused_equiv table variables name reference fallback =
  match List.find_opt(fun info->GlobRef.CanOrd.equal reference.glob info.SomaForeign.reuse_reference)
    !SomaForeign.active_extraction_type_equations with
  |None->pp_equiv table variables name reference.inst fallback
  |Some info->
    if List.length variables<>info.reuse_parameters then CErrors.user_err(str "Type equation parameter erasure differs from its checked Source.");
    let printed=Pp.string_of_ppcmds name in
    SomaForeign.printed_extraction_type_equations:=
      (reference.glob,State.get_phase table<>Impl,printed,List.length variables):: !SomaForeign.printed_extraction_type_equations;
    str " = "++pp_parameters variables++str info.reuse_target

let pp_one_ind table prefix reference ip_equiv pl name cnames ctyps =
  let pl = rename_tvars keywords pl in
  let pp_constructor i typs =
    (if Int.equal i 0 then mt () else fnl ()) ++
    hov 3 (str "| " ++ cnames.(i) ++
           (if List.is_empty typs then mt () else str " of ") ++
           prlist_with_sep
            (fun () -> spc () ++ str "* ") (pp_type table true pl) typs)
  in
  pp_parameters pl ++ str prefix ++ name ++
  pp_reused_equiv table pl name reference ip_equiv ++ str " =" ++
  if Int.equal (Array.length ctyps) 0 then str " |"
  else fnl () ++ v 0 (prvecti pp_constructor ctyps)

let pp_logical_ind packet =
  pp_comment (Id.print packet.ip_typename ++ str " : logical inductive") ++
  fnl () ++
  pp_comment (str "with constructors : " ++
              prvect_with_sep spc Id.print packet.ip_consnames) ++
  fnl ()

let pp_singleton table packet =
  let name = pp_global_name table Type packet.ip_typename_ref in
  let l = rename_tvars keywords packet.ip_vars in
  hov 2 (str "type " ++ pp_parameters l ++ name ++ str " =" ++ spc () ++
         pp_type table false l (List.hd packet.ip_types.(0)) ++ fnl () ++
         pp_comment (str "singleton inductive, whose constructor was " ++
                     Id.print packet.ip_consnames.(0)))

let pp_record table fields ip_equiv packet =
  let ind = packet.ip_typename_ref in
  let name = pp_global_name table Type ind in
  let fieldnames = pp_fields table ind fields in
  let l = List.combine fieldnames packet.ip_types.(0) in
  let pl = rename_tvars keywords packet.ip_vars in
  str "type " ++ pp_parameters pl ++ name ++
  pp_reused_equiv table pl name ind ip_equiv ++ str " = { "++
  hov 0 (prlist_with_sep (fun () -> str ";" ++ spc ())
           (fun (p,t) -> p ++ str " : " ++ pp_type table true pl t) l)
  ++ str " }"

let pp_coind pl name =
  let pl = rename_tvars keywords pl in
  pp_parameters pl ++ name ++ str " = " ++
  pp_parameters pl ++ str "__" ++ name ++ str " Lazy.t" ++
  fnl() ++ str "and "

let pp_ind table co ind =
  let prefix = if co then "__" else "" in
  let initkwd = str "type " in
  let nextkwd = fnl () ++ str "and " in
  let names =
    Array.mapi (fun i p -> if p.ip_logical then mt () else
                  pp_global_name table Type p.ip_typename_ref)
      ind.ind_packets
  in
  let cnames =
    Array.mapi
      (fun i p -> if p.ip_logical then [||] else
         Array.mapi (fun j _ -> pp_global table Cons p.ip_consnames_ref.(j))
           p.ip_types)
      ind.ind_packets
  in
  let rec pp i kwd =
    if i >= Array.length ind.ind_packets then mt ()
    else
      let ip = ind.ind_packets.(i).ip_typename_ref in
      let ip_equiv = ind.ind_equiv, i in
      let p = ind.ind_packets.(i) in
      if is_custom ip then pp (i+1) kwd
      else if p.ip_logical then pp_logical_ind p ++ pp (i+1) kwd
      else
        kwd ++ (if co then pp_coind p.ip_vars names.(i) else mt ()) ++
        pp_one_ind table prefix ip ip_equiv p.ip_vars names.(i) cnames.(i) p.ip_types ++
        pp (i+1) nextkwd
  in
  pp 0 initkwd


(*s Pretty-printing of a declaration. *)

let pp_mind table i =
  match i.ind_kind with
    | Singleton -> pp_singleton table i.ind_packets.(0)
    | Coinductive -> pp_ind table true i
    | Record fields -> pp_record table fields (i.ind_equiv,0) i.ind_packets.(0)
    | Standard -> pp_ind table false i

(* Public equations reuse MiniML's actual representation and allocated names.
   No OCaml source is parsed, nor can Source supply arbitrary declaration text. *)
let public_type_equation table ~name reference declaration =
  let alias variables actual =
    let pl=rename_tvars keywords variables in
    str "type " ++ pp_parameters pl ++ str name ++ str " = " ++
    pp_parameters pl ++ pp_global table Type actual in
  match declaration with
  |Dtype(actual,variables,_)->alias variables actual ++ fnl()
  |Dind block->
    let packet=match Array.find_opt(fun p->GlobRef.CanOrd.equal p.ip_typename_ref.glob reference.glob &&
      not p.ip_logical)block.ind_packets with
      |Some p->p|None->CErrors.user_err(str "Public type equation was erased.")in
    let head=alias packet.ip_vars packet.ip_typename_ref in
    let pl=rename_tvars keywords packet.ip_vars in
    (match block.ind_kind with
    |Singleton->head
    |Coinductive->CErrors.user_err(str "Public equations for coinductive representations are not supported.")
    |Record fields->
      let fields=List.combine(pp_fields table packet.ip_typename_ref fields)packet.ip_types.(0)in
      head ++ str " = { " ++ hov 0(prlist_with_sep(fun()->str ";"++spc())
        (fun(field,typ)->field++str " : "++pp_type table true pl typ)fields)++str " }"
    |Standard->
      let constructor i arguments=
        (if i=0 then mt()else fnl())++str "| "++pp_global table Cons packet.ip_consnames_ref.(i)++
        (if arguments=[]then mt()else str " of "++
          prlist_with_sep(fun()->spc()++str "* ")(pp_type table true pl)arguments)in
      head++str " ="++fnl()++
        (if Array.length packet.ip_types=0 then str " |"else prvecti constructor packet.ip_types))++fnl()
  |_->CErrors.user_err(str "Public equation does not name an extracted type.")

let pp_ind_brands ~signature table ind =
  if Option.is_empty (Gradual.get (Global.env ()) Gradual.GCast) then mt () else
  Array.mapi (fun i p ->
      if p.ip_logical then mt () else
      let r = p.ip_typename_ref in
      let name = brand_name (Common.pp_global_name table Type r) in
      fnl () ++
      if signature then str ("val " ^ name ^ " : < >")
      else
        let value = match ind.ind_equiv with
          | NoEquiv ->
            (* Monolithic extraction may deliberately duplicate an alias's
               type declaration (NoEquiv) when flattening file modules. That
               printer choice must not create a new semantic type identity. *)
            (match r.glob with
             | GlobRef.IndRef (kn, index) when
                 not (KerName.equal (MutInd.canonical kn) (MutInd.user kn)) ->
               pp_brand table { glob = GlobRef.IndRef (MutInd.make1 (MutInd.canonical kn), index); inst = r.inst }
             | _ -> str "object end")
          | Equiv kn -> pp_brand table { glob = GlobRef.IndRef (MutInd.make1 kn, i); inst = r.inst }
          | RenEquiv module_name -> str (module_name ^ "." ^ name) in
        str ("let " ^ name ^ " = ") ++ value)
    ind.ind_packets
  |> Array.to_list |> prlist identity

let pp_native_canonical_include table ~signature reference variables =
  match List.filter(fun info->GlobRef.CanOrd.equal reference.glob info.SomaForeign.include_reference)!SomaForeign.active_canonical_includes with
  |[]->None
  |[info]->
    if variables<>[]then CErrors.user_err(str "A canonical include cannot erase type parameters.");
    let name=Pp.string_of_ppcmds(pp_global_name table Type reference)in
    if name<>info.include_member then CErrors.user_err(str "A canonical include must preserve its canonical type name.");
    SomaForeign.printed_canonical_includes:=(reference.glob,signature,name):: !SomaForeign.printed_canonical_includes;
    (* The complete canonical include is emitted before the whole program.
       Keeping that order preserves constructor/label visibility as well as
       the original runtime initialization order. *)
    Some(mt())
  |_->CErrors.user_err(str "Ambiguous canonical include.")

let pp_native_record_view table ~signature reference variables =
  match pp_native_canonical_include table ~signature reference variables with Some view->Some view|None->
  match List.filter(fun info->GlobRef.CanOrd.equal reference.glob info.SomaForeign.view_reference)!SomaForeign.active_extraction_record_views with
  |[]->None
  |[info]->
    if variables<>[]then CErrors.user_err(str "A native record view cannot erase type parameters.");
    let name=Pp.string_of_ppcmds(pp_global_name table Type reference)in
    SomaForeign.printed_extraction_record_views:=(reference.glob,signature,name):: !SomaForeign.printed_extraction_record_views;
    Some(str(SomaForeign.native_source_type_reexport_ml {info.view_declaration with source_type_name=name}))
  |_->CErrors.user_err(str "Ambiguous native record view.")

(* Only native constant syntax can stand alone without its program's names,
   helper definitions or initialization. Check the actual printer mappings,
   not merely the logical constructor names. *)
let rec native_closed_literal expression =
  if is_native_char expression||is_native_string expression||Option.has_some(native_nat_literal expression)then true else
  match expression with
  |MLtuple values->List.for_all native_closed_literal values
  |MLcons(_,reference,values)->
    let mappings=["core.bool.true","bool","true",0;"core.bool.false","bool","false",0;
      "core.unit.tt","unit","()",0;"core.list.nil","list","[]",0;
      "core.list.cons","list","( :: )",2;"core.option.None","option","None",0;
      "core.option.Some","option","Some",1;"core.prod.intro","( * )","",2]in
    List.exists(fun(key,typ,constructor,arity)->
      Rocqlib.has_ref key&&Rocqlib.check_ref key reference.glob&&List.length values=arity&&
      (try find_custom reference=constructor&&find_custom(get_ind reference)=typ with Not_found->false))mappings&&
    List.for_all native_closed_literal values
  |_->false

let rec native_literal_type = function
  |Tvar _->true
  |Tglob(reference,arguments)->
    let mappings=["core.bool.type","bool",0;"core.unit.type","unit",0;
      "core.list.type","list",1;"core.option.type","option",1;"core.prod.type","( * )",2;
      "core.ascii.type","char",0;"core.string.type","string",0;"num.nat.type","int",0]in
    List.exists(fun(key,target,arity)->Rocqlib.has_ref key&&Rocqlib.check_ref key reference.glob&&
      List.length arguments=arity&&(try find_custom reference=target with Not_found->false))mappings&&
    List.for_all native_literal_type arguments
  |_->false

let literal_declaration_selected reference = List.exists(fun info->
  GlobRef.CanOrd.equal reference.glob info.SomaForeign.literal_reference)!SomaForeign.active_literal_declarations

let pp_decl table declaration =
  let output=match declaration with
    | Dtype (r,_,_) when is_inline_custom r -> mt ()
    | Dterm (r,_,_) when is_inline_custom r -> mt ()
    | Dind i -> pp_mind table i ++ pp_ind_brands ~signature:false table i
    | Dtype (r, l, t) ->
        (match pp_native_record_view table ~signature:false r l with Some view->view|None->
        let name = pp_global_name table Type r in
        let l = rename_tvars keywords l in
        let ids, def =
          try
            let ids,s = find_type_custom r in
            pp_string_parameters ids, str " =" ++ spc () ++ str s
          with Not_found ->
            pp_parameters l,
            if t == Taxiom then str " (* AXIOM TO BE REALIZED *)"
            else str " =" ++ spc () ++ pp_type table false l t
        in
        hov 2 (str "type " ++ ids ++ name ++ def))
    | Dterm (r, a, t) ->
        let def =
          (* If it it is an foreign custom, set the def to ': type =  <quote>foreign_fun_name<quote> '.
             TODO: I'm not sure, but could we use pp_native_string for quoting the custom name of r?
          *)
          if is_foreign_custom r then str ": " ++ pp_type table false [] t ++ str " = \"" ++ str (find_custom r) ++ str "\""
          (* Otherwise, check if it is a regular custom term. *)
          else if is_custom r then str (" = " ^ find_custom r)
          else pp_function table (empty_env table ()) a
        in
        let name = pp_global_name table Term r in
        (* If it is an foreign custom, begin the expression with 'external'/'foreign' instead of 'let' *)
        let expr_begin = if is_foreign_custom r then str "external " else str "let " in
        (* Make sure that a callback registration is synthesised, if specified for that term. *)
        let callback_def =
          try
            let alias =
              match find_callback r with
                | Some s -> str s
                | None   -> name (* No alias specified, use the qualid name. *)
            in
            cut2 () ++ hov 0 ((str "let () = Stdlib.Callback.register \"") ++ alias ++ (str "\" ") ++ name)
          with Not_found -> (* No callback registration specified for qualid. *)
            mt()
        in
        let body=hov 0 (expr_begin ++ name ++ def ++ mt ())in
        if State.get_phase table=Impl&&literal_declaration_selected r then begin
          if is_custom r||not(native_closed_literal a&&native_literal_type t)||(try Option.has_some(find_callback r)with Not_found->false)then
            CErrors.user_err(str "A literal declaration requires closed native constant syntax and self-contained native types, without callbacks or custom values.");
          SomaForeign.printed_literal_declarations:=(r.glob,false,Pp.string_of_ppcmds name,Pp.string_of_ppcmds body^"\n")::
            !SomaForeign.printed_literal_declarations
        end;
        pp_val table name t ++ body ++ callback_def;

    | Dfix (rv,defs,typs) ->
        pp_Dfix table (rv,defs,typs)

  in
  (* Capture while the real printer's module visibility is live. Rendering
     after pp_struct has returned loses qualification/record-label context. *)
  if State.get_phase table=Impl && Option.has_some !SomaForeign.native_public_extracted_types then begin
    let references=match declaration with
      |Dtype(r,_,_)->[r]
      |Dind block->Array.to_list(Array.map(fun p->p.ip_typename_ref)block.ind_packets)
      |_->[]in
    List.iter(fun info->List.iter(fun item->
      if List.exists(fun(r,type_)->type_&&GlobRef.CanOrd.equal r item.SomaForeign.equation_reference)
        !SomaForeign.native_static_extraction_requests then
      match List.find_opt(fun r->GlobRef.CanOrd.equal r.glob item.equation_reference)references with
      |None->()
      |Some reference->
        let equation=Pp.string_of_ppcmds(public_type_equation table ~name:item.equation_name reference declaration)in
        SomaForeign.native_public_type_declarations:=
          (item.equation_reference,item.equation_name,equation):: !SomaForeign.native_public_type_declarations)
      (SomaForeign.public_type_equations info.SomaForeign.public_owner))(!SomaForeign.native_public_assemblies())
  end;
  if State.get_phase table=Impl then begin
    List.iter(fun info->match declaration with
      |Dind block->
        (match Array.find_opt(fun packet->GlobRef.CanOrd.equal packet.ip_typename_ref.glob info.SomaForeign.record_public_type)block.ind_packets with
        |None->()
        |Some packet->
          let fields=match block.ind_kind with Record fields when packet.ip_vars=[]->fields
            |_->CErrors.user_err(str "Public fields require an unerased native record representation.")in
          let labels=pp_fields table packet.ip_typename_ref fields in
          let types=packet.ip_types.(0)in
          if List.length labels<>List.length types then CErrors.user_err(str "Public record field representation differs.");
          List.iter(fun(public,index)->
            if index>=List.length fields then CErrors.user_err(str "Public record field was erased.");
            let field=List.nth fields index in
            (match field with Some r->
              (* Every logical field must survive: an erased earlier field
                 must never shift an exported index to a different member. *)
              let structure=match info.record_public_type with GlobRef.IndRef ind->Structures.Structure.find(Global.env())ind|_->assert false in
              let logical=List.nth structure.Structures.Structure.projections index in
              (match logical.proj_body with Some c when GlobRef.CanOrd.equal r.glob(GlobRef.ConstRef c)->()
               |_->CErrors.user_err(str "Public record projection differs after extraction."))
             |None->CErrors.user_err(str "Public record fields need named native labels."));
            let label=Pp.string_of_ppcmds(List.nth labels index)in
            let typ=Pp.string_of_ppcmds(pp_type table false [] (List.nth types index))in
            SomaForeign.native_public_record_declarations:=(info.record_public_type,public,label,typ):: !SomaForeign.native_public_record_declarations)
            info.record_public_fields)
      |_->())!SomaForeign.active_public_records
  end;
  output

let pp_spec table = function
  | Sval (r,_) when is_inline_custom r -> mt ()
  | Stype (r,_,_) when is_inline_custom r -> mt ()
  | Sind i -> pp_mind table i ++ pp_ind_brands ~signature:true table i
  | Sval (r,t) ->
      let def = pp_type table false [] t in
      let name = pp_global_name table Term r in
      let body=hov 2 (str "val " ++ name ++ str " :" ++ spc () ++ def)in
      if literal_declaration_selected r then begin
        if not(native_literal_type t)then CErrors.user_err(str "A literal declaration needs a self-contained native signature.");
        SomaForeign.printed_literal_declarations:=(r.glob,true,Pp.string_of_ppcmds name,Pp.string_of_ppcmds body^"\n")::
          !SomaForeign.printed_literal_declarations
      end;
      body
  | Stype (r,vl,ot) ->
      (match pp_native_record_view table ~signature:true r vl with Some view->view|None->
      let name = pp_global_name table Type r in
      let l = rename_tvars keywords vl in
      let ids, def =
        try
          let ids, s = find_type_custom r in
          pp_string_parameters ids, str " =" ++ spc () ++ str s
        with Not_found ->
          let ids = pp_parameters l in
          match ot with
            | None -> ids, mt ()
            | Some Taxiom -> ids, str " (* AXIOM TO BE REALIZED *)"
            | Some t -> ids, str " =" ++ spc () ++ pp_type table false l t
      in
      hov 2 (str "type " ++ ids ++ name ++ def))

let rec pp_specif table = function
  | (_,Spec (Sval _ as s)) -> pp_spec table s
  | (l,Spec s) ->
     (match Common.State.get_duplicate table (State.get_top_visible_mp table) l with
      | None -> pp_spec table s
      | Some ren ->
         hov 1 (str ("module "^ren^" : sig") ++ fnl () ++ pp_spec table s) ++
         fnl () ++ str "end" ++ fnl () ++
         str ("include module type of struct include "^ren^" end"))
  | (l,Smodule mt) ->
      let def = pp_module_type table [] mt in
      let name = pp_modname table (MPdot (State.get_top_visible_mp table, l)) in
      hov 1 (str "module " ++ name ++ str " :" ++ fnl () ++ def) ++
      (match Common.State.get_duplicate table (State.get_top_visible_mp table) l with
       | None -> Pp.mt ()
       | Some ren ->
         fnl () ++
         hov 1 (str ("module "^ren^" :") ++ spc () ++
                str "module type of struct include " ++ name ++ str " end"))
  | (l,Smodtype mt) ->
      let def = pp_module_type table [] mt in
      let name = pp_modname table (MPdot (State.get_top_visible_mp table, l)) in
      hov 1 (str "module type " ++ name ++ str " =" ++ fnl () ++ def) ++
      (match Common.State.get_duplicate table (State.get_top_visible_mp table) l with
       | None -> Pp.mt ()
       | Some ren -> fnl () ++ str ("module type "^ren^" = ") ++ name)

and pp_module_type table params = function
  | MTident kn ->
      pp_modname table kn
  | MTfunsig (mbid, mt, mt') ->
      let typ = pp_module_type table [] mt in
      let name = pp_modname table (MPbound mbid) in
      let def = pp_module_type table (mbid :: params) mt' in
      str "functor (" ++ name ++ str ":" ++ typ ++ str ") ->" ++ fnl () ++ def
  | MTsig (mp, sign) ->
      let l = State.with_visibility table mp params begin fun table ->
        let try_pp_specif l x =
          let px = pp_specif table x in
          if Pp.ismt px then l else px::l
        in
        (* We cannot use fold_right here due to side effects in pp_specif *)
        let l = List.fold_left try_pp_specif [] sign in
        List.rev l
      end in
      str "sig" ++ fnl () ++
      (if List.is_empty l then mt ()
       else
         v 1 (str " " ++ prlist_with_sep cut2 identity l) ++ fnl ())
      ++ str "end"
  | MTwith(mt,ML_With_type (rlv, idl, vl, typ)) ->
      let ids = pp_parameters (rename_tvars keywords vl) in
      let mp_mt = msid_of_mt mt in
      let l,idl' = List.sep_last idl in
      let mp_w =
        List.fold_left (fun mp l -> MPdot(mp, l)) mp_mt idl'
      in
      let r = { glob = GlobRef.ConstRef (Constant.make2 mp_w l); inst = rlv } in
      let pp_w = State.with_visibility table mp_mt [] begin fun table ->
        str " with type " ++ ids ++ pp_global table Type r
      end in
      pp_module_type table [] mt ++ pp_w ++ str " = " ++ pp_type table false vl typ
  | MTwith(mt,ML_With_module(idl,mp)) ->
      let mp_mt = msid_of_mt mt in
      let mp_w =
        List.fold_left (fun mp id -> MPdot(mp, id)) mp_mt idl
      in
      let pp_w = State.with_visibility table mp_mt [] begin fun table ->
        str " with module " ++ pp_modname table mp_w
      end in
      pp_module_type table [] mt ++ pp_w ++ str " = " ++ pp_modname table mp

let is_short = function MEident _ | MEapply _ -> true | _ -> false

let rec pp_structure_elem table = function
  | (l,SEdecl d) ->
     (match Common.State.get_duplicate table (State.get_top_visible_mp table) l with
      | None -> pp_decl table d
      | Some ren ->
         v 1 (str ("module "^ren^" = struct") ++ fnl () ++ pp_decl table d) ++
         fnl () ++ str "end" ++ fnl () ++ str ("include "^ren))
  | (l,SEmodule m) ->
      let typ =
        (* virtual printing of the type, in order to have a correct mli later*)
        if Common.State.get_phase table == Pre then
          str ": " ++ pp_module_type table [] m.ml_mod_type
        else mt ()
      in
      let def = pp_module_expr table [] m.ml_mod_expr in
      let name = pp_modname table (MPdot (State.get_top_visible_mp table, l)) in
      (if State.get_phase table=Impl then match !SomaForeign.native_public_extracted_modules with
       |Some names->SomaForeign.native_public_extracted_modules:=Some(Pp.string_of_ppcmds name::names)
       |None->());
      hov 1
        (str "module " ++ name ++ typ ++ str " =" ++
         (if is_short m.ml_mod_expr then spc () else fnl ()) ++ def) ++
      (match Common.State.get_duplicate table (State.get_top_visible_mp table) l with
       | Some ren -> fnl () ++ str ("module "^ren^" = ") ++ name
       | None -> mt ())
  | (l,SEmodtype m) ->
      let def = pp_module_type table [] m in
      let name = pp_modname table (MPdot (State.get_top_visible_mp table, l)) in
      hov 1 (str "module type " ++ name ++ str " =" ++ fnl () ++ def) ++
      (match Common.State.get_duplicate table (State.get_top_visible_mp table) l with
       | None -> mt ()
       | Some ren -> fnl () ++ str ("module type "^ren^" = ") ++ name)

and pp_module_expr table params = function
  | MEident mp -> pp_modname table mp
  | MEapply (me, me') ->
      pp_module_expr table [] me ++ str "(" ++ pp_module_expr table [] me' ++ str ")"
  | MEfunctor (mbid, mt, me) ->
      let name = pp_modname table (MPbound mbid) in
      let typ = pp_module_type table [] mt in
      let def = pp_module_expr table (mbid :: params) me in
      str "functor (" ++ name ++ str ":" ++ typ ++ str ") ->" ++ fnl () ++ def
  | MEstruct (mp, sel) ->
      let l = State.with_visibility table mp params begin fun table ->
        let try_pp_structure_elem l x =
          let px = pp_structure_elem table x in
          if Pp.ismt px then l else px::l
        in
        (* We cannot use fold_right here due to side effects in pp_structure_elem *)
        let l = List.fold_left try_pp_structure_elem [] sel in
        List.rev l
      end in
      str "struct" ++ fnl () ++
      (if List.is_empty l then mt ()
       else
         v 1 (str " " ++ prlist_with_sep cut2 identity l) ++ fnl ())
      ++ str "end"

let rec prlist_sep_nonempty sep f = function
  | [] -> mt ()
  | [h] -> f h
  | h::t ->
     let e = f h in
     let r = prlist_sep_nonempty sep f t in
     if Pp.ismt e then r
     else e ++ sep () ++ r

let do_struct table f s =
  let modular = State.get_modular table in
  let p =
    (* for monolithic extraction, we try to simulate the unavailability
       of [MPfile] in names by artificially nesting these [MPfile] *)
    if modular then
      let ppl (mp, sel) = State.with_visibility table mp [] begin fun table ->
        prlist_sep_nonempty cut2 (fun s -> f table s) sel
      end in
      List.map_left ppl s
    else
      let rec eval table = function
      | [] -> []
      | (mp, sel) :: l ->
        State.with_visibility table mp [] begin fun table ->
          let h = prlist_sep_nonempty cut2 (fun s -> f table s) sel in
          h :: eval table l
        end
      in
      eval table s
  in
  let p = prlist_sep_nonempty cut2 (fun x -> x) p in
  v 0 p ++ fnl ()

let pp_struct table s = do_struct table (fun table e -> pp_structure_elem table e) s

let pp_signature table s = do_struct table (fun table e -> pp_specif table e) s

let file_naming state mp = file_of_modfile (State.get_table state) mp

let ocaml_descr = {
  keywords = keywords;
  file_suffix = ".ml";
  file_naming = file_naming;
  preamble = preamble;
  pp_struct = pp_struct;
  sig_suffix = Some ".mli";
  sig_preamble = sig_preamble;
  pp_sig = pp_signature;
  pp_decl = pp_decl;
}
