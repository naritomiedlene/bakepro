import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/nav.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/components/catalogo_imagens_sheet.dart';
import 'package:bakepro/services/catalogo_imagem_service.dart';
import 'package:bakepro/pages/cadastros/kit/kit_precos_praticados_sheet.dart';
import 'package:bakepro/pages/cadastros/kit/kit_valor_unitario_sheet.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/services/relatorios/kit_ficha_pdf_report.dart';
import 'package:bakepro/services/relatorios/kit_pdf_report.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart' show VendasCusto, VendasReport;
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:bakepro/services/state/app_session_controller.dart';

/// Editor em cascata do Kit:
/// Kit -> (KitProduto + KitEmbalagem)
class KitCascadePage extends StatefulWidget {
  const KitCascadePage({super.key, required this.kitId});

  final int? kitId;

  @override
  State<KitCascadePage> createState() => _KitCascadePageState();
}

class _KitCascadePageState extends State<KitCascadePage> with RegistroDestaqueMixin {
  // Produtos e embalagens ficam em tabelas diferentes (ids podem coincidir):
  // o destaque usa um id com prefixo.
  static String _idProduto(Map<String, dynamic> row) => 'produto:${row['kitprodutoid']}';
  static String _idEmbalagem(Map<String, dynamic> row) => 'embalagem:${row['kitembalagemid']}';

  bool _loading = true;

  /// Quantidade de imagens do catálogo do kit (null = ainda não contou/falhou).
  int? _qtdImagens;
  String? _error;
  Map<String, dynamic>? _kit;
  List<Map<String, dynamic>> _kitProdutos = const [];
  List<Map<String, dynamic>> _kitEmbalagens = const [];
  num? _taxaAdmEmbalagemPct;

  // Métricas por produto do kit.
  // Key = produtoId (kitproduto.produtoid)
  final Map<int, double?> _categoriaPercentualLucroByProdutoId = {};
  final Map<int, double?> _lucroAtualPercentByProdutoId = {};

  // Performance: caches para evitar repetir queries/cálculos pesados
  // (principalmente custo de produção e soma mensal de despesas).
  final Map<int, _ProdutoMetrics> _produtoMetricsCache = {};
  final Map<int, double?> _categoriaLucroCacheByCategoriaId = {};
  final Map<String, double> _somaMensalDespesasCacheByTable = {};
  final Map<int, double> _custoProducaoCacheByProdutoId = {};

  num? _calcTotalProdutosNoKit() {
    if (_kitProdutos.isEmpty) return null;
    num total = 0;
    var any = false;
    for (final row in _kitProdutos) {
      final produto = row['produto'] is Map ? row['produto'] as Map : null;
      final unit = parsePtBrNumber(produto?['valorvenda']);
      final qty = parsePtBrNumber(row['quantidade']);
      if (unit == null || qty == null) continue;
      total += unit * qty;
      any = true;
    }
    return any ? total : null;
  }

  num? _calcTotalEmbalagensNoKit() {
    if (_kitEmbalagens.isEmpty) return null;
    num total = 0;
    var any = false;
    for (final row in _kitEmbalagens) {
      final item = row['item'] is Map ? row['item'] as Map : null;
      final rawUnit = item?['custounitario'];
      final unit = parsePtBrNumber(rawUnit);
      final qty = parsePtBrNumber(row['quantidade']);
      if (unit == null || qty == null) continue;
      total += unit * qty;
      any = true;
    }
    return any ? total : null;
  }

  String _formatPercent(double? v) => v == null ? '—' : '${formatPtBrMoney(v, decimalDigits: 2)}%';

  String _formatSignedPercent(double? v) =>
      v == null ? '—' : '${v >= 0 ? '+' : '-'}${formatPtBrMoney(v.abs(), decimalDigits: 2)}%';

  @override
  void initState() {
    super.initState();
    _load();
    _contarImagens();
  }

  /// Conta as imagens do catálogo do kit, para o botão Imagens indicar se há
  /// imagem carregada. Se falhar, o botão fica com o visual padrão.
  Future<void> _contarImagens() async {
    final kitId = widget.kitId;
    if (kitId == null) return;
    try {
      final contagem = await CatalogoImagemService.kit.contarPorDono([kitId]);
      if (mounted) setState(() => _qtdImagens = contagem[kitId] ?? 0);
    } catch (e) {
      debugPrint('Kit: contagem de imagens falhou: $e');
    }
  }

