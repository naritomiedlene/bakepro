import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Dados informados ao cancelar um pedido.
class PedidoCancelamento {
  const PedidoCancelamento({required this.motivo, this.valorReembolso, this.dataReembolso});

  final String motivo;

  /// Só no pedido já pago (null = sem reembolso).
  final double? valorReembolso;
  final DateTime? dataReembolso;
}

/// Pergunta o motivo do cancelamento e, se o pedido já foi pago, o valor e a
/// data do reembolso (valor sugerido = total do pedido).
Future<PedidoCancelamento?> mostrarCancelarPedido(
  BuildContext context, {
  required int pedidoId,
  required String? status,
  required double totalPedido,
}) =>
    showDialog<PedidoCancelamento>(
      context: context,
      builder: (_) => _CancelarPedidoDialog(pedidoId: pedidoId, status: status, totalPedido: totalPedido),
    );

class _CancelarPedidoDialog extends StatefulWidget {
  const _CancelarPedidoDialog({required this.pedidoId, required this.status, required this.totalPedido});

  final int pedidoId;
  final String? status;
  final double totalPedido;

  @override
  State<_CancelarPedidoDialog> createState() => _CancelarPedidoDialogState();
}

class _CancelarPedidoDialogState extends State<_CancelarPedidoDialog> {
  final _motivo = TextEditingController();
  late final TextEditingController _valor = TextEditingController(text: formatPtBrMoney(widget.totalPedido));
  DateTime _dataReembolso = DateTime.now();
  String? _erro;

  bool get _reembolso => PedidoCodigos.cancelaComReembolso(widget.status);

  @override
  void dispose() {
    _motivo.dispose();
    _valor.dispose();
    super.dispose();
  }

  Future<void> _escolherData() async {
    final hoje = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _dataReembolso,
      firstDate: hoje.subtract(const Duration(days: 365)),
      lastDate: hoje.add(const Duration(days: 60)),
    );
    if (d != null && mounted) setState(() => _dataReembolso = d);
  }

  void _confirmar() {
    final motivo = _motivo.text.trim();
    if (motivo.isEmpty) return setState(() => _erro = 'Informe o motivo do cancelamento.');
    double? valor;
    if (_reembolso) {
      valor = parsePtBrNumber(_valor.text);
      if (valor == null || valor < 0) return setState(() => _erro = 'Informe o valor reembolsado (0 se não houve reembolso).');
      if (valor > widget.totalPedido + 0.001) {
        return setState(() => _erro = 'O reembolso não pode passar do total do pedido (${formatPtBrCurrency(widget.totalPedido)}).');
      }
    }
    Navigator.of(context).pop(PedidoCancelamento(
      motivo: motivo,
      valorReembolso: valor,
      dataReembolso: _reembolso ? _dataReembolso : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text(_reembolso ? 'Cancelar com reembolso?' : 'Cancelar pedido?'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _reembolso
                    ? 'O pedido nº ${widget.pedidoId} já foi pago. Registre o reembolso feito ao cliente. '
                        'Depois de cancelado, o pedido fica só para consulta.'
                    : 'O pedido nº ${widget.pedidoId} passa para "Cancelado" e fica só para consulta.',
                style: t.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _motivo,
                autofocus: true,
                maxLength: 300,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Motivo *'),
                onChanged: (_) => setState(() => _erro = null),
              ),
              if (_reembolso) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _valor,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                        decoration: const InputDecoration(labelText: 'Valor reembolsado (R\$) *'),
                        onChanged: (_) => setState(() => _erro = null),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: InkWell(
                        onTap: _escolherData,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: InputDecorator(
                          decoration: const InputDecoration(labelText: 'Data do reembolso', suffixIcon: Icon(Icons.event_rounded)),
                          child: Text(formatarDataBr(_dataReembolso)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Total do pedido: ${formatPtBrCurrency(widget.totalPedido)}. Pedido de aplicativo: o reembolso é feito pela plataforma; registre o valor devolvido.',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(
          onPressed: _confirmar,
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          child: const Text('Cancelar pedido'),
        ),
      ],
    );
  }
}
