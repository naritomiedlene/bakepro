import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/services/item_custo_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// "Ver custos" do item (só leitura): o custo em uso nas receitas e a compra
/// que o definiu, o anterior, o médio e o último, as compras do item com o
/// custo de cada uma na unidade de uso e o histórico das trocas de custo.
///
/// O histórico (itemcustohistorico) não guarda a compra; ela é achada pelo
/// valor: a compra mais recente cujo custo na unidade de uso bate com o custo.
class ItemCustosVerSheet extends StatefulWidget {
  const ItemCustosVerSheet({super.key, required this.itemId});

  final int itemId;

  static Future<void> abrir(BuildContext context, int itemId) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 680),
        builder: (_) => ItemCustosVerSheet(itemId: itemId),
      );

  @override
  State<ItemCustosVerSheet> createState() => _ItemCustosVerSheetState();
}

/// Um item de compra do item, com o custo convertido para a unidade de uso.
class _CompraDoItem {
  _CompraDoItem(this.row);

  final Map<String, dynamic> row;

  Map<String, dynamic> get _compra => row['compra'] is Map ? Map<String, dynamic>.from(row['compra'] as Map) : const {};
  Map<String, dynamic> get embalagem => row['embalagem'] is Map ? Map<String, dynamic>.from(row['embalagem'] as Map) : const {};

  DateTime? get data => DateTime.tryParse(_compra['datacompra']?.toString() ?? '');
  String get numeroNf => _compra['numeronf']?.toString().trim() ?? '';
  String get fornecedor {
    final f = _compra['fornecedor'];
    return (f is Map ? f['nomefantasia'] : null)?.toString().trim() ?? '';
  }

  int get id => (row['compraitemid'] as num?)?.toInt() ?? 0;
  num get quantidade => ItemCustoService.valor(row, 'quantidade') ?? 0;
  num get valorEmbalagem => ItemCustoService.valor(row, 'valorunitario') ?? 0;

  /// Custo na unidade de uso (R$/g...), como o banco calcula: valor ÷ qtd. de uso por embalagem.
  num? get custoUso {
    final porEmb = EmbalagemCompraService.qtdUsoPorEmbalagem(embalagem);
    if (porEmb == null || porEmb <= 0) return null;
    return double.parse((valorEmbalagem / porEmb).toStringAsFixed(4));
  }

  /// "12/12/2026 · Atacadão · NF 1234".
  String get cabecalho => [
        _dataTxt(data),
        fornecedor,
        if (numeroNf.isNotEmpty) 'NF $numeroNf',
      ].where((s) => s.isNotEmpty).join(' · ');
}

String _dataTxt(DateTime? d) {
  if (d == null) return '';
  String dois(int n) => n.toString().padLeft(2, '0');
  return '${dois(d.day)}/${dois(d.month)}/${d.year}';
}

String _dataHoraTxt(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  String dois(int n) => n.toString().padLeft(2, '0');
  return '${_dataTxt(l)} ${dois(l.hour)}:${dois(l.minute)}';
}

