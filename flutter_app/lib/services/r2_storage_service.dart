import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import 'supabase_service.dart';

/// Uploads compressed images to Cloudflare R2 via the EarnZI R2 Worker.
/// - Public avatars -> earnzi-public bucket ($0 unlimited bandwidth CDN)
/// - Private NIC Front/Back, Student ID, BR -> earnzi-private bucket (permanent, admin-only)
class R2StorageService {
  R2StorageService._();
  static final R2StorageService instance = R2StorageService._();

  Future<String> uploadPublicAvatar({
    required Uint8List bytes,
    String contentType = 'image/jpeg',
  }) async {
    if (!AppConfig.isR2Configured) {
      // Demo fallback
      return 'https://ui-avatars.com/api/?name=EarnZI+User&background=2563EB&color=fff&size=256';
    }

    final token = EarnziService.instance.accessToken;
    if (token == null) {
      throw Exception('Please sign in before uploading.');
    }

    final base = AppConfig.r2WorkerUrl.replaceAll(RegExp(r'/+$'), '');
    final resp = await http
        .post(
          Uri.parse('$base/upload/public'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': contentType,
          },
          body: bytes,
        )
        .timeout(const Duration(seconds: 30));

    if (resp.statusCode != 200) {
      throw Exception('Avatar upload failed (${resp.statusCode}): ${resp.body}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final url = data['url']?.toString().trim();
    if (url == null || url.isEmpty || url == 'null') {
      throw Exception('Avatar upload succeeded without a valid public URL.');
    }
    return url;
  }

  /// Uploads a verification document permanently to Cloudflare R2 `earnzi-private`.
  /// [docType] must be one of: 'nic_front', 'nic_back', 'student_id', 'br_doc'.
  Future<String> uploadPrivateDoc({
    required Uint8List bytes,
    required String docType,
    String contentType = 'image/jpeg',
  }) async {
    if (!AppConfig.isR2Configured) {
      // Demo mode placeholder key
      return 'verification/demo/${docType}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    }

    final token = EarnziService.instance.accessToken;
    if (token == null) {
      throw Exception('Please sign in before uploading.');
    }

    final base = AppConfig.r2WorkerUrl.replaceAll(RegExp(r'/+$'), '');
    final resp = await http
        .post(
          Uri.parse('$base/upload/private'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': contentType,
            'X-Doc-Type': docType,
          },
          body: bytes,
        )
        .timeout(const Duration(seconds: 35));

    if (resp.statusCode != 200) {
      throw Exception('Document upload failed (${resp.statusCode}): ${resp.body}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final key = data['key']?.toString().trim();
    if (key == null || key.isEmpty || key == 'null') {
      throw Exception('Document upload succeeded without a valid storage key.');
    }
    return key;
  }
}
