import 'package:file_picker/file_picker.dart';

/// These callers persist absolute paths for dart:io. Android pickDirectory
/// returns a SAF tree URI, which cannot be passed to Directory or File.
Future<String?> pickLocalDirectoryPath() {
  // ignore: deprecated_member_use
  return FilePicker.getDirectoryPath();
}
