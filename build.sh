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
cp -R "$src/exiftool" "$src/lib" "$src/README" Artistic "$et/"
cp "$tmp/et.tar.gz" "$et/source.tar.gz"
cp LICENSE "$root/Resources/"
cp Info.plist "$root/"
plutil -lint "$root/Info.plist"
for arch in arm64 x86_64; do
 xcrun swiftc -parse-as-library -O -swift-version 5 -target "$arch-apple-macosx14.0" -sdk "$(xcrun --show-sdk-path)" Sources/ClipInspector/*.swift -o "$tmp/$arch"
done
exe="$root/MacOS/ClipInspector"
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$exe"
lipo -verify_arch arm64 x86_64 "$exe"
codesign --force --sign - --timestamp=none "$app"
cd "$out"
ditto -c -k --keepParent "$app" ClipInspector-universal.zip
shasum -a 256 ClipInspector-universal.zip > SHA256SUMS
shasum -a 256 -c SHA256SUMS
ditto -x -k ClipInspector-universal.zip "$tmp/unpacked"
copy="$tmp/unpacked/Clip Inspector.app"
codesign --verify --deep --strict --verbose=2 "$copy"
test -x "$copy/Contents/MacOS/ClipInspector"
test "$(/usr/bin/perl "$copy/Contents/Resources/ExifTool/exiftool" -config '' -ver)" = 13.30
/usr/bin/perl "$copy/Contents/Resources/ExifTool/exiftool" -config '' -j -ee "$copy/Contents/Info.plist" >/dev/null
if [[ "${CI:-}" == true ]]; then
 "$copy/Contents/MacOS/ClipInspector" &
 pid=$!
 sleep 5
 kill -0 "$pid"
 kill "$pid"
fi
