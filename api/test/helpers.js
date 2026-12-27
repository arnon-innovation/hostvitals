import { readFileSync } from "node:fs";
import Ajv from "ajv/dist/2020.js";
import addFormats from "ajv-formats";
import { parse } from "yaml";

const read = (path) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");

export const api = parse(read("api/openapi.yaml"));
export const spec = read("docs/specs/agent-sdk.md");

export const resolve = (node) =>
  node.$ref ? node.$ref.slice(2).split("/").reduce((at, key) => at[key], api) : node;

const compile = (document) => {
  const ajv = new Ajv({ strict: false, allErrors: true });
  addFormats(ajv);
  ajv.addSchema(document, "api");
  return (name) => ajv.getSchema(`api#/components/schemas/${name}`);
};

// The contract lets newer agents add fields. The strict copy rejects them, to catch typing mistakes.
const strictApi = structuredClone(api);
(function forbidExtraFields(node) {
  if (node === null || typeof node !== "object") return;
  if (node.type === "object" && node.properties) node.additionalProperties = false;
  Object.values(node).forEach(forbidExtraFields);
})(strictApi.components.schemas);

const schemas = { loose: compile(api), strict: compile(strictApi) };

export function errorsFor(schemaRef, value, mode = "strict") {
  const validate = schemas[mode](schemaRef.$ref.split("/").at(-1));
  return validate(value) ? [] : validate.errors.map((e) => `${e.instancePath} ${e.message}`);
}

/** Rows of the Markdown tables in one numbered section of the spec, as arrays of cells. */
export function specRows(section) {
  const text = spec.split(new RegExp(`^## ${section}\\. `, "m"))[1].split(/^## /m)[0];
  return text
    .split("\n")
    .filter((line) => line.startsWith("| ") && !line.startsWith("| ---"))
    .map((line) => line.slice(2, -2).split(" | "));
}

export const codeNames = (cell) => [...cell.matchAll(/`([^`]+)`/g)].map((match) => match[1]);
