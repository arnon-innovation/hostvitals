// Tests the installed package against the real agent. Run by e2e.sh, inside a container.
//   AGENT      path of the hostvitals-agent program
//   EXAMPLES   folder with the examples from the README

import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { hostname, tmpdir } from "node:os";
import { join } from "node:path";
import { after, describe, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { promisify } from "node:util";
import { ApiError, AuthError, ConnectionError, HostvitalsClient, TimeoutError } from "hostvitals-sdk";

const run = promisify(execFile);
const { AGENT, EXAMPLES } = process.env;
const folder = mkdtempSync(join(tmpdir(), "sdk-e2e-"));
const newToken = async () => (await run(AGENT, ["--new-token"])).stdout.trim();
let nextPort = 9500;

const running = new Set();
after(() => running.forEach((child) => child.kill("SIGKILL")));

/** One agent that can be stopped and started again at the same address. */
async function createAgent({ flags = [], scheme = "http" } = {}) {
  const port = nextPort++;
  const tokensFile = join(folder, `tokens-${port}`);
  const agent = {
    url: `${scheme}://127.0.0.1:${port}`,
    token: await newToken(),
    setTokens: (...tokens) => writeFileSync(tokensFile, tokens.join("\n"), { mode: 0o600 }),
    async start() {
      agent.process = spawn(AGENT, ["--listen", `127.0.0.1:${port}`, "--tokens", tokensFile, ...flags], { stdio: ["ignore", "ignore", "pipe"] });
      running.add(agent.process);
      // Keep reading its log: a program whose log is closed stops at the next line it writes.
      await new Promise((resolve, reject) => {
        agent.process.stderr.on("data", (line) => String(line).includes("listening") && resolve());
        agent.process.once("exit", (code) => reject(new Error(`the agent stopped with ${code}`)));
      });
    },
    async stop() {
      agent.process.kill("SIGTERM");
      await once(agent.process, "exit");
      running.delete(agent.process);
    },
  };
  agent.setTokens(agent.token);
  await agent.start();
  agent.client = (options) => new HostvitalsClient({ url: agent.url, token: agent.token, ...options });
  return agent;
}

async function failure(promise) {
  return promise.then(() => assert.fail("it should have failed"), (error) => error);
}

describe("real agent", { concurrency: true, timeout: 60_000 }, () => {
  test("K1: info and snapshot describe this server", async () => {
    const { client } = await createAgent();
    const info = await client().info();
    assert.equal(info.hostname, hostname());
    assert.match(info.os, /Debian/);
    const all = await client().snapshot();
    assert.deepEqual(Object.keys(all).sort(), ["collectedAt", "cpu", "disks", "io", "load", "memory", "network"]);
    assert.equal(all.memory.totalBytes, Number(readFileSync("/proc/meminfo", "utf8").match(/MemTotal:\s+(\d+)/)[1]) * 1024);
    assert.deepEqual(Object.keys(await client().snapshot({ include: ["load"] })).sort(), ["collectedAt", "load"]);
  });

  test("K1 K2: watch goes from null to a value once the agent has two readings", async () => {
    const { client } = await createAgent();
    const seen = [];
    for await (const { cpu } of client().watch({ include: ["cpu"], intervalMs: 500 })) {
      seen.push(cpu.usedRatio);
      if (cpu.usedRatio !== null || seen.length > 20) break;
    }
    assert.equal(seen[0], null);
    assert.ok(seen.at(-1) >= 0 && seen.at(-1) <= 1, String(seen));
  });

  test("K1: the examples in the README run", async () => {
    const { url, token } = await createAgent();
    const expected = { "read-once.ts": /^CPU (unknown|\d+%), memory \d+%\n$/, "watch.ts": /^\d{4}-\d\d-\d\dT[\d:]+Z [\d.]+\n$/, "errors.ts": new RegExp(`^${hostname()} runs Debian`) };
    assert.deepEqual(readdirSync(EXAMPLES).sort(), Object.keys(expected).sort());
    for (const [name, output] of Object.entries(expected)) {
      const source = readFileSync(join(EXAMPLES, name), "utf8").replace("https://web-1.example.com:9443", url);
      const file = join(import.meta.dirname, name);
      writeFileSync(file, source);
      const child = spawn(process.execPath, [file], { env: { ...process.env, HOSTVITALS_TOKEN: token } });
      let text = "";
      child.stdout.on("data", (chunk) => {
        text += chunk;
        if (name === "watch.ts") child.kill("SIGINT"); // as Ctrl+C does
      });
      child.stderr.on("data", (chunk) => (text += chunk));
      const [code] = await once(child, "close");
      assert.match(text, output, name);
      assert.equal(code, 0, name);
    }
  });

  test("K4: a frozen agent gives TimeoutError, and a signal cancels", async () => {
    const agent = await createAgent();
    agent.process.kill("SIGSTOP");
    const error = await failure(agent.client({ timeoutMs: 200 }).info());
    assert.ok(error instanceof TimeoutError, String(error));
    const reason = new Error("stopped");
    const stop = new AbortController();
    setTimeout(() => stop.abort(reason), 100);
    assert.equal(await failure(agent.client().info({ signal: stop.signal })), reason);

    setTimeout(() => agent.process.kill("SIGCONT"), 300);
    assert.equal((await agent.client({ timeoutMs: 200 }).info()).hostname, hostname(), "it should succeed on a later try");
  });

  test("K5: requests over the agent's limit wait and then succeed", async () => {
    const { client, url, token } = await createAgent();
    const shared = client();
    const began = performance.now();
    await Promise.all(Array.from({ length: 28 }, () => shared.info()));
    const took = performance.now() - began;
    assert.ok(took >= 990 && took < 3_000, `took ${took} ms`);

    // Without retries the agent does answer 429, so the wait above was needed.
    const statuses = await Promise.all(Array.from({ length: 40 }, async () => (await fetch(`${url}/v1/info`, { headers: { Authorization: `Bearer ${token}` } })).status));
    assert.ok(statuses.includes(429));
  });

  test("K5 K6: each problem has its own error", async () => {
    const agent = await createAgent();
    const token = await newToken();
    const wrong = await failure(agent.client({ token }).snapshot());
    assert.ok(wrong instanceof AuthError && !wrong.message.includes(token), String(wrong));
    const bad = await failure(agent.client().snapshot({ include: ["gpu"] }));
    assert.ok(bad instanceof ApiError);
    assert.deepEqual([bad.status, bad.code], [400, "invalid_parameter"]);
    await agent.stop();
    const gone = await failure(agent.client().snapshot());
    assert.ok(gone instanceof ConnectionError && !gone.message.includes(agent.token), String(gone));
  });

  test("K7: watch survives a restart of the agent, and stops when the token is replaced", async () => {
    const agent = await createAgent();
    const seen = [];
    const watching = (async () => {
      for await (const _ of agent.client().watch({ intervalMs: 200, onError: (error) => seen.push(error.name) })) seen.push("value");
    })();
    const until = async (check) => {
      for (const end = Date.now() + 15_000; !check(); await sleep(20)) if (Date.now() > end) assert.fail(seen.join());
    };
    await until(() => seen.length >= 2);
    await agent.stop();
    await until(() => seen.includes("ConnectionError"));
    await agent.start();
    const restarted = seen.length;
    await until(() => seen.slice(restarted).filter((name) => name === "value").length >= 2);

    agent.setTokens(await newToken());
    agent.process.kill("SIGHUP");
    assert.ok((await failure(watching)) instanceof AuthError);
    assert.deepEqual([...new Set(seen)], ["value", "ConnectionError"]);
  });

  test("K8: the certificate is always checked, and your own authority can be used", async () => {
    const openssl = (...args) => run("openssl", args, { cwd: folder });
    await openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=Test authority", "-keyout", "ca.key", "-out", "ca.crt");
    for (const [name, address] of [["good", "127.0.0.1"], ["other", "10.9.9.9"]]) {
      writeFileSync(join(folder, `${name}.ext`), `subjectAltName=IP:${address}`);
      await openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=agent", "-keyout", `${name}.key`, "-out", `${name}.csr`);
      await openssl("x509", "-req", "-in", `${name}.csr`, "-CA", "ca.crt", "-CAkey", "ca.key", "-days", "2", "-extfile", `${name}.ext`, "-out", `${name}.crt`);
    }
    const ca = readFileSync(join(folder, "ca.crt"), "utf8");
    const secure = (name) => createAgent({ scheme: "https", flags: ["--tls-cert", join(folder, `${name}.crt`), "--tls-key", join(folder, `${name}.key`)] });
    const good = await secure("good");
    const other = await secure("other");

    assert.equal((await good.client({ ca }).info()).hostname, hostname());
    for (const [agent, options, reason] of [[good, {}, /certificate/i], [other, { ca }, /altnames|IP/]]) {
      const error = await failure(agent.client(options).info());
      assert.ok(error instanceof ConnectionError, String(error));
      assert.match(error.message, reason);
    }

    const plain = await failure(new HostvitalsClient({ url: good.url.replace("https", "http"), token: good.token }).info());
    assert.match(plain.message, /does not look like an agent/); // the guide explains this message

    // Node.js itself can be told to skip the check. The SDK must not listen to that.
    const script = `
      import { HostvitalsClient } from "hostvitals-sdk";
      const options = { headers: { Authorization: "Bearer ${good.token}" } };
      console.log((await fetch("${good.url}/v1/info", options)).status);
      await new HostvitalsClient({ url: "${good.url}", token: "${good.token}" }).info().catch((error) => console.log(error.name));`;
    const { stdout } = await run(process.execPath, ["--input-type=module", "-e", script], { cwd: import.meta.dirname, env: { ...process.env, NODE_TLS_REJECT_UNAUTHORIZED: "0" } });
    assert.equal(stdout, "200\nConnectionError\n");
  });
});
