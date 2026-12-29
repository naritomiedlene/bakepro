import 'dart:math';

import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/picked_file_bytes.dart';
import 'package:bakepro/utils/web_file_input.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Foto de referência da encomenda (tabela `pedidoimagem`).
class EncomendaImagem {
  const EncomendaImagem({required this.id, required this.caminho, this.produtoLinhaId});

  final int id;
  final String caminho;

  /// Linha de `pedidoproduto` da foto; null = vale para a encomenda toda.
  final int? produtoLinhaId;
}

/// Arquivo que não serve como foto; [mensagem] vai para a tela.
class FotoInvalida implements Exception {
  const FotoInvalida(this.mensagem);
  final String mensagem;
}

/// Fotos de referência: bucket privado `pedido-imagens` (sql/encomendas.sql).
class EncomendaImagemService {
  EncomendaImagemService._();

  static const _tabela = 'pedidoimagem';

  /// Limite por arquivo (o mesmo do bucket).
  static const _tamanhoMaximo = 10 * 1024 * 1024;

  static const _tipos = {'jpg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp'};

  static StorageFileApi get _storage => SupabaseConfig.client.storage.from('pedido-imagens');

  /// Extensão pelos primeiros bytes, não pelo nome do arquivo.
  static String? _extensao(Uint8List b) {
    bool tem(int inicio, List<int> marca) =>
        b.length >= inicio + marca.length && [for (var i = 0; i < marca.length; i++) b[inicio + i] == marca[i]].every((v) => v);
    if (tem(0, const [0xFF, 0xD8, 0xFF])) return 'jpg';
    if (tem(0, const [0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (tem(0, const [0x52, 0x49, 0x46, 0x46]) && tem(8, const [0x57, 0x45, 0x42, 0x50])) return 'webp';
    return null;
  }

  /// Abre o seletor. Vazio se o usuário desistiu; lança [FotoInvalida] se
  /// algum arquivo não servir.
  static Future<List<PickedFileBytes>> escolher() async {
    final List<PickedFileBytes> arquivos;
    if (webFileInputAvailable) {
      arquivos = await pickWebFilesBytes(accept: '${_tipos.values.join(',')},.jpg,.jpeg,.png,.webp', multiple: true);
    } else {
      final r = await FilePicker.pickFiles(type: FileType.image, withData: true);
      final f = r?.files.firstOrNull;
      arquivos = [if (f?.bytes != null) PickedFileBytes(bytes: f!.bytes!, name: f.name, mimeType: null)];
    }
    for (final a in arquivos) {
      if (a.bytes.length > _tamanhoMaximo) throw FotoInvalida('A foto "${a.name}" passa de 10 MB. Escolha uma menor.');
      if (_extensao(a.bytes) == null) throw FotoInvalida('"${a.name}" não é uma foto JPG, PNG ou WEBP.');
    }
    return arquivos;
  }

  static Future<List<EncomendaImagem>> listar(int pedidoId) async {
    final rows = await SupabaseConfig.client
        .from(_tabela)
        .select('pedidoimagemid,caminho,pedidoprodutoid')
        .eq('pedidoid', pedidoId)
        .order('pedidoimagemid', ascending: true);
    return [
      for (final r in rows)
        EncomendaImagem(
          id: (r['pedidoimagemid'] as num).toInt(),
          caminho: r['caminho'].toString(),
          produtoLinhaId: (r['pedidoprodutoid'] as num?)?.toInt(),
        ),
    ];
  }

  static Future<Uint8List> baixar(String caminho) => _storage.download(caminho);

  /// Envia a foto e grava a linha. Se a linha falhar, apaga o arquivo.
  static Future<EncomendaImagem> enviar({
    required int pedidoId,
    required int empresaId,
    required Uint8List bytes,
    required String nome,
    int? produtoLinhaId,
  }) async {
    final ext = _extensao(bytes);
    if (ext == null) throw const FotoInvalida('Use uma foto JPG, PNG ou WEBP.');
    final sufixo = Random().nextInt(0x7fffffff).toRadixString(16);
    final caminho = 'empresa$empresaId/pedido$pedidoId/${DateTime.now().millisecondsSinceEpoch}_$sufixo.$ext';
    await _storage.uploadBinary(caminho, bytes, fileOptions: FileOptions(contentType: _tipos[ext], upsert: false));
    try {
      final r = await SupabaseService.insert(_tabela, {
        'empresaid': empresaId,
        'pedidoid': pedidoId,
        'pedidoprodutoid': produtoLinhaId,
        'caminho': caminho,
        'nomearquivo': nome,
      });
      return EncomendaImagem(id: (r.first['pedidoimagemid'] as num).toInt(), caminho: caminho, produtoLinhaId: produtoLinhaId);
    } catch (_) {
      await removerArquivos([caminho]);
      rethrow;
    }
  }

  static Future<void> excluir(int id, String caminho) async {
    await SupabaseService.delete(_tabela, filters: {'pedidoimagemid': id});
    await removerArquivos([caminho]);
  }

  /// Apaga arquivos do Storage (melhor-esforço).
  static Future<void> removerArquivos(List<String> caminhos) async {
    if (caminhos.isEmpty) return;
    try {
      await _storage.remove(caminhos);
    } catch (e) {
      debugPrint('Encomenda: remover foto falhou: $e');
    }
  }
}
