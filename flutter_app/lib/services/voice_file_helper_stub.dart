import 'dart:typed_data';
import 'package:http/http.dart' as http;

Future<String> createTempVoicePath(String ext) async {
  // record_web records into an in-memory Blob and returns a blob: URL from stop().
  return '';
}

Future<Uint8List> readRecordedAudioBytes(String path) async {
  final uri = Uri.parse(path);
  final res = await http.get(uri);
  if (res.statusCode < 200 || res.statusCode >= 300) {
    throw Exception('Could not read recorded audio.');
  }
  return res.bodyBytes;
}

Future<void> deleteTempVoiceFile(String? path) async {
  // No local temp file on Web.
}
