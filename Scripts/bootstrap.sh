#!/bin/bash
# Prepares the third-party component that is not committed to the repository:
# the Ableton Link SDK (git submodule Vendor/link, with ASIO).
# Safe to run more than once.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Ableton Link (submodule)"
git submodule update --init --recursive Vendor/link
test -f Vendor/link/include/ableton/Link.hpp
test -f Vendor/link/modules/asio-standalone/asio/include/asio.hpp

echo "==> Done. Next: swift test && Scripts/build-app.sh"
