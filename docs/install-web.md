# Install the web app

[ภาษาไทย](install-web.th.md)

See the state of all your Linux servers in a browser, with history, reports and alerts by email.

You need:

- a server for the web app, with [Docker](https://docs.docker.com/engine/install/), Git and OpenSSL. Its ports 80 and 443 must be open and free
- a domain name that leads to that server, such as `status.example.com`
- one or more servers to watch, with Ubuntu 22.04 or 24.04, or Debian 12 or 13. The web app's own server can be one of them

## 1. Get the web app

On the server for the web app:

```bash
git clone https://github.com/arnon-innovation/hostvitals.git
cd hostvitals/web/deploy
```

## 2. Choose the settings

This makes the file `.env` with two new secrets. Put your own domain name in it:

```bash
cat >.env <<END
APP_HOST=status.example.com
SECRET_KEY_BASE=$(openssl rand -hex 64)
POSTGRES_PASSWORD=$(openssl rand -hex 32)
END
chmod 600 .env
```

Keep a copy of `.env` in a safe place, such as a password manager. Without its `SECRET_KEY_BASE` you would have to type the token of every server again.

For alerts and forgotten passwords, the web app needs a mail server. Add these two lines to `.env` with your own values. You can also do it later, and repeat step 3.

```ini
SMTP_URL='smtp://user:password@mail.example.com:587'
MAIL_FROM='hostvitals@example.com'
```

The mail server must offer STARTTLS, which is usual on port 587. Port 465 does not work. In the user name and the password, write special characters as in a web address, such as `%40` for `@`.

## 3. Start it

The first time takes a few minutes:

```bash
docker compose up -d --build --wait
```

Create your account:

```bash
docker compose exec app bin/rails "accounts:admin[you@example.com]"
```

Open the link that it prints, and choose a password. You are now signed in at `https://status.example.com`.

## 4. Add a server

On each server that you want to watch, install the agent and give it a certificate. The other guide says how: do [step 1](get-started.md#1-install-the-agent), skip step 2, and do [step 3](get-started.md#3-connect-from-another-machine) until it shows the certificate. The web app always needs a certificate, also when the agent is on its own server.

Let only the web app's server reach port 9443 in the firewall.

In the web app, choose **Add server** and fill in:

| Field | Value |
| --- | --- |
| Name | Any name you like |
| Address | `https://`, the IP address in the certificate, and `:9443`. For example `https://203.0.113.10:9443` |
| Token | What `sudo cat /etc/hostvitals-agent/tokens` shows on that server |
| Certificate | What `sudo cat /etc/hostvitals-agent/tls.crt` shows on that server. Leave it empty if the certificate comes from a public authority |

The web app connects at once, and says what is wrong if it cannot. The charts begin to fill after a few minutes.

The Setting page shows where alerts go. To test the email, sign out and choose **Forgot your password?**

## Back up

A backup holds the accounts, the servers and 30 days of values:

```bash
docker compose exec -T db pg_dump -U postgres -Fc hostvitals >hostvitals.dump
```

Copy it to another machine, and keep it apart from `.env`: together they give access to every agent.

To restore a backup, on this server or on a new one with the same `.env`:

```bash
docker compose stop app
docker compose up -d --wait db
docker compose exec -T db pg_restore -U postgres -d hostvitals --clean --if-exists <hostvitals.dump
docker compose up -d --wait
```

## Update

Make a backup first. Then, in the folder `hostvitals/web/deploy`:

```bash
git pull
docker compose up -d --build --wait
```

## Use your own proxy

If this server already runs a web server such as nginx, start the app without the part that answers on ports 80 and 443:

```bash
docker compose up -d --build --wait app
```

Then send `https://status.example.com` to `http://127.0.0.1:3000`. The proxy must pass on the `Host` header, set `X-Forwarded-For` to the address of the visitor, and send people from HTTP to HTTPS.

## When something goes wrong

| You see | What to do |
| --- | --- |
| `is missing in .env` | Do step 2 again, in the folder `hostvitals/web/deploy`. |
| `port is already allocated` or `address already in use` | Another program uses port 80 or 443. Stop it, or [use it as the proxy](#use-your-own-proxy). |
| The browser says that the connection is not secure | The certificate could not be made. Check that the domain name leads to this server and that ports 80 and 443 are open, and read `docker compose logs https`. |
| `Blocked hosts` or an empty page with error 403 | The name in the browser is not the one in `APP_HOST`. |
| The link for the password is no longer valid | It works once, for 6 hours. Create a new one with the command in step 3. |
| "No answer within 5 seconds" when you add a server | The firewall of that server does not let the web app through on port 9443. |
| No email arrives | Read `docker compose logs app`. The app tries again for about 4 hours. |
| Anything else | `docker compose ps` shows what is not running, and `docker compose logs` why. |

If the web app itself stops, it cannot send alerts. Let another service watch `https://status.example.com/up`.

To remove the web app with all its data, run `docker compose down --volumes`. For how it works, see [its manual](../web/README.md).
