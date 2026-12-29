import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/pedido_comprovante_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/picked_file_bytes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Registra o recebimento de [pagamento]. Devolve o aviso para a tela, ou null
/// se nada foi gravado.
Future<String?> mostrarReceberPagamento(BuildContext context, Encomenda encomenda, Map<String, dynamic> pagamento) => showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ReceberDialog(encomenda: encomenda, pagamento: pagamento),
    );

class _ReceberDialog extends StatefulWidget {
  const _ReceberDialog({required this.encomenda, required this.pagamento});

  final Encomenda encomenda;
  final Map<String, dynamic> pagamento;

  @override
  State<_ReceberDialog> createState() => _ReceberDialogState();
}

class _ReceberDialogState extends State<_ReceberDialog> {
  late final num _combinado = parsePtBrNumber(widget.pagamento['valor']) ?? 0;
  late final _valor = TextEditingController(text: formatPtBrMoney(_combinado));
  final _observacao = TextEditingController();
  DateTime _data = DateTime.now();
  String? _forma;
  PickedFileBytes? _comprovante;
  bool _gravando = false;
  String? _erro;

  @override
  void dispose() {
    _valor.dispose();
    _observacao.dispose();
    super.dispose();
  }

  Future<void> _escolherData() async {
    final hoje = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _data, firstDate: DateTime(hoje.year - 1), lastDate: hoje);
    if (d != null && mounted) setState(() => _data = d);
  }

  Future<void> _escolherComprovante() async {
    try {
      final a = await PedidoComprovanteService.escolher();
      if (a != null && mounted) setState(() => _comprovante = a);
    } on ComprovanteInvalido catch (e) {
      if (mounted) setState(() => _erro = e.mensagem);
    }
  }

  Future<void> _confirmar() async {
    if (_gravando) return;
    final valor = centavos(parsePtBrNumber(_valor.text) ?? 0);
    if (valor <= 0) return setState(() => _erro = 'Informe o valor recebido.');
    if (valor > _combinado) {
      return setState(() => _erro = 'Este pagamento é de ${formatPtBrCurrency(_combinado)}. '
          'Se o cliente pagou mais, registre a diferença no próximo pagamento.');
    }
    if (_forma == null) return setState(() => _erro = 'Escolha a forma de pagamento.');
    setState(() {
      _gravando = true;
      _erro = null;
    });
    final e = widget.encomenda;
    try {
      final agora = DateTime.now();
      final hoje = EncomendaContas.diasAte(_data, agora) == 0;
      final confirmou = await EncomendaService.receber(
        e,
        widget.pagamento,
        valor: valor,
        forma: _forma!,
        data: hoje ? agora : DateTime(_data.year, _data.month, _data.day, 12),
        usuarioId: context.read<AppSessionController>().profile?.usuarioId,
        observacao: _observacao.text.trim().isEmpty ? null : _observacao.text.trim(),
      );
      var aviso = '${EncomendaCodigos.pagamentoTipoLabel(widget.pagamento['tipo']?.toString())} recebido: ${formatPtBrCurrency(valor)}.'
          '${confirmou ? ' Encomenda confirmada.' : ''}';
      // O pagamento já está gravado: falha no arquivo só avisa.
      if (_comprovante != null) {
        try {
          await PedidoComprovanteService.enviar(
            pedidoId: e.id,
            empresaId: e.empresaId,
            arquivo: _comprovante!,
            pedidoPagamentoId: (widget.pagamento['pedidopagamentoid'] as num).toInt(),
          );
        } catch (err) {
          debugPrint('Encomenda: comprovante falhou: $err');
          aviso += ' O comprovante não foi enviado: tente de novo pelo botão Comprovantes.';
        }
      }
      if (mounted) Navigator.of(context).pop(aviso);
    } on EncomendaMudou {
      if (mounted) Navigator.of(context).pop(EncomendaMudou.mensagem);
    } catch (err) {
      debugPrint('Encomenda: receber falhou: $err');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = 'Não foi possível registrar o pagamento. Volte e confira a encomenda antes de repetir.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final tipo = EncomendaCodigos.pagamentoTipoLabel(widget.pagamento['tipo']?.toString());
    final valor = centavos(parsePtBrNumber(_valor.text) ?? 0);
    final falta = centavos(_combinado - valor);
    return AlertDialog(
      title: Text('Receber ${tipo.toLowerCase()}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Encomenda nº ${widget.encomenda.id} • ${widget.encomenda.cliente}. Combinado: ${formatPtBrCurrency(_combinado)}.'),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<String>(
                emptySelectionAllowed: true,
                showSelectedIcon: false,
                segments: [
                  for (final f in const [PedidoCodigos.pagamentoPix, PedidoCodigos.pagamentoCartao, PedidoCodigos.pagamentoDinheiro])
                    ButtonSegment(value: f, label: Text(PedidoCodigos.pagamentoLabel(f), maxLines: 1)),
                ],
                selected: {if (_forma != null) _forma!},
                onSelectionChanged: _gravando
                    ? null
                    : (s) => setState(() {
                          _forma = s.firstOrNull;
                          _erro = null;
                        }),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _valor,
                      enabled: !_gravando,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      decoration: const InputDecoration(labelText: 'Valor recebido *', prefixText: 'R\$ '),
                      onChanged: (_) => setState(() => _erro = null),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: CampoDataEncomenda(rotulo: 'Data', texto: formatarDataBr(_data), onTap: _gravando ? null : _escolherData),
                  ),
                ],
              ),
              if (valor > 0 && falta > 0) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Faltam ${formatPtBrCurrency(falta)}: ficam como outro ${tipo.toLowerCase() == 'parcela' ? 'pagamento' : tipo.toLowerCase()} a receber.',
                  style: t.bodySmall?.copyWith(color: corAviso(context), fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _observacao,
                enabled: !_gravando,
                maxLength: 200,
                decoration: const InputDecoration(labelText: 'Observação'),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _gravando ? null : _escolherComprovante,
                  icon: const Icon(Icons.attach_file_rounded),
                  label: Text(_comprovante?.name ?? 'Anexar comprovante', maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _gravando ? null : _confirmar, child: Text(_gravando ? 'Gravando…' : 'Registrar')),
      ],
    );
  }
}