  /// [silent]: recarga "no lugar" (sem o indicador de carregamento, que fazia
  /// a tela piscar e voltar ao topo) — usada depois de incluir/editar/excluir.
  Future<void> _load({bool silent = false}) async {
    final kitId = widget.kitId;
    if (kitId == null) {
      setState(() {
        _loading = false;
        _error = 'Kit inválido (sem id).';
      });
      return;
    }

    final showSpinner = !silent || _kit == null || _error != null;
    setState(() {
      if (showSpinner) _loading = true;
      _error = null;
    });

    try {
      final empresaId = context.read<AppSessionController>().empresaId;
      final kit = await SupabaseService.selectSingle('kit', filters: {'kitid': kitId});
      final kps = await SupabaseService.select(
        'kitproduto',
        // Trazemos também categoriaid e qtdproduzida para evitar uma query por produto.
        select: 'kitprodutoid,kitid,produtoid,quantidade, produto:produtoid(nome,valorvenda,categoriaid,qtdproduzida)',
        filters: {'kitid': kitId},
        orderBy: 'kitprodutoid',
        ascending: true,
        limit: 500,
      );

      num? taxaAdmPct;
      if (empresaId != null) {
        try {
          final setup = await SupabaseService.selectSingle('empresasetup', filters: {'empresaid': empresaId});
          // Campo esperado pelo usuário: taxaadm (percentual).
          taxaAdmPct = parsePtBrNumber(setup?['taxaadm']);
        } catch (e) {
          // Não falhar o carregamento do Kit por causa do setup.
          debugPrint('Load empresasetup (taxaadm) failed: $e');
          taxaAdmPct = null;
        }
      }
      final kes = await SupabaseService.select(
        'kitembalagem',
        select: 'kitembalagemid,kitid,itemid,quantidade, item:itemid(nome,custounitario, unidade:unidadeid(unidade))',
        filters: {'kitid': kitId},
        orderBy: 'kitembalagemid',
        ascending: true,
        limit: 500,
      );

      kps.sort((a, b) {
        final ap = a['produto'];
        final bp = b['produto'];
        final an = (ap is Map ? (ap['nome']?.toString() ?? '') : '').toLowerCase();
        final bn = (bp is Map ? (bp['nome']?.toString() ?? '') : '').toLowerCase();
        return an.compareTo(bn);
      });
      kes.sort((a, b) {
        final ai = a['item'];
        final bi = b['item'];
        final an = (ai is Map ? (ai['nome']?.toString() ?? '') : '').toLowerCase();
        final bn = (bi is Map ? (bi['nome']?.toString() ?? '') : '').toLowerCase();
        return an.compareTo(bn);
      });

      // Métricas de margem/lucro (usando um produto de referência do kit).
      final Map<int, double?> categoriaByProduto = {};
      final Map<int, double?> lucroByProduto = {};
      if (empresaId != null) {
        final produtoIds = <int>{
          for (final row in kps)
            if (row['produtoid'] is num) (row['produtoid'] as num).toInt(),
        }.toList();

        try {
          // Pré-carrega soma mensal de despesas (fixa/variável) uma única vez.
          await _primeDespesasCacheIfNeeded(empresaId: empresaId);

          final futures = produtoIds.map((pid) {
            final cached = _produtoMetricsCache[pid];
            if (cached != null) return Future.value(cached);

            // Reaproveita o join já carregado em kitproduto -> produto
            final row = kps.cast<Map>().firstWhere(
              (e) => (e['produtoid'] is num) && (e['produtoid'] as num).toInt() == pid,
              orElse: () => const {},
            );
            final produto = row['produto'] is Map ? (row['produto'] as Map).cast<String, dynamic>() : null;
            return _loadProdutoMetrics(produtoId: pid, empresaId: empresaId, produtoFromKitJoin: produto);
          });

          final results = await Future.wait(futures);
          for (final r in results) {
            _produtoMetricsCache[r.produtoId] = r;
            categoriaByProduto[r.produtoId] = r.categoriaPercentualLucro;
            lucroByProduto[r.produtoId] = r.lucroAtualPercent;
          }
        } catch (e) {
          debugPrint('Load Kit metrics by produto failed: $e');
        }
      }

      if (!mounted) return;
      setState(() {
        _kit = kit;
        _kitProdutos = kps;
        _kitEmbalagens = kes;
        _taxaAdmEmbalagemPct = taxaAdmPct;
        _categoriaPercentualLucroByProdutoId
          ..clear()
          ..addAll(categoriaByProduto);
        _lucroAtualPercentByProdutoId
          ..clear()
          ..addAll(lucroByProduto);
      });
    } catch (e) {
      debugPrint('Load Kit cascade failed: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar o kit.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<_ProdutoMetrics> _loadProdutoMetrics({required int produtoId, required dynamic empresaId, Map<String, dynamic>? produtoFromKitJoin}) async {
    try {
      final produto = produtoFromKitJoin ??
          (await SupabaseService.selectSingle(
            'produto',
            select: 'produtoid,categoriaid,valorvenda,qtdproduzida',
            filters: {'produtoid': produtoId},
          ));
      final categoriaId = (produto?['categoriaid'] is num) ? (produto?['categoriaid'] as num).toInt() : null;
      final valorVendaDefinido = parsePtBrNumber(produto?['valorvenda']);
      final qtdProduzida = parsePtBrNumber(produto?['qtdproduzida']) ?? 0.0;

      if (categoriaId == null) return _ProdutoMetrics(produtoId: produtoId, categoriaPercentualLucro: null, lucroAtualPercent: null, precoVendaCalculado: null);

      final categoriaLucroCached = _categoriaLucroCacheByCategoriaId[categoriaId];
      final Map<String, dynamic>? categoria = (categoriaLucroCached != null || _categoriaLucroCacheByCategoriaId.containsKey(categoriaId))
          ? null
          : await SupabaseService.selectSingle(
              'categoria',
              select: 'categoriaid,percentuallucro,percentualrateiodespesa,quantidadeproducaomes',
              filters: {'categoriaid': categoriaId},
            );
      final categoriaLucro = categoriaLucroCached ?? parsePtBrNumber(categoria?['percentuallucro']);
      _categoriaLucroCacheByCategoriaId[categoriaId] = categoriaLucro;

      // Para o rateio/despesa por unidade, precisamos dos campos da categoria.
      // Se não buscamos a categoria agora, buscamos somente os campos necessários.
      final categoriaForRateio = categoria ??
          await SupabaseService.selectSingle(
            'categoria',
            select: 'categoriaid,percentualrateiodespesa,quantidadeproducaomes',
            filters: {'categoriaid': categoriaId},
          );

      final custoProducao = _custoProducaoCacheByProdutoId[produtoId] ?? await _computeCustoProducaoSingle(produtoId);
      _custoProducaoCacheByProdutoId[produtoId] = custoProducao;
      final custoUnitario = (qtdProduzida > 0) ? (custoProducao / qtdProduzida) : 0.0;

      final somaFixa = _somaMensalDespesasCacheByTable['despesafixa'] ?? 0.0;
      final somaVariavel = _somaMensalDespesasCacheByTable['despesavariavel'] ?? 0.0;
      final despesaFixaUn = _computeDespesaUnidadeFromSoma(somaMensal: somaFixa, categoria: categoriaForRateio);
      final despesaVariavelUn = _computeDespesaUnidadeFromSoma(somaMensal: somaVariavel, categoria: categoriaForRateio);

      final baseVenda = custoUnitario + despesaFixaUn + despesaVariavelUn;
      final lucroAtual = (valorVendaDefinido == null || baseVenda == 0) ? null : ((valorVendaDefinido / baseVenda) - 1.0) * 100.0;
      final precoVendaCalculado = (categoriaLucro == null || baseVenda == 0) ? null : baseVenda * ((categoriaLucro / 100.0) + 1.0);

      return _ProdutoMetrics(
        produtoId: produtoId,
        categoriaPercentualLucro: categoriaLucro,
        lucroAtualPercent: lucroAtual,
        precoVendaCalculado: precoVendaCalculado,
        custoUnitario: custoUnitario,
        despesaFixaUn: despesaFixaUn,
        despesaVariavelUn: despesaVariavelUn,
      );
    } catch (e) {
      debugPrint('Kit: load produto metrics failed (produtoId=$produtoId): $e');
      return _ProdutoMetrics(produtoId: produtoId, categoriaPercentualLucro: null, lucroAtualPercent: null, precoVendaCalculado: null);
    }
  }

  Future<void> _primeDespesasCacheIfNeeded({required dynamic empresaId}) async {
    try {
      if (_somaMensalDespesasCacheByTable.containsKey('despesafixa') && _somaMensalDespesasCacheByTable.containsKey('despesavariavel')) return;
      final results = await Future.wait([
        _loadSomaMensalDespesas(table: 'despesafixa', empresaId: empresaId),
        _loadSomaMensalDespesas(table: 'despesavariavel', empresaId: empresaId),
      ]);
      _somaMensalDespesasCacheByTable['despesafixa'] = results[0];
      _somaMensalDespesasCacheByTable['despesavariavel'] = results[1];
    } catch (e) {
      debugPrint('Kit: prime despesas cache failed: $e');
    }
  }

  Future<double> _loadSomaMensalDespesas({required String table, required dynamic empresaId}) async {
    try {
      var query = SupabaseConfig.client.from(table).select('valormensal').eq('empresaid', empresaId);
      // Despesas fixas e variáveis: somente as ativas entram no total.
      query = query.eq('status', 'A');
      final dynamic despesasRaw = await query.limit(5000);
      var somaMensal = 0.0;
      if (despesasRaw is List) {
        for (final d in despesasRaw) {
          if (d is! Map) continue;
          somaMensal += parsePtBrNumber(d['valormensal']) ?? 0.0;
        }
      }
      return somaMensal;
    } catch (e) {
      debugPrint('Kit: load soma mensal despesas failed (table=$table): $e');
      return 0.0;
    }
  }

  Future<double> _computeCustoProducaoSingle(int produtoId) async {
    try {
      final dynamic prs = await SupabaseConfig.client
          .from('produtoreceita')
          .select('produtoid,quantidadereceita, receita:receitaid(custoreceita,qtdreceita)')
          .eq('produtoid', produtoId)
          .limit(5000);
      // Revenda: o item comprado entra como uma receita de 1 unidade.
      final revenda = await ProdutoRevenda.comoReceitas([produtoId]);

      var total = 0.0;
      if (prs is List) {
        for (final pr in [...prs, ...revenda]) {
          if (pr is! Map) continue;
          final qtd = parsePtBrNumber(pr['quantidadereceita']) ?? 0.0;
          final receita = pr['receita'] is Map ? pr['receita'] as Map : null;
          final custoReceita = parsePtBrNumber(receita?['custoreceita']) ?? 0.0;
          final qtdReceita = parsePtBrNumber(receita?['qtdreceita']) ?? 0.0;
          if (qtd <= 0 || custoReceita <= 0 || qtdReceita <= 0) continue;
          total += (custoReceita / qtdReceita) * qtd;
        }
      }
      return total;
    } catch (e) {
      debugPrint('Kit: compute custo producao failed: $e');
      return 0.0;
    }
  }

  double _computeDespesaUnidadeFromSoma({required double somaMensal, required Map<String, dynamic>? categoria}) {
    final percentual = parsePtBrNumber(categoria?['percentualrateiodespesa']) ?? 0.0;
    final qtdProducaoMes = parsePtBrNumber(categoria?['quantidadeproducaomes']) ?? 0.0;
    if (percentual <= 0 || qtdProducaoMes <= 0 || somaMensal <= 0) return 0.0;
    return somaMensal * (percentual / 100.0) / qtdProducaoMes;
  }

  Future<void> _editKit() async {
    final def = Cadastros.byKey('kit');
    final row = _kit;
    if (def == null || row == null) return;

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(definition: def, initialRow: row),
    );
    if (ok == true) await _load(silent: true);
  }

  Future<void> _addKitProduto() async {
    final def = Cadastros.byKey('kitproduto');
    final kitId = widget.kitId;
    if (def == null || kitId == null) return;

    final res = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        forcedValues: {'kitid': kitId},
        hiddenColumns: const {'kitid'},
        readOnlyColumns: const {'kitid'},
      ),
    );
    if (res == null || res == false) return;
    // Produto recém-adicionado fica em destaque (como na edição).
    if (res is Map<String, dynamic> && res['kitprodutoid'] != null) marcarRegistroEditado(_idProduto(res));
    await _load(silent: true);
    _mostrarRegistroNoKit();
  }

  Future<void> _editKitProduto(Map<String, dynamic> row) async {
    final def = Cadastros.byKey('kitproduto');
    final kitId = widget.kitId;
    if (def == null || kitId == null) return;
    // Ao voltar (salvando ou cancelando), o produto fica em destaque.
    marcarRegistroEditado(_idProduto(row));

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        initialRow: row,
        forcedValues: {'kitid': kitId},
        hiddenColumns: const {'kitid'},
        readOnlyColumns: const {'kitid'},
      ),
    );
    if (ok == true) await _load(silent: true);
    _mostrarRegistroNoKit();
  }

  /// Etiqueta de preço do produto do kit: abre a tela "Preço de venda" (a
  /// mesma da Precificação e da lista de Produtos). O preço é do produto, então
  /// vale também fora deste kit. Ao salvar, recalcula o lucro do produto e
  /// recarrega o kit (totais dos produtos e do kit no cabeçalho).
  Future<void> _editarPrecoVendaProduto(Map<String, dynamic> row) async {
    final pid = row['produtoid'];
    if (pid is! num) return;
    final produtoId = pid.toInt();
    final produto = row['produto'] is Map ? row['produto'] as Map : null;
    final m = _produtoMetricsCache[produtoId];
    // Ao voltar (salvando ou cancelando), o produto fica em destaque.
    marcarRegistroEditado(_idProduto(row));

    final didSave = await context.push<bool>(
      '${AppRoutes.listasPrecificacaoProdutos}/$produtoId/preco-venda',
      extra: {
        'produtoId': produtoId,
        'nome': (produto?['nome'] ?? '').toString().trim(),
        'percentualLucro': m?.categoriaPercentualLucro ?? 0.0,
        'custoProdUn': m?.custoUnitario ?? 0.0,
        'despesaFixaUn': m?.despesaFixaUn ?? 0.0,
        'despesaVarUn': m?.despesaVariavelUn ?? 0.0,
        'valorVendaInicial': parsePtBrNumber(produto?['valorvenda'])?.toDouble(),
      },
    );
    if (!mounted) return;
    if (didSave == true) {
      // O lucro atual depende do preço definido: refaz as métricas do produto.
      _produtoMetricsCache.remove(produtoId);
      await _load(silent: true);
    }
    _mostrarRegistroNoKit();
  }

  Future<void> _deleteKitProduto(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['kitprodutoid'];
    if (id is! num) return;

    final produtoNome = ((row['produto'] as Map?)?['nome'] ?? '').toString().trim();
    final identifier = produtoNome.isNotEmpty ? produtoNome : '#${id.toInt()}';

    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir produto do kit?',
        recordIdentifier: identifier,
        message: 'Esta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('kitproduto', filters: {'kitprodutoid': id});
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      debugPrint('Delete kitproduto failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  Future<void> _addKitEmbalagem() async {
    final def = Cadastros.byKey('kitembalagem');
    final kitId = widget.kitId;
    if (def == null || kitId == null) return;

    final res = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        forcedValues: {'kitid': kitId},
        hiddenColumns: const {'kitid'},
        readOnlyColumns: const {'kitid'},
      ),
    );
    if (res == null || res == false) return;
    // Embalagem recém-adicionada fica em destaque (como na edição).
    if (res is Map<String, dynamic> && res['kitembalagemid'] != null) marcarRegistroEditado(_idEmbalagem(res));
    await _load(silent: true);
    _mostrarRegistroNoKit();
  }

  Future<void> _editKitEmbalagem(Map<String, dynamic> row) async {
    final def = Cadastros.byKey('kitembalagem');
    final kitId = widget.kitId;
    if (def == null || kitId == null) return;
    // Ao voltar (salvando ou cancelando), a embalagem fica em destaque.
    marcarRegistroEditado(_idEmbalagem(row));

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        initialRow: row,
        forcedValues: {'kitid': kitId},
        hiddenColumns: const {'kitid'},
        readOnlyColumns: const {'kitid'},
      ),
    );
    if (ok == true) await _load(silent: true);
    _mostrarRegistroNoKit();
  }

  Future<void> _deleteKitEmbalagem(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['kitembalagemid'];
    if (id is! num) return;

    final embalagemNome = ((row['item'] as Map?)?['nome'] ?? '').toString().trim();
    final identifier = embalagemNome.isNotEmpty ? embalagemNome : '#${id.toInt()}';

    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir embalagem do kit?',
        recordIdentifier: identifier,
        message: 'Esta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('kitembalagem', filters: {'kitembalagemid': id});
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      debugPrint('Delete kitembalagem failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  /// Imagens do catálogo deste kit.
  Future<void> _abrirImagens() async {
    final kit = _kit;
    final kitId = kit?['kitid'];
    if (kit == null || kitId is! num) return;
    final empresaRaw = kit['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    await showCatalogoImagensSheet(
      context,
      service: CatalogoImagemService.kit,
      donoId: kitId.toInt(),
      empresaId: empresaId,
      nomeDono: (kit['nome'] ?? 'Kit').toString().trim(),
    );
    // Pode ter adicionado/excluído imagens: atualiza o botão.
    await _contarImagens();
  }

  /// Valor unitário de venda: total do kit sem taxas e preço praticado do Site
  /// e de cada delivery ÷ soma das quantidades dos produtos.
  /// (A lista de Kit abre a mesma janela usando `KitTotals.totalItens`.)
  Future<void> _abrirValorUnitario(num? totalKit) async {
    final kit = _kit;
    final kitId = kit?['kitid'];
    if (kit == null || kitId is! num) return;
    final empresaRaw = kit['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    num? totalItens;
    for (final row in _kitProdutos) {
      final q = parsePtBrNumber(row['quantidade']);
      if (q != null) totalItens = (totalItens ?? 0) + q;
    }
    await showKitValorUnitarioSheet(
      context,
      kitId: kitId.toInt(),
      empresaId: empresaId,
      nomeKit: (kit['nome'] ?? 'Kit').toString().trim(),
      totalKit: totalKit,
      totalItens: totalItens,
      somenteDelivery: kitSomenteDelivery(kit),
    );
  }

  /// PDF "Ficha do kit": mesmos valores da tela + preços a publicar (site e
  /// deliveries ativos), como na lista de kits.
  Future<void> _abrirPdf() async {
    final kit = _kit;
    if (kit == null) return;
    final session = context.read<AppSessionController>();
    final empresaId = session.empresaId;
    final empresa = session.empresaLabel;
    final produtos = <KitFichaProduto>[];
    for (final row in _kitProdutos) {
      final p = row['produto'] is Map ? row['produto'] as Map : null;
      final pid = row['produtoid'] is num ? (row['produtoid'] as num).toInt() : null;
      final m = pid == null ? null : _produtoMetricsCache[pid];
      produtos.add(KitFichaProduto(
        nome: (p?['nome'] ?? row['produtoid'] ?? 'Produto').toString(),
        quantidade: parsePtBrNumber(row['quantidade']),
        precoVendaUn: parsePtBrNumber(p?['valorvenda']),
        precoCalculadoUn: m?.precoVendaCalculado,
        lucroAtualPct: m?.lucroAtualPercent,
      ));
    }
    final embalagens = [
      for (final row in _kitEmbalagens)
        KitFichaEmbalagem(
          nome: ((row['item'] as Map?)?['nome'] ?? row['itemid'] ?? 'Item').toString(),
          unidade: _unidadeItem(row['item']),
          quantidade: parsePtBrNumber(row['quantidade']),
          custoUnitario: _parseCustoUnitario(row['item']),
        ),
    ];
    final taxaAdm = _taxaAdmEmbalagemPct;
    final classificacaoId = kit['classificacaokitid'];

    Future<Uint8List> build(PdfPageFormat format) async {
      // Dados só do PDF (não ficam na tela do kit): classificação, imposto,
      // taxa motoboy e deliveries ativos da empresa.
      String? classificacao;
      num? imposto;
      num? taxaMotoboy;
      num? taxaPix;
      num? taxaCartao;
      final praticados = <String, KitPrecoPraticado>{};
      var deliveries = <KitPdfDelivery>[];
      try {
        if (classificacaoId is num) {
          final c = await SupabaseService.selectSingle('classificacaokit', select: 'nome', filters: {'classificacaokitid': classificacaoId});
          classificacao = c?['nome']?.toString().trim();
        }
        if (empresaId != null) {
          final setup = await SupabaseService.selectSingle(
            'empresasetup',
            select: 'imposto,taxamotoboy,taxapix,taxacartaocredito',
            filters: {'empresaid': empresaId},
          );
          imposto = parsePtBrNumber(setup?['imposto']);
          taxaMotoboy = parsePtBrNumber(setup?['taxamotoboy']);
          taxaPix = parsePtBrNumber(setup?['taxapix']);
          taxaCartao = parsePtBrNumber(setup?['taxacartaocredito']);
          // Preços praticados deste kit (por canal e forma de pagamento).
          final kitId = widget.kitId;
          if (kitId != null) {
            final precoRows = await SupabaseService.select(
              'kitpreco',
              select: kitPrecoSelect,
              filters: {'empresaid': empresaId, 'kitid': kitId},
              limit: 200,
            );
            for (final r in precoRows) {
              final p = KitPrecoPraticado.fromRow(r);
              if (p != null) praticados[p.chave] = p;
            }
          }
          final rows = await SupabaseService.select(
            'empresadelivery',
            select: 'deliveryid,taxadelivery, delivery:deliveryid(nome)',
            filters: {'empresaid': empresaId, 'status': 'A'},
            limit: 100,
          );
          deliveries = [
            for (final r in rows)
              KitPdfDelivery(
                nome: ((r['delivery'] is Map ? (r['delivery'] as Map)['nome'] : null) ?? 'Delivery #${r['deliveryid']}').toString().trim(),
                taxaPct: parsePtBrNumber(r['taxadelivery']),
                precoPraticado: r['deliveryid'] is num ? praticados[kitPrecoChave((r['deliveryid'] as num).toInt(), KitFormaPagamento.app)]?.valor : null,
              ),
          ];
        }
      } catch (e) {
        debugPrint('Kit PDF: load extras failed: $e');
      }
      // Custos para o lucro líquido; se falharem, ele sai como "-".
      VendasCusto? custo;
      try {
        final kitId = widget.kitId;
        final empresaKit = kit['empresaid'] ?? empresaId;
        if (kitId != null && empresaKit is num) {
          custo = (await VendasReport.custoDosKits({kitId: empresaKit.toInt()}))[kitId];
        }
      } catch (e) {
        debugPrint('Kit PDF: custos para o lucro líquido falharam: $e');
      }
      return KitFichaPdfReport.build(
        format: format,
        empresa: empresa,
        nome: (kit['nome'] ?? 'Kit').toString().trim(),
        classificacao: classificacao,
        descricao: kit['descricao']?.toString(),
        inativo: (kit['status'] ?? '').toString().trim().toUpperCase() == 'I',
        somenteDelivery: kitSomenteDelivery(kit),
        produtos: produtos,
        embalagens: embalagens,
        taxaAdmPct: taxaAdm,
        impostoPct: imposto,
        taxaMotoboyPct: taxaMotoboy,
        taxaPixPct: taxaPix,
        taxaCartaoPct: taxaCartao,
        precoPraticadoSitePix: praticados[kitPrecoChave(null, KitFormaPagamento.pix)]?.valor,
        precoPraticadoSiteCartao: praticados[kitPrecoChave(null, KitFormaPagamento.cartao)]?.valor,
        deliveries: deliveries,
        custo: custo,
      );
    }

    final nomeArquivo = (kit['nome'] ?? 'kit').toString().trim();
    await showPdfPreviewDialog(context, titulo: 'Ficha do kit', arquivo: 'kit_$nomeArquivo', build: build);
  }

  final ScrollController _rolagem = ScrollController();
  final GlobalKey _rolagemKey = GlobalKey(debugLabel: 'kitRolagem');
  final GlobalKey _cabecalhoProdutosKey = GlobalKey(debugLabel: 'kitCabecalhoProdutos');
  final GlobalKey _cabecalhoEmbalagensKey = GlobalKey(debugLabel: 'kitCabecalhoEmbalagens');

  @override
  void dispose() {
    _rolagem.dispose();
    super.dispose();
  }

  /// Rola até o card do registro em destaque (editado ou recém-adicionado) se
  /// ele não estiver todo visível. O Scrollable.ensureVisible não calcula
  /// certo dentro das seções com cabeçalho fixo (SliverMainAxisGroup) e deixava
  /// o card cortado no rodapé; aqui a posição é medida e o cabeçalho fixo da
  /// seção é descontado no topo.
  void _mostrarRegistroNoKit() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_rolagem.hasClients || registroEmDestaqueId == null) return;
      final card = contextoRegistroEditado?.findRenderObject();
      final area = _rolagemKey.currentContext?.findRenderObject();
      if (card is! RenderBox || area is! RenderBox || !card.attached || !area.attached) return;

      final topo = card.localToGlobal(Offset.zero, ancestor: area).dy;
      final base = topo + card.size.height;
      final altura = area.size.height;
      final cabecalhoKey = registroEmDestaqueId.toString().startsWith('embalagem:') ? _cabecalhoEmbalagensKey : _cabecalhoProdutosKey;
      final cabecalho = cabecalhoKey.currentContext?.findRenderObject();
      final alturaCabecalho = cabecalho is RenderBox && cabecalho.hasSize ? cabecalho.size.height : 0.0;

      const folga = AppSpacing.sm;
      double delta = 0;
      if (base > altura - folga) {
        // Cortado embaixo: rola até a base aparecer (sem esconder o topo).
        delta = base - altura + folga;
        final limite = topo - alturaCabecalho - folga;
        if (delta > limite) delta = limite;
      } else if (topo < alturaCabecalho + folga) {
        // Escondido em cima (atrás do cabeçalho fixo).
        delta = topo - alturaCabecalho - folga;
      }
      if (delta.abs() < 1) return;

      final pos = _rolagem.position;
      final destino = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
      _rolagem.animateTo(destino, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  /// Cabeçalho de seção fixo no topo enquanto a seção rola (com o fundo da
  /// tela, para os cards passarem por baixo sem aparecer através dele).
  Widget _cabecalhoFixo(BuildContext context, GlobalKey key, Widget header) {
    return PinnedHeaderSliver(
      child: ColoredBox(
        key: key,
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: header,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final totalProdutosNoKit = _calcTotalProdutosNoKit();
    final totalEmbalagensNoKit = _calcTotalEmbalagensNoKit();
    final taxaAdmPct = _taxaAdmEmbalagemPct;
    final totalEmbalagensComTaxa = totalEmbalagensNoKit == null
        ? null
        : totalEmbalagensNoKit * (1 + ((taxaAdmPct ?? 0) / 100));
    final totalKit = (totalProdutosNoKit == null && totalEmbalagensNoKit == null)
        ? null
        : (totalProdutosNoKit ?? 0) + (totalEmbalagensComTaxa ?? 0);
    final produtosSubtitle = '';
    final embalagensSubtitle = '';

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(builder: (context) {
              final estreito = _estreito(context);
              // Ações do topo. Celular: só os ícones, numa linha abaixo do
              // título (na mesma linha o nome do kit ficava quase todo cortado).
              Widget acao(IconData icon, String label, VoidCallback? onPressed, {Color? cor}) {
                final c = cor ?? cs.primary;
                return estreito
                    ? IconButton.outlined(onPressed: onPressed, tooltip: label, icon: Icon(icon, color: c))
                    : OutlinedButton.icon(
                        onPressed: onPressed,
                        icon: Icon(icon, color: c),
                        label: Text(label, style: TextStyle(color: c)),
                      );
              }
              // Imagens: com imagem, ícone cheio e a quantidade; sem imagem,
              // âmbar e "Sem imagens" (como o botão de imagens da lista de Kit).
              final qtdImagens = _qtdImagens;
              final semImagens = qtdImagens == 0;
              final rotuloImagens = qtdImagens == null || qtdImagens == 0
                  ? (semImagens ? 'Sem imagens' : 'Imagens')
                  : 'Imagens ($qtdImagens)';
              final corSemImagens = Theme.of(context).brightness == Brightness.dark
                  ? AppStatusColors.materiaisActionDark
                  : AppStatusColors.materiaisActionLight;
              final acoes = [
                // Imagens do catálogo do kit (ver, adicionar e excluir).
                acao(
                  semImagens ? Icons.photo_library_outlined : Icons.photo_library_rounded,
                  rotuloImagens,
                  _loading || _kit == null ? null : _abrirImagens,
                  cor: semImagens ? corSemImagens : null,
                ),
                // Valor unitário de venda do item (total do kit ÷ itens), por canal.
                acao(Icons.pie_chart_outline_rounded, 'Valor unitário', _loading || _kit == null ? null : () => _abrirValorUnitario(totalKit)),
                // PDF: ficha deste kit (produtos, embalagens e preços a publicar).
                acao(Icons.picture_as_pdf_rounded, 'PDF', _loading || _kit == null ? null : _abrirPdf),
                acao(Icons.refresh_rounded, 'Atualizar', _loading ? null : _load),
              ];
              final linhaTitulo = [
                IconButton(
                  onPressed: () => context.pop(),
                  icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                  tooltip: 'Voltar',
                ),
                const SizedBox(width: AppSpacing.sm),
                // Título fixo (fora da rolagem) com o nome do kit, para ele continuar
                // visível quando o card do kit sai da tela.
                Expanded(child: Text(_tituloComNome('Kit', _kit), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge)?.copyWith(fontWeight: FontWeight.w800))),
              ];
              final botoes = [
                for (var i = 0; i < acoes.length; i++) ...[if (i > 0) const SizedBox(width: AppSpacing.sm), acoes[i]],
                const SizedBox(width: AppSpacing.xs),
                const AjudaBotao('kit'),
              ];
              if (estreito) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(children: linhaTitulo),
                    const SizedBox(height: AppSpacing.xs),
                    Row(mainAxisSize: MainAxisSize.min, children: botoes),
                  ],
                );
              }
              return Row(children: [...linhaTitulo, const SizedBox(width: AppSpacing.sm), ...botoes]);
            }),
            const SizedBox(height: AppSpacing.sm),
            const SizedBox(height: AppSpacing.lg),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? _ErrorPanel(message: _error!, onRetry: _load)
                      // Cada seção (Produtos / Embalagens) tem o cabeçalho fixo no
                      // topo enquanto rola, para o botão Adicionar ficar sempre à mão.
                      // Os cards de cada seção ficam numa coluna (e não lista
                      // preguiçosa): todos ficam montados, para conseguir rolar até
                      // o registro em destaque mesmo no fim (ex.: recém-adicionado).
                      : CustomScrollView(
                          key: _rolagemKey,
                          controller: _rolagem,
                          slivers: [
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                             _KitHeaderCard(
                               kit: _kit ?? const {},
                               onEdit: _editKit,
                               totalProdutos: totalProdutosNoKit,
                               totalEmbalagens: totalEmbalagensNoKit,
                               taxaAdmPct: taxaAdmPct,
                               totalEmbalagensComTaxa: totalEmbalagensComTaxa,
                               totalKit: totalKit,
                             ),
                            const SizedBox(height: AppSpacing.lg),
                                ],
                              ),
                            ),
                            SliverMainAxisGroup(
                              slivers: [
                            _cabecalhoFixo(context, _cabecalhoProdutosKey, _SectionHeader(
                              title: 'Produtos do Kit',
                              subtitle: produtosSubtitle,
                              titleTrailing: totalProdutosNoKit == null
                                  ? null
                                  : _InlineValuePill(
                                      icon: Icons.payments_rounded,
                                      label: 'Valor dos produtos',
                                      calculated: true,
                                      value: formatPtBrCurrency(totalProdutosNoKit),
                                    ),
                              primaryActionLabel: 'Adicionar',
                              primaryActionIcon: Icons.add_rounded,
                              onPrimaryAction: _addKitProduto,
                            )),
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                            if (_kitProdutos.isEmpty)
                              _EmptyInlineCard(message: 'Nenhum produto adicionado a este kit.')
                            else
                              for (final (i, row) in _kitProdutos.indexed)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                                    child: _KitChildCard(
                                      key: chaveDoRegistro(_idProduto(row)),
                                      posicao: i + 1,
                                      total: _kitProdutos.length,
                                      destaque: registroEmDestaque(_idProduto(row)),
                                      icon: Icons.local_offer_rounded,
                                      title: ((row['produto'] as Map?)?['nome'] ?? row['produtoid'] ?? 'Produto').toString(),
                                      titleTrailing: () {
                                        final pid = row['produtoid'];
                                        final produtoId = pid is num ? pid.toInt() : null;
                                        if (produtoId == null) return const <Widget>[];

                                        final precoCalc = _produtoMetricsCache[produtoId]?.precoVendaCalculado;
                                        final value = precoCalc == null ? '—' : '${formatPtBrCurrency(precoCalc)}/un';
                                        return <Widget>[
                                          _InlineMetricPill(icon: Icons.calculate_rounded, label: 'Preço venda calc.', value: value, total: true),
                                        ];
                                      }(),
                                      secondaryLine: _formatValorVendaUnitario(row['produto']),
                                      secondaryLineColor: AppStatusColors.precoVendaBackground,
                                      quantity: row['quantidade'],
                                      unitValue: parsePtBrNumber((row['produto'] as Map?)?['valorvenda']),
                                      oneLineMetrics: true,
                                      extraOneLineMetrics: () {
                                        final pid = row['produtoid'];
                                        final produtoId = pid is num ? pid.toInt() : null;
                                        if (produtoId == null) return const <Widget>[];
                                        final catPct = _categoriaPercentualLucroByProdutoId[produtoId];
                                        final lucroPct = _lucroAtualPercentByProdutoId[produtoId];
                                        final precoCalcProduto = _produtoMetricsCache[produtoId]?.precoVendaCalculado;
                                        final precoDefinidoProduto = parsePtBrNumber((row['produto'] as Map?)?['valorvenda']);
                                        final categoriaLucroValue = _formatPercent(catPct);
                                        final lucroAtualValue = _formatSignedPercent(lucroPct);

                                        return <Widget>[
                                          _InlineMetricPill(icon: Icons.percent_rounded, label: 'Margem cat.', value: categoriaLucroValue),
                                          // Mesmos estados da Precificação: prejuízo (< 0) bordô;
                                          // atenção (abaixo da margem da categoria) âmbar; normal ameixa.
                                          _InlineMetricPill(
                                            icon: Icons.trending_up_rounded,
                                            label: 'Lucro atual',
                                            calculated: true,
                                            value: lucroAtualValue,
                                            fillColor: switch (lucroPct) {
                                              final p? when p < 0 => AppStatusColors.lucroPrejuizoBackground,
                                              // Âmbar só se o definido estiver de fato abaixo do calculado
                                              // (arredondamento em centavos não conta).
                                              final p? when catPct != null &&
                                                      p < catPct &&
                                                      precoCalcProduto != null &&
                                                      precoDefinidoProduto != null &&
                                                      precoDefinidoAbaixoDoCalculado(precoDefinidoProduto, precoCalcProduto) =>
                                                AppStatusColors.lucroAtencaoBackground,
                                              _ => null,
                                            },
                                          ),
                                        ];
                                      }(),
                                      onPrecoVenda: row['produtoid'] is num ? () => _editarPrecoVendaProduto(row) : null,
                                      onEdit: () => _editKitProduto(row),
                                      onDelete: () => _deleteKitProduto(row),
                                    ),
                                  ),
                            const SizedBox(height: AppSpacing.lg),
                                ],
                              ),
                            ),
                              ],
                            ),
                            SliverMainAxisGroup(
                              slivers: [
                            _cabecalhoFixo(context, _cabecalhoEmbalagensKey, _SectionHeader(
                              title: 'Embalagens do Kit',
                              subtitle: embalagensSubtitle,
                              titleTrailing: totalEmbalagensNoKit == null
                                  ? null
                                  : _InlineValuePill(
                                      icon: Icons.payments_rounded,
                                      label: 'Valor das embalagens',
                                      calculated: true,
                                      value: formatPtBrCurrency(totalEmbalagensNoKit),
                                    ),
                              primaryActionLabel: 'Adicionar',
                              primaryActionIcon: Icons.add_rounded,
                              onPrimaryAction: _addKitEmbalagem,
                            )),
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                            if (_kitEmbalagens.isEmpty)
                              _EmptyInlineCard(message: 'Nenhuma embalagem adicionada a este kit.')
                            else
                              for (final (i, row) in _kitEmbalagens.indexed)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                                    child: _KitChildCard(
                                      key: chaveDoRegistro(_idEmbalagem(row)),
                                      posicao: i + 1,
                                      total: _kitEmbalagens.length,
                                      destaque: registroEmDestaque(_idEmbalagem(row)),
                                      icon: Icons.inventory_2_rounded,
                                      // Nome com a unidade do item, como nas listas: "Caixa ... (caixa)".
                                      title: _tituloEmbalagem(row),
                                      secondaryLine: _formatCustoUnitario(row['item']),
                                      quantity: row['quantidade'],
                                      // Qtde com a unidade do item (ex.: "2 caixa").
                                      quantityUnit: _unidadeItem(row['item']),
                                      unitValue: _parseCustoUnitario(row['item']),
                                      oneLineMetrics: true,
                                      onEdit: () => _editKitEmbalagem(row),
                                      onDelete: () => _deleteKitEmbalagem(row),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                              ],
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unidade do item da embalagem (ex.: "caixa"); null se não houver.
String? _unidadeItem(Object? itemRaw) {
  final item = itemRaw is Map ? itemRaw : null;
  final u = (item?['unidade'] as Map?)?['unidade']?.toString().trim();
  return (u == null || u.isEmpty) ? null : u;
}

String _tituloEmbalagem(Map<String, dynamic> row) {
  final nome = ((row['item'] as Map?)?['nome'] ?? row['itemid'] ?? 'Item').toString();
  final unidade = _unidadeItem(row['item']);
  return unidade == null ? nome : '$nome ($unidade)';
}

String? _formatCustoUnitario(Object? itemRaw) {
  final item = itemRaw is Map ? itemRaw : null;
  final v = _parseCustoUnitario(item);
  if (v == null) return null;
  // Custo na unidade do item, com 4 casas (ex.: R$ 0,2075/cm).
  return 'Custo unitário: ${formatPtBrCurrency(v, decimalDigits: 4)}/${_unidadeItem(item) ?? 'un'}';
}

num? _parseCustoUnitario(Object? itemRaw) {
  final item = itemRaw is Map ? itemRaw : null;
  final raw = item?['custounitario'];
  return parsePtBrNumber(raw);
}

/// Tela estreita (celular), mesmo limite de 600px das outras telas: cards e
/// botões vão para baixo do nome em vez de ficarem ao lado.
bool _estreito(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

class _KitHeaderCard extends StatelessWidget {
  const _KitHeaderCard({
    required this.kit,
    required this.onEdit,
    required this.totalProdutos,
    required this.totalEmbalagens,
    required this.taxaAdmPct,
    required this.totalEmbalagensComTaxa,
    required this.totalKit,
  });

  final Map<String, dynamic> kit;
  final VoidCallback onEdit;
  final num? totalProdutos;
  final num? totalEmbalagens;
  final num? taxaAdmPct;
  final num? totalEmbalagensComTaxa;
  final num? totalKit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nome = (kit['nome'] ?? 'Kit').toString();
    final descricao = (kit['descricao'] ?? kit['descricaokit'] ?? '').toString().trim();
    final statusRaw = (kit['status'] ?? '').toString().trim();
    final statusUpper = statusRaw.toUpperCase();
    final isInactive = statusUpper == 'I' || statusUpper == 'INATIVO';

    final taxaPillValue = taxaAdmPct == null ? '—' : '${formatPtBrMoney(taxaAdmPct!, decimalDigits: 2)}%';
    final totalEmbalagensComTaxaComputed = (totalEmbalagens == null)
        ? null
        : totalEmbalagens! * (1 + ((taxaAdmPct ?? 0) / 100));
    final totalEmbalagensComTaxaValue = totalEmbalagensComTaxa ?? totalEmbalagensComTaxaComputed;

    final nomeText = Text(
      nome,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.2, height: 1.05),
    );
    final nomeRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(child: nomeText),
        if (isInactive) ...[
          const SizedBox(width: AppSpacing.sm),
          Padding(padding: const EdgeInsets.only(top: 2), child: _KitPill(text: 'Inativo')),
        ],
      ],
    );
    final descricaoText = descricao.isEmpty
        ? null
        // Descrição completa (mantém as quebras de linha digitadas).
        : Text(descricao, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.25));
    final pills = Wrap(
      spacing: AppSpacing.sm,
      runSpacing: 6,
      children: [
        _InlineValuePill(icon: Icons.local_offer_rounded, label: 'Produtos', value: totalProdutos == null ? '—' : formatPtBrCurrency(totalProdutos!), calculated: true),
        _InlineValuePill(icon: Icons.inventory_2_rounded, label: 'Embalagens', value: totalEmbalagens == null ? '—' : formatPtBrCurrency(totalEmbalagens!), calculated: true),
        _InlineValuePill(icon: Icons.percent_rounded, label: 'Taxa adm embalagem', value: taxaPillValue),
        _InlineValuePill(
          icon: Icons.payments_rounded,
          label: 'Valor total embalagem - R\$',
          total: true,
          value: totalEmbalagensComTaxaValue == null ? '—' : formatPtBrCurrency(totalEmbalagensComTaxaValue),
        ),
        _InlineValuePill(
          icon: Icons.account_balance_wallet_rounded,
          label: 'Valor total do kit - R\$',
          total: true,
          value: totalKit == null ? '—' : formatPtBrCurrency(totalKit!),
        ),
      ],
    );
    final estreito = _estreito(context);
    final editar = estreito
        ? IconButton.filled(
            onPressed: onEdit,
            tooltip: 'Editar dados',
            style: IconButton.styleFrom(backgroundColor: AppBrandColors.terracotta),
            icon: const Icon(Icons.edit_rounded, color: AppBrandColors.onTerracotta),
          )
        : FilledButton.icon(
            onPressed: onEdit,
            style: FilledButton.styleFrom(backgroundColor: AppBrandColors.terracotta),
            icon: const Icon(Icons.edit_rounded, color: AppBrandColors.onTerracotta),
            label: const Text('Editar dados', style: TextStyle(color: AppBrandColors.onTerracotta)),
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: AppSpacing.paddingLg,
        // Tela estreita: nome e botão em cima; descrição e cards embaixo, na
        // largura toda do card (ao lado do botão eles estouravam).
        child: estreito
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Padding(padding: const EdgeInsets.only(top: 6), child: nomeRow)),
                      const SizedBox(width: AppSpacing.sm),
                      editar,
                    ],
                  ),
                  if (descricaoText != null) ...[const SizedBox(height: 6), descricaoText],
                  const SizedBox(height: 10),
                  pills,
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        nomeRow,
                        if (descricaoText != null) ...[const SizedBox(height: 6), descricaoText],
                        const SizedBox(height: 10),
                        pills,
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  editar,
                ],
              ),
      ),
    );
  }
}

