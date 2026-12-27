#!/bin/sh
# Follows docs/get-started.md on a clean Ubuntu server, command by command.
# Needs Docker, and a release in agent/dist/. See docs/releasing.md.
set -eu
cd "$(dirname "$0")/.."

box=hostvitals-guide
trap 'docker rm -f $box $box-prometheus >/dev/null 2>&1 || true' EXIT
docker rm -f $box >/dev/null 2>&1 || true

docker build -q --build-arg BASE=ubuntu:24.04 -t hostvitals-e2e:guide-base agent/e2e >/dev/null
docker build -q -t hostvitals-e2e:guide - >/dev/null <<'IMAGE'
FROM node:24 AS node
FROM hostvitals-e2e:guide-base
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends sudo openssl >/dev/null
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && useradd -m -s /bin/bash you && echo "you ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/you
IMAGE

docker run -d --name $box --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
	--security-opt writable-cgroups=true --cgroupns=private --tmpfs /run --tmpfs /tmp hostvitals-e2e:guide >/dev/null
docker exec $box sh -c 'for i in $(seq 60); do case $(systemctl is-system-running) in running | degraded) exit ;; esac; sleep 0.5; done; exit 1'
docker cp -q agent/dist/. $box:/home/you/
docker cp -q docs/get-started.md $box:/guide.md
docker cp -q docs/test-guide.js $box:/test-guide.mjs
docker exec $box chown -R you:you /home/you
docker exec -u you -w /home/you $box node /test-guide.mjs

# The Prometheus example, read by Prometheus itself.
docker run -d --name $box-prometheus --network container:$box --entrypoint sh prom/prometheus -c '
	while [ ! -f /tmp/ready ]; do sleep 0.2; done
	exec prometheus --config.file=/tmp/prometheus.yml --storage.tsdb.path=/tmp/data' >/dev/null
docker exec $box cat /tmp/guide/prometheus.yml | docker exec -i $box-prometheus sh -c 'cat >/tmp/prometheus.yml'
docker exec $box sudo cat /etc/hostvitals-agent/tokens | docker exec -i -u 0 $box-prometheus sh -c 'cat >/etc/prometheus/hostvitals-token; touch /tmp/ready'
docker exec $box node -e '
	const end = Date.now() + 30_000;
	const ask = async () => {
		try {
			const url = "http://127.0.0.1:9090/api/v1/query?query=hostvitals_info";
			if ((await (await fetch(url)).json()).data.result.length) return console.log("Prometheus: ok");
		} catch {}
		if (Date.now() > end) throw new Error("Prometheus did not read the agent");
		setTimeout(ask, 500);
	};
	ask();'
echo "The guide works."
