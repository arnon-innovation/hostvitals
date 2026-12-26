#!/bin/sh
# Installs the packed SDK on each supported Node.js version, without a network,
# and tests it there against the real agent and the mock agent.
# Needs Docker, and a release in agent/dist/. See agent/README.md.
#   sdk/test/e2e.sh [version...]
set -eu
cd "$(dirname "$0")/../.."
[ $# -gt 0 ] || set -- 24 26

work=$PWD/sdk/.e2e
rm -rf "$work"
mkdir "$work"
trap 'rm -rf "$work"' EXIT
npm pack --silent --workspace sdk --pack-destination "$work" >/dev/null

for version; do
	echo "== Node.js $version"
	docker run --rm --network none -v "$PWD:/repo:ro" "node:$version" sh -euc '
		mkdir /app /agent
		tar xzf /repo/agent/dist/*-linux-"$(dpkg --print-architecture)".tar.gz -C /agent --strip-components 1
		cd /app
		echo "{ \"type\": \"module\" }" >package.json
		npm install --offline --silent /repo/sdk/.e2e/*.tgz
		echo "Installed: $(ls node_modules)"
		cp /repo/sdk/test/agent.e2e.js .
		node --version
		AGENT=/agent/hostvitals-agent EXAMPLES=/repo/sdk/examples node --test --test-force-exit agent.e2e.js
		cd /repo/sdk
		node --test --test-timeout=20000 --test-force-exit "test/*.test.js"'
done
