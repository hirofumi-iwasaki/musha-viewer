#!/bin/sh
# Builds the native verifier and preview decoder for Android with cargo-ndk
# and places the libraries where Gradle packages them (jniLibs/<ABI>/).
# Requires ANDROID_NDK_HOME (or ANDROID_NDK_ROOT) and `cargo install cargo-ndk`.
set -eu
repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
manifest="$repo_dir/native/c2pa/Cargo.toml"
PATH="$HOME/.cargo/bin:$PATH"
export PATH
: "${CARGO:=cargo}"
# An empty ANDROID_NDK_HOME stops cargo-ndk; fall back to the other names.
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  unset ANDROID_NDK_HOME
  ndk=${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_ROOT:-}}
  if [ -n "$ndk" ]; then
    ANDROID_NDK_HOME=$ndk
    export ANDROID_NDK_HOME
  fi
fi
: "${ANDROID_PLATFORM:=29}"
export ANDROID_PLATFORM
export CMAKE_TOOLCHAIN_FILE_aarch64_linux_android="$repo_dir/scripts/android-avif.cmake"
export CMAKE_TOOLCHAIN_FILE_x86_64_linux_android="$repo_dir/scripts/android-avif.cmake"
abis=${MUSHA_ANDROID_ABIS:-"arm64-v8a x86_64"}
set --
for abi in $abis; do
  set -- "$@" -t "$abi"
done
# Google Play requires 16 KB page alignment for native libraries.
export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-Wl,-z,max-page-size=16384"
# cargo-ndk reads the crate's metadata from the working directory, whatever
# --manifest-path says, so run it from the crate.
cd "$repo_dir/native/c2pa"
"$CARGO" ndk --platform "$ANDROID_PLATFORM" "$@" \
  -o "$repo_dir/native/c2pa/target/android/jniLibs" \
  build --locked --release --lib \
  --target-dir "$repo_dir/native/c2pa/target" --manifest-path "$manifest"
