// Opt-in fallback for downloads only identified after Chrome receives headers.
const nativeHost = "local.current.transfers";
const bypass = new Map();
chrome.runtime.onMessage.addListener((message,sender) => {
  if (message?.type === "currentBypass" && sender.tab && sender.url) {
    bypass.set(new URL(sender.url).origin, Date.now()+5000);
  }
});
async function offerDownload(item) {
  if (item.incognito || item.byExtensionId || item.state !== "in_progress" || item.paused ||
      !item.referrer || !item.filename || item.danger !== "safe") return;
  const ref = new URL(item.referrer);
  const link = new URL(item.finalUrl || item.url);
  if (!/^https?:$/.test(ref.protocol) || !/^https?:$/.test(link.protocol) ||
      link.username || link.password || link.href.length >= 32768 ||
      bypass.get(ref.origin) > Date.now()) return;
  const key = "capture:"+ref.origin;
  const prefs = await chrome.storage.local.get(["takeOver","captureAll",key,"captureTypes"]);
  if (!prefs.takeOver || !(prefs[key] ?? prefs.captureAll)) return;
  const name = item.filename.split(/[\\/]/).pop();
  const type = /\.(zip|dmg|pkg|iso|7z|gz|rar|tar|exe|xz|bz2|zst|deb|rpm|apk|bin|torrent)$/i.test(name) ? "packages" :
    /\.(mp4|mkv|webm|mov|m4v|avi|wmv|flv|mpg|mpeg|3gp|mp3|wav|flac|ogg|m4a|opus|aac|aiff|alac|wma|m4b)$/i.test(name) ? "media" :
    /\.(pdf|epub|docx?|xlsx?|pptx?|csv|txt|rtf|srt|vtt)$/i.test(name) ? "documents" :
    /\.(jpg|jpeg|png|webp|gif|heic|avif|svg)$/i.test(name) ? "images" : "attachments";
  if (!(prefs.captureTypes?.[type] ?? ["packages","media","attachments"].includes(type))) return;
  if (!await chrome.permissions.contains({permissions:["nativeMessaging","downloads"]})) return;
  await chrome.downloads.pause(item.id);
  let accepted = false;
  try {
    const reply = await chrome.runtime.sendNativeMessage(nativeHost,{type:"offer",url:link.href,name});
    if (reply?.ok) {
      await chrome.downloads.cancel(item.id);
      accepted = true;
    }
  } finally {
    if (!accepted) await chrome.downloads.resume(item.id);
  }
}
function startWatching() {
  if (!chrome.downloads?.onCreated || chrome.downloads.onCreated.hasListener(created)) return;
  chrome.downloads.onCreated.addListener(created);
  chrome.downloads.onChanged.addListener(changedDownload);
}
const waitingForName = new Set();
function created(item) {
  if (!item.filename && !item.incognito && item.state === "in_progress") {
    if (waitingForName.size >= 100) waitingForName.delete(waitingForName.values().next().value);
    waitingForName.add(item.id);
  } else offerDownload(item).catch(()=>{});
}
function changedDownload(delta) {
  if (delta.state && delta.state.current !== "in_progress") waitingForName.delete(delta.id);
  if (delta.filename?.current && waitingForName.delete(delta.id)) {
    chrome.downloads.search({id:delta.id}).then(([item])=>item && offerDownload(item)).catch(()=>{});
  }
}
chrome.permissions.onAdded.addListener(startWatching);
startWatching();
