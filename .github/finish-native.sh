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
# LLVM 22 emits authenticated ClassRO relocations but omits SignedClassRO.
# Record the flag only after matching every class and metaclass to an AUTH relocation.
mkdir "$build/objects"
python3 - "$build/objects" arm64e/*.o <<'PY'
import pathlib, struct, subprocess, sys, re
for path in map(pathlib.Path,sys.argv[2:]):
    rel=subprocess.check_output(["otool","-rv",str(path)],text=True)
    entries=[s for s in rel.splitlines() if "CLASS_RO_$_" in s]
    data=bytearray(path.read_bytes())
    if struct.unpack_from("<III",data)!=(0xfeedfacf,0x100000c,0x80000002):
        raise ValueError("Expected arm64e object")
    sections={}
    off=32
    for _ in range(struct.unpack_from("<I",data,16)[0]):
        cmd,length=struct.unpack_from("<II",data,off)
        if cmd==25:
            for i in range(struct.unpack_from("<I",data,off+64)[0]):
                sec=off+72+i*80
                name=data[sec:sec+16].split(b"\0")[0].decode()
                sections[name]=struct.unpack_from("<QI",data,sec+40)
        off+=length
    size,pos=sections["__objc_imageinfo"]
    count=sections["__objc_data"][0]
    if size!=8 or not entries or len(entries)*40!=count or not all("AUTH" in s.split() for s in entries):
        raise ValueError("Incomplete ClassRO signing: "+str(path))
    flags=struct.unpack_from("<I",data,pos+4)[0]
    if flags not in (0x40,0x50): raise ValueError("Unexpected Objective-C image flags")
    struct.pack_into("<I",data,pos+4,flags|0x10)
    (pathlib.Path(sys.argv[1])/path.name).write_bytes(data)
    print(path,len(entries),"signed entries")
PY
clang -target arm64e-apple-ios16.0 -isysroot "$sdk" -dynamiclib \
  -install_name @rpath/JTTrackCaption.dylib -Wl,-rpath,/var/jb/Library/Frameworks \
  -Wl,-rpath,@loader_path/.jbroot/Library/Frameworks -F. -framework CydiaSubstrate \
  -framework UIKit -framework Foundation -framework CoreFoundation -framework CoreGraphics \
  -framework Security -framework QuartzCore -lobjc "$build"/objects/*.o -o "$build/device.dylib"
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
