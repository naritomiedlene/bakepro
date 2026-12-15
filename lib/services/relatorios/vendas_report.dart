import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Data do pedido usada para saber se ele entra no período.
enum VendasBaseData {
  pedido('datapedido', 'Data do pedido'),
  entrega('dataentrega', 'Data da entrega');

  const VendasBaseData(this.coluna, this.rotulo);
  final String coluna;
  final String rotulo;
}

/// Período (dias inteiros, inclusive o último) e a data que conta.
class VendasFiltro {
  const VendasFiltro({required this.de, required this.ate, required this.base});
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
}

/// Total de um agrupamento de pedidos (dia, canal, forma de pagamento).
class VendasGrupo {
  VendasGrupo(this.rotulo);
  final String rotulo;
  int pedidos = 0;
  num kits = 0;
  num frete = 0;
  num get total => kits + frete;

  /// Pedidos somados, com o total (kits + frete) de cada um.
  final List<(VendasPedido, num)> lista = [];

  void somar(VendasPedido pedido, num valorKits, num valorFrete) {
    lista.add((pedido, valorKits + valorFrete));
    pedidos++;
    kits += valorKits;
    frete += valorFrete;
  }
}

/// Faturamento do período. Entram os pedidos pagos (aguardando embalar,
/// aguardando despachar e despachados); os demais são só informados à parte.
class FaturamentoDados {
  final VendasGrupo total = VendasGrupo('Total');
  final VendasGrupo aguardandoPagamento = VendasGrupo('Aguardando pagamento');
  final VendasGrupo cancelados = VendasGrupo('Cancelados');

  /// Por dia ou, em períodos longos, por mês (em ordem de data).
  List<VendasGrupo> porData = const [];
  bool porMes = false;
  List<VendasGrupo> porCanal = const [];
  List<VendasGrupo> porPagamento = const [];

  num get ticketMedio => total.pedidos == 0 ? 0 : total.total / total.pedidos;
}

/// Quantidade vendida de um doce (produto) ou kit.
class VendasItem {
  VendasItem({required this.nome, this.grupo = ''});
  final String nome;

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
  static const notaFaturamento = 'Entram os pedidos já pagos (aguardando embalar, aguardando despachar e despachados). '
      'Valor bruto: kits + frete cobrado do cliente, sem descontar taxas de app e cartão nem imposto.';
  static const notaDoces = 'Entram os pedidos já pagos. Doces = kits vendidos × produtos de cada kit, '
      'pela composição atual do cadastro do kit.';

  static const _pagina = 1000;

  static const _statusPagos = [
    PedidoCodigos.statusAguardandoEmbalar,
    PedidoCodigos.statusAguardandoDespachar,
    PedidoCodigos.statusDespachado,
  ];

