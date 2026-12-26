#!/bin/sh
# Builds the signed release files into dist/, with the SDK package of the same version.
# First, in the top folder: npm pack -w sdk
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
sdk=../hostvitals-sdk-$version.tgz
[ -f "$sdk" ] || {
	echo "There is no SDK package of version $version. Run this in the top folder first: npm pack -w sdk" >&2
	exit 1
}

rm -rf dist
mkdir dist
cp "$sdk" dist/
for arch in amd64 arm64; do
	directory=hostvitals-agent-$version-linux-$arch
	mkdir "dist/$directory"
	CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -buildvcs=false \
		-ldflags "-s -w -X main.version=$version" -o "dist/$directory/hostvitals-agent" .
	cp packaging/* ../LICENSE "dist/$directory/"
	tar -C dist -czf "dist/$directory.tar.gz" "$directory"
	rm -r "dist/$directory"
done

cd dist
sha256sum -- *.tar.gz *.tgz >SHA256SUMS
ssh-keygen -q -Y sign -f "$SIGNING_KEY" -n hostvitals-agent SHA256SUMS
ls -l
