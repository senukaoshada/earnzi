import 'package:url_launcher/url_launcher.dart';

typedef ApkDownloadProgress = void Function(int receivedBytes, int totalBytes);

/// Web fallback: opens the APK download URL externally.
Future<void> downloadAndInstallApk({
  required String url,
  required ApkDownloadProgress onProgress,
}) async {
  final uri = Uri.parse(url);
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } else {
    throw Exception('Could not open download link.');
  }
}
