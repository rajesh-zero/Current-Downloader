// Loaded only in the Chrome package. The native host never returns filenames.
(() => {
  const access = {permissions:["nativeMessaging"]};
  const connect = document.querySelector("#connect");
  const status = document.querySelector("#activity");
  const host = "local.current.transfers";
  document.querySelector("#pairing").hidden = false;
  document.querySelector("#extensionID").textContent = chrome.runtime.id;
  let timer;
  async function refresh() {
    clearTimeout(timer);
    const enabled = await chrome.permissions.contains(access);
    connect.textContent = enabled ? "Disconnect from Current" : "Connect to Current";
    status.textContent = "";
    if (!enabled) return;
    try {
      const result = await chrome.runtime.sendNativeMessage(host,{type:"status"});
      if (!result?.ok) throw Error();
      status.textContent = result.count
        ? result.count + " active · " + (result.speed / 1e6).toFixed(2) + " MB/s"
        : "No active downloads";
      timer = setTimeout(refresh, 3000);
    } catch {
      status.textContent = "Pair this ID in Current Settings → Browser integration.";
    }
  }
  connect.onclick = async () => {
    if (await chrome.permissions.contains(access)) await chrome.permissions.remove(access);
    else await chrome.permissions.request(access);
    refresh();
  };
  refresh();
})();
