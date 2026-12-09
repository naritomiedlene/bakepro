import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/pages/pedidos/pedido_cancelar_dialog.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Lista de pedidos da empresa, mais recentes primeiro, com filtro por status.
class PedidoListPage extends StatefulWidget {
  const PedidoListPage({super.key});

  @override
  State<PedidoListPage> createState() => _PedidoListPageState();
}

class _PedidoListPageState extends State<PedidoListPage> with RegistroDestaqueMixin {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];

  /// null = em andamento (tudo menos Despachado e Cancelado).
  String? _filtroStatus;
  static const _todos = '*';

  @override
  void initState() {
    super.initState();
    _load();
    pedidosAlterados.addListener(_onPedidosAlterados);
  }

  @override
  void dispose() {
    pedidosAlterados.removeListener(_onPedidosAlterados);
    super.dispose();
  }

  void _onPedidosAlterados() {
    if (mounted) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    final showSpinner = !silent || _rows.isEmpty || _error != null;
    setState(() {
      if (showSpinner) _loading = true;
      _error = null;
    });
    try {
      final session = context.read<AppSessionController>();
      final empresaId = session.empresaId;
      var q = SupabaseConfig.client.from('pedido').select(
            '*, cliente:clienteid(nome), pedidokit(quantidade,precounitario), '
            'empresadelivery:empresadeliveryid(delivery:deliveryid(nome))',
          );
      if (empresaId != null && !session.isSuperAdmin) q = q.eq('empresaid', empresaId);
      final rows = await q.order('pedidoid', ascending: false).limit(300);
      if (!mounted) return;
      setState(() => _rows = List<Map<String, dynamic>>.from(rows));
    } catch (e) {
      debugPrint('Pedidos: falha ao carregar: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar os pedidos.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filtrados {
    final f = _filtroStatus;
    if (f == _todos) return _rows;
    if (f == null) {
      return _rows.where((r) {
        final s = r['status']?.toString();
        return s != PedidoCodigos.statusDespachado && s != PedidoCodigos.statusCancelado;
      }).toList();
    }
    return _rows.where((r) => r['status']?.toString() == f).toList();
  }

  int _contar(String? f) {
    final antes = _filtroStatus;
    _filtroStatus = f;
    final n = _filtrados.length;
    _filtroStatus = antes;
    return n;
  }

  Future<void> _novo() async {
    await context.push('/pedidos/novo');
    if (mounted) await _load(silent: true);
  }

  Future<void> _abrir(int id) async {
    marcarRegistroEditado(id);
    await context.push('/pedidos/$id');
    if (!mounted) return;
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  /// Botão do card: passa o pedido para o próximo status do fluxo.
  Future<void> _avancar(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final atual = row['status']?.toString();
    final proximo = PedidoCodigos.proximoStatus(atual);
    if (id is! num || proximo == null) return;
    final acao = PedidoCodigos.acaoAvancarLabel(atual)!;
    final pago = atual == PedidoCodigos.statusAguardandoPagamento;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$acao?'),
        content: Text(
          'O pedido nº ${id.toInt()} passa para "${PedidoCodigos.statusLabel(proximo)}".'
          '${pago ? '\n\nDepois de pago, o pedido não poderá mais ser editado, só visualizado.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Confirmar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'status': proximo,
        // Despachado: guarda a data/hora do envio (como na tela do pedido).
        if (proximo == PedidoCodigos.statusDespachado) 'dataenvio': gravarDataHora(DateTime.now()),
      },
      'Pedido nº ${id.toInt()}: ${PedidoCodigos.statusLabel(proximo)}.',
    );
  }

  /// Grava a mudança de status (e campos extras) e recarrega a lista.
  Future<bool> _gravarStatus(int id, Map<String, dynamic> dados, String mensagem) async {
    try {
      await SupabaseService.update('pedido', dados, filters: {'pedidoid': id});
      if (!mounted) return true;
      marcarRegistroEditado(id);
      await _load(silent: true);
      mostrarRegistroEditado();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensagem)));
      return true;
    } catch (e) {
      debugPrint('Pedidos: mudar status falhou: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível mudar o status do pedido.')));
      }
      return false;
    }
  }

  /// Desfaz um avanço feito por engano: volta para a etapa anterior.
  Future<void> _voltarEtapa(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final atual = row['status']?.toString();
    final anterior = PedidoCodigos.statusAnterior(atual);
    if (id is! num || anterior == null) return;
    final volta = anterior == PedidoCodigos.statusAguardandoPagamento;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Voltar etapa?'),
        content: Text(
          'O pedido nº ${id.toInt()} volta de "${PedidoCodigos.statusLabel(atual)}" para "${PedidoCodigos.statusLabel(anterior)}".'
          '${volta ? '\n\nO pedido volta a ser editável.' : ''}'
          '${atual == PedidoCodigos.statusDespachado ? '\n\nA data de envio registrada será apagada.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Não')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Voltar etapa')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {'status': anterior, if (atual == PedidoCodigos.statusDespachado) 'dataenvio': null},
      'Pedido nº ${id.toInt()}: ${PedidoCodigos.statusLabel(anterior)}.',
    );
  }

  /// Cancela o pedido: motivo sempre; se já pago, valor e data do reembolso.
  Future<void> _cancelar(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final status = row['status']?.toString();
    if (id is! num || !PedidoCodigos.podeCancelar(status)) return;
    final r = await mostrarCancelarPedido(context, pedidoId: id.toInt(), status: status, totalPedido: _totalDoPedido(row).toDouble());
    if (r == null || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'status': PedidoCodigos.statusCancelado,
        // De onde veio: permite reativar e saber se há reembolso a fazer.
        'statuscancelamento': status,
        'datacancelamento': gravarDataHora(DateTime.now()),
        'motivocancelamento': r.motivo,
        'valorreembolso': r.valorReembolso,
        'datareembolso': r.dataReembolso == null ? null : gravarDataHora(r.dataReembolso!),
      },
      r.valorReembolso == null && PedidoCodigos.cancelaComReembolso(status)
          ? 'Pedido nº ${id.toInt()} cancelado. Reembolso pendente.'
          : 'Pedido nº ${id.toInt()} cancelado.',
    );
  }

  /// Cancelado sem reembolso: volta a ser pedido ativo, no status de antes.
  Future<void> _reativar(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final antes = row['statuscancelamento']?.toString();
    if (id is! num ||
        !PedidoCodigos.podeReativar(row['status']?.toString(), antes, parsePtBrNumber(row['valorreembolso']))) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reativar pedido?'),
        content: Text(
          'O pedido nº ${id.toInt()} volta para "${PedidoCodigos.statusLabel(antes)}", como estava antes do cancelamento. '
          'O motivo do cancelamento será apagado.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Não')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Reativar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'status': antes,
        'statuscancelamento': null,
        'datacancelamento': null,
        'motivocancelamento': null,
        'valorreembolso': null,
        'datareembolso': null,
      },
      'Pedido nº ${id.toInt()} reativado: ${PedidoCodigos.statusLabel(antes)}.',
    );
  }

  /// Cancelado depois de pago: registra o reembolso feito ao cliente.
  Future<void> _registrarReembolso(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    if (id is! num) return;
    final r = await mostrarRegistrarReembolso(context, pedidoId: id.toInt(), totalPedido: _totalDoPedido(row).toDouble());
    if (r == null || r.valorReembolso == null || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'valorreembolso': r.valorReembolso,
        'datareembolso': gravarDataHora(r.dataReembolso ?? DateTime.now()),
      },
      'Pedido nº ${id.toInt()}: reembolso de ${formatPtBrCurrency(r.valorReembolso!)} registrado.',
    );
  }

  Future<void> _excluir(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['pedidoid'];
    if (id is! num) return;
    final cliente = ((row['cliente'] as Map?)?['nome'] ?? '').toString().trim();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir pedido?',
        recordIdentifier: 'Pedido nº ${id.toInt()}${cliente.isEmpty ? '' : ' • $cliente'}',
        message: 'Os kits do pedido também serão excluídos. Para manter o histórico, prefira mudar o status para Cancelado.\n\nEsta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;
    try {
      await SupabaseService.delete('pedidokit', filters: {'pedidoid': id});
      await SupabaseService.delete('pedido', filters: {'pedidoid': id});
      if (mounted) await _load(silent: true);
    } catch (e) {
      debugPrint('Pedidos: excluir falhou: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir o pedido.')));
    }
  }

  /// Filtro de status em combobox; cada opção mostra quantos pedidos tem, e
  /// ao lado fica a quantidade do filtro escolhido.
  static const _emAndamento = '';

  Widget _filtros(BuildContext context) {
    String rotulo(String label, String? valor) => '$label (${_contar(valor)})';
    final campo = SearchableSelectField<String>(
      options: [
        SearchableOption(value: _emAndamento, label: rotulo('Em andamento', null)),
        for (final st in PedidoCodigos.statusFluxo) SearchableOption(value: st, label: rotulo(PedidoCodigos.statusLabel(st), st)),
        SearchableOption(value: _todos, label: rotulo('Todos', _todos)),
      ],
      value: _filtroStatus ?? _emAndamento,
      onChanged: (v) => setState(() => _filtroStatus = v == _emAndamento ? null : v),
      decoration: const InputDecoration(labelText: 'Status'),
    );
    final n = _filtrados.length;
    return Row(
      children: [
        // Até 320px no computador; no celular encolhe para caber o contador ao lado.
        Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: campo)),
        const SizedBox(width: AppSpacing.sm),
        CountBadge(n == 1 ? '1 pedido' : '$n pedidos'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lista = _filtrados;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(onPressed: () => context.go('/'), icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface), tooltip: 'Voltar'),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text('Pedidos', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall))),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                const Spacer(),
                StackedListActions(isLoading: _loading, onRefresh: _load, onCreate: _novo),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (!_loading && _error == null && _rows.isNotEmpty) ...[
              _filtros(context),
              const SizedBox(height: AppSpacing.sm),
            ],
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
                      : lista.isEmpty
                          ? Center(
                              child: Text(
                                _rows.isEmpty ? 'Nenhum pedido cadastrado. Use "Novo".' : 'Nenhum pedido neste filtro.',
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.separated(
                              itemCount: lista.length,
                              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                              itemBuilder: (context, i) {
                                final row = lista[i];
                                return _PedidoCard(
                                  key: chaveDoRegistro(row['pedidoid']),
                                  row: row,
                                  posicao: i + 1,
                                  total: lista.length,
                                  destaque: registroEmDestaque(row['pedidoid']),
                                  onOpen: _abrir,
                                  onDelete: () => _excluir(row),
                                  onAvancar: () => _avancar(row),
                                  onVoltar: () => _voltarEtapa(row),
                                  onCancelar: () => _cancelar(row),
                                  onReativar: () => _reativar(row),
                                  onReembolso: () => _registrarReembolso(row),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PedidoCard extends StatelessWidget {
  const _PedidoCard({
    super.key,
    required this.row,
    required this.posicao,
    required this.total,
    required this.destaque,
    required this.onOpen,
    required this.onDelete,
    required this.onAvancar,
    required this.onVoltar,
    required this.onCancelar,
    required this.onReativar,
    required this.onReembolso,
  });

  final Map<String, dynamic> row;
  final int posicao;
  final int total;
  final bool destaque;
  final void Function(int id) onOpen;
  final VoidCallback onDelete;
  final VoidCallback onAvancar;
  final VoidCallback onVoltar;
  final VoidCallback onCancelar;
  final VoidCallback onReativar;
  final VoidCallback onReembolso;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final id = row['pedidoid'];
    final cliente = ((row['cliente'] as Map?)?['nome'] ?? '').toString().trim();
    final status = row['status']?.toString();
    final forma = row['formaentrega']?.toString();
    final app = (((row['empresadelivery'] as Map?)?['delivery'] as Map?)?['nome'] ?? '').toString().trim();
    final codigo = row['codigoexterno']?.toString().trim() ?? '';
    final entrega = lerDataHora(row['dataentrega']);
    final dataPedido = lerDataHora(row['datapedido']);
    final acao = PedidoCodigos.acaoAvancarLabel(status);
    final editavel = PedidoCodigos.podeEditar(status);

    final totalPedido = _totalDoPedido(row);
    final anterior = PedidoCodigos.statusAnterior(status);
    final cancelado = status == PedidoCodigos.statusCancelado;
    final dataCancelamento = lerDataHora(row['datacancelamento']);
    final motivo = row['motivocancelamento']?.toString().trim() ?? '';
    final reembolso = parsePtBrNumber(row['valorreembolso']);
    final dataReembolso = lerDataHora(row['datareembolso']);
    final statusAntes = row['statuscancelamento']?.toString();
    final podeReativar = PedidoCodigos.podeReativar(status, statusAntes, reembolso);
    final reembolsoPendente = PedidoCodigos.reembolsoPendente(status, statusAntes, reembolso);

    final corStatus = PedidoCodigos.statusColor(context, status);
    final formaTexto = switch (forma) {
      PedidoCodigos.entregaDelivery => [app.isEmpty ? 'Delivery' : app, if (codigo.isNotEmpty) 'nº $codigo'].join(' • '),
      PedidoCodigos.entregaApp => app.isEmpty ? 'Entregador de app' : 'Entregador $app',
      _ => PedidoCodigos.entregaLabel(forma),
    };

    final estreito = MediaQuery.sizeOf(context).width < 600;
    final fluxo = <Widget>[
      if (anterior != null)
        AppActionIconButton.voltarEtapa(
          tooltip: 'Voltar para "${PedidoCodigos.statusLabel(anterior)}" (desfazer)',
          onPressed: onVoltar,
        ),
      if (acao != null)
        AppActionIconButton.avancarStatus(icon: PedidoCodigos.acaoAvancarIcon(status), tooltip: acao, onPressed: onAvancar),
      if (reembolsoPendente) AppActionIconButton.reembolso(onPressed: onReembolso),
      if (podeReativar)
        AppActionIconButton.reativar(
          tooltip: 'Reativar pedido (volta para "${PedidoCodigos.statusLabel(statusAntes)}")',
          onPressed: onReativar,
        ),
      if (PedidoCodigos.podeCancelar(status))
        AppActionIconButton.cancelar(
          tooltip: PedidoCodigos.cancelaComReembolso(status) ? 'Cancelar pedido com reembolso ao cliente' : 'Cancelar pedido',
          onPressed: onCancelar,
        ),
    ];
    final registro = <Widget>[
      // Lápis enquanto não pago; depois, olho (só visualização).
      editavel
          ? AppActionIconButton.edit(onPressed: id is num ? () => onOpen(id.toInt()) : null)
          : AppActionIconButton.visualizar(onPressed: id is num ? () => onOpen(id.toInt()) : null),
      // Lixeira só antes do pagamento; depois, cancelar mantém o histórico.
      if (PedidoCodigos.podeExcluir(status)) AppActionIconButton.delete(onPressed: onDelete),
    ];

    return InkWell(
      onTap: id is num ? () => onOpen(id.toInt()) : null,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        decoration: registroCardDecoration(context, destaque: destaque),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Nº ${id is num ? id.toInt() : ''}${cliente.isEmpty ? '' : ' • $cliente'}',
                          style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700),
                        ),
                        _Selo(icon: PedidoCodigos.statusIcon(status), texto: PedidoCodigos.statusLabel(status), cor: corStatus),
                        // Cancelado: em que status estava e se falta reembolsar.
                        if (cancelado && statusAntes != null)
                          _Selo(
                            icon: PedidoCodigos.statusIcon(statusAntes),
                            texto: 'Estava em: ${PedidoCodigos.statusLabel(statusAntes)}',
                            cor: cs.onSurfaceVariant,
                          ),
                        if (reembolsoPendente)
                          _Selo(
                            icon: Icons.currency_exchange_rounded,
                            texto: 'Reembolso pendente',
                            cor: Theme.of(context).brightness == Brightness.dark
                                ? AppStatusColors.materiaisActionDark
                                : AppStatusColors.materiaisActionLight,
                          ),
                      ],
                    ),
                    if (dataPedido != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Pedido em ${formatarDataHoraBr(dataPedido)}',
                        style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xs),
                    // Uma linha: entrega, valor e o ícone da próxima ação (dica no hover).
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _Chip(
                          icon: PedidoCodigos.entregaIcon(forma),
                          texto: [formaTexto, if (entrega != null) formatarDataHoraBr(entrega)].join(' • '),
                        ),
                        _Chip(icon: Icons.payments_rounded, texto: formatPtBrCurrency(totalPedido), forte: true),
                      ],
                    ),
                    if (cancelado && (dataCancelamento != null || motivo.isNotEmpty || reembolso != null)) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        [
                          if (dataCancelamento != null) 'Cancelado em ${formatarDataHoraBr(dataCancelamento)}',
                          if (reembolso != null)
                            'Reembolso ${formatPtBrCurrency(reembolso)}${dataReembolso == null ? '' : ' em ${formatarDataBr(dataReembolso)}'}',
                          if (motivo.isNotEmpty) 'Motivo: $motivo',
                        ].join(' • '),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic),
                      ),
                    ],
                  ],
                ),
              ),
              AcoesComPosicao(
                posicao: posicao,
                total: total,
                acoes: [
                  // Ícones do fluxo ao lado do lápis; no celular, numa linha
                  // acima do lápis/lixeira para não espremer o card.
                  if (estreito && fluxo.isNotEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(mainAxisSize: MainAxisSize.min, children: _comEspaco(fluxo)),
                        const SizedBox(height: 4),
                        Row(mainAxisSize: MainAxisSize.min, children: _comEspaco(registro)),
                      ],
                    )
                  else
                    ..._comEspaco([...fluxo, ...registro]),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Etiqueta de uma linha do card do pedido (entrega, valor).
class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.texto, this.forte = false});

  final IconData icon;
  final String texto;
  final bool forte;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              texto,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.bodySmall?.copyWith(
                color: forte ? cs.onSurface : cs.onSurfaceVariant,
                fontWeight: forte ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Total do pedido: kits (quantidade × preço) + frete.
num _totalDoPedido(Map<String, dynamic> row) {
  num totalKits = 0;
  for (final k in (row['pedidokit'] as List? ?? const [])) {
    if (k is! Map) continue;
    totalKits += (parsePtBrNumber(k['quantidade']) ?? 0) * (parsePtBrNumber(k['precounitario']) ?? 0);
  }
  return totalKits + (parsePtBrNumber(row['valorfrete']) ?? 0);
}

/// Botões lado a lado com 4px entre eles.
List<Widget> _comEspaco(List<Widget> botoes) => [
      for (var i = 0; i < botoes.length; i++) ...[
        if (i > 0) const SizedBox(width: 4),
        botoes[i],
      ],
    ];

/// Selo pequeno com ícone e texto (status do pedido e avisos).
class _Selo extends StatelessWidget {
  const _Selo({required this.icon, required this.texto, required this.cor});

  final IconData icon;
  final String texto;
  final Color cor;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: cor.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: cor),
          const SizedBox(width: 4),
          Text(texto, style: t.labelSmall?.copyWith(color: cor, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
