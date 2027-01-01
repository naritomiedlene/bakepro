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
  final dias = await showDialog<Map<String, int?>>(context: context, barrierDismissible: false, builder: (_) => _ConfigurarDialog([linha]));
  if (dias == null) return false;
  if (context.mounted && dias.isNotEmpty) await oferecerAtualizarValidades(context, empresaId: empresaId, linhas: [linha], dias: dias);
  return true;
}

/// A mesma configuração para todos os produtos ([linhas]) de uma categoria. true = salvou.
Future<bool> mostrarConfigurarCategoria(
  BuildContext context, {
  required int empresaId,
  required String categoria,
  required List<EstoqueLinha> linhas,
}) async {
  final dias = await showDialog<Map<String, int?>>(
      context: context, barrierDismissible: false, builder: (_) => _ConfigurarDialog(linhas, categoria: categoria));
  if (dias == null) return false;
  if (context.mounted && dias.isNotEmpty) await oferecerAtualizarValidades(context, empresaId: empresaId, linhas: linhas, dias: dias);
  return true;
}

class _ConfigurarDialog extends StatefulWidget {
  const _ConfigurarDialog(this.linhas, {this.categoria});

  final List<EstoqueLinha> linhas;

  /// Preenchida = vale para todos os produtos dela ([linhas]).
  final String? categoria;

  @override
  State<_ConfigurarDialog> createState() => _ConfigurarDialogState();
}

class _ConfigurarDialogState extends State<_ConfigurarDialog> {
  EstoqueLinha get _linha => widget.linhas.first;
  bool get _varios => widget.categoria != null;

  /// O valor de todos; null = há diferentes.
  T? _comum<T>(T? Function(EstoqueLinha e) valor) =>
      widget.linhas.every((e) => valor(e) == valor(_linha)) ? valor(_linha) : null;

  /// "Hoje: 5, 7 ou vazio", quando os produtos têm valores diferentes.
  String? _hoje(String Function(EstoqueLinha e) valor) {
    final valores = {for (final e in widget.linhas) valor(e)};
    if (valores.length < 2) return null;
    final lista = valores.where((v) => v.isNotEmpty).toList()..sort((a, b) => a.length != b.length ? a.length.compareTo(b.length) : a.compareTo(b));
    return 'Hoje: ${lista.join(', ')}${valores.contains('') ? ' ou vazio' : ''}';
  }

  late final _quantidadesIguais = _comum((e) => '${e.minimo} ${e.seguranca}') != null;
  late final _validadeIgual = _comum((e) => '${e.controlaValidade} ${e.conservacao} ${e.dias}') != null;

  /// Na categoria, o que hoje é diferente entre os produtos só muda se o usuário ligar.
  late bool _mudarQuantidades = _quantidadesIguais;
  late bool _mudarValidade = _validadeIgual;

  late bool _controla = _comum((e) => e.controlaValidade) ?? true;
  late String _escolhida = _comum((e) => e.conservacao) ?? _linha.conservacao;

  /// O usuário mexeu na conservação padrão: não acompanha mais os prazos.
  bool _manual = false;
  late final _dias = {
    for (final c in EstoqueCodigos.conservacoes.keys) c: TextEditingController(text: '${_comum((e) => e.dias[c]) ?? ''}'),
  };
  late final _minimo = _campo(_comum((e) => e.minimo));
  late final _seguranca = _campo(_comum((e) => e.seguranca));
  bool _gravando = false;
  String? _erro;

