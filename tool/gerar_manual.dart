// Gera o manual do usuário em PDF com os mesmos textos do botão "?".
//
//   dart run tool/gerar_manual.dart
//
// As imagens das telas vêm de docs/manual/imagens (ver tool/manual/gerar_imagens.dart).
//
// Mudou um texto em lib/ajuda? Rode de novo. Tela nova: inclua a chave dela em
// [_capitulos] (o programa avisa se faltar alguma).
import 'dart:io';

import 'package:bakepro/ajuda/ajuda_acesso.dart';
import 'package:bakepro/ajuda/ajuda_cadastros_basicos.dart';
import 'package:bakepro/ajuda/ajuda_cadastros_operacionais.dart';
import 'package:bakepro/ajuda/ajuda_operacional.dart';
import 'package:bakepro/ajuda/ajuda_precificacao.dart';
import 'package:bakepro/ajuda/ajuda_relatorios.dart';
import 'package:bakepro/ajuda/ajuda_tela.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const _saida = 'docs/manual/manual-do-usuario-bakepro.pdf';
const _pastaImagens = 'docs/manual/imagens';

/// Listas simples, iguais às outras: a imagem não ajudaria.
const _semImagem = {'marca', 'tipoendereco', 'classificacaokit'};

/// Segunda imagem de uma seção, com a legenda e a largura dela.
const _outraImagem = <String, (String, String, double)>{
  'menu': ('celular', 'No celular, as mesmas telas se ajustam ao tamanho.', 130),
  'ajuda': ('central', 'A Central de Ajuda, com a busca no alto.', 467),
  'kit': ('kit_tela', 'Dentro do kit: os produtos e as embalagens que o formam.', 467),
};

const _laranja = PdfColor.fromInt(0xFFB93A20);
const _verde = PdfColor.fromInt(0xFF3E6A64);
const _verdeClaro = PdfColor.fromInt(0xFFEAF2F0);
const _moldura = PdfColor.fromInt(0xFFC9CED1);
const _texto = PdfColor.fromInt(0xFF1A1C1E);
const _suave = PdfColor.fromInt(0xFF5A5F63);

class _Secao {
  const _Secao(this.chave, this.onde, {this.admin = false});

  final String chave;

  /// Caminho no menu.
  final String onde;

  /// Aparece só para perfis administrativos (`NivelFuncao.admin`).
  final bool admin;
}

/// Telas só da plataforma: não interessam a quem usa a confeitaria.
const _foraDoManual = {'delivery', 'funcao'};

