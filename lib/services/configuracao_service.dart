import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';

/// Configurações de comportamento das funcionalidades, por empresa.
///
/// Tabela `configuracao` (chave/valor): uma linha por empresa e chave.
/// Sem linha gravada, vale o padrão da chave (o comportamento anterior do app).
class ConfiguracaoService {
  ConfiguracaoService._();

  /// Fornecedor: CNPJ obrigatório (e exibido) no cadastro. Padrão: sim.
  static const fornecedorCnpjObrigatorio = 'fornecedor.cnpj_obrigatorio';

  /// Fornecedor: Razão social obrigatória (e exibida) no cadastro. Padrão: sim.
  static const fornecedorRazaoSocialObrigatoria = 'fornecedor.razaosocial_obrigatoria';

  /// Estoque de itens (ingredientes/materiais) com controle: produzir uma
  /// receita sem estoque suficiente dos itens é barrado. Com controle, a compra
  /// concluída entra no estoque (sql/estoque.sql). Padrão: sem controle.
  static const estoqueItensControlado = 'estoque.itens_controle';

  /// Estoque de produtos com controle: embalar pedido ou encomenda sem estoque
  /// suficiente dos produtos é barrado. Padrão: sem controle.
  static const estoqueProdutosControlado = 'estoque.produtos_controle';

  /// Estoque: quantos dias antes da validade o lote aparece em "Vence em breve".
  /// Configuração numérica; padrão [estoqueVenceDiasPadrao].
  static const estoqueVenceDias = 'estoque.vence_em_dias';
  static const estoqueVenceDiasPadrao = 3;

  /// Quando o estoque foi zerado pela última vez e quem autorizou, em texto.
  /// Quem grava é o banco (sql/estoque_zerar.sql).
  static const estoqueZerado = 'estoque.zerado';

  /// Pedido: formato da comanda de embalagem, [papelBobina80] (padrão) ou
  /// [papelA4]. Configuração de texto.
  static const pedidoComandaFormato = 'pedido.comanda_formato';

  /// Pedido: papel do pedido impresso para o cliente, com as mesmas opções da
  /// comanda, mas independente dela. Configuração de texto.
  static const pedidoImpressaoFormato = 'pedido.impressao_formato';

  /// Papéis da comanda e do pedido impresso.
  static const papelBobina80 = '80mm';
  static const papelA4 = 'A4';

  /// Custo dos itens: período, em dias, do custo médio ponderado (média das
  /// compras do período pesada pela quantidade). Configuração numérica;
  /// padrão [custoMedioDiasPadrao].
  static const custoMedioDias = 'item.custo_medio_dias';
  static const custoMedioDiasPadrao = 90;

  /// Pedido a receber atrasado: despachado e ainda não pago há mais destes
  /// dias, contados do despacho (pedido.dataenvio).
  /// Configuração numérica; padrão [receberAtrasoDiasPadrao].
  static const receberAtrasoDias = 'pedido.receber_atraso_dias';
  static const receberAtrasoDiasPadrao = 7;

  /// Margem de segurança (%) somada ao frete cotado no app de entrega, para
  /// cobrir aumento do valor na hora de chamar o entregador.
  /// Configuração numérica; padrão 0 (sem margem).
  static const freteMargemPct = 'pedido.frete_margem_pct';

  /// Encomendas por dia de entrega: passando disto, o app avisa. Dias com
  /// limite próprio ou bloqueados ficam em `agendaencomenda`.
  /// Configuração numérica; padrão [encomendaLimiteDiaPadrao].
  static const encomendaLimiteDia = 'encomenda.limite_dia';
  static const encomendaLimiteDiaPadrao = 3;

  static const Map<String, bool> _padroes = {
    fornecedorCnpjObrigatorio: true,
    fornecedorRazaoSocialObrigatoria: true,
    estoqueItensControlado: false,
    estoqueProdutosControlado: false,
  };

  /// Cache por empresa: chave -> valor gravado.
  static final Map<int, Map<String, String?>> _cache = {};

  static Future<Map<String, String?>> _carregar(int empresaId, {bool forcar = false}) async {
    if (!forcar && _cache.containsKey(empresaId)) return _cache[empresaId]!;
    final rows = await SupabaseConfig.client.from('configuracao').select('chave,valor').eq('empresaid', empresaId);
    final mapa = <String, String?>{
      for (final r in List<Map<String, dynamic>>.from(rows)) (r['chave'] ?? '').toString(): r['valor']?.toString(),
    };
    _cache[empresaId] = mapa;
    return mapa;
  }

