// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:async';
import 'dart:typed_data';

import 'package:bakepro/utils/picked_file_bytes.dart';

/// True when running on a platform where `dart:html` is available.
const bool webFileInputAvailable = true;

Future<PickedFileBytes?> pickWebFileBytes({required String accept, bool captureFromCamera = false}) async {
  final files = await pickWebFilesBytes(accept: accept, captureFromCamera: captureFromCamera);
  return files.isEmpty ? null : files.first;
}

/// Como [pickWebFileBytes], mas com [multiple] deixa escolher vários arquivos
/// de uma vez (na ordem do navegador). Lista vazia se o usuário desistiu.
Future<List<PickedFileBytes>> pickWebFilesBytes({
  required String accept,
  bool multiple = false,
  bool captureFromCamera = false,
}) async {
  // Some browsers (notably Safari/WebKit) can block `input.click()` when the
  // element is not attached to the DOM. Attach it temporarily to be safe.
  final input = html.FileUploadInputElement();
  input.accept = accept;
  input.multiple = multiple;
  input.style.display = 'none';
  if (captureFromCamera) input.setAttribute('capture', 'environment');

  html.document.body?.append(input);

  final completer = Completer<List<PickedFileBytes>>();

  void cleanup() {
    input.value = '';
    input.remove();
  }

  input.onChange.first.then((_) async {
    final lidos = <PickedFileBytes>[];
    try {
      final files = input.files ?? const <html.File>[];
      for (final file in files) {
        final bytes = await _lerArquivo(file);
        if (bytes == null || bytes.isEmpty) continue;
        lidos.add(PickedFileBytes(bytes: bytes, name: file.name, mimeType: file.type.isEmpty ? null : file.type));
      }
    } catch (_) {}
    cleanup();
    completer.complete(lidos);
  });

  try {
    input.click();
  } catch (_) {
    cleanup();
    return const [];
  }

  return completer.future;
}

Future<Uint8List?> _lerArquivo(html.File file) async {
  final reader = html.FileReader();
  reader.onError.first.then((_) {
    try {
      html.window.console.warn('pickWebFilesBytes: FileReader error: ${reader.error}');
    } catch (_) {}
  });
  reader.readAsArrayBuffer(file);
  await reader.onLoadEnd.first;
  final result = reader.result;
  if (result is ByteBuffer) return Uint8List.view(result);
  if (result is Uint8List) return result;
  if (result is List<int>) return Uint8List.fromList(result);
  html.window.console.warn('pickWebFilesBytes: Unexpected FileReader.result type=${result.runtimeType}');
  return null;
}
