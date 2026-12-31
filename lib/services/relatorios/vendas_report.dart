import 'package:bakepro/services/entrega_app_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/services/totaldespesas_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/lucro_liquido.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Data do pedido usada para saber se ele entra no período.
enum VendasBaseData {
  pedido('datapedido', 'Data do pedido'),
  entrega('dataentrega', 'Data da entrega');

  const VendasBaseData(this.coluna, this.rotulo);
  final String coluna;
  final String rotulo;
}

/// Pedidos que entram no Faturamento, pela situação do pagamento.
enum VendasPagamento {
  pagos('Pagos', 'pedidos pagos', 'Não pagos', 'Entram só os pedidos com o pagamento recebido.'),
  naoPagos('Não pagos', 'pedidos não pagos', 'Pagos',
      'Entram só os pedidos ainda não pagos: a receber (pagar depois ou encomenda com saldo) e aguardando pagamento.'),
  todos('Todos', 'pedidos pagos e não pagos', 'Fora do filtro',
      'Entram os pedidos pagos e os não pagos (a receber e aguardando pagamento).');

  const VendasPagamento(this.rotulo, this.descricao, this.rotuloFora, this.nota);
  final String rotulo;
  final String descricao;

  /// Nome do grupo com os pedidos que o filtro deixa de fora.
  final String rotuloFora;
  final String nota;

  /// "1 pedido pago", "4 pedidos não pagos"...
  String contar(int n) => n != 1
      ? '$n $descricao'
      : switch (this) {
          pagos => '1 pedido pago',
          naoPagos => '1 pedido não pago',
          todos => '1 pedido',
        };

  bool inclui(VendasPedido p) => switch (this) {
        pagos => p.quitado,
        naoPagos => !p.quitado,
        todos => true,
      };
}

/// Período (dias inteiros, inclusive o último) e a data que conta.
class VendasFiltro {
  const VendasFiltro({required this.de, required this.ate, required this.base, this.pagamento});

  /// Null (Doces vendidos): entram os confirmados ([VendasPedido.pago]),
  /// mesmo os a receber.
  final VendasPagamento? pagamento;
  final DateTime de;
  final DateTime ate;
  final VendasBaseData base;

  String get periodoLabel {
    final a = formatarDataBr(de), b = formatarDataBr(ate);
    return a == b ? a : '$a a $b';
  }
}

/// Pedido que compõe um total, para a lista que abre embaixo dele.
class VendasPedido {
  VendasPedido._(Map<String, dynamic> r, VendasBaseData base)
      : id = (r['pedidoid'] as num).toInt(),
        cliente = nomeClienteDoPedido(r),
        status = r['status']?.toString(),
        data = lerDataHora(r[base.coluna]);

  final int id;
  final String cliente;
  final String? status;

  /// Data usada no filtro (do pedido ou da entrega).
  final DateTime? data;

  /// Data do pedido e data prevista da entrega ou retirada, qualquer que seja
  /// o filtro (só no relatório de faturamento).
  DateTime? dataPedido;
  DateTime? dataEntrega;

  /// O cliente retira na loja.
  bool retirada = false;

  /// Kits + frete cobrado do cliente (só no relatório de faturamento).
  num bruto = 0;
  num frete = 0;
  List<VendasKit> kits = const [];
  int? empresaId;

  /// Taxas descontadas do bruto, em reais. Null = falta cadastro para
  /// calcular (imposto da empresa ou taxa do app).
  List<VendasDesconto>? descontos;

  /// Custos e taxas gravados quando o pedido foi pago. Null = pedido ainda não
  /// pago ou sem foto: a conta usa os cadastros de hoje.
  VendasFoto? foto;

  /// Passou de "Aguardando pagamento" (os custos são gravados nessa hora).
  /// Inclui o pagar depois ainda a receber: ver [quitado].
  bool get pago => VendasReport._statusPagos.contains(status);

  /// Pagar depois, com o pagamento ainda não recebido (só no Faturamento).
  bool aReceber = false;

  /// Pagamento recebido.
  bool get quitado => pago && !aReceber;

  /// "Pago" ou "Não pago". Null quando o status já diz (aguardando pagamento
  /// e cancelado).
  String? get situacaoPagamento => !pago ? null : (aReceber ? 'Não pago' : 'Pago');

  num? get totalDescontos => descontos?.fold<num>(0, (s, d) => s + d.valor);

  num? get liquido => descontos == null ? null : bruto - totalDescontos!;
}

/// Kit de um pedido, com a quantidade e o preço de venda do pedido.
class VendasKit {
  const VendasKit(this.kitId, this.nome, this.quantidade, this.preco, {this.classificacao, this.custo, this.linhaId, this.desconto = false});

  /// Produto avulso da encomenda: negativo ([VendasReport.kitDoProdutoAvulso]).
  /// Null no adicional e no desconto.
  final int? kitId;

  /// Adicional da encomenda: custo de uma unidade, gravado nela.
  final num? custo;

  /// Adicional: a linha de `pedidoadicional`.
  final int? linhaId;

  /// Linha do desconto da encomenda (preço negativo, sem custo).
  final bool desconto;
  final String nome;

  /// Nome da classificação do kit (null = kit sem classificação).
  final String? classificacao;
  final num quantidade;
  final num preco;
  num get total => quantidade * preco;
}

/// Receita dentro do custo de um doce.
class VendasCustoReceita {
  VendasCustoReceita(this.nome, this.unidade);
  final String nome;
  final String? unidade;
  num quantidade = 0;
  num valor = 0;
}

/// Parte de um doce no custo de produção (com as receitas dele) ou de uma
/// embalagem no custo das embalagens.
class VendasCustoItem {
  VendasCustoItem(this.nome, this.unitario);
  final String nome;

  /// Custo de uma unidade (0 = sem custo no cadastro).
  final num unitario;
  num quantidade = 0;
  num valor = 0;

  /// Receitas do doce, por receitaid (vazio nas embalagens).
  final Map<int, VendasCustoReceita> receitas = {};

  void somar(VendasCustoItem i, num qtd) {
    quantidade += i.quantidade * qtd;
    valor += i.valor * qtd;
    for (final MapEntry(:key, value: r) in i.receitas.entries) {
      receitas.putIfAbsent(key, () => VendasCustoReceita(r.nome, r.unidade))
        ..quantidade += r.quantidade * qtd
        ..valor += r.valor * qtd;
    }
  }
}

/// Foto dos custos e das taxas de um pedido (tabela `pedidofoto`, gravada pelo
/// banco quando ele é pago): as mesmas linhas que a consulta dos cadastros traz.
class VendasFoto {
  VendasFoto._(Map<String, dynamic> r)
      : data = lerDataHora(r['datafoto']),
        _dados = (r['dados'] as Map).cast<String, dynamic>();

  final DateTime? data;
  final Map<String, dynamic> _dados;

  /// Imposto e taxas da empresa (null = a empresa não tinha cadastro).
  Map<String, dynamic>? get taxas => (_dados['empresasetup'] as Map?)?.cast<String, dynamic>();

  List<Map<String, dynamic>> _linhas(String tabela) =>
      [for (final r in (_dados[tabela] as List? ?? const [])) (r as Map).cast<String, dynamic>()];
}

/// Despesa ativa da empresa, com o valor mensal do cadastro.
typedef VendasDespesa = ({bool variavel, int id, String nome, num mensal});

/// Despesas mensais que valeram para um ou mais pedidos. Se elas mudam no meio
/// do período, o relatório tem uma lista para cada versão.
class VendasDespesasMes {
  VendasDespesasMes(this.itens, this.de, this.ate);
  final List<VendasDespesa> itens;

  /// Datas da primeira e da última foto com estas despesas.
  DateTime de;
  DateTime ate;

  num get total => itens.fold<num>(0, (s, d) => s + d.mensal);

  String get periodo {
    final a = formatarDataBr(de), b = formatarDataBr(ate);
    return a == b ? 'Em $a' : 'De $a a $b';
  }
}

/// Condições do rateio de uma categoria: se mudarem no meio do período, cada
/// uma tem a sua conta.
typedef VendasRateioChave = (int categoriaId, num despesasMes, num percentual, num producaoMes);

/// Rateio das despesas nos doces vendidos de uma categoria de produto.
class VendasRateio {
  VendasRateio(this.categoria, {required this.despesasMes, required this.percentual, required this.producaoMes});
  final String categoria;

  /// Total mensal das despesas ativas da empresa.
  final num despesasMes;

  /// % das despesas e produção mensal de doces definidos na categoria.
  final num percentual;
  final num producaoMes;

  num get porDoce => despesasMes * (percentual / 100) / producaoMes;

