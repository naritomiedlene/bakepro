import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Folha para contar o estoque à mão: os itens por tipo (ou categoria), com a
/// quantidade e a validade em branco. O saldo do sistema não aparece, para não
/// influenciar quem conta.
class EstoqueFolhaContagemPdf {
  EstoqueFolhaContagemPdf._();

  /// Linhas vazias no fim, para o mesmo item com outra validade.
  static const _linhasVazias = 8;

  /// Espaço para o título do grupo, o cabeçalho e o primeiro item. Com menos que
  /// isso no fim da página, o grupo começa na seguinte.
  static const _espacoMinimo = 130.0;

  static String titulo({required bool produtos}) => produtos ? 'Folha de contagem - Produtos' : 'Folha de contagem - Produção';

  static Future<Uint8List> pdf({
    required PdfPageFormat format,
    required bool produtos,
    required String empresa,
    required String filtro,
    required List<EstoqueLinha> linhas,
  }) {
    final grupos = <String, List<EstoqueLinha>>{};
    for (final e in linhas) {
      (grupos[e.grupo] ??= []).add(e);
    }
    final nomes = grupos.keys.toList()..sort((a, b) => semAcentoMinusculo(a).compareTo(semAcentoMinusculo(b)));
    // null = linha vazia.
    final blocos = <(String, List<EstoqueLinha?>)>[
      for (final g in nomes) (g, grupos[g]!),
      (
        'Outra validade do mesmo ${produtos ? 'produto' : 'item'}, ou ${produtos ? 'produto' : 'item'} fora da lista',
        List.filled(_linhasVazias, null),
      ),
    ];
    const leve = pw.TextStyle(fontSize: 8, color: PdfColors.grey700);
    const campo = pw.TextStyle(fontSize: 10);
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: titulo(produtos: produtos),
      paisagem: false,
      infoLinhas: [filtro, 'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}'],
      conteudo: [
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, bottom: 10),
          child: pw.Text('Contado por: ______________________________________     Data da contagem: _____ / _____ / _________', style: campo),
        ),
        for (final (titulo, itens) in blocos) ...[
          pw.NewPage(freeSpace: _espacoMinimo),
          RelatorioPdfBase.tituloGrupo(titulo),
          _tabela(itens, produtos: produtos),
        ],
        pw.SizedBox(height: 8),
        pw.Text('Depois de contar, digite os números no botão Contagem, em ${produtos ? 'Estoque de Produtos' : 'Estoque de Produção'}.', style: leve),
      ],
    );
  }

  static pw.Widget _tabela(List<EstoqueLinha?> itens, {required bool produtos}) {
    const leve = pw.TextStyle(fontSize: 8, color: PdfColors.grey700);
    const campo = pw.TextStyle(fontSize: 10);
    return RelatorioPdfBase.tabela(
      headers: [produtos ? 'Produto' : 'Item', 'Quantidade disponível', 'Validade'],
      larguras: const {
        0: pw.FlexColumnWidth(3),
        1: pw.FlexColumnWidth(1.5),
        2: pw.FlexColumnWidth(1.5),
      },
      data: [for (final e in itens) [e?.nome ?? '', e?.unidade ?? '', '']],
      celula: (coluna, i, texto) {
        if (i < 0) return null;
        final descricao = itens[i]?.descricao ?? '';
        // Altura para escrever à mão.
        return pw.Container(
          constraints: const pw.BoxConstraints(minHeight: 18),
          alignment: coluna == 0 ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
          child: switch (coluna) {
            0 => pw.Column(
                mainAxisSize: pw.MainAxisSize.min,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(texto, style: campo),
                  if (descricao.isNotEmpty) pw.Text(descricao, style: leve),
                ],
              ),
            1 => pw.Text(texto, style: campo),
            _ => pw.Text('____ / ____ / ________', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600)),
          },
        );
      },
    );
  }
}
