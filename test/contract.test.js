// Checks that the OpenAPI file is valid and that the spec says the same thing.

import assert from "node:assert/strict";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { Validator } from "@seriousme/openapi-schema-validator";
import { api, codeNames, errorsFor, resolve, spec, specRows } from "./helpers.js";

const operations = Object.entries(api.paths).map(([path, item]) => [path, item.get]);

test("the OpenAPI file is valid", async () => {
  const result = await new Validator().validate(fileURLToPath(new URL("../api/openapi.yaml", import.meta.url)));
  assert.deepEqual(result.errors ?? [], []);
  assert.equal(result.valid, true);
});

test("every JSON response has an example that matches its schema", () => {
  const responses = [
    ...operations.flatMap(([path, get]) =>
      Object.entries(get.responses).map(([status, response]) => [`${path} ${status}`, resolve(response)]),
    ),
    ...Object.entries(api.components.responses),
  ];
  let checked = 0;
  for (const [name, { content }] of responses) {
    const json = content["application/json"];
    if (!json) continue;
    assert.ok(json.example, `${name} has no example`);
    assert.deepEqual(errorsFor(json.schema, json.example), [], name);
    checked++;
  }
  assert.ok(checked >= 9);
});

test("the JSON examples in the spec equal the OpenAPI examples", () => {
  const blocks = [...spec.matchAll(/```json\n(.*?)```/gs)].map((match) => JSON.parse(match[1]));
  assert.equal(blocks.length, 2);
  assert.deepEqual(blocks[0], api.paths["/v1/snapshot"].get.responses["200"].content["application/json"].example);
  assert.deepEqual(blocks[1], api.components.responses.Unauthorized.content["application/json"].example);
});

test("the spec lists the same groups and values", () => {
  const fromSpec = specRows(4).slice(1).map(([group, values]) => [codeNames(group)[0].replace("[]", ""), codeNames(values).sort()]);
  const { properties } = api.components.schemas.Snapshot;
  const fromApi = api.components.schemas.Group.enum.map((group) => {
    const schema = properties[group].items ?? properties[group];
    return [group, Object.keys(resolve(schema).properties).sort()];
  });
  assert.deepEqual(fromSpec, fromApi);
});

test("every value is required and measurements may be null", () => {
  const measured = new Set(["integer", "number"]);
  for (const name of ["Cpu", "Memory", "Load", "Disk", "NetworkInterface", "IoDevice", "Info"]) {
    const schema = api.components.schemas[name];
    assert.deepEqual([...schema.required].sort(), Object.keys(schema.properties).sort(), name);
    for (const [field, property] of Object.entries(schema.properties)) {
      const types = [resolve(property).type].flat();
      if (types.some((type) => measured.has(type))) assert.ok(types.includes("null"), `${name}.${field}`);
    }
  }
});

test("the spec lists the same endpoints and says which need a token", () => {
  const fromSpec = specRows(5).filter(([cell]) => cell.startsWith("`GET ")).map(([endpoint, needsToken]) => [
    codeNames(endpoint)[0].replace("GET ", ""),
    needsToken === "ใช่",
  ]);
  const fromApi = operations.map(([path, get]) => [path, (get.security ?? api.security).length > 0]);
  assert.deepEqual(fromSpec, fromApi);
});

test("the spec lists the same error codes", () => {
  const fromSpec = specRows(5).filter(([cell]) => /^\d{3}$/.test(cell)).map(([, code]) => codeNames(code)[0]);
  const fromApi = Object.values(api.components.responses).map((r) => r.content["application/json"].example.error.code);
  assert.deepEqual(fromSpec, fromApi);
});
