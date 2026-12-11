import 'dart:ffi';

import 'package:ffi/ffi.dart';

const _invalidFileAttributes = 0xFFFFFFFF;
const _fileAttributeOffline = 0x1000;
const _fileAttributeRecallOnOpen = 0x40000;
const _fileAttributeRecallOnDataAccess = 0x400000;

/// Whether Windows file attributes describe a cloud placeholder (OneDrive
/// Files On-Demand and other cloud files providers) whose data would be
/// downloaded when read.
bool isCloudPlaceholderAttributes(int attributes) =>
    attributes != _invalidFileAttributes &&
    attributes &
            (_fileAttributeOffline |
                _fileAttributeRecallOnOpen |
                _fileAttributeRecallOnDataAccess) !=
        0;

typedef _GetFileAttributesNative = Uint32 Function(Pointer<Utf16>);
typedef _GetFileAttributesDart = int Function(Pointer<Utf16>);

_GetFileAttributesDart? _getFileAttributes;

/// Reports whether reading [path] avoids a cloud download. Used to skip
/// adjacent-image prefetching of placeholders; opening a file still reads it.
Future<bool> windowsAvailableOffline(String path) async {
  final getFileAttributes = _getFileAttributes ??=
      DynamicLibrary.open('kernel32.dll')
          .lookupFunction<_GetFileAttributesNative, _GetFileAttributesDart>(
            'GetFileAttributesW',
          );
  final native = path.toNativeUtf16();
  try {
    final attributes = getFileAttributes(native);
    return attributes != _invalidFileAttributes &&
        !isCloudPlaceholderAttributes(attributes);
  } finally {
    calloc.free(native);
  }
}
