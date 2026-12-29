#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
if [[ ! -x .build/sign-update || scripts/sign-update.swift -nt .build/sign-update || Sources/DockZoom/UpdateSignature.swift -nt .build/sign-update ]]; then
    swiftc -parse-as-library -O scripts/sign-update.swift Sources/DockZoom/UpdateSignature.swift -o .build/sign-update
fi
.build/sign-update "$@"
