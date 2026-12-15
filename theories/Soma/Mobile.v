(** Finite-state native mobile applications. Each button is a typed action.
    Lowering evaluates the application's own view and reducer on each model.
    A missing initial or successor model is rejected by the SwiftUI backend. *)
From Stdlib Require Import Lists.List Strings.String.
Import ListNotations.

Inductive control (A : Type) :=
| Label (caption : string)
| Button (caption : string) (action : A).
Arguments Label {A} _.
Arguments Button {A} _ _.

Record app := App {
  initial : option nat;
  screens : list (list (control (option nat)))
}.

Definition make_app {S A : Type} (equal : forall x y : S, {x = y} + {x <> y})
  (models : list S) (start : S) (update : A -> S -> S)
  (view : S -> list (control A)) : app :=
  let fix find (s : S) (xs : list S) : option nat :=
    match xs with
    | [] => None
    | h :: rest => if equal s h then Some O else option_map Datatypes.S (find s rest)
    end in
  let lower s c := match c with
    | Label title => Label title
    | Button title action => Button title (find (update action s) models)
    end in
  App (find start models) (map (fun s => map (lower s) (view s)) models).

(** A watch face can display a separate, checked summary for each screen. *)
Record complication_app := ComplicationApp {
  watch_application : app;
  complication_title : string;
  complication_values : list string
}.

Definition make_complication_app {S A : Type}
  (equal : forall x y : S, {x = y} + {x <> y})
  (models : list S) (start : S) (update : A -> S -> S)
  (view : S -> list (control A)) (title : string) (summary : S -> string) :=
  ComplicationApp (make_app equal models start update view) title (map summary models).

(** A read-only watch graph feed. The primary gesture applies [graph_action]
    to the current label visibility. The named integer metric powers its widget. *)
Record graph_app := GraphApp {
  graph_title : string;
  graph_metric : string;
  graph_face_title : string;
  graph_labels : bool;
  graph_action : bool -> bool
}.

(** Omitted families use the original summary. Rectangular slots have a
    caption and a value; inline and circular slots each have one value. *)
Record face_layout (A : Type) := FaceLayout {
  inline_face : option A;
  circular_face : option A;
  rectangular_face : option (string * A)
}.
Arguments FaceLayout {A} _ _ _.
Record family_complication_app := FamilyComplicationApp {
  family_application : complication_app;
  family_screens : list (face_layout string)
}.
Definition make_family_complication_app {S A : Type}
  (equal : forall x y : S, {x = y} + {x <> y})
  (models : list S) (start : S) (update : A -> S -> S)
  (view : S -> list (control A)) (title : string) (summary : S -> string)
  (layout : S -> face_layout string) :=
  FamilyComplicationApp (make_complication_app equal models start update view title summary)
    (map layout models).

Record metric_format := MetricFormat { metric_prefix : string; metric_suffix : string }.
Record family_graph_app := FamilyGraphApp {
  family_graph : graph_app;
  metric_layout : face_layout metric_format
}.

(** Opt in to a haptic and a brief scale animation on a sustained graph press. *)
Inductive hold_feedback_graph :=
| GraphHoldFeedback (graph : graph_app)
| FamilyGraphHoldFeedback (graph : family_graph_app).

(** Tap the graph to talk. A tap starts recording with a haptic and the next
    tap sends it (as does the 60-second limit or leaving the app); the reply
    plays and stays on screen until tapped. [soma watch] takes the HTTPS endpoint, the SPKI pin of its
    certificate and its bearer key as build options. *)
Inductive voice_graph :=
| GraphVoice (graph : graph_app)
| FamilyGraphVoice (graph : family_graph_app).

(** A controlled text field. The simulator calls [text_update] with the
    edited text and current model for each change. The backend lowers these
    functions directly and supports records of UTF-8 strings. *)
Record text_app (Model : Type) := TextApp {
  text_initial : Model;
  text_update : string -> Model -> Model;
  text_title : string;
  text_value : Model -> string;
  text_label : Model -> string
}.
Arguments TextApp {Model} _ _ _ _ _.

(** Names identify inherited tokens. Each reference carries its default.
    The four types prevent mixing unrelated dimensions at a call site. *)
