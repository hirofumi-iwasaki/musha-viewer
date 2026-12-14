# Local Snap trial

The development package uses the trial name `musha-viewer-trial`, `grade: devel` and strict confinement. The candidate base is `core24`. Check the required glibc symbols against the base before testing a bundle built on a newer distribution. A build on Ubuntu 24.04 may be needed. The existing GitHub tarball and deb remain separate.

The package stages the Linux release, licenses, GTK, graphics libraries and CJK fonts. Graphical operation uses the desktop, desktop-legacy, wayland, x11 and opengl plugs. Explicit online verification needs the network plug. Verification starts offline. The recipe omits home and removable-media. GTK requests the host portal with `GTK_USE_PORTAL=1`.

## Build and inspect

1. Build Flutter and the native verifier on each target architecture, amd64 and arm64. Run `scripts/package-linux.sh` and `scripts/package-snap-trial.sh` to stage and check the current bundle.
2. Run `snapcraft pack` in a clean Snapcraft environment with access to core24 and the listed packages. The recipe consumes `dist/linux/musha-viewer` from step 1.
3. Run `scripts/package-snap-trial.sh ./<file>.snap` with the actual output file and `unsquashfs` installed. Save the reported SHA-256, host and architecture.
4. On a disposable Ubuntu 26.04 system, verify the hash and origin of the local artifact before installing it with `sudo snap install --dangerous ./<file>.snap`. Run `musha-viewer-trial` and inspect `snap connections musha-viewer-trial`. Remove the trial with `sudo snap remove musha-viewer-trial` when finished.

Test the launcher and icon, both languages, Wayland and X11, offline operation and opt-in verification. Try a single image, canceling access, correct and unrelated folders, identical names with different content, a restart and a disconnected external volume. A portal export may hide the original parent. If identity cannot be verified, require the user to choose an image inside the selected folder. Compare originals after testing and record portal versions.

## Validation so far

The amd64 development container used the standalone snap command and squashfs tools. We assembled a local trial using the recipe's package list, Ubuntu 24.04 libraries and explicit runtime paths. We checked the metadata with `snap pack --check-skeleton`, built the archive with `snap pack`, compared the unpacked files and launched the extracted app under Xvfb. This run used the Debian host runtime for the window test. A separate loader check resolved the app and plugin dependencies from the extracted core24 and staged libraries.

Snapcraft recipe execution, installation with snapd and strict confinement, portal behavior and ARM64 package testing remain pending. See the [development record](../docs/IMPLEMENTATION_0_4_0.md).
