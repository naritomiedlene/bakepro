import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// O que foi informado ao cancelar ou ao registrar a devolução.
typedef CancelamentoEncomenda = ({String motivo, num? devolucao, DateTime? dataDevolucao});

/// Cancela a encomenda, com a devolução sugerida pela regra combinada. Com
/// [soDevolucao], só registra a devolução de uma já cancelada. O valor sugerido
/// só muda com [podeAlterarValor] (administrador).
Future<CancelamentoEncomenda?> mostrarCancelarEncomenda(
  BuildContext context,
  Encomenda encomenda, {
  required bool podeAlterarValor,
  bool soDevolucao = false,
}) =>
    showDialog<CancelamentoEncomenda>(
      context: context,
      builder: (_) => _CancelarDialog(encomenda: encomenda, podeAlterarValor: podeAlterarValor, soDevolucao: soDevolucao),
    );

class _CancelarDialog extends StatefulWidget {
  const _CancelarDialog({required this.encomenda, required this.podeAlterarValor, required this.soDevolucao});

  final Encomenda encomenda;
  final bool podeAlterarValor;
  final bool soDevolucao;

  @override
  State<_CancelarDialog> createState() => _CancelarDialogState();
}

class _CancelarDialogState extends State<_CancelarDialog> {
  final _motivo = TextEditingController();
  late final TextEditingController _valor;
  late final num _sugerida;
  late final bool _noPrazo;
  late bool _feita = widget.soDevolucao;
  DateTime _data = DateTime.now();
  String? _erro;

  Encomenda get _e => widget.encomenda;
  bool get _temRecebido => _e.recebido > 0;

  @override
  void initState() {
    super.initState();
    // Já cancelada: vale o dia em que foi cancelada.
    final quando = (widget.soDevolucao ? lerDataHora(_e.row['datacancelamento']) : null) ?? DateTime.now();
    _noPrazo = EncomendaContas.dentroDoPrazo(_e.entrega, _e.diasCancelamento, quando);
    _sugerida = EncomendaContas.devolucao(
      recebido: _e.recebido,
      sinalRecebido: _e.sinalRecebido,
      noPrazo: _noPrazo,
      percentualRetencao: _e.retencao,
    );
    _valor = TextEditingController(text: formatPtBrMoney(_sugerida));
  }

  @override
  void dispose() {
    _motivo.dispose();
    _valor.dispose();
    super.dispose();
  }

  void _confirmar() {
    final motivo = _motivo.text.trim();
    if (!widget.soDevolucao && motivo.isEmpty) return setState(() => _erro = 'Informe o motivo do cancelamento.');
    num? valor;
    if (_temRecebido && _feita) {
      valor = parsePtBrNumber(_valor.text);
      if (valor == null || valor < 0) return setState(() => _erro = 'Informe o valor devolvido.');
      valor = centavos(valor);
      if (valor > _e.recebido) {
        return setState(() => _erro = 'A devolução não pode passar do recebido (${formatPtBrCurrency(_e.recebido)}).');
      }
    }
    Navigator.of(context).pop((motivo: motivo, devolucao: valor, dataDevolucao: valor == null ? null : _data));
  }

  Future<void> _escolherData() async {
    final hoje = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _data, firstDate: DateTime(hoje.year - 1), lastDate: hoje);
    if (d != null && mounted) setState(() => _data = d);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final dias = _e.diasCancelamento;
    final regra = _noPrazo
        ? 'Dentro do prazo combinado (até $dias ${dias == 1 ? 'dia' : 'dias'} antes da entrega): devolver tudo.'
        : 'Fora do prazo combinado (até $dias ${dias == 1 ? 'dia' : 'dias'} antes da entrega): '
            'ficam ${formatarPercentual(_e.retencao)} do sinal (${formatPtBrCurrency(_e.recebido - _sugerida)}).';
    return AlertDialog(
      title: Text(widget.soDevolucao ? 'Registrar devolução' : 'Cancelar encomenda?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Encomenda nº ${_e.id} • ${_e.cliente}'),
              const SizedBox(height: AppSpacing.md),
              if (!widget.soDevolucao)
                TextField(
                  controller: _motivo,
                  autofocus: true,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Motivo *'),
                  onChanged: (_) => setState(() => _erro = null),
                ),
              if (!_temRecebido)
                Text('Nenhum pagamento recebido: não há o que devolver.', style: t.bodyMedium)
              else ...[
                Text('Recebido do cliente: ${formatPtBrCurrency(_e.recebido)}', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: AppSpacing.xs),
                Text(regra, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: AppSpacing.xs),
                Text('Devolução sugerida: ${formatPtBrCurrency(_sugerida)}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                if (!widget.soDevolucao)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('A devolução já foi feita'),
                    subtitle: const Text('Se ainda não, a encomenda fica com "devolução pendente".'),
                    value: _feita,
                    onChanged: (v) => setState(() {
                      _feita = v;
                      _erro = null;
                    }),
                  )
                else
                  const SizedBox(height: AppSpacing.md),
                if (_feita)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _valor,
                            readOnly: !widget.podeAlterarValor,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                            decoration: InputDecoration(
                              labelText: 'Valor devolvido *',
                              prefixText: 'R\$ ',
                              helperText: widget.podeAlterarValor ? null : 'Só um administrador altera.',
                              helperMaxLines: 2,
                            ),
                            onChanged: (_) => setState(() => _erro = null),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: CampoDataEncomenda(rotulo: 'Data', texto: formatarDataBr(_data), onTap: _escolherData)),
                      ],
                    ),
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
          style: widget.soDevolucao ? null : FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          child: Text(widget.soDevolucao ? 'Registrar devolução' : 'Cancelar encomenda'),
        ),
      ],
    );
  }
}
