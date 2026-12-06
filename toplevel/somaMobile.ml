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
let model_backend env model =
  let is_ind gr i = GlobRef.CanOrd.equal gr (GlobRef.IndRef i) in
  let string_ref = Rocqlib.lib_ref "core.string.type" in
  let append_ref = Nametab.global (Libnames.qualid_of_string "Stdlib.Strings.String.append") in
  let model_ind = match Constr.kind (Reduction.whd_all env model) with
    | Constr.Ind (i, _) when Structures.Structure.mem env i -> i
    | _ -> error "mobile model must be a record" in
  let block, packet = Inductive.lookup_mind_specif env model_ind in
  let fields, _ = packet.Declarations.mind_nf_lc.(0) in
  let list_ref = Rocqlib.lib_ref "core.list.type" in
  let is_string ty = match Constr.kind (Reduction.whd_all env ty) with
    | Constr.Ind (i, _) -> is_ind string_ref i | _ -> false in
  let field_type decl = match decl with
    | Context.Rel.Declaration.LocalAssum (_, ty) ->
      let head, args = Constr.decompose_app_list (Reduction.whd_all env ty) in
      (match Constr.kind head, args with
       | Constr.Ind (i, _), [item] when is_ind list_ref i && is_string item -> "[String]"
       | _ when is_string ty -> "String"
       | _ -> error "mobile model fields must be strings or lists of strings")
    | _ -> error "mobile model fields must be stored values" in
  if block.Declarations.mind_nparams <> 0 then error "expected a non-parameterized mobile model";
  let types = List.map field_type (List.rev fields) in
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
  let unsupported () = error "unsupported runtime expression in mobile model" in
  let rec emit term =
    let head, args = Constr.decompose_app_list term in
    let apply body rest = emit (Constr.mkApp (body, Array.of_list rest)) in
    match Constr.kind head, args with
    | Constr.Rel 1, [] -> "state"
    | Constr.Rel 2, [] -> "input"
    | Constr.Rel n, [] when n >= 3 -> "item" ^ string_of_int (n - 2)
    | Constr.Construct ((i, 1), _), [_] when is_ind list_ref i -> "[]"
    | Constr.Construct ((i, 2), _), [_; x; xs] when is_ind list_ref i ->
      "([" ^ emit x ^ "] + " ^ emit xs ^ ")"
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
  let declarations = List.mapi (fun i ty -> "    let " ^ field i ^ ": " ^ ty) types in
  String.concat "\n" declarations, emit, call

let text_swift env main =
  let model, initial, update, title, value, label =
    match constructor (Reduction.whd_all env main) with
    | 1, [m; i; u; t; v; l] -> m, i, u, t, v, l
    | _ -> error "expected a closed TextApp declaration" in
  let declarations, emit, call = model_backend env model in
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
|} declarations
    (call update [input; state]) (emit initial) (emit title) (call value [state]) (call label [state])

