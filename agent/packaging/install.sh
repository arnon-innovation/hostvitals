#!/bin/sh
# Installs, updates or removes the Hostvitals agent as a systemd service.
# It adds one user, one program, one service and /etc/hostvitals-agent.
# It changes nothing else, including the firewall.
set -eu

name=hostvitals-agent
program=/usr/local/bin/$name
service=/etc/systemd/system/$name.service
settings=/etc/$name

fail() {
	echo "install.sh: $1" >&2
	exit 1
}

case "${1-}" in
"" | --uninstall) ;;
*) fail "unknown option $1. Usage: sudo ./install.sh [--uninstall]" ;;
esac
[ "$(id -u)" = 0 ] || fail "run this with sudo"
[ -d /run/systemd/system ] || fail "this system does not use systemd"

if [ "${1-}" = --uninstall ]; then
	systemctl disable --now $name 2>/dev/null || true
	rm -f "$service" "$program"
	systemctl daemon-reload
	echo "Removed. Your settings are still in $settings. To remove them too:"
	echo "  sudo rm -r $settings && sudo userdel $name"
	exit 0
fi

cd "$(dirname "$0")"
./$name --version || fail "this download is for another type of processor (this one is $(uname -m))"

id $name >/dev/null 2>&1 || useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin $name

# root owns the settings and the service can only read them.
install -d -o root -g $name -m 0750 $settings
if [ ! -e $settings/config ]; then
	install -o root -g $name -m 0640 config $settings/config
fi
if [ ! -e $settings/tokens ]; then
	install -o root -g $name -m 0640 /dev/null $settings/tokens.new
	./$name --new-token >$settings/tokens.new
	mv $settings/tokens.new $settings/tokens
fi

install -m 0755 $name "$program"
install -m 0644 $name.service "$service"
systemctl daemon-reload
systemctl enable --quiet $name
# Waits until the agent accepts connections, or has failed.
systemctl restart $name || true # checked below

if ! systemctl is-active --quiet $name; then
	journalctl --unit $name --lines 5 --no-pager --output cat >&2 || true
	fail "the service did not start. Correct the problem above, then run: sudo systemctl restart $name"
fi

echo "The agent is running. To see its token: sudo cat $settings/tokens"
