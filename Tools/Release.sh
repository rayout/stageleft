#!/bin/bash
# Assemble in the build directory. This script never installs the app.
set -euo pipefail
cd "$(dirname "$0")/.."
dest=build/distribution
mkdir -p "$dest"
temp="$(mktemp -d "$PWD/build/release.XXXXXX")"
make -s SIGN_ID=- verify
for arch in arm64 x86_64; do
    if [[ "$(uname -m)" == "$arch" ]]; then
        cp build/standard/StageLeft "$temp/$arch"
    else
        make -s SIGN_ID=- ARCH="$arch" OUT="build/standard/$arch" "build/standard/$arch/StageLeft"
        cp "build/standard/$arch/StageLeft" "$temp/$arch"
    fi
done
app="$temp/StageLeft.app"
ditto --noextattr --norsrc build/standard/StageLeft.app "$app"
binary="$app/Contents/MacOS/StageLeft"
xcrun lipo -create "$temp/arm64" "$temp/x86_64" -output "$binary"
case "$(xcrun lipo -archs "$binary")" in
    "arm64 x86_64"|"x86_64 arm64") ;;
    *) echo "Expected exactly arm64 and x86_64 slices" >&2; exit 1 ;;
esac
if strings "$binary" | grep -E 'SLSHWCaptureWindowList|_AXUIElementGetWindow|PrivateFrameworks/SkyLight' >/dev/null; then
    echo "Unexpected local capture code" >&2
    exit 1
fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --all-architectures "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
base="StageLeft-$version-universal"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$temp/$base.zip"
ditto -x -k "$temp/$base.zip" "$temp/check"
codesign --verify --strict --all-architectures "$temp/check/StageLeft.app"
diff -qr "$app" "$temp/check/StageLeft.app"
cp "$temp/$base.zip" "$dest/"
if [[ "${1:-}" == "--dmg" ]]; then
    xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path build/swift-cache Tools/Installer.swift -o build/MakeInstaller
    ./build/MakeInstaller "$temp" "$version"
    python3 -m dmgbuild -s Tools/dmg-settings.py -D "app=$app" \
        -D "background=$temp/install.png" StageLeft "$temp/$base.dmg"
    hdiutil verify "$temp/$base.dmg"
    cp "$temp/$base.dmg" "$dest/"
    (cd "$dest" && shasum -a 256 "$base.dmg" "$base.zip" > SHA256SUMS)
    cat "$dest/SHA256SUMS"
else
    shasum -a 256 "$dest/$base.zip"
fi
