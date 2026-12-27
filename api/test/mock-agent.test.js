// Checks that what the mock agent sends over HTTP follows the OpenAPI file.

import assert from "node:assert/strict";
import { after, before, beforeEach, test } from "node:test";
import { createMockAgent, scenarios } from "../../mock-agent/index.js";
import { toPrometheus } from "../../mock-agent/prometheus.js";
import { api, errorsFor, resolve } from "./helpers.js";

const token = "test-token";
let mock;

before(async () => {
  mock = await createMockAgent({ token });
});
after(() => mock.close());
beforeEach(() => {
  mock.setScenario("normal");
  mock.requests.length = 0;
});

const get = (path, { auth = `Bearer ${token}`, ...options } = {}) =>
  fetch(mock.url + path, { headers: auth ? { Authorization: auth } : {}, signal: AbortSignal.timeout(2000), ...options });

async function assertFollowsContract(path, response, mode) {
  const declared = resolve(api.paths[new URL(path, mock.url).pathname].get.responses[response.status]);
  const [type] = response.headers.get("content-type").split(";");
  assert.ok(declared.content[type], `${path} ${response.status} sent ${type}`);
  for (const [name, header] of Object.entries(declared.headers ?? {})) {
    if (header.required) assert.ok(response.headers.has(name), `${path} is missing ${name}`);
  }
  if (type !== "application/json") return response.text();
  const body = await response.json();
  assert.deepEqual(errorsFor(declared.content[type].schema, body, mode), [], path);
  return body;
}

for (const scenario of ["normal", "starting", "missing-values", "unreadable-lists", "unknown-fields", "rate-limited", "internal-error"]) {
  test(`every endpoint follows the contract: ${scenario}`, async () => {
    mock.setScenario(scenario);
    const status = { "rate-limited": 429, "internal-error": 500 }[scenario] ?? 200;
    for (const path of Object.keys(api.paths)) {
      const response = await get(path);
      assert.equal(response.status, status);
      await assertFollowsContract(path, response, scenario === "unknown-fields" ? "loose" : "strict");
    }
  });
}

test("scenarios change the values they say they change", async () => {
  const read = async (scenario) => {
    mock.setScenario(scenario);
    return (await get("/v1/snapshot")).json();
  };
  const starting = await read("starting");
  assert.equal(starting.cpu.usedRatio, null);
  assert.equal(starting.cpu.cores, 4);
  assert.equal(starting.network[0].receiveBytesPerSecond, null);
  assert.equal(starting.network[0].receiveBytesTotal, 238059277);

  const missing = await read("missing-values");
  assert.equal(missing.memory.totalBytes, null);
  assert.equal(missing.disks[0].mount, "/");

  assert.equal((await read("unreadable-lists")).disks, null);
  assert.deepEqual((await read("unknown-fields")).futureGroup, { value: 1 });
});

test("include returns only the requested groups", async () => {
  const body = await (await get("/v1/snapshot?include=cpu,memory")).json();
  assert.deepEqual(Object.keys(body), ["collectedAt", "cpu", "memory"]);
});

test("a wrong include is rejected", async () => {
  for (const query of ["include=gpu", "include=cpu,gpu", "include=", "include=toString"]) {
    const response = await get(`/v1/snapshot?${query}`);
    assert.equal(response.status, 400, query);
    const body = await assertFollowsContract("/v1/snapshot", response);
    assert.equal(body.error.code, "invalid_parameter");
  }
});

test("everything except /healthz needs the token", async () => {
  for (const auth of [null, "Bearer wrong", token, `Basic ${token}`]) {
    for (const path of Object.keys(api.paths)) {
      const response = await get(path, { auth });
      assert.equal(response.status, path === "/healthz" ? 200 : 401, `${path} with ${auth}`);
      await assertFollowsContract(path, response);
    }
  }
  assert.equal((await get(`/v1/snapshot?token=${token}`, { auth: null })).status, 401);
});

test("unknown paths and other methods are rejected", async () => {
  const missing = await get("/v1/users");
  assert.equal(missing.status, 404);
  assert.deepEqual(await missing.json(), api.components.responses.NotFound.content["application/json"].example);

  const post = await get("/v1/snapshot", { method: "POST" });
  assert.equal(post.status, 405);
  assert.equal(post.headers.get("allow"), "GET");
  assert.deepEqual(await post.json(), api.components.responses.MethodNotAllowed.content["application/json"].example);
});

test("hang never answers and disconnect drops the connection", async () => {
  mock.setScenario("hang");
  await assert.rejects(get("/v1/snapshot", { signal: AbortSignal.timeout(200) }), { name: "TimeoutError" });
  mock.setScenario("disconnect");
  await assert.rejects(get("/v1/snapshot"), TypeError);
});

test("a scenario can last for a set number of requests", async () => {
  mock.setScenario("internal-error", { times: 2 });
  const statuses = [];
  for (let i = 0; i < 4; i++) statuses.push((await get("/v1/snapshot")).status);
  assert.deepEqual(statuses, [500, 500, 200, 200]);
  assert.equal(mock.requests.length, 4);
});

test("an unknown scenario or a missing token is refused", async () => {
  assert.ok(Object.keys(scenarios).length > 0);
  assert.throws(() => mock.setScenario("nope"), /Unknown scenario/);
  await assert.rejects(createMockAgent({}), /token is required/);
});

test("/metrics equals the OpenAPI example", async () => {
  const response = await get("/metrics");
  assert.equal(response.headers.get("content-type"), "text/plain; version=0.0.4; charset=utf-8");
  assert.equal(await response.text(), api.paths["/metrics"].get.responses["200"].content["text/plain"].example);
});

test("/metrics leaves out null values and escapes labels", async () => {
  mock.setScenario("missing-values");
  const text = await (await get("/metrics")).text();
  assert.doesNotMatch(text, /null/);
  assert.match(text, /^hostvitals_info\{architecture="arm64",agent_version="0\.1\.0"\} 1$/m);

  const info = { hostname: 'a"b\\c\nd', os: null, kernel: null, architecture: "amd64", agentVersion: "1", uptimeSeconds: 1 };
  const snapshot = await (await get("/v1/snapshot")).json();
  assert.match(toPrometheus(info, snapshot), /hostname="a\\"b\\\\c\\nd"/);
});
