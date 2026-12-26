// A stand-in for the real agent, for building and testing the SDK.
// Its data and error bodies come from api/openapi.yaml, so it cannot drift from the contract.

import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { parse } from "yaml";
import { toPrometheus } from "./prometheus.js";

const api = parse(readFileSync(new URL("../api/openapi.yaml", import.meta.url), "utf8"));
const jsonExample = (path) => api.paths[path].get.responses["200"].content["application/json"].example;
const errorExample = (name) => api.components.responses[name].content["application/json"].example;
const groups = api.components.schemas.Group.enum;

export const scenarios = {
  normal: "Every value is available",
  starting: "CPU usage and per-second values are null, as just after start",
  "missing-values": "Every value that can be null is null",
  "unreadable-lists": "disks, network and io are null",
  "unknown-fields": "Extra fields that a newer agent might add",
  "rate-limited": "429 with Retry-After: 1",
  "internal-error": "500",
  hang: "Accepts the request and never answers",
  disconnect: "Closes the connection without answering",
};

const failures = {
  "rate-limited": (res) => sendError(res, 429, "RateLimited", { "Retry-After": "1" }),
  "internal-error": (res) => sendError(res, 500, "Internal"),
  hang: () => {},
  disconnect: (res) => res.destroy(),
};

export async function createMockAgent({ token, host = "127.0.0.1", port = 0, scenario = "normal" }) {
  if (!token) throw new Error("token is required");

  let current = checkScenario(scenario);
  let remaining = Infinity;
  const requests = [];

  const server = createServer((req, res) => {
    const url = new URL(req.url, "http://mock");
    requests.push({ method: req.method, path: url.pathname });

    const active = current;
    if (--remaining <= 0) current = "normal";

    if (!Object.hasOwn(api.paths, url.pathname)) return sendError(res, 404, "NotFound");
    if (req.method !== "GET") return sendError(res, 405, "MethodNotAllowed", { Allow: "GET" });
    if (failures[active]) return failures[active](res);
    if (url.pathname === "/healthz") return sendJson(res, 200, jsonExample("/healthz"));
    if (req.headers.authorization !== `Bearer ${token}`) {
      return sendError(res, 401, "Unauthorized", { "WWW-Authenticate": "Bearer" });
    }

    const info = buildInfo(active);
    const snapshot = buildSnapshot(active);

    if (url.pathname === "/v1/info") return sendJson(res, 200, info);
    if (url.pathname === "/metrics") {
      return send(res, 200, "text/plain; version=0.0.4; charset=utf-8", toPrometheus(info, snapshot));
    }

    if (url.searchParams.has("include")) {
      const wanted = url.searchParams.getAll("include").join(",").split(",");
      const unknown = wanted.find((name) => !groups.includes(name));
      if (unknown !== undefined) {
        const message = unknown ? `Unknown group in include: ${unknown}.` : "include must not be empty.";
        return sendJson(res, 400, { error: { code: "invalid_parameter", message } });
      }
      for (const name of groups) if (!wanted.includes(name)) delete snapshot[name];
    }
    return sendJson(res, 200, snapshot);
  });

  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(port, host, resolve);
  });

  return {
    url: `http://${host}:${server.address().port}`,
    requests,
    /** Switch scenario. With `times`, go back to normal after that many requests. */
    setScenario(name, { times = Infinity } = {}) {
      current = checkScenario(name);
      remaining = times;
    },
    close() {
      return new Promise((resolve) => {
        server.close(resolve);
        server.closeAllConnections();
      });
    },
  };
}

function checkScenario(name) {
  if (!Object.hasOwn(scenarios, name)) {
    throw new Error(`Unknown scenario: ${name}. Use one of: ${Object.keys(scenarios).join(", ")}`);
  }
  return name;
}

function buildInfo(scenario) {
  const info = structuredClone(jsonExample("/v1/info"));
  if (scenario === "missing-values") {
    for (const name of ["hostname", "os", "kernel", "uptimeSeconds"]) info[name] = null;
  }
  if (scenario === "unknown-fields") info.futureField = "new";
  return info;
}

function buildSnapshot(scenario) {
  const snapshot = structuredClone(jsonExample("/v1/snapshot"));
  snapshot.collectedAt = new Date().toISOString().replace(/\.\d+Z$/, "Z");
  const rows = groups.flatMap((name) => snapshot[name]);

  if (scenario === "starting") {
    snapshot.cpu.usedRatio = null;
    for (const row of rows) {
      for (const name of Object.keys(row)) if (name.endsWith("PerSecond")) row[name] = null;
    }
  }
  if (scenario === "missing-values") {
    // Names such as mount and device identify a row, so they are always present.
    for (const row of rows) {
      for (const name of Object.keys(row)) if (typeof row[name] === "number") row[name] = null;
    }
  }
  if (scenario === "unreadable-lists") {
    for (const name of groups) if (Array.isArray(snapshot[name])) snapshot[name] = null;
  }
  if (scenario === "unknown-fields") {
    snapshot.futureGroup = { value: 1 };
    for (const row of rows) row.futureField = "new";
  }
  return snapshot;
}

function sendError(res, status, name, headers) {
  sendJson(res, status, errorExample(name), headers);
}

function sendJson(res, status, body, headers) {
  send(res, status, "application/json; charset=utf-8", JSON.stringify(body), headers);
}

function send(res, status, type, body, headers = {}) {
  res.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store", ...headers });
  res.end(body);
}
