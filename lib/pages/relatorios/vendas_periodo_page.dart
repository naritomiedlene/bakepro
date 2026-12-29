import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/faturamento_lucro_report.dart';
import 'package:bakepro/services/relatorios/variacao_frete_report.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

enum VendasRelatorio { faturamento, doces, lucro, frete }

enum _Periodo {
  hoje('Hoje'),
  seteDias('Últimos 7 dias'),
  esteMes('Este mês'),
  mesPassado('Mês passado');

  const _Periodo(this.rotulo);
  final String rotulo;
}

/// Relatórios por período (Faturamento, Lucro, Doces e Variação do frete): mesmo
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

  /// Pedidos que entram no total (só nos relatórios de faturamento).
  VendasPagamento _pagamento = VendasPagamento.pagos;
  late DateTime _de;
  late DateTime _ate;

  bool _carregando = true;
  String? _erro;
  FaturamentoDados? _faturamento;
  DocesVendidosDados? _doces;
  FaturamentoLucroDados? _lucro;
  VariacaoFreteDados? _frete;

  /// Custos do período, para o lucro; null = carregando ou falhou.
  VendasCusto? _custoPeriodo;
  bool _custoFalhou = false;

  /// Número da última consulta: resposta atrasada de filtro antigo é ignorada.
  int _consulta = 0;

  bool get _ehFaturamento => widget.relatorio == VendasRelatorio.faturamento;
  bool get _comPagamento => _ehFaturamento || _ehLucro;
  bool get _ehLucro => widget.relatorio == VendasRelatorio.lucro;
  bool get _ehFrete => widget.relatorio == VendasRelatorio.frete;
  String get _titulo => switch (widget.relatorio) {
        VendasRelatorio.faturamento => 'Faturamento',
        VendasRelatorio.doces => 'Doces vendidos',
        VendasRelatorio.lucro => FaturamentoLucroReport.titulo,
        VendasRelatorio.frete => VariacaoFreteReport.titulo,
      };
  VendasFiltro get _filtro => VendasFiltro(de: _de, ate: _ate, base: _base, pagamento: _comPagamento ? _pagamento : null);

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

  /// Troca os custos gravados no pedido pelos dos cadastros de hoje.
  Future<void> _recalcularCustos(VendasPedido p) async {
    final data = p.foto?.data;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Recalcular os custos do pedido nº ${p.id}?'),
        content: Text(
          '${data == null ? 'O pedido não tem custos gravados.' : 'Os custos e as taxas gravados em ${formatarDataHoraBr(data)} serão substituídos.'} '
          'O lucro deste pedido passa a usar os cadastros de hoje. Use para corrigir um cadastro que estava errado; não dá para desfazer.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Recalcular')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await VendasReport.recalcularCustos(p.id);
    } catch (e) {
      debugPrint('VendasPeriodoPage: recalcular custos do pedido ${p.id} falhou: $e');
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível recalcular os custos. Tente novamente.')));
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text('Custos do pedido nº ${p.id} recalculados.')));
    await _carregar(silencioso: true);
  }

  /// [silencioso]: mantém o resultado na tela enquanto atualiza.
  Future<void> _carregar({bool silencioso = false}) async {
    if (!mounted) return;
    final consulta = ++_consulta;
    final session = context.read<AppSessionController>();
    final empresaId = session.empresaId;
    // Líquido, custos e lucro: só para administradores.
    final comLucro = session.isAdminEmpresa;
    final filtro = _filtro;
    setState(() {
      _carregando = !silencioso;
      _erro = null;
    });
    try {
      // Faturamento e Lucro e Variação do frete: só administradores (custos).
      if ((_ehLucro || _ehFrete) && !comLucro) {
        setState(() {
          _erro = 'Este relatório é só para administradores.';
          _carregando = false;
        });
        return;
      }
      final l = _ehLucro ? await FaturamentoLucroDados.carregar(filtro, empresaId) : null;
      final f = _ehFaturamento ? await VendasReport.carregarFaturamento(filtro, empresaId, comLucro: comLucro) : null;
      final d = widget.relatorio == VendasRelatorio.doces ? await VendasReport.carregarDoces(filtro, empresaId) : null;
      final v = _ehFrete ? await VariacaoFreteDados.carregar(filtro, empresaId) : null;
      if (!mounted || consulta != _consulta) return;
      setState(() {
        _lucro = l;
        _frete = v;
        _faturamento = f;
        _doces = d;
        _carregando = false;
        _custoFalhou = false;
        if (!silencioso) _custoPeriodo = null;
      });
      if (f != null && comLucro && f.total.pedidos > 0) _carregarCusto(f, consulta);
    } catch (e) {
      debugPrint('VendasPeriodoPage: carregar falhou: $e');
      if (!mounted || consulta != _consulta) return;
      setState(() {
        _erro = 'Não foi possível carregar o relatório.';
        _carregando = false;
      });
    }
  }

  /// Os custos chegam depois: o faturamento aparece sem esperar por eles.
  Future<void> _carregarCusto(FaturamentoDados f, int consulta) async {
    VendasCusto? custo;
    try {
      custo = await f.custoDoPeriodo();
    } catch (e) {
      debugPrint('VendasPeriodoPage: custos do período falharam: $e');
    }
    if (!mounted || consulta != _consulta) return;
    setState(() {
      _custoPeriodo = custo;
      _custoFalhou = custo == null;
    });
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
    final l = _lucro;
    final v = _frete;
    await showPdfPreviewDialog(
      context,
      titulo: _titulo,
      arquivo: switch (widget.relatorio) {
        VendasRelatorio.faturamento => 'faturamento',
        VendasRelatorio.doces => 'doces_vendidos',
        VendasRelatorio.lucro => 'faturamento_e_lucro',
        VendasRelatorio.frete => 'variacao_do_frete',
      },
      build: (format) => v != null
          ? VariacaoFreteReport.pdf(format: format, empresa: empresa, filtro: filtro, dados: v)
          : l != null
          ? FaturamentoLucroReport.pdf(format: format, empresa: empresa, filtro: filtro, dados: l)
          : f != null
              ? VendasReport.pdfFaturamento(format: format, empresa: empresa, filtro: filtro, dados: f)
              : VendasReport.pdfDoces(format: format, empresa: empresa, filtro: filtro, dados: d!),
    );
  }

  bool get _temDados =>
      !_carregando &&
      _erro == null &&
      ((_faturamento?.total.pedidos ?? 0) > 0 || (_doces?.pedidos ?? 0) > 0 || (_lucro?.pedidos.isNotEmpty ?? false) || (_frete?.entregas.isNotEmpty ?? false));

  List<Widget> _filtros(BuildContext context) {
    final theme = Theme.of(context);
    final linhas = [
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Período:', style: theme.textTheme.bodySmall),
          for (final p in _Periodo.values)
            ChoiceChip(
              label: Text(p.rotulo),
              selected: _periodo == p,
              onSelected: (_) => _mudar(() => _aplicarPeriodo(p)),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      // "Contar pela" e as datas De/Até na mesma linha; no celular quebra.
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
      if (_comPagamento) ...[
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Pagamento:', style: theme.textTheme.bodySmall),
            for (final p in VendasPagamento.values)
              ChoiceChip(
                label: Text(p.rotulo),
                selected: _pagamento == p,
                onSelected: (_) => _mudar(() => _pagamento = p),
              ),
          ],
        ),
      ],
      if (_base == VendasBaseData.entrega)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text('Pedidos sem data de entrega não aparecem.', style: theme.textTheme.bodySmall),
        ),
    ];
    return [
      // Quadro com borda, como os outros da tela.
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        decoration: BoxDecoration(
          border: Border.all(color: _corBorda(context)),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: linhas),
      ),
    ];
  }

  String _pedidos(int n) => n == 1 ? '1 pedido' : '$n pedidos';

  List<_LinhaPedido> _pedidosDoGrupo(VendasGrupo g) =>
      [for (final (p, v) in g.lista) _LinhaPedido(p, formatPtBrCurrency(v), expande: true)];

  /// Para administradores: com descontos, líquido, custos e lucro.
  List<_LinhaPedido> _pedidosComLiquido(FaturamentoDados d, VendasGrupo g) => [
        for (final (p, v) in g.lista)
          _LinhaPedido(
            p,
            formatPtBrCurrency(v),
            expande: true,
            liquido: VendasReport.valorOuTraco(p.liquido),
            custo: () => d.custoDoPedido(p),
            recalcular: d.comFotos && p.pago ? () => _recalcularCustos(p) : null,
          ),
      ];

  List<_LinhaPedido> _pedidosDoItem(VendasItem i) =>
      [for (final e in i.porPedido.entries) _LinhaPedido(e.key, VendasReport.qtd(e.value))];

  /// Cartões do faturamento; cada um abre a fórmula com os valores do período.
  List<_CartaoResumo> _cartoesFaturamento(FaturamentoDados d) {
    final total = d.total;
    final liquido = total.liquido;
    final custo = _custoPeriodo;
    final lucro = liquido == null || custo == null ? null : liquido - custo.total;
    final lucroLiquido = lucro == null ? null : lucro - custo!.despesas;
    final taxas = d.comLucro ? d.taxasPorNome : null;
    final descontado = liquido == null ? null : total.total - liquido;
    String menos(num v) => '- ${formatPtBrCurrency(v)}';
    // Os custos chegam depois do faturamento.
    String aposCusto(num? v, [String Function(num)? formato]) => liquido != null && custo == null && !_custoFalhou
        ? '...'
        : v == null
            ? '-'
            : (formato ?? formatPtBrCurrency)(v);
    final bruto = ('Faturamento Bruto', formatPtBrCurrency(total.total));
    return [
      _CartaoResumo(
        bruto.$1,
        bruto.$2,
        cor: _corBruto(context),
        formula: 'Itens (kits e encomendas) + frete cobrado do cliente, nos ${_pagamento.descricao}.',
        partes: [('Itens', formatPtBrCurrency(total.kits)), ('+ Frete', formatPtBrCurrency(total.frete))],
      ),
      if (d.comLucro) ...[
        _CartaoResumo(
          'Faturamento Líquido',
          VendasReport.valorOuTraco(liquido),
          cor: _corLiquido(context),
          formula: 'Faturamento bruto - taxas descontadas.',
          partes: [bruto, ('- Taxas descontadas', descontado == null ? '-' : menos(descontado))],
        ),
        _CartaoResumo(
          _rotuloLucro(lucro),
          aposCusto(lucro),
          cor: _corLucro(context, lucro),
          formula: 'Faturamento líquido - custos dos kits vendidos.'
              '${(custo?.taxaAdm ?? 0) > 0 ? ' ${custo!.rotuloTaxaAdm} (${formatPtBrCurrency(custo.taxaAdm)}), que não é descontada.' : ''}',
          partes: [
            ('Faturamento Líquido', VendasReport.valorOuTraco(liquido)),
            ('- Custo de produção', aposCusto(custo?.producao, menos)),
            ('- Embalagens', aposCusto(custo?.embalagens, menos)),
          ],
        ),
        _CartaoResumo(
          _rotuloLucro(lucroLiquido, liquido: true),
          aposCusto(lucroLiquido),
          cor: _corLucro(context, lucroLiquido),
          formula: 'Lucro - rateio das despesas fixas e variáveis ativas, pela categoria de cada doce.',
          partes: [
            (_rotuloLucro(lucro), aposCusto(lucro)),
            if (custo == null) ('- Despesas fixas e variáveis (rateio)', aposCusto(null)),
          ],
          parteExpansivel: custo == null ? null : _DespesasRateio(custo, sinal: '- '),
        ),
        _CartaoResumo(
          'Taxas descontadas',
          VendasReport.valorOuTraco(descontado),
          formula: 'Soma das taxas de cada pedido. Imposto, taxa do app de delivery, PIX e cartão: percentual × bruto. '
              'Motoboy: percentual × kits ou, se a entrega foi chamada por um app, o valor cobrado por ele.',
          partes: [
            for (final (i, t) in (taxas ?? const <String, num>{}).entries.indexed)
              ('${i == 0 ? '' : '+ '}${t.key}', formatPtBrCurrency(t.value)),
          ],
        ),
      ],
      _CartaoResumo(
        'Pedidos',
        '${total.pedidos}',
        formula: '${_pagamento.nota} Cancelados não entram.',
        partes: [
          for (final (i, e) in _pedidosPorStatus(total).entries.indexed)
            ('${i == 0 ? '' : '+ '}${e.key}', '${e.value}'),
        ],
      ),
      _CartaoResumo(
        'Ticket médio',
        formatPtBrCurrency(d.ticketMedio),
        formula: 'Faturamento bruto ÷ pedidos.',
        partes: [bruto, ('÷ Pedidos', '${total.pedidos}')],
      ),
      _CartaoResumo(
        'Itens',
        formatPtBrCurrency(total.kits),
        formula: 'Soma de quantidade × preço de cada kit, pelo preço gravado no pedido. Nas encomendas entram também '
            'os produtos e os adicionais, menos o desconto.',
        partes: _parcelas(_kitsPorPreco(total), 'Demais itens'),
      ),
      _CartaoResumo(
        'Frete',
        formatPtBrCurrency(total.frete),
        formula: 'Soma do frete cobrado do cliente em cada pedido.',
        partes: _parcelas([
          for (final (p, _) in total.lista)
            if (p.frete > 0) ('Pedido nº ${p.id}${p.cliente.isEmpty ? '' : ' • ${p.cliente}'}', p.frete),
        ], 'Demais pedidos'),
      ),
    ];
  }

  /// Kits vendidos, "quantidade × nome (preço cada)", com o total de cada um.
  static List<(String, num)> _kitsPorPreco(VendasGrupo g) {
    final quantidades = <(String, num), num>{};
    for (final (p, _) in g.lista) {
      for (final k in p.kits) {
        quantidades[(k.nome, k.preco)] = (quantidades[(k.nome, k.preco)] ?? 0) + k.quantidade;
      }
    }
    return [
      for (final MapEntry(key: (nome, preco), value: qtd) in quantidades.entries)
        ('${VendasReport.qtd(qtd)} × $nome (${formatPtBrCurrency(preco)} cada)', qtd * preco),
    ];
  }

  /// Parcelas de uma soma, da maior para a menor. Em períodos longos, as
  /// menores saem juntas na linha [demais].
  static List<(String, String)> _parcelas(List<(String, num)> valores, String demais) {
    const maximo = 10;
    final lista = [...valores]..sort((a, b) => b.$2.compareTo(a.$2));
    final corte = lista.length > maximo + 1 ? maximo : lista.length;
    final resto = lista.skip(corte);
    return [
      for (final (i, (rotulo, valor)) in lista.take(corte).indexed) ('${i == 0 ? '' : '+ '}$rotulo', formatPtBrCurrency(valor)),
      if (resto.isNotEmpty) ('+ $demais (${resto.length})', formatPtBrCurrency(resto.fold<num>(0, (s, e) => s + e.$2))),
    ];
  }

  static Map<String, int> _pedidosPorStatus(VendasGrupo g) {
    final m = <String, int>{};
    for (final (p, _) in g.lista) {
      final rotulo = '${PedidoCodigos.statusLabel(p.status)}${p.aReceber ? ' (não pago)' : ''}';
      m[rotulo] = (m[rotulo] ?? 0) + 1;
    }
    return m;
  }

  List<Widget> _corpoFaturamento(FaturamentoDados d) {
    final comLucro = d.comLucro;
    final total = d.total;
    _Linha linha(VendasGrupo g) => _Linha(
          g.rotulo,
          '${_pedidos(g.pedidos)} • ${VendasReport.percentual(g.total, total.total)}',
          formatPtBrCurrency(g.total),
          comLucro ? _pedidosComLiquido(d, g) : _pedidosDoGrupo(g),
          liquido: comLucro ? VendasReport.valorOuTraco(g.liquido) : null,
          faturamento: true,
        );
    final liquido = total.liquido;
    final aguardando = d.foraDoTotal;
    final custo = _custoPeriodo;
    final lucro = liquido == null || custo == null ? null : liquido - custo.total;
    return [
      if (total.pedidos == 0)
        _Vazio(VendasReport.textoVazio(d.pagamento))
      else ...[
        _Resumo(_cartoesFaturamento(d)),
        if (comLucro && liquido == null) const _Nota(VendasReport.notaSemLiquido),
        if (_custoFalhou) const _Nota('Não foi possível carregar os custos: o lucro não foi calculado.'),
        if (lucro != null && custo!.semCusto.isNotEmpty)
          _Nota('Custo incompleto, o lucro real é menor. Sem custo no cadastro: ${custo.semCusto.join(', ')}.'),
        if (lucro != null && custo!.semRateio.isNotEmpty) _Nota(VendasReport.avisoSemRateio(custo)),
        if (VendasReport.avisoSemFoto(d) case final aviso?) _Nota(aviso),
        _Secao('Por canal de venda', [for (final g in d.porCanal) linha(g)], onAbrir: _abrirPedido),
        _Secao('Por forma de pagamento', [for (final g in d.porPagamento) linha(g)], onAbrir: _abrirPedido),
        _Secao(d.porMes ? 'Por mês' : 'Por dia', [for (final g in d.porData) linha(g)], onAbrir: _abrirPedido),
      ],
      if (aguardando.pedidos > 0)
        _Secao('Fora do faturamento', [
          _Linha(
            aguardando.rotulo,
            _pedidos(aguardando.pedidos),
            formatPtBrCurrency(aguardando.total),
            comLucro ? _pedidosComLiquido(d, aguardando) : _pedidosDoGrupo(aguardando),
            liquido: comLucro ? VendasReport.valorOuTraco(aguardando.liquido) : null,
            faturamento: true,
          ),
        ], onAbrir: _abrirPedido),
      // Nos pagos, o aviso já aparece no alto.
      if (comLucro && liquido != null && aguardando.liquido == null) const _Nota(VendasReport.notaSemLiquido),
      if (d.pagamento case final p?)
        _Nota('${p.nota}${aguardando.pedidos == 0 ? '' : ' Os demais ficam em "Fora do faturamento" e não somam no total.'}'),
      _Nota(comLucro ? VendasReport.notaFaturamento : VendasReport.notaBruto),
      if (comLucro && total.pedidos + aguardando.pedidos > 0) const _Nota(VendasReport.notaLucro),
      if (comLucro)
        if (VendasReport.notaOrigemCustos([...total.lista, ...aguardando.lista].map((e) => e.$1)) case final origem?) _Nota(origem),
    ];
  }

  /// Faturamento e Lucro: total do período (do faturamento ao lucro) e a
  /// lista de pedidos com o status, o total e o lucro de cada um.
  List<Widget> _corpoLucro(FaturamentoLucroDados d) {
    final theme = Theme.of(context);
    if (d.pedidos.isEmpty) {
      return const [Padding(padding: AppSpacing.paddingLg, child: Center(child: Text('Nenhum pedido no período.')))];
    }
    final lucro = d.lucro;
    final lucroLiquido = d.lucroLiquido;
    final corAdm = _corKit(context);
    String menos(num? v) => v == null ? '-' : '- ${formatPtBrCurrency(v)}';
    final taxas = d.taxasPorNome;
    return [
      _Resumo([
        _CartaoResumo(
          'Faturamento Bruto',
          formatPtBrCurrency(d.bruto),
          cor: _corBruto(context),
          formula: 'Tudo o que foi cobrado dos clientes, antes de taxas e custos: itens + frete, nos ${d.pagamento.descricao}.',
          partes: [('Itens', formatPtBrCurrency(d.kits)), ('+ Frete', formatPtBrCurrency(d.frete))],
        ),
        _CartaoResumo(
          _rotuloLucro(lucro),
          VendasReport.valorOuTraco(lucro),
          cor: _corLucro(context, lucro),
          formula: 'O que sobra das vendas depois de pagar as taxas e o custo dos doces e das embalagens. '
              'Ainda não desconta as despesas fixas e variáveis.',
          partes: [
            ('Faturamento Bruto', formatPtBrCurrency(d.bruto)),
            ('- Taxas', menos(d.taxas)),
            ('- Custo de produção dos doces', menos(d.producao)),
            ('- Custo das embalagens', menos(d.embalagens)),
          ],
        ),
        _CartaoResumo(
          _rotuloLucro(lucroLiquido, liquido: true),
          VendasReport.valorOuTraco(lucroLiquido),
          cor: _corLucro(context, lucroLiquido),
          formula: 'O ganho final: o lucro menos a parte das despesas fixas e variáveis ativas que cabe aos doces vendidos, '
              'pelo rateio da categoria de cada um.',
          partes: [
            (_rotuloLucro(lucro), VendasReport.valorOuTraco(lucro)),
            ('- Rateio das despesas fixas e variáveis', menos(d.despesas)),
          ],
        ),
        _CartaoResumo(
          'Taxa adm. no lucro',
          VendasReport.valorOuTraco(d.taxaAdm),
          cor: corAdm,
          formula: 'Percentual cobrado do cliente sobre o custo das embalagens, já incluído no preço do kit. '
              'Não é um gasto: fica para a empresa e já faz parte do lucro, por isso não deve ser somada a ele.',
          partes: _parcelas([
            for (final p in d.somados)
              if ((p.custo?.taxaAdm ?? 0) > 0)
                ('Pedido nº ${p.pedido.id}${p.pedido.cliente.isEmpty ? '' : ' • ${p.pedido.cliente}'}', p.custo!.taxaAdm),
          ], 'Demais pedidos'),
        ),
      ]),
      const SizedBox(height: AppSpacing.sm),
      // Total do período, conta por conta.
      Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        decoration: BoxDecoration(
          border: Border.all(color: _corBorda(context)),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Total do período (${d.pagamento.contar(d.somados.length)})',
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            _conta(context, 'Itens', formatPtBrCurrency(d.kits)),
            _conta(context, '+ Frete cobrado do cliente', formatPtBrCurrency(d.frete)),
            _conta(context, 'Faturamento Bruto', formatPtBrCurrency(d.bruto), total: true, cor: _corBruto(context)),
            if (taxas != null)
              for (final e in taxas.entries) _conta(context, '- ${e.key}', menos(e.value))
            else
              _conta(context, '- Taxas', menos(d.taxas)),
            _conta(context, 'Faturamento Líquido', VendasReport.valorOuTraco(d.liquido), total: true, cor: _corLiquido(context)),
            _conta(context, '- Custo de produção dos doces', menos(d.producao)),
            _conta(context, '- Custo das embalagens', menos(d.embalagens), detalhe: 'Sem a taxa administrativa.'),
            _conta(context, _rotuloLucro(lucro), VendasReport.valorOuTraco(lucro), total: true, cor: _corLucro(context, lucro)),
            Container(
              margin: const EdgeInsets.symmetric(vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
              decoration: BoxDecoration(
                color: corAdm.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: Border.all(color: corAdm.withValues(alpha: 0.6)),
              ),
              child: _conta(
                context,
                'Inclui ${d.rotuloTaxaAdm.replaceFirst('Taxa', 'taxa')}',
                VendasReport.valorOuTraco(d.taxaAdm),
                detalhe: 'Não é descontada: fica no lucro.',
                cor: corAdm,
              ),
            ),
            _conta(context, '- Rateio das despesas fixas e variáveis', menos(d.despesas)),
            _conta(context, _rotuloLucro(lucroLiquido, liquido: true), VendasReport.valorOuTraco(lucroLiquido),
                total: true, cor: _corLucro(context, lucroLiquido)),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Text('Pedidos do período', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      ),
      for (final p in d.pedidos) _pedidoLucro(context, p, corAdm),
      const SizedBox(height: AppSpacing.sm),
      if (d.custoFalhou) const _Nota('Não foi possível carregar os custos de algum pedido: o lucro dele não foi calculado.'),
      if (d.liquido == null && !d.custoFalhou) const _Nota(VendasReport.notaSemLiquido),
      if (d.semCusto.isNotEmpty) _Nota('Custo incompleto, o lucro real é menor. Sem custo no cadastro: ${d.semCusto.join(', ')}.'),
      if (d.semRateio.isNotEmpty) _Nota('Lucro líquido maior que o real: sem rateio de despesas na categoria de ${d.semRateio.join(', ')}.'),
      if (VendasReport.avisoSemFoto(d.faturamento) case final aviso?) _Nota(aviso),
      const _Nota(FaturamentoLucroReport.notaTaxaAdm),
      _Nota(FaturamentoLucroReport.notaForaDoTotal(d.pagamento)),
      const _Nota(FaturamentoLucroReport.notaCalculo),
      if (VendasReport.notaOrigemCustos(d.pedidos.map((p) => p.pedido)) case final origem?) _Nota(origem),
    ];
  }

  /// Linha de um pedido: nº, cliente, data e status; à direita o total e o lucro.
  Widget _pedidoLucro(BuildContext context, LucroPedido p, Color corAdm) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fora = !p.noTotal;
    final status = PedidoCodigos.statusLabel(p.pedido.status);
    final data = p.pedido.data == null ? '' : '${formatarDataBr(p.pedido.data!)} • ';
    final sufixo = p.pedido.pago
            ? (fora ? ' (fora do total)' : '')
            : (fora ? ' (previsto, fora do total)' : ' (previsto)');
    final lucro = p.lucro;
    final cinza = cs.onSurfaceVariant;
    return InkWell(
      onTap: () => _abrirPedido(p.pedido.id),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs + 2),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _corBorda(context)))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nº ${p.pedido.id}${p.pedido.cliente.isEmpty ? '' : ' • ${p.pedido.cliente}'}',
                    style: theme.textTheme.bodyMedium?.merge(_estiloPedido(context)).copyWith(color: fora ? cinza : null),
                  ),
                  Text.rich(
                    TextSpan(
                      text: '$data$status',
                      children: [
                        if (p.pedido.situacaoPagamento case final situacao?) ...[
                          const TextSpan(text: ' • '),
                          TextSpan(
                            text: situacao,
                            style: fora ? null : _estiloPagamento(context, p.pedido),
                          ),
                        ],
                        TextSpan(text: sufixo),
                      ],
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: fora ? cinza : PedidoCodigos.statusColor(context, p.pedido.status),
                      fontStyle: fora ? FontStyle.italic : FontStyle.normal,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatPtBrCurrency(p.bruto),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: fora ? cinza : _corBruto(context),
                  ),
                ),
                Text(
                  '${_rotuloLucro(lucro)} ${VendasReport.valorOuTraco(lucro)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fora ? cinza : _corLucro(context, lucro),
                  ),
                ),
                if ((p.custo?.taxaAdm ?? 0) > 0)
                  Text(
                    'inclui adm. ${formatPtBrCurrency(p.custo!.taxaAdm)}',
                    style: theme.textTheme.labelSmall?.copyWith(color: fora ? cinza : corAdm),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Alta em vermelho e queda em verde: aqui subir é ruim para a confeitaria.
  Color _corVariacao(num v) => v.abs() < 0.05
      ? Theme.of(context).colorScheme.onSurfaceVariant
      : v > 0
          ? Theme.of(context).colorScheme.error
          : _corLiquido(context);

  List<Widget> _corpoFrete(VariacaoFreteDados d) {
    final n = d.entregas.length;
    final media = d.variacaoMedia;
    return [
      if (media == null)
        const _Vazio(VariacaoFreteReport.vazio)
      else ...[
        _Resumo([
          _CartaoResumo(
            'Variação média',
            VariacaoFreteReport.pct(media),
            cor: _corVariacao(media),
            formula: 'Soma das variações de cada entrega ÷ entregas.',
            partes: [
              ('Soma das variações', VariacaoFreteReport.pct(media * n)),
              ('÷ Entregas', '$n'),
            ],
          ),
          _CartaoResumo('Entregas', '$n'),
          _CartaoResumo('Maior variação', VariacaoFreteReport.pct(d.maior)),
          _CartaoResumo('Menor variação', VariacaoFreteReport.pct(d.menor)),
          _CartaoResumo('Total cotado', formatPtBrCurrency(d.cotado)),
          _CartaoResumo('Total cobrado', formatPtBrCurrency(d.cobrado)),
          _CartaoResumo(
            'Margem cobriu',
            '${d.cobertas} de $n',
            formula: 'Entregas em que o frete cotado + a margem de segurança do pedido pagou o valor cobrado pelo app.',
            partes: [('Cobertas', '${d.cobertas}'), ('Não cobertas', '${n - d.cobertas}')],
          ),
        ]),
        Card(
          margin: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Padding(
            padding: AppSpacing.paddingMd,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Entregas do período',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppSpacing.xs),
                for (final e in d.entregas) ...[
                  Divider(height: 1, color: _corBorda(context)),
                  _entregaVariacao(e),
                ],
              ],
            ),
          ),
        ),
      ],
      if (d.semCotacao > 0) _Nota(VariacaoFreteReport.notaSemCotacao(d.semCotacao)),
      const _Nota(VariacaoFreteReport.nota),
    ];
  }

  /// Uma entrega; o toque abre o pedido.
  Widget _entregaVariacao(EntregaVariacao e) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _abrirPedido(e.pedidoId),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nº ${e.pedidoId}${e.cliente.isEmpty ? '' : ' • ${e.cliente}'}',
                    style: theme.textTheme.bodyMedium?.merge(_estiloPedido(context)),
                  ),
                  Text(
                    '${e.data == null ? '' : '${formatarDataHoraBr(e.data)} • '}${e.appLabel}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    'Cotado ${formatPtBrCurrency(e.cotado)} • Cobrado ${formatPtBrCurrency(e.cobrado)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    'Margem ${VendasReport.taxa(e.margemPct)}: ${e.margemCobriu ? 'cobriu' : 'não cobriu'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: e.margemCobriu ? _corLiquido(context) : theme.colorScheme.error,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  VariacaoFreteReport.pct(e.variacaoPct),
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: _corVariacao(e.variacaoPct)),
                ),
                Text(VariacaoFreteReport.diferenca(e.diferenca), style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _corpoDoces(DocesVendidosDados d) {
    return [
      if (d.pedidos == 0)
        const _Vazio()
      else ...[
        _Resumo([
          _CartaoResumo('Doces vendidos', VendasReport.qtd(d.totalDoces), cor: AppDestaque.cor(context)),
          _CartaoResumo('Kits vendidos', VendasReport.qtd(d.totalKits)),
          _CartaoResumo('Pedidos', '${d.pedidos}'),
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
                kit: true,
                classificacao: k.classificacao,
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
    final l = _lucro;
    final v = _frete;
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
                AjudaBotao(switch (widget.relatorio) {
                  VendasRelatorio.faturamento => 'rel_faturamento',
                  VendasRelatorio.doces => 'rel_doces_vendidos',
                  VendasRelatorio.lucro => 'rel_faturamento_lucro',
                  VendasRelatorio.frete => 'rel_variacao_frete',
                }),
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
                  else if (v != null)
                    ..._corpoFrete(v)
                  else if (l != null)
                    ..._corpoLucro(l)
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

/// Cor do nome do kit nos relatórios: dourado, separa do laranja do pedido.
Color _corKit(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? AppStatusColors.observacaoActionDark : AppStatusColors.observacaoActionLight;

/// Custo de produção, embalagens e despesas na conta do pedido: roxo.
Color _corCusto(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? AppStatusColors.custoRelatorioDark : AppStatusColors.custoRelatorioLight;

/// Número e cliente do pedido no Faturamento e no Faturamento e Lucro: azul.
TextStyle _estiloPedido(BuildContext context) => TextStyle(
      color: Theme.of(context).brightness == Brightness.dark
          ? AppStatusColors.pedidoRelatorioDark
          : AppStatusColors.pedidoRelatorioLight,
      fontSize: 16,
      fontWeight: FontWeight.w700,
    );

/// Selo azul com a classificação do kit, como na lista de Kits.
class _SeloClassificacao extends StatelessWidget {
  const _SeloClassificacao(this.nome);
  final String nome;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: AppStatusColors.categoriaBackground,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.label_rounded, size: 11, color: AppStatusColors.onCategoria),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                nome,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppStatusColors.onCategoria, fontSize: 10.5),
              ),
            ),
          ],
        ),
      );
}

class _Vazio extends StatelessWidget {
  const _Vazio([this.texto = 'Nenhum pedido pago no período.']);
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: AppSpacing.paddingLg,
        child: Center(child: Text(texto, textAlign: TextAlign.center)),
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

/// "Pago" em verde, "Não pago" na cor de alerta.
TextStyle _estiloPagamento(BuildContext context, VendasPedido p) => TextStyle(
      color: p.quitado ? _corLiquido(context) : Theme.of(context).colorScheme.error,
      fontWeight: FontWeight.w700,
    );

/// Faturamento: bruto sempre em laranja e líquido sempre em verde, nos cartões
/// e nas listas; a cor separa os valores sem precisar de negrito.
Color _corBruto(BuildContext context) => AppDestaque.cor(context);
Color _corLiquido(BuildContext context) => Theme.of(context).brightness == Brightness.dark
    ? AppStatusColors.sellingPriceDefinedDark
    : AppStatusColors.sellingPriceDefinedLight;

/// Lucro em salmão; prejuízo na cor de erro.
Color _corLucro(BuildContext context, num? lucro) {
  final cs = Theme.of(context).colorScheme;
  return lucro != null && lucro < 0 ? cs.error : cs.primary;
}

String _rotuloLucro(num? v, {bool liquido = false}) => '${v != null && v < 0 ? 'Prejuízo' : 'Lucro'}${liquido ? ' Líquido' : ''}';

/// Bordas e divisórias suaves (a cor padrão do tema sai quase branca no escuro).
Color _corBorda(BuildContext context) => Theme.of(context).colorScheme.outline.withValues(alpha: 0.45);

/// Número principal do relatório. Com [cor], borda e valor em destaque.
class _CartaoResumo {
  const _CartaoResumo(this.rotulo, this.valor, {this.cor, this.formula, this.partes = const [], this.parteExpansivel});
  final String rotulo;
  final String valor;
  final Color? cor;

  /// Como o valor é calculado (null = o cartão não abre).
  final String? formula;

  /// Valores que entram na conta, na ordem da fórmula.
  final List<(String, String)> partes;

  /// Última linha da conta, quando ela abre um detalhe.
  final Widget? parteExpansivel;
}

/// Cartões com os números principais; o toque abre a fórmula embaixo deles.
class _Resumo extends StatefulWidget {
  const _Resumo(this.cartoes);
  final List<_CartaoResumo> cartoes;

  @override
  State<_Resumo> createState() => _ResumoState();
}

class _ResumoState extends State<_Resumo> {
  /// Posição do cartão com a fórmula aberta (um por vez).
  int? _aberto;
  final _chaveFormula = GlobalKey();

  void _tocar(int i) {
    setState(() => _aberto = _aberto == i ? null : i);
    if (_aberto == null) return;
    // No celular a fórmula pode abrir fora da tela: rola só o necessário.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _chaveFormula.currentContext;
      if (c == null) return;
      Scrollable.ensureVisible(
        c,
        duration: const Duration(milliseconds: 200),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  Widget _cartao(BuildContext context, int i, _CartaoResumo c, {required bool estreita}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final aberto = _aberto == i;
    final raio = BorderRadius.circular(AppRadius.md);
    final conteudo = Container(
      constraints: const BoxConstraints(minWidth: 130),
      padding: EdgeInsets.symmetric(horizontal: estreita ? AppSpacing.sm : AppSpacing.md, vertical: 12),
      decoration: BoxDecoration(
        color: aberto ? cs.onSurface.withValues(alpha: 0.06) : null,
        border: Border.all(color: c.cor ?? _corBorda(context)),
        borderRadius: raio,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Reduz a letra em vez de quebrar a linha: os cartões ficam da mesma altura.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(c.rotulo, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                if (c.formula != null) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Icon(aberto ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: cs.onSurfaceVariant),
                ],
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            c.valor,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500, color: c.cor ?? cs.secondary),
          ),
        ],
      ),
    );
    if (c.formula == null) return conteudo;
    return Semantics(
      button: true,
      expanded: aberto,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(onTap: () => _tocar(i), borderRadius: raio, child: conteudo),
      ),
    );
  }

  Widget _formula(BuildContext context, _CartaoResumo c) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget linha(String rotulo, String valor, TextStyle? estilo) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(rotulo, style: estilo)),
              const SizedBox(width: AppSpacing.sm),
              Text(valor, style: estilo),
            ],
          ),
        );
    return Container(
      key: _chaveFormula,
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: AppSpacing.paddingMd,
      constraints: const BoxConstraints(maxWidth: 560),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.06),
        border: Border.all(color: c.cor ?? _corBorda(context)),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Como é calculado: ${c.rotulo}',
                      style: theme.textTheme.titleSmall?.copyWith(color: c.cor ?? cs.secondary, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(c.formula!, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              // Material próprio: o efeito de toque aparece sobre o fundo.
              Material(
                type: MaterialType.transparency,
                child: IconButton(
                  onPressed: () => setState(() => _aberto = null),
                  icon: const Icon(Icons.expand_less_rounded),
                  tooltip: 'Recolher',
                  color: cs.onSurfaceVariant,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final (rotulo, valor) in c.partes) linha(rotulo, valor, theme.textTheme.bodySmall),
          if (c.parteExpansivel != null) c.parteExpansivel!,
          if (c.partes.isNotEmpty) Divider(height: AppSpacing.sm, color: _corBorda(context)),
          linha('= ${c.rotulo}', c.valor, theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: c.cor)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cartoes = widget.cartoes;
    final aberto = _aberto;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, limites) {
              // No celular, duas colunas iguais.
              final estreita = limites.maxWidth < 560;
              final largura = ((limites.maxWidth - AppSpacing.sm) / 2).floorToDouble();
              return Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final (i, c) in cartoes.indexed)
                    estreita
                        ? SizedBox(width: largura, child: _cartao(context, i, c, estreita: true))
                        : _cartao(context, i, c, estreita: false),
                ],
              );
            },
          ),
          if (aberto != null && aberto < cartoes.length) _formula(context, cartoes[aberto]),
        ],
      ),
    );
  }
}

