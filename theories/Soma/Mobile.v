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
              (denied : M -> M) (failure : string -> M -> M).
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
