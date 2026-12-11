/*
 * PagePilot Remote — Pure Pager & Protocol Helpers
 * Shared across background.js (importScripts), content.js (globalThis), and Node tests.
 */
(function (root) {
  "use strict";

  const DEFAULT_PORT = 8765;
  const ZOOM_STEPS = [0.75, 0.85, 0.9, 1.0, 1.1, 1.25, 1.4, 1.5, 1.75, 2.0];
  const AUTO_SCROLL_PX_PER_SEC = { 0: 0, 1: 30, 2: 58, 3: 105 };

  const KEY_TURN_HOST_PATTERNS = [
    /(^|\.)weread\.qq\.com$/i,
    /(^|\.)read\.amazon\./i,
    /(^|\.)libbyapp\.com$/i,
    /(^|\.)pitch\.com$/i,
    /(^|\.)speakerdeck\.com$/i,
    /(^|\.)slides\.com$/i,
    /(^|\.)prezi\.com$/i,
    /(^|\.)gamma\.app$/i,
    /(^|\.)mangadex\.org$/i
  ];

  const KEY_TURN_URL_PATTERNS = [
    /^https?:\/\/docs\.google\.com\/presentation\//i,
    /^https?:\/\/play\.google\.com\/books\/reader/i,
    /^https?:\/\/[^/]*officeapps\.live\.com\/p\/powerpointframe/i,
    /^https?:\/\/manga\.bilibili\.com\/mc/i
  ];

  function normalizeWebSocketURL(rawInput) {
    const trimmed = String(rawInput || "").trim();
    if (!trimmed) return null;

    let normalized = trimmed;
    if (/^https?:\/\//i.test(normalized)) {
      normalized = normalized.replace(/^https?:\/\//i, "ws://");
    } else if (!/^wss?:\/\//i.test(normalized)) {
      normalized = "ws://" + normalized;
    }

    let parsed;
    try {
      parsed = new URL(normalized);
    } catch {
      return null;
    }

    if (!parsed.hostname) return null;
    if (!parsed.port) {
      parsed.port = String(DEFAULT_PORT);
    }
    return `${parsed.protocol}//${parsed.hostname}:${parsed.port}`;
  }

  function resolveFlipStrategy(urlString, userMode, options) {
    const mode = String(userMode || "auto").toLowerCase();
    if (mode === "scroll") return "scroll";
    if (mode === "keys") return "keys";

    if (options && options.hasRevealPresentation) {
      return "keys";
    }

    const raw = String(urlString || "");
    for (const pattern of KEY_TURN_URL_PATTERNS) {
      if (pattern.test(raw)) return "keys";
    }

    try {
      const hostname = new URL(raw).hostname;
      for (const pattern of KEY_TURN_HOST_PATTERNS) {
        if (pattern.test(hostname)) return "keys";
      }
    } catch {
      // Fall through to scroll.
    }

    return "scroll";
  }

  function clampProgress(value) {
    if (!Number.isFinite(value)) return 0;
    return Math.min(1, Math.max(0, value));
  }

  function computeScrollProgress(scrollTop, viewportHeight, scrollHeight) {
    const maxScroll = Math.max(0, (scrollHeight || 0) - (viewportHeight || 0));
    if (maxScroll <= 1) return 0;
    return clampProgress((scrollTop || 0) / maxScroll);
  }

  function computeScrollTarget({ currentTop, viewportHeight, scrollHeight, direction, stepRatio }) {
    const safeViewport = Math.max(120, Number(viewportHeight) || 600);
    const safeScrollHeight = Math.max(safeViewport, Number(scrollHeight) || safeViewport);
    const maxScroll = Math.max(0, safeScrollHeight - safeViewport);
    const safeCurrent = Math.min(maxScroll, Math.max(0, Number(currentTop) || 0));
    const ratio = Math.min(1.0, Math.max(0.25, Number(stepRatio) || 0.85));
    const delta = Math.round(safeViewport * ratio);
    const isNext = direction !== "prev";
    const nextTop = Math.min(maxScroll, Math.max(0, safeCurrent + (isNext ? delta : -delta)));

    return {
      nextTop,
      maxScroll,
      moved: Math.abs(nextTop - safeCurrent) >= 2,
      progress: computeScrollProgress(nextTop, safeViewport, safeScrollHeight)
    };
  }

  function detectClientName(userAgent) {
    const ua = String(userAgent || "");
    let browser = "Browser";
    if (/Edg\//i.test(ua)) browser = "Edge";
    else if (/Brave/i.test(ua)) browser = "Brave";
    else if (/Arc\//i.test(ua)) browser = "Arc";
    else if (/OPR\//i.test(ua)) browser = "Opera";
    else if (/Chrome\//i.test(ua)) browser = "Chrome";
    else if (/Firefox\//i.test(ua)) browser = "Firefox";
    else if (/Safari\//i.test(ua)) browser = "Safari";

    let os = "";
    if (/Mac OS X|Macintosh/i.test(ua)) os = "macOS";
    else if (/Windows/i.test(ua)) os = "Windows";
    else if (/Linux/i.test(ua)) os = "Linux";

    return os ? `${browser} · ${os}` : browser;
  }

  function utf8ByteLength(str) {
    if (typeof TextEncoder !== "undefined") {
      return new TextEncoder().encode(str).length;
    }
    return unescape(encodeURIComponent(str)).length;
  }

  function truncateToUTF8Bytes(str, maxBytes) {
    if (utf8ByteLength(str) <= maxBytes) return str;
    let low = 0;
    let high = str.length;
    while (low < high) {
      const mid = Math.ceil((low + high) / 2);
      if (utf8ByteLength(str.slice(0, mid)) <= maxBytes) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return str.slice(0, low);
  }

  function sanitizeCapturedHTML(rawHTML, maxBytes) {
    const limit = maxBytes || 2_400_000;
    let html = String(rawHTML || "");
    if (utf8ByteLength(html) <= limit) return html;
    // Strip heavy inline scripts/styles/svgs first to preserve article prose.
    html = html
      .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "")
      .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, "")
      .replace(/<svg\b[^>]*>[\s\S]*?<\/svg>/gi, "");
    return truncateToUTF8Bytes(html, limit);
  }

  function computeNextZoom(currentZoom, action) {
    if (action === "zoom_reset") return 1.0;
    const cur = Number.isFinite(currentZoom) ? currentZoom : 1.0;
    if (action === "zoom_in") {
      for (const step of ZOOM_STEPS) {
        if (step > cur + 0.02) return step;
      }
      return ZOOM_STEPS[ZOOM_STEPS.length - 1];
    }
    if (action === "zoom_out") {
      for (let i = ZOOM_STEPS.length - 1; i >= 0; i--) {
        if (ZOOM_STEPS[i] < cur - 0.02) return ZOOM_STEPS[i];
      }
      return ZOOM_STEPS[0];
    }
    return cur;
  }

  function resolveAutoScrollSpeed(level) {
    const clamped = Math.min(3, Math.max(0, Math.round(Number(level) || 0)));
    return {
      level: clamped,
      pxPerSec: AUTO_SCROLL_PX_PER_SEC[clamped] || 0
    };
  }

  function computeAdjacentTabIndex(currentIndex, count, direction) {
    if (!Number.isInteger(count) || count <= 1) return 0;
    const safeCurrent = Math.min(count - 1, Math.max(0, Number(currentIndex) || 0));
    const offset = direction === "prev" ? -1 : 1;
    return (safeCurrent + offset + count) % count;
  }

  const api = {
    DEFAULT_PORT,
    ZOOM_STEPS,
    AUTO_SCROLL_PX_PER_SEC,
    normalizeWebSocketURL,
    resolveFlipStrategy,
    clampProgress,
    computeScrollProgress,
    computeScrollTarget,
    computeNextZoom,
    resolveAutoScrollSpeed,
    computeAdjacentTabIndex,
    detectClientName,
    sanitizeCapturedHTML
  };

  root.PagePilotPagerEngine = api;
  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : self);