class _Linha {
  const _Linha(this.rotulo, this.detalhe, this.valor, this.pedidos, {this.liquido, this.faturamento = false, this.kit = false, this.classificacao});
  final String rotulo;

  /// Linha de kit: [classificacao] num selo ao lado.
  final bool kit;
  final String? classificacao;
  final String detalhe;
  final String valor;
  final List<_LinhaPedido> pedidos;

  /// Faturamento líquido (null = a linha não mostra líquido).
  final String? liquido;

  /// Linha do faturamento: valor na cor do bruto (senão, é uma quantidade).
  final bool faturamento;
}

/// Pedido dentro de uma linha aberta: [valor] é a parte dele no total.
class _LinhaPedido {
  const _LinhaPedido(this.pedido, this.valor, {this.liquido, this.expande = false, this.custo, this.recalcular});
  final VendasPedido pedido;
  final String valor;

  /// Com líquido, o pedido mostra os cartões Bruto, Descontos, Líquido, Lucro e Lucro Líquido.
  final String? liquido;

  /// Abre os kits do pedido aqui mesmo; senão, o toque abre a tela do pedido.
  final bool expande;

  /// Busca os custos, para mostrar o lucro.
  final Future<VendasCusto> Function()? custo;

  /// Refaz os custos gravados no pedido (só pedidos pagos).
  final VoidCallback? recalcular;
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
              Divider(height: 1, color: _corBorda(context)),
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
                        if (!l.kit)
                          Text(
                            l.rotulo,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w400,
                              color: _corKit(context),
                            ),
                          )
                        else
                          Wrap(
                            spacing: AppSpacing.xs,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(l.rotulo, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w400, color: _corKit(context))),
                              if (l.classificacao != null) _SeloClassificacao(l.classificacao!),
                            ],
                          ),
                        Text(l.detalhe, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        l.liquido == null ? l.valor : 'Bruto ${l.valor}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w500,
                          color: l.faturamento ? _corBruto(context) : cs.secondary,
                        ),
                      ),
                      if (l.liquido != null)
                        Text('Líquido ${l.liquido}', style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w400, color: _corLiquido(context))),
                    ],
                  ),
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
              child: Column(
                children: [
                  for (final lp in l.pedidos) _PedidoDaLinha(key: ValueKey(lp.pedido.id), linha: lp, onAbrir: widget.onAbrir),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Linha "rótulo ... valor" da conta; [total] = subtotal em negrito.
/// [destaque]: rótulo e valor maiores e em negrito, na [cor].
Widget _conta(BuildContext context, String rotulo, String valor,
    {String? detalhe, bool total = false, bool destaque = false, Color? cor}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final estilo = total
      ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: cor)
      : destaque
          ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: cor)
          : theme.textTheme.bodySmall?.copyWith(color: cor);
  return Container(
    padding: EdgeInsets.only(top: total ? 6 : 4, bottom: total ? 6 : 0),
    margin: EdgeInsets.only(top: total ? 4 : 0),
    decoration: total ? BoxDecoration(border: Border(top: BorderSide(color: _corBorda(context)))) : null,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(rotulo, style: estilo),
              if (detalhe != null) Text(detalhe, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(valor, style: estilo),
      ],
    ),
  );
}

