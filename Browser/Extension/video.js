(() => {
  let cachedTitle = "";
  function tabTitle() {
    try { return window.top.document.title || document.title; }
    catch { return cachedTitle || document.title; }
  }
  if (window === window.top && chrome.runtime?.onMessage) {
    chrome.runtime.onMessage.addListener((message, sender, reply) => {
      if (message?.type === "readCurrentTitle") reply(document.title);
    });
  }
  function refreshTitle() {
    if (window === window.top || !chrome.runtime?.sendMessage) return;
    chrome.runtime.sendMessage({type:"currentTabTitle"}).then(title => {
      cachedTitle = typeof title === "string" ? title : "";
    }).catch(() => { cachedTitle = ""; });
  }
  function send(url, media = false, clip = "", quality = "") {
    const title = Array.from((tabTitle() || "").trim()).slice(0,512).join("");
    location.href = "currentdl://add?" + (media ? "mode=media&" : "") +
      "url=" + encodeURIComponent(url) + "&title=" + encodeURIComponent(title) +
      (quality ? "&quality=" + encodeURIComponent(quality) : "") +
      (clip ? "&clip=" + encodeURIComponent(clip) : "");
  }
  let player, pending = false, x, y;
  const host = document.createElement("div");
  host.style.cssText = "all:initial!important;position:fixed!important;z-index:2147483647!important;display:block!important;";
  const shadow = host.attachShadow({mode:"closed"});
  const button = document.createElement("button");
  button.type = "button";
  button.setAttribute("aria-label", "Download video");
  button.title = "Download video in Current. Hold Option to send the page instead.";
  button.style.cssText = "box-sizing:border-box;display:grid;place-items:center;width:56px;height:28px;padding:0 23px 0 0;cursor:pointer;color:white;background:linear-gradient(#2071e6,#1256c7);border:1px solid #ffffff55;border-radius:8px;box-shadow:0 2px 6px #0003";
  const icon = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  icon.setAttribute("viewBox", "0 0 20 20");
  icon.setAttribute("width", "17");
  icon.setAttribute("height", "17");
  icon.setAttribute("aria-hidden", "true");
  const arrow = document.createElementNS("http://www.w3.org/2000/svg", "path");
  arrow.setAttribute("d", "M10 2v10m-4-4 4 4 4-4M3 13v2a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-2");
  arrow.setAttribute("stroke", "currentColor");
  arrow.setAttribute("stroke-width", "2");
  arrow.setAttribute("stroke-linecap", "round");
  arrow.setAttribute("stroke-linejoin", "round");
  arrow.setAttribute("fill", "none");
  icon.append(arrow);
  button.append(icon);
  const menu = document.createElement("select");
  menu.title = "Choose download quality or audio format";
  menu.setAttribute("aria-label", "Download quality");
  menu.style.cssText = "appearance:none;-webkit-appearance:none;box-sizing:border-box;position:absolute;right:0;top:0;width:24px;height:28px;padding:0;text-align:center;text-align-last:center;cursor:pointer;color:white;background:#1256c7;border:1px solid #ffffff55;border-radius:0 8px 8px 0;font:600 14px system-ui";
  let sourceInfo;
  for (const [value, label] of [["","▾"],["Best","Best available"],["2160","Up to 2160p"],["1440","Up to 1440p"],["1080","Up to 1080p"],["720","Up to 720p"],["MP3","MP3 audio"],["M4A","M4A audio"]]) {
    const item = document.createElement("option");
    item.value = value;
    item.textContent = label;
    if (value === "Best") {
      sourceInfo = document.createElement("option");
      sourceInfo.disabled = true; sourceInfo.hidden = true;
      menu.append(sourceInfo);
    }
    menu.append(item);
  }
  shadow.append(button,menu);
  function hide() { host.remove(); player = null; }
  menu.addEventListener("change", event => {
    const preset = menu.value;
    menu.value = "";
    if (preset) transfer(event, preset);
  });
  button.addEventListener("click", event => transfer(event));
  function transfer(event, quality = "") {
    if (!event.isTrusted || !player || player.isConnected === false) return;
    event.stopPropagation();
    const candidates = [player.currentSrc, player.src, ...Array.from(player.querySelectorAll("source"), node => node.src)];
    const direct = candidates.find(url => /^https?:\/\//i.test(url));
    // Match the current page at click time, including single-page navigation.
    const page = new URL(location.href);
    const hostName = page.hostname.replace(/\.$/, "");
    const watchPage = currentMediaRules.some(rule =>
      (!rule.host || hostName === rule.host || hostName.endsWith("." + rule.host)) &&
      (!rule.path || page.pathname === rule.path) &&
      (!rule.query || page.searchParams.get(rule.query)));
    const social = /(^|\.)(facebook|instagram)\.com$/i.test(location.hostname);
    const permalink = /\/(?:reels?|stories|videos|p|posts|tv)\/|\/watch\/?\?/.test(location.href);
    // A social feed may contain many players. Prefer a permalink in this post only.
    let source = !watchPage && !event.altKey && direct ? direct : location.href;
    if (social && !event.altKey) {
      const article = player.closest('article,[role="article"]');
      const post = article && Array.from(article.querySelectorAll('a[href]')).find(a =>
        a.origin === location.origin && /\/(?:reels?|videos|p|posts|tv)\//.test(a.pathname));
      source = permalink ? location.href : post?.href || source;
    }
    // Reuse the clip the user clicked without copying their browser's login.
    let clip = "";
    if (social && !event.altKey && !player.mediaKeys && location.pathname.startsWith("/stories/") && direct) {
      const asset = new URL(direct);
      if (asset.protocol === "https:" && !asset.username && !asset.password &&
          /\.(fbcdn\.net|cdninstagram\.com)$/i.test(asset.hostname)) clip = direct;
    }
    if (/^https?:\/\//i.test(source)) send(source, true, clip, quality || settings[qualityKey]);
  }
  function bounds(video) {
    const player = video.closest("#movie_player");
    if (!player) return video.getBoundingClientRect();
    const r = player.getBoundingClientRect();
    const header = document.querySelector("ytd-masthead")?.getBoundingClientRect();
    const top = Math.max(r.top, header?.bottom || 0);
    return {top, bottom:r.bottom, left:r.left, right:r.right, width:r.width, height:r.bottom-top};
  }
  const inside = r => x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
  function update() {
    pending = false;
    if (settings[overlayKey] === false || document.fullscreenElement || document.hidden) return hide();
    if (host.isConnected && inside(host.getBoundingClientRect())) return;
    const videos = Array.from(document.querySelectorAll("video"));
    const video = videos.filter(v => {
      const r = bounds(v);
      const style = getComputedStyle(v);
      return r.width >= 180 && r.height >= 110 && inside(r) && style.visibility !== "hidden"
        && style.opacity !== "0" && !v.closest('[aria-hidden="true"]');
    }).sort((a,b) => Number(!!a.paused) - Number(!!b.paused))[0];
    if (!video) return hide();
    const r = bounds(video);
    if (player !== video || player.currentSrc !== host.sourceURL || player.videoHeight !== host.sourceHeight) {
      refreshTitle();
      host.sourceURL = video.currentSrc;
      host.sourceHeight = video.videoHeight;
      const info = [];
      if (video.videoHeight) info.push(video.videoHeight+"p playing");
      // Use declared bytes or bitrate, never a partial range's Content-Length.
      const bytes = Number(video.dataset?.size) || Number(video.dataset?.bitrate) * video.duration / 8;
      if (Number.isFinite(bytes) && bytes > 0) info.push("≈"+(bytes/1e6).toFixed(1)+" MB");
      const summary = info.length ? " · "+info.join(" · ") : "";
      button.title = "Download video"+summary;
      menu.title = "Choose quality"+summary;
      sourceInfo.hidden = !info.length;
      sourceInfo.textContent = "Source"+summary;
      if (info.length) menu.title += " (current source)";
    }
    player = video;
    if (!host.isConnected) document.documentElement.append(host);
    host.style.setProperty("top", Math.max(5, Math.min(r.bottom - 38,r.top + 10)) + "px", "important");
    host.style.setProperty("left", Math.max(5, Math.min(innerWidth,r.right) - host.offsetWidth - 10) + "px", "important");
  }
  document.addEventListener("pointermove", e => {
    x = e.clientX; y = e.clientY;
    if (!pending) { pending = true; requestAnimationFrame(update); }
  }, {capture:true,passive:true});
  document.addEventListener("scroll", hide, true);
  document.addEventListener("mouseleave",hide);
  document.addEventListener("fullscreenchange",hide);
  window.addEventListener("resize",hide);

  // Site exceptions have priority over the global switch. Keep old per-site booleans.
  const key = "capture:" + location.origin;
  const qualityKey = "quality:" + location.origin;
  const overlayKey = "overlay:" + location.origin;
  const keys = [key, qualityKey, overlayKey, "captureAll", "captureTypes"];
  const settings = {};
  const firefox = location.protocol !== "file:" && chrome.runtime?.getURL?.("").startsWith("moz-extension:");
  let loaded = false;
  const groups = {
    packages: /\.(?:zip|dmg|pkg|iso|7z|gz|rar|tar|exe|xz|bz2|zst|deb|rpm|apk|bin|torrent)$/i,
    media: /\.(?:mp4|mkv|webm|mov|m4v|avi|wmv|flv|mpg|mpeg|3gp|mp3|wav|flac|ogg|m4a|opus|aac|aiff|alac|wma|m4b)$/i,
    documents: /\.(?:pdf|epub|docx?|xlsx?|pptx?|csv|rtf|srt|vtt)$/i,
    images: /\.(?:jpe?g|png|gif|webp|avif|heic|tiff?)$/i
  };
  const enabled = () => (settings[key] ?? settings.captureAll ?? (loaded && firefox)) === true;
  const wants = type => settings.captureTypes?.[type] ?? ["packages","media","attachments"].includes(type);
  const changed = new Set();
  Promise.resolve(chrome.storage.local.get(keys)).then(values => {
    for (const k of keys) if (!changed.has(k)) settings[k] = values?.[k];
    loaded = true;
  }).catch(() => {});
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area !== "local") return;
    for (const k of keys) if (changes[k]) {
      changed.add(k);
      settings[k] = changes[k].newValue;
      if (k === overlayKey && settings[k] === false) hide();
    }
  });
  document.addEventListener("pointerdown", () => { if (enabled()) refreshTitle(); }, true);
  // Some sites create an <a download> inside a button's click handler.
  // Allow a single generated link during a real, unmodified user gesture.
  let gestureUntil = 0;
  document.addEventListener("click", event => {
    if (event.isTrusted) gestureUntil = 0;
    if (enabled() && event.isTrusted && event.shiftKey && chrome.runtime?.sendMessage) {
      chrome.runtime.sendMessage({type:"currentBypass"}).catch(()=>{});
    }
    if (!enabled() || event.defaultPrevented || event.button !== 0 ||
        event.shiftKey || event.altKey || event.ctrlKey || event.metaKey) return;
    const path = event.composedPath();
    const link = path.find(el => el instanceof HTMLAnchorElement);
    if (!event.isTrusted) {
      if (!link?.hasAttribute("download") || Date.now() >= gestureUntil ||
          !window.navigator?.userActivation?.isActive) return;
    } else if (!link && path.some(el => el.matches?.('button,[role="button"]'))) {
      gestureUntil = Date.now() + 1000;
    }
    const trigger = path.find(el => el.dataset?.downloadUrl && el.matches?.('button,[role="button"],a'));
    const button = !link && !trigger && firefox && event.isTrusted &&
      path.find(el => el.matches?.('button,[role="button"]'));
    const file = button && typeof currentFileButton === "function" &&
      currentFileButton(button, location, document);
    const target = link?.href || trigger?.dataset.downloadUrl || file?.url;
    if (!target || target.length >= 32768) return;
    let url;
    try { url = new URL(target, document.baseURI); } catch { return; }
    if (!["http:", "https:", "magnet:"].includes(url.protocol) || url.username || url.password) return;
    let name = file?.name || url.pathname;
    if (!file?.name) { try { name = decodeURIComponent(name); } catch {} }
    // Signed object URLs often have an opaque path. Only inspect a copy of
    // the disposition, leaving the original URL and signature untouched.
    const disposition = url.searchParams.get("response-content-disposition") || "";
    const attachment = /^attachment\b/i.test(disposition);
    if (attachment) {
      const encoded = disposition.match(/;\s*filename\*\s*=\s*UTF-8'[^']*'([^;]+)/i);
      const plain = disposition.match(/;\s*filename\s*=\s*(?:"([^"]+)"|([^;]+))/i);
      let filename = plain?.[1] || plain?.[2]?.trim();
      if (encoded) {
        try { filename = decodeURIComponent(encoded[1].trim()); } catch {}
      }
      if (filename) name = filename;
    }
    const type = url.protocol === "magnet:" ? "packages" :
      Object.keys(groups).find(k => groups[k].test(name)) ||
      ((link?.hasAttribute("download") || !!trigger || file || attachment) ? "attachments" : null);
    if (!type || !wants(type)) return;
    gestureUntil = 0;
    event.preventDefault();
    // Prevent the viewer's click handler from starting a second download.
    if (file) event.stopImmediatePropagation();
    send(url.href);
  },true);
})();
