import 'dart:convert';

import 'package:bakepro/services/nfce_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/danfe_frame.dart';
import 'package:bakepro/utils/web_file_download.dart';
import 'package:flutter/material.dart';

/// O pedido pode ter cupom fiscal: embalado (aguardando despachar) ou despachado.
bool pedidoPodeTerCupom(String? status) =>
    status == PedidoCodigos.statusAguardandoDespachar || status == PedidoCodigos.statusDespachado;

/// Cupom fiscal (NFC-e) do pedido [pedidoId]: emitir, imprimir, baixar o XML e
/// cancelar.
Future<void> abrirCupomFiscalPedido(BuildContext context, int pedidoId) =>
    showDialog<void>(context: context, builder: (_) => _CupomFiscalDialog(pedidoId: pedidoId));

/// Notas do pedido, ou null (com aviso na tela) se não deu para conferir: sem
/// saber do cupom, o pedido não é excluído nem cancelado.
Future<List<NotaFiscal>?> _notasOuAviso(BuildContext context, int pedidoId) async {
  try {
    return await NfceService.notasDoPedido(pedidoId);
  } catch (e) {
    debugPrint('Cupom fiscal: falha ao conferir as notas do pedido: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível conferir o cupom fiscal do pedido. Tente de novo.')),
      );
    }
    return null;
  }
}

/// Aviso que impede a ação; com [abrirCupom], oferece ir direto ao cupom.
Future<void> _avisoCupom(
  BuildContext context, {
  required int pedidoId,
  required String titulo,
  required String texto,
  bool abrirCupom = false,
}) async {
  final abrir = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(titulo),
      content: Text(texto),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Fechar')),
        if (abrirCupom) FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Abrir cupom')),
      ],
    ),
  );
  if (abrir == true && context.mounted) await abrirCupomFiscalPedido(context, pedidoId);
}

/// Confere antes de EXCLUIR: pedido que já teve cupom (mesmo cancelado ou com
/// erro) fica no histórico, e o banco recusa a exclusão. Avisa e devolve false.
Future<bool> cupomPermiteExcluirPedido(BuildContext context, int pedidoId) async {
  final notas = await _notasOuAviso(context, pedidoId);
  if (notas == null || !context.mounted) return false;
  if (notas.isEmpty) return true;
  final valendo = notas.any((n) => n.travaPedido);
  await _avisoCupom(
    context,
    pedidoId: pedidoId,
    titulo: 'Pedido com cupom fiscal',
    texto: 'O pedido nº $pedidoId já teve cupom fiscal e não pode ser excluído: o histórico da nota precisa dele.\n\n'
        '${valendo ? 'Cancele primeiro o cupom e depois o pedido.' : 'Cancele o pedido em vez de excluir.'} '
        'Pedido cancelado não entra no faturamento.',
    abrirCupom: valendo,
  );
  return false;
}

/// Confere antes de CANCELAR o pedido (cupom de teste não conta): com cupom autorizado (ou em
/// processamento), o cupom é cancelado primeiro. Passado o prazo da SEFAZ isso
/// não é mais possível; aí avisa e deixa seguir.
Future<bool> cupomPermiteCancelarPedido(BuildContext context, int pedidoId) async {
  final notas = await _notasOuAviso(context, pedidoId);
  if (notas == null || !context.mounted) return false;
  if (notas.any((n) => n.travaPedido && (n.processando || n.podeCancelar))) {
    await _avisoCupom(
      context,
      pedidoId: pedidoId,
      titulo: 'Cancele o cupom primeiro',
      texto: 'O pedido nº $pedidoId tem cupom fiscal autorizado ou em processamento. '
          'Cancele o cupom e depois cancele o pedido.\n\n'
          'O cupom só pode ser cancelado até 30 minutos depois de emitido.',
      abrirCupom: true,
    );
    return false;
  }
  if (!notas.any((n) => n.travaPedido)) return true;
  final seguir = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return AlertDialog(
        title: const Text('O cupom continua valendo'),
        content: Text(
          'O prazo de 30 minutos para cancelar o cupom fiscal do pedido nº $pedidoId já passou.\n\n'
          'Se cancelar o pedido, o cupom continua autorizado na SEFAZ. Fale com a contabilidade para regularizar a nota.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
            child: const Text('Continuar'),
          ),
        ],
      );
    },
  );
  return seguir == true;
}

