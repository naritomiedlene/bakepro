import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/estoque/estoque_validade_lotes.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Validade, conservação, mínimo e segurança; depois, a validade dos lotes que já existem. true = salvou.
Future<bool> mostrarConfigurarEstoque(BuildContext context, {required int empresaId, required EstoqueLinha linha}) async {
  // Os prazos salvos; vazio = não controla validade.
  final dias = await showDialog<Map<String, int?>>(context: context, barrierDismissible: false, builder: (_) => _ConfigurarDialog(linha));
  if (dias == null) return false;
  if (context.mounted && dias.isNotEmpty) await oferecerAtualizarValidades(context, empresaId: empresaId, linha: linha, dias: dias);
  return true;
}

class _ConfigurarDialog extends StatefulWidget {
  const _ConfigurarDialog(this.linha);

  final EstoqueLinha linha;

  @override
  State<_ConfigurarDialog> createState() => _ConfigurarDialogState();
}

class _ConfigurarDialogState extends State<_ConfigurarDialog> {
  late bool _controla = widget.linha.controlaValidade;
  late String _escolhida = widget.linha.conservacao;

  /// O usuário mexeu na conservação padrão: não acompanha mais os prazos.
  bool _manual = false;
  late final _dias = {
    for (final c in EstoqueCodigos.conservacoes.keys) c: TextEditingController(text: '${widget.linha.dias[c] ?? ''}'),
  };
  late final _minimo = TextEditingController(text: formatarQuantidade(widget.linha.minimo));
  late final _seguranca = TextEditingController(text: formatarQuantidade(widget.linha.seguranca));
  bool _gravando = false;
  String? _erro;

  List<String> get _comPrazo => [for (final d in _dias.entries) if (d.value.text.trim().isNotEmpty) d.key];

  /// Com um prazo só, a conservação padrão é a dele.
  String get _conservacao => !_manual && _controla && _comPrazo.length == 1 ? _comPrazo.single : _escolhida;

  @override
  void dispose() {
    for (final c in [..._dias.values, _minimo, _seguranca]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _salvar() async {
    final dias = {for (final d in _dias.entries) d.key: int.tryParse(d.value.text.trim())};
    if (dias.values.contains(0)) return setState(() => _erro = 'O prazo precisa ser de pelo menos 1 dia. Deixe vazio se não usar.');
    if (_controla && _comPrazo.isNotEmpty && !_comPrazo.contains(_conservacao)) {
      return setState(() => _erro = 'A conservação padrão é ${EstoqueCodigos.conservacoes[_conservacao]}, mas o prazo dela está vazio. '
          'Preencha o prazo ou escolha outra conservação.');
    }
    num? ler(TextEditingController c) => c.text.trim().isEmpty ? 0 : parsePtBrNumber(c.text);
    final minimo = ler(_minimo), seguranca = ler(_seguranca);
    if (minimo == null || seguranca == null) return setState(() => _erro = 'Informe quantidades válidas.');
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoqueService.configurar(widget.linha.id,
          controlaValidade: _controla, conservacao: _conservacao, dias: dias, minimo: minimo, seguranca: seguranca);
      if (mounted) Navigator.of(context).pop(_controla ? dias : const <String, int?>{});
    } catch (e) {
      debugPrint('Estoque: configurar falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.mensagem(e, 'Não foi possível salvar.');
      });
    }
  }

  Widget _prazo(String c) => TextField(
        controller: _dias[c],
        enabled: !_gravando,
        onChanged: (_) => setState(() => _erro = null),
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
        decoration: InputDecoration(labelText: EstoqueCodigos.conservacoes[c], suffixText: 'dias'),
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    const espaco = SizedBox(width: AppSpacing.sm, height: AppSpacing.sm);
    return AlertDialog(
      title: const Text('Configurar estoque'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.linha.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
              const SizedBox(height: AppSpacing.md),
              Row(children: [
                Expanded(child: CampoQuantidade(controller: _minimo, rotulo: 'Estoque mínimo', unidade: widget.linha.unidade, enabled: !_gravando)),
                espaco,
                Expanded(child: CampoQuantidade(controller: _seguranca, rotulo: 'Segurança', unidade: widget.linha.unidade, enabled: !_gravando)),
              ]),
              const SizedBox(height: AppSpacing.md),
              SearchableSelectField<String>(
                options: [for (final c in EstoqueCodigos.conservacoes.entries) SearchableOption(value: c.key, label: c.value)],
                value: _conservacao,
                onChanged: _gravando ? null : (v) => setState(() {
                          _escolhida = v;
                          _manual = true;
                          _erro = null;
                        }),
                decoration: const InputDecoration(labelText: 'Conservação padrão'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _controla,
                onChanged: _gravando ? null : (v) => setState(() => _controla = v),
                title: const Text('Controla validade'),
              ),
              if (_controla) ...[
                Text(
                  'Prazo de validade depois de pronto, em cada conservação. Preencha só as que você usa. Com um prazo só, a conservação padrão é a dele. Se houver lotes com outra validade, você escolhe ao salvar se eles mudam.',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(children: [Expanded(child: _prazo('A')), espaco, Expanded(child: _prazo('D'))]),
                espaco,
                Row(children: [Expanded(child: _prazo('G')), espaco, Expanded(child: _prazo('F'))]),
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
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _gravando ? null : _salvar, child: Text(_gravando ? 'Gravando…' : 'Salvar')),
      ],
    );
  }
}
