(* Decode checked Mobile declarations and compile the open model expressions shared by both targets. *)
open Names

let error message = CErrors.user_err Pp.(str ("Mobile: " ^ message))

let constructor term =
  let head, args = Constr.decompose_app_list term in
  match Constr.kind head with
  | Constr.Construct ((_, index), _) -> index, args
  | _ -> error "main must compute to a closed mobile application"

let rec list decode term =
  match constructor term with
  | 1, [_] -> []
  | 2, [_; head; tail] -> decode head :: list decode tail
  | _ -> error "expected a list"

let rec nat term = match constructor term with
  | 1, [] -> 0
  | 2, [n] -> 1 + nat n
  | _ -> error "expected a state index"

let index term = match constructor term with
  | 1, [_; n] -> nat n
  | 2, [_] -> error "the model list omits an initial or reachable button state"
  | _ -> error "expected an optional state index"

let byte term = match constructor term with
  | 1, bits when List.length bits = 8 ->
    List.fold_right (fun bit value -> 2 * value + (if fst (constructor bit) = 1 then 1 else 0)) bits 0
  | _ -> error "expected an eight-bit character"

let string_value term =
  let buf = Buffer.create 32 in
  let rec add t = match constructor t with
    | 1, [] -> ()
    | 2, [c; rest] -> Buffer.add_char buf (Char.chr (byte c)); add rest
    | _ -> error "expected a closed string" in
  add term;
  let s = Buffer.contents buf in
  if not (String.is_valid_utf_8 s) then error "captions must contain valid UTF-8";
  s

let swift_string s =
  (* Only decimal byte literals enter Swift source, including for quotes,
     interpolation, newlines and non-ASCII captions. *)
  let bytes = List.init (String.length s) (fun i -> string_of_int (Char.code s.[i])) in
  "String(decoding: [" ^ String.concat ", " bytes ^ "], as: UTF8.self)"

let caption term = swift_string (string_value term)

(* Lower an open term by beta-reducing transparent helpers. Keep the
   runtime input and state as variables, and recognize string operations
   before unfolding their recursive Gallina definitions. *)
let js_string value =
  let b = Buffer.create 32 in
  Buffer.add_char b '"';
  String.iter (function
    | ('"' | '\\') as c -> Buffer.add_char b '\\'; Buffer.add_char b c
    | c when Char.code c < 32 || c = '<' -> Printf.bprintf b "\\u%04x" (Char.code c)
    | c -> Buffer.add_char b c) value;
  Buffer.add_char b '"'; Buffer.contents b

