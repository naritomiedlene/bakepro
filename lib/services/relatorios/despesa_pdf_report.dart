import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// PDF das Despesas Fixas ou Variáveis (linhas da lista, com os filtros
/// aplicados): tabela, total das ativas e o quadro com as fórmulas.
class DespesaPdfReport {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required bool variavel,
    required List<Map<String, dynamic>> rows,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String money4(num? v) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: 4);
    String qtde(num? v) => v == null ? '-' : (v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : formatPtBrMoney(v));
    String data(Object? raw) {
      final dt = raw == null ? null : DateTime.tryParse(raw.toString());
      if (dt == null) return '-';
      final l = dt.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(l.day)}/${two(l.month)}/${l.year}';
    }

    Map? item(Map<String, dynamic> r) => r['item'] is Map ? r['item'] as Map : null;
    String nome(Map<String, dynamic> r) {
      final Object? v;
      if (variavel) {
        v = item(r)?['nome'];
      } else {
        v = r['nome'];
      }
      return (v ?? '').toString().trim();
    }
    String unidade(Map<String, dynamic> r) {
      final u = item(r)?['unidade'];
      return (u is Map ? (u['unidade'] ?? '') : '').toString().trim();
    }

    bool ativa(Map<String, dynamic> r) => (r['status'] ?? '').toString().trim().toUpperCase() == 'A';
    num? valor(Map<String, dynamic> r) => parsePtBrNumber(r['valormensal']);
    num? consumo(Map<String, dynamic> r) => parsePtBrNumber(r['consumomensal']);
    num? custo(Map<String, dynamic> r) => parsePtBrNumber(item(r)?['custounitario']);

    // Ativas primeiro, depois por nome.
    final lista = [...rows]
      ..sort((a, b) {
        final s = (ativa(a) ? 0 : 1).compareTo(ativa(b) ? 0 : 1);
        return s != 0 ? s : nome(a).toLowerCase().compareTo(nome(b).toLowerCase());
      });
    final ativas = lista.where(ativa).toList();
    final total = ativas.fold<num>(0, (s, r) => s + (valor(r) ?? 0));
    final inativas = lista.length - ativas.length;

    final tipo = variavel ? 'variáveis' : 'fixas';
    final parcelas = ativas.map((r) => money(valor(r))).toList();
    final ex = variavel ? ativas.where((r) => consumo(r) != null && custo(r) != null).firstOrNull : null;
    final formulas = <(String, String, String?)>[
      if (variavel)
        (
          'Valor mensal',
          'consumo mensal x custo unitário do item'
              '${ex == null ? '' : ' (ex.: ${nome(ex)}: ${qtde(consumo(ex))} ${unidade(ex)} x ${money4(custo(ex))})'}',
          ex == null ? null : money(consumo(ex)! * custo(ex)!),
        ),
      (
        'Total das despesas $tipo',
        'soma do valor mensal das despesas ATIVAS (inativas não entram)'
            '${parcelas.isEmpty ? '' : ' = ${parcelas.length > 12 ? '${parcelas.take(12).join(' + ')} + ...' : parcelas.join(' + ')}'}',
        money(total),
      ),
      (
        variavel ? 'Despesa variável / un. do produto' : 'Despesa fixa / un. do produto',
        'total das despesas $tipo x % rateio da categoria / produção mensal prevista da categoria',
        null,
      ),
    ];

    final headers = variavel
        ? const ['Item', 'Consumo mensal', 'Custo unitário', 'Valor mensal', 'Status', 'Atualizado em']
        : const ['Despesa', 'Valor mensal', 'Status', 'Atualizado em'];
    final linhas = [
      for (final r in lista)
        variavel
            ? [
                nome(r).isEmpty ? '-' : nome(r),
                consumo(r) == null ? '-' : '${qtde(consumo(r))} ${unidade(r)}'.trim(),
                custo(r) == null ? '-' : '${money4(custo(r))}${unidade(r).isEmpty ? '' : '/${unidade(r)}'}',
                money(valor(r)),
                ativa(r) ? 'Ativo' : 'Inativo',
                data(r['dataatualizacao']),
              ]
            : [nome(r).isEmpty ? '-' : nome(r), money(valor(r)), ativa(r) ? 'Ativo' : 'Inativo', data(r['dataatualizacao'])],
      [
        'Total das ativas',
        if (variavel) ...['', ''],
        money(total),
        '',
        '',
      ],
    ];

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: variavel ? 'Despesas variáveis' : 'Despesas fixas',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Despesas: ${lista.length} (${ativas.length} ativas${inativas > 0 ? ', $inativas inativas' : ''})   |   '
            'Total das ativas: ${money(total)}',
      ],
      conteudo: [
        RelatorioPdfBase.quadroFormulas(formulas),
        pw.SizedBox(height: 8),
        if (lista.isEmpty)
          pw.Text('Nenhuma despesa encontrada.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
        else
          RelatorioPdfBase.tabela(
            headers: headers,
            data: linhas,
            larguras: variavel ? {0: const pw.FlexColumnWidth(2.4), 2: const pw.FlexColumnWidth(1.4)} : {0: const pw.FlexColumnWidth(3.2)},
            linhasDestaque: {lista.length},
          ),
        pw.SizedBox(height: 6),
        pw.Text(
          'Despesas inativas aparecem na lista, mas não entram no total nem no preço dos produtos.',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );
  }
}