  /// Doces vendidos da categoria e a despesa que coube a eles.
  num quantidade = 0;
  num valor = 0;

  void somar(num qtd, num despesa) {
    quantidade += qtd;
    valor += despesa;
  }
}

/// Custo de um kit (ou dos kits de um pedido), pelos cadastros de hoje.
class VendasCusto {
  /// Doces: custo das receitas ÷ quantidade produzida.
  num producao = 0;

  /// Detalhe de [producao], por produtoid.
  final Map<int, VendasCustoItem> doces = {};

  /// [doces] do maior para o menor custo, em centavos que somam [producao].
  List<({VendasCustoItem doce, num valor})> get docesPorCusto {
    final lista = doces.values.toList()..sort((a, b) => b.valor.compareTo(a.valor));
    final valores = _ratearCentavos([for (final d in lista) d.valor], producao);
    return [for (final (n, d) in lista.indexed) (doce: d, valor: valores[n])];
  }

  num embalagens = 0;

  /// Detalhe de [embalagens], por itemid.
  final Map<int, VendasCustoItem> itensEmbalagem = {};

  /// Taxa administrativa sobre as embalagens. Não é custo: já está no preço do
  /// kit e fica para a empresa, então faz parte do lucro.
  num taxaAdm = 0;

  /// Percentuais da taxa administrativa usados (um por empresa).
  final Set<num> percentuaisTaxaAdm = {};

  /// "Inclui taxa administrativa", com o percentual quando ele é um só.
  String get rotuloTaxaAdm => percentuaisTaxaAdm.length == 1
      ? 'Inclui taxa administrativa ${VendasReport.taxa(percentuaisTaxaAdm.single)} das embalagens'
      : 'Inclui taxa administrativa das embalagens';

  /// Rateio das despesas fixas e variáveis ativas da empresa.
  num despesas = 0;

  /// Detalhe de [despesas], por categoria e condições do rateio.
  final Map<VendasRateioChave, VendasRateio> rateios = {};

  /// Despesas mensais que entraram no rateio, uma entrada por versão.
  final Map<String, VendasDespesasMes> _despesasMes = {};

  List<VendasDespesasMes> get despesasMes => _despesasMes.values.toList()..sort((a, b) => a.de.compareTo(b.de));

  /// Rateios em ordem de categoria.
  List<MapEntry<VendasRateioChave, VendasRateio>> get rateiosPorNome => rateios.entries.toList()
    ..sort((a, b) => a.value.categoria.toLowerCase().compareTo(b.value.categoria.toLowerCase()));

  void _registrarDespesas(String chave, VendasDespesasMes m) {
    final atual = _despesasMes.putIfAbsent(chave, () => VendasDespesasMes(m.itens, m.de, m.ate));
    if (m.de.isBefore(atual.de)) atual.de = m.de;
    if (m.ate.isAfter(atual.ate)) atual.ate = m.ate;
  }

  /// O que está sem custo no cadastro (o lucro sai maior que o real).
  final Set<String> semCusto = {};

  /// Doces sem rateio de despesas na categoria (o lucro líquido sai maior).
  final Set<String> semRateio = {};

  /// O que sai do faturamento líquido para chegar ao lucro. O rateio das
  /// despesas só entra no lucro líquido, e a [taxaAdm] fica no lucro.
  num get total => producao + embalagens;

  /// Lucro líquido de um kit vendido a [preco], descontados os [percentuais]
  /// (imposto e taxas do canal). A [taxaAdm] fica no lucro. Null se falta o
  /// preço ou se há item sem custo (o lucro sairia maior que o real).
  LucroLiquido? lucroLiquido(num? preco, List<num?> percentuais) => semCusto.isNotEmpty
      ? null
      : LucroLiquido.calcular(preco: preco, percentuais: percentuais, custo: producao + despesas + embalagens);

  void somar(VendasCusto c, num qtd) {
    producao += c.producao * qtd;
    embalagens += c.embalagens * qtd;
    taxaAdm += c.taxaAdm * qtd;
    despesas += c.despesas * qtd;
    semCusto.addAll(c.semCusto);
    semRateio.addAll(c.semRateio);
    percentuaisTaxaAdm.addAll(c.percentuaisTaxaAdm);
    void juntar(Map<int, VendasCustoItem> destino, Map<int, VendasCustoItem> origem) {
      for (final MapEntry(:key, value: i) in origem.entries) {
        destino.putIfAbsent(key, () => VendasCustoItem(i.nome, i.unitario)).somar(i, qtd);
      }
    }

    juntar(doces, c.doces);
    juntar(itensEmbalagem, c.itensEmbalagem);
    c._despesasMes.forEach(_registrarDespesas);
    for (final MapEntry(:key, value: r) in c.rateios.entries) {
      rateios
          .putIfAbsent(
            key,
            () => VendasRateio(r.categoria, despesasMes: r.despesasMes, percentual: r.percentual, producaoMes: r.producaoMes),
          )
          .somar(r.quantidade * qtd, r.valor * qtd);
    }
  }

  void arredondar() {
    num centavos(num v) => (v * 100).round() / 100;
    producao = centavos(producao);
    embalagens = centavos(embalagens);
    taxaAdm = centavos(taxaAdm);
    despesas = centavos(despesas);

    // O detalhe também em centavos, fechando com o total de cada grupo.
    void detalhar(Iterable<VendasCustoItem> itens, num total) {
      final lista = itens.toList();
      final valores = _ratearCentavos([for (final i in lista) i.valor], total);
      for (final (n, i) in lista.indexed) {
        i.valor = valores[n];
        final receitas = i.receitas.values.toList();
        final partes = _ratearCentavos([for (final r in receitas) r.valor], i.valor);
        for (final (m, r) in receitas.indexed) {
          r.valor = partes[m];
        }
      }
    }

    detalhar(doces.values, producao);
    detalhar(itensEmbalagem.values, embalagens);
    final lista = rateios.values.toList();
    final partes = _ratearCentavos([for (final r in lista) r.valor], despesas);
    for (final (n, r) in lista.indexed) {
      r.valor = partes[n];
    }
  }

  /// Arredonda [valores] em centavos de modo que somem [total]: os centavos
  /// que faltam vão para as linhas com a maior fração.
  static List<num> _ratearCentavos(List<num> valores, num total) {
    final centavos = [for (final v in valores) (v * 100 + 1e-6).floor()];
    var falta = (total * 100).round() - centavos.fold<int>(0, (s, v) => s + v);
    final ordem = [for (var i = 0; i < valores.length; i++) i]
      ..sort((a, b) => (valores[b] * 100 - centavos[b]).compareTo(valores[a] * 100 - centavos[a]));
    for (final i in ordem) {
      if (falta <= 0) break;
      centavos[i]++;
      falta--;
    }
    return [for (final v in centavos) v / 100];
  }
}

/// Taxa descontada de um pedido (ex.: "Imposto 6%").
class VendasDesconto {
  const VendasDesconto(this.rotulo, this.valor);
  final String rotulo;
  final num valor;
}

/// Total de um agrupamento de pedidos (dia, canal, forma de pagamento).
class VendasGrupo {
  VendasGrupo(this.rotulo);
  final String rotulo;
  int pedidos = 0;
  num kits = 0;
  num frete = 0;
  num get total => kits + frete;

  /// Soma dos líquidos. Null se algum pedido não pôde ser calculado.
  num? get liquido {
    num soma = 0;
    for (final (p, _) in lista) {
      final l = p.liquido;
      if (l == null) return null;
      soma += l;
    }
    return soma;
  }

  /// Pedidos somados, com o total (kits + frete) de cada um.
  final List<(VendasPedido, num)> lista = [];

  void somar(VendasPedido pedido, num valorKits, num valorFrete) {
    lista.add((pedido, valorKits + valorFrete));
    pedidos++;
    kits += valorKits;
    frete += valorFrete;
  }
}

/// Faturamento do período. Entram os pedidos do filtro de pagamento ou, sem
/// ele, os confirmados; os demais são só informados à parte.
class FaturamentoDados {
  FaturamentoDados({required this.comLucro, this.pagamento});

  final VendasPagamento? pagamento;

  /// Com líquido, custos e lucro (só para administradores). Sem isto, as taxas
  /// nem são consultadas, e a tela e o PDF mostram só o bruto.
  final bool comLucro;

  final VendasGrupo total = VendasGrupo('Total');

  /// Os que não entram no total. Cancelados nem aparecem.
  late final VendasGrupo foraDoTotal = VendasGrupo(pagamento?.rotuloFora ?? 'Aguardando pagamento');

