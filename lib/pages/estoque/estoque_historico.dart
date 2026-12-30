import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr, formatarDataHoraBr;
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Movimentações de [de] ou, sem ele, de todas as [linhas] da tela.
Future<void> mostrarHistoricoEstoque(
  BuildContext context, {
  required int empresaId,
  required List<EstoqueLinha> linhas,
  required bool produtos,
  EstoqueLinha? de,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _HistoricoJanela(empresaId: empresaId, linhas: {for (final l in linhas) l.id: l}, produtos: produtos, de: de),
    );

class _HistoricoJanela extends StatefulWidget {
  const _HistoricoJanela({required this.empresaId, required this.linhas, required this.produtos, this.de});

  final int empresaId;
  final Map<int, EstoqueLinha> linhas;
  final bool produtos;
  final EstoqueLinha? de;

  @override
  State<_HistoricoJanela> createState() => _HistoricoJanelaState();
}

class _HistoricoJanelaState extends State<_HistoricoJanela> {
  DateTime _ate = hojeSemHora();
  late DateTime _de = _ate.subtract(const Duration(days: 30));
  String _tipo = '';
  String _usuario = '';
  List<MovEstoque>? _movs;
  bool _cortado = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final de = _de, ate = _ate;
    setState(() {
      _movs = null;
      _erro = null;
    });
    try {
      final m = await EstoqueService.historico(widget.empresaId, de: de, ate: ate, produtos: widget.produtos, estoqueId: widget.de?.id);
      // Mudou o período enquanto carregava: vale a consulta mais nova.
      if (!mounted || de != _de || ate != _ate) return;
      setState(() {
        _cortado = m.length == EstoqueService.limiteHistorico;
        _movs = [for (final x in m) if (widget.linhas.containsKey(x.estoqueId)) x];
        if (!_movs!.any((x) => x.usuario == _usuario)) _usuario = '';
      });
    } catch (e) {
      debugPrint('Estoque: histórico falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar o histórico.');
    }
  }

  Future<void> _periodo() async {
    final hoje = DateTime.now();
    final p = await showDateRangePicker(
      context: context,
      firstDate: DateTime(hoje.year - 5),
      lastDate: hoje,
      initialDateRange: DateTimeRange(start: _de, end: _ate),
      helpText: 'Período do histórico',
    );
    if (p == null || !mounted) return;
    _de = p.start;
    _ate = p.end;
    await _carregar();
  }

  Widget _mov(MovEstoque m) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final linha = widget.linhas[m.estoqueId]!;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.de == null) Text(linha.nome, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  [
                    EstoqueCodigos.tiposMov[m.tipo] ?? m.tipo,
                    if (m.motivo != null) EstoqueCodigos.motivosPerda[m.motivo] ?? m.motivo!,
                    if (m.pedidoId != null) 'pedido nº ${m.pedidoId}',
                  ].join(' • '),
                  style: t.bodyMedium,
                ),
                if (m.observacao.isNotEmpty) Text(m.observacao, style: leve),
                Text(
                  [formatarDataHoraBr(m.data), if (m.usuario.isNotEmpty) m.usuario, 'lote ${m.loteId}'].join(' • '),
                  style: leve,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (m.tipo != 'L')
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${m.quantidade > 0 ? '+' : ''}${linha.qtd(m.quantidade)}',
                  style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: m.quantidade < 0 ? corAtraso(context) : cs.tertiary),
                ),
                if (m.ehPerda) Text(formatPtBrCurrency(m.valor), style: leve),
                Text('ficou ${formatarQuantidade(m.saldoLote)}', style: leve),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final todos = _movs ?? const <MovEstoque>[];
    final lista = [
      for (final m in todos)
        if ((_tipo.isEmpty || m.tipo == _tipo) && (_usuario.isEmpty || m.usuario == _usuario)) m,
    ];
    final perdas = lista.where((m) => m.ehPerda).fold<num>(0, (s, m) => s + m.valor);
    final periodo = CampoDataEncomenda(rotulo: 'Período', texto: '${formatarDataBr(_de)} a ${formatarDataBr(_ate)}', onTap: _periodo);
    final tipo = SearchableSelectField<String>(
      options: [
        const SearchableOption(value: '', label: 'Todos'),
        for (final e in EstoqueCodigos.tiposMov.entries) SearchableOption(value: e.key, label: e.value),
      ],
      value: _tipo,
      onChanged: (v) => setState(() => _tipo = v),
      searchThreshold: 20,
      decoration: const InputDecoration(labelText: 'Tipo'),
    );
    final usuario = SearchableSelectField<String>(
      options: [
        const SearchableOption(value: '', label: 'Todos'),
        for (final u in {for (final m in todos) if (m.usuario.isNotEmpty) m.usuario}.toList()..sort()) SearchableOption(value: u, label: u),
      ],
      value: _usuario,
      onChanged: (v) => setState(() => _usuario = v),
      decoration: const InputDecoration(labelText: 'Usuário'),
    );
    const espaco = SizedBox(width: AppSpacing.sm, height: AppSpacing.sm);
    return JanelaEstoque(
      titulo: 'Histórico',
      subtitulo: widget.de?.nome ?? (widget.produtos ? 'Todos os produtos' : 'Todos os itens e bases'),
      corpo: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (telaEstreita(context)) ...[
            periodo,
            espaco,
            Row(children: [Expanded(child: tipo), espaco, Expanded(child: usuario)]),
          ] else
            Row(children: [Expanded(flex: 3, child: periodo), espaco, Expanded(flex: 2, child: tipo), espaco, Expanded(flex: 2, child: usuario)]),
          espaco,
          if (_cortado) ...[
            const AvisoEncomenda(
              'Só as ${EstoqueService.limiteHistorico} movimentações mais recentes aparecem, e o total de perdas é só delas. Escolha um período menor.',
            ),
            espaco,
          ],
          if (perdas > 0) Text('Perdas: ${formatPtBrCurrency(perdas)}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          Expanded(
            child: CarregandoOuErro(
              carregando: _movs == null && _erro == null,
              erro: _erro,
              onTentar: _carregar,
              child: lista.isEmpty
                  ? const Center(child: Text('Nenhuma movimentação neste filtro.'))
                  : ListView.separated(
                      itemCount: lista.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) => _mov(lista[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
