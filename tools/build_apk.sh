
set -euo pipefail

VARIANT="${1:-release}"
OPENCODE="${2:-true}"
REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be set}"

echo "== build_apk: variant=$VARIANT opencode=$OPENCODE repo=$REPO"

test -f keys/debug.keystore || { echo "::error::keys/debug.keystore missing — refusing to sign with a new key"; exit 1; }
keytool -list -v -keystore keys/debug.keystore -storepass android | grep -E "SHA256" | tee /tmp/k.txt
grep -qi "4D:6D:11:6E" /tmp/k.txt || { echo "::error::keystore is not the pinned Telesia key"; exit 1; }

flutter create --org com.telesia --project-name agent --platforms android,ios .
rm -f test/widget_test.dart
python3 tools/patch_android.py
flutter pub get

if [ "$OPENCODE" = "true" ]; then
  OC=1.19.5; ALP=v3.22
  J=android/app/src/main/jniLibs/arm64-v8a; mkdir -p "$J" /tmp/oc && cd /tmp/oc
  curl -fsSL -o oc.tgz "https://github.com/anomalyco/opencode/releases/download/v$OC/opencode-linux-arm64-musl.tar.gz"
  tar xzf oc.tgz
  base="https://dl-cdn.alpinelinux.org/alpine/$ALP/main/aarch64"
  IDX=$(curl -fsSL "$base/")
  for want in musl-1.2.5-r13 libgcc-14.2.0-r6 libstdc++-14.2.0-r6; do
    name="$want.apk"
    if ! curl -fsSL -o pkg.apk "$base/$(echo "$name" | sed 's/+/%2B/g')"; then
      stem="${want%%-[0-9]*}"
      name=$(python3 -c "import re,sys;s=sys.stdin.read();m=sorted(set(re.findall(r'(?:href=\")(%s-[0-9][^\"/]*\\.apk)'%re.escape(sys.argv[1]),s.replace('%2B','+'))));print(m[-1] if m else '')" "$stem" <<< "$IDX")
      test -n "$name" || { echo "::error::no Alpine package for $stem"; exit 1; }
      curl -fsSL -o pkg.apk "$base/$(echo "$name" | sed 's/+/%2B/g')"
    fi
    echo "package $name"
    tar xzf pkg.apk 2>/dev/null || true
  done
  ls -l lib usr/lib
  cd - >/dev/null
  cp /tmp/oc/opencode "$J/libopencode.so"
  cp /tmp/oc/lib/ld-musl-aarch64.so.1 "$J/libocld.so"
  cp -L "$(ls /tmp/oc/usr/lib/libstdc++.so.6* | head -1)" "$J/libocstdcpp.so"
  cp /tmp/oc/usr/lib/libgcc_s.so.1 "$J/libocgcc.so"
  chmod 755 "$J"/lib*.so
  ls -l "$J"
  for f in libopencode.so libocld.so libocstdcpp.so libocgcc.so; do test -s "$J/$f" || { echo "::error::missing $f"; exit 1; }; done
  rm -rf /tmp/oc
  mkdir -p /tmp/ocx && cd /tmp/ocx
  RG_URL=https://github.com/microsoft/ripgrep-prebuilt/releases/download/v15.0.1/ripgrep-v15.0.1-aarch64-unknown-linux-musl.tar.gz
  RG_SHA=dd3738a4b6e8df0fb3bc3edc5af352c4c39e0d97ad118a23e5176bdc5d48ba08
  CURL_URL=https://github.com/stunnel/static-curl/releases/download/8.23.0-1/curl-linux-aarch64-musl-8.23.0-1.tar.xz
  CURL_SHA=e20f26e5b87c1883608f286f86bdabf39d3b8556e8a8e75dfe205e14bd206199
  curl -fsSL -o rg.tgz "$RG_URL"; echo "$RG_SHA  rg.tgz" | sha256sum -c -
  curl -fsSL -o curl.txz "$CURL_URL"; echo "$CURL_SHA  curl.txz" | sha256sum -c -
  tar xzf rg.tgz; tar xJf curl.txz
  sudo apt-get update -qq && sudo apt-get install -y -qq gcc-aarch64-linux-gnu >/dev/null
  aarch64-linux-gnu-gcc -static -Os -s -o ocexec "$GITHUB_WORKSPACE/android_native/ocexec.c"
  cd - >/dev/null
  cp "$(find /tmp/ocx -type f -name rg | head -1)" "$J/libocrg.so"
  cp "$(find /tmp/ocx -type f -name curl | head -1)" "$J/liboccurl.so"
  cp /tmp/ocx/ocexec "$J/libocexec.so"
  chmod 755 "$J/libocrg.so" "$J/liboccurl.so" "$J/libocexec.so"
  for f in libocrg.so liboccurl.so libocexec.so; do
    file "$J/$f" | tee /dev/stderr | grep -q 'ARM aarch64.*static' || { echo "::error::$f is not a static aarch64 binary"; exit 1; }
  done
  test "$(stat -c%s "$J/libocrg.so")" -gt 1000000 && test "$(stat -c%s "$J/liboccurl.so")" -gt 1000000 \
    || { echo "::error::rg or curl too small"; exit 1; }
  rm -rf /tmp/ocx
  G=android/app/build.gradle.kts
  test -f "$G" || { echo "::error::no $G"; exit 1; }
  cat >> "$G" <<'GRADLE'