  static TextEditingController _campo(num? v) => TextEditingController(text: v == null ? '' : formatarQuantidade(v));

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
    if (_mudarValidade && dias.values.contains(0)) return setState(() => _erro = 'O prazo precisa ser de pelo menos 1 dia. Deixe vazio se não usar.');
    if (_mudarValidade && _controla && _comPrazo.isNotEmpty && !_comPrazo.contains(_conservacao)) {
      return setState(() => _erro = 'A conservação padrão é ${EstoqueCodigos.conservacoes[_conservacao]}, mas o prazo dela está vazio. '
          'Preencha o prazo ou escolha outra conservação.');
    }
    if (_varios && _mudarQuantidades && (_minimo.text.trim().isEmpty || _seguranca.text.trim().isEmpty)) {
      return setState(() => _erro = 'Preencha o estoque mínimo e a segurança. Use 0 para não ter.');
    }
    num? ler(TextEditingController c) => c.text.trim().isEmpty ? 0 : parsePtBrNumber(c.text);
    final minimo = ler(_minimo), seguranca = ler(_seguranca);
    if (minimo == null || seguranca == null) return setState(() => _erro = 'Informe quantidades válidas.');
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoqueService.configurar(
        [for (final e in widget.linhas) e.id],
        validade: _mudarValidade ? (controla: _controla, conservacao: _conservacao, dias: dias) : null,
        quantidades: _mudarQuantidades ? (minimo: minimo, seguranca: seguranca) : null,
      );
      if (mounted) Navigator.of(context).pop(_mudarValidade && _controla ? dias : const <String, int?>{});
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
        decoration: InputDecoration(labelText: EstoqueCodigos.conservacoes[c], suffixText: 'dias', helperText: _hoje((e) => '${e.dias[c] ?? ''}'), helperMaxLines: 2),
      );

  /// Liga uma parte da configuração da categoria.
  Widget _parte(String titulo, {required bool valor, required bool iguais, required ValueChanged<bool> onChanged}) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: valor,
        onChanged: _gravando
            ? null
            : (v) => setState(() {
                  onChanged(v);
                  _erro = null;
                }),
        title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: iguais
            ? null
            : Text(valor ? 'Todos vão ficar iguais. O que for diferente hoje será trocado.' : 'Hoje é diferente entre os produtos e não será alterado. Ligue para deixar todos iguais.'),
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
              Text(widget.categoria ?? _linha.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
              if (_varios) ...[
                const SizedBox(height: 2),
                Text(
                  'Vale para ${widget.linhas.length == 1 ? '1 produto' : '${widget.linhas.length} produtos'}: ${widget.linhas.map((e) => e.nome).join(', ')}.',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.sm),
                _parte('Estoque mínimo e segurança', valor: _mudarQuantidades, iguais: _quantidadesIguais, onChanged: (v) => _mudarQuantidades = v),
              ] else
                const SizedBox(height: AppSpacing.md),
              if (_mudarQuantidades) Row(children: [
                Expanded(child: CampoQuantidade(controller: _minimo, rotulo: _varios ? 'Mínimo de cada' : 'Estoque mínimo', unidade: _linha.unidade, enabled: !_gravando, ajuda: _hoje((e) => formatarQuantidade(e.minimo)))),
                espaco,
                Expanded(child: CampoQuantidade(controller: _seguranca, rotulo: 'Segurança', unidade: _linha.unidade, enabled: !_gravando, ajuda: _hoje((e) => formatarQuantidade(e.seguranca)))),
              ]),
              const SizedBox(height: AppSpacing.md),
              if (_varios)
                _parte('Conservação e validade', valor: _mudarValidade, iguais: _validadeIgual, onChanged: (v) => _mudarValidade = v),
              if (_mudarValidade) SearchableSelectField<String>(
                options: [for (final c in EstoqueCodigos.conservacoes.entries) SearchableOption(value: c.key, label: c.value)],
                value: _conservacao,
                onChanged: _gravando ? null : (v) => setState(() {
                          _escolhida = v;
                          _manual = true;
                          _erro = null;
                        }),
                decoration: InputDecoration(labelText: 'Conservação padrão', helperText: _hoje((e) => EstoqueCodigos.conservacoes[e.conservacao]!), helperMaxLines: 2),
              ),
              if (_mudarValidade) SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _controla,
                onChanged: _gravando ? null : (v) => setState(() => _controla = v),
                title: const Text('Controla validade'),
              ),
              if (_mudarValidade && _controla) ...[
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
        FilledButton(
          onPressed: _gravando || (!_mudarQuantidades && !_mudarValidade) ? null : _salvar,
          child: Text(_gravando ? 'Gravando…' : _varios ? 'Salvar em todos' : 'Salvar'),
        ),
      ],
    );
  }
}
