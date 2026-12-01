import 'dart:math';

import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Imagem do catálogo de um kit (tabela `kitimagem`). O arquivo fica no
/// Supabase Storage (bucket [KitImagemService.bucket]); a tabela guarda só o
/// caminho, a ordem e o nome original.
class KitImagem {
  const KitImagem({required this.id, required this.caminho, required this.url, this.nomeArquivo, this.ordem = 0});

  final int id;
  final String caminho;
  final String url;
  final String? nomeArquivo;
  final int ordem;
}

class KitImagemService {
  const KitImagemService();

  /// Bucket público do Storage com as imagens dos kits.
  static const bucket = 'kit-imagens';
  static const _table = 'kitimagem';

  StorageFileApi get _storage => SupabaseConfig.client.storage.from(bucket);

  String _urlPublica(String caminho) => _storage.getPublicUrl(caminho);

  Future<List<KitImagem>> listar(int kitId) async {
    final rows = await SupabaseConfig.client
        .from(_table)
        .select('kitimagemid,caminho,nomearquivo,ordem')
        .eq('kitid', kitId)
        .order('ordem')
        .order('kitimagemid');
    return [
      for (final r in rows)
        if (r['kitimagemid'] is num && (r['caminho']?.toString() ?? '').isNotEmpty)
          KitImagem(
            id: (r['kitimagemid'] as num).toInt(),
            caminho: r['caminho'].toString(),
            url: _urlPublica(r['caminho'].toString()),
            nomeArquivo: r['nomearquivo']?.toString(),
            ordem: r['ordem'] is num ? (r['ordem'] as num).toInt() : 0,
          ),
    ];
  }

  /// Envia o arquivo ao Storage e grava a linha em `kitimagem`. Se a gravação
  /// da linha falhar, apaga o arquivo enviado (para não sobrar arquivo solto).
  Future<void> enviar({
    required int kitId,
    required int empresaId,
    required Uint8List bytes,
    required String nomeArquivo,
    required String mimeType,
    required int ordem,
  }) async {
    final ext = _extensao(mimeType, nomeArquivo);
    final sufixo = Random().nextInt(0x7fffffff).toRadixString(16);
    final caminho = 'empresa$empresaId/kit$kitId/${DateTime.now().millisecondsSinceEpoch}_$sufixo.$ext';
    await _storage.uploadBinary(caminho, bytes, fileOptions: FileOptions(contentType: mimeType, upsert: false));
    try {
      await SupabaseConfig.client.from(_table).insert({
        'empresaid': empresaId,
        'kitid': kitId,
        'caminho': caminho,
        'nomearquivo': nomeArquivo,
        'ordem': ordem,
      });
    } catch (e) {
      try {
        await _storage.remove([caminho]);
      } catch (e2) {
        debugPrint('KitImagemService: falha ao remover arquivo órfão $caminho: $e2');
      }
      rethrow;
    }
  }

  /// Exclui a linha e depois o arquivo (o arquivo é melhor-esforço).
  Future<void> excluir(KitImagem imagem) async {
    await SupabaseConfig.client.from(_table).delete().eq('kitimagemid', imagem.id);
    try {
      await _storage.remove([imagem.caminho]);
    } catch (e) {
      debugPrint('KitImagemService: falha ao remover arquivo ${imagem.caminho}: $e');
    }
  }

  /// Bytes do arquivo da imagem, para download.
  Future<Uint8List> baixar(KitImagem imagem) => _storage.download(imagem.caminho);

  /// Nome do arquivo baixado: `<kit> - <nome original>`, com a extensão do
  /// arquivo guardado (a imagem pode ter sido convertida ao ser enviada).
  static String nomeParaDownload(KitImagem imagem, String nomeKit) {
    final ponto = imagem.caminho.lastIndexOf('.');
    final ext = ponto >= 0 ? imagem.caminho.substring(ponto + 1) : 'jpg';
    var base = (imagem.nomeArquivo ?? '').trim();
    final p = base.lastIndexOf('.');
    if (p > 0) base = base.substring(0, p);
    if (base.isEmpty) base = 'imagem ${imagem.id}';
    final nome = '${nomeKit.trim()} - $base'.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    return '$nome.$ext';
  }

  /// Usado ao excluir o kit: remove todas as imagens (linhas e arquivos).
  /// Melhor-esforço: não impede a exclusão do kit se falhar.
  Future<void> excluirTodas(int kitId) async {
    try {
      final imagens = await listar(kitId);
      if (imagens.isEmpty) return;
      await SupabaseConfig.client.from(_table).delete().eq('kitid', kitId);
      await _storage.remove([for (final i in imagens) i.caminho]);
    } catch (e) {
      debugPrint('KitImagemService.excluirTodas kitId=$kitId falhou: $e');
    }
  }

  static String _extensao(String mime, String nome) {
    switch (mime.toLowerCase()) {
      case 'image/jpeg':
      case 'image/jpg':
        return 'jpg';
      case 'image/png':
        return 'png';
      case 'image/webp':
        return 'webp';
      case 'image/gif':
        return 'gif';
    }
    final ponto = nome.lastIndexOf('.');
    final ext = ponto >= 0 ? nome.substring(ponto + 1).toLowerCase() : '';
    return RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext) ? ext : 'jpg';
  }

  /// Mime a partir do nome do arquivo (quando o seletor não informa o tipo).
  static String? mimePorNome(String nome) {
    final lower = nome.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return null;
  }
}
