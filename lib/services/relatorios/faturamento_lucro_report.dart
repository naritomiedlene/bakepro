import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Lucro de um pedido no relatório Faturamento e Lucro.
///
/// Como no Faturamento, a taxa administrativa das embalagens NÃO é
/// descontada. Ela já está no preço do kit e fica para a empresa, então faz
/// parte do lucro ([taxaAdm] mostra quanto do lucro veio dela).
class LucroPedido {
  LucroPedido(this.pedido, this.custo, {required this.noTotal});

  final VendasPedido pedido;

  /// Custos dos kits do pedido. Null: não foi possível calcular.
  final VendasCusto? custo;

  /// Entra no total do período, conforme o filtro de pagamento.
  final bool noTotal;

  num get bruto => pedido.bruto;
  num? get taxas => pedido.totalDescontos;
  num? get liquido => pedido.liquido;

  /// Faturamento líquido - custo dos doces - custo das embalagens.
  num? get lucro {
    final l = liquido, c = custo;
    if (l == null || c == null) return null;
    return l - c.producao - c.embalagens;
  }

  /// Lucro - rateio das despesas fixas e variáveis.
  num? get lucroLiquido {
    final l = lucro;
    return l == null ? null : l - custo!.despesas;
  }
}

/// Pedidos do período com o lucro de cada um e o total dos que o filtro
/// de pagamento inclui.
class FaturamentoLucroDados {
  FaturamentoLucroDados._(this.faturamento, this.pedidos);

  final FaturamentoDados faturamento;

  /// Todos os pedidos do período (sem os cancelados),
  /// pela data e, no mesmo dia, pelo número.
  final List<LucroPedido> pedidos;

  /// Os custos de algum pedido não carregaram.
  bool custoFalhou = false;

  /// Filtro de pagamento usado.
  VendasPagamento get pagamento => faturamento.pagamento ?? VendasPagamento.todos;

  /// Pedidos que entram no total.
  List<LucroPedido> get somados => [for (final p in pedidos) if (p.noTotal) p];

  num get bruto => faturamento.total.total;
  num get kits => faturamento.total.kits;
  num get frete => faturamento.total.frete;

  /// Taxas somadas pelo nome ("Imposto", "Taxa do PIX"...). Null se algum
  /// pedido do total não pôde ser calculado.
  Map<String, num>? get taxasPorNome => faturamento.taxasPorNome;

  num? _soma(num? Function(LucroPedido p) valor) {
    num s = 0;
    for (final p in somados) {
      final v = valor(p);
      if (v == null) return null;
      s += v;
    }
    return s;
  }

  num? get taxas => _soma((p) => p.taxas);
  num? get liquido => _soma((p) => p.liquido);
  num? get producao => _soma((p) => p.custo?.producao);
  num? get embalagens => _soma((p) => p.custo?.embalagens);
  num? get taxaAdm => _soma((p) => p.custo?.taxaAdm);
  num? get despesas => _soma((p) => p.custo?.despesas);
  num? get lucro => _soma((p) => p.lucro);
  num? get lucroLiquido => _soma((p) => p.lucroLiquido);

  /// Percentuais da taxa administrativa usados nos pedidos do total.
  Set<num> get percentuaisTaxaAdm => {for (final p in somados) ...?p.custo?.percentuaisTaxaAdm};

  String get rotuloTaxaAdm {
    final pcts = percentuaisTaxaAdm;
    return pcts.length == 1 ? 'Taxa administrativa ${VendasReport.taxa(pcts.single)} das embalagens' : 'Taxa administrativa das embalagens';
  }

  /// Kits sem custo no cadastro (pedidos do total).
  Set<String> get semCusto => {for (final p in somados) ...?p.custo?.semCusto};

  /// Categorias de doce sem rateio de despesas (pedidos do total).
  Set<String> get semRateio => {for (final p in somados) ...?p.custo?.semRateio};

