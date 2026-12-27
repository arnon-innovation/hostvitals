import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "https://web-1.example.com:9443",
  token: process.env.HOSTVITALS_TOKEN,
});

const stop = new AbortController();
process.once("SIGINT", () => stop.abort());

for await (const { collectedAt, load } of server.watch({
  intervalMs: 10_000,
  signal: stop.signal,
  onError: (error) => console.error(error.message),
})) {
  console.log(collectedAt, load.avg1);
}
