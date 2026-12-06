(* Native SwiftUI backends for Soma.Mobile applications. *)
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

let caption term =
  let buf = Buffer.create 32 in
  let rec add t = match constructor t with
    | 1, [] -> ()
    | 2, [c; rest] -> Buffer.add_char buf (Char.chr (byte c)); add rest
    | _ -> error "expected a closed string" in
  add term;
  let s = Buffer.contents buf in
  if not (String.is_valid_utf_8 s) then error "captions must contain valid UTF-8";
  (* Only decimal byte literals enter Swift source, including for quotes,
     interpolation, newlines and non-ASCII captions. *)
  let bytes = List.init (String.length s) (fun i -> string_of_int (Char.code s.[i])) in
  "String(decoding: [" ^ String.concat ", " bytes ^ "], as: UTF8.self)"

let control count term = match constructor term with
  | 1, [_; title] -> ".label(" ^ caption title ^ ")"
  | 2, [_; title; target] ->
    let target = index target in
    if target >= count then error "button target exceeds the screen table";
    ".button(" ^ caption title ^ ", " ^ string_of_int target ^ ")"
  | _ -> error "unknown control"

let swift main =
  match constructor main with
  | 1, [first; screens] ->
    let first = index first in
    let screens = list (list (fun c -> c)) screens in
    let count = List.length screens in
    if first >= count then error "initial state exceeds the screen table";
    let row controls = "    [" ^ String.concat ", " (List.map (control count) controls) ^ "]" in
    Printf.sprintf {|import SwiftUI

enum MobileControl {
    case label(String)
    case button(String, Int)
}

let initialScreen = %d
let screens: [[MobileControl]] = [
%s
]

struct MobileScreen: View {
    @State private var state = initialScreen

    var body: some View {
        VStack {
            ForEach(screens[state].indices, id: \.self) { i in
                switch screens[state][i] {
                case .label(let text):
                    Text(verbatim: text)
                case .button(let title, let target):
                    Button { state = target } label: { Text(verbatim: title) }
                }
            }
        }
        .padding()
    }
}

@main struct SomaApp: App {
    var body: some Scene { WindowGroup { MobileScreen() } }
}
|} first (String.concat ",\n" (List.map row screens))
  | _ -> error "expected a Mobile.app"

(* Lower an open term by beta-reducing transparent helpers. Keep the
   runtime input and state as variables, and recognize string operations
   before unfolding their recursive Gallina definitions. *)
