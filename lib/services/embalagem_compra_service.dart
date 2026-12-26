import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/foundation.dart';

/// Embalagens de compra (`embalagemcompra`): formas de comprar um item
/// (fornecedor, marca e tamanho), convertidas para a unidade de uso do item.
/// Leitura para o lançamento e a importação dos itens da compra, e os textos
/// usados nas telas (título, rótulo e "1 emb. = 10.000 g").
class EmbalagemCompraService {
  const EmbalagemCompraService._();

  /// Colunas lidas: a embalagem, o item (nome e unidade de uso) e os nomes de
  /// fornecedor, marca e unidades. `!inner` no item permite filtrar pela empresa.
  static const select = 'embalagemcompraid, itemid, fornecedorid, marcaid, descricao, compraunidadeid, '
      'qtditemporembalagem, conteudoitem, conteudounidadeid, fatorconversao, qtdusoporembalagem, '
      'codigobarras, codigofornecedor, status, precoembalagem, '
      'item:itemid!inner(itemid, nome, empresaid, receitaid, unidade:unidadeid(unidade), apelidos:itemapelido(apelido)), '
      'fornecedor:fornecedorid(nomefantasia), marca:marcaid(nome), '
      'compraunidade:compraunidadeid(unidade), conteudounidade:conteudounidadeid(unidade)';

  /// Embalagens da empresa para escolher no item da compra: só as ativas (mais
  /// [incluirIds], para manter a já escolhida num registro em edição) e só de
  /// itens comprados (não feitos por receita). Ordem: primeiro as do
  /// [fornecedorId] da compra, depois as sem fornecedor, depois as demais; em
  /// cada grupo, pelo nome do item e pelo título da embalagem.
  static Future<List<Map<String, dynamic>>> listarParaCompra({
    required AppSessionController session,
    int? fornecedorId,
    Set<int> incluirIds = const {},
  }) async {
    try {
      var query = SupabaseConfig.client.from('embalagemcompra').select(select);
      final empresaId = session.empresaId;
      if (empresaId != null && !session.todasEmpresas) query = query.eq('item.empresaid', empresaId);
      final rows = List<Map<String, dynamic>>.from(await query.limit(5000));
      final lista = rows.where((r) {
        final id = (r['embalagemcompraid'] as num?)?.toInt();
        final ativa = (r['status'] ?? 'A').toString().trim().toUpperCase() != 'I';
        final item = r['item'];
        final daReceita = item is Map && item['receitaid'] != null;
        return (ativa && !daReceita) || (id != null && incluirIds.contains(id));
      }).toList();

      int grupo(Map<String, dynamic> r) {
        final f = (r['fornecedorid'] as num?)?.toInt();
        if (fornecedorId != null && f == fornecedorId) return 0;
        return f == null ? 1 : 2;
      }

      lista.sort((a, b) {
        final g = grupo(a).compareTo(grupo(b));
        if (g != 0) return g;
        final n = chaveOrdenacaoAlfabetica(itemNome(a)).compareTo(chaveOrdenacaoAlfabetica(itemNome(b)));
        if (n != 0) return n;
        return titulo(a).compareTo(titulo(b));
      });
      return lista;
    } catch (e) {
      debugPrint('EmbalagemCompraService.listarParaCompra failed: $e');
      rethrow;
    }
  }

  /// Uma embalagem com os mesmos dados de [listarParaCompra] (ex.: recém-criada).
  /// Embalagens ativas dos itens [itemIds], agrupadas pelo item (relatório de itens).
  static Future<Map<int, List<Map<String, dynamic>>>> ativasPorItem(List<int> itemIds) async {
    final out = <int, List<Map<String, dynamic>>>{};
    if (itemIds.isEmpty) return out;
    try {
      final rows = List<Map<String, dynamic>>.from(await SupabaseConfig.client
          .from('embalagemcompra')
          .select(select)
          .inFilter('itemid', itemIds)
          .eq('status', 'A')
          .order('embalagemcompraid')
          .limit(5000));
      for (final r in rows) {
        final id = (r['itemid'] as num?)?.toInt();
        if (id != null) out.putIfAbsent(id, () => []).add(r);
      }
    } catch (e) {
      debugPrint('EmbalagemCompraService.ativasPorItem: $e');
    }
    return out;
  }

