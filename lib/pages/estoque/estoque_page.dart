import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_configurar_dialog.dart';
import 'package:bakepro/pages/estoque/estoque_contagem.dart';
import 'package:bakepro/pages/estoque/estoque_historico.dart';
import 'package:bakepro/pages/estoque/estoque_lotes.dart';
import 'package:bakepro/pages/estoque/estoque_pdf.dart';
import 'package:bakepro/pages/estoque/estoque_produto_dialog.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

enum _Situacao {
  todos('Todos'),
  comSaldo('Com saldo'),
  abaixo('Abaixo do mínimo'),
  vence('Vence em breve'),
  vencido('Vencido');

  const _Situacao(this.rotulo);
  final String rotulo;

  bool inclui(EstoqueLinha e, int diasAviso) => switch (this) {
        todos => true,
        comSaldo => e.saldo + e.vencido > 0,
        abaixo => e.abaixoDoMinimo,
        vence => e.venceEmBreve(diasAviso),
        vencido => e.vencido > 0,
      };
}

/// Estoque de Produção (itens e bases prontas) ou, com [produtos], Estoque de
/// Produtos: saldos, lotes, contagem, perdas e histórico.
class EstoquePage extends StatefulWidget {
  const EstoquePage({super.key, required this.produtos});

  final bool produtos;

  @override
  State<EstoquePage> createState() => _EstoquePageState();
}

class _EstoquePageState extends State<EstoquePage> with RegistroDestaqueMixin {
  static const _todosGrupos = '';

  bool _loading = true;
  String? _error;
  List<EstoqueLinha> _rows = const [];
  int _diasAviso = ConfiguracaoService.estoqueVenceDiasPadrao;
  _Situacao _situacao = _Situacao.todos;
  String _grupo = _todosGrupos;
  bool _gerandoPdf = false;
  final _busca = TextEditingController();

