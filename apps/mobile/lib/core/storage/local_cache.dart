import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

class CachedJson {
  final dynamic value;
  final DateTime savedAt;

  const CachedJson(this.value, this.savedAt);

  Duration get age => DateTime.now().difference(savedAt);
}

/// Last server responses, kept so screens can open with them while fresh data loads. The
/// hosted server may take a minute to wake up.
class LocalCache {
  /// Null keeps entries in memory only.
  final Future<Directory> Function()? directory;
  final Map<String, CachedJson> _memory = {};

  LocalCache({this.directory});

  Future<Directory?> _folder() async {
    final root = await directory?.call();
    return root == null ? null : Directory('${root.path}/responses');
  }

  Future<File?> _file(String key) async {
    final folder = await _folder();
    return folder == null ? null : File('${folder.path}/${Uri.encodeComponent(key)}.json');
  }

  Future<CachedJson?> read(String key, {required Duration maxAge}) async {
    final entry = _memory[key] ?? await _load(key);
    return entry != null && entry.age <= maxAge ? entry : null;
  }

  Future<CachedJson?> _load(String key) async {
    try {
      final file = await _file(key);
      if (file == null || !await file.exists()) return null;
      final saved = CachedJson(jsonDecode(await file.readAsString()), await file.lastModified());
      // A response that arrived while the file was being read is newer
      return _memory.putIfAbsent(key, () => saved);
    } catch (_) {
      return null; // only a shortcut; the data is fetched anyway
    }
  }

  Future<void> write(String key, Object value) async {
    _memory[key] = CachedJson(value, DateTime.now());
    try {
      final file = await _file(key);
      if (file == null) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(value));
    } catch (_) {
      // Storage full or unavailable: the memory copy still serves this session
    }
  }

  Future<void> clear() async {
    _memory.clear();
    try {
      final folder = await _folder();
      if (folder != null && await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {}
  }
}

final localCacheProvider = Provider<LocalCache>((ref) {
  final useDisk = !kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST');
  return LocalCache(directory: useDisk ? getApplicationCacheDirectory : null);
});