const _capitulos = <(String, String, List<_Secao>)>[
  (
    'Cadastros básicos',
    'A base do sistema: empresa, taxas, despesas e as listas usadas nos outros cadastros.',
    [
      _Secao('cadastros', 'Menu > Cadastros'),
      _Secao('empresa', 'Cadastros > Empresa', admin: true),
      _Secao('empresataxas', 'Cadastros > Imposto e taxas da empresa', admin: true),
      _Secao('marca', 'Cadastros > Marca'),
      _Secao('fornecedor', 'Cadastros > Fornecedor'),
      _Secao('cartaopagamento', 'Cadastros > Cartão de Pagamento'),
      _Secao('unidade', 'Cadastros > Unidade'),
      _Secao('rateiodespesa', 'Cadastros > Despesas Fixas'),
      _Secao('despesavariavel', 'Cadastros > Despesas Variáveis'),
      _Secao('categoria', 'Cadastros > Categoria de Produto'),
      _Secao('tipoendereco', 'Cadastros > Tipo de Endereço'),
    ]
  ),
  (
    'Itens, receitas, produtos e kits',
    'Do ingrediente ao kit pronto para vender. É daqui que sai o custo.',
    [
      _Secao('item', 'Cadastros > Item'),
      _Secao('embalagemcompra', 'Cadastros > Item, dentro do item'),
      _Secao('lista_itens', 'Operacional > Itens'),
      _Secao('receita', 'Cadastros > Receita'),
      _Secao('ingrediente', 'Cadastros > Receita, dentro da receita'),
      _Secao('material', 'Cadastros > Receita, dentro da receita'),
      _Secao('produto', 'Cadastros > Produto'),
      _Secao('classificacaokit', 'Cadastros > Classificação de Kit'),
      _Secao('kit', 'Cadastros > Kit'),
    ]
  ),
  (
    'Preços',
    'Como o sistema calcula o preço e onde você define o valor que vai cobrar.',
    [
      _Secao('precificacao_produtos', 'Operacional > Precificação de produtos'),
      _Secao('preco_venda', 'Pelas telas de Precificação, Produto e Kit'),
    ]
  ),
  (
    'Clientes e entregas',
    'Para quem você vende e como o pedido chega até lá.',
    [
      _Secao('cliente', 'Cadastros > Cliente'),
      _Secao('clienteendereco', 'Cadastros > Cliente, dentro do cliente'),
      _Secao('empresadelivery', 'Cadastros > Delivery da Empresa', admin: true),
      _Secao('entregarapida', 'Cadastros > Entrega Rápida', admin: true),
    ]
  ),
  (
    'Pedidos e compras',
    'O dia a dia: registrar as vendas e lançar o que foi comprado.',
    [
      _Secao('pedido', 'Operacional > Pedidos'),
      _Secao('pedido_tela', 'Operacional > Pedidos, dentro do pedido'),
      _Secao('tipoencomenda', 'Cadastros > Tipo de Encomenda'),
      _Secao('encomenda', 'Operacional > Encomendas'),
      _Secao('encomenda_tela', 'Operacional > Encomendas, dentro da encomenda'),
      _Secao('compra', 'Operacional > Compras'),
      _Secao('compraitem', 'Operacional > Compras, dentro da compra'),
    ]
  ),
  (
    'Estoque',
    'O que você tem, onde está guardado e quando vence.',
    [
      _Secao('localestoque', 'Cadastros > Local de Estoque'),
      _Secao('producao', 'Operacional > Produção'),
      _Secao('estoque_producao', 'Operacional > Estoque de Produção'),
      _Secao('estoque_produtos', 'Operacional > Estoque de Produtos'),
    ]
  ),
  (
    'Relatórios',
    'O que foi vendido, quanto sobrou e o que preparar.',
    [
      _Secao('relatorios', 'Menu > Relatórios'),
      _Secao('rel_composicao_kits', 'Relatórios > Composição de kits'),
      _Secao('rel_faturamento', 'Relatórios > Faturamento'),
      _Secao('rel_faturamento_lucro', 'Relatórios > Faturamento e Lucro', admin: true),
      _Secao('rel_custo_preco_produtos', 'Relatórios > Custo, preço e lucro por produto', admin: true),
      _Secao('rel_doces_vendidos', 'Relatórios > Doces vendidos'),
      _Secao('rel_variacao_frete', 'Relatórios > Variação do frete', admin: true),
      _Secao('rel_estoque_produtos', 'Relatórios > Estoque de Produtos por lote'),
      _Secao('rel_estoque_producao', 'Relatórios > Estoque de Produção por lote'),
    ]
  ),
  (
    'Usuários e configurações',
    'Quem entra no sistema, o que cada pessoa pode usar e como o sistema se comporta.',
    [
      _Secao('perfil', 'Controle de Acesso > Perfil de acesso', admin: true),
      _Secao('perfilfuncao', 'Controle de Acesso > Funções do perfil', admin: true),
      _Secao('usuario', 'Controle de Acesso > Usuário', admin: true),
      _Secao('configuracoes', 'Cadastros > Configurações', admin: true),
    ]
  ),
];

