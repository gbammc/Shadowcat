#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc Shadowcat/ProxyConfiguration.swift scripts/IPv6PolicyTests.swift \
    -F build/libbox/Libbox.xcframework/macos-arm64 -framework Libbox -lresolv -lbsm \
    -framework AppKit -framework ApplicationServices -framework CoreText -framework IOUSBHost \
    -framework SystemConfiguration -framework UniformTypeIdentifiers -o "$work/test-ipv6"
"$work/test-ipv6"
