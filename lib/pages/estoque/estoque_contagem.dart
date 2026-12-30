import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';

/// Contagem do que existe de fato, lote a lote. true = gravou alguma coisa.
Future<bool> mostrarContagemEstoque(BuildContext context, {required int empresaId, required List<EstoqueLinha> linhas}) async {
  var gravou = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ContagemJanela(empresaId: empresaId, linhas: linhas, onGravou: () => gravou = true),
  );
  return gravou;
}

/// Lote que a contagem encontrou.
class _Novo {
  _Novo(this.localId);

  final quantidade = TextEditingController();
  int? localId;
  DateTime? fabricacao;
  DateTime? validade;

  /// A validade foi escolhida à mão: o prazo não a troca mais.
  bool validadeManual = false;

  bool get vazio => quantidade.text.trim().isEmpty;
}

/// O que foi digitado para um item ou produto.
class _Contagem {
  _Contagem(this.linha, this.lotes);

  final EstoqueLinha linha;
  List<LoteEstoque> lotes;
  final contados = <int, TextEditingController>{};
  final novos = <_Novo>[];
  String? erro;

  TextEditingController campo(LoteEstoque l) => contados[l.id] ??= TextEditingController();
  bool get preenchida => contados.values.any((c) => c.text.trim().isNotEmpty) || novos.any((n) => !n.vazio);

  void dispose() {
    for (final c in [...contados.values, for (final n in novos) n.quantidade]) {
      c.dispose();
    }
  }
}

class _ContagemJanela extends StatefulWidget {
  const _ContagemJanela({required this.empresaId, required this.linhas, required this.onGravou});

  final int empresaId;
  final List<EstoqueLinha> linhas;
  final VoidCallback onGravou;

  @override
  State<_ContagemJanela> createState() => _ContagemJanelaState();
}

class _ContagemJanelaState extends State<_ContagemJanela> {
  List<_Contagem>? _itens;
  List<LocalEstoque> _locais = const [];
  final _busca = TextEditingController();
  bool _gravando = false;
  String? _erro;

