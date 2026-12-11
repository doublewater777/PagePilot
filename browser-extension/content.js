/*
 * PagePilot Remote — Page Content Script
 * Supports:
 * - Precision continuous pixel scrolling (touchpad drag from iPhone)
 * - Smart page turns (keyboard arrows for WeRead/Kindle/Slides, smooth scroll for articles/docs)
 * - Smooth rAF auto-scroll (3 speeds, auto-pauses at bottom or manual wheel/touch)
 * - Scroll to top/bottom & live progress reporting
 * - Full rendered DOM capture for one-click EPUB import
 */
(function () {
  "use strict";

  if (window.__pagePilotRemoteContentLoaded) return;
  window.__pagePilotRemoteContentLoaded = true;

  const Engine = globalThis.PagePilotPagerEngine;
  const isZH = /^zh/i.test(navigator.language || "");
  let hudTimer = null;
  let hudCompactTimer = null;
  let scrollReportTimer = null;

  function formatAutoHUD(level) {
    return isZH ? `自动慢滚 ${level}×` : `Auto ${level}×`;
  }

  // Auto-scroll state
  let autoScrollLevel = 0;
  let autoScrollRafId = null;
  let autoScrollLastTs = 0;
  let autoScrollResidualPx = 0;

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

  function notifyProgress(immediate) {
    const send = () => {
      try {
        chrome.runtime.sendMessage(
          {
            type: "CONTENT_PROGRESS_UPDATE",
            pageTitle: document.title || location.hostname,
            pageUrl: location.href,
            progress: currentProgress(),
            autoScrollSpeed: autoScrollLevel
          },
          () => void chrome.runtime.lastError
        );
      } catch {
        // Extension context may be invalidated during reload.
      }
    };
    if (immediate) {
      if (scrollReportTimer) {
        clearTimeout(scrollReportTimer);
        scrollReportTimer = null;
      }
      send();
      return;
    }
    if (scrollReportTimer) return;
    scrollReportTimer = setTimeout(() => {
      scrollReportTimer = null;
      send();
    }, 260);
  }

  function ensureHUDElement() {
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
    return el;
  }

  function showHUD(text, persistent) {
    const el = ensureHUDElement();
    el.textContent = text;
    el.style.padding = "7px 14px";
    el.style.fontSize = "12.5px";
    requestAnimationFrame(() => {
      el.style.opacity = "1";
      el.style.transform = "translateY(0)";
    });
    if (hudTimer) {
      clearTimeout(hudTimer);
      hudTimer = null;
    }
    if (hudCompactTimer) {
      clearTimeout(hudCompactTimer);
      hudCompactTimer = null;
    }
    if (persistent) {
      hudCompactTimer = setTimeout(() => {
        if (autoScrollLevel > 0) {
          el.textContent = `${autoScrollLevel}×`;
          el.style.padding = "4px 9px";
          el.style.fontSize = "11px";
          el.style.opacity = "0.62";
        }
      }, 2000);
    } else {
      hudTimer = setTimeout(() => {
        if (autoScrollLevel > 0) {
          el.textContent = `${autoScrollLevel}×`;
          el.style.padding = "4px 9px";
          el.style.fontSize = "11px";
          el.style.opacity = "0.62";
          return;
        }
        el.style.opacity = "0";
        el.style.transform = "translateY(6px)";
      }, 750);
    }
  }

  function hideHUD() {
    const el = document.getElementById("__pagepilot_remote_hud");
    if (!el) return;
    el.style.opacity = "0";
    el.style.transform = "translateY(6px)";
  }

  function stopAutoScroll(notify) {
    const wasRunning = autoScrollLevel > 0;
    autoScrollLevel = 0;
    autoScrollResidualPx = 0;
    autoScrollLastTs = 0;
    if (autoScrollRafId !== null) {
      cancelAnimationFrame(autoScrollRafId);
      autoScrollRafId = null;
    }
    if (wasRunning) {
      hideHUD();
      if (notify) notifyProgress(true);
    }
  }

  function startAutoScroll(level) {
    const spec = Engine.resolveAutoScrollSpeed(level);
    if (spec.level === 0 || spec.pxPerSec <= 0) {
      stopAutoScroll(true);
      return { ok: true, autoScrollSpeed: 0, progress: currentProgress() };
    }

    autoScrollLevel = spec.level;
    autoScrollResidualPx = 0;
    autoScrollLastTs = performance.now();
    showHUD(formatAutoHUD(spec.level), true);

    if (autoScrollRafId === null) {
      const tick = (now) => {
        if (autoScrollLevel === 0) {
          autoScrollRafId = null;
          return;
        }
        const dt = Math.min(0.1, Math.max(0, (now - autoScrollLastTs) / 1000));
        autoScrollLastTs = now;
        const speed = Engine.resolveAutoScrollSpeed(autoScrollLevel).pxPerSec;
        autoScrollResidualPx += speed * dt;
        const step = Math.trunc(autoScrollResidualPx);
        if (step >= 1) {
          autoScrollResidualPx -= step;
          const container = findScrollableContainer();
          const m = getScrollMetrics(container);
          const maxScroll = Math.max(0, m.scrollHeight - m.viewportHeight);
          if (m.scrollTop >= maxScroll - 1) {
            stopAutoScroll(true);
            return;
          }
          if (m.isDocument) {
            window.scrollBy({ top: step, behavior: "instant" });
          } else {
            container.scrollTop += step;
          }
          notifyProgress(false);
        }
        autoScrollRafId = requestAnimationFrame(tick);
      };
      autoScrollRafId = requestAnimationFrame(tick);
    }

    return {
      ok: true,
      pageTitle: document.title || location.hostname,
      pageUrl: location.href,
      progress: currentProgress(),
      autoScrollSpeed: autoScrollLevel
    };
  }

  function performScrollDelta(deltaY, smooth) {
    if (autoScrollLevel > 0) {
      stopAutoScroll(false);
    }
    const container = findScrollableContainer();
    const m = getScrollMetrics(container);
    const maxScroll = Math.max(0, m.scrollHeight - m.viewportHeight);
    const targetTop = Math.min(maxScroll, Math.max(0, m.scrollTop + deltaY));
    const behavior = smooth ? "smooth" : "instant";

    if (m.isDocument) {
      window.scrollTo({ top: targetTop, behavior });
    } else {
      container.scrollTo({ top: targetTop, behavior });
    }

    const progress = Engine.computeScrollProgress(targetTop, m.viewportHeight, m.scrollHeight);
    notifyProgress(false);
    return {
      ok: true,
      pageTitle: document.title || location.hostname,
      pageUrl: location.href,
      progress,
      autoScrollSpeed: 0
    };
  }

  function performScrollEdge(edge) {
    stopAutoScroll(false);
    const container = findScrollableContainer();
    const m = getScrollMetrics(container);
    const targetTop = edge === "bottom" ? Math.max(0, m.scrollHeight - m.viewportHeight) : 0;
    if (m.isDocument) {
      window.scrollTo({ top: targetTop, behavior: "smooth" });
    } else {
      container.scrollTo({ top: targetTop, behavior: "smooth" });
    }
    showHUD(edge === "bottom" ? "PagePilot ↓" : "PagePilot ↑", false);
    const progress = Engine.computeScrollProgress(targetTop, m.viewportHeight, m.scrollHeight);
    return {
      ok: true,
      pageTitle: document.title || location.hostname,
      pageUrl: location.href,
      progress,
      autoScrollSpeed: 0
    };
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
    // Dispatch once on target; bubbles: true propagates cleanly to document and window without double-firing.
    target.dispatchEvent(downEvent);
    target.dispatchEvent(upEvent);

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

  function performTurn(direction, mode, scrollRatio) {
    if (autoScrollLevel > 0) {
      stopAutoScroll(false);
    }
    const hasRevealPresentation = Boolean(window.Reveal && typeof window.Reveal.next === "function");
    const strategy = Engine.resolveFlipStrategy(location.href, mode, { hasRevealPresentation });

    let progress = currentProgress();
    let didTurnPage = true;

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
      didTurnPage = calc.moved;
      if (calc.moved) {
        if (metrics.isDocument) {
          window.scrollTo({ top: calc.nextTop, behavior: "smooth" });
        } else {
          container.scrollTo({ top: calc.nextTop, behavior: "smooth" });
        }
      }
      progress = calc.progress;
    }

    const label = direction === "prev" ? "‹ PagePilot" : "PagePilot ›";
    showHUD(label + (strategy === "keys" ? " · Key" : ""), false);
    return {
      ok: true,
      didTurnPage,
      pageTitle: document.title || location.hostname,
      pageUrl: location.href,
      progress,
      strategy,
      autoScrollSpeed: 0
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

  // Stop auto-scroll gracefully if the user manually interacts with mouse/trackpad.
  window.addEventListener("wheel", () => stopAutoScroll(true), { passive: true });
  window.addEventListener("touchstart", () => stopAutoScroll(true), { passive: true });

  window.addEventListener(
    "scroll",
    () => {
      if (autoScrollLevel === 0) {
        notifyProgress(false);
      }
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
        progress: currentProgress(),
        autoScrollSpeed: autoScrollLevel
      });
      return;
    }

    if (message.type === "TURN_PAGE") {
      sendResponse(performTurn(message.direction, message.mode, message.scrollRatio));
      return;
    }

    if (message.type === "SCROLL_DELTA") {
      sendResponse(performScrollDelta(Number(message.deltaY) || 0, Boolean(message.smooth)));
      return;
    }

    if (message.type === "SCROLL_EDGE") {
      sendResponse(performScrollEdge(message.edge === "bottom" ? "bottom" : "top"));
      return;
    }

    if (message.type === "SET_AUTO_SCROLL") {
      sendResponse(startAutoScroll(message.speed));
      return;
    }

    if (message.type === "CAPTURE_PAGE") {
      sendResponse(captureRenderedPage());
      return;
    }
  });
})();
