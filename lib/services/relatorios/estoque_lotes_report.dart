import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/producao_service.dart' show quantidadeCurta;
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Um produto ou item com os lotes que têm saldo.
class EstoqueComLotes {
  const EstoqueComLotes(this.linha, this.lotes, {this.umLocal = false});

  final EstoqueLinha linha;

  /// O que vence primeiro antes.
  final List<LoteEstoque> lotes;

  /// Só os lotes de um local: a reserva não é por local e fica fora da conta.
  final bool umLocal;

  String qtd(num v) => quantidadeCurta(v, linha.unidade);

  num _soma(bool vencido) => lotes.where((l) => l.vencido == vencido).fold<num>(0, (s, l) => s + l.saldo);
  num get saldo => _soma(false);
  num get vencido => _soma(true);
  num get reservado => umLocal ? 0 : linha.reservado;
  num get disponivel => saldo - reservado;

  /// "Saldo 30 un • Reservado 5 un • Vencido 2 un"; vazio quando tudo está disponível.
  String get detalhe => [
        if (reservado > 0) ...['Saldo ${qtd(saldo)}', 'Reservado ${qtd(reservado)}'],
        if (vencido > 0) 'Vencido ${qtd(vencido)}',
      ].join(' • ');
}

/// Relatório "Estoque por lote", de produtos ou de itens e bases prontas.
class EstoqueLotesReport {
  EstoqueLotesReport._();

  static String titulo({required bool produtos}) => produtos ? 'Estoque de Produtos por lote' : 'Estoque de Produção por lote';

  static String nota({required bool produtos}) => [
        'Disponível = saldo dentro da validade, menos o reservado para pedidos e encomendas.',
        'A reserva é do ${produtos ? 'produto' : 'item'}, não de um lote.',
        'Lote vencido não conta.',
      ].join(' ');

  static String data(DateTime? d) => d == null ? '-' : formatarDataBr(d);

  /// Quem tem algum lote com saldo, em ordem alfabética.
  static Future<List<EstoqueComLotes>> carregar(int empresaId, {required bool produtos}) async {
    final (linhas, lotes) = await (EstoqueService.listar(empresaId, produtos: produtos), EstoqueService.lotes(empresaId)).wait;
    final porLinha = <int, List<LoteEstoque>>{};
    for (final l in lotes) {
      (porLinha[l.estoqueId] ??= []).add(l);
    }
    return [
      for (final e in linhas)
        if (porLinha[e.id] case final seus?) EstoqueComLotes(e, seus),
    ]..sort((a, b) => semAcentoMinusculo(a.linha.nome).compareTo(semAcentoMinusculo(b.linha.nome)));
  }

  static Future<Uint8List> pdf({
    required PdfPageFormat format,
    required bool produtos,
    required String empresa,
    required String filtro,
    required List<EstoqueComLotes> estoques,
  }) {
    // Uma linha do produto seguida das linhas dos lotes dele.
    final linhas = <(EstoqueComLotes, LoteEstoque?)>[
      for (final e in estoques) ...[(e, null), for (final l in e.lotes) (e, l)],
    ];
    final negrito = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.white);
    const detalhe = pw.TextStyle(fontSize: 8, color: PdfColors.white);
    const leve = pw.TextStyle(fontSize: 8, color: PdfColors.grey700);
    const alerta = pw.TextStyle(fontSize: 9, color: PdfColors.red800);
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: titulo(produtos: produtos),
      paisagem: false,
      infoLinhas: [filtro, 'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}'],
      conteudo: [
        RelatorioPdfBase.tabela(
          headers: [produtos ? 'Produto / lote' : 'Item / lote', 'Local', 'Origem', 'Fabricação', 'Validade', 'Quantidade'],
          colunasEsquerda: const {0, 1, 2},
          linhasGrupo: {
            for (final (i, (_, l)) in linhas.indexed)
              if (l == null) i,
          },
          larguras: const {
            0: pw.FlexColumnWidth(2.8),
            1: pw.FlexColumnWidth(1.6),
            2: pw.FlexColumnWidth(1.6),
            3: pw.FlexColumnWidth(1.1),
            4: pw.FlexColumnWidth(1.1),
            5: pw.FlexColumnWidth(1.3),
          },
          data: [
            for (final (e, l) in linhas)
              l == null
                  ? [e.linha.nome, '', '', '', e.umLocal ? 'Neste local' : 'Disponível', e.qtd(e.disponivel)]
                  : ['Lote ${l.id}', l.local.rotulo, l.origem, data(l.fabricacao), data(l.validade), e.qtd(l.saldo)],
          ],
          celula: (coluna, i, texto) {
            if (i < 0) return null;
            final (e, l) = linhas[i];
            if (l != null) {
              if (coluna == 0) return pw.Padding(padding: const pw.EdgeInsets.only(left: 10), child: pw.Text(texto, style: l.vencido ? alerta : const pw.TextStyle(fontSize: 9)));
              if (coluna == 4 && l.vencido) return pw.Text('$texto\nVencido', textAlign: pw.TextAlign.right, style: alerta);
              return l.vencido ? pw.Text(texto, style: alerta) : null;
            }
            if (coluna != 0) return pw.Text(texto, style: negrito);
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(texto, style: negrito),
                if (e.linha.descricao.isNotEmpty) pw.Text(e.linha.descricao, style: detalhe),
                if (e.detalhe.isNotEmpty) pw.Text(e.detalhe, style: detalhe),
              ],
            );
          },
        ),
        pw.SizedBox(height: 10),
        pw.Text(nota(produtos: produtos), style: leve),
      ],
    );
  }
}
