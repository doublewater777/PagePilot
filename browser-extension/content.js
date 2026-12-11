/*
 * PagePilot Remote — Page Content Script
 * Executes smooth scroll or keyboard page turns on the active tab,
 * reports live reading progress, and captures rendered HTML for one-click EPUB import.
 */
(function () {
  "use strict";

  if (window.__pagePilotRemoteContentLoaded) return;
  window.__pagePilotRemoteContentLoaded = true;

  const Engine = globalThis.PagePilotPagerEngine;
  let hudTimer = null;
  let scrollReportTimer = null;

  function isScrollableElement(el) {
    if (!el || el === document.body || el === document.documentElement) return false;
    const style = window.getComputedStyle(el);
    const overflowY = style.overflowY;
    if (overflowY !== "auto" && overflowY !== "scroll" && overflowY !== "overlay") {
      return false;
    }
    return el.scrollHeight - el.clientHeight > 60 && el.clientHeight >= 180;
  }

  function findScrollableContainer() {
    // 1. Check element at viewport center (works for Notion, Feishu, PDF.js, Slack, split docs).
    const centerEl = document.elementFromPoint(
      Math.floor(window.innerWidth / 2),
      Math.floor(window.innerHeight / 2)
    );
    let node = centerEl;
    while (node && node !== document.body && node !== document.documentElement) {
      if (isScrollableElement(node)) {
        return node;
      }
      node = node.parentElement;
    }

    // 2. Check common app scrollers explicitly if center hit an overlay.
    const knownSelectors = [
      "#viewerContainer",
      ".notion-scroller.vertical",
      ".lark-editor-scroller",
      "main",
      "[role='main']"
    ];
    for (const sel of knownSelectors) {
      const candidate = document.querySelector(sel);
      if (isScrollableElement(candidate)) {
        return candidate;
      }
    }

    // 3. Default document scroller.
    return document.scrollingElement || document.documentElement || document.body;
  }

  function getScrollMetrics(container) {
    const isDocument =
      container === document.scrollingElement ||
      container === document.documentElement ||
      container === document.body;
    if (isDocument) {
      const el = document.scrollingElement || document.documentElement;
      return {
        isDocument: true,
        scrollTop: window.scrollY || el.scrollTop || 0,
        viewportHeight: window.innerHeight || el.clientHeight || 600,
        scrollHeight: Math.max(el.scrollHeight || 0, document.body ? document.body.scrollHeight : 0)
      };
    }
    return {
      isDocument: false,
      scrollTop: container.scrollTop || 0,
      viewportHeight: container.clientHeight || window.innerHeight || 600,
      scrollHeight: container.scrollHeight || 0
    };
  }

  function currentProgress() {
    const container = findScrollableContainer();
    const m = getScrollMetrics(container);
    return Engine.computeScrollProgress(m.scrollTop, m.viewportHeight, m.scrollHeight);
  }

  function dispatchArrowKey(direction) {
    const isNext = direction !== "prev";
    const key = isNext ? "ArrowRight" : "ArrowLeft";
    const code = isNext ? "ArrowRight" : "ArrowLeft";
    const keyCode = isNext ? 39 : 37;

    const target =
      (document.activeElement && document.activeElement !== document.body
        ? document.activeElement
        : null) ||
      document.body ||
      document.documentElement;

    const eventInit = {
      key,
      code,
      keyCode,
      which: keyCode,
      bubbles: true,
      cancelable: true,
      composed: true
    };

    const downEvent = new KeyboardEvent("keydown", eventInit);
    const upEvent = new KeyboardEvent("keyup", eventInit);
    target.dispatchEvent(downEvent);
    window.dispatchEvent(new KeyboardEvent("keydown", eventInit));
    target.dispatchEvent(upEvent);
    window.dispatchEvent(new KeyboardEvent("keyup", eventInit));

    // WeRead Web fallback for next/prev chapter button at page boundary.
    if (/weread\.qq\.com$/i.test(location.hostname)) {
      const btnSelector = isNext
        ? ".readerFooter_button, button[title*='下一章'], button[title*='下一页']"
        : "button[title*='上一章'], button[title*='上一页']";
      const btn = document.querySelector(btnSelector);
      if (btn && btn.offsetParent !== null && !downEvent.defaultPrevented) {
        btn.click();
      }
    }
  }

  function showTurnHUD(direction, strategy) {
    const id = "__pagepilot_remote_hud";
    let el = document.getElementById(id);
    if (!el) {
      el = document.createElement("div");
      el.id = id;
      Object.assign(el.style, {
        position: "fixed",
        right: "20px",
        bottom: "20px",
        zIndex: "2147483647",
        padding: "7px 14px",
        borderRadius: "999px",
        background: "rgba(15, 23, 42, 0.84)",
        color: "#f8fafc",
        fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', sans-serif",
        fontSize: "12.5px",
        fontWeight: "600",
        letterSpacing: "0.01em",
        boxShadow: "0 8px 24px rgba(0,0,0,0.22)",
        backdropFilter: "blur(10px)",
        pointerEvents: "none",
        transition: "opacity 180ms ease, transform 180ms ease",
        opacity: "0",
        transform: "translateY(6px)"
      });
      (document.body || document.documentElement).appendChild(el);
    }

    const label = direction === "prev" ? "‹ PagePilot" : "PagePilot ›";
    const suffix = strategy === "keys" ? " · Key" : "";
    el.textContent = label + suffix;

    requestAnimationFrame(() => {
      el.style.opacity = "1";
      el.style.transform = "translateY(0)";
    });

    if (hudTimer) clearTimeout(hudTimer);
    hudTimer = setTimeout(() => {
      el.style.opacity = "0";
      el.style.transform = "translateY(6px)";
    }, 750);
  }

  function performTurn(direction, mode, scrollRatio) {
    const hasRevealPresentation = Boolean(window.Reveal && typeof window.Reveal.next === "function");
    const strategy = Engine.resolveFlipStrategy(location.href, mode, { hasRevealPresentation });

    let progress = currentProgress();

    if (strategy === "keys") {
      if (hasRevealPresentation) {
        if (direction === "prev") window.Reveal.prev();
        else window.Reveal.next();
      } else {
        dispatchArrowKey(direction);
      }
      progress = currentProgress();
    } else {
      const container = findScrollableContainer();
      const metrics = getScrollMetrics(container);
      const calc = Engine.computeScrollTarget({
        currentTop: metrics.scrollTop,
        viewportHeight: metrics.viewportHeight,
        scrollHeight: metrics.scrollHeight,
        direction,
        stepRatio: scrollRatio
      });
      if (metrics.isDocument) {
        window.scrollTo({ top: calc.nextTop, behavior: "smooth" });
      } else {
        container.scrollTo({ top: calc.nextTop, behavior: "smooth" });
      }
      progress = calc.progress;
    }

    showTurnHUD(direction, strategy);
    return {
      ok: true,
      pageTitle: document.title || location.hostname,
      pageUrl: location.href,
      progress,
      strategy
    };
  }

  function captureRenderedPage() {
    const rawHTML = document.documentElement ? document.documentElement.outerHTML : "";
    return {
      ok: true,
      url: location.href,
      title: document.title || location.hostname,
      html: Engine.sanitizeCapturedHTML(rawHTML)
    };
  }

  // Periodically notify background on manual scroll so iPhone/Watch progress stays accurate.
  window.addEventListener(
    "scroll",
    () => {
      if (scrollReportTimer) return;
      scrollReportTimer = setTimeout(() => {
        scrollReportTimer = null;
        try {
          chrome.runtime.sendMessage(
            {
              type: "CONTENT_PROGRESS_UPDATE",
              pageTitle: document.title || location.hostname,
              pageUrl: location.href,
              progress: currentProgress()
            },
            () => void chrome.runtime.lastError
          );
        } catch {
          // Extension context may be invalidated during reload.
        }
      }, 1500);
    },
    { passive: true }
  );

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (!message || !message.type) return;

    if (message.type === "PING") {
      sendResponse({ ok: true });
      return;
    }

    if (message.type === "GET_STATUS") {
      sendResponse({
        ok: true,
        pageTitle: document.title || location.hostname,
        pageUrl: location.href,
        progress: currentProgress()
      });
      return;
    }

    if (message.type === "TURN_PAGE") {
      const result = performTurn(message.direction, message.mode, message.scrollRatio);
      sendResponse(result);
      return;
    }

    if (message.type === "CAPTURE_PAGE") {
      sendResponse(captureRenderedPage());
      return;
    }
  });
})();