/// Linha da conta que abre um detalhe embaixo. [destaque]: rótulo e valor
/// maiores e em negrito, na [cor]; sem ele, a [cor] é só do rótulo.
Widget _contaExpansivel(
  BuildContext context,
  String rotulo,
  String valor, {
  String? detalhe,
  required bool aberta,
  required VoidCallback onTap,
  bool destaque = false,
  Color? cor,
}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final forte = destaque ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: cor) : null;
  return Semantics(
    button: true,
    expanded: aberta,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(rotulo, style: forte ?? theme.textTheme.bodySmall?.copyWith(color: cor))),
                      Icon(aberta ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: cs.onSurfaceVariant),
                    ],
                  ),
                  if (detalhe != null) Text(detalhe, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(valor, style: forte ?? theme.textTheme.bodySmall),
          ],
        ),
      ),
    ),
  );
}

/// Bloco recuado, com um traço à esquerda, para o detalhe de uma linha.
Widget _recuo(BuildContext context, List<Widget> filhos) => Container(
      margin: const EdgeInsets.only(left: AppSpacing.xs, bottom: AppSpacing.xs),
      padding: const EdgeInsets.only(left: AppSpacing.sm),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: _corBorda(context)))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: filhos),
    );

/// Linha do rateio das despesas na conta do lucro líquido. Embaixo, sempre
/// visíveis, o total de despesas por mês e o rateio por categoria de doce;
/// cada um abre o seu detalhe, independente do outro.
class _DespesasRateio extends StatefulWidget {
  const _DespesasRateio(this.custo, {this.sinal = '', this.destaque = false});
  final VendasCusto custo;