  /// Por dia ou, em períodos longos, por mês (em ordem de data).
  List<VendasGrupo> porData = const [];
  bool porMes = false;
  List<VendasGrupo> porCanal = const [];
  List<VendasGrupo> porPagamento = const [];

  /// A tabela das fotos existe no banco (dá para recalcular os custos).
  bool comFotos = false;

  /// Pedidos pagos sem a foto dos custos: usam os cadastros de hoje.
  int get semFoto => total.lista.where((e) => e.$1.pago && e.$1.foto == null).length;

  Future<Map<int, VendasCusto>>? _custos;

  /// Custo dos kits do pedido: pela foto de quando ele foi pago ou, sem ela,
  /// pelos cadastros de hoje. A primeira chamada sem foto consulta os custos de
  /// todos os kits desses pedidos; as outras reaproveitam.
  Future<VendasCusto> custoDoPedido(VendasPedido p) async {
    final Map<int, VendasCusto> porKit;
    if (p.foto != null) {
      porKit = VendasReport._custosDaFoto(p);
    } else {
      try {
        porKit = await (_custos ??= VendasReport.custoDosKits({
          for (final (x, _) in [...total.lista, ...foraDoTotal.lista])
            if (x.foto == null)
              for (final k in x.kits)
                if (k.kitId != null && x.empresaId != null) k.kitId!: x.empresaId!,
        }));
      } catch (_) {
        _custos = null; // Deixa tentar de novo.
        rethrow;
      }
    }
    final c = VendasCusto();
    for (final k in p.kits) {
      if (k.desconto) continue;
      // Adicional da encomenda: entra com as embalagens, sem taxa administrativa.
      if (k.custo case final num unitario) {
        if (unitario <= 0) c.semCusto.add(k.nome);
        c.embalagens += unitario * k.quantidade;
        // Chave negativa: não se mistura com os itens das embalagens.
        c.itensEmbalagem.putIfAbsent(-(k.linhaId ?? 0), () => VendasCustoItem(k.nome, unitario))
          ..quantidade += k.quantidade
          ..valor += unitario * k.quantidade;
        continue;
      }
      final custo = porKit[k.kitId];
      if (custo == null) {
        c.semCusto.add(k.nome);
      } else {
        c.somar(custo, k.quantidade);
      }
    }
    return c..arredondar();
  }

  /// Custo de todos os pedidos pagos do período (soma dos pedidos).
  Future<VendasCusto> custoDoPeriodo() async {
    final c = VendasCusto();
    for (final (p, _) in total.lista) {
      c.somar(await custoDoPedido(p), 1);
    }
    return c..arredondar();
  }

  /// Total de cada taxa descontada dos pedidos pagos, pelo nome sem o
  /// percentual ("Imposto 5%" e "Imposto 4%" somam juntos). Null se algum
  /// pedido não pôde ser calculado.
  Map<String, num>? get taxasPorNome {
    final taxas = <String, num>{};
    for (final (p, _) in total.lista) {
      final descontos = p.descontos;
      if (descontos == null) return null;
      for (final d in descontos) {
        final nome = d.rotulo.replaceFirst(RegExp(r' [\d.,]+%$'), '');
        taxas[nome] = (taxas[nome] ?? 0) + d.valor;
      }
    }
    return taxas;
  }

  num get ticketMedio => total.pedidos == 0 ? 0 : total.total / total.pedidos;
}

/// Quantidade vendida de um doce (produto) ou kit.
class VendasItem {
  VendasItem({required this.nome, this.grupo = '', this.classificacao});
  final String nome;

  /// Classificação do kit (null nos doces e nos kits sem classificação).
  final String? classificacao;

  /// Categoria do produto (vazio nos kits).
  final String grupo;
  num quantidade = 0;
  num valor = 0;

  /// Quantidade deste doce (ou kit) em cada pedido.
  final Map<VendasPedido, num> porPedido = {};

  void somar(VendasPedido pedido, num qtd) {
    quantidade += qtd;
    porPedido[pedido] = (porPedido[pedido] ?? 0) + qtd;
  }
}

class DocesVendidosDados {
  int pedidos = 0;

  /// Produtos, do mais vendido para o menos.
  List<VendasItem> doces = const [];
  List<VendasItem> kits = const [];

  /// Kits vendidos que hoje não têm nenhum produto na composição.
  List<String> kitsSemProduto = const [];

  num get totalDoces => doces.fold<num>(0, (s, d) => s + d.quantidade);
  num get totalKits => kits.fold<num>(0, (s, k) => s + k.quantidade);

  /// Doces por categoria; categorias com maior quantidade primeiro.
  Map<String, List<VendasItem>> get porCategoria {
    final m = <String, List<VendasItem>>{};
    for (final d in doces) {
      m.putIfAbsent(d.grupo, () => []).add(d);
    }
    num soma(List<VendasItem> l) => l.fold<num>(0, (s, d) => s + d.quantidade);
    return Map.fromEntries(m.entries.toList()..sort((a, b) => soma(b.value).compareTo(soma(a.value))));
  }
}

/// Relatórios de vendas por período: "Faturamento" e "Doces vendidos".
class VendasReport {
  static const notaBruto = 'Bruto: kits + frete cobrado do cliente. Nas encomendas entram também os produtos e os adicionais, '
      'já com o desconto. Orçamentos e cancelados não entram.';
  static const notaFaturamento = '$notaBruto Líquido: bruto menos imposto, taxa do app de delivery (a gravada no pedido), '
      'taxa de PIX ou cartão e, quando há entrega, o motoboy: o valor cobrado pelo app de entrega ou, sem ele, a taxa motoboy '
      'sobre os kits. Não desconta os custos.';
  static const notaLucro = 'Toque em um pedido para ver os kits, os descontos e os custos. $_notaCalculoLucro';
  static const _notaCalculoLucro = 'Lucro: líquido menos custo de produção '
      'dos doces e das embalagens. A taxa administrativa das embalagens já está no preço do kit e fica para a empresa: '
      'não é descontada e faz parte do lucro. Lucro líquido: lucro menos '
      'o rateio das despesas fixas e variáveis ativas, pela categoria de cada doce.';

  /// De quando são os custos e as taxas dos [pedidos] mostrados: gravados na
  /// liberação do pedido ou, antes dela, previstos. Null = nenhum pedido.
  static String? notaOrigemCustos(Iterable<VendasPedido> pedidos) {
    final partes = [
      if (pedidos.any((p) => p.pago))
        'Pedidos que já saíram de "Aguardando pagamento" usam os custos, as despesas e as taxas gravados naquele momento: '
            'mudar os cadastros depois não altera o lucro deles.',
      if (pedidos.any((p) => !p.pago))
        'Pedidos em "Aguardando pagamento" têm valores previstos, pelos cadastros de hoje: '
            'os custos e as taxas só são gravados quando o pedido é liberado.',
    ];
    return partes.isEmpty ? null : partes.join(' ');
  }
  static const notaSemLiquido = 'Líquido não calculado: falta cadastrar o imposto da empresa (Imposto e taxas da empresa) '
      'ou a taxa do app de delivery.';
  static const notaDoces = 'Entram os pedidos já pagos. Doces = kits vendidos × produtos de cada kit, '
      'pela composição atual do cadastro do kit, mais os produtos avulsos das encomendas.';

  static const _pagina = 1000;

  /// Produto avulso da encomenda nas contas dos kits: um "kit" de número
  /// negativo com 1 unidade do produto. A foto dos custos grava igual
  /// (app_gravar_pedidofoto, sql/encomendas_telas.sql).
  static int kitDoProdutoAvulso(int produtoId) => -produtoId;

  /// Nomes das ligações explícitos: o adicional também aponta para o produto.
  static const _selectEncomenda = 'encomenda!fk_encomenda_pedido(valordesconto), '
      'pedidoproduto!fk_pedidoproduto_pedido(produtoid,quantidade,precounitario,produto:produtoid(nome,categoria:categoriaid(nome))), '
      'pedidoadicional!fk_pedidoadicional_pedido(pedidoadicionalid,descricao,quantidade,custounitario,precounitario), '
      'pedidopagamento!fk_pedidopagamento_pedido(valor,datapagamento,formapagamento)';

  static List<Map> _linhas(Object? v) => [
        for (final r in (v as List? ?? const []))
          if (r is Map) r,
      ];

