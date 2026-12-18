#!/bin/sh
# Builds Annex.app (the menu bar) and Annex.dmg in dist/, with the annex
# command (github.com/eversonder/annex-cli at CLI_VERSION) bundled inside,
# for Apple silicon and Intel.
#
#   ./build.sh                      ad-hoc signed: macOS asks people to allow it once
#   DEVELOPER_ID="Developer ID Application: …" NOTARY_PROFILE=annex ./build.sh
#                                   signed and notarized: opens like any app
#                                   (xcrun notarytool store-credentials annex, once)
set -eu
cd "$(dirname "$0")"
VERSION=${VERSION:-0.1.0}
CLI_VERSION=${CLI_VERSION:-v0.11.0}
APP=dist/Annex.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# The annex command, built from its public source for both kinds of Mac.
git clone -q --depth 1 --branch "$CLI_VERSION" https://github.com/eversonder/annex-cli dist/annex-cli
(cd dist/annex-cli && for arch in arm64 amd64; do
  CGO_ENABLED=0 GOOS=darwin GOARCH=$arch go build -trimpath -ldflags=-s -o "../annex-$arch" ./cmd/annex
done)
rm -rf dist/annex-cli
lipo -create dist/annex-arm64 dist/annex-amd64 -output "$APP/Contents/Resources/annex"
rm dist/annex-arm64 dist/annex-amd64

swift build -c release --arch arm64 --arch x86_64
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/AnnexBar" "$APP/Contents/MacOS/Annex"
sed "s/@VERSION@/$VERSION/g" Info.plist > "$APP/Contents/Info.plist"

if [ -n "${DEVELOPER_ID:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP/Contents/Resources/annex"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP"
else
  codesign --force --sign - "$APP/Contents/Resources/annex"
  codesign --force --sign - "$APP"
fi

# The dmg: the app and a link to Applications, to drag it onto.
mkdir dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname Annex -srcfolder dist/dmg -format UDZO dist/Annex.dmg
rm -rf dist/dmg
if [ -n "${DEVELOPER_ID:-}" ]; then
  codesign --sign "$DEVELOPER_ID" dist/Annex.dmg
  xcrun notarytool submit dist/Annex.dmg --keychain-profile "${NOTARY_PROFILE:?set NOTARY_PROFILE}" --wait
  xcrun stapler staple dist/Annex.dmg
fi
echo "dist/Annex.dmg ($VERSION)"
