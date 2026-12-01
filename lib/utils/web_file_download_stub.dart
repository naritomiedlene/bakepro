import 'dart:typed_data';

/// True quando o download pelo navegador está disponível (só na web).
const bool webFileDownloadAvailable = false;

/// Fora da web não faz nada.
void downloadWebFileBytes(Uint8List bytes, {required String fileName, String? mimeType}) {}
