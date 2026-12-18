import 'package:bakepro/pages/pedidos/autorizacao_admin.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Dados informados ao cancelar um pedido (ou ao registrar o reembolso).
class PedidoCancelamento {
  const PedidoCancelamento({required this.motivo, this.valorReembolso, this.dataReembolso});

  /// Vazio quando só registra o reembolso de um pedido já cancelado.
  final String motivo;

  /// Só no pedido já pago (null = reembolso ainda não feito).
  final double? valorReembolso;
  final DateTime? dataReembolso;
}

/// Cancela: pergunta o motivo e, se o pedido já foi pago, se o reembolso já
/// foi feito (valor e data). Sem reembolso, o pedido fica com "reembolso
/// pendente" e pode ser registrado depois em [mostrarRegistrarReembolso].
Future<PedidoCancelamento?> mostrarCancelarPedido(
  BuildContext context, {
  required int pedidoId,
  required String? status,
  String? tipo,
  int? empresaId,
  required double totalPedido,
  bool aReceber = false,
}) =>
    showDialog<PedidoCancelamento>(
      context: context,
      builder: (_) => _CancelarPedidoDialog(
        pedidoId: pedidoId,
        status: status,
        tipo: tipo,
        empresaId: empresaId,
        aReceber: aReceber,
        totalPedido: totalPedido,
        soReembolso: false,
      ),
    );

/// Pedido pago já cancelado: registra o valor e a data do reembolso feito.
Future<PedidoCancelamento?> mostrarRegistrarReembolso(
  BuildContext context, {
  required int pedidoId,
  required double totalPedido,
}) =>
    showDialog<PedidoCancelamento>(
      context: context,
      builder: (_) => _CancelarPedidoDialog(pedidoId: pedidoId, status: null, totalPedido: totalPedido, soReembolso: true),
    );

class _CancelarPedidoDialog extends StatefulWidget {
  const _CancelarPedidoDialog({
    required this.pedidoId,
    required this.status,
    this.tipo,
    this.empresaId,
    required this.totalPedido,
    required this.soReembolso,
    this.aReceber = false,
  });

  /// Pagar depois ainda não recebido: não há reembolso a fazer.
  final bool aReceber;

  final int pedidoId;
  final String? status;

  /// Tipo do pedido: Delivery não tem reembolso pelo BakePro (quem devolve é o app)
  /// e o cancelamento precisa da senha de um administrador.
  final String? tipo;

  /// Empresa do pedido: o administrador que autoriza tem de ser dela (ou o geral).
  final int? empresaId;
  final double totalPedido;
  final bool soReembolso;

  @override
  State<_CancelarPedidoDialog> createState() => _CancelarPedidoDialogState();
}

class _CancelarPedidoDialogState extends State<_CancelarPedidoDialog> {
  final _motivo = TextEditingController();
  late final TextEditingController _valor = TextEditingController(text: formatPtBrMoney(widget.totalPedido));
  DateTime _dataReembolso = DateTime.now();
  String? _erro;

  /// Ao cancelar um pedido pago: o reembolso já foi feito agora?
  bool _reembolsoFeito = false;

  bool get _pago => widget.soReembolso || PedidoCodigos.cancelaComReembolso(widget.status, tipo: widget.tipo, aReceber: widget.aReceber);

  /// Cancelar pedido de app (Delivery) exige e-mail e senha de um administrador.
  bool get _pedeAutorizacao => !widget.soReembolso && widget.tipo == PedidoCodigos.tipoDelivery;
  final _adminEmail = TextEditingController();
  final _adminSenha = TextEditingController();
  bool _conferindo = false;

  bool get _pedeReembolso => widget.soReembolso || (_pago && _reembolsoFeito);

  @override
  void dispose() {
    _motivo.dispose();
    _valor.dispose();
    _adminEmail.dispose();
    _adminSenha.dispose();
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

  Future<void> _confirmar() async {
    if (_conferindo) return;
    var motivo = _motivo.text.trim();
    if (!widget.soReembolso && motivo.isEmpty) return setState(() => _erro = 'Informe o motivo do cancelamento.');
    if (_pedeAutorizacao) {
      setState(() {
        _conferindo = true;
        _erro = null;
      });
      String admin;
      try {
        admin = await conferirAdministrador(email: _adminEmail.text, senha: _adminSenha.text, empresaId: widget.empresaId);
      } on AutorizacaoAdminException catch (e) {
        if (mounted) {
          setState(() {
            _conferindo = false;
            _erro = e.mensagem;
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() => _conferindo = false);
      // Registra quem autorizou junto do motivo (limite da coluna: 300).
      final sufixo = ' (autorizado por $admin)';
      motivo = (motivo.length + sufixo.length > 300 ? motivo.substring(0, 300 - sufixo.length) : motivo) + sufixo;
    }
    double? valor;
    if (_pedeReembolso) {
      valor = parsePtBrNumber(_valor.text);
      if (valor == null || valor < 0) return setState(() => _erro = 'Informe o valor reembolsado.');
      if (valor > widget.totalPedido + 0.001) {
        return setState(() => _erro = 'O reembolso não pode passar do total do pedido (${formatPtBrCurrency(widget.totalPedido)}).');
      }
    }
    Navigator.of(context).pop(PedidoCancelamento(
      motivo: motivo,
      valorReembolso: valor,
      dataReembolso: _pedeReembolso ? _dataReembolso : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final String titulo;
    final String texto;
    if (widget.soReembolso) {
      titulo = 'Registrar reembolso';
      texto = 'Informe o valor devolvido ao cliente do pedido nº ${widget.pedidoId} e a data do reembolso.';
    } else if (_pago) {
      titulo = 'Cancelar pedido pago?';
      texto = 'O pedido nº ${widget.pedidoId} já foi pago: o cliente deve ser reembolsado. '
          'Se o reembolso ainda não foi feito, o pedido fica com "reembolso pendente" para registrar depois.';
    } else {
      titulo = 'Cancelar pedido?';
      texto = 'O pedido nº ${widget.pedidoId} passa para "Cancelado" e fica só para consulta (pode ser reativado depois).';
    }
    return AlertDialog(
      title: Text(titulo),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(texto, style: t.bodyMedium),
              const SizedBox(height: AppSpacing.md),
              if (!widget.soReembolso)
                TextField(
                  controller: _motivo,
                  autofocus: true,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Motivo *'),
                  onChanged: (_) => setState(() => _erro = null),
                ),
              if (_pedeAutorizacao) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Pedido de aplicativo: o cancelamento precisa ser autorizado por um administrador da empresa.',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.sm),
                CamposAutorizacaoAdmin(
                  email: _adminEmail,
                  senha: _adminSenha,
                  habilitado: !_conferindo,
                  onMudou: () => setState(() => _erro = null),
                  onEnviar: _confirmar,
                ),
              ],
              if (_pago && !widget.soReembolso)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Reembolso já realizado'),
                  value: _reembolsoFeito,
                  onChanged: (v) => setState(() {
                    _reembolsoFeito = v;
                    _erro = null;
                  }),
                ),
              if (_pedeReembolso) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _valor,
                        autofocus: widget.soReembolso,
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
        widget.soReembolso
            ? FilledButton(onPressed: _confirmar, child: const Text('Registrar reembolso'))
            : FilledButton(
                onPressed: _conferindo ? null : _confirmar,
                style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
                child: Text(_conferindo ? 'Conferindo…' : 'Cancelar pedido'),
              ),
      ],
    );
  }
}
