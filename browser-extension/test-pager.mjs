import assert from "node:assert/strict";
import engine from "./pager-engine.js";

// 1. WebSocket URL normalization
assert.equal(engine.normalizeWebSocketURL("192.168.1.23:8765"), "ws://192.168.1.23:8765");
assert.equal(engine.normalizeWebSocketURL("192.168.1.23"), "ws://192.168.1.23:8765");
assert.equal(engine.normalizeWebSocketURL("ws://10.0.0.8:9001"), "ws://10.0.0.8:9001");
assert.equal(engine.normalizeWebSocketURL("http://127.0.0.1:8765/"), "ws://127.0.0.1:8765");
assert.equal(engine.normalizeWebSocketURL("   "), null);

// 2. Site strategy auto-detection
assert.equal(engine.resolveFlipStrategy("https://weread.qq.com/web/reader/abc", "auto"), "keys");
assert.equal(engine.resolveFlipStrategy("https://read.amazon.com/?asin=B001", "auto"), "keys");
assert.equal(engine.resolveFlipStrategy("https://read.amazon.co.jp/?asin=B001", "auto"), "keys");
assert.equal(engine.resolveFlipStrategy("https://docs.google.com/presentation/d/123/edit", "auto"), "keys");
assert.equal(engine.resolveFlipStrategy("https://example.com/slides", "auto", { hasRevealPresentation: true }), "keys");
assert.equal(engine.resolveFlipStrategy("https://en.wikipedia.org/wiki/E-book", "auto"), "scroll");
assert.equal(engine.resolveFlipStrategy("https://notion.so/my-notes", "auto"), "scroll");
assert.equal(engine.resolveFlipStrategy("https://weread.qq.com/web/reader/abc", "scroll"), "scroll");
assert.equal(engine.resolveFlipStrategy("https://en.wikipedia.org/wiki/E-book", "keys"), "keys");

// 3. Scroll calculation & clamping
const nextStep = engine.computeScrollTarget({
  currentTop: 0,
  viewportHeight: 800,
  scrollHeight: 2400,
  direction: "next",
  stepRatio: 0.85
});
assert.equal(nextStep.nextTop, 680);
assert.equal(nextStep.moved, true);
assert.equal(Number(nextStep.progress.toFixed(4)), 0.425);

const bottomClamp = engine.computeScrollTarget({
  currentTop: 1500,
  viewportHeight: 800,
  scrollHeight: 2400,
  direction: "next",
  stepRatio: 0.85
});
assert.equal(bottomClamp.nextTop, 1600);
assert.equal(bottomClamp.progress, 1.0);

const topClamp = engine.computeScrollTarget({
  currentTop: 200,
  viewportHeight: 800,
  scrollHeight: 2400,
  direction: "prev",
  stepRatio: 0.85
});
assert.equal(topClamp.nextTop, 0);
assert.equal(topClamp.progress, 0.0);

// 4. Client detection
assert.equal(
  engine.detectClientName("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"),
  "Chrome · macOS"
);
assert.equal(
  engine.detectClientName("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0"),
  "Edge · Windows"
);

// 5. Large HTML sanitization cap
const bigHTML = "<html><script>" + "x".repeat(200) + "</script><body><p>Hello</p></body></html>";
const cleaned = engine.sanitizeCapturedHTML(bigHTML, 80);
assert.equal(cleaned.includes("<script>"), false);
assert.equal(cleaned.includes("<p>Hello</p>"), true);

console.log("browser-extension pager-engine tests passed!");
