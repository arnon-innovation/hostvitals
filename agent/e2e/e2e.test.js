// Installs a release on clean Ubuntu and Debian systems and checks the agent's
// requirements (A1-A9 and S1-S9 in docs/specs/agent-sdk.md).
//
// Needs Docker, and a release in agent/dist/. See agent/README.md.
//   E2E_ONLY=debian-13-arm64   run only systems whose name contains this text

import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { readdirSync } from "node:fs";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, describe, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { api, errorsFor, resolve } from "../../api/test/helpers.js";

const run = promisify(execFile);
const docker = async (...args) => (await run("docker", args, { maxBuffer: 1e8 })).stdout.trim();
const here = fileURLToPath(new URL(".", import.meta.url));
const dist = fileURLToPath(new URL("../dist/", import.meta.url));

const network = "hostvitals-e2e";
const nodeImage = "node:24-alpine";
const helper = (...args) => ["-v", `${here}helper.js:/helper.mjs:ro`, nodeImage, "node", "/helper.mjs", ...args];

const systems = ["arm64", "amd64"]
  .flatMap((arch) => ["ubuntu:22.04", "ubuntu:24.04", "debian:12", "debian:13"].map((base) => ({ base, arch, id: `${base.replace(":", "-")}-${arch}` })))
  .filter(({ id }) => id.includes(process.env.E2E_ONLY ?? ""));

const native = process.arch === "x64" ? "amd64" : "arm64";
const tokensSeen = new Set();

before(async () => {
  await docker("network", "create", network).catch(() => {});
  await docker("rm", "-f", `${network}-traffic`).catch(() => {});
  for (const { base, arch, id } of systems) {
    await docker("build", "-q", "--platform", `linux/${arch}`, "--build-arg", `BASE=${base}`, "-t", `hostvitals-e2e:${id}`, here);
  }
  await docker("run", "-d", "--name", `${network}-traffic`, "--network", network, ...helper("traffic"));
});
after(async () => {
  await docker("rm", "-f", `${network}-traffic`);
  await docker("network", "rm", network);
});