  static Future<Map<String, dynamic>?> carregar(int embalagemId) async {
    final row = await SupabaseConfig.client.from('embalagemcompra').select(select).eq('embalagemcompraid', embalagemId).maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  static String _embutido(Map<String, dynamic> row, String chave, String coluna) {
    final m = row[chave];
    return (m is Map ? m[coluna] : null)?.toString().trim() ?? '';
  }

  static String itemNome(Map<String, dynamic> row) => _embutido(row, 'item', 'nome');

  static String fornecedorNome(Map<String, dynamic> row) => _embutido(row, 'fornecedor', 'nomefantasia');

  static String marcaNome(Map<String, dynamic> row) => _embutido(row, 'marca', 'nome');

  /// Unidade de compra da embalagem (ex.: Pacote, Fardo, unid).
  static String unidadeCompra(Map<String, dynamic> row) => _embutido(row, 'compraunidade', 'unidade');

  /// Unidade de uso do item (ex.: g).
  static String unidadeUso(Map<String, dynamic> row) {
    final item = row['item'];
    final unidade = item is Map ? item['unidade'] : null;
    return (unidade is Map ? unidade['unidade'] : null)?.toString().trim() ?? '';
  }

  static num? qtdUsoPorEmbalagem(Map<String, dynamic> row) {
    final v = row['qtdusoporembalagem'];
    return v is num ? v : parsePtBrNumber(v);
  }

  /// Número pt-BR com até 4 casas, sem zeros finais (1,0000 -> 1; 2,0100 -> 2,01).
  static String numero(dynamic v) {
    final n = v is num ? v : parsePtBrNumber(v);
    if (n == null) return '';
    return formatPtBrMoneyThousands(n, decimalDigits: 4).replaceFirst(RegExp(r',?0+$'), '');
  }

  /// Ex.: "Fardo · 10 × 1 kg"; "5 kg" quando a unidade de compra é a do
  /// conteúdo e há 1 por embalagem. A descrição (observação) vem depois do
  /// tamanho: "100 g · Preço do Clube da Meire".
  static String titulo(Map<String, dynamic> row) {
    final descricao = row['descricao']?.toString().trim() ?? '';
    return [tamanho(row), descricao].where((s) => s.isNotEmpty).join(' · ');
  }

  /// Só o tamanho, sem a descrição: "Fardo · 10 × 1 kg" (relatório de itens).
  static String tamanho(Map<String, dynamic> row) {
    final unidadeCompra = _embutido(row, 'compraunidade', 'unidade');
    final unidadeConteudo = _embutido(row, 'conteudounidade', 'unidade');
    final porEmb = row['qtditemporembalagem'];
    final porEmbN = porEmb is num ? porEmb : parsePtBrNumber(porEmb);
    final conteudo = [numero(row['conteudoitem']), unidadeConteudo].where((s) => s.isNotEmpty).join(' ');
    final umPorEmbalagem = porEmbN == null || porEmbN == 1;
    final tamanho = umPorEmbalagem ? conteudo : '${numero(porEmbN)} × $conteudo';
    final repeteUnidade = umPorEmbalagem && unidadeCompra.toLowerCase() == unidadeConteudo.toLowerCase();
    return [if (!repeteUnidade) unidadeCompra, tamanho].where((s) => s.isNotEmpty).join(' · ');
  }

  /// "10.000 g": quanto 1 embalagem rende na unidade de uso do item.
  static String equivale(Map<String, dynamic> row) =>
      [numero(qtdUsoPorEmbalagem(row)), unidadeUso(row)].where((s) => s.isNotEmpty).join(' ');

  /// Texto extra da busca (não aparece na lista): apelidos do item e códigos.
  static String textoBusca(Map<String, dynamic> row) {
    final item = row['item'];
    final apelidos = item is Map ? item['apelidos'] : null;
    return [
      if (apelidos is List)
        for (final a in apelidos)
          if (a is Map) (a['apelido'] ?? '').toString().trim(),
      row['codigobarras']?.toString().trim() ?? '',
      row['codigofornecedor']?.toString().trim() ?? '',
    ].where((t) => t.isNotEmpty).join(' ');
  }

  /// Rótulo para escolher a embalagem: "Farinha de trigo — 5 kg · Dona Benta (Atacadão)".
  static String rotulo(Map<String, dynamic> row) {
    final detalhes = [titulo(row), marcaNome(row)].where((s) => s.isNotEmpty).join(' · ');
    final fornecedor = fornecedorNome(row);
    final base = [itemNome(row), detalhes].where((s) => s.isNotEmpty).join(' — ');
    return fornecedor.isEmpty ? base : '$base ($fornecedor)';
  }
}
