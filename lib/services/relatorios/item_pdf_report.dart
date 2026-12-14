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

    // Uma linha por embalagem ativa; item sem embalagem (ou produzido) sai numa linha só,
    // com o fornecedor e a marca do cadastro do item.
    List<List<String>> linhas(Map<String, dynamic> r) {
      final id = (r['itemid'] as num?)?.toInt();
      final embs = id == null ? const <Map<String, dynamic>>[] : (embalagensPorItem[id] ?? const []);
      final base = [
        (r['nome'] ?? '').toString().trim(),
        rel(r['unidade'], 'unidade') ?? '-',
        custo(r),
      ];
      if (embs.isEmpty) {
        return [
          // Item produzido (ou sem embalagem): fornecedor e marca do próprio cadastro.
          [
            ...base,
            '-',
            rel(r['fornecedor'], 'nomefantasia') ?? '-',
            rel(r['marca'], 'nome') ?? '-',
            '-',
            '-',
            '-',
            '-',
            data(r['dataatualizacao']),
          ],
        ];
      }
      // Da 2ª embalagem em diante: item, unidade, custo em uso e data em branco.
      final vazio = ['', '', ''];
      return [
        for (final (i, e) in embs.indexed)
          [
            ...(i == 0 ? base : vazio),
            txt(EmbalagemCompraService.tamanho(e)),
            txt(EmbalagemCompraService.fornecedorNome(e)),
            txt(EmbalagemCompraService.marcaNome(e)),
            txt(e['codigobarras']?.toString() ?? ''),
            umaEmb(e),
            preco(e),
            custoEmb(e, r),
            i == 0 ? data(r['dataatualizacao']) : '',
          ],
      ];
    }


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

    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Itens',
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Tipo: $filtroTipo   |   Origem: $filtroOrigem   |   Nome contém: ${filtroNome.isEmpty ? '(sem filtro)' : '"$filtroNome"'}   |   Itens: ${itens.length}',
      ],
      // A coluna Tipo sai da tabela: o tipo é o título de cada grupo.
      // Dados de compra: das Embalagens de compra (uma linha por embalagem ativa).
      headers: const [
        'Item',
        'Unidade de uso',
        'Custo em uso',
        'Embalagem',
        'Fornecedor',
        'Marca',
        'Código EAN',
        '1 embalagem',
        'Preço da embalagem',
        'Custo pela embalagem',
        'Atualizado em',
      ],
      grupos: [
        for (final tipo in tipos)
          RelatorioPdfGrupo(
            titulo: tipo.isEmpty ? 'Sem tipo' : tipo,
            info: '${porTipo[tipo]!.length} item(ns)',
            data: [
              for (final r in porTipo[tipo]!) ...linhas(r),
            ],
          ),
      ],
      // Texto à esquerda; números à direita.
      colunasEsquerda: const {0, 1, 3, 4, 5, 6},
      larguras: {
        0: const pw.FlexColumnWidth(1.7),
        1: const pw.FlexColumnWidth(0.8),
        2: const pw.FlexColumnWidth(1.3),
        3: const pw.FlexColumnWidth(1.4),
        4: const pw.FlexColumnWidth(1.3),
        5: const pw.FlexColumnWidth(1.1),
        6: const pw.FlexColumnWidth(1.25),
        7: const pw.FlexColumnWidth(1.1),
        8: const pw.FlexColumnWidth(1.1),
        9: const pw.FlexColumnWidth(1.3),
        10: const pw.FlexColumnWidth(1.0),
      },
      mensagemVazio: 'Nenhum item encontrado para o filtro selecionado.',
    );
  }
}