class _ItemCustosVerSheetState extends State<ItemCustosVerSheet> {
  Map<String, dynamic>? _item;
  List<_CompraDoItem> _compras = const [];
  List<Map<String, dynamic>> _historico = const [];
  int _dias = 90;
  bool _loading = true;
  String? _erro;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    try {
      final client = SupabaseConfig.client;
      final item = await client
          .from('item')
          .select('${ItemCustoService.select}, custoatualizadoem')
          .eq('itemid', widget.itemId)
          .maybeSingle();
      final compras = await client
          .from('compraitem')
          .select('compraitemid, quantidade, valorunitario, '
              'compra:compraid!inner(*, fornecedor:fornecedorid(nomefantasia)), '
              'embalagem:embalagemcompraid(descricao, qtditemporembalagem, conteudoitem, qtdusoporembalagem, '
              'marca:marcaid(nome), compraunidade:compraunidadeid(unidade), conteudounidade:conteudounidadeid(unidade))')
          .eq('itemid', widget.itemId)
          .limit(500);
      final historico = await client
          .from('itemcustohistorico')
          .select('datahora, custoantes, custodepois, origem')
          .eq('itemid', widget.itemId)
          .order('datahora', ascending: false)
          .limit(30);
      final dias = await ConfiguracaoService.lerCustoMedioDias(empresaId);

      // Compras excluídas (status X) não entram no custo: ficam fora da lista.
      final lista = [
        for (final r in List<Map<String, dynamic>>.from(compras))
          if ((r['compra'] is Map ? (r['compra'] as Map)['status'] : null)?.toString() != 'X') _CompraDoItem(r),
      ];
      // Mais recente primeiro (data da compra; empate = último lançado), como o banco escolhe o "último".
      lista.sort((a, b) {
        final c = (b.data ?? DateTime(0)).compareTo(a.data ?? DateTime(0));
        return c != 0 ? c : b.id.compareTo(a.id);
      });

      if (!mounted) return;
      setState(() {
        _item = item == null ? null : Map<String, dynamic>.from(item);
        _compras = lista;
        _historico = List<Map<String, dynamic>>.from(historico);
        _dias = dias;
      });
    } catch (e) {
      debugPrint('Carregar custos do item ${widget.itemId} falhou: $e');
      if (mounted) setState(() => _erro = kDebugMode ? 'Não foi possível carregar os custos.\n$e' : 'Não foi possível carregar os custos.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// A compra mais recente cujo custo na unidade de uso é [custo].
  _CompraDoItem? _compraDoCusto(num? custo) {
    if (custo == null) return null;
    final alvo = double.parse(custo.toStringAsFixed(4));
    return _compras.where((c) => c.custoUso == alvo).firstOrNull;
  }

  /// Compras que entram no médio: de (data da última compra − N dias) em diante.
  List<_CompraDoItem> get _comprasDoMedio {
    final ultima = _compras.where((c) => c.custoUso != null).firstOrNull?.data;
    if (ultima == null) return const [];
    final inicio = ultima.subtract(Duration(days: _dias));
    return _compras.where((c) => c.custoUso != null && c.data != null && c.data!.isAfter(inicio)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final item = _item;

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: DecoratedBox(
        // Borda padrão das janelas abertas por cima de uma tela.
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.45)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Custos do item', style: AppDestaque.tituloTela(context, t.titleLarge)?.copyWith(fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                    tooltip: 'Fechar',
                  ),
                ],
              ),
              if (item != null)
                Text(item['nome']?.toString() ?? '', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
              const SizedBox(height: AppSpacing.md),
              if (_loading)
                const Padding(padding: EdgeInsets.all(AppSpacing.xl), child: Center(child: CircularProgressIndicator()))
              else if (_erro != null)
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error))
              else if (item == null)
                Text('Item não encontrado.', style: t.bodySmall?.copyWith(color: cs.error))
              else
                Flexible(child: SingleChildScrollView(child: _conteudo(context, item))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _conteudo(BuildContext context, Map<String, dynamic> item) {
    final un = ItemCustoService.unidade(item);
    final atual = ItemCustoService.valor(item, 'custounitario');
    final ultimo = ItemCustoService.valor(item, 'custoultimo');
    final medio = ItemCustoService.valor(item, 'customedio');
    final anterior = ItemCustoService.valor(item, 'custoanterior');
    final origem = item['custoorigem']?.toString();
    final aplicadoEm = DateTime.tryParse(item['custoatualizadoem']?.toString() ?? '');

    // Compra que definiu o custo em uso (só quando veio de uma compra só).
    final compraAtual = origem == 'M' ? null : _compraDoCusto(atual);
    final doCadastro = origem == 'C' || origem == null;
    final compraAnterior = _compraDoCusto(anterior);
    final compraUltimo = _compras.where((c) => c.custoUso != null).firstOrNull;
    final doMedio = _comprasDoMedio;
    // Quando o anterior deixou de ser usado: a última troca que saiu dele.
    final trocaAnterior = _historico
        .where((h) => anterior != null && ItemCustoService.valor(h, 'custoantes') == anterior)
        .firstOrNull;

    final detalhesAtual = <String>[
      'Origem: ${ItemCustoService.origemLabel(origem)}${aplicadoEm != null ? ' · aplicado em ${_dataHoraTxt(aplicadoEm)}' : ''}',
      if (doCadastro) compraAtual == null ? 'Custo do cadastro do item (não veio de compra).' : 'Custo do cadastro do item, igual ao da compra:',
      if (compraAtual != null) '${doCadastro ? '' : 'Compra: '}${compraAtual.cabecalho}',
      if (compraAtual != null) _embalagemTxt(compraAtual),
      if (origem == 'M' && doMedio.isNotEmpty) 'Médio de ${doMedio.length} ${doMedio.length == 1 ? 'compra' : 'compras'} (veja abaixo)',
    ];

    final blocos = <Widget>[
      _Bloco(
        titulo: 'Atual (em uso nas receitas)',
        valor: ItemCustoService.moeda(atual, un),
        destaque: true,
        detalhes: detalhesAtual,
        aviso: item['custorevisar'] == true ? 'Custo a revisar: as compras mudaram o último ou o médio.' : null,
      ),
      _Bloco(
        titulo: 'Anterior',
        valor: ItemCustoService.moeda(anterior, un),
        detalhes: [
          if (anterior == null) 'O custo ainda não foi trocado.',
          if (trocaAnterior != null) 'Usado até ${_dataHoraTxt(DateTime.tryParse(trocaAnterior['datahora']?.toString() ?? ''))}',
          if (compraAnterior != null) 'Compra: ${compraAnterior.cabecalho}',
        ],
      ),
      _Bloco(
        titulo: 'Médio ($_dias dias)',
        valor: ItemCustoService.moeda(medio, un),
        detalhes: [
          if (doMedio.isEmpty) 'Sem compras com embalagem.',
          if (doMedio.isNotEmpty)
            doMedio.length == 1
                ? '1 compra (${_dataTxt(doMedio.first.data)})'
                : '${doMedio.length} compras de ${_dataTxt(doMedio.last.data)} a ${_dataTxt(doMedio.first.data)}, ponderado pela quantidade',
        ],
      ),
      if (ultimo != null && ultimo != atual)
        _Bloco(
          titulo: 'Último',
          valor: ItemCustoService.moeda(ultimo, un),
          detalhes: [if (compraUltimo != null) 'Compra: ${compraUltimo.cabecalho}'],
        ),
    ];

    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final medioIds = {for (final c in doMedio) c.id};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final b in blocos) Padding(padding: const EdgeInsets.only(bottom: AppSpacing.sm), child: b),
        const SizedBox(height: AppSpacing.sm),
        Text('Compras do item', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.xs),
        if (_compras.isEmpty)
          Text('Nenhuma compra lançada deste item.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant))
        else
          for (final c in _compras.take(20))
            _CompraLinha(
              compra: c,
              unidade: un,
              ultimo: identical(c, compraUltimo),
              noMedio: medioIds.contains(c.id),
              emUso: identical(c, compraAtual),
              embalagem: _embalagemTxt(c),
            ),
        if (_compras.length > 20)
          Text('Mostrando as 20 compras mais recentes de ${_compras.length}.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: AppSpacing.md),
        Text('Trocas de custo', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.xs),
        if (_historico.isEmpty)
          Text('Nenhuma troca registrada.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant))
        else
          for (final h in _historico)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Text(
                '${_dataHoraTxt(DateTime.tryParse(h['datahora']?.toString() ?? ''))} · '
                '${ItemCustoService.moeda(ItemCustoService.valor(h, 'custoantes'), un)} → '
                '${ItemCustoService.moeda(ItemCustoService.valor(h, 'custodepois'), un)} '
                '(${ItemCustoService.origemLabel(h['origem']?.toString())})',
                style: t.bodySmall?.copyWith(height: 1.3),
              ),
            ),
      ],
    );
  }

