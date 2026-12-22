import 'package:archive/archive_io.dart';

import 'model.dart';

/// Compressed size of every file in an APK, largest first.
List<SizeEntry> analyzeApk(String path) {
  final input = InputFileStream(path);
  try {
    final directory = ZipDirectory()..read(input);
    return [
      for (final file in directory.fileHeaders)
        if (file.compressedSize > 0)
          (
            group: sizeGroup(file.filename),
            path: file.filename,
            bytes: file.compressedSize,
          ),
    ]..sort((a, b) => b.bytes.compareTo(a.bytes));
  } finally {
    input.closeSync();
  }
}

String sizeGroup(String path) => switch (path) {
  _ when path.endsWith('/libapp.so') => 'Dart code',
  _ when path.endsWith('/libflutter.so') => 'Flutter engine',
  _ when path.startsWith('lib/') => 'Other native code',
  _ when path.startsWith('assets/') => 'Assets',
  _ when path.endsWith('.dex') => 'Java and Kotlin',
  _ => 'Android resources',
};