  /// Antes do nome da linha (ex.: "- "), como nas outras linhas da conta.
  final String sinal;

  /// Linha em roxo e negrito, como os outros custos na conta do pedido.
  final bool destaque;

  @override
  State<_DespesasRateio> createState() => _DespesasRateioState();
}

class _DespesasRateioState extends State<_DespesasRateio> {
  bool _despesasAbertas = false;
  bool _rateioAberto = false;

  /// Categorias com a conta do rateio aberta.
  final Set<VendasRateioChave> _categoriasAbertas = {};

  /// Despesas de um tipo, com o valor mensal de cada uma.
  List<Widget> _despesas(BuildContext context, VendasDespesasMes mes, String titulo, {required bool variavel}) {
    final itens = [
      for (final d in mes.itens)
        if (d.variavel == variavel) d,
    ]..sort((a, b) => b.mensal.compareTo(a.mensal));
    if (itens.isEmpty) return const [];
    return [
      _conta(context, titulo, formatPtBrCurrency(itens.fold<num>(0, (s, d) => s + d.mensal)), cor: _corKit(context)),
      _recuo(context, [for (final d in itens) _conta(context, d.nome, formatPtBrCurrency(d.mensal))]),
    ];
  }

  /// Categoria com o valor rateado; o toque abre a conta, passo a passo.
  /// [repetida]: as condições mudaram no período e a categoria aparece mais de
  /// uma vez; a conta embaixo do nome diferencia.
  List<Widget> _categoria(BuildContext context, VendasRateioChave id, VendasRateio r, {required bool repetida}) {
    final aberta = _categoriasAbertas.contains(id);
    final percentual = VendasReport.taxa(r.percentual);
    final producao = VendasReport.qtd(r.producaoMes);
    final porDoce = formatPtBrCurrency(r.porDoce, decimalDigits: 4);
    final vendidos = VendasReport.qtd(r.quantidade);
    return [
      _contaExpansivel(
        context,
        r.categoria,
        formatPtBrCurrency(r.valor),
        detalhe: repetida ? '${formatPtBrCurrency(r.despesasMes)} × $percentual ÷ $producao' : null,
        cor: _corKit(context),
        aberta: aberta,
        onTap: () => setState(() => aberta ? _categoriasAbertas.remove(id) : _categoriasAbertas.add(id)),
      ),
      if (aberta)
        _recuo(context, [
          _conta(context, 'Rateio definido', percentual),
          _conta(context, 'Produção mensal definida', '$producao doces'),
          _conta(
            context,
            'Despesa por doce',
            porDoce,
            detalhe: '${formatPtBrCurrency(r.despesasMes)} × $percentual ÷ $producao',
          ),
          _conta(context, 'Doces vendidos', vendidos),
          _conta(context, 'Despesa rateada', formatPtBrCurrency(r.valor), detalhe: '$porDoce × $vendidos'),
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rotulo = '${widget.sinal}Despesas fixas e variáveis (rateio)';
    final valor = '- ${formatPtBrCurrency(widget.custo.despesas)}';
    final rateios = widget.custo.rateiosPorNome;
    final meses = widget.custo.despesasMes;
    if (widget.custo.rateios.isEmpty) {
      return _conta(context, rotulo, valor, destaque: widget.destaque, cor: widget.destaque ? _corCusto(context) : null);
    }
    // Material próprio: o efeito de toque aparece sobre o fundo.
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _conta(context, rotulo, valor, destaque: widget.destaque, cor: widget.destaque ? _corCusto(context) : null),
          _recuo(context, [
            _contaExpansivel(
              context,
              'Total de despesas por mês',
              // As despesas mudaram no período: cada valor aparece ao abrir.
              meses.length == 1 ? formatPtBrCurrency(meses.single.total) : '${meses.length} valores',
              aberta: _despesasAbertas,
              onTap: () => setState(() => _despesasAbertas = !_despesasAbertas),
            ),
            if (_despesasAbertas)
              _recuo(context, [
                for (final m in meses) ...[
                  if (meses.length > 1) _conta(context, m.periodo, formatPtBrCurrency(m.total), total: true),
                  ..._despesas(context, m, 'Despesas fixas', variavel: false),
                  ..._despesas(context, m, 'Despesas variáveis', variavel: true),
                ],
              ]),
            _contaExpansivel(
              context,
              'Rateio por categoria do produto',
              formatPtBrCurrency(widget.custo.despesas),
              aberta: _rateioAberto,
              onTap: () => setState(() => _rateioAberto = !_rateioAberto),
            ),
            if (_rateioAberto)
              _recuo(context, [
                Text(
                  'Despesas do mês × rateio ÷ produção mensal = despesa por doce.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                for (final r in rateios)
                  ..._categoria(context, r.key, r.value, repetida: rateios.where((x) => x.key.$1 == r.key.$1).length > 1),
              ]),
          ]),
        ],
      ),
    );
  }
}

/// Pedido na lista de uma linha aberta. No faturamento, o toque abre a conta
/// do pedido: kits, bruto, descontos, líquido, custos e lucro.
class _PedidoDaLinha extends StatefulWidget {
  const _PedidoDaLinha({super.key, required this.linha, required this.onAbrir});
  final _LinhaPedido linha;
  final ValueChanged<int> onAbrir;