let text_swift env main =
  let is_ind gr i = GlobRef.CanOrd.equal gr (GlobRef.IndRef i) in
  let string_ref = Rocqlib.lib_ref "core.string.type" in
  let append_ref = Nametab.global (Libnames.qualid_of_string "Stdlib.Strings.String.append") in
  let model, initial, update, title, value, label =
    match constructor (Reduction.whd_all env main) with
    | 1, [m; i; u; t; v; l] -> m, i, u, t, v, l
    | _ -> error "expected a closed TextApp declaration" in
  let model_ind = match Constr.kind (Reduction.whd_all env model) with
    | Constr.Ind (i, _) when Structures.Structure.mem env i -> i
    | _ -> error "text model must be a record of strings" in
  let block, packet = Inductive.lookup_mind_specif env model_ind in
  let fields, _ = packet.Declarations.mind_nf_lc.(0) in
  let string_field = function
    | Context.Rel.Declaration.LocalAssum (_, ty) ->
      (match Constr.kind (Reduction.whd_all env ty) with
       | Constr.Ind (i, _) -> is_ind string_ref i | _ -> false)
    | _ -> false in
  if block.Declarations.mind_nparams <> 0 || not (List.for_all string_field fields)
  then error "text model requires non-parameterized records with string fields";
  let names = List.rev fields |> List.mapi (fun i decl ->
    match Context.Rel.Declaration.get_name decl with
    | Name id ->
      let name = Id.to_string id in
      if String.for_all (function 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' -> true | _ -> false) name
      then "soma_" ^ name else Printf.sprintf "field%d" i
    | Anonymous -> Printf.sprintf "field%d" i) |> Array.of_list in
  let field i = names.(i) in
  let projections = Structures.Structure.find_projections env model_ind in
  let belongs_to_model c = List.exists (function
    | Some p -> Constant.CanOrd.equal c p | None -> false) projections in
  let unsupported () = error "unsupported runtime expression in TextApp (expected a string literal, append, model constructor, or field projection)" in
  let rec emit term =
    let head, args = Constr.decompose_app_list term in
    let apply body rest = emit (Constr.mkApp (body, Array.of_list rest)) in
    match Constr.kind head, args with
    | Constr.Rel 1, [] -> "state"
    | Constr.Rel 2, [] -> "input"
    | Constr.Lambda (_, _, body), arg :: rest -> apply (Vars.subst1 arg body) rest
    | Constr.LetIn (_, v, _, body), rest -> apply (Vars.subst1 v body) rest
    | Constr.Cast (v, _, _), rest -> apply v rest
    | Constr.Construct ((i, _), _), _ when is_ind string_ref i -> caption term
    | Constr.Construct ((i, 1), _), _ when is_ind (GlobRef.IndRef model_ind) i ->
      let args = List.mapi (fun i v -> field i ^ ": " ^ emit v) args in
      "Model(" ^ String.concat ", " args ^ ")"
    | Constr.Const (c, _), [a;b] when GlobRef.CanOrd.equal append_ref (GlobRef.ConstRef c) ->
      "(" ^ emit a ^ " + " ^ emit b ^ ")"
    | Constr.Proj (p, _, record), [] when is_ind (GlobRef.IndRef model_ind) (Projection.inductive p) -> emit record ^ "." ^ field (Projection.arg p)
    | Constr.Const (c, _), [record] when belongs_to_model c ->
      emit record ^ "." ^ field (Structures.Structure.projection_number env c)
    | Constr.Const cu, rest ->
      (match Environ.constant_value_in env cu with
       | body -> apply body rest
       | exception Environ.NotEvaluableConst _ -> unsupported ())
    | _ -> unsupported () in
  let call fn args = emit (Constr.mkApp (fn, Array.of_list args)) in
  let state = Constr.mkRel 1 and input = Constr.mkRel 2 in
  Printf.sprintf {|import SwiftUI

struct Model {
%s
}

func update(_ input: String, _ state: Model) -> Model {
    %s
}

struct MobileScreen: View {
    @State private var state = %s

    var body: some View {
        VStack {
            TextField(%s, text: Binding(
                get: { %s },
                set: { state = update($0, state) }
            ))
            Text(verbatim: %s)
        }
        .padding()
    }
}

@main struct SomaApp: App {
    var body: some Scene { WindowGroup { MobileScreen() } }
}
|} (String.concat "\n" (List.mapi (fun i _ -> "    let " ^ field i ^ ": String") fields))
    (call update [input; state]) (emit initial) (emit title) (call value [state]) (call label [state])

let build ~vo_file =
  let library = DirPath.make (List.rev_map Id.of_string ["Soma"; "Mobile"]) in
  let main = Libnames.qualid_of_ident (Id.of_string "main") in
  if List.exists (DirPath.equal library) (Library.loaded_libraries ()) then
    match Nametab.locate main with
    | exception Not_found -> ()
    | ref_ when DirPath.equal (Lib.current_dirpath false) (Nametab.dirpath_of_global ref_) ->
      let env = Global.env () in
      let ty, _ = Typeops.type_of_global_in_context env ref_ in
      let expected = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.app") in
      let text = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.text_app") in
      let head, _ = Constr.decompose_app_list (Reduction.whd_all env ty) in
      let source = match Constr.kind head with
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal expected (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let ty = Retyping.get_type_of env sigma term in
          Some (swift (EConstr.to_constr sigma (Vnorm.cbv_vm env sigma term ty)))
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal text (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          Some (text_swift env (EConstr.to_constr sigma term))
        | _ -> None in
      Option.iter (fun source ->
        let path = Filename.remove_extension vo_file ^ ".swift" in
        let temp, oc = Filename.open_temp_file ~temp_dir:(Filename.dirname path) ".mobile-" ".swift" in
        Fun.protect ~finally:(fun () -> close_out_noerr oc; if Sys.file_exists temp then Sys.remove temp)
          (fun () -> output_string oc source; close_out oc; Sys.rename temp path);
        SomaBuildInfo.publish_products [path]) source
    | _ -> ()
