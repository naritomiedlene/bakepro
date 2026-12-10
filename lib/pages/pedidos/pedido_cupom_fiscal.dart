import 'package:bakepro/services/nfce_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// O pedido pode ter cupom fiscal: embalado (aguardando despachar) ou despachado.
bool pedidoPodeTerCupom(String? status) =>
    status == PedidoCodigos.statusAguardandoDespachar || status == PedidoCodigos.statusDespachado;

/// Cupom fiscal (NFC-e) do pedido [pedidoId]: emitir, imprimir e cancelar.
Future<void> abrirCupomFiscalPedido(BuildContext context, int pedidoId) =>
    showDialog<void>(context: context, builder: (_) => _CupomFiscalDialog(pedidoId: pedidoId));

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

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    var nota = await NfceService.ultimaNota(widget.pedidoId);
    // Ficou "processando" (ex.: conexão caiu): pergunta à Focus.
    if (nota != null && nota.processando) {
      try {
        nota = await NfceService.consultar(widget.pedidoId) ?? nota;
      } on NfceException catch (e) {
        _erro = e.mensagem;
      }
    }
    if (!mounted) return;
    setState(() {
      _nota = nota;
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

  Future<void> _abrir(String? endereco) async {
    final uri = Uri.tryParse(endereco ?? '');
    if (uri == null) return;
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      setState(() => _erro = 'Não foi possível abrir o cupom.');
    }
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
    final podeEmitir = nota == null || nota.comErro || nota.cancelada;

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
        if (nota.autorizada && !nota.podeCancelar)
          Text(
            'O prazo de 30 minutos para cancelar já passou.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
      ] else
        Text('Este pedido ainda não tem cupom fiscal.', style: t.bodyMedium),
      if (podeEmitir) ...[
        const SizedBox(height: AppSpacing.sm),
        CheckboxListTile(
          value: _documentoNaNota,
          onChanged: _ocupado ? null : (v) => setState(() => _documentoNaNota = v ?? false),
          title: const Text('CPF/CNPJ do cliente na nota'),
          subtitle: const Text('Usa o documento do cadastro do cliente.'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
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
        if (!_carregando && nota != null && nota.autorizada && nota.podeCancelar)
          OutlinedButton(onPressed: _ocupado ? null : _cancelar, child: const Text('Cancelar cupom')),
        if (!_carregando && nota != null && nota.autorizada && nota.danfe != null)
          FilledButton.icon(
            onPressed: _ocupado ? null : () => _abrir(nota.danfe),
            icon: const Icon(Icons.print_rounded),
            label: const Text('Imprimir'),
          ),
        if (!_carregando && podeEmitir)
          FilledButton.icon(
            onPressed: _ocupado
                ? null
                : () => _executar(() => NfceService.emitir(widget.pedidoId, documentoNaNota: _documentoNaNota)),
            icon: _ocupado
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.receipt_rounded),
            label: Text(nota == null ? 'Emitir cupom' : 'Emitir de novo'),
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
