const assert=require("node:assert/strict"),vm=require("node:vm"),fs=require("node:fs");
const controls={};
const document={querySelector:s=>controls[s]??={children:[],append(a){this.children.push(a)},replaceChildren(){this.children=[]},value:""},
  querySelectorAll:s=>s==="video"?["a","b","a"].map(id=>({currentSrc:"https://example.org/"+id+".mp4",
    videoHeight:720,getAttribute:()=>id,closest:()=>null})):[],createElement:()=>({})};
const chrome={tabs:{query:async()=>[{url:"https://example.org/",id:1}]},
  scripting:{executeScript:async({func})=>[{result:func()}]},runtime:{getURL:()=>""},storage:{local:{get:async()=>({})}}};
vm.runInNewContext(fs.readFileSync("Browser/Extension/popup.js","utf8"),{chrome,document,URL}).then(()=>{
  assert.equal(controls["#links"].children.length,2);
  assert(controls["#links"].children.every(v=>v.href.endsWith("&mode=media")&&v.textContent.includes("720p")));
  console.log("Multiple video sources, labels and duplicate filtering passed");
});