  @override
  State<_PedidoDaLinha> createState() => _PedidoDaLinhaState();
}

class _PedidoDaLinhaState extends State<_PedidoDaLinha> {
  bool _aberto = false;

  /// Detalhe do custo de produção: aberto, e os doces com as receitas abertas.
  bool _producaoAberta = false;
  bool _embalagensAbertas = false;
  final Set<int> _docesAbertos = {};
  VendasCusto? _custo;
  bool _falhou = false;

  @override
  void initState() {
    super.initState();
    _buscarCusto();
  }

  @override
  void didUpdateWidget(_PedidoDaLinha oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Relatório atualizado: refaz os custos.
    if (!identical(oldWidget.linha.pedido, widget.linha.pedido)) _buscarCusto();
  }

  void _tocar() {
    if (!widget.linha.expande) {
      widget.onAbrir(widget.linha.pedido.id);
      return;
    }
    setState(() => _aberto = !_aberto);
    if (_aberto && _falhou) _buscarCusto();
  }

  Future<void> _buscarCusto() async {
    final linha = widget.linha;
    final buscar = linha.custo;
    if (buscar == null) return;
    if (_falhou) setState(() => _falhou = false);
    try {
      final c = await buscar();
      if (mounted && identical(linha.pedido, widget.linha.pedido)) setState(() => _custo = c);
    } catch (e) {
      debugPrint('VendasPeriodoPage: custos do pedido ${linha.pedido.id} falharam: $e');
      if (mounted) setState(() => _falhou = true);
    }
  }