Record color_token := ColorToken { color_name : string; red : nat; green : nat; blue : nat }.
Record space_token := SpaceToken { space_name : string; space_points : nat }.
Record border_token := BorderToken { border_name : string; border_points : nat }.
Record size_token := SizeToken { size_name : string; size_points : nat }.
Inductive token := ColorValue (c : color_token) | SpaceValue (s : space_token)
  | BorderValue (b : border_token) | SizeValue (s : size_token).
Inductive alignment := Leading | Centered | Trailing.
Inductive axis := Across | Down.
Inductive font_family := SystemFont | BundledFont (asset postscript : string).
Inductive font_weight := Regular | Medium | Bold.
Record text_role := TextRole { family : font_family; point_size : nat;
  weight : font_weight; line_gap : space_token }.
Record variant := Variant { foreground : color_token; background : color_token;
  edge : border_token; inset : space_token; minimum : size_token }.
Inductive operation_phase := Idle | Loading | Uploading | Recording | Completed | Cancelled | Failed.
Record action_appearance := ActionAppearance {
  normal_style : variant; pressed_style : variant; focused_style : variant;
  disabled_style : variant; pending_style : variant
}.
Inductive keyboard := PlainText | EmailAddress | WebAddress | Numeric.
Record route (P : Type) := Route { route_name : string }.
Arguments Route {P} _.
(** Named watch destinations use a stable wire representation for links and restoration.
    The validator runs before decoding data from outside the app. *)
Record watch_route (P : Type) := WatchRoute {
  watch_name : string; encode_parameter : P -> string;
  valid_parameter : string -> bool; decode_parameter : string -> P
}.
Arguments WatchRoute {P} _ _ _ _.
Record location := Location { location_name : string; location_parameter : string }.
Definition locate {P} (r : watch_route P) (p : P) :=
  Location (watch_name P r) (encode_parameter P r p).
Inductive navigation := Stay | Push (target : location) | Pop | ReturnToRoot.
(** Icons use a shared SVG viewBox of 24 by 24 and a filled polygon. *)
Record point := Point { px : nat; py : nat }.
Record icon := Icon { outline : list point }.

(** Composable controls parameterized by the application model. HTTP
    callbacks consume a UTF-8 response body or error and the current model. *)
#[warnings="-register-all"]
Inductive widget (M : Type) :=
| Readout (value : M -> string)
| Entry (title : string) (value : M -> string) (change : string -> M -> M)
| Press (title : string) (change : M -> M)
| Get (title : string) (url : M -> string) (success failure : string -> M -> M)
| Column (children : list (widget M))
| Row (children : list (widget M))
| Each (items : M -> list string) (render : string -> widget M)
| Post (title : string) (address content_type body : M -> string) (success failure : string -> M -> M)
| Upload (title : string) (address content_type file_ref : M -> string) (success failure : string -> M -> M)
| Photo (title : string) (captured : string -> M -> M) (cancelled denied : M -> M)
        (failure : string -> M -> M)
| RecordAudio (start_title stop_title : string) (finished : string -> M -> M)
              (denied : M -> M) (failure : string -> M -> M)
| Theme (overrides : list token) (child : widget M)
| Typography (role : text_role) (child : widget M)
| Layout (direction : axis) (align : alignment) (gap padding : space_token)
    (maximum_width : option nat) (children : list (widget M))
| Flexible
| Rule (ink : color_token) (thickness : border_token)
| ActionStyle (appearance : variant) (enabled : M -> bool) (child : widget M)
| Field (label prompt : string) (kind : keyboard) (value : M -> string)
    (change : string -> M -> M) (validation : M -> string)
| Choose (T : Type) (label : string) (choices : list T) (display : T -> string)
    (selected : M -> T) (change : T -> M -> M)
| When (visible : M -> bool) (child : widget M)
| Keyed (T : Type) (items : M -> list T) (key : T -> string) (render : T -> widget M)
| LinkTo (P : Type) (target : route P) (label : string) (parameter : M -> P)
    (destination : P -> widget M)
| Symbol (image : icon)
| IconPress (image : icon) (accessible_label : string) (change : M -> M)
| ImagePreview (label : string) (reference : M -> string)
| AudioPreview (label : string) (reference : M -> string)
| Operation (name : string) (child : widget M)
| OperationStatus (name : string)
| CancelOperation (name label : string)
| WhenOperation (name : string) (phase : operation_phase) (child : widget M)
| ActionStates (appearance : action_appearance) (enabled : M -> bool)
    (operation_name : string) (child : widget M)