/// Confere antes de VOLTAR a etapa para antes de embalado: ali o pedido volta a
/// ser editável e ficaria diferente da nota. Com cupom autorizado (ou em
/// processamento), avisa e devolve false, mesmo depois do prazo da SEFAZ. O
/// cupom de teste (homologação) não impede.
Future<bool> cupomPermiteVoltarPedido(BuildContext context, int pedidoId) async {
  final notas = await _notasOuAviso(context, pedidoId);
  if (notas == null || !context.mounted) return false;
  if (!notas.any((n) => n.travaPedido)) return true;
  final cancelavel = notas.any((n) => n.travaPedido && (n.processando || n.podeCancelar));
  await _avisoCupom(
    context,
    pedidoId: pedidoId,
    titulo: 'Pedido com cupom fiscal',
    texto: 'O pedido nº $pedidoId tem cupom fiscal autorizado ou em processamento e não pode voltar de etapa: '
        'uma alteração deixaria o pedido diferente da nota.\n\n'
        '${cancelavel ? 'Para voltar, cancele o cupom primeiro (até 30 minutos depois de emitido).' : 'O prazo de 30 minutos para cancelar o cupom já passou. Se precisar corrigir a venda, fale com a contabilidade.'}',
    abrirCupom: cancelavel,
  );
  return false;
}

class _CupomFiscalDialog extends StatefulWidget {
  const _CupomFiscalDialog({required this.pedidoId});
  final int pedidoId;

  @override
  State<_CupomFiscalDialog> createState() => _CupomFiscalDialogState();
}

class _CupomFiscalDialogState extends State<_CupomFiscalDialog> {
  bool _carregando = true;
  bool _ocupado = false;
  NotaFiscal? _nota;
  String? _erro;
  bool _documentoNaNota = false;
  String? _formaEntrega;

  /// A empresa já emite em produção: um cupom de teste não impede o verdadeiro.
  bool _producao = false;

  /// Produtos do pedido com o cadastro fiscal incompleto: o cupom não sai.
  List<String> _incompletos = const [];

  /// Entrega em domicílio: o CPF/CNPJ e o endereço do cliente vão sempre.
  bool get _comEntrega =>
      _formaEntrega == PedidoCodigos.entregaPropria || _formaEntrega == PedidoCodigos.entregaApp;

