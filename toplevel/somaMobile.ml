module Option = Stdlib.Option
open Names
open SomaMobileTerms

let control count term = match constructor term with
  | 1, [_; title] -> ".label(" ^ caption title ^ ")"
  | 2, [_; title; target] ->
    let target = index target in
    if target >= count then error "button target exceeds the screen table";
    ".button(" ^ caption title ^ ", " ^ string_of_int target ^ ")"
  | _ -> error "unknown control"

let swift ?face main =
  match constructor main with
  | 1, [first; screens] ->
    let first = index first in
    let screens = list (list (fun c -> c)) screens in
    let count = List.length screens in
    if first >= count then error "initial state exceeds the screen table";
    let row controls = "    [" ^ String.concat ", " (List.map (control count) controls) ^ "]" in
    let watch_update = match face with
      | None -> ""
      | Some values ->
        if List.length values <> count then error "expected one complication value per screen";
        "\n#if SOMA_WATCH_FACE\n        .onChange(of: state, initial: true) { _, index in SomaFace.publish(index) }\n#endif" in
    let state_declaration = match face with
      | None -> "    @State private var state = initialScreen"
      | Some _ -> {|#if SOMA_WATCH_FACE
    @State private var state = SomaFace.screen
#else
    @State private var state = initialScreen
#endif|} in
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
%s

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
        .padding()%s
    }
}

@main struct SomaApp: App {
    var body: some Scene { WindowGroup { MobileScreen() } }
}
|} first (String.concat ",\n" (List.map row screens)) state_declaration watch_update
  | _ -> error "expected a Mobile.app"

let text_swift env main =
  let model, initial, update, title, value, label =
    match constructor (Reduction.whd_all env main) with
    | 1, [m; i; u; t; v; l] -> m, i, u, t, v, l
    | _ -> error "expected a closed TextApp declaration" in
  let declarations, emit, call, nested_types = model_backend env model in
  let state = Constr.mkRel 1 and input = Constr.mkRel 2 in
  Printf.sprintf {|import SwiftUI

%s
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
|} (nested_types ()) declarations
    (call update [input; state]) (emit initial) (emit title) (call value [state]) (call label [state])

exception Extended_widget

