#!/bin/sh
# Runs inside the virtual machine at every start. See vm.sh.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
exec >/dev/console 2>&1
set -u

check() { if sh -c "$2"; then echo "VM ok: $1"; else echo "VM FAILED: $1"; fi; }
wait_for_agent() { for _ in $(seq 60); do curl -s -m 5 http://127.0.0.1:9443/healthz | grep -q ok && return; sleep 1; done; }
get='curl -s -m 10 -H "Authorization: Bearer $(cat /etc/hostvitals-agent/tokens)" http://127.0.0.1:9443'

if [ ! -e /root/installed ]; then
	echo "VM system: $(. /etc/os-release && echo "$PRETTY_NAME"), kernel $(uname -r), $(uname -m)"
	cd /root && tar xzf hostvitals-agent-*.tar.gz
	check "installs" "/root/hostvitals-agent-*/install.sh"
	wait_for_agent
	check "refuses a wrong token" 'test "$(curl -s -o /dev/null -w "%{http_code}" -H "Authorization: Bearer x" http://127.0.0.1:9443/v1/info)" = 401'
	check "has its own user" 'test "$(ps -o user:32= -C hostvitals-agent)" = hostvitals-agent'
	check "has no capabilities" 'grep -Eq "^CapEff:\s+0+$" /proc/$(pidof hostvitals-agent)/status'
	check "other users cannot read the token" '! runuser -u nobody -- cat /etc/hostvitals-agent/tokens 2>/dev/null'
	check "reloads" "systemctl reload hostvitals-agent && sleep 2 && $get/v1/info | grep -q amd64"
	kill -9 "$(pidof hostvitals-agent)"
	sleep 8
	wait_for_agent
	check "comes back after a crash" "$get/v1/info | grep -q amd64"
	check "refuses other machines without TLS" "! /usr/local/bin/hostvitals-agent --listen 0.0.0.0:9443 --check 2>/dev/null"
	touch /root/installed
	sync
	systemctl reboot
else
	wait_for_agent
	check "comes back after a reboot" "$get/v1/info | grep -q amd64"
	sleep 7
	echo "VM snapshot: $(eval "$get/v1/snapshot")"
	echo "VM memory: $(free -b | awk '/^Mem/ {print $2}')"
	echo "VM disk: $(df -B1 --output=size / | tail -1)"
	echo "VM finished"
	systemctl poweroff
fi
