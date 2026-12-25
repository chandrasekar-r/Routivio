const POLL = 5 * 60_000;
const LIFETIME = 90 * 86400_000;
const MAX_DEVICES = 20;
const MAX_STOPS = 8;
const VBB = "https://v6.vbb.transport.rest";

export function parseEnrollment(data) {
  if (!data || typeof data !== "object" || !/^[0-9a-f]{48}$/i.test(data.id ?? "") ||
      !/^[0-9a-f]{64,256}$/i.test(data.token ?? "") || String(data.token).length % 2 !== 0 ||
      !/^900[0-9]{6}$/.test(data.stop ?? "") ||
      !Array.isArray(data.lines) || data.lines.length < 1 || data.lines.length > 10 ||
      !data.lines.every(name => typeof name === "string" && /^[\p{L}\p{N} .-]{1,24}$/u.test(name.trim()))) return null;
  return { id: data.id.toLowerCase(), token: data.token.toLowerCase(), stop: data.stop,
    lines: [...new Set(data.lines.map(name => name.trim().toUpperCase()))] };
}

export function departureAlerts(rows, subscription, sent, now) {
  const alerts = [];
  for (const row of rows) {
    const line = row.line?.name?.trim().toUpperCase();
    if (!subscription.lines.includes(line) || typeof row.tripId !== "string" || !row.tripId) continue;
    const planned = Date.parse(row.plannedWhen ?? "");
    const live = Date.parse(row.when ?? "");
    const cancelled = row.cancelled === true;
    const relevant = cancelled ? planned : (Number.isFinite(live) ? live : planned);
    if (!Number.isFinite(relevant) || relevant <= now || relevant > now + 30 * 60_000) continue;
    const delay = typeof row.delay === "number" && Number.isFinite(row.delay) ? row.delay :
      Number.isFinite(planned) && Number.isFinite(live) ? (live - planned) / 1000 : 0;
    if (!cancelled && delay < 300) continue;
    const key = JSON.stringify([row.tripId, row.plannedWhen ?? "", cancelled ? "cancelled" : "delayed"]);
    if (Object.hasOwn(sent, key) || alerts.some(event => event.key === key)) continue;
    const direction = typeof row.direction === "string" ? row.direction.slice(0, 100) : "";
    const stop = typeof row.stop?.name === "string" ? row.stop.name.slice(0, 100) : "Saved stop";
    const title = cancelled ? line + " cancelled" : line + " delayed";
    const message = (direction ? "Toward " + direction + " · " : "") + stop +
      (cancelled ? "" : " · " + Math.floor(delay / 60) + " min late");
    alerts.push({ key, title, message, expiration: Math.floor(relevant / 1000) });
  }
  return alerts;
}

function base64url(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

async function providerToken(env, now) {
  const encode = value => base64url(new TextEncoder().encode(JSON.stringify(value)));
  const header = encode({ alg: "ES256", kid: env.APNS_KEY_ID });
  const payload = encode({ iss: env.APNS_TEAM_ID, iat: Math.floor(now / 1000) });
  const unsigned = header + "." + payload;
  const pem = env.APNS_PRIVATE_KEY.replace(/-----[^-]+-----|\s/g, "");
  const pkcs8 = Uint8Array.from(atob(pem), character => character.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", pkcs8, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(unsigned));
  return unsigned + "." + base64url(new Uint8Array(signature));
}

export async function sendAlert(fetcher, env, auth, token, event) {
  const host = env.APNS_ENVIRONMENT === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";
  return fetcher("https://" + host + "/3/device/" + token, {
    method: "POST",
    signal: AbortSignal.timeout(7000),
    headers: {
      authorization: "bearer " + auth,
      "apns-topic": env.APNS_TOPIC,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-expiration": String(event.expiration),
      "content-type": "application/json",
    },
    body: JSON.stringify({ aps: { alert: { title: event.title, body: event.message }, sound: "default" } }),
  });
}

function json(data, status) {
  return Response.json(data, { status, headers: { "cache-control": "no-store" } });
}

async function boundedJSON(request) {
  const reader = request.body?.getReader();
  if (!reader) throw new Error("Missing body");
  const decoder = new TextDecoder();
  let text = "", size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return JSON.parse(text + decoder.decode());
      size += value.byteLength;
      if (size > 4096) throw new Error("Body too large");
      text += decoder.decode(value, { stream: true });
    }
  } finally { await reader.cancel(); }
}

function configured(env) {
  return Boolean(env.ALERT_ENROLLMENT_CODE && env.APNS_KEY_ID && env.APNS_TEAM_ID &&
    env.APNS_TOPIC && env.APNS_PRIVATE_KEY && ["sandbox", "production"].includes(env.APNS_ENVIRONMENT));
}

