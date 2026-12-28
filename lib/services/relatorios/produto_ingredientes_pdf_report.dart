import 'package:bakepro/services/relatorios/produto_pdf_report.dart';
import 'package:bakepro/services/relatorios/receita_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Relatório "Ingredientes por produto": rendimento do produto e a quantidade
/// de cada ingrediente, por receita. Não mostra nenhum custo ou preço (pode ir
/// para a cozinha). Materiais também ficam de fora. Ingrediente que é uma
/// receita que virou item aparece também aberto nos ingredientes dela.
class ProdutoIngredientesPdfReport {
  /// Produto com até este total de linhas fica inteiro na mesma página.
  static const int _linhasProdutoInteiro = 24;

  /// Quanto da receita é usado (1 = a receita inteira); null se falta o
  /// rendimento da receita ou a quantidade usada.
  static double? _fator(num? usada, num? rende) {
    if (usada == null || usada <= 0 || rende == null || rende <= 0) return null;
    return usada / rende;
  }

  /// A partir de 1, até duas casas (100,66 g); abaixo disso mantém as casas
  /// (corante: 0,0789 g).
  static num? _arredondar(num? v) => v != null && v >= 1 ? (v * 100).round() / 100 : v;

  static num? _proporcional(num? quantidade, double? fator) =>
      quantidade == null || fator == null || (fator - 1).abs() < 0.00001 ? quantidade : _arredondar(quantidade * fator);

