// Tests the built package against the mock agent, mostly for what a real agent rarely does.

import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { createServer } from "node:http";
import { after, before, beforeEach, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { inspect } from "node:util";
import { AgentError, ApiError, AuthError, ConnectionError, HostvitalsClient, TimeoutError } from "hostvitals-sdk";
import { createMockAgent } from "../../mock-agent/index.js";
import { generate } from "../scripts/generate-types.js";

const token = "test-token-that-must-stay-secret";
const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
let mock;
let client;

before(async () => {
  mock = await createMockAgent({ token });
  client = new HostvitalsClient({ url: mock.url, token, timeoutMs: 300 });
});
after(() => mock.close());
beforeEach(() => {
  mock.setScenario("normal");
  mock.requests.length = 0;
});

/** Answers every request with `reply`, and records when each one came. */
async function serve(t, reply) {
  const times = [];
  const server = createServer((req, res) => {
    times.push(performance.now());
    reply(res, req, times.length);
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  return { url: `http://127.0.0.1:${server.address().port}`, times };
}

async function failure(promise) {
  try {
    await promise;
  } catch (error) {
    // The token must not show, however the error is printed.
    assert.ok(!inspect(error, { depth: 10, showHidden: true }).includes(token), "the error shows the token");
    return error;
  }
  assert.fail("it should have failed");
}

test("the types are up to date with the contract", () => {
  assert.equal(read("../src/types.ts"), generate(), 'run "npm run generate -w sdk"');
});

test("the README shows the examples as they are", () => {
  const blocks = [...read("../README.md").matchAll(/```ts\n(.*?)```/gs)].map((match) => match[1]);
  const examples = readdirSync(new URL("../examples", import.meta.url)).map((name) => read(`../examples/${name}`));
  assert.deepEqual(blocks.sort(), examples.sort());
});

test("the package needs no other package", () => {
  const { dependencies, peerDependencies, optionalDependencies } = JSON.parse(read("../package.json"));
  assert.deepEqual([dependencies, peerDependencies, optionalDependencies], [undefined, undefined, undefined]);
});

test("info and snapshot return what the agent sent", async () => {
  assert.equal((await client.info()).hostname, "web-1");
  const all = await client.snapshot();
  assert.deepEqual(Object.keys(all), ["collectedAt", "cpu", "memory", "load", "disks", "network", "io"]);
  assert.equal(all.cpu.usedRatio, 0.18);
  assert.deepEqual(Object.keys(await client.snapshot({ include: ["cpu", "io"] })), ["collectedAt", "cpu", "io"]);
});

test("null and unknown fields pass through", async () => {
  mock.setScenario("missing-values");
  assert.equal((await client.snapshot()).cpu.usedRatio, null);
  mock.setScenario("unknown-fields");
  assert.deepEqual((await client.snapshot()).futureGroup, { value: 1 });
});

test("a path in the address is kept, for agents behind a proxy", async (t) => {
  const paths = [];
  const { url } = await serve(t, (res, req) => {
    paths.push(req.url);
    res.end("{}");
  });
  await new HostvitalsClient({ url: `${url}/web-1/`, token }).info();
  await new HostvitalsClient({ url: `${url}/web-1`, token }).snapshot({ include: ["cpu", "load"] });
  assert.deepEqual(paths, ["/web-1/v1/info", "/web-1/v1/snapshot?include=cpu,load"]);
});

test("wrong options are refused at once, without showing the token", () => {
  const make = (options) => () => new HostvitalsClient({ url: "https://x", token, ...options });
  assert.throws(make({ url: "web-1:9443" }), TypeError);
  assert.throws(make({ url: "ftp://web-1" }), /https/);
  assert.throws(make({ url: "https://user:pass@web-1" }), /only an address/);
  assert.throws(make({ url: `https://web-1?token=${token}` }), (error) => !inspect(error).includes(token));
  assert.throws(make({ token: undefined }), /token is missing/);
  assert.throws(make({ token: "" }), /token is missing/);
  assert.throws(make({ token: `${token}\n` }), (error) => /line break/.test(error.message) && !inspect(error).includes(token));
  for (const timeoutMs of [0, -1, NaN, Infinity]) assert.throws(make({ timeoutMs }), RangeError);
  assert.ok(!inspect(make({})(), { depth: 10, showHidden: true }).includes(token));
});

test("no answer: TimeoutError after three tries", async () => {
  mock.setScenario("hang");
  const began = performance.now();
  const error = await failure(client.snapshot());
  const took = performance.now() - began;
  assert.ok(error instanceof TimeoutError && error instanceof AgentError, String(error));
  assert.match(error.message, /did not answer within 300 ms/);
  assert.equal(mock.requests.length, 3);
  assert.ok(took > 1_400 && took < 2_400, `took ${took} ms`); // 3 × 300 ms, and two waits of 188–312 and 375–625 ms
});

test("the timeout also covers an answer that stops half way", async (t) => {
  const { url } = await serve(t, (res) => res.write('{"half":'));
  assert.ok((await failure(new HostvitalsClient({ url, token, timeoutMs: 100 }).info())) instanceof TimeoutError);
});

test("the default timeout is 5 seconds", async (t) => {
  const { url, times } = await serve(t, () => {});
  const stop = new AbortController();
  const result = failure(new HostvitalsClient({ url, token }).info({ signal: stop.signal }));
  await sleep(5_800);
  stop.abort();
  await result;
  assert.equal(times.length, 2);
  assert.ok(times[1] - times[0] > 5_100 && times[1] - times[0] < 5_700, `${times[1] - times[0]} ms`);
});

test("a signal cancels at once: before, during and between tries", async () => {
  const reason = new Error("stopped by the test");
  assert.equal(await failure(client.info({ signal: AbortSignal.abort(reason) })), reason);
  assert.equal(mock.requests.length, 0);

  for (const scenario of ["hang", "rate-limited"]) {
    mock.setScenario(scenario);
    mock.requests.length = 0;
    const stop = new AbortController();
    setTimeout(() => stop.abort(reason), 100);
    const began = performance.now();
    assert.equal(await failure(client.info({ signal: stop.signal })), reason);
    assert.ok(performance.now() - began < 200, scenario);
    assert.equal(mock.requests.length, 1);
  }
});

test("a short failure is tried again and not noticed", async () => {
  for (const scenario of ["internal-error", "disconnect", "hang"]) {
    mock.setScenario(scenario, { times: 2 });
    mock.requests.length = 0;
    assert.equal((await client.snapshot()).cpu.cores, 4);
    assert.equal(mock.requests.length, 3, scenario);
  }
});

test("a lasting failure is reported after three tries", async () => {
  for (const [scenario, type, status, code] of [
    ["internal-error", ApiError, 500, "internal"],
    ["disconnect", ConnectionError, undefined, undefined],
  ]) {
    mock.setScenario(scenario);
    mock.requests.length = 0;
    const error = await failure(client.snapshot());
    assert.ok(error instanceof type, String(error));
    assert.deepEqual([error.status, error.code, mock.requests.length], [status, code, 3]);
  }
});

test("Retry-After is respected", async (t) => {
  mock.setScenario("rate-limited", { times: 1 });
  const began = performance.now();
  await client.info();
  const took = performance.now() - began;
  assert.ok(took >= 990 && took < 1_500, `waited ${took} ms`);

  // A date, as some proxies send, and a time that is too long to wait.
  const date = await serve(t, (res, _req, count) =>
    count === 1 ? res.writeHead(503, { "Retry-After": new Date(Date.now() + 2_000).toUTCString() }).end() : res.end("{}"));
  await new HostvitalsClient({ url: date.url, token }).info();
  assert.ok(date.times[1] - date.times[0] > 900);

  const long = await serve(t, (res) => res.writeHead(429, { "Retry-After": "3600" }).end());
  const error = await failure(new HostvitalsClient({ url: long.url, token }).info());
  assert.deepEqual([error.status, error.retryAfterMs, long.times.length], [429, 3_600_000, 1]);
});

test("400 and 401 are not tried again", async () => {
  const wrong = await failure(new HostvitalsClient({ url: mock.url, token: `${token}-wrong` }).info());
  assert.ok(wrong instanceof AuthError, String(wrong));
  assert.equal(mock.requests.length, 1);
  const bad = await failure(client.snapshot({ include: ["gpu"] }));
  assert.ok(bad instanceof ApiError);
  assert.deepEqual([bad.status, bad.code, mock.requests.length], [400, "invalid_parameter", 2]);
});

test("answers that are not from an agent", async (t) => {
  const page = await serve(t, (res) => res.end("<html>Welcome</html>"));
  const error = await failure(new HostvitalsClient({ url: page.url, token }).info());
  assert.deepEqual([error.name, error.status, error.code], ["ApiError", 200, "unknown"]);

  // The token must not follow a redirect to another place.
  const other = await serve(t, (res) => res.end("{}"));
  const redirect = await serve(t, (res) => res.writeHead(302, { Location: other.url }).end());
  assert.equal((await failure(new HostvitalsClient({ url: redirect.url, token }).info())).status, 302);
  assert.equal(other.times.length, 0);
});

test("nobody is listening: ConnectionError says so", async () => {
  const gone = await createMockAgent({ token });
  await gone.close();
  const error = await failure(new HostvitalsClient({ url: gone.url, token }).info());
  assert.ok(error instanceof ConnectionError);
  assert.match(error.message, /ECONNREFUSED/);
  assert.equal(error.cause.code, "ECONNREFUSED");
});

test("watch keeps to the interval and never overlaps", async (t) => {
  let open = 0;
  let most = 0;
  const { url, times } = await serve(t, async (res) => {
    most = Math.max(most, ++open);
    await sleep(times.length === 2 ? 350 : 100); // the second answer takes longer than the interval
    open--;
    res.end("{}");
  });
  let count = 0;
  for await (const _ of new HostvitalsClient({ url, token }).watch({ intervalMs: 200 })) if (++count === 5) break;
  assert.equal(most, 1);
  const gaps = times.slice(1).map((time, i) => Math.round(time - times[i]));
  // The first request also opens the connection, so it arrives a little late. A slow answer
  // must not be followed by a burst to catch up.
  assert.ok(gaps[0] > 100 && gaps[1] >= 340 && gaps[2] >= 190 && gaps[3] >= 190, String(gaps));
  // About 950 ms in all. If the interval began after each answer, it would be 1,450 ms.
  assert.ok(times.at(-1) - times[0] < 1_250, String(gaps));
  await sleep(300);
  assert.equal(times.length, 5, "it must stop asking after break");
});

test("watch reports a temporary failure and goes on", async () => {
  mock.setScenario("internal-error", { times: 3 });
  const seen = [];
  for await (const snapshot of client.watch({ intervalMs: 50, onError: (error) => seen.push(error.name) })) {
    seen.push(snapshot.cpu.cores);
    if (seen.length === 3) break;
  }
  assert.deepEqual(seen, ["ApiError", 4, 4]);
});

test("watch stops when trying again would not help", async () => {
  const seen = [];
  const watch = async (watched, options) => {
    for await (const _ of watched.watch({ intervalMs: 50, onError: (error) => seen.push(error), ...options }));
  };
  assert.ok((await failure(watch(new HostvitalsClient({ url: mock.url, token: `${token}-wrong` })))) instanceof AuthError);
  assert.equal((await failure(watch(client, { include: ["gpu"] }))).status, 400);
  assert.ok((await failure(watch(client, { intervalMs: 0 }))) instanceof RangeError);
  assert.deepEqual(seen, []);
});

test("watch ends quietly when the signal is aborted", async () => {
  for (const scenario of ["normal", "hang"]) {
    mock.setScenario(scenario);
    const errors = [];
    const began = performance.now();
    for await (const _ of client.watch({ intervalMs: 10_000, signal: AbortSignal.timeout(100), onError: (error) => errors.push(error) }));
    assert.ok(performance.now() - began < 250, scenario);
    assert.deepEqual(errors, []);
  }
});