  String get _chave => widget.produtos ? 'estoque_produtos' : 'estoque_producao';
  int? get _empresaId => context.read<AppSessionController>().empresaId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _busca.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    final empresaId = _empresaId;
    setState(() {
      if (!silent || _rows.isEmpty) _loading = true;
      _error = null;
    });
    try {
      if (empresaId == null) throw StateError('sem empresa');
      final rows = await EstoqueService.listar(empresaId, produtos: widget.produtos);
      final dias = await ConfiguracaoService.lerEstoqueVenceDias(empresaId);
      if (!mounted) return;
      setState(() {
        _rows = rows..sort((a, b) => semAcentoMinusculo(a.nome).compareTo(semAcentoMinusculo(b.nome)));
        _diasAviso = dias;
      });
    } catch (e) {
      debugPrint('Estoque: falha ao carregar: $e');
      if (mounted) setState(() => _error = 'Não foi possível carregar o estoque.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Abre uma janela do card; se ela mudou algo, recarrega.
  Future<void> _abrir(EstoqueLinha e, Future<bool> Function(BuildContext context, int empresaId) janela) async {
    marcarRegistroEditado(e.id);
    final empresaId = _empresaId;
    if (empresaId == null) return;
    final mudou = await janela(context, empresaId);
    if (!mounted || !mudou) return;
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  Future<void> _contar(List<EstoqueLinha> linhas) async {
    final empresaId = _empresaId;
    if (empresaId == null) return;
    if (await mostrarContagemEstoque(context, empresaId: empresaId, linhas: linhas) && mounted) await _load(silent: true);
  }

  void _historico() {
    final empresaId = _empresaId;
    if (empresaId != null) mostrarHistoricoEstoque(context, empresaId: empresaId, linhas: _rows, produtos: widget.produtos);
  }

  /// O que vai no PDF sai da lista, com os filtros escolhidos.
  String get _filtroPdf {
    final busca = _busca.text.trim();
    return [
      'Situação: ${_situacao.rotulo}',
      '${widget.produtos ? 'Categoria' : 'Tipo'}: ${_grupo == _todosGrupos ? 'Todos' : _grupo}',
      if (busca.isNotEmpty) 'Nome contém: "$busca"',
    ].join('   |   ');
  }

  Future<void> _pdf(List<EstoqueLinha> linhas) async {
    final session = context.read<AppSessionController>();
    final empresaId = session.empresaId;
    if (empresaId == null) return;
    setState(() => _gerandoPdf = true);
    await gerarPdfEstoque(
      context,
      empresaId: empresaId,
      empresa: session.empresaLabel,
      produtos: widget.produtos,
      linhas: linhas,
      filtro: _filtroPdf,
    );
    if (mounted) setState(() => _gerandoPdf = false);
  }

  void _folhaContagem(List<EstoqueLinha> linhas) => mostrarFolhaContagem(
        context,
        empresa: context.read<AppSessionController>().empresaLabel,
        produtos: widget.produtos,
        linhas: linhas,
        filtro: _filtroPdf,
      );

  List<EstoqueLinha> get _filtradas {
    final busca = semAcentoMinusculo(_busca.text.trim());
    return [
      for (final e in _rows)
        if (_situacao.inclui(e, _diasAviso) &&
            (_grupo == _todosGrupos || e.grupo == _grupo) &&
            (busca.isEmpty || semAcentoMinusculo(e.nome).contains(busca)))
          e,
    ];
  }

  Widget _filtros(int quantas) {
    final situacao = SearchableSelectField<_Situacao>(
      options: [
        for (final s in _Situacao.values)
          SearchableOption(value: s, label: '${s.rotulo} (${_rows.where((e) => s.inclui(e, _diasAviso)).length})'),
      ],
      value: _situacao,
      onChanged: (v) => setState(() => _situacao = v),
      decoration: const InputDecoration(labelText: 'Situação'),
    );
    final grupo = SearchableSelectField<String>(
      options: [
        const SearchableOption(value: _todosGrupos, label: 'Todos'),
        for (final g in {for (final e in _rows) e.grupo}.toList()..sort()) SearchableOption(value: g, label: g),
      ],
      value: _grupo,
      onChanged: (v) => setState(() => _grupo = v),
      decoration: InputDecoration(labelText: widget.produtos ? 'Categoria' : 'Tipo'),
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
    final contador = CountBadge(widget.produtos
        ? (quantas == 1 ? '1 produto' : '$quantas produtos')
        : (quantas == 1 ? '1 item' : '$quantas itens'));
    const espaco = SizedBox(width: AppSpacing.sm);
    if (telaEstreita(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [Expanded(child: situacao), espaco, Expanded(child: grupo)]),
          const SizedBox(height: AppSpacing.sm),
          Row(children: [Expanded(child: busca), espaco, contador]),
        ],
      );
    }
    return Row(
      children: [
        Expanded(flex: 2, child: situacao),
        espaco,
        Expanded(flex: 2, child: grupo),
        espaco,
        Expanded(flex: 3, child: busca),
        espaco,
        contador,
      ],
    );
  }

  /// O que pede atenção; "Ver" mostra só eles.
  Widget? _aviso() {
    int quantos(_Situacao s) => _rows.where((e) => s.inclui(e, _diasAviso)).length;
    final vencidos = quantos(_Situacao.vencido), vence = quantos(_Situacao.vence), abaixo = quantos(_Situacao.abaixo);
    final filtro = vencidos > 0
        ? _Situacao.vencido
        : vence > 0
            ? _Situacao.vence
            : _Situacao.abaixo;
    if (vencidos + vence + abaixo == 0 || _situacao == filtro) return null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: AvisoEncomenda(
        [
          if (vencidos > 0) vencidos == 1 ? '1 com lote vencido' : '$vencidos com lote vencido',
          if (vence > 0) vence == 1 ? '1 vence em breve' : '$vence vencem em breve',
          if (abaixo > 0) '$abaixo abaixo do mínimo',
        ].join(' • '),
        acao: TextButton(
          onPressed: () => setState(() {
            _situacao = filtro;
            _grupo = _todosGrupos;
            _busca.clear();
          }),
          child: const Text('Ver'),
        ),
      ),
    );
  }

  Widget _lista(List<EstoqueLinha> lista) {
    // Quem não tem o cadastro de Produto no perfil não muda o nome por aqui.
    final podeEditar = widget.produtos && context.watch<AppSessionController>().podeAcessar('produto');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_rows.isNotEmpty) _filtros(lista.length),
        if (_aviso() case final aviso?) aviso,
        const SizedBox(height: AppSpacing.sm),
        Expanded(
          child: lista.isEmpty
              ? Center(
                  child: Text(
                    _rows.isEmpty ? 'Nada cadastrado ainda.' : 'Nada neste filtro.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  itemCount: lista.length,
                  separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                  itemBuilder: (context, i) {
                    final e = lista[i];
                    return _EstoqueCard(
                      key: chaveDoRegistro(e.id),
                      linha: e,
                      diasAviso: _diasAviso,
                      destaque: registroEmDestaque(e.id),
                      posicao: i + 1,
                      total: lista.length,
                      onLotes: () => _abrir(e, (c, emp) => mostrarLotesEstoque(c, empresaId: emp, linha: e)),
                      onPerda: () => _abrir(e, (c, emp) => mostrarPerdaEstoque(c, empresaId: emp, linha: e)),
                      onContar: () => _abrir(e, (c, emp) => mostrarContagemEstoque(c, empresaId: emp, linhas: [e])),
                      onHistorico: () => _abrir(e, (c, emp) async {
                        await mostrarHistoricoEstoque(c, empresaId: emp, linhas: [e], produtos: widget.produtos, de: e);
                        return false;
                      }),
                      onEditar: podeEditar ? () => _abrir(e, (c, emp) => mostrarEditarProdutoEstoque(c, empresaId: emp, linha: e)) : null,
                      onConfigurar: () => _abrir(e, (c, empresaId) => mostrarConfigurarEstoque(c, empresaId: empresaId, linha: e)),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lista = _filtradas;
    final pronto = !_loading && _error == null;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => context.canPop() ? context.pop() : context.go(context.read<AppSessionController>().rotaDoMenu(_chave)),
                  icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                  tooltip: 'Voltar para o menu',
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      widget.produtos ? 'Estoque de Produtos' : 'Estoque de Produção',
                      style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall),
                    ),
                  ),
                ),
                AjudaBotao(_chave),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: StackedListActions(
                isLoading: _loading,
                onRefresh: _load,
                leadingActions: [
                  OutlinedButton.icon(
                    onPressed: pronto ? _historico : null,
                    icon: const Icon(Icons.history_rounded),
                    label: const Text('Histórico'),
                  ),
                  MenuAnchor(
                    menuChildren: [
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.layers_rounded),
                        onPressed: () => _pdf(lista),
                        child: const Text('Estoque por lote'),
                      ),
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.edit_note_rounded),
                        onPressed: () => _folhaContagem(lista),
                        child: const Text('Folha de contagem'),
                      ),
                    ],
                    builder: (_, menu, __) => OutlinedButton.icon(
                      onPressed: pronto && !_gerandoPdf && lista.isNotEmpty ? () => menu.isOpen ? menu.close() : menu.open() : null,
                      icon: const Icon(Icons.picture_as_pdf_rounded),
                      label: const Text('PDF'),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: pronto && lista.isNotEmpty ? () => _contar(lista) : null,
                    icon: const Icon(Icons.fact_check_rounded),
                    label: const Text('Contagem'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Expanded(child: CarregandoOuErro(carregando: _loading, erro: _error, onTentar: _load, child: _lista(lista))),
          ],
        ),
      ),
    );
  }
}

