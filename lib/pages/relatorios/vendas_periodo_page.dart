import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

enum VendasRelatorio { faturamento, doces }

enum _Periodo {
  hoje('Hoje'),
  seteDias('Últimos 7 dias'),
  esteMes('Este mês'),
  mesPassado('Mês passado');

  const _Periodo(this.rotulo);
  final String rotulo;
}

/// Relatórios de vendas por período (Faturamento e Doces vendidos): mesmo
/// filtro de datas, resultado na tela e PDF.
class VendasPeriodoPage extends StatefulWidget {
  const VendasPeriodoPage({super.key, required this.relatorio});

  final VendasRelatorio relatorio;

  @override
  State<VendasPeriodoPage> createState() => _VendasPeriodoPageState();
}

class _VendasPeriodoPageState extends State<VendasPeriodoPage> {
  /// Atalho escolhido; null = datas escolhidas nos botões De/Até.
  _Periodo? _periodo;
  VendasBaseData _base = VendasBaseData.pedido;
  late DateTime _de;
  late DateTime _ate;

  bool _carregando = true;
  String? _erro;
  FaturamentoDados? _faturamento;
  DocesVendidosDados? _doces;

  /// Número da última consulta: resposta atrasada de filtro antigo é ignorada.
  int _consulta = 0;

  bool get _ehFaturamento => widget.relatorio == VendasRelatorio.faturamento;
  String get _titulo => _ehFaturamento ? 'Faturamento' : 'Doces vendidos';
  VendasFiltro get _filtro => VendasFiltro(de: _de, ate: _ate, base: _base);

  @override
  void initState() {
    super.initState();
    _aplicarPeriodo(_Periodo.esteMes);
    WidgetsBinding.instance.addPostFrameCallback((_) => _carregar());
  }

  void _aplicarPeriodo(_Periodo p) {
    final agora = DateTime.now();
    final hoje = DateTime(agora.year, agora.month, agora.day);
    _periodo = p;
    switch (p) {
      case _Periodo.hoje:
        _de = _ate = hoje;
      case _Periodo.seteDias:
        _de = DateTime(hoje.year, hoje.month, hoje.day - 6);
        _ate = hoje;
      case _Periodo.esteMes:
        // Mês inteiro: pela data da entrega, há pedidos com data futura.
        _de = DateTime(hoje.year, hoje.month);
        _ate = DateTime(hoje.year, hoje.month + 1, 0);
      case _Periodo.mesPassado:
        _de = DateTime(hoje.year, hoje.month - 1);
        _ate = DateTime(hoje.year, hoje.month, 0);
    }
  }

  /// Abre o pedido; na volta atualiza sem fechar as listas abertas.
  Future<void> _abrirPedido(int id) async {
    await context.push('/pedidos/$id');
    await _carregar(silencioso: true);
  }

  /// [silencioso]: mantém o resultado na tela enquanto atualiza.
  Future<void> _carregar({bool silencioso = false}) async {
    if (!mounted) return;
    final consulta = ++_consulta;
    final empresaId = context.read<AppSessionController>().empresaId;
    final filtro = _filtro;
    setState(() {
      _carregando = !silencioso;
      _erro = null;
    });
    try {
      final f = _ehFaturamento ? await VendasReport.carregarFaturamento(filtro, empresaId) : null;
      final d = _ehFaturamento ? null : await VendasReport.carregarDoces(filtro, empresaId);
      if (!mounted || consulta != _consulta) return;
      setState(() {
        _faturamento = f;
        _doces = d;
        _carregando = false;
      });
    } catch (e) {
      debugPrint('VendasPeriodoPage: carregar falhou: $e');
      if (!mounted || consulta != _consulta) return;
      setState(() {
        _erro = 'Não foi possível carregar o relatório.';
        _carregando = false;
      });
    }
  }

  void _mudar(VoidCallback mudanca) {
    setState(mudanca);
    _carregar();
  }

