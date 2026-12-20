#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT
swiftc Sources/Protocol.swift Sources/DeviceState.swift Sources/ChargeSession.swift Tests/main.swift -o "$TMPDIR/protocol-tests"
"$TMPDIR/protocol-tests"
