#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/dist"
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Clip Inspector.app"
root="$app/Contents"
et="$root/Resources/ExifTool"
mkdir -p "$root/MacOS" "$et"
curl --retry 3 -fsSL https://cpan.metacpan.org/authors/id/E/EX/EXIFTOOL/Image-ExifTool-13.30.tar.gz -o "$tmp/et.tar.gz"
echo "885afd06c4efcc60d1df703cc88ba7ddc3bb6fed854cfbaa9e6cd72adfbe8da9  $tmp/et.tar.gz" | shasum -a 256 -c -
tar -xzf "$tmp/et.tar.gz" -C "$tmp"
src="$tmp/Image-ExifTool-13.30"
if [[ "${CI:-}" == true ]]; then
 CLIP_TEST_TOOL="$src/exiftool" swift test
fi
cp -R "$src/exiftool" "$src/lib" "$src/README" Artistic "$et/"
cp "$tmp/et.tar.gz" "$et/source.tar.gz"
cp LICENSE "$root/Resources/"
cp Info.plist "$root/"
icons="$tmp/AppIcon.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
 sips -z "$size" "$size" Artwork/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
 sips -z "$((size*2))" "$((size*2))" Artwork/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$root/Resources/AppIcon.icns"
plutil -lint "$root/Info.plist"
for arch in arm64 x86_64; do
 xcrun swiftc -parse-as-library -O -swift-version 5 -target "$arch-apple-macosx14.0" -sdk "$(xcrun --show-sdk-path)" Sources/ClipInspector/*.swift -o "$tmp/$arch"
done
exe="$root/MacOS/ClipInspector"
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$exe"
lipo "$exe" -verify_arch arm64 x86_64
codesign --force --sign - --timestamp=none "$app"
cd "$out"
ditto -c -k --keepParent "$app" ClipInspector-universal.zip
shasum -a 256 ClipInspector-universal.zip > SHA256SUMS
shasum -a 256 -c SHA256SUMS
ditto -x -k ClipInspector-universal.zip "$tmp/unpacked"
copy="$tmp/unpacked/Clip Inspector.app"
codesign --verify --deep --strict --verbose=2 "$copy"
test "$(plutil -extract CFBundleIconFile raw "$copy/Contents/Info.plist")" = AppIcon.icns
test -s "$copy/Contents/Resources/AppIcon.icns"
iconutil -c iconset "$copy/Contents/Resources/AppIcon.icns" -o "$tmp/check.iconset"
test -s "$tmp/check.iconset/icon_512x512@2x.png"
test -x "$copy/Contents/MacOS/ClipInspector"
test "$(/usr/bin/perl "$copy/Contents/Resources/ExifTool/exiftool" -config '' -ver)" = 13.30
/usr/bin/perl "$copy/Contents/Resources/ExifTool/exiftool" -config '' -j -ee "$copy/Contents/Info.plist" >/dev/null
if [[ "${CI:-}" == true ]]; then
 mkdir "$tmp/empty"
 for theme in silver graphite; do
 for mode in NO YES; do
   open -n "$copy" --args -launchMode custom -customPath "$tmp/empty" -icons "$mode" -theme "$theme"
   sleep 5
   pid=$(pgrep -x ClipInspector | head -1)
   kill -0 "$pid"
   kill "$pid"
   sleep 1
 done
 done
fi
