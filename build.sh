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

for arch in x86_64 arm64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macosx15.0" \
        -module-cache-path "$scratch/ModuleCache" \
        "$project"/Sources/*.swift -o "$scratch/$arch"
done
/usr/bin/lipo -create "$scratch/x86_64" "$scratch/arm64" -output "$contents/MacOS/$executable"
/usr/bin/lipo "$contents/MacOS/$executable" -verify_arch x86_64 arm64

for language in zh-Hans en fr ja de es; do
    localization="$project/Resources/$language.lproj"
    plutil -lint -s "$localization/Localizable.strings" "$localization/InfoPlist.strings"
    cp -R "$localization" "$contents/Resources/"
done

cp "$plist" "$contents/Info.plist"
cp "$project/SONY_SCinetone_Emulation.cube" "$contents/Resources/"
cp "$project/LICENSE" "$contents/Resources/LICENSE.txt"
codesign --force --sign - "$scratch/$name.app"
ditto "$scratch/$name.app" "$app"
codesign --verify --all-architectures --strict "$app"
printf 'Built %s\n' "$app"
