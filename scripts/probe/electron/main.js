const { app, BrowserWindow } = require("electron")
app.whenReady().then(() => {
  const window = new BrowserWindow({ width: 760, height: 560, x: 60, y: 60 })
  window.loadURL("http://127.0.0.1:8123/pm.html")
})