/// Só existe no manual: no app, quem lê a ajuda já entrou.
const _primeirosPassos = <(String, AjudaTela)>[
  (
    'entrar',
    AjudaTela(
      titulo: 'Entrar no sistema',
      resumo:
          'O BakePro funciona no navegador, no computador e no celular. Você precisa do email e da senha inicial que o administrador da sua empresa cadastrou.',
      passos: [
        'Abra o endereço do BakePro no navegador.',
        'Digite o email e a senha e clique em Entrar.',
        'No primeiro acesso, crie uma senha nova com pelo menos 8 caracteres, diferente da inicial, e clique em Salvar senha.',
      ],
      duvidas: [
        AjudaTopico('Esqueci a senha', 'Peça ao administrador da empresa para definir outra no cadastro de Usuário.'),
        AjudaTopico('Entrei e não há nenhuma função', 'O seu perfil de acesso ainda não tem telas liberadas. Peça ao administrador para conferir.'),
        AjudaTopico('Como saio do sistema?', 'Abra o menu e clique em Sair. Faça isso sempre que usar um computador de outra pessoa.'),
      ],
    ),
  ),
  (
    'menu',
    AjudaTela(
      titulo: 'O menu e os botões',
      resumo:
          'Todas as telas ficam no menu lateral. Você vê apenas o que está liberado no seu perfil de acesso, então alguns itens deste manual podem não aparecer para você.',
      campos: [
        AjudaTopico('Cadastros', 'Tudo o que o sistema precisa saber antes de vender: itens, receitas, produtos, kits, clientes e despesas.'),
        AjudaTopico('Operacional', 'O trabalho do dia a dia: pedidos, compras, consulta de itens e precificação.'),
        AjudaTopico('Relatórios', 'Vendas, lucro, custos e a lista do que preparar.'),
        AjudaTopico('Controle de Acesso', 'Usuários e permissões. É só para administradores.'),
        AjudaTopico('Novo, lápis e lixeira', 'Em quase todas as listas: Novo cadastra, o lápis edita e a lixeira exclui.'),
      ],
    ),
  ),
  (
    'ajuda',
    AjudaTela(
      titulo: 'Ajuda dentro do sistema',
      resumo: 'Os textos deste manual também estão no BakePro, na hora em que a dúvida aparece.',
      campos: [
        AjudaTopico('Botão "?"', 'Fica no alto das telas e abre a explicação daquela tela.'),
        AjudaTopico('Central de Ajuda', 'Fica no menu e reúne todas as explicações. Digite a sua dúvida com poucas palavras, como "excluir pedido".'),
      ],
    ),
  ),
];

/// Página em que cada seção caiu; a primeira passada preenche para o sumário.
final _paginas = <String, int>{};

final _imagens = <String, pw.ImageProvider>{};

late final pw.Font _regular, _negrito, _medio;

pw.TextStyle _estilo(double tamanho, {PdfColor cor = _texto, bool negrito = false}) =>
    pw.TextStyle(font: negrito ? _negrito : _regular, fontSize: tamanho, color: cor, lineSpacing: tamanho * 0.28);

Future<void> main() async {
  final todas = {
    ...ajudaCadastrosBasicos.keys, ...ajudaCadastrosOperacionais.keys, ...ajudaAcesso.keys, //
    ...ajudaPrecificacao.keys, ...ajudaOperacional.keys, ...ajudaRelatorios.keys,
  };
  final usadas = {
    for (final (_, _, secoes) in _capitulos)
      for (final s in secoes) s.chave
  };
  final faltando = todas.difference(usadas).difference(_foraDoManual);
  final sobrando = usadas.difference(todas);
  if (faltando.isNotEmpty || sobrando.isNotEmpty) {
    stderr.writeln('Ajuste _capitulos. Fora do manual: $faltando. Sem texto de ajuda: $sobrando.');
    exit(1);
  }

  final comImagem = {for (final (chave, _) in _primeirosPassos) chave, ...usadas.difference(_semImagem), for (final (nome, _, _) in _outraImagem.values) nome};
  final semArquivo = <String>[];
  for (final nome in comImagem) {
    final arquivo = File('$_pastaImagens/$nome.png');
    arquivo.existsSync() ? _imagens[nome] = pw.MemoryImage(arquivo.readAsBytesSync()) : semArquivo.add(nome);
  }
  if (semArquivo.isNotEmpty) {
    stderr.writeln('Sem imagem da tela: $semArquivo. Inclua em tool/manual/gerar_imagens.dart ou em _semImagem.');
    exit(1);
  }

  final flutter = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  pw.Font fonte(String nome) => pw.Font.ttf(File('$flutter/bin/cache/artifacts/material_fonts/$nome.ttf').readAsBytesSync().buffer.asByteData());
  _regular = fonte('roboto-regular');
  _medio = fonte('roboto-medium');
  _negrito = fonte('roboto-bold');

  // A primeira passada só descobre as páginas do sumário (anotadas ao salvar).
  await _montar().save();
  final pdf = _montar();
  final bytes = await pdf.save();
  File(_saida)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  stdout.writeln('$_saida: ${pdf.document.pdfPageList.pages.length} páginas');
}