export class AlertSubscriptions {
  constructor(state, env) {
    this.storage = state.storage;
    this.env = env;
    this.jwt = null;
  }

  async fetch(request) {
    if (!configured(this.env)) return json({ error: "Alert delivery is not configured" }, 503);
    let data;
    try { data = await boundedJSON(request); }
    catch { return json({ error: "Invalid request" }, 400); }
    if (request.method === "DELETE") {
      if (!/^[0-9a-f]{48}$/i.test(data?.id ?? "")) return json({ error: "Invalid request" }, 400);
      await this.storage.delete("device:" + data.id.toLowerCase());
      return new Response(null, { status: 204 });
    }
    const enrollment = parseEnrollment(data);
    if (!enrollment) return json({ error: "Invalid watch list" }, 400);
    const key = "device:" + enrollment.id;
    const status = await this.storage.transaction(async storage => {
      const previous = await storage.get(key);
      if (!previous && data.code !== this.env.ALERT_ENROLLMENT_CODE) return 403;
      const all = await storage.list({ prefix: "device:" });
      const others = [...all].filter(([id]) => id !== key).map(([, value]) => value);
      if (others.length >= MAX_DEVICES || new Set([enrollment.stop, ...others.map(row => row.stop)]).size > MAX_STOPS) {
        return 429;
      }
      await storage.put(key, { ...enrollment, sent: previous?.stop === enrollment.stop ? previous.sent : {},
        updatedAt: Date.now(), revision: crypto.randomUUID() });
      return 204;
    });
    if (status !== 204) return json({ error: status === 403 ? "Setup code rejected" : "Beta capacity reached" }, status);
    if (await this.storage.getAlarm() === null) await this.storage.setAlarm(Date.now() + POLL);
    return new Response(null, { status: 204 });
  }

  async alarm() {
    const devices = await this.storage.list({ prefix: "device:" });
    if (!devices.size) return;
    await this.storage.setAlarm(Date.now() + POLL);
    if (!configured(this.env)) return;
    const now = Date.now();
    const boards = new Map();
    let remainingDeliveries = 36;
    // Rotate the starting point so a busy board does not always have priority.
    const ordered = [...devices];
    const start = Math.floor(now / POLL) % ordered.length;
    for (const [key, subscription] of [...ordered.slice(start), ...ordered.slice(0, start)]) {
      if (now - subscription.updatedAt >= LIFETIME) {
        await this.storage.transaction(async storage => {
          const current = await storage.get(key);
          if (current?.revision === subscription.revision) await storage.delete(key);
        });
        continue;
      }
      try {
        if (!boards.has(subscription.stop)) {
          const url = VBB + "/stops/" + subscription.stop + "/departures?duration=30&results=60&remarks=false";
          let rows = [];
          try {
            const response = await fetch(url, { signal: AbortSignal.timeout(7000) });
            if (response.ok) rows = (await response.json()).departures ?? [];
          } catch { /* Retry the stop on the next poll. */ }
          boards.set(subscription.stop, rows);
        }
        const sent = Object.fromEntries(Object.entries(subscription.sent ?? {}).filter(([, until]) => until > now));
        const events = departureAlerts(boards.get(subscription.stop), subscription, sent, now);
        let invalid = false;
        for (const event of events.slice(0, Math.min(3, remainingDeliveries))) {
          const latest = await this.storage.get(key);
          if (!latest || latest.revision !== subscription.revision) break;
          if (!this.jwt || now - this.jwt.at > 45 * 60_000) {
            this.jwt = { at: now, value: await providerToken(this.env, now) };
          }
          remainingDeliveries--;
          const delivered = await sendAlert(fetch, this.env, this.jwt.value, subscription.token, event);
          if (delivered.status === 410) { invalid = true; break; }
          if (delivered.ok) sent[event.key] = now + 2 * 3600_000;
        }
        await this.storage.transaction(async storage => {
          const latest = await storage.get(key);
          if (!latest || latest.revision !== subscription.revision) return;
          if (invalid) await storage.delete(key);
          else await storage.put(key, { ...latest, sent });
        });
      } catch {
        // Keep the remaining devices isolated from provider failures.
      }
    }
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname !== "/v1/subscription") return json({ error: "Not found" }, 404);
    if (!["PUT", "DELETE"].includes(request.method)) return json({ error: "Method not allowed" }, 405);
    return env.ALERT_SUBSCRIPTIONS.getByName("beta").fetch(request);
  },
};
