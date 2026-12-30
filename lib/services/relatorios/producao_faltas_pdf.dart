import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Lista de itens faltantes de uma produção: a mesma da tela, para levar às compras.
class ProducaoFaltasPdf {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String producao,
    required List<FaltaProducao> faltas,
  }) {
    final comprar = [for (final f in faltas) if (!f.linha.ehBase) f];
    final bases = [for (final f in faltas) if (f.linha.ehBase) f];
    const leve = pw.TextStyle(fontSize: 8, color: PdfColors.grey700);
    const alerta = pw.TextStyle(fontSize: 8, color: PdfColors.red800);

    pw.Widget tabela(List<FaltaProducao> lista, {required bool base}) {
      String qtd(FaltaProducao f, num v) => quantidadeCurta(v, f.linha.unidade);
      return RelatorioPdfBase.tabela(
        headers: [base ? 'Base' : 'Item', 'Necessário', 'No estoque', base ? 'A produzir' : 'A comprar', if (!base) 'Pacotes'],
        data: [
          for (final f in lista) [f.linha.nome, qtd(f, f.necessario), qtd(f, f.linha.saldo), qtd(f, f.falta), if (!base) ''],
        ],
        colunasEsquerda: const {0, 4},
        larguras: {0: const pw.FlexColumnWidth(2.4), if (!base) 4: const pw.FlexColumnWidth(2.6)},
        celula: (coluna, linha, texto) {
          if (linha < 0) return null;
          final f = lista[linha];
          return switch (coluna) {
            0 => pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(texto, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                  if (f.semReceita) pw.Text('Receita incompleta: os ingredientes desta base não entraram na lista.', style: alerta),
                  for (final l in f.vencidos)
                    pw.Text('Vencido: lote ${l.id}, ${qtd(f, l.saldo)}, em ${formatarDataBr(l.validade!)}', style: alerta),
                ],
              ),
            3 => pw.Text(texto, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
            4 when f.pacotes.isEmpty => pw.Text('Sem embalagem de compra cadastrada', style: leve),
            4 => pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  for (final (i, p) in f.pacotes.indexed)
                    pw.Text(
                      '${i == 0 ? '' : 'ou '}${p.quantidade} × ${p.tamanho}${p.marcas.isEmpty ? '' : '  (${p.marcas})'}',
                      style: i == 0 ? const pw.TextStyle(fontSize: 9) : leve,
                    ),
                ],
              ),
            _ => null,
          };
        },
      );
    }

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Itens faltantes',
      paisagem: false,
      infoLinhas: ['Produção: $producao', 'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}'],
      conteudo: [
        if (comprar.isNotEmpty) ...[
          RelatorioPdfBase.tituloGrupo('Comprar', info: 'Quantidades na unidade da receita'),
          tabela(comprar, base: false),
        ],
        if (bases.isNotEmpty) ...[
          RelatorioPdfBase.tituloGrupo('Bases a produzir', info: 'Feitas aqui: não se compram'),
          tabela(bases, base: true),
        ],
        pw.SizedBox(height: 10),
        pw.Text(
          'Estoque no momento em que a lista foi gerada. Lotes vencidos não entram em "No estoque". Outras produções registradas não são descontadas.',
          style: leve,
        ),
      ],
    );
  }
}
