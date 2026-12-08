import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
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

  Widget _filtros(BuildContext context) {
    Widget chip(String label, String? valor) {
      final sel = _filtroStatus == valor;
      return Padding(
        padding: const EdgeInsets.only(right: AppSpacing.xs),
        child: ChoiceChip(
          label: Text('$label (${_contar(valor)})'),
          selected: sel,
          onSelected: (_) => setState(() => _filtroStatus = valor),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          chip('Em andamento', null),
          for (final s in PedidoCodigos.statusFluxo) chip(PedidoCodigos.statusLabel(s), s),
          chip('Todos', _todos),
        ],
      ),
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
  });

  final Map<String, dynamic> row;
  final int posicao;
  final int total;
  final bool destaque;
  final void Function(int id) onOpen;
  final VoidCallback onDelete;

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

    num totalKits = 0;
    for (final k in (row['pedidokit'] as List? ?? const [])) {
      if (k is! Map) continue;
      totalKits += (parsePtBrNumber(k['quantidade']) ?? 0) * (parsePtBrNumber(k['precounitario']) ?? 0);
    }
    final frete = parsePtBrNumber(row['valorfrete']) ?? 0;
    final totalPedido = totalKits + frete;

    final corStatus = PedidoCodigos.statusColor(context, status);
    final formaTexto = switch (forma) {
      PedidoCodigos.entregaDelivery => [app.isEmpty ? 'Delivery' : app, if (codigo.isNotEmpty) 'nº $codigo'].join(' • '),
      PedidoCodigos.entregaApp => app.isEmpty ? 'Entregador de app' : 'Entregador $app',
      _ => PedidoCodigos.entregaLabel(forma),
    };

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
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: corStatus.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            border: Border.all(color: corStatus.withValues(alpha: 0.6)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(PedidoCodigos.statusIcon(status), size: 14, color: corStatus),
                              const SizedBox(width: 4),
                              Text(PedidoCodigos.statusLabel(status), style: t.labelSmall?.copyWith(color: corStatus, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(PedidoCodigos.entregaIcon(forma), size: 16, color: cs.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            [formaTexto, if (entrega != null) formatarDataHoraBr(entrega)].join(' • '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(formatPtBrCurrency(totalPedido), style: t.bodySmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              AcoesComPosicao(
                posicao: posicao,
                total: total,
                acoes: [
                  AppActionIconButton.delete(onPressed: onDelete),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
