import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A photo chosen as proof that a refund was paid back.
class ProofPhoto {
  final String name;
  final Uint8List bytes;

  const ProofPhoto({required this.name, required this.bytes});

  bool get isPng => bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50;
  bool get isJpeg => bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;

  /// Why this file cannot be used, or null when it is fine.
  String? get problem => bytes.length > 5 * 1024 * 1024
      ? 'Choose a photo no larger than 5 MB.'
      : isPng || isJpeg
      ? null
      : 'Choose a JPG or PNG photo.';
}

/// SCRUM-32: proof photos live in a private bucket. Access is enforced by
/// database/refund_proof.sql.
class RefundProof {
  static const bucket = 'refund-proofs';

  static StorageFileApi get _files =>
      Supabase.instance.client.storage.from(bucket);

  static Future<ProofPhoto?> pick() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png'],
    );
    if (file == null) return null;
    return ProofPhoto(name: file.name, bytes: await file.readAsBytes());
  }

  /// Saves the photo and returns its path for `refunds.proof_path`.
  static Future<String> upload(String refundId, ProofPhoto photo) async {
    final type = photo.isPng ? 'png' : 'jpeg';
    final path = '$refundId/${DateTime.now().millisecondsSinceEpoch}.$type';
    await _files.uploadBinary(
      path,
      photo.bytes,
      fileOptions: FileOptions(contentType: 'image/$type'),
    );
    return path;
  }

  /// A private link that stops working after 10 minutes.
  static Future<String> link(String path) => _files.createSignedUrl(path, 600);

  static String errorMessage(Object error) {
    final text = error.toString();
    return text.contains('Bucket not found') || text.contains('proof_path')
        ? 'Refund photos are not set up yet. Run database/refund_proof.sql in Supabase.'
        : 'The refund was not saved. Check your connection and try again.';
  }
}
