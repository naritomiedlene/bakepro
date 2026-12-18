import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Relatório "Itens" (mesmas informações da lista de itens, com os filtros aplicados).
class ItemPdfReport {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String filtroTipo,
    String filtroOrigem = 'TODOS',
    required String filtroNome,
    required List<Map<String, dynamic>> itens,
    Map<int, List<Map<String, dynamic>>> embalagensPorItem = const {},
  }) {
    String? rel(Object? related, String field) {
      final v = related is Map ? related[field]?.toString().trim() : null;
      return (v == null || v.isEmpty || v == 'null') ? null : v;
    }

    // Custo por unidade de uso (ex.: "R$ 4,0000/Un.").
    String custo(Map<String, dynamic> r) {
      final v = parsePtBrNumber(r['custounitario']);
      if (v == null) return '-';
      final c = formatPtBrCurrency(v, decimalDigits: 4);
      final u = rel(r['unidade'], 'unidade');
      return u == null ? c : '$c/$u';
    }

    String data(Object? raw) {
      final dt = raw == null ? null : DateTime.tryParse(raw.toString());
      if (dt == null) return '-';
      final l = dt.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(l.day)}/${two(l.month)}/${l.year}';
    }

    // Embalagem de compra: preço e custo por unidade de uso (preço ÷ qtde em 1 emb.).
    String preco(Map<String, dynamic> e) {
      final v = parsePtBrNumber(e['precoembalagem']);
      return (v == null || v == 0) ? '-' : formatPtBrCurrency(v);
    }

    String custoEmb(Map<String, dynamic> e, Map<String, dynamic> item) {
      final p = parsePtBrNumber(e['precoembalagem']);
      final q = parsePtBrNumber(e['qtdusoporembalagem']);
      if (p == null || q == null || p <= 0 || q <= 0) return '-';
      final c = formatPtBrCurrency(p / q, decimalDigits: 4);
      final u = rel(item['unidade'], 'unidade');
      return u == null ? c : '$c/$u';
    }

    String umaEmb(Map<String, dynamic> e) {
      final eq = EmbalagemCompraService.equivale(e);
      return eq.isEmpty ? '-' : eq;
    }

    String txt(String v) => v.trim().isEmpty ? '-' : v.trim();

    // Cada item é uma linha: [item, unidade, custo em uso, data] e as sub-linhas
    // das embalagens ativas (7 colunas cada). Item produzido (ou sem embalagem):
    // uma sub-linha com o fornecedor e a marca do cadastro do próprio item.
    ({List<String> item, List<List<String>> embs}) linha(Map<String, dynamic> r) {
      final id = (r['itemid'] as num?)?.toInt();
      final embs = id == null ? const <Map<String, dynamic>>[] : (embalagensPorItem[id] ?? const []);
      final item = [
        (r['nome'] ?? '').toString().trim(),
        rel(r['unidade'], 'unidade') ?? '-',
        custo(r),
        data(r['dataatualizacao']),
      ];
      if (embs.isEmpty) {
        return (
          item: item,
          embs: [
            ['-', rel(r['fornecedor'], 'nomefantasia') ?? '-', rel(r['marca'], 'nome') ?? '-', '-', '-', '-', '-'],
          ],
        );
      }
      return (
        item: item,
        embs: [
          for (final e in embs)
            [
              txt(EmbalagemCompraService.tamanho(e)),
              txt(EmbalagemCompraService.fornecedorNome(e)),
              txt(EmbalagemCompraService.marcaNome(e)),
              txt(e['codigobarras']?.toString() ?? ''),
              umaEmb(e),
              preco(e),
              custoEmb(e, r),
            ],
        ],
      );
    }

    // Tabela "mesclada": colunas do item centralizadas na altura de todas as
    // embalagens dele; as embalagens ficam numa sub-tabela com as mesmas larguras.
    const larguraItem = [1.7, 0.8, 1.3];
    const larguraEmb = [1.4, 1.3, 1.1, 1.25, 1.1, 1.1, 1.3];
    const larguraData = 1.0;
    const esquerdaEmb = {0, 1, 2, 3};
    const fonte = pw.TextStyle(fontSize: 9);
    final fonteCab = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white);
    const borda = PdfColors.grey700;
    const pad = pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3);

    pw.Widget cel(String t, {bool esquerda = false, pw.TextStyle? estilo}) => pw.Container(
          padding: pad,
          alignment: esquerda ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
          child: pw.Text(t, style: estilo ?? fonte, textAlign: esquerda ? pw.TextAlign.left : pw.TextAlign.right),
        );

    pw.Widget subTabela(List<List<String>> linhas, {bool cabecalho = false}) => pw.Table(
          border: const pw.TableBorder(
            horizontalInside: pw.BorderSide(color: borda, width: 0.5),
            verticalInside: pw.BorderSide(color: borda, width: 0.5),
          ),
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          columnWidths: {for (var i = 0; i < larguraEmb.length; i++) i: pw.FlexColumnWidth(larguraEmb[i])},
          children: [
            for (final l in linhas)
              pw.TableRow(children: [
                for (var i = 0; i < l.length; i++)
                  cel(l[i], esquerda: cabecalho || esquerdaEmb.contains(i), estilo: cabecalho ? fonteCab : null),
              ]),
          ],
        );

    pw.Widget tabelaGrupo(List<Map<String, dynamic>> lista) => pw.Table(
          border: pw.TableBorder.all(color: borda, width: 0.5),
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          columnWidths: {
            0: pw.FlexColumnWidth(larguraItem[0]),
            1: pw.FlexColumnWidth(larguraItem[1]),
            2: pw.FlexColumnWidth(larguraItem[2]),
            3: pw.FlexColumnWidth(larguraEmb.reduce((a, b) => a + b)),
            4: const pw.FlexColumnWidth(larguraData),
          },
          children: [
            // Cabeçalho (repete no topo de cada página).
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: PdfColors.brown700),
              children: [
                cel('Item', esquerda: true, estilo: fonteCab),
                cel('Unidade de uso', esquerda: true, estilo: fonteCab),
                cel('Custo em uso', esquerda: true, estilo: fonteCab),
                subTabela(const [
                  ['Embalagem', 'Fornecedor', 'Marca', 'Código EAN', '1 embalagem', 'Preço da embalagem', 'Custo pela embalagem'],
                ], cabecalho: true),
                cel('Atualizado em', esquerda: true, estilo: fonteCab),
              ],
            ),
            for (final (n, r) in lista.indexed)
              () {
                final l = linha(r);
                return pw.TableRow(
                  decoration: n.isOdd ? const pw.BoxDecoration(color: PdfColors.grey100) : null,
                  children: [
                    cel(l.item[0], esquerda: true),
                    cel(l.item[1], esquerda: true),
                    cel(l.item[2]),
                    subTabela(l.embs),
                    cel(l.item[3]),
                  ],
                );
              }(),
          ],
        );

    // Agrupa por tipo do item (ordem alfabética; "Sem tipo" por último).
    // Com um tipo filtrado, sai um único grupo.
    final porTipo = <String, List<Map<String, dynamic>>>{};
    for (final r in itens) {
      porTipo.putIfAbsent(rel(r['tipoitem'], 'nome') ?? '', () => []).add(r);
    }
    final tipos = porTipo.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });

    final infoLinhas = [
      'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
      'Tipo: $filtroTipo   |   Origem: $filtroOrigem   |   Nome contém: ${filtroNome.isEmpty ? '(sem filtro)' : '"$filtroNome"'}   |   Itens: ${itens.length}',
    ];

    // O tipo é o título de cada grupo. Dados de compra: das Embalagens de compra
    // (sub-linhas por embalagem ativa, com as colunas do item mescladas).
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Itens',
      infoLinhas: infoLinhas,
      conteudo: [
        if (itens.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 24),
            child: pw.Text('Nenhum item encontrado para o filtro selecionado.'),
          )
        else ...[
          // Fórmulas no alto (os valores de cada item estão nas colunas).
          RelatorioPdfBase.quadroFormulas(const [
            (
              '1 embalagem',
              'qtde de itens na embalagem x conteúdo de cada um x fator de conversão para a unidade de uso',
              null,
            ),
            ('Custo pela embalagem', 'preço da embalagem / quantidade de 1 embalagem na unidade de uso', null),
            (
              'Custo em uso',
              'custo escolhido para as receitas: do cadastro (custo pela embalagem ativa com preço atualizado por último), '
                  'da última compra, médio das compras (soma do valor pago / soma da quantidade na unidade de uso) ou o anterior',
              null,
            ),
            ('Custo em uso (item produzido)', 'custo da receita / rendimento da receita', null),
          ]),
          for (final tipo in tipos) ...[
            RelatorioPdfBase.tituloGrupo(tipo.isEmpty ? 'Sem tipo' : tipo, info: '${porTipo[tipo]!.length} item(ns)'),
            tabelaGrupo(porTipo[tipo]!),
          ],
        ],
      ],
    );
  }
}
