import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

Future<String> createTempVoicePath(String ext) async {
  final dir = await getTemporaryDirectory();
  final ts = DateTime.now().millisecondsSinceEpoch;
  return '${dir.path}${Platform.pathSeparator}earnzi_voice_$ts.$ext';
}

Future<Uint8List> readRecordedAudioBytes(String path) async {
  final file = File(path);
  return file.readAsBytes();
}

Future<void> deleteTempVoiceFile(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {}
}
