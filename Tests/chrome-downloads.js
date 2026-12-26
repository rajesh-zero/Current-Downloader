const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const actions = [];
let accept = true, bypass, created, changed;
const item = {referrer:"https://example.org/",url:"https://cdn.example.org/a?sig=x",
              state:"in_progress",danger:"safe",filename:"/tmp/file.zip",id:21};
const prefs = {takeOver:true,captureAll:true};
const chrome = {
  runtime:{onMessage:{addListener:f=>bypass=f},sendNativeMessage:async (_,m)=>{
    assert.equal(m.url,item.url);assert.equal(m.name,"file.zip");
    if (accept===null) throw Error("disconnected");
    return {ok:accept};
  }},
  permissions:{onAdded:{addListener(){}},contains:async()=>true},
  storage:{local:{get:async()=>prefs}},
  downloads:{onCreated:{hasListener:()=>false,addListener:f=>created=f},
    onChanged:{addListener:f=>changed=f},search:async()=>[item],
    pause:async()=>actions.push("pause"),cancel:async()=>actions.push("cancel"),resume:async()=>actions.push("resume")}
};
const ctx={chrome,URL};
vm.runInNewContext(fs.readFileSync("Browser/Extension/chrome-downloads.js","utf8"),ctx);
(async()=>{
  for (accept of [true,false,null]) {
    await ctx.offerDownload(item).catch(()=>{});
    assert.deepEqual(actions.splice(0),["pause",accept?"cancel":"resume"]);
  }
  accept=true;
  created({...item,filename:""});
  changed({id:item.id,filename:{current:item.filename}});
  await new Promise(resolve=>setImmediate(resolve));
  assert.deepEqual(actions.splice(0),["pause","cancel"]);
  for(const data of [{incognito:true},{paused:true},{danger:"dangerous"},{url:"blob:abc"},{byExtensionId:"test"},{filename:"photo.jpg"}])
    await ctx.offerDownload({...item,...data});
  prefs["capture:https://example.org"]=false;
  await ctx.offerDownload(item);
  delete prefs["capture:https://example.org"];
  bypass({type:"currentBypass"},{tab:{id:2},url:item.referrer});
  await ctx.offerDownload(item);
  assert.deepEqual(actions,[]);
  console.log("Chrome attachment handoff, fallback, late filenames, site filters and bypass passed");
})();
