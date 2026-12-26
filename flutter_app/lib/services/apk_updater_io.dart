import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

typedef ApkDownloadProgress = void Function(int receivedBytes, int totalBytes);

/// Downloads the latest EarnZI APK into app cache with live progress
/// and launches Android's native in-place "Update App" installer.
Future<void> downloadAndInstallApk({
  required String url,
  required ApkDownloadProgress onProgress,
}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https') {
    throw Exception('Invalid APK update URL. Please use Browser Download.');
  }

  final client = http.Client();
  File? apkFile;
  try {
    final request = http.Request('GET', uri);
    final response =
        await client.send(request).timeout(const Duration(seconds: 25));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Download failed (HTTP ${response.statusCode}). Please try again.',
      );
    }

    final totalBytes = response.contentLength ?? 0;
    final tempDir = await getTemporaryDirectory();
    apkFile = File('${tempDir.path}/EarnZI-latest.apk');
    if (await apkFile.exists()) {
      await apkFile.delete();
    }

    final sink = apkFile.openWrite();
    int received = 0;
    try {
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, totalBytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (received <= 0 || (totalBytes > 0 && received != totalBytes)) {
      throw Exception(
        'Download was interrupted before completing. Please try again.',
      );
    }

    final result = await OpenFilex.open(
      apkFile.path,
      type: 'application/vnd.android.package-archive',
    );
    if (result.type != ResultType.done) {
      throw Exception(
        result.message.isNotEmpty
            ? result.message
            : 'Could not launch Android installer.',
      );
    }
  } catch (_) {
    if (apkFile != null && await apkFile.exists()) {
      try {
        await apkFile.delete();
      } catch (_) {}
    }
    rethrow;
  } finally {
    client.close();
  }
}
