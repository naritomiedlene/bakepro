import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Um grupo de linhas no relatório (ex.: uma categoria), com título e informação opcional.
class RelatorioPdfGrupo {
  const RelatorioPdfGrupo({required this.titulo, this.info, required this.data});
  final String titulo;
  final String? info;
  final List<List<String>> data;
}

/// Base comum dos relatórios PDF do BakePro: fonte, logo, cabeçalho, rodapé
/// e uma tabela simples. Cada relatório só informa títulos, filtros e dados.
class RelatorioPdfBase {
  /// Verde do título de grupo (categoria, receita, item), sempre com letra branca.
  static const corGrupo = PdfColors.green700;

  static Future<pw.ThemeData> _tema() async {
    try {
      // Fonte com acentuação completa; se não carregar (sem internet), usa a padrão.
      return pw.ThemeData.withFont(
        base: await PdfGoogleFonts.robotoRegular(),
        bold: await PdfGoogleFonts.robotoBold(),
      );
    } catch (e) {
      debugPrint('RelatorioPdfBase: falha ao carregar fonte, usando padrão: $e');
      return pw.ThemeData.base();
    }
  }

  /// Tema (fonte) dos PDFs do BakePro, para documentos com layout próprio.
  static Future<pw.ThemeData> tema() => _tema();

  static Future<String?> _logoSvg() async {
    try {
      // Mesmo SVG do topo do app.
      return await rootBundle.loadString('assets/images/BakePro_vetorial.svg');
    } catch (e) {
      debugPrint('RelatorioPdfBase: falha ao carregar logo: $e');
      return null;
    }
  }

