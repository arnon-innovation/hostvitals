#!/bin/sh
# Builds the signed release files into dist/.
# Usage: SIGNING_KEY=path/to/ssh-key ./release.sh 0.1.0
set -eu

version=${1-}
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$' || {
	echo "Usage: SIGNING_KEY=path/to/ssh-key ./release.sh 0.1.0" >&2
	exit 1
}
[ -f "${SIGNING_KEY-}" ] || {
	echo "Set SIGNING_KEY to the SSH private key that signs releases." >&2
	exit 1
}

cd "$(dirname "$0")"
rm -rf dist
mkdir dist
for arch in amd64 arm64; do
	directory=magnifier-agent-$version-linux-$arch
	mkdir "dist/$directory"
	CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -buildvcs=false \
		-ldflags "-s -w -X main.version=$version" -o "dist/$directory/magnifier-agent" .
	cp packaging/* ../LICENSE "dist/$directory/"
	tar -C dist -czf "dist/$directory.tar.gz" "$directory"
	rm -r "dist/$directory"
done

cd dist
sha256sum -- *.tar.gz >SHA256SUMS
ssh-keygen -q -Y sign -f "$SIGNING_KEY" -n magnifier-agent SHA256SUMS
ls -l
