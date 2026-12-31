const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");
const scripts = require("../Browser/Extension/manifest.json").content_scripts[0].js;
const overlay = scripts.map(file => fs.readFileSync("Browser/Extension/" + file,"utf8")).join("\n");
const events = {};
let changed;
class Link {
  constructor(href) { this.href=href; }
  hasAttribute() {return false;}
}
const location = {origin:"https://sample.test", href:"https://sample.test/watch"};
const svgElement = (_,tag)=>({tag,append(){},setAttribute(){}});
const document = {
  createElementNS:svgElement,
  title:"Episode 7 & Q+A #2 · 日本語",
  createElement:()=>({append(){},setAttribute(){},style:{},attachShadow:()=>({append(){}}),addEventListener(){}}),
  addEventListener:(name,f)=>events[name]=f
};
const chrome = {storage:{local:{get:()=>({})}, onChanged:{addListener:f=>changed=f}}};
vm.runInNewContext(overlay,
  {document,location,window:{addEventListener(){}},chrome,HTMLAnchorElement:Link,URL});
const url="https://example.test/movie.mp4?a=1&b=2";
function click(href,props={}) {
  let blocked=false;
  events.click({isTrusted:true,button:0,composedPath:()=>[new Link(href)],preventDefault:()=>blocked=true,...props});
  return blocked;
}
assert(!click(url));
changed({"capture:https://sample.test":{newValue:true}},"local");
assert(!click(url,{shiftKey:true}));
assert(!click(url,{isTrusted:false}));
assert(!click("https://example.test/page"));
assert(!click("file:///tmp/file.zip"));
assert(click(url));
assert.equal(new URL(location.href).searchParams.get("url"),url);
assert.equal(new URL(location.href).searchParams.get("title"),document.title);
console.log("Extension click capture, bypass and handoff passed");

// The floating button passes the selected direct Story when a real HTTP source exists.
const originalListener = changed;
function sendPlayer(host, src, protectedVideo=false, preset="", path="/stories/sample/123/", expectDirect=false) {
  const watch = "https://"+host+path;
  const page = new URL(watch);
  const callbacks = {};
  let menu, button;
  const video = {
    videoHeight:720,duration:80,dataset:{bitrate:"2000000"},currentSrc:src,src:"",mediaKeys:protectedVideo ? {} : null,
    getBoundingClientRect:()=>({width:400,height:400,left:0,top:0,bottom:400,right:400}),
    closest:()=>null,querySelectorAll:()=>[]
  };
  const dom = {
    createElementNS:svgElement,
    title:"Example Story",documentElement:{append(){}},
    addEventListener:(name,cb)=>callbacks[name]=cb,
    querySelectorAll:()=>[video],
    createElement:()=>({append(child){this.child=child;},setAttribute(k,v){this[k]=v;},style:{setProperty(){}},attachShadow:()=>({append(b,m){button=b;menu=m;}}),
      addEventListener:(name,cb)=>callbacks['button'+name]=cb})
  };
  vm.runInNewContext(overlay,
    {document:dom,location:page,chrome,URL,innerWidth:900,window:{addEventListener(){}},
      requestAnimationFrame:fn=>fn(),getComputedStyle:()=>({visibility:"visible"})});
  changed({["quality:"+page.origin]:{newValue:"720"}},"local");
  callbacks.pointermove({clientX:100,clientY:100});
  assert.match(button.title,/720p playing .*≈20.0 MB/);
  assert.equal(button.child.tag,"svg");
  assert.ok(!button.textContent);
  assert.equal(button["aria-label"],"Download video");
  assert.equal(menu["aria-label"],"Download quality");
  if (preset) {
    menu.value = preset;
    callbacks.buttonchange({isTrusted:true, stopPropagation(){}});
    assert.equal(page.searchParams.get("quality"),preset);
  } else callbacks.buttonclick({isTrusted:true,stopPropagation(){}});
  assert.equal(page.searchParams.get("quality"),preset || "720");
  assert.equal(page.searchParams.get('url'),expectDirect ? src : watch);
  return page.searchParams.get("clip");
}
const fbClip = "https://video.test.fbcdn.net/c.mp4?sig=x&part=2";
const igClip = "https://video.test.cdninstagram.com/c.mp4";
assert.equal(sendPlayer("www.facebook.com",fbClip),fbClip);
assert.equal(sendPlayer("www.facebook.com",fbClip,false,"1080"),fbClip);
assert.equal(sendPlayer("www.instagram.com",igClip),igClip);
assert.equal(sendPlayer("www.instagram.com","blob:https://www.instagram.com/test"),null);
assert.equal(sendPlayer("www.facebook.com",fbClip,true),null);
assert.equal(sendPlayer("www.facebook.com","https://video.fbcdn.net.invalid/clip.mp4"),null);
console.log("Facebook and Instagram Story button sources passed");
assert.equal(sendPlayer("sample.test","https://cdn.example.org/master.m3u8?token=temporary",false,"720",
  "/view_video.php?viewkey=fixture"),null);
