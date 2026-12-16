import assert from "node:assert/strict";
import test from "node:test";
import { deliver } from "../edge/worker.js";

const url = "https://example.test/pagepilotFeedback";
const data = { message: "Test 🧭 反馈", appInstanceId: "private-instance", appSignature: "test-signature" };
const post = (body = data) => new Request(url, {
  method: "POST", body: JSON.stringify(body), headers: { "Content-Type": "application/json; charset=utf-8" }
});
function config(send) {
  return {
    APP_SIGNATURE: data.appSignature,
    MAIL_FROM: "feedback@example.org",
    MAIL_TO: "owner@example.net",
    EMAIL: { send },
    SEND_LIMIT: { limit: async () => ({ success: true }) }
  };
}

test("feedback only goes to the configured mailbox with no device ID or signature", async () => {
  const sent = [];
  const env = config(async mail => sent.push(mail));
  const result = await deliver(post({ ...data, to: "other@example.net", subject: "spoof" }), env);
  assert.equal(result.headers.get("Cache-Control"), "no-store");
  const response = await result.json();
  assert.equal(response.ok, true);
  assert.deepEqual(Object.keys(response).sort(), ["feedbackId", "ok"]);
  assert.equal(JSON.stringify(response).includes("@"), false);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].to, env.MAIL_TO);
  assert.equal(sent[0].from, env.MAIL_FROM);
  assert.match(sent[0].subject, /^\[PagePilot\] Feedback /);
  assert.ok(sent[0].text.includes(data.message));
  assert.doesNotMatch(sent[0].text, /private-instance|test-signature/);
});

test("rejects unrelated, unsigned, empty, oversized and throttled requests without email", async () => {
  let calls = 0;
  const env = config(async () => { calls++; });
  for (const [req, code] of [
    [new Request(url + "/else"), "NOT_FOUND"], [new Request(url), "METHOD_NOT_ALLOWED"],
    [new Request(url, { method: "POST", body: "text" }), "JSON_REQUIRED"],
    [post({ ...data, appSignature: "bad" }), "APP_AUTH_INVALID"],
    [post({ ...data, message: "  " }), "MESSAGE_REQUIRED"],
    [post({ ...data, message: "😀".repeat(2001) }), "MESSAGE_TOO_LONG"],
    [post({ ...data, message: "x".repeat(33000) }), "MESSAGE_TOO_LONG"]
  ]) assert.equal((await (await deliver(req, env)).json()).error.code, code);
  env.SEND_LIMIT.limit = async () => ({ success: false });
  assert.equal((await (await deliver(post(), env)).json()).error.code, "RATE_LIMITED");
  assert.equal(calls, 0);
});

test("failed delivery is never acknowledged or retried", async () => {
  let calls = 0;
  const result = await deliver(post(), config(async () => { calls++; throw new Error("delivery to owner@example.net failed"); }));
  assert.equal(result.status, 502);
  assert.deepEqual(await result.json(), {ok:false, error:{code:"DELIVERY_FAILED"}});
  assert.equal(calls, 1);
});
