# Hostvitals web app

Shows the state of your Linux servers in a browser. It started in 2014 as Magnifier, and is being moved to the [Hostvitals agent](../agent/README.md) step by step, as [the plan](../docs/specs/web-app.md) describes (in Thai).

| Page | Shows |
| --- | --- |
| Index | Every server at a glance: CPU, memory, the fullest disk, and what is wrong when one cannot be read |
| Dashboard | Every value of one server, and charts of the last hour, 24 hours, 7 days or 30 days |
| Reports | A summary of 24 hours, 7 days or 30 days, laid out for printing or saving as PDF |
| Setting | Your servers and your account. Administrators also add accounts here |

**The alerts and the cleaning up of old values come in the next steps**, so do not use it on a public server yet.

## Try it

You need Docker. In this folder:

```bash
docker compose up
```

Wait for `Listening on http://0.0.0.0:3000`. In a second terminal, create your account and open the link it prints:

```bash
docker compose exec app bin/rails "accounts:admin[you@example.com]"
```

There is no sign-up page. Whoever can add a server decides where this app connects, so an administrator adds the accounts of other people on the Setting page. Each account sees only its own servers. The command above makes a new link if you lose your password.

Without a Linux server at hand, use the mock agent. Run `npm ci` once in the top folder, and start the app with:

```bash
docker compose --profile mock up
```

Then add a server with the address `http://127.0.0.1:9443` and the token `mock-token`.

While you develop, emails are not sent. They are written to `tmp/mails`.

## Test

```bash
docker compose run --rm -e RAILS_ENV=test app sh -c "bundle install && bin/rails db:prepare && bin/rails test"
```

Test against the real agent too. This needs a [release](../agent/README.md#develop) in `agent/dist`:

```bash
test/e2e.sh
```

Check the style, the code and the gems for known problems:

```bash
docker compose run --rm app sh -c "bin/rubocop && bin/brakeman -q --no-pager && bin/bundler-audit && bin/importmap audit"
```

## How it reads the servers

Every minute [Solid Queue](https://github.com/rails/solid_queue) starts one job for each server, so a slow server holds up no other. It keeps its work in the same PostgreSQL database. [`AgentClient`](lib/agent_client.rb) talks to the agent:

- It only uses `https://` and always checks the certificate. The one exception is an agent on the same machine.
- It takes at most 5 seconds and 1 MB for an answer, and does not follow redirects.
- It keeps only the values that [the API](../api/openapi.yaml) describes. What the agent does not know stays `null`.

The Index and Dashboard pages load again every minute. What is not known is shown as "No data" or as a gap in the chart, never as 0. Times are in the time zone of the browser.

Tokens are encrypted in the database. They are not in the log, and no page shows them.

## Settings

All of them are environment variables. No secret belongs in this repository.

| Variable | Needed | Meaning |
| --- | --- | --- |
| `SECRET_KEY_BASE` | in production | Signs cookies and password links, and encrypts the tokens of the agents. Make one with `bin/rails secret` and keep a copy: if it changes, everyone has to type the tokens again. |
| `DATABASE_URL` | in production | Address of the PostgreSQL database. |
| `APP_HOST` | in production | Host name of this app, such as `status.example.com`. Other names are refused. |
| `SMTP_URL` | for email | Such as `smtp://user:password@mail.example.com:587`. Without it, no email is sent. |
| `MAIL_FROM` | for email | Sender of the emails. |
| `READ_IN_PUMA` | no | Set it to `1` to read the agents from the web server's own process. Without it, run `bin/jobs` next to the web server, or nothing is read. |

The app expects HTTPS in production, usually from a proxy in front of it.