const playlist = "https://cdn.example.org/master.m3u8?token=temporary";
sendPlayer("www.youtube.com",playlist,false,"","/watch?v=fixture");
sendPlayer("youtube.com.example.org",playlist,false,"","/watch?v=fixture",true);
sendPlayer("sample.test",playlist,false,"","/view_video.php?viewkey=",true);
sendPlayer("sample.test",playlist,false,"","/other?viewkey=fixture",true);
console.log("Watch page rules, domain boundaries, quality and direct fallback passed");
changed = originalListener;
const originKey="capture:https://sample.test";
changed({captureAll:{newValue:true},[originKey]:{newValue:false}},"local");
assert(!click(url));
changed({[originKey]:{newValue:undefined}},"local");
assert(click(url));
assert(click("https://sample.test/download?response-content-disposition=attachment%3Bfilename%3Dfile"));
assert(!click("https://sample.test/photo.jpg"));
changed({captureTypes:{newValue:{media:false,images:true,documents:true}}},"local");
assert(!click(url));
assert(click("https://sample.test/test%2Epdf?token=abc"));
assert(click("https://sample.test/picture.JPG"));
assert(!click("https://sample.test/picture.JPG",{metaKey:true}));
assert(!click("https://user:password@example.test/doc.pdf"));
assert(!click("blob:https://example.test/movie.mp4"));
assert(click("magnet:?xt=urn:btih:example"));
changed({captureAll:{newValue:false}},"local");
assert(!click("https://sample.test/test.pdf"));
console.log("Global capture, per-site exceptions, file filters and bypass passed");
changed({captureAll:{newValue:true},captureTypes:{newValue:{attachments:true}}},"local");
const trigger = {dataset:{downloadUrl:"https://sample.test/download?id=7"},matches:()=>true};
assert(click("", {composedPath:()=>[trigger]}));
assert.equal(new URL(location.href).searchParams.get("url"),trigger.dataset.downloadUrl);
assert(!click("", {composedPath:()=>[trigger],isTrusted:false}));
assert(!click("", {composedPath:()=>[trigger],shiftKey:true}));
trigger.dataset.downloadUrl = "javascript:alert(1)";
assert(!click("", {composedPath:()=>[trigger]}));
console.log("Scripted download button and bypass passed");

// Exercise the generated Firefox scripts, including the promise-based storage API.
(async () => {
  const signed = "https://cdn.test/opaque?response-content-disposition=attachment%3B%20filename%3D%22sample.mkv%22&sig=a%2Bb%3D";
  const browser = {
    runtime:{getURL:()=> "moz-extension://sample/"},
    storage:{local:{get:async()=>({captureTypes:{media:true,attachments:false}})},
      onChanged:{addListener:f=>changed=f}}
  };
  const code = require("../Browser/Firefox/manifest.json").content_scripts[0].js.map(file=>fs.readFileSync("Browser/Firefox/"+file,"utf8")).join("\n");
  vm.runInNewContext(code,{document,location,window:{addEventListener(){}},browser,HTMLAnchorElement:Link,URL});
  await new Promise(resolve=>setImmediate(resolve));
  assert(click(signed));
  assert.equal(new URL(location.href).searchParams.get("url"),signed);
  assert(click("https://cdn.test/opaque?response-content-disposition="+encodeURIComponent("attachment; filename*=UTF-8''sample%20file.mkv")));
  assert(!click(signed,{shiftKey:true}));
  changed({captureTypes:{newValue:{media:false,attachments:true}}},"local");
  assert(!click(signed));
  assert(click("https://cdn.test/id?response-content-disposition=attachment"));
  changed({captureAll:{newValue:false}},"local");
  assert(!click(url));
  changed({[originKey]:{newValue:true},captureTypes:{newValue:{media:true}}},"local");
  assert(click(signed));
  console.log("Firefox default capture, signed filenames, filters and opt-outs passed");
})();

