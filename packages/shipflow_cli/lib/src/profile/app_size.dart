import 'dart:io';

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

/// Size of every file in an iOS app bundle, largest first.
List<SizeEntry> analyzeIosApp(Directory app) => [
  for (final file in app.listSync(recursive: true).whereType<File>())
    () {
      final path = file.path.substring(app.path.length + 1);
      return (group: iosSizeGroup(path), path: path, bytes: file.lengthSync());
    }(),
]..sort((a, b) => b.bytes.compareTo(a.bytes));

String iosSizeGroup(String path) => switch (path) {
  'Frameworks/App.framework/App' => 'Dart code',
  _ when path.contains('/flutter_assets/') => 'Assets',
  _ when path.startsWith('Frameworks/Flutter.framework/') => 'Flutter engine',
  _ when path.startsWith('Frameworks/') => 'Other native code',
  _ when !path.contains('/') && !path.contains('.') => 'Other native code',
  _ => 'Platform resources',
};

String sizeGroup(String path) => switch (path) {
  _ when path.endsWith('/libapp.so') => 'Dart code',
  _ when path.endsWith('/libflutter.so') => 'Flutter engine',
  _ when path.startsWith('lib/') => 'Other native code',
  _ when path.startsWith('assets/') => 'Assets',
  _ when path.endsWith('.dex') => 'Java and Kotlin',
  _ => 'Platform resources',
};