let live_swift ?portable ?projection env main =
  let whd = Reduction.whd_all env in
  let model, initial, key, root = match constructor (whd main) with
    | 1, [m; i; k; r] -> m, i, k, r
    | _ -> error "expected a closed LiveApp declaration" in
  let declarations, emit, call, nested_types = model_backend ~snapshot:(Option.is_some projection) env model in
  let state = Constr.mkRel 1 and input = Constr.mkRel 2 in
  let key = match constructor (whd key) with
    | 1, [_; s] -> emit s
    | 2, [_] -> "nil"
    | _ -> error "expected an optional persistence key" in
  let photo = ref false and audio = ref false and voice = ref false and upload = ref false in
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
    | _ -> raise Extended_widget in
  let view,fonts,preview = match portable with
    | None -> widget 0 12 root,[],false
    | Some (ui : SomaMobilePortable.output) ->
      photo := ui.photo; audio := ui.audio; voice := ui.voice; upload := ui.uploads;
      ui.view, ui.fonts, ui.previews in
  let destinations, restoration = match portable with
    | Some ui -> ui.destinations,ui.restoration | None -> [],None in
  let navigable = destinations <> [] || Option.is_some restoration in
  let switches f = String.concat "\n" (List.map (fun (name,valid,screen) ->
    "case " ^ swift_string name ^ ": " ^ f valid screen) destinations) in
  let validation = switches (fun valid _ ->
    "return { (item1: String) in " ^ valid ^ " }(route.parameter)") in
  let view = if not navigable then view else
    "if let route { let item1 = route.parameter; switch route.name {\n" ^
    switches (fun _ screen -> screen) ^ "\ndefault: EmptyView() } } else { " ^ view ^ " }" in
  let window = if navigable then
    "NavigationStack(path:$store.path) { MobileScreen(store:store).navigationDestination(for:SomaLocation.self) { route in MobileScreen(store:store, route:route) } }.onOpenURL { store.open($0) }"
    else if Option.is_some portable then "NavigationStack { MobileScreen(store: store) }" else "MobileScreen(store: store)" in
  let records = match portable with Some ui -> ui.records | None -> nested_types () in
  let publisher, publish = match projection with
    | None -> "", ""
    | Some project ->
      "\n#if SOMA_WATCH_FACE\n    private func publishSnapshot() {\n        SomaLiveFace.publish(" ^
        call project [state] ^ ")\n    }\n#endif\n",
      "\n#if SOMA_WATCH_FACE\n        publishSnapshot()\n#endif" in
  let register_fonts = match fonts with [] -> "" | _ ->
    let embedded = List.map (fun (alias,data,_) ->
      "private let " ^ alias ^ " = Data(base64Encoded: \"" ^ data ^ "\")") fonts in
    String.concat "\n" embedded ^ "\nfunc registerSomaFonts() {\n" ^
      String.concat "\n" (List.map (fun (alias,_,_) ->
        "if let bytes = " ^ alias ^ ", let provider = CGDataProvider(data: bytes as CFData), let font = CGFont(provider) { CTFontManagerRegisterGraphicsFont(font, nil) }") fonts) ^ "\n}" in
  let font_init = if fonts=[] then "" else "init() { registerSomaFonts() }" in
  let support = String.concat "\n" [
    (if navigable then "// soma-navigation" else "");
    (* The packager adds the voice runtime (SomaVoiceButton) and its endpoint settings. *)
    (if !voice then "// soma-requires: watch-voice" else ""); register_fonts; SomaMobileViews.common; (if preview then SomaMobileViews.preview else "");
    (if !photo || !audio then "import AVFoundation\nimport UIKit" else "");
    (if !upload || !photo || !audio || preview then SomaMobileMedia.files else "");
    (if !photo then SomaMobileMedia.photo else "");
    (if !audio then SomaMobileMedia.audio else "")] in
  let file_case = if !upload then "case file(String)" else "" in
  let send_file = if !upload then {|case .file(let reference):
                    let file = try MediaFiles.resolve(reference)
                    (data, response) = try await URLSession.shared.upload(for: httpRequest, fromFile: file, delegate: progress)|} else "" in
  Printf.sprintf {|import Foundation
import SwiftUI
%s

#if !SOMA_WATCH_FACE
struct SomaLocation: Hashable, Codable { let name, parameter: String }
#endif
enum SomaNavigation { case stay, push(SomaLocation), pop, root }
enum Payload { case text(String); %s }

%s
struct Model: Codable, Hashable {
%s
}

@MainActor final class Store: ObservableObject {
    @Published private(set) var state: Model
    private let key: String? = %s
    private var request: Task<Void, Never>?
%s
    @Published private(set) var status: [String: String] = [:]
    private var operations: [String: Task<Void, Never>] = [:]
    private var generations: [String: UUID] = [:]
    private let restorationKey: String? = %s
    @Published var path: [SomaLocation] = [] {
        didSet {
            if let restorationKey, let data = try? JSONEncoder().encode(path) {
                UserDefaults.standard.set(data, forKey: "soma.navigation." + restorationKey)
            }
        }
    }
    func accepts(_ route: SomaLocation) -> Bool {
        switch route.name {
        %s
        default: return false
        }
    }
    func navigate(_ operation: SomaNavigation) {
        switch operation {
        case .stay: break
        case .push(let route): if accepts(route) { path.append(route) }
        case .pop: if !path.isEmpty { path.removeLast() }
        case .root: path = []
        }
    }
    func open(_ url: URL) {
        guard let scheme = Bundle.main.object(forInfoDictionaryKey:"SomaNavigationScheme") as? String,
              url.scheme?.lowercased() == scheme else { return }
        guard url.host == "route", let parts = URLComponents(url:url, resolvingAgainstBaseURL:false),
              let query = parts.queryItems, query.count == 2,
              let name = query.first(where: { $0.name == "name" })?.value,
              let parameter = query.first(where: { $0.name == "parameter" })?.value else { path = []; return }
        let route = SomaLocation(name:name, parameter:parameter)
        path = accepts(route) ? [route] : []
    }
    func report(_ operation: String, _ value: String) { status[operation] = value }
    func busy(_ operation: String) -> Bool { operations[operation] != nil }
    func cancel(_ operation: String) {
        operations.removeValue(forKey: operation)?.cancel()
        generations.removeValue(forKey: operation)
        report(operation, "Cancelled")
    }

    init() {
        if let key, let data = UserDefaults.standard.data(forKey: "soma.mobile." + key),
           let saved = try? JSONDecoder().decode(Model.self, from: data) {
            state = saved
        } else {
            state = %s
        }
        if let restorationKey, let data = UserDefaults.standard.data(forKey:"soma.navigation." + restorationKey),
           let saved = try? JSONDecoder().decode([SomaLocation].self, from:data) {
            path = Array(saved.prefix(while: accepts))
        }%s
    }

    func set(_ next: Model) {
        if let key, let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: "soma.mobile." + key)
        }
        state = next%s
    }

    func send(_ address: String, payload: Payload? = nil, mime: String? = nil, operation: String? = nil, navigate onSuccess: @escaping (Model) -> SomaNavigation = { _ in .stay }, success: @escaping (String, Model) -> Model,
             failure: @escaping (String, Model) -> Model) {
        if let operation, busy(operation) { return }
        if operation == nil && payload == nil { request?.cancel() }
        func fail(_ message: String) {
            if let operation { report(operation, "Failed") }
            set(failure(message, state))
        }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else {
            fail("Invalid HTTP URL")
            return
        }
        var httpRequest = URLRequest(url: url)
        if let mime {
            guard !mime.isEmpty, !mime.contains("\r"), !mime.contains("\n") else {
                fail("Invalid content type"); return
            }
            httpRequest.httpMethod = "POST"
            httpRequest.setValue(mime, forHTTPHeaderField: "Content-Type")
        }
        let generation = UUID()
        if let operation {
            generations[operation] = generation
            report(operation, payload == nil ? "Loading" : "Uploading")
        }
        let progress = UploadProgress { [weak self] percent in
            Task { @MainActor in
                if let self, let operation, self.generations[operation] == generation {
                    self.report(operation, "Uploading " + String(percent) + "%%")
                }
            }
        }
        let task = Task {
            defer {
                if let operation, generations[operation] == generation {
                    generations[operation] = nil
                    operations[operation] = nil
                }
            }
            do {
                let data: Data, response: URLResponse
                switch payload {
                case nil: (data, response) = try await URLSession.shared.data(for: httpRequest)
                case .text(let text):
                    (data, response) = try await URLSession.shared.upload(for: httpRequest, from: Data(text.utf8), delegate: progress)
                %s
                }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard (200..<300).contains(http.statusCode) else {
                    fail("HTTP \(http.statusCode)")
                    return
                }
                if let operation { report(operation, "Completed") }
                let body: String
                if payload != nil {
                    body = String(decoding: data, as: UTF8.self)
                } else if let decoded = String(data: data, encoding: .utf8) {
                    body = decoded
                } else {
                    fail("Invalid UTF-8 response")
                    return
                }
                set(success(body, state))
                navigate(onSuccess(state))
            } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
            }
        }
        if let operation { operations[operation] = task } else if payload == nil { request = task }
    }
}

