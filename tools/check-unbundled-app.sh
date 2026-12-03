#!/bin/bash
# Run after build.sh. Inspect the distributable, not just its source tree.
set -euo pipefail
resources="${1:-build/Wink.app}/Contents/Resources"
test -f "$resources/AppManager/index.html"
test ! -e "$resources/Plugins"
test -z "$(find "$resources" -type f -name '*.cms' -print -quit)"
unexpected=$(find "$resources" -type f -name manifest.json ! -path "$resources/AppManager/manifest.json")
test -z "$unexpected" || { echo "Unexpected plugin manifests: $unexpected" >&2; exit 1; }
echo 'PASS: built app contains only the manager UI, no installable plugin manifests or packages'
