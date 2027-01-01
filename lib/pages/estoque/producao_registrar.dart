import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_contagem.dart';
import 'package:bakepro/pages/estoque/estoque_widgets.dart';
import 'package:bakepro/pages/estoque/producao_lotes_dialog.dart';
import 'package:bakepro/pages/estoque/producao_por_produto.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';

/// Registra o que vai ser produzido, sem mexer no estoque. Com [producao], marca essa
/// como produzida: baixa os ingredientes e cria os lotes; com [editar], só corrige o que foi
/// registrado. Devolve o que foi gravado.
Future<PreparoProducao?> mostrarRegistrarProducao(BuildContext context, {required int empresaId, Producao? producao, bool editar = false}) =>
    showDialog<PreparoProducao>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RegistrarProducao(empresaId: empresaId, producao: producao, editar: editar),
    );

class _RegistrarProducao extends StatefulWidget {
  const _RegistrarProducao({required this.empresaId, this.producao, required this.editar});

  final int empresaId;

  /// A registrada que está sendo marcada como produzida ou, com [editar], corrigida.
  final Producao? producao;
  final bool editar;

  @override
  State<_RegistrarProducao> createState() => _RegistrarProducaoState();
}

class _RegistrarProducaoState extends State<_RegistrarProducao> {
  /// Tudo o que tem estoque, por estoqueid.
  Map<int, EstoqueLinha>? _linhas;
  List<EstoqueLinha> _opcoes = const [];
  List<LocalEstoque> _locais = const [];
  PlanoProducao _plano = PlanoProducao(const []);
  bool _controla = false;
  String? _erroCarga;

  PreparoProducao? _principal;
  int? _escolhido;
  DateTime _data = hojeSemHora();
  final _prevista = TextEditingController();
  final _rendeu = TextEditingController();
  final _observacao = TextEditingController();
  final _campos = <Object, TextEditingController>{};
  bool _rendeuManual = false;
  bool _buscandoReceita = false;
  bool _gravando = false;
  String? _erro;

  /// Marcando como produzida (senão, só registrando).
  bool get _marcando => widget.producao != null && !widget.editar;

  /// Só ao marcar o estoque é mexido: antes disso a falta não barra.
  bool get _barra => _controla && _marcando;

  @override
  void initState() {
    super.initState();
    if (widget.producao case final p?) {
      // Só a produzida não pode ter data futura.
      if (widget.editar || p.data.isBefore(_data)) _data = p.data;
      _prevista.text = formatarQuantidade(p.prevista);
      _observacao.text = p.observacao;
    }
    _carregar();
  }

