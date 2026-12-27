# Hostvitals

[ภาษาไทย](README.th.md)

See the state of your Linux servers: CPU, memory, load, disks, network and I/O. Use the web app, or show the values in your own app.

A small **agent** runs on each server and answers over HTTP. It sends nothing on its own. Choose what reads it:

| | Web app | SDK |
| --- | --- | --- |
| For | Watching your servers in a browser | Showing the values in your own app |
| Gives you | Current values, history of 30 days, reports, and alerts by email | Current values in Node.js |
| Runs on | A server of yours, with Docker | Wherever your app runs |
| Start here | **[Install the web app](docs/install-web.md)** | **[Get started in 5 minutes](docs/get-started.md)** |

You can use both with the same agent. Prometheus can read it too.

With the SDK, reading a server looks like this:

```ts
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({ url: "https://web-1.example.com:9443", token: process.env.HOSTVITALS_TOKEN });
const { cpu, memory, disks } = await server.snapshot();
```

> **Status:** [0.1.0](https://github.com/arnon-innovation/hostvitals/releases/tag/v0.1.0) is the first version of the agent and the SDK. Until 1.0, a new version may change the API. The SDK is not on npm yet, so install it from the release file. The web app is not part of a release: its guide builds it from this repository.

The project started in 2014 as Magnifier, a Rails app. The web app continues it.

| | |
| --- | --- |
| [Web app](docs/web-app.md) | Pages, alerts, settings, development |
| [Agent](agent/README.md) | Install, settings, changing the token |
| [SDK](sdk/README.md) | Every method, option and error |
| [API](api/openapi.yaml) | OpenAPI 3.1, for other languages |
| [Security](SECURITY.md) | Report a problem |
| [Changelog](CHANGELOG.md) | What changed in each version |
| Specifications | Requirements and decisions, in Thai: [agent and SDK](docs/specs/agent-sdk.md), [web app](docs/specs/web-app.md) |

## Develop

The [web app](docs/web-app.md) is a Rails app in the top folder. The agent, the SDK and the API have folders of their own.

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

[Testing the agent](agent/README.md#develop) needs Go, and [the web app](docs/web-app.md#try-it) needs Docker. [Making a release](docs/releasing.md) also needs Docker.

## License

[Apache-2.0](LICENSE)
