import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';

class FkReference {
  const FkReference({required this.referencingTable, required this.referencingColumn, required this.referencingTitle});
  final String referencingTable;
  final String referencingColumn;
  final String referencingTitle;
}

class FkBlockResult {
  const FkBlockResult({required this.reference});
  final FkReference reference;
}

enum FkDeleteDecisionType { allowed, blocked, unknown }

class FkDeleteDecision {
  const FkDeleteDecision._(this.type, {this.block, this.error});
  final FkDeleteDecisionType type;
  final FkBlockResult? block;
  final Object? error;

  const FkDeleteDecision.allowed() : this._(FkDeleteDecisionType.allowed);
  const FkDeleteDecision.blocked(FkBlockResult block) : this._(FkDeleteDecisionType.blocked, block: block);
  const FkDeleteDecision.unknown(Object error) : this._(FkDeleteDecisionType.unknown, error: error);
}

/// Centralized guard to prevent deleting a PK record that is still referenced
/// as FK in another table.
///
/// This uses the cadastro definitions as the source of truth for FK metadata,
/// so we don't need to hardcode checks per screen/table.
class FkDeleteGuard {
  /// Children that are intentionally deleted together with the parent (cascade
  /// at app level or DB level). References from these tables should not block
  /// deletion.
  static const Map<String, Set<String>> _cascadeChildrenByKeyName = {
    // Receitas: deleting a receita will also delete its ingredientes/materiais.
    'receita': {'ingrediente', 'material'},
    // Kits: deleting a kit will also delete its kitproduto/kitembalagem.
    'kit': {'kitproduto', 'kitembalagem'},
    // Compras: deleting a compra also deletes compraitem.
    'compra': {'compraitem'},
    // Produto cascade page maintains child links.
    'produto': {'produtoreceita'},
    // Cliente: a exclusão apaga também os endereços (generic list _delete).
    'cliente': {'clienteendereco'},
    // Item: as embalagens de compra saem junto (ON DELETE CASCADE no banco).
    // Item já usado em compras continua bloqueado por compraitem.
    'item': {'embalagemcompra'},
  };

  /// Referências que não aparecem como campo nas definições (colunas que o
  /// formulário não mostra).
  static const Map<String, List<FkReference>> _extraInboundReferences = {
    // Receita que virou item: o item ligado aponta para a receita (item.receitaid).
    'receita': [
      FkReference(referencingTable: 'item', referencingColumn: 'receitaid', referencingTitle: 'Item feito pela receita'),
    ],
    'produto': [
      FkReference(referencingTable: 'pedidoproduto', referencingColumn: 'produtoid', referencingTitle: 'Encomenda'),
    ],
    'item': [
      FkReference(referencingTable: 'pedidoadicional', referencingColumn: 'itemid', referencingTitle: 'Adicional de encomenda'),
    ],
    'tipoencomenda': [
      FkReference(referencingTable: 'encomenda', referencingColumn: 'tipoencomendaid', referencingTitle: 'Encomenda'),
    ],
    'localestoque': [
      FkReference(referencingTable: 'estoquelote', referencingColumn: 'localestoqueid', referencingTitle: 'Lote de estoque'),
    ],
  };

  static List<FkReference> _buildInboundReferences({required String table}) {
    final refs = <FkReference>[...?_extraInboundReferences[table]];
    for (final def in Cadastros.all) {
      for (final f in def.fields) {
        final fk = f.fk;
        if (fk == null) continue;
        if (fk.table != table) continue;
        refs.add(FkReference(referencingTable: def.table, referencingColumn: f.column, referencingTitle: def.title));
      }
    }
    return refs;
  }

  static bool _isTableScopedByEmpresa(String table) {
    for (final def in Cadastros.all) {
      if (def.table == table) return def.scopedByEmpresa;
    }
    return false;
  }

