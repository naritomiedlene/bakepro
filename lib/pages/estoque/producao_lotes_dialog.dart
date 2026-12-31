import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Quanto foi usado de um ingrediente ou base, e de quais lotes. Nulos = como a
/// receita pede e o lote que vence primeiro.
typedef EscolhaUso = ({num? usado, List<ParteUso>? escolha});

/// null = desistiu. [doPedido]: a quantidade é a do pedido e não muda; só os lotes.
Future<EscolhaUso?> mostrarLotesDoUso(BuildContext context, {required UsoProducao uso, required List<LoteEstoque> lotes, bool doPedido = false}) =>
    showDialog<EscolhaUso>(context: context, barrierDismissible: false, builder: (_) => _LotesDoUso(uso: uso, lotes: lotes, doPedido: doPedido));

class _LotesDoUso extends StatefulWidget {
  const _LotesDoUso({required this.uso, required this.lotes, required this.doPedido});

  final UsoProducao uso;
  final List<LoteEstoque> lotes;
  final bool doPedido;

  @override
  State<_LotesDoUso> createState() => _LotesDoUsoState();
}

class _LotesDoUsoState extends State<_LotesDoUso> {
  late final _usado = TextEditingController(text: formatarQuantidade(widget.uso.necessario));
  late final _quantidades = {for (final l in widget.lotes) l.id: TextEditingController()};
  late final _descartes = {for (final l in widget.lotes) if (_descongela(l)) l.id: TextEditingController()};
  late bool _manual = widget.uso.escolha != null;
  String? _erro;

  EstoqueLinha get _linha => widget.uso.linha;

  String _qtd(num v) => quantidadeCurta(v, _linha.unidade);

  /// Base tirada do freezer: a sobra não volta a congelar.
  bool _descongela(LoteEstoque l) => !widget.doPedido && _linha.ehBase && l.local.conservacao == 'F';

  static num _ler(TextEditingController? c) => arredondarQuantidade(parsePtBrNumber(c?.text) ?? 0);

  num get _soma => arredondarQuantidade(_quantidades.values.fold<num>(0, (s, c) => s + _ler(c)));

  @override
  void initState() {
    super.initState();
    _preencher(widget.uso.partes);
  }

  @override
  void dispose() {
    for (final c in [_usado, ..._quantidades.values, ..._descartes.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _preencher(List<ParteUso> partes) {
    for (final l in widget.lotes) {
      final p = partes.where((x) => x.lote?.id == l.id).firstOrNull;
      _quantidades[l.id]!.text = (p?.quantidade ?? 0) > 0 ? formatarQuantidade(p!.quantidade) : '';
      _descartes[l.id]?.text = (p?.descarte ?? 0) > 0 ? formatarQuantidade(p!.descarte) : '';
    }
  }

  void _automatico() => _preencher(PlanoProducao.automatico(widget.lotes, _ler(_usado), (l) => l.saldo));

  void _salvar() {
    final usado = _ler(_usado);
    if (_usado.text.trim().isEmpty) return setState(() => _erro = 'Informe quanto foi usado.');
    for (final l in widget.lotes) {
      if (_ler(_quantidades[l.id]) + _ler(_descartes[l.id]) > l.saldo) {
        return setState(() => _erro = 'O lote ${l.id} tem só ${_qtd(l.saldo)}.');
      }
    }
    if (_soma > usado) return setState(() => _erro = 'Os lotes somam ${_qtd(_soma)}, mais que o ${widget.doPedido ? 'pedido usa' : 'usado'}.');
    Navigator.of(context).pop((
      usado: usado == widget.uso.pede ? null : usado,
      escolha: !_manual
          ? null
          : [
              for (final l in widget.lotes)
                if (_ler(_quantidades[l.id]) + _ler(_descartes[l.id]) > 0)
                  ParteUso(l, _ler(_quantidades[l.id]), descarte: _ler(_descartes[l.id])),
            ],
    ));
  }

  void _mexeu(String _) => setState(() {
        _manual = true;
        _erro = null;
      });

  Widget _lote(LoteEstoque l) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sobra = arredondarQuantidade(l.saldo - _ler(_quantidades[l.id]));
    final descarte = _descartes[l.id];
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Lote ${l.id} • ${l.local.nome}', style: t.bodyMedium),
                    Text(
                      [
                        'tem ${_qtd(l.saldo)}',
                        l.validade == null ? 'sem validade' : '${l.vencido ? 'venceu' : 'vence'} em ${formatarDataBr(l.validade!)}',
                      ].join(' • '),
                      style: t.bodySmall?.copyWith(color: l.vencido ? corAtraso(context) : cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(width: 112, child: CampoQuantidade(controller: _quantidades[l.id]!, rotulo: 'Usar', unidade: _linha.unidade, onChanged: _mexeu)),
            ],
          ),
          if (descarte != null && _ler(_quantidades[l.id]) > 0 && (sobra > 0 || descarte.text.isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Descongelou a mais? A sobra jogada fora entra como perda.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  SizedBox(width: 112, child: CampoQuantidade(controller: descarte, rotulo: 'Descartar', unidade: _linha.unidade, onChanged: _mexeu)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final usado = _ler(_usado);
    return AlertDialog(
      title: Text(_linha.nome),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${widget.doPedido ? 'O pedido usa' : 'A receita pede'} ${_qtd(widget.uso.pede)}.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              if (!widget.doPedido) ...[
                const SizedBox(height: AppSpacing.md),
                CampoQuantidade(
                  controller: _usado,
                  rotulo: 'Usado',
                  unidade: _linha.unidade,
                  onChanged: (_) => setState(() {
                    _erro = null;
                    if (!_manual) _automatico();
                  }),
                ),
              ],
              if (widget.lotes.isEmpty)
                Padding(padding: const EdgeInsets.only(top: AppSpacing.md), child: Text('Nenhum lote com saldo.', style: t.bodyMedium)),
              for (final l in widget.lotes) _lote(l),
              if (widget.doPedido && widget.lotes.any((l) => l.vencido))
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    'Lote vencido só sai com a autorização de um administrador.',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              if (widget.lotes.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Lotes: ${_qtd(_soma)} de ${_qtd(usado)}',
                  style: t.bodySmall?.copyWith(color: _soma == usado ? cs.tertiary : corAviso(context), fontWeight: FontWeight.w700),
                ),
              ],
              if (_manual)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() {
                      _manual = false;
                      _erro = null;
                      _automatico();
                    }),
                    child: const Text('Usar o que vence primeiro'),
                  ),
                ),
              if (_erro != null) Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _salvar, child: const Text('Confirmar')),
      ],
    );
  }
}
