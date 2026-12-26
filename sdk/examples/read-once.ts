import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "https://web-1.example.com:9443",
  token: process.env.HOSTVITALS_TOKEN,
});

const { cpu, memory } = await server.snapshot({ include: ["cpu", "memory"] });
console.log(`CPU ${percent(cpu.usedRatio)}, memory ${percent(memory.usedRatio)}`);

// A value the server cannot report is null, never 0.
function percent(ratio: number | null) {
  return ratio === null ? "unknown" : `${Math.round(ratio * 100)}%`;
}
