// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

/// True quando o download pelo navegador está disponível (só na web).
const bool webFileDownloadAvailable = true;

/// Salva [bytes] como arquivo pelo navegador (pasta de downloads).
/// Usa um link temporário com `download`; com URL de outro domínio o
/// navegador ignoraria o nome e só abriria a imagem, por isso o arquivo vai
/// como blob local.
void downloadWebFileBytes(Uint8List bytes, {required String fileName, String? mimeType}) {
  final blob = html.Blob([bytes], mimeType ?? 'application/octet-stream');
  final url = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: url)
    ..download = fileName
    ..style.display = 'none';
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  // Dá tempo ao navegador de iniciar o download antes de liberar o blob.
  Future<void>.delayed(const Duration(seconds: 30), () => html.Url.revokeObjectUrl(url));
}
