#!/usr/bin/env bash
# Run in the extracted CI artifact directory on the rootless device.
set -euo pipefail
sha256sum -c SHA256SUMS
set -- ./*.deb
[[ $# == 1 && -f $1 ]]
base=$1
[[ $(dpkg-deb -f "$base" Package) == io.github.justintunsday.musiclrc ]]
build=$(mktemp -d ./link.XXXXXX)
dpkg-deb -R "$base" "$build/pkg"
lib="$build/pkg/var/jb/Library/MobileSubstrate/DynamicLibraries/JTTrackCaption.dylib"
sdk=/var/jb/usr/share/SDKs/iPhoneOS.sdk
clang -target arm64e-apple-ios16.0 -isysroot "$sdk" -dynamiclib \
  -install_name @rpath/JTTrackCaption.dylib -Wl,-rpath,/var/jb/Library/Frameworks \
  -Wl,-rpath,@loader_path/.jbroot/Library/Frameworks -F. -framework CydiaSubstrate \
  -framework UIKit -framework Foundation -framework CoreFoundation -framework CoreGraphics \
  -framework Security -framework QuartzCore -lobjc arm64e/*.o -o "$build/device.dylib"
otool -hv "$build/device.dylib" | grep USR00
flags=$(otool -s __DATA_CONST __objc_imageinfo "$build/device.dylib" | awk 'END { print $3 }')
[[ $flags =~ ^[a-fA-F0-9]{8}$ ]] && (( (16#$flags & 16) != 0 )) || { echo "Missing signed Objective-C ClassRO metadata" >&2; exit 1; }
lipo -create "$lib" "$build/device.dylib" -output "$build/universal.dylib"
ldid -S "$build/universal.dylib"
install -m 755 "$build/universal.dylib" "$lib"
lipo -info "$lib"
mkdir -p finished
dpkg-deb --root-owner-group -Zxz -b "$build/pkg" finished/
(cd finished && sha256sum *.deb > SHA256SUMS && cat SHA256SUMS)