  static String dataHoraAgora() {
    final agora = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(agora.day)}/${two(agora.month)}/${agora.year} ${two(agora.hour)}:${two(agora.minute)}';
  }

  /// Tabela padrão dos relatórios (cabeçalho marrom, linhas zebradas).
  /// [colunasEsquerda]: índices das colunas de texto (as demais ficam à direita).
  /// [linhasDestaque]: índices de linhas em negrito (ex.: linha de total).
  /// [linhaGrupo]: linha com o fundo do título de grupo, no lugar do cabeçalho (os [headers]
  /// só dão as colunas). Repete quando a tabela passa de página.
  /// [celula]: monta uma célula própria (coluna, linha dos dados, texto); null = texto padrão.
  static pw.Widget tabela({
    required List<String> headers,
    required List<List<String>> data,
    Set<int> colunasEsquerda = const {0},
    Map<int, pw.TableColumnWidth>? larguras,
    Set<int> linhasDestaque = const {},
    List<pw.Widget>? linhaGrupo,
    pw.Widget? Function(int coluna, int linha, String texto)? celula,
    bool cabecalhoClaro = false,
  }) {
    final t = pw.TableHelper.fromTextArray(
      headers: linhaGrupo ?? headers,
      data: data,
      headerAlignment: linhaGrupo == null ? pw.Alignment.center : pw.Alignment.centerRight,
      // Cabeçalho claro: tabela dentro de um bloco que já tem título escuro.
      headerStyle: pw.TextStyle(
        fontSize: cabecalhoClaro ? 8.5 : 9,
        fontWeight: pw.FontWeight.bold,
        color: cabecalhoClaro ? PdfColors.brown900 : PdfColors.white,
      ),
      headerDecoration: pw.BoxDecoration(
        color: linhaGrupo != null
            ? corGrupo
            : cabecalhoClaro
                ? PdfColors.brown100
                : PdfColors.brown700,
      ),
      cellStyle: const pw.TextStyle(fontSize: 9),
      oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
      cellAlignment: pw.Alignment.centerRight,
      cellAlignments: {for (final i in colunasEsquerda) i: pw.Alignment.centerLeft},
      // Toda coluna sem largura definida fica proporcional (Flex 1); misturar com
      // colunas "do tamanho do conteúdo" fazia colunas de texto sumirem.
      columnWidths: {
        for (var i = 0; i < headers.length; i++) i: larguras?[i] ?? const pw.FlexColumnWidth(1),
      },
      cellBuilder: celula == null ? null : (index, data, rowNum) => celula(index, rowNum - 1, data.toString()),
      textStyleBuilder: linhasDestaque.isEmpty
          ? null
          : (index, data, rowNum) => linhasDestaque.contains(rowNum - 1)
              ? pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)
              : const pw.TextStyle(fontSize: 9),
    );
    return t;
  }

  /// Quadro das fórmulas: cada linha "nome = conta = resultado" (sem
  /// resultado, só "nome = conta"). Usado nos PDFs de produtos e de receitas.
  static pw.Widget quadroFormulas(List<(String, String, String?)> linhas) => pw.Container(
        width: double.infinity,
        margin: const pw.EdgeInsets.only(bottom: 5),
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.grey400, width: 0.6),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final (i, (nome, conta, resultado)) in linhas.indexed)
              pw.Padding(
                padding: pw.EdgeInsets.only(top: i == 0 ? 0 : 2),
                child: pw.RichText(
                  text: pw.TextSpan(
                    style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
                    children: [
                      pw.TextSpan(text: '$nome = ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.brown800)),
                      pw.TextSpan(text: conta),
                      if (resultado != null) pw.TextSpan(text: ' = $resultado', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );

  /// Faixa de título de um grupo (ex.: categoria, receita), com informação opcional.
  static pw.Widget tituloGrupo(String titulo, {String? info}) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 10, bottom: 4),
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: const pw.BoxDecoration(color: corGrupo),
        child: pw.Row(
          children: [
            pw.Text(titulo, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
            if (info != null) ...[
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: pw.Text(info, style: const pw.TextStyle(fontSize: 9, color: PdfColors.white)),
              ),
            ],
          ],
        ),
      );

  /// Gera um relatório com cabeçalho (título, logo, [infoLinhas]) e rodapé
  /// padrão; o corpo é montado pelo próprio relatório em [conteudo].
  /// [cabecalhoTabela]: títulos das colunas no alto de toda página, quando o
  /// corpo é feito de várias tabelas com as mesmas colunas.
  static Future<Uint8List> gerarDocumento({
    required PdfPageFormat format,
    required String titulo,
    required List<String> infoLinhas,
    required List<pw.Widget> conteudo,
    bool paisagem = true,
    pw.Widget? cabecalhoTabela,
  }) async {
    final theme = await _tema();
    final logoSvg = await _logoSvg();

    final doc = pw.Document(theme: theme, title: titulo, author: 'BakePro');
    doc.addPage(
      pw.MultiPage(
        pageFormat: paisagem ? format.landscape : format.portrait,
        margin: const pw.EdgeInsets.all(28),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(titulo, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                logoSvg != null
                    ? pw.SvgImage(svg: logoSvg, height: 72)
                    : pw.Text('BakePro', style: pw.TextStyle(fontSize: 12, color: PdfColors.orange800, fontWeight: pw.FontWeight.bold)),
              ],
            ),
            pw.SizedBox(height: 4),
            for (final linha in infoLinhas)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 2),
                child: pw.Text(linha, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
              ),
            pw.Divider(color: PdfColors.grey400),
            if (cabecalhoTabela != null) cabecalhoTabela,
          ],
        ),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text('Página ${context.pageNumber} de ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
        ),
        build: (context) => conteudo,
      ),
    );
    return doc.save();
  }

  /// Gera um relatório em tabela.
  /// [infoLinhas]: linhas de informação abaixo do título (empresa, filtros...).
  /// [colunasEsquerda]: índices das colunas de texto (as demais ficam à direita).
  static Future<Uint8List> gerarTabela({
    required PdfPageFormat format,
    required String titulo,
    required List<String> infoLinhas,
    required List<String> headers,
    List<List<String>> data = const [],
    /// Quando informado, a tabela é dividida em grupos (título + tabela de cada grupo)
    /// e [data] é ignorado.
    List<RelatorioPdfGrupo>? grupos,
    Set<int> colunasEsquerda = const {0},
    Map<int, pw.TableColumnWidth>? larguras,
    String mensagemVazio = 'Nenhum registro encontrado para o filtro selecionado.',
    String? notaFinal,
    bool paisagem = true,
    /// Widgets antes das tabelas (ex.: quadro com as fórmulas).
    List<pw.Widget> antes = const [],
  }) {
    pw.Widget tab(List<List<String>> linhas) =>
        tabela(headers: headers, data: linhas, colunasEsquerda: colunasEsquerda, larguras: larguras);

    final semDados = grupos == null ? data.isEmpty : grupos.every((g) => g.data.isEmpty);

    return gerarDocumento(
      format: format,
      titulo: titulo,
      infoLinhas: infoLinhas,
      paisagem: paisagem,
      conteudo: [
        if (!semDados) ...antes,
        if (semDados)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text(mensagemVazio))
        else if (grupos == null)
          tab(data)
        else
          for (final g in grupos.where((g) => g.data.isNotEmpty)) ...[
            tituloGrupo(g.titulo, info: g.info),
            tab(g.data),
          ],
        if (notaFinal != null) ...[
          pw.SizedBox(height: 10),
          pw.Text(notaFinal, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
        ],
      ],
    );
  }
}
