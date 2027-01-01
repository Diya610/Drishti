import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Holds photos until they are uploaded. Callers keep the name, not a path:
/// the app's directory can move between updates.
abstract class PhotoVault {
  Future<void> save(String name, Uint8List bytes);
  Future<Uint8List?> read(String name);
  Future<void> delete(String name);
}

/// Mobile and desktop only; the UI does not offer photos on the web.
class FilePhotoVault implements PhotoVault {
  Future<File> _file(String name) async =>
      File('${(await getApplicationDocumentsDirectory()).path}/pending_$name.jpg');

  @override
  Future<void> save(String name, Uint8List bytes) async {
    await (await _file(name)).writeAsBytes(bytes, flush: true);
  }

  @override
  Future<Uint8List?> read(String name) async {
    final file = await _file(name);
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<void> delete(String name) async {
    final file = await _file(name);
    if (await file.exists()) await file.delete();
  }
}
