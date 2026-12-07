import 'dart:io';

/// Normalizes the spelling of a path without resolving file system links.
File absoluteNormalizedFile(File file) => File(
  Uri.file(
    file.absolute.path,
    windows: Platform.isWindows,
  ).normalizePath().toFilePath(windows: Platform.isWindows),
);

String normalizedFilePathKey(String absolutePath) =>
    Platform.isWindows ? absolutePath.toLowerCase() : absolutePath;
