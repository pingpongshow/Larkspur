const { contextBridge, ipcRenderer } = require("electron");
contextBridge.exposeInMainWorld("report", (line) => ipcRenderer.send("report", line));