  /// Cartão pequeno de um valor do pedido; [forte] = em destaque.
  Widget _cartao(BuildContext context, String rotulo, String valor, {bool forte = false, Color? cor}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 130),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: forte ? (cor ?? cs.primary) : _corBorda(context)),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Reduz a letra em vez de quebrar a linha: os cartões ficam da mesma altura.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(rotulo, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
          // Só os cartões fortes com mais peso: com todos, a tela ofusca.
          Text(
            valor,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: forte ? FontWeight.w500 : FontWeight.w400,
              color: cor ?? (forte ? null : cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  /// Linha do kit na conta: nome em dourado (separa do laranja do pedido e
  /// dos valores) e a classificação num selo ao lado, como na lista de Kits.
  Widget _kit(BuildContext context, VendasKit k) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final classificacao = k.classificacao;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      k.desconto ? k.nome : '${VendasReport.qtd(k.quantidade)} × ${k.nome}',
                      style: theme.textTheme.bodySmall?.copyWith(color: _corKit(context), fontWeight: FontWeight.w600),
                    ),
                    if (classificacao != null) _SeloClassificacao(classificacao),
                  ],
                ),
                Text(k.desconto ? 'Desconto da encomenda' : '${formatPtBrCurrency(k.preco)} cada', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(formatPtBrCurrency(k.total), style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  static String _menos(num v) => '- ${formatPtBrCurrency(v)}';

  num? get _lucro {
    final liquido = widget.linha.pedido.liquido;
    final c = _custo;
    return liquido == null || c == null ? null : liquido - c.total;
  }

  /// Lucro menos o rateio das despesas fixas e variáveis.
  num? get _lucroLiquido {
    final lucro = _lucro;
    return lucro == null ? null : lucro - _custo!.despesas;
  }

  List<Widget> _cartoes(BuildContext context) {
    final lp = widget.linha;
    final descontos = lp.pedido.totalDescontos;
    final lucro = _lucro;
    final lucroLiquido = _lucroLiquido;
    final carregando = _custo == null && !_falhou && lp.pedido.liquido != null;
    final incompleto = _custo?.semCusto.isNotEmpty ?? false;
    return [
      _cartao(context, 'Faturamento Bruto', lp.valor, cor: _corBruto(context)),
      _cartao(context, 'Descontos', descontos == null ? '-' : _menos(descontos)),
      _cartao(context, 'Faturamento Líquido', lp.liquido!, forte: true, cor: _corLiquido(context)),
      _cartao(
        context,
        '${_rotuloLucro(lucro)}${incompleto ? ' (custo incompleto)' : ''}',
        carregando ? '...' : VendasReport.valorOuTraco(lucro),
        cor: _corLucro(context, lucro),
      ),
      _cartao(
        context,
        _rotuloLucro(lucroLiquido, liquido: true),
        carregando ? '...' : VendasReport.valorOuTraco(lucroLiquido),
        forte: true,
        cor: _corLucro(context, lucroLiquido),
      ),
    ];
  }

  List<Widget> _descontos(BuildContext context) =>
      [for (final d in widget.linha.pedido.descontos ?? const <VendasDesconto>[]) _conta(context, d.rotulo, _menos(d.valor))];

  static List<MapEntry<int, VendasCustoItem>> _porNome(Map<int, VendasCustoItem> itens) =>
      itens.entries.toList()..sort((a, b) => a.value.nome.toLowerCase().compareTo(b.value.nome.toLowerCase()));

  static String _qtdXUnitario(VendasCustoItem i) =>
      '${VendasReport.qtd(i.quantidade)} × ${i.unitario <= 0 ? 'sem custo no cadastro' : formatPtBrCurrency(i.unitario, decimalDigits: 4)}';

  /// Embalagens: abre a lista com quantidade, custo unitário e total.
  List<Widget> _embalagens(BuildContext context, VendasCusto c) {
    if (c.itensEmbalagem.isEmpty) return [_conta(context, 'Embalagens', _menos(c.embalagens), destaque: true, cor: _corCusto(context))];
    return [
      _contaExpansivel(
        context,
        'Embalagens',
        _menos(c.embalagens),
        destaque: true,
        cor: _corCusto(context),
        aberta: _embalagensAbertas,
        onTap: () => setState(() => _embalagensAbertas = !_embalagensAbertas),
      ),
      if (_embalagensAbertas)
        _recuo(context, [
          for (final e in _porNome(c.itensEmbalagem))
            _conta(context, e.value.nome, e.value.unitario <= 0 ? '-' : formatPtBrCurrency(e.value.valor), detalhe: _qtdXUnitario(e.value)),
        ]),
    ];
  }

  /// Custo de produção: abre os doces do pedido; cada doce abre suas receitas.
  List<Widget> _producao(BuildContext context, VendasCusto c) {
    if (c.doces.isEmpty) return [_conta(context, 'Custo de produção', _menos(c.producao), destaque: true, cor: _corCusto(context))];
    return [
      _contaExpansivel(
        context,
        'Custo de produção',
        _menos(c.producao),
        destaque: true,
        cor: _corCusto(context),
        aberta: _producaoAberta,
        onTap: () => setState(() => _producaoAberta = !_producaoAberta),
      ),
      if (_producaoAberta)
        _recuo(context, [
          for (final MapEntry(key: id, value: d) in _porNome(c.doces))
            if (d.receitas.isEmpty)
              _conta(context, d.nome, '-', detalhe: _qtdXUnitario(d))
            else ...[
              _contaExpansivel(
                context,
                d.nome,
                formatPtBrCurrency(d.valor),
                detalhe: _qtdXUnitario(d),
                cor: _corKit(context),
                aberta: _docesAbertos.contains(id),
                onTap: () => setState(() => _docesAbertos.remove(id) || _docesAbertos.add(id)),
              ),
              if (_docesAbertos.contains(id))
                _recuo(context, [
                  for (final r in d.receitas.values)
                    _conta(
                      context,
                      r.nome,
                      formatPtBrCurrency(r.valor),
                      detalhe: '${VendasReport.qtd(r.quantidade)}${r.unidade == null ? '' : ' ${r.unidade}'}',
                    ),
                ]),
            ],
        ]),
    ];
  }

  List<Widget> _custosELucro(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = widget.linha.pedido;
    final c = _custo;
    if (_falhou) {
      return [
        Row(
          children: [
            Expanded(child: Text('Não foi possível carregar os custos.', style: theme.textTheme.bodySmall)),
            TextButton(onPressed: _buscarCusto, child: const Text('Tentar de novo')),
          ],
        ),
      ];
    }
    if (c == null) {
      return const [Padding(padding: EdgeInsets.symmetric(vertical: AppSpacing.sm), child: LinearProgressIndicator())];
    }
    final lucro = _lucro;
    final lucroLiquido = _lucroLiquido;
    return [
      ..._producao(context, c),
      ..._embalagens(context, c),
      _conta(
        context,
        _rotuloLucro(lucro),
        VendasReport.valorOuTraco(lucro),
        detalhe: lucro == null || p.bruto == 0 ? null : '${VendasReport.percentual(lucro, p.bruto)} do bruto',
        total: true,
        cor: _corLucro(context, lucro),
      ),
      if (c.taxaAdm > 0)
        _conta(
          context,
          c.rotuloTaxaAdm,
          formatPtBrCurrency(c.taxaAdm),
          detalhe: 'Não é descontada: fica no lucro.',
          cor: _corKit(context),
        ),
      if (lucroLiquido != null) ...[
        _DespesasRateio(c, destaque: true),
        _conta(
          context,
          _rotuloLucro(lucroLiquido, liquido: true),
          formatPtBrCurrency(lucroLiquido),
          detalhe: p.bruto == 0 ? null : '${VendasReport.percentual(lucroLiquido, p.bruto)} do bruto',
          total: true,
          cor: _corLucro(context, lucroLiquido),
        ),
        if (c.semRateio.isNotEmpty) Text(VendasReport.avisoSemRateio(c), style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
      ],
      if (c.semCusto.isNotEmpty)
        Text(
          'Custo incompleto, o lucro real é menor. Sem custo no cadastro: ${c.semCusto.join(', ')}.',
          style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
        ),
    ];
  }

  /// De quando são os custos e as taxas da conta.
  static String _origemDosCustos(VendasPedido p) {
    final foto = p.foto;
    if (foto != null) return 'Custos e taxas gravados em ${formatarDataHoraBr(foto.data)}.';
    if (p.pago) return 'Sem os custos gravados: conta feita com os cadastros de hoje.';
    return 'Previsão com os cadastros de hoje. Os custos são gravados quando o pedido é pago.';
  }

  List<Widget> _detalhes(BuildContext context) {
    final theme = Theme.of(context);
    final lp = widget.linha;
    final p = lp.pedido;
    return [
      for (final k in p.kits) _kit(context, k),
      if (p.frete > 0) _conta(context, 'Frete cobrado', formatPtBrCurrency(p.frete)),
      _conta(context, lp.liquido == null ? 'Total do pedido' : 'Faturamento Bruto', lp.valor, total: true, cor: _corBruto(context)),
      if (lp.liquido != null) ...[
        ..._descontos(context),
        _conta(context, 'Faturamento Líquido', lp.liquido!, total: true, cor: _corLiquido(context)),
        ..._custosELucro(context),
      ],
      if (lp.liquido != null)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(_origemDosCustos(p), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
      Wrap(
        spacing: AppSpacing.xs,
        children: [
          TextButton.icon(
            onPressed: () => widget.onAbrir(p.id),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('Abrir pedido'),
          ),
          if (lp.recalcular != null)
            TextButton.icon(
              onPressed: lp.recalcular,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Recalcular custos'),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final lp = widget.linha;
    final p = lp.pedido;
    // Borda em cada pedido, para ver onde começa e termina; aberto, em destaque.
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        border: Border.all(color: _aberto ? cs.primary : _corBorda(context), width: _aberto ? 1.5 : 1),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: lp.expande ? _aberto : null,
            child: InkWell(
              onTap: _tocar,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Nº ${p.id}${p.cliente.isEmpty ? '' : ' • ${p.cliente}'}', 
                                  style: AppDestaque.nomeRegistro(context, theme.textTheme.bodyMedium)
                                      ?.merge(p.dataPedido == null ? null : _estiloPedido(context))),
                              Text.rich(
                                TextSpan(
                                  text: [
                                    if ((p.dataPedido ?? p.data) case final data?) formatarDataHoraBr(data),
                                    PedidoCodigos.statusLabel(p.status),
                                  ].join(' • '),
                                  children: [
                                    // Situação do pagamento, só no Faturamento. Em
                                    // "Aguardando pagamento" o status já diz.
                                    if (p.situacaoPagamento case final situacao? when p.dataPedido != null) ...[
                                      const TextSpan(text: ' • '),
                                      TextSpan(text: situacao, style: _estiloPagamento(context, p)),
                                    ],
                                  ],
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                              ),
                              if (p.dataEntrega case final prevista?)
                                Text(
                                  '${p.retirada ? 'Retirada' : 'Entrega'} prevista: ${formatarDataHoraBr(prevista)}',
                                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        if (lp.liquido == null) Text(lp.valor, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500, color: cs.secondary)),
                        Icon(
                          !lp.expande
                              ? Icons.chevron_right_rounded
                              : _aberto
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                    // Aberto, estes valores estão na conta do pedido.
                    if (lp.liquido != null && !_aberto)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: LayoutBuilder(
                          builder: (context, c) => Wrap(
                            spacing: AppSpacing.xs,
                            runSpacing: AppSpacing.xs,
                            children: [
                              // No celular, duas colunas iguais.
                              for (final w in _cartoes(context))
                                c.maxWidth < 560 ? SizedBox(width: ((c.maxWidth - AppSpacing.xs) / 2).floorToDouble(), child: w) : w,
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_aberto)
            Container(
              constraints: const BoxConstraints(maxWidth: 560),
              padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 0, AppSpacing.sm, AppSpacing.sm),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: _detalhes(context)),
            ),
        ],
      ),
    );
  }
}