{
  const listeners = {};
  let changed;
  const chrome = {storage:{local:{get:()=>({})},onChanged:{addListener:f=>changed=f}}};
  const doc = {...document,addEventListener:(name,fn)=>listeners[name]=fn};
  const activation = {isActive:true};
  vm.runInNewContext(overlay,{document:doc,location,window:{navigator:{userActivation:activation},addEventListener(){}},chrome,HTMLAnchorElement:Link,URL});
  changed({captureAll:{newValue:true}},"local");
  const link = new Link("https://sample.test/file.zip");
  link.hasAttribute = name=>name==="download";
  const trigger = shiftKey=>listeners.click({isTrusted:true,button:0,shiftKey,composedPath:()=>[{matches:()=>true}]});
  const generated=()=>{let intercepted=false;listeners.click({button:0,isTrusted:false,composedPath:()=>[link],preventDefault:()=>intercepted=true});return intercepted};
  assert(!generated());
  trigger(true);assert(!generated());
  trigger(false);assert(generated());assert(!generated());
  activation.isActive=false;trigger(false);assert(!generated());
  console.log("One generated download per active button gesture and Shift bypass passed");
}

(async () => {
  const source = require("../Browser/Firefox/manifest.json").content_scripts[0].js
    .map(file => fs.readFileSync("Browser/Firefox/"+file,"utf8")).join("\n");
  const listeners = {};
  let settingsChanged;
  const browser = {
    runtime:{getURL:()=> "moz-extension://test/"},
    storage:{local:{get:async()=>({})},onChanged:{addListener:f=>settingsChanged=f}}
  };
  const page = new URL("https://pixeldrain.dev/u/TestId00?private=ignored");
  const loc = {origin:page.origin,protocol:page.protocol,hostname:page.hostname,pathname:page.pathname,href:page.href};
  const doc = {...document, title:"Fixture.mkv ~ pixeldrain",querySelector:()=>null,
    addEventListener:(name,fn)=>listeners[name]=fn};
  vm.runInNewContext(source,{document:doc,location:loc,window:{addEventListener(){}},browser,HTMLAnchorElement:Link,URL});
  await new Promise(resolve=>setImmediate(resolve));
  function test(expected,props={},text="Download",title="") {
    const button = {textContent:text, matches:()=>true,getAttribute:key=>key==="title"?title:null};
    let blocked=false, stopped=false;
    loc.href=page.href;
    listeners.click({isTrusted:true,button:0,composedPath:()=>[{},button],
      preventDefault:()=>blocked=true,stopImmediatePropagation:()=>stopped=true,...props});
    assert.equal(blocked,expected);
    assert.equal(stopped,expected);
    if (expected) {
      const handoff = new URL(loc.href);
      assert.equal(handoff.protocol,"currentdl:");
      assert.equal(handoff.searchParams.get("url"),"https://pixeldrain.dev/api/file/TestId00?download");
      assert(!handoff.searchParams.has("mode"));
    } else assert.equal(loc.href,page.href);
  }
  test(true);
  test(true,{},"","Save this file to your computer");
  test(false,{shiftKey:true});
  test(false,{isTrusted:false});
  test(false,{},"Copy link");
  loc.hostname="pixeldrain.dev.example.org";test(false);
  loc.hostname=page.hostname;loc.pathname="/l/TestId00";test(false);
  loc.pathname=page.pathname;
  settingsChanged({captureTypes:{newValue:{media:false,attachments:true}}},"local");
  test(false);
  settingsChanged({captureTypes:{newValue:{media:true}},["capture:"+loc.origin]:{newValue:false}},"local");
  test(false);
  console.log("Firefox single-file buttons, duplicate prevention, filters and bypass passed");
})();
