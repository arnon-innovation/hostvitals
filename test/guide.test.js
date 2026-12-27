import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const read = (path) => readFileSync(join(root, path), "utf8");
const code = (path) => read(path).match(/```\w+\n.*?```/gs);

// The links to them, as GitHub makes them.
const headings = (path) => [...read(path).matchAll(/^#+ (.+)$/gm)].map(([, text]) =>
  text.toLowerCase().replace(/[^\p{L}\p{M}\p{N}\-_ ]/gu, "").replaceAll(" ", "-"));

test("both languages of a guide have the same commands and code", () => {
  for (const guide of ["get-started", "install-web"]) {
    assert.deepEqual(code(`docs/${guide}.th.md`), code(`docs/${guide}.md`), guide);
  }
});

test("both front pages have the same code", () => {
  assert.deepEqual(code("README.th.md"), code("README.md").slice(0, 1));
});

test("the guides name the current version", () => {
  const { version } = JSON.parse(read("sdk/package.json"));
  for (const path of ["docs/get-started.md", "docs/get-started.th.md"]) {
    const versions = [...read(path).matchAll(/hostvitals-(?:agent|sdk)-(\d+\.\d+\.\d+)/g)].map((match) => match[1]);
    assert.deepEqual([...new Set(versions)], [version], path);
  }
});

test("links between documents work", () => {
  const documents = ["README.md", "README.th.md", "SECURITY.md", "CHANGELOG.md", "agent/README.md", "sdk/README.md", "web/README.md",
    ...readdirSync(join(root, "docs")).filter((name) => name.endsWith(".md")).map((name) => `docs/${name}`)];
  for (const path of documents) {
    for (const [, target, heading] of read(path).matchAll(/\]\((?!https?:)([^)#]*)(?:#([^)]+))?\)/g)) {
      const file = target ? join(dirname(path), target) : path;
      assert.ok(existsSync(join(root, file)), `${path} links to ${target}`);
      if (heading) assert.ok(headings(file).includes(heading), `${path} links to ${target}#${heading}`);
    }
  }
});
