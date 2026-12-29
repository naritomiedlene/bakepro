import 'dart:math';

import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/picked_file_bytes.dart';
import 'package:bakepro/utils/web_file_input.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Comprovante de pagamento de um pedido (tabela `pedidocomprovante`).
class PedidoComprovante {
  const PedidoComprovante({required this.id, required this.caminho, this.nomeArquivo, this.data});

  final int id;
  final String caminho;
  final String? nomeArquivo;
  final DateTime? data;

  bool get ehPdf => caminho.toLowerCase().endsWith('.pdf');

  String get nome => (nomeArquivo ?? '').trim().isEmpty ? 'Comprovante $id' : nomeArquivo!.trim();
}

/// Arquivo que não serve como comprovante (tipo ou tamanho); [mensagem] vai
/// para a tela.
class ComprovanteInvalido implements Exception {
  const ComprovanteInvalido(this.mensagem);
  final String mensagem;
}

/// Comprovantes de pagamento: o arquivo fica no bucket privado
/// `pedido-comprovantes` (sql/pedido_comprovante.sql) e só abre com login.
class PedidoComprovanteService {
  PedidoComprovanteService._();

  static const _tabela = 'pedidocomprovante';

  /// Limite por arquivo (o mesmo do bucket).
  static const _tamanhoMaximo = 10 * 1024 * 1024;

  static StorageFileApi get _storage => SupabaseConfig.client.storage.from('pedido-comprovantes');

  /// Extensão guardada → tipo do arquivo.
  static const _tipos = {
    'jpg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'pdf': 'application/pdf',
  };

  static String mimeDoCaminho(String caminho) => _tipos[caminho.split('.').last.toLowerCase()] ?? 'application/octet-stream';

  /// Extensão pelo conteúdo (primeiros bytes), não pelo nome: o arquivo do
  /// banco/WhatsApp às vezes vem sem extensão ou com a extensão errada.
  static String? _extensaoPeloConteudo(Uint8List b) {
    bool temEm(int inicio, List<int> marca) {
      if (b.length < inicio + marca.length) return false;
      for (var i = 0; i < marca.length; i++) {
        if (b[inicio + i] != marca[i]) return false;
      }
      return true;
    }

    if (temEm(0, const [0xFF, 0xD8, 0xFF])) return 'jpg';
    if (temEm(0, const [0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (temEm(0, const [0x52, 0x49, 0x46, 0x46]) && temEm(8, const [0x57, 0x45, 0x42, 0x50])) return 'webp';
    if (temEm(0, const [0x25, 0x50, 0x44, 0x46])) return 'pdf';
    return null;
  }

  /// Abre o seletor (imagem ou PDF). Null se o usuário desistiu; lança
  /// [ComprovanteInvalido] se o arquivo não servir.
  static Future<PickedFileBytes?> escolher() async {
    PickedFileBytes? arquivo;
    if (webFileInputAvailable) {
      arquivo = await pickWebFileBytes(accept: '${_tipos.values.join(',')},.jpg,.jpeg,.png,.webp,.pdf');
    } else {
      final r = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
        withData: true,
      );
      final f = r?.files.firstOrNull;
      if (f != null && f.bytes != null) arquivo = PickedFileBytes(bytes: f.bytes!, name: f.name, mimeType: null);
    }
    if (arquivo == null) return null;
    if (arquivo.bytes.length > _tamanhoMaximo) throw const ComprovanteInvalido('O arquivo passa de 10 MB. Escolha um menor.');
    if (_extensaoPeloConteudo(arquivo.bytes) == null) {
      throw const ComprovanteInvalido('Use uma imagem (JPG, PNG ou WEBP) ou um PDF.');
    }
    return arquivo;
  }

  /// Comprovantes do pedido, mais recente primeiro.
  static Future<List<PedidoComprovante>> listar(int pedidoId) async {
    final rows = await SupabaseConfig.client
        .from(_tabela)
        .select('pedidocomprovanteid,caminho,nomearquivo,datacriacao')
        .eq('pedidoid', pedidoId)
        .order('pedidocomprovanteid', ascending: false);
    return [
      for (final r in rows)
        PedidoComprovante(
          id: (r['pedidocomprovanteid'] as num).toInt(),
          caminho: r['caminho'].toString(),
          nomeArquivo: r['nomearquivo']?.toString(),
          data: DateTime.tryParse(r['datacriacao']?.toString() ?? '')?.toLocal(),
        ),
    ];
  }

  /// Quantos comprovantes cada pedido tem (só os que têm algum). Se a
  /// consulta falhar, devolve vazio: a lista de pedidos abre do mesmo jeito.
  static Future<Map<int, int>> contarPorPedido(List<int> pedidoIds) async {
    if (pedidoIds.isEmpty) return const {};
    try {
      final rows = await SupabaseConfig.client.from(_tabela).select('pedidoid').inFilter('pedidoid', pedidoIds);
      final n = <int, int>{};
      for (final r in rows) {
        final id = r['pedidoid'];
        if (id is num) n.update(id.toInt(), (v) => v + 1, ifAbsent: () => 1);
      }
      return n;
    } catch (e) {
      debugPrint('Comprovantes: contar falhou: $e');
      return const {};
    }
  }

  /// Envia o arquivo e grava a linha. Se a linha falhar, apaga o arquivo.
  /// [pedidoPagamentoId]: pagamento da encomenda (sinal, parcela ou saldo).
  static Future<void> enviar({required int pedidoId, required int empresaId, required PickedFileBytes arquivo, int? pedidoPagamentoId}) async {
    final ext = _extensaoPeloConteudo(arquivo.bytes);
    if (ext == null) throw const ComprovanteInvalido('Use uma imagem (JPG, PNG ou WEBP) ou um PDF.');
    final sufixo = Random().nextInt(0x7fffffff).toRadixString(16);
    final caminho = 'empresa$empresaId/pedido$pedidoId/${DateTime.now().millisecondsSinceEpoch}_$sufixo.$ext';
    await _storage.uploadBinary(caminho, arquivo.bytes, fileOptions: FileOptions(contentType: _tipos[ext], upsert: false));
    try {
      await SupabaseConfig.client.from(_tabela).insert({
        'empresaid': empresaId,
        'pedidoid': pedidoId,
        'caminho': caminho,
        'nomearquivo': arquivo.name,
        if (pedidoPagamentoId != null) 'pedidopagamentoid': pedidoPagamentoId,
      });
    } catch (_) {
      await removerArquivos([caminho]);
      rethrow;
    }
  }

  static Future<Uint8List> baixar(PedidoComprovante c) => _storage.download(c.caminho);

  /// Exclui a linha e depois o arquivo.
  static Future<void> excluir(PedidoComprovante c) async {
    await SupabaseConfig.client.from(_tabela).delete().eq('pedidocomprovanteid', c.id);
    await removerArquivos([c.caminho]);
  }

  /// Apaga arquivos do Storage (melhor-esforço). Ao excluir um pedido, as
  /// linhas somem com a cascata do banco, mas os arquivos não.
  static Future<void> removerArquivos(List<String> caminhos) async {
    if (caminhos.isEmpty) return;
    try {
      await _storage.remove(caminhos);
    } catch (e) {
      debugPrint('Comprovantes: remover arquivo falhou: $e');
    }
  }
}