  /// Carrega o faturamento do período (com taxas) e os custos de cada pedido.
  /// Só para administradores.
  static Future<FaturamentoLucroDados> carregar(VendasFiltro filtro, int? empresaId) async {
    final pagamento = filtro.pagamento ?? VendasPagamento.todos;
    final f = await VendasReport.carregarFaturamento(filtro, empresaId, comLucro: true);
    final todos = [
      for (final g in [f.total, f.foraDoTotal])
        for (final (p, _) in g.lista) p,
    ]..sort((a, b) {
        final da = a.data, db = b.data;
        if (da != null && db != null && da != db) return da.compareTo(db);
        if (da == null && db != null) return 1;
        if (da != null && db == null) return -1;
        return a.id.compareTo(b.id);
      });
    var falhou = false;
    final linhas = <LucroPedido>[];
    for (final p in todos) {
      VendasCusto? custo;
      try {
        custo = await f.custoDoPedido(p);
      } catch (e) {
        debugPrint('FaturamentoLucro: custos do pedido ${p.id} falharam: $e');
        falhou = true;
      }
      linhas.add(LucroPedido(p, custo, noTotal: pagamento.inclui(p)));
    }
    return FaturamentoLucroDados._(f, linhas)..custoFalhou = falhou;
  }
}

class FaturamentoLucroReport {
  FaturamentoLucroReport._();

  static const titulo = 'Faturamento e Lucro';

  static const notaTaxaAdm = 'A taxa administrativa das embalagens já está no preço do kit e fica para a empresa: '
      'ela não é descontada e faz parte do lucro. Em cada pedido aparece quanto do lucro veio dela.';
  static String notaForaDoTotal(VendasPagamento p) => '${p.nota} '
      '${p == VendasPagamento.todos ? '' : 'Os demais aparecem em cinza, fora do total. '}Cancelados não aparecem.';
  static const notaCalculo = 'Taxas: imposto, taxa do app de delivery, taxa do PIX ou do cartão e motoboy (ou o valor cobrado '
      'pelo app de entrega). Lucro: faturamento líquido - custo dos doces - custo das embalagens. Lucro líquido: lucro - '
      'rateio das despesas fixas e variáveis ativas, pela categoria de cada doce.';

  /// Status no PDF; fora do total marcado com * (a linha sai em cinza).
  static String _status(LucroPedido p) => 
      '${PedidoCodigos.statusLabel(p.pedido.status)}${p.pedido.situacaoPagamento == null ? '' : ' - ${p.pedido.situacaoPagamento}'}${p.noTotal ? '' : ' *'}';

  static String _menos(num? v) => v == null ? '-' : (v == 0 ? formatPtBrCurrency(0) : '- ${formatPtBrCurrency(v)}');

  static const _corForaTotal = PdfColors.grey600;
  static const _corTaxaAdm = PdfColor.fromInt(0xFF7A5A12);
  static const _fundoTaxaAdm = PdfColor.fromInt(0xFFFFF3D6);
  static const _corLucro = PdfColor.fromInt(0xFF1B5E20);
  static const _corPrejuizo = PdfColors.red800;