  @override
  void dispose() {
    for (final c in [_prevista, _rendeu, _observacao, ..._campos.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _carregar() async {
    setState(() => _erroCarga = null);
    try {
      final (itens, produtos, locais, lotes, controla) = await (
        EstoqueService.listar(widget.empresaId, produtos: false),
        EstoqueService.listar(widget.empresaId, produtos: true),
        EstoqueService.locais(widget.empresaId),
        EstoqueService.lotes(widget.empresaId),
        ConfiguracaoService.lerBool(widget.empresaId, ConfiguracaoService.estoqueItensControlado, forcar: true),
      ).wait;
      if (!mounted) return;
      setState(() {
        _linhas = {for (final e in [...itens, ...produtos]) e.id: e};
        _opcoes = [
          for (final e in produtos) if (e.ativo || e.id == widget.producao?.estoqueId) e,
          for (final e in itens) if (e.ehBase) e,
        ]..sort((a, b) => semAcentoMinusculo(a.nome).compareTo(semAcentoMinusculo(b.nome)));
        _locais = [for (final l in locais) if (l.ativo) l];
        _plano = PlanoProducao(lotes);
        _controla = controla;
      });
      if (widget.producao case final p? when _linhas!.containsKey(p.estoqueId)) await _escolher(p.estoqueId);
    } catch (e) {
      debugPrint('Produção: falha ao carregar: $e');
      if (mounted) setState(() => _erroCarga = 'Não foi possível carregar o estoque.');
    }
  }

  // Montagem ----------------------------------------------------------------------

  /// Busca a receita e monta o preparo; null = não deu (o motivo fica em [_erro]).
  Future<PreparoProducao?> _montar(EstoqueLinha e) async {
    try {
      final receita = await ProducaoService.receita(e.id);
      if (receita == null) {
        _erro = e.ehProduto
            ? '"${e.nome}" está sem receita, sem a quantidade produzida ou com receita incompleta. Complete o cadastro antes de produzir.'
            : 'A receita de "${e.nome}" está sem ingredientes ou sem rendimento. Complete o cadastro antes de produzir.';
        return null;
      }
      final usos = [
        for (final r in receita.entries)
          if (_linhas![r.key] case final linha?) UsoProducao(linha, r.value),
      ]..sort((a, b) => a.linha.ehBase == b.linha.ehBase
          ? semAcentoMinusculo(a.linha.nome).compareTo(semAcentoMinusculo(b.linha.nome))
          : (a.linha.ehBase ? -1 : 1));
      final p = PreparoProducao(e, usos, [for (final id in _locaisIniciais(e)) EntradaProducao(localId: id)]);
      for (final x in p.entradas) {
        _validade(p, x);
      }
      return p;
    } catch (err) {
      debugPrint('Produção: receita de ${e.id} falhou: $err');
      _erro = 'Não foi possível carregar a receita de "${e.nome}".';
      return null;
    }
  }

  Future<void> _escolher(int id) async {
    setState(() {
      _escolhido = id;
      _principal = null;
      _erro = null;
      _buscandoReceita = true;
    });
    final p = await _montar(_linhas![id]!);
    if (!mounted || _escolhido != id) return;
    setState(() {
      _principal = p;
      _buscandoReceita = false;
      _atualizar();
    });
  }

  Future<void> _fazerJunto(UsoProducao u) async {
    setState(() {
      _erro = null;
      _buscandoReceita = true;
    });
    final p = await _montar(u.linha);
    if (!mounted) return;
    setState(() {
      u.junto = p;
      _buscandoReceita = false;
      _atualizar();
    });
  }

  // Locais e validade ---------------------------------------------------------------

  /// Com prazos preenchidos em Configurar, só os locais das conservações que os têm.
  List<LocalEstoque> _locaisDe(EstoqueLinha e) {
    if (!e.controlaValidade || e.dias.values.every((d) => d == null)) return _locais;
    return [for (final l in _locais) if (e.dias[l.conservacao] != null || l.conservacao == e.conservacao) l];
  }

  int? _localDa(String conservacao) => _locais.where((l) => l.conservacao == conservacao).firstOrNull?.id;

  /// O local padrão e um de cada outra conservação com prazo em Configurar.
  List<int?> _locaisIniciais(EstoqueLinha e) => [
        _localDa(e.conservacao),
        if (e.controlaValidade)
          for (final c in EstoqueCodigos.conservacoes.keys)
            if (c != e.conservacao && e.dias[c] != null)
              if (_localDa(c) case final id?) id,
      ];

  void _validade(PreparoProducao p, EntradaProducao e) {
    if (e.validadeManual) return;
    final dias = p.linha.dias[_locais.where((l) => l.id == e.localId).firstOrNull?.conservacao];
    e.validade = !p.linha.controlaValidade || dias == null ? null : DateTime(_data.year, _data.month, _data.day + dias);
  }

  // Contas --------------------------------------------------------------------------

  static num _ler(TextEditingController c) => arredondarQuantidade(parsePtBrNumber(c.text) ?? 0);

  TextEditingController _campo(Object de) => _campos[de] ??= TextEditingController();

  static void _escrever(TextEditingController c, num v) {
    final t = v == 0 ? '' : formatarQuantidade(v);
    if (c.text != t) c.text = t;
  }

  /// Refaz lotes, faltas e quantidades depois de qualquer mudança.
  void _atualizar() {
    final p = _principal;
    if (p == null) return;
    p.prevista = _ler(_prevista);
    if (!_rendeuManual) _escrever(_rendeu, p.prevista);
    p.produzida = _ler(_rendeu);
    _plano.calcular(p);
    for (final x in p.emOrdem) {
      if (x != p && !x.quantidadeManual) _escrever(_campo(x), x.prevista);
      // O primeiro lote fica com o que os outros não levam.
      for (final e in x.entradas.skip(1)) {
        e.quantidade = _ler(_campo(e));
      }
      x.entradas.first.quantidade = arredondarQuantidade(x.produzida - x.entradas.skip(1).fold<num>(0, (s, e) => s + e.quantidade));
    }
  }

  void _mudarPrevista() => setState(() {
        _erro = null;
        // A receita pede outra quantidade: os lotes são escolhidos de novo.
        for (final u in _principal?.usos ?? const <UsoProducao>[]) {
          u.usado = null;
          u.escolha = null;
        }
        _atualizar();
      });

  /// Ganache para 20 macarons: a quantidade da base sai da composição do produto.
  Future<void> _calcularPorProduto(EstoqueLinha base) async {
    final q = await mostrarCalculoPorProduto(context, base: base);
    if (q == null || !mounted) return;
    _escrever(_prevista, q);
    _mudarPrevista();
  }

  void _mudarJunto(PreparoProducao j) => setState(() {
        _erro = null;
        j.quantidadeManual = true;
        j.prevista = j.produzida = _ler(_campo(j));
        for (final u in j.usos) {
          u.usado = null;
          u.escolha = null;
        }
        _atualizar();
      });

  /// Primeiro problema, ou null.
  String? _conferir() {
    final p = _principal;
    if (p == null) return 'Escolha o que produzir.';
    if (p.prevista <= 0) return 'Informe a quantidade a produzir.';
    if (!_marcando) return null;
    if (_rendeu.text.trim().isEmpty) return 'Informe quanto rendeu.';
    for (final x in p.emOrdem) {
      final nome = x.linha.nome;
      if (x.prevista <= 0) return 'Informe quanto fazer de "$nome".';
      for (final u in x.usos) {
        if (_plano.estourou(u)) return 'Os lotes escolhidos de "${u.linha.nome}" somam mais que o saldo. Escolha os lotes de novo.';
        if (_barra && u.falta > 0) {
          return 'Estoque insuficiente de "${u.linha.nome}": faltam ${quantidadeCurta(u.falta, u.linha.unidade)}. Se existir de fato, use "Contar agora".';
        }
      }
      if (x.produzida <= 0) continue;
      for (final e in x.entradas) {
        if (e.quantidade < 0) return 'As quantidades guardadas de "$nome" passam de ${x.linha.qtd(x.produzida)}.';
        // Sem quantidade, o local não recebe lote.
        if (e.quantidade == 0) continue;
        if (e.localId == null) return 'Escolha onde guardar "$nome".';
        if (e.validade != null && e.validade!.isBefore(_data)) return 'A validade de "$nome" não pode ser antes da produção.';
      }
    }
    return null;
  }

  Future<void> _gravar() async {
    final problema = _conferir();
    if (problema != null) return setState(() => _erro = problema);
    final p = _principal!;
    if (_marcando &&
        p.produzida == 0 &&
        !await confirmarEncomenda(context,
            titulo: 'Nada foi aproveitado?',
            texto: 'Os ingredientes serão baixados e nenhum lote de "${p.linha.nome}" vai entrar no estoque.',
            confirmar: 'Marcar assim')) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      final observacao = _observacao.text.trim();
      if (widget.producao case final x?) {
        if (widget.editar) {
          await ProducaoService.editar(x.id, p, data: _data, observacao: observacao);
        } else {
          await ProducaoService.produzir(x.id, p, data: _data, observacao: observacao);
        }
      } else {
        await ProducaoService.registrar(p, data: _data, observacao: observacao);
      }
      if (mounted) Navigator.of(context).pop(p);
    } catch (e) {
      debugPrint('Produção: gravar falhou: $e');
      final mensagem = EstoqueService.mensagem(e, 'Não foi possível gravar a produção.');
      await _recarregarLotes();
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = mensagem;
      });
    }
  }