String? _formatValorVendaUnitario(Object? produtoRaw) {
  final p = produtoRaw is Map ? produtoRaw : null;
  final valor = parsePtBrNumber(p?['valorvenda']);
  if (valor == null) return null;
  return 'Preço de venda: ${formatPtBrCurrency(valor)}/un';
}

class _KitPill extends StatelessWidget {
  const _KitPill({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isInactive = text.trim().toLowerCase() == 'inativo';
    // Active status should be visually softer than inactive.
    final bg = isInactive ? cs.errorContainer : cs.primaryContainer.withValues(alpha: 0.55);
    final fg = isInactive ? cs.onErrorContainer : cs.onPrimaryContainer;
    final border = isInactive ? cs.error.withValues(alpha: 0.22) : cs.primary.withValues(alpha: 0.22);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
      ),
    );
  }
}

class _InfoMetricCard extends StatelessWidget {
  const _InfoMetricCard({required this.icon, required this.label, required this.value, this.total = false});

  final IconData icon;
  final String label;
  final String value;

  /// Total calculado (conta sobre outros calculados): ameixa com borda dourado-mel.
  final bool total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Hoje o card só é usado para total (Valor no kit).
    final calculated = total;
    const onCalc = AppStatusColors.onCalculatedValue;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: calculated ? AppStatusColors.calculatedValueBackground : cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: total ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth) : Border.all(color: cs.outline.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(calculated ? AppIcons.valorCalculado : icon, size: 18, color: calculated ? onCalc : cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              // Rótulo e valor centralizados (padrão do card Custo unitário do item).
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: calculated ? onCalc.withValues(alpha: 0.85) : cs.onSurfaceVariant,
                        fontWeight: calculated ? FontWeight.normal : FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: calculated ? onCalc : cs.onSurface,
                        fontWeight: calculated ? FontWeight.normal : FontWeight.w800,
                      ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyValueText {
  const _KeyValueText(this.key, this.value);
  final String key;
  final String value;

  static _KeyValueText? tryParse(String? raw) {
    if (raw == null) return null;
    final parts = raw.split(':');
    if (parts.length < 2) return null;
    final key = parts.first.trim();
    final value = parts.sublist(1).join(':').trim();
    if (key.isEmpty || value.isEmpty) return null;
    return _KeyValueText(key, value);
  }
}

class _ProdutoMetrics {
  const _ProdutoMetrics({
    required this.produtoId,
    required this.categoriaPercentualLucro,
    required this.lucroAtualPercent,
    required this.precoVendaCalculado,
    this.custoUnitario,
    this.despesaFixaUn,
    this.despesaVariavelUn,
  });
  final int produtoId;
  final double? categoriaPercentualLucro;
  final double? lucroAtualPercent;
  final double? precoVendaCalculado;

  /// Valores por unidade usados no preço calculado (tela "Preço de venda").
  final double? custoUnitario;
  final double? despesaFixaUn;
  final double? despesaVariavelUn;
}

/// Recuo interno do card de produto/embalagem do kit: mais baixo que o
/// padrão dos cards, para caberem mais registros na tela.
const _kitChildCardPadding = EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12);

class _KitChildCard extends StatelessWidget {
  const _KitChildCard({
    super.key,
    this.posicao,
    this.total,
    this.destaque = false,
    required this.icon,
    required this.title,
    required this.quantity,
    this.quantityUnit,
    required this.onEdit,
    required this.onDelete,
    this.secondaryLine,
    this.secondaryLineColor,
    this.unitValue,
    this.oneLineMetrics = false,
    this.extraOneLineMetrics = const <Widget>[],
    this.titleTrailing = const <Widget>[],
    this.onPrecoVenda,
  });

  final IconData icon;
  final String title;
  final Object? quantity;
  /// Unidade exibida após a quantidade (ex.: "caixa"); null = só o número.
  final String? quantityUnit;
  final String? secondaryLine;
  /// Fundo do card de [secondaryLine] na linha única (null = marrom neutro).
  /// Produtos do kit: verde-jade no "Preço de venda".
  final Color? secondaryLineColor;
  /// Optional unit price used to compute total value inside the kit.
  /// When provided, the card will show an extra metric: "Valor no kit".
  final num? unitValue;
  final bool oneLineMetrics;
  /// Extra metric pills to append when [oneLineMetrics] is true.
  /// Useful to show derived KPIs for the specific child item.
  final List<Widget> extraOneLineMetrics;
  /// Optional trailing widgets shown inline with the title (same row).
  /// Useful for quick KPIs like "Preço venda calculado".
  final List<Widget> titleTrailing;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// Produtos do kit: etiqueta de preço que edita o preço de venda do produto
  /// (null = sem o botão, ex.: embalagens).
  final VoidCallback? onPrecoVenda;

  /// Posição na lista da seção ("1 de 3"); null = não mostrar.
  final int? posicao;
  final int? total;

  /// Registro que acabou de ser editado: borda laranja até a próxima ação.
  final bool destaque;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final qtyRaw = (quantity ?? '').toString();
    final qty = (quantityUnit == null || qtyRaw.isEmpty) ? qtyRaw : '$qtyRaw $quantityUnit';
    final qtyNumber = parsePtBrNumber(quantity);
    final parsedSecondary = _KeyValueText.tryParse(secondaryLine);
    final totalValue = (unitValue != null && qtyNumber != null) ? unitValue! * qtyNumber : null;

    final estreito = _estreito(context);
    final metrics = oneLineMetrics
        ? _OneLineMetricsRow(
            // Tela estreita: os cards quebram linha em vez de encolher até ficarem ilegíveis.
            quebrarLinha: estreito,
            children: [
              _InlineMetricPill(icon: Icons.numbers_rounded, label: 'Qtde', value: qty),
              if (secondaryLine != null)
                _InlineMetricPill(
                  icon: Icons.sell_rounded,
                  label: parsedSecondary?.key ?? 'Unit',
                  value: parsedSecondary?.value ?? secondaryLine!,
                  fillColor: secondaryLineColor,
                ),
              ...extraOneLineMetrics,
              if (totalValue != null) _InlineMetricPill(icon: Icons.payments_rounded, label: 'Total', value: formatPtBrCurrency(totalValue), total: true),
            ],
          )
        : Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              _InfoMetricCard(icon: Icons.numbers_rounded, label: 'Quantidade', value: qty),
              if (secondaryLine != null)
                _InfoMetricCard(
                  icon: Icons.sell_rounded,
                  label: parsedSecondary?.key ?? 'Valor de venda unitário',
                  value: parsedSecondary?.value ?? secondaryLine!,
                ),
              if (totalValue != null) _InfoMetricCard(icon: Icons.payments_rounded, label: 'Valor no kit', value: formatPtBrCurrency(totalValue), total: true),
            ],
          );

    final posicao = this.posicao;
    final total = this.total;

    // Tela estreita (celular): nome e botões em cima; os cards extras do nome
    // (ex.: Preço venda calc.) e as métricas embaixo, na largura toda do card.
    if (estreito) {
      final acoes = <Widget>[
        if (onPrecoVenda != null) ...[
          AppActionIconButton.precoVenda(onPressed: onPrecoVenda),
          const SizedBox(width: 6),
        ],
        AppActionIconButton.edit(onPressed: onEdit),
        const SizedBox(width: 6),
        AppActionIconButton.delete(onPressed: onDelete),
      ];
      return AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        decoration: registroCardDecoration(context, destaque: destaque),
        child: Padding(
          padding: _kitChildCardPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        title,
                        // Até 3 linhas: nomes longos + unidade "(caixa)" cabem inteiros.
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: AppDestaque.nomeRegistro(context, Theme.of(context).textTheme.titleMedium, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  if (posicao != null && total != null)
                    AcoesComPosicao(acoes: acoes, posicao: posicao, total: total)
                  else
                    Row(mainAxisSize: MainAxisSize.min, children: acoes),
                ],
              ),
              if (titleTrailing.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 6, children: titleTrailing),
              ],
              const SizedBox(height: 6),
              metrics,
            ],
          ),
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      decoration: registroCardDecoration(context, destaque: destaque),
      child: Padding(
        padding: _kitChildCardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.secondary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: cs.secondary.withValues(alpha: 0.18)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(icon, color: cs.secondary),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          // Nome com o tamanho do texto e os cards extras (ex.: Preço venda calc.)
                          // logo ao lado; o espaço livre fica antes dos botões.
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppDestaque.nomeRegistro(context, Theme.of(context).textTheme.titleMedium, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                if (titleTrailing.isNotEmpty) ...[
                                  const SizedBox(width: AppSpacing.sm),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: titleTrailing,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          // Posição na mesma linha, à esquerda dos botões: a linha
                          // de baixo (métricas) ocupa a largura toda do card.
                          if (posicao != null && total != null) ...[
                            PosicaoBadge(posicao: posicao, total: total),
                            const SizedBox(width: AppSpacing.sm),
                          ],
                          if (onPrecoVenda != null) ...[
                            AppActionIconButton.precoVenda(onPressed: onPrecoVenda),
                            const SizedBox(width: 6),
                          ],
                          AppActionIconButton.edit(onPressed: onEdit),
                          const SizedBox(width: 6),
                          AppActionIconButton.delete(onPressed: onDelete),
                        ],
                      ),
                      const SizedBox(height: 6),
                      metrics,
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle, required this.primaryActionLabel, required this.primaryActionIcon, required this.onPrimaryAction, this.titleTrailing});

  final String title;
  final String subtitle;
  final String primaryActionLabel;
  final IconData primaryActionIcon;
  final VoidCallback onPrimaryAction;
  final Widget? titleTrailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final subtitleTrim = subtitle.trim();
    final botao = FilledButton.icon(
      onPressed: onPrimaryAction,
      icon: Icon(primaryActionIcon, color: cs.onPrimary),
      label: Text(primaryActionLabel, style: TextStyle(color: cs.onPrimary)),
    );
    // Tela estreita: título e botão na primeira linha; o card de valor embaixo.
    if (_estreito(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
              const SizedBox(width: AppSpacing.sm),
              botao,
            ],
          ),
          if (titleTrailing != null) ...[const SizedBox(height: 6), titleTrailing!],
          if (subtitleTrim.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(subtitleTrim, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
          ],
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis)),
                  if (titleTrailing != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(child: Align(alignment: Alignment.centerLeft, child: titleTrailing!)),
                  ],
                ],
              ),
              if (subtitleTrim.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(subtitleTrim, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        botao,
      ],
    );
  }
}