  static Future<Uint8List> pdf({
    required PdfPageFormat format,
    required String empresa,
    required VendasFiltro filtro,
    required FaturamentoLucroDados dados,
  }) {
    final pedidos = dados.pedidos;
    final somados = dados.somados;
    final lucro = dados.lucro;
    final lucroLiquido = dados.lucroLiquido;
    final bruto = dados.bruto;
    String pct(num? v) => v == null ? '-' : VendasReport.percentual(v, bruto);
    String rotuloLucro(num? v, [String sufixo = '']) => '${v != null && v < 0 ? 'Prejuízo' : 'Lucro'}$sufixo';

    // ---- Pedidos do período (uma linha por pedido + total).
    const headers = [
      'Nº',
      'Data',
      'Cliente',
      'Status',
      'Total do pedido',
      'Taxas',
      'Custo dos doces',
      'Embalagens',
      'Lucro',
      'Taxa adm. (no lucro)',
      'Despesas (rateio)',
      'Lucro líquido',
    ];
    final linhas = <List<String>>[
      for (final p in pedidos)
        [
          '${p.pedido.id}',
          p.pedido.data == null ? '-' : formatarDataBr(p.pedido.data!),
          p.pedido.cliente.isEmpty ? '-' : p.pedido.cliente,
          _status(p),
          formatPtBrCurrency(p.bruto),
          _menos(p.taxas),
          _menos(p.custo?.producao),
          _menos(p.custo?.embalagens),
          VendasReport.valorOuTraco(p.lucro),
          VendasReport.valorOuTraco(p.custo?.taxaAdm),
          _menos(p.custo?.despesas),
          VendasReport.valorOuTraco(p.lucroLiquido),
        ],
      [
        '',
        '',
        'Total: ${dados.pagamento.contar(somados.length)}',
        '',
        formatPtBrCurrency(bruto),
        _menos(dados.taxas),
        _menos(dados.producao),
        _menos(dados.embalagens),
        VendasReport.valorOuTraco(lucro),
        VendasReport.valorOuTraco(dados.taxaAdm),
        _menos(dados.despesas),
        VendasReport.valorOuTraco(lucroLiquido),
      ],
    ];
    final iTotal = pedidos.length;
    pw.Widget? celulaPedido(int coluna, int linha, String texto) {
      final total = linha == iTotal;
      final fora = !total && !pedidos[linha].noTotal;
      final lucroCol = coluna == 8 || coluna == 11;
      final taxaAdmCol = coluna == 9;
      PdfColor? cor;
      if (fora) {
        cor = _corForaTotal;
      } else if (taxaAdmCol) {
        cor = _corTaxaAdm;
      } else if (lucroCol) {
        cor = texto.startsWith('-') && texto != '-' ? _corPrejuizo : _corLucro;
      }
      return pw.Container(
        color: taxaAdmCol && !fora ? _fundoTaxaAdm : null,
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        alignment: coluna <= 3 ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
        child: pw.Text(
          texto,
          style: pw.TextStyle(
            fontSize: 7.5,
            color: cor,
            fontWeight: total || (lucroCol && !fora) ? pw.FontWeight.bold : pw.FontWeight.normal,
            fontStyle: fora ? pw.FontStyle.italic : pw.FontStyle.normal,
          ),
        ),
      );
    }

    // ---- Total do período: do faturamento até o lucro, conta por conta.
    final taxasNome = dados.taxasPorNome;
    final demo = <(String, String, String, String)>[
      // (tipo, conta, valor, % do faturamento). Tipo: '' normal, '=' resultado, 'adm' destaque.
      ('', 'Itens', formatPtBrCurrency(dados.kits), pct(dados.kits)),
      ('', '+ Frete cobrado do cliente', formatPtBrCurrency(dados.frete), pct(dados.frete)),
      ('=', 'Faturamento bruto', formatPtBrCurrency(bruto), pct(bruto)),
      if (taxasNome != null)
        for (final e in taxasNome.entries) ('', '- ${e.key}', _menos(e.value), pct(e.value))
      else
        ('', '- Taxas (imposto, app, PIX/cartão, motoboy)', _menos(dados.taxas), pct(dados.taxas)),
      ('=', 'Faturamento líquido', VendasReport.valorOuTraco(dados.liquido), pct(dados.liquido)),
      ('', '- Custo de produção dos doces', _menos(dados.producao), pct(dados.producao)),
      ('', '- Custo das embalagens (sem a taxa administrativa)', _menos(dados.embalagens), pct(dados.embalagens)),
      ('=', rotuloLucro(lucro), VendasReport.valorOuTraco(lucro), pct(lucro)),
      ('adm', '   Inclui ${dados.rotuloTaxaAdm.replaceFirst('Taxa', 'taxa')} (não descontada: fica no lucro)', VendasReport.valorOuTraco(dados.taxaAdm), pct(dados.taxaAdm)),
      ('', '- Rateio das despesas fixas e variáveis', _menos(dados.despesas), pct(dados.despesas)),
      ('=', rotuloLucro(lucroLiquido, ' líquido'), VendasReport.valorOuTraco(lucroLiquido), pct(lucroLiquido)),
    ];
    pw.Widget? celulaDemo(int coluna, int linha, String texto) {
      final (tipo, conta, _, _) = demo[linha];
      final resultado = tipo == '=';
      final adm = tipo == 'adm';
      final ehLucro = resultado && (conta.startsWith('Lucro') || conta.startsWith('Prejuízo'));
      PdfColor? cor;
      if (adm) cor = _corTaxaAdm;
      if (ehLucro && coluna > 0) cor = conta.startsWith('Prejuízo') ? _corPrejuizo : _corLucro;
      return pw.Container(
        color: adm ? _fundoTaxaAdm : null,
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
        alignment: coluna == 0 ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
        child: pw.Text(
          texto,
          style: pw.TextStyle(
            fontSize: resultado ? 9.5 : 8.5,
            color: cor,
            fontWeight: resultado || adm ? pw.FontWeight.bold : pw.FontWeight.normal,
            fontStyle: adm ? pw.FontStyle.italic : pw.FontStyle.normal,
          ),
        ),
      );
    }

    // Ao lado do total do período, para não abrir uma página só com elas.
    final notas = <String>[
      notaTaxaAdm,
      '${notaForaDoTotal(dados.pagamento)}${somados.length == pedidos.length ? '' : ' * = fora do total.'}',
      notaCalculo,
      if (VendasReport.notaOrigemCustos(dados.pedidos.map((p) => p.pedido)) case final origem?) origem,
    ];
    final avisos = <String>[
      if (dados.custoFalhou) 'Não foi possível carregar os custos de algum pedido: o lucro dele não foi calculado ("-").',
      if (dados.liquido == null && !dados.custoFalhou) VendasReport.notaSemLiquido,
      if (dados.semCusto.isNotEmpty) 'Custo incompleto, o lucro real é menor. Sem custo no cadastro: ${dados.semCusto.join(', ')}.',
      if (dados.semRateio.isNotEmpty)
        'Lucro líquido maior que o real: sem rateio de despesas na categoria de ${dados.semRateio.join(', ')}.',
      if (VendasReport.avisoSemFoto(dados.faturamento) case final aviso?) aviso,
    ];
    pw.Widget nota(String n) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Text(n, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
        );

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: titulo,
      paisagem: true,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Período: ${filtro.periodoLabel}   |   Pela ${filtro.base.rotulo.toLowerCase()}'
            '   |   Entram: ${dados.pagamento.descricao}',
      ],
      conteudo: [
        if (pedidos.isEmpty)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhum pedido no período.'))
        else ...[
          pw.Text(
            'Faturamento bruto: ${formatPtBrCurrency(bruto)}   |   ${rotuloLucro(lucro)}: ${VendasReport.valorOuTraco(lucro)}'
            '   |   ${rotuloLucro(lucroLiquido, ' líquido')}: ${VendasReport.valorOuTraco(lucroLiquido)}'
            '${lucroLiquido == null || bruto == 0 ? '' : ' (${pct(lucroLiquido)} do faturamento)'}',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            'O lucro inclui ${VendasReport.valorOuTraco(dados.taxaAdm)} de taxa administrativa das embalagens.',
            style: pw.TextStyle(fontSize: 10, color: _corTaxaAdm, fontWeight: pw.FontWeight.bold),
          ),
          RelatorioPdfBase.tituloGrupo(
            'Pedidos do período',
            info: '${pedidos.length} pedido(s), ${somados.length} no total',
          ),
          RelatorioPdfBase.tabela(
            headers: headers,
            data: linhas,
            colunasEsquerda: const {0, 1, 2, 3},
            larguras: const {
              0: pw.FlexColumnWidth(0.4),
              1: pw.FlexColumnWidth(0.95),
              2: pw.FlexColumnWidth(1.8),
              3: pw.FlexColumnWidth(1.45),
            },
            linhasDestaque: {iTotal},
            celula: celulaPedido,
          ),
          // Título e conta juntos: sem espaço para o quadro inteiro, vai para a
          // página seguinte.
          pw.NewPage(freeSpace: 300),
          pw.Container(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                RelatorioPdfBase.tituloGrupo('Total do período', info: 'Do faturamento ao lucro (${dados.pagamento.descricao})'),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.SizedBox(
                      width: 520,
                      child: RelatorioPdfBase.tabela(
                        headers: const ['Conta', 'Valor', '% do faturamento'],
                        data: [for (final (_, conta, valor, p) in demo) [conta, valor, p]],
                        larguras: const {0: pw.FlexColumnWidth(3.2), 1: pw.FlexColumnWidth(1.1), 2: pw.FlexColumnWidth(0.9)},
                        celula: celulaDemo,
                      ),
                    ),
                    pw.SizedBox(width: 16),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [for (final n in notas) nota(n)],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        for (final n in avisos) nota(n),
      ],
    );
  }
}
