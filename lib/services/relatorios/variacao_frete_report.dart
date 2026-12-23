import 'dart:math' as math;

import 'package:bakepro/services/entrega_app_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Entrega chamada por app (Lalamove, Uber Direct): quanto foi cotado ao
/// montar o pedido e quanto o app cobrou.
class EntregaVariacao {
  EntregaVariacao({
    required this.pedidoId,
    required this.cliente,
    required this.data,
    required this.app,
    required this.servico,
    required this.cotado,
    required this.cobrado,
    required this.margemPct,
  });

  final int pedidoId;
  final String cliente;

  /// Data do pedido ou da entrega, conforme o filtro.
  final DateTime? data;
  final AppEntrega app;
  final String? servico;

  /// `pedido.fretecotado`: sem margem e sem imposto. Sempre maior que zero.
  final num cotado;

  /// `pedido.entregavalor`.
  final num cobrado;

  /// Margem de segurança usada no pedido (%).
  final num margemPct;

  num get diferenca => cobrado - cotado;
  double get variacaoPct => diferenca * 100 / cotado;

  /// O cotado + margem pagou o valor cobrado (tolerância de meio centavo).
  bool get margemCobriu => cobrado <= cotado * (1 + margemPct / 100) + 0.005;

  String get appLabel => (servico ?? '').isEmpty ? app.nome : '${app.nome} (${app.servicoLabel(servico)})';
}

class VariacaoFreteDados {
  VariacaoFreteDados(this.entregas, {this.semCotacao = 0});

  final List<EntregaVariacao> entregas;

  /// Entregas chamadas por app sem o frete cotado gravado (fora da conta).
  final int semCotacao;

  num get cotado => entregas.fold<num>(0, (s, e) => s + e.cotado);
  num get cobrado => entregas.fold<num>(0, (s, e) => s + e.cobrado);

  /// Média simples da variação de cada entrega. Null sem entregas.
  double? get variacaoMedia =>
      entregas.isEmpty ? null : entregas.fold<double>(0, (s, e) => s + e.variacaoPct) / entregas.length;

  double? get maior => entregas.isEmpty ? null : entregas.map((e) => e.variacaoPct).reduce(math.max);
  double? get menor => entregas.isEmpty ? null : entregas.map((e) => e.variacaoPct).reduce(math.min);
  int get cobertas => entregas.where((e) => e.margemCobriu).length;

  static Future<VariacaoFreteDados> carregar(VendasFiltro f, int? empresaId) async {
    final rows = await VendasReport.pedidosDoPeriodo(
      f,
      empresaId,
      'pedidoid,datapedido,dataentrega,nomeclienteapp,formaentrega,fretecotado,fretemargem,'
      'entregaservico,entregavalor,entregastatus, cliente:clienteid(nome), entregarapida:entregarapidaid(nome)',
    );
    return deLinhas(rows, f.base);
  }

  /// Só entram entregas em andamento ou feitas; canceladas e recusadas não.
  static VariacaoFreteDados deLinhas(List<Map<String, dynamic>> rows, VendasBaseData base) {
    final lista = <EntregaVariacao>[];
    var semCotacao = 0;
    for (final r in rows) {
      if (r['formaentrega'] != PedidoCodigos.entregaApp) continue;
      final app = AppEntrega.doNome((r['entregarapida'] as Map?)?['nome']?.toString());
      final situacao = r['entregastatus']?.toString();
      final cobrado = parsePtBrNumber(r['entregavalor']) ?? 0;
      if (app == null || cobrado <= 0 || !(app.ativa(situacao) || app.coletado(situacao))) continue;
      final cotado = parsePtBrNumber(r['fretecotado']) ?? 0;
      if (cotado <= 0) {
        semCotacao++;
        continue;
      }
      lista.add(EntregaVariacao(
        pedidoId: (r['pedidoid'] as num).toInt(),
        cliente: nomeClienteDoPedido(r),
        data: lerDataHora(r[base.coluna]),
        app: app,
        servico: r['entregaservico']?.toString(),
        cotado: cotado,
        cobrado: cobrado,
        margemPct: parsePtBrNumber(r['fretemargem']) ?? 0,
      ));
    }
    return VariacaoFreteDados(lista, semCotacao: semCotacao);
  }
}

