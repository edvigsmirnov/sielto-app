import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// `LOCALE_NAME_MAX_LENGTH`, in UTF-16 units with the closing zero.
const int _maxLength = 85;

/// The Region format of the Windows user, such as `de-DE`. Empty when Windows
/// names none. Windows only.
String windowsRegionFormatName() {
  final int Function(Pointer<Utf16>, int) getUserDefaultLocaleName =
      DynamicLibrary.open('kernel32.dll').lookupFunction<
        Int32 Function(Pointer<Utf16>, Int32),
        int Function(Pointer<Utf16>, int)
      >('GetUserDefaultLocaleName');
  final Pointer<Utf16> name = calloc<Uint16>(_maxLength).cast<Utf16>();
  try {
    final int length = getUserDefaultLocaleName(name, _maxLength);
    return length == 0 ? '' : name.toDartString();
  } finally {
    calloc.free(name);
  }
}
