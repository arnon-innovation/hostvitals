// Runs every command in docs/install-web.md, in order. Started by test-install-web.sh.

import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { appendFileSync, readFileSync } from "node:fs";
import https from "node:https";
import { setTimeout as sleep } from "node:timers/promises";

const [work, box] = process.argv.slice(2);
const project = process.env.COMPOSE_PROJECT_NAME;
const name = "status.internal"; // for such a name the web app's proxy makes a certificate without asking anyone
const guide = (file) => readFileSync(new URL(file, import.meta.url), "utf8");
const blocks = (text) => [...text.matchAll(/```(\w+)\n(.*?)```/gs)].map(([, language, code]) => [language, code]);
const docker = (...args) => execFileSync("docker", args, { encoding: "utf8" }).trim();
const minutes = () => `${((performance.now() - began) / 60_000).toFixed(1)} minutes`;
const began = performance.now();

let folder = work;
const run = (script) => {
  // Remember the folder, as the reader's terminal does.
  const { stdout, stderr, status } = spawnSync("bash", ["-ec", `${script}\npwd >"${work}/folder"`], { cwd: folder, encoding: "utf8", maxBuffer: 2 ** 26 });
  assert.equal(status, 0, `${script}\n${stdout}${stderr}`);
  folder = readFileSync(`${work}/folder`, "utf8").trim();
  return stdout;
};
const compose = (...args) => execFileSync("docker", ["compose", ...args], { cwd: folder, encoding: "utf8" }).trim();
const sql = (query) => compose("exec", "-T", "db", "psql", "-U", "postgres", "-At", "hostvitals", "-c", query);

// A small browser: it checks the certificate, keeps cookies, follows redirects and sends the hidden fields of a form.
const cookies = new Map();
const open = async (path, form) => {
  const [address, port] = compose("port", "https", "443").split(":");
  const ca = compose("exec", "-T", "https", "cat", "/data/caddy/pki/authorities/local/root.crt");
  const body = form && new URLSearchParams(form).toString();
  const response = await new Promise((resolve, reject) => {
    const request = https.request({
      host: address, port, path, ca, servername: name, method: form ? "POST" : "GET",
      headers: {
        Host: name,
        Cookie: [...cookies].map((pair) => pair.join("=")).join("; "),
        ...(form && { "Content-Type": "application/x-www-form-urlencoded", "Content-Length": Buffer.byteLength(body), Origin: `https://${name}` }),
      },
    }, resolve);
    request.on("error", reject).end(body);
  });
  for (const cookie of response.headers["set-cookie"] ?? []) {
    assert.match(cookie, /; secure/i);
    const [, key, value] = cookie.match(/^([^=]+)=([^;]*)/);
    cookies.set(key, value);
  }
  let text = "";
  for await (const chunk of response.setEncoding("utf8")) text += chunk;
  if (response.headers.location) return open(new URL(response.headers.location, `https://${name}`).href.replace(`https://${name}`, ""));
  return { status: response.statusCode, text };
};
const fill = async (path, fields) => {
  const { status, text } = await open(path);
  assert.equal(status, 200, `${path}\n${text}`);
  const form = text.match(/<main.*?(<form.*?<\/form>)/s)[1];
  const hidden = [...form.matchAll(/<input[^>]*type="hidden"[^>]*>/g)].map(([input]) =>
    ["name", "value"].map((attribute) => input.match(new RegExp(`${attribute}="([^"]*)"`))?.[1].replaceAll("&amp;", "&") ?? ""));
  return open(form.match(/action="([^"]*)"/)[1], [...hidden, ...Object.entries(fields)]);
};

// The other guide, on the server to watch: step 1, and step 3 until it shows the certificate.
const installAgent = () => {
  docker("network", "connect", `${project}_default`, box);
  const address = docker("inspect", "-f", `{{(index .NetworkSettings.Networks "${project}_default").IPAddress}}`, box);
  const steps = guide("get-started.md").split(/^## /m);
  const commands = [1, 3].flatMap((number) => blocks(steps.find((step) => step.startsWith(`${number}. `))));
  const shown = {};
  for (const [language, code] of commands) {
    if (language !== "bash") break;
    if (/^scp /.test(code)) continue; // the files are there already
    const output = docker("exec", "-u", "you", "-w", "/home/you", box, "bash", "-ec", code.replaceAll("203.0.113.10", address));
    shown[code.trim().split("/").at(-1)] = output;
  }
  return { address: `https://${address}:9443`, token: shown.tokens, certificate: shown["tls.crt"] };
};

const useTheWebApp = async (link) => {
  const password = "correct horse battery";
  const signedIn = await fill(link.replace(`https://${name}`, ""), { "account[password]": password, "account[password_confirmation]": password });
  assert.match(signedIn.text, /No servers yet/);

  const agent = installAgent();
  const fields = { "server[name]": "web-1", "server[url]": agent.address, "server[token]": agent.token };
  const refused = await fill("/servers/new", { ...fields, "server[certificate]": "" });
  assert.match(refused.text, /certificate is not trusted/);
  const added = await fill("/servers/new", { ...fields, "server[certificate]": agent.certificate });
  assert.match(added.text, /web-1/);
  console.log(`First values after ${minutes()}`);

  // The background job reads it too.
  for (const end = Date.now() + 150_000; Number(sql("select count(*) from readings")) < 2; await sleep(2000)) {
    assert.ok(Date.now() < end, `The agent was read only once.\n${compose("logs", "app")}`);
  }
  await checkDashboard();
  const log = compose("logs", "app");
  for (const secret of [agent.token, link.split("=")[1]]) assert.ok(!log.includes(secret), "a secret is in the log");
};

const checkDashboard = async () => {
  const { text } = await open("/dashboard");
  const memory = Number(docker("exec", box, "awk", "/MemTotal/ {print $2}", "/proc/meminfo"));
  for (const value of ["watched-1", "Working", "Ubuntu 24.04", `of ${(memory / 1024 ** 2).toPrecision(3).replace(/\.?0+$/, "")} GiB`]) {
    assert.ok(text.includes(value), `the dashboard does not show ${value}`);
  }
};

for (const [language, original] of blocks(guide("install-web.md"))) {
  const code = original.replaceAll("status.example.com", name);
  if (language === "ini") {
    appendFileSync(`${folder}/.env`, code);
  } else if (code.startsWith("git clone")) {
    run(code.replace(/^git clone .*\n/, "")); // test-install-web.sh made a copy
  } else if (code.startsWith("git pull")) {
    run(code.replace("git pull\n", ""));
    await checkDashboard();
  } else if (code.includes("accounts:admin")) {
    await useTheWebApp(run(code).match(/^https:\S+/m)[0]);
  } else if (code.includes("pg_restore")) {
    sql("delete from servers");
    run(code);
    await checkDashboard();
  } else {
    run(code);
  }
}

// The last command is the one for people with their own proxy.
const answer = await new Promise((resolve, reject) => {
  import("node:http").then(({ get }) => get(`http://${compose("port", "app", "3000")}/session/sign_in`, { headers: { Host: name } }, resolve).on("error", reject));
});
assert.equal(answer.statusCode, 200);
answer.resume();
assert.equal(compose("exec", "-T", "app", "id", "-u"), "1000");
console.log(`The guide works. All of it took ${minutes()}.`);
