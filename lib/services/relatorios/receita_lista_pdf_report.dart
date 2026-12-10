import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Relatório "Lista de receitas": nome e descrição das receitas visíveis na
/// lista (filtros aplicados), em ordem alfabética. Receita não tem código nem
/// categoria, então não há agrupamento.
class ReceitaListaPdfReport {
  static Future<List<Map<String, dynamic>>> carregar(List<int> receitaIds) async {
    if (receitaIds.isEmpty) return const [];
    final rows = await SupabaseConfig.client.from('receita').select('receitaid,nome,descricao').inFilter('receitaid', receitaIds);
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String filtroNome,
    required String filtroVirouItem,
    required List<Map<String, dynamic>> receitas,
  }) {
    String texto(Object? v) {
      final s = v?.toString().trim() ?? '';
      return s == 'null' ? '' : s;
    }

    final ordenadas = List<Map<String, dynamic>>.from(receitas)
      ..sort((a, b) => texto(a['nome']).toLowerCase().compareTo(texto(b['nome']).toLowerCase()));

    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Lista de receitas',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Nome contém: ${filtroNome.isEmpty ? '(sem filtro)' : '"$filtroNome"'}'
            '${filtroVirouItem.isEmpty ? '' : '   |   Virou item: $filtroVirouItem'}'
            '   |   Receitas: ${ordenadas.length}',
      ],
      headers: const ['Nome', 'Descrição'],
      data: [
        for (final r in ordenadas)
          [
            texto(r['nome']),
            texto(r['descricao']).isEmpty ? '-' : texto(r['descricao']),
          ],
      ],
      colunasEsquerda: const {0, 1},
      larguras: {
        0: const pw.FlexColumnWidth(2.2),
        1: const pw.FlexColumnWidth(4),
      },
      mensagemVazio: 'Nenhuma receita encontrada para o filtro selecionado.',
    );
  }
}
