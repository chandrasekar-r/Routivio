import assert from "node:assert/strict";
import { AlertSubscriptions, departureAlerts, parseEnrollment, sendAlert } from "../src/alerts.js";

const id = "a".repeat(48);
const token = "b".repeat(64);
const now = Date.now();
const at = seconds => new Date(now + seconds * 1000).toISOString();
const subscription = { id, token, stop: "900100003", lines: ["m4"], code: "local-test-code" };
assert.deepEqual(parseEnrollment(subscription).lines, ["M4"]);
assert.equal(parseEnrollment({ ...subscription, stop: "https://example.com" }), null);
assert.equal(parseEnrollment({ ...subscription, lines: [] }), null);

const delayed = { tripId: "delayed-trip", line: { name: "M4" }, delay: 360, plannedWhen: at(360), when: at(720) };
const cancelled = { tripId: "cancelled-trip", line: { name: "M4" }, cancelled: true, plannedWhen: at(900) };
const ignored = [
  { ...delayed, delay: 299 },
  { ...delayed, line: { name: "M5" } },
  { ...delayed, when: at(0) },
  { ...cancelled, plannedWhen: at(1801) },
  { ...cancelled, plannedWhen: at(-5) },
];
assert.deepEqual(departureAlerts(ignored, parseEnrollment(subscription), {}, now), []);
const matches = departureAlerts([delayed, delayed, cancelled], parseEnrollment(subscription), {}, now);
assert.deepEqual(matches.map(event => event.title), ["M4 delayed", "M4 cancelled"]);
assert.equal(departureAlerts([delayed], parseEnrollment(subscription), { [matches[0].key]: now + 60 }, now).length, 0);
assert.equal(departureAlerts([{ ...delayed, cancelled: true }], parseEnrollment(subscription),
  { [matches[0].key]: now + 60 }, now).length, 1);

const signer = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const pkcs8 = await crypto.subtle.exportKey("pkcs8", signer.privateKey);
const env = { ALERT_ENROLLMENT_CODE: subscription.code, APNS_PRIVATE_KEY: Buffer.from(pkcs8).toString("base64"),
  APNS_KEY_ID: "test-key", APNS_TEAM_ID: "test-team", APNS_TOPIC: "test.bundle", APNS_ENVIRONMENT: "sandbox" };
await sendAlert(async (url, options) => {
  assert.equal(new URL(url).hostname, "api.push.apple.com");
  assert.equal(options.headers["apns-push-type"], "alert");
  assert.equal(options.headers["apns-topic"], env.APNS_TOPIC);
  assert.equal(JSON.parse(options.body).aps.alert.title, "M4 delayed");
  return new Response(null);
}, { ...env, APNS_ENVIRONMENT: "production" }, "mock", token, matches[0]);

const devices = new Map();
const storage = {
  async get(id) { return devices.get(id); },
  async list() { return new Map(devices); },
  async put(id, value) { devices.set(id, value); },
  async delete(id) { devices.delete(id); },
  async getAlarm() { return this.next ?? null; },
  async setAlarm(time) { this.next = time; },
  async transaction(fn) { return fn(this); },
};
const service = new AlertSubscriptions({ storage }, env);
const send = (method, data) => service.fetch(new Request("https://alerts.example/v1/subscription", {
  method, body: JSON.stringify(data)
}));
assert.equal((await send("PUT", { ...subscription, code: "wrong" })).status, 403);
assert.equal((await send("PUT", subscription)).status, 204);
assert(storage.next > now);
assert.equal((await send("PUT", { ...subscription, code: undefined })).status, 204);
const original = globalThis.fetch;
let sent = 0;
let unsubscribe = false;
try {
  globalThis.fetch = async (url, options) => {
    if (new URL(url).hostname === "v6.vbb.transport.rest") {
      assert(new URL(url).pathname.endsWith(subscription.stop + "/departures"));
      return Response.json({ departures: [delayed, cancelled] });
    }
    assert.equal(new URL(url).hostname, "api.sandbox.push.apple.com");
    const [header, payload, signature] = options.headers.authorization.slice(7).split(".");
    const verified = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, signer.publicKey,
      Buffer.from(signature, "base64url"), Buffer.from(header + "." + payload));
    assert(verified);
    assert.equal(JSON.parse(Buffer.from(payload, "base64url")).iss, env.APNS_TEAM_ID);
    sent++;
    return new Response(null, { status: unsubscribe ? 410 : 200 });
  };
  await service.alarm();
  assert.equal(sent, 2);
  await service.alarm();
  assert.equal(sent, 2);
  unsubscribe = true;
  devices.get("device:" + id).sent = {};
  await service.alarm();
  assert.equal(sent, 3);
  assert.equal(devices.size, 0);
  assert.equal((await send("DELETE", { id })).status, 204);
} finally { globalThis.fetch = original; }

console.log("PASS — saved-line enrollment, delays, cancellations, deduplication, APNs signing and token expiry");
