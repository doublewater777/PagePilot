/*
 * PagePilot Remote — Manifest V3 Background Service Worker
 * Maintains a local-Wi-Fi WebSocket connection to PagePilot on iPhone,
 * routes incoming turn commands to the active tab, and relays web pages to PagePilot's bookshelf.
 */
importScripts("pager-engine.js");

const Engine = self.PagePilotPagerEngine;
const KEEPALIVE_ALARM = "pagepilot-ws-watchdog";
const HEARTBEAT_MS = 20000;

let ws = null;
let heartbeatTimer = null;
let reconnectTimer = null;
let reconnectDelayMs = 2000;
let pendingSendPageResolve = null;

const state = {
  status: "disconnected", // disconnected | connecting | connected | error
  address: "",
  pin: "",
  mode: "auto",
  scrollRatio: 0.85,
  shouldAutoReconnect: false,
  deviceName: "",
  lastError: "",
  lastPageTitle: "",
  lastPageUrl: "",
  lastProgress: 0
};

async function loadSettings() {
  const saved = await chrome.storage.local.get([
    "address",
    "pin",
    "mode",
    "scrollRatio",
    "shouldAutoReconnect"
  ]);
  if (typeof saved.address === "string") state.address = saved.address;
  if (typeof saved.pin === "string") state.pin = saved.pin;
  if (typeof saved.mode === "string") state.mode = saved.mode;
  if (typeof saved.scrollRatio === "number") state.scrollRatio = saved.scrollRatio;
  if (typeof saved.shouldAutoReconnect === "boolean") {
    state.shouldAutoReconnect = saved.shouldAutoReconnect;
  }
}

async function saveSettings() {
  await chrome.storage.local.set({
    address: state.address,
    pin: state.pin,
    mode: state.mode,
    scrollRatio: state.scrollRatio,
    shouldAutoReconnect: state.shouldAutoReconnect
  });
}

function updateBadge() {
  if (state.status === "connected") {
    chrome.action.setBadgeText({ text: "ON" });
    chrome.action.setBadgeBackgroundColor({ color: "#0D9488" });
  } else if (state.status === "connecting") {
    chrome.action.setBadgeText({ text: "…" });
    chrome.action.setBadgeBackgroundColor({ color: "#2563EB" });
  } else if (state.status === "error") {
    chrome.action.setBadgeText({ text: "!" });
    chrome.action.setBadgeBackgroundColor({ color: "#EA580C" });
  } else {
    chrome.action.setBadgeText({ text: "" });
  }
}

function broadcastState() {
  updateBadge();
  chrome.runtime.sendMessage({ type: "STATE_CHANGED", state: publicState() }, () => {
    void chrome.runtime.lastError;
  });
}

function publicState() {
  return {
    status: state.status,
    address: state.address,
    pin: state.pin,
    mode: state.mode,
    scrollRatio: state.scrollRatio,
    deviceName: state.deviceName,
    lastError: state.lastError,
    lastPageTitle: state.lastPageTitle,
    lastPageUrl: state.lastPageUrl,
    lastProgress: state.lastProgress
  };
}

function clearTimers() {
  if (heartbeatTimer) {
    clearInterval(heartbeatTimer);
    heartbeatTimer = null;
  }
  if (reconnectTimer) {
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
  }
}

function sendJSON(obj) {
  if (!ws || ws.readyState !== WebSocket.OPEN) return false;
  try {
    ws.send(JSON.stringify(obj));
    return true;
  } catch {
    return false;
  }
}

async function getActiveWebTab() {
  const tabs = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  const tab = tabs && tabs[0];
  if (!tab || !tab.id) return null;
  return tab;
}

function isScriptableURL(url) {
  return typeof url === "string" && /^https?:\/\//i.test(url);
}

async function sendToTabWithInjection(tab, message) {
  if (!tab || !tab.id || !isScriptableURL(tab.url)) {
    return {
      ok: false,
      pageTitle: (tab && tab.title) || "",
      pageUrl: (tab && tab.url) || "",
      progress: 0,
      error: "Current tab is not a standard web page"
    };
  }

  try {
    return await chrome.tabs.sendMessage(tab.id, message);
  } catch {
    // Content script wasn't loaded yet (e.g. tab existed before extension installed). Inject now.
    try {
      await chrome.scripting.executeScript({
        target: { tabId: tab.id },
        files: ["pager-engine.js", "content.js"]
      });
      return await chrome.tabs.sendMessage(tab.id, message);
    } catch (err) {
      return {
        ok: false,
        pageTitle: tab.title || "",
        pageUrl: tab.url || "",
        progress: 0,
        error: String(err && err.message ? err.message : err)
      };
    }
  }
}

