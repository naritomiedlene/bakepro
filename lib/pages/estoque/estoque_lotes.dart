import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Lotes com saldo do item ou produto. true = algo mudou.
Future<bool> mostrarLotesEstoque(BuildContext context, {required int empresaId, required EstoqueLinha linha}) async {
  var mudou = false;
  await showDialog<void>(
    context: context,
    builder: (_) => _LotesJanela(empresaId: empresaId, linha: linha, onMudou: () => mudou = true),
  );
  return mudou;
}

/// Lança uma perda, escolhendo o lote. true = gravou.
Future<bool> mostrarPerdaEstoque(BuildContext context, {required int empresaId, required EstoqueLinha linha, LoteEstoque? lote}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PerdaDialog(empresaId: empresaId, linha: linha, lote: lote),
    ) ??
    false;

class _LotesJanela extends StatefulWidget {
  const _LotesJanela({required this.empresaId, required this.linha, required this.onMudou});

  final int empresaId;
  final EstoqueLinha linha;
  final VoidCallback onMudou;

  @override
  State<_LotesJanela> createState() => _LotesJanelaState();
}

class _LotesJanelaState extends State<_LotesJanela> {
  List<LoteEstoque>? _lotes;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final l = await EstoqueService.lotes(widget.empresaId, estoqueId: widget.linha.id);
      if (mounted) setState(() => _lotes = l);
    } catch (e) {
      debugPrint('Estoque: lotes falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os lotes.');
    }
  }

  Future<void> _depois(Future<bool> janela) async {
    if (!await janela) return;
    widget.onMudou();
    if (mounted) await _carregar();
  }

  Widget _lote(LoteEstoque l) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final estreita = telaEstreita(context);
    final botoes = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        AppActionIconButton.mover(onPressed: () => _depois(_mostrarMover(context, widget.empresaId, widget.linha, l))),
        AppActionIconButton.perda(
          onPressed: () => _depois(mostrarPerdaEstoque(context, empresaId: widget.empresaId, linha: widget.linha, lote: l)),
        ),
        AppActionIconButton.edit(
          tooltip: 'Corrigir validade ou local',
          onPressed: () => _depois(_mostrarCorrigir(context, widget.empresaId, widget.linha, l)),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: l.vencido ? corAtraso(context) : cs.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(EstoqueCodigos.conservacaoIcon(l.local.conservacao), size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.linha.qtd(l.saldo), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(l.local.rotulo, style: t.bodyMedium),
                if (l.validade != null)
                  Text(
                    '${l.vencido ? 'Venceu em' : 'Validade'} ${formatarDataBr(l.validade!)}',
                    style: t.bodyMedium?.copyWith(color: l.vencido ? corAtraso(context) : null, fontWeight: l.vencido ? FontWeight.w700 : null),
                  ),
                Text(
                  [
                    'Lote ${l.id}',
                    l.origem,
                    if (l.fabricacao != null) 'feito em ${formatarDataBr(l.fabricacao!)}',
                    'custo ${formatPtBrCurrency(l.saldo * l.custo)}',
                  ].join(' • '),
                  style: leve,
                ),
                if (estreita) ...[const SizedBox(height: AppSpacing.sm), botoes],
              ],
            ),
          ),
          if (!estreita) botoes,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lotes = _lotes ?? const [];
    return JanelaEstoque(
      titulo: 'Lotes',
      subtitulo: widget.linha.nome,
      largura: 560,
      corpo: CarregandoOuErro(
        carregando: _lotes == null && _erro == null,
        erro: _erro,
        onTentar: _carregar,
        child: lotes.isEmpty
            ? const Center(child: Text('Nenhum lote com saldo.'))
            : ListView.separated(
                itemCount: lotes.length,
                separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
                itemBuilder: (_, i) => _lote(lotes[i]),
              ),
      ),
    );
  }
}

Future<bool> _mostrarCorrigir(BuildContext context, int empresaId, EstoqueLinha linha, LoteEstoque lote) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CorrigirDialog(empresaId: empresaId, linha: linha, lote: lote),
    ) ??
    false;

class _CorrigirDialog extends StatefulWidget {
  const _CorrigirDialog({required this.empresaId, required this.linha, required this.lote});

  final int empresaId;
  final EstoqueLinha linha;
  final LoteEstoque lote;

  @override
  State<_CorrigirDialog> createState() => _CorrigirDialogState();
}