  Future<void> _escolherData({required bool inicio}) async {
    final agora = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: inicio ? _de : _ate,
      firstDate: DateTime(2020),
      lastDate: DateTime(agora.year + 2, 12, 31),
      helpText: inicio ? 'Data inicial' : 'Data final',
    );
    if (d == null || !mounted) return;
    _mudar(() {
      _periodo = null;
      if (inicio) {
        _de = d;
        if (_ate.isBefore(d)) _ate = d;
      } else {
        _ate = d;
        if (_de.isAfter(d)) _de = d;
      }
    });
  }

  Future<void> _pdf() async {
    final empresa = context.read<AppSessionController>().empresaLabel;
    final filtro = _filtro;
    final f = _faturamento;
    final d = _doces;
    await showPdfPreviewDialog(
      context,
      titulo: _titulo,
      arquivo: _ehFaturamento ? 'faturamento' : 'doces_vendidos',
      build: (format) => f != null
          ? VendasReport.pdfFaturamento(format: format, empresa: empresa, filtro: filtro, dados: f)
          : VendasReport.pdfDoces(format: format, empresa: empresa, filtro: filtro, dados: d!),
    );
  }

  bool get _temDados => !_carregando && _erro == null && ((_faturamento?.total.pedidos ?? 0) > 0 || (_doces?.pedidos ?? 0) > 0);

  List<Widget> _filtros(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          for (final p in _Periodo.values)
            ChoiceChip(
              label: Text(p.rotulo),
              selected: _periodo == p,
              onSelected: (_) => _mudar(() => _aplicarPeriodo(p)),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          OutlinedButton.icon(
            onPressed: () => _escolherData(inicio: true),
            icon: const Icon(Icons.calendar_today_rounded, size: 16),
            label: Text('De ${formatarDataBr(_de)}'),
          ),
          OutlinedButton.icon(
            onPressed: () => _escolherData(inicio: false),
            icon: const Icon(Icons.calendar_today_rounded, size: 16),
            label: Text('Até ${formatarDataBr(_ate)}'),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Contar pela:', style: theme.textTheme.bodySmall),
          for (final b in VendasBaseData.values)
            ChoiceChip(
              label: Text(b.rotulo),
              selected: _base == b,
              onSelected: (_) => _mudar(() => _base = b),
            ),
        ],
      ),
      if (_base == VendasBaseData.entrega)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text('Pedidos sem data de entrega não aparecem.', style: theme.textTheme.bodySmall),
        ),
      const SizedBox(height: AppSpacing.md),
    ];
  }

  String _pedidos(int n) => n == 1 ? '1 pedido' : '$n pedidos';

  List<_LinhaPedido> _pedidosDoGrupo(VendasGrupo g) => [for (final (p, v) in g.lista) _LinhaPedido(p, formatPtBrCurrency(v))];

  List<_LinhaPedido> _pedidosDoItem(VendasItem i) =>
      [for (final e in i.porPedido.entries) _LinhaPedido(e.key, VendasReport.qtd(e.value))];

  List<Widget> _corpoFaturamento(FaturamentoDados d) {
    final total = d.total;
    _Linha linha(VendasGrupo g) => _Linha(
          g.rotulo,
          '${_pedidos(g.pedidos)} • ${VendasReport.percentual(g.total, total.total)}',
          formatPtBrCurrency(g.total),
          _pedidosDoGrupo(g),
        );
    return [
      if (total.pedidos == 0)
        const _Vazio()
      else ...[
        _Resumo([
          ('Faturamento', formatPtBrCurrency(total.total)),
          ('Pedidos', '${total.pedidos}'),
          ('Ticket médio', formatPtBrCurrency(d.ticketMedio)),
          ('Kits', formatPtBrCurrency(total.kits)),
          ('Frete', formatPtBrCurrency(total.frete)),
        ]),
        _Secao('Por canal de venda', [for (final g in d.porCanal) linha(g)], onAbrir: _abrirPedido),
        _Secao('Por forma de pagamento', [for (final g in d.porPagamento) linha(g)], onAbrir: _abrirPedido),
        _Secao(d.porMes ? 'Por mês' : 'Por dia', [for (final g in d.porData) linha(g)], onAbrir: _abrirPedido),
      ],
      if (d.aguardandoPagamento.pedidos + d.cancelados.pedidos > 0)
        _Secao('Fora do faturamento', [
          for (final g in [d.aguardandoPagamento, d.cancelados])
            if (g.pedidos > 0) _Linha(g.rotulo, _pedidos(g.pedidos), formatPtBrCurrency(g.total), _pedidosDoGrupo(g)),
        ], onAbrir: _abrirPedido),
      const _Nota(VendasReport.notaFaturamento),
    ];
  }

  List<Widget> _corpoDoces(DocesVendidosDados d) {
    return [
      if (d.pedidos == 0)
        const _Vazio()
      else ...[
        _Resumo([
          ('Doces vendidos', VendasReport.qtd(d.totalDoces)),
          ('Kits vendidos', VendasReport.qtd(d.totalKits)),
          ('Pedidos', '${d.pedidos}'),
        ]),
        for (final e in d.porCategoria.entries)
          _Secao(
            e.key,
            [
              for (final i in e.value)
                _Linha(
                  i.nome,
                  '${VendasReport.percentual(i.quantidade, d.totalDoces)} • ${_pedidos(i.porPedido.length)}',
                  VendasReport.qtd(i.quantidade),
                  _pedidosDoItem(i),
                ),
            ],
            onAbrir: _abrirPedido,
            total: VendasReport.qtd(e.value.fold<num>(0, (s, i) => s + i.quantidade)),
          ),
        _Secao(
          'Kits vendidos',
          [
            for (final k in d.kits)
              _Linha(
                k.nome,
                '${formatPtBrCurrency(k.valor)} • ${_pedidos(k.porPedido.length)}',
                VendasReport.qtd(k.quantidade),
                _pedidosDoItem(k),
              ),
          ],
          onAbrir: _abrirPedido,
          total: VendasReport.qtd(d.totalKits),
        ),
      ],
      if (d.kitsSemProduto.isNotEmpty) _Nota('Kits sem produtos no cadastro (não contam doces): ${d.kitsSemProduto.join(', ')}.'),
      const _Nota(VendasReport.notaDoces),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = _faturamento;
    final d = _doces;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => context.canPop() ? context.pop() : null,
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Voltar',
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _temDados ? _pdf : null,
                  icon: const Icon(Icons.picture_as_pdf_rounded),
                  label: const Text('Gerar PDF'),
                ),
              ],
            ),
            Text(_titulo, style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  ..._filtros(context),
                  if (_carregando)
                    const Padding(padding: AppSpacing.paddingXl, child: Center(child: CircularProgressIndicator()))
                  else if (_erro != null)
                    Padding(
                      padding: AppSpacing.paddingLg,
                      child: Column(
                        children: [
                          Text(_erro!, textAlign: TextAlign.center),
                          TextButton(onPressed: _carregar, child: const Text('Tentar de novo')),
                        ],
                      ),
                    )
                  else if (f != null)
                    ..._corpoFaturamento(f)
                  else if (d != null)
                    ..._corpoDoces(d),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Vazio extends StatelessWidget {
  const _Vazio();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: AppSpacing.paddingLg,
        child: Center(child: Text('Nenhum pedido pago no período.', textAlign: TextAlign.center)),
      );
}

