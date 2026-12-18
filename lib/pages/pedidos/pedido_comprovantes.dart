import 'dart:typed_data';

import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/pedido_comprovante_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/picked_file_bytes.dart';
import 'package:bakepro/utils/web_file_download.dart';
import 'package:flutter/material.dart';

const _formatos = 'Imagem (JPG, PNG, WEBP) ou PDF, até 10 MB.';

/// Escolhe o arquivo; se não servir ou não abrir, chama [onErro].
Future<PickedFileBytes?> _escolherArquivo(void Function(String mensagem) onErro) async {
  try {
    return await PedidoComprovanteService.escolher();
  } on ComprovanteInvalido catch (e) {
    onErro(e.mensagem);
  } catch (e) {
    debugPrint('Comprovantes: escolher arquivo falhou: $e');
    onErro('Não foi possível abrir o arquivo.');
  }
  return null;
}

/// Resposta da janela de pagamento: pago agora ou "Pagar depois".
enum RespostaPagamento { pago, pagarDepois }

/// Confirmação do pagamento do pedido, com o comprovante (opcional). Devolve
/// [RespostaPagamento.pago] quando confirmado (o comprovante escolhido já foi
/// enviado); null se voltou. Se o envio falhar, a tela continua aberta para
/// tentar de novo ou seguir sem ele. Com [permitePagarDepois], oferece o botão
/// "Pagar depois" (o pedido segue sem o pagamento e fica a receber).
Future<RespostaPagamento?> mostrarConfirmarPagamento(
  BuildContext context, {
  required int pedidoId,
  required int? empresaId,
  required String titulo,
  required String texto,
  int jaCarregados = 0,
  bool permitePagarDepois = false,
}) =>
    showDialog<RespostaPagamento>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ConfirmarPagamentoDialog(
        pedidoId: pedidoId,
        empresaId: empresaId,
        titulo: titulo,
        texto: texto,
        jaCarregados: jaCarregados,
        permitePagarDepois: permitePagarDepois,
      ),
    );

class _ConfirmarPagamentoDialog extends StatefulWidget {
  const _ConfirmarPagamentoDialog({
    required this.pedidoId,
    required this.empresaId,
    required this.titulo,
    required this.texto,
    required this.jaCarregados,
    this.permitePagarDepois = false,
  });

  final int pedidoId;
  final int? empresaId;
  final String titulo;
  final String texto;
  final int jaCarregados;
  final bool permitePagarDepois;

  @override
  State<_ConfirmarPagamentoDialog> createState() => _ConfirmarPagamentoDialogState();
}

class _ConfirmarPagamentoDialogState extends State<_ConfirmarPagamentoDialog> {
  PickedFileBytes? _arquivo;
  bool _enviando = false;
  String? _erro;

  Future<void> _escolher() async {
    setState(() => _erro = null);
    final a = await _escolherArquivo((m) {
      if (mounted) setState(() => _erro = m);
    });
    if (a != null && mounted && !_enviando) setState(() => _arquivo = a);
  }

  Future<void> _confirmar() async {
    final arquivo = _arquivo;
    if (arquivo != null) {
      setState(() {
        _enviando = true;
        _erro = null;
      });
      try {
        await PedidoComprovanteService.enviar(pedidoId: widget.pedidoId, empresaId: widget.empresaId!, arquivo: arquivo);
      } catch (e) {
        debugPrint('Comprovantes: enviar falhou: $e');
        if (!mounted) return;
        setState(() {
          _enviando = false;
          _erro = 'Não foi possível enviar o comprovante; o pagamento ainda não foi confirmado. '
              'Tente de novo ou remova o arquivo para confirmar sem ele.';
        });
        return;
      }
    }
    if (mounted) Navigator.of(context).pop(RespostaPagamento.pago);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final arquivo = _arquivo;
    return PopScope(
      canPop: !_enviando,
      child: AlertDialog(
        title: Text(widget.titulo),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.texto),
                if (widget.empresaId != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text('Comprovante de pagamento (opcional)', style: t.titleSmall),
                  const SizedBox(height: AppSpacing.xs),
                  if (arquivo == null) ...[
                    OutlinedButton.icon(
                      onPressed: _escolher,
                      icon: const Icon(Icons.upload_file_rounded),
                      label: const Text('Carregar comprovante'),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(_formatos, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ] else
                    Row(
                      children: [
                        Icon(Icons.attach_file_rounded, color: cs.primary),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(child: Text(arquivo.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        IconButton(
                          tooltip: 'Remover arquivo',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: _enviando ? null : () => setState(() => _arquivo = null),
                        ),
                      ],
                    ),
                  if (widget.jaCarregados > 0) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      widget.jaCarregados == 1
                          ? 'Este pedido já tem 1 comprovante carregado.'
                          : 'Este pedido já tem ${widget.jaCarregados} comprovantes carregados.',
                      style: t.bodySmall,
                    ),
                  ],
                ],
                if (_erro != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: _enviando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
          if (widget.permitePagarDepois)
            Tooltip(
              message: 'O pedido segue para embalar sem o pagamento e fica "A receber"',
              child: OutlinedButton.icon(
                onPressed: _enviando ? null : () => Navigator.of(context).pop(RespostaPagamento.pagarDepois),
                icon: const Icon(Icons.schedule_rounded),
                label: const Text('Pagar depois'),
              ),
            ),
          FilledButton(
            onPressed: _enviando ? null : _confirmar,
            child: Text(_enviando ? 'Enviando…' : 'Confirmar'),
          ),
        ],
      ),
    );
  }
}

/// Comprovantes do pedido: carregar, abrir, baixar e excluir. Devolve true se
/// algum foi carregado ou excluído.
Future<bool> mostrarComprovantesPedido(BuildContext context, {required int pedidoId, required int empresaId}) async {
  var mudou = false;
  await showDialog<void>(
    context: context,
    builder: (_) => _ComprovantesDialog(pedidoId: pedidoId, empresaId: empresaId, onMudou: () => mudou = true),
  );
  return mudou;
}

class _ComprovantesDialog extends StatefulWidget {
  const _ComprovantesDialog({required this.pedidoId, required this.empresaId, required this.onMudou});