async function readActiveTabStatus() {
  const tab = await getActiveWebTab();
  if (!tab) {
    return { pageTitle: "", pageUrl: "", progress: 0 };
  }
  if (!isScriptableURL(tab.url)) {
    return { pageTitle: tab.title || "", pageUrl: tab.url || "", progress: 0 };
  }
  const resp = await sendToTabWithInjection(tab, { type: "GET_STATUS" });
  const result = {
    pageTitle: (resp && resp.pageTitle) || tab.title || "",
    pageUrl: (resp && resp.pageUrl) || tab.url || "",
    progress: typeof (resp && resp.progress) === "number" ? resp.progress : 0
  };
  state.lastPageTitle = result.pageTitle;
  state.lastPageUrl = result.pageUrl;
  state.lastProgress = result.progress;
  return result;
}

async function pushActiveTabStatus(replyTo) {
  if (state.status !== "connected") return;
  const info = await readActiveTabStatus();
  sendJSON({
    type: "status",
    replyTo: replyTo || undefined,
    ok: true,
    pageTitle: info.pageTitle,
    pageUrl: info.pageUrl,
    progress: info.progress,
    mode: state.mode
  });
  broadcastState();
}

async function handleIncomingTurn(msg) {
  const tab = await getActiveWebTab();
  const res = await sendToTabWithInjection(tab, {
    type: "TURN_PAGE",
    direction: msg.direction === "prev" ? "prev" : "next",
    mode: state.mode,
    scrollRatio: state.scrollRatio,
    source: msg.source || "iphone"
  });

  state.lastPageTitle = res.pageTitle || state.lastPageTitle;
  state.lastPageUrl = res.pageUrl || state.lastPageUrl;
  state.lastProgress = typeof res.progress === "number" ? res.progress : state.lastProgress;

  sendJSON({
    type: "status",
    replyTo: msg.id,
    ok: Boolean(res.ok),
    pageTitle: state.lastPageTitle,
    pageUrl: state.lastPageUrl,
    progress: state.lastProgress,
    mode: state.mode
  });
  broadcastState();
  return res;
}

function scheduleReconnect() {
  if (!state.shouldAutoReconnect || !state.address || !state.pin) return;
  if (reconnectTimer) return;
  const delay = reconnectDelayMs;
  reconnectDelayMs = Math.min(15000, reconnectDelayMs * 2);
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    connect(state.address, state.pin);
  }, delay);
}

async function connect(rawAddress, rawPin) {
  const wsURL = Engine.normalizeWebSocketURL(rawAddress);
  const pin = String(rawPin || "").trim();

  if (!wsURL) {
    state.status = "error";
    state.lastError = "INVALID_ADDRESS";
    broadcastState();
    return { ok: false, error: state.lastError };
  }
  if (!/^\d{4}$/.test(pin)) {
    state.status = "error";
    state.lastError = "INVALID_PIN_FORMAT";
    broadcastState();
    return { ok: false, error: state.lastError };
  }

  disconnectInternal(false);

  state.address = rawAddress.trim();
  state.pin = pin;
  state.shouldAutoReconnect = true;
  state.status = "connecting";
  state.lastError = "";
  await saveSettings();
  broadcastState();

  try {
    const socket = new WebSocket(wsURL);
    ws = socket;

    socket.onopen = async () => {
      if (ws !== socket) return;
      const tabInfo = await readActiveTabStatus();
      sendJSON({
        type: "hello",
        pin: state.pin,
        clientName: Engine.detectClientName(navigator.userAgent),
        pageTitle: tabInfo.pageTitle,
        pageUrl: tabInfo.pageUrl,
        progress: tabInfo.progress
      });
    };

    socket.onmessage = async (event) => {
      if (ws !== socket) return;
      let msg;
      try {
        msg = JSON.parse(String(event.data || ""));
      } catch {
        return;
      }

      if (msg.type === "welcome") {
        state.status = "connected";
        state.deviceName = msg.deviceName || "iPhone";
        state.lastError = "";
        reconnectDelayMs = 2000;
        chrome.alarms.create(KEEPALIVE_ALARM, { periodInMinutes: 1 });
        heartbeatTimer = setInterval(() => {
          sendJSON({ type: "ping" });
        }, HEARTBEAT_MS);
        broadcastState();
        return;
      }

      if (msg.type === "error") {
        state.status = "error";
        state.lastError = msg.code || msg.message || "CONNECTION_ERROR";
        if (msg.code === "INVALID_PIN") {
          state.shouldAutoReconnect = false;
          await saveSettings();
        }
        broadcastState();
        return;
      }

      if (msg.type === "turn") {
        await handleIncomingTurn(msg);
        return;
      }

      if (msg.type === "send_page_ack") {
        if (pendingSendPageResolve) {
          const resolve = pendingSendPageResolve;
          pendingSendPageResolve = null;
          resolve({
            ok: Boolean(msg.ok),
            title: msg.title || "",
            message: msg.message || ""
          });
        }
        return;
      }
    };

    socket.onerror = () => {
      if (ws !== socket) return;
      if (state.status !== "error") {
        state.lastError = "UNREACHABLE";
      }
    };

    socket.onclose = () => {
      if (ws !== socket) return;
      ws = null;
      clearTimers();
      if (pendingSendPageResolve) {
        const resolve = pendingSendPageResolve;
        pendingSendPageResolve = null;
        resolve({ ok: false, message: "Connection closed" });
      }
      if (state.status !== "error" || state.lastError === "UNREACHABLE") {
        state.status = state.shouldAutoReconnect ? "connecting" : "disconnected";
      }
      broadcastState();
      if (state.shouldAutoReconnect) {
        scheduleReconnect();
      }
    };

    return { ok: true };
  } catch (err) {
    state.status = "error";
    state.lastError = String(err && err.message ? err.message : err);
    broadcastState();
    return { ok: false, error: state.lastError };
  }
}