  /// [detalhes]: receitas com os ingredientes (chave: receitaid), como em
  /// [ProdutoPdfReport.carregar].
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    String filtroNome = '',
    String filtroCategoria = '',
    required List<ProdutoPdfDados> produtos,
    required Map<int, ReceitaPdfDados> detalhes,
  }) {
    String qtde(num? v) => ReceitaPdfReport.qtdeTexto(v);
    String inteiro(num v) => v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : qtde(v);
    String comUnidade(num? v, String? unidade) => [v == null ? '-' : inteiro(v), if (unidade != null) unidade].join(' ');

    pw.Widget aviso(String texto) => pw.Text(texto, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700));

    // Texto ao lado do nome da receita: quanto dela é usado.
    String uso(num? usada, num? rende, String? unidade, double? fator) => fator == null
        ? 'Sem rendimento ou quantidade usada: quantidades da receita inteira.'
        : (fator - 1).abs() < 0.00001
            ? 'Receita inteira: ${comUnidade(rende, unidade)}'
            : 'Usa ${comUnidade(_arredondar(usada), unidade)} da receita, que rende ${comUnidade(rende, unidade)}';

    _Bloco bloco(String nome, String uso, List<ReceitaPdfItem> itens, double? fator, {bool inativa = false, int nivel = 0}) {
      pw.Widget recuo(pw.Widget filho) =>
          nivel == 0 ? filho : pw.Padding(padding: pw.EdgeInsets.only(left: 14.0 * nivel), child: filho);
      return _Bloco(
        linhas: itens.length,
        titulo: recuo(pw.Padding(
          padding: const pw.EdgeInsets.only(top: 5, bottom: 3),
          child: pw.RichText(
            text: pw.TextSpan(
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800),
              children: [
                pw.TextSpan(
                  text: nivel == 0 ? nome : 'Ingredientes de $nome',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.brown800),
                ),
                if (inativa) const pw.TextSpan(text: ' - INATIVA'),
                pw.TextSpan(text: '   $uso'),
              ],
            ),
          ),
        )),
        corpo: recuo(itens.isEmpty
            ? aviso('Nenhum ingrediente cadastrado nesta receita.')
            : RelatorioPdfBase.tabela(
                headers: const ['Ingrediente', 'Quantidade', 'Unid'],
                data: [
                  for (final i in itens) [i.nome, qtde(_proporcional(i.quantidade, fator)), i.unidade ?? '-'],
                ],
                colunasEsquerda: const {0, 2},
                larguras: {0: const pw.FlexColumnWidth(5), 1: const pw.FlexColumnWidth(1.3)},
                cabecalhoClaro: true,
              )),
      );
    }

    // Itens de [d] que são receitas que viraram item: um bloco com os
    // ingredientes de cada uma, e assim por diante. [caminho] evita repetição
    // sem fim (o banco já impede receita dentro dela mesma).
    List<_Bloco> receitasDentro(ReceitaPdfDados? d, double? fator, int nivel, Set<int> caminho) {
      final usos = <int, num>{};
      final nomes = <int, String>{};
      for (final i in d?.ingredientes ?? const <ReceitaPdfItem>[]) {
        final id = i.receitaOrigemId;
        if (id == null || caminho.contains(id)) continue;
        usos[id] = (usos[id] ?? 0) + (i.quantidade ?? 0) * (fator ?? 1);
        nomes[id] = i.nome;
      }
      final out = <_Bloco>[];
      for (final MapEntry(key: id, value: usada) in usos.entries) {
        final origem = detalhes[id];
        if (origem == null || origem.ingredientes.isEmpty) continue;
        final f = _fator(usada, origem.qtdReceita);
        out.add(bloco(nomes[id]!, uso(usada, origem.qtdReceita, origem.unidade, f), origem.ingredientes, f,
            inativa: origem.inativa, nivel: nivel));
        out.addAll(receitasDentro(origem, f, nivel + 1, {...caminho, id}));
      }
      return out;
    }

    pw.Widget junto(List<pw.Widget> filhos) =>
        pw.Inseparable(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: filhos));

    List<pw.Widget> produto(ProdutoPdfDados p) {
      if (p.itemRevenda != null) {
        return [
          junto([
            RelatorioPdfBase.tituloGrupo([p.nome.isEmpty ? '(sem nome)' : p.nome, if (p.inativo) '- INATIVO'].join(' '), info: 'Revenda'),
            aviso('Comprado pronto, sem ingredientes: ${p.itemRevenda}.'),
          ]),
        ];
      }
      final rende = p.qtdProduzida;
      final titulo = RelatorioPdfBase.tituloGrupo(
        [p.nome.isEmpty ? '(sem nome)' : p.nome, if (p.inativo) '- INATIVO'].join(' '),
        info: 'Rendimento: ${rende == null || rende <= 0 ? 'não informado' : '${inteiro(rende)} ${rende == 1 ? 'unidade' : 'unidades'}'}',
      );
      if (p.receitas.isEmpty) return [junto([titulo, aviso('Nenhuma receita cadastrada para este produto.')])];

      final blocos = <_Bloco>[];
      for (final r in p.receitas) {
        final d = detalhes[r.receitaId];
        // Receita só de materiais (ex.: saco de confeiteiro) não entra.
        if (d != null && d.ingredientes.isEmpty && d.materiais.isNotEmpty) continue;
        final f = _fator(r.qtdUsada, r.qtdReceita);
        blocos.add(bloco(r.nome, uso(r.qtdUsada, r.qtdReceita, r.unidade, f), d?.ingredientes ?? const [], f, inativa: r.inativa));
        blocos.addAll(receitasDentro(d, f, 1, {if (r.receitaId != null) r.receitaId!}));
      }
      if (blocos.isEmpty) return [junto([titulo, aviso('Nenhum ingrediente cadastrado para este produto.')])];

      // Cada bloco ocupa os ingredientes + nome e cabeçalho da tabela.
      final total = blocos.fold<int>(0, (s, b) => s + b.linhas + 2);
      if (total <= _linhasProdutoInteiro) {
        return [junto([titulo, for (final b in blocos) ...[b.titulo, b.corpo]])];
      }
      // Produto grande: quebra entre as tabelas, com o título junto da primeira.
      return [
        for (final (i, b) in blocos.indexed)
          if (b.linhas <= ReceitaPdfReport.limiteLinhasJuntas)
            junto([if (i == 0) titulo, b.titulo, b.corpo])
          else ...[if (i == 0) titulo, b.titulo, b.corpo],
      ];
    }

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Ingredientes por produto',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        if (produtos.length != 1)
          'Categoria: ${filtroCategoria.isEmpty ? 'Todas' : filtroCategoria}   |   '
              'Nome contém: ${filtroNome.isEmpty ? '(sem filtro)' : '"$filtroNome"'}   |   Produtos: ${produtos.length}',
        'Quantidades para o rendimento indicado em cada produto.',
      ],
      conteudo: [
        if (produtos.isEmpty)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhum produto encontrado.'))
        else
          for (final p in produtos) ...produto(p),
      ],
    );
  }
}

/// Título e tabela de uma receita; [linhas] = ingredientes na tabela.
class _Bloco {
  const _Bloco({required this.titulo, required this.corpo, required this.linhas});
  final pw.Widget titulo;
  final pw.Widget corpo;
  final int linhas;
}
