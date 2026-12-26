// Load the exact submission archive in a disposable Chrome for Testing profile.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const http = require("node:http");
const {execFileSync} = require("node:child_process");
const {chromium} = require("playwright-core");

(async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "current-chrome-"));
  const extension = path.join(temp, "extension");
  const server = http.createServer((req,res) => {
    res.setHeader("Content-Type","text/html");
    res.end('<title>Current fixture</title><video width="480" height="270"></video><a href="/fixture.zip">Fixture</a>');
  });
  let context;
  try {
    execFileSync("unzip", ["-q",process.argv[2],"-d",extension]);
    const manifest = JSON.parse(fs.readFileSync(path.join(extension,"manifest.json")));
    for (const icon of Object.values(manifest.icons)) assert(fs.existsSync(path.join(extension,icon)));
    await new Promise(resolve => server.listen(0,"127.0.0.1",resolve));
    context = await chromium.launchPersistentContext(path.join(temp,"profile"), {
      executablePath:process.env.CHROME_TEST_BINARY, channel:"chromium", headless:true,
      args:[`--disable-extensions-except=${extension}`,`--load-extension=${extension}`]
    });
    const worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker",{timeout:10000});
    assert.equal(await worker.evaluate(()=>chrome.runtime.getManifest().version),manifest.version);
    const page = await context.newPage();
    const errors = [];
    page.on("pageerror",e => errors.push(e.message));
    await page.goto("http://127.0.0.1:"+server.address().port);
    await page.locator("video").hover();
    await page.waitForFunction(()=>Array.from(document.documentElement.children).some(n=>n.style.zIndex==="2147483647"),null,{timeout:4000});
    const popup = await context.newPage();
    await popup.goto(new URL("popup.html",worker.url()).href);
    assert.equal(await popup.locator("h2").textContent(),"Current");
    assert.equal(await popup.locator("#extensionID").textContent(),new URL(worker.url()).hostname);
    assert.equal(await popup.locator("#connect").textContent(),"Connect to Current");
    assert.deepEqual(errors,[]);
    console.log(context.browser().version(),manifest.version,"worker, overlay and popup passed");
  } finally {
    await context?.close();
    server.close();
    fs.rmSync(temp,{recursive:true,force:true});
  }
})().catch(e=>{ console.error(e);process.exitCode=1; });
