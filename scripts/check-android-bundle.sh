#!/usr/bin/env bash
# Inspect a debug-signed trial AAB and APKs generated for an ARM64 device.
set -euo pipefail
bundle="$(realpath "$1")"
bundletool="$(realpath "$2")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
build_tools="$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)"
ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_ROOT:-}}}"
readelf="$(ls "$ndk"/toolchains/llvm/prebuilt/*/bin/llvm-readelf | head -1)"

java -jar "$bundletool" validate --bundle="$bundle"
java -jar "$bundletool" dump manifest --bundle="$bundle" > "$work/manifest.xml"
python3 - "$bundle" "$work/manifest.xml" pubspec.yaml <<'PY'
import re
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile

bundle, manifest, pubspec = sys.argv[1:]
android = '{http://schemas.android.com/apk/res/android}'
root = ET.parse(manifest).getroot()
version = re.search(r'^version:\s*([^+\s]+)\+(\d+)\s*$', open(pubspec).read(), re.M)
assert version, 'pubspec version must include a build number'
assert root.get('package') == 'org.musha.musha_viewer.play', 'unexpected trial ID'
assert root.get(android + 'versionName') == version[1], 'unexpected versionName'
assert root.get(android + 'versionCode') == version[2], 'unexpected AAB versionCode'
uses_sdk = root.find('uses-sdk')
assert uses_sdk is not None and uses_sdk.get(android + 'minSdkVersion') == '29', 'unexpected minSdk'
print('Trial ID, versionName, versionCode:', root.get('package'), version[1], version[2])
print('targetSdk:', uses_sdk.get(android + 'targetSdkVersion'))
permissions = {e.get(android + 'name', '') for e in root if e.tag.startswith('uses-permission')}
print('Permissions:', ', '.join(sorted(permissions)))
assert 'android.permission.INTERNET' in permissions
for permission in ['MANAGE_EXTERNAL_STORAGE', 'WRITE_EXTERNAL_STORAGE', 'READ_EXTERNAL_STORAGE', 'READ_MEDIA_IMAGES']:
    assert 'android.permission.' + permission not in permissions, permission
with ZipFile(bundle) as z:
    names = set(z.namelist())
    libraries = {name for name in names if re.match(r'^[^/]+/lib/[^/]+/[^/]+\.so$', name)}
    abis = {name.split('/')[2] for name in libraries}
    assert abis == {'arm64-v8a'}, f'unexpected bundle ABIs: {abis}'
    for lib in ('libapp.so', 'libflutter.so', 'libmusha_c2pa.so'):
        assert f'base/lib/arm64-v8a/{lib}' in libraries, f'missing {lib}'
    for asset in ('THIRD_PARTY_NOTICES.md', 'assets/rust-licenses.json.gz',
                  'native/c2pa/licenses/libavif-sys-0.18.0+libavif.1.4.2/libavif-LICENSE',
                  'native/c2pa/licenses/libaom-sys-0.18.1+libaom.3.15.3/libaom-PATENTS'):
        assert 'base/assets/flutter_assets/' + asset in names, f'missing {asset}'
    assert b'C2PA official trust lists' in z.read('base/assets/flutter_assets/THIRD_PARTY_NOTICES.md')
    print('Bundle native libraries:', ', '.join(sorted(libraries)))
PY

cat > "$work/device.json" <<'JSON'
{"supportedAbis":["arm64-v8a"],"supportedLocales":["en"],"screenDensity":420,"sdkVersion":35}
JSON
# Ephemeral test key: generated splits cannot be used for a store submission.
keytool -genkeypair -keystore "$work/test.jks" -storepass android -keypass android \
  -alias trial -dname 'CN=Musha Viewer trial' -keyalg RSA -keysize 2048 -validity 1 >/dev/null 2>&1
java -jar "$bundletool" build-apks --bundle="$bundle" --output="$work/trial.apks" \
  --device-spec="$work/device.json" --ks="$work/test.jks" --ks-key-alias=trial \
  --ks-pass=pass:android --key-pass=pass:android
unzip -q "$work/trial.apks" 'splits/*.apk' -d "$work/apks"
mkdir "$work/libs"
expected_code="$(sed -n 's/^version: *[^+]*+\([0-9][0-9]*\) *$/\1/p' pubspec.yaml)"
[[ "$expected_code" =~ ^[0-9]+$ ]]
for apk in "$work"/apks/splits/*.apk; do
  "$build_tools/zipalign" -c -P 16 4 "$apk"
  # Configuration splits inherit the base module's validated minSdk.
  "$build_tools/apksigner" verify --min-sdk-version 29 "$apk"
  badging="$("$build_tools/aapt" dump badging "$apk")"
  package_line="${badging%%$'\n'*}"
  [[ "$package_line" == *"name='org.musha.musha_viewer.play'"* && "$package_line" == *"versionCode='$expected_code'"* ]] || {
    echo "Unexpected split package metadata: $package_line" >&2; exit 1
  }
  unzip -qo "$apk" 'lib/*' -d "$work/libs" || {
    # unzip exits 11 when the split has no native libraries.
    code=$?; [[ $code == 11 ]] || exit "$code"
  }
done
[[ -f "$work/libs/lib/arm64-v8a/libapp.so" && -f "$work/libs/lib/arm64-v8a/libflutter.so" && -f "$work/libs/lib/arm64-v8a/libmusha_c2pa.so" ]]
[[ "$(find "$work/libs/lib" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')" == arm64-v8a ]]
for lib in "$work/libs/lib/arm64-v8a/"*.so; do
  header="$("$readelf" -h "$lib")"
  grep -q AArch64 <<< "$header"
  segments="$("$readelf" -lW "$lib")"
  python3 -c 'import sys
loads = [line.split()[-1] for line in sys.stdin if line.split() and line.split()[0] == "LOAD"]
assert loads and all(int(value, 0) >= 16384 for value in loads), f"bad LOAD alignment: {loads}"' <<< "$segments"
done
symbols="$("$readelf" -sW --dyn-syms "$work/libs/lib/arm64-v8a/libmusha_c2pa.so")"
for symbol in musha_c2pa_verify musha_c2pa_verify_online musha_c2pa_free musha_preview_decode musha_preview_free; do
  grep -qw "$symbol" <<< "$symbols" || { echo "missing $symbol" >&2; exit 1; }
done
sha256sum "$bundle"
echo 'Trial AAB and ARM64 split APK checks passed; no store signing or device test performed.'
