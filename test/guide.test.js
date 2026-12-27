import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const read = (path) => readFileSync(join(root, path), "utf8");
const code = (path) => read(path).match(/```\w+\n.*?```/gs);

test("both guides have the same commands and code", () => {
  assert.deepEqual(code("docs/get-started.th.md"), code("docs/get-started.md"));
});

test("the guides name the current version", () => {
  const { version } = JSON.parse(read("sdk/package.json"));
  for (const path of ["docs/get-started.md", "docs/get-started.th.md"]) {
    const versions = [...read(path).matchAll(/hostvitals-(?:agent|sdk)-(\d+\.\d+\.\d+)/g)].map((match) => match[1]);
    assert.deepEqual([...new Set(versions)], [version], path);
  }
});

test("links between documents work", () => {
  const documents = ["README.md", "README.th.md", "SECURITY.md", "CHANGELOG.md", "agent/README.md", "sdk/README.md",
    ...readdirSync(join(root, "docs")).filter((name) => name.endsWith(".md")).map((name) => `docs/${name}`)];
  for (const path of documents) {
    for (const [, target] of read(path).matchAll(/\]\((?!https?:|#)([^)#]+)/g)) {
      assert.ok(existsSync(join(root, dirname(path), target)), `${path} links to ${target}`);
    }
  }
});
