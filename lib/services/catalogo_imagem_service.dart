import 'dart:math';

import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Imagem do catálogo de um kit ou produto (tabelas `kitimagem` /
/// `produtoimagem`). O arquivo fica no Supabase Storage (bucket público da
/// entidade); a tabela guarda só o caminho, a ordem e o nome original.
class CatalogoImagem {
  const CatalogoImagem({required this.id, required this.caminho, required this.url, this.nomeArquivo, this.ordem = 0});

  final int id;
  final String caminho;
  final String url;
  final String? nomeArquivo;
  final int ordem;
}

/// Imagens do catálogo de uma entidade. Use [CatalogoImagemService.kit] ou
/// [CatalogoImagemService.produto]; as duas têm a mesma estrutura de tabela
/// (`<entidade>imagemid`, `empresaid`, `<entidade>id`, `caminho`,
/// `nomearquivo`, `ordem`) e um bucket próprio.
class CatalogoImagemService {
  const CatalogoImagemService._({required this.entidade, required this.bucket});

  /// Kit: tabela `kitimagem`, bucket `kit-imagens`.
  static const kit = CatalogoImagemService._(entidade: 'kit', bucket: 'kit-imagens');

  /// Produto: tabela `produtoimagem`, bucket `produto-imagens`.
  static const produto = CatalogoImagemService._(entidade: 'produto', bucket: 'produto-imagens');

  /// Item: tabela `itemimagem`, bucket `item-imagens` (sql/compras_10_item_imagem.sql).
  static const item = CatalogoImagemService._(entidade: 'item', bucket: 'item-imagens');

  /// Nome da entidade em minúsculas (`kit`/`produto`), base dos nomes de
  /// tabela, colunas e pastas.
  final String entidade;

  /// Bucket público do Storage com as imagens da entidade.
  final String bucket;

  String get _table => '${entidade}imagem';
  String get _idCol => '${entidade}imagemid';
  String get _donoCol => '${entidade}id';

  StorageFileApi get _storage => SupabaseConfig.client.storage.from(bucket);

  String _urlPublica(String caminho) => _storage.getPublicUrl(caminho);

  Future<List<CatalogoImagem>> listar(int donoId) async {
    final rows = await SupabaseConfig.client
        .from(_table)
        .select('$_idCol,caminho,nomearquivo,ordem')
        .eq(_donoCol, donoId)
        .order('ordem')
        .order(_idCol);
    return [
      for (final r in rows)
        if (r[_idCol] is num && (r['caminho']?.toString() ?? '').isNotEmpty)
          CatalogoImagem(
            id: (r[_idCol] as num).toInt(),
            caminho: r['caminho'].toString(),
            url: _urlPublica(r['caminho'].toString()),
            nomeArquivo: r['nomearquivo']?.toString(),
            ordem: r['ordem'] is num ? (r['ordem'] as num).toInt() : 0,
          ),
    ];
  }

  /// Quantidade de imagens de cada kit/produto (só os que têm alguma), para a
  /// lista indicar no botão de imagens quem já tem imagem carregada.
  Future<Map<int, int>> contarPorDono(List<int> donoIds) async {
    if (donoIds.isEmpty) return const {};
    final rows = await SupabaseConfig.client.from(_table).select(_donoCol).inFilter(_donoCol, donoIds);
    final contagem = <int, int>{};
    for (final r in rows) {
      final id = r[_donoCol];
      if (id is num) contagem.update(id.toInt(), (n) => n + 1, ifAbsent: () => 1);
    }
    return contagem;
  }

  /// Envia o arquivo ao Storage e grava a linha na tabela. Se a gravação da
  /// linha falhar, apaga o arquivo enviado (para não sobrar arquivo solto).
  Future<void> enviar({
    required int donoId,
    required int empresaId,
    required Uint8List bytes,
    required String nomeArquivo,
    required String mimeType,
    required int ordem,
  }) async {
    final ext = _extensao(mimeType, nomeArquivo);
    final sufixo = Random().nextInt(0x7fffffff).toRadixString(16);
    final caminho = 'empresa$empresaId/$entidade$donoId/${DateTime.now().millisecondsSinceEpoch}_$sufixo.$ext';
    await _storage.uploadBinary(caminho, bytes, fileOptions: FileOptions(contentType: mimeType, upsert: false));
    try {
      await SupabaseConfig.client.from(_table).insert({
        'empresaid': empresaId,
        _donoCol: donoId,
        'caminho': caminho,
        'nomearquivo': nomeArquivo,
        'ordem': ordem,
      });
    } catch (e) {
      try {
        await _storage.remove([caminho]);
      } catch (e2) {
        debugPrint('CatalogoImagemService($entidade): falha ao remover arquivo órfão $caminho: $e2');
      }
      rethrow;
    }
  }

  /// Exclui a linha e depois o arquivo (o arquivo é melhor-esforço).
  Future<void> excluir(CatalogoImagem imagem) async {
    await SupabaseConfig.client.from(_table).delete().eq(_idCol, imagem.id);
    try {
      await _storage.remove([imagem.caminho]);
    } catch (e) {
      debugPrint('CatalogoImagemService($entidade): falha ao remover arquivo ${imagem.caminho}: $e');
    }
  }

  /// Bytes do arquivo da imagem, para download.
  Future<Uint8List> baixar(CatalogoImagem imagem) => _storage.download(imagem.caminho);

  /// Nome do arquivo baixado: `<nome do kit/produto> - <nome original>`, com a
  /// extensão do arquivo guardado (a imagem pode ter sido convertida ao ser enviada).
  static String nomeParaDownload(CatalogoImagem imagem, String nomeDono) {
    final ponto = imagem.caminho.lastIndexOf('.');
    final ext = ponto >= 0 ? imagem.caminho.substring(ponto + 1) : 'jpg';
    var base = (imagem.nomeArquivo ?? '').trim();
    final p = base.lastIndexOf('.');
    if (p > 0) base = base.substring(0, p);
    if (base.isEmpty) base = 'imagem ${imagem.id}';
    final nome = '${nomeDono.trim()} - $base'.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    return '$nome.$ext';
  }

  /// Usado ao excluir o kit/produto: remove todas as imagens (linhas e
  /// arquivos). Melhor-esforço: não impede a exclusão se falhar.
  Future<void> excluirTodas(int donoId) async {
    try {
      final imagens = await listar(donoId);
      if (imagens.isEmpty) return;
      await SupabaseConfig.client.from(_table).delete().eq(_donoCol, donoId);
      await _storage.remove([for (final i in imagens) i.caminho]);
    } catch (e) {
      debugPrint('CatalogoImagemService($entidade).excluirTodas id=$donoId falhou: $e');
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
