import 'package:bakepro/services/catalogo_imagem_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';

class KitTotals {
  const KitTotals({this.totalProdutos, this.totalEmbalagens, this.taxaAdmEmbalagemPct, this.totalItens});

  final num? totalProdutos;
  final num? totalEmbalagens;

  /// Soma das quantidades dos produtos do kit (itens do kit).
  final num? totalItens;

  /// Percentual de taxa administrativa sobre embalagens (`empresasetup.taxaadm`).
  final num? taxaAdmEmbalagemPct;

  /// Embalagens acrescidas da taxa adm (mesma regra da tela de edição do kit).
  num? get totalEmbalagensComTaxa {
    final b = totalEmbalagens;
    if (b == null) return null;
    return b * (1 + ((taxaAdmEmbalagemPct ?? 0) / 100));
  }

  /// "Valor total do kit" exibido na tela de edição: produtos + embalagens com taxa adm.
  num? get totalKitComTaxa {
    final a = totalProdutos;
    final b = totalEmbalagensComTaxa;
    if (a == null && b == null) return null;
    return (a ?? 0) + (b ?? 0);
  }

  num? get totalKit {
    final a = totalProdutos;
    final b = totalEmbalagens;
    if (a == null && b == null) return null;
    return (a ?? 0) + (b ?? 0);
  }
}

class KitService {
  static const String table = 'kit';
  static const String _kitProdutoTable = 'kitproduto';
  static const String _kitEmbalagemTable = 'kitembalagem';

  // Cache do empresasetup por empresa para não repetir a consulta a cada kit da lista.
  static final Map<int, Future<Map<String, dynamic>?>> _setupByEmpresa = {};

  Future<Map<String, dynamic>?> _loadEmpresaSetup(int empresaId) {
    return _setupByEmpresa.putIfAbsent(empresaId, () async {
      try {
        return await SupabaseService.selectSingle('empresasetup', filters: {'empresaid': empresaId});
      } catch (e) {
        debugPrint('KitService load empresasetup failed empresaId=$empresaId: $e');
        _setupByEmpresa.remove(empresaId);
        return null;
      }
    });
  }

  /// Descarta o empresasetup em cache (chamar após salvar "Imposto e taxas da empresa").
  static void clearEmpresaSetupCache() => _setupByEmpresa.clear();

  Future<num?> _loadTaxaAdmPct(int empresaId) async =>
      parsePtBrNumber((await _loadEmpresaSetup(empresaId))?['taxaadm']);

  Future<KitTotals> loadTotals(int kitId, {int? empresaId}) async {
    try {
      final kps = await SupabaseService.select(
        _kitProdutoTable,
        select: 'kitprodutoid,kitid,quantidade, produto:produtoid(valorvenda)',
        filters: {'kitid': kitId},
        orderBy: 'kitprodutoid',
        ascending: true,
        limit: 500,
      );
      final kes = await SupabaseService.select(
        _kitEmbalagemTable,
        select: 'kitembalagemid,kitid,quantidade, item:itemid(custounitario)',
        filters: {'kitid': kitId},
        orderBy: 'kitembalagemid',
        ascending: true,
        limit: 500,
      );

      num? totalProdutos;
      num? totalItens;
      for (final row in kps) {
        final q = parsePtBrNumber(row['quantidade']);
        if (q != null) totalItens = (totalItens ?? 0) + q;
        final produto = row['produto'] is Map ? row['produto'] as Map : null;
        final unit = parsePtBrNumber(produto?['valorvenda']);
        final qty = parsePtBrNumber(row['quantidade']);
        if (unit == null || qty == null) continue;
        totalProdutos = (totalProdutos ?? 0) + (unit * qty);
      }

      num? totalEmbalagens;
      for (final row in kes) {
        final item = row['item'] is Map ? row['item'] as Map : null;
        final rawUnit = item?['custounitario'];
        final unit = parsePtBrNumber(rawUnit);
        final qty = parsePtBrNumber(row['quantidade']);
        if (unit == null || qty == null) continue;
        totalEmbalagens = (totalEmbalagens ?? 0) + (unit * qty);
      }

      final taxaAdmPct = empresaId == null ? null : await _loadTaxaAdmPct(empresaId);

      return KitTotals(totalProdutos: totalProdutos, totalEmbalagens: totalEmbalagens, taxaAdmEmbalagemPct: taxaAdmPct, totalItens: totalItens);
    } catch (e) {
      debugPrint('KitService.loadTotals failed kitId=$kitId: $e');
      rethrow;
    }
  }

  /// Copia o kit para um novo com o nome [novoNome]: mesmos dados (descrição,
  /// classificação, NCM, status), produtos e embalagens. Preços praticados e
  /// imagens do catálogo não são copiados. Se a cópia dos filhos falhar, o kit
  /// novo é desfeito. Retorna o id do kit novo.
  Future<int> copiar(int kitId, {required String novoNome}) async {
    // Só as colunas que o app grava.
    const colunasKit = 'empresaid,descricao,classificacaokitid,ncm,status';
    final original = await SupabaseService.selectSingle(table, select: colunasKit, filters: {'kitid': kitId});
    if (original == null) throw StateError('Kit $kitId não encontrado.');

    final novo = Map<String, dynamic>.from(original)..['nome'] = novoNome.trim();
    final inserido = await SupabaseService.insert(table, novo);
    final novoId = inserido.isEmpty ? null : (inserido.first['kitid'] as num?)?.toInt();
    if (novoId == null) throw StateError('O novo kit não retornou id.');

    try {
      Future<void> copiarFilhos(String tabela, String colunas) async {
        final rows = await SupabaseService.from(tabela).select(colunas).eq('kitid', kitId);
        final copias = [
          for (final r in rows) Map<String, dynamic>.from(r)..['kitid'] = novoId,
        ];
        if (copias.isNotEmpty) await SupabaseService.insertMultiple(tabela, copias);
      }

      await copiarFilhos(_kitProdutoTable, 'produtoid,quantidade');
      await copiarFilhos(_kitEmbalagemTable, 'itemid,quantidade');
      debugPrint('KitService.copiar OK kitId=$kitId -> $novoId');
      return novoId;
    } catch (e) {
      debugPrint('KitService.copiar failed kitId=$kitId (desfazendo $novoId): $e');
      try {
        await deleteCascade(novoId);
      } catch (e2) {
        debugPrint('KitService.copiar: falha ao desfazer o kit $novoId: $e2');
      }
      rethrow;
    }
  }

  /// Deletes a kit and its dependent rows (kitproduto/kitembalagem) to satisfy
  /// FK constraints.
  ///
  /// This is a client-side cascade (multiple requests).
  Future<void> deleteCascade(int kitId) async {
    try {
      // Imagens do catálogo: arquivos no Storage não somem com a cascata do banco.
      await CatalogoImagemService.kit.excluirTodas(kitId);
      await SupabaseService.delete(_kitProdutoTable, filters: {'kitid': kitId});
      await SupabaseService.delete(_kitEmbalagemTable, filters: {'kitid': kitId});
      await SupabaseService.delete(table, filters: {'kitid': kitId});
    } catch (e) {
      debugPrint('KitService.deleteCascade failed kitId=$kitId: $e');
      rethrow;
    }
  }
}
