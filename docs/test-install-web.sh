#!/bin/sh
# Follows docs/install-web.md from nothing: installs the web app and an agent, and looks at real values in the browser's place.
# Needs Docker, Node.js 24, and a release in agent/dist/. See docs/releasing.md.
set -eu
cd "$(dirname "$0")/.."

export COMPOSE_PROJECT_NAME=hostvitals-install
box=$COMPOSE_PROJECT_NAME-agent
work=$(mktemp -d)
clean() {
	docker rm -f $box >/dev/null 2>&1 || true
	(cd "$work/hostvitals/web/deploy" && docker compose down --volumes >/dev/null 2>&1) || true
	rm -rf "$work"
}
trap clean EXIT
trap 'exit 1' INT TERM
docker rm -f $box >/dev/null 2>&1 || true

# What "git clone" would get, with the changes that are not committed yet.
mkdir "$work/hostvitals"
(
	export GIT_INDEX_FILE="$work/index"
	git read-tree HEAD
	git add web
	git archive "$(git write-tree)" web
) | tar -x -C "$work/hostvitals"

# Other programs may use the ports 80, 443 and 3000 of the machine that runs this test.
cat >"$work/hostvitals/web/deploy/compose.override.yaml" <<'YAML'
services:
  app:
    ports: !override ["127.0.0.1::3000"]
  https:
    ports: !override ["127.0.0.1::80", "127.0.0.1::443"]
YAML

docker build -q --build-arg BASE=ubuntu:24.04 -t hostvitals-e2e:guide-base agent/e2e >/dev/null
docker build -q -t hostvitals-e2e:install-web - >/dev/null <<'IMAGE'
FROM hostvitals-e2e:guide-base
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends sudo openssl >/dev/null
RUN useradd -m -s /bin/bash you && echo "you ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/you
IMAGE
docker run -d --name $box --hostname watched-1 --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
	--security-opt writable-cgroups=true --cgroupns=private --tmpfs /run --tmpfs /tmp hostvitals-e2e:install-web >/dev/null
docker exec $box sh -c 'for i in $(seq 60); do case $(systemctl is-system-running) in running | degraded) exit ;; esac; sleep 0.5; done; exit 1'
docker cp -q agent/dist/. $box:/home/you/
docker exec $box chown -R you:you /home/you

node docs/test-install-web.js "$work" $box
