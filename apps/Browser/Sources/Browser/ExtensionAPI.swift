import Foundation

/// What extensions call: `chrome` and `browser`, as in Chrome and Firefox. Each call is a
/// message to the browser, which answers it; what happens comes back through `dispatch`.
/// In pages it runs in the extension's own world, where the page can't reach it.
enum ExtensionAPI {
    /// `config` is JSON: id, context ("content", "background", "popup" or "tab"), handler, token, manifest, messages, language.
    static func script(_ config: String) -> String { source.replacingOccurrences(of: "__CONFIG__", with: config) }

    private static let source = #"""
(() => {
"use strict";
if (globalThis.__larkspurExt) return;
const config = __CONFIG__;
const handler = window.webkit.messageHandlers[config.handler];
const post = handler.postMessage.bind(handler);
const id = config.id, isContent = config.context === "content";
const clean = v => { const t = JSON.stringify(v); return t === undefined ? null : JSON.parse(t); };
const failure = e => new Error(typeof e === "string" ? e : (e && e.message) || String(e));
const call = (api, ...args) => {
  let message;
  try { message = {token: config.token, api, args: clean(args), url: String(location.href), top: window === window.top}; }
  catch (e) { return Promise.reject(failure(e)); }
  return post(message).then(r => r === null ? undefined : r, e => { throw failure(e); });
};
const runtime = {};
const withCallback = (promise, callback) => {
  if (typeof callback !== "function") return promise;
  promise.then(v => callback(v), e => {
    runtime.lastError = {message: e.message};
    try { callback(); } finally { runtime.lastError = undefined; }
  });
};
const takeCallback = args => typeof args[args.length - 1] === "function" ? args.pop() : undefined;
const method = (api, finish) => (...args) => {
  const callback = takeCallback(args);
  let p = call(api, ...args);
  if (finish) p = p.then(finish);
  return withCallback(p, callback);
};
const done = () => undefined;

class Event {
  constructor() { this.listeners = []; }
  addListener(f, ...extra) { if (typeof f === "function" && !this.hasListener(f)) this.listeners.push({f, extra}); }
  removeListener(f) { this.listeners = this.listeners.filter(l => l.f !== f); }
  hasListener(f) { return this.listeners.some(l => l.f === f); }
  hasListeners() { return this.listeners.length > 0; }
  fire(...args) {
    for (const l of [...this.listeners]) { try { l.f(...args); } catch (e) { console.error(e); } }
  }
}
const events = new Map();
const event = name => { if (!events.has(name)) events.set(name, new Event()); return events.get(name); };

// Ports: a channel either side may write into until one closes it.
const ports = new Map();
class Port {
  constructor(portId, name, sender) {
    this.portId = portId; this.name = name; this.sender = sender;
    this.onMessage = new Event(); this.onDisconnect = new Event(); this.connected = true;
    ports.set(portId, this);
  }
  postMessage(message) {
    if (!this.connected) throw new Error("Attempting to use a disconnected port object");
    call("port.post", this.portId, message).catch(() => {});
  }
  disconnect() {
    if (!this.connected) return;
    this.connected = false;
    ports.delete(this.portId);
    call("port.close", this.portId).catch(() => {});
  }
  closed(error) {
    if (!this.connected) return;
    this.connected = false;
    ports.delete(this.portId);
    if (error) runtime.lastError = {message: error};
    try { this.onDisconnect.fire(this); } finally { runtime.lastError = undefined; }
  }
}
const open = (api, target, info) => {
  const port = new Port(crypto.randomUUID(), (info && info.name) || "");
  call(api, port.portId, port.name, target).then(count => {
    if (!count) port.closed("Could not establish connection. Receiving end does not exist.");
  }, e => port.closed(e.message));
  return port;
};

// What a listener answers, to the first that does.
const deliver = (message, sender) => new Promise(resolve => {
  const listeners = event("runtime.onMessage").listeners;
  if (!listeners.length) return resolve(null);
  let answered = false, waits = false;
  const respond = value => { if (!answered) { answered = true; resolve({value: clean(value)}); } };
  for (const l of [...listeners]) {
    let r;
    try { r = l.f(clean(message), sender, respond); } catch (e) { console.error(e); continue; }
    if (r === true) waits = true;
    else if (r && typeof r.then === "function") { waits = true; r.then(respond, e => { if (!answered) { answered = true; resolve({error: failure(e).message}); } }); }
  }
  if (!waits && !answered) resolve({});
});

const menuClicks = new Map();
const dispatch = value => {
  switch (value.kind) {
  case "event":
    if (value.name === "menus.onClicked") { const f = menuClicks.get(value.args[0].menuItemId); if (f) try { f(...value.args); } catch (e) { console.error(e); } }
    event(value.name).fire(...value.args);
    if (value.name === "storage.onChanged") {
      const area = storage[value.args[1]];
      if (area) area.onChanged.fire(value.args[0]);
    }
    return null;
  case "message": return deliver(value.message, value.sender);
  case "connect": {
    const e = event(value.event);
    if (!e.hasListeners()) return false;
    e.fire(new Port(value.portId, value.name, value.sender));
    return true;
  }
  case "port.message": { const p = ports.get(value.portId); if (p) p.onMessage.fire(clean(value.message), p); return null; }
  case "port.close": { const p = ports.get(value.portId); if (p) p.closed(); return null; }
  }
  return null;
};
Object.defineProperty(globalThis, "__larkspurExt", {value: Object.freeze({dispatch, eval: code => (0, eval)(code)}), enumerable: false});

// Words in the language that is used.
const messages = config.messages || {};
const getMessage = (name, substitutions) => {
  name = String(name);
  const special = {"@@extension_id": id, "@@ui_locale": config.language.replace("-", "_"), "@@bidi_dir": "ltr", "@@bidi_reversed_dir": "rtl", "@@bidi_start_edge": "left", "@@bidi_end_edge": "right"};
  if (name in special) return special[name];
  const m = messages[name.toLowerCase()];
  if (!m) return "";
  const list = substitutions == null ? [] : Array.isArray(substitutions) ? substitutions.map(String) : [String(substitutions)];
  const places = {};
  for (const [k, p] of Object.entries(m.placeholders || {})) places[k.toLowerCase()] = String((p && p.content) || "").replace(/\$(\d)/g, (_, n) => list[n - 1] ?? "");
  return String(m.message).replace(/\$\$|\$([A-Za-z0-9_@]+)\$|\$(\d)/g, (all, place, n) => all === "$$" ? "$" : place !== undefined ? (places[place.toLowerCase()] ?? "") : (list[n - 1] ?? ""));
};
const i18n = {
  getMessage,
  getUILanguage: () => config.language,
  getAcceptLanguages: method("i18n.languages"),
  detectLanguage: (text, callback) => withCallback(Promise.resolve({isReliable: false, languages: []}), callback),
};

// What is kept.
const area = name => ({
  get(keys, callback) {
    if (typeof keys === "function") { callback = keys; keys = null; }
    let defaults = {}, list = null;
    if (typeof keys === "string") list = [keys];
    else if (Array.isArray(keys)) list = keys.map(String);
    else if (keys && typeof keys === "object") { defaults = keys; list = Object.keys(keys); }
    return withCallback(call("storage.get", name, list).then(found => {
      const out = {};
      for (const k of Object.keys(defaults)) out[k] = defaults[k];
      for (const [k, v] of Object.entries(found || {})) out[k] = JSON.parse(v);
      return out;
    }), callback);
  },
  set(items, callback) {
    const entries = Object.entries(items || {}).filter(([, v]) => v !== undefined && typeof v !== "function").map(([k, v]) => [k, JSON.stringify(v)]);
    return withCallback(call("storage.set", name, entries).then(done), callback);
  },
  remove(keys, callback) { return withCallback(call("storage.remove", name, typeof keys === "string" ? [keys] : [...keys].map(String)).then(done), callback); },
  clear(callback) { return withCallback(call("storage.clear", name).then(done), callback); },
  getBytesInUse(keys, callback) {
    if (typeof keys === "function") { callback = keys; keys = null; }
    return withCallback(call("storage.bytes", name, keys == null ? null : typeof keys === "string" ? [keys] : [...keys]), callback);
  },
  getKeys(callback) { return withCallback(call("storage.keys", name), callback); },
  setAccessLevel: (info, callback) => withCallback(Promise.resolve(), callback),
  onChanged: new Event(),
  QUOTA_BYTES: name === "sync" ? 102400 : name === "session" ? 10485760 : 10485760,
  ...(name === "sync" ? {QUOTA_BYTES_PER_ITEM: 8192, MAX_ITEMS: 512, MAX_WRITE_OPERATIONS_PER_HOUR: 1800, MAX_WRITE_OPERATIONS_PER_MINUTE: 120} : {}),
});
const storage = {local: area("local"), sync: area("sync"), session: area("session"), managed: area("managed"), onChanged: event("storage.onChanged")};

// To other parts of the extension.
const isExtensionId = s => typeof s === "string" && /^[a-p]{32}$/.test(s);
const sendMessage = (...args) => {
  const callback = takeCallback(args);
  let target = id, message;
  if (args.length >= 3 || (args.length === 2 && (args[0] === null || args[0] === undefined || isExtensionId(args[0]) || args[0] === id))) { target = args[0] ?? id; message = args[1]; }
  else message = args[0];
  if (target !== id) return withCallback(Promise.reject(new Error("Could not establish connection. Receiving end does not exist.")), callback);
  return withCallback(call("runtime.sendMessage", message).then(r => r ? r.value : undefined), callback);
};
Object.assign(runtime, {
  id,
  getURL: path => "larkspur-extension://" + id + "/" + String(path).replace(/^\/+/, ""),
  getManifest: () => clean(config.manifest),
  sendMessage,
  connect: (...args) => { const info = args.find(a => a && typeof a === "object"); return open("runtime.connect", null, info); },
  onMessage: event("runtime.onMessage"),
  onConnect: event("runtime.onConnect"),
  onMessageExternal: new Event(),
  onConnectExternal: new Event(),
  lastError: undefined,
});
if (!isContent) Object.assign(runtime, {
  onInstalled: event("runtime.onInstalled"),
  onStartup: event("runtime.onStartup"),
  onSuspend: new Event(),
  onSuspendCanceled: new Event(),
  onUpdateAvailable: new Event(),
  getPlatformInfo: method("runtime.platform"),
  getBrowserInfo: method("runtime.browser"),
  openOptionsPage: method("runtime.options", done),
  setUninstallURL: (url, callback) => withCallback(Promise.resolve(), callback),
  reload: () => { call("runtime.reload").catch(() => {}); },
  requestUpdateCheck: callback => withCallback(Promise.resolve({status: "no_update"}), callback),
  getBackgroundPage: callback => withCallback(Promise.reject(new Error("The background page is not in this process.")), callback),
  sendNativeMessage: (...args) => withCallback(Promise.reject(new Error("Native messaging is not available.")), takeCallback(args)),
  connectNative: () => { throw new Error("Native messaging is not available."); },
  getContexts: method("runtime.contexts"),
  PlatformOs: {LINUX: "linux"}, PlatformArch: {X86_64: "x86-64", ARM64: "arm64"},
  OnInstalledReason: {INSTALL: "install", UPDATE: "update", CHROME_UPDATE: "chrome_update", SHARED_MODULE_UPDATE: "shared_module_update"},
});

const chrome = {runtime, storage, i18n, extension: {getURL: runtime.getURL, inIncognitoContext: false}};

if (!isContent) {
  const tabId = t => t;
  const tabs = {
    TAB_ID_NONE: -1,
    query: method("tabs.query"),
    get: method("tabs.get"),
    getCurrent: method("tabs.current"),
    create: method("tabs.create"),
    update: (...args) => { const callback = takeCallback(args); if (typeof args[0] !== "number") args.unshift(null); return withCallback(call("tabs.update", ...args), callback); },
    remove: method("tabs.remove", done),
    reload: (...args) => { const callback = takeCallback(args); if (typeof args[0] !== "number") args.unshift(null); return withCallback(call("tabs.reload", ...args).then(done), callback); },
    duplicate: method("tabs.duplicate"),
    highlight: method("tabs.highlight"),
    move: method("tabs.move"),
    goBack: method("tabs.back", done),
    goForward: method("tabs.forward", done),
    getZoom: method("tabs.zoom"),
    setZoom: (...args) => { const callback = takeCallback(args); if (args.length < 2) args.unshift(null); return withCallback(call("tabs.setZoom", ...args).then(done), callback); },
    sendMessage: (tab, message, ...rest) => {
      const callback = takeCallback(rest);
      return withCallback(call("tabs.sendMessage", tabId(tab), message).then(r => r ? r.value : undefined), callback);
    },
    connect: (tab, info) => open("tabs.connect", tab, info),
    executeScript: (...args) => {
      const callback = takeCallback(args);
      if (typeof args[0] !== "number") args.unshift(null);
      const [tab, details] = args;
      return withCallback(call("scripting.executeScript", {target: {tabId: tab, allFrames: !!details.allFrames}, files: details.file ? [details.file] : undefined, code: details.code}).then(r => r.map(x => x.result)), callback);
    },
    insertCSS: (...args) => {
      const callback = takeCallback(args);
      if (typeof args[0] !== "number") args.unshift(null);
      const [tab, details] = args;
      return withCallback(call("scripting.insertCSS", {target: {tabId: tab, allFrames: !!details.allFrames}, files: details.file ? [details.file] : undefined, css: details.code}).then(done), callback);
    },
    removeCSS: (...args) => {
      const callback = takeCallback(args);
      if (typeof args[0] !== "number") args.unshift(null);
      const [tab, details] = args;
      return withCallback(call("scripting.removeCSS", {target: {tabId: tab}, files: details.file ? [details.file] : undefined, css: details.code}).then(done), callback);
    },
    captureVisibleTab: (...args) => withCallback(call("tabs.capture"), takeCallback(args)),
    onCreated: event("tabs.onCreated"), onUpdated: event("tabs.onUpdated"), onRemoved: event("tabs.onRemoved"),
    onActivated: event("tabs.onActivated"), onMoved: event("tabs.onMoved"), onHighlighted: event("tabs.onHighlighted"),
    onAttached: new Event(), onDetached: new Event(), onReplaced: new Event(), onZoomChange: new Event(),
  };
  const windows = {
    WINDOW_ID_NONE: -1, WINDOW_ID_CURRENT: -2,
    get: method("windows.get"), getAll: method("windows.getAll"), getCurrent: method("windows.current"), getLastFocused: method("windows.current"),
    create: method("windows.create"), update: method("windows.update"), remove: method("windows.remove", done),
    onCreated: event("windows.onCreated"), onRemoved: event("windows.onRemoved"), onFocusChanged: event("windows.onFocusChanged"), onBoundsChanged: new Event(),
  };
  // The function goes as its text and runs in the page; what it gives back comes as JSON.
  const scripting = {
    executeScript: (details, callback) => {
      const d = {...details};
      if (typeof d.func === "function") d.func = d.func.toString();
      else if (typeof d.function === "function") d.func = d.function.toString();
      delete d.function;
      return withCallback(call("scripting.executeScript", d), callback);
    },
    insertCSS: method("scripting.insertCSS", done),
    removeCSS: method("scripting.removeCSS", done),
    registerContentScripts: method("scripting.register", done),
    unregisterContentScripts: (...args) => withCallback(call("scripting.unregister", args[0] && typeof args[0] === "object" ? args[0] : null).then(done), takeCallback(args)),
    getRegisteredContentScripts: (...args) => withCallback(call("scripting.registered", args[0] && typeof args[0] === "object" ? args[0] : null), takeCallback(args)),
    updateContentScripts: method("scripting.updateRegistered", done),
    ExecutionWorld: {ISOLATED: "ISOLATED", MAIN: "MAIN"},
  };
  // Its button.
  const imageData = d => {
    if (!d) return undefined;
    const one = x => {
      let text = "";
      const bytes = x.data;
      for (let i = 0; i < bytes.length; i += 8192) text += String.fromCharCode.apply(null, Array.from(bytes.subarray ? bytes.subarray(i, i + 8192) : bytes.slice(i, i + 8192)));
      return {width: x.width, height: x.height, data: btoa(text)};
    };
    if (typeof d.width === "number") return {[String(d.width)]: one(d)};
    return Object.fromEntries(Object.entries(d).map(([k, v]) => [k, one(v)]));
  };
  const action = {
    setBadgeText: method("action.setBadgeText", done), getBadgeText: method("action.getBadgeText"),
    setBadgeBackgroundColor: method("action.setBadgeColor", done), getBadgeBackgroundColor: method("action.getBadgeColor"),
    setBadgeTextColor: method("action.setBadgeTextColor", done), getBadgeTextColor: method("action.getBadgeTextColor"),
    setTitle: method("action.setTitle", done), getTitle: method("action.getTitle"),
    setPopup: method("action.setPopup", done), getPopup: method("action.getPopup"),
    setIcon: (details, callback) => withCallback(call("action.setIcon", {tabId: details.tabId, path: details.path, imageData: imageData(details.imageData)}).then(done), callback),
    enable: (...args) => withCallback(call("action.enable", typeof args[0] === "number" ? args[0] : null, true).then(done), takeCallback(args)),
    disable: (...args) => withCallback(call("action.enable", typeof args[0] === "number" ? args[0] : null, false).then(done), takeCallback(args)),
    isEnabled: (...args) => withCallback(call("action.isEnabled", typeof args[0] === "number" ? args[0] : null), takeCallback(args)),
    openPopup: (...args) => withCallback(call("action.openPopup").then(done), takeCallback(args)),
    getUserSettings: callback => withCallback(Promise.resolve({isOnToolbar: true}), callback),
    onClicked: event("action.onClicked"),
  };
  const pageAction = {...action, show: tab => action.enable(tab), hide: tab => action.disable(tab)};
  const alarms = {
    create: (...args) => {
      const callback = takeCallback(args);
      const name = typeof args[0] === "string" ? args.shift() : "";
      return withCallback(call("alarms.create", name, args[0] || {}).then(done), callback);
    },
    get: (...args) => { const callback = takeCallback(args); return withCallback(call("alarms.get", typeof args[0] === "string" ? args[0] : ""), callback); },
    getAll: method("alarms.getAll"),
    clear: (...args) => { const callback = takeCallback(args); return withCallback(call("alarms.clear", typeof args[0] === "string" ? args[0] : ""), callback); },
    clearAll: method("alarms.clearAll"),
    onAlarm: event("alarms.onAlarm"),
  };
  const notifications = {
    create: (...args) => {
      const callback = takeCallback(args);
      const nid = typeof args[0] === "string" ? args.shift() : "";
      return withCallback(call("notifications.create", nid, args[0] || {}), callback);
    },
    update: method("notifications.update"), clear: method("notifications.clear"), getAll: method("notifications.getAll"),
    getPermissionLevel: callback => withCallback(Promise.resolve("granted"), callback),
    onClicked: event("notifications.onClicked"), onClosed: event("notifications.onClosed"),
    onButtonClicked: event("notifications.onButtonClicked"), onShown: new Event(), onShowSettings: new Event(),
    TemplateType: {BASIC: "basic", IMAGE: "image", LIST: "list", PROGRESS: "progress"},
  };
  let menuNumber = 0;
  const menus = {
    create: (properties, callback) => {
      const p = {...properties};
      if (p.id === undefined) p.id = String(++menuNumber) + "-" + Math.random().toString(36).slice(2);
      if (typeof p.onclick === "function") { menuClicks.set(p.id, p.onclick); delete p.onclick; }
      withCallback(call("menus.create", p).then(done), callback);
      return p.id;
    },
    update: (menuId, properties, callback) => {
      const p = {...properties};
      if (typeof p.onclick === "function") { menuClicks.set(menuId, p.onclick); delete p.onclick; }
      return withCallback(call("menus.update", menuId, p).then(done), callback);
    },
    remove: (menuId, callback) => { menuClicks.delete(menuId); return withCallback(call("menus.remove", menuId).then(done), callback); },
    removeAll: callback => { menuClicks.clear(); return withCallback(call("menus.removeAll").then(done), callback); },
    onClicked: event("menus.onClicked"),
    ContextType: {ALL: "all", PAGE: "page", FRAME: "frame", SELECTION: "selection", LINK: "link", EDITABLE: "editable", IMAGE: "image", VIDEO: "video", AUDIO: "audio", ACTION: "action", BROWSER_ACTION: "browser_action", PAGE_ACTION: "page_action"},
    ItemType: {NORMAL: "normal", CHECKBOX: "checkbox", RADIO: "radio", SEPARATOR: "separator"},
    ACTION_MENU_TOP_LEVEL_LIMIT: 6,
  };
  const permissions = {
    contains: method("permissions.contains"), getAll: method("permissions.getAll"), request: method("permissions.request"), remove: method("permissions.remove"),
    onAdded: new Event(), onRemoved: new Event(),
  };
  const declarativeNetRequest = {
    updateDynamicRules: method("rules.updateDynamic", done), getDynamicRules: method("rules.dynamic"),
    updateSessionRules: method("rules.updateSession", done), getSessionRules: method("rules.session"),
    updateEnabledRulesets: method("rules.updateEnabled", done), getEnabledRulesets: method("rules.enabled"),
    getAvailableStaticRuleCount: callback => withCallback(Promise.resolve(30000), callback),
    isRegexSupported: method("rules.regexSupported"),
    testMatchOutcome: (...args) => withCallback(Promise.reject(new Error("Not available")), takeCallback(args)),
    setExtensionActionOptions: method("rules.actionOptions", done),
    onRuleMatchedDebug: new Event(),
    MAX_NUMBER_OF_DYNAMIC_RULES: 30000, MAX_NUMBER_OF_SESSION_RULES: 5000, MAX_NUMBER_OF_REGEX_RULES: 1000,
    MAX_NUMBER_OF_STATIC_RULESETS: 100, MAX_NUMBER_OF_ENABLED_STATIC_RULESETS: 50, GUARANTEED_MINIMUM_STATIC_RULES: 30000,
    DYNAMIC_RULESET_ID: "_dynamic", SESSION_RULESET_ID: "_session",
  };
  Object.assign(chrome, {
    tabs, windows, scripting, action, browserAction: action, pageAction, alarms, notifications,
    contextMenus: menus, menus, permissions, declarativeNetRequest,
  });
  Object.assign(chrome.extension, {
    getBackgroundPage: () => null,
    getViews: () => [],
    isAllowedIncognitoAccess: callback => withCallback(Promise.resolve(false), callback),
    isAllowedFileSchemeAccess: callback => withCallback(Promise.resolve(false), callback),
  });
  // A worker of version 3 is a page here, and may load scripts as a worker would.
  if (config.context === "background" && config.isWorker && typeof globalThis.importScripts !== "function") {
    globalThis.importScripts = (...urls) => {
      for (const u of urls) {
        const request = new XMLHttpRequest();
        request.open("GET", new URL(u, location.href).href, false);
        request.send();
        if (request.status !== 200 && request.status !== 0) throw new Error("Can't load " + u);
        (0, eval)(request.responseText + "\n//# sourceURL=" + u);
      }
    };
  }
  // Popups tell how large they want to be.
  if (config.context === "popup") {
    let last = "";
    const measure = () => {
      const e = document.documentElement;
      if (!e) return;
      const size = [Math.ceil(e.scrollWidth), Math.ceil(e.scrollHeight)];
      const key = size.join("x");
      if (key !== last) { last = key; call("popup.size", size[0], size[1]).catch(() => {}); }
    };
    const watch = () => { new ResizeObserver(measure).observe(document.documentElement); if (document.body) new ResizeObserver(measure).observe(document.body); measure(); };
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", watch); else watch();
    addEventListener("load", measure);
  }
}
const frozen = Object.freeze(chrome);
Object.defineProperty(globalThis, "chrome", {value: frozen, configurable: true, writable: true});
Object.defineProperty(globalThis, "browser", {value: frozen, configurable: true, writable: true});
})();
"""#
}
