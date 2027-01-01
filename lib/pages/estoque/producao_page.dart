import 'dart:async';

import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/pages/estoque/producao_faltas.dart';
import 'package:bakepro/pages/estoque/producao_registrar.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr, formatarDataHoraBr;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Filtro da lista por status. [codigo] null = todos.
enum _Filtro {
  registradas('R', 'Registrada', 'Período previsto'),
  produzidas('F', 'Produzida', 'Período da produção'),
  canceladas('C', 'Cancelada', 'Período previsto'),
  todas(null, 'Todos os status', 'Período');

  const _Filtro(this.codigo, this.nome, this.rotuloPeriodo);

  final String? codigo;
  final String nome;
  final String rotuloPeriodo;
}

/// Produções de bases prontas e de produtos.
class ProducaoPage extends StatefulWidget {
  const ProducaoPage({super.key});

  @override
  State<ProducaoPage> createState() => _ProducaoPageState();
}

class _ProducaoPageState extends State<ProducaoPage> with RegistroDestaqueMixin {
  bool _loading = true;
  String? _error;
  List<Producao> _rows = const [];
  _Filtro _filtro = _Filtro.registradas;

  /// Cada status guarda o seu período. null = todas as datas.
  final Map<_Filtro, DateTimeRange?> _periodos = {_Filtro.produzidas: _ultimos30Dias()};
  final _busca = TextEditingController();

  /// Quantas há em cada status, no período dele. Vazio = ainda não contou.
  Map<_Filtro, int> _quantidades = const {};
  int _contagem = 0;

  static DateTimeRange _ultimos30Dias() {
    final hoje = hojeSemHora();
    return DateTimeRange(start: hoje.subtract(const Duration(days: 30)), end: hoje);
  }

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

  /// Sem a contagem, o filtro funciona igual, só sem os números.
  Future<void> _contar(int empresaId) async {
    final vez = ++_contagem;
    Map<_Filtro, int> quantidades;
    try {
      final n = await Future.wait([
        for (final f in _Filtro.values)
          ProducaoService.contar(empresaId, status: f.codigo, de: _periodos[f]?.start, ate: _periodos[f]?.end),
      ]);
      quantidades = {for (final f in _Filtro.values) f: n[f.index]};
    } catch (e) {
      debugPrint('Produção: contagem por status falhou: $e');
      quantidades = const {};
    }
    if (mounted && vez == _contagem) setState(() => _quantidades = quantidades);
  }

  Future<void> _load({bool silent = false}) async {
    final empresaId = _empresaId;
    if (empresaId != null) unawaited(_contar(empresaId));
    final filtro = _filtro, periodo = _periodos[_filtro];
    setState(() {
      if (!silent || _rows.isEmpty) _loading = true;
      _error = null;
    });
    try {
      if (empresaId == null) throw StateError('sem empresa');
      final rows = await ProducaoService.listar(empresaId, status: filtro.codigo, de: periodo?.start, ate: periodo?.end);
      // Mudou o filtro enquanto carregava: vale a consulta mais nova.
      if (!mounted || filtro != _filtro || periodo != _periodos[_filtro]) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Produção: falha ao carregar: $e');
      if (!mounted || filtro != _filtro || periodo != _periodos[_filtro]) return;
      setState(() {
        _error = 'Não foi possível carregar as produções.';
        _loading = false;
      });
    }
  }

  Future<void> _periodo() async {
    final hoje = DateTime.now();
    final p = await showDateRangePicker(
      context: context,
      firstDate: DateTime(hoje.year - 5),
      // Só a produzida não pode ter data futura.
      lastDate: _filtro == _Filtro.produzidas ? hoje : DateTime(hoje.year + 2, 12, 31),
      initialDateRange: _periodos[_filtro] ?? _ultimos30Dias(),
      helpText: _filtro.rotuloPeriodo,
    );
    if (p == null || !mounted) return;
    await _filtrar(_filtro, p);
  }

  Future<void> _filtrar(_Filtro filtro, DateTimeRange? periodo) {
    _filtro = filtro;
    _periodos[filtro] = periodo;
    return _load();
  }

