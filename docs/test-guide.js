// Runs every command and program in the guide, in order. Started by test-guide.sh, inside a container.

import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { networkInterfaces } from "node:os";

const began = performance.now();
const address = Object.values(networkInterfaces()).flat().find(({ family, internal }) => family === "IPv4" && !internal).address;
const blocks = [...readFileSync("/guide.md", "utf8").matchAll(/```(\w+)\n(.*?)```/gs)];
const outputs = [];
let folder = process.cwd();
let token;

const run = (script) => {
  // Remember the folder, as the reader's terminal does.
  const { stdout, stderr, status } = spawnSync("bash", ["-ec", `${script}\npwd >/tmp/folder`], { cwd: folder, encoding: "utf8" });
  assert.equal(status, 0, `${script}\n${stdout}${stderr}`);
  folder = readFileSync("/tmp/folder", "utf8").trim();
  outputs.push(stdout);
  return stdout;
};

let programs = 0;
let prometheus;
for (const [, language, original] of blocks) {
  const text = original.replaceAll("203.0.113.10", address);
  if (language === "bash") {
    if (/^(ssh|scp) /.test(text)) continue; // the test runs on the server itself
    const output = run(text);
    if (text.includes("hostvitals-agent/tokens")) token = output.trim();
    if (text.includes("tls.crt\n") && text.startsWith("sudo cat")) writeFileSync(`${folder}/tls.crt`, output);
  } else if (language === "ini") {
    writeFileSync(`${folder}/.env`, text.replace("paste-your-token-here", token));
  } else if (language === "js" && programs++ === 0) {
    writeFileSync(`${folder}/demo.mjs`, text); // the guide runs it
  } else if (language === "js") {
    writeFileSync(`${folder}/remote.mjs`, text);
  } else if (language === "yaml") {
    prometheus = text;
  }
}
assert.match(outputs[0], /linux-\w+\.tar\.gz: OK/);
assert.match(outputs.at(-1), /hostname: '\w+'/);
assert.ok(outputs.some((output) => /^\w+: CPU (unknown|\d+%), memory \d+%\n$/.test(output)), outputs.join("---\n"));
console.log(`Guide: ok, ${Math.round((performance.now() - began) / 1000)} s of commands`);

// Prometheus reads an agent without a certificate, as in the example.
execFileSync("sudo", ["sed", "-i", "s/^listen .*/listen = 127.0.0.1:9443/; s/^tls-/#tls-/", "/etc/hostvitals-agent/config"]);
execFileSync("sudo", ["systemctl", "restart", "hostvitals-agent"]);
mkdirSync("/tmp/guide");
writeFileSync("/tmp/guide/prometheus.yml", `global:\n  scrape_interval: 1s\n${prometheus}`);