pw.Document _montar() {
  final pdf = pw.Document(
    title: 'BakePro - Manual do usuário',
    author: 'BakePro',
    theme: pw.ThemeData.withFont(base: _regular, bold: _negrito),
  );
  final logo = File('assets/images/BakePro_vetorial.svg').readAsStringSync();
  const meses = ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', 'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'];
  final hoje = DateTime.now();

  pdf.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(64),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 90),
      pw.SvgImage(svg: logo, width: 210),
      pw.SizedBox(height: 70),
      pw.Text('Manual do usuário', style: _estilo(36, negrito: true)),
      pw.SizedBox(height: 12),
      pw.SizedBox(width: 340, child: pw.Text('Cadastros, receitas, custos, preços, pedidos e compras da sua confeitaria.', style: _estilo(14, cor: _suave))),
      pw.Spacer(),
      pw.Text('As imagens usam dados fictícios. Empresa, clientes e valores são inventados.', style: _estilo(10, cor: _suave)),
      pw.SizedBox(height: 6),
      pw.Text('${meses[hoje.month - 1]} de ${hoje.year}', style: _estilo(11, cor: _suave)),
    ]),
  ));

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(64, 40, 64, 36),
    footer: _rodape,
    build: (_) => _sumario(),
  ));

  _capitulo(pdf, 1, 'Primeiros passos', 'Como entrar, encontrar as telas e pedir ajuda.', [
    for (final (chave, ajuda) in _primeirosPassos) ..._secao(chave, ajuda, rotuloCampos: 'O que você encontra'),
  ]);
  for (final (i, (titulo, resumo, secoes)) in _capitulos.indexed) {
    _capitulo(pdf, i + 2, titulo, resumo, [
      for (final s in secoes) ..._secao(s.chave, AjudaTextos.de(s.chave)!, onde: s.onde, admin: s.admin),
    ]);
  }
  return pdf;
}

pw.Widget _rodape(pw.Context c) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 14),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text('BakePro - Manual do usuário', style: _estilo(8.5, cor: _suave)),
        pw.Text('${c.pageNumber}', style: _estilo(9, cor: _suave)),
      ]),
    );

List<pw.Widget> _sumario() {
  pw.Widget linha(String chave, String titulo, {bool capitulo = false}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: capitulo ? 0 : 18, top: capitulo ? 6 : 0.8),
        child: pw.Link(
          destination: chave,
          child: pw.Row(children: [
            pw.Expanded(child: pw.Text(titulo, style: _estilo(capitulo ? 11 : 9.5, negrito: capitulo, cor: capitulo ? _laranja : _texto))),
            pw.Text('${_paginas[chave] ?? 0}', style: _estilo(capitulo ? 11 : 9.5, negrito: capitulo, cor: capitulo ? _laranja : _suave)),
          ]),
        ),
      );
  // Um bloco por capítulo, para ele não se dividir entre duas páginas.
  pw.Widget bloco(int n, String titulo, Iterable<(String, String)> secoes) => pw.Inseparable(
        child: pw.Column(children: [
          linha('cap$n', '$n. $titulo', capitulo: true),
          for (final (chave, nome) in secoes) linha(chave, nome),
        ]),
      );
  return [
    pw.Text('Sumário', style: _estilo(24, negrito: true)),
    pw.SizedBox(height: 8),
    bloco(1, 'Primeiros passos', [for (final (chave, a) in _primeirosPassos) (chave, a.titulo)]),
    for (final (i, (titulo, _, secoes)) in _capitulos.indexed) bloco(i + 2, titulo, [for (final s in secoes) (s.chave, AjudaTextos.de(s.chave)!.titulo)]),
  ];
}

pw.Widget _marcador(String chave, String titulo, int nivel, pw.Widget child) => pw.Outline(
      name: chave,
      title: titulo,
      level: nivel,
      child: _AnotaPagina(chave, child),
    );

/// Anota a página ao desenhar: no layout, o bloco ainda pode ir para a seguinte.
class _AnotaPagina extends pw.SingleChildWidget {
  _AnotaPagina(this.chave, pw.Widget child) : super(child: child);

  final String chave;

  @override
  void paint(pw.Context context) {
    super.paint(context);
    _paginas[chave] = context.pageNumber;
    paintChild(context);
  }
}

