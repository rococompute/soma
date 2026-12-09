(* Browser runtime for the checked Mobile widget tree. State and event
   reducers are emitted as JavaScript functions by the model compiler. *)
let header = {|<!doctype html>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Soma</title><style>
*{box-sizing:border-box}body{font:1rem system-ui;margin:1rem}button,input,select{font:inherit;max-inline-size:100%}
section,label{display:flex;flex-direction:column;min-width:0}span,label,button{overflow-wrap:anywhere}
button{cursor:pointer}button:active{opacity:.65}button:focus-visible{outline:3px solid Highlight}button:disabled{opacity:.5}
fieldset.action{border:0;margin:0;padding:0;min-inline-size:0}.action button{color:var(--fg);background:var(--bg);border:var(--edge) solid currentColor;padding:var(--inset);min-block-size:var(--size)}
.action.states button:focus-visible{color:var(--focused-fg);background-color:var(--focused-bg);padding:var(--focused-inset);min-block-size:var(--focused-size);border-width:var(--focused-edge)}
.row-action,.row-action button{width:100%;text-align:start;white-space:normal}.row-action button:active,.action.states button:active{color:var(--pressed-fg);background-color:var(--pressed-bg);padding:var(--pressed-inset);min-block-size:var(--pressed-size);border-width:var(--pressed-edge)}
.action.states button:disabled{color:var(--disabled-fg);background-color:var(--disabled-bg);padding:var(--disabled-inset);min-block-size:var(--disabled-size);border-width:var(--disabled-edge)}
.action.states[data-busy] button{color:var(--pending-fg);background-color:var(--pending-bg);padding:var(--pending-inset);min-block-size:var(--pending-size);border-width:var(--pending-edge)}
[role=separator]{align-self:stretch}svg{height:1.2em;width:1.2em;fill:currentColor}img,audio{max-width:100%}
</style><main></main><script>
"use strict";
const h=(tag,props={},children=[],key=null)=>({tag,props,children:children.flat(Infinity).filter(Boolean),key});
const text=s=>h("span",{text:s});
const button=(title,run,props={})=>h("button",{type:"button",onclick:run,...props},[text(title)]);
const group=children=>h("section",{},children);
function patch(parent,node,v){
  if(!node || node.localName!==v.tag){
    const el=["svg","polygon"].includes(v.tag)?document.createElementNS("http://www.w3.org/2000/svg",v.tag):document.createElement(v.tag);
    if(node)node.replaceWith(el);else parent.append(el); node=el;
  }
  const old=node._v?.props||{}, p=v.props;
  for(const k of new Set([...Object.keys(old),...Object.keys(p)])){
    const val=p[k]; if(k==="value"||old[k]===val)continue;
    if(k.startsWith("on"))node[k]=val||null;
    else if(k==="text")node.textContent=val??"";
    else if(k==="style")node.style.cssText=val||"";
    else if(val===false||val==null)node.removeAttribute(k);
    else node.setAttribute(k,val===true?"":val);
  }
  node._v=v;
  if(p.text==null){
    const existing=Array.from(node.children), keyed=new Map(existing.filter(x=>x._v?.key!=null).map(x=>[x._v.key,x]));
    let index=0;const used=new Set();
    for(const child of v.children){
      const prior=child.key!=null?keyed.get(child.key):(existing[index]?._v?.key==null?existing[index]:null);
      const el=patch(node,used.has(prior)?null:prior,child);
      used.add(el);
      if(node.children[index]!==el)node.insertBefore(el,node.children[index]||null);
      index++;
    }
    existing.forEach(el=>{if(!used.has(el))el.remove()});
  }
  if(p.value!=null && node.value!==String(p.value))node.value=p.value;
  return node;
}
const operations=new Map(), files=new Map(), routes=new Map();
let fieldCounter=0;
function draw(){
  fieldCounter=0;
  let v=root();
  for(const entry of history.state?.somaRoutes||[]){
    const route=routes.get(entry.site); if(!route)break;
    v=h("section",{style:entry.style},[button("Back",()=>history.back()),route(entry.param,...entry.context)]);
  }
  const active=document.activeElement, sel=active instanceof HTMLInputElement && active.type==="text"?[active.selectionStart,active.selectionEnd]:null;
  patch(document.querySelector("main"),document.querySelector("main").firstElementChild,v);
  if(active.isConnected && document.activeElement!==active){active.focus();if(sel)active.setSelectionRange(...sel)}
}
onpopstate=draw;
function set(next){state=next;if(storage) localStorage.setItem(storage,JSON.stringify(next));draw()}
function link(site,name,title,param,context){
  return button(title,e=>{
    const computed=getComputedStyle(e.currentTarget), props=["font-family","font-weight","font-size","line-height",...Array.from(computed).filter(k=>k.startsWith("--soma-"))];
    const style=props.map(k=>k+":"+computed.getPropertyValue(k)).join(";");
    history.pushState({somaRoutes:[...(history.state?.somaRoutes||[]),{site,name,param,context,style}]},"","#"+encodeURIComponent(name));draw()
  });
}
function field(label,prompt,type,value,change,error,inputmode=""){
  const id="field-"+(++fieldCounter);
  return h("section",{},[h("label",{for:id,text:label}),h("input",{id,type,inputmode,placeholder:prompt,value,oninput:e=>change(e.target.value),
    "aria-invalid":error?"true":null,"aria-describedby":error?id+"-error":null}),h("span",{id:id+"-error","aria-live":"polite",text:error})]);
}
function choose(label,choices,selected,change){
  const ix=choices.findIndex(c=>JSON.stringify(c[0])===JSON.stringify(selected));
  return h("label",{},[text(label),h("select",{value:String(ix),onchange:e=>change(choices[+e.target.value][0])},
    choices.map(([_,name],i)=>h("option",{value:String(i),text:name})))]);
}
function keyed(items,key,render){
  const seen=new Set(),rows=[];
  for(const item of items){const k=key(item);if(seen.has(k))return h("span",{role:"alert",text:"Duplicate key: "+k});
    seen.add(k);rows.push(h("section",{},[render(item)],k))}
  return group(rows);
}
function status(id,value,cancel=null){operations.set(id,{value,cancel});draw()}
function request(id,title,url,mime,body,file,success,failure){
  const busy=!!operations.get(id)?.cancel;
  return button(title,()=>{
    if(operations.get(id)?.cancel)return;
    const xhr=new XMLHttpRequest();
    const fail=msg=>{status(id,"Failed");failure(msg)};
    try{
      const address=new URL(url);if(!["http:","https:"].includes(address.protocol))throw Error("Invalid HTTP URL");
      xhr.open(mime==null?"GET":"POST",address);
      if(mime!=null)xhr.setRequestHeader("Content-Type",mime);
      const payload=file?files.get(body)?.blob:body;
      if(file&&!payload)throw Error("Media file unavailable");
      const cancel=()=>xhr.abort();
      xhr.upload.onprogress=e=>{if(e.lengthComputable)status(id,"Uploading "+Math.floor(e.loaded/e.total*100)+"%",cancel)};
      xhr.onload=()=>{if(xhr.status>=200&&xhr.status<300){status(id,"Completed");success(xhr.responseText)}else fail("HTTP "+xhr.status)};
      xhr.onerror=()=>fail("Network request failed");xhr.onabort=()=>status(id,"Cancelled");
      status(id,file?"Uploading":"Loading",cancel);xhr.send(payload??null);
    }catch(e){fail(e.message)}
  },{disabled:busy,"aria-busy":String(busy)});
}
function remember(blob){const id=crypto.randomUUID();files.set(id,{blob,url:URL.createObjectURL(blob)});return id}
function photo(id,title,done,cancel,denied,fail){
  return button(title,async()=>{
    if(operations.get(id)?.cancel)return;
    const dialog=document.createElement("dialog"), video=document.createElement("video");
    video.autoplay=true;video.playsInline=true;video.muted=true;video.style.maxWidth="100%";
    const take=document.createElement("button"),close=document.createElement("button");
    take.textContent=title;close.textContent="Cancel";take.disabled=true;
    dialog.setAttribute("aria-label",title);dialog.append(video,take,close);
    let stream,active=true;
    function finish(){
      active=false;stream?.getTracks().forEach(track=>track.stop());video.srcObject=null;
      if(dialog.open)dialog.close();dialog.remove();
    }
    function dismiss(){if(active){finish();status(id,"Cancelled");cancel()}}
    close.onclick=dismiss;dialog.oncancel=e=>{e.preventDefault();dismiss()};
    try{
      status(id,"Loading",dismiss);
      stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:"environment"}}});
      if(!active){finish();return}
      document.body.append(dialog);dialog.showModal();video.srcObject=stream;
      await video.play();take.disabled=false;
      take.onclick=()=>{
        take.disabled=true;
        const canvas=document.createElement("canvas");canvas.width=video.videoWidth;canvas.height=video.videoHeight;
        canvas.getContext("2d").drawImage(video,0,0);
        canvas.toBlob(blob=>{
          if(!active)return;finish();
          if(blob){status(id,"Completed");done(remember(blob))}else{status(id,"Failed");fail("Unable to encode photo")}
        },"image/jpeg");
      };
    }catch(e){
      if(!active)return;finish();status(id,"Failed");if(e.name==="NotAllowedError")denied();else fail(e.message);
    }
  },{disabled:!!operations.get(id)?.cancel});
}
const recorders=new Map();
function audio(id,start,stop,done,denied,fail){
  return group([button(start,async()=>{
    if(recorders.has(id))return;
    recorders.set(id,null);status(id,"Requesting microphone");
    let stream;
    try{stream=await navigator.mediaDevices.getUserMedia({audio:true});
      const options=MediaRecorder.isTypeSupported("audio/mp4")?{mimeType:"audio/mp4"}:{};
      const recorder=new MediaRecorder(stream,options),chunks=[];
      recorder.ondataavailable=e=>chunks.push(e.data);
      recorder.onstop=()=>{stream.getTracks().forEach(t=>t.stop());recorders.delete(id);
        if(operations.get(id)?.value==="Cancelled")return;
        status(id,"Completed");done(remember(new Blob(chunks,{type:recorder.mimeType})))};
      recorder.start();recorders.set(id,recorder);
      status(id,"Recording",()=>{status(id,"Cancelled");recorder.stop()});
    }catch(e){stream?.getTracks().forEach(t=>t.stop());recorders.delete(id);status(id,"Failed");if(e.name==="NotAllowedError")denied();else fail(e.message)}
  },{disabled:recorders.has(id)}),button(stop,()=>recorders.get(id)?.stop(),{disabled:recorders.get(id)?.state!=="recording"})]);
}
function preview(kind,label,ref){
  if(!ref)return group([]);const media=files.get(ref);
  return media?h(kind,{src:media.url,alt:label,"aria-label":label,controls:kind==="audio"}):h("span",{role:"status",text:"Media file unavailable"});
}
function symbols(points){return h("svg",{viewBox:"0 0 24 24","aria-hidden":"true"},[h("polygon",{points})])}
|}
