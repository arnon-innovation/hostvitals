# Hostvitals SDK

Read the state of your Linux servers from Node.js. Each server runs the [Hostvitals agent](../agent/README.md).

Requires Node.js 24 or later. It has no other dependencies.

New here? [Get started](../docs/get-started.md) installs the agent and reads the first values in about 5 minutes.

Use it on a server only. In a browser, visitors could see the token.

## Read once

```ts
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
```

Leave out `include` to read every group: `cpu`, `memory`, `load`, `disks`, `network` and `io`. Sizes are bytes and ratios go from 0 to 1.

`server.info()` returns the host name, Linux version, uptime and agent version.

## Keep reading

```ts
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
```

The agent has new values every 5 seconds, so a shorter interval returns the same ones. The loop ends when the signal is aborted. Requests never overlap.

If the server cannot be reached for a while, `onError` is called and watching goes on. If the token is wrong, or trying again would not help for another reason, the loop throws.

## Handle errors

```ts
import { ApiError, AuthError, ConnectionError, HostvitalsClient, TimeoutError } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "https://web-1.example.com:9443",
  token: process.env.HOSTVITALS_TOKEN,
});

try {
  const info = await server.info();
  console.log(`${info.hostname} runs ${info.os}`);
} catch (error) {
  if (error instanceof AuthError) console.error("Check the token.");
  else if (error instanceof ConnectionError) console.error("Is the agent running?", error.message);
  else if (error instanceof TimeoutError) console.error("The server is too slow to answer.");
  else if (error instanceof ApiError) console.error(error.status, error.code);
  else throw error;
}
```

| Error | Meaning | Tried again |
| --- | --- | --- |
| `AuthError` | The token is wrong. | No |
| `ConnectionError` | The agent cannot be reached, or its certificate is not trusted. | Yes |
| `TimeoutError` | There was no answer in time. | Yes |
| `ApiError` | The agent, or a proxy, answered with an error. See `status` and `code`. | Only 429 and 5xx |

All of them extend `AgentError`, and no message contains the token. A failed request is tried up to 2 more times before the error reaches you. If the agent says how long to wait, the client waits that long, or gives up at once when it is more than 30 seconds.

## Options

| Option | Default | Meaning |
| --- | --- | --- |
| `url` | required | Address of the agent. It may include a path, for an agent behind a proxy. |
| `token` | required | Token of the agent. |
| `timeoutMs` | 5,000 | Time allowed for each try. With 2 more tries, a server that never answers takes about 16 seconds to fail. |
| `ca` | public authorities | Certificates to trust instead, in PEM format, for your own certificate authority. |

Certificates are always checked, and there is no option to turn that off. With `http://` the token can be read on the way, so use it only on the same machine or inside a VPN.

Every method also takes a `signal` to cancel it.
