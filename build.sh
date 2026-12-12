#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")" && pwd)"
plist="$project/Info.plist"
name="$(plutil -extract CFBundleName raw "$plist")"
executable="$(plutil -extract CFBundleExecutable raw "$plist")"
app="$project/$name.app"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/log-video-encoder-build.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
contents="$scratch/$name.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

swiftc -O -swift-version 5 -target x86_64-apple-macosx15.0 \
    -module-cache-path "$scratch/ModuleCache" \
    "$project"/Sources/*.swift -o "$contents/MacOS/$executable"

cp "$plist" "$contents/Info.plist"
cp "$project/SONY_SCinetone_Emulation.cube" "$contents/Resources/"
cp "$project/LICENSE" "$contents/Resources/LICENSE.txt"
codesign --force --sign - "$scratch/$name.app"
ditto "$scratch/$name.app" "$app"
codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