  /// Pedido de iFood, Keeta, 99: a função ainda não emite.
  bool get _doDelivery => _formaEntrega == PedidoCodigos.entregaDelivery;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final formaEntrega = await NfceService.formaEntrega(widget.pedidoId);
    final incompletos = await NfceService.produtosIncompletos(widget.pedidoId) ?? const <String>[];
    var nota = await NfceService.ultimaNota(widget.pedidoId);
    // Ficou "processando" (ex.: conexão caiu): pergunta à Focus.
    if (nota != null && nota.processando) {
      try {
        nota = await NfceService.consultar(widget.pedidoId) ?? nota;
      } on NfceException catch (e) {
        _erro = e.mensagem;
      }
    }
    final config = nota != null && nota.homologacao
        ? await NfceService.carregarConfig(int.tryParse('${nota.row['empresaid']}'))
        : null;
    if (!mounted) return;
    setState(() {
      _nota = nota;
      _producao = config?.producao ?? false;
      _formaEntrega = formaEntrega;
      _incompletos = incompletos;
      _carregando = false;
    });
  }

  Future<void> _executar(Future<NotaFiscal?> Function() acao) async {
    setState(() {
      _ocupado = true;
      _erro = null;
    });
    try {
      final nota = await acao();
      if (mounted) setState(() => _nota = nota ?? _nota);
    } on NfceException catch (e) {
      if (mounted) setState(() => _erro = e.mensagem);
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  /// Busca o cupom (DANFE) pela função e mostra em tela cheia com o botão
  /// Imprimir, como os relatórios.
  Future<void> _imprimir() async {
    setState(() {
      _ocupado = true;
      _erro = null;
    });
    try {
      final d = await NfceService.danfe(widget.pedidoId);
      if (!mounted) return;
      setState(() => _ocupado = false);
      await _mostrarDanfe(_paginaImpressao(d.html, d.url));
    } on NfceException catch (e) {
      if (mounted) setState(() => _erro = e.mensagem);
    } finally {
      if (mounted && _ocupado) setState(() => _ocupado = false);
    }
  }

  /// Salva o XML da nota na pasta de downloads, para mandar à contabilidade.
  Future<void> _baixarXml(NotaFiscal nota) async {
    setState(() {
      _ocupado = true;
      _erro = null;
    });
    try {
      final xml = await NfceService.xml(widget.pedidoId);
      final nome = 'nfce-${nota.chave ?? 'pedido-${widget.pedidoId}'}${nota.homologacao ? '-homologacao' : ''}.xml';
      downloadWebFileBytes(utf8.encode(xml), fileName: nome, mimeType: 'application/xml');
    } on NfceException catch (e) {
      if (mounted) setState(() => _erro = e.mensagem);
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _mostrarDanfe(String pagina) {
    // Um nome por abertura: o navegador guarda cada página registrada.
    final viewType = 'danfe-${widget.pedidoId}-${DateTime.now().microsecondsSinceEpoch}';
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            // Celular: título curto (o longo era cortado ao lado do Imprimir).
            title: Text(
              MediaQuery.sizeOf(ctx).width < 600 ? 'Cupom nº ${widget.pedidoId}' : 'Cupom fiscal — pedido nº ${widget.pedidoId}',
            ),
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Fechar',
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.md),
                child: FilledButton.icon(
                  onPressed: () => imprimirDanfe(viewType),
                  icon: const Icon(Icons.print_rounded),
                  label: const Text('Imprimir'),
                ),
              ),
            ],
          ),
          body: danfeFrame(viewType, pagina),
        ),
      ),
    );
  }

  /// Página da Focus com `<base>` para as imagens e estilos dela continuarem
  /// funcionando fora do site.
  String _paginaImpressao(String html, String url) {
    final base = '<base href="${const HtmlEscape(HtmlEscapeMode.attribute).convert(url)}">';
    final head = RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(html);
    return head != null ? html.replaceRange(head.end, head.end, base) : '<head><meta charset="utf-8">$base</head>$html';
  }

  Future<void> _cancelar() async {
    final justificativa = await showDialog<String>(context: context, builder: (_) => const _JustificativaDialog());
    if (justificativa == null) return;
    await _executar(() => NfceService.cancelar(widget.pedidoId, justificativa));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final nota = _nota;
    // Cupom de teste com a empresa já em produção: falta o verdadeiro.
    final soTeste = nota != null && nota.homologacao && _producao && (nota.autorizada || nota.processando);
    final podeEmitir = nota == null || nota.comErro || nota.cancelada || soTeste;
    final faltaCadastro = _incompletos.isNotEmpty && !_doDelivery;

    Widget linha(String rotulo, String? valor) => (valor == null || valor.isEmpty)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '$rotulo: ', style: const TextStyle(fontWeight: FontWeight.w600)),
              TextSpan(text: valor),
            ])),
          );

    final conteudo = <Widget>[
      if (nota != null) ...[
        Row(
          children: [
            Icon(
              nota.autorizada
                  ? Icons.check_circle_rounded
                  : nota.cancelada
                      ? Icons.block_rounded
                      : nota.processando
                          ? Icons.hourglass_top_rounded
                          : Icons.error_rounded,
              color: nota.autorizada ? cs.tertiary : (nota.comErro ? cs.error : cs.onSurfaceVariant),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Último cupom: ${nota.statusLabel}${nota.homologacao ? ' (homologação, sem valor fiscal)' : ''}',
                style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        linha('Número', [nota.numero, if (nota.serie != null) 'série ${nota.serie}'].whereType<String>().join(' • ')),
        linha('Chave', nota.chave),
        if (!nota.autorizada) linha('Mensagem', nota.mensagem),
        if (soTeste)
          Text(
            'Este cupom é só um teste. Emita o cupom fiscal verdadeiro.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          )
        else if (nota.autorizada && !nota.podeCancelar)
          Text(
            'O prazo de 30 minutos para cancelar já passou.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
      ] else
        Text('Este pedido ainda não tem cupom fiscal.', style: t.bodyMedium),
      if (podeEmitir) ...[
        const SizedBox(height: AppSpacing.sm),
        if (_doDelivery)
          Text(
            'O cupom fiscal ainda não está disponível para pedidos de aplicativo de delivery.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          )
        else if (_comEntrega)
          Text(
            'Pedido com entrega: o nome, o CPF/CNPJ e o endereço do cliente vão no cupom.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          )
        else
          CheckboxListTile(
            value: _documentoNaNota,
            onChanged: _ocupado ? null : (v) => setState(() => _documentoNaNota = v ?? false),
            title: const Text('CPF/CNPJ do cliente na nota'),
            subtitle: const Text('Usa o documento do cadastro do cliente.'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
          ),
        if (faltaCadastro) ...[
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, color: cs.error, size: 20),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'O cupom não pode ser emitido. Complete no cadastro de Produto: ${_incompletos.join('; ')}. '
                  'Depois, abra o cupom de novo.',
                  style: t.bodyMedium?.copyWith(color: cs.error),
                ),
              ),
            ],
          ),
        ],
      ],
      if (_erro != null) ...[
        const SizedBox(height: AppSpacing.sm),
        Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.error)),
      ],
    ];

    return AlertDialog(
      title: Text('Cupom fiscal — pedido nº ${widget.pedidoId}'),
      content: SizedBox(
        width: 480,
        child: _carregando
            ? const Padding(padding: AppSpacing.paddingMd, child: LinearProgressIndicator())
            : SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: conteudo),
              ),
      ),
      actionsOverflowButtonSpacing: AppSpacing.xs,
      actions: [
        TextButton(onPressed: _ocupado ? null : () => Navigator.pop(context), child: const Text('Fechar')),
        if (!_carregando && nota != null && nota.processando)
          OutlinedButton(
            onPressed: _ocupado ? null : () => _executar(() => NfceService.consultar(widget.pedidoId)),
            child: const Text('Atualizar situação'),
          ),
        if (!_carregando && nota != null && nota.autorizada && nota.podeCancelar && !soTeste)
          OutlinedButton(onPressed: _ocupado ? null : _cancelar, child: const Text('Cancelar cupom')),
        if (webFileDownloadAvailable && !_carregando && nota != null && (nota.autorizada || nota.cancelada) && nota.xml != null)
          OutlinedButton.icon(
            onPressed: _ocupado ? null : () => _baixarXml(nota),
            icon: const Icon(Icons.download_rounded),
            label: const Text('Baixar XML'),
          ),
        if (!_carregando && nota != null && nota.autorizada && nota.danfe != null && !soTeste)
          FilledButton.icon(
            onPressed: _ocupado ? null : _imprimir,
            icon: const Icon(Icons.print_rounded),
            label: const Text('Imprimir'),
          ),
        if (!_carregando && podeEmitir && !_doDelivery)
          FilledButton.icon(
            onPressed: _ocupado || faltaCadastro
                ? null
                : () => _executar(() => NfceService.emitir(widget.pedidoId, documentoNaNota: _documentoNaNota)),
            icon: _ocupado
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.receipt_rounded),
            label: Text(nota == null || soTeste ? 'Emitir cupom' : 'Emitir de novo'),
          ),
      ],
    );
  }
}

class _JustificativaDialog extends StatefulWidget {
  const _JustificativaDialog();

  @override
  State<_JustificativaDialog> createState() => _JustificativaDialogState();
}

class _JustificativaDialogState extends State<_JustificativaDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tamanho = _ctrl.text.trim().length;
    return AlertDialog(
      title: const Text('Cancelar cupom fiscal'),
      content: SizedBox(
        width: 440,
        child: TextField(
          controller: _ctrl,
          maxLength: 255,
          maxLines: 3,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Justificativa',
            helperText: 'Mínimo de 15 caracteres (vai para a SEFAZ).',
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
        FilledButton(
          onPressed: tamanho < 15 ? null : () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Cancelar cupom'),
        ),
      ],
    );
  }
}