class _EstoqueCard extends StatelessWidget {
  const _EstoqueCard({
    super.key,
    required this.linha,
    required this.diasAviso,
    required this.destaque,
    required this.posicao,
    required this.total,
    required this.onLotes,
    required this.onPerda,
    required this.onContar,
    required this.onHistorico,
    required this.onConfigurar,
    this.onEditar,
  });

  final EstoqueLinha linha;
  final int diasAviso;
  final bool destaque;
  final int posicao;
  final int total;
  final VoidCallback onLotes, onPerda, onContar, onHistorico, onConfigurar;

  /// Nome e descrição do produto; null = sem o lápis.
  final VoidCallback? onEditar;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final e = linha;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final temLote = e.saldo + e.vencido > 0;
    Widget valor(String rotulo, num v, {bool forte = false, Color? cor}) => Text.rich(
          TextSpan(children: [
            TextSpan(text: '$rotulo ', style: leve),
            TextSpan(
              text: e.qtd(v).replaceAll(' ', '\u00A0'),
              style: t.bodyMedium?.copyWith(fontWeight: forte ? FontWeight.w800 : FontWeight.w600, color: cor),
            ),
          ]),
        );
    final selos = [
      if (e.vencido > 0) SeloEncomenda(icon: Icons.warning_rounded, texto: 'Vencido: ${e.qtd(e.vencido)}', cor: corAtraso(context)),
      if (e.venceEmBreve(diasAviso)) SeloEncomenda(icon: Icons.schedule_rounded, texto: 'Vence em breve', cor: corAviso(context)),
      if (e.abaixoDoMinimo) SeloEncomenda(icon: Icons.south_rounded, texto: 'Abaixo do mínimo', cor: corAviso(context)),
    ];
    final dados = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
        if (e.descricao.isNotEmpty) Text(e.descricao, style: leve),
        Text('${e.grupo} • ${e.conservacaoComPrazo}', style: leve),
        if (selos.isNotEmpty) ...[const SizedBox(height: 4), Wrap(spacing: AppSpacing.sm, runSpacing: 4, children: selos)],
        const SizedBox(height: 4),
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            valor('Saldo', e.saldo, forte: true),
            if (e.reservado > 0) ...[
              valor('Reservado', e.reservado),
              valor('Disponível', e.disponivel, cor: e.disponivel < 0 ? corAtraso(context) : null),
            ],
            if (e.minimo > 0) valor('Mínimo', e.minimo),
            if (e.proximaValidade != null) Text('Próxima validade ${formatarDataBr(e.proximaValidade!)}', style: leve),
          ],
        ),
      ],
    );
    final estreita = telaEstreita(context);
    final lapis = onEditar == null ? null : AppActionIconButton.edit(onPressed: onEditar, tooltip: 'Editar nome e descrição');
    final botoes = <Widget>[
      // No celular não cabe na linha dos botões: fica ao lado do nome.
      if (!estreita && lapis != null) lapis,
      if (temLote) ...[
        AppActionIconButton.lotes(onPressed: onLotes),
        AppActionIconButton.perda(onPressed: onPerda),
      ],
      AppActionIconButton.contar(onPressed: onContar),
      AppActionIconButton.historico(onPressed: onHistorico),
      AppActionIconButton.configurar(onPressed: onConfigurar),
    ];
    final acoes = Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: botoes);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: temLote ? onLotes : onContar,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Ink(
          decoration: registroCardDecoration(context, destaque: destaque),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: estreita
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (lapis == null)
                      dados
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: AppSpacing.sm,
                        children: [Expanded(child: dados), lapis],
                      ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [acoes, Flexible(child: PosicaoBadge(posicao: posicao, total: total))],
                    ),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: dados),
                    const SizedBox(width: AppSpacing.sm),
                    AcoesComPosicao(acoes: [acoes], posicao: posicao, total: total),
                  ],
                ),
        ),
      ),
    );
  }
}