class _InlineValuePill extends StatelessWidget {
  const _InlineValuePill({required this.icon, required this.label, required this.value, this.calculated = false, this.total = false});
  final IconData icon;
  final String label;
  final String value;

  /// Valor calculado pelo app: card ameixa padrão, texto branco e fonte normal.
  final bool calculated;
  /// Total calculado (conta sobre outros calculados): ameixa com borda dourado-mel.
  final bool total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Total implica calculado.
    final calculated = this.calculated || total;
    const onCalc = AppStatusColors.onCalculatedValue;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: calculated ? AppStatusColors.calculatedValueBackground : cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
        border: total ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth) : Border.all(color: cs.outline.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(calculated ? AppIcons.valorCalculado : icon, size: 16, color: calculated ? onCalc : cs.onSurfaceVariant),
            const SizedBox(width: 8),
            // Flexible: no celular o rótulo quebra a linha em vez de estourar o card.
            Flexible(
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: calculated ? onCalc.withValues(alpha: 0.85) : cs.onSurfaceVariant,
                      fontWeight: calculated ? FontWeight.normal : FontWeight.w800,
                    ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              value,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: calculated ? onCalc : cs.onSurface,
                    fontWeight: calculated ? FontWeight.normal : FontWeight.w900,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineMetricPill extends StatelessWidget {
  const _InlineMetricPill({
    required this.icon,
    required this.label,
    required this.value,
    this.calculated = false,
    this.total = false,
    this.fillColor,
  });
  final IconData icon;
  final String label;
  final String value;

  /// Valor calculado pelo app: card ameixa padrão, texto branco e fonte normal.
  final bool calculated;
  /// Total calculado (conta sobre outros calculados): ameixa com borda dourado-mel.
  final bool total;

  /// Fundo no lugar do ameixa de calculado, mantendo texto branco (ex.: lucro em
  /// prejuízo = bordô, abaixo da margem = âmbar).
  final Color? fillColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final calc = calculated || total;
    // Colorido: calculado (ameixa ou [fillColor]) ou valor definido com
    // [fillColor] (ex.: preço de venda em verde-jade), sempre com texto branco.
    final green = calc || fillColor != null;
    const onCalc = AppStatusColors.onCalculatedValue;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: green ? (fillColor ?? AppStatusColors.calculatedValueBackground) : cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
        border: (total && green)
            ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth)
            : Border.all(color: cs.outline.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(calc ? AppIcons.valorCalculado : icon, size: 15, color: green ? onCalc : cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: green ? onCalc.withValues(alpha: 0.85) : cs.onSurfaceVariant,
                    fontWeight: green ? FontWeight.normal : FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
            ),
            const SizedBox(width: 6),
            Text(
              value,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: green ? onCalc : cs.onSurface,
                    fontWeight: green ? FontWeight.normal : FontWeight.w900,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OneLineMetricsRow extends StatelessWidget {
  const _OneLineMetricsRow({required this.children, this.quebrarLinha = false});
  final List<Widget> children;

  /// Em vez de uma linha só (encolhida), quebra em várias linhas (celular).
  final bool quebrarLinha;

  @override
  Widget build(BuildContext context) {
    if (quebrarLinha) {
      return Wrap(spacing: AppSpacing.sm, runSpacing: 6, children: children);
    }
    // Keep everything in a single line by scaling down when needed.
    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(mainAxisSize: MainAxisSize.min, children: _withGaps(children, const SizedBox(width: AppSpacing.sm))),
      ),
    );
  }

  static List<Widget> _withGaps(List<Widget> items, Widget gap) {
    if (items.isEmpty) return const [];
    final out = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      out.add(items[i]);
      if (i != items.length - 1) out.add(gap);
    }
    return out;
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
        ),
        child: Padding(
          padding: AppSpacing.paddingLg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: Icon(Icons.refresh_rounded, color: cs.primary),
                label: Text('Tentar novamente', style: TextStyle(color: cs.primary)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyInlineCard extends StatelessWidget {
  const _EmptyInlineCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35)),
      ),
    );
  }
}


/// "Produto: Bolo de cenoura" (ou só "Produto" enquanto o registro não carregou).
String _tituloComNome(String entidade, Map<String, dynamic>? row) {
  final nome = (row?['nome'] ?? '').toString().trim();
  if (nome.isEmpty) return entidade;
  // Nome que já começa com a entidade (ex.: "Kit Cannes"): só o nome, sem
  // repetir ("Kit: Kit Cannes").
  final n = nome.toLowerCase(), e = entidade.toLowerCase();
  if (n == e || n.startsWith('$e ')) return nome;
  return '$entidade: $nome';
}