  /// Itens da encomenda que não são kits: produtos, adicionais e o desconto.
  static List<VendasKit> _itensDaEncomenda(Map<String, dynamic> r) {
    final e = r['encomenda'];
    final desconto = parsePtBrNumber(((e is List ? e.firstOrNull : e) as Map?)?['valordesconto']) ?? 0;
    return [
      for (final p in _linhas(r['pedidoproduto']))
        VendasKit(
          kitDoProdutoAvulso((p['produtoid'] as num).toInt()),
          _nome(p['produto'], 'Produto #${p['produtoid']}'),
          parsePtBrNumber(p['quantidade']) ?? 0,
          parsePtBrNumber(p['precounitario']) ?? 0,
        ),
      for (final a in _linhas(r['pedidoadicional']))
        VendasKit(
          null,
          (a['descricao'] ?? 'Adicional').toString(),
          parsePtBrNumber(a['quantidade']) ?? 0,
          parsePtBrNumber(a['precounitario']) ?? 0,
          custo: parsePtBrNumber(a['custounitario']) ?? 0,
          linhaId: (a['pedidoadicionalid'] as num).toInt(),
        ),
      if (desconto > 0) VendasKit(null, 'Desconto', 1, -desconto, desconto: true),
    ];
  }

  /// Pagamentos já recebidos da encomenda.
  static List<Map> _recebidos(Map<String, dynamic> r) => [
        for (final p in _linhas(r['pedidopagamento']))
          if (p['datapagamento'] != null) p,
      ];

  static const _statusPagos = [
    PedidoCodigos.statusAguardandoEmbalar,
    PedidoCodigos.statusAguardandoDespachar,
    PedidoCodigos.statusDespachado,
  ];

  /// O Supabase devolve no máximo 1000 linhas por consulta: lê em páginas.
  static Future<List<Map<String, dynamic>>> pedidosDoPeriodo(VendasFiltro f, int? empresaId, String select, {bool soPagos = false}) async {
    final fim = DateTime(f.ate.year, f.ate.month, f.ate.day + 1);
    final rows = <Map<String, dynamic>>[];
    while (true) {
      var q = SupabaseConfig.client
          .from('pedido')
          .select(select)
          .gte(f.base.coluna, gravarDataHora(DateTime(f.de.year, f.de.month, f.de.day)))
          .lt(f.base.coluna, gravarDataHora(fim));
      if (empresaId != null) q = q.eq('empresaid', empresaId);
      if (soPagos) q = q.inFilter('status', _statusPagos);
      final lote = await q.order('pedidoid', ascending: true).range(rows.length, rows.length + _pagina - 1);
      rows.addAll(lote);
      if (lote.length < _pagina) return rows;
    }
  }

  /// Imposto e taxas de cada empresa (`empresasetup`), por empresaid.
  static Future<Map<int, Map<String, dynamic>>> _taxas(int? empresaId) async {
    var q = SupabaseConfig.client.from('empresasetup').select('empresaid,imposto,taxaadm,taxamotoboy,taxapix,taxacartaocredito');
    if (empresaId != null) q = q.eq('empresaid', empresaId);
    return {
      for (final r in await q)
        if (r['empresaid'] is num) (r['empresaid'] as num).toInt(): r,
    };
  }

  /// Linhas de [tabela] com [coluna] em [ids]: em blocos (endereço da consulta
  /// curto) e em páginas.
  static Future<List<Map<String, dynamic>>> _filhos(String tabela, String select, String coluna, List<int> ids, String ordem) async {
    final rows = <Map<String, dynamic>>[];
    for (var i = 0; i < ids.length; i += 100) {
      final bloco = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
      var lidos = 0;
      while (true) {
        final lote = await SupabaseConfig.client
            .from(tabela)
            .select(select)
            .inFilter(coluna, bloco)
            .order(ordem, ascending: true)
            .range(lidos, lidos + _pagina - 1);
        rows.addAll(lote);
        lidos += lote.length;
        if (lote.length < _pagina) break;
      }
    }
    return rows;
  }

  /// Fotos dos custos, por pedidoid. Null = a tabela ainda não existe no banco
  /// (sql/pedido_foto_custos.sql não foi rodado).
  static Future<Map<int, VendasFoto>?> _fotos(List<int> pedidos) async {
    try {
      return {
        for (final r in await _filhos('pedidofoto', 'pedidoid,datafoto,dados', 'pedidoid', pedidos, 'pedidoid'))
          (r['pedidoid'] as num).toInt(): VendasFoto._(r),
      };
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' || e.code == '42P01') return null;
      rethrow;
    }
  }

  /// Aviso dos pedidos pagos sem foto, ou null.
  static String? avisoSemFoto(FaturamentoDados d) => !d.comLucro || d.semFoto == 0
      ? null
      : '${d.semFoto == 1 ? '1 pedido pago está sem os custos gravados' : '${d.semFoto} pedidos pagos estão sem os custos gravados'}: '
          'a conta usa os cadastros de hoje e muda se eles mudarem.';

  /// Refaz a foto do pedido com os cadastros de agora (só administradores).
  static Future<void> recalcularCustos(int pedidoId) =>
      SupabaseConfig.client.rpc('app_pedido_recalcular_custos', params: {'p_pedidoid': pedidoId});

  /// Custo de uma unidade de cada kit, pela foto do pedido [p].
  static Map<int, VendasCusto> _custosDaFoto(VendasPedido p) {
    final f = p.foto!;
    return _calcularCustos(
      kps: f._linhas('kitproduto'),
      kes: f._linhas('kitembalagem'),
      prs: f._linhas('produtoreceita'),
      taxas: (_) => f.taxas,
      despesas: (_) => TotalDespesasService.lerDespesas(f._linhas('despesafixa'), f._linhas('despesavariavel')),
      data: f.data ?? p.data ?? DateTime.now(),
    );
  }

  /// Custo de uma unidade de cada kit pelos cadastros de hoje ([empresas]:
  /// kit → empresa).
  static Future<Map<int, VendasCusto>> custoDosKits(Map<int, int> empresas) async {
    if (empresas.isEmpty) return const {};
    final ids = [
      for (final k in empresas.keys)
        if (k > 0) k,
    ];
    final avulsos = [
      for (final k in empresas.keys)
        if (k < 0) -k,
    ];
    final (dosKits, produtosAvulsos, kes, taxas) = await (
      _filhos(
        'kitproduto',
        'kitid,produtoid,quantidade,produto:produtoid(nome,qtdproduzida,categoria:categoriaid(categoriaid,nome,percentualrateiodespesa,quantidadeproducaomes))',
        'kitid',
        ids,
        'kitprodutoid',
      ),
      _filhos(
        'produto',
        'produtoid,nome,qtdproduzida,categoria:categoriaid(categoriaid,nome,percentualrateiodespesa,quantidadeproducaomes)',
        'produtoid',
        avulsos,
        'produtoid',
      ),
      _filhos('kitembalagem', 'kitid,itemid,quantidade,item:itemid(nome,custounitario)', 'kitid', ids, 'kitembalagemid'),
      _taxas(null),
    ).wait;
    final kps = [
      ...dosKits,
      for (final p in produtosAvulsos)
        {'kitid': kitDoProdutoAvulso((p['produtoid'] as num).toInt()), 'produtoid': p['produtoid'], 'quantidade': 1, 'produto': p},
    ];
    final despesas = {
      for (final e in empresas.values.toSet()) e: await TotalDespesasService.listarAtivas(e),
    };
    final produtos = {
      for (final kp in kps)
        if (kp['produtoid'] is num) (kp['produtoid'] as num).toInt(),
    };
    return _calcularCustos(
      kps: kps,
      kes: kes,
      prs: [
        ...await _filhos(
          'produtoreceita',
          'produtoid,receitaid,quantidadereceita,receita:receitaid(nome,custoreceita,qtdreceita,unidade:unidadeid(unidade))',
          'produtoid',
          produtos.toList(),
          'produtoreceitaid',
        ),
        // Revenda: o item comprado entra como uma receita de 1 unidade (a foto já traz assim).
        ...await ProdutoRevenda.comoReceitas(produtos),
      ],
      taxas: (kitId) => taxas[empresas[kitId]],
      despesas: (kitId) => despesas[empresas[kitId]]!,
      data: DateTime.now(),
    );
  }

