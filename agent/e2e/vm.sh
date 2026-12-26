#!/bin/sh
# Installs the release on Debian 13 for x86-64 in a full virtual machine, with
# Debian's own kernel and a real restart. Use it where Docker only emulates
# x86-64, which systemd 257 does not survive. Needs Docker, and Node.js.
set -eu
cd "$(dirname "$0")"

release=$(ls ../dist/*linux-amd64.tar.gz)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$release" vm-check.sh "$work/"

docker build -q --platform linux/amd64 --build-arg BASE=debian:13 -t hostvitals-e2e:debian-13-amd64 .
docker build -q --platform linux/amd64 -t hostvitals-e2e:vm-disk -f - "$work" <<'DISK'
FROM hostvitals-e2e:debian-13-amd64
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends linux-image-amd64 initramfs-tools >/dev/null
COPY . /root/
RUN chmod +x /root/vm-check.sh \
 && printf '/dev/vda / ext4 defaults 0 1\n' >/etc/fstab \
 && printf '[Unit]\nAfter=multi-user.target\n[Service]\nType=oneshot\nTimeoutStartSec=infinity\nExecStart=/root/vm-check.sh\n[Install]\nWantedBy=graphical.target multi-user.target\n' >/etc/systemd/system/vm-check.service \
 && sed -i 's/^After=.*/After=network.target/' /etc/systemd/system/vm-check.service \
 && ln -s /etc/systemd/system/vm-check.service /etc/systemd/system/multi-user.target.wants/
DISK
docker build -q -t hostvitals-e2e:vm-host - <<'HOST'
FROM --platform=linux/amd64 hostvitals-e2e:vm-disk AS disk
FROM --platform=$BUILDPLATFORM debian:13
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends qemu-system-x86 e2fsprogs >/dev/null
COPY --from=disk / /disk
RUN truncate -s 3G /disk.img && mke2fs -q -t ext4 -d /disk /disk.img && cp /disk/boot/vmlinuz-* /vmlinuz && cp /disk/boot/initrd.img-* /initrd && rm -rf /disk
HOST

docker run --rm hostvitals-e2e:vm-host timeout 900 qemu-system-x86_64 -m 1024 -smp 2 -nographic \
	-kernel /vmlinuz -initrd /initrd -append "root=/dev/vda rw console=ttyS0 quiet" \
	-drive file=/disk.img,format=raw,if=virtio -nic user,model=virtio | tr -d '\r' | grep --line-buffered '^.*VM ' | sed 's/^.*VM /VM /' | tee "$work/log"

node check-snapshot.js <"$work/log"
