import { parseArgs } from "node:util";
import { createMockAgent, scenarios } from "./index.js";

const { values } = parseArgs({
  options: {
    port: { type: "string", default: "9443" },
    token: { type: "string", default: "mock-token" },
    scenario: { type: "string", default: "normal" },
    help: { type: "boolean", default: false },
  },
});

if (values.help) {
  console.log("Usage: npm run mock -- [--port 9443] [--token mock-token] [--scenario normal]\n\nScenarios:");
  for (const [name, description] of Object.entries(scenarios)) console.log(`  ${name.padEnd(18)}${description}`);
} else {
  try {
    const { url } = await createMockAgent({ ...values, port: Number(values.port) });
    console.log(`Mock agent (${values.scenario}) on ${url}`);
    console.log(`Try: curl -H "Authorization: Bearer ${values.token}" ${url}/v1/snapshot`);
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