  /// Lê uma configuração booleana. Em caso de erro (ex.: tabela ainda não
  /// criada), devolve o padrão para não travar o app.
  static Future<bool> lerBool(int? empresaId, String chave, {bool forcar = false}) async {
    final padrao = _padroes[chave] ?? false;
    if (empresaId == null) return padrao;
    try {
      final valor = (await _carregar(empresaId, forcar: forcar))[chave];
      if (valor == null) return padrao;
      return valor.trim().toLowerCase() == 'true';
    } catch (e) {
      debugPrint('ConfiguracaoService: falha ao ler $chave (empresa=$empresaId): $e');
      return padrao;
    }
  }

  /// Lê uma configuração de texto (null = não gravada).
  static Future<String?> lerTexto(int? empresaId, String chave, {bool forcar = false}) async {
    if (empresaId == null) return null;
    try {
      return (await _carregar(empresaId, forcar: forcar))[chave];
    } catch (e) {
      debugPrint('ConfiguracaoService: falha ao ler $chave (empresa=$empresaId): $e');
      return null;
    }
  }

  /// Período do custo médio ponderado, em dias (padrão
  /// [custoMedioDiasPadrao] se não gravado ou inválido).
  static Future<int> lerCustoMedioDias(int? empresaId, {bool forcar = false}) async {
    final n = int.tryParse((await lerTexto(empresaId, custoMedioDias, forcar: forcar))?.trim() ?? '');
    return (n == null || n < 1) ? custoMedioDiasPadrao : n;
  }

  /// Prazo, em dias, para o pedido a receber contar como atrasado (padrão
  /// [receberAtrasoDiasPadrao] se não gravado ou inválido; 0 = no dia seguinte).
  static Future<int> lerReceberAtrasoDias(int? empresaId, {bool forcar = false}) async {
    final n = int.tryParse((await lerTexto(empresaId, receberAtrasoDias, forcar: forcar))?.trim() ?? '');
    return (n == null || n < 0) ? receberAtrasoDiasPadrao : n;
  }

  /// Margem de segurança (%) do frete cotado (0 se não gravada ou inválida).
  static Future<num> lerFreteMargemPct(int? empresaId, {bool forcar = false}) async {
    final n = parsePtBrNumber(await lerTexto(empresaId, freteMargemPct, forcar: forcar));
    return (n == null || n < 0 || n > 100) ? 0 : n;
  }

  /// Dias de antecedência do aviso "Vence em breve" (padrão
  /// [estoqueVenceDiasPadrao] se não gravado ou inválido).
  static Future<int> lerEstoqueVenceDias(int? empresaId, {bool forcar = false}) async {
    final n = int.tryParse((await lerTexto(empresaId, estoqueVenceDias, forcar: forcar))?.trim() ?? '');
    return (n == null || n < 1) ? estoqueVenceDiasPadrao : n;
  }

  /// Limite de encomendas por dia (padrão [encomendaLimiteDiaPadrao] se não
  /// gravado ou inválido).
  static Future<int> lerEncomendaLimiteDia(int? empresaId, {bool forcar = false}) async {
    final n = int.tryParse((await lerTexto(empresaId, encomendaLimiteDia, forcar: forcar))?.trim() ?? '');
    return (n == null || n < 1) ? encomendaLimiteDiaPadrao : n;
  }

  /// Grava uma configuração de texto da empresa.
  static Future<void> gravarTexto(int empresaId, String chave, String valor) async {
    await SupabaseConfig.client.from('configuracao').upsert(
      {
        'empresaid': empresaId,
        'chave': chave,
        'valor': valor,
        'dataatualizacao': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'empresaid,chave',
    );
    (_cache[empresaId] ??= {})[chave] = valor;
  }

  /// Grava uma configuração booleana da empresa.
  static Future<void> gravarBool(int empresaId, String chave, bool valor) async {
    await SupabaseConfig.client.from('configuracao').upsert(
      {
        'empresaid': empresaId,
        'chave': chave,
        'valor': valor ? 'true' : 'false',
        'dataatualizacao': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'empresaid,chave',
    );
    (_cache[empresaId] ??= {})[chave] = valor ? 'true' : 'false';
  }
}
