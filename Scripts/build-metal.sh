#!/bin/bash
set -e
cd "$(dirname "$0")/.."
xcrun metal -c zzboothCore/Sources/zzboothCore/Services/Filters.metal -o /tmp/Filters.air
xcrun metallib /tmp/Filters.air -o zzboothCore/Sources/zzboothCore/Resources/default.metallib
echo "✓ Metal library rebuilt"
