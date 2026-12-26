// Disposable integration fixture. Pre-grant optional permissions in this copy only.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const http = require("node:http");
const {execFileSync} = require("node:child_process");
const {chromium} = require("playwright-core");
(async () => {
  const host = process.argv[2];
  const temp = path.resolve(host,"../../../..");
  const profile = path.join(temp,"chrome");
  const ext = path.join(temp,"extension");
  const archive = execFileSync("python3",["Browser/chrome.py"],{encoding:"utf8"}).trim();
  execFileSync("unzip",["-q",archive,"-d",ext]);
  const file = path.join(ext,"manifest.json");
  const manifest = JSON.parse(fs.readFileSync(file));
  manifest.permissions.push(...manifest.optional_permissions);
  delete manifest.optional_permissions;
  fs.writeFileSync(file,JSON.stringify(manifest));
  const server=http.createServer((req,res)=>{
    if (req.url.startsWith("/binary")) {
      res.writeHead(200,{"Content-Disposition":'attachment; filename="fixture.zip"',
        "Content-Type":"application/octet-stream","Content-Length":1024*1024});
      let remaining=64;
      const t=setInterval(()=>{res.write(Buffer.alloc(16384)); if (!--remaining) {clearInterval(t);res.end();}},200);
      res.on("close",()=>clearInterval(t));
    } else {
      res.setHeader("Content-Type","text/html");
      res.end('<a href="/binary?sig=foo%2Bbar&x=1">server link</a>');
    }
  });
  await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve));
  let context;
  try {
    context = await chromium.launchPersistentContext(profile,{
      executablePath:process.env.CHROME_TEST_BINARY,channel:"chromium",headless:true,
      downloadsPath:path.join(temp,"downloads"),
      args:[`--disable-extensions-except=${ext}`,`--load-extension=${ext}`]
    });
    const worker=context.serviceWorkers()[0] || await context.waitForEvent("serviceworker",{timeout:10000});
    const config = path.join(profile,"NativeMessagingHosts");
    fs.mkdirSync(config,{recursive:true});
    fs.writeFileSync(path.join(config,"local.current.transfers.json"),JSON.stringify({
      name:"local.current.transfers",type:"stdio",description:"Local testing",path:host,
      allowed_origins:["chrome-extension://"+new URL(worker.url()).hostname+"/"]
    }));
    await worker.evaluate(async()=>{
      await chrome.storage.local.set({captureAll:true,takeOver:true});
      const result=await chrome.runtime.sendNativeMessage("local.current.transfers",{type:"status"});
      if(!result?.ok)throw Error("Host unavailable");
    });
    const page=await context.newPage();
    const root="http://127.0.0.1:"+server.address().port;
    await page.goto(root);
    await page.locator("a").click();
    const receipt=path.join(temp,"receipt");
    for(let i=0;i<100&&!fs.existsSync(receipt);i++)await new Promise(r=>setTimeout(r,100));
    assert.equal(fs.readFileSync(receipt,"utf8"),root+"/binary?sig=foo%2Bbar&x=1");
    const state=await worker.evaluate(async()=>{
      for(let n=0;n<40;n++) {
        const [item]=await chrome.downloads.search({limit:1});
        if(item && item.state==="interrupted")return item.error;
        await new Promise(resolve=>setTimeout(resolve,100));
      }
    });
    assert.equal(state,"USER_CANCELED");
    console.log("Chrome server attachment reached the isolated Mac queue and Chrome stopped its duplicate");
  } finally {
    await context?.close();
    server.close();
  }
})().catch(error=>{console.error(error);process.exitCode=1});
