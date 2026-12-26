const maxBytes = 32 * 1024;
const headers = { "Cache-Control": "no-store" };

function error(status, code) {
  return Response.json({ ok: false, error: { code } }, { status, headers });
}

function diagnostic(value) {
  return typeof value === "string" ? value.replace(/[\r\n]/g, " ").slice(0, 160) : "";
}

export async function deliver(request, env) {
  const url = new URL(request.url);
  if (url.pathname !== "/pagepilotFeedback" || url.search) return error(404, "NOT_FOUND");
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return error(405, "METHOD_NOT_ALLOWED");
  if (request.headers.get("Content-Type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    return error(415, "JSON_REQUIRED");
  }
  if (!request.body) return error(400, "EMPTY_BODY");
  if (Number(request.headers.get("Content-Length")) > maxBytes) return error(413, "MESSAGE_TOO_LONG");
  const bytes = new Uint8Array(maxBytes);
  let offset = 0;
  for await (const chunk of request.body) {
    if (offset + chunk.length > maxBytes) return error(413, "MESSAGE_TOO_LONG");
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  let data;
  try {
    data = JSON.parse(new TextDecoder().decode(bytes.subarray(0, offset)));
  } catch {
    return error(400, "INVALID_JSON");
  }
  if (!env.APP_SIGNATURE || data?.appSignature !== env.APP_SIGNATURE ||
      typeof data.appInstanceId !== "string" || !data.appInstanceId.trim()) {
    return error(403, "APP_AUTH_INVALID");
  }
  if (typeof data.message !== "string" || !data.message.trim()) return error(200, "MESSAGE_REQUIRED");
  if (Array.from(data.message).length > 2000) return error(200, "MESSAGE_TOO_LONG");

  const feedbackId = crypto.randomUUID();
  try {
    const key = request.headers.get("CF-Connecting-IP") || data.appInstanceId;
    if (!(await env.SEND_LIMIT.limit({ key })).success) return error(200, "RATE_LIMITED");
    await env.EMAIL.send({
      from: env.MAIL_FROM,
      to: env.MAIL_TO,
      subject: "[PagePilot] Feedback " + feedbackId.slice(0, 8),
      text: [
        data.message.trim(), "", "PagePilot " + diagnostic(data.appVersion),
        "OS: " + diagnostic(data.osVersion), "UTC: " + new Date().toISOString(), "ID: " + feedbackId
      ].join("\n")
    });
    return Response.json({ ok: true, feedbackId }, { headers });
  } catch {
    // No cross-region retry or message logging. The app keeps the draft on failure.
    return error(502, "DELIVERY_FAILED");
  }
}

export default { fetch: deliver };
