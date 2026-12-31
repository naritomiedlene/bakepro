import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/pages/encomendas/encomenda_acoes.dart';
import 'package:bakepro/pages/encomendas/encomenda_agenda.dart';
import 'package:bakepro/pages/encomendas/encomenda_orcamento.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_pedido.dart';
import 'package:bakepro/pages/pedidos/pedido_comanda.dart';
import 'package:bakepro/pages/pedidos/pedido_comprovantes.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/estoque_pedido_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_comprovante_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Período da entrega, para filtrar a lista.
enum _Periodo {
  todos('Qualquer data'),
  semana('Próximos 7 dias'),
  mes('Este mês'),
  mesQueVem('Mês que vem'),
  passadas('Já passaram');

  const _Periodo(this.rotulo);
  final String rotulo;

  bool inclui(DateTime? d, DateTime hoje) {
    if (this == todos) return true;
    if (d == null) return false;
    final dias = EncomendaContas.diasAte(d, hoje);
    final meses = (d.year - hoje.year) * 12 + d.month - hoje.month;
    return switch (this) {
      todos => true,
      semana => dias >= 0 && dias <= 7,
      mes => meses == 0,
      mesQueVem => meses == 1,
      passadas => dias < 0,
    };
  }
}

/// Encomendas: lista com filtros e agenda do mês.
class EncomendaListPage extends StatefulWidget {
  const EncomendaListPage({super.key});

  @override
  State<EncomendaListPage> createState() => _EncomendaListPageState();
}

class _EncomendaListPageState extends State<EncomendaListPage> with RegistroDestaqueMixin {
  static const _andamento = 'andamento';
  static const _sinalPendente = 'sinal';
  static const _saldoVencido = 'saldo';
  static const _devolucao = 'devolucao';
  static const _todas = 'todas';

  bool _loading = true;
  String? _error;
  List<Encomenda> _rows = const [];

  /// Quantos comprovantes de pagamento cada encomenda tem.
  Map<int, int> _comprovantes = const {};

  /// Confirmadas a que falta algum estoque com controle.
  Map<int, List<FaltaPedido>> _faltas = const {};

  /// Uma ação do card está em andamento.
  bool _agindo = false;
  bool _agenda = false;

  /// Muda a cada recarga: a agenda lê de novo.
  int _versao = 0;

  String _filtro = _andamento;
  _Periodo _periodo = _Periodo.todos;

  /// 0 = todos os tipos.
  int _tipoId = 0;
  final _busca = TextEditingController();

  @override
  void initState() {
    super.initState();
    pedidosAlterados.addListener(_recarregar);
    _load();
  }

  @override
  void dispose() {
    pedidosAlterados.removeListener(_recarregar);
    _busca.dispose();
    super.dispose();
  }

