// A small Electron app with a normal menu, like most Electron apps have.
const { app, BrowserWindow, Menu, ipcMain } = require("electron");
const path = require("path");
const say = (line) => console.log(line);

ipcMain.on("report", (_, line) => say(line));
const item = (label, accelerator) => ({ label, accelerator, click: () => say("menu: " + label) });
app.whenReady().then(() => {
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { label: "File", submenu: [item("New", "CmdOrCtrl+N"), item("Save", "CmdOrCtrl+S"), { role: "quit" }] },
    { role: "editMenu" },
  ]));
  const window = new BrowserWindow({
    width: 700, height: 460, webPreferences: { preload: path.join(__dirname, "preload.js") },
  });
  window.loadFile(path.join(__dirname, "../web/page.html"));
});
app.on("window-all-closed", () => app.quit());