void _capitulo(pw.Document pdf, int n, String titulo, String resumo, List<pw.Widget> conteudo) {
  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(64, 56, 64, 48),
    maxPages: 60,
    footer: _rodape,
    build: (_) => [
      _marcador(
        'cap$n',
        '$n. $titulo',
        0,
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.only(bottom: 14),
          decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _laranja, width: 1.5))),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('$n. $titulo', style: _estilo(24, negrito: true, cor: _laranja)),
            pw.SizedBox(height: 6),
            pw.Text(resumo, style: _estilo(11.5, cor: _suave)),
          ]),
        ),
      ),
      ...conteudo,
    ],
  ));
}

pw.Widget _imagem(String nome, {String? legenda, double largura = 467}) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 10),
      pw.Container(
        width: largura,
        foregroundDecoration: pw.BoxDecoration(border: pw.Border.all(color: _moldura, width: 0.8)),
        child: pw.Image(_imagens[nome]!, width: largura),
      ),
      if (legenda != null) ...[pw.SizedBox(height: 4), pw.Text(legenda, style: _estilo(9, cor: _suave))],
      pw.SizedBox(height: 4),
    ]);

List<pw.Widget> _secao(String chave, AjudaTela a, {String? onde, bool admin = false, String rotuloCampos = 'Campos e termos'}) {
  final corpo = _estilo(10.5);

  pw.Widget passo(int i, String texto) => pw.Inseparable(
          child: pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 5),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 20, child: pw.Text('${i + 1}.', style: _estilo(10.5, negrito: true, cor: _verde))),
          pw.Expanded(child: pw.Text(texto, style: corpo)),
        ]),
      ));
  pw.Widget topico(AjudaTopico t) => pw.Inseparable(
          child: pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 7),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(t.titulo, style: pw.TextStyle(font: _medio, fontSize: 10.5, color: _texto)),
          pw.SizedBox(height: 1.5),
          pw.Text(t.texto, style: corpo),
        ]),
      ));
  // O rótulo vai junto com o primeiro, para não ficar sozinho no fim da página.
  List<pw.Widget> grupo(String rotulo, List<pw.Widget> linhas) => [
        if (linhas.isNotEmpty)
          pw.Inseparable(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.SizedBox(height: 8),
              pw.Text(rotulo, style: _estilo(11.5, negrito: true, cor: _verde)),
              pw.SizedBox(height: 5),
              linhas.first,
            ]),
          ),
        ...linhas.skip(1),
      ];

  final passos = grupo('Passo a passo', [for (final (i, p) in a.passos.indexed) passo(i, p)]);
  final casos = grupo(a.tituloCasos, [for (final t in a.casos) topico(t)]);
  final campos = grupo(rotuloCampos, [for (final t in a.campos) topico(t)]);
  final duvidas = grupo(chave == 'relatorios' ? 'Escolha pela pergunta' : 'Dúvidas comuns', [for (final t in a.duvidas) topico(t)]);
  final blocos = [
    ...passos,
    if (_outraImagem[chave] case (final nome, final legenda, final largura)) pw.Inseparable(child: _imagem(nome, legenda: legenda, largura: largura)),
    ...casos,
    ...campos,
    ...duvidas,
  ];
  final temImagem = _imagens.containsKey(chave);

  final titulo = _marcador(
    chave,
    a.titulo,
    1,
    pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 22),
      pw.Text(a.titulo, style: _estilo(16, negrito: true)),
      if (onde != null) ...[
        pw.SizedBox(height: 3),
        pw.Text(admin ? '$onde  |  só para administradores' : onde, style: _estilo(9.5, cor: _suave)),
      ],
      pw.SizedBox(height: 7),
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: pw.BoxDecoration(color: _verdeClaro, borderRadius: pw.BorderRadius.circular(6)),
        child: pw.Text(a.resumo, style: corpo),
      ),
      if (temImagem) _imagem(chave),
    ]),
  );
  return [
    // Título, resumo e a imagem (ou o começo do conteúdo) sempre na mesma página.
    pw.Inseparable(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [titulo, if (!temImagem && blocos.isNotEmpty) blocos.first]),
    ),
    ...blocos.skip(temImagem ? 0 : 1),
  ];
}