let live_swift env main =
  let whd = Reduction.whd_all env in
  let model, initial, key, root = match constructor (whd main) with
    | 1, [m; i; k; r] -> m, i, k, r
    | _ -> error "expected a closed LiveApp declaration" in
  let declarations, emit, call = model_backend env model in
  let state = Constr.mkRel 1 and input = Constr.mkRel 2 in
  let key = match constructor (whd key) with
    | 1, [_; s] -> emit s
    | 2, [_] -> "nil"
    | _ -> error "expected an optional persistence key" in
  let photo = ref false and audio = ref false and upload = ref false in
  let result f = "{ input in store.set(" ^ call f [input; state] ^ ") }" in
  let event f = "{ store.set(" ^ call f [state] ^ ") }" in
  let rec widget depth indent term =
    let pad = String.make indent ' ' in
    let nested children = String.concat "\n" (List.map (widget depth (indent+4)) children) in
    let rec children xs = match constructor (whd xs) with
      | 1, [_] -> []
      | 2, [_; x; rest] -> x :: children rest
      | _ -> error "expected a static list of child widgets; use Each for model data" in
    match constructor (whd term) with
    | 1, [_; value] -> pad ^ "Text(verbatim: " ^ call value [state] ^ ")"
    | 2, [_; title; value; change] ->
      Printf.sprintf "%sTextField(%s, text: Binding(get: { %s }, set: { input in store.set(%s) }))"
        pad (emit title) (call value [state]) (call change [input; state])
    | 3, [_; title; change] ->
      Printf.sprintf "%sButton { store.set(%s) } label: { Text(verbatim: %s) }"
        pad (call change [state]) (emit title)
    | 4, [_; title; url; success; failure] ->
      Printf.sprintf "%sButton { store.send(%s, success: { input, state in %s }, failure: { input, state in %s }) } label: { Text(verbatim: %s) }"
        pad (call url [state]) (call success [input; state]) (call failure [input; state]) (emit title)
    | (5 | 6 as tag), [_; xs] ->
      pad ^ (if tag=5 then "VStack" else "HStack") ^ " {\n" ^ nested (children xs) ^ "\n" ^ pad ^ "}"
    | 7, [_; items; render] ->
      let item = Constr.mkRel (depth+3) in
      let child = Constr.mkApp (render, [|item|]) in
      Printf.sprintf "%sForEach(Array((%s as [String]).enumerated()), id: \\.offset) { _, %s in\n%s\n%s}"
        pad (call items [state]) (emit item) (widget (depth+1) (indent+4) child) pad
    | (8 | 9 as tag), [_; title; address; mime; body; success; failure] ->
      let payload = if tag = 8 then "text" else (upload := true; "file") in
      Printf.sprintf "%sButton { store.send(%s, payload: .%s(%s), mime: %s, success: { input, state in %s }, failure: { input, state in %s }) } label: { Text(verbatim: %s) }"
        pad (call address [state]) payload (call body [state]) (call mime [state])
        (call success [input; state]) (call failure [input; state]) (emit title)
    | 10, [_; title; captured; cancelled; denied; failure] ->
      photo := true;
      Printf.sprintf "%sPhotoButton(title: %s, captured: %s, cancelled: %s, denied: %s, failure: %s)"
        pad (emit title) (result captured) (event cancelled) (event denied) (result failure)
    | 11, [_; start; stop; finished; denied; failure] ->
      audio := true;
      Printf.sprintf "%sAudioButtons(startTitle: %s, stopTitle: %s, finished: %s, denied: %s, failure: %s)"
        pad (emit start) (emit stop) (result finished) (event denied) (result failure)
    | _ -> error "unsupported mobile widget" in
  let view = widget 0 12 root in
  let support = String.concat "\n" [
    (if !photo || !audio then "import AVFoundation\nimport UIKit" else "");
    (if !upload || !photo || !audio then SomaMobileMedia.files else "");
    (if !photo then SomaMobileMedia.photo else "");
    (if !audio then SomaMobileMedia.audio else "")] in
  let file_case = if !upload then "case file(String)" else "" in
  let send_file = if !upload then {|case .file(let reference):
                    let file = try MediaFiles.resolve(reference)
                    (data, response) = try await URLSession.shared.upload(for: httpRequest, fromFile: file)|} else "" in
  Printf.sprintf {|import Foundation
import SwiftUI
%s

enum Payload { case text(String); %s }

struct Model: Codable {
%s
}

@MainActor final class Store: ObservableObject {
    @Published private(set) var state: Model
    private let key: String? = %s
    private var request: Task<Void, Never>?

    init() {
        if let key, let data = UserDefaults.standard.data(forKey: "soma.mobile." + key),
           let saved = try? JSONDecoder().decode(Model.self, from: data) {
            state = saved
        } else {
            state = %s
        }
    }

    func set(_ next: Model) {
        if let key, let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: "soma.mobile." + key)
        }
        state = next
    }

    func send(_ address: String, payload: Payload? = nil, mime: String? = nil, success: @escaping (String, Model) -> Model,
             failure: @escaping (String, Model) -> Model) {
        if payload == nil { request?.cancel() }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else {
            set(failure("Invalid HTTP URL", state))
            return
        }
        var httpRequest = URLRequest(url: url)
        if let mime {
            guard !mime.isEmpty, !mime.contains("\r"), !mime.contains("\n") else {
                set(failure("Invalid content type", state)); return
            }
            httpRequest.httpMethod = "POST"
            httpRequest.setValue(mime, forHTTPHeaderField: "Content-Type")
        }
        let task = Task {
            do {
                let data: Data, response: URLResponse
                switch payload {
                case nil: (data, response) = try await URLSession.shared.data(for: httpRequest)
                case .text(let text):
                    (data, response) = try await URLSession.shared.upload(for: httpRequest, from: Data(text.utf8))
                %s
                }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard (200..<300).contains(http.statusCode) else {
                    set(failure("HTTP \(http.statusCode)", state))
                    return
                }
                if payload != nil {
                    set(success(String(decoding: data, as: UTF8.self), state))
                    return
                }
                guard let body = String(data: data, encoding: .utf8) else {
                    set(failure("Invalid UTF-8 response", state))
                    return
                }
                set(success(body, state))
            } catch {
                if !Task.isCancelled { set(failure(error.localizedDescription, state)) }
            }
        }
        if payload == nil { request = task }
    }
}

struct MobileScreen: View {
    @ObservedObject var store: Store
    private var state: Model { store.state }

    var body: some View {
        ScrollView {
%s
        }
        .padding()
    }
}

@main struct SomaApp: App {
    @StateObject private var store = Store()
    var body: some Scene { WindowGroup { MobileScreen(store: store) } }
}
|} support file_case declarations key (emit initial) send_file view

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
      let live = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.live_app") in
      let head, _ = Constr.decompose_app_list (Reduction.whd_all env ty) in
      let source = match Constr.kind head with
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal expected (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let ty = Retyping.get_type_of env sigma term in
          Some (swift (EConstr.to_constr sigma (Vnorm.cbv_vm env sigma term ty)))
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal text (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          Some (text_swift env (EConstr.to_constr sigma term))
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal live (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          Some (live_swift env (EConstr.to_constr sigma term))
        | _ -> None in
      Option.iter (fun source ->
        let path = Filename.remove_extension vo_file ^ ".swift" in
        let temp, oc = Filename.open_temp_file ~temp_dir:(Filename.dirname path) ".mobile-" ".swift" in
        Fun.protect ~finally:(fun () -> close_out_noerr oc; if Sys.file_exists temp then Sys.remove temp)
          (fun () -> output_string oc source; close_out oc; Sys.rename temp path);
        SomaBuildInfo.publish_products [path]) source
    | _ -> ()
