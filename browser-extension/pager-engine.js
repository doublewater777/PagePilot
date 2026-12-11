/*
 * PagePilot Remote — Pure Pager & Protocol Helpers
 * Shared across background.js (importScripts), content.js (globalThis), and Node tests.
 */
(function (root) {
  "use strict";

  const DEFAULT_PORT = 8765;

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

  function sanitizeCapturedHTML(rawHTML, maxChars) {
    const limit = maxChars || 1_400_000;
    let html = String(rawHTML || "");
    if (html.length <= limit) return html;
    // Strip heavy inline scripts/styles/svgs before truncating to keep article DOM intact.
    html = html
      .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "")
      .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, "")
      .replace(/<svg\b[^>]*>[\s\S]*?<\/svg>/gi, "");
    return html.length <= limit ? html : html.slice(0, limit);
  }

  const api = {
    DEFAULT_PORT,
    normalizeWebSocketURL,
    resolveFlipStrategy,
    clampProgress,
    computeScrollProgress,
    computeScrollTarget,
    detectClientName,
    sanitizeCapturedHTML
  };

  root.PagePilotPagerEngine = api;
  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : self);
