# Hostvitals web app

Shows the state of your Linux servers in a browser. It started in 2014 as Magnifier, and is being moved to the [Hostvitals agent](../agent/README.md) step by step, as [the plan](../docs/specs/web-app.md) describes (in Thai).

**So far you can only sign in.** Servers, graphs and alerts come in the next steps, so do not use it on a public server yet.

## Try it

You need Docker. In this folder:

```bash
docker compose up
```

Wait for `Listening on http://0.0.0.0:3000`. In a second terminal, create your account and open the link it prints:

```bash
docker compose exec app bin/rails "accounts:admin[you@example.com]"
```

There is no sign-up page. Whoever can add a server decides where this app connects, so an administrator creates the accounts. The same command makes a new link if you lose your password.

While you develop, emails are not sent. They are written to `tmp/mails`.

## Test

```bash
docker compose run --rm -e RAILS_ENV=test app sh -c "bundle install && bin/rails db:prepare && bin/rails test"
```

Check the style, the code and the gems for known problems:

```bash
docker compose run --rm app sh -c "bin/rubocop && bin/brakeman -q --no-pager && bin/bundler-audit && bin/importmap audit"
```

The five old screens in `app/views/accounts` (`index`, `dashboard`, `report`, `setting` and `nav`) are not used yet. They are kept as the source for the new pages.

## Settings

All of them are environment variables. No secret belongs in this repository.

| Variable | Needed | Meaning |
| --- | --- | --- |
| `SECRET_KEY_BASE` | in production | Signs cookies and password links. Make one with `bin/rails secret`. |
| `DATABASE_URL` | in production | Address of the PostgreSQL database. |
| `APP_HOST` | in production | Host name of this app, such as `status.example.com`. Other names are refused. |
| `SMTP_URL` | for email | Such as `smtp://user:password@mail.example.com:587`. Without it, no email is sent. |
| `MAIL_FROM` | for email | Sender of the emails. |

The app expects HTTPS in production, usually from a proxy in front of it.
