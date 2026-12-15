module Option = Stdlib.Option
open SomaMobileTerms

let base64 s =
  let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/" in
  let n = String.length s in
  let byte i = if i<n then Char.code s.[i] else 0 in
  String.init (4*((n+2)/3)) (fun i ->
    let j = (i/4)*3 and k = i mod 4 in
    let bits = (byte j lsl 16) lor (byte (j+1) lsl 8) lor byte (j+2) in
    if j+k>n then '=' else alphabet.[(bits lsr ((3-k)*6)) land 63])

type output = {
  view : string;
  fonts : (string * string * string) list;
  records : string;
  css_defaults : string;
  routes : string;
  destinations : (string * string * string) list;
  restoration : string option;
  photo : bool;
  audio : bool;
  voice : bool;
  uploads : bool;
  previews : bool;
}

let generate ~source ~web ~assets env model root =
  let whd = Reduction.whd_all env in
  let tag x = fst (constructor (whd x)) and args x = snd (constructor (whd x)) in
  let num x = nat (whd x) in
  let str x = string_value (whd x) in
  let rec closed_list x = match constructor (whd x) with
    | 1,[_] -> [] | 2,[_;head;tail] -> head :: closed_list tail
    | _ -> error "expected a static list" in
  let _,emit,call,records = model_backend ~web env model in
  let state=Constr.mkRel 1 and input=Constr.mkRel 2 in
  let apply f x = Constr.mkApp (f,[|x|]) in
  let quote = js_string in
  let value f=call f [state] in
  let join=String.concat "," in
  let fn name args=name ^ "(" ^ join args ^ ")" in
  let node name props children=fn "h" [quote name;props;"["^join children^"]"] in
  let event f=if web then "()=>set("^value f^")" else "{ store.set("^value f^") }" in
  let change f=if web then "input=>set("^call f [input;state]^")" else "{ input in store.set("^call f [input;state]^") }" in
  let defaults=Hashtbl.create 8 and routes=ref [] in
  let seq=ref 0 and fonts=ref [] and photo=ref false and audio=ref false and voice=ref false and uploads=ref false and previews=ref false in
  let token kind t =
    match args t with
    | n::vs ->
      let name=str n in
      if name="" || not (String.for_all (function 'a'..'z'|'A'..'Z'|'0'..'9'|'-'|'_'->true|_->false) name)
      then error "token names must contain only ASCII letters, digits, hyphens or underscores";
      let vs=List.map num vs in
      let css,swift=match vs with
        | [r;g;b] when List.for_all (fun v->v<=255) vs ->
          Printf.sprintf "#%02x%02x%02x" r g b,Printf.sprintf "Color(red: %d/255.0, green: %d/255.0, blue: %d/255.0)" r g b
        | [n] -> string_of_int n ^ "px", string_of_int n
        | _ -> error "color channels must be in the range 0 through 255" in
      "--soma-" ^ kind ^ "-" ^ name,(css,swift)
    | _ -> error "invalid token" in
  let token_kind = [|"color";"space";"border";"size"|] in
  let font asset ps =
    let rel=str asset and name=str ps in
    if not (Filename.is_relative rel) || List.mem ".." (String.split_on_char '/' rel) then error "expected a relative font asset path";
    let path=Filename.concat (Filename.dirname source) rel in
    let data=match Hashtbl.find_opt assets path with
      | Some data -> data
      | None ->
        if not (Sys.file_exists path) then error ("missing font asset: "^rel);
        let inputs=SomaBuildInfo.prepare_inputs ~tools:[] [path] in
        let data=try In_channel.with_open_bin path In_channel.input_all with Sys_error _->error ("missing font asset: "^rel) in
        if not (List.exists (fun prefix->String.starts_with ~prefix data) ["\000\001\000\000";"OTTO";"true"]) then
          error ("expected a TrueType or OpenType font: "^rel);
        SomaBuildInfo.publish_inputs inputs;
        Hashtbl.add assets path data; data in
    let alias="soma" ^ Digest.to_hex (Digest.string data) in
    if not (List.exists (fun (a,_,_) -> a=alias) !fonts) then fonts:=(alias,base64 data,name)::!fonts;
    alias in
  let rec widget ?on_success depth scope operation term =
    incr seq;
    let id=match operation with None->quote ("widget-"^string_of_int !seq) | Some s->s in
    let render=widget depth scope operation in
    let kids xs=List.map render (closed_list xs) in
    let tok kind t=let key,(css,swift)=token kind t in
      if web then begin
        (match Hashtbl.find_opt defaults key with
         | Some old when old<>css -> error ("inconsistent default for "^key^"; use Theme for an override")
         | _ -> Hashtbl.replace defaults key css);
        "var("^key^","^css^")"
      end else Option.value ~default:swift (List.assoc_opt key scope) in
    let color=tok "color" and space=tok "space" and border=tok "border" and size=tok "size" in
    let style v prefix = match args v with
      | [fg;bg;e;i;s] ->
        let vals=[color fg;color bg;border e;space i;size s] in
        if web then List.map2 (fun key v -> "--"^prefix^key^":"^v) ["fg";"bg";"edge";"inset";"size"] vals |> String.concat ";"
        else "MobileButton(" ^ join (List.map2 (fun k v->k^":"^v) ["fg";"bg";"edge";"inset";"size"] vals) ^ ")"
      | _->error "invalid action variant" in
    let stack name children=name ^ " {\n" ^ String.concat "\n" children ^ "\n}" in
    let wrap style children=node "section" ("{style:"^quote style^"}") children in
    let row_item=Constr.mkRel (depth+3) in
    let iv=emit row_item in
    let inner f=widget (depth+1) scope operation (apply f row_item) in
    let svg image=match args image with
      | [pts] -> closed_list pts |> List.map (fun p -> match args p with
        | [x;y] -> let x=num x and y=num y in
          if x>24 || y>24 then error "icon points must fit the 24 by 24 viewBox";
          if web then Printf.sprintf "%d,%d" x y else Printf.sprintf "CGPoint(x:%d,y:%d)" x y
        | _ -> error "invalid icon point") |> (fun pts -> if web then fn "symbols" [quote(String.concat " " pts)] else "MobileIcon(points:["^join pts^"])" )
      | _ -> error "invalid icon" in
    match constructor (whd term) with
    | 1,[_;f] -> if web then fn "text" [value f] else "Text(verbatim:"^value f^").fixedSize(horizontal:false,vertical:true)"
    | 2,[_;title;v;c] -> if web then fn "field" [emit title;emit title;quote "text";value v;change c;quote ""]
      else "TextField("^emit title^",text:Binding(get:{"^value v^"},set:"^change c^"))"
    | 3,[_;title;c] -> if web then fn "button" [emit title;event c] else "Button(action:"^event c^"){Text(verbatim:"^emit title^")}"
    | (4|8|9 as i),_::title::url::rest ->
      let mime,body,s,f=match rest with
        | [s;f]->None,None,s,f | [m;b;s;f]->Some(value m),Some(value b),s,f | _->error "invalid request" in
      if i=9 then uploads:=true;
      if web then fn "request" [id;emit title;value url;Option.value ~default:"null" mime;Option.value ~default:"null" body;string_of_bool(i=9);change s;change f]
      else let payload=match mime,body with Some m,Some b->", payload: ."^(if i=9 then "file" else "text")^"("^b^"), mime:"^m |_->"" in
        let navigate = Option.fold ~none:"" ~some:(fun f -> ", navigate:{state in "^value f^"}") on_success in
        "Button { store.send("^value url^payload^", operation:"^id^navigate^", success:{input,state in "^call s [input;state]^"}, failure:{input,state in "^call f [input;state]^"}) } label:{Text(verbatim:"^emit title^")}.disabled(store.busy("^id^"))"
    | (5|6 as i),[_;xs] -> if web then wrap ("display:flex;flex-direction:"^(if i=5 then "column" else "row;flex-wrap:wrap")) (kids xs) else stack (if i=5 then "VStack" else "HStack") (kids xs)
    | 7,[_;items;r] -> if web then "group(("^value items^").map("^iv^"=>"^inner r^"))" else
      "ForEach(Array(("^value items^" as [String]).enumerated()),id:\\.offset){_,"^iv^" in "^inner r^"}"
    | 10,[_;title;c;x;d;f] ->
      photo:=true;
      if web then fn "photo" [id;emit title;change c;event x;event d;change f] else
      "PhotoButton(title:"^emit title^", captured:"^change c^", cancelled:"^event x^", denied:"^event d^", failure:"^change f^", report:{store.report("^id^",$0)})"
    | 11,[_;start;stop;c;d;f] ->
      audio:=true;
      if web then fn "audio" [id;emit start;emit stop;change c;event d;change f] else
      "AudioButtons(startTitle:"^emit start^", stopTitle:"^emit stop^", finished:"^change c^", denied:"^event d^", failure:"^change f^", report:{store.report("^id^",$0)})"
    | 12,[_;overrides;child] ->
      let entries=closed_list overrides |> List.map (fun t->token token_kind.(tag t-1) (List.hd(args t))) in
      if web then wrap (String.concat ";" (List.map(fun(k,(v,_))->k^":"^v) entries)) [render child]
      else widget depth (List.rev_append (List.map(fun(k,(_,v))->k,v) entries) scope) operation child
    | 13,[_;role;child] -> (match args role with
      | [family;points;weight;gap] ->
        let p=num points and w=tag weight in
        if p=0 then error "text role size must be positive";
        let css,sw=match args family with
          | [] -> "system-ui","nil" | [asset;ps]->font asset ps,emit ps | _ -> error "invalid font family" in
        if web then wrap (Printf.sprintf "font-family:%s;font-size:%grem;font-weight:%d;line-height:calc(1em + %s)" css (float p /. 16.) [|400;500;700|].(w-1) (space gap)) [render child]
        else render child^Printf.sprintf ".modifier(MobileType(family:%s,points:%d,weight:.%s,gap:%s))" sw p [|"regular";"medium";"bold"|].(w-1) (space gap)
      | _ -> error "invalid text role")
    | 14,[_;axis;al;g;p;width;xs] ->
      let across=tag axis=1 and a=tag al-1 in
      let maxw=match args width with [_;n]->Some(string_of_int(num n)) |_->None in
      if web then wrap ("display:flex;flex-direction:"^(if across then "row;flex-wrap:wrap" else "column")^";gap:"^space g^";padding:"^space p^";"^(if across then "justify-content:" else "align-items:")^[|"start";"center";"end"|].(a)^Option.fold ~none:"" ~some:(fun w->";max-inline-size:"^w^"px") maxw) (kids xs)
      else let al=[|"leading";"center";"trailing"|].(a) in
        let children=kids xs in
        let col=stack ("VStack(alignment:."^al^",spacing:"^space g^")") children in
        let layout=if across then stack "ViewThatFits(in:.horizontal)" [stack ("HStack(spacing:"^space g^")") children;col] else col in
        layout^".padding("^space p^").frame(maxWidth:"^Option.value ~default:".infinity" maxw^",alignment:."^al^")"
    | 15,[_] -> if web then wrap "flex:1" [] else "Spacer(minLength:0)"
    | 16,[_;c;b] -> if web then node "div" ("{role:'separator',style:"^quote("background:"^color c^";height:"^border b)^"}") [] else "Rectangle().fill("^color c^").frame(height:"^border b^").accessibilityHidden(true)"
    | 17,[_;v;enabled;child] ->
      if web then node "fieldset" ("{class:'action',disabled:!("^value enabled^"),style:"^quote(style v "")^"}") [render child]
      else render child^".buttonStyle("^style v ""^").disabled(!("^value enabled^"))"
    | 18,[_;label;prompt;k;v;c;err] ->
      if web then fn "field" [emit label;emit prompt;quote [|"text";"email";"url";"text"|].(tag k-1);value v;change c;value err;quote (if tag k=4 then "numeric" else "")]
      else "MobileField(label:"^emit label^",prompt:"^emit prompt^",keyboard:."^[|"default";"emailAddress";"URL";"numberPad"|].(tag k-1)^",text:Binding(get:{"^value v^"},set:"^change c^"),error:"^value err^")"
    | 19,[_;_;label;options;display;selected;c] ->
      let choices=closed_list options in
      if web then fn "choose" [emit label;"["^join(List.map(fun x->"["^emit x^","^call display [x]^"]") choices)^"]";value selected;change c]
      else stack ("Picker("^emit label^",selection:Binding(get:{"^value selected^"},set:"^change c^"))") (List.map(fun x->"Text(verbatim:"^call display [x]^").tag("^emit x^")") choices)
    | 20,[_;show;child] -> if web then "group("^value show^"?["^render child^"]:[])" else "Group { if "^value show^" { "^render child^" } }"
    | 21,[_;_;items;k;r] -> if web then fn "keyed" [value items;iv^"=>"^call k [row_item];iv^"=>"^inner r]
      else "MobileRows(items:"^value items^",key:{"^iv^" in "^call k [row_item]^"}){"^iv^" in "^inner r^"}"
    | 22,[_;_;route;label;param;dest] ->
      let name=List.hd(List.rev(args route)) in
      if web then
        let site=quote ("link-"^string_of_int !seq) in
        let context=List.init depth (fun i->"item"^string_of_int(i+1)) in
        let destination="("^join(iv::context)^")=>"^inner dest in
        routes:=fn "routes.set" [site;destination] :: !routes;
        fn "link" [site;emit name;emit label;value param;"["^join context^"]"]
      else "MobileLink(title:"^emit label^",parameter:"^value param^"){"^iv^" in "^inner dest^"}"
    | 23,[_;image] -> if web then svg image else svg image^".accessibilityHidden(true)"
    | 24,[_;image;label;c] -> if str label="" then error "icon-only buttons require an accessible label";
      if web then node "button" ("{type:'button','aria-label':"^emit label^",onclick:"^event c^"}") [svg image]
      else "Button(action:"^event c^"){"^svg image^"}.accessibilityLabel(Text(verbatim:"^emit label^"))"
    | (25|26 as i),[_;label;ref_] -> previews:=true;
      if web then fn "preview" [quote(if i=25 then "img" else "audio");emit label;value ref_] else
      "MobilePreview(label:"^emit label^",reference:"^value ref_^",audio:"^string_of_bool(i=26)^")"
    | 27,[_;name;child] -> widget depth scope (Some(emit name)) child
    | 28,[_;name] -> if web then node "span" ("{role:'status',text:operations.get("^emit name^")?.value||'Idle'}") []
      else "MobileStatus(value:store.status["^emit name^"] ?? \"Idle\")"
    | 29,[_;name;label] -> if web then fn "button" [emit label;"()=>operations.get("^emit name^")?.cancel?.()";"{disabled:!operations.get("^emit name^")?.cancel}"]
      else "Button("^emit label^"){store.cancel("^emit name^")}.disabled(!store.busy("^emit name^"))"
    | 30,[_;name;phase;child] ->
      let phase = quote [|"Idle";"Loading";"Uploading";"Recording";"Completed";"Cancelled";"Failed"|].(tag phase-1) in
      if web then "group((operations.get("^emit name^")?.value||'Idle').split(' ')[0]==="^phase^"?["^render child^"]:[])"
      else "Group { if (store.status["^emit name^"] ?? \"Idle\").split(separator: \" \").first == "^phase^" {"^render child^"} }"
    | 31,[_;v;enabled;operation_name;child] ->
      (match args v with
       | [base;pressed;focused;disabled;pending] ->
         let name=emit operation_name in
         let child=widget depth scope (Some name) child in
         if web then node "fieldset" ("{class:'action states',disabled:!("^value enabled^"),'data-busy':!!operations.get("^name^")?.cancel,style:" ^
           quote(String.concat ";" (List.map2 style [base;pressed;focused;disabled;pending] ["";"pressed-";"focused-";"disabled-";"pending-"]))^"}") [child]
         else child ^ ".buttonStyle(MobileStates(normal:" ^ style base "" ^ ",pressed:" ^ style pressed "" ^
           ",focused:" ^ style focused "" ^ ",disabled:" ^ style disabled "" ^ ",pending:" ^ style pending "" ^
           ",busy:store.busy("^name^"))).disabled(!("^value enabled^"))"
       | _ -> error "invalid action states")
    | 32,[_;bg;fg;accent;child] ->
      if web then wrap ("min-height:100vh;background:"^color bg^";color:"^color fg^";accent-color:"^color accent) [render child]
      else render child^".foregroundStyle("^color fg^").tint("^color accent^").preference(key: MobileScreenBackground.self, value: "^color bg^")"
    | 33,[_;title;normal;pressed;change] ->
      if web then node "div" ("{class:'action row-action',style:"^quote(style normal ""^";"^style pressed "pressed-")^"}")
        [fn "button" [emit title;event change]]
      else "Button(action:"^event change^"){Text(verbatim:"^emit title^")}.buttonStyle(MobileActionRow(normal:"^
        style normal ""^",pressed:"^style pressed ""^"))"
    | 35,[_;title;target] when not web ->
      "NavigationLink(value:"^value target^"){Text(verbatim:"^emit title^")}.disabled(!store.accepts("^value target^"))"
    | 38,_ when web -> error "VoiceInput needs a LiveApp built with soma watch; a PortableApp also renders in the browser"
    | 38,[_;transcript;denied;failure] ->
      voice:=true;
      "SomaVoiceButton(transcript:"^change transcript^", denied:"^event denied^", failure:"^change failure^", report:{store.report("^id^",$0)})"
    | 39,_ when web -> error "VoiceTurn requires a watch LiveApp"
    | 39,[_;with_audio;heard;reply;audio;denied;failure;agent_failure] ->
      voice:=true;
      "SomaVoiceButton(transcript:"^change heard^", denied:"^event denied^", failure:"^change failure^
      ", reply:"^change reply^", audio:"^change audio^", agentFailure:"^change agent_failure^
      ", withAudio:"^emit with_audio^", report:{store.report("^id^",$0)})"
    | 37,[_;f;request] when not web ->
      if not (List.mem (tag request) [4;8;9]) then error "AfterSuccess expects Get, Post or Upload";
      widget ~on_success:f depth scope operation request
    | _ -> error "unsupported portable widget" in
  let destinations = ref [] and restoration = ref None in
  let rec root_view t = match constructor (whd t) with
    | 34,[_;_;route;screen;child] when not web ->
      let name,valid,decode = match args route with
        | [_;name;_;valid;decode] -> str name,valid,decode | _ -> error "expected WatchRoute" in
      if name = "" || List.exists (fun (n,_,_) -> n=name) !destinations then
        error "watch destination names must be nonempty and unique";
      let parameter = Constr.mkRel 3 in
      let view = widget 1 [] None (apply screen (apply decode parameter)) in
      destinations := (name,call valid [parameter],view) :: !destinations;
      root_view child
    | 36,[_;key;child] when not web ->
      if !restoration <> None || str key = "" then error "expected one nonempty navigation restoration key";
      restoration := Some (emit key); root_view child
    | _ -> widget 0 [] None t in
  let view=root_view root in
  let css=Hashtbl.to_seq defaults |> List.of_seq |> List.sort compare |> List.map(fun(k,v)->k^":"^v) |> String.concat ";" in
  { view; destinations = !destinations; restoration = !restoration; fonts = !fonts; records = records (); css_defaults = css;
    routes = String.concat ";\n" (List.rev !routes);
    photo = !photo; audio = !audio; voice = !voice; uploads = !uploads; previews = !previews }