| ScreenPalette (background text accent : color_token) (child : widget M)
| ActionRow (title : string) (normal pressed : variant) (change : M -> M)
| Destination (P : Type) (target : watch_route P) (screen : P -> widget M) (child : widget M)
| RouteLink (title : string) (target : M -> location)
| RestoreNavigation (key : string) (child : widget M)
| AfterSuccess (navigate : M -> navigation) (request : widget M)
(** One microphone button: the first tap starts recording (asking for the
    microphone if needed), the next sends it to the watch app's pinned voice
    endpoint, as do the recording limit and leaving the screen. [transcript]
    receives the endpoint's transcript once per recording; [denied] and
    [failure] receive a refused microphone or a recording or endpoint
    failure. [soma watch] takes the endpoint options of a [GraphVoice]. *)
| VoiceInput (transcript : string -> M -> M) (denied : M -> M) (failure : string -> M -> M)
(** [VoiceTurn] delivers heard text, reply text and optional base64 AAC in order.
    Requesting audio does not start playback. *)
| VoiceTurn (with_audio : bool) (heard reply audio : string -> M -> M)
    (denied : M -> M) (transcription_failure agent_failure : string -> M -> M).
Arguments Destination {M P} _ _ _.
Arguments RouteLink {M} _ _.
Arguments RestoreNavigation {M} _ _.
Arguments AfterSuccess {M} _ _.
Arguments VoiceInput {M} _ _ _.
Arguments VoiceTurn {M} _ _ _ _ _ _ _.
Arguments Readout {M} _.
Arguments Entry {M} _ _ _.
Arguments Press {M} _ _.
Arguments Get {M} _ _ _ _.
Arguments Column {M} _.
Arguments Row {M} _.
Arguments Each {M} _ _.
Arguments Post {M} _ _ _ _ _ _.
Arguments Upload {M} _ _ _ _ _ _.
Arguments Photo {M} _ _ _ _ _.
Arguments RecordAudio {M} _ _ _ _ _.


Record live_app (M : Type) := LiveApp {
  live_initial : M;
  persistence_key : option string;
  live_view : widget M
}.
Arguments LiveApp {M} _ _ _.

Record display_snapshot := SnapshotWithTarget {
  snapshot_summary : string;
  snapshot_layout : face_layout string;
  snapshot_target : option location
}.
Definition DisplaySnapshot summary layout := SnapshotWithTarget summary layout None.
Definition linked_snapshot {P} summary layout (r : watch_route P) (p : P) :=
  SnapshotWithTarget summary layout (Some (locate r p)).
Record live_complication_app (M : Type) := LiveComplicationApp {
  live_application : live_app M;
  live_face_title : string;
  live_snapshot : M -> display_snapshot
}.
Arguments LiveComplicationApp {M} _ _ _.
Definition make_live_complication_app {M} := @LiveComplicationApp M.

Arguments Theme {M} _ _.
Arguments Typography {M} _ _.
Arguments Layout {M} _ _ _ _ _ _.
Arguments Rule {M} _ _.
Arguments ActionStyle {M} _ _ _.
Arguments Field {M} _ _ _ _ _ _.
Arguments When {M} _ _.
Arguments Symbol {M} _.
Arguments IconPress {M} _ _ _.
Arguments ImagePreview {M} _ _.
Arguments AudioPreview {M} _ _.
Arguments Operation {M} _ _.
Arguments OperationStatus {M} _.
Arguments CancelOperation {M} _ _.
Arguments WhenOperation {M} _ _ _.
Arguments ActionRow {M} _ _ _ _.
Arguments ScreenPalette {M} _ _ _ _.
Arguments ActionStates {M} _ _ _ _.
Arguments Flexible {M}.
Arguments Choose {M T} _ _ _ _ _.
Arguments Keyed {M T} _ _ _.
Arguments LinkTo {M P} _ _ _ _.

Definition LeadingColumn {M} (spacing padding : space_token) (children : list (widget M)) :=
  Layout Down Leading spacing padding None children.
Definition HorizontalDivider {M} (ink : color_token) (thickness : border_token) : widget M :=
  Rule ink thickness.

(** Emit a standalone browser application alongside the SwiftUI source. *)
Record portable_app (M : Type) := PortableApp { portable_initial : M;
  portable_storage : option string; portable_view : widget M }.
Arguments PortableApp {M} _ _ _.