  Future<void> _produzir() async {
    final empresaId = _empresaId;
    if (empresaId == null) return;
    final p = await mostrarRegistrarProducao(context, empresaId: empresaId);
    if (p == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Produção registrada. Quando ficar pronta, marque como produzida.')));
    // A lista mostra as registradas, com a que acabou de entrar.
    _busca.clear();
    final recarga = _filtrar(_Filtro.registradas, null);
    await _conferirFaltas(empresaId, p);
    await recarga;
  }

  /// Avisa se o estoque não chega para o que acabou de ser registrado ou alterado ([feito]).
  Future<void> _conferirFaltas(int empresaId, PreparoProducao p, {String feito = 'registrada'}) async {
    final titulo = '${p.linha.qtd(p.prevista)} de "${p.linha.nome}"';
    final List<FaltaProducao> faltas;
    try {
      faltas = await ProducaoService.faltas(empresaId, p.linha.id, p.prevista);
    } catch (e) {
      debugPrint('Produção: conferir faltas falhou: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Produção $feito, mas não foi possível conferir se há itens faltando.')));
      return;
    }
    if (faltas.isEmpty || !mounted) return;
    if (!await avisarFaltasProducao(context, faltas: faltas, titulo: titulo, feito: feito) || !mounted) return;
    await mostrarFaltasProducao(context, empresaId: empresaId, estoqueId: p.linha.id, quantidade: p.prevista, titulo: titulo);
  }

  void _faltas(Producao p) {
    final empresaId = _empresaId;
    if (empresaId == null) return;
    marcarRegistroEditado(p.id);
    mostrarFaltasProducao(context, empresaId: empresaId, estoqueId: p.estoqueId, quantidade: p.prevista, titulo: '${p.qtd(p.prevista)} de "${p.nome}"');
  }

  void _ver(Producao p) {
    marcarRegistroEditado(p.id);
    showDialog<void>(context: context, builder: (_) => _DetalheProducao(producao: p));
  }

  Future<void> _editar(Producao p) async {
    final empresaId = _empresaId;
    if (empresaId == null) return;
    marcarRegistroEditado(p.id);
    final novo = await mostrarRegistrarProducao(context, empresaId: empresaId, producao: p, editar: true);
    if (novo == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Produção nº ${p.id} alterada.')));
    final recarga = _load(silent: true);
    if (novo.prevista != p.prevista) await _conferirFaltas(empresaId, novo, feito: 'alterada');
    await recarga;
    mostrarRegistroEditado();
  }

  Future<void> _marcar(Producao p) async {
    final empresaId = _empresaId;
    if (empresaId == null) return;
    marcarRegistroEditado(p.id);
    if (await mostrarRegistrarProducao(context, empresaId: empresaId, producao: p) == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Produção nº ${p.id} produzida. O estoque foi atualizado.')));
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  Future<void> _voltar(Producao p) {
    final junto = [for (final x in _rows) if (x.paiId == p.id && x.feita) x.nome];
    return _mudar(
      p,
      titulo: 'Voltar a produção nº ${p.id} para registrada?',
      texto: 'O que foi usado volta para os mesmos lotes, e ${p.qtd(p.produzida)} de "${p.nome}" saem do estoque.'
          '${junto.isEmpty ? '' : ' Também será desfeito o que foi feito junto: ${junto.join(', ')}.'}',
      confirmar: 'Desfazer produção',
      acao: ProducaoService.voltar,
      feito: 'Produção nº ${p.id} voltou para registrada.',
      falha: 'Não foi possível voltar a produção.',
    );
  }

  Future<void> _cancelar(Producao p) => _mudar(
        p,
        titulo: 'Cancelar a produção nº ${p.id}?',
        texto: '${p.qtd(p.prevista)} de "${p.nome}". O estoque não muda: esta produção está só registrada.',
        confirmar: 'Cancelar produção',
        acao: ProducaoService.cancelar,
        feito: 'Produção nº ${p.id} cancelada.',
        falha: 'Não foi possível cancelar a produção.',
      );

  Future<void> _mudar(
    Producao p, {
    required String titulo,
    required String texto,
    required String confirmar,
    required Future<void> Function(int id) acao,
    required String feito,
    required String falha,
  }) async {
    marcarRegistroEditado(p.id);
    if (!await confirmarEncomenda(context, titulo: titulo, texto: texto, confirmar: confirmar)) return;
    String aviso;
    var falhou = false;
    try {
      await acao(p.id);
      aviso = feito;
    } catch (e) {
      debugPrint('Produção: "$confirmar" em ${p.id} falhou: $e');
      aviso = EstoqueService.mensagem(e, falha);
      falhou = true;
    }
    if (!mounted) return;
    // A recusa merece mais que uma faixa que some.
    if (falhou) {
      var saidas = const <SaidaDaProducao>[];
      // Textos de app_producao_voltar (sql/estoque_producao.sql).
      if (aviso.contains('foi movida para outro local') || aviso.contains('já saiu do estoque')) {
        try {
          saidas = await ProducaoService.saidas(p);
        } catch (e) {
          debugPrint('Produção: saídas de ${p.id} falhou: $e');
        }
        if (!mounted) return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => saidas.isNotEmpty
            ? _NaoVolta(producao: p, saidas: saidas)
            : AlertDialog(
                title: Text('A produção nº ${p.id} não mudou'),
                content: Text(aviso),
                actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Entendi'))],
              ),
      );
      if (!mounted) return;
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(aviso)));
    }
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  Widget _lista(List<Producao> lista) {
    final cs = Theme.of(context).colorScheme;
    final admin = context.watch<AppSessionController>().isAdminEmpresa;
    final datas = _periodos[_filtro];
    final status = DropdownButtonFormField<_Filtro>(
      key: ValueKey(_filtro),
      initialValue: _filtro,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Status'),
      items: [for (final f in _Filtro.values) DropdownMenuItem(value: f, child: Text(_quantidades[f] == null ? f.nome : '${f.nome} (${_quantidades[f]})', maxLines: 1, overflow: TextOverflow.ellipsis))],
      onChanged: (f) {
        if (f != null && f != _filtro) _filtrar(f, _periodos[f]);
      },
    );
    final periodo = CampoDataEncomenda(
      rotulo: _filtro.rotuloPeriodo,
      texto: datas == null ? 'Todas as datas' : '${formatarDataBr(datas.start)} a ${formatarDataBr(datas.end)}',
      onTap: _periodo,
      onLimpar: datas == null ? null : () => _filtrar(_filtro, null),
    );
    final busca = TextField(
      controller: _busca,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: 'Nome ou número',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _busca.text.isEmpty
            ? null
            : IconButton(tooltip: 'Limpar busca', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_busca.clear)),
      ),
    );
    final contador = CountBadge(lista.length == 1 ? '1 produção' : '${lista.length} produções');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (telaEstreita(context)) ...[
          status,
          const SizedBox(height: AppSpacing.sm),
          periodo,
          const SizedBox(height: AppSpacing.sm),
          Row(spacing: AppSpacing.sm, children: [Expanded(child: busca), contador]),
        ] else
          Row(spacing: AppSpacing.sm, children: [Expanded(flex: 3, child: status), Expanded(flex: 5, child: periodo), Expanded(flex: 4, child: busca), contador]),
        if (_rows.length == ProducaoService.limite) ...[
          const SizedBox(height: AppSpacing.sm),
          const AvisoEncomenda('Só as ${ProducaoService.limite} produções mais recentes aparecem. Escolha um período menor.'),
        ],
        const SizedBox(height: AppSpacing.sm),
        Expanded(
          child: lista.isEmpty
              ? Center(
                  child: Text(
                    _busca.text.trim().isNotEmpty
                        ? 'Nenhuma produção com este nome ou número.'
                        : 'Nenhuma produção${_filtro.codigo == null ? '' : ' ${_filtro.nome.toLowerCase()}'}${datas == null ? '' : ' neste período'}.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  itemCount: lista.length,
                  separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                  itemBuilder: (_, i) {
                    final p = lista[i];
                    return _ProducaoCard(
                      key: chaveDoRegistro(p.id),
                      producao: p,
                      destaque: registroEmDestaque(p.id),
                      posicao: i + 1,
                      total: lista.length,
                      onVer: () => _ver(p),
                      onEditar: p.registrada ? () => _editar(p) : null,
                      onFaltas: p.registrada ? () => _faltas(p) : null,
                      onMarcar: p.registrada ? () => _marcar(p) : null,
                      onVoltar: admin && p.feita && p.paiId == null ? () => _voltar(p) : null,
                      onCancelar: p.registrada ? () => _cancelar(p) : null,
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
    final busca = semAcentoMinusculo(_busca.text.trim());
    final lista = [
      for (final p in _rows)
        if (busca.isEmpty || semAcentoMinusculo(p.nome).contains(busca) || '${p.id}' == busca) p,
    ];
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => context.canPop() ? context.pop() : context.go(context.read<AppSessionController>().rotaDoMenu('producao')),
                  icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                  tooltip: 'Voltar para o menu',
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text('Produção', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall))),
                const AjudaBotao('producao'),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: StackedListActions(
                isLoading: _loading,
                onRefresh: _load,
                leadingActions: [
                  FilledButton.icon(
                    onPressed: _loading ? null : _produzir,
                    icon: const Icon(Icons.blender_rounded),
                    label: const Text('Produzir'),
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

class _ProducaoCard extends StatelessWidget {
  const _ProducaoCard({
    super.key,
    required this.producao,
    required this.destaque,
    required this.posicao,
    required this.total,
    required this.onVer,
    required this.onEditar,
    required this.onFaltas,
    required this.onMarcar,
    required this.onVoltar,
    required this.onCancelar,
  });

  final Producao producao;
  final bool destaque;
  final int posicao;
  final int total;
  final VoidCallback onVer;
  final VoidCallback? onEditar;
  final VoidCallback? onFaltas;
  final VoidCallback? onMarcar;
  final VoidCallback? onVoltar;
  final VoidCallback? onCancelar;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final p = producao;
    final soPrevista = p.registrada || (p.cancelada && p.produzida == 0);
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final dados = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(p.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
        Text(['Nº ${p.id}', formatarDataBr(p.data), p.ehProduto ? 'Produto' : 'Base pronta', if (p.usuario.isNotEmpty) p.usuario].join(' • '), style: leve),
        const SizedBox(height: 4),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: 4,
          children: [
            if (p.registrada) SeloEncomenda(icon: Icons.schedule_rounded, texto: 'Registrada', cor: corAviso(context)),
            if (p.feita) SeloEncomenda(icon: Icons.check_circle_rounded, texto: 'Produzida', cor: corLembrete(context)),
            if (p.cancelada) SeloEncomenda(icon: Icons.block_rounded, texto: 'Cancelada', cor: corAtraso(context)),
            if (p.paiId != null) SeloEncomenda(icon: Icons.link_rounded, texto: 'Feita junto com a nº ${p.paiId}', cor: cs.tertiary),
          ],
        ),
        const SizedBox(height: 4),
        // Cancelada sem ter rendido nada: mostra o que estava previsto.
        Text.rich(TextSpan(children: [
          TextSpan(text: soPrevista ? 'Previsto ' : 'Rendeu ', style: leve),
          TextSpan(text: p.qtd(soPrevista ? p.prevista : p.produzida), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w800)),
          if (!soPrevista && p.produzida != p.prevista) TextSpan(text: '  previsto ${p.qtd(p.prevista)}', style: leve),
        ])),
        if (p.observacao.isNotEmpty) Text(p.observacao, style: leve),
      ],
    );
    final acoes = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        AppActionIconButton.visualizar(onPressed: onVer, tooltip: 'Ver o que foi usado'),
        if (onEditar != null) AppActionIconButton.edit(onPressed: onEditar, tooltip: 'Editar produção'),
        if (onFaltas != null) AppActionIconButton.itensFaltantes(onPressed: onFaltas),
        if (onVoltar != null) AppActionIconButton.voltarEtapa(onPressed: onVoltar, tooltip: 'Voltar para "Registrada" (desfazer)'),
        if (onMarcar != null)
          AppActionIconButton.avancarStatus(icon: Icons.check_circle_outline_rounded, tooltip: 'Marcar como produzida', onPressed: onMarcar),
        if (onCancelar != null) AppActionIconButton.cancelar(onPressed: onCancelar, tooltip: 'Cancelar produção'),
      ],
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onVer,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Ink(
          decoration: registroCardDecoration(context, destaque: destaque),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: telaEstreita(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    dados,
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [acoes, Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: PosicaoBadge(posicao: posicao, total: total)))],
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

/// O que a produção usou e onde ficou o que rendeu.
class _DetalheProducao extends StatefulWidget {
  const _DetalheProducao({required this.producao});

  final Producao producao;

  @override
  State<_DetalheProducao> createState() => _DetalheProducaoState();
}

class _DetalheProducaoState extends State<_DetalheProducao> {
  List<ProducaoMov>? _movs;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final m = await ProducaoService.movimentos(widget.producao);
      if (mounted) setState(() => _movs = m);
    } catch (e) {
      debugPrint('Produção: detalhe falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar a produção.');
    }
  }

  Widget _mov(ProducaoMov m) {
    final t = Theme.of(context).textTheme;
    final leve = t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.nome, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                Text(['Lote ${m.loteId}', m.local, m.validade == null ? 'sem validade' : 'validade ${formatarDataBr(m.validade!)}'].join(' • '), style: leve),
                if (m.observacao.isNotEmpty) Text(m.observacao, style: leve),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(m.qtd, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(formatPtBrCurrency(m.valor), style: leve),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.producao;
    final t = Theme.of(context).textTheme;
    final movs = _movs ?? const <ProducaoMov>[];
    List<Widget> parte(String titulo, String tipo) {
      final lista = [for (final m in movs) if (m.tipo == tipo) m];
      if (lista.isEmpty) return const [];
      return [
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(titulo, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ),
        for (final m in lista) _mov(m),
        const Divider(height: 1),
      ];
    }

    return JanelaEstoque(
      titulo: 'Produção nº ${p.id}',
      subtitulo: '${p.nome} • registrada em ${formatarDataHoraBr(p.registro)}',
      largura: 560,
      corpo: CarregandoOuErro(
        carregando: _movs == null && _erro == null,
        erro: _erro,
        onTentar: _carregar,
        child: ListView(
          children: [
            if (p.cancelada && movs.isNotEmpty) const AvisoEncomenda('Produção cancelada: o que está aqui foi desfeito no estoque.'),
            if (movs.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Text(
                  p.registrada
                      ? 'Previsto: ${p.qtd(p.prevista)}. Ainda não foi marcada como produzida, por isso nada mudou no estoque.'
                      : 'Nada foi movimentado no estoque.',
                ),
              ),
            ...parte('Ficou pronto', 'P'),
            ...parte('Foi usado', 'U'),
            ...parte('Sobra descartada', 'D'),
          ],
        ),
      ),
    );
  }
}

/// Parte do que foi feito já saiu do lote: o que saiu e o que dá para fazer.
class _NaoVolta extends StatelessWidget {
  const _NaoVolta({required this.producao, required this.saidas});

  final Producao producao;
  final List<SaidaDaProducao> saidas;

  String _saida(SaidaDaProducao s) => [
        '${formatarQuantidade(s.quantidade)} ${s.unidade} de "${s.nome}"',
        if (s.tipo == 'V' && s.pedidoId != null)
          '${s.pedido}, ${s.ehEncomenda ? 'embalada' : 'embalado'}'
        else if (s.tipo == 'U' && s.producaoId != null)
          'usado na produção nº ${s.producaoId}'
        else
          (EstoqueCodigos.tiposMov[s.tipo] ?? s.tipo).toLowerCase(),
        formatarDataHoraBr(s.data),
      ].join(' • ');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final temVolta = saidas.every((s) => s.temVolta);
    Widget lista(String titulo, IconData icone, Color cor, List<String> linhas) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: AppSpacing.md),
            Text(titulo, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: cor)),
            for (final l in linhas)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icone, size: 20, color: cor),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text(l, style: t.bodyMedium)),
                  ],
                ),
              ),
          ],
        );
    return AlertDialog(
      title: Text('A produção nº ${producao.id} não pode voltar${temVolta ? ' ainda' : ''}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Parte do que foi feito nesta produção já saiu do lote. Nada foi alterado.'),
              lista('O que saiu', Icons.output_rounded, cs.onSurface, [for (final s in saidas) _saida(s)]),
              if (temVolta) ...[
                lista('Para voltar', Icons.undo_rounded, cs.tertiary, [
                  // {}: o mesmo pedido pode ter levado mais de um item.
                  for (final p in {for (final s in saidas) if (s.tipo == 'V') (s.pedido, s.ehEncomenda)})
                    'Volte ${p.$2 ? 'a' : 'o'} ${p.$1} para antes de "${p.$2 ? 'Embalada' : 'Embalado'}", com a seta em ${p.$2 ? 'Encomendas' : 'Pedidos'}. O que saiu volta para o lote.',
                  for (final id in {for (final s in saidas) if (s.tipo == 'U') s.producaoId})
                    'Volte antes a produção nº $id para "Registrada".',
                  'Depois, volte esta produção.',
                ]),
                lista('Se o que saiu está certo', Icons.check_circle_outline_rounded, cs.onSurfaceVariant, const [
                  'Não volte nada. Para corrigir só a quantidade, use Contar, no estoque.',
                ]),
              ] else ...[
              lista('Não pode', Icons.block_rounded, cs.error, [
                'Voltar para "Registrada" nem cancelar.${saidas.any((s) => s.tipo == 'T') ? ' Mover de volta não muda isso.' : ''}',
              ]),
              lista('Pode', Icons.check_circle_outline_rounded, cs.tertiary, const [
                'Corrigir a quantidade: use Contar, no estoque.',
                'Acertar os ingredientes, se foram baixados errado: conte cada um. Eles não voltam sozinhos.',
                'Corrigir a validade ou o local: use o lápis, em Lotes.',
                'Lançar como perda o que estragou.',
              ]),
              ],
            ],
          ),
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Entendi'))],
    );
  }
}
