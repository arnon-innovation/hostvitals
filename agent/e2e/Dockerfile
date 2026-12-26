# A clean Ubuntu or Debian that boots with systemd, for the end-to-end tests.
ARG BASE
FROM ${BASE}
RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends systemd systemd-sysv procps curl ca-certificates >/dev/null \
 && rm -rf /var/lib/apt/lists/* \
 && systemctl mask systemd-binfmt.service proc-sys-fs-binfmt_misc.automount
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