class _Nota extends StatelessWidget {
  const _Nota(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Text(texto, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}

/// Cartões com os números principais; o primeiro em destaque.
class _Resumo extends StatelessWidget {
  const _Resumo(this.valores);
  final List<(String, String)> valores;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final (i, (rotulo, valor)) in valores.indexed)
            Container(
              constraints: const BoxConstraints(minWidth: 130),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
              decoration: BoxDecoration(
                color: i == 0 ? cs.primaryContainer : null,
                border: Border.all(color: i == 0 ? cs.primary : cs.outlineVariant),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(rotulo, style: theme.textTheme.bodySmall?.copyWith(color: i == 0 ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Text(
                    valor,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: i == 0 ? cs.onPrimaryContainer : null),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Linha {
  const _Linha(this.rotulo, this.detalhe, this.valor, this.pedidos);
  final String rotulo;
  final String detalhe;
  final String valor;
  final List<_LinhaPedido> pedidos;
}

/// Pedido dentro de uma linha aberta: [valor] é a parte dele no total.
class _LinhaPedido {
  const _LinhaPedido(this.pedido, this.valor);
  final VendasPedido pedido;
  final String valor;
}

/// Cartão com título e linhas "nome / detalhe ... valor"; cada linha abre a
/// lista dos seus pedidos.
class _Secao extends StatelessWidget {
  const _Secao(this.titulo, this.linhas, {this.total, required this.onAbrir});
  final String titulo;
  final List<_Linha> linhas;
  final String? total;
  final ValueChanged<int> onAbrir;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tituloStyle = theme.textTheme.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700);
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(titulo, style: tituloStyle)),
                if (total != null) Text(total!, style: tituloStyle),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final (i, l) in linhas.indexed) ...[
              Divider(height: 1, color: cs.outlineVariant),
              _LinhaExpansivel(key: ValueKey('$i ${l.rotulo}'), linha: l, onAbrir: onAbrir),
            ],
          ],
        ),
      ),
    );
  }
}

class _LinhaExpansivel extends StatefulWidget {
  const _LinhaExpansivel({super.key, required this.linha, required this.onAbrir});
  final _Linha linha;
  final ValueChanged<int> onAbrir;

  @override
  State<_LinhaExpansivel> createState() => _LinhaExpansivelState();
}

class _LinhaExpansivelState extends State<_LinhaExpansivel> {
  bool _aberta = false;

  Widget _pedido(BuildContext context, _LinhaPedido lp) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = lp.pedido;
    return InkWell(
      onTap: () => widget.onAbrir(p.id),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Nº ${p.id}${p.cliente.isEmpty ? '' : ' • ${p.cliente}'}', style: theme.textTheme.bodyMedium),
                  Text(
                    [if (p.data != null) formatarDataHoraBr(p.data), PedidoCodigos.statusLabel(p.status)].join(' • '),
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(lp.valor, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l = widget.linha;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _aberta,
          child: InkWell(
            onTap: () => setState(() => _aberta = !_aberta),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.rotulo, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                        Text(l.detalhe, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(l.valor, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(_aberta ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
        if (_aberta)
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            decoration: BoxDecoration(
              color: cs.onSurface.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            // Material próprio: o efeito de toque aparece sobre o fundo.
            child: Material(
              type: MaterialType.transparency,
              child: Column(children: [for (final lp in l.pedidos) _pedido(context, lp)]),
            ),
          ),
      ],
    );
  }
}