function disconnectInternal(userInitiated) {
  clearTimers();
  if (userInitiated) {
    state.shouldAutoReconnect = false;
    state.status = "disconnected";
    state.lastError = "";
    state.deviceName = "";
    chrome.alarms.clear(KEEPALIVE_ALARM);
    saveSettings();
  }
  if (ws) {
    const old = ws;
    ws = null;
    try {
      old.close();
    } catch {
      // Ignore.
    }
  }
  if (userInitiated) {
    broadcastState();
  }
}

async function sendCurrentPageToPagePilot() {
  if (state.status !== "connected") {
    return { ok: false, message: "NOT_CONNECTED" };
  }
  const tab = await getActiveWebTab();
  if (!tab || !isScriptableURL(tab.url)) {
    return { ok: false, message: "UNSUPPORTED_PAGE" };
  }

  const captured = await sendToTabWithInjection(tab, { type: "CAPTURE_PAGE" });
  if (!captured || !captured.ok) {
    return { ok: false, message: (captured && captured.error) || "CAPTURE_FAILED" };
  }

  const sent = sendJSON({
    type: "send_page",
    url: captured.url,
    title: captured.title,
    html: captured.html
  });
  if (!sent) {
    return { ok: false, message: "SEND_FAILED" };
  }

  return new Promise((resolve) => {
    const timeout = setTimeout(() => {
      if (pendingSendPageResolve) {
        pendingSendPageResolve = null;
        resolve({ ok: false, message: "TIMEOUT" });
      }
    }, 25000);

    pendingSendPageResolve = (ack) => {
      clearTimeout(timeout);
      resolve(ack);
    };
  });
}

// Keep status fresh when switching tabs or finishing navigation.
chrome.tabs.onActivated.addListener(() => {
  if (state.status === "connected") {
    pushActiveTabStatus();
  }
});

chrome.tabs.onUpdated.addListener((_tabId, changeInfo, tab) => {
  if (state.status === "connected" && tab.active && changeInfo.status === "complete") {
    pushActiveTabStatus();
  }
});

// Watchdog alarm restores connection if Chrome ever wakes the service worker from sleep.
chrome.alarms.onAlarm.addListener(async (alarm) => {
  if (alarm.name !== KEEPALIVE_ALARM) return;
  await loadSettings();
  if (state.shouldAutoReconnect && (!ws || ws.readyState === WebSocket.CLOSED)) {
    connect(state.address, state.pin);
  }
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message || !message.type) return;

  if (message.type === "GET_STATE") {
    loadSettings().then(() => sendResponse({ ok: true, state: publicState() }));
    return true;
  }

  if (message.type === "CONNECT") {
    connect(message.address, message.pin).then(sendResponse);
    return true;
  }

  if (message.type === "DISCONNECT") {
    disconnectInternal(true);
    sendResponse({ ok: true, state: publicState() });
    return;
  }

  if (message.type === "UPDATE_SETTINGS") {
    if (typeof message.mode === "string") state.mode = message.mode;
    if (typeof message.scrollRatio === "number") state.scrollRatio = message.scrollRatio;
    saveSettings().then(() => {
      broadcastState();
      sendResponse({ ok: true, state: publicState() });
    });
    return true;
  }

  if (message.type === "TEST_TURN") {
    handleIncomingTurn({ id: "popup-test", direction: message.direction, source: "popup" })
      .then((res) => sendResponse(res));
    return true;
  }

  if (message.type === "SEND_CURRENT_PAGE") {
    sendCurrentPageToPagePilot().then(sendResponse);
    return true;
  }

  if (message.type === "CONTENT_PROGRESS_UPDATE") {
    if (state.status === "connected") {
      state.lastPageTitle = message.pageTitle || state.lastPageTitle;
      state.lastPageUrl = message.pageUrl || state.lastPageUrl;
      state.lastProgress = typeof message.progress === "number" ? message.progress : state.lastProgress;
      sendJSON({
        type: "status",
        ok: true,
        pageTitle: state.lastPageTitle,
        pageUrl: state.lastPageUrl,
        progress: state.lastProgress,
        mode: state.mode
      });
    }
    return;
  }
});

// Restore saved settings on service worker startup.
loadSettings().then(() => {
  updateBadge();
  if (state.shouldAutoReconnect && state.address && state.pin) {
    connect(state.address, state.pin);
  }
});
