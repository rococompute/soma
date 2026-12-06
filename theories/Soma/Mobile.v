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
