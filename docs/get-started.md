# Get started

[ภาษาไทย](get-started.th.md)

Show the state of a Linux server in your own Node.js app. The first two steps take about 5 minutes.

You need:

- a server with Ubuntu 22.04 or 24.04, or Debian 12 or 13, where you can use `sudo`
- Node.js 24 or later, on the server or on your own computer
- these files from the [0.1.0 release](https://github.com/arnon-innovation/hostvitals/releases/tag/v0.1.0): `SHA256SUMS`, `hostvitals-sdk-0.1.0.tgz`, and the `hostvitals-agent` file for your server: `amd64` for Intel and AMD processors, `arm64` for ARM

## 1. Install the agent

Copy the checksums and the agent to the server:

```bash
scp SHA256SUMS hostvitals-agent-0.1.0-linux-*.tar.gz you@your-server:
```

Log in to the server and check the download:

```bash
sha256sum --check --ignore-missing SHA256SUMS
```

It must say `OK`. Then install the agent:

```bash
tar xzf hostvitals-agent-0.1.0-linux-$(dpkg --print-architecture).tar.gz
sudo ./hostvitals-agent-0.1.0-linux-*/install.sh
```

Show the token that was made for this server. You need it in the next step. Keep it as safe as a password.

```bash
sudo cat /etc/hostvitals-agent/tokens
```

## 2. Read the first values

For now the agent accepts connections only from the server itself. If you use Node.js on your own computer, open a tunnel to the server and leave it running. Do the rest of this step in a second terminal.

```bash
ssh -N -L 9443:127.0.0.1:9443 you@your-server
```

In the folder that holds `hostvitals-sdk-0.1.0.tgz`, make a small app:

```bash
mkdir hostvitals-demo
cd hostvitals-demo
npm init -y
npm install ../hostvitals-sdk-0.1.0.tgz
```

Create the file `.env` with your token in it. Never commit this file.

```ini
HOSTVITALS_TOKEN=paste-your-token-here
```

Create the file `demo.mjs`:

```js
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "http://127.0.0.1:9443",
  token: process.env.HOSTVITALS_TOKEN,
});

const { hostname } = await server.info();
const { cpu, memory } = await server.snapshot({ include: ["cpu", "memory"] });
console.log(`${hostname}: CPU ${percent(cpu.usedRatio)}, memory ${percent(memory.usedRatio)}`);

// A value the server cannot report is null, never 0.
function percent(ratio) {
  return ratio === null ? "unknown" : `${Math.round(ratio * 100)}%`;
}
```

Run it:

```bash
node --env-file=.env demo.mjs
```

You see something like `web-1: CPU 3%, memory 41%`. If CPU is `unknown`, the agent has just started. Try again after 5 seconds.

Next, see [what else the SDK can do](../sdk/README.md): keep reading, handle errors, and cancel.

## 3. Connect from another machine

When your app runs on another machine, the agent needs a certificate, so that nobody on the way can read the token. If you already have one for the server's name, use it and skip the first command.

On the server, make a certificate that is valid for one year. Replace `203.0.113.10` with the IP address your app will use:

```bash
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=hostvitals" -addext "subjectAltName=IP:203.0.113.10" -keyout /etc/hostvitals-agent/tls.key -out /etc/hostvitals-agent/tls.crt
```

Let the agent read the key, accept other machines and use the certificate. From now on it answers only to `https://`, so `demo.mjs` from step 2 stops working:

```bash
sudo chgrp hostvitals-agent /etc/hostvitals-agent/tls.key
sudo chmod 640 /etc/hostvitals-agent/tls.key
sudo sed -i 's/^listen .*/listen = 0.0.0.0:9443/; s/^#tls-/tls-/' /etc/hostvitals-agent/config
sudo systemctl restart hostvitals-agent
```

The installer does not touch your firewall. Open TCP port 9443 yourself, only for the machine that runs your app.

Show the certificate and save it as `tls.crt` in the `hostvitals-demo` folder. It is not secret. The key is, and it stays on the server.

```bash
sudo cat /etc/hostvitals-agent/tls.crt
```

In the same folder, create `remote.mjs`. It uses the new address and trusts that certificate:

```js
import { readFileSync } from "node:fs";
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "https://203.0.113.10:9443",
  token: process.env.HOSTVITALS_TOKEN,
  ca: readFileSync("tls.crt", "utf8"),
});

console.log(await server.info());
```

Run it:

```bash
node --env-file=.env remote.mjs
```

It shows the name and version of your server. With a certificate from a public authority, leave out `ca`. To renew a certificate, replace the files and run `sudo systemctl reload hostvitals-agent`.

## Use it with Prometheus

Prometheus can read the agent directly at `/metrics`. Put the token in a file that Prometheus can read, and add this to `prometheus.yml`:

```yaml
scrape_configs:
  - job_name: hostvitals
    authorization:
      credentials_file: /etc/prometheus/hostvitals-token
    static_configs:
      - targets: ["127.0.0.1:9443"]
```

For an agent with a certificate, also set `scheme: https`, and `tls_config` with `ca_file` if you made the certificate yourself.

## When something goes wrong

| You see | What to do |
| --- | --- |
| `ConnectionError` with `ECONNREFUSED` | The agent is not running, or the tunnel is closed. On the server, run `sudo systemctl status hostvitals-agent`. |
| `ConnectionError` about a certificate | Check that `ca` holds the server's `tls.crt`, and that the address in `url` is the one in the certificate. |
| `ApiError` with "does not look like an agent" | If the agent has a certificate, `url` must start with `https://`. Otherwise, another program is answering at that address. |
| `TimeoutError` | A firewall is probably blocking port 9443. |
| `AuthError` | Copy the token again, without spaces. Each server has its own. |
| `ApiError` with `rate_limited` | More than 10 requests a second are using the same token. The SDK already waited and tried again. |
| The agent does not start | It says why: `sudo journalctl -u hostvitals-agent -n 5` |
| A value is `null` | The server does not have it, or the agent has just started. The other values still work. |

To remove the agent, run `sudo ./install.sh --uninstall` in the folder you unpacked. For settings and changing the token, see the [agent's manual](../agent/README.md).
