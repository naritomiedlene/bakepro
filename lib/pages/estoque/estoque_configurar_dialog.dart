import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Validade, conservação, mínimo e segurança. true = salvou.
Future<bool> mostrarConfigurarEstoque(BuildContext context, EstoqueLinha linha) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _ConfigurarDialog(linha)) ?? false;

class _ConfigurarDialog extends StatefulWidget {
  const _ConfigurarDialog(this.linha);

  final EstoqueLinha linha;

  @override
  State<_ConfigurarDialog> createState() => _ConfigurarDialogState();
}

class _ConfigurarDialogState extends State<_ConfigurarDialog> {
  late bool _controla = widget.linha.controlaValidade;
  late String _conservacao = widget.linha.conservacao;
  late final _dias = {
    for (final c in EstoqueCodigos.conservacoes.keys) c: TextEditingController(text: '${widget.linha.dias[c] ?? ''}'),
  };
  late final _minimo = TextEditingController(text: formatarQuantidade(widget.linha.minimo));
  late final _seguranca = TextEditingController(text: formatarQuantidade(widget.linha.seguranca));
  bool _gravando = false;
  String? _erro;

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
      if (mounted) Navigator.of(context).pop(true);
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
                onChanged: _gravando ? null : (v) => setState(() => _conservacao = v),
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
                  'Prazo de validade depois de pronto, em cada conservação. Preencha só as que você usa.',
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
