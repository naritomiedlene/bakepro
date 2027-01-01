import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/services/relatorios/producao_faltas_pdf.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

/// Lista do que falta para produzir [titulo] ("40 un de Brownie").
Future<void> mostrarFaltasProducao(BuildContext context, {required int empresaId, required int estoqueId, required num quantidade, required String titulo}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _FaltasProducao(empresaId: empresaId, estoqueId: estoqueId, quantidade: quantidade, titulo: titulo),
    );

/// Aviso depois de registrar ou alterar ([feito]). true = quer ver a lista.
Future<bool> avisarFaltasProducao(BuildContext context, {required List<FaltaProducao> faltas, required String titulo, String feito = 'registrada'}) async {
  final comprar = faltas.where((f) => !f.linha.ehBase).length;
  final texto = switch (comprar) {
    0 => 'Falta base pronta no estoque, mas há ingredientes para fazê-la.',
    1 => '1 item não tem quantidade suficiente no estoque.',
    _ => '$comprar itens não têm quantidade suficiente no estoque.',
  };
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Faltam itens para esta produção'),
          content: Text('A produção de $titulo foi $feito. $texto'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Fechar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Ver itens faltantes')),
          ],
        ),
      ) ??
      false;
}

class _FaltasProducao extends StatefulWidget {
  const _FaltasProducao({required this.empresaId, required this.estoqueId, required this.quantidade, required this.titulo});

  final int empresaId;
  final int estoqueId;
  final num quantidade;
  final String titulo;

  @override
  State<_FaltasProducao> createState() => _FaltasProducaoState();
}

