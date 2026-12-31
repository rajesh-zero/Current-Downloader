// Some file viewers expose only a button, with no anchor or download URL.
// Resolve only known public, single-file views. Never forward viewer query data.
function currentFileButton(button, page, doc) {
  if (page.protocol !== "https:" || page.port ||
      !["pixeldrain.dev", "pixeldrain.com"].includes(page.hostname)) return;
  const match = /^\/u\/([A-Za-z0-9_-]{1,128})\/?$/.exec(page.pathname);
  if (!match || button.disabled || button.getAttribute("aria-disabled") === "true") return;
  const label = button.getAttribute("aria-label") || button.textContent || "";
  if (!/^download$/i.test(label.trim()) &&
      button.getAttribute("title") !== "Save this file to your computer") return;
  // https://pixeldrain.com/api — GET /file/{id} with the download flag.
  const name = doc.querySelector("h1")?.textContent?.trim() ||
    doc.title.replace(/\s*~\s*pixeldrain\s*$/i, "").trim();
  return {url: page.origin + "/api/file/" + match[1] + "?download", name};
}
