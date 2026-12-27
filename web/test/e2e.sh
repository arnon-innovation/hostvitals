#!/bin/sh
# Tests the web app against the real agent and the mock agent.
# Needs Docker, "npm ci" in the top folder, and a release in agent/dist/. See agent/README.md.
set -eu
cd "$(dirname "$0")/.."
scenarios="normal starting missing-values unreadable-lists unknown-fields rate-limited internal-error hang disconnect"

docker compose up -d --wait db
docker compose build --quiet app # "run" would mix the output of the build with the name of the container
app=$(docker compose run -d --no-deps -e RAILS_ENV=test -e SCENARIOS="$scenarios" app sleep 900)
trap 'docker rm -f "$app" ${mock:-} >/dev/null' EXIT

# The mock agent shares the network of the app, because only agents on the same machine may do without HTTPS.
mock=$(docker run -d --network "container:$app" -v "$PWD/..:/repo:ro" node:24-alpine node --input-type=module -e '
	import { createMockAgent } from "/repo/mock-agent/index.js";
	let port = 9601;
	for (const scenario of process.argv.slice(1)) await createMockAgent({ token: "mock-token", port: port++, scenario });
' $scenarios)

docker exec "$app" mkdir /agent
docker cp ../agent/dist/. "$app:/agent/dist"
docker exec "$app" sh -euc '
	tar xzf /agent/dist/hostvitals-agent-*-linux-"$(dpkg --print-architecture)".tar.gz -C /agent --strip-components 1
	bundle install --quiet
	bin/rails db:prepare
	AGENT=/agent/hostvitals-agent bin/rails test test/e2e/agents.rb'