class _FaltasProducaoState extends State<_FaltasProducao> {
  List<FaltaProducao>? _faltas;
  String? _erro;
  bool _gerando = false;
  String? _erroPdf;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final f = await ProducaoService.faltas(widget.empresaId, widget.estoqueId, widget.quantidade);
      if (mounted) setState(() => _faltas = f);
    } catch (e) {
      debugPrint('Produção: itens faltantes falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível conferir os itens. Veja se a receita está completa.');
    }
  }

  Future<void> _pdf({required bool imprimir}) async {
    final faltas = _faltas;
    if (faltas == null || _gerando) return;
    final empresa = context.read<AppSessionController>().empresaLabel;
    setState(() {
      _gerando = true;
      _erroPdf = null;
    });
    try {
      final bytes = await ProducaoFaltasPdf.build(format: PdfPageFormat.a4, empresa: empresa, producao: widget.titulo, faltas: faltas);
      final hoje = DateTime.now().toIso8601String().substring(0, 10);
      final nome = semAcentoMinusculo(widget.titulo).replaceAll(RegExp('[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');
      final arquivo = 'itens-faltantes_${nome}_$hoje.pdf';
      if (imprimir) {
        await Printing.layoutPdf(name: arquivo, onLayout: (_) => bytes);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: arquivo);
      }
    } catch (e) {
      debugPrint('Produção: PDF dos itens faltantes falhou: $e');
      if (mounted) setState(() => _erroPdf = 'Não foi possível gerar o PDF. Tente de novo.');
    } finally {
      if (mounted) setState(() => _gerando = false);
    }
  }

  Widget _botoes() {
    final baixar = OutlinedButton.icon(
      onPressed: _gerando ? null : () => _pdf(imprimir: false),
      icon: const Icon(Icons.download_rounded),
      label: const Text('Baixar PDF'),
    );
    final imprimir = FilledButton.icon(
      onPressed: _gerando ? null : () => _pdf(imprimir: true),
      icon: const Icon(Icons.print_rounded),
      label: const Text('Imprimir'),
    );
    final estreita = telaEstreita(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_erroPdf != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(_erroPdf!, style: _leve?.copyWith(color: corAtraso(context))),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: AppSpacing.sm,
          children: estreita ? [Expanded(child: baixar), Expanded(child: imprimir)] : [baixar, imprimir],
        ),
      ],
    );
  }

  TextStyle? get _leve => Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
  TextStyle? get _normal => Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w400);

  Widget _pacotes(FaltaProducao f) {
    if (f.pacotes.isEmpty) return Text('Sem embalagem de compra cadastrada', style: _leve);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, p) in f.pacotes.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
            child: Text.rich(
              TextSpan(children: [
                if (i > 0) const TextSpan(text: 'ou '),
                TextSpan(text: '${p.quantidade} × '),
                TextSpan(text: p.tamanho),
                if (p.marcas.isNotEmpty) TextSpan(text: '  ${p.marcas}', style: _leve),
              ]),
              style: i == 0 ? _normal : _leve,
            ),
          ),
      ],
    );
  }

  /// Uma linha no computador; no celular, os números ficam embaixo do nome.
  Widget _linha(FaltaProducao f) {
    final base = f.linha.ehBase;
    String qtd(num v) => quantidadeCurta(v, f.linha.unidade);
    final nome = Text(f.linha.nome, style: _normal);
    final alerta = _leve?.copyWith(color: corAtraso(context));
    final avisos = [
      if (f.semReceita) Text('Receita incompleta: os ingredientes desta base não entraram na lista.', style: alerta),
      for (final l in f.vencidos) Text('Vencido: lote ${l.id}, ${qtd(l.saldo)}, em ${formatarDataBr(l.validade!)}', style: alerta),
    ];
    final falta = Text(qtd(f.falta), textAlign: TextAlign.end, style: _normal?.copyWith(color: corAviso(context)));
    if (!telaEstreita(context)) {
      Widget numero(num v) => Text(qtd(v), textAlign: TextAlign.end);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [nome, ...avisos])),
            Expanded(flex: 3, child: numero(f.necessario)),
            Expanded(flex: 3, child: numero(f.linha.saldo)),
            Expanded(flex: 3, child: falta),
            Expanded(flex: 6, child: base ? const SizedBox.shrink() : _pacotes(f)),
          ],
        ),
      );
    }
    Widget campo(String rotulo, Widget valor) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(rotulo, style: _leve), valor]),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          nome,
          ...avisos,
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.sm,
            children: [
              campo('Necessário', Text(qtd(f.necessario))),
              campo('No estoque', Text(qtd(f.linha.saldo))),
              campo(base ? 'A produzir' : 'A comprar', falta),
            ],
          ),
          if (!base) ...[const SizedBox(height: AppSpacing.xs), Text('Pacotes', style: _leve), _pacotes(f)],
        ],
      ),
    );
  }

  List<Widget> _parte(String titulo, String explicacao, List<FaltaProducao> lista, {required bool base}) {
    if (lista.isEmpty) return const [];
    Widget cabecalho(int flex, String texto, {bool numero = true}) =>
        Expanded(flex: flex, child: Text(texto, textAlign: numero ? TextAlign.end : null, style: _leve));
    return [
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: Text(titulo, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      ),
      Text(explicacao, style: _leve),
      const SizedBox(height: AppSpacing.sm),
      if (!telaEstreita(context))
        Row(
          spacing: AppSpacing.md,
          children: [
            cabecalho(5, base ? 'Base' : 'Item', numero: false),
            cabecalho(3, 'Necessário'),
            cabecalho(3, 'No estoque'),
            cabecalho(3, base ? 'A produzir' : 'A comprar'),
            cabecalho(6, base ? '' : 'Pacotes', numero: false),
          ],
        ),
      for (final f in lista) ...[const Divider(height: 1), _linha(f)],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final faltas = _faltas ?? const <FaltaProducao>[];
    final bases = [for (final f in faltas) if (f.linha.ehBase) f];
    return JanelaEstoque(
      titulo: 'Itens faltantes',
      subtitulo: widget.titulo,
      largura: 860,
      rodape: faltas.isEmpty ? null : _botoes(),
      corpo: CarregandoOuErro(
        carregando: _faltas == null && _erro == null,
        erro: _erro,
        onTentar: _carregar,
        child: faltas.isEmpty
            ? const Center(child: Text('Há estoque suficiente de tudo para esta produção.', textAlign: TextAlign.center))
            : ListView(
                children: [
                  ..._parte('Comprar', bases.isEmpty ? 'Quantidades na unidade da receita.' : 'Quantidades na unidade da receita. Já inclui os ingredientes das bases que faltam.',
                      [for (final f in faltas) if (!f.linha.ehBase) f],
                      base: false),
                  ..._parte('Bases a produzir', 'Feitas aqui: não se compram.', bases, base: true),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Estoque de hoje. Os lotes vencidos aparecem em vermelho e não entram em "No estoque". Outras produções registradas não são descontadas.',
                    style: _leve,
                  ),
                ],
              ),
      ),
    );
  }
}