  final int pedidoId;
  final int empresaId;
  final VoidCallback onMudou;

  @override
  State<_ComprovantesDialog> createState() => _ComprovantesDialogState();
}

class _ComprovantesDialogState extends State<_ComprovantesDialog> {
  List<PedidoComprovante>? _lista;
  bool _falhou = false;
  String? _ocupado;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    try {
      final lista = await PedidoComprovanteService.listar(widget.pedidoId);
      if (!mounted) return;
      setState(() {
        _lista = lista;
        _falhou = false;
      });
    } catch (e) {
      debugPrint('Comprovantes: listar falhou: $e');
      if (mounted) setState(() => _falhou = true);
    }
  }

  /// Roda [acao] mostrando [texto]; em erro, mostra [erro]. True se deu certo.
  Future<bool> _executar(String texto, String erro, Future<void> Function() acao) async {
    setState(() {
      _ocupado = texto;
      _erro = null;
    });
    var ok = true;
    try {
      await acao();
    } catch (e) {
      debugPrint('Comprovantes: $texto falhou: $e');
      ok = false;
    }
    if (mounted) {
      setState(() {
        _ocupado = null;
        if (!ok) _erro = erro;
      });
    }
    return ok;
  }

  Future<void> _adicionar() async {
    setState(() => _erro = null);
    final a = await _escolherArquivo((m) {
      if (mounted) setState(() => _erro = m);
    });
    if (a == null || !mounted || _ocupado != null) return;
    await _executar('Enviando…', 'Não foi possível enviar o comprovante.', () async {
      await PedidoComprovanteService.enviar(pedidoId: widget.pedidoId, empresaId: widget.empresaId, arquivo: a);
      widget.onMudou();
      await _carregar();
    });
  }

  Future<void> _abrir(PedidoComprovante c) async {
    Uint8List? bytes;
    final ok = await _executar('Abrindo…', 'Não foi possível abrir o comprovante.', () async {
      bytes = await PedidoComprovanteService.baixar(c);
    });
    if (!ok || !mounted) return;
    if (c.ehPdf) {
      await showPdfPreviewDialog(
        context,
        titulo: 'Pedido nº ${widget.pedidoId}',
        arquivo: 'comprovante_pedido_${widget.pedidoId}',
        build: (_) async => bytes!,
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text('Pedido nº ${widget.pedidoId}'),
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Fechar',
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            actions: [
              if (webFileDownloadAvailable)
                IconButton(
                  icon: const Icon(Icons.download_rounded),
                  tooltip: 'Baixar',
                  onPressed: () => downloadWebFileBytes(
                    bytes!,
                    fileName: 'comprovante_pedido_${widget.pedidoId}.${c.caminho.split('.').last}',
                    mimeType: PedidoComprovanteService.mimeDoCaminho(c.caminho),
                  ),
                ),
            ],
          ),
          body: InteractiveViewer(
            maxScale: 6,
            child: Center(
              child: Image.memory(
                bytes!,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Text('Não foi possível mostrar esta imagem.'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _excluir(PedidoComprovante c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir comprovante?'),
        content: Text('${c.nome}\n\nO status do pedido não muda. Esta ação não poderá ser desfeita.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _executar('Excluindo…', 'Não foi possível excluir o comprovante.', () async {
      await PedidoComprovanteService.excluir(c);
      widget.onMudou();
      await _carregar();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final lista = _lista;
    final livre = _ocupado == null;
    return AlertDialog(
      title: Text('Comprovantes do pedido nº ${widget.pedidoId}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_falhou) ...[
                const Text('Não foi possível carregar os comprovantes.'),
                TextButton(onPressed: _carregar, child: const Text('Tentar novamente')),
              ] else if (lista == null)
                const Center(child: Padding(padding: EdgeInsets.all(AppSpacing.md), child: CircularProgressIndicator()))
              else ...[
                if (lista.isEmpty) const Text('Nenhum comprovante carregado.'),
                for (final c in lista)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Row(
                      children: [
                        Icon(c.ehPdf ? Icons.picture_as_pdf_rounded : Icons.image_rounded, color: cs.onSurfaceVariant),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(c.nome, maxLines: 2, overflow: TextOverflow.ellipsis),
                              if (c.data != null)
                                Text(
                                  'Carregado em ${formatarDataHoraBr(c.data)}',
                                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        AppActionIconButton.visualizar(tooltip: 'Ver comprovante', onPressed: livre ? () => _abrir(c) : null),
                        const SizedBox(width: 4),
                        AppActionIconButton.delete(tooltip: 'Excluir comprovante', onPressed: livre ? () => _excluir(c) : null),
                      ],
                    ),
                  ),
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(
                  onPressed: livre ? _adicionar : null,
                  icon: const Icon(Icons.upload_file_rounded),
                  label: Text(_ocupado ?? 'Carregar comprovante'),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(_formatos, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fechar'))],
    );
  }
}