  /// Custo de uma unidade de cada kit, a partir das linhas de kitproduto
  /// ([kps]), kitembalagem ([kes]) e produtoreceita ([prs]). Mesmas
  /// contas da Precificação de produtos (receitas ÷ qtd produzida + rateio das
  /// despesas ativas) e do total do kit (embalagens + taxa administrativa).
  static Map<int, VendasCusto> _calcularCustos({
    required List<Map<String, dynamic>> kps,
    required List<Map<String, dynamic>> kes,
    required List<Map<String, dynamic>> prs,
    required Map<String, dynamic>? Function(int kitId) taxas,
    required List<VendasDespesa> Function(int kitId) despesas,
    required DateTime data,
  }) {
    // Custo das receitas de cada produto, para toda a quantidade produzida.
    final receitas = <int, Map<int, VendasCustoReceita>>{};
    for (final pr in prs) {
      final receita = pr['receita'] as Map?;
      final usada = parsePtBrNumber(pr['quantidadereceita']) ?? 0;
      final custo = parsePtBrNumber(receita?['custoreceita']) ?? 0;
      final rende = parsePtBrNumber(receita?['qtdreceita']) ?? 0;
      if (usada <= 0 || custo <= 0 || rende <= 0) continue;
      final id = (pr['produtoid'] as num).toInt();
      final receitaId = (pr['receitaid'] as num).toInt();
      final unidade = ((receita?['unidade'] as Map?)?['unidade'] ?? '').toString().trim();
      receitas
          .putIfAbsent(id, () => {})
          .putIfAbsent(receitaId, () => VendasCustoReceita(_nome(receita, 'Receita #$receitaId'), unidade.isEmpty ? null : unidade))
        ..quantidade += usada
        ..valor += custo / rende * usada;
    }

    final custos = <int, VendasCusto>{};
    for (final kp in kps) {
      final kitId = (kp['kitid'] as num).toInt();
      final c = custos.putIfAbsent(kitId, VendasCusto.new);
      final produto = kp['produto'] as Map?;
      final qtd = parsePtBrNumber(kp['quantidade']) ?? 0;
      if (qtd <= 0) continue;
      final produtoId = (kp['produtoid'] as num?)?.toInt();
      final nome = _nome(produto, 'Produto #$produtoId');
      final doProduto = receitas[produtoId] ?? const <int, VendasCustoReceita>{};
      final custoReceitas = doProduto.values.fold<num>(0, (s, r) => s + r.valor);
      final produzida = parsePtBrNumber(produto?['qtdproduzida']) ?? 0;
      final temCusto = custoReceitas > 0 && produzida > 0;
      final unitario = temCusto ? custoReceitas / produzida : 0;
      c.producao += unitario * qtd;
      if (!temCusto) c.semCusto.add(nome);
      if (produtoId != null) {
        final umDoce = VendasCustoItem(nome, unitario)
          ..quantidade = 1
          ..valor = unitario;
        if (temCusto) {
          for (final MapEntry(:key, value: r) in doProduto.entries) {
            umDoce.receitas[key] = VendasCustoReceita(r.nome, r.unidade)
              ..quantidade = r.quantidade / produzida
              ..valor = r.valor / produzida;
          }
        }
        c.doces.putIfAbsent(produtoId, () => VendasCustoItem(nome, unitario)).somar(umDoce, qtd);
      }
      final categoria = produto?['categoria'] as Map?;
      final rateio = parsePtBrNumber(categoria?['percentualrateiodespesa']) ?? 0;
      final porMes = parsePtBrNumber(categoria?['quantidadeproducaomes']) ?? 0;
      final despesasEmpresa = despesas(kitId).where((d) => d.mensal > 0).toList();
      final despesasMes = despesasEmpresa.fold<num>(0, (s, d) => s + d.mensal);
      if (rateio > 0 && porMes > 0) {
        final r = c.rateios.putIfAbsent(
          ((categoria!['categoriaid'] as num).toInt(), despesasMes, rateio, porMes),
          () => VendasRateio(_nome(categoria, 'Sem nome'), despesasMes: despesasMes, percentual: rateio, producaoMes: porMes),
        );
        final parte = r.porDoce * qtd;
        c.despesas += parte;
        if (despesasEmpresa.isNotEmpty) c._registrarDespesas(despesasEmpresa.join('|'), VendasDespesasMes(despesasEmpresa, data, data));
        r.somar(qtd, parte);
      } else if (despesasMes > 0) {
        c.semRateio.add(nome);
      }
    }
    for (final ke in kes) {
      final kitId = (ke['kitid'] as num).toInt();
      // Kit só com embalagem (sem doces) continua sem custo.
      final c = custos[kitId];
      final qtd = parsePtBrNumber(ke['quantidade']) ?? 0;
      if (c == null || qtd <= 0) continue;
      final unitario = parsePtBrNumber((ke['item'] as Map?)?['custounitario']) ?? 0;
      if (unitario <= 0) c.semCusto.add(_nome(ke['item'], 'Embalagem'));
      c.embalagens += unitario * qtd;
      final itemId = (ke['itemid'] as num?)?.toInt();
      if (itemId != null) {
        c.itensEmbalagem.putIfAbsent(itemId, () => VendasCustoItem(_nome(ke['item'], 'Embalagem'), unitario))
          ..quantidade += qtd
          ..valor += unitario * qtd;
      }
      final taxaAdm = parsePtBrNumber(taxas(kitId)?['taxaadm']) ?? 0;
      c.taxaAdm += unitario * qtd * taxaAdm / 100;
      if (taxaAdm > 0) c.percentuaisTaxaAdm.add(taxaAdm);
    }
    return custos;
  }

  /// Taxas do pedido [r], nas mesmas regras do preço dos kits: no delivery,
  /// imposto + taxa total do app; no balcão, imposto + PIX/cartão + motoboy.
  /// Null quando falta o imposto ou a taxa do app.
  static List<VendasDesconto>? _descontos(Map<String, dynamic> r, Map<String, dynamic>? taxas, num kits, num bruto) {
    final imposto = parsePtBrNumber(taxas?['imposto']);
    if (imposto == null) return null;
    final lista = <VendasDesconto>[];
    // Arredonda cada taxa em centavos: a soma dos pedidos bate com o total.
    void somar(String rotulo, num valor) {
      final v = (valor * 100).round() / 100;
      if (v > 0) lista.add(VendasDesconto(rotulo, v));
    }

    void percentualDe(String rotulo, num pct, num base) =>
        somar('$rotulo ${taxa(pct)}', base * pct / 100);

    percentualDe('Imposto', imposto, bruto);
    if (r['tipopedido']?.toString() == PedidoCodigos.tipoDelivery) {
      final app = r['empresadelivery'] as Map?;
      final taxaApp = parsePtBrNumber(r['taxadelivery']) ?? parsePtBrNumber(app?['taxadelivery']);
      if (taxaApp == null) return null;
      percentualDe('Taxa de delivery (${_nome(app?['delivery'], 'app')})', taxaApp, bruto);
      return lista;
    }
    final encomenda = r['tipopedido']?.toString() == PedidoCodigos.tipoEncomenda;
    // Na encomenda, a taxa é de cada pagamento recebido, pela forma dele.
    num pagoEm(String forma) => encomenda
        ? _recebidos(r).where((p) => p['formapagamento'] == forma).fold<num>(0, (s, p) => s + (parsePtBrNumber(p['valor']) ?? 0))
        : (r['formapagamento']?.toString() == forma ? bruto : 0);
    percentualDe('Taxa de PIX', parsePtBrNumber(taxas?['taxapix']) ?? 0, pagoEm(PedidoCodigos.pagamentoPix));
    percentualDe('Taxa de cartão', parsePtBrNumber(taxas?['taxacartaocredito']) ?? 0, pagoEm(PedidoCodigos.pagamentoCartao));
    final forma = r['formaentrega']?.toString();
    if (PedidoCodigos.usaEndereco(forma)) {
      final app = forma == PedidoCodigos.entregaApp ? AppEntrega.doNome((r['entregarapida'] as Map?)?['nome']?.toString()) : null;
      final situacao = r['entregastatus']?.toString();
      final cobrado = parsePtBrNumber(r['entregavalor']);
      // Entrega chamada (e não cancelada) no app: vale o valor cobrado.
      if (app != null && cobrado != null && (app.ativa(situacao) || app.coletado(situacao))) {
        somar('Entrega ${app.nome}', cobrado);
      } else {
        percentualDe('Taxa de motoboy', parsePtBrNumber(taxas?['taxamotoboy']) ?? 0, kits);
      }
    }
    return lista;
  }

