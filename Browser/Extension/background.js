// Only read the top frame of the same tab for embedded video players.
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message?.type !== "currentTabTitle" || sender.tab?.id == null) return;
  chrome.tabs.sendMessage(sender.tab.id, {type:"readCurrentTitle"}, {frameId:0})
    .then(title => reply(title || sender.tab.title || ""), () => reply(sender.tab.title || ""));
  return true;
});
chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll().then(() => {
    chrome.contextMenus.create({id:"current", title:"Download with Current",
      contexts:["link","video","audio","page"]});
  });
});
chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId !== "current") return;
  const source = [info.linkUrl, info.srcUrl, info.pageUrl].find(s => /^(https?:\/\/|magnet:\?)/i.test(s));
  if (!source) return;
  chrome.scripting.executeScript({target:{tabId:tab.id}, args:[source],
    func: url => { location.href = "currentdl://add?url=" + encodeURIComponent(url) + "&title=" + encodeURIComponent(Array.from(document.title).slice(0,512).join("")); }
  });
});
