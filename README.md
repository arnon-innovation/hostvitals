# Magnifier

A self-hosted web dashboard for monitoring Linux servers. A small agent runs on each server and reports CPU, memory, disk, network, I/O and load. A Rails app collects those numbers and shows them per account.

> **Status: legacy, not usable as is.** The code dates from 2014–2017 (Ruby 2.4, Rails 5.0). It installs and its database loads, but every web page except the Sidekiq screen returns an error until the [known issues](#known-issues) are fixed. Last checked in December 2026.

## How it works

```
Linux server                        Magnifier
┌──────────────────┐   HTTP :1337   ┌──────────────────┐
│ agent            │ ◄───────────── │ Sidekiq workers  │
│ (Flask + shell)  │ ─── JSON ────► │                  │
└──────────────────┘                └────────┬─────────┘
                                             ▼
                                    PostgreSQL (latest values)
                                    Redis (history for graphs)
                                             ▼
                                    Rails JSON API ► AngularJS UI
```

| Part | Location | Role |
| --- | --- | --- |
| Agent | `public/script/` (also packed as `public/script.zip`) | Runs shell scripts and returns the results as JSON |
| Workers | `app/worker/` | Fetch data from each agent and store it |
| Web app | `app/controllers/`, `app/views/accounts/` | Sign-in, settings and JSON API |
| UI | `app/assets/javascripts/accounts/` | Index, Dashboard, Reports and Setting screens |

### Workers

| Worker | Collects |
| --- | --- |
| `EasyWorker` | OS, hostname, uptime, server time |
| `HardWorker` | CPU, memory, load average, bandwidth, I/O |
| `MiddleWorker` | ARP cache, disk partitions |
| `CheckdataWorker` | Emails the account when the `/` partition is at least 80% full |
| `PingWorker` | Checks that the server answers a ping |

No schedule is configured. Adding a server queues `EasyWorker` once; the other workers run only when you start them yourself.

## Requirements

- Ruby 2.4.1 and Bundler 1.x
- PostgreSQL (checked with 9.6)
- Redis on `127.0.0.1:6379` (checked with 3.2)
- Node.js, for compiling assets (checked with 8.17)

Ruby 2.4 is hard to install on current systems, so the steps below use Docker.

## Setup with Docker

Run these from the repository root. The app expects Redis on `127.0.0.1`, so the three containers share one network.

1. Start Redis, PostgreSQL and a Ruby container:

   ```bash
   docker run -d --name magnifier-redis -p 127.0.0.1:3000:3000 redis:3.2-alpine
   docker run -d --name magnifier-db --network container:magnifier-redis -e POSTGRES_USER=magnifier -e POSTGRES_HOST_AUTH_METHOD=trust postgres:9.6-alpine
   docker run -d --name magnifier-app --network container:magnifier-redis -e DATABASE_URL=postgresql://magnifier@127.0.0.1/magnifier_test -e RAILS_ENV=test -w /app ruby:2.4.1 sleep infinity
   docker cp . magnifier-app:/app
   ```

2. Install Node.js and the gems. The `git config` line is needed because `Gemfile.lock` uses `git://` addresses, which GitHub no longer serves:

   ```bash
   docker exec magnifier-app bash -c 'curl -fsSL "https://nodejs.org/dist/v8.17.0/node-v8.17.0-linux-$(uname -m | sed "s/x86_64/x64/;s/aarch64/arm64/").tar.gz" | tar xz -C /usr/local --strip-components=1'
   docker exec magnifier-app git config --global url."https://github.com/".insteadOf git://github.com/
   docker exec magnifier-app bundle install --jobs 4
   ```

3. Create the database and run the specs:

   ```bash
   docker exec magnifier-app bundle exec rake db:create db:schema:load
   docker exec magnifier-app bundle exec rspec
   ```

   Expect `8 examples, 0 failures, 8 pending`. All eight are empty placeholders, so a pass shows only that the app loads.

4. Create a development database, then start the web server on <http://localhost:3000> and Sidekiq:

   ```bash
   docker exec magnifier-db createdb -U magnifier magnifier_development
   docker exec -e RAILS_ENV=development -e DATABASE_URL=postgresql://magnifier@127.0.0.1/magnifier_development magnifier-app bundle exec rake db:migrate
   docker exec -d -e RAILS_ENV=development -e DATABASE_URL=postgresql://magnifier@127.0.0.1/magnifier_development magnifier-app bundle exec puma -b tcp://0.0.0.0:3000
   docker exec -d -e RAILS_ENV=development -e DATABASE_URL=postgresql://magnifier@127.0.0.1/magnifier_development magnifier-app bundle exec sidekiq
   ```

To remove everything:

```bash
docker rm -f -v magnifier-app magnifier-db magnifier-redis
```

## Setting up an agent

The agent needs Python 2, Flask, `lsb_release` and `arp`. It was checked on Ubuntu 16.04.

1. Install the packages: `apt-get install python-flask lsb-release net-tools`
2. Copy `public/script/` to the server.
3. In `hello.py`, change `port=9999` to `port=1337`, the port the workers call.
4. Make the scripts executable with `chmod +x shell/*.sh`, then run `python hello.py` from inside that folder.

The one-line installer shown on the Setting screen (`get.ohmpieng.io`) no longer exists.

## Known issues

### Stops the app from working

| Problem | Cause | Location |
| --- | --- | --- |
| Every page returns 500 | `*.css` is precompiled, which includes Bootstrap partials that cannot compile alone | `config/initializers/assets.rb` |
| All signed-in pages return 500 | `verify_account!` is called but was removed in the Rails 5 upgrade | `app/controllers/application_controller.rb` |
| Signed-in screens are blank | `caches_page` is no longer part of Rails, so the templates return 404 | `app/controllers/pages_controller.rb` |
| The server stops responding | Each open screen holds a server thread and does not release it when closed | `app/controllers/events_controller.rb` |
| Sign-up returns 500 | No `default_url_options` host is set for the confirmation email | `config/environments/` |
| Production does not start | The `caches_page` call above, and unfinished Facebook and Instagram workers | `app/workers/` |
| Production assets do not compile | Invalid selector `::not(` | `app/assets/stylesheets/greetings.css` |

With these worked around in a test copy, sign-in and the Index, Dashboard and Setting screens showed live data from an agent.

### Wrong or missing data

- `EasyWorker` fails on every run because it calls a class method as an instance method.
- `HardWorker` stops when a server does not report every expected memory field, as on ARM.
- The disk gauge always shows 50%, and the Reports screen shows sample data.
- Bandwidth TX and RX are swapped, and disk usage percent is never saved.
- Icons do not display.

PDF export has not been checked: the bundled `wkhtmltopdf` does not run on ARM.

## Security

Do not expose this app or its agent to the internet. The agent has no authentication, the Sidekiq screen at `/sidekiq` is open to anyone, and Ruby 2.4 and Rails 5.0 no longer receive security updates.

## Contributing

See the [Code of Conduct](CODE_OF_CONDUCT.md).