  /// [comLucro]: calcula também o líquido e permite ver custos e lucro.
  static Future<FaturamentoDados> carregarFaturamento(VendasFiltro f, int? empresaId, {required bool comLucro}) async {
    final taxas = comLucro ? await _taxas(empresaId) : const <int, Map<String, dynamic>>{};
    final rows = await pedidosDoPeriodo(
      f,
      empresaId,
      'pedidoid,empresaid,status,tipopedido,formapagamento,formaentrega,valorfrete,taxadelivery,entregavalor,entregastatus,'
      'pagardepois,datarecebimento,datapedido,dataentrega,nomeclienteapp, cliente:clienteid(nome), '
      'pedidokit(kitid,quantidade,precounitario,kit:kitid(nome,classificacao:classificacaokitid(nome))), '
      'empresadelivery:empresadeliveryid(taxadelivery,delivery:deliveryid(nome)), entregarapida:entregarapidaid(nome), $_selectEncomenda',
    );
    // Pedido pago: taxas e custos de quando ele foi pago.
    final fotos = comLucro
        ? await _fotos([
            for (final r in rows)
              if (r['status'] != PedidoCodigos.statusAguardandoPagamento) (r['pedidoid'] as num).toInt(),
          ])
        : null;
    final d = FaturamentoDados(comLucro: comLucro, pagamento: f.pagamento)
      ..comFotos = fotos != null
      ..porMes = f.ate.difference(f.de).inDays > 62;
    final datas = <String, VendasGrupo>{};
    final canais = <String, VendasGrupo>{};
    final pagamentos = <String, VendasGrupo>{};
    for (final r in rows) {
      final kitsDoPedido = [
        for (final k in (r['pedidokit'] as List? ?? const []))
          if (k is Map)
            VendasKit(
              (k['kitid'] as num?)?.toInt(),
              _nome(k['kit'], 'Kit #${k['kitid']}'),
              parsePtBrNumber(k['quantidade']) ?? 0,
              parsePtBrNumber(k['precounitario']) ?? 0,
              classificacao: _classificacaoDoKit(k['kit']),
            ),
        ..._itensDaEncomenda(r),
      ];
      final kits = kitsDoPedido.fold<num>(0, (s, k) => s + k.total);
      final frete = parsePtBrNumber(r['valorfrete']) ?? 0;
      final foto = fotos?[(r['pedidoid'] as num).toInt()];
      final encomenda = r['tipopedido']?.toString() == PedidoCodigos.tipoEncomenda;
      final recebidos = _recebidos(r);
      final falta = kits + frete - recebidos.fold<num>(0, (s, p) => s + (parsePtBrNumber(p['valor']) ?? 0));
      final pedido = VendasPedido._(r, f.base)
        ..foto = foto
        ..dataPedido = lerDataHora(r['datapedido'])
        ..dataEntrega = lerDataHora(r['dataentrega'])
        // Encomenda: a receber enquanto houver saldo.
        ..aReceber = encomenda
            ? _statusPagos.contains(r['status']) && falta >= 0.005
            : PedidoCodigos.aReceber(r['pagardepois'], r['datarecebimento'], r['status']?.toString())
        ..retirada = r['formaentrega'] == PedidoCodigos.entregaRetirada
        ..bruto = kits + frete
        ..frete = frete
        ..kits = kitsDoPedido
        ..empresaId = (r['empresaid'] as num?)?.toInt()
        ..descontos = comLucro ? _descontos(r, foto == null ? taxas[(r['empresaid'] as num?)?.toInt()] : foto.taxas, kits, kits + frete) : null;
      final status = pedido.status;
      // Cancelado não aparece no relatório.
      if (!pedido.pago && status != PedidoCodigos.statusAguardandoPagamento) continue;
      if (!(f.pagamento?.inclui(pedido) ?? pedido.pago)) {
        d.foraDoTotal.somar(pedido, kits, frete);
        continue;
      }

      d.total.somar(pedido, kits, frete);
      final data = pedido.data;
      if (data != null) {
        // Chave AAAA-MM(-DD): ordena por data.
        final chave = data.toIso8601String().substring(0, d.porMes ? 7 : 10);
        final rotulo = d.porMes ? formatarDataBr(data).substring(3) : formatarDataBr(data);
        datas.putIfAbsent(chave, () => VendasGrupo(rotulo)).somar(pedido, kits, frete);
      }
      final tipo = r['tipopedido']?.toString();
      final app = (((r['empresadelivery'] as Map?)?['delivery'] as Map?)?['nome'] ?? '').toString().trim();
      final canal = tipo == PedidoCodigos.tipoDelivery && app.isNotEmpty ? 'Delivery: $app' : PedidoCodigos.tipoLabel(tipo);
      canais.putIfAbsent(canal, () => VendasGrupo(canal)).somar(pedido, kits, frete);
      final formas = {for (final p in recebidos) p['formapagamento']?.toString()};
      final rotuloPag = !encomenda
          ? PedidoCodigos.pagamentoLabel(r['formapagamento']?.toString())
          : formas.length > 1
              ? 'Mais de uma forma (encomenda)'
              : PedidoCodigos.pagamentoLabel(formas.firstOrNull);
      final pag = rotuloPag.isEmpty ? 'Não informado' : rotuloPag;
      pagamentos.putIfAbsent(pag, () => VendasGrupo(pag)).somar(pedido, kits, frete);
    }
    List<VendasGrupo> porValor(Map<String, VendasGrupo> m) => m.values.toList()..sort((a, b) => b.total.compareTo(a.total));
    d.porData = [for (final k in datas.keys.toList()..sort()) datas[k]!];
    d.porCanal = porValor(canais);
    d.porPagamento = porValor(pagamentos);
    return d;
  }

  static Future<DocesVendidosDados> carregarDoces(VendasFiltro f, int? empresaId) async {
    final rows = await pedidosDoPeriodo(
      f,
      empresaId,
      'pedidoid,status,${f.base.coluna},nomeclienteapp, cliente:clienteid(nome), '
      'pedidokit(kitid,quantidade,precounitario,kit:kitid(nome,classificacao:classificacaokitid(nome))), $_selectEncomenda',
      soPagos: true,
    );
    final d = DocesVendidosDados()..pedidos = rows.length;
    final kits = <int, VendasItem>{};
    final doces = <int, VendasItem>{};
    for (final r in rows) {
      final pedido = VendasPedido._(r, f.base);
      // Produtos avulsos das encomendas.
      for (final p in _linhas(r['pedidoproduto'])) {
        final id = (p['produtoid'] as num).toInt();
        doces
            .putIfAbsent(
              id,
              () => VendasItem(nome: _nome(p['produto'], 'Produto #$id'), grupo: _nome((p['produto'] as Map?)?['categoria'], 'Sem categoria')),
            )
            .somar(pedido, parsePtBrNumber(p['quantidade']) ?? 0);
      }
      for (final k in (r['pedidokit'] as List? ?? const [])) {
        if (k is! Map) continue;
        final id = (k['kitid'] as num?)?.toInt();
        if (id == null) continue;
        final qtd = parsePtBrNumber(k['quantidade']) ?? 0;
        kits.putIfAbsent(id, () => VendasItem(nome: _nome(k['kit'], 'Kit #$id'), classificacao: _classificacaoDoKit(k['kit'])))
          ..somar(pedido, qtd)
          ..valor += qtd * (parsePtBrNumber(k['precounitario']) ?? 0);
      }
    }

    final comProduto = <int>{};
    final ids = kits.keys.toList();
    // Em blocos de kits (endereço da consulta curto) e em páginas.
    for (var i = 0; i < ids.length; i += 100) {
      final bloco = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
      var lidos = 0;
      while (true) {
        final lote = await SupabaseConfig.client
            .from('kitproduto')
            .select('kitid,produtoid,quantidade,produto:produtoid(nome,categoria:categoriaid(nome))')
            .inFilter('kitid', bloco)
            .order('kitid', ascending: true)
            .order('produtoid', ascending: true)
            .range(lidos, lidos + _pagina - 1);
        for (final kp in lote) {
          final kitId = (kp['kitid'] as num?)?.toInt();
          final pid = (kp['produtoid'] as num?)?.toInt();
          final porKit = parsePtBrNumber(kp['quantidade']) ?? 0;
          if (kitId == null || pid == null || porKit <= 0) continue;
          comProduto.add(kitId);
          final doce = doces.putIfAbsent(
            pid,
            () => VendasItem(
              nome: _nome(kp['produto'], 'Produto #$pid'),
              grupo: _nome((kp['produto'] as Map?)?['categoria'], 'Sem categoria'),
            ),
          );
          for (final e in kits[kitId]!.porPedido.entries) {
            doce.somar(e.key, porKit * e.value);
          }
        }
        lidos += lote.length;
        if (lote.length < _pagina) break;
      }
    }
    d.kits = _maisVendidos(kits.values);
    d.doces = _maisVendidos(doces.values);
    d.kitsSemProduto = [
      for (final e in kits.entries)
        if (!comProduto.contains(e.key)) e.value.nome,
    ];
    return d;
  }

