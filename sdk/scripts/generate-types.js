// Writes src/types.ts from api/openapi.yaml, so the SDK cannot drift from the contract.
// It knows only the parts of JSON Schema that file uses, and stops at anything else.

import { readFileSync, writeFileSync } from "node:fs";
import { parse } from "yaml";

const { schemas } = parse(readFileSync(new URL("../../api/openapi.yaml", import.meta.url), "utf8")).components;
const primitives = { string: "string", integer: "number", number: "number", null: "null" };

function toType(schema) {
  if (schema.$ref) {
    const name = schema.$ref.split("/").at(-1);
    // Bytes, Rate and Ratio read better as plain numbers.
    return schemas[name].properties || schemas[name].enum ? name : toType(schemas[name]);
  }
  if (schema.const !== undefined) return JSON.stringify(schema.const);
  if (schema.enum) return schema.enum.map((value) => JSON.stringify(value)).join(" | ");
  return [schema.type].flat().map((type) => {
    if (type === "array") return `${toType(schema.items)}[]`;
    if (type === "object") return toObject(schema);
    if (primitives[type]) return primitives[type];
    throw new Error(`generate-types.js does not know the type ${type}`);
  }).join(" | ");
}

function toObject({ properties, required = [] }) {
  const lines = Object.entries(properties).map(([name, property]) =>
    `${comment(property)}${name}${required.includes(name) ? "" : "?"}: ${toType(property)};\n`);
  return `{\n${lines.join("").replace(/^(?=.)/gm, "  ")}}`;
}

const comment = ({ description }) => (description ? `/** ${description.trim()} */\n` : "");

export function generate() {
  const types = Object.entries(schemas)
    .filter(([name, schema]) => (schema.properties || schema.enum) && name !== "Health" && name !== "Error")
    .map(([name, schema]) => `${comment(schema)}export type ${name} = ${toType(schema)};\n`);
  return `// Generated from api/openapi.yaml by "npm run generate". Do not edit.\n\n${types.join("\n")}`;
}

if (import.meta.main) writeFileSync(new URL("../src/types.ts", import.meta.url), generate());
