set -eu
mkdir report
curl -fsSL --retry 3 https://github.com/blacktop/ipsw/releases/download/v3.1.761/ipsw_3.1.761_macOS_arm64.tar.gz | tar xz
export PATH="$PWD:$PATH"
ipsw version
url='https://updates.cdn-apple.com/2026SummerFCS/bde08c8a-2ce6-444f-9d92-13962ab7eacc/iPhone12,8_26.6.2_23G90_Restore.ipsw'
curl -fsSL --retry 3 "$url" -o music.ipsw
echo 'c5680ffb51adad286d99012ed867d8eb093feb4177ca84f548791fb48ab80ff1  music.ipsw' | shasum -a 256 -c -
scan(){
  echo "Inspecting $1"
  { strings -a "$1"; nm "$1" | xcrun swift-demangle; otool -L "$1"; } | LC_ALL=C grep -Ei 'lyrics|ttml|transliterat|pronunciation|translat|romaniz|phonetic' | cut -c1-400 | LC_ALL=C sort -u > "report/$(basename "$1").txt"
}
for kind in fs sys app; do
  m="/tmp/music-$kind"
  ipsw mount "$kind" music.ipsw -m "$m" > "$kind.log" 2>&1 &
  pid=$!
  for i in {1..180}; do
    test -d "$m/System" || test -d "$m/Applications" || ! kill -0 "$pid" 2>/dev/null || { sleep 2; continue; }
    break
  done
  cat "$kind.log"
  if test -d "$m"; then
    ls "$m"
    find "$m" -type f \( -path '*/Music.app/Music' -o -name MusicApplication -o -name MusicCoreUI -o -name MusicCore \) | while read -r f; do scan "$f"; done
    find "$m" -name "dyld_shared_cache*" | head -60
    for d in $(find "$m" -name "dyld_shared_cache_arm64e*" | grep -E "arm64e(\.development)?$" | sort -r); do
    ipsw dyld info -l "$d" | grep -Ei "Music|MediaServices|MediaPlayer|iTunesCloud|Lyrics" | head -80 || true
    if test -n "$d"; then
      for lib in MediaServices MediaPlayer iTunesCloud MusicUI MusicKitInternal MediaPlaybackCore MusicCoreUI MusicCore; do
        folder=PrivateFrameworks
        if test "$lib" = MediaPlayer; then folder=Frameworks; fi
        ipsw dyld extract "$d" "/System/Library/$folder/$lib.framework/$lib" -o /tmp/libs || continue
        find /tmp/libs -type f -name "$lib" | while read -r f; do scan "$f"; done
      done
    fi
    done
  fi
  kill -INT "$pid" 2>/dev/null || true
  if test -s report/MusicApplication.txt && test -s report/MediaServices.txt; then break; fi
done
wc -l report/*
test -s report/MusicApplication.txt && test -s report/MediaServices.txt