android {
    packaging {
        jniLibs {
            keepDebugSymbols += setOf("**/libopencode.so", "**/libocld.so", "**/libocstdcpp.so", "**/libocgcc.so", "**/libocrg.so", "**/liboccurl.so", "**/libocexec.so")
        }
    }
}
GRADLE
  tail -8 "$G"
  df -h /
fi

dart run flutter_launcher_icons
R=android/app/src/main/res
for d in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
  test -f "$R/mipmap-$d/ic_launcher.png" \
    || { echo "::error::flutter_launcher_icons wrote no mipmap-$d/ic_launcher.png — this APK would ship the Flutter logo"; exit 1; }
done
test -f "$R/mipmap-anydpi-v26/ic_launcher.xml" \
  || { echo "::error::no mipmap-anydpi-v26/ic_launcher.xml — the Flutter default icon is still in place"; exit 1; }
test -f "$R/drawable-xxxhdpi/ic_launcher_foreground.png" \
  || { echo "::error::no ic_launcher_foreground — the launch screen has no mark to draw"; exit 1; }
test -f "$R/drawable-xxxhdpi/ic_launcher_monochrome.png" \
  || { echo "::error::no ic_launcher_monochrome — Android 13 themed icons would show a blank square"; exit 1; }
grep -q monochrome "$R/mipmap-anydpi-v26/ic_launcher.xml" \
  || { echo "::error::ic_launcher.xml has no monochrome layer"; exit 1; }
ls -l "$R"/mipmap-*/ic_launcher.png
test -f "$R/raw/telesia_chime.wav" \
  || { echo "::error::no res/raw/telesia_chime.wav — notifications would have no sound"; exit 1; }

SDK="${ANDROID_HOME:-/usr/local/lib/android/sdk}"
SM="$SDK/cmdline-tools/latest/bin/sdkmanager"
VER=28.2.13676358
for i in 1 2 3 4; do
  [ -f "$SDK/ndk/$VER/source.properties" ] && break
  rm -rf "$SDK/.temp" "$HOME/.android/cache"
  NO_COLOR=1 "$SM" --sdk_root="$SDK" --install "ndk;$VER" >/dev/null 2>&1 && [ -f "$SDK/ndk/$VER/source.properties" ] && break
  echo "NDK install attempt $i failed; retrying in 15s"; sleep 15
done
[ -f "$SDK/ndk/$VER/source.properties" ] || { echo "::error::NDK $VER not installed"; ls "$SDK/ndk" 2>/dev/null || true; exit 1; }
echo "NDK $VER ready"; ls "$SDK/ndk"

flutter build apk --"$VARIANT"

if [ "$OPENCODE" = "true" ]; then SUF=""; else SUF="-noopencode"; fi
VERSION=$(awk '/^version:/{print $2}' pubspec.yaml | tr '+' '-')$SUF
OUT="telesia-${VERSION}-${VARIANT}.apk"
cp "build/app/outputs/flutter-apk/app-${VARIANT}.apk" "$OUT"
sha256sum "$OUT" | cut -d' ' -f1 > "$OUT.sha256"
SHA="$(cat "$OUT.sha256")"
ls -l "$OUT"

STRICT=1 bash tools/verify_apk.sh "$OUT"

TAG="apk-${VERSION}"
TITLE="Telesia ${VERSION}"
if [ "$VARIANT" = "debug" ]; then TAG="$TAG-debug"; TITLE="$TITLE (debug)"; fi
if [ "$OPENCODE" = "true" ]; then PRE=""; else PRE="--prerelease"; fi
NOTES="$(mktemp)"
{
  echo "${TITLE} — automated build from \`${GITHUB_SHA}\`."
  echo
  echo "- sha256: \`${SHA}\`"
} > "$NOTES"
gh release view "$TAG" >/dev/null 2>&1 \
  || gh release create "$TAG" $PRE --title "${TITLE}" --notes-file "$NOTES"
gh release upload "$TAG" "$OUT" "$OUT.sha256" --clobber
gh release edit "$TAG" --notes-file "$NOTES"
DL="https://github.com/${REPO}/releases/download/${TAG}/${OUT}"

{
  echo "### Telesia ${VARIANT} APK"
  echo ""
  echo "- download: ${DL}"
  echo "- file: \`${OUT}\`"
  echo "- sha256: \`${SHA}\`"
  echo "- commit: \`${GITHUB_SHA}\`"
} >> "$GITHUB_STEP_SUMMARY"

echo "done: $DL"