  /// O saldo pode ter mudado: mostra o atual e guarda o que foi digitado.
  Future<void> _recarregarLotes() async {
    final List<LoteEstoque> lotes;
    try {
      lotes = await EstoqueService.lotes(widget.empresaId);
    } catch (e) {
      // Ficam os lotes anteriores; o banco confere de novo ao gravar.
      debugPrint('Produção: recarregar lotes falhou: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _plano = PlanoProducao(lotes);
      final porId = {for (final l in lotes) l.id: l};
      for (final x in _principal?.emOrdem.toList() ?? const <PreparoProducao>[]) {
        for (final u in x.usos) {
          final escolha = u.escolha;
          if (escolha == null) continue;
          u.escolha = escolha.every((y) => porId.containsKey(y.lote!.id))
              ? [for (final y in escolha) ParteUso(porId[y.lote!.id], y.quantidade, descarte: y.descarte)]
              : null;
        }
      }
      _atualizar();
    });
  }

  /// Muitas vezes o ingrediente existe e só não foi lançado.
  Future<void> _contar(UsoProducao u) async {
    if (!await mostrarContagemEstoque(context, empresaId: widget.empresaId, linhas: [u.linha]) || !mounted) return;
    _erro = null;
    u.escolha = null;
    await _recarregarLotes();
  }

