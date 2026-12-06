"""Exercise the emitted HTML in a disposable headless Chrome profile."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

chrome = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
script = """
<script>
try {
  const check=(ok,msg)=>{if(!ok)throw Error(msg)};
  const buttons=()=>Array.from(document.querySelectorAll("button"));
  const field=document.querySelector("input");
  check(document.querySelector("label[for]").textContent==="Item name","field label");
  check(document.getElementById(field.getAttribute("aria-describedby")).textContent==="Enter an item name","field error");
  field.focus();field.value="runtime";field.dispatchEvent(new Event("input"));
  check(document.activeElement===field&&!field.hasAttribute("aria-describedby"),"controlled field");
  const add=document.querySelector('[aria-label="Add item"]');
  check(getComputedStyle(add).color==="rgb(20, 60, 120)","scoped color");
  const details=buttons().filter(b=>b.textContent==="Details");
  details[1].focus();add.click();
  check(buttons().filter(b=>b.textContent==="Details")[2]===details[1]&&document.activeElement===details[1],"keyed insertion");
  details[1].click();check(document.querySelector("main").textContent.includes("two"),"typed navigation");
  history.back();
  window.addEventListener("popstate",async()=>{
    try {
      const picker=document.querySelector("select");
      picker.value="1";picker.dispatchEvent(new Event("change"));
      check(!document.querySelector("input")&&document.querySelector("fieldset").disabled,"conditional form");
      picker.value="0";picker.dispatchEvent(new Event("change"));
      const field=document.querySelector("input");
      field.value="one";field.dispatchEvent(new Event("input"));
      document.querySelector('[aria-label="Add item"]').click();
      check(document.querySelector('[role=alert]').textContent==="Duplicate key: one","duplicate diagnostic");
      document.documentElement.dir="rtl";
      check(document.documentElement.scrollWidth<=innerWidth,"narrow RTL overflow");
      const oldRoot=root;
      let records=["one","two","three"];
      root=()=>keyed(records,id=>id,id=>h("input",{type:"text","aria-label":id}));
      draw();
      const survivor=document.querySelector('[aria-label="two"]');
      survivor.value="local typing";survivor.focus();survivor.setSelectionRange(1,4);
      records=["three","two"];draw();
      check(document.querySelector('[aria-label="two"]')===survivor&&document.activeElement===survivor&&survivor.value==="local typing"&&survivor.selectionStart===1&&survivor.selectionEnd===4,"keyed deletion and reorder");
      let sent=0,last,success="",failure="";
      const mediaRef=remember(new Blob(["audio"],{type:"audio/mp4"}));
      window.XMLHttpRequest=class {
        constructor(){last=this;this.upload={}}
        open(){}setRequestHeader(){}send(blob){sent++;check(blob.size===5,"upload bytes")}
        abort(){this.onabort()}
      };
      root=()=>group([request("send","Upload","https://example.invalid","audio/mp4",mediaRef,true,r=>success=r,r=>failure=r),
        preview("audio","Note",mediaRef),preview("img","Missing","gone")]);
      draw();
      check(document.querySelector("audio").controls&&document.querySelector("[role=status]").textContent==="Media file unavailable","media previews");
      const send=document.querySelector("button");send.click();send.click();send.onclick();
      check(sent===1&&send.disabled,"duplicate guard");
      last.upload.onprogress({lengthComputable:true,loaded:3,total:5});
      check(operations.get("send").value==="Uploading 60%","upload progress");
      operations.get("send").cancel();check(!send.disabled&&operations.get("send").value==="Cancelled","cancel");
      send.click();last.status=201;last.responseText="stored";last.onload();
      check(success==="stored"&&operations.get("send").value==="Completed","completion");
      send.click();last.onerror();check(failure&&operations.get("send").value==="Failed","failure");
      root=oldRoot;draw();
      if(document.fonts.size){
        const face=Array.from(document.fonts)[0];await face.load();check(face.status==="loaded","embedded font");
      }
      document.title="Soma portable passed";
    } catch(e){document.title=e.message}
  },{once:true});
} catch(e){document.title=e.message}
</script>
"""
with tempfile.TemporaryDirectory() as work:
    page = Path(work) / "portable.html"
    page.write_text(Path(sys.argv[1]).read_text() + script)
    proc = subprocess.run([chrome, "--headless=new", "--disable-gpu", "--no-first-run",
                           "--window-size=360,800", "--virtual-time-budget=5000", "--dump-dom",
                           "--user-data-dir=" + work + "/profile", page.as_uri()],
                          capture_output=True, text=True, check=True, timeout=45)
    if "<title>Soma portable passed</title>" not in proc.stdout:
        start = proc.stdout.find("<title>")
        sys.exit("Browser check failed: " + proc.stdout[start:proc.stdout.find("</title>", start)+8])
print("Portable browser interaction checks passed")
