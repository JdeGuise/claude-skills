// Tiny zero-dependency HTTP server: serves the config page and a small JSON API.
// Binds to localhost by default; LAN bind (HOST=0.0.0.0) requires AUTH_PASS.
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { timingSafeEqual } from "node:crypto";
import { getConfig, saveConfig } from "./config.js";

const PUBLIC = new URL("../public/", import.meta.url);

// Optional HTTP basic auth. Enabled only when AUTH_PASS is set (e.g. when the
// server is bound to a LAN address). Left off for localhost / SSH-tunnel use.
const AUTH_USER = process.env.AUTH_USER || "admin";
const AUTH_PASS = process.env.AUTH_PASS || "";

function safeEqual(a, b) {
  const ab = Buffer.from(a);
  const bb = Buffer.from(b);
  return ab.length === bb.length && timingSafeEqual(ab, bb);
}

function authorized(req) {
  if (!AUTH_PASS) return true; // auth disabled
  const header = req.headers.authorization || "";
  if (!header.startsWith("Basic ")) return false;
  const [user, ...rest] = Buffer.from(header.slice(6), "base64").toString().split(":");
  return safeEqual(user, AUTH_USER) && safeEqual(rest.join(":"), AUTH_PASS);
}

function sendJSON(res, code, obj) {
  res.writeHead(code, { "Content-Type": "application/json" });
  res.end(JSON.stringify(obj));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = "";
    let size = 0;
    req.on("data", (c) => {
      size += c.length;
      if (size > 1_000_000) {
        reject(new Error("Request body too large"));
        req.destroy();
      }
      data += c;
    });
    req.on("end", () => {
      try {
        resolve(data ? JSON.parse(data) : {});
      } catch {
        reject(new Error("Invalid JSON body"));
      }
    });
    req.on("error", reject);
  });
}

async function serveFile(res, name) {
  try {
    const buf = await readFile(new URL(name, PUBLIC));
    const type = name.endsWith(".html") ? "text/html; charset=utf-8" : "application/octet-stream";
    res.writeHead(200, { "Content-Type": type });
    res.end(buf);
  } catch {
    res.writeHead(404);
    res.end("Not found");
  }
}

export function startServer(port = __APP_PORT__, host = "127.0.0.1") {
  const server = createServer(async (req, res) => {
    try {
      if (!authorized(req)) {
        res.writeHead(401, { "WWW-Authenticate": 'Basic realm="__APP_NAME__"' });
        return res.end("Authentication required");
      }

      const url = new URL(req.url, `http://${host}:${port}`);
      const { pathname } = url;

      if (req.method === "GET" && pathname === "/") return serveFile(res, "index.html");

      if (req.method === "GET" && pathname === "/api/config") {
        return sendJSON(res, 200, getConfig());
      }

      if (req.method === "POST" && pathname === "/api/config") {
        const saved = saveConfig(await readBody(req));
        // TODO: re-arm any background worker here if the new config affects it.
        return sendJSON(res, 200, saved);
      }

      // TODO: add domain-specific routes (e.g. POST /api/test).

      res.writeHead(404);
      res.end("Not found");
    } catch (e) {
      sendJSON(res, 400, { error: e.message });
    }
  });

  server.listen(port, host, () => {
    console.log(`Web UI:  http://${host}:${port}`);
    if (AUTH_PASS) console.log(`Auth:    basic auth enabled (user "${AUTH_USER}")`);
    else if (host !== "127.0.0.1" && host !== "localhost") {
      console.warn(
        `⚠️  Listening on ${host} with NO auth — your secrets are exposed on the network. Set AUTH_PASS.`
      );
    }
  });
  return server;
}