  static List<VendasItem> _maisVendidos(Iterable<VendasItem> itens) => itens.toList()
    ..sort((a, b) {
      final c = b.quantidade.compareTo(a.quantidade);
      return c != 0 ? c : a.nome.toLowerCase().compareTo(b.nome.toLowerCase());
    });

  static String _nome(Object? rel, String padrao) {
    final s = ((rel as Map?)?['nome'] ?? '').toString().trim();
    return s.isEmpty ? padrao : s;
  }

  /// Nome da classificação do kit (embed kit -> classificacao); null se não tiver.
  static String? _classificacaoDoKit(Object? kit) {
    final c = kit is Map ? kit['classificacao'] : null;
    final s = (c is Map ? c['nome'] ?? '' : '').toString().trim();
    return s.isEmpty ? null : s;
  }

  /// Quantidade sem casas decimais quando inteira.
  static String qtd(num v) => formatPtBrMoneyThousands(v, decimalDigits: (v - v.round()).abs() < 0.005 ? 0 : 2);

  /// Percentual de uma taxa sem zeros à direita: "5%", "2,5%".
  static String taxa(num pct) => '${formatPtBrMoney(pct).replaceFirst(RegExp(r',?0+$'), '')}%';

  static String avisoSemRateio(VendasCusto c) =>
      'Lucro líquido maior que o real: sem rateio de despesas na categoria de ${c.semRateio.join(', ')}.';

  static String valorOuTraco(num? v) => v == null ? '-' : formatPtBrCurrency(v);

  static String percentual(num parte, num total) => total == 0 ? '-' : '${formatPtBrMoney(parte * 100 / total, decimalDigits: 1)}%';

  // --------------------------------------------------------------------- PDF

  static List<String> _info(VendasFiltro f, String empresa) => [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Período: ${f.periodoLabel}   |   Pela ${f.base.rotulo.toLowerCase()}'
            '${f.pagamento == null ? '' : '   |   Entram: ${f.pagamento!.descricao}'}',
      ];

  /// Antes do título de uma tabela: sem espaço para o título, o cabeçalho e
  /// uma linha, a seção começa na página seguinte.
  static pw.Widget get _juntoDaTabela => pw.NewPage(freeSpace: 85);