  /// O Supabase devolve no máximo 1000 linhas por consulta: lê em páginas.
  static Future<List<Map<String, dynamic>>> _pedidos(VendasFiltro f, int? empresaId, String select, {bool soPagos = false}) async {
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

  static Future<FaturamentoDados> carregarFaturamento(VendasFiltro f, int? empresaId) async {
    final rows = await _pedidos(
      f,
      empresaId,
      'pedidoid,status,tipopedido,formapagamento,valorfrete,${f.base.coluna},nomeclienteapp, cliente:clienteid(nome), pedidokit(quantidade,precounitario), '
      'empresadelivery:empresadeliveryid(delivery:deliveryid(nome))',
    );
    final d = FaturamentoDados()..porMes = f.ate.difference(f.de).inDays > 62;
    final datas = <String, VendasGrupo>{};
    final canais = <String, VendasGrupo>{};
    final pagamentos = <String, VendasGrupo>{};
    for (final r in rows) {
      num kits = 0;
      for (final k in (r['pedidokit'] as List? ?? const [])) {
        if (k is Map) kits += (parsePtBrNumber(k['quantidade']) ?? 0) * (parsePtBrNumber(k['precounitario']) ?? 0);
      }
      final frete = parsePtBrNumber(r['valorfrete']) ?? 0;
      final pedido = VendasPedido._(r, f.base);
      final status = pedido.status;
      if (status == PedidoCodigos.statusAguardandoPagamento) d.aguardandoPagamento.somar(pedido, kits, frete);
      if (status == PedidoCodigos.statusCancelado) d.cancelados.somar(pedido, kits, frete);
      if (!_statusPagos.contains(status)) continue;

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
      final rotuloPag = PedidoCodigos.pagamentoLabel(r['formapagamento']?.toString());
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
    final rows = await _pedidos(
      f,
      empresaId,
      'pedidoid,status,${f.base.coluna},nomeclienteapp, cliente:clienteid(nome), pedidokit(kitid,quantidade,precounitario,kit:kitid(nome))',
      soPagos: true,
    );
    final d = DocesVendidosDados()..pedidos = rows.length;
    final kits = <int, VendasItem>{};
    for (final r in rows) {
      final pedido = VendasPedido._(r, f.base);
      for (final k in (r['pedidokit'] as List? ?? const [])) {
        if (k is! Map) continue;
        final id = (k['kitid'] as num?)?.toInt();
        if (id == null) continue;
        final qtd = parsePtBrNumber(k['quantidade']) ?? 0;
        kits.putIfAbsent(id, () => VendasItem(nome: _nome(k['kit'], 'Kit #$id')))
          ..somar(pedido, qtd)
          ..valor += qtd * (parsePtBrNumber(k['precounitario']) ?? 0);
      }
    }

    final doces = <int, VendasItem>{};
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

  /// Quantidade sem casas decimais quando inteira.
  static String qtd(num v) => formatPtBrMoneyThousands(v, decimalDigits: (v - v.round()).abs() < 0.005 ? 0 : 2);

  static String percentual(num parte, num total) => total == 0 ? '-' : '${formatPtBrMoney(parte * 100 / total, decimalDigits: 1)}%';

  // --------------------------------------------------------------------- PDF

  static List<String> _info(VendasFiltro f, String empresa) => [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Período: ${f.periodoLabel}   |   Pela ${f.base.rotulo.toLowerCase()}',
      ];

  static pw.Widget _nota(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 10),
        child: pw.Text(s, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
      );

  static pw.Widget _vazio() =>
      pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhum pedido pago no período.'));

  static Future<Uint8List> pdfFaturamento({
    required PdfPageFormat format,
    required String empresa,
    required VendasFiltro filtro,
    required FaturamentoDados dados,
  }) {
    final total = dados.total;
    List<pw.Widget> secao(String titulo, String coluna, List<VendasGrupo> grupos) => [
          RelatorioPdfBase.tituloGrupo(titulo),
          RelatorioPdfBase.tabela(
            headers: [coluna, 'Pedidos', 'Kits', 'Frete', 'Total', '%'],
            larguras: const {0: pw.FlexColumnWidth(2.2), 5: pw.FlexColumnWidth(0.7)},
            linhasDestaque: {grupos.length},
            data: [
              for (final g in [...grupos, total])
                [
                  g.rotulo,
                  '${g.pedidos}',
                  formatPtBrCurrency(g.kits),
                  formatPtBrCurrency(g.frete),
                  formatPtBrCurrency(g.total),
                  percentual(g.total, total.total),
                ],
            ],
          ),
        ];
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Faturamento',
      paisagem: false,
      infoLinhas: _info(filtro, empresa),
      conteudo: [
        if (total.pedidos == 0)
          _vazio()
        else ...[
          pw.Text('Faturamento: ${formatPtBrCurrency(total.total)}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 2),
          pw.Text(
            '${total.pedidos} pedido(s)   |   Ticket médio: ${formatPtBrCurrency(dados.ticketMedio)}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          ...secao('Por canal de venda', 'Canal', dados.porCanal),
          ...secao('Por forma de pagamento', 'Forma de pagamento', dados.porPagamento),
          ...secao(dados.porMes ? 'Por mês' : 'Por dia', dados.porMes ? 'Mês' : 'Dia', dados.porData),
        ],
        for (final g in [dados.aguardandoPagamento, dados.cancelados])
          if (g.pedidos > 0) _nota('${g.rotulo} (fora do total): ${g.pedidos} pedido(s), ${formatPtBrCurrency(g.total)}.'),
        _nota(notaFaturamento),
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