struct MobileScreen: View {
    @ObservedObject var store: Store
    var route: SomaLocation? = nil
    private var state: Model { store.state }

    var body: some View {
        ScrollView {
%s
        }
        .padding()
        .backgroundPreferenceValue(MobileScreenBackground.self) { ($0 ?? .clear).ignoresSafeArea() }
    }
}

@main struct SomaApp: App {
    @StateObject private var store = Store()
    %s
    var body: some Scene { WindowGroup { %s } }
}
|} support file_case records declarations key publisher (Option.value ~default:"nil" restoration) validation (emit initial) publish publish send_file view font_init window

let face_layout format layout =
  let optional render term = match constructor term with
    | 1, [_; v] -> render v | 2, [_] -> "nil" | _ -> error "expected an optional face layout" in
  let rectangle term = match constructor term with
    | 1, [_;_;label;value] -> "(" ^ caption label ^ ", " ^ format value ^ ")"
    | _ -> error "expected a rectangular face label and value" in
  match constructor layout with
  | 1, [_;inline;circular;rectangular] ->
    Printf.sprintf "SomaFaceLayout(inline: %s, circular: %s, rectangular: %s)"
      (optional format inline) (optional format circular) (optional rectangle rectangular)
  | _ -> error "expected a FaceLayout"

