#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="Log Video Encoder.app"
/usr/bin/lipo "$app/Contents/MacOS/LogVideoEncoder" -verify_arch x86_64 arm64
codesign --verify --all-architectures --strict "$app"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/log-video-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# Foundation resolves system languages against the main executable's bundle.
contents="$scratch/Test.app/Contents"
mkdir -p "$contents/MacOS"
cp -R "$app/Contents/Resources" "$app/Contents/Info.plist" "$contents/"
check="$contents/MacOS/LogVideoEncoder"
swiftc -swift-version 5 -module-cache-path "$scratch/modules" \
    Sources/{Localization,Processor,Media,OutputNames}.swift Tests/Checks.swift -o "$check"
"$check"
for lang in en fr de es ja zh-Hans; do
    EXPECTED_LANGUAGE="$lang" "$check" -AppleLanguages "(\"$lang\")"
done
EXPECTED_LANGUAGE=en "$check" -AppleLanguages '("it-IT")'
