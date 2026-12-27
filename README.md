# Hostvitals

[ภาษาไทย](README.th.md)

Show the state of your Linux servers in your own app: CPU, memory, load, disks, network and I/O.

```ts
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({ url: "https://web-1.example.com:9443", token: process.env.HOSTVITALS_TOKEN });
const { cpu, memory, disks } = await server.snapshot();
```

A small **agent** runs on each server and answers over HTTP. The **SDK** reads it from Node.js. There is no central server and no account, and the agent sends nothing on its own. Prometheus can read it too.

It reports only current values. For history, graphs and alerts, use a monitoring system such as Prometheus or Netdata.

> **Status:** [0.1.0](https://github.com/arnon-innovation/magnifier/releases/tag/v0.1.0) is the first version. Until 1.0, a new version may change the API. The SDK is not on npm yet, so install it from the release file.

**[Get started in 5 minutes](docs/get-started.md)**

| | |
| --- | --- |
| [Agent](agent/README.md) | Install, settings, changing the token |
| [SDK](sdk/README.md) | Every method, option and error |
| [API](api/openapi.yaml) | OpenAPI 3.1, for other languages |
| [Security](SECURITY.md) | Report a problem |
| [Changelog](CHANGELOG.md) | What changed in each version |
| [Specification](docs/specs/agent-sdk.md) | Requirements and decisions, in Thai |

## Develop

Requires Node.js 24 or later. The mock agent returns sample data, so you can build an app without a server:

```bash
npm install
npm run mock
```

In another terminal:

```bash
curl -H "Authorization: Bearer mock-token" http://127.0.0.1:9443/v1/snapshot
```

To see how an app copes when something goes wrong, start it with a scenario such as `--scenario hang`. List them all with `npm run mock -- --help`.

`api/openapi.yaml` is the source of truth. The mock agent reads its data from that file, and the SDK's types are generated from it. The tests fail if any of them disagrees with it.

```bash
npm run generate -w sdk
npm test
npm run test:sdk
```

[Testing the agent](agent/README.md#develop) needs Go. [Making a release](docs/releasing.md) also needs Docker.

## License

[Apache-2.0](LICENSE)