  void _recarregar() {
    if (mounted) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    setState(() {
      if (!silent || _rows.isEmpty) _loading = true;
      _error = null;
    });
    try {
      final rows = await EncomendaService.listar(context.read<AppSessionController>().empresaId);
      final comprovantes = await PedidoComprovanteService.contarPorPedido([for (final e in rows) if (e.recebido > 0) e.id]);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _comprovantes = comprovantes;
        _versao++;
      });
      _conferirEstoque();
    } catch (e) {
      debugPrint('Encomendas: falha ao carregar: $e');
      if (mounted) setState(() => _error = 'Não foi possível carregar as encomendas.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// O que falta no estoque para cada encomenda confirmada, depois de a lista aparecer.
  Future<void> _conferirEstoque() async {
    try {
      final faltas = await EstoquePedidoService.faltas(context.read<AppSessionController>().empresaId);
      if (mounted) setState(() => _faltas = faltas);
    } catch (e) {
      debugPrint('Encomendas: conferir estoque falhou: $e');
    }
  }

  Future<void> _abrir(int id) async {
    marcarRegistroEditado(id);
    await context.push('/encomendas/$id');
    if (!mounted) return;
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  /// Faz a ação do card sobre a encomenda como está no banco agora.
  Future<void> _agir(Encomenda e, AcaoEncomenda acao) async {
    if (_agindo) return;
    setState(() => _agindo = true);
    String? aviso;
    try {
      final atual = await EncomendaService.carregar(e.id);
      if (!mounted) return;
      if (atual == null || atual.status != e.status) throw const EncomendaMudou();
      aviso = await acao(context, atual);
      if (aviso == null) return;
      marcarRegistroEditado(e.id);
    } on EncomendaMudou {
      aviso = 'A encomenda nº ${e.id} foi alterada em outro lugar. A lista foi atualizada: confira e repita.';
    } catch (err) {
      debugPrint('Encomendas: ação falhou: $err');
      aviso = EstoqueService.mensagem(err, 'Não foi possível concluir. Confira a encomenda e tente de novo.');
    } finally {
      if (mounted) setState(() => _agindo = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(aviso)));
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  Future<void> _verComprovantes(Encomenda e) async {
    if (await mostrarComprovantesPedido(context, pedidoId: e.id, empresaId: e.empresaId) && mounted) await _load(silent: true);
  }

  Future<void> _nova([DateTime? dia]) async {
    await context.push('/encomendas/novo', extra: dia);
    if (mounted) await _load(silent: true);
  }

  bool _noStatus(Encomenda e, String filtro) => switch (filtro) {
        _todas => true,
        _andamento => !e.cancelada && (e.status != EncomendaCodigos.despachada || e.saldo > 0),
        _sinalPendente => e.sinalPendente,
        _saldoVencido => e.saldoVencido(DateTime.now()),
        _devolucao => e.devolucaoPendente,
        _ => e.status == filtro,
      };

  List<Encomenda> get _filtradas {
    final hoje = DateTime.now();
    final busca = semAcentoMinusculo(_busca.text.trim());
    return [
      for (final e in _rows)
        if (_noStatus(e, _filtro) &&
            _periodo.inclui(e.entrega, hoje) &&
            (_tipoId == 0 || e.tipoId == _tipoId) &&
            (busca.isEmpty || semAcentoMinusculo('${e.cliente} ${e.evento}').contains(busca)))
          e,
    ]..sort((a, b) {
        final da = a.entrega, db = b.entrega;
        if (da == null || db == null) return da == db ? 0 : (da == null ? 1 : -1);
        return _periodo == _Periodo.passadas ? db.compareTo(da) : da.compareTo(db);
      });
  }

  Widget _filtros(int quantas) {
    final tipos = {for (final e in _rows) if (e.tipoId != null) e.tipoId!: e.tipoNome};
    SearchableOption<String> opcao(String valor, String nome) =>
        SearchableOption(value: valor, label: '$nome (${_rows.where((e) => _noStatus(e, valor)).length})');
    final status = SearchableSelectField<String>(
      options: [
        opcao(_andamento, 'Em andamento'),
        for (final s in EncomendaCodigos.fluxo) opcao(s, EncomendaCodigos.statusLabel(s)),
        // Os que aguardam o sinal já são um status: o nome aqui é o do dinheiro.
        opcao(_saldoVencido, 'Saldo vencido'),
        opcao(_devolucao, 'Devolução pendente'),
        opcao(_todas, 'Todas'),
      ],
      value: _filtro,
      onChanged: (v) => setState(() => _filtro = v),
      searchThreshold: 20,
      decoration: const InputDecoration(labelText: 'Situação'),
    );
    final periodo = SearchableSelectField<_Periodo>(
      options: [for (final p in _Periodo.values) SearchableOption(value: p, label: p.rotulo)],
      value: _periodo,
      onChanged: (v) => setState(() => _periodo = v),
      decoration: const InputDecoration(labelText: 'Entrega'),
    );
    final tipo = SearchableSelectField<int>(
      options: [
        const SearchableOption(value: 0, label: 'Todos'),
        for (final t in tipos.entries) SearchableOption(value: t.key, label: t.value),
      ],
      value: _tipoId,
      onChanged: (v) => setState(() => _tipoId = v),
      decoration: const InputDecoration(labelText: 'Tipo'),
    );
    final busca = TextField(
      controller: _busca,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: 'Cliente ou evento',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _busca.text.isEmpty
            ? null
            : IconButton(tooltip: 'Limpar busca', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_busca.clear)),
      ),
    );
    final contador = CountBadge(quantas == 1 ? '1 encomenda' : '$quantas encomendas');
    const espaco = SizedBox(width: AppSpacing.sm);
    if (telaEstreita(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [Expanded(child: status), espaco, contador]),
          const SizedBox(height: AppSpacing.sm),
          Row(children: [Expanded(child: periodo), espaco, Expanded(child: tipo)]),
          const SizedBox(height: AppSpacing.sm),
          busca,
        ],
      );
    }
    return Row(
      children: [
        Expanded(flex: 3, child: status),
        espaco,
        Expanded(flex: 2, child: periodo),
        espaco,
        Expanded(flex: 2, child: tipo),
        espaco,
        Expanded(flex: 3, child: busca),
        espaco,
        contador,
      ],
    );
  }

  /// Saldos vencidos e devoluções a fazer; tocar mostra só eles.
  Widget? _aviso() {
    final hoje = DateTime.now();
    final vencidas = _rows.where((e) => e.saldoVencido(hoje)).toList();
    final devolver = _rows.where((e) => e.devolucaoPendente).length;
    if (vencidas.isEmpty && devolver == 0) return null;
    final filtro = vencidas.isNotEmpty ? _saldoVencido : _devolucao;
    if (_filtro == filtro) return null;
    final saldo = vencidas.fold<num>(0, (s, e) => s + e.saldo);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: AvisoEncomenda(
        [
          if (vencidas.isNotEmpty) '${vencidas.length == 1 ? '1 saldo vencido' : '${vencidas.length} saldos vencidos'} • ${formatPtBrCurrency(saldo)}',
          if (devolver > 0) devolver == 1 ? '1 devolução pendente' : '$devolver devoluções pendentes',
        ].join(' • '),
        icon: Icons.schedule_rounded,
        acao: TextButton(
          onPressed: () => setState(() {
            _filtro = filtro;
            _periodo = _Periodo.todos;
          }),
          child: const Text('Ver'),
        ),
      ),
    );
  }

  Widget _lista() {
    final lista = _filtradas;
    final cs = Theme.of(context).colorScheme;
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
                    _rows.isEmpty ? 'Nenhuma encomenda cadastrada. Use "Nova".' : 'Nenhuma encomenda neste filtro.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  itemCount: lista.length,
                  separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                  itemBuilder: (context, i) => EncomendaCard(
                    key: chaveDoRegistro(lista[i].id),
                    encomenda: lista[i],
                    destaque: registroEmDestaque(lista[i].id),
                    posicao: i + 1,
                    total: lista.length,
                    onAbrir: () => _abrir(lista[i].id),
                    comprovantes: _comprovantes[lista[i].id] ?? 0,
                    faltas: _faltas[lista[i].id] ?? const [],
                    // Todo botão do card marca a encomenda, como nos pedidos
                    // (contexto da lista: marcar recria o card).
                    onComprovantes: () {
                      marcarRegistroEditado(lista[i].id);
                      _verComprovantes(lista[i]);
                    },
                    onPdf: () {
                      marcarRegistroEditado(lista[i].id);
                      abrirOrcamentoEncomenda(this.context, lista[i]);
                    },
                    onComanda: () {
                      marcarRegistroEditado(lista[i].id);
                      abrirComandaPedido(this.context, lista[i].id);
                    },
                    onAcao: (acao) {
                      marcarRegistroEditado(lista[i].id);
                      _agir(lista[i], acao);
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _modo() => SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('Lista'), icon: Icon(Icons.list_rounded)),
          ButtonSegment(value: true, label: Text('Agenda'), icon: Icon(Icons.calendar_month_rounded)),
        ],
        selected: {_agenda},
        onSelectionChanged: (s) => setState(() => _agenda = s.first),
      );

  Widget _acoes() => StackedListActions(isLoading: _loading, onRefresh: _load, onCreate: _nova, createLabel: 'Nova');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => context.canPop() ? context.pop() : context.go(context.read<AppSessionController>().rotaDoMenu('encomenda')),
                  icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                  tooltip: 'Voltar para o menu',
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('Encomendas', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall)),
                  ),
                ),
                const AjudaBotao('encomenda'),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (telaEstreita(context)) ...[
              _modo(),
              const SizedBox(height: AppSpacing.sm),
              _acoes(),
            ] else
              Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: _modo())), _acoes()]),
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!),
                              const SizedBox(height: AppSpacing.sm),
                              OutlinedButton(onPressed: _load, child: const Text('Tentar novamente')),
                            ],
                          ),
                        )
                      : _agenda
                          ? EncomendaAgenda(versao: _versao, onAbrir: _abrir, onNova: _nova)
                          : _lista(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Encomenda na lista e no dia da agenda.
class EncomendaCard extends StatelessWidget {
  const EncomendaCard({
    super.key,
    required this.encomenda,
    required this.onAbrir,
    this.destaque = false,
    this.posicao,
    this.total,
    this.comprovantes = 0,
    this.faltas = const [],
    this.onComprovantes,
    this.onPdf,
    this.onComanda,
    this.onAcao,
  });

  final Encomenda encomenda;
  final VoidCallback onAbrir;
  final bool destaque;
  final int? posicao;
  final int? total;
  final int comprovantes;

  /// O que falta no estoque com controle.
  final List<FaltaPedido> faltas;
  final VoidCallback? onComprovantes;
  final VoidCallback? onPdf;
  final VoidCallback? onComanda;

  /// Null (dia da agenda): o card só abre a encomenda.
  final void Function(AcaoEncomenda acao)? onAcao;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final e = encomenda;
    final hoje = DateTime.now();
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final editavel = EncomendaCodigos.podeEditar(e.status);
    Widget valor(String rotulo, num v, {bool forte = false}) => Text.rich(
          TextSpan(children: [
            TextSpan(text: '$rotulo ', style: leve),
            TextSpan(
              text: formatPtBrCurrency(v).replaceAll(' ', '\u00A0'),
              style: t.bodyMedium?.copyWith(fontWeight: forte ? FontWeight.w800 : FontWeight.w600),
            ),
          ]),
        );
    // Mesma ordem dos pedidos: etapas primeiro, depois os documentos e o registro.
    final botoes = <Widget>[
      if (onAcao != null) ...[
        ...EncomendaAcoes.fluxo(e, onAcao),
        if (e.recebido > 0) AppActionIconButton.comprovante(quantidade: comprovantes, onPressed: onComprovantes),
        AppActionIconButton.pdf(tooltip: 'PDF do orçamento', onPressed: onPdf),
        if (EncomendaCodigos.ocupaAgenda(e.status)) AppActionIconButton.comanda(onPressed: onComanda),
      ],
      editavel ? AppActionIconButton.edit(onPressed: onAbrir) : AppActionIconButton.visualizar(onPressed: onAbrir),
      if (onAcao != null && EncomendaAcoes.podeExcluir(e)) AppActionIconButton.delete(onPressed: () => onAcao!(EncomendaAcoes.excluir)),
    ];
    // No celular, em linhas de dois, para não espremer o card.
    final porLinha = telaEstreita(context) ? 2 : botoes.length;
    final acoes = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < botoes.length; i += porLinha) ...[
          if (i > 0) const SizedBox(height: 4),
          Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: botoes.skip(i).take(porLinha).toList()),
        ],
      ],
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onAbrir,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Ink(
          decoration: registroCardDecoration(context, destaque: destaque),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Nº ${e.id}${e.cliente.isEmpty ? '' : ' • ${e.cliente}'}',
                      style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700),
                    ),
                    Text([if (e.evento.isNotEmpty) e.evento, e.tipoNome].join(' • '), style: t.bodyMedium),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: 4,
                      children: [
                        SeloEncomenda.status(context, e.status),
                        if (e.status == EncomendaCodigos.confirmada && faltas.isNotEmpty) SeloFaltaEstoque(faltas),
                        if (e.saldoVencido(hoje)) SeloEncomenda(icon: Icons.warning_rounded, texto: 'Saldo vencido', cor: corAtraso(context)),
                        if (e.devolucaoPendente)
                          SeloEncomenda(icon: Icons.replay_rounded, texto: 'Devolução pendente', cor: corAtraso(context)),
                        if (e.orcamentoVencido(hoje)) SeloEncomenda(icon: Icons.timer_off_rounded, texto: 'Orçamento vencido', cor: corAviso(context)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (e.entrega != null)
                      Row(
                        children: [
                          Icon(Icons.event_rounded, size: 16, color: cs.onSurfaceVariant),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${e.row['formaentrega'] == PedidoCodigos.entregaRetirada ? 'Retirada' : e.entregaNoEvento ? 'Entrega no evento' : 'Entrega'} '
                              '${dataComSemana(e.entrega!)} ${formatarDataHoraBr(e.entrega).substring(11)}',
                              style: leve,
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: 2,
                      children: [
                        valor('Total', e.total, forte: true),
                        if (e.recebido > 0) valor('Recebido', e.recebido),
                        if (!e.cancelada && e.status != EncomendaCodigos.orcamento) valor('Saldo', e.saldo),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              posicao == null ? acoes : AcoesComPosicao(acoes: [acoes], posicao: posicao!, total: total!),
            ],
          ),
        ),
      ),
    );
  }
}
