import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/nav.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/relatorios/estoque_lotes_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Relatório do saldo de cada lote: dos itens e bases prontas ou, com [produtos],
/// dos produtos. PDF com o que estiver filtrado.
class EstoqueLotesPage extends StatefulWidget {
  const EstoqueLotesPage({super.key, required this.produtos});

  final bool produtos;

  @override
  State<EstoqueLotesPage> createState() => _EstoqueLotesPageState();
}

class _EstoqueLotesPageState extends State<EstoqueLotesPage> {
  static const _todos = '';

  final _busca = TextEditingController();
  List<EstoqueComLotes>? _estoques;
  String? _erro;
  String _grupo = _todos;

  /// null = todos os locais.
  int? _localId;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _busca.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    setState(() {
      _estoques = null;
      _erro = null;
    });
    try {
      if (empresaId == null) throw StateError('sem empresa');
      final r = await EstoqueLotesReport.carregar(empresaId, produtos: widget.produtos);
      if (!mounted) return;
      setState(() {
        _estoques = r;
        // O filtro pode ter ficado sem nenhum lote.
        if (!_locais.containsKey(_localId)) _localId = null;
        if (!r.any((e) => e.linha.grupo == _grupo)) _grupo = _todos;
      });
    } catch (e) {
      debugPrint('Estoque por lote: carregar falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar o estoque.');
    }
  }

  Map<int, String> get _locais {
    final r = {
      for (final e in _estoques ?? const <EstoqueComLotes>[])
        for (final l in e.lotes) l.local.id: l.local.rotulo,
    };
    return Map.fromEntries(r.entries.toList()..sort((a, b) => semAcentoMinusculo(a.value).compareTo(semAcentoMinusculo(b.value))));
  }

  List<EstoqueComLotes> get _filtrados {
    final busca = semAcentoMinusculo(_busca.text.trim());
    final r = <EstoqueComLotes>[];
    for (final e in _estoques ?? const <EstoqueComLotes>[]) {
      if (_grupo != _todos && e.linha.grupo != _grupo) continue;
      if (!semAcentoMinusculo(e.linha.nome).contains(busca)) continue;
      if (_localId == null) {
        r.add(e);
        continue;
      }
      final lotes = [for (final l in e.lotes) if (l.local.id == _localId) l];
      if (lotes.isNotEmpty) r.add(EstoqueComLotes(e.linha, lotes, umLocal: true));
    }
    return r;
  }

  String get _rotuloGrupo => widget.produtos ? 'Categoria' : 'Tipo';

  Future<void> _pdf(List<EstoqueComLotes> estoques) {
    final empresa = context.read<AppSessionController>().empresaLabel;
    final busca = _busca.text.trim();
    final filtro = [
      '$_rotuloGrupo: ${_grupo == _todos ? 'Todos' : _grupo}',
      'Local: ${_localId == null ? 'Todos' : _locais[_localId]}',
      if (busca.isNotEmpty) 'Nome contém: "$busca"',
    ].join('   |   ');
    return showPdfPreviewDialog(
      context,
      titulo: EstoqueLotesReport.titulo(produtos: widget.produtos),
      arquivo: widget.produtos ? 'estoque_produtos_por_lote' : 'estoque_producao_por_lote',
      build: (format) => EstoqueLotesReport.pdf(format: format, produtos: widget.produtos, empresa: empresa, filtro: filtro, estoques: estoques),
    );
  }

  Widget _filtros() {
    final grupos = {for (final e in _estoques!) e.linha.grupo}.toList()..sort();
    final grupo = SearchableSelectField<String>(
      options: [const SearchableOption(value: _todos, label: 'Todos'), for (final g in grupos) SearchableOption(value: g, label: g)],
      value: _grupo,
      onChanged: (v) => setState(() => _grupo = v),
      decoration: InputDecoration(labelText: _rotuloGrupo),
    );
    final local = SearchableSelectField<int?>(
      options: [
        const SearchableOption<int?>(value: null, label: 'Todos'),
        for (final l in _locais.entries) SearchableOption<int?>(value: l.key, label: l.value),
      ],
      value: _localId,
      onChanged: (v) => setState(() => _localId = v),
      hint: 'Todos',
      decoration: const InputDecoration(labelText: 'Local'),
    );
    final busca = TextField(
      controller: _busca,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: 'Nome',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _busca.text.isEmpty
            ? null
            : IconButton(tooltip: 'Limpar busca', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_busca.clear)),
      ),
    );
    if (telaEstreita(context)) {
      return Column(
        spacing: AppSpacing.sm,
        children: [
          Row(spacing: AppSpacing.sm, children: [Expanded(child: grupo), Expanded(child: local)]),
          busca,
        ],
      );
    }
    return Row(
      spacing: AppSpacing.sm,
      children: [Expanded(flex: 2, child: grupo), Expanded(flex: 2, child: local), Expanded(flex: 3, child: busca)],
    );
  }

  Widget _conteudo() {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final estoques = _filtrados;
    final lotes = estoques.fold<int>(0, (s, e) => s + e.lotes.length);
    final n = estoques.length;
    final quem = widget.produtos ? (n == 1 ? 'produto' : 'produtos') : (n == 1 ? 'item' : 'itens');
    final topo = <Widget>[
      Text(EstoqueLotesReport.nota(produtos: widget.produtos), style: leve),
      const SizedBox(height: AppSpacing.sm),
      _filtros(),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          CountBadge('$n $quem • $lotes ${lotes == 1 ? 'lote' : 'lotes'}'),
          FilledButton.icon(
            onPressed: estoques.isEmpty ? null : () => _pdf(estoques),
            icon: const Icon(Icons.picture_as_pdf_rounded),
            label: const Text('Gerar PDF'),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      if (estoques.isEmpty)
        Padding(
          padding: AppSpacing.paddingLg,
          child: Text(
            _estoques!.isEmpty ? 'Nenhum lote com saldo no estoque.' : 'Nada neste filtro.',
            textAlign: TextAlign.center,
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
    ];
    // Tudo rola junto: no celular deitado os filtros tomariam a tela.
    return CustomScrollView(
      slivers: [
        SliverList.list(children: topo),
        SliverList.builder(itemCount: n, itemBuilder: (_, i) => _Estoque(estoques[i])),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: AppSpacing.paddingLg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => context.canPop() ? context.pop() : context.go(AppRoutes.relatorios),
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Voltar',
                  ),
                  const Spacer(),
                  IconButton(onPressed: _carregar, icon: const Icon(Icons.refresh_rounded), tooltip: 'Atualizar'),
                  AjudaBotao(widget.produtos ? 'rel_estoque_produtos' : 'rel_estoque_producao'),
                ],
              ),
              Text(
                EstoqueLotesReport.titulo(produtos: widget.produtos),
                style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall),
              ),
              const SizedBox(height: AppSpacing.xs),
              Expanded(
                child: CarregandoOuErro(
                  carregando: _estoques == null && _erro == null,
                  erro: _erro,
                  onTentar: _carregar,
                  child: _estoques == null ? const SizedBox.shrink() : _conteudo(),
                ),
              ),
            ],
          ),
        ),
      );
}

