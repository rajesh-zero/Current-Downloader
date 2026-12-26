function route(a, url, title) {
  a.href = "currentdl://add?url=" + encodeURIComponent(url) + "&title=" + encodeURIComponent(Array.from(title || "").slice(0,512).join(""));
  a.title = url;
}
(async () => {
  const [tab] = await chrome.tabs.query({active:true,currentWindow:true});
  const page = document.querySelector("#page");
  if (!/^https?:/.test(tab.url)) { page.textContent="Open a website first"; return; }
  route(page,tab.url,tab.title);
  const key = "capture:" + new URL(tab.url).origin;
  const box = document.querySelector("#capture");
  const all = document.querySelector("#captureAll");
  const preset = "quality:" + new URL(tab.url).origin;
  const overlay = "overlay:" + new URL(tab.url).origin;
  const settings = await chrome.storage.local.get([key, preset, overlay, "captureAll", "captureTypes"]);
  document.querySelector("#domain").textContent = new URL(tab.url).hostname;
  const quality = document.querySelector("#quality");
  const show = document.querySelector("#overlay");
  quality.value = settings[preset] || "";
  show.checked = settings[overlay] !== false;
  quality.onchange = () => chrome.storage.local.set({[preset]:quality.value});
  show.onchange = () => chrome.storage.local.set({[overlay]:show.checked});
  all.checked = settings.captureAll ?? chrome.runtime.getURL("").startsWith("moz-extension:");
  all.onchange = () => chrome.storage.local.set({captureAll:all.checked});
  box.value = settings[key] === undefined ? "default" : settings[key] ? "yes" : "no";
  box.onchange = () => box.value === "default" ? chrome.storage.local.remove(key)
    : chrome.storage.local.set({[key]:box.value === "yes"});
  const types = {packages:true, media:true, attachments:true, documents:false, images:false, ...settings.captureTypes};
  for (const control of document.querySelectorAll("fieldset input")) {
    control.checked = types[control.id];
    control.onchange = () => {
      types[control.id] = control.checked;
      return chrome.storage.local.set({captureTypes:types});
    };
  }
  const [{result}] = await chrome.scripting.executeScript({target:{tabId:tab.id},func:() => {
    const players = Array.from(document.querySelectorAll("video")).flatMap((video,i)=>{
      if (video.mediaKeys) return [];
      const label = ["Video "+(i+1),video.getAttribute("aria-label") || video.title,
        video.videoHeight && video.videoHeight+"p"].filter(Boolean).join(" · ");
      const src = video.currentSrc || video.src;
      const article = video.closest('article,[role="article"]');
      const permalink = article && Array.from(article.querySelectorAll("a[href]")).find(a=>
        a.origin===location.origin && /\/(?:reels?|videos|posts|p)\//.test(a.pathname));
      const url = permalink?.href || src;
      return /^https?:/.test(url) ? [[url,label]] : [];
    });
    const links =
    Array.from(document.querySelectorAll("audio,source,a[href]"), el =>
      [el.currentSrc || el.src || el.href,el.textContent.trim().slice(0,120)])
      .filter(([url])=>/^(https?:\/\/|magnet:\?)/.test(url)).slice(0,1000);
    return {players,links};
  }});
  const input = document.querySelector("input[type=search]");
  function render() {
    const list = document.querySelector("#links");
    list.replaceChildren();
    const batch = document.querySelector("#batch");
    let href = "currentdl://batch?";
    let count = 0, eligible = 0;
    const videos = new Map(result.players);
    const items = new Map([...result.players,...result.links.filter(([url])=>!videos.has(url))]);
    for (const [url,label] of items) {
      if (!(url+" "+label).toLowerCase().includes(input.value.toLowerCase())) continue;
      const parsed = new URL(url);
      if (/^https?:$/.test(parsed.protocol) && !parsed.username && !parsed.password &&
          (/\.(mp4|mkv|webm|m4a|mov|mp3|wav|flac|pdf|zip|dmg|iso|7z|pkg|rar|jpg|jpeg|png|webp|srt|vtt)$/i.test(parsed.pathname)
          || /^attachment\b/i.test(parsed.searchParams.get("response-content-disposition") || ""))) {
        eligible++;
        const item = "url=" + encodeURIComponent(url) + "&";
        if (count < 100 && href.length + item.length < 30000) { href += item; count++; }
      }
      if (list.childElementCount >= 60) continue;
      const a = document.createElement("a");
      route(a,url,tab.title);
      if (videos.has(url)) a.href += "&mode=media";
      a.textContent = label || url.split("?")[0].split("/").pop() || url;
      list.append(a);
    }
    batch.hidden = count === 0;
    batch.href = href;
    batch.textContent = "Review " + count + (eligible > count ? " of " + eligible : "") + " file links in Current";
  }
  input.oninput=render;
  render();
})();
