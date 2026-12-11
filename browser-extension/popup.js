/*
 * PagePilot Remote — Popup Controller (Bilingual ZH/EN, 2-State Connected/Disconnected)
 */
(function () {
  "use strict";

  const isZH = /^zh/i.test(navigator.language || "");

  const I18N = isZH
    ? {
        brandSub: "iPhone · Watch · AirPods 隔空翻页",
        statusDisconnected: "未连接",
        statusConnecting: "连接中…",
        statusConnected: "已连接",
        statusError: "连接失败",
        addressLabel: "iPhone 连接地址",
        pinLabel: "配对码",
        connect: "连接",
        reconnect: "重新连接",
        cancel: "取消连接",
        disconnect: "断开",
        modeLabel: "翻页方式",
        modeHint: "智能识别微信读书、Kindle、幻灯片与长文滚动",
        modeAuto: "智能",
        modeScroll: "滚动",
        modeKeys: "方向键",
        ratioLabel: "每次滚动幅度",
        testPrev: "‹ 试翻上页",
        testNext: "试翻下页 ›",
        sendPage: "一键将当前网页送进 PagePilot 书架",
        sendingPage: "正在转换并发送到 iPhone…",
        sentSuccess: (title) => `已收进书架：《${title}》`,
        footer: "在 iPhone 打开 PagePilot → 手机遥控 → 浏览器",
        errors: {
          INVALID_ADDRESS: "请输入正确的 IP 地址，例如 192.168.1.23:8765",
          INVALID_PIN_FORMAT: "请输入 4 位数字配对码",
          INVALID_PIN: "配对码不正确，请对照 iPhone 屏幕重新输入",
          RATE_LIMITED: "错误次数过多，请 30 秒后再试或刷新配对码",
          UNREACHABLE: "连不上 iPhone：请确认在同一 Wi-Fi 且手机停留在浏览器遥控页",
          NOT_CONNECTED: "请先连接 iPhone",
          UNSUPPORTED_PAGE: "当前标签页不是普通网页，无法发送",
          IMPORT_IN_PROGRESS: "上一篇文章正在转换中，请稍候片刻",
          TIMEOUT: "发送超时，请保持 iPhone 屏幕点亮后重试"
        }
      }
    : {
        brandSub: "Hands-free via iPhone, Watch & AirPods",
        statusDisconnected: "Offline",
        statusConnecting: "Connecting…",
        statusConnected: "Connected",
        statusError: "Error",
        addressLabel: "iPhone Address",
        pinLabel: "PIN",
        connect: "Connect",
        reconnect: "Reconnect",
        cancel: "Cancel",
        disconnect: "Disconnect",
        modeLabel: "Flip Mode",
        modeHint: "Auto detects WeRead, Kindle, Slides & articles",
        modeAuto: "Auto",
        modeScroll: "Scroll",
        modeKeys: "Keys",
        ratioLabel: "Scroll Distance",
        testPrev: "‹ Test Prev",
        testNext: "Test Next ›",
        sendPage: "Send Current Page to PagePilot Shelf",
        sendingPage: "Converting & sending to iPhone…",
        sentSuccess: (title) => `Saved to shelf: ${title}`,
        footer: "Open PagePilot on iPhone → Phone Control → Browser",
        errors: {
          INVALID_ADDRESS: "Enter a valid local address, e.g. 192.168.1.23:8765",
          INVALID_PIN_FORMAT: "Enter the 4-digit pairing PIN",
          INVALID_PIN: "Incorrect PIN. Check the code on your iPhone.",
          RATE_LIMITED: "Too many incorrect PIN attempts. Wait 30s or refresh PIN.",
          UNREACHABLE: "Could not reach iPhone. Check same Wi-Fi & Browser remote screen.",
          NOT_CONNECTED: "Connect to your iPhone first.",
          UNSUPPORTED_PAGE: "Open a regular http/https webpage first.",
          IMPORT_IN_PROGRESS: "Another page is already importing. Please wait.",
          TIMEOUT: "Timed out waiting for iPhone. Keep PagePilot open and retry."
        }
      };

  const els = {
    brandSub: document.getElementById("brandSub"),
    statusPill: document.getElementById("statusPill"),
    connectedBar: document.getElementById("connectedBar"),
    connectedDeviceName: document.getElementById("connectedDeviceName"),
    disconnectLinkBtn: document.getElementById("disconnectLinkBtn"),
    connectCard: document.getElementById("connectCard"),
    sendCard: document.getElementById("sendCard"),
    addressLabel: document.getElementById("addressLabel"),
    pinLabel: document.getElementById("pinLabel"),
    addressInput: document.getElementById("addressInput"),
    pinInput: document.getElementById("pinInput"),
    errorText: document.getElementById("errorText"),
    connectBtn: document.getElementById("connectBtn"),
    disconnectBtn: document.getElementById("disconnectBtn"),
    modeLabel: document.getElementById("modeLabel"),
    modeHint: document.getElementById("modeHint"),
    modeAuto: document.getElementById("modeAuto"),
    modeScroll: document.getElementById("modeScroll"),
    modeKeys: document.getElementById("modeKeys"),
    ratioLabel: document.getElementById("ratioLabel"),
    scrollRatioGroup: document.getElementById("scrollRatioGroup"),
    testPrevBtn: document.getElementById("testPrevBtn"),
    testNextBtn: document.getElementById("testNextBtn"),
    sendPageBtn: document.getElementById("sendPageBtn"),
    sendStatus: document.getElementById("sendStatus"),
    footerHint: document.getElementById("footerHint")
  };

  function applyStaticCopy() {
    els.brandSub.textContent = I18N.brandSub;
    els.addressLabel.textContent = I18N.addressLabel;
    els.pinLabel.textContent = I18N.pinLabel;
    els.connectBtn.textContent = I18N.connect;
    els.disconnectBtn.textContent = I18N.cancel;
    els.disconnectLinkBtn.textContent = I18N.disconnect;
    els.modeLabel.textContent = I18N.modeLabel;
    els.modeHint.textContent = I18N.modeHint;
    els.modeAuto.textContent = I18N.modeAuto;
    els.modeScroll.textContent = I18N.modeScroll;
    els.modeKeys.textContent = I18N.modeKeys;
    els.ratioLabel.textContent = I18N.ratioLabel;
    els.testPrevBtn.textContent = I18N.testPrev;
    els.testNextBtn.textContent = I18N.testNext;
    els.sendPageBtn.textContent = I18N.sendPage;
    els.footerHint.textContent = I18N.footer;
  }

  function formatError(code) {
    if (!code) return "";
    return I18N.errors[code] || code;
  }

  function renderState(s) {
    if (!s) return;

    if (document.activeElement !== els.addressInput && s.address) {
      els.addressInput.value = s.address;
    }
    if (document.activeElement !== els.pinInput && s.pin) {
      els.pinInput.value = s.pin;
    }

    const isConnected = s.status === "connected";
    els.statusPill.className = "status-pill";
    els.connectedBar.classList.toggle("hidden", !isConnected);
    els.connectCard.classList.toggle("hidden", isConnected);
    els.sendCard.classList.toggle("hidden", !isConnected);
    els.brandSub.classList.toggle("hidden", isConnected);
    els.footerHint.classList.toggle("hidden", isConnected);

    if (isConnected) {
      els.statusPill.classList.add("connected");
      els.statusPill.textContent = I18N.statusConnected;
      els.connectedDeviceName.textContent = s.deviceName || "iPhone";
      els.sendPageBtn.disabled = false;
    } else if (s.status === "connecting") {
      els.statusPill.classList.add("connecting");
      els.statusPill.textContent = I18N.statusConnecting;
      els.connectBtn.classList.add("hidden");
      els.disconnectBtn.classList.remove("hidden");
    } else if (s.status === "error") {
      els.statusPill.classList.add("error");
      els.statusPill.textContent = I18N.statusError;
      els.connectBtn.textContent = I18N.reconnect;
      els.connectBtn.classList.remove("hidden");
      els.disconnectBtn.classList.add("hidden");
    } else {
      els.statusPill.textContent = I18N.statusDisconnected;
      els.connectBtn.textContent = I18N.connect;
      els.connectBtn.classList.remove("hidden");
      els.disconnectBtn.classList.add("hidden");
    }

    if (s.lastError) {
      els.errorText.textContent = formatError(s.lastError);
      els.errorText.classList.remove("hidden");
    } else {
      els.errorText.classList.add("hidden");
    }

    document.querySelectorAll("#modeGroup .seg-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.mode === s.mode);
    });
    els.scrollRatioGroup.classList.toggle("hidden", s.mode === "keys");

    document.querySelectorAll("#ratioGroup .seg-btn").forEach((btn) => {
      btn.classList.toggle("active", Math.abs(Number(btn.dataset.ratio) - Number(s.scrollRatio)) < 0.01);
    });
  }

  function triggerConnect() {
    els.errorText.classList.add("hidden");
    chrome.runtime.sendMessage(
      {
        type: "CONNECT",
        address: els.addressInput.value.trim(),
        pin: els.pinInput.value.trim()
      },
      (res) => {
        if (res && !res.ok && res.error) {
          els.errorText.textContent = formatError(res.error);
          els.errorText.classList.remove("hidden");
        }
      }
    );
  }

  function triggerDisconnect() {
    chrome.runtime.sendMessage({ type: "DISCONNECT" }, (res) => {
      if (res && res.state) renderState(res.state);
    });
  }

  els.connectBtn.addEventListener("click", triggerConnect);
  els.pinInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") triggerConnect();
  });
  els.addressInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      if (!els.pinInput.value.trim()) els.pinInput.focus();
      else triggerConnect();
    }
  });

  els.disconnectBtn.addEventListener("click", triggerDisconnect);
  els.disconnectLinkBtn.addEventListener("click", triggerDisconnect);

  document.querySelectorAll("#modeGroup .seg-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      chrome.runtime.sendMessage({ type: "UPDATE_SETTINGS", mode: btn.dataset.mode }, (res) => {
        if (res && res.state) renderState(res.state);
      });
    });
  });

  document.querySelectorAll("#ratioGroup .seg-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      chrome.runtime.sendMessage(
        { type: "UPDATE_SETTINGS", scrollRatio: Number(btn.dataset.ratio) },
        (res) => {
          if (res && res.state) renderState(res.state);
        }
      );
    });
  });

  els.testPrevBtn.addEventListener("click", () => {
    chrome.runtime.sendMessage({ type: "TEST_TURN", direction: "prev" });
  });

  els.testNextBtn.addEventListener("click", () => {
    chrome.runtime.sendMessage({ type: "TEST_TURN", direction: "next" });
  });

  els.sendPageBtn.addEventListener("click", () => {
    els.sendPageBtn.disabled = true;
    els.sendStatus.className = "send-status";
    els.sendStatus.textContent = I18N.sendingPage;
    els.sendStatus.classList.remove("hidden");

    chrome.runtime.sendMessage({ type: "SEND_CURRENT_PAGE" }, (res) => {
      els.sendPageBtn.disabled = false;
      if (res && res.ok) {
        els.sendStatus.className = "send-status";
        els.sendStatus.textContent = I18N.sentSuccess(res.title || "Web Article");
      } else {
        els.sendStatus.className = "send-status error";
        els.sendStatus.textContent = formatError((res && res.message) || "Failed");
      }
    });
  });

  chrome.runtime.onMessage.addListener((msg) => {
    if (msg && msg.type === "STATE_CHANGED") {
      renderState(msg.state);
    }
  });

  applyStaticCopy();
  chrome.runtime.sendMessage({ type: "GET_STATE" }, (res) => {
    if (res && res.state) renderState(res.state);
  });
})();