class _CorrigirDialogState extends State<_CorrigirDialog> {
  late DateTime? _validade = widget.lote.validade;
  late int _localId = widget.lote.local.id;
  late List<LocalEstoque> _locais = [widget.lote.local];
  bool _gravando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    final admin = context.read<AppSessionController>().isAdminEmpresa;
    EstoqueService.locais(widget.empresaId).then((todos) {
      if (!mounted) return;
      final atual = widget.lote.local;
      setState(() => _locais = [
            for (final l in todos)
              if (l.id == atual.id || (l.ativo && (admin || l.conservacao == atual.conservacao))) l,
          ]);
    }).catchError((Object e) {
      debugPrint('Estoque: locais falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os locais.');
    });
  }

  Future<void> _salvar() async {
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoqueService.corrigirLote(widget.lote.id, validade: _validade, localId: _localId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Estoque: corrigir lote falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.mensagem(e, 'Não foi possível salvar.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final mudaConservacao = _locais.where((l) => l.id == _localId).firstOrNull?.conservacao != widget.lote.local.conservacao;
    return AlertDialog(
      title: Text('Corrigir lote ${widget.lote.id}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${widget.linha.nome} • ${widget.linha.qtd(widget.lote.saldo)}'),
              const SizedBox(height: AppSpacing.md),
              SearchableSelectField<int>(
                options: [for (final l in _locais) SearchableOption(value: l.id, label: l.rotulo)],
                value: _localId,
                onChanged: _gravando ? null : (v) => setState(() => _localId = v),
                decoration: const InputDecoration(labelText: 'Local'),
              ),
              const SizedBox(height: AppSpacing.md),
              CampoDataEncomenda(
                rotulo: 'Validade',
                texto: _validade == null ? '' : formatarDataBr(_validade!),
                onTap: _gravando
                    ? null
                    : () async {
                        final d = await escolherDataEstoque(context, inicial: _validade, titulo: 'Validade do lote');
                        if (d != null && mounted) setState(() => _validade = d);
                      },
                onLimpar: () => setState(() => _validade = null),
              ),
              if (mudaConservacao) ...[
                const SizedBox(height: AppSpacing.md),
                const AvisoEncomenda('A conservação é outra: confira também a validade.'),
              ],
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _gravando ? null : _salvar, child: Text(_gravando ? 'Gravando…' : 'Salvar')),
      ],
    );
  }
}

Future<bool> _mostrarMover(BuildContext context, int empresaId, EstoqueLinha linha, LoteEstoque lote) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _MoverDialog(empresaId: empresaId, linha: linha, lote: lote),
    ) ??
    false;

/// Passa parte do lote para outro local, com a validade nova (ex.: descongelar 2 de 6).
class _MoverDialog extends StatefulWidget {
  const _MoverDialog({required this.empresaId, required this.linha, required this.lote});

  final int empresaId;
  final EstoqueLinha linha;
  final LoteEstoque lote;

  @override
  State<_MoverDialog> createState() => _MoverDialogState();
}

class _MoverDialogState extends State<_MoverDialog> {
  final _quantidade = TextEditingController();
  List<LocalEstoque>? _locais;
  LocalEstoque? _para;
  DateTime? _validade;
  bool _gravando = false;
  String? _erro;

  bool get _temValidade => widget.lote.validade != null || widget.linha.controlaValidade;

  @override
  void initState() {
    super.initState();
    EstoqueService.locais(widget.empresaId).then((todos) {
      if (!mounted) return;
      final outros = [for (final l in todos) if (l.ativo && l.id != widget.lote.local.id) l];
      // Um só destino possível, ou um só com prazo em Configurar: já vem escolhido.
      final comPrazo = [
        for (final l in outros)
          if (l.conservacao != widget.lote.local.conservacao && widget.linha.dias[l.conservacao] != null) l,
      ];
      setState(() {
        _locais = outros;
        if (outros.length == 1 || comPrazo.length == 1) _escolher(outros.length == 1 ? outros.single : comPrazo.single);
      });
    }).catchError((Object e) {
      debugPrint('Estoque: locais falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os locais.');
    });
  }

  @override
  void dispose() {
    _quantidade.dispose();
    super.dispose();
  }

  void _escolher(LocalEstoque l) {
    _para = l;
    _validade = widget.lote.validadeAoMover(widget.linha, l);
    _erro = null;
  }

