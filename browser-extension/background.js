/*
 * PagePilot Remote — Manifest V3 Background Service Worker
 * Maintains a local-Wi-Fi WebSocket connection to PagePilot on iPhone,
 * routes precision scroll, page turns, tab/history/zoom/auto-scroll actions to the active tab,
 * and relays webpages to PagePilot's offline bookshelf.
 */
importScripts("pager-engine.js");

const Engine = self.PagePilotPagerEngine;
const KEEPALIVE_ALARM = "pagepilot-ws-watchdog";
const HEARTBEAT_MS = 20000;

let ws = null;
let connectionSeq = 0;
let heartbeatTimer = null;
let reconnectTimer = null;
let reconnectDelayMs = 2000;
const pendingSendPageRequests = new Map();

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
  lastProgress: 0,
  lastZoom: 1.0,
  tabIndex: 0,
  tabCount: 0,
  autoScrollSpeed: 0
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
    lastProgress: state.lastProgress,
    lastZoom: state.lastZoom,
    tabIndex: state.tabIndex,
    tabCount: state.tabCount,
    autoScrollSpeed: state.autoScrollSpeed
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

function sendJSON(obj, targetSocket) {
  const socket = targetSocket || ws;
  if (!socket || socket.readyState !== WebSocket.OPEN) return false;
  try {
    socket.send(JSON.stringify(obj));
    return true;
  } catch {
    return false;
  }
}

function buildStatusPayload(replyTo, ok, didTurnPage) {
  return {
    type: "status",
    replyTo: replyTo || undefined,
    ok: ok !== false,
    didTurnPage: typeof didTurnPage === "boolean" ? didTurnPage : (ok !== false),
    pageTitle: state.lastPageTitle,
    pageUrl: state.lastPageUrl,
    progress: state.lastProgress,
    mode: state.mode,
    scrollRatio: state.scrollRatio,
    zoom: state.lastZoom,
    tabIndex: state.tabIndex,
    tabCount: state.tabCount,
    autoScrollSpeed: state.autoScrollSpeed
  };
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
      autoScrollSpeed: 0,
      error: "Current tab is not a standard web page"
    };
  }

  try {
    return await chrome.tabs.sendMessage(tab.id, message);
  } catch {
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
        autoScrollSpeed: 0,
        error: String(err && err.message ? err.message : err)
      };
    }
  }
}

async function refreshTabWindowMetadata(tab) {
  if (!tab || !tab.id) {
    state.tabIndex = 0;
    state.tabCount = 0;
    state.lastZoom = 1.0;
    return;
  }
  try {
    const [windowTabs, zoom] = await Promise.all([
      chrome.tabs.query({ windowId: tab.windowId }),
      chrome.tabs.getZoom(tab.id).catch(() => 1.0)
    ]);
    state.tabCount = windowTabs.length;
    const idx = windowTabs.findIndex((t) => t.id === tab.id);
    state.tabIndex = idx >= 0 ? idx + 1 : 0;
    state.lastZoom = typeof zoom === "number" && Number.isFinite(zoom) ? zoom : 1.0;
  } catch {
    // Keep existing metadata.
  }
}

async function readActiveTabStatus() {
  const tab = await getActiveWebTab();
  if (!tab) {
    return { pageTitle: "", pageUrl: "", progress: 0 };
  }
  await refreshTabWindowMetadata(tab);
  if (!isScriptableURL(tab.url)) {
    state.lastPageTitle = tab.title || "";
    state.lastPageUrl = tab.url || "";
    state.lastProgress = 0;
    state.autoScrollSpeed = 0;
    return { pageTitle: state.lastPageTitle, pageUrl: state.lastPageUrl, progress: 0 };
  }
  const resp = await sendToTabWithInjection(tab, { type: "GET_STATUS" });
  state.lastPageTitle = (resp && resp.pageTitle) || tab.title || "";
  state.lastPageUrl = (resp && resp.pageUrl) || tab.url || "";
  state.lastProgress = typeof (resp && resp.progress) === "number" ? resp.progress : 0;
  state.autoScrollSpeed = typeof (resp && resp.autoScrollSpeed) === "number" ? resp.autoScrollSpeed : 0;
  return {
    pageTitle: state.lastPageTitle,
    pageUrl: state.lastPageUrl,
    progress: state.lastProgress
  };
}

async function pushActiveTabStatus(replyTo, ok) {
  if (state.status !== "connected") return;
  await readActiveTabStatus();
  sendJSON(buildStatusPayload(replyTo, ok));
  broadcastState();
}

async function handleIncomingTurn(msg) {
  const tab = await getActiveWebTab();
  await refreshTabWindowMetadata(tab);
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
  state.autoScrollSpeed = typeof res.autoScrollSpeed === "number" ? res.autoScrollSpeed : 0;

  sendJSON(buildStatusPayload(msg.id, Boolean(res.ok), Boolean(res.didTurnPage)));
  broadcastState();
  return res;
}