describe("agent", { concurrency: 2 }, () => {
  for (const { base, arch, id } of systems) {
    // Emulated systemd 257 cannot start any service. vm.sh covers this system instead.
    const skip = base === "debian:13" && arch !== native && "run agent/e2e/vm.sh for this system";
    test(id, { timeout: 900_000, skip }, async (t) => {
      const box = `hostvitals-e2e-${id}`;
      const image = `hostvitals-e2e:${id}`;
      const sh = async (script) => (await docker("exec", box, "sh", "-c", script));
      const fails = (script) => assert.rejects(sh(script), undefined, `should fail: ${script}`);
      const until = async (what, check, seconds = arch === native ? 40 : 200) => {
        for (const end = Date.now() + seconds * 1000; ; await sleep(300)) {
          if (await check().catch(() => false)) return;
          if (Date.now() > end) assert.fail(`waited ${seconds} s for: ${what}`);
        }
      };
      let token;
      const curl = (path, { auth = token, options = "", base = "http://127.0.0.1:9443" } = {}) =>
        sh(`curl -s -m 10 -i ${options} ${auth ? `-H 'Authorization: Bearer ${auth}'` : ""} '${base}${path}'`).then((text) => {
          const [head, body] = text.split(/\r?\n\r?\n/, 2);
          const [statusLine, ...lines] = head.split(/\r?\n/);
          return {
            status: Number(statusLine.split(" ")[1]),
            headers: Object.fromEntries(lines.map((line) => [line.split(":")[0].toLowerCase(), line.slice(line.indexOf(":") + 1).trim()])),
            body: head && /json/.test(head) ? JSON.parse(body) : body,
          };
        });
      const ready = () => until("the agent to answer", async () => (await curl("/healthz", { auth: "" })).status === 200);
      const pid = () => sh("systemctl show -p MainPID --value hostvitals-agent");

      await docker("rm", "-f", box).catch(() => {});
      await docker("run", "-d", "--name", box, "--platform", `linux/${arch}`, "--network", network,
        "--cap-add", "SYS_ADMIN", "--security-opt", "seccomp=unconfined", "--security-opt", "apparmor=unconfined",
        "--security-opt", "writable-cgroups=true", "--cgroupns=private", "--tmpfs", "/run", "--tmpfs", "/tmp", image);
      t.after(() => docker("rm", "-f", box));
      const booted = () => until("systemd", async () => /running|degraded/.test(await sh("systemctl is-system-running || true")));
      await booted();

      await t.test("A1 S3 S7: installs from one archive and changes nothing else", async () => {
        const archive = readdirSync(dist).find((name) => name.endsWith(`linux-${arch}.tar.gz`));
        assert.ok(archive, "build a release first");
        await docker("cp", "-q", dist + archive, `${box}:/root/`);
        await sh("cd /root && tar xzf *.tar.gz && touch /tmp/before && sleep 0.1 && ./hostvitals-agent-*/install.sh");
        await ready();

        const changed = (await sh("find / -xdev -cnewer /tmp/before ! -type d")).split("\n");
        assert.ok(changed.includes("/etc/hostvitals-agent/config"));
        const expected = /^\/etc\/(hostvitals-agent\/(config|tokens)|systemd\/system\/hostvitals-agent\.service|(passwd|group|shadow|gshadow)-?)$|^\/usr\/local\/bin\/hostvitals-agent$|^\/etc\/systemd\/system\/multi-user\.target\.wants\/hostvitals-agent\.service$|^\/var\/log\/|^\/var\/lib\/systemd\/|^\/etc\/\.pwd\.lock$/;
        assert.deepEqual(changed.filter((path) => !expected.test(path)), []);

        token = await sh("cat /etc/hostvitals-agent/tokens");
        assert.match(token, /^[\w-]{43}$/);
        assert.ok(!tokensSeen.has(token), "two installs made the same token");
        tokensSeen.add(token);
      });

      await t.test("API: every answer follows the contract", async () => {
        await until("the second reading", async () => (await curl("/v1/snapshot")).body.cpu.usedRatio !== null);
        const check = async (path, status, options) => {
          const answer = await curl(path, options);
          assert.equal(answer.status, status, path);
          const operation = api.paths[path.split("?")[0]]?.get;
          const declared = resolve(operation?.responses[status] ?? api.components.responses[status === 404 ? "NotFound" : "MethodNotAllowed"]);
          const [type] = answer.headers["content-type"].split(";");
          assert.ok(declared.content[type], `${path} sent ${type}`);
          for (const [name, { required }] of Object.entries(declared.headers ?? {})) {
            if (required) assert.ok(answer.headers[name.toLowerCase()], `${path} has no ${name}`);
          }
          if (type === "application/json") assert.deepEqual(errorsFor(declared.content[type].schema, answer.body), [], path);
          return answer.body;
        };
        for (const path of Object.keys(api.paths)) await check(path, 200);
        for (const path of ["/v1/info", "/v1/snapshot", "/metrics"]) await check(path, 401, { auth: "wrong" });
        await check("/v1/snapshot?include=gpu", 400);
        await check("/v1/users", 404);
        await check("/v1/snapshot", 405, { options: "-X POST" });

        const info = await check("/v1/info", 200);
        assert.equal(info.architecture, arch);
        assert.equal(info.os, await sh(". /etc/os-release; echo $PRETTY_NAME"));
        assert.equal(info.kernel, await sh("uname -r"));
        assert.equal(info.hostname, await sh("hostname"));
        const all = await check("/v1/snapshot", 200);
        for (const group of ["disks", "network", "io"]) assert.ok(all[group]?.length > 0, `${group} is ${JSON.stringify(all[group])}`);
        assert.equal(all.cpu.cores, Number(await sh("grep -c ^processor /proc/cpuinfo")));
        const nulls = JSON.stringify(all).match(/"\w+":null/g);
        assert.equal(nulls, null, "a value is missing");
      });

      await t.test("A5: values match free, df and the kernel's own counters", async () => {
        const near = (actual, expected, name) =>
          assert.ok(Math.abs(actual - expected) <= Math.max(expected * 0.01, 1), `${name}: ${actual}, expected ${expected}`);
        // The other systems under test use memory too, so allow a few tries.
        await until("memory within 1% of free", async () => {
          const { memory } = (await curl("/v1/snapshot")).body;
          const [[, total, , , , , available], [, swapTotal, swapUsed]] = (await sh("free -b")).split("\n").slice(1).map((line) => line.split(/\s+/).map(Number));
          near(memory.totalBytes, total, "memory total");
          near(memory.availableBytes, available, "memory available");
          near(memory.swapTotalBytes, swapTotal, "swap total");
          near(memory.swapUsedBytes, swapUsed, "swap used");
          return true;
        });
        const { disks, io } = (await curl("/v1/snapshot")).body;
        for (const disk of disks) {
          const [size, used, available, percent] = (await sh(`df -B1 --output=size,used,avail,pcent '${disk.mount}' | tail -1`)).trim().split(/\s+/).map(parseFloat);
          near(disk.totalBytes, size, `${disk.mount} size`);
          near(disk.usedBytes, used, `${disk.mount} used`);
          near(disk.availableBytes, available, `${disk.mount} available`);
          assert.ok(Math.abs(disk.usedRatio * 100 - percent) <= 1, `${disk.mount}: ${disk.usedRatio} and ${percent}%`);
        }
        for (const device of io) {
          const stat = (await sh(`cat /sys/block/${device.device}/stat`)).split(/\s+/).filter(Boolean).map(Number);
          assert.ok(device.readBytesTotal <= stat[2] * 512 && device.writeBytesTotal <= stat[6] * 512, `${device.device} is ahead of the kernel`);
          near(device.writeBytesTotal, stat[6] * 512, `${device.device} written`);
        }
      });

      await t.test("A5: receive and transmit are not swapped", async () => {
        const totals = async () => {
          const before = (await curl("/v1/snapshot")).body.collectedAt;
          await until("a new reading", async () => (await curl("/v1/snapshot")).body.collectedAt > before);
          const [eth] = (await curl("/v1/snapshot")).body.network.filter((row) => row.interface === "eth0");
          return eth;
        };
        const start = await totals();
        await sh(`curl -s http://${network}-traffic:8080 -o /dev/null`);
        const received = await totals();
        await sh(`head -c 20000000 /dev/zero | curl -s --data-binary @- http://${network}-traffic:8080`);
        const sent = await totals();
        const inMB = (after, before, name) => (after[name] - before[name]) / 1e6;
        assert.ok(inMB(received, start, "receiveBytesTotal") > 19 && inMB(received, start, "transmitBytesTotal") < 5, "download");
        assert.ok(inMB(sent, received, "transmitBytesTotal") > 19 && inMB(sent, received, "receiveBytesTotal") < 5, "upload");
      });

      await t.test("A7: 1,000 stuck and dropped clients do not hold it up", async () => {
        const result = JSON.parse(await docker("run", "--rm", "--network", `container:${box}`, ...helper("flood", token)));
        t.diagnostic(`answer while 1,000 are stuck: ${result.whileHeld} ms, after they drop: ${result.afterDrop} ms`);
        assert.ok(result.whileHeld < 1000 && result.afterDrop < 1000, JSON.stringify(result));
      });

      await t.test("A8 S5: runs as its own user, which cannot change anything", async () => {
        const status = await sh(`cat /proc/$(systemctl show -p MainPID --value hostvitals-agent)/status`);
        const uid = await sh("id -u hostvitals-agent");
        assert.notEqual(uid, "0");
        assert.match(status, new RegExp(`^Uid:\\s+${uid}\\s+${uid}\\s+${uid}\\s+${uid}$`, "m"));
        assert.match(status, /^CapEff:\s+0+$/m);
        assert.match(status, /^NoNewPrivs:\s+1$/m);
        assert.equal(await sh("stat -c '%U:%G %a' /etc/hostvitals-agent/tokens"), "root:hostvitals-agent 640");
        await fails("runuser -u nobody -- cat /etc/hostvitals-agent/tokens");
        await fails("runuser -u hostvitals-agent -- sh -c 'echo >> /etc/hostvitals-agent/tokens'");
      });

      await t.test("S1 S2: other machines need TLS", async () => {
        const address = await sh("hostname -i");
        const open = (scheme) => curl("/v1/info", { base: `${scheme}://${address}:9443`, options: "--cacert /etc/hostvitals-agent/tls.crt" });
        await assert.rejects(open("http"), "the default must not accept other machines");

        await sh("sed -i 's/^listen.*/listen = 0.0.0.0:9443/' /etc/hostvitals-agent/config");
        await fails("systemctl restart hostvitals-agent"); // it says so at once, and does not keep trying
        assert.equal(await sh("systemctl is-active hostvitals-agent || true"), "failed");
        assert.match(await sh("journalctl -u hostvitals-agent -o cat --no-pager | tail -5"), /tls-cert and tls-key are required/);

        await sh("sed -i 's/^#allow-insecure/allow-insecure/' /etc/hostvitals-agent/config; systemctl reset-failed hostvitals-agent; systemctl restart hostvitals-agent");
        await ready();
        assert.equal((await open("http")).status, 200);

        const newCertificate = async () => {
          const folder = await mkdtemp(join(tmpdir(), "hostvitals-e2e-"));
          await run("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=test",
            "-addext", `subjectAltName=IP:${address}`, "-keyout", `${folder}/tls.key`, "-out", `${folder}/tls.crt`]);
          for (const name of ["tls.key", "tls.crt"]) await docker("cp", "-q", `${folder}/${name}`, `${box}:/etc/hostvitals-agent/${name}`);
          await rm(folder, { recursive: true });
          await sh("cd /etc/hostvitals-agent && chown root:hostvitals-agent tls.* && chmod 640 tls.*");
        };
        await newCertificate();
        await sh(`cd /etc/hostvitals-agent; sed -i 's/^allow-insecure/#allow-insecure/; s/^#tls/tls/' config; systemctl restart hostvitals-agent`);
        await until("TLS", async () => (await open("https")).status === 200);
        assert.notEqual((await open("http")).status, 200, "plain HTTP must not work");
        await fails(`curl -s https://${address}:9443/healthz`); // the certificate is checked

        const before = await pid();
        await newCertificate(); // the old one is no longer trusted
        await sh("systemctl reload hostvitals-agent");
        await until("the new certificate", async () => (await open("https")).status === 200);
        assert.equal(await pid(), before);

        await sh("cd /etc/hostvitals-agent && sed -i 's/^listen.*/listen = 127.0.0.1:9443/; s/^tls/#tls/' config && systemctl restart hostvitals-agent");
        await ready();
      });

      await t.test("S4 A9: tokens change without stopping, and a bad file changes nothing", async () => {
        const before = await pid();
        const next = await sh("hostvitals-agent --new-token | tee -a /etc/hostvitals-agent/tokens && systemctl reload hostvitals-agent");
        await until("the new token", async () => (await curl("/v1/info", { auth: next })).status === 200);
        assert.equal((await curl("/v1/info")).status, 200, "the old token must still work");

        await sh("cp -a /etc/hostvitals-agent/tokens /root/good; echo short >> /etc/hostvitals-agent/tokens");
        await fails("systemctl reload hostvitals-agent");
        assert.equal((await curl("/v1/info", { auth: next })).status, 200);

        await sh(`cat /root/good > /etc/hostvitals-agent/tokens; sed -i 1d /etc/hostvitals-agent/tokens; systemctl reload hostvitals-agent`);
        await until("the old token to stop", async () => (await curl("/v1/info")).status === 401);
        assert.equal((await curl("/v1/info", { auth: next })).status, 200);
        assert.equal(await pid(), before, "the agent must not restart");
        tokensSeen.add(next);
        token = next;
      });

      await t.test("A8: comes back after a crash, an update and a reboot", async () => {
        const first = await pid();
        await sh(`kill -9 ${first}`);
        await until("a restart", async () => ![first, "0"].includes(await pid()));
        await ready();

        await sh("/root/hostvitals-agent-*/install.sh");
        assert.equal((await curl("/v1/info")).status, 200, "an update must keep the token");

        await docker("restart", "-t", "20", box);
        await booted();
        await ready();
        assert.equal((await curl("/v1/info")).status, 200);
      });

      if (arch === native) {
        await t.test("A6 S9: uses little and contacts no one", async () => {
          const ticks = async () => (await sh(`cat /proc/${await pid()}/stat`)).split(") ")[1].split(" ").slice(11, 13).reduce((sum, value) => sum + Number(value), 0);
          const connections = new Set();
          const start = await ticks();
          const began = Date.now();
          for (let i = 0; i < 10; i++) {
            assert.equal((await curl("/v1/snapshot")).status, 200);
            // Remote port of every connection that is not to the agent's own port.
            const sockets = await sh(`cat /proc/$(systemctl show -p MainPID --value hostvitals-agent)/net/tcp*`);
            for (const line of sockets.split("\n").filter((line) => /^\s*\d+:/.test(line))) {
              const [, local, remote, , , , , uid] = line.trim().split(/\s+/);
              if (uid === (await sh("id -u hostvitals-agent")) && !local.endsWith(":24E3")) connections.add(remote);
            }
            await sleep(5000);
          }
          const cpu = (await ticks() - start) / 100 / ((Date.now() - began) / 1000);
          const peak = Number((await sh(`cat /proc/${await pid()}/status`)).match(/VmHWM:\s+(\d+)/)[1]) / 1024;
          t.diagnostic(`CPU ${(cpu * 100).toFixed(3)}% of one core, peak memory ${peak.toFixed(1)} MB`);
          assert.ok(cpu <= 0.01, `CPU ${cpu}`);
          assert.ok(peak <= 30, `memory ${peak} MB`);
          assert.deepEqual([...connections], []);
        });
      }

      await t.test("S5: no token in the log", async () => {
        const log = await sh("journalctl --no-pager");
        assert.match(log, /hostvitals-agent .* listening on/);
        for (const secret of tokensSeen) assert.ok(!log.includes(secret));
      });

      await t.test("uninstalls", async () => {
        await sh("/root/hostvitals-agent-*/install.sh --uninstall");
        await fails("systemctl cat hostvitals-agent");
        await fails("test -e /usr/local/bin/hostvitals-agent");
        await sh("test -s /etc/hostvitals-agent/tokens");
      });
    });
  }
});

