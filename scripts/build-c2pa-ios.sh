#!/bin/sh
# Builds the native verifier as a static library for the iOS SDK that Xcode is
# building (PLATFORM_NAME and ARCHS come from Xcode). The app links it with
# -force_load and Dart finds it with DynamicLibrary.process().
set -eu
repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
manifest="$repo_dir/native/c2pa/Cargo.toml"
PATH="$HOME/.cargo/bin:$PATH"
export PATH
: "${CARGO:=cargo}"
platform=${PLATFORM_NAME:-iphoneos}
architectures=${ARCHS:-arm64}
# Xcode's SDKROOT points at the iOS SDK, which breaks host build scripts.
unset SDKROOT
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-27.0}"
set --
for arch in $architectures; do
  case "$platform/$arch" in
    iphoneos/arm64) target=aarch64-apple-ios ;;
    iphonesimulator/arm64) target=aarch64-apple-ios-sim ;;
    iphonesimulator/x86_64) target=x86_64-apple-ios ;;
    *) echo "Unsupported iOS platform/architecture: $platform/$arch" >&2; exit 1 ;;
  esac
  "$CARGO" rustc --locked --release --lib --crate-type staticlib --target "$target" \
    --target-dir "$repo_dir/native/c2pa/target" --manifest-path "$manifest"
  set -- "$@" "$repo_dir/native/c2pa/target/$target/release/libmusha_c2pa.a"
done
output="$repo_dir/native/c2pa/target/ios/$platform"
mkdir -p "$output"
lipo -create "$@" -output "$output/libmusha_c2pa.a"
