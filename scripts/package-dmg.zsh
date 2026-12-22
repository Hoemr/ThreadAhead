#!/bin/zsh
# Package the public app built by make test. This does not notarize the app.
set -eu
app="${1:?Pass the path to ThreadAhead.app}"
plist="$app/Contents/Info.plist"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" != org.threadahead.desktop ]]; then
  print -u2 "Use the public bundle ID for a release build."
  exit 1
fi
codesign --verify --strict "$app"
lipo -verify_arch arm64 "$app/Contents/MacOS/ThreadAhead"

mkdir -p build
stage="$(mktemp -d "$PWD/build/dmg.XXXXXXXX")"
trap '/usr/bin/find "$stage" -depth -delete' EXIT
ditto "$app" "$stage/ThreadAhead.app"
ln -s /Applications "$stage/Applications"
cp "$app/Contents/Resources/ThreadAhead.icns" "$stage/.VolumeIcon.icns"
SetFile -a C "$stage"
hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname ThreadAhead \
  -srcfolder "$stage" build/ThreadAhead.dmg
hdiutil verify -quiet build/ThreadAhead.dmg
cd build
shasum -a 256 ThreadAhead.dmg > SHA256SUMS
shasum -a 256 -c SHA256SUMS