/// Nome e total disponível, com os lotes embaixo.
class _Estoque extends StatelessWidget {
  const _Estoque(this.estoque);

  final EstoqueComLotes estoque;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final e = estoque.linha;
    final estreita = telaEstreita(context);
    String qtd(num v) => estoque.qtd(v).replaceAll(' ', '\u00A0');

    Widget lote(LoteEstoque l) {
      final cor = l.vencido ? corAtraso(context) : null;
      final normal = t.bodyMedium?.copyWith(color: cor, fontWeight: FontWeight.w400);
      final validade = l.validade == null ? 'sem validade' : '${l.vencido ? 'venceu' : 'vence'} em ${EstoqueLotesReport.data(l.validade)}';
      final quantidade = Text(qtd(l.saldo), textAlign: TextAlign.end, style: normal?.copyWith(fontWeight: FontWeight.w600));
      if (estreita) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.sm,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Lote ${l.id} • ${l.local.rotulo}', style: normal),
                  Text(
                    [validade, if (l.fabricacao != null) 'feito em ${EstoqueLotesReport.data(l.fabricacao)}', l.origem].join(' • '),
                    style: leve?.copyWith(color: cor),
                  ),
                ],
              ),
            ),
            quantidade,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          Expanded(flex: 2, child: Text('Lote ${l.id}', style: normal)),
          Expanded(flex: 4, child: Text(l.local.rotulo, style: normal)),
          Expanded(flex: 3, child: Text(l.origem, style: normal)),
          Expanded(flex: 4, child: Text(l.fabricacao == null ? '-' : 'feito em ${EstoqueLotesReport.data(l.fabricacao)}', style: normal)),
          Expanded(flex: 4, child: Text(validade, style: normal)),
          Expanded(flex: 3, child: quantidade),
        ],
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.sm,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
                      if (e.descricao.isNotEmpty) Text(e.descricao, style: leve),
                      Text([e.grupo, if (estoque.detalhe.isNotEmpty) estoque.detalhe].join(' • '), style: leve),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(estoque.umLocal ? 'Neste local' : 'Disponível', style: leve),
                    Text(
                      qtd(estoque.disponivel),
                      style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: estoque.disponivel < 0 ? corAtraso(context) : null),
                    ),
                  ],
                ),
              ],
            ),
            for (final l in estoque.lotes) ...[Divider(height: AppSpacing.md, color: cs.outlineVariant), lote(l)],
          ],
        ),
      ),
    );
  }
}