let model_backend ?(web=false) ?(snapshot=false) env model =
  let is gr i = GlobRef.CanOrd.equal gr (GlobRef.IndRef i) in
  let core n = Rocqlib.lib_ref ("core." ^ n ^ ".type") in
  let string = core "string" and lists = core "list" and bools = core "bool" in
  let named s = Nametab.global (Libnames.qualid_of_string s) in
  let append = named "Stdlib.Strings.String.append" and equal = named "Stdlib.Strings.String.eqb" in
  let root = match Constr.kind (Reduction.whd_all env model) with
    | Constr.Ind (i, _) when Structures.Structure.mem env i -> i
    | _ -> error "mobile model must be a record" in
  let schemas = ref [] and nested = ref [] in
  let rec schema i =
    match List.find_opt (fun (j,_,_) -> Ind.CanOrd.equal i j) !schemas with
    | Some (_,name,fields) -> name, fields
    | None ->
      let block, packet = Inductive.lookup_mind_specif env i in
      if block.Declarations.mind_nparams <> 0 then error "expected a non-parameterized mobile record";
      let fields,_ = packet.Declarations.mind_nf_lc.(0) in
      let fields = List.rev fields |> List.mapi (fun n decl ->
        let field = match Context.Rel.Declaration.get_name decl with
          | Name id when String.for_all (function 'a'..'z'|'A'..'Z'|'0'..'9'|'_' -> true | _ -> false) (Id.to_string id) -> "soma_" ^ Id.to_string id
          | _ -> "field" ^ string_of_int n in
        field, Context.Rel.Declaration.get_type decl) in
      let name = if Ind.CanOrd.equal i root then "Model" else "Record" ^ string_of_int (List.length !schemas) in
      schemas := (i,name,fields) :: !schemas;
      let body = List.map (fun (f,t) -> "    let " ^ f ^ ": " ^ ty t) fields |> String.concat "\n" in
      if not (Ind.CanOrd.equal i root) then nested := ("struct " ^ name ^ ": Codable, Hashable {\n" ^ body ^ "\n}") :: !nested;
      name,fields
  and ty t =
    let head,args = Constr.decompose_app_list (Reduction.whd_all env t) in
    match Constr.kind head,args with
    | Constr.Ind (i,_),[] when is string i -> "String"
    | Constr.Ind (i,_),[] when is bools i -> "Bool"
    | Constr.Ind (i,_),[x] when is lists i -> "[" ^ ty x ^ "]"
    | Constr.Ind (i,_),[] when Structures.Structure.mem env i -> fst (schema i)
    | Constr.Ind (i,_),[] ->
      let _,pkt = Inductive.lookup_mind_specif env i in
      if Array.for_all ((=) 0) pkt.Declarations.mind_consnrealargs then "Int"
      else error "unsupported mobile value type"
    | _ -> error "unsupported mobile value type" in
  let _,fields = schema root in
  let rec emit term =
    let head,args = Constr.decompose_app_list term in
    let apply fn args = emit (Constr.mkApp (fn,Array.of_list args)) in
    match Constr.kind head,args with
    | Constr.Rel n,[] -> if n=1 then "state" else if n=2 then "input" else "item" ^ string_of_int (n-2)
    | Constr.Construct ((i,1),_),[_] when is lists i -> "[]"
    | Constr.Construct ((i,2),_),[_;x;xs] when is lists i ->
      if web then "[" ^ emit x ^ ",..." ^ emit xs ^ "]" else "([" ^ emit x ^ "] + " ^ emit xs ^ ")"
    | Constr.Lambda (_,_,body),x::xs -> apply (Vars.subst1 x body) xs
    | Constr.LetIn (_,v,_,body),xs -> apply (Vars.subst1 v body) xs
    | Constr.Cast (v,_,_),xs -> apply v xs
    | Constr.Construct ((i,_),_),_ when is string i ->
      if web then js_string (string_value term) else caption term
    | Constr.Construct ((i,n),_),[] when is bools i -> if n=1 then "true" else "false"
    | Constr.Construct ((i,1),_),[name;param] when is (named "Soma.Mobile.location") i ->
      "SomaLocation(name:" ^ emit name ^ ", parameter:" ^ emit param ^ ")"
    | Constr.Construct ((i,n),_),xs when is (named "Soma.Mobile.navigation") i ->
      (match n,xs with
       | 1,[] -> ".stay" | 2,[target] -> ".push(" ^ emit target ^ ")"
       | 3,[] -> ".pop" | 4,[] -> ".root" | _ -> error "invalid navigation operation")
    | Constr.Construct ((i,1),_),[summary;layout;target] when snapshot && is (named "Soma.Mobile.display_snapshot") i ->
      "SomaSnapshot(summary: " ^ emit summary ^ ", layout: " ^ emit layout ^ ", target: " ^ emit target ^ ")"
    | Constr.Construct ((i,1),_),[_;inline;circular;rectangular] when snapshot && is (named "Soma.Mobile.face_layout") i ->
      "SomaSnapshot.Layout(inline: " ^ emit inline ^ ", circular: " ^ emit circular ^ ", rectangular: " ^ emit rectangular ^ ")"
    | Constr.Construct ((i,1),_),[_;v] when snapshot && is (core "option") i -> ".some(" ^ emit v ^ ")"
    | Constr.Construct ((i,2),_),[_] when snapshot && is (core "option") i -> "nil"
    | Constr.Construct ((i,1),_),[_;_;label;value] when snapshot && is (core "prod") i ->
      "SomaSnapshot.Rectangle(label: " ^ emit label ^ ", value: " ^ emit value ^ ")"
    | Constr.Construct ((i,1),_),xs when Structures.Structure.mem env i ->
      let name,fields = schema i in
      let args = List.map2 (fun (f,_) x -> f ^ ": " ^ emit x) fields xs |> String.concat ", " in
      if web then "({" ^ args ^ "})" else name ^ "(" ^ args ^ ")"
    | Constr.Construct ((_,n),_),[] -> string_of_int n
    | Constr.Const (c,_),[a;b] when GlobRef.CanOrd.equal append (GlobRef.ConstRef c) ->
      "(" ^ emit a ^ " + " ^ emit b ^ ")"
    | Constr.Const (c,_),[a;b] when GlobRef.CanOrd.equal equal (GlobRef.ConstRef c) ->
      "(" ^ emit a ^ " == " ^ emit b ^ ")"
    | Constr.Proj (p,_,r),[] ->
      emit r ^ "." ^ fst (List.nth (snd (schema (Projection.inductive p))) (Projection.arg p))
    | Constr.Const (c,_),[r] when List.exists (fun (i,_,_) ->
        List.exists (function Some p -> Constant.CanOrd.equal c p | None -> false) (Structures.Structure.find_projections env i)) !schemas ->
      let _,_,fs = List.find (fun (i,_,_) -> List.exists (function Some p -> Constant.CanOrd.equal c p | None -> false)
        (Structures.Structure.find_projections env i)) !schemas in
      emit r ^ "." ^ fst (List.nth fs (Structures.Structure.projection_number env c))
    | Constr.Case (ci,_,_,_,_,subject,branches),[] when Array.for_all (fun (names,_) -> Array.length names=0) branches ->
      let cond=emit subject in
      let rec choose n = let _,body=branches.(n) in
        if n+1=Array.length branches then emit body else
        let test=if is bools ci.Constr.ci_ind then cond else cond ^ " == " ^ string_of_int (n+1) in
        "(" ^ test ^ " ? " ^ emit body ^ " : " ^ choose (n+1) ^ ")" in
      (match Constr.kind (Reduction.whd_all env subject) with
       | Constr.Construct ((_,tag),_) -> emit (snd branches.(tag-1))
       | _ -> choose 0)
    | Constr.Const (c,_),_::route::xs when List.exists (fun name ->
        GlobRef.CanOrd.equal (named ("Soma.Mobile." ^ name)) (GlobRef.ConstRef c))
        ["watch_name";"encode_parameter"] ->
      let _,fields = constructor (Reduction.whd_all env route) in
      let index = if GlobRef.CanOrd.equal (named "Soma.Mobile.watch_name") (GlobRef.ConstRef c) then 1 else 2 in
      apply (List.nth fields index) xs
    | Constr.Const cu,xs ->
      (match Environ.constant_value_in env cu with body -> apply body xs
       | exception Environ.NotEvaluableConst _ -> error "unsupported runtime expression in mobile model")
    | _ -> error "unsupported runtime expression in mobile model" in
  let body = List.map (fun (f,t) -> "    let " ^ f ^ ": " ^ ty t) fields |> String.concat "\n" in
  body,emit,(fun f args -> emit (Constr.mkApp (f,Array.of_list args))), (fun () -> String.concat "\n" !nested)
