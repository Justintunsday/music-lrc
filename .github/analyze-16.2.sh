set -eu
mkdir -p report
curl -fsSL --retry 3 https://github.com/blacktop/ipsw/releases/download/v3.1.761/ipsw_3.1.761_macOS_arm64.tar.gz | tar xz
export PATH="$PWD:$PATH"
ipsw version

url='https://updates.cdn-apple.com/2022FallFCS/fullrestores/032-13988/2227226F-BD97-4341-AB08-6606BA4718E2/iPhone12,8_16.2_20C65_Restore.ipsw'
curl -fsSL --retry 3 "$url" -o music-16.2.ipsw
echo 'ee140f4a68fd00641dfcf916fb30c507e2e53ebcfecd145681977c8e343cd611  music-16.2.ipsw' | shasum -a 256 -c -

scan() {
  local bin="$1"
  local name
  name="$(basename "$bin")"
  echo "Inspecting $bin"
  {
    strings -a "$bin"
    nm -a "$bin" 2>/dev/null | xcrun swift-demangle || true
    otool -L "$bin" 2>/dev/null || true
  } | LC_ALL=C grep -Ei 'lyrics|ttml|syllable|sing|vocal|karaoke|new_Synced|SyncedLyrics|MSVLyrics|MPStoreLyrics' | cut -c1-400 | LC_ALL=C sort -u > "report/${name}.txt"
}

dump_objc() {
  local bin="$1"
  local pattern="$2"
  local out="$3"
  ipsw class-dump "$bin" --filter "$pattern" > "$out" 2>/dev/null || true
  if ! test -s "$out"; then
    otool -ov "$bin" 2>/dev/null | LC_ALL=C grep -E -A 2 -B 1 "$pattern" | head -n 4000 > "$out" || true
  fi
}

for kind in fs sys app; do
  m="/tmp/music162-$kind"
  ipsw mount "$kind" music-16.2.ipsw -m "$m" > "$kind.log" 2>&1 &
  pid=$!
  for i in {1..180}; do
    test -d "$m/System" || test -d "$m/Applications" || ! kill -0 "$pid" 2>/dev/null || { sleep 2; continue; }
    break
  done
  cat "$kind.log"
  if test -d "$m"; then
    find "$m" -type f \( -path '*/Music.app/Music' -o -name MusicApplication -o -name MusicCoreUI -o -name MusicCore \) | while read -r f; do
      scan "$f"
      if test "$(basename "$f")" = "MusicApplication"; then
        dump_objc "$f" 'Lyrics|SyncedLyrics' "report/MusicApplication-headers.txt"
      fi
    done
    for d in $(find "$m" -name "dyld_shared_cache_arm64e*" | grep -E "arm64e(\.development)?$" | sort -r); do
      if test -n "$d"; then
        ipsw dyld info -l "$d" | grep -Ei "Music|MediaServices|MediaPlayer|iTunesCloud|Lyrics" | head -80 > report/dyld-libs.txt || true
        for lib in MediaServices MediaPlayer iTunesCloud MusicUI MusicKitInternal MediaPlaybackCore; do
          folder=PrivateFrameworks
          if test "$lib" = MediaPlayer; then folder=Frameworks; fi
          ipsw dyld extract "$d" "/System/Library/$folder/$lib.framework/$lib" -o /tmp/libs162 || continue
          find /tmp/libs162 -type f -name "$lib" | while read -r f; do
            scan "$f"
            if test "$lib" = "MediaPlayer"; then
              dump_objc "$f" 'MPStoreLyrics|MPLyrics' "report/MediaPlayer-lyrics-headers.txt"
            elif test "$lib" = "MediaServices"; then
              dump_objc "$f" 'MSVLyrics' "report/MediaServices-lyrics-headers.txt"
            elif test "$lib" = "iTunesCloud"; then
              dump_objc "$f" 'Lyrics|Vocal|Syllable|Subscription' "report/iTunesCloud-lyrics-headers.txt"
            fi
          done
        done
      fi
    done
  fi
  kill -INT "$pid" 2>/dev/null || true
  if test -s report/MusicApplication.txt && test -s report/MediaPlayer.txt && test -s report/MediaServices.txt; then break; fi
done

wc -l report/* || true
test -s report/MediaPlayer.txt && test -s report/MediaServices.txt