  bool get _preenchida => (_itens ?? const []).any((c) => c.preenchida);
  int? get _umSo => widget.linhas.length == 1 ? widget.linhas.first.id : null;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _busca.dispose();
    for (final c in _itens ?? const <_Contagem>[]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final (locais, lotes) = await (
        EstoqueService.locais(widget.empresaId),
        EstoqueService.lotes(widget.empresaId, estoqueId: _umSo),
      ).wait;
      if (!mounted) return;
      setState(() {
        _locais = [for (final l in locais) if (l.ativo) l];
        _itens = [
          for (final e in widget.linhas) _Contagem(e, [for (final l in lotes) if (l.estoqueId == e.id) l]),
        ];
        // Sem lote nenhum, já abre a linha para digitar.
        for (final c in _itens!) {
          if (c.lotes.isEmpty) c.novos.add(_Novo(_localPadrao(c.linha)));
        }
      });
    } catch (e) {
      debugPrint('Estoque: contagem falhou ao carregar: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os lotes.');
    }
  }

  int? _localPadrao(EstoqueLinha e) => _locais.where((l) => l.conservacao == e.conservacao).firstOrNull?.id;

  /// Feito aqui e com prazo: a validade sai da data de fabricação e do local.
  void _calcularValidade(_Contagem c, _Novo n) {
    if (n.validadeManual || n.fabricacao == null) return;
    final conservacao = _locais.where((l) => l.id == n.localId).firstOrNull?.conservacao;
    final dias = c.linha.dias[conservacao];
    final f = n.fabricacao!;
    n.validade = dias == null ? null : DateTime(f.year, f.month, f.day + dias);
  }

  static num? _ler(TextEditingController c) => c.text.trim().isEmpty ? null : parsePtBrNumber(c.text);

  /// Mensagem do primeiro problema no que foi digitado, ou null.
  String? _conferir(_Contagem c) {
    for (final campo in c.contados.values) {
      if (campo.text.trim().isNotEmpty && _ler(campo) == null) return 'Quantidade inválida.';
    }
    for (final n in c.novos.where((n) => !n.vazio)) {
      if ((_ler(n.quantidade) ?? 0) <= 0) return 'Informe uma quantidade maior que zero no lote novo.';
      if (n.localId == null) return 'Escolha o local do lote novo.';
      if (n.validade != null && n.fabricacao != null && n.validade!.isBefore(n.fabricacao!)) {
        return 'A validade não pode ser antes da fabricação.';
      }
    }
    return null;
  }

  Future<void> _gravar() async {
    final feitos = [for (final c in _itens!) if (c.preenchida) c];
    setState(() {
      for (final c in _itens!) {
        c.erro = c.preenchida ? _conferir(c) : null;
      }
    });
    if (feitos.any((c) => c.erro != null)) {
      _mostrarErros();
      return;
    }
    setState(() => _gravando = true);
    var gravados = 0;
    for (final c in feitos) {
      try {
        await EstoqueService.contar(
          c.linha.id,
          contados: [
            for (final l in c.lotes)
              if (_ler(c.campo(l)) case final n?) (l, n),
          ],
          novos: [
            for (final n in c.novos)
              if (!n.vazio) LoteNovo(quantidade: _ler(n.quantidade)!, localId: n.localId!, fabricacao: n.fabricacao, validade: n.validade),
          ],
        );
        gravados++;
        widget.onGravou();
        // Não gravar de novo se outro item falhar.
        _itens!.remove(c);
      } catch (e) {
        debugPrint('Estoque: contar ${c.linha.id} falhou: $e');
        c.erro = EstoqueService.mensagem(e, 'Não foi possível gravar.');
        // O saldo pode ter mudado: mostra o atual e guarda o que foi digitado.
        try {
          c.lotes = await EstoqueService.lotes(widget.empresaId, estoqueId: c.linha.id);
          c.contados.removeWhere((id, _) => !c.lotes.any((l) => l.id == id));
        } catch (_) {
          // Fica a lista anterior; o banco confere de novo ao gravar.
        }
      }
    }
    if (!mounted) return;
    final falhas = feitos.length - gravados;
    if (falhas == 0) {
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(gravados == 1 ? 'Contagem gravada.' : 'Contagem gravada: $gravados itens.')));
      return;
    }
    setState(() => _gravando = false);
    _mostrarErros();
  }

  /// Os itens com problema sobem para o começo da lista.
  void _mostrarErros() => setState(() {
        _busca.clear();
        _itens = [
          for (final c in _itens!) if (c.erro != null) c,
          for (final c in _itens!) if (c.erro == null) c,
        ];
      });

  Widget _loteContado(_Contagem c, LoteEstoque l) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final contado = _ler(c.campo(l));
    final diferenca = contado == null ? 0 : contado - l.saldo;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l.local.nome}: ${c.linha.qtd(l.saldo)}', style: t.bodyMedium),
                if (l.validade != null)
                  Text(
                    '${l.vencido ? 'Venceu em' : 'Validade'} ${formatarDataBr(l.validade!)}',
                    style: t.bodySmall?.copyWith(color: l.vencido ? corAtraso(context) : cs.onSurfaceVariant),
                  ),
                if (contado != null)
                  Text(
                    diferenca == 0 ? 'Confere' : 'Diferença ${diferenca > 0 ? '+' : ''}${c.linha.qtd(diferenca)}',
                    style: t.bodySmall?.copyWith(color: diferenca == 0 ? cs.tertiary : corAviso(context), fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: 150,
            child: CampoQuantidade(
              controller: c.campo(l),
              rotulo: 'Contado',
              unidade: c.linha.unidade,
              enabled: !_gravando,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
  }

  Widget _loteNovo(_Contagem c, _Novo n) {
    final feitoAqui = c.linha.ehBase || c.linha.ehProduto;
    final quantidade = CampoQuantidade(
      controller: n.quantidade,
      rotulo: 'Quantidade',
      unidade: c.linha.unidade,
      enabled: !_gravando,
      onChanged: (_) => setState(() {}),
    );
    final local = SearchableSelectField<int>(
      options: [for (final l in _locais) SearchableOption(value: l.id, label: l.rotulo)],
      value: n.localId,
      onChanged: _gravando
          ? null
          : (v) => setState(() {
                n.localId = v;
                _calcularValidade(c, n);
              }),
      hint: 'Escolha',
      decoration: const InputDecoration(labelText: 'Local'),
    );
    Widget data(String rotulo, DateTime? valor, void Function(DateTime? d) guardar, {bool futuro = true}) => CampoDataEncomenda(
          rotulo: rotulo,
          texto: valor == null ? '' : formatarDataBr(valor),
          onTap: _gravando
              ? null
              : () async {
                  final d = await escolherDataEstoque(context, inicial: valor, titulo: rotulo, futuro: futuro);
                  if (d != null && mounted) setState(() => guardar(d));
                },
          onLimpar: () => setState(() => guardar(null)),
        );
    final campos = <Widget>[
      quantidade,
      local,
      if (c.linha.controlaValidade) ...[
        if (feitoAqui)
          data('Feito em', n.fabricacao, (d) {
            n.fabricacao = d;
            _calcularValidade(c, n);
          }, futuro: false),
        data('Validade', n.validade, (d) {
          n.validade = d;
          n.validadeManual = d != null;
        }),
      ],
    ];
    final porLinha = telaEstreita(context) ? 2 : campos.length;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        children: [
          for (var i = 0; i < campos.length; i += porLinha) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            Row(
              spacing: AppSpacing.sm,
              children: [for (final f in campos.skip(i).take(porLinha)) Expanded(child: f)],
            ),
          ],
        ],
      ),
    );
  }

  Widget _item(_Contagem c) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: c.erro != null ? cs.error : cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(c.linha.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700))),
              TextButton.icon(
                onPressed: _gravando ? null : () => setState(() => c.novos.add(_Novo(_localPadrao(c.linha)))),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Lote'),
              ),
            ],
          ),
          if (c.erro != null) Text(c.erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
          for (final l in c.lotes) _loteContado(c, l),
          for (final n in c.novos) _loteNovo(c, n),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final itens = _itens ?? const <_Contagem>[];
    final busca = semAcentoMinusculo(_busca.text.trim());
    final lista = [for (final c in itens) if (busca.isEmpty || semAcentoMinusculo(c.linha.nome).contains(busca)) c];
    final quantas = itens.where((c) => c.preenchida).length;
    return PopScope(
      canPop: !_gravando && !_preenchida,
      onPopInvokedWithResult: (saiu, _) async {
        if (saiu || _gravando) return;
        final nav = Navigator.of(context);
        if (await confirmarEncomenda(context, titulo: 'Sair da contagem?', texto: 'O que você digitou e não gravou será perdido.', confirmar: 'Sair')) {
          nav.pop();
        }
      },
      child: JanelaEstoque(
        titulo: 'Contagem',
        subtitulo: 'Digite o que existe de fato. O que ficar vazio não muda.',
        corpo: CarregandoOuErro(
          carregando: _itens == null && _erro == null,
          erro: _erro,
          onTentar: _carregar,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_locais.isEmpty) ...[
                const AvisoEncomenda('Nenhum local ativo. Cadastre em Cadastros > Local de Estoque.'),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (widget.linhas.length > 5) ...[
                TextField(
                  controller: _busca,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Nome', prefixIcon: Icon(Icons.search_rounded)),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              Expanded(
                child: ListView.separated(
                  itemCount: lista.length,
                  separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (_, i) => KeyedSubtree(key: ValueKey(lista[i].linha.id), child: _item(lista[i])),
                ),
              ),
            ],
          ),
        ),
        rodape: Row(
          children: [
            Expanded(
              child: Text(
                widget.linhas.length == 1 ? '' : (quantas == 1 ? '1 contado' : '$quantas contados'),
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            FilledButton.icon(
              onPressed: _gravando || quantas == 0 ? null : _gravar,
              icon: const Icon(Icons.check_rounded),
              label: Text(_gravando ? 'Gravando…' : 'Gravar contagem'),
            ),
          ],
        ),
      ),
    );
  }
}
