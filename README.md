# Magnifier Agent + SDK

Read the status of a Linux server (CPU, memory, load, disks, network and I/O) from your own app.

> **Status: in development.** The API contract, a mock agent, the agent and the SDK are ready to try. Nothing has been released. "Magnifier" is a working name.

| Part | Location | Status |
| --- | --- | --- |
| Specification (Thai) | [docs/specs/agent-sdk.md](docs/specs/agent-sdk.md) | Approved |
| API contract (OpenAPI 3.1) | [api/openapi.yaml](api/openapi.yaml) | Draft 1 |
| Mock agent | [mock-agent/](mock-agent/) | Ready |
| Agent (Go) | [agent/](agent/) | Works, not released |
| SDK (TypeScript) | [sdk/](sdk/) | Works, not published |

## Try the mock agent

Requires Node.js 24 or later. The mock agent returns sample data, not data from your machine.

```bash
npm install
npm run mock
```

In another terminal:

```bash
curl -H "Authorization: Bearer mock-token" http://127.0.0.1:9443/v1/snapshot
```

To see how an app copes when something goes wrong, start it with a scenario such as `--scenario hang`. List them all with:

```bash
npm run mock -- --help
```

## Changing the API

`api/openapi.yaml` is the source of truth. The mock agent reads its data from that file, and the SDK's types are generated from it. The tests fail if any of them disagrees with it.

```bash
npm run generate -w sdk
npm test
npm run test:sdk
```

To test the SDK against the real agent on Node.js 24 and 26, build a release as [agent/README.md](agent/README.md) describes, start Docker, and run:

```bash
npm run test:sdk:e2e
```

## License

[Apache-2.0](LICENSE)
