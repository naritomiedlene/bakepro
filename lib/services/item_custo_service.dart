import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';

/// Os três custos do item (sql/compras_6_tres_custos.sql):
/// - `custounitario`: custo em uso nas receitas (os gatilhos levam às receitas);
/// - `custoultimo`: custo da última compra (por unidade de uso);
/// - `customedio`: médio ponderado das compras dos últimos N dias;
/// - `custoanterior`: o custo que estava nas receitas antes da última troca.
/// O banco recalcula último/médio a cada item de compra e marca
/// `custorevisar`; o usuário escolhe o custo com [aplicar].
class ItemCustoService {
  const ItemCustoService._();

  static const select = 'itemid, nome, custounitario, custoultimo, customedio, custoanterior, '
      'custoorigem, custorevisar, dataultimacompra, unidade:unidadeid(unidade)';

  /// Origem do custo em uso: 'C' cadastro, 'U' último, 'M' médio, 'A' anterior.
  static String origemLabel(String? origem) => switch (origem) {
        'U' => 'Último',
        'M' => 'Médio',
        'A' => 'Anterior',
        _ => 'Cadastro',
      };

  static Future<List<Map<String, dynamic>>> carregar(Iterable<int> itemIds) async {
    final ids = itemIds.toSet().toList();
    if (ids.isEmpty) return const [];
    final rows = await SupabaseConfig.client.from('item').select(select).inFilter('itemid', ids).order('nome');
    return List<Map<String, dynamic>>.from(rows);
  }

  /// Só os itens com "custo a revisar".
  static Future<List<Map<String, dynamic>>> carregarARevisar(Iterable<int> itemIds) async =>
      (await carregar(itemIds)).where((r) => r['custorevisar'] == true).toList();

  /// Quantas receitas usam cada item (como ingrediente ou material).
  static Future<Map<int, int>> contarReceitas(Iterable<int> itemIds) async {
    final ids = itemIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final porItem = <int, Set<int>>{};
    for (final tabela in const ['ingrediente', 'material']) {
      final rows = await SupabaseConfig.client.from(tabela).select('itemid, receitaid').inFilter('itemid', ids);
      for (final r in List<Map<String, dynamic>>.from(rows)) {
        final item = (r['itemid'] as num?)?.toInt();
        final receita = (r['receitaid'] as num?)?.toInt();
        if (item != null && receita != null) (porItem[item] ??= <int>{}).add(receita);
      }
    }
    return {for (final e in porItem.entries) e.key: e.value.length};
  }

  /// [origem]: 'U' último, 'M' médio, 'A' voltar ao anterior, 'K' manter o atual.
  /// Devolve o custo em uso depois da troca.
  static Future<num?> aplicar(int itemId, String origem) async {
    final r = await SupabaseConfig.client.rpc('app_item_aplicar_custo', params: {'p_itemid': itemId, 'p_origem': origem});
    return r is num ? r : parsePtBrNumber(r);
  }

  /// Recalcula último/médio de todos os itens da empresa (ex.: mudou o período do médio).
  static Future<void> recalcularEmpresa(int empresaId) async {
    await SupabaseConfig.client.rpc('app_empresa_recalcular_custo_compra', params: {'p_empresaid': empresaId});
  }

  static num? valor(Map<String, dynamic> row, String coluna) {
    final v = row[coluna];
    return v is num ? v : parsePtBrNumber(v);
  }

  static String unidade(Map<String, dynamic> row) {
    final u = row['unidade'];
    return (u is Map ? u['unidade'] : null)?.toString().trim() ?? '';
  }

  /// "R$ 0,0851/g".
  static String moeda(num? v, String unidade) {
    if (v == null) return '—';
    final txt = 'R\$ ${formatPtBrMoneyThousands(v, decimalDigits: 4)}';
    return unidade.isEmpty ? txt : '$txt/$unidade';
  }

  /// Variação em relação ao custo em uso: "+5%", "-12%"; null se não der para comparar.
  static String? variacao(num? novo, num? atual) {
    if (novo == null || atual == null || atual == 0) return null;
    final p = (novo - atual) / atual * 100;
    if (p.abs() < 0.5) return '=';
    final txt = p.abs() >= 10 ? p.abs().toStringAsFixed(0) : p.abs().toStringAsFixed(1).replaceAll('.', ',');
    return '${p > 0 ? '+' : '-'}$txt%';
  }
}