test("A3 S9: works with no shell, no other files and no network", async (t) => {
  const box = "hostvitals-e2e-scratch";
  const archive = readdirSync(dist).find((name) => name.endsWith(`linux-${native}.tar.gz`));
  const token = "e2e-token-that-is-only-for-this-test-0000000";
  const { stdout: context } = await run("sh", ["-c", `
    d=$(mktemp -d) && tar xzf '${dist}${archive}' -C "$d" --strip-components 1 && printf '%s' '${token}' > "$d/tokens" && chmod 600 "$d/tokens" &&
    printf 'FROM scratch\\nCOPY hostvitals-agent tokens /\\nENTRYPOINT ["/hostvitals-agent", "--tokens", "/tokens"]\\n' > "$d/Dockerfile" && echo "$d"`]);
  await docker("build", "-q", "-t", box, context.trim());
  await docker("rm", "-f", box).catch(() => {});
  await docker("run", "-d", "--name", box, "--network", "none", "--read-only", "--cap-drop", "ALL", box);
  t.after(() => docker("rm", "-f", box).then(() => docker("rmi", box)));
  await sleep(6000);
  const body = await docker("run", "--rm", "--network", `container:${box}`, nodeImage, "wget", "-qO-",
    "--header", `Authorization: Bearer ${token}`, "http://127.0.0.1:9443/v1/snapshot");
  const snapshot = JSON.parse(body);
  assert.deepEqual(errorsFor({ $ref: "#/components/schemas/Snapshot" }, snapshot), []);
  assert.ok(snapshot.cpu.usedRatio !== null && snapshot.memory.usedRatio > 0);
});

test("S8: the checksums are signed and match", async () => {
  const { stdout } = await run("sh", ["-c", `cd '${dist}' && shasum -a 256 -c SHA256SUMS && ssh-keygen -Y check-novalidate -n hostvitals-agent -s SHA256SUMS.sig < SHA256SUMS`]);
  assert.match(stdout, /Good "hostvitals-agent" signature/);
});