async function handleIncomingScroll(msg) {
  const tab = await getActiveWebTab();
  if (!tab || !isScriptableURL(tab.url)) return;
  const res = await sendToTabWithInjection(tab, {
    type: "SCROLL_DELTA",
    deltaY: Number(msg.deltaY) || 0,
    smooth: Boolean(msg.smooth)
  });
  if (res && res.ok) {
    state.lastProgress = typeof res.progress === "number" ? res.progress : state.lastProgress;
    state.autoScrollSpeed = 0;
  }
}

async function handleIncomingAction(msg) {
  const action = String(msg.action || "");
  const tab = await getActiveWebTab();

  if (action === "tab_prev" || action === "tab_next") {
    if (!tab) {
      sendJSON(buildStatusPayload(msg.id, false));
      return;
    }
    const windowTabs = await chrome.tabs.query({ windowId: tab.windowId });
    if (windowTabs.length > 1) {
      const currentIdx = windowTabs.findIndex((t) => t.id === tab.id);
      const nextIdx = Engine.computeAdjacentTabIndex(
        currentIdx,
        windowTabs.length,
        action === "tab_prev" ? "prev" : "next"
      );
      const targetTab = windowTabs[nextIdx];
      if (targetTab && targetTab.id) {
        await chrome.tabs.update(targetTab.id, { active: true });
        await new Promise((r) => setTimeout(r, 120));
      }
    }
    await pushActiveTabStatus(msg.id, true);
    return;
  }

  if (action === "history_back" || action === "history_forward") {
    if (!tab || !tab.id) {
      sendJSON(buildStatusPayload(msg.id, false));
      return;
    }
    let ok = true;
    try {
      if (action === "history_back") await chrome.tabs.goBack(tab.id);
      else await chrome.tabs.goForward(tab.id);
      await new Promise((r) => setTimeout(r, 250));
    } catch {
      ok = false;
    }
    await pushActiveTabStatus(msg.id, ok);
    return;
  }

  if (action === "zoom_in" || action === "zoom_out" || action === "zoom_reset") {
    if (!tab || !tab.id) {
      sendJSON(buildStatusPayload(msg.id, false));
      return;
    }
    try {
      const currentZoom = await chrome.tabs.getZoom(tab.id);
      const nextZoom = Engine.computeNextZoom(currentZoom, action);
      await chrome.tabs.setZoom(tab.id, nextZoom);
      state.lastZoom = nextZoom;
      sendJSON(buildStatusPayload(msg.id, true));
      broadcastState();
    } catch {
      sendJSON(buildStatusPayload(msg.id, false));
    }
    return;
  }

  if (action === "scroll_top" || action === "scroll_bottom") {
    const res = await sendToTabWithInjection(tab, {
      type: "SCROLL_EDGE",
      edge: action === "scroll_bottom" ? "bottom" : "top"
    });
    if (res && res.ok) {
      state.lastProgress = typeof res.progress === "number" ? res.progress : state.lastProgress;
      state.autoScrollSpeed = 0;
    }
    sendJSON(buildStatusPayload(msg.id, Boolean(res && res.ok)));
    broadcastState();
    return;
  }

  if (action === "auto_scroll") {
    const res = await sendToTabWithInjection(tab, {
      type: "SET_AUTO_SCROLL",
      speed: Number(msg.speed) || 0
    });
    if (res && res.ok) {
      state.autoScrollSpeed = typeof res.autoScrollSpeed === "number" ? res.autoScrollSpeed : 0;
      state.lastProgress = typeof res.progress === "number" ? res.progress : state.lastProgress;
    }
    sendJSON(buildStatusPayload(msg.id, Boolean(res && res.ok)));
    broadcastState();
    return;
  }

  if (action === "set_mode") {
    if (typeof msg.mode === "string" && ["auto", "scroll", "keys"].includes(msg.mode)) {
      state.mode = msg.mode;
    }
    if (typeof msg.scrollRatio === "number" && Number.isFinite(msg.scrollRatio)) {
      state.scrollRatio = Math.min(1.0, Math.max(0.25, msg.scrollRatio));
    }
    await saveSettings();
    sendJSON(buildStatusPayload(msg.id, true));
    broadcastState();
    return;
  }

  if (action === "request_send_page") {
    const res = await sendCurrentPageToPagePilot();
    sendJSON(buildStatusPayload(msg.id, Boolean(res && res.ok)));
    return;
  }

  sendJSON(buildStatusPayload(msg.id, false));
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
    const seq = ++connectionSeq;
    const socket = new WebSocket(wsURL);
    ws = socket;

    socket.onopen = async () => {
      if (ws !== socket || seq !== connectionSeq) return;
      const tabInfo = await readActiveTabStatus();
      if (ws !== socket || seq !== connectionSeq) return;
      sendJSON({
        type: "hello",
        pin: state.pin,
        clientName: Engine.detectClientName(navigator.userAgent),
        pageTitle: tabInfo.pageTitle,
        pageUrl: tabInfo.pageUrl,
        progress: tabInfo.progress,
        mode: state.mode,
        scrollRatio: state.scrollRatio,
        zoom: state.lastZoom,
        tabIndex: state.tabIndex,
        tabCount: state.tabCount,
        autoScrollSpeed: state.autoScrollSpeed
      }, socket);
    };

    socket.onmessage = async (event) => {
      if (ws !== socket || seq !== connectionSeq) return;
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
          sendJSON({ type: "ping" }, socket);
        }, HEARTBEAT_MS);
        broadcastState();
        return;
      }

      if (msg.type === "error") {
        state.status = "error";
        state.lastError = msg.code || msg.message || "CONNECTION_ERROR";
        if (msg.code === "INVALID_PIN" || msg.code === "RATE_LIMITED") {
          state.shouldAutoReconnect = false;
          await saveSettings();
        }
        broadcastState();
        return;
      }

      // Security gate: ignore all control / page commands until handshake welcome completes.
      if (state.status !== "connected") {
        return;
      }

      if (msg.type === "turn") {
        await handleIncomingTurn(msg);
        return;
      }

      if (msg.type === "scroll") {
        await handleIncomingScroll(msg);
        return;
      }

      if (msg.type === "action") {
        await handleIncomingAction(msg);
        return;
      }

      if (msg.type === "send_page_ack") {
        const ackPayload = {
          ok: Boolean(msg.ok),
          title: msg.title || "",
          message: msg.message || ""
        };
        if (msg.requestId && pendingSendPageRequests.has(msg.requestId)) {
          const entry = pendingSendPageRequests.get(msg.requestId);
          pendingSendPageRequests.delete(msg.requestId);
          clearTimeout(entry.timeout);
          entry.resolve(ackPayload);
        } else if (pendingSendPageRequests.size === 1) {
          const [onlyKey, entry] = pendingSendPageRequests.entries().next().value;
          pendingSendPageRequests.delete(onlyKey);
          clearTimeout(entry.timeout);
          entry.resolve(ackPayload);
        }
        return;
      }
    };

    socket.onerror = () => {
      if (ws !== socket || seq !== connectionSeq) return;
      if (state.status !== "error") {
        state.lastError = "UNREACHABLE";
      }
    };

    socket.onclose = () => {
      if (ws !== socket || seq !== connectionSeq) return;
      ws = null;
      clearTimers();
      for (const [reqId, entry] of pendingSendPageRequests.entries()) {
        clearTimeout(entry.timeout);
        entry.resolve({ ok: false, message: "Connection closed" });
        pendingSendPageRequests.delete(reqId);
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

  const requestId = `req-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const sent = sendJSON({
    type: "send_page",
    requestId,
    url: captured.url,
    title: captured.title,
    html: captured.html
  });
  if (!sent) {
    return { ok: false, message: "SEND_FAILED" };
  }

  return new Promise((resolve) => {
    const timeout = setTimeout(() => {
      if (pendingSendPageRequests.has(requestId)) {
        pendingSendPageRequests.delete(requestId);
        resolve({ ok: false, message: "TIMEOUT" });
      }
    }, 25000);

    pendingSendPageRequests.set(requestId, { resolve, timeout });
  });
}

// Keep status fresh on tab switch, page load, tab close/create, and zoom change.
chrome.tabs.onActivated.addListener(() => {
  if (state.status === "connected") {
    pushActiveTabStatus();
  }
});

chrome.tabs.onUpdated.addListener((_tabId, changeInfo, tab) => {
  if (state.status === "connected" && tab.active && (changeInfo.status === "complete" || changeInfo.title)) {
    pushActiveTabStatus();
  }
});

chrome.tabs.onZoomChange.addListener((zoomChangeInfo) => {
  if (state.status === "connected") {
    state.lastZoom = zoomChangeInfo.newZoomFactor;
    sendJSON(buildStatusPayload(undefined, true));
    broadcastState();
  }
});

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
    return true;
  }

  if (message.type === "UPDATE_SETTINGS") {
    if (typeof message.mode === "string") state.mode = message.mode;
    if (typeof message.scrollRatio === "number") state.scrollRatio = message.scrollRatio;
    saveSettings().then(() => {
      if (state.status === "connected") {
        sendJSON(buildStatusPayload(undefined, true));
      }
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
    // Only accept progress reports from the active top-level document so background tabs never clobber state.
    if (
      state.status === "connected" &&
      _sender &&
      _sender.tab &&
      _sender.tab.active &&
      (_sender.frameId === undefined || _sender.frameId === 0)
    ) {
      state.lastPageTitle = message.pageTitle || state.lastPageTitle;
      state.lastPageUrl = message.pageUrl || state.lastPageUrl;
      state.lastProgress = typeof message.progress === "number" ? message.progress : state.lastProgress;
      if (typeof message.autoScrollSpeed === "number") {
        state.autoScrollSpeed = message.autoScrollSpeed;
      }
      sendJSON(buildStatusPayload(undefined, true));
    }
    return;
  }
});

loadSettings().then(() => {
  updateBadge();
  if (state.shouldAutoReconnect && state.address && state.pin) {
    connect(state.address, state.pin);
  }
});