  /// "Fardo · 10 × 1 kg · Dona Benta — 2 × R$ 45,90".
  String _embalagemTxt(_CompraDoItem c) {
    final emb = [EmbalagemCompraService.titulo(c.embalagem), EmbalagemCompraService.marcaNome(c.embalagem)]
        .where((s) => s.isNotEmpty)
        .join(' · ');
    final qtd = EmbalagemCompraService.numero(c.quantidade);
    final valor = formatPtBrCurrency(c.valorEmbalagem);
    return [emb, '$qtd × $valor'].where((s) => s.isNotEmpty).join(' — ');
  }
}

class _Bloco extends StatelessWidget {
  const _Bloco({required this.titulo, required this.valor, this.detalhes = const [], this.destaque = false, this.aviso});

  final String titulo;
  final String valor;
  final List<String> detalhes;
  final bool destaque;
  final String? aviso;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: destaque ? cs.primaryContainer.withValues(alpha: 0.35) : cs.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: destaque ? Border.all(color: cs.primary.withValues(alpha: 0.5)) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(titulo, style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
              Text(valor, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            ],
          ),
          for (final d in detalhes)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(d, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
            ),
          if (aviso != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(aviso!, style: t.bodySmall?.copyWith(color: AppStatusColors.lucroAtencaoBackground, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}

class _CompraLinha extends StatelessWidget {
  const _CompraLinha({
    required this.compra,
    required this.unidade,
    required this.ultimo,
    required this.noMedio,
    required this.emUso,
    required this.embalagem,
  });

  final _CompraDoItem compra;
  final String unidade;
  final bool ultimo;
  final bool noMedio;
  final bool emUso;
  final String embalagem;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    Widget etiqueta(String txt, Color cor) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(color: cor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(AppRadius.sm)),
          child: Text(txt, style: t.labelSmall?.copyWith(color: cor, fontWeight: FontWeight.w700)),
        );
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        border: Border.all(color: emUso ? cs.primary : cs.outlineVariant.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(compra.cabecalho, style: t.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
              if (emUso) etiqueta('Em uso', cs.primary),
              if (ultimo) etiqueta('Último', cs.tertiary),
              if (noMedio) etiqueta('No médio', cs.secondary),
            ],
          ),
          if (embalagem.isNotEmpty) Text(embalagem, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
          Text(
            compra.custoUso == null ? 'Embalagem sem conversão: não entra no custo.' : 'Custo: ${ItemCustoService.moeda(compra.custoUso, unidade)}',
            style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