  /// O item ou produto já teve lote de estoque (a ligação passa pela tabela
  /// `estoque`). Falha na consulta não bloqueia: o banco também confere.
  static Future<bool> _temLote(String coluna, dynamic id) async {
    try {
      final rows = await SupabaseConfig.client.from('estoquelote').select('estoqueloteid, estoque!inner($coluna)').eq('estoque.$coluna', id).limit(1);
      return rows.isNotEmpty;
    } catch (e) {
      debugPrint('FkDeleteGuard: conferir lotes falhou: $e');
      return false;
    }
  }

  /// Returns a decision about whether deletion is allowed.
  ///
  /// [keyName] should be the cadastro keyName (e.g. 'empresa'). It's used to
  /// apply cascade exclusions.
  ///
  /// If this guard cannot validate references (RLS, missing table/view, network
  /// issues, etc.), it returns [FkDeleteDecisionType.unknown] so callers can
  /// fail-closed (block deletion) and avoid integrity breaches.
  static Future<FkDeleteDecision> checkBeforeDelete({
    required String keyName,
    required String table,
    required dynamic id,
    int? empresaId,
  }) async {
    try {
      final inbound = _buildInboundReferences(table: table);
      if (inbound.isEmpty) return const FkDeleteDecision.allowed();

      if ((table == 'item' || table == 'produto') && await _temLote('${table}id', id)) {
        return FkDeleteDecision.blocked(FkBlockResult(
          reference: FkReference(referencingTable: 'estoquelote', referencingColumn: '${table}id', referencingTitle: 'Estoque'),
        ));
      }

      final ignoredChildren = _cascadeChildrenByKeyName[keyName] ?? const <String>{};

      for (final ref in inbound) {
        if (ignoredChildren.contains(ref.referencingTable)) continue;

        final filters = <String, dynamic>{ref.referencingColumn: id};
        // If the referencing table is scoped by empresa (e.g. item.empresaid), we
        // can strengthen the check to the current empresa to avoid cross-company
        // false positives while still preventing the real breach.
        // Exceção: quando a própria FK é `empresaid` (ex.: excluir Empresa), não
        // sobrescrever o filtro com a empresa logada.
        if (empresaId != null && ref.referencingColumn != 'empresaid' && _isTableScopedByEmpresa(ref.referencingTable)) {
          filters['empresaid'] = empresaId;
        }

        // Existence check (limit 1) for any referencing row.
        // OBS: PostgREST não aceita `select=1`; selecionamos a própria coluna da FK.
        Future<List<Map<String, dynamic>>> query(Map<String, dynamic> f) => SupabaseService.select(
              ref.referencingTable,
              select: ref.referencingColumn,
              filters: f,
              limit: 1,
            );

        List<Map<String, dynamic>> rows;
        try {
          rows = await query(filters);
        } catch (e) {
          // Tabelas-filhas marcadas como "por empresa" que não têm a coluna `empresaid`
          // (ingrediente, material, compraitem, kitembalagem — a empresa vem do pai).
          // Erro 42703 (coluna inexistente) bloqueava TODA exclusão de item. Como o id
          // referenciado é PK única no banco, refazemos a checagem sem o filtro de empresa.
          // SupabaseService.select relança só a mensagem ("column x.empresaid does not exist").
          final msg = e.toString();
          final missingEmpresaCol = filters.containsKey('empresaid') &&
              ref.referencingColumn != 'empresaid' &&
              msg.contains('empresaid') &&
              (msg.contains('42703') || msg.contains('does not exist'));
          if (!missingEmpresaCol) rethrow;
          rows = await query({ref.referencingColumn: id});
        }
        if (rows.isNotEmpty) return FkDeleteDecision.blocked(FkBlockResult(reference: ref));
      }
      return const FkDeleteDecision.allowed();
    } catch (e) {
      debugPrint('FkDeleteGuard.checkBeforeDelete failed for $table($id): $e');
      return FkDeleteDecision.unknown(e);
    }
  }
}