class VariacaoFreteReport {
  VariacaoFreteReport._();

  static const titulo = 'Variação do frete';
  static const vazio = 'Nenhuma entrega por app com frete cotado gravado no período.';
  static const nota = 'Variação = (cobrado pelo app - cotado) ÷ cotado. O cotado é o valor informado pela Lalamove ou pela Uber '
      'ao montar o pedido, sem margem e sem imposto. A variação média é a média das variações de cada entrega. '
      'Entregas canceladas ou recusadas não entram. Trocar o veículo (moto/carro) ao chamar também muda o valor cobrado.';

  static String notaSemCotacao(int n) => n == 1
      ? '1 entrega ficou de fora: o frete cotado não foi gravado no pedido.'
      : '$n entregas ficaram de fora: o frete cotado não foi gravado no pedido.';

  /// "+12,5%", "-3,0%", "0,0%".
  static String pct(num? v) {
    if (v == null) return '-';
    final texto = formatPtBrMoney(v.abs(), decimalDigits: 1);
    return '${texto == '0,0' ? '' : v > 0 ? '+' : '-'}$texto%';
  }

  /// "+ R$ 4,90", "- R$ 1,20", "R$ 0,00".
  static String diferenca(num v) =>
      '${v.abs() < 0.005 ? '' : v > 0 ? '+ ' : '- '}${formatPtBrCurrency(v.abs())}';

  static Future<Uint8List> pdf({
    required PdfPageFormat format,
    required String empresa,
    required VendasFiltro filtro,
    required VariacaoFreteDados dados,
  }) =>
      RelatorioPdfBase.gerarTabela(
        format: format,
        titulo: titulo,
        infoLinhas: [
          'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
          'Período: ${filtro.periodoLabel}   |   Pela ${filtro.base.rotulo.toLowerCase()}',
        ],
        antes: [
          pw.Text(
            'Variação média: ${pct(dados.variacaoMedia)}   |   Entregas: ${dados.entregas.length}'
            '   |   Maior: ${pct(dados.maior)}   |   Menor: ${pct(dados.menor)}',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            'Cotado: ${formatPtBrCurrency(dados.cotado)}   |   Cobrado: ${formatPtBrCurrency(dados.cobrado)}'
            '   |   Diferença: ${diferenca(dados.cobrado - dados.cotado)}'
            '   |   A margem cobriu ${dados.cobertas} de ${dados.entregas.length}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 8),
        ],
        headers: const ['Nº', 'Data', 'Cliente', 'App', 'Cotado', 'Cobrado', 'Diferença', 'Variação', 'Margem', 'Margem cobriu'],
        data: [
          for (final e in dados.entregas)
            [
              '${e.pedidoId}',
              e.data == null ? '-' : formatarDataBr(e.data!),
              e.cliente.isEmpty ? '-' : e.cliente,
              e.appLabel,
              formatPtBrCurrency(e.cotado),
              formatPtBrCurrency(e.cobrado),
              diferenca(e.diferenca),
              pct(e.variacaoPct),
              VendasReport.taxa(e.margemPct),
              e.margemCobriu ? 'Sim' : 'Não',
            ],
        ],
        colunasEsquerda: const {0, 1, 2, 3},
        larguras: const {0: pw.FlexColumnWidth(0.5), 2: pw.FlexColumnWidth(2), 3: pw.FlexColumnWidth(1.5)},
        mensagemVazio: vazio,
        notaFinal: '${dados.semCotacao > 0 ? '${notaSemCotacao(dados.semCotacao)} ' : ''}$nota',
      );
}
