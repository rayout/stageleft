#!/bin/bash
# Assemble in the build directory. This script never installs the app.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    --release)
        # Pin the certificate and the public bundle ID across releases. A
        # missing signing key must stop packaging before any output changes.
        signer=0DE21F851DB00F8EB5E70547B59747547A08ADB3
        appID=io.github.rayout.stageleft
        requirement="identifier \"$appID\" and certificate leaf = H\"$signer\""
        if ! security find-identity -p codesigning | awk -v id="$signer" '$2 == id { found=1 } END { exit !found }'; then
            echo "StageLeft release signing identity unavailable" >&2
            exit 1
        fi
        ;;
    --dmg|"") ;;
    *) echo "Usage: $0 [--dmg|--release]" >&2; exit 2 ;;
esac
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
# Older systems resolve the two per-app AX constants to null. Check the
# optimized slices, since a debug build cannot detect loop-invariant loads
# hoisted above an availability check by whole-module optimization.
for arch in arm64 x86_64; do
    xcrun otool -arch "$arch" -tvV "$binary" |
        awk '/^[^[:space:]]+:$/ {fn=$0}
             /_kAXTrustedCheck(OptionTargetBundleIdentifier|TargetAllApplications)/ {print fn,$NF}' |
        xcrun swift-demangle |
        awk -v arch="$arch" '
            /Access\.PerApp\.targetKey\(\).*_kAXTrustedCheckOptionTargetBundleIdentifier$/ {key=1; next}
            /Access\.PerApp\.allApplications\(\).*_kAXTrustedCheckTargetAllApplications$/ {all=1; next}
            {bad=1}
            END {
                if (bad || !key || !all) {
                    print "Check weak AX imports in the optimized " arch " binary" > "/dev/stderr"
                    exit 1
                }
            }'
done
verify=(--verify --strict --all-architectures)
if [[ "${1:-}" == "--release" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == "$appID" ]]
    codesign --force --timestamp=none --sign "$signer" --identifier "$appID" \
        "-r=designated => $requirement" "$app"
    verify+=("-R=$requirement")
else
    codesign --force --sign - --timestamp=none "$app"
fi
codesign "${verify[@]}" "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
base="StageLeft-$version-universal"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$temp/$base.zip"
ditto -x -k "$temp/$base.zip" "$temp/check"
codesign "${verify[@]}" "$temp/check/StageLeft.app"
diff -qr "$app" "$temp/check/StageLeft.app"
cp "$temp/$base.zip" "$dest/"
if [[ "${1:-}" == "--dmg" || "${1:-}" == "--release" ]]; then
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