  // Tela -----------------------------------------------------------------------------

  Widget _titulo(String texto) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
        child: Text(texto, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      );

  Widget _uso(UsoProducao u) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final estouro = _plano.estourou(u);
    // Quando a falta não impede de gravar, é só um lembrete, em verde.
    final cor = _barra || estouro ? corAtraso(context) : corLembrete(context);
    String qtd(num v) => quantidadeCurta(v, u.linha.unidade);
    final baixa = arredondarQuantidade(u.partes.where((x) => x.lote != null).fold<num>(0, (s, x) => s + x.quantidade));
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xs, AppSpacing.xs, AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: estouro || u.falta > 0 ? cor : cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: u.linha.nome, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (u.linha.ehBase) TextSpan(text: '  base pronta', style: leve),
                ])),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(qtd(u.necessario).replaceAll(' ', '\u00A0'), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (_marcando)
                IconButton(
                  tooltip: 'Trocar lotes ou quantidade',
                  icon: const Icon(Icons.edit_rounded, size: 20),
                  onPressed: _gravando ? null : () => _editarUso(u),
                )
              else
                const SizedBox(width: AppSpacing.xs, height: 40),
            ],
          ),
          if (u.usado != null && u.usado != u.pede) Text('A receita pede ${qtd(u.pede)}', style: leve),
          for (final x in u.partes)
            if (x.lote case final l?) ...[
              if (x.quantidade > 0)
                Text(
                  [
                    'Lote ${l.id}: ${qtd(x.quantidade)}',
                    l.local.nome,
                    l.validade == null ? 'sem validade' : '${l.vencido ? 'venceu' : 'vence'} em ${formatarDataBr(l.validade!)}',
                  ].join(' • '),
                  style: leve?.copyWith(color: l.vencido ? corAtraso(context) : null),
                ),
              if (x.descarte > 0) Text('Lote ${l.id}: ${qtd(x.descarte)} de sobra descartada', style: leve?.copyWith(color: corAviso(context))),
            ] else
              Text('Feito junto: ${qtd(x.quantidade)}', style: leve?.copyWith(color: cs.tertiary)),
          if (estouro) Text('Os lotes escolhidos somam mais que o saldo.', style: t.bodySmall?.copyWith(color: corAtraso(context), fontWeight: FontWeight.w700)),
          if (u.falta > 0)
            Text(
              _controla || !_marcando
                  ? 'Faltam ${qtd(u.falta)} no estoque.'
                  : baixa > 0
                      ? 'Serão baixados ${qtd(baixa)}. Faltam ${qtd(u.falta)} no estoque.'
                      : 'Nada será baixado. Faltam ${qtd(u.falta)} no estoque.',
              style: t.bodySmall?.copyWith(color: cor, fontWeight: FontWeight.w700),
            ),
          if (u.falta > 0)
            Wrap(
              children: [
                if (_marcando && u.linha.ehBase && u.junto == null)
                  TextButton.icon(
                    onPressed: _gravando || _buscandoReceita ? null : () => _fazerJunto(u),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Produzir junto'),
                  ),
                TextButton.icon(
                  onPressed: _gravando ? null : () => _contar(u),
                  icon: const Icon(Icons.fact_check_rounded, size: 18),
                  label: const Text('Contar agora'),
                ),
              ],
            ),
          if (u.junto case final j?) _junto(u, j),
        ],
      ),
    );
  }

  Future<void> _editarUso(UsoProducao u) async {
    final r = await mostrarLotesDoUso(context, uso: u, lotes: _plano.lotesDe(u.linha));
    if (r == null || !mounted) return;
    setState(() {
      _erro = null;
      u.usado = r.usado;
      u.escolha = r.escolha;
      _atualizar();
    });
  }

  /// Base feita na mesma produção.
  Widget _junto(UsoProducao u, PreparoProducao j) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sobra = arredondarQuantidade(j.produzida - u.partes.where((x) => x.lote == null).fold<num>(0, (s, x) => s + x.quantidade));
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm, right: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Fazer junto: ${j.linha.nome}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
              IconButton(
                tooltip: 'Não fazer junto',
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: _gravando
                    ? null
                    : () => setState(() {
                          u.junto = null;
                          _erro = null;
                          _atualizar();
                        }),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          CampoQuantidade(
            controller: _campo(j),
            rotulo: 'Quanto fazer',
            unidade: j.linha.unidade,
            enabled: !_gravando,
            onChanged: (_) => _mudarJunto(j),
          ),
          if (sobra > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text('Sobram ${quantidadeCurta(sobra, j.linha.unidade)}, que ficam no estoque.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          for (final x in j.usos) _uso(x),
          _entradas(j),
        ],
      ),
    );
  }

  /// Onde guardar e a validade de cada lote novo.
  Widget _entradas(PreparoProducao p) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final locais = _locaisDe(p.linha);
    Widget linha(EntradaProducao e, bool primeira) {
      final local = SearchableSelectField<int>(
        options: [for (final l in locais) SearchableOption(value: l.id, label: l.rotulo)],
        value: e.localId,
        onChanged: _gravando
            ? null
            : (v) => setState(() {
                  e.localId = v;
                  _erro = null;
                  _validade(p, e);
                }),
        hint: 'Escolha',
        decoration: const InputDecoration(labelText: 'Guardar em'),
      );
      final validade = CampoDataEncomenda(
        rotulo: 'Validade',
        texto: e.validade == null ? '' : formatarDataBr(e.validade!),
        onTap: _gravando
            ? null
            : () async {
                final d = await escolherDataEstoque(context, inicial: e.validade, titulo: 'Validade');
                if (d == null || !mounted) return;
                setState(() {
                  e.validade = d;
                  e.validadeManual = true;
                  _erro = null;
                });
              },
        onLimpar: () => setState(() {
          e.validade = null;
          e.validadeManual = false;
        }),
      );
      final quantidade = primeira
          ? InputDecorator(
              decoration: InputDecoration(labelText: 'Quantidade (${p.linha.unidade})', enabled: false),
              child: Text(formatarQuantidade(e.quantidade), style: e.quantidade < 0 ? TextStyle(color: cs.error) : null),
            )
          : CampoQuantidade(
              controller: _campo(e),
              rotulo: 'Quantidade',
              unidade: p.linha.unidade,
              enabled: !_gravando,
              onChanged: (_) => setState(() {
                _erro = null;
                _atualizar();
              }),
            );
      final remover = primeira
          ? null
          : IconButton(
              tooltip: 'Tirar este local',
              icon: const Icon(Icons.close_rounded),
              onPressed: _gravando
                  ? null
                  : () => setState(() {
                        p.entradas.remove(e);
                        _atualizar();
                      }),
            );
      final dividido = p.entradas.length > 1;
      final estreita = telaEstreita(context);
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Column(
          children: [
            Row(
              spacing: AppSpacing.sm,
              children: [
                if (dividido) Expanded(child: quantidade),
                if (!dividido || !estreita) Expanded(child: local),
                if (p.linha.controlaValidade && !(dividido && estreita)) Expanded(child: validade),
                if (dividido) remover ?? const SizedBox(width: 40),
              ],
            ),
            if (dividido && estreita) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(spacing: AppSpacing.sm, children: [Expanded(child: local), if (p.linha.controlaValidade) Expanded(child: validade)]),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (p.entradas.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              'Informe quanto vai para cada local. O resto fica no primeiro. Cada local com quantidade vira um lote.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        for (final (i, e) in p.entradas.indexed) KeyedSubtree(key: ObjectKey(e), child: linha(e, i == 0)),
        if (p.linha.controlaValidade && p.entradas.any((e) => e.quantidade > 0 && e.localId != null && e.validade == null))
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              'Sem validade. Para ela vir calculada, informe os prazos de "${p.linha.nome}" em Configurar, na tela de estoque.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _gravando
                ? null
                : () => setState(() {
                      p.entradas.add(EntradaProducao(localId: null));
                      _atualizar();
                    }),
            icon: const Icon(Icons.call_split_rounded, size: 18),
            label: const Text('Dividir em outro local'),
          ),
        ),
      ],
    );
  }

  Widget _formulario() {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final p = _principal;
    final unidade = _linhas?[_escolhido]?.unidade;
    final estreita = telaEstreita(context);
    final oque = SearchableSelectField<int>(
      options: [for (final e in _opcoes) SearchableOption(value: e.id, label: e.ehProduto ? e.nome : '${e.nome} (base)')],
      value: _escolhido,
      onChanged: _gravando || widget.producao != null ? null : _escolher,
      hint: 'Escolha a base ou o produto',
      emptyText: 'Nenhuma base pronta ou produto cadastrado',
      decoration: const InputDecoration(labelText: 'O que produzir'),
    );
    final data = CampoDataEncomenda(
      rotulo: 'Data',
      texto: formatarDataBr(_data),
      onTap: _gravando
          ? null
          : () async {
              final d = await escolherDataEstoque(context, inicial: _data, titulo: 'Data da produção', futuro: !_marcando);
              if (d == null || !mounted) return;
              setState(() {
                _data = d;
                for (final x in _principal?.emOrdem ?? const <PreparoProducao>[]) {
                  for (final e in x.entradas) {
                    _validade(x, e);
                  }
                }
              });
            },
    );
    final quantidade = CampoQuantidade(
      controller: _prevista,
      rotulo: 'Quantidade',
      unidade: unidade,
      enabled: !_gravando,
      onChanged: (_) => _mudarPrevista(),
    );
    final pronto = p != null && p.prevista > 0;
    final diferenca = pronto ? arredondarQuantidade(p.produzida - p.prevista) : 0;
    return ListView(
      children: [
        if (_locais.isEmpty) const AvisoEncomenda('Nenhum local ativo. Cadastre em Cadastros > Local de Estoque.'),
        const SizedBox(height: AppSpacing.xs),
        if (estreita) ...[
          oque,
          const SizedBox(height: AppSpacing.sm),
          Row(spacing: AppSpacing.sm, children: [Expanded(child: quantidade), Expanded(child: data)]),
        ] else
          Row(spacing: AppSpacing.sm, children: [Expanded(flex: 3, child: oque), Expanded(flex: 2, child: quantidade), Expanded(flex: 2, child: data)]),
        if (!_marcando && p != null && p.linha.ehBase)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _gravando ? null : () => _calcularPorProduto(p.linha),
              icon: const Icon(Icons.calculate_rounded, size: 18),
              label: const Text('Calcular pelo produto'),
            ),
          ),
        if (_buscandoReceita) const Padding(padding: EdgeInsets.only(top: AppSpacing.md), child: LinearProgressIndicator()),
        if (pronto) ...[
          _titulo('Vai usar'),
          Text(
              _marcando
                  ? 'Já vem o lote que vence primeiro. No lápis você troca o lote ou a quantidade.'
                  : 'O que a receita pede e o que há no estoque hoje. Nada é baixado agora.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          for (final u in p.usos) _uso(u),
          if (_marcando) _titulo('O que ficou pronto'),
          if (_marcando) CampoQuantidade(
            controller: _rendeu,
            rotulo: 'Rendeu',
            unidade: p.linha.unidade,
            enabled: !_gravando,
            onChanged: (_) => setState(() {
              _rendeuManual = true;
              _erro = null;
              _atualizar();
            }),
          ),
          if (_marcando && diferenca != 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${p.linha.qtd(diferenca.abs())} a ${diferenca < 0 ? 'menos' : 'mais'} que o previsto',
                style: t.bodySmall?.copyWith(color: diferenca < 0 ? corAviso(context) : cs.tertiary, fontWeight: FontWeight.w700),
              ),
            ),
          if (_marcando && p.produzida > 0) _entradas(p),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _observacao,
            enabled: !_gravando,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Observação'),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_gravando && _escolhido == null,
      onPopInvokedWithResult: (saiu, _) async {
        if (saiu || _gravando) return;
        final nav = Navigator.of(context);
        if (await confirmarEncomenda(context, titulo: _marcando ? 'Sair sem marcar?' : (widget.editar ? 'Sair sem salvar?' : 'Sair sem registrar?'), texto: 'O que você preencheu será perdido.', confirmar: 'Sair')) nav.pop();
      },
      child: JanelaEstoque(
        titulo: _marcando
            ? 'Produção nº ${widget.producao!.id}: produzida'
            : (widget.editar ? 'Editar produção nº ${widget.producao!.id}' : 'Produzir'),
        subtitulo: _marcando
            ? 'Baixa os ingredientes e coloca no estoque o que ficou pronto.'
            : widget.editar
                ? 'Corrige o que foi registrado. O estoque não muda.'
                : 'Registra o que vai ser feito. O estoque só muda quando você marcar como produzida.',
        corpo: CarregandoOuErro(carregando: _linhas == null && _erroCarga == null, erro: _erroCarga, onTentar: _carregar, child: _formulario()),
        rodape: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_erro != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _gravando || _buscandoReceita || _principal == null ? null : _gravar,
                icon: const Icon(Icons.check_rounded),
                label: Text(_gravando ? 'Gravando…' : (_marcando ? 'Marcar como produzida' : (widget.editar ? 'Salvar' : 'Registrar produção'))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
