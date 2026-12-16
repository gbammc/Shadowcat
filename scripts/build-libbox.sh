#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_directory="$root/build/libbox"
source_directory="${SHADOWCAT_SING_BOX_SOURCE:-$build_directory/sing-box}"
release=v1.14.5
revision=a6844a780ba173e189a018d0ac62df67cd50b8e9

if [[ $# -gt 1 || ( $# -eq 1 && ${1:-} != --test-local-proxy ) ]]; then
    echo "Usage: $0 [--test-local-proxy]" >&2
    exit 1
fi

if ! command -v go >/dev/null; then
    echo 'Install Go 1.27.4 and make it available on PATH.' >&2
    exit 1
fi

export GOTOOLCHAIN=go1.27.4
export GOPATH="$build_directory/go"
export GOCACHE="$build_directory/go-cache"
export GOBIN="$GOPATH/bin"
export PATH="$GOBIN:$PATH"
mkdir -p "$build_directory"

if [[ ! -e "$source_directory" ]]; then
    git clone --depth 1 --branch "$release" https://github.com/SagerNet/sing-box.git "$source_directory"
fi

source_directory="$(cd "$source_directory" && pwd)"

if [[ "$(git -C "$source_directory" rev-parse HEAD)" != "$revision" ]] ||
   [[ -n "$(git -C "$source_directory" status --porcelain --untracked-files=no)" ]]; then
    echo "Expected a clean sing-box checkout at $revision ($release)." >&2
    exit 1
fi

replacement_directory="$(mktemp -d "$build_directory/framework.XXXXXX")"
trap 'rm -rf "$replacement_directory"' EXIT
git clone --quiet --shared "$source_directory" "$replacement_directory/sing-box"

cd "$replacement_directory/sing-box"
git apply "$root/scripts/libbox-oomprofile-go127.patch"
cp "$root/scripts/local_proxy.go" experimental/libbox/
if [[ ${1:-} == --test-local-proxy ]]; then
    cp "$root/scripts/local_proxy_test.go" experimental/libbox/
    go test -run '^TestLocalProxy$' -count=1 -timeout 45s -v ./experimental/libbox
    exit
fi

make lib_install
go run ./cmd/internal/build_libbox -target apple -platform ios,iossimulator,macos/arm64

framework="$PWD/Libbox.xcframework"
test -f "$framework/Info.plist"
rm -rf "$build_directory/Libbox.xcframework"
mv "$framework" "$build_directory/Libbox.xcframework"
printf '%s\n' "$build_directory/Libbox.xcframework"
