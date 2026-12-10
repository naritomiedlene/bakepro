import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Relatório "Lista de kits": nome e descrição dos kits, agrupados por
/// classificação (com o filtro de classificação da lista de Kits aplicado).
/// Kit não tem código; usa as linhas já carregadas na lista
/// (`*, classificacao:classificacaokitid(nome)`).
class KitListaPdfReport {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String filtroClassificacao,
    required List<Map<String, dynamic>> kits,
  }) {
    String texto(Object? v) {
      final s = v?.toString().trim() ?? '';
      return s == 'null' ? '' : s;
    }

    // Agrupa por classificação (ordem alfabética; "Sem classificação" por último).
    final porClassificacao = <String, List<Map<String, dynamic>>>{};
    for (final k in kits) {
      final c = k['classificacao'] is Map ? texto((k['classificacao'] as Map)['nome']) : '';
      porClassificacao.putIfAbsent(c, () => []).add(k);
    }
    final classificacoes = porClassificacao.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    for (final lista in porClassificacao.values) {
      lista.sort((a, b) => texto(a['nome']).toLowerCase().compareTo(texto(b['nome']).toLowerCase()));
    }

    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Lista de kits',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Classificação: $filtroClassificacao   |   Kits: ${kits.length}',
      ],
      headers: const ['Nome', 'Descrição'],
      grupos: [
        for (final c in classificacoes)
          RelatorioPdfGrupo(
            titulo: c.isEmpty ? 'Sem classificação' : c,
            info: '${porClassificacao[c]!.length} kit(s)',
            data: [
              for (final k in porClassificacao[c]!)
                [
                  texto(k['nome']),
                  texto(k['descricao']).isEmpty ? '-' : texto(k['descricao']),
                ],
            ],
          ),
      ],
      colunasEsquerda: const {0, 1},
      larguras: {
        0: const pw.FlexColumnWidth(2.2),
        1: const pw.FlexColumnWidth(4),
      },
      mensagemVazio: 'Nenhum kit encontrado para o filtro selecionado.',
    );
  }
}