  static pw.Widget _nota(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Text(s, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
      );

  /// Dourado do nome do kit (o tom do tema claro, para papel branco) e azul
  /// do selo da classificação: as mesmas cores da tela.
  static const _pdfKit = PdfColor.fromInt(0xFF7A5A12);
  static const _pdfSelo = PdfColor.fromInt(0xFF3C4F7A);

  /// Nome do kit em dourado com a classificação num selo azul ao lado.
  static pw.Widget _kitPdf(VendasItem k) {
    final c = k.classificacao;
    return pw.Wrap(
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: pw.WrapCrossAlignment.center,
      children: [
        pw.Text(k.nome, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _pdfKit)),
        if (c != null)
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: pw.BoxDecoration(color: _pdfSelo, borderRadius: pw.BorderRadius.circular(3)),
            child: pw.Text(c, style: const pw.TextStyle(fontSize: 7, color: PdfColors.white)),
          ),
      ],
    );
  }

  /// Aviso de relatório vazio, conforme o filtro de pagamento.
  static String textoVazio(VendasPagamento? p) => switch (p) {
        VendasPagamento.naoPagos => 'Nenhum pedido a receber no período.',
        VendasPagamento.todos => 'Nenhum pedido no período.',
        _ => 'Nenhum pedido pago no período.',
      };

  static pw.Widget _vazio([VendasPagamento? p]) =>
      pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text(textoVazio(p)));

  /// Despesas do mês e, por categoria de doce, a conta do rateio (o mesmo
  /// detalhe que a tela abre no lucro líquido).
  static List<pw.Widget> _rateioPdf(VendasCusto c) {
    if (c.rateios.isEmpty) return const [];
    final rateios = [for (final e in c.rateiosPorNome) e.value];
    final versoes = c.despesasMes;
    String porDoce(VendasRateio r) => formatPtBrCurrency(r.porDoce, decimalDigits: 4);
    List<pw.Widget> despesasDoMes(VendasDespesasMes m) {
      final despesas = m.itens.toList()
        ..sort((a, b) => a.variavel != b.variavel ? (a.variavel ? 1 : -1) : b.mensal.compareTo(a.mensal));
      String soma(bool variavel) =>
          formatPtBrCurrency(despesas.where((d) => d.variavel == variavel).fold<num>(0, (s, d) => s + d.mensal));
      return [
        _juntoDaTabela,
        RelatorioPdfBase.tituloGrupo(
          'Despesas por mês',
          // As despesas mudaram no período: uma tabela para cada versão.
          info: '${versoes.length > 1 ? '${m.periodo}   |   ' : ''}Fixas: ${soma(false)}   |   Variáveis: ${soma(true)}',
        ),
        RelatorioPdfBase.tabela(
          headers: const ['Despesa', 'Tipo', 'Valor mensal'],
          larguras: const {0: pw.FlexColumnWidth(4)},
          linhasDestaque: {despesas.length},
          data: [
            for (final d in despesas) [d.nome, d.variavel ? 'Variável' : 'Fixa', formatPtBrCurrency(d.mensal)],
            ['Total por mês', '', formatPtBrCurrency(m.total)],
          ],
        ),
      ];
    }

    return [
      for (final m in versoes) ...despesasDoMes(m),
      _juntoDaTabela,
      RelatorioPdfBase.tituloGrupo('Rateio por categoria do produto'),
      RelatorioPdfBase.tabela(
        headers: const ['Categoria', 'Rateio', 'Produção mensal', 'Despesa por doce', 'Doces vendidos', 'Despesa rateada'],
        larguras: const {0: pw.FlexColumnWidth(2)},
        linhasDestaque: {rateios.length},
        data: [
          for (final r in rateios)
            [r.categoria, taxa(r.percentual), qtd(r.producaoMes), porDoce(r), qtd(r.quantidade), formatPtBrCurrency(r.valor)],
          ['Total', '', '', '', qtd(rateios.fold<num>(0, (s, r) => s + r.quantidade)), formatPtBrCurrency(c.despesas)],
        ],
      ),
      pw.SizedBox(height: 3),
      RelatorioPdfBase.quadroFormulas([
        ('Despesa por doce', 'total de despesas por mês x rateio / produção mensal da categoria', null),
        ('Despesa rateada', 'despesa por doce x doces vendidos', null),
        for (final r in rateios)
          (
            r.categoria,
            '(${formatPtBrCurrency(r.despesasMes)} x ${taxa(r.percentual)} / ${qtd(r.producaoMes)}) x ${qtd(r.quantidade)} doces',
            formatPtBrCurrency(r.valor),
          ),
      ]),
    ];
  }

  static Future<Uint8List> pdfFaturamento({
    required PdfPageFormat format,
    required String empresa,
    required VendasFiltro filtro,
    required FaturamentoDados dados,
  }) async {
    final total = dados.total;
    final comLucro = dados.comLucro;
    final liquido = total.liquido;
    VendasCusto? custo;
    if (comLucro && liquido != null && total.pedidos > 0) {
      try {
        custo = await dados.custoDoPeriodo();
      } catch (e) {
        // Sem os custos, o PDF sai só com bruto e líquido, e avisa.
        debugPrint('VendasReport: custos do PDF falharam: $e');
      }
    }
    final lucro = custo == null ? null : liquido! - custo.total;
    final lucroLiquido = custo == null ? null : lucro! - custo.despesas;
    String rotuloLucro(num v, [String sufixo = '']) => '${v < 0 ? 'Prejuízo' : 'Lucro'}$sufixo';
    List<pw.Widget> secao(String titulo, String coluna, List<VendasGrupo> grupos) => [
          _juntoDaTabela,
          RelatorioPdfBase.tituloGrupo(titulo),
          RelatorioPdfBase.tabela(
            headers: [coluna, 'Pedidos', 'Itens', 'Frete', 'Bruto', if (comLucro) 'Líquido', '%'],
            larguras: {0: const pw.FlexColumnWidth(2), 1: const pw.FlexColumnWidth(0.8), (comLucro ? 6 : 5): const pw.FlexColumnWidth(0.7)},
            linhasDestaque: {grupos.length},
            data: [
              for (final g in [...grupos, total])
                [
                  g.rotulo,
                  '${g.pedidos}',
                  formatPtBrCurrency(g.kits),
                  formatPtBrCurrency(g.frete),
                  formatPtBrCurrency(g.total),
                  if (comLucro) valorOuTraco(g.liquido),
                  percentual(g.total, total.total),
                ],
            ],
          ),
        ];
    // Fórmulas com os totais do período.
    final todasTaxas = (comLucro ? dados.taxasPorNome : null) ?? const <String, num>{};
    final taxasOk = comLucro && dados.taxasPorNome != null;
    final somaTaxas = todasTaxas.values.fold<num>(0, (a, b) => a + b);
    final formulas = <(String, String, String?)>[
      ('Itens', 'soma de (quantidade x preço) dos kits e dos itens das encomendas, já com o desconto, dos ${dados.pagamento?.descricao ?? 'pedidos'}', formatPtBrCurrency(total.kits)),
      (
        'Bruto',
        'kits + frete cobrado do cliente = ${formatPtBrCurrency(total.kits)} + ${formatPtBrCurrency(total.frete)}',
        formatPtBrCurrency(total.total),
      ),
      (
        'Ticket médio',
        'bruto / pedidos = ${formatPtBrCurrency(total.total)} / ${total.pedidos}',
        formatPtBrCurrency(dados.ticketMedio),
      ),
      ('%', 'bruto da linha / bruto total', null),
      if (comLucro) ...[
        (
          'Taxas',
          'imposto x bruto; delivery: taxa do app x bruto; balcão: PIX ou cartão x bruto e, com entrega, '
              'motoboy x kits (ou o valor cobrado pelo app)',
          null,
        ),
        if (taxasOk) ...[
          (
            'Total de taxas',
            todasTaxas.isEmpty
                ? 'nenhuma taxa no período'
                : todasTaxas.entries.map((e) => '${e.key} ${formatPtBrCurrency(e.value)}').join(' + '),
            formatPtBrCurrency(somaTaxas),
          ),
          (
            'Líquido',
            'bruto - total de taxas = ${formatPtBrCurrency(total.total)} - ${formatPtBrCurrency(somaTaxas)}',
            valorOuTraco(total.liquido),
          ),
        ] else
          ('Líquido', 'bruto - taxas de cada pedido', valorOuTraco(total.liquido)),
        if (custo != null) ...[
          (
            'Custos',
            'custo de produção + embalagens = ${formatPtBrCurrency(custo.producao)} + ${formatPtBrCurrency(custo.embalagens)}',
            formatPtBrCurrency(custo.total),
          ),
          (
            rotuloLucro(lucro!),
            'líquido - custos = ${formatPtBrCurrency(liquido!)} - ${formatPtBrCurrency(custo.total)}',
            formatPtBrCurrency(lucro),
          ),
          if (custo.taxaAdm > 0) (custo.rotuloTaxaAdm, 'não descontada: fica no lucro', formatPtBrCurrency(custo.taxaAdm)),
          (
            rotuloLucro(lucroLiquido!, ' líquido'),
            'lucro - rateio das despesas fixas e variáveis = ${formatPtBrCurrency(lucro)} - ${formatPtBrCurrency(custo.despesas)}',
            formatPtBrCurrency(lucroLiquido),
          ),
        ],
      ],
    ];
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Faturamento',
      paisagem: false,
      infoLinhas: _info(filtro, empresa),
      conteudo: [
        if (total.pedidos == 0)
          _vazio(dados.pagamento)
        else ...[
          pw.Text(
            'Bruto: ${formatPtBrCurrency(total.total)}${comLucro ? '   |   Líquido: ${valorOuTraco(total.liquido)}' : ''}',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          if (custo != null) ...[
            pw.SizedBox(height: 2),
            pw.Text(
              '${rotuloLucro(lucro!)}: ${formatPtBrCurrency(lucro)}   |   '
              '${rotuloLucro(lucroLiquido!, ' líquido')}: ${formatPtBrCurrency(lucroLiquido)}'
              '${total.total == 0 ? '' : ' (${percentual(lucroLiquido, total.total)} do bruto)'}',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
          ],
          pw.SizedBox(height: 2),
          pw.Text(
            '${total.pedidos} pedido(s)   |   Ticket médio: ${formatPtBrCurrency(dados.ticketMedio)}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 6),
          RelatorioPdfBase.quadroFormulas(formulas),
          ...secao('Por canal de venda', 'Canal', dados.porCanal),
          ...secao('Por forma de pagamento', 'Forma de pagamento', dados.porPagamento),
          ...secao(dados.porMes ? 'Por mês' : 'Por dia', dados.porMes ? 'Mês' : 'Dia', dados.porData),
          if (custo != null) ..._rateioPdf(custo),
        ],
        if (dados.foraDoTotal case final g when g.pedidos > 0)
          _nota('${g.rotulo} (fora do total): ${g.pedidos} pedido(s), ${formatPtBrCurrency(g.total)}.'),
        if (comLucro && total.liquido == null) _nota(notaSemLiquido),
        if (comLucro && liquido != null && total.pedidos > 0 && custo == null)
          _nota('Não foi possível carregar os custos: o lucro não foi calculado.'),
        if (custo != null && custo.semCusto.isNotEmpty)
          _nota('Custo incompleto, o lucro real é menor. Sem custo no cadastro: ${custo.semCusto.join(', ')}.'),
        if (custo != null && custo.semRateio.isNotEmpty) _nota(avisoSemRateio(custo)),
        if (avisoSemFoto(dados) case final aviso?) _nota(aviso),
        // Num parágrafo só, para caber no fim da página. As contas do líquido e
        // do lucro já estão no quadro de fórmulas.
        _nota([
          if (dados.pagamento case final p?) p.nota,
          notaBruto,
          if (comLucro) notaOrigemCustos(total.lista.map((e) => e.$1)) ?? '',
        ].join(' ')),
      ],
    );
  }

  static Future<Uint8List> pdfDoces({
    required PdfPageFormat format,
    required String empresa,
    required VendasFiltro filtro,
    required DocesVendidosDados dados,
  }) {
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Doces vendidos',
      paisagem: false,
      infoLinhas: _info(filtro, empresa),
      conteudo: [
        if (dados.pedidos == 0)
          _vazio()
        else ...[
          pw.Text('Doces vendidos: ${qtd(dados.totalDoces)}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 2),
          pw.Text('${qtd(dados.totalKits)} kit(s) em ${dados.pedidos} pedido(s)', style: const pw.TextStyle(fontSize: 10)),
          pw.SizedBox(height: 6),
          RelatorioPdfBase.quadroFormulas([
            ('Doces de cada produto', 'soma de (kits vendidos x quantidade do produto no kit)', null),
            (
              'Doces vendidos',
              'soma dos doces de todos os produtos${dados.porCategoria.isEmpty ? '' : ' = ${dados.porCategoria.entries.map((e) => '${e.key} ${qtd(e.value.fold<num>(0, (s, d) => s + d.quantidade))}').join(' + ')}'}',
              qtd(dados.totalDoces),
            ),
            ('% do total', 'doces do produto / doces vendidos', null),
            (
              'Valor do kit (sem frete)',
              'soma de (quantidade x preço do kit) nos pedidos',
              formatPtBrCurrency(dados.kits.fold<num>(0, (s, k) => s + k.valor)),
            ),
          ]),
          for (final e in dados.porCategoria.entries) ...[
            RelatorioPdfBase.tituloGrupo(e.key, info: 'Total: ${qtd(e.value.fold<num>(0, (s, d) => s + d.quantidade))}'),
            RelatorioPdfBase.tabela(
              headers: const ['Doce', 'Quantidade', '% do total'],
              larguras: const {0: pw.FlexColumnWidth(4)},
              data: [
                for (final i in e.value) [i.nome, qtd(i.quantidade), percentual(i.quantidade, dados.totalDoces)],
              ],
            ),
          ],
          RelatorioPdfBase.tituloGrupo('Kits vendidos'),
          RelatorioPdfBase.tabela(
            headers: const ['Kit', 'Quantidade', 'Valor (sem frete)'],
            larguras: const {0: pw.FlexColumnWidth(4), 2: pw.FlexColumnWidth(1.5)},
            linhasDestaque: {dados.kits.length},
            // Nome do kit em dourado e a classificação num selo, como na tela.
            celula: (coluna, linha, _) => coluna == 0 && linha >= 0 && linha < dados.kits.length ? _kitPdf(dados.kits[linha]) : null,
            data: [
              for (final k in dados.kits) [k.nome, qtd(k.quantidade), formatPtBrCurrency(k.valor)],
              ['Total', qtd(dados.totalKits), formatPtBrCurrency(dados.kits.fold<num>(0, (s, k) => s + k.valor))],
            ],
          ),
        ],
        if (dados.kitsSemProduto.isNotEmpty) _nota('Kits sem produtos no cadastro (não contam doces): ${dados.kitsSemProduto.join(', ')}.'),
        _nota(notaDoces),
      ],
    );
  }
}
