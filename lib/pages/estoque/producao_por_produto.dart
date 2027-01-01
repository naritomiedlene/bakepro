import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Calcula quanto fazer de [base] para uma quantidade de um produto que a usa
/// (ex.: ganache para 20 macarons). Null = desistiu.
Future<num?> mostrarCalculoPorProduto(BuildContext context, {required EstoqueLinha base}) =>
    showDialog<num>(context: context, builder: (_) => _PorProduto(base: base));

class _PorProduto extends StatefulWidget {
  const _PorProduto({required this.base});

  final EstoqueLinha base;

  @override
  State<_PorProduto> createState() => _PorProdutoState();
}

class _PorProdutoState extends State<_PorProduto> {
  List<UsoDaBase>? _produtos;
  UsoDaBase? _produto;
  String? _erro;
  final _quantidade = TextEditingController();

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _quantidade.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final r = await ProducaoService.produtosDaBase(widget.base.itemId!);
      if (!mounted) return;
      setState(() {
        _produtos = r;
        _produto = r.length == 1 ? r.first : null;
      });
    } catch (e) {
      debugPrint('Produção: produtos da base ${widget.base.id} falharam: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os produtos.');
    }
  }

  num get _total => arredondarQuantidade((_produto?.porUnidade ?? 0) * (parsePtBrNumber(_quantidade.text) ?? 0));

  void _usar() {
    if (_total > 0) Navigator.of(context).pop(_total);
  }

  Widget _corpo() {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final produtos = _produtos ?? const <UsoDaBase>[];
    final base = widget.base;
    if (produtos.isEmpty) return Text('Nenhum produto ativo usa "${base.nome}" na composição.');
    final p = _produto;
    final porUnidade = p?.porUnidade;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchableSelectField<int>(
          options: [for (final x in produtos) SearchableOption(value: x.produtoId, label: x.nome)],
          value: p?.produtoId,
          onChanged: (v) => setState(() => _produto = produtos.where((x) => x.produtoId == v).firstOrNull),
          hint: 'Escolha o produto',
          selectedMaxLines: 2,
          optionMaxLines: 2,
          decoration: const InputDecoration(labelText: 'Produto'),
        ),
        const SizedBox(height: AppSpacing.sm),
        CampoQuantidade(
          controller: _quantidade,
          rotulo: 'Quantos vai fazer',
          unidade: 'un',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.md),
        if (p != null && porUnidade == null)
          Text('Falta a quantidade produzida de "${p.nome}", ou o rendimento ou a quantidade em uma das receitas dele. Complete o cadastro.',
              style: t.bodyMedium?.copyWith(color: cs.error))
        else if (p != null && porUnidade != null) ...[
          Text('Cada unidade usa ${quantidadeCurta(porUnidade, base.unidade)}.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          if (_total > 0)
            Text('Produzir ${quantidadeCurta(_total, base.unidade)}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Calcular pelo produto'),
        content: SizedBox(
          width: 420,
          child: _produtos == null && _erro == null
              ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
              : SingleChildScrollView(
                  child: CarregandoOuErro(carregando: false, erro: _erro, onTentar: _carregar, child: _corpo()),
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
          FilledButton(onPressed: _total > 0 ? _usar : null, child: const Text('Usar quantidade')),
        ],
      );
}