  Future<void> _salvar() async {
    final para = _para;
    final q = parsePtBrNumber(_quantidade.text) ?? 0;
    if (q <= 0) return setState(() => _erro = 'Informe a quantidade.');
    if (q > widget.lote.saldo) return setState(() => _erro = 'O lote tem só ${widget.linha.qtd(widget.lote.saldo)}.');
    if (para == null) return setState(() => _erro = 'Escolha para onde vai.');
    if (_validade == null && widget.lote.validade != null) return setState(() => _erro = 'Informe a validade no novo local.');
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoqueService.mover(widget.lote.id, quantidade: q, localId: para.id, validade: _validade);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Estoque: mover falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.mensagem(e, 'Não foi possível mover.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final lote = widget.lote;
    final para = _para;
    final locais = _locais ?? const <LocalEstoque>[];
    final barrado = lote.vencido && !context.read<AppSessionController>().isAdminEmpresa;
    final mudaConservacao = para != null && para.conservacao != lote.local.conservacao;
    final semPrazo = mudaConservacao && _temValidade && widget.linha.dias[para.conservacao] == null;
    return AlertDialog(
      title: const Text('Mover para outro local'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.linha.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
              Text(
                [
                  'Lote ${lote.id}',
                  widget.linha.qtd(lote.saldo),
                  lote.local.nome,
                  if (lote.validade != null) '${lote.vencido ? 'venceu' : 'vence'} ${formatarDataBr(lote.validade!)}',
                ].join(' • '),
                style: leve,
              ),
              const SizedBox(height: AppSpacing.md),
              if (barrado)
                const AvisoEncomenda('O lote está vencido: só um administrador da empresa pode mover.')
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: CampoQuantidade(
                        controller: _quantidade,
                        rotulo: 'Quantidade',
                        unidade: widget.linha.unidade,
                        enabled: !_gravando,
                        onChanged: (_) => setState(() => _erro = null),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    TextButton(
                      onPressed: _gravando
                          ? null
                          : () => setState(() {
                                _quantidade.text = formatarQuantidade(lote.saldo);
                                _erro = null;
                              }),
                      child: const Text('Tudo'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                SearchableSelectField<int>(
                  options: [for (final l in locais) SearchableOption(value: l.id, label: l.rotulo)],
                  value: para?.id,
                  onChanged: _gravando || locais.isEmpty ? null : (v) => setState(() => _escolher(locais.firstWhere((l) => l.id == v))),
                  decoration: const InputDecoration(labelText: 'Vai para'),
                ),
                if (_locais != null && locais.isEmpty) Text('Não há outro local ativo. Cadastre em Locais de Estoque.', style: leve),
                if (_temValidade && para != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  CampoDataEncomenda(
                    rotulo: 'Validade no novo local',
                    texto: _validade == null ? '' : formatarDataBr(_validade!),
                    onTap: _gravando
                        ? null
                        : () async {
                            final d = await escolherDataEstoque(context, inicial: _validade, titulo: 'Validade no novo local');
                            if (d != null && mounted) {
                              setState(() {
                                _validade = d;
                                _erro = null;
                              });
                            }
                          },
                  ),
                  if (semPrazo)
                    Text('${EstoqueCodigos.conservacoes[para.conservacao]} está sem prazo em Configurar: informe a validade.', style: leve)
                  else if (mudaConservacao)
                    Text('Calculada pelo prazo de Configurar, a partir de hoje. Você pode trocar.', style: leve),
                ],
                if (lote.avisoAoMover != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  AvisoEncomenda(lote.avisoAoMover!, icon: Icons.info_outline_rounded),
                ],
              ],
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
        if (!barrado) FilledButton(onPressed: _gravando ? null : _salvar, child: Text(_gravando ? 'Gravando…' : 'Mover')),
      ],
    );
  }
}

class _PerdaDialog extends StatefulWidget {
  const _PerdaDialog({required this.empresaId, required this.linha, this.lote});

  final int empresaId;
  final EstoqueLinha linha;
  final LoteEstoque? lote;

  @override
  State<_PerdaDialog> createState() => _PerdaDialogState();
}

class _PerdaDialogState extends State<_PerdaDialog> {
  late List<LoteEstoque> _lotes = [if (widget.lote != null) widget.lote!];
  int? _loteId;
  String? _motivo;
  final _quantidade = TextEditingController();
  final _observacao = TextEditingController();
  bool _gravando = false;
  String? _erro;
  num _despesaUn = 0;

  LoteEstoque? get _lote => _lotes.where((l) => l.id == _loteId).firstOrNull;

  @override
  void initState() {
    super.initState();
    // Só informativo: se falhar, a linha "Com despesas" não aparece.
    EstoqueService.despesaPorUnidade(widget.empresaId, widget.linha).then((v) {
      if (mounted) setState(() => _despesaUn = v);
    }).catchError((Object e) {
      debugPrint('Estoque: despesas da perda falhou: $e');
    });
    if (widget.lote != null) {
      _escolher(widget.lote!);
      return;
    }
    // Já vem o que vence primeiro.
    EstoqueService.lotes(widget.empresaId, estoqueId: widget.linha.id).then((l) {
      if (!mounted) return;
      setState(() {
        _lotes = l;
        if (l.isNotEmpty) _escolher(l.first);
      });
    }).catchError((Object e) {
      debugPrint('Estoque: lotes da perda falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os lotes.');
    });
  }

  void _escolher(LoteEstoque l) {
    _loteId = l.id;
    if (l.vencido) {
      _motivo ??= EstoqueCodigos.motivoVencido;
    } else if (_motivo == EstoqueCodigos.motivoVencido) {
      _motivo = null;
    }
  }

  @override
  void dispose() {
    _quantidade.dispose();
    _observacao.dispose();
    super.dispose();
  }

  Future<void> _salvar() async {
    final lote = _lote;
    final q = parsePtBrNumber(_quantidade.text) ?? 0;
    if (lote == null) return setState(() => _erro = 'Escolha o lote.');
    if (q <= 0) return setState(() => _erro = 'Informe a quantidade perdida.');
    if (q > lote.saldo) return setState(() => _erro = 'O lote tem só ${widget.linha.qtd(lote.saldo)}.');
    if (_motivo == null) return setState(() => _erro = 'Escolha o motivo.');
    if (_motivo == EstoqueCodigos.motivoOutro && _observacao.text.trim().isEmpty) {
      return setState(() => _erro = 'Explique o motivo na observação.');
    }
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoqueService.perda(lote.id, quantidade: q, motivo: _motivo!, observacao: _observacao.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Estoque: perda falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.mensagem(e, 'Não foi possível registrar a perda.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final lote = _lote;
    final q = parsePtBrNumber(_quantidade.text) ?? 0;
    return AlertDialog(
      title: const Text('Lançar perda'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.linha.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700)),
              const SizedBox(height: AppSpacing.md),
              SearchableSelectField<int>(
                options: [
                  for (final l in _lotes)
                    SearchableOption(
                      value: l.id,
                      label: [
                        'Lote ${l.id}',
                        widget.linha.qtd(l.saldo),
                        if (l.validade != null) '${l.vencido ? 'venceu' : 'vence'} ${formatarDataBr(l.validade!)}',
                        l.local.nome,
                      ].join(' • '),
                    ),
                ],
                value: _loteId,
                onChanged: _gravando
                    ? null
                    : (v) => setState(() {
                          _escolher(_lotes.firstWhere((l) => l.id == v));
                          _erro = null;
                        }),
                optionMaxLines: 2,
                selectedMaxLines: 2,
                decoration: const InputDecoration(labelText: 'Lote'),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: CampoQuantidade(
                      controller: _quantidade,
                      rotulo: 'Quantidade',
                      unidade: widget.linha.unidade,
                      enabled: !_gravando,
                      onChanged: (_) => setState(() => _erro = null),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  TextButton(
                    onPressed: lote == null || _gravando ? null : () => setState(() => _quantidade.text = formatarQuantidade(lote.saldo)),
                    child: const Text('Tudo'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              SearchableSelectField<String>(
                options: [for (final m in EstoqueCodigos.motivosPerda.entries) SearchableOption(value: m.key, label: m.value)],
                value: _motivo,
                onChanged: _gravando
                    ? null
                    : (v) => setState(() {
                          _motivo = v;
                          _erro = null;
                        }),
                decoration: const InputDecoration(labelText: 'Motivo'),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _observacao,
                enabled: !_gravando,
                maxLength: 200,
                decoration: InputDecoration(labelText: _motivo == EstoqueCodigos.motivoOutro ? 'Observação *' : 'Observação'),
              ),
              if (lote != null && q > 0) ...[
                Text('Custo da perda: ${formatPtBrCurrency(q * lote.custo)}', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (_despesaUn > 0)
                  Text(
                    'Com despesas: ${formatPtBrCurrency(q * (lote.custo + _despesaUn))}',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
              ],
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _gravando ? null : _salvar, child: Text(_gravando ? 'Gravando…' : 'Registrar perda')),
      ],
    );
  }
}
