import 'dart:ui' as ui;

import 'package:bakepro/openai/openai_config.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Leitura da nota pela foto (IA) e endereço da página oficial da NFC-e na
/// SEFAZ (pelo QR Code ou pela chave de acesso), que o usuário abre para
/// conferir os itens.
class NfceQrCodeService {
  NfceQrCodeService._();

  /// Texto do QR Code da foto, ou null se não achar.
  ///
  /// A foto é aberta e reduzida pelo navegador (rápido e sem travar a tela);
  /// entre uma tentativa e outra a tela respira, para o círculo de espera girar.
  static Future<String?> lerQrCode(Uint8List bytes) async {
    for (final largura in const [1400, 2200]) {
      final foto = await _abrir(bytes, largura);
      if (foto == null) return null;
      // Na foto da nota inteira o QR é pequeno e fica no rodapé: tenta o
      // rodapé primeiro (menor e mais rápido) e depois a foto toda.
      final tentativas = <img.Image Function()>[
        () => _recorteBaixo(foto, 0.35),
        () => _recorteBaixo(foto, 0.6),
        () => foto,
      ];
      for (final t in tentativas) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
        final texto = _decodificar(t());
        if (texto != null) return texto;
      }
    }
    return null;
  }

  /// Abre a foto já reduzida à largura dada (sem aumentar), com a rotação da câmera aplicada.
  static Future<img.Image?> _abrir(Uint8List bytes, int largura) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: largura, allowUpscaling: false);
      final quadro = await codec.getNextFrame();
      final imagem = quadro.image;
      final dados = await imagem.toByteData(format: ui.ImageByteFormat.rawRgba);
      final w = imagem.width;
      final h = imagem.height;
      imagem.dispose();
      codec.dispose();
      if (dados == null) return null;
      return img.Image.fromBytes(width: w, height: h, bytes: dados.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
    } catch (e) {
      debugPrint('QR Code: não consegui abrir a imagem: $e');
      return null;
    }
  }

  /// Chave de acesso (44 dígitos) dentro do texto do QR Code.
  static String? chaveDoQrCode(String texto) => RegExp(r'\d{44}').firstMatch(texto)?.group(0);

  /// Endereço do QR Code que dá para consultar (página da SEFAZ).
  static bool qrCodeDeConsulta(String texto) {
    final uri = Uri.tryParse(texto.trim());
    return uri != null && uri.hasScheme && uri.host.toLowerCase().endsWith('.gov.br') && chaveDoQrCode(texto) != null;
  }

  /// Lê a nota da foto pela IA e guarda o endereço da página da SEFAZ (do
  /// QR Code ou montado pela chave de acesso), para o usuário conferir os
  /// itens oficiais. A SEFAZ não aceita consulta automática: só a pessoa abre.
  static Future<NotaLidaDaImagem> lerNotaDaImagem(Uint8List bytes) => lerNotaDasImagens([bytes]);

  /// Como [lerNotaDaImagem], para a nota fotografada em partes (na ordem):
  /// todas vão juntas para a IA, e o QR Code é procurado da última para a
  /// primeira (ele fica no rodapé).
  static Future<NotaLidaDaImagem> lerNotaDasImagens(List<Uint8List> imagens) async {
    if (OpenAiConfig.endpoint.isEmpty) {
      throw Exception('A leitura por foto não está configurada (chave do OpenAI).');
    }
    // Deixa a tela de espera aparecer antes do trabalho pesado (no web roda na mesma thread).
    await Future<void>.delayed(const Duration(milliseconds: 60));
    String? urlQr;
    for (final bytes in imagens.reversed) {
      final qr = await lerQrCode(bytes);
      if (qr != null && qrCodeDeConsulta(qr)) {
        urlQr = qr.trim();
        break;
      }
    }
    debugPrint(urlQr != null ? 'QR Code da NFC-e encontrado.' : 'QR Code da NFC-e não encontrado na foto.');
    final nota = await OpenAiConfig.extractCompraNota(imagensBytes: imagens);
    final chave = nota.chaveAcesso;
    return NotaLidaDaImagem(nota, urlSefaz: urlQr ?? (chave == null ? null : urlConsultaPelaChave(chave)), qrCodeLido: urlQr != null);
  }

  /// Página de consulta da SEFAZ montada com a chave (formato do QR Code
  /// versão 3, sem o código de segurança). Por enquanto só SP (UF 35).
  static String? urlConsultaPelaChave(String chave) {
    const consultaPorUf = {'35': 'https://www.nfce.fazenda.sp.gov.br/qrcode?p='};
    if (chave.length != 44) return null;
    final base = consultaPorUf[chave.substring(0, 2)];
    if (base == null) return null;
    return '$base$chave|3|1';
  }

  static img.Image _recorteBaixo(img.Image i, double fracao) {
    final altura = (i.height * fracao).round();
    return img.copyCrop(i, x: 0, y: i.height - altura, width: i.width, height: altura);
  }

  static String? _decodificar(img.Image imagem) {
    final pixels = imagem.convert(numChannels: 4).getBytes(order: img.ChannelOrder.abgr).buffer.asInt32List();
    final fonte = RGBLuminanceSource(imagem.width, imagem.height, pixels);
    final dicas = DecodeHints()..put(DecodeHintType.tryHarder);
    for (final bitmap in [BinaryBitmap(HybridBinarizer(fonte)), BinaryBitmap(GlobalHistogramBinarizer(fonte))]) {
      try {
        return QRCodeReader().decode(bitmap, hints: dicas).text;
      } catch (_) {
        // Não achou com este binarizador: tenta o próximo.
      }
    }
    return null;
  }
}

class NotaLidaDaImagem {
  NotaLidaDaImagem(this.nota, {this.urlSefaz, this.qrCodeLido = false});

  /// O QR Code da NFC-e foi achado na foto.
  final bool qrCodeLido;

  /// Como a nota foi lida, para mostrar na importação.
  String get origem => qrCodeLido ? 'Foto (IA) · QR Code lido' : 'Foto (IA)';

  final ImportedCompraNota nota;

  /// Página da nota na SEFAZ (para o usuário conferir), ou null.
  final String? urlSefaz;
}
