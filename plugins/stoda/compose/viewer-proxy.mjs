// The local stand-in for Aegis's viewer contract (docker/build/server-entrypoint.mjs), run in the `net` container.
// It listens on 3999, finds the port the app's dev server listens on in this network namespace, and forwards every
// request there after stripping inbound X-Stoda-Viewer-* / X-Stoda-Caller-Id headers and setting the local viewer's:
//   X-Stoda-Viewer-Email, X-Stoda-Viewer-Source: local
//   Cf-Access-Authenticated-User-Email (the copy Aegis's Cloudflare lane gives an app moved from its own Access stack)
// A request carrying `x-stoda-local-anonymous: 1` is forwarded with no viewer, as Aegis's health check arrives.
// GET /__stoda/local answers with what the proxy sees, without touching the app. No dependencies: node:http only.
import fs from "node:fs";
import http from "node:http";
import net from "node:net";

const LISTEN = 3999;
const EMAIL = process.env.STODA_VIEWER_EMAIL ?? "";
const CF_COPY = process.env.STODA_VIEWER_CF_COPY !== "0";
// Never the app: this proxy, Postgres, Node's inspector.
const NOT_APP = new Set([LISTEN, 5432, 9229, 9230, 9231]);
const PREFERRED = [3000, 5173, 4173, 8080, 4321, 8000, 5000];

function listening() {
  const found = new Map();
  for (const [file, v6] of [["/proc/net/tcp", false], ["/proc/net/tcp6", true]]) {
    let text;
    try { text = fs.readFileSync(file, "utf8"); } catch { continue; }
    for (const line of text.split("\n").slice(1)) {
      const f = line.trim().split(/\s+/);
      if (f.length < 4 || f[3] !== "0A") continue;
      const [addr, portHex] = f[1].split(":");
      const port = parseInt(portHex, 16);
      if (NOT_APP.has(port) || port < 1024) continue;
      // Docker's embedded DNS listens on 127.0.0.11 at a random port in every container's namespace.
      if (!v6 && addr === "0B00007F") continue;
      // ::1 only is the one case 127.0.0.1 cannot reach.
      const host = v6 && /^0{24}0{0,6}01000000$/.test(addr) ? "::1" : "127.0.0.1";
      if (!found.has(port) || host === "127.0.0.1") found.set(port, host);
    }
  }
  return found;
}

let cached = { at: 0, target: null };
function upstream() {
  const now = Date.now();
  if (cached.target && now - cached.at < 2000) return cached.target;
  const found = listening();
  let port = PREFERRED.find((p) => found.has(p));
  if (port === undefined) port = [...found.keys()].sort((a, b) => a - b)[0];
  cached = { at: now, target: port === undefined ? null : { port, host: found.get(port) } };
  return cached.target;
}

function rewrite(headers) {
  const out = {};
  let anonymous = false;
  for (const [k, v] of Object.entries(headers)) {
    const lower = k.toLowerCase();
    // Consumed whatever its value; only the documented "1" asks for no viewer.
    if (lower === "x-stoda-local-anonymous") { anonymous = String(v).trim() === "1"; continue; }
    if (lower.startsWith("x-stoda-viewer-") || lower === "x-stoda-caller-id") continue;
    if (lower === "cf-access-authenticated-user-email" || lower === "cf-access-jwt-assertion") continue;
    out[k] = v;
  }
  if (EMAIL && !anonymous) {
    out["X-Stoda-Viewer-Email"] = EMAIL;
    out["X-Stoda-Viewer-Source"] = "local";
    if (CF_COPY) out["Cf-Access-Authenticated-User-Email"] = EMAIL;
  }
  return out;
}

const server = http.createServer((req, res) => {
  if (req.url === "/__stoda/local") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ upstream: upstream(), listening: [...listening().keys()], viewer: EMAIL || null }));
    return;
  }
  const target = upstream();
  if (!target) {
    res.writeHead(503, { "content-type": "text/plain", "x-stoda-local": "starting" });
    res.end("Your app is still starting.\n");
    return;
  }
  const out = http.request({ host: target.host, port: target.port, method: req.method, path: req.url, headers: rewrite(req.headers) }, (up) => {
    res.writeHead(up.statusCode ?? 502, up.headers);
    up.pipe(res);
  });
  out.on("error", () => {
    cached.target = null;
    if (!res.headersSent) res.writeHead(502, { "content-type": "text/plain", "x-stoda-local": "unreachable" });
    res.end("Your app did not answer.\n");
  });
  req.pipe(out);
});

// WebSocket upgrades (hot reload): replay the handshake to the app and join the two sockets.
server.on("upgrade", (req, socket, head) => {
  const target = upstream();
  if (!target) { socket.destroy(); return; }
  const up = net.connect(target.port, target.host, () => {
    const headers = rewrite(req.headers);
    let text = `${req.method} ${req.url} HTTP/1.1\r\n`;
    for (const [k, v] of Object.entries(headers)) for (const one of [].concat(v)) text += `${k}: ${one}\r\n`;
    up.write(text + "\r\n");
    if (head?.length) up.write(head);
    up.pipe(socket);
    socket.pipe(up);
  });
  up.on("error", () => socket.destroy());
  socket.on("error", () => up.destroy());
});

server.listen(LISTEN, "0.0.0.0");
