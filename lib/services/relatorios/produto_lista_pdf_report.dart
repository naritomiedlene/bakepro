import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Relatório "Lista de produtos": código, nome e descrição dos produtos,
/// agrupados por categoria (com os filtros da lista de Produtos aplicados).
class ProdutoListaPdfReport {
  static Future<List<Map<String, dynamic>>> carregar(List<int> produtoIds) async {
    if (produtoIds.isEmpty) return const [];
    final rows = await SupabaseConfig.client
        .from('produto')
        .select('produtoid,codigo,nome,descricao, categoria:categoriaid(nome)')
        .inFilter('produtoid', produtoIds);
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String filtroNome,
    required String filtroCategoria,
    required List<Map<String, dynamic>> produtos,
  }) {
    String texto(Object? v) {
      final s = v?.toString().trim() ?? '';
      return s == 'null' ? '' : s;
    }

    // Agrupa por categoria (ordem alfabética; "Sem categoria" por último).
    final porCategoria = <String, List<Map<String, dynamic>>>{};
    for (final p in produtos) {
      final cat = p['categoria'] is Map ? texto((p['categoria'] as Map)['nome']) : '';
      porCategoria.putIfAbsent(cat, () => []).add(p);
    }
    final categorias = porCategoria.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    for (final lista in porCategoria.values) {
      lista.sort((a, b) => texto(a['nome']).toLowerCase().compareTo(texto(b['nome']).toLowerCase()));
    }

    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Lista de produtos',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Categoria: ${filtroCategoria.isEmpty ? 'Todas' : filtroCategoria}   |   '
            'Nome contém: ${filtroNome.isEmpty ? '(sem filtro)' : '"$filtroNome"'}   |   Produtos: ${produtos.length}',
      ],
      headers: const ['Código', 'Nome', 'Descrição'],
      grupos: [
        for (final cat in categorias)
          RelatorioPdfGrupo(
            titulo: cat.isEmpty ? 'Sem categoria' : cat,
            info: '${porCategoria[cat]!.length} produto(s)',
            data: [
              for (final p in porCategoria[cat]!)
                [
                  texto(p['codigo']).isEmpty ? '-' : texto(p['codigo']),
                  texto(p['nome']),
                  texto(p['descricao']).isEmpty ? '-' : texto(p['descricao']),
                ],
            ],
          ),
      ],
      colunasEsquerda: const {0, 1, 2},
      larguras: {
        0: const pw.FlexColumnWidth(0.8),
        1: const pw.FlexColumnWidth(2.2),
        2: const pw.FlexColumnWidth(4),
      },
      mensagemVazio: 'Nenhum produto encontrado para o filtro selecionado.',
    );
  }
}
