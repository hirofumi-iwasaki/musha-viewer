# cargo builds a separate static archive for each simulator slice. CMake's
# iOS defaults can otherwise use the device SDK or the build host's CPU.
set(CMAKE_SYSTEM_NAME iOS)
set(CMAKE_OSX_SYSROOT "$ENV{MUSHA_SIMULATOR_SDK}" CACHE PATH "" FORCE)
set(CMAKE_OSX_DEPLOYMENT_TARGET "$ENV{IPHONEOS_DEPLOYMENT_TARGET}" CACHE STRING "" FORCE)
if("$ENV{CARGO_CFG_TARGET_ARCH}" STREQUAL "x86_64")
  set(CMAKE_SYSTEM_PROCESSOR x86_64)
elseif("$ENV{CARGO_CFG_TARGET_ARCH}" STREQUAL "aarch64")
  set(CMAKE_SYSTEM_PROCESSOR arm64)
else()
  message(FATAL_ERROR "Unsupported simulator CPU")
endif()
set(CMAKE_OSX_ARCHITECTURES "${CMAKE_SYSTEM_PROCESSOR}" CACHE STRING "" FORCE)
# Use portable C in the simulator. In particular, NASM's Mach-O objects
# do not have an iOS Simulator platform tag. Device builds are unaffected.
set(AOM_TARGET_CPU generic CACHE STRING "" FORCE)
