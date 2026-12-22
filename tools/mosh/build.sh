#!/bin/bash
set -euo pipefail
app="$1"
obj="$2"
cd "$(dirname "$0")"
export CGO_ENABLED=0 GOPROXY=off GOTOOLCHAIN=local
mkdir -p "$app/Contents/Helpers" "$app/Contents/Resources/MoshGraphics" "$obj"
for cpu in arm64 amd64; do
  GOOS=darwin GOARCH="$cpu" go build -trimpath -ldflags="-s -w" -o "$obj/wink-mosh-$cpu" .
done
wrapper="$app/Contents/Helpers/wink-mosh"
lipo -create "$obj/wink-mosh-arm64" "$obj/wink-mosh-amd64" -output "$wrapper"
codesign --force --sign - "$wrapper"
for target in darwin-arm64 darwin-amd64 linux-amd64 linux-arm64 linux-arm linux-riscv64 freebsd-amd64 freebsd-arm64; do
  GOOS="$(echo "$target"|cut -d- -f1)" GOARCH="$(echo "$target"|cut -d- -f2)" GOARM=7 go build -trimpath -ldflags="-s -w" -o "$obj/$target" ./remote
  gzip -nc "$obj/$target" > "$app/Contents/Resources/MoshGraphics/$target.gz"
done
