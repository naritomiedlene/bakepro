import 'package:bakepro/supabase/supabase_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Produto de revenda (`produto.tipo` = 'R', sql/produto_revenda.sql):
/// comprado pronto (refrigerante, água...). Não tem receita; o custo é o de
/// 1 unidade de uso do item ligado (`produto.itemid`).
class ProdutoRevenda {
  const ProdutoRevenda._();

  static const fabricado = 'F';
  static const revenda = 'R';

  /// Tipo de item "Revenda" (`tipoitem`), criado pelo SQL com este número.
  static const tipoItemId = 5;

  static bool ehRevenda(Map? produto) => (produto?['tipo'] ?? '').toString().trim().toUpperCase() == revenda;

  /// Os produtos de revenda entre [produtoIds], com as colunas [itemSelect] do
  /// item: linhas `{produtoid, item: {...}}`. Sem o SQL no banco, vazio;
  /// qualquer outra falha é relançada (custo zerado daria lucro errado).
  static Future<List<Map<String, dynamic>>> itens(Iterable<int> produtoIds, String itemSelect) async {
    final ids = produtoIds.toSet().toList();
    final rows = <Map<String, dynamic>>[];
    try {
      for (var i = 0; i < ids.length; i += 100) {
        final bloco = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
        rows.addAll(await SupabaseConfig.client
            .from('produto')
            .select('produtoid,item:itemid($itemSelect)')
            .eq('tipo', revenda)
            .inFilter('produtoid', bloco));
      }
    } on PostgrestException catch (e) {
      // Coluna ou ligação que ainda não existe no banco.
      if (e.code == '42703' || e.code == 'PGRST200') return const [];
      rethrow;
    }
    return rows;
  }

  /// Os itens dos produtos de revenda no formato de `produtoreceita`, como uma
  /// "receita" que rende 1 e é usada inteira (receitaid negativo): as contas
  /// de custo do produto valem sem mudança. É o mesmo formato que o banco grava
  /// na foto dos custos do pedido (app_gravar_pedidofoto).
  static Future<List<Map<String, dynamic>>> comoReceitas(Iterable<int> produtoIds) async => [
        for (final r in await itens(produtoIds, 'itemid,nome,custounitario,unidade:unidadeid(unidade)'))
          if (r['item'] case final Map item)
            {
              'produtoid': r['produtoid'],
              'receitaid': -(item['itemid'] as num).toInt(),
              'quantidadereceita': 1,
              'receita': {
                'nome': item['nome'],
                'custoreceita': item['custounitario'],
                'qtdreceita': 1,
                'unidade': item['unidade'],
              },
            },
      ];
}
