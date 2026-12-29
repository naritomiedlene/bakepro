import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pdf/widgets.dart' as pw;

/// Prepara o logo da empresa ([origem]) para o PDF: reduz a imagem (o cadastro
/// aceita arquivos de alguns MB) e troca a transparência por branco.
///
/// Sai em preto e branco (na bobina e no A4), com o contraste esticado para
/// continuar legível: fundo branco e desenho preto (logo de fundo escuro é
/// invertido).
/// Devolve null se a imagem não abrir (o documento sai sem logo).
Future<pw.ImageProvider?> logoParaPdf(ImageProvider origem) async {
  try {
    final imagem = await _abrir(ResizeImage(origem, width: 480)).timeout(const Duration(seconds: 8));
    final w = imagem.width, h = imagem.height;
    final dados = await imagem.toByteData(format: ui.ImageByteFormat.rawRgba);
    imagem.dispose();
    if (dados == null) return null;
    final px = Uint8List.fromList(dados.buffer.asUint8List(dados.offsetInBytes, dados.lengthInBytes));
    // rawRgba já vem multiplicado pela transparência: sobre o branco, basta
    // somar o que falta para o opaco.
    for (var i = 0; i < px.length; i += 4) {
      final falta = 255 - px[i + 3];
      for (var c = 0; c < 3; c++) {
        px[i + c] = (px[i + c] + falta).clamp(0, 255);
      }
      px[i + 3] = 255;
    }
    _cinzaComContraste(px, w, h);
    return pw.RawImage(bytes: px, width: w, height: h);
  } catch (e) {
    debugPrint('logoParaPdf: não foi possível preparar o logo: $e');
    return null;
  }
}

/// Foto para o PDF, colorida e reduzida (as do celular têm vários MB). Null se
/// a imagem não abrir.
Future<pw.ImageProvider?> fotoParaPdf(ImageProvider origem) async {
  try {
    final imagem = await _abrir(ResizeImage(origem, width: 480)).timeout(const Duration(seconds: 8));
    final w = imagem.width, h = imagem.height;
    final dados = await imagem.toByteData(format: ui.ImageByteFormat.rawRgba);
    imagem.dispose();
    if (dados == null) return null;
    return pw.RawImage(bytes: Uint8List.fromList(dados.buffer.asUint8List(dados.offsetInBytes, dados.lengthInBytes)), width: w, height: h);
  } catch (e) {
    debugPrint('fotoParaPdf: não foi possível preparar a foto: $e');
    return null;
  }
}

void _cinzaComContraste(Uint8List px, int w, int h) {
  final luz = Uint8List(w * h);
  for (var i = 0, p = 0; i < luz.length; i++, p += 4) {
    luz[i] = (px[p] * 299 + px[p + 1] * 587 + px[p + 2] * 114) ~/ 1000;
  }
  // Fundo do logo: média do contorno da imagem.
  var soma = 0;
  for (var x = 0; x < w; x++) {
    soma += luz[x] + luz[(h - 1) * w + x];
  }
  for (var y = 0; y < h; y++) {
    soma += luz[y * w] + luz[y * w + w - 1];
  }
  var fundo = soma ~/ (2 * (w + h));
  // Fundo escuro: inverte, para não imprimir um quadrado todo preto.
  if (fundo < 128) {
    for (var i = 0; i < luz.length; i++) {
      luz[i] = 255 - luz[i];
    }
    fundo = 255 - fundo;
  }
  // O fundo (com folga para variações da imagem) vira branco.
  final branco = fundo - 12;
  final contagem = List<int>.filled(256, 0);
  var desenho = 0;
  for (final l in luz) {
    if (l < branco) {
      contagem[l]++;
      desenho++;
    }
  }
  // Ponto preto: o tom que deixa 15% do desenho abaixo dele.
  var preto = 0;
  for (var n = contagem[0]; preto < branco - 20 && n < desenho * 0.15; n += contagem[preto]) {
    preto++;
  }
  for (var i = 0, p = 0; i < luz.length; i++, p += 4) {
    final v = ((luz[i] - preto) * 255 / (branco - preto)).round().clamp(0, 255);
    px[p] = px[p + 1] = px[p + 2] = v;
  }
}

Future<ui.Image> _abrir(ImageProvider origem) {
  final pronto = Completer<ui.Image>();
  final stream = origem.resolve(ImageConfiguration.empty);
  late final ImageStreamListener ouvinte;
  ouvinte = ImageStreamListener(
    (info, _) {
      if (!pronto.isCompleted) pronto.complete(info.image.clone());
      info.dispose();
      stream.removeListener(ouvinte);
    },
    onError: (e, s) {
      if (!pronto.isCompleted) pronto.completeError(e, s);
      stream.removeListener(ouvinte);
    },
  );
  stream.addListener(ouvinte);
  return pronto.future;
}
