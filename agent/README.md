# Hostvitals agent

One program that reports the state of a Linux server over HTTP. It reads from the kernel, runs no other program, and sends nothing on its own.

Made for Ubuntu 22.04 and 24.04 and Debian 12 and 13, on x86-64 and ARM64.

## Install

For a first try, follow [Get started](../docs/get-started.md).

Download the agent, `SHA256SUMS` and `SHA256SUMS.sig` from the [0.1.0 release](https://github.com/arnon-innovation/hostvitals/releases/tag/v0.1.0), and [release-key.pub](../release-key.pub) from this repository. Check that the release was signed with that key, and that the download is complete:

```bash
ssh-keygen -Y verify -f release-key.pub -I hostvitals -n hostvitals-agent -s SHA256SUMS.sig < SHA256SUMS
sha256sum --check --ignore-missing SHA256SUMS
```

The first command must say `Good "hostvitals-agent" signature`, and the second `OK`.

Then, with your version and processor in the file name:

```bash
tar xzf hostvitals-agent-0.1.0-linux-amd64.tar.gz
cd hostvitals-agent-0.1.0-linux-amd64
sudo ./install.sh
```

The installer adds a user, a systemd service, `/usr/local/bin/hostvitals-agent` and `/etc/hostvitals-agent`. It does not touch the firewall. Run a newer `install.sh` to update; your settings and token stay. Run `sudo ./install.sh --uninstall` to remove it.

Try it on the server itself:

```bash
curl -H "Authorization: Bearer $(sudo cat /etc/hostvitals-agent/tokens)" http://127.0.0.1:9443/v1/snapshot
```

## Settings

Edit `/etc/hostvitals-agent/config`, then restart the service. Every setting is also a flag, such as `--listen`.

| Setting | Default | Meaning |
| --- | --- | --- |
| `listen` | `127.0.0.1:9443` | IP address and port. By default only this machine can connect. |
| `tls-cert`, `tls-key` | none | PEM files. Required when other machines can connect. The user `hostvitals-agent` must be able to read them. |
| `allow-insecure` | `false` | Lets other machines connect without TLS. The token can then be read on the way, so use it only behind a VPN or a proxy. |
| `tokens` | `/etc/hostvitals-agent/tokens` | File with one or two tokens, one per line. |

If a setting is wrong the agent does not start, and says what to correct:

```bash
sudo journalctl -u hostvitals-agent -n 5
```

## Change the token

Two tokens can work at once, so nothing has to stop.

1. Add a second token:

   ```bash
   hostvitals-agent --new-token | sudo tee -a /etc/hostvitals-agent/tokens
   ```

2. Load it:

   ```bash
   sudo systemctl reload hostvitals-agent
   ```

3. Give the new token to your apps. Then delete the old line from the file and reload again.

A reload also picks up a renewed certificate. If a file is wrong, the reload fails and the agent keeps using what it had.

## Limits

- Values are read every 5 seconds.
- Each token may make 10 requests a second on average, and 20 at once. After that the answer is 429 with `Retry-After`.
- Network filesystems such as NFS are not listed under `disks`.
- A disk mounted where the user `hostvitals-agent` may not look is listed with `null` values.

## Develop

Requires Go 1.27. The tests read `/proc`-style files from a temporary folder, so they need no special setup.

```bash
go test ./...
```

Build both processors, add the SDK package, and sign the result with an SSH key:

```bash
(cd .. && npm pack -w sdk)
SIGNING_KEY=path/to/ssh-key ./release.sh 0.1.0
```

Then, from the top folder, install that release on every supported system and check it. This needs Docker and takes several minutes:

```bash
npm run test:e2e
```

On an ARM computer Docker emulates x86-64, and Debian 13 for x86-64 is skipped because its systemd does not work that way. Check it in a virtual machine instead:

```bash
./agent/e2e/vm.sh
```