let unwrap_face wrapped term =
  if not wrapped then term, None else match constructor term with
    | 1, [base;layout] -> base, Some layout
    | _ -> error "expected an application with complication layouts"

let build ~source ~vo_file =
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
      let portable = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.portable_app") in
      let face_app = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.complication_app") in
      let live_face = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.live_complication_app") in
      let graph_app = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.graph_app") in
      let family_face = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.family_complication_app") in
      let family_graph = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.family_graph_app") in
      let feedback_graph = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.hold_feedback_graph") in
      let voice_graph = Nametab.global (Libnames.qualid_of_string "Soma.Mobile.voice_graph") in
      let is i name = GlobRef.CanOrd.equal name (GlobRef.IndRef i) in
      let face_source = ref None in
      let html = ref None in
      let source = match Constr.kind head with
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal expected (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let ty = Retyping.get_type_of env sigma term in
          Some (swift (EConstr.to_constr sigma (Vnorm.cbv_vm env sigma term ty)))
        | Constr.Ind (i, _) when is i graph_app || is i family_graph || is i feedback_graph || is i voice_graph ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let normalize t = EConstr.to_constr sigma
            (Vnorm.cbv_vm env sigma t (Retyping.get_type_of env sigma t)) in
          let bool t = match constructor t with
            | 1, [] -> "true" | 2, [] -> "false" | _ -> error "expected a boolean" in
          let graph = normalize term in
          let wrapped = is i feedback_graph || is i voice_graph in
          let graph, family = if wrapped then match constructor graph with
            | 1, [graph] -> graph, false
            | 2, [graph] -> graph, true
            | _ -> error "expected a graph with a hold action"
            else graph, is i family_graph in
          let base, layout = unwrap_face family graph in
          let format term = match constructor term with
            | 1, [prefix;suffix] -> caption prefix ^ " + value + " ^ caption suffix
            | _ -> error "expected a MetricFormat" in
          let layout = Option.fold ~none:"SomaFaceLayout()" ~some:(face_layout format) layout in
          (match constructor base with
           | 1, [title; metric; face; initial; action] ->
             let apply name =
               let value = Nametab.global (Libnames.qualid_of_string ("Corelib.Init.Datatypes." ^ name)) in
               let _, arg = Evd.fresh_global env sigma value in
               bool (normalize (EConstr.mkApp (EConstr.of_constr action, [|arg|]))) in
             face_source := Some (Printf.sprintf {|enum SomaGraphModel {
    static let title = %s
    static func layout(_ value: String) -> SomaFaceLayout { %s }
    static let metric = %s
    static let faceTitle = %s
    static let holdFeedback = %s
    static let initialLabels = %s
    static func primaryAction(_ labels: Bool) -> Bool { labels ? %s : %s }
}
|} (caption title) layout (caption metric) (caption face) (string_of_bool (is i feedback_graph)) (bool initial) (apply "true") (apply "false"));
             (* The packager adds the voice runtime and its endpoint settings. *)
             let voice = if is i voice_graph then "// soma-requires: watch-voice\n" else "" in
             Some ("// soma-requires: watch-graph\n" ^ voice ^ "import SwiftUI\n@main struct SomaApp: App { var body: some Scene { WindowGroup { SomaGraphView() } } }\n")
           | _ -> error "expected a Mobile.graph_app")
        | Constr.Ind (i, _) when is i face_app || is i family_face ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let ty = Retyping.get_type_of env sigma term in
          let base, layout = unwrap_face (is i family_face) (EConstr.to_constr sigma (Vnorm.cbv_vm env sigma term ty)) in
          (match constructor base with
           | 1, [app; title; values] ->
             let values = list caption values in
             let source = swift ~face:values app in
             let first = match constructor app with
               | 1, [first; _] -> index first | _ -> error "expected a Mobile.app" in
             let layout = match layout with
               | None -> "static func layout(_ index: Int) -> SomaFaceLayout { SomaFaceLayout() }"
               | Some rows ->
                 let rows = list (face_layout caption) rows in
                 if List.length rows <> List.length values then error "expected one face layout per screen";
                 "static let layouts = [" ^ String.concat ", " rows ^ "]\n    static func layout(_ index: Int) -> SomaFaceLayout { layouts[index] }" in
             face_source := Some (Printf.sprintf
               "enum SomaFaceModel {\n    static let title = %s\n    static let initial = %d\n    static let values: [String] = [%s]\n    %s\n}\n"
               (caption title) first (String.concat ", " values) layout);
             Some source
           | _ -> error "expected a Mobile.complication_app")
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal text (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          Some (text_swift env (EConstr.to_constr sigma term))
        | Constr.Ind (i, _) when is i live || is i live_face ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let main = EConstr.to_constr sigma term in
          let main, projection = if is i live then main,None else
            match constructor (Reduction.whd_all env main) with
            | 1,[model;app;title;project] ->
              let normalize t =
                let t = EConstr.of_constr t in
                EConstr.to_constr sigma (Vnorm.cbv_vm env sigma t (Retyping.get_type_of env sigma t)) in
              let initial = match constructor (Reduction.whd_all env app) with
                | 1,[_;initial;_;_] -> initial | _ -> error "expected LiveApp" in
              let _,emit,_,_ = model_backend ~snapshot:true env model in
              let snapshot = emit (normalize (Constr.mkApp (project,[|initial|]))) in
              face_source := Some (Printf.sprintf
                "// soma-live-snapshot\nenum SomaLiveModel {\n    static let title = %s\n    static let initial = %s\n}\n"
                (caption (normalize title)) snapshot);
              app,Some project
            | _ -> error "expected LiveComplicationApp" in
          (try Some (live_swift ?projection env main) with Extended_widget ->
            match constructor (Reduction.whd_all env main) with
            | 1,[m;_;_;root] ->
              let portable = SomaMobilePortable.generate ~source ~web:false ~assets:(Hashtbl.create 4) env m root in
              Some (live_swift ~portable ?projection env main)
            | _ -> error "expected LiveApp")
        | Constr.Ind (i, _) when GlobRef.CanOrd.equal portable (GlobRef.IndRef i) ->
          let sigma, term = Evd.fresh_global env (Evd.from_env env) ref_ in
          let main = EConstr.to_constr sigma term in
          (match constructor (Reduction.whd_all env main) with
           | 1,[m;init;key;root] ->
             let assets = Hashtbl.create 4 in
             let generate web = SomaMobilePortable.generate ~source ~web ~assets env m root in
             let native = generate false in
             let browser = generate true in
             let _,emit,_,_ = model_backend ~web:true env m in
             let storage = match constructor (Reduction.whd_all env key) with
               | 1,[_;k]->emit k | _->"null" in
             let css = List.map (fun (name,data,_)->"@font-face{font-family:"^name^";src:url(data:font/ttf;base64,"^data^")}") browser.fonts |> String.concat "\n" in
             html := Some (SomaMobileBrowser.header ^ "\nconst css=document.createElement('style');css.textContent=" ^ js_string (":root{"^browser.css_defaults^"}"^css) ^
               ";document.head.append(css);\nconst storage=" ^ storage ^ ";let state=" ^ emit init ^
               ";try{if(storage && localStorage.getItem(storage))state=JSON.parse(localStorage.getItem(storage))}catch{}\nfunction root(){return " ^
               browser.view ^ "}\n" ^ browser.routes ^ ";\ndraw();</script>\n");
             Some (live_swift ~portable:native env main)
           | _ -> error "expected PortableApp")
        | _ -> None in
      Option.iter (fun source ->
        let write ext source =
        let path = Filename.remove_extension vo_file ^ ext in
        let temp, oc = Filename.open_temp_file ~temp_dir:(Filename.dirname path) ".mobile-" ".swift" in
        Fun.protect ~finally:(fun () -> close_out_noerr oc; if Sys.file_exists temp then Sys.remove temp)
          (fun () -> output_string oc source; close_out oc; Sys.rename temp path);
        path in
        let swift = write ".swift" source in
        SomaBuildInfo.publish_products (swift :: Option.to_list (Option.map (write ".html") !html) @ Option.to_list (Option.map (write ".complication.swift") !face_source))) source
    | _ -> ()
