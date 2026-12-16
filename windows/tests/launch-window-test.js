// Run with electron tests/launch-window-test.js. Exercise the real hidden
// BrowserWindow, preload and renderer with an isolated profile and input file.
const assert = require("node:assert/strict");
const { app, BrowserWindow } = require("electron");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const root = fs.mkdtempSync(path.join(os.tmpdir(), "html-studio-launch-"));
const file = path.join(root, "首次打开 测试.html");
fs.writeFileSync(file, "<h1>选中的内容</h1>");
app.setPath("userData", root);
app.addRecentDocument = () => {};
process.argv.push(file);
const fail = error => { console.error(error); app.exit(1); };
const timeout = setTimeout(() => fail("Window did not appear"), 15000);
app.on("browser-window-created", (_event, window) => {
  assert.equal(window.isVisible(), false);
  window.once("show", async () => {
    try {
      const title = window.getTitle();
      assert.equal(title, path.basename(file) + " · HTML Studio");
      const snapshot = await window.webContents.executeJavaScript(`({
        tabs: [...document.querySelectorAll(".document-tab-select")].map(el => el.textContent),
        source: document.querySelector("#source-editor").value,
        name: document.querySelector("#sidebar-name").textContent
      })`);
      assert.equal(snapshot.tabs.length, 1);
      assert.equal(snapshot.name, path.basename(file));
      assert.equal(snapshot.source, "<h1>选中的内容</h1>");
      assert.equal(BrowserWindow.getAllWindows().length, 1);
      clearTimeout(timeout);
      console.log("First visible Electron window:", title, snapshot.tabs);
      app.exit(0);
    } catch (error) { fail(error); }
  });
});
require("../src/main.js");
