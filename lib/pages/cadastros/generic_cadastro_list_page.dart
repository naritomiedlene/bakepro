import 'dart:async';

import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/models/app_user.dart';
import 'package:bakepro/components/observacao_dialog.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/nav.dart';
import 'package:bakepro/pages/cadastros/item/item_custos_ver_sheet.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/components/catalogo_imagens_sheet.dart';
import 'package:bakepro/services/catalogo_imagem_service.dart';
import 'package:bakepro/services/item_apelido_service.dart';
import 'package:bakepro/pages/cadastros/kit/kit_valor_unitario_sheet.dart';
import 'package:bakepro/pages/cadastros/kit/kit_precos_praticados_sheet.dart';
import 'package:bakepro/services/receita_service.dart';
import 'package:bakepro/services/kit_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/despesa_pdf_report.dart';
import 'package:bakepro/services/relatorios/item_pdf_report.dart';
import 'package:bakepro/services/relatorios/item_uso_pdf_report.dart';
import 'package:bakepro/services/relatorios/kit_lista_pdf_report.dart';
import 'package:bakepro/services/relatorios/kit_pdf_report.dart';
import 'package:bakepro/services/relatorios/receita_lista_pdf_report.dart';
import 'package:bakepro/services/relatorios/receita_pdf_report.dart';
import 'package:bakepro/services/relatorios/receita_uso_pdf_report.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart' show VendasCusto, VendasReport;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:bakepro/components/info_pill.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/components/produto_pdf_dialog.dart';
import 'package:bakepro/services/totaldespesas_service.dart';
import 'package:bakepro/services/fk_delete_guard.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/utils/documento_br.dart';
import 'package:bakepro/utils/lucro_liquido.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:bakepro/route_observer.dart';
import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Campo dos filtros do topo (Tipo, Categoria, Classificação): sem borda, porque
/// a caixa arredondada em volta já delimita o filtro.
const _filtroSemBordaDecoration = InputDecoration(
  isDense: true,
  filled: false,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  contentPadding: EdgeInsets.symmetric(vertical: 12),
  // A seta usa por padrão uma área de 48px de altura, maior que o texto
  // (44px); a sobra ia para baixo e o valor escolhido ficava ~2px acima do
  // rótulo ao lado ("Origem:", "Tipo:" etc.). Sem altura mínima, alinham.
  suffixIconConstraints: BoxConstraints(minWidth: 40),
);

class GenericCadastroListPage extends StatefulWidget {
  const GenericCadastroListPage({
    super.key,
    required this.definition,
    this.openCreateOnLoad = false,
    this.backLocation,
    this.extraFilters,
    this.createForcedValues,
    this.createHiddenColumns = const <String>{},
    this.createReadOnlyColumns = const <String>{},
  });

  final CadastroDefinition definition;
  final bool openCreateOnLoad;

  /// Optional override for where the back arrow should go.
  /// Example: when opened from Compras, it should return to '/compras'.
  final String? backLocation;

  /// Optional additional filters, useful for nested lists.
  /// Example: {'receitaid': 123}
  final Map<String, dynamic>? extraFilters;

  /// Values to force on create (and prefill if possible).
  final Map<String, dynamic>? createForcedValues;

  final Set<String> createHiddenColumns;
  final Set<String> createReadOnlyColumns;

  @override
  State<GenericCadastroListPage> createState() => _GenericCadastroListPageState();
}

class _GenericCadastroListPageState extends State<GenericCadastroListPage> with RouteAware {
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];
  List<Map<String, dynamic>> _filteredRows = const [];
  List<Map<String, dynamic>> _produtoFilteredRows = const [];
  List<Map<String, dynamic>> _itemFilteredRows = const [];
  bool _openedInitialCreate = false;
  int? _contextReceitaId;
  String? _contextReceitaNome;

  num? _empresaSetupImpostoPct;
  num? _empresaSetupTaxaMotoboyPct;
  // Taxas de recebimento (empresasetup.taxapix / taxacartaocredito); vazio conta como 0.
  num? _empresaSetupTaxaPixPct;
  num? _empresaSetupTaxaCartaoPct;
  // Kit: deliveries ativos (empresadelivery.status = 'A') da empresa logada.
  List<_KitDelivery> _kitDeliveries = const [];
  // Kit: preços praticados por kit, canal e forma de pagamento (tabela `kitpreco`;
  // chave de [kitPrecoChave]).
  Map<int, Map<String, KitPrecoPraticado>> _kitPrecos = const {};

  /// Kit: custo de cada kit (produtos, despesas e embalagens), para o lucro
  /// líquido por canal. Chega depois da lista, sem segurar a abertura dela.
  Map<int, VendasCusto> _kitCustos = const {};
  int _kitCustosCarga = 0;

  Future<void> _carregarKitCustos(List<Map<String, dynamic>> rows, int? empresaId) async {
    final carga = ++_kitCustosCarga;
    try {
      final custos = await VendasReport.custoDosKits({
        for (final r in rows)
          if (r['kitid'] is num && (r['empresaid'] ?? empresaId) is num)
            (r['kitid'] as num).toInt(): ((r['empresaid'] ?? empresaId) as num).toInt(),
      });
      if (mounted && carga == _kitCustosCarga) setState(() => _kitCustos = custos);
    } catch (e) {
      debugPrint('Kit: custos para o lucro líquido falharam: $e');
      // Sem custo atualizado, melhor não mostrar lucro ("—").
      if (mounted && carga == _kitCustosCarga) setState(() => _kitCustos = const {});
    }
  }
  // Controlador compartilhado entre o Scrollbar e a lista (no navegador o Scrollbar
  // não encontra a lista sozinho e gera erros no console).
  final ScrollController _listScrollController = ScrollController();

  /// Ids dos registros na ordem exibida (atualizado a cada build).
  List<Object?> _idsVisiveis = const [];

  // Registro aberto para edição: fica em destaque ao voltar para a lista
  // (salvando ou cancelando) até outro registro ser aberto para edição.
  Object? _destaqueRowId;

  // Chave do card do último registro editado (para rolar até ele). Fica no
  // mesmo registro mesmo depois que o destaque sai: trocar a chave de um card
  // no meio de um clique recria o card e o clique se perde (era o caso do
  // primeiro clique no lápis do registro em destaque não abrir a edição).
  Object? _ultimoEditadoRowId;
  final GlobalKey _destaqueKey = GlobalKey(debugLabel: 'registroEmDestaque');
  // Kit: classificações da empresa logada (filtro da lista) e filtro selecionado (null = TODOS).
  List<Map<String, dynamic>> _kitClassificacoes = const [];
  int? _kitClassificacaoFiltroId;

  /// Kit: filtro de canais de venda (null = todos; 'D' = só delivery;
  /// 'T' = vendidos em todos os canais).
  String? _kitCanalFiltro;

  // Produto: filtro por categoria (null = TODOS).
  int? _produtoCategoriaFiltroId;

  final TextEditingController _receitaSearchController = TextEditingController();
  String _receitaSearchQuery = '';

  /// Receita: filtro "Controla estoque" (null = todas).
  bool? _receitaEstoqueFiltro;

  final TextEditingController _produtoSearchController = TextEditingController();
  String _produtoSearchQuery = '';

  final TextEditingController _itemSearchController = TextEditingController();
  String _itemSearchQuery = '';

  // Marca: filtro pelo nome (filtra _rows em memória).
  final TextEditingController _marcaSearchController = TextEditingController();
  String _marcaSearchQuery = '';

  // Kit: filtro pelo nome (filtra _rows em memória, junto com a classificação).
  final TextEditingController _kitSearchController = TextEditingController();
  String _kitSearchQuery = '';

  // Cliente/Usuário: filtro pelo nome (filtra _rows em memória).
  static const _listasComFiltroNome = {'cliente': 'clientes', 'usuario': 'usuários'};
  final TextEditingController _nomeSearchController = TextEditingController();
  String _nomeSearchQuery = '';

  // Fornecedor: filtro por nome fantasia, razão social, CNPJ ou CPF (em memória).
  final TextEditingController _fornecedorSearchController = TextEditingController();
  String _fornecedorSearchQuery = '';
  // Item: tipos (tabela tipoitem) para o filtro e tipo selecionado (null = TODOS).
  List<Map<String, dynamic>> _itemTipos = const [];
  int? _itemTipoFiltroId;
  // Item: origem selecionada no filtro ('C' comprado, 'P' produzido; null = TODOS).
  String? _itemOrigemFiltro;
  // Item: só os com custo a revisar (compra mudou o último/médio e o custo
  // em uso ainda não foi escolhido).
  bool _itemCustoRevisarFiltro = false;

  // Produto list: computed from produtoreceita + receita (same formula used in ProdutoCascadePage).
  // Stored directly in each row as "_custo_producao".

  // Used to debounce auto refresh when this page regains focus.
  DateTime? _lastAutoRefresh;

  /// Formulários de cadastro (janelas) abertos por esta lista, contados até
  /// o fim do fluxo (recarga e rolagem até o registro). Ao fechar a janela, o
  /// foco volta à lista e o [didPopNext] dispara: as recargas automáticas
  /// desses dois pontos guardavam a posição antiga e a restauravam por cima da
  /// rolagem até o registro novo, que não aparecia. Com fluxo em andamento,
  /// elas são ignoradas.
  int _formulariosAbertos = 0;

  num? _totalDespesaVariavel;
  num? _totalDespesaFixa;
  num? _totalCategoriaRateio;
  num? _totalCustoIngredientesReceita;
  num? _totalCustoMateriaisReceita;
  int? _empresaIdForDebug;

  Widget _buildEmpresaDeliveryGroupedList({required List<Map<String, dynamic>> rows}) {
    final cs = Theme.of(context).colorScheme;

    String empresaLabelForRow(Map<String, dynamic> row) {
      final empresaNome = row['empresa'] is Map
          ? (row['empresa'] as Map)['nomefantasia']?.toString().trim()
          : (row['empresa'] is List && (row['empresa'] as List).isNotEmpty && (row['empresa'] as List).first is Map
              ? ((row['empresa'] as List).first as Map)['nomefantasia']?.toString().trim()
              : null);
      final empresaId = row['empresaid'];
      final label = (empresaNome ?? '').trim();
      if (label.isNotEmpty && label != 'null') return label;
      return empresaId != null ? 'Empresa #$empresaId' : 'Empresa';
    }

    String deliveryLabelForRow(Map<String, dynamic> row) {
      final deliveryNome = row['delivery'] is Map
          ? (row['delivery'] as Map)['nome']?.toString().trim()
          : (row['delivery'] is List && (row['delivery'] as List).isNotEmpty && (row['delivery'] as List).first is Map
              ? ((row['delivery'] as List).first as Map)['nome']?.toString().trim()
              : null);
      final deliveryId = row['deliveryid'];
      final label = (deliveryNome ?? '').trim();
      if (label.isNotEmpty && label != 'null') return label;
      return deliveryId != null ? 'Delivery #$deliveryId' : 'Delivery';
    }

    String statusLabelForRow(Map<String, dynamic> row) {
      final raw = (row['status'] ?? '').toString().trim().toUpperCase();
      if (raw == 'A') return 'Ativo';
      if (raw == 'I') return 'Inativo';
      return raw.isEmpty ? '—' : raw;
    }

    String taxaLabelForRow(Map<String, dynamic> row) {
      final taxa = _formatPtBrCurrencyWithThousands(row['taxadelivery']) ?? row['taxadelivery']?.toString();
      final txt = (taxa ?? '').trim();
      return txt.isEmpty || txt == 'null' ? '—' : '$txt%';
    }

    final groups = <int, List<Map<String, dynamic>>>{};
    final groupLabels = <int, String>{};
    final unknownKey = -1;

    for (final r in rows) {
      final empresaIdRaw = r['empresaid'];
      final empresaId = empresaIdRaw is num ? empresaIdRaw.toInt() : int.tryParse(empresaIdRaw?.toString() ?? '');
      final key = empresaId ?? unknownKey;
      (groups[key] ??= <Map<String, dynamic>>[]).add(r);
      groupLabels[key] ??= empresaLabelForRow(r);
    }

    final orderedKeys = groups.keys.toList(growable: false)
      ..sort((a, b) => (groupLabels[a] ?? '').toLowerCase().compareTo((groupLabels[b] ?? '').toLowerCase()));

    return ListView.separated(
      controller: _listScrollController,
      itemCount: orderedKeys.length,
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, idx) {
        final key = orderedKeys[idx];
        final label = groupLabels[key] ?? 'Empresa';
        final items = groups[key]!
          ..sort((a, b) {
            final da = deliveryLabelForRow(a).trim().toLowerCase();
            final db = deliveryLabelForRow(b).trim().toLowerCase();
            return da.compareTo(db);
          });

        final canQuickAddForThisEmpresa = widget.definition.keyName == 'empresadelivery' && key != unknownKey;

        return DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: AppCardBorder.registro(cs),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.25)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Text(
                          '${items.length} ${items.length == 1 ? 'delivery' : 'deliveries'}',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    if (canQuickAddForThisEmpresa) ...[
                      const SizedBox(width: AppSpacing.sm),
                      TextButton.icon(
                        onPressed: () => _openCreateForEmpresaDelivery(empresaId: key),
                        style: ButtonStyle(
                          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                          minimumSize: const WidgetStatePropertyAll(Size(0, 0)),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg))),
                          backgroundColor: WidgetStatePropertyAll(cs.primary.withValues(alpha: 0.10)),
                          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                        ),
                        icon: Icon(Icons.add_rounded, size: 18, color: cs.primary),
                        label: Text('Adicionar delivery', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                ListView.separated(
                  itemCount: items.length,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                  itemBuilder: (context, i) {
                    final row = items[i];
                    final deliveryLabel = deliveryLabelForRow(row);
                    final taxaLabel = taxaLabelForRow(row);
                    final statusLabel = statusLabelForRow(row);
                    final isInativo = (row['status'] ?? '').toString().trim().toUpperCase() == 'I';
                    final emDestaque = _isRegistroEmDestaque(row);
                    final ultimoEditado =
                        _ultimoEditadoRowId != null && row[widget.definition.idColumn] == _ultimoEditadoRowId;

                    return AnimatedContainer(
                      // Chave estável: não muda quando o destaque sai.
                      key: ultimoEditado ? _destaqueKey : null,
                      duration: const Duration(milliseconds: 400),
                      decoration: registroCardDecoration(
                        context,
                        destaque: emDestaque,
                        color: Color.alphaBlend(cs.surfaceContainerHighest.withValues(alpha: 0.28), cs.surface),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          deliveryLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppDestaque.nomeRegistro(context, Theme.of(context).textTheme.titleSmall, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                      if (isInativo) ...[
                                        const SizedBox(width: AppSpacing.sm),
                                        const _StatusBadge(text: 'INATIVO'),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Taxa: $taxaLabel • Status: $statusLabel',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            _RowActions(
                              definition: widget.definition,
                              row: row,
                              onEdit: () => _openEdit(row),
                              onDelete: () => _delete(row),
                              onRefreshRequested: _reloadSilently,
                              horizontal: true,
                              // Posição dentro do grupo da empresa.
                              posicao: '${i + 1} de ${items.length}',
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _formatItemsCount(int count) => count == 1 ? '1 item' : '$count itens';

  String _formatPtBrFixedDecimals(num value, int decimals) {
    final s = value.toStringAsFixed(decimals);
    return s.replaceAll('.', ',');
  }

  String? _formatPtBrNumber(Object? value) {
    if (value == null) return null;
    if (value is num) {
      final decimals = value % 1 == 0 ? 0 : 2;
      return _formatPtBrFixedDecimals(value, decimals);
    }
    final parsed = num.tryParse(value.toString());
    if (parsed != null) {
      final decimals = parsed % 1 == 0 ? 0 : 2;
      return _formatPtBrFixedDecimals(parsed, decimals);
    }
    return value.toString().replaceAll('.', ',');
  }

  num? _sumCustoIngredientesReceita(List<Map<String, dynamic>> rows, {int? receitaIdForDebug}) {
    if (rows.isEmpty) return 0;

    // Important: sum using integer cents to avoid floating point drift and
    // to match the per-row UI rounding (2 decimals). This prevents cases where
    // the header total differs slightly from the visible sum of the list.
    var totalCents = 0;

    final debugLines = <String>[];

    for (final row in rows) {
      num? custoIng;
      final stored = row['custoingrediente'];
      custoIng = parsePtBrNumber(stored);

      final storedIsZero = (custoIng != null && custoIng == 0);

      if (custoIng == null || storedIsZero) {
        // Fallback: item.custounitario * ingrediente.quantidadegrama
        num? custoUnit;
        final item = row['item'];
        if (item is Map) {
          final raw = item['custounitario'];
          custoUnit = parsePtBrNumber(raw);
        }

        final qtyRaw = row['quantidadegrama'];
        final qtyNum = parsePtBrNumber(qtyRaw);
        if (custoUnit != null && qtyNum != null) {
          final computed = custoUnit * qtyNum;
          if (custoIng == null || (storedIsZero && computed > 0)) custoIng = computed;
        }
      }

      if (custoIng != null) {
        // Round each row to cents (same as money formatting) before summing.
        // This is the behavior users expect when they manually add the list.
        final cents = (custoIng * 100).round();
        totalCents += cents;

        if (kDebugMode && receitaIdForDebug != null) {
          final ingredienteId = row['ingredienteid'];
          final itemId = row['itemid'];
          final qty = row['quantidadegrama'];
          debugLines.add('ingredienteid=$ingredienteId itemid=$itemId qty=$qty custoingrediente=$stored -> cents=$cents');
        }
      }
    }

    if (kDebugMode && receitaIdForDebug != null) {
      debugPrint(
        'Total custo ingredientes (receitaid=$receitaIdForDebug) rows=${rows.length}:\n'
        '${debugLines.join('\n')}\n'
        'TOTAL_CENTS=$totalCents',
      );
    }

    return totalCents / 100;
  }

  Future<num?> _loadReceitaCustoTotalIngrediente({required int receitaId, required int? empresaId}) async {
    try {
      // receitaid is the PK. Avoid filtering by empresaid here to prevent
      // returning null when empresaId is not in sync (typed differently).
      final row = await SupabaseService.selectSingle('receita', select: 'custototalingrediente', filters: {'receitaid': receitaId});
      return parsePtBrNumber(row?['custototalingrediente']);
    } catch (e) {
      debugPrint('Failed to load receita.custototalingrediente for receitaId=$receitaId: $e');
      return null;
    }
  }

  Future<num?> _loadReceitaCustoTotalMaterial({required int receitaId, required int? empresaId}) async {
    try {
      // receitaid is the PK. Avoid filtering by empresaid here to prevent
      // returning null when empresaId is not in sync (typed differently).
      final row = await SupabaseService.selectSingle('receita', select: 'custototalmaterial', filters: {'receitaid': receitaId});
      return parsePtBrNumber(row?['custototalmaterial']);
    } catch (e) {
      debugPrint('Failed to load receita.custototalmaterial for receitaId=$receitaId: $e');
      return null;
    }
  }

  num? _sumCustoMateriaisReceita(List<Map<String, dynamic>> rows, {int? receitaIdForDebug}) {
    if (rows.isEmpty) return 0;

    var totalCents = 0;
    final debugLines = <String>[];

    for (final row in rows) {
      num? custoMat;
      final stored = row['customaterial'];
      custoMat = parsePtBrNumber(stored);

      // If backend stored 0 due to older logic (e.g. using a null custounitario),
      // recompute from the item cost when we can.
      final storedIsZero = (custoMat != null && custoMat == 0);

      if (custoMat == null || storedIsZero) {
        // Fallback: item.custounitario * material.quantidade
        num? custoUnit;
        final item = row['item'];
        if (item is Map) {
          final raw = item['custounitario'];
          custoUnit = parsePtBrNumber(raw);
        }

        final qtyRaw = row['quantidade'];
        final qtyNum = parsePtBrNumber(qtyRaw);
        if (custoUnit != null && qtyNum != null) {
          final computed = custoUnit * qtyNum;
          // Only override the stored value when it is clearly wrong (0) and computed is > 0.
          if (custoMat == null || (storedIsZero && computed > 0)) custoMat = computed;
        }
      }

      if (custoMat != null) {
        final cents = (custoMat * 100).round();
        totalCents += cents;

        if (kDebugMode && receitaIdForDebug != null) {
          final materialId = row['materialid'];
          final itemId = row['itemid'];
          final qty = row['quantidade'];
          debugLines.add('materialid=$materialId itemid=$itemId qty=$qty customaterial=$stored -> cents=$cents');
        }
      }
    }

    if (kDebugMode && receitaIdForDebug != null) {
      debugPrint(
        'Total custo materiais (receitaid=$receitaIdForDebug) rows=${rows.length}:\n'
        '${debugLines.join('\n')}\n'
        'TOTAL_CENTS=$totalCents',
      );
    }

    return totalCents / 100.0;
  }

  Future<double> _sumCategoriaRateioPercent(int empresaId) async {
    // Evita `.sum()` por conta do erro PGRST123 (agregações bloqueadas no PostgREST).
    // Então buscamos os registros e somamos no Dart.
    const pageSize = 1000;
    var from = 0;
    var total = 0.0;
    var rowsFetched = 0;

    while (true) {
      final dynamic page = await SupabaseConfig.client
          .from('categoria')
          .select('percentualrateiodespesa')
          .eq('empresaid', empresaId)
          .range(from, from + pageSize - 1);

      if (page is! List || page.isEmpty) break;
      rowsFetched += page.length;

      for (final r in page) {
        if (r is! Map) continue;
        final raw = r['percentualrateiodespesa'];
        final n = parsePtBrNumber(raw);
        if (n != null) total += n;
      }

      if (page.length < pageSize) break;
      from += pageSize;
    }

    debugPrint('Sum (Dart) categoria.percentualrateiodespesa empresaId=$empresaId rows=$rowsFetched total=$total');
    return total;
  }

  String? _formatPtBrCompactNumber(Object? value) {
    if (value == null) return null;
    final n = value is num ? value : num.tryParse(value.toString());
    if (n == null) return value.toString().replaceAll('.', ',');
    final decimals = n % 1 == 0 ? 0 : 2;
    return n.toStringAsFixed(decimals).replaceAll('.', ',');
  }

  Future<void> _attachCustoProducaoToProdutoRows(List<Map<String, dynamic>> rows) async {
    try {
      final produtoIds = <int>[];
      for (final r in rows) {
        final id = r['produtoid'];
        if (id is num) produtoIds.add(id.toInt());
      }
      if (produtoIds.isEmpty) return;

      // Fetch all produtoreceita records for the visible products in one query.
      final dynamic prs = await SupabaseConfig.client
          .from('produtoreceita')
          .select('produtoid,quantidadereceita, receita:receitaid(custoreceita,qtdreceita)')
          .inFilter('produtoid', produtoIds)
          .limit(5000);

      final totals = <int, double>{};
      if (prs is List) {
        for (final pr in prs) {
          if (pr is! Map) continue;
          final produtoIdRaw = pr['produtoid'];
          if (produtoIdRaw is! num) continue;
          final produtoId = produtoIdRaw.toInt();

          final receita = pr['receita'] as Map?;
          final qtdUsada = parsePtBrNumber(pr['quantidadereceita']) ?? 0.0;
          final custoReceita = parsePtBrNumber(receita?['custoreceita']) ?? 0.0;
          final qtdReceitaTotal = parsePtBrNumber(receita?['qtdreceita']);
          if (qtdUsada <= 0) continue;
          if (qtdReceitaTotal == null || qtdReceitaTotal <= 0) continue;

          final inc = (custoReceita / qtdReceitaTotal) * qtdUsada;
          totals[produtoId] = (totals[produtoId] ?? 0.0) + inc;
        }
      }
      // Revenda: o custo do item comprado.
      for (final r in await ProdutoRevenda.comoReceitas(produtoIds)) {
        totals[(r['produtoid'] as num).toInt()] = parsePtBrNumber((r['receita'] as Map)['custoreceita'])?.toDouble() ?? 0.0;
      }

      // Attach to each row so _RowCard can render it without extra context.
      for (final r in rows) {
        final id = r['produtoid'];
        if (id is! num) continue;
        r['_custo_producao'] = totals[id.toInt()] ?? 0.0;
      }
    } catch (e) {
      debugPrint('Failed to compute custo de produção for produto list: $e');
      // Non-fatal: list should still render.
    }
    await _attachPrecificacaoToProdutoRows(rows);
  }

  /// Mesmos cálculos da tela Listas › Precificação de produtos:
  /// - custo / un. = custo de produção / qtd produzida;
  /// - despesa fixa (variável) / un. = soma das despesas ativas da empresa ×
  ///   (% rateio da categoria / 100) / produção mensal da categoria;
  /// - preço calculado / un. = (custo + despesas / un.) × (1 + % lucro / 100).
  Future<void> _attachPrecificacaoToProdutoRows(List<Map<String, dynamic>> rows) async {
    try {
      final somasFixa = <int, double>{};
      final somasVariavel = <int, double>{};
      for (final r in rows) {
        final empresaId = _toIntOrNull(r['empresaid']);
        if (empresaId == null || somasFixa.containsKey(empresaId)) continue;
        final somas = await Future.wait([
          TotalDespesasService.somarDespesaFixaAtiva(empresaId),
          TotalDespesasService.somarDespesaVariavelAtiva(empresaId),
        ]);
        somasFixa[empresaId] = somas[0];
        somasVariavel[empresaId] = somas[1];
      }

      for (final r in rows) {
        final categoria = r['categoria'];
        if (categoria is! Map) continue;
        final empresaId = _toIntOrNull(r['empresaid']);
        final rateioPct = parsePtBrNumber(categoria['percentualrateiodespesa'])?.toDouble() ?? 0.0;
        final lucroPct = parsePtBrNumber(categoria['percentuallucro'])?.toDouble() ?? 0.0;
        final producaoMes = parsePtBrNumber(categoria['quantidadeproducaomes'])?.toDouble() ?? 0.0;

        double porUnidade(double soma) =>
            (rateioPct <= 0 || producaoMes <= 0 || soma <= 0) ? 0.0 : soma * (rateioPct / 100.0) / producaoMes;

        final custoProducao = parsePtBrNumber(r['_custo_producao'])?.toDouble() ?? 0.0;
        final qtdProduzida = parsePtBrNumber(r['qtdproduzida'])?.toDouble() ?? 0.0;
        final custoUn = qtdProduzida > 0 ? custoProducao / qtdProduzida : 0.0;
        final fixaUn = porUnidade(empresaId == null ? 0.0 : (somasFixa[empresaId] ?? 0.0));
        final variavelUn = porUnidade(empresaId == null ? 0.0 : (somasVariavel[empresaId] ?? 0.0));

        r['_custo_unitario'] = custoUn;
        r['_despesa_fixa_un'] = fixaUn;
        r['_despesa_variavel_un'] = variavelUn;
        r['_preco_calculado_un'] = (custoUn + fixaUn + variavelUn) * (1 + lucroPct / 100.0);
      }
    } catch (e) {
      debugPrint('Failed to compute precificação for produto list: $e');
    }
  }

  static int? _toIntOrNull(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');

  /// Aviso na tela quando o total de despesas não pôde ser gravado em `totaldespesas`.
  void _avisarFalhaRecalculo(String mensagem) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensagem),
        behavior: SnackBarBehavior.floating,
        showCloseIcon: true,
        duration: const Duration(seconds: 8),
      ),
    );
  }

  // Total das despesas variáveis ATIVAS (status = 'A') da empresa.
  Future<double> _sumDespesaVariavelValorMensal(int empresaId) => TotalDespesasService.somarDespesaVariavelAtiva(empresaId);

  Future<double?> _loadTotalDespesaVariavelAndMaybeSync(int empresaId) async {
    // Observação importante: em alguns schemas a tabela `totaldespesas` não possui
    // colunas de auditoria como `dataatualizacao`. Então aqui evitamos depender disso.
    double? fromTotalDespesas;
    try {
      // IMPORTANTE (Supabase/Postgres): identificadores sem aspas são sempre lower_snake_case.
      // Pelo schema cache e logs, a coluna existente é `totaldespesavariavel`.
      final totalRow = await SupabaseService.selectSingle(
        'totaldespesas',
        select: 'totaldespesavariavel',
        filters: {'empresaid': empresaId},
      );
      fromTotalDespesas = parsePtBrNumber(totalRow?['totaldespesavariavel']);
    } catch (e) {
      debugPrint('Failed to read totaldespesas.totaldespesavariavel (empresaId=$empresaId): $e');
      fromTotalDespesas = null;
    }

    // Fallback: recalcula pela tabela origem.
    final fromItems = await _sumDespesaVariavelValorMensal(empresaId);
    final shouldSync = (fromTotalDespesas == null) || (fromTotalDespesas - fromItems).abs() > 0.009;

    if (shouldSync) {
      try {
        await TotalDespesasService.setTotals(empresaId: empresaId, totalDespesaVariavel: fromItems);
        debugPrint('TotalDespesaVariavel autocorrected for empresaId=$empresaId total=$fromItems (was=$fromTotalDespesas)');
      } catch (e) {
        // Mesmo se o upsert falhar (RLS/coluna inexistente/etc), ainda mostramos o total calculado.
        debugPrint('Failed to upsert totaldespesas (empresaId=$empresaId). Using calculated total=$fromItems. Error: $e');
        _avisarFalhaRecalculo('Não foi possível gravar o total de despesas variáveis. O valor exibido foi calculado na tela; '
            'clique em Atualizar para tentar novamente.');
      }
      return fromItems;
    }

    return fromTotalDespesas;
  }

  // Total das despesas fixas ATIVAS (status = 'A') da empresa.
  Future<double> _sumDespesaFixaValorMensal(int empresaId) => TotalDespesasService.somarDespesaFixaAtiva(empresaId);

  Future<double?> _loadTotalDespesaFixaAndMaybeSync(int empresaId) async {
    double? fromTotalDespesas;
    try {
      final totalRow = await SupabaseService.selectSingle(
        'totaldespesas',
        select: 'totaldespesafixa',
        filters: {'empresaid': empresaId},
      );
      fromTotalDespesas = parsePtBrNumber(totalRow?['totaldespesafixa']);
    } catch (e) {
      debugPrint('Failed to read totaldespesas.totaldespesafixa (empresaId=$empresaId): $e');
      fromTotalDespesas = null;
    }

    final fromItems = await _sumDespesaFixaValorMensal(empresaId);
    final shouldSync = (fromTotalDespesas == null) || (fromTotalDespesas - fromItems).abs() > 0.009;
    if (shouldSync) {
      try {
        await TotalDespesasService.setTotals(empresaId: empresaId, totalDespesaFixa: fromItems);
        debugPrint('TotalDespesaFixa autocorrected for empresaId=$empresaId total=$fromItems (was=$fromTotalDespesas)');
      } catch (e) {
        debugPrint('Failed to upsert totaldespesas.totaldespesafixa (empresaId=$empresaId). Using calculated total=$fromItems. Error: $e');
        _avisarFalhaRecalculo('Não foi possível gravar o total de despesas fixas. O valor exibido foi calculado na tela; '
            'clique em Atualizar para tentar novamente.');
      }
      return fromItems;
    }

    return fromTotalDespesas;
  }

  String get _backLocation {
    final override = widget.backLocation?.trim();
    if (override != null && override.isNotEmpty) return override;
    // When we're browsing nested cadastros inside a specific Receita
    // (Ingredientes/Materiais), the expected back behavior is to return
    // to the Receita list, not the Cadastros menu.
    final isNestedReceitaChildren = _contextReceitaId != null && (widget.definition.keyName == 'ingrediente' || widget.definition.keyName == 'material');
    if (isNestedReceitaChildren) return '/cadastros-operacional/receita';

    // If the entity belongs to “Cadastros operacionais”, default back to its index.
    // This only matters when there is no navigation stack (e.g., deep link or
    // route replacement). When opened from the index, we prefer pop().
    const basicCadastros = <String>{
      'empresa',
      'usuario',
      'marca',
      'fornecedor',
      'cartaopagamento',
      'unidade',
      'rateiodespesa',
      'despesavariavel',
      'categoria',
      'delivery',
      'empresataxas',
    };
    const internalCadastros = <String>{'produtoreceita', 'material', 'ingrediente'};
    final key = widget.definition.keyName;
    final isOperational = !basicCadastros.contains(key) && !internalCadastros.contains(key);
    return isOperational ? '/cadastros-operacional' : '/cadastros';
  }

  @override
  void initState() {
    super.initState();

    // Diagnostics: helps confirm which cadastro list is being opened at runtime.
    debugPrint('GenericCadastroListPage:init keyName=${widget.definition.keyName} table=${widget.definition.table}');

    final rid = widget.extraFilters?['receitaid'];
    if (rid is num) _contextReceitaId = rid.toInt();
    _receitaSearchController.addListener(_onReceitaSearchChanged);
    _produtoSearchController.addListener(_onProdutoSearchChanged);
    _itemSearchController.addListener(_onItemSearchChanged);
    _marcaSearchController.addListener(_onMarcaSearchChanged);
    _fornecedorSearchController.addListener(_onFornecedorSearchChanged);
    _kitSearchController.addListener(_onKitSearchChanged);
    _nomeSearchController.addListener(_onNomeSearchChanged);
    // This page is used by many cadastros. For Receita, the filter must always
    // start blank when the user opens the cadastro list.
    _resetReceitaSearchIfNeeded();
    _resetProdutoSearchIfNeeded();
    _resetItemSearchIfNeeded();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      // Avoid duplicate subscriptions if dependencies change.
      appRouteObserver.unsubscribe(this);
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    // Called when coming back to this page after popping a route that was on top.
    //
    // Main fix: when we return from Receita -> Ingredientes/Materiais pages,
    // the Receita list must reload so backend-triggered totals refresh.
    if (!mounted || _isLoading) return;
    // Fechou um formulário aberto por esta lista: o fluxo dele recarrega.
    if (_formulariosAbertos > 0) {
      debugPrint('Lista ${widget.definition.keyName}: formulário fechado; recarga automática ignorada');
      return;
    }

     // Avoid excessive reloads when multiple routes are popped quickly.
     final now = DateTime.now();
     final last = _lastAutoRefresh;
     if (last != null && now.difference(last).inMilliseconds < 700) return;
     _lastAutoRefresh = now;

     // Nested receita children (Ingredientes/Materiais) show a summary card that
     // depends on backend-triggered totals from *both* tables. When the user
     // edits/deletes items on the sibling screen and comes back, we must reload
     // so the header reflects the updated totals.
     final isReceitaChild = _contextReceitaId != null && (widget.definition.keyName == 'ingrediente' || widget.definition.keyName == 'material');
     if (isReceitaChild) {
       _load();
       return;
     }

    if (widget.definition.keyName == 'receita' && _contextReceitaId == null) {
      _load();
      return;
    }

    // Keep the same behavior for other cadastros that need to refresh derived
    // data after returning from nested flows.
    // Produto e Kit NÃO entram aqui: a lista já recarrega explicitamente ao voltar da
    // tela de edição (await context.push(...) + _load em _openEdit/_openCreate).
    // Recarregar também aqui fazia a lista carregar duas vezes seguidas.
    if (widget.definition.keyName == 'item') {
      _load();
    }
  }

  @override
  void dispose() {
    _listScrollController.dispose();
    appRouteObserver.unsubscribe(this);
    _receitaSearchController.removeListener(_onReceitaSearchChanged);
    _receitaSearchController.dispose();
    _produtoSearchController.removeListener(_onProdutoSearchChanged);
    _produtoSearchController.dispose();
    _itemSearchController.removeListener(_onItemSearchChanged);
    _itemSearchController.dispose();
    _marcaSearchController.removeListener(_onMarcaSearchChanged);
    _marcaSearchController.dispose();
    _fornecedorSearchController.removeListener(_onFornecedorSearchChanged);
    _fornecedorSearchController.dispose();
    _kitSearchController.removeListener(_onKitSearchChanged);
    _kitSearchController.dispose();
    _nomeSearchController.removeListener(_onNomeSearchChanged);
    _nomeSearchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant GenericCadastroListPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.definition.keyName != widget.definition.keyName) {
      _openedInitialCreate = false;
      _resetReceitaSearchIfNeeded();
      _resetProdutoSearchIfNeeded();
      _resetItemSearchIfNeeded();
      _marcaSearchController.text = '';
      _marcaSearchQuery = '';
      _fornecedorSearchController.text = '';
      _fornecedorSearchQuery = '';
      _kitSearchController.text = '';
      _kitSearchQuery = '';
      _nomeSearchController.text = '';
      _nomeSearchQuery = '';
      _produtoCategoriaFiltroId = null;
      _destaqueRowId = null;
      _ultimoEditadoRowId = null;
      // Outro cadastro: a lista começa do topo.
      _load(keepScroll: false);
    }
  }

  /// Marca o registro aberto para edição. O destaque continua (mesmo rolando a
  /// lista) até outro registro ser aberto para edição ou trocar de cadastro.
  void _marcarRegistroEditado(Map<String, dynamic> row) {
    final id = row[widget.definition.idColumn];
    if (id == null) return;
    // Chamado no fim do clique no lápis (onTap): aqui é seguro mover a chave.
    setState(() {
      _destaqueRowId = id;
      _ultimoEditadoRowId = id;
    });
  }

  /// Kit/Produto: anexa `_qtd_imagens` a cada linha. Se a contagem falhar, as
  /// linhas ficam sem o campo e o botão usa o visual padrão.
  Future<void> _attachQtdImagens(List<Map<String, dynamic>> rows) async {
    final service = switch (widget.definition.keyName) {
      'kit' => CatalogoImagemService.kit,
      'produto' => CatalogoImagemService.produto,
      'item' => CatalogoImagemService.item,
      _ => null,
    };
    if (service == null) return;
    final idCol = widget.definition.idColumn;
    final ids = [for (final r in rows) if (r[idCol] is num) (r[idCol] as num).toInt()];
    try {
      final contagem = await service.contarPorDono(ids);
      for (final r in rows) {
        final id = r[idCol];
        if (id is num) r['_qtd_imagens'] = contagem[id.toInt()] ?? 0;
      }
    } catch (e) {
      debugPrint('Contagem de imagens (${widget.definition.keyName}) falhou: $e');
    }
  }

  /// Receita: abre Ingredientes/Materiais com a receita em destaque; na volta
  /// recarrega (totais vêm dos gatilhos) e mantém o destaque visível.
  Future<void> _abrirTelaDaReceita(Map<String, dynamic> row, String rota) async {
    _marcarRegistroEditado(row);
    await context.push(rota);
    if (!mounted) return;
    await _reloadSilently();
    _aoVoltarDaEdicao();
  }

  /// De volta à lista: garante que o registro em destaque esteja visível
  /// (cancelou sem recarregar ou a lista recarregou).
  void _aoVoltarDaEdicao() {
    if (!mounted || _destaqueRowId == null) return;
    _restaurarPosicaoDaLista(null, mostrarEditado: true);
  }


  /// Linhas exibidas na lista, com os filtros da tela aplicados.
  List<Map<String, dynamic>> get _linhasVisiveis {
    switch (widget.definition.keyName) {
      case 'receita':
        return _filteredRows;
      case 'produto':
        return _produtoFilteredRows;
      case 'item':
        return _itemFilteredRows;
      case 'kit':
        if (_kitClassificacaoFiltroId == null && _kitCanalFiltro == null && _kitSearchQuery.isEmpty) return _rows;
        final palavras = _palavrasDaBusca(_kitSearchQuery);
        return _rows
            .where((r) =>
                (_kitClassificacaoFiltroId == null || (r['classificacaokitid'] as num?)?.toInt() == _kitClassificacaoFiltroId) &&
                (_kitCanalFiltro == null || kitSomenteDelivery(r) == (_kitCanalFiltro == kitCanalVendaDelivery)) &&
                _nomeBate(r['nome'], palavras))
            .toList(growable: false);
      case 'marca':
        if (_marcaSearchQuery.isEmpty) return _rows;
        return _rows.where((r) => _nomeBate(r['nome'], _palavrasDaBusca(_marcaSearchQuery))).toList(growable: false);
      case 'fornecedor':
        return _fornecedorFilteredRows;
      case 'cliente':
        if (_nomeSearchQuery.isEmpty) return _rows;
        return _rows.where((r) => _nomeBate(r['nome'], _palavrasDaBusca(_nomeSearchQuery))).toList(growable: false);
      case 'usuario':
        // Nome completo (nome + sobrenome).
        if (_nomeSearchQuery.isEmpty) return _rows;
        final palavras = _palavrasDaBusca(_nomeSearchQuery);
        return _rows.where((r) => _nomeBate('${r['nome'] ?? ''} ${r['sobrenome'] ?? ''}', palavras)).toList(growable: false);
      default:
        return _rows;
    }
  }

  /// Registro recém-criado que os filtros da tela escondem (ex.: busca por
  /// outra palavra): limpa os filtros para ele aparecer em destaque.
  void _limparFiltrosSeEscondem(Object? id) {
    final idCol = widget.definition.idColumn;
    if (!mounted || id == null || !_rows.any((r) => r[idCol] == id)) return;
    if (_linhasVisiveis.any((r) => r[idCol] == id)) return;
    debugPrint('Lista ${widget.definition.keyName}: registro novo $id fora do filtro; limpando filtros');
    setState(() {
      _setReceitaSearchSilently('');
      _receitaEstoqueFiltro = null;
      _applyReceitaFilter();
      // A busca é zerada antes do texto: o ouvinte do campo vê que nada mudou.
      _produtoSearchQuery = '';
      _produtoSearchController.text = '';
      _produtoCategoriaFiltroId = null;
      _applyProdutoFilter();
      _itemSearchQuery = '';
      _itemSearchController.text = '';
      _itemTipoFiltroId = null;
      _itemOrigemFiltro = null;
      _itemCustoRevisarFiltro = false;
      _applyItemFilter();
      _kitClassificacaoFiltroId = null;
      _kitCanalFiltro = null;
      _kitSearchQuery = '';
      _kitSearchController.text = '';
      _nomeSearchQuery = '';
      _nomeSearchController.text = '';
      _marcaSearchQuery = '';
      _marcaSearchController.text = '';
      _fornecedorSearchQuery = '';
      _fornecedorSearchController.text = '';
    });
  }

  bool _isRegistroEmDestaque(Map<String, dynamic> row) =>
      _destaqueRowId != null && row[widget.definition.idColumn] == _destaqueRowId;

  /// Depois de recarregar: volta a lista à posição em que estava. Com
  /// [mostrarEditado] (só ao voltar da edição), se o registro editado mudou de
  /// lugar (ex.: nome alterado), rola até ele — nas demais recargas não, já que
  /// o destaque agora permanece e a lista não deve "pular" para ele.
  void _restaurarPosicaoDaLista(double? offset, {bool mostrarEditado = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listScrollController.hasClients) return;
      if (offset != null) {
        final max = _listScrollController.position.maxScrollExtent;
        _listScrollController.jumpTo(offset.clamp(0.0, max));
      }
      if (mostrarEditado) _mostrarRegistroDestacado();
    });
    // O callback só roda no próximo quadro: se a tela já está parada (ex.: a
    // recarga terminou depois do último desenho), nada o dispararia até o
    // usuário mexer na tela. Pede o quadro explicitamente.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Rola até o registro em destaque, só se ele não estiver todo visível.
  /// A lista só monta os cards perto da tela: se o card ainda não existe (ex.:
  /// registro recém-criado no meio da lista), pula para um pouco antes da
  /// posição estimada pelo índice e desce uma tela por quadro até o card ser
  /// montado. A estimativa sozinha erra com cards de alturas diferentes (no
  /// celular parava cards depois); descendo de tela em tela nenhum card é pulado.
  void _mostrarRegistroDestacado({int passo = 0}) {
    if (!mounted || !_listScrollController.hasClients) return;
    final ctx = _destaqueKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      return;
    }
    final idx = _idsVisiveis.indexOf(_ultimoEditadoRowId);
    if (idx < 0 || _idsVisiveis.isEmpty || passo > 60) return;
    final pos = _listScrollController.position;
    final double destino;
    if (passo == 0) {
      // Altura média por card estimada pelo tamanho total da lista; começa uma
      // tela antes para o card ficar abaixo de onde a busca começa.
      final mediaPorCard = (pos.maxScrollExtent + pos.viewportDimension) / _idsVisiveis.length;
      destino = idx * mediaPorCard - pos.viewportDimension;
    } else if (pos.pixels >= pos.maxScrollExtent) {
      // Chegou ao fim sem achar (a estimativa passou do card): recomeça do topo.
      destino = 0;
    } else {
      destino = pos.pixels + pos.viewportDimension;
    }
    _listScrollController.jumpTo(destino.clamp(0.0, pos.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) => _mostrarRegistroDestacado(passo: passo + 1));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _resetReceitaSearchIfNeeded() {
    if (widget.definition.keyName != 'receita') return;
    if (_receitaSearchController.text.isEmpty && _receitaSearchQuery.isEmpty) return;
    _receitaSearchController.text = '';
    _receitaSearchQuery = '';
  }

  void _resetProdutoSearchIfNeeded() {
    if (widget.definition.keyName != 'produto') return;
    if (_produtoSearchController.text.isEmpty && _produtoSearchQuery.isEmpty) return;
    _produtoSearchController.text = '';
    _produtoSearchQuery = '';
  }

  void _resetItemSearchIfNeeded() {
    if (widget.definition.keyName != 'item') return;
    if (_itemSearchController.text.isEmpty && _itemSearchQuery.isEmpty) return;
    _itemSearchController.text = '';
    _itemSearchQuery = '';
  }

  void _onReceitaSearchChanged() {
    if (widget.definition.keyName != 'receita') return;
    final q = _receitaSearchController.text.trim();
    if (q == _receitaSearchQuery) return;
    setState(() {
      _receitaSearchQuery = q;
      _applyReceitaFilter();
    });
  }

  void _onProdutoSearchChanged() {
    if (widget.definition.keyName != 'produto') return;
    final q = _produtoSearchController.text.trim();
    if (q == _produtoSearchQuery) return;
    setState(() {
      _produtoSearchQuery = q;
      _applyProdutoFilter();
    });
  }

  void _onMarcaSearchChanged() {
    if (widget.definition.keyName != 'marca') return;
    final q = _marcaSearchController.text.trim();
    if (q == _marcaSearchQuery) return;
    setState(() => _marcaSearchQuery = q);
  }

  void _onKitSearchChanged() {
    if (widget.definition.keyName != 'kit') return;
    final q = _kitSearchController.text.trim();
    if (q == _kitSearchQuery) return;
    setState(() => _kitSearchQuery = q);
    _voltarListaAoTopo();
  }

  /// Filtro trocado: a lista muda de tamanho, e manter a rolagem anterior
  /// abria a lista no meio de um registro. Volta ao topo.
  void _voltarListaAoTopo() {
    if (_listScrollController.hasClients) _listScrollController.jumpTo(0);
  }

  void _onNomeSearchChanged() {
    if (!_listasComFiltroNome.containsKey(widget.definition.keyName)) return;
    final q = _nomeSearchController.text.trim();
    if (q == _nomeSearchQuery) return;
    setState(() => _nomeSearchQuery = q);
  }

  void _onFornecedorSearchChanged() {
    if (widget.definition.keyName != 'fornecedor') return;
    final q = _fornecedorSearchController.text.trim();
    if (q == _fornecedorSearchQuery) return;
    setState(() => _fornecedorSearchQuery = q);
  }

  /// Fornecedores que batem com o filtro: todas as palavras digitadas precisam
  /// aparecer no nome fantasia, razão social, CNPJ ou CPF (sem diferenciar
  /// maiúsculas/acentos). CNPJ/CPF também batem só pelos dígitos.
  List<Map<String, dynamic>> get _fornecedorFilteredRows {
    final tokens = semAcentoMinusculo(_fornecedorSearchQuery).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return _rows;
    String digits(Object? v) => (v ?? '').toString().replaceAll(RegExp(r'\D'), '');
    return _rows.where((r) {
      final texto = semAcentoMinusculo(
        [r['nomefantasia'], r['razaosocial'], r['cnpj'], r['cpf']].map((v) => v ?? '').join(' '),
      );
      final docs = '${digits(r['cnpj'])} ${digits(r['cpf'])}';
      return tokens.every((t) {
        if (texto.contains(t)) return true;
        final d = t.replaceAll(RegExp(r'\D'), '');
        return d.isNotEmpty && docs.contains(d);
      });
    }).toList(growable: false);
  }

  void _onItemSearchChanged() {
    if (widget.definition.keyName != 'item') return;
    final q = _itemSearchController.text.trim();
    if (q == _itemSearchQuery) return;
    setState(() {
      _itemSearchQuery = q;
      _applyItemFilter();
    });
  }

  void _setReceitaSearchSilently(String text) {
    _receitaSearchController.removeListener(_onReceitaSearchChanged);
    _receitaSearchController.text = text;
    _receitaSearchController.addListener(_onReceitaSearchChanged);
    _receitaSearchQuery = text.trim();
    _applyReceitaFilter();
  }

  /// Palavras da busca (sem acento/maiúsculas), para [_nomeBate].
  static List<String> _palavrasDaBusca(String query) =>
      semAcentoMinusculo(query).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

  /// Filtro padrão por nome das listas: todas as palavras buscadas aparecem no
  /// nome, em qualquer ordem, sem diferenciar maiúsculas e acentos
  /// ("acucar" acha "Açúcar"; "leite creme" acha "Creme de Leite").
  static bool _nomeBate(Object? nome, List<String> palavras) {
    if (palavras.isEmpty) return true;
    final n = semAcentoMinusculo(nome?.toString() ?? '');
    return palavras.every(n.contains);
  }

  void _applyReceitaFilter() {
    if (widget.definition.keyName != 'receita') {
      _filteredRows = _rows;
      return;
    }

    final palavras = _palavrasDaBusca(_receitaSearchQuery);
    final controla = _receitaEstoqueFiltro;
    if (palavras.isEmpty && controla == null) {
      _filteredRows = _rows;
      return;
    }

    _filteredRows = _rows
        .where((row) =>
            (palavras.isEmpty || _nomeBate(row['nome'], palavras)) &&
            (controla == null || _receitaControlaEstoque(row) == controla))
        .toList(growable: false);
  }

  void _applyProdutoFilter() {
    if (widget.definition.keyName != 'produto') {
      _produtoFilteredRows = _rows;
      return;
    }

    final palavras = _palavrasDaBusca(_produtoSearchQuery);
    final categoriaId = _produtoCategoriaFiltroId;
    if (palavras.isEmpty && categoriaId == null) {
      _produtoFilteredRows = _rows;
      return;
    }

    bool matches(Map<String, dynamic> row) {
      if (categoriaId != null && (row['categoriaid'] as num?)?.toInt() != categoriaId) return false;
      return _nomeBate(row['nome'], palavras);
    }

    _produtoFilteredRows = _rows.where(matches).toList(growable: false);
  }

  /// Origem do item: 'P' (produzido pela empresa) ou 'C' (comprado, padrão).
  static String _itemOrigem(Map<String, dynamic> row) =>
      (row['origem'] ?? '').toString().trim().toUpperCase() == 'P' ? 'P' : 'C';

  static const Map<String, String> _itemOrigemLabels = {'C': 'Comprado', 'P': 'Produzido pela empresa'};

  void _applyItemFilter() {
    if (widget.definition.keyName != 'item') {
      _itemFilteredRows = _rows;
      return;
    }

    final palavras = _palavrasDaBusca(_itemSearchQuery);
    final tipoId = _itemTipoFiltroId;
    final origem = _itemOrigemFiltro;
    final revisar = _itemCustoRevisarFiltro;
    if (palavras.isEmpty && tipoId == null && origem == null && !revisar) {
      _itemFilteredRows = _rows;
      return;
    }

    bool matches(Map<String, dynamic> row) {
      // O nome ou um apelido do item (ex.: "moça" acha "Leite condensado").
      if (!_nomeBate(row['nome'], palavras) && !_itemApelidos(row).any((a) => _nomeBate(a, palavras))) return false;
      if (tipoId != null && (row['tipoitemid'] as num?)?.toInt() != tipoId) return false;
      // Sem valor gravado conta como Comprado (padrão).
      if (origem != null && _itemOrigem(row) != origem) return false;
      if (revisar && row['custorevisar'] != true) return false;
      return true;
    }

    _itemFilteredRows = _rows.where(matches).toList(growable: false);
  }

  /// Recarrega a lista. Com [keepScroll] (padrão), volta à posição de rolagem
  /// em que o usuário estava — durante a recarga a lista dá lugar ao indicador
  /// de carregamento e, sem isso, voltaria ao topo.
  ///
  /// [silent]: recarga "no lugar" — a lista continua na tela e só os dados são
  /// trocados, sem o indicador de carregamento (que fazia a lista piscar e
  /// obrigava o usuário a conferir tudo de novo). Usada ao voltar de uma edição.
  Future<void> _load({bool keepScroll = true, bool silent = false}) async {
    final offset = keepScroll && _listScrollController.hasClients ? _listScrollController.offset : null;
    await _loadRows(silent: silent);
    if (mounted) _restaurarPosicaoDaLista(offset);
  }

  /// Recarga sem piscar (ver [_load]).
  Future<void> _reloadSilently() => _load(silent: true);

  /// Kit: abre "Preços praticados" (Site e deliveries ativos) com o valor de
  /// lista de cada canal, calculado como na lista; ao salvar, recarrega.
  Future<void> _editarPrecosKit(Map<String, dynamic> row) async {
    final kitId = (row['kitid'] as num).toInt();
    final empresaRaw = row['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    _marcarRegistroEditado(row);
    num? total;
    try {
      total = (await KitService().loadTotals(kitId, empresaId: empresaId)).totalKitComTaxa;
    } catch (e) {
      debugPrint('Kit precos: loadTotals failed kitId=$kitId: $e');
    }
    final imposto = _empresaSetupImpostoPct;
    // Site duas vezes: PIX e cartão de crédito (taxa da forma somada às do canal).
    // Cada app: um preço só, pago no app (só a taxa total do app + imposto).
    // Kit só delivery: sem o Site (PIX/cartão).
    final soDelivery = kitSomenteDelivery(row);
    final canais = <KitCanal>[
      if (!soDelivery)
      for (final f in KitFormaPagamento.site)
        KitCanal(
          deliveryId: null,
          nome: 'Site',
          forma: f,
          valorLista: calcularValorDeLista(total, [imposto, _empresaSetupTaxaMotoboyPct ?? 0, kitTaxaFormaPct(f, _empresaSetupTaxaPixPct, _empresaSetupTaxaCartaoPct)]),
        ),
      for (final d in _kitDeliveries)
        if (d.deliveryId != null)
          for (final f in kitFormasDoCanal(d.deliveryId))
            KitCanal(
              deliveryId: d.deliveryId,
              nome: d.nome,
              forma: f,
              valorLista: calcularValorDeLista(total, [d.taxaPct, imposto, kitTaxaFormaPct(f, _empresaSetupTaxaPixPct, _empresaSetupTaxaCartaoPct)]),
            ),
    ];
    if (!mounted) return;
    final ok = await showKitPrecosPraticadosSheet(
      context,
      kitId: kitId,
      empresaId: empresaId,
      nomeKit: (row['nome'] ?? 'Kit').toString().trim(),
      canais: canais,
      atuais: _kitPrecos[kitId] ?? const {},
    );
    if (ok == true && mounted) await _reloadSilently();
    _aoVoltarDaEdicao();
  }

  /// Kit: linha "Preços a serem publicados…" com o contador e os cards de
  /// Imposto e Taxa motoboy. No celular os cards descem para a linha de baixo
  /// (na mesma linha eles estouravam a tela).
  Widget _kitCabecalhoLista(BuildContext context, ColorScheme cs, {required Widget titulo, required List<Widget> cards}) {
    if (MediaQuery.sizeOf(context).width < 600) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          titulo,
          const SizedBox(height: 6),
          Wrap(alignment: WrapAlignment.end, spacing: AppSpacing.xs, runSpacing: 6, children: cards),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: titulo),
        const SizedBox(width: AppSpacing.sm),
        for (var i = 0; i < cards.length; i++) ...[if (i > 0) const SizedBox(width: AppSpacing.xs), cards[i]],
      ],
    );
  }

  /// Produto: abre a tela "Preço de venda" (a mesma da Precificação) com os
  /// valores por unidade já calculados na lista; ao salvar, recarrega a lista.
  Future<void> _editarPrecoVenda(Map<String, dynamic> row) async {
    final id = (row['produtoid'] as num).toInt();
    _marcarRegistroEditado(row);
    final categoria = row['categoria'];
    double num0(Object? v) => parsePtBrNumber(v)?.toDouble() ?? 0.0;
    final didSave = await context.push<bool>(
      '${AppRoutes.listasPrecificacaoProdutos}/$id/preco-venda',
      extra: {
        'produtoId': id,
        'nome': row['nome']?.toString().trim() ?? '',
        'percentualLucro': categoria is Map ? num0(categoria['percentuallucro']) : 0.0,
        'custoProdUn': num0(row['_custo_unitario']),
        'despesaFixaUn': num0(row['_despesa_fixa_un']),
        'despesaVarUn': num0(row['_despesa_variavel_un']),
        'valorVendaInicial': parsePtBrNumber(row['valorvenda'])?.toDouble(),
      },
    );
    if (didSave == true && mounted) await _reloadSilently();
    // Mostra o produto em destaque (a lista pode ter recarregado).
    _aoVoltarDaEdicao();
  }

  Future<void> _loadRows({bool silent = false}) async {
    // Sem dados na tela (1ª carga, erro anterior), mostra o carregamento mesmo no modo silencioso.
    final showSpinner = !silent || _rows.isEmpty || _error != null;
    setState(() {
      if (showSpinner) _isLoading = true;
      _error = null;
    });

    try {
      final session = context.read<AppSessionController>();
      final empresaId = session.empresaId;
      _empresaIdForDebug = empresaId;

      final filters = <String, dynamic>{};
      // Default behavior: cadastros "scopedByEmpresa" are filtered by the empresa
      // tied to the logged-in profile.
      //
      // IMPORTANT: Administrador (tipoUsuario = 'A') must be able to view records
      // across companies, so we skip this auto-filter for admins.
      // Only Super Admin (tipo 'A') can view cross-company data.
      if (widget.definition.scopedByEmpresa && empresaId != null && !session.todasEmpresas) {
        filters['empresaid'] = empresaId;
      }
      // Empresa: por padrão, usuários não-admin só podem ver a própria empresa.
      // Admin pode visualizar todas.
      if (widget.definition.keyName == 'empresa' && empresaId != null && !session.todasEmpresas) {
        filters['empresaid'] = empresaId;
      }

      // Usuário: admin da empresa (E) pode gerenciar somente usuários da própria empresa.
      if (widget.definition.keyName == 'usuario' && empresaId != null && !session.todasEmpresas) {
        filters['empresaid'] = empresaId;
      }

      // Delivery da Empresa: usuário tipo E deve ver somente a empresa logada.
      if (widget.definition.keyName == 'empresadelivery' && empresaId != null && !session.todasEmpresas) {
        filters['empresaid'] = empresaId;
      }

      // Classificação de Kit, Tipo de Endereço, Tipo de Encomenda e Local de Estoque: sempre somente da empresa logada (inclusive para o tipo A).
      if (const {'classificacaokit', 'tipoendereco', 'tipoencomenda', 'localestoque'}.contains(widget.definition.keyName)) {
        filters['empresaid'] = empresaId ?? -1;
      }

      // Imposto e taxas da empresa: usuário tipo E deve ver somente a empresa logada.
      // Sem empresa identificada, filtra por um id inexistente (não mostra nada) em vez de mostrar todas.
      if (widget.definition.keyName == 'empresataxas' && !session.todasEmpresas) {
        filters['empresaid'] = empresaId ?? -1;
      }

      if (widget.extraFilters != null) {
        filters.addAll(widget.extraFilters!);
      }

      debugPrint('Loading ${widget.definition.table} key=${widget.definition.keyName} filters=$filters superAdmin=${session.isSuperAdmin} empresaId=$empresaId');

      // Extra selects to render richer list cards (show names instead of numeric codes).
      // - Ingrediente/Material: embed related Item (+ Unidade) to show item name/unit/cost.
      // - Despesa Variável: embed related Item to show item name.
      // - Item: embed Marca + TipoItem + Unidade to show a compact 2-line layout.
      // - Receita: embed Unidade to show "Nome (un)" in the 1st line.
      // - Produto: embed Categoria to show "Categoria: ..." in the 2nd line.
      final shouldEmbedItemInReceita = widget.definition.keyName == 'ingrediente' || widget.definition.keyName == 'material';
      final shouldEmbedItemInDespesaVariavel = widget.definition.keyName == 'despesavariavel';
      final shouldEmbedFkLabelsForItem = widget.definition.keyName == 'item';
      final shouldEmbedUnidadeForReceita = widget.definition.keyName == 'receita';
      final shouldEmbedCategoriaForProduto = widget.definition.keyName == 'produto';
      final shouldEmbedEmpresaDeliveryLabels = widget.definition.keyName == 'empresadelivery';

      final String? select;
      if (shouldEmbedItemInReceita || shouldEmbedItemInDespesaVariavel) {
        // Ingrediente/Material + Despesa Variável: embed Item so the list can show
        // the item name and (when applicable) the unit cost.
        //
        // IMPORTANT (multi-empresa): ingrediente/material tables do not have `empresaid`.
        // Receita IDs may collide across companies, so when we are inside a logged-in
        // company context, we also embed `receita.empresaid` so we can filter by it.
        final isIngredienteOrMaterial = widget.definition.keyName == 'ingrediente' || widget.definition.keyName == 'material';
        // Embed Item + its Unidade so nested Receita lists can show "Qtde" with unit.
        // Note: unidade table uses column `unidade` as its label.
        const itemSelect = 'item:itemid(nome,custounitario,unidade:unidadeid(unidade))';
        select = isIngredienteOrMaterial ? '*, $itemSelect, receita:receitaid(empresaid)' : '*, $itemSelect';
      } else if (shouldEmbedFkLabelsForItem) {
        // Item: embed related labels used by the 2-line list layout:
        // - Marca + TipoItem for the 2nd line
        // - Unidade to show "(gr)", "(ml)", etc on the 1st line
        // + unidade de compra (relatório PDF: "Qtde comprada 2,00 Kg").
        // + fornecedor (nome fantasia) para o card da lista e o relatório PDF.
        // + receita que faz o item (receita que virou item), pela FK fk_item_receita.
        select = '*, marca:marcaid(nome), tipoitem:tipoitemid(nome), unidade:unidadeid(unidade), compraunidade:compraunidadeid(unidade), conteudounidade:conteudounidadeid(unidade), fornecedor:fornecedorid(nomefantasia), receitaorigem:receita!fk_item_receita(nome), apelidos:itemapelido(apelido)';
      } else if (shouldEmbedUnidadeForReceita) {
        // + item ligado (receita que virou item). A FK é nomeada porque
        // ingrediente/material também ligam receita e item.
        select = '*, unidade:unidadeid(unidade), itemligado:item!fk_item_receita(itemid,nome)';
      } else if (shouldEmbedCategoriaForProduto) {
        // + rateio/lucro/produção mensal da categoria (cards de despesa por unidade e preço).
        select = '*, categoria:categoriaid(nome,percentualrateiodespesa,percentuallucro,quantidadeproducaomes)';
      } else if (widget.definition.keyName == 'kit') {
        // Kit: nome da classificação (classificacaokit.nome) para o card ao lado do nome.
        select = '*, classificacao:classificacaokitid(nome)';
      } else if (widget.definition.keyName == 'empresataxas') {
        // Imposto e taxas: exibir o nome da empresa em vez do id.
        select = '*, empresa:empresaid(nomefantasia)';
      } else if (widget.definition.keyName == 'usuario' && session.controlePerfilAtivo) {
        select = '*, perfil:perfilid(nome)';
      } else if (shouldEmbedEmpresaDeliveryLabels) {
        // EmpresaDelivery: embed Empresa + Delivery so the list shows names (not IDs).
        // Note: uses explicit aliases to keep payload small.
        select = '*, empresa:empresaid(nomefantasia), delivery:deliveryid(nome)';
      } else if (widget.definition.keyName == 'empresa') {
        // Empresa: colunas do formulário + logo só em `logo_base64`. A coluna
        // antiga `logo` repete a mesma imagem (alguns MB) e não é baixada.
        final colunas = <String>{
          widget.definition.idColumn,
          ...widget.definition.fields.map((f) => f.column),
          'logo_base64',
          'logo_mime',
        };
        select = colunas.join(',');
      } else {
        select = null;
      }

      // Extra safety (multi-empresa): when listing Ingredientes/Materiais, scope by
      // the empresa that owns the linked Receita. Without this, a receitaid from
      // another company could leak into the list/total.
      if ((widget.definition.keyName == 'ingrediente' || widget.definition.keyName == 'material') && empresaId != null && !session.todasEmpresas) {
        // Works together with the `receita:receitaid(empresaid)` embed in the select.
        filters['receita.empresaid'] = empresaId;
      }

      Future<Map<String, dynamic>?>? receitaFuture;
      if (_contextReceitaId != null && _contextReceitaNome == null) {
        final receitaFilters = <String, dynamic>{'receitaid': _contextReceitaId};
        if (empresaId != null) receitaFilters['empresaid'] = empresaId;
        receitaFuture = SupabaseService.selectSingle('receita', select: 'receitaid,nome', filters: receitaFilters);
      }

      final rowsFuture = SupabaseService.select(
        widget.definition.table,
        select: select,
        filters: filters.isEmpty ? null : filters,
        // Prefer alphabetical ordering whenever possible.
        orderBy: _preferredOrderColumn(widget.definition),
        ascending: true,
        limit: 200,
      );

      Future<double?>? totalDespesaVariavelFuture;
      Future<double?>? totalDespesaFixaFuture;
      Future<double?>? totalCategoriaRateioFuture;
      Future<Map<String, dynamic>?>? impostoPctFuture;
      Future<List<_KitDelivery>>? kitDeliveriesFuture;
      Future<Map<int, Map<String, KitPrecoPraticado>>>? kitPrecosFuture;
      Future<List<Map<String, dynamic>>>? kitClassificacoesFuture;
      if (empresaId != null) {
        if (widget.definition.keyName == 'kit') {
          impostoPctFuture = _loadEmpresaSetupKitHeader(empresaId);
          kitDeliveriesFuture = _loadKitDeliveries(empresaId);
          kitPrecosFuture = carregarPrecosPraticados(empresaId);
          kitClassificacoesFuture = _loadKitClassificacoes(empresaId);
        }
        if (widget.definition.keyName == 'despesavariavel') {
          totalDespesaVariavelFuture = _loadTotalDespesaVariavelAndMaybeSync(empresaId);
        }
        if (widget.definition.keyName == 'rateiodespesa') {
          totalDespesaFixaFuture = _loadTotalDespesaFixaAndMaybeSync(empresaId);
        }
        if (widget.definition.keyName == 'categoria') {
          // Regra: total calculado sempre para a empresa logada.
          totalCategoriaRateioFuture = _sumCategoriaRateioPercent(empresaId);
        }
      }

      final results = await Future.wait<dynamic>([
        if (receitaFuture != null) receitaFuture,
        if (impostoPctFuture != null) impostoPctFuture,
        if (totalDespesaVariavelFuture != null) totalDespesaVariavelFuture,
        if (totalDespesaFixaFuture != null) totalDespesaFixaFuture,
        if (totalCategoriaRateioFuture != null) totalCategoriaRateioFuture,
        rowsFuture,
      ]);

      if (receitaFuture != null) {
        final receitaRow = results.first as Map<String, dynamic>?;
        final nome = receitaRow?['nome']?.toString().trim();
        if (nome != null && nome.isNotEmpty) _contextReceitaNome = nome;
      }

      if (impostoPctFuture != null) {
        final idx = receitaFuture != null ? 1 : 0;
        final setup = results[idx] as Map<String, dynamic>?;
        _empresaSetupImpostoPct = parsePtBrNumber(setup?['imposto']);
        _empresaSetupTaxaMotoboyPct = parsePtBrNumber(setup?['taxamotoboy']);
        _empresaSetupTaxaPixPct = parsePtBrNumber(setup?['taxapix']);
        _empresaSetupTaxaCartaoPct = parsePtBrNumber(setup?['taxacartaocredito']);
      }
      if (kitDeliveriesFuture != null) {
        _kitDeliveries = await kitDeliveriesFuture;
      }
      if (kitPrecosFuture != null) {
        _kitPrecos = await kitPrecosFuture;
      }
      if (widget.definition.keyName == 'item') {
        _itemTipos = await _loadItemTipos();
        if (_itemTipoFiltroId != null &&
            !_itemTipos.any((t) => (t['tipoitemid'] as num?)?.toInt() == _itemTipoFiltroId)) {
          _itemTipoFiltroId = null;
        }
      }
      if (kitClassificacoesFuture != null) {
        _kitClassificacoes = await kitClassificacoesFuture;
        // Se a classificação filtrada não existir mais, volta para TODOS.
        if (_kitClassificacaoFiltroId != null &&
            !_kitClassificacoes.any((c) => (c['classificacaokitid'] as num?)?.toInt() == _kitClassificacaoFiltroId)) {
          _kitClassificacaoFiltroId = null;
        }
      }

      final offsetImposto = impostoPctFuture != null ? 1 : 0;

      if (totalDespesaVariavelFuture != null) {
        final idx = (receitaFuture != null ? 1 : 0) + offsetImposto;
        final total = results[idx];
        if (total is num) {
          _totalDespesaVariavel = total;
        } else {
          _totalDespesaVariavel = null;
        }
      } else {
        _totalDespesaVariavel = null;
      }

      if (totalDespesaFixaFuture != null) {
        final idx = (receitaFuture != null ? 1 : 0) + offsetImposto + (totalDespesaVariavelFuture != null ? 1 : 0);
        final total = results[idx];
        if (total is num) {
          _totalDespesaFixa = total;
        } else {
          _totalDespesaFixa = null;
        }
      } else {
        _totalDespesaFixa = null;
      }

      if (totalCategoriaRateioFuture != null) {
        final idx =
            (receitaFuture != null ? 1 : 0) + offsetImposto + (totalDespesaVariavelFuture != null ? 1 : 0) + (totalDespesaFixaFuture != null ? 1 : 0);
        final total = results[idx];
        if (total is num) {
          _totalCategoriaRateio = total;
        } else {
          _totalCategoriaRateio = null;
        }
      } else {
        _totalCategoriaRateio = null;
      }

      final rows = results.last as List<Map<String, dynamic>>;

      // Com todas as empresas não há taxas nem valor de lista: não calcula lucro.
      if (widget.definition.keyName == 'kit' && empresaId != null) unawaited(_carregarKitCustos(rows, empresaId));

      // Produto (lista principal): calcular e anexar o custo de produção para cada produto.
      // Fórmula (por receita no produto): (receita.custoreceita / receita.qtdreceita) * produtoreceita.quantidadereceita.
      if (widget.definition.keyName == 'produto') {
        await _attachCustoProducaoToProdutoRows(rows);
      }

      // Kit/Produto/Item: quantidade de imagens de cada registro
      // (`_qtd_imagens`), para o botão de imagens indicar quem tem imagem.
      await _attachQtdImagens(rows);

      // Receita (lista principal): os totais agora vêm direto da tabela `receita`
      // (custototalingrediente, custototalmaterial, custoreceita), mantidos no
      // backend via triggers. Assim, a lista não precisa recalcular via joins.

      if (widget.definition.keyName == 'usuario') {
        final peek = rows.take(8).map((r) {
          final id = r['usuarioid'];
          final emp = r['empresaid'];
          final email = r['email'];
          final nome = r['nome'];
          final sobrenome = r['sobrenome'];
          return 'id=$id emp=$emp email=$email nome=$nome $sobrenome';
        }).join(' | ');
        debugPrint('Loaded usuario rows=${rows.length}. peek=[$peek]');
      }

      rows.sort((a, b) => _rowTitle(widget.definition, a).compareTo(_rowTitle(widget.definition, b)));

      // Ingredientes (lista aninhada da Receita): exibir o total vindo da própria
      // tabela `receita` (custototalingrediente), mantido no backend via triggers.
      if (widget.definition.keyName == 'ingrediente' && _contextReceitaId != null) {
        final backendTotal = await _loadReceitaCustoTotalIngrediente(receitaId: _contextReceitaId!, empresaId: empresaId);
        final computedTotal = _sumCustoIngredientesReceita(rows, receitaIdForDebug: _contextReceitaId);
        // IMPORTANT (UX): the header should reflect what is on screen.
        // So we *display* the computed value (when possible) and only use backend
        // as a fallback.
        _totalCustoIngredientesReceita = computedTotal ?? backendTotal;

        // Keep backend consistent when it diverges from the list.
        if (backendTotal != null && computedTotal != null) {
          final diff = (computedTotal - backendTotal).abs();
          if (diff >= 0.01) {
            if (backendTotal == 0 && computedTotal > 0) {
              debugPrint(
                'Receita $_contextReceitaId: backend custototalingrediente=0, but computed=$computedTotal. Using computed value (UI) and syncing.',
              );
            }
            try {
              await ReceitaService().syncTotalsForReceita(receitaId: _contextReceitaId!);
            } catch (e) {
              debugPrint('Failed to sync receita totals after ingrediente load (diff=$diff): $e');
            }
          }
        } else if (backendTotal == 0 && (computedTotal ?? 0) > 0) {
          // backendTotal can be null; still attempt to sync when we know it's wrong.
          try {
            await ReceitaService().syncTotalsForReceita(receitaId: _contextReceitaId!);
          } catch (e) {
            debugPrint('Failed to sync receita totals after ingrediente load: $e');
          }
        }

        // Also load materials total so the header can show a complete summary card.
        // (We don't have the materials rows here, so we rely on the backend total.)
        try {
          _totalCustoMateriaisReceita = await _loadReceitaCustoTotalMaterial(receitaId: _contextReceitaId!, empresaId: empresaId);

          // If DB triggers are missing or delayed, `custototalmaterial` can be stale.
          // This is most visible when opening Ingredientes first: the UI only has
          // ingredient rows, so it depends entirely on the stored material total.
          // When we suspect staleness (0 while user expects > 0), attempt a one-time
          // sync and reload.
          if ((_totalCustoMateriaisReceita ?? 0) == 0) {
            try {
              await ReceitaService().syncTotalsForReceita(receitaId: _contextReceitaId!, empresaId: empresaId);
              _totalCustoMateriaisReceita = await _loadReceitaCustoTotalMaterial(receitaId: _contextReceitaId!, empresaId: empresaId);
            } catch (e) {
              debugPrint('Failed to sync/reload receita.custototalmaterial for receitaId=$_contextReceitaId: $e');
            }
          }
        } catch (e) {
          debugPrint('Failed to load receita.custototalmaterial for receitaId=$_contextReceitaId: $e');
          _totalCustoMateriaisReceita = null;
        }
      } else {
        _totalCustoIngredientesReceita = null;
      }

      // Materiais (lista aninhada da Receita): calcular o custo total exibido no header.
      if (widget.definition.keyName == 'material' && _contextReceitaId != null) {
        final backendTotal = await _loadReceitaCustoTotalMaterial(receitaId: _contextReceitaId!, empresaId: empresaId);
        final computedTotal = _sumCustoMateriaisReceita(rows, receitaIdForDebug: _contextReceitaId);
        // IMPORTANT (UX): the header should reflect what is on screen.
        _totalCustoMateriaisReceita = computedTotal ?? backendTotal;

        // Keep backend consistent when it diverges from the list.
        if (backendTotal != null && computedTotal != null) {
          final diff = (computedTotal - backendTotal).abs();
          if (diff >= 0.01) {
            if (backendTotal == 0 && computedTotal > 0) {
              debugPrint('Receita $_contextReceitaId: backend custototalmaterial=0, but computed=$computedTotal. Using computed value (UI) and syncing.');
            }
            try {
              await ReceitaService().syncTotalsForReceita(receitaId: _contextReceitaId!);
            } catch (e) {
              debugPrint('Failed to sync receita totals after material load (diff=$diff): $e');
            }
          }
        } else if (backendTotal == 0 && (computedTotal ?? 0) > 0) {
          try {
            await ReceitaService().syncTotalsForReceita(receitaId: _contextReceitaId!);
          } catch (e) {
            debugPrint('Failed to sync receita totals after material load: $e');
          }
        }

        // Also load ingredients total so the header can show a complete summary card.
        // (We don't have the ingredients rows here, so we rely on the backend total.)
        try {
          _totalCustoIngredientesReceita = await _loadReceitaCustoTotalIngrediente(receitaId: _contextReceitaId!, empresaId: empresaId);

          // Symmetric fix: when opening Materiais first, the ingredient stored total
          // may be stale. Attempt a one-time sync when we suspect it.
          if ((_totalCustoIngredientesReceita ?? 0) == 0) {
            try {
              await ReceitaService().syncTotalsForReceita(receitaId: _contextReceitaId!, empresaId: empresaId);
              _totalCustoIngredientesReceita = await _loadReceitaCustoTotalIngrediente(receitaId: _contextReceitaId!, empresaId: empresaId);
            } catch (e) {
              debugPrint('Failed to sync/reload receita.custototalingrediente for receitaId=$_contextReceitaId: $e');
            }
          }
        } catch (e) {
          debugPrint('Failed to load receita.custototalingrediente for receitaId=$_contextReceitaId: $e');
          _totalCustoIngredientesReceita = null;
        }
      } else {
        // IMPORTANT: when we are on the Ingredientes page we still load
        // `_totalCustoMateriaisReceita` (from backend) to show a complete summary card.
        // So we must NOT wipe it here.
        if (widget.definition.keyName != 'ingrediente') _totalCustoMateriaisReceita = null;
      }

      // Despesas fixas/variáveis e Produtos: sempre em ordem alfabética do nome
      // (sem diferenciar maiúsculas/acentos). Nas despesas variáveis o nome vem do item.
      var rowsOrdenadas = rows;
      if (widget.definition.keyName == 'rateiodespesa' ||
          widget.definition.keyName == 'despesavariavel' ||
          widget.definition.keyName == 'produto') {
        String nomeDespesa(Map<String, dynamic> r) {
          final item = r['item'];
          final nome = widget.definition.keyName == 'despesavariavel' && item is Map ? item['nome'] : r['nome'];
          return chaveOrdenacaoAlfabetica((nome ?? '').toString());
        }

        rowsOrdenadas = List<Map<String, dynamic>>.from(rows)..sort((a, b) => nomeDespesa(a).compareTo(nomeDespesa(b)));
      }

      if (!mounted) return;
      setState(() {
        _rows = rowsOrdenadas;
        _applyReceitaFilter();
        _applyProdutoFilter();
        _applyItemFilter();
      });

      if (widget.openCreateOnLoad && !_openedInitialCreate) {
        _openedInitialCreate = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _openCreate());
      }
    } catch (e) {
      debugPrint('Load ${widget.definition.table} failed: $e');
      if (!mounted) return;
      // UX: When a new cadastro is wired in the app but the backing table was not
      // created yet in the database, PostgREST throws a "relation does not exist"
      // error. In this case, the user expectation is the same as an empty list.
      // So we render the same empty-state panel used in other cadastros.
      final msg = e.toString().toLowerCase();
      final table = widget.definition.table.toLowerCase();
      final looksLikeMissingTable = (msg.contains('relation') && msg.contains('does not exist') && msg.contains(table)) ||
          (msg.contains('could not find') && msg.contains(table)) ||
          (msg.contains('schema cache') && msg.contains(table));
      if (looksLikeMissingTable) {
        setState(() {
          _error = null;
          _rows = const [];
          _produtoFilteredRows = const [];
          _itemFilteredRows = const [];
          _filteredRows = const [];
        });
      } else {
        setState(() => _error = 'Não foi possível carregar os registros.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Abre a pré-visualização do relatório PDF dos kits (com Imprimir e Salvar),
  /// usando somente os kits visíveis (filtro de classificação aplicado).
  /// Pergunta antes qual relatório: "Lista por classificação" (nome e
  /// descrição), "Totais dos kits" (produtos, embalagem, total e valor de
  /// lista do site) ou "Preços dos kits" (com os deliveries).
  /// PDF das despesas visíveis (fixas ou variáveis) com o quadro de fórmulas.
  Future<void> _openDespesaPdf(List<Map<String, dynamic>> rows, {required bool variavel}) async {
    final empresa = context.read<AppSessionController>().empresaLabel;
    await _showPdfPreview(
      titulo: variavel ? 'Despesas variáveis' : 'Despesas fixas',
      arquivo: variavel ? 'despesas_variaveis' : 'despesas_fixas',
      build: (format) => DespesaPdfReport.build(format: format, empresa: empresa, variavel: variavel, rows: rows),
    );
  }

  Future<void> _openKitPdf(List<Map<String, dynamic>> rows) async {
    // 'lista', 'totais' ou 'precos'.
    final tipo = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        Widget opcao(String valor, IconData icon, String titulo, String descricao) => ListTile(
              leading: Icon(icon, color: cs.primary),
              title: Text(titulo),
              subtitle: Text(descricao),
              onTap: () => Navigator.of(ctx).pop(valor),
            );
        return AlertDialog(
          icon: const Icon(Icons.picture_as_pdf_rounded),
          title: Text(rows.length == 1 ? 'PDF do kit' : 'PDF de ${rows.length} kits'),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (rows.length != 1)
                  opcao('lista', Icons.format_list_bulleted_rounded, 'Lista por classificação',
                      'Nome e descrição dos kits, agrupados por classificação.'),
                opcao('totais', Icons.table_chart_outlined, 'Totais dos kits',
                    'Total de produtos, valor total embalagem, valor total do kit e valor de lista, preço praticado e lucro líquido do site (PIX e cartão).'),
                opcao('precos', Icons.delivery_dining_rounded, 'Preços dos kits',
                    'Valor total do kit e valor de lista, preço praticado e lucro líquido do site (PIX e cartão) e de cada delivery.'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
          ],
        );
      },
    );
    if (tipo == null || !mounted) return;
    final totais = tipo == 'totais';

    final session = context.read<AppSessionController>();
    final filtroId = _kitClassificacaoFiltroId;
    final filtroClassif = filtroId == null
        ? 'TODOS'
        : (_kitClassificacoes
                .where((c) => (c['classificacaokitid'] as num?)?.toInt() == filtroId)
                .map((c) => (c['nome'] ?? '').toString())
                .firstOrNull ??
            '#$filtroId');
    // Filtro de canais também vai no cabeçalho do PDF.
    final filtroCanal = kitCanaisVenda.where((o) => o.value == _kitCanalFiltro).map((o) => o.label).firstOrNull;
    final filtroNome = filtroCanal == null ? filtroClassif : '$filtroClassif · $filtroCanal';

    if (tipo == 'lista') {
      final kits = List<Map<String, dynamic>>.from(rows);
      final empresa = session.empresaLabel;
      await _showPdfPreview(
        titulo: 'Lista de kits',
        arquivo: 'kits_lista',
        build: (format) => KitListaPdfReport.build(
          format: format,
          empresa: empresa,
          filtroClassificacao: filtroNome,
          kits: kits,
        ),
      );
      return;
    }

    final imposto = _empresaSetupImpostoPct;
    final taxaMotoboy = _empresaSetupTaxaMotoboyPct;
    final taxaPix = _empresaSetupTaxaPixPct;
    final taxaCartao = _empresaSetupTaxaCartaoPct;
    final deliveries = List<_KitDelivery>.from(_kitDeliveries);
    final kits = List<Map<String, dynamic>>.from(rows);
    final empresa = session.empresaLabel;
    final precos = Map<int, Map<String, KitPrecoPraticado>>.from(_kitPrecos);

    Future<Uint8List> build(PdfPageFormat format) async {
      num? taxaAdmEmbalagem;
      // Custos para o lucro líquido; se falharem, ele sai como "-".
      var custos = const <int, VendasCusto>{};
      try {
        custos = await VendasReport.custoDosKits({
          for (final r in kits)
            if (r['kitid'] is num && (r['empresaid'] ?? session.empresaId) is num)
              (r['kitid'] as num).toInt(): ((r['empresaid'] ?? session.empresaId) as num).toInt(),
        });
      } catch (e) {
        debugPrint('KitPdf: custos para o lucro líquido falharam: $e');
      }
      final linhas = await Future.wait(kits.map((row) async {
        final kitId = row['kitid'];
        final empresaRaw = row['empresaid'];
        KitTotals? totals;
        if (kitId is num) {
          try {
            totals = await KitService().loadTotals(
              kitId.toInt(),
              empresaId: empresaRaw is num ? empresaRaw.toInt() : session.empresaId,
            );
          } catch (e) {
            debugPrint('KitPdf: loadTotals failed kitId=$kitId: $e');
          }
        }
        final total = totals?.totalKitComTaxa;
        taxaAdmEmbalagem ??= totals?.taxaAdmEmbalagemPct;
        num? praticado(int? deliveryId, KitFormaPagamento f) =>
            kitId is num ? (precos[kitId.toInt()] ?? const {})[kitPrecoChave(deliveryId, f)]?.valor : null;
        final classificacao = row['classificacao'];
        final soDelivery = kitSomenteDelivery(row);
        final custo = kitId is num ? custos[kitId.toInt()] : null;
        LucroLiquido? lucroSite(KitFormaPagamento f) => soDelivery
            ? null
            : custo?.lucroLiquido(praticado(null, f), [imposto, taxaMotoboy ?? 0, kitTaxaFormaPct(f, taxaPix, taxaCartao)]);
        return KitPdfLinha(
          nome: (row['nome'] ?? '').toString().trim(),
          classificacao: classificacao is Map ? classificacao['nome']?.toString() : null,
          inativo: (row['status'] ?? '').toString().trim().toUpperCase() == 'I',
          qtdeDoces: totals?.totalItens,
          totalProdutos: totals?.totalProdutos,
          totalEmbalagem: totals?.totalEmbalagensComTaxa,
          valorTotal: total,
          // Kit só delivery: sem valores no Site.
          valorListaSitePix: soDelivery ? null : calcularValorDeLista(total, [imposto, taxaMotoboy ?? 0, kitTaxaFormaPct(KitFormaPagamento.pix, taxaPix, taxaCartao)]),
          valorListaSiteCartao: soDelivery ? null : calcularValorDeLista(total, [imposto, taxaMotoboy ?? 0, kitTaxaFormaPct(KitFormaPagamento.cartao, taxaPix, taxaCartao)]),
          precoPraticadoSitePix: soDelivery ? null : praticado(null, KitFormaPagamento.pix),
          precoPraticadoSiteCartao: soDelivery ? null : praticado(null, KitFormaPagamento.cartao),
          lucroSitePix: lucroSite(KitFormaPagamento.pix),
          lucroSiteCartao: lucroSite(KitFormaPagamento.cartao),
          deliveries: [
            for (final d in deliveries)
              KitPdfDelivery(
                nome: d.nome,
                taxaPct: d.taxaPct,
                valorLista: calcularValorDeLista(total, [d.taxaPct, imposto]),
                precoPraticado: praticado(d.deliveryId, KitFormaPagamento.app),
                lucro: custo?.lucroLiquido(praticado(d.deliveryId, KitFormaPagamento.app), [d.taxaPct, imposto]),
              ),
          ],
        );
      }));
      if (totais) {
        return KitPdfReport.totais(
          format: format,
          empresa: empresa,
          filtroClassificacao: filtroNome,
          impostoPct: imposto,
          taxaMotoboyPct: taxaMotoboy,
          taxaPixPct: taxaPix,
          taxaCartaoPct: taxaCartao,
          taxaAdmEmbalagemPct: taxaAdmEmbalagem,
          linhas: linhas,
        );
      }
      return KitPdfReport.build(
        format: format,
        empresa: empresa,
        filtroClassificacao: filtroNome,
        impostoPct: imposto,
        taxaMotoboyPct: taxaMotoboy,
        taxaPixPct: taxaPix,
        taxaCartaoPct: taxaCartao,
        deliveries: [for (final d in deliveries) KitPdfDelivery(nome: d.nome, taxaPct: d.taxaPct)],
        linhas: linhas,
      );
    }

    await _showPdfPreview(
      titulo: totais ? 'Totais dos kits' : 'Relatório de kits',
      arquivo: totais ? 'kits_totais' : 'kits',
      build: build,
    );
  }

  /// Tipos de item (tabela interna, sem empresa) para o filtro da lista de itens.
  Future<List<Map<String, dynamic>>> _loadItemTipos() async {
    try {
      return await SupabaseService.select('tipoitem', select: 'tipoitemid,nome', orderBy: 'nome', ascending: true, limit: 200);
    } catch (e) {
      debugPrint('Load tipoitem (filtro item) failed: $e');
      return const [];
    }
  }

  /// Abre a pré-visualização do relatório PDF dos itens visíveis (filtros aplicados).
  Future<void> _openItemPdf(List<Map<String, dynamic>> rows) async {
    final session = context.read<AppSessionController>();
    final tipoId = _itemTipoFiltroId;
    final tipoNome = tipoId == null
        ? 'TODOS'
        : (_itemTipos
                .where((t) => (t['tipoitemid'] as num?)?.toInt() == tipoId)
                .map((t) => (t['nome'] ?? '').toString())
                .firstOrNull ??
            '#$tipoId');
    final itens = List<Map<String, dynamic>>.from(rows);
    final filtroNome = _itemSearchQuery.trim();
    final empresa = session.empresaLabel;
    // Item comprado: os dados de compra vêm das embalagens (uma linha por embalagem).
    final embalagens = await EmbalagemCompraService.ativasPorItem([
      for (final r in itens)
        if (r['itemid'] is num) (r['itemid'] as num).toInt(),
    ]);
    if (!mounted) return;
    await _showPdfPreview(
      titulo: 'Relatório de itens',
      arquivo: 'itens',
      build: (format) => ItemPdfReport.build(
        format: format,
        empresa: empresa,
        filtroTipo: tipoNome,
        filtroOrigem: _itemOrigemFiltro == null ? 'TODOS' : _itemOrigemLabels[_itemOrigemFiltro]!,
        filtroNome: filtroNome,
        itens: itens,
        embalagensPorItem: embalagens,
      ),
    );
  }

  /// Relatório PDF das receitas (custos totais, ingredientes e materiais).
  /// Da lista de Receitas: as receitas visíveis (filtro por nome aplicado);
  /// de dentro da receita (ingredientes/materiais): só ela.
  /// Acima desta quantidade de receitas, o PDF pede confirmação antes de gerar.
  static const int _receitaPdfLimiteSemAviso = 10;

  Future<void> _openReceitaPdf(List<int> receitaIds, {String filtroNome = '', String filtroEstoque = '', bool escolherTipo = false}) async {
    final empresa = context.read<AppSessionController>().empresaLabel;
    final ids = List<int>.from(receitaIds);

    // Botão PDF da lista: escolher entre a planilha (uma linha por receita) e o
    // relatório com ingredientes e materiais de cada receita.
    if (escolherTipo) {
      // 'lista' (nome e descrição), 'planilha' ou 'completo'.
      final tipo = await showDialog<String>(
        context: context,
        builder: (ctx) {
          final cs = Theme.of(ctx).colorScheme;
          Widget opcao(String valor, IconData icon, String titulo, String descricao) => ListTile(
                leading: Icon(icon, color: cs.primary),
                title: Text(titulo),
                subtitle: Text(descricao),
                onTap: () => Navigator.of(ctx).pop(valor),
              );
          return AlertDialog(
            icon: const Icon(Icons.picture_as_pdf_rounded),
            title: Text(ids.length == 1 ? 'PDF da receita' : 'PDF de ${ids.length} receitas'),
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ids.length != 1)
                    opcao('lista', Icons.format_list_bulleted_rounded, 'Lista de receitas',
                        'Nome e descrição das receitas, em ordem alfabética.'),
                  opcao('planilha', Icons.table_chart_outlined, 'Planilha de receitas',
                      'Uma linha por receita: rendimento, custos, situação e se controla estoque.'),
                  opcao('completo', Icons.list_alt_rounded, 'Relatório completo',
                      'Cada receita com seus ingredientes e materiais.'),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
            ],
          );
        },
      );
      if (tipo == null || !mounted) return;
      if (tipo == 'lista') {
        await _showPdfPreview(
          titulo: 'Lista de receitas',
          arquivo: 'receitas_lista',
          build: (format) async => ReceitaListaPdfReport.build(
            format: format,
            empresa: empresa,
            filtroNome: filtroNome,
            filtroEstoque: filtroEstoque,
            receitas: await ReceitaListaPdfReport.carregar(ids),
          ),
        );
        return;
      }
      if (tipo == 'planilha') {
        await _showPdfPreview(
          titulo: 'Planilha de receitas',
          arquivo: 'receitas_planilha',
          build: (format) async => ReceitaPdfReport.planilha(
            format: format,
            empresa: empresa,
            filtroNome: filtroNome,
            filtroEstoque: filtroEstoque,
            receitas: await ReceitaPdfReport.carregar(ids),
          ),
        );
        return;
      }
    }

    // Muitas receitas (lista sem filtro): confirmar antes, pois o PDF fica
    // longo (cerca de meia página por receita) e demora a montar.
    if (ids.length > _receitaPdfLimiteSemAviso) {
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.picture_as_pdf_rounded),
          title: Text('Gerar o PDF de ${ids.length} receitas?'),
          content: const Text(
            'O relatório vai trazer todas as receitas da lista, com cerca de meia página cada, '
            'e pode demorar alguns segundos para montar.\n\n'
            'Para uma receita só, use o filtro por nome ou o botão PDF do card da receita.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Gerar PDF')),
          ],
        ),
      );
      if (confirmar != true || !mounted) return;
    }
    await _showPdfPreview(
      titulo: ids.length == 1 ? 'Relatório da receita' : 'Relatório de receitas',
      arquivo: ids.length == 1 ? 'receita_${ids.first}' : 'receitas',
      build: (format) async => ReceitaPdfReport.build(
        format: format,
        empresa: empresa,
        filtroNome: filtroNome,
        filtroEstoque: filtroEstoque,
        receitas: await ReceitaPdfReport.carregar(ids),
      ),
    );
  }

  /// Receita: botão "Controlar estoque". Desligada: cria o item com o que a
  /// receita faz (ou liga a um já cadastrado). Ligada: desliga.
  Future<void> _alternarControleEstoque(Map<String, dynamic> row) async {
    final messenger = ScaffoldMessenger.of(context);
    void avisar(String texto) => messenger.showSnackBar(SnackBar(content: Text(texto)));
    if (_receitaItemLigado(row) != null) return _desligarReceitaItem(row);

    final receitaId = (row['receitaid'] as num?)?.toInt();
    final empresaId = (row['empresaid'] as num?)?.toInt() ?? context.read<AppSessionController>().empresaId;
    final nome = (row['nome'] ?? '').toString().trim();
    if (receitaId == null || empresaId == null || nome.isEmpty) return;
    final rendimento = parsePtBrNumber(row['qtdreceita']);
    final custo = parsePtBrNumber(row['custoreceita'] ?? row['_custo_total_receita']);
    if (rendimento == null || rendimento <= 0 || custo == null || custo <= 0) {
      return avisar('Para controlar o estoque, a receita precisa de rendimento (Qtd receita) e de custo: cadastre os ingredientes antes.');
    }

    // Item com o mesmo nome (sem diferenciar maiúsculas e acentos): ligar a ele
    // em vez de criar outro.
    Map<String, dynamic>? existente;
    // Só oferece ligar a outro item quando há algum produzido aqui e ainda sem receita.
    final bool haItemLivre;
    try {
      final itens = await SupabaseConfig.client.from('item').select('itemid,nome,origem,receitaid,unidade:unidadeid(unidade)').eq('empresaid', empresaId);
      final chave = semAcentoMinusculo(nome);
      existente = itens.where((r) => semAcentoMinusculo((r['nome'] ?? '').toString().trim()) == chave).firstOrNull;
      haItemLivre = itens.any((r) => r['origem'] == 'P' && r['receitaid'] == null);
    } catch (e) {
      debugPrint('Controlar estoque: checagem de nome falhou: $e');
      return avisar('Não foi possível consultar os itens. Tente de novo.');
    }
    if (!mounted) return;
    final nomeExistente = (existente?['nome'] ?? '').toString().trim();
    if (existente?['receitaid'] != null) {
      return avisar('Já existe um item chamado "$nomeExistente", feito por outra receita. Renomeie a receita ou o item.');
    }
    final unidade = _rel(row['unidade'], 'unidade') ?? '';
    final unidadeItem = existente == null ? null : _rel(existente['unidade'], 'unidade');

    // true = criar (ou ligar ao de mesmo nome); false = escolher outro item.
    final escolha = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final t = Theme.of(ctx);
        return AlertDialog(
          icon: const Icon(Icons.inventory_2_rounded),
          title: const Text('Controlar estoque'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(nome, style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.primary)),
                  const SizedBox(height: AppSpacing.md),
                  Text('O que esta receita faz passa a ter saldo${unidade.isEmpty ? '' : ' em $unidade'} no Estoque de Produção.'),
                  const SizedBox(height: AppSpacing.sm),
                  const Text('Ao produzir um produto que usa a receita, sai o que já está pronto, e não os ingredientes.'),
                  if (existente != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text('Já existe um item chamado "$nomeExistente". A receita será ligada a ele.'),
                    if (unidadeItem != _rel(row['unidade'], 'unidade')) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Atenção: a unidade do item muda de "${unidadeItem ?? '-'}" para "$unidade". '
                        'Confira as quantidades nas receitas que usam este item.',
                        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error),
                      ),
                    ],
                  ] else if (haItemLivre) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Ligar a um item existente'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(existente == null ? 'Controlar estoque' : 'Ligar')),
          ],
        );
      },
    );
    if (escolha == null || !mounted) return;
    if (!escolha) return _escolherItemParaLigar(row);
    if (existente != null) return _ligarItem(row, (existente['itemid'] as num).toInt(), nomeExistente);

    // Custo, unidade e rendimento são gravados pelo banco a partir da receita
    // (gatilho trg_item_da_receita), que também cria a linha de estoque.
    final descricao = (row['descricao'] ?? '').toString().trim();
    try {
      await SupabaseConfig.client.from('item').insert({
        'empresaid': empresaId,
        'receitaid': receitaId,
        'nome': nome,
        'origem': 'P',
        // Pode entrar em outras receitas: tipo Ingredientes.
        'tipoitemid': 1,
        'unidadeid': row['unidadeid'],
        'qtdecompradaitem': rendimento,
        // Obrigatória e sem valor padrão no banco.
        'dataatualizacao': DateTime.now().toIso8601String(),
        if (descricao.isNotEmpty) 'obs': descricao,
      });
      if (!mounted) return;
      _marcarRegistroEditado(row);
      await _reloadSilently();
      avisar('"$nome" agora tem estoque próprio. Já pode ser produzida em Produção.');
    } catch (e) {
      debugPrint('Controlar estoque: criar item falhou: $e');
      avisar(_mensagemErroLigacao(e, 'Não foi possível controlar o estoque desta receita.'));
    } finally {
      _aoVoltarDaEdicao();
    }
  }

  /// Receita: escolher um item "Produzido pela empresa" ainda sem receita para ligar.
  Future<void> _escolherItemParaLigar(Map<String, dynamic> row) async {
    final session = context.read<AppSessionController>();
    final empresaRaw = row['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : session.empresaId;
    final messenger = ScaffoldMessenger.of(context);
    List<Map<String, dynamic>> itens;
    try {
      var q = SupabaseConfig.client
          .from('item')
          .select('itemid,nome,unidade:unidadeid(unidade)')
          .eq('origem', 'P')
          .isFilter('receitaid', null);
      if (empresaId != null) q = q.eq('empresaid', empresaId);
      itens = await q.order('nome', ascending: true);
    } catch (e) {
      debugPrint('Itens para ligar à receita: falhou: $e');
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível carregar os itens.')));
      return;
    }
    if (!mounted) return;
    if (itens.isEmpty) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Não há item "Produzido pela empresa" sem receita ligada. Clique em "Controlar estoque" para criar um.'),
      ));
      return;
    }

    final nomeReceita = (row['nome'] ?? '').toString().trim();
    final unidadeReceita = _rel(row['unidade'], 'unidade');
    int? escolhido;
    final confirmado = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final item = itens.where((r) => (r['itemid'] as num?)?.toInt() == escolhido).firstOrNull;
          final unidadeItem = item == null ? null : _rel(item['unidade'], 'unidade');
          final mudaUnidade = item != null && unidadeReceita != null && unidadeItem != unidadeReceita;
          return AlertDialog(
            icon: const Icon(Icons.link_rounded),
            title: const Text('Ligar a item existente'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Receita: $nomeReceita'),
                  const SizedBox(height: AppSpacing.md),
                  SearchableSelectField<int>(
                    value: escolhido,
                    decoration: const InputDecoration(labelText: 'Item produzido pela empresa'),
                    options: [
                      for (final r in itens)
                        if (r['itemid'] is num)
                          SearchableOption<int>(
                            value: (r['itemid'] as num).toInt(),
                            label: [
                              (r['nome'] ?? '').toString().trim(),
                              if (_rel(r['unidade'], 'unidade') case final u?) '($u)',
                            ].join(' '),
                          ),
                    ],
                    onChanged: (v) => setLocal(() => escolhido = v),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'O custo, a unidade e o rendimento do item passam a vir da receita.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  if (mudaUnidade) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Atenção: a unidade do item muda de "${unidadeItem ?? '-'}" para "$unidadeReceita". '
                      'Confira as quantidades nas receitas que usam este item.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
              FilledButton(onPressed: escolhido == null ? null : () => Navigator.of(ctx).pop(true), child: const Text('Ligar')),
            ],
          );
        },
      ),
    );
    if (confirmado != true || escolhido == null || !mounted) return;
    final nomeItem = (itens.firstWhere((r) => (r['itemid'] as num?)?.toInt() == escolhido)['nome'] ?? '').toString().trim();
    await _ligarItem(row, escolhido!, nomeItem);
  }

  /// Grava a ligação item → receita. O banco atualiza custo/unidade do item,
  /// marca `receita.virouitem` e recusa ciclos (mensagem BK001).
  Future<void> _ligarItem(Map<String, dynamic> row, int itemId, String nomeItem) async {
    final receitaId = (row['receitaid'] as num?)?.toInt();
    if (receitaId == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await SupabaseConfig.client.from('item').update({'receitaid': receitaId}).eq('itemid', itemId);
      if (!mounted) return;
      _marcarRegistroEditado(row);
      await _reloadSilently();
      messenger.showSnackBar(SnackBar(content: Text('Item "$nomeItem" ligado à receita "${(row['nome'] ?? '').toString().trim()}", que agora tem estoque próprio.')));
    } catch (e) {
      debugPrint('Ligar item à receita falhou: $e');
      messenger.showSnackBar(SnackBar(content: Text(_mensagemErroLigacao(e, 'Não foi possível ligar o item à receita.'))));
    } finally {
      _aoVoltarDaEdicao();
    }
  }

  /// Botão PDF do card da receita: escolher entre o relatório da receita
  /// (ingredientes e materiais) e os produtos que usam a receita.
  Future<void> _openReceitaCardPdf(Map<String, dynamic> row) async {
    final receitaId = (row['receitaid'] as num).toInt();
    final produtos = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        Widget opcao(bool valor, IconData icon, String titulo, String descricao) => ListTile(
              leading: Icon(icon, color: cs.primary),
              title: Text(titulo),
              subtitle: Text(descricao),
              onTap: () => Navigator.of(ctx).pop(valor),
            );
        return AlertDialog(
          icon: const Icon(Icons.picture_as_pdf_rounded),
          title: const Text('PDF da receita'),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                opcao(false, Icons.list_alt_rounded, 'Relatório da receita', 'Ingredientes, materiais e custos da receita.'),
                opcao(true, Icons.local_offer_rounded, 'Produtos que usam a receita',
                    'Em quais produtos a receita é usada e a quantidade em cada um.'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
          ],
        );
      },
    );
    if (produtos == null || !mounted) return;
    if (!produtos) return _openReceitaPdf([receitaId]);

    final session = context.read<AppSessionController>();
    final empresaRaw = row['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : session.empresaId;
    await _showPdfPreview(
      titulo: 'Uso da receita nos produtos',
      arquivo: 'receita_${receitaId}_produtos',
      build: (format) async => ReceitaUsoPdfReport.build(
        format: format,
        empresa: session.empresaLabel,
        dados: await ReceitaUsoPdfReport.carregar(receitaId, empresaId: empresaId),
      ),
    );
  }

  /// Item: PDF com as receitas em que o item é usado (ingrediente ou material
  /// de preparo) e a quantidade usada em cada uma.
  Future<void> _openItemUsoPdf(Map<String, dynamic> row) async {
    final session = context.read<AppSessionController>();
    final empresa = session.empresaLabel;
    final itemId = (row['itemid'] as num).toInt();
    final empresaRaw = row['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : session.empresaId;
    String? rel(Object? related, String field) {
      final v = related is Map ? related[field]?.toString().trim() : null;
      return (v == null || v.isEmpty || v == 'null') ? null : v;
    }

    final nome = (row['nome'] ?? '').toString().trim();
    await _showPdfPreview(
      titulo: 'Uso do item nas receitas',
      arquivo: 'item_${itemId}_receitas',
      build: (format) async {
        final (ingredientes, materiais) = await ItemUsoPdfReport.carregar(itemId, empresaId: empresaId);
        return ItemUsoPdfReport.build(
          format: format,
          empresa: empresa,
          item: nome.isEmpty ? 'Item #$itemId' : nome,
          tipo: rel(row['tipoitem'], 'nome'),
          unidade: rel(row['unidade'], 'unidade'),
          custoUnitario: parsePtBrNumber(row['custounitario']),
          ingredientes: ingredientes,
          materiais: materiais,
        );
      },
    );
  }

  /// PDF dos produtos visíveis (filtros de nome e categoria aplicados):
  /// pergunta se é a Ficha do produto ou a Ficha completa.
  Future<void> _openProdutoPdf(List<Map<String, dynamic>> rows) async {
    final empresa = context.read<AppSessionController>().empresaLabel;
    final categoriaId = _produtoCategoriaFiltroId;
    final categoriaNome = categoriaId == null
        ? ''
        : (_rows
                .where((r) => (r['categoriaid'] as num?)?.toInt() == categoriaId)
                .map((r) => r['categoria'])
                .whereType<Map>()
                .map((c) => (c['nome'] ?? '').toString())
                .firstOrNull ??
            '#$categoriaId');
    await abrirPdfProdutos(
      context,
      produtoIds: [for (final r in rows) (r['produtoid'] as num?)?.toInt()].whereType<int>().toList(),
      empresa: empresa,
      filtroNome: _produtoSearchQuery,
      filtroCategoria: categoriaNome,
    );
  }

  /// Tela cheia com a pré-visualização do PDF e os botões Imprimir e Salvar.
  Future<void> _showPdfPreview({
    required String titulo,
    required String arquivo,
    required Future<Uint8List> Function(PdfPageFormat format) build,
  }) async {
    await showPdfPreviewDialog(context, titulo: titulo, arquivo: arquivo, build: build);
  }

  /// Classificações de kit da empresa (para o filtro da lista de kits).
  Future<List<Map<String, dynamic>>> _loadKitClassificacoes(int empresaId) async {
    try {
      return await SupabaseService.select(
        'classificacaokit',
        select: 'classificacaokitid,nome',
        filters: {'empresaid': empresaId},
        orderBy: 'nome',
        ascending: true,
        limit: 500,
      );
    } catch (e) {
      debugPrint('Load classificacaokit (filtro kit) failed: $e');
      return const [];
    }
  }

  /// Deliveries com associação ativa (empresadelivery.status = 'A') para a empresa.
  Future<List<_KitDelivery>> _loadKitDeliveries(int empresaId) async {
    try {
      final rows = await SupabaseService.select(
        'empresadelivery',
        select: 'deliveryid,taxadelivery, delivery:deliveryid(nome)',
        filters: {'empresaid': empresaId, 'status': 'A'},
        limit: 100,
      );
      final list = <_KitDelivery>[
        for (final r in rows)
          _KitDelivery(
            deliveryId: r['deliveryid'] is num ? (r['deliveryid'] as num).toInt() : null,
            nome: ((r['delivery'] is Map ? (r['delivery'] as Map)['nome'] : null) ?? 'Delivery #${r['deliveryid']}').toString().trim(),
            taxaPct: parsePtBrNumber(r['taxadelivery']),
          ),
      ]..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      return list;
    } catch (e) {
      debugPrint('Load empresadelivery (kit) failed: $e');
      return const [];
    }
  }

  /// Imposto e taxas (motoboy, PIX, cartão) da empresa logada, exibidos no cabeçalho da lista de kits.
  Future<Map<String, dynamic>?> _loadEmpresaSetupKitHeader(int empresaId) async {
    try {
      return await SupabaseService.selectSingle('empresasetup', select: 'imposto,taxamotoboy,taxapix,taxacartaocredito', filters: {'empresaid': empresaId});
    } catch (e) {
      debugPrint('Load empresasetup (imposto/taxamotoboy) failed: $e');
      return null;
    }
  }

  String _preferredOrderColumn(CadastroDefinition def) {
    final candidates = <String>{
      'nome',
      'nomefantasia',
      'razaosocial',
      'unidade',
      ...def.displayColumns,
    };
    for (final c in candidates) {
      if (c == def.idColumn) continue;
      if (def.fields.any((f) => f.column == c) || def.displayColumns.contains(c)) return c;
    }
    return def.idColumn;
  }

  String? _formatPtBrCurrencyWithThousands(Object? value) {
    if (value == null) return null;
    final n = value is num ? value : num.tryParse(value.toString());
    if (n == null) return value.toString();
    final negative = n < 0;
    final fixed = n.abs().toStringAsFixed(2); // "1234.56"
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : '00';

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = '$intPart,$decPart';
    return negative ? '-$out' : out;
  }

  String _rowTitle(CadastroDefinition def, Map<String, dynamic> row) {
    final raw = _rowTitleRaw(def, row);
    return raw.toLowerCase();
  }

  String _rowTitleRaw(CadastroDefinition def, Map<String, dynamic> row) {
    if (def.keyName == 'usuario') {
      final nome = row['nome']?.toString().trim();
      final sobrenome = row['sobrenome']?.toString().trim();
      final full = [if (nome != null && nome.isNotEmpty) nome, if (sobrenome != null && sobrenome.isNotEmpty) sobrenome].join(' ');
      if (full.isNotEmpty) return full;
    }

    if (def.keyName == 'ingrediente' || def.keyName == 'material') {
      final item = row['item'];
      if (item is Map) {
        final nome = item['nome']?.toString().trim();
        if (nome != null && nome.isNotEmpty) return nome;
      }
    }

    for (final c in def.displayColumns) {
      if (c == def.idColumn) continue;
      final v = row[c];
      if (v == null) continue;
      final t = v.toString().trim();
      if (t.isEmpty) continue;
      return t;
    }
    return 'zzzz';
  }

  /// A ajuda conta como formulário aberto: ao fechar, o foco volta para a lista
  /// e, sem isso, a Receita recarregaria e apagaria o filtro.
  Future<void> _abrirAjuda(Future<void> Function() mostrar) async {
    _formulariosAbertos++;
    try {
      await mostrar();
    } finally {
      _formulariosAbertos--;
    }
  }

  Future<void> _openCreate() async {
    // Permission: Empresa is created only by Super Admin (tipo 'A').
    if (widget.definition.keyName == 'empresa') {
      final session = context.read<AppSessionController>();
      if (!session.isSuperAdmin) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Somente o Administrador Plataforma pode cadastrar uma empresa.')));
        return;
      }
    }

    final isKit = widget.definition.keyName == 'kit';
    final isFornecedor = widget.definition.keyName == 'fornecedor';
    final isDespesaVariavel = widget.definition.keyName == 'despesavariavel';
    final forced = <String, dynamic>{...?widget.createForcedValues};
    final hidden = <String>{...widget.createHiddenColumns};
    final readOnly = <String>{...widget.createReadOnlyColumns};

    if (isKit) {
      forced['status'] = 'A';
      // Na criação, status deve ser carregado automaticamente como Ativo.
      hidden.add('status');
      readOnly.add('status');
    }

    if (isFornecedor) {
      forced['status'] = 'A';
      hidden.add('status');
      readOnly.add('status');
    }

    if (isDespesaVariavel) {
      // Regra: sempre salvar como Ativo.
      forced['status'] = 'A';
      hidden.add('status');
      readOnly.add('status');
    }

    _formulariosAbertos++;
    try {
      await _criarRegistro(forced: forced, hidden: hidden, readOnly: readOnly);
    } finally {
      _formulariosAbertos--;
    }
  }

  Future<void> _criarRegistro({
    required Map<String, dynamic> forced,
    required Set<String> hidden,
    required Set<String> readOnly,
  }) async {
    // Cliente: inclusão na tela própria (dados + endereços de entrega).
    if (widget.definition.keyName == 'cliente') {
      await context.push('/cadastros/cliente/novo');
      if (mounted) await _reloadSilently();
      return;
    }
    final result = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: widget.definition,
        forcedValues: forced,
        hiddenColumns: hidden,
        readOnlyColumns: readOnly,
      ),
    );
    if (result == null) return;
    // Registro recém-criado: fica em destaque (como na edição) e, de volta à
    // lista, ela rola até ele se não estiver visível.
    if (result is Map<String, dynamic> && result[widget.definition.idColumn] != null && mounted) {
      _marcarRegistroEditado(result);
    }
    try {
      await _reloadSilently();
      // Novo registro fora do filtro da tela: limpa os filtros para exibi-lo.
      if (result is Map<String, dynamic>) _limparFiltrosSeEscondem(result[widget.definition.idColumn]);

      // For Produto, after creating we usually want to jump straight into the cascade editor.
      if (widget.definition.keyName == 'produto' && result is Map<String, dynamic>) {
        final id = result[widget.definition.idColumn];
        if (id is num) {
          if (!mounted) return;
          // As telas de cadastro ficam no navegador do menu lateral (ShellRoute), que o
          // RouteObserver não acompanha: por isso recarregamos explicitamente ao voltar.
          await context.push('/cadastros/produto/$id');
          if (mounted) await _reloadSilently();
        }
      }

      if (widget.definition.keyName == 'kit' && result is Map<String, dynamic>) {
        final id = result[widget.definition.idColumn];
        if (id is num) {
          if (!mounted) return;
          // As telas de cadastro ficam no navegador do menu lateral (ShellRoute), que o
          // RouteObserver não acompanha: por isso recarregamos explicitamente ao voltar.
          await context.push('/cadastros/kit/$id');
          if (mounted) await _reloadSilently();
        }
      }

      // Item comprado novo: abre já em edição, onde ficam as Embalagens de compra
      // (fornecedor, marca, tamanho), os Custos e os Apelidos.
      if (widget.definition.keyName == 'item' && result is Map<String, dynamic>) {
        final id = result[widget.definition.idColumn];
        final comprado = (result['origem'] ?? 'C').toString().trim().toUpperCase() != 'P';
        if (id is num && comprado && mounted) {
          final row = _rows.where((r) => r[widget.definition.idColumn] == id).firstOrNull ?? result;
          _formulariosAbertos++;
          try {
            await _openEditInner(row);
          } finally {
            _formulariosAbertos--;
          }
        }
      }
    } finally {
      _aoVoltarDaEdicao();
    }
  }

  Future<void> _openCreateForEmpresaDelivery({required int empresaId}) async {
    if (widget.definition.keyName != 'empresadelivery') return;
    final forced = <String, dynamic>{...?widget.createForcedValues, 'empresaid': empresaId};
    final hidden = <String>{...widget.createHiddenColumns};
    final readOnly = <String>{...widget.createReadOnlyColumns, 'empresaid'};

    final result = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(definition: widget.definition, forcedValues: forced, hiddenColumns: hidden, readOnlyColumns: readOnly),
    );
    if (result == null) return;
    await _reloadSilently();
  }

  Future<void> _openEdit(Map<String, dynamic> row) async {
    try {
      await _openEditInner(row);
    } finally {
      _aoVoltarDaEdicao();
    }
  }

  Future<void> _openEditInner(Map<String, dynamic> row) async {
    // Permission safety: when editing users, admin da empresa (E) can only edit same empresa.
    if (widget.definition.keyName == 'usuario') {
      final session = context.read<AppSessionController>();
      if (!session.isSuperAdmin && session.empresaId != null) {
        final rowEmpresaId = row['empresaid'];
        final rowEmpresaNum = rowEmpresaId is num ? rowEmpresaId.toInt() : int.tryParse(rowEmpresaId?.toString() ?? '');
        if (rowEmpresaNum != null && rowEmpresaNum != session.empresaId) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sem permissão para editar usuário de outra empresa.')));
          return;
        }
      }
    }
    // Ao voltar (salvando ou cancelando), o registro fica em destaque.
    _marcarRegistroEditado(row);
    if (widget.definition.keyName == 'produto') {
      final id = row[widget.definition.idColumn];
      if (id is num) {
        // Recarrega a lista ao voltar da tela de edição (descrição, classificação, itens...).
        await context.push('/cadastros/produto/$id');
        if (mounted) await _reloadSilently();
        return;
      }
    }

    if (widget.definition.keyName == 'kit') {
      final id = row[widget.definition.idColumn];
      if (id is num) {
        // Recarrega a lista ao voltar da tela de edição (descrição, classificação, itens...).
        await context.push('/cadastros/kit/$id');
        if (mounted) await _reloadSilently();
        return;
      }
    }

    if (widget.definition.keyName == 'cliente') {
      final id = row[widget.definition.idColumn];
      if (id is num) {
        // Dados e endereços de entrega na tela própria do cliente.
        await context.push('/cadastros/cliente/$id');
        if (mounted) await _reloadSilently();
        return;
      }
    }

    final isDespesaVariavel = widget.definition.keyName == 'despesavariavel';

    // Item feito por uma receita: custo, unidade e rendimento vêm da receita.
    final itemDaReceita = widget.definition.keyName == 'item' && row['receitaid'] != null;
    final receitaDoItem = itemDaReceita ? (_rel(row['receitaorigem'], 'nome') ?? 'ligada') : null;

    // Receita: dados antes da edição, para tratar o item ligado na volta.
    final receitaAntes = widget.definition.keyName == 'receita'
        ? (nome: (row['nome'] ?? '').toString().trim(), status: (row['status'] ?? '').toString().trim().toUpperCase())
        : null;

    _formulariosAbertos++;
    try {
      final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: widget.definition,
        initialRow: row,
        // Na edição da Despesa Variável, o usuário precisa enxergar e poder ajustar o status.
        // Na criação, o status é forçado para 'A' e oculto em _openCreate().
        forcedValues: null,
        hiddenColumns: const {},
        // Para Despesa Variável, permitir editar o valor mensal manualmente se necessário.
        // (O app ainda tenta sugerir/recalcular automaticamente quando possível.)
        readOnlyColumns: itemDaReceita ? _itemColunasDaReceita : const {},
        aviso: itemDaReceita
            ? 'Item feito pela receita "$receitaDoItem". Custo, unidade e rendimento vêm da receita e são atualizados sozinhos.'
            : null,
      ),
    );
      if (updated == true) {
        await _reloadSilently();
        if (receitaAntes != null && mounted) await _aposEditarReceita(row, receitaAntes);
      }
    } finally {
      _formulariosAbertos--;
    }
  }

  /// Receita: o que ela faz tem estoque próprio (há um item ligado a ela).
  static bool _receitaControlaEstoque(Map<String, dynamic> row) => _receitaItemLigado(row) != null;

  /// Campos do item que vêm da receita quando o item é feito por ela
  /// (o banco grava esses valores; no formulário ficam travados).
  static const Set<String> _itemColunasDaReceita = {
    'origem',
    'unidadeid',
    'compraunidadeid',
    'conteudounidadeid',
    'qtdembalagem',
    'qtditemporembalagem',
    'conteudoitem',
    'qtdecomprada',
    'fatorconversao',
    'valorcompra',
    'custounitario',
  };

  /// Campo de uma relação embutida (objeto, ou lista com um objeto).
  static String? _rel(Object? rel, String campo) {
    final m = rel is List ? (rel.isEmpty ? null : rel.first) : rel;
    if (m is! Map) return null;
    final v = (m[campo] ?? '').toString().trim();
    return v.isEmpty ? null : v;
  }

  /// Receita: item ligado (itemid e nome), ou null.
  static ({int id, String nome})? _receitaItemLigado(Map<String, dynamic> row) {
    final rel = row['itemligado'];
    final m = rel is List ? (rel.isEmpty ? null : rel.first) : rel;
    if (m is! Map || m['itemid'] is! num) return null;
    return (id: (m['itemid'] as num).toInt(), nome: (m['nome'] ?? '').toString().trim());
  }

  /// Mensagem de erro do banco para a ligação receita ↔ item (BK001 já vem em português).
  static String _mensagemErroLigacao(Object e, String padrao) {
    if (e is PostgrestException) {
      if (e.code == 'BK001') return e.message;
      if (e.code == '23505' && e.message.contains('uk_item_receitaid')) return 'Esta receita já tem um item ligado.';
    }
    return padrao;
  }

  /// Receita: em quantas receitas o item é usado (ingredientes e materiais).
  Future<int> _contarReceitasQueUsamItem(int itemId) async {
    final res = await Future.wait([
      SupabaseConfig.client.from('ingrediente').select('receitaid').eq('itemid', itemId),
      SupabaseConfig.client.from('material').select('receitaid').eq('itemid', itemId),
    ]);
    return {for (final lista in res) for (final r in lista) r['receitaid']}.length;
  }

  /// Por que a receita não pode deixar de controlar o estoque agora (null = pode).
  Future<String?> _impedeDesligarEstoque(int itemId, String unidade) async {
    final db = SupabaseConfig.client;
    final estoque = await db.from('estoque').select('estoqueid').eq('itemid', itemId).maybeSingle();
    if (estoque == null) return null;
    final estoqueId = estoque['estoqueid'] as Object;
    final lotes = await db.from('estoquelote').select('saldo').eq('estoqueid', estoqueId).gt('saldo', 0);
    final saldo = lotes.fold<num>(0, (s, l) => s + (parsePtBrNumber(l['saldo']) ?? 0));
    if (saldo > 0) {
      return 'Ainda há ${formatarQuantidade(saldo)} $unidade no Estoque de Produção. Use, lance a perda ou faça uma contagem com zero antes de desligar.';
    }
    final registradas = await db.from('producao').select('producaoid').eq('estoqueid', estoqueId).eq('status', 'R');
    if (registradas.isNotEmpty) {
      return 'Há produção registrada desta receita (nº ${registradas.map((p) => p['producaoid']).join(', ')}). Marque como produzida ou cancele antes de desligar.';
    }
    return null;
  }

  /// Por que o item ligado precisa continuar no cadastro ao desligar o controle;
  /// null quando nunca foi usado e pode ser excluído. Na dúvida, o item fica.
  Future<String?> _motivoManterItem(int itemId) async {
    final db = SupabaseConfig.client;
    try {
      for (final tabela in const ['ingrediente', 'material']) {
        final usos = await db.from(tabela).select('receita:receitaid(nome)').eq('itemid', itemId).limit(1);
        if (usos.isNotEmpty) return 'está na receita "${_rel(usos.first['receita'], 'nome') ?? '?'}"';
      }
      final estoque = await db.from('estoque').select('estoqueid').eq('itemid', itemId).maybeSingle();
      if (estoque != null) {
        final estoqueId = estoque['estoqueid'] as Object;
        // Produção cancelada também conta: o banco não deixa excluir o estoque dela.
        final lotes = await db.from('estoquelote').select('estoqueloteid').eq('estoqueid', estoqueId).limit(1);
        final producoes = await db.from('producao').select('producaoid').eq('estoqueid', estoqueId).limit(1);
        if (lotes.isNotEmpty || producoes.isNotEmpty) return 'tem histórico no Estoque de Produção';
      }
      final embalagens = await db.from('embalagemcompra').select('itemid').eq('itemid', itemId).limit(1);
      if (embalagens.isNotEmpty) return 'tem embalagens de compra';
    } catch (e) {
      debugPrint('Conferir uso do item $itemId falhou: $e');
      return 'não foi possível conferir se está em uso';
    }
    final decisao = await FkDeleteGuard.checkBeforeDelete(keyName: 'item', table: 'item', id: itemId);
    return switch (decisao.type) {
      FkDeleteDecisionType.allowed => null,
      FkDeleteDecisionType.blocked => 'está em uso em outro cadastro (${decisao.block!.reference.referencingTitle})',
      FkDeleteDecisionType.unknown => 'não foi possível conferir se está em uso',
    };
  }

  /// Exclui o item que nunca foi usado. Devolve false se o banco recusou.
  /// Os arquivos das fotos só saem depois que o item foi mesmo excluído.
  Future<bool> _excluirItemSemUso(int itemId, List<CatalogoImagem> fotos) async {
    try {
      final excluidos = await SupabaseConfig.client.from('item').delete().eq('itemid', itemId).select('itemid');
      if (excluidos.isEmpty) return false;
    } catch (e) {
      debugPrint('Excluir item $itemId ao desligar o controle falhou: $e');
      return false;
    }
    for (final foto in fotos) {
      try {
        await CatalogoImagemService.item.excluir(foto);
      } catch (e) {
        debugPrint('Excluir foto do item $itemId falhou: $e');
      }
    }
    return true;
  }

  /// Receita que controla estoque: desligar. O item sai do cadastro se nunca foi
  /// usado; senão continua, com o último custo.
  /// Com saldo não desliga: o que está pronto ficaria parado, porque o produto
  /// voltaria a baixar os ingredientes.
  Future<void> _desligarReceitaItem(Map<String, dynamic> row) async {
    final item = _receitaItemLigado(row);
    if (item == null) return;
    final nome = (row['nome'] ?? '').toString().trim();
    final String? impedimento;
    String? manter;
    var fotos = const <CatalogoImagem>[];
    var apelidos = 0;
    try {
      impedimento = await _impedeDesligarEstoque(item.id, _rel(row['unidade'], 'unidade') ?? '');
      if (impedimento == null) manter = await _motivoManterItem(item.id);
      if (impedimento == null && manter == null) {
        fotos = await CatalogoImagemService.item.listar(item.id);
        apelidos = (await ItemApelidoService.listar(item.id)).length;
      }
    } catch (e) {
      debugPrint('Conferir estoque da receita falhou: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível conferir o estoque. Tente de novo.')));
      return;
    }
    if (!mounted) return;
    if (impedimento != null) {
      final motivo = impedimento;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.inventory_2_rounded),
          title: const Text('O estoque ainda está em uso'),
          content: Text('$nome\n\n$motivo'),
          actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
        ),
      );
      return;
    }
    final excluir = manter == null;
    final junto = [
      if (fotos.isNotEmpty) fotos.length == 1 ? '1 foto' : '${fotos.length} fotos',
      if (apelidos > 0) apelidos == 1 ? '1 apelido' : '$apelidos apelidos',
    ].join(' e ');
    final extras = junto.isEmpty ? '' : ' Também serão excluídos dele: $junto.';
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.link_off_rounded),
        title: const Text('Parar de controlar o estoque?'),
        content: Text(
          'A receita "$nome" deixa de ter estoque próprio. Ao produzir um produto que usa a receita, voltam a sair os ingredientes.\n\n'
          '${excluir ? 'O item "${item.nome}" será excluído do cadastro, porque nunca foi usado.$extras' : 'O item "${item.nome}" continua no cadastro, porque $manter. O custo dele não acompanha mais a receita e passa a ser editado no item.'}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(excluir ? 'Desligar e excluir o item' : 'Desligar')),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      // O banco desmarca `receita.virouitem` ao desligar ou excluir.
      final excluido = excluir && await _excluirItemSemUso(item.id, fotos);
      if (!excluido) {
        await SupabaseConfig.client.from('item').update({'receitaid': null}).eq('itemid', item.id);
      }
      if (!mounted) return;
      _marcarRegistroEditado(row);
      await _reloadSilently();
      messenger.showSnackBar(SnackBar(
        content: Text(
          'A receita "$nome" não controla mais estoque.'
          '${excluido ? ' O item foi excluído.' : excluir ? ' Não foi possível excluir o item, e ele continua no cadastro.' : ''}',
        ),
      ));
    } catch (e) {
      debugPrint('Desligar item da receita falhou: $e');
      messenger.showSnackBar(SnackBar(content: Text(_mensagemErroLigacao(e, 'Não foi possível desligar o controle de estoque.'))));
    } finally {
      _aoVoltarDaEdicao();
    }
  }

  /// Depois de editar uma receita com item ligado: oferecer renomear o item e
  /// avisar quando a receita foi inativada.
  Future<void> _aposEditarReceita(Map<String, dynamic> antiga, ({String nome, String status}) antes) async {
    final id = antiga['receitaid'];
    final row = _rows.where((r) => r['receitaid'] == id).firstOrNull;
    if (row == null) return;
    final item = _receitaItemLigado(row);
    if (item == null) return;
    final nome = (row['nome'] ?? '').toString().trim();
    final status = (row['status'] ?? '').toString().trim().toUpperCase();

    if (nome.isNotEmpty && nome != antes.nome && nome != item.nome) {
      final renomear = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.drive_file_rename_outline_rounded),
          title: const Text('Renomear o item também?'),
          content: Text('A receita agora se chama "$nome". O item ligado se chama "${item.nome}". Renomear o item para "$nome"?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Manter')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Renomear')),
          ],
        ),
      );
      if (!mounted) return;
      if (renomear == true) {
        final messenger = ScaffoldMessenger.of(context);
        try {
          await SupabaseConfig.client.from('item').update({'nome': nome}).eq('itemid', item.id);
          if (!mounted) return;
          await _reloadSilently();
          messenger.showSnackBar(SnackBar(content: Text('Item renomeado para "$nome".')));
        } catch (e) {
          debugPrint('Renomear item da receita falhou: $e');
          final dup = e is PostgrestException && e.code == '23505';
          messenger.showSnackBar(SnackBar(
            content: Text(dup ? 'Já existe um item chamado "$nome". O item não foi renomeado.' : 'Não foi possível renomear o item.'),
          ));
        }
      }
    }

    if (!mounted) return;
    if (status == 'I' && antes.status != 'I') {
      var usos = 0;
      try {
        usos = await _contarReceitasQueUsamItem(item.id);
      } catch (e) {
        debugPrint('Contar receitas que usam o item falhou: $e');
      }
      if (!mounted || usos == 0) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.info_outline_rounded),
          title: const Text('Receita inativada'),
          content: Text(
            'O item "${item.nome}", feito por esta receita, é usado em $usos receita(s). '
            'Ele continua ligado e com o custo desta receita.',
          ),
          actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
        ),
      );
    }
  }

  /// Copia a receita para uma nova (dados, ingredientes e materiais), pedindo
  /// o nome da nova. Depois a nova receita fica em destaque na lista.
  Future<void> _copiarReceita(Map<String, dynamic> row) async {
    final receitaId = (row['receitaid'] as num?)?.toInt();
    if (receitaId == null) return;
    final nomeOriginal = (row['nome'] ?? '').toString().trim();
    final empresaId = row['empresaid'];
    String chave(Object? v) => (v ?? '').toString().trim().toLowerCase();
    final nomesExistentes = {
      for (final r in _rows)
        if (r['empresaid'] == empresaId) chave(r['nome']),
    };

    final escolha = await showDialog<({String nome, List<int> escolhas})>(
      context: context,
      builder: (ctx) => _CopiarRegistroDialog(
        titulo: 'Copiar receita',
        descricao: 'Será criada uma nova receita com os mesmos dados, ingredientes e materiais de "$nomeOriginal".',
        rotuloNome: 'Nome da nova receita',
        erroVazio: 'Informe o nome da nova receita.',
        erroDuplicado: 'Já existe uma receita com este nome.',
        nomeOriginal: nomeOriginal,
        nomeJaExiste: (nome) => nomesExistentes.contains(chave(nome)),
      ),
    );
    if (escolha == null || !mounted) return;
    final novoNome = escolha.nome;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isLoading = true);
    try {
      final novoId = await ReceitaService().copiar(receitaId, novoNome: novoNome);
      if (!mounted) return;
      // A nova receita fica em destaque (como depois de editar).
      _marcarRegistroEditado({widget.definition.idColumn: novoId});
      await _reloadSilently();
      _aoVoltarDaEdicao();
      messenger.showSnackBar(SnackBar(content: Text('Receita "$novoNome" criada a partir de "$nomeOriginal".')));
    } catch (e) {
      debugPrint('Copiar receita failed receitaId=$receitaId: $e');
      if (!mounted) return;
      setState(() => _isLoading = false);
      // Nome igual a outra receita (o banco compara o nome normalizado).
      final duplicado = e.toString().toLowerCase().contains('duplicate key');
      messenger.showSnackBar(SnackBar(
        content: Text(duplicado
            ? 'Já existe uma receita com o nome "$novoNome". Escolha outro nome.'
            : 'Não foi possível copiar a receita.'),
      ));
    }
  }

  /// Copia o kit para um novo (dados, produtos e embalagens), pedindo o nome
  /// do novo e quais preços praticados levar (nenhum, deliveries ou todos).
  /// Imagens não vão junto. Depois o kit novo fica em destaque na lista.
  Future<void> _copiarKit(Map<String, dynamic> row) async {
    final kitId = (row['kitid'] as num?)?.toInt();
    if (kitId == null) return;
    final nomeOriginal = (row['nome'] ?? '').toString().trim();
    final empresaId = row['empresaid'];
    String chave(Object? v) => (v ?? '').toString().trim().toLowerCase();
    final nomesExistentes = {
      for (final r in _rows)
        if (r['empresaid'] == empresaId) chave(r['nome']),
    };

    // Grupo 0: canais de venda (todos, só delivery), começando pelo do original.
    // Grupo 1: preços praticados, na ordem de KitCopiaPrecos (nenhum, delivery, todos).
    final origemSoDelivery = kitSomenteDelivery(row);
    final escolha = await showDialog<({String nome, List<int> escolhas})>(
      context: context,
      builder: (ctx) => _CopiarRegistroDialog(
        titulo: 'Copiar kit',
        descricao: 'Será criado um novo kit com os mesmos dados, produtos e embalagens de "$nomeOriginal". '
            'As imagens do catálogo não são copiadas.',
        rotuloNome: 'Nome do novo kit',
        erroVazio: 'Informe o nome do novo kit.',
        erroDuplicado: 'Já existe um kit com este nome.',
        nomeOriginal: nomeOriginal,
        nomeJaExiste: (nome) => nomesExistentes.contains(chave(nome)),
        grupos: [
          _GrupoOpcoesCopia(
            titulo: 'Canais de venda do novo kit',
            opcoes: const ['Todos os canais (Site e delivery)', 'Somente delivery'],
            inicial: origemSoDelivery ? 1 : 0,
          ),
          _GrupoOpcoesCopia(
            titulo: 'Preços praticados',
            opcoes: [
              'Não copiar',
              'Copiar só os dos deliveries',
              // Original só delivery não tem preço de Site para copiar.
              if (!origemSoDelivery) 'Copiar de todos os canais',
            ],
          ),
        ],
        // Kit novo só delivery: não leva preço do Site.
        opcaoOculta: (grupo, opcao, escolhas) => grupo == 1 && opcao == 2 && escolhas[0] == 1,
      ),
    );
    if (escolha == null || !mounted) return;
    final novoNome = escolha.nome;
    final novoSoDelivery = escolha.escolhas[0] == 1;
    final precos = KitCopiaPrecos.values[escolha.escolhas[1]];

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isLoading = true);
    try {
      final novoId = await KitService().copiar(
        kitId,
        novoNome: novoNome,
        precos: precos,
        canalVenda: novoSoDelivery ? kitCanalVendaDelivery : kitCanalVendaTodos,
      );
      if (!mounted) return;
      // O kit novo fica em destaque (como depois de editar).
      _marcarRegistroEditado({widget.definition.idColumn: novoId});
      await _reloadSilently();
      _aoVoltarDaEdicao();
      messenger.showSnackBar(SnackBar(content: Text('Kit "$novoNome" criado a partir de "$nomeOriginal".')));
    } catch (e) {
      debugPrint('Copiar kit failed kitId=$kitId: $e');
      if (!mounted) return;
      setState(() => _isLoading = false);
      final duplicado = e.toString().toLowerCase().contains('duplicate key');
      messenger.showSnackBar(SnackBar(
        content: Text(duplicado ? 'Já existe um kit com o nome "$novoNome". Escolha outro nome.' : 'Não foi possível copiar o kit.'),
      ));
    }
  }

  Future<void> _delete(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row[widget.definition.idColumn];
    if (id == null) return;

    // Global integrity rule: do not allow deleting a PK record that is still
    // referenced as FK in another table.
    final session = context.read<AppSessionController>();
    final decision = await FkDeleteGuard.checkBeforeDelete(
      keyName: widget.definition.keyName,
      table: widget.definition.table,
      id: id,
      empresaId: session.empresaId,
    );
    if (decision.type == FkDeleteDecisionType.unknown) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'O registro não pode ser excluído, pois está associado a outras informações.',
          ),
        ),
      );
      return;
    }
    if (decision.type == FkDeleteDecisionType.blocked) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Não é possível excluir este registro porque ele está associado a outro cadastro (${decision.block!.reference.referencingTitle}).',
          ),
        ),
      );
      return;
    }

    // Imposto e taxas da empresa: só permite excluir se a empresa do registro não
    // estiver referenciada em nenhuma outra tabela (bloqueia também se a checagem falhar).
    if (widget.definition.keyName == 'empresataxas') {
      final empresaIdRaw = row['empresaid'];
      final empresaIdDoRegistro = empresaIdRaw is num ? empresaIdRaw.toInt() : int.tryParse(empresaIdRaw?.toString() ?? '');
      var podeExcluir = false;
      if (empresaIdDoRegistro != null) {
        try {
          podeExcluir = !await _isEmpresaReferencedElsewhere(empresaIdDoRegistro, ignoreTable: widget.definition.table);
        } catch (e) {
          debugPrint('Failed to check empresa references before deleting empresasetup: $e');
        }
      }
      if (!podeExcluir) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('O registro não pode ser excluído, pois está associado a outras informações.')),
        );
        return;
      }
    }

    // Business rule: do not allow deleting Empresa/Delivery if associated in empresadelivery.
    // (We also expect the DB to have FKs that prevent deletion, but this gives a nicer UX.)
    if (widget.definition.keyName == 'empresa' || widget.definition.keyName == 'delivery') {
      try {
        final hasAssociation = await _hasEmpresaDeliveryAssociation(
          empresaId: widget.definition.keyName == 'empresa' ? id : null,
          deliveryId: widget.definition.keyName == 'delivery' ? id : null,
        );
        if (hasAssociation) {
          if (!mounted) return;
          final what = widget.definition.keyName == 'empresa' ? 'empresa' : 'delivery';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Não é possível excluir este(a) $what porque existe associação na tabela EmpresaDelivery.'),
            ),
          );
          return;
        }
      } catch (e) {
        // If the table doesn't exist yet or any unexpected error happens, we don't block deletion here.
        // The DB constraints (if present) will still protect integrity.
        debugPrint('Failed to check empresadelivery association before delete: $e');
      }
    }

    // Permission: only Super Admin (tipo 'A') can delete Empresa.
    if (widget.definition.keyName == 'empresa') {
      if (!session.isSuperAdmin) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Somente o Administrador Plataforma pode excluir uma empresa.')));
        return;
      }
    }

    // Permission safety: when deleting users, admin da empresa (E) can only delete same empresa.
    if (widget.definition.keyName == 'usuario') {
      if (!session.isSuperAdmin && session.empresaId != null) {
        final rowEmpresaId = row['empresaid'];
        final rowEmpresaNum = rowEmpresaId is num ? rowEmpresaId.toInt() : int.tryParse(rowEmpresaId?.toString() ?? '');
        if (rowEmpresaNum != null && rowEmpresaNum != session.empresaId) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sem permissão para excluir usuário de outra empresa.')));
          return;
        }
      }
    }

    final isDespesaFixa = widget.definition.table == 'despesafixa' || widget.definition.keyName == 'rateiodespesa';
    final isDespesaVariavel = widget.definition.table == 'despesavariavel' || widget.definition.keyName == 'despesavariavel';
    final isCategoria = widget.definition.table == 'categoria' || widget.definition.keyName == 'categoria';
    final isMaterialOrIngrediente = widget.definition.keyName == 'material' || widget.definition.keyName == 'ingrediente';
    final isKit = widget.definition.keyName == 'kit';
    String? nomeDespesa = row['nome']?.toString().trim();

    // Importante: em Ingrediente/Material, queremos mostrar o nome do Item no sheet
    // de confirmação. Quando o select retorna o item aninhado (item:itemid(nome)),
    // usamos ele; caso contrário resolvemos via itemid.
    if (isMaterialOrIngrediente && (nomeDespesa == null || nomeDespesa.isEmpty)) {
      final nestedItem = row['item'];
      final nestedNome = nestedItem is Map ? nestedItem['nome']?.toString().trim() : null;
      if (nestedNome != null && nestedNome.isNotEmpty) {
        nomeDespesa = nestedNome;
      } else {
        final itemId = row['itemid'];
        if (itemId != null) {
          try {
            final item = await SupabaseService.selectSingle('item', select: 'nome', filters: {'itemid': itemId});
            final resolved = item?['nome']?.toString().trim();
            if (resolved != null && resolved.isNotEmpty) nomeDespesa = resolved;
          } catch (e) {
            debugPrint('Failed to resolve item.nome for ${widget.definition.keyName} delete (itemid=$itemId): $e');
          }
        }
      }
    }
    // Importante: em Despesa Variável, o nome vem da tabela `item`.
    // (despesavariavel não possui coluna `nome` no schema.)
    if (isDespesaVariavel && (nomeDespesa == null || nomeDespesa.isEmpty)) {
      final itemId = row['itemid'];
      if (itemId != null) {
        try {
          final item = await SupabaseService.selectSingle(
            'item',
            select: 'nome',
            filters: {'itemid': itemId},
          );
          nomeDespesa = item?['nome']?.toString().trim();
        } catch (e) {
          debugPrint('Failed to resolve item.nome for despesavariavel delete (itemid=$itemId): $e');
        }
      }
    }
    final valorMensal = _formatPtBrCurrencyWithThousands(parsePtBrNumber(row['valormensal'])) ?? row['valormensal']?.toString();

    final String message;
    if (isDespesaFixa) {
      message = [
        if (nomeDespesa != null && nomeDespesa.isNotEmpty) 'Despesa fixa - $nomeDespesa',
        if (valorMensal != null && valorMensal.isNotEmpty) 'Valor - R\$ $valorMensal',
        'Esta ação não poderá ser desfeita.',
      ].join('\n');
    } else if (isDespesaVariavel) {
      message = [
        if (nomeDespesa != null && nomeDespesa.isNotEmpty) 'Despesa variável - $nomeDespesa',
        if (valorMensal != null && valorMensal.isNotEmpty) 'Valor - R\$ $valorMensal',
        'Esta ação não poderá ser desfeita.',
      ].join('\n');
    } else if (isCategoria) {
      // Para Categoria, o usuário quer uma confirmação limpa mostrando apenas o nome
      // (via `recordIdentifier`) e a mensagem padrão de irreversibilidade.
      message = 'Esta ação não poderá ser desfeita.';
    } else if (isKit) {
      message = [
        'Atenção: ao excluir o kit, todos os produtos e embalagens configurados para ele também serão excluídos.',
        'Esta ação não poderá ser desfeita.',
      ].join('\n');
    } else if (widget.definition.keyName == 'cliente') {
      // Cliente genérico dos pedidos de app (Delivery): nunca é excluído.
      if (ehClienteAplicativo(row['nome'])) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('O "$kNomeClienteAplicativo" é usado nos pedidos de delivery e não pode ser excluído.')),
        );
        return;
      }
      // Cliente com pedido não pode ser excluído (FK pedido -> cliente).
      try {
        final pedidos = await SupabaseService.select('pedido', select: 'pedidoid', filters: {'clienteid': id}, limit: 1);
        if (pedidos.isNotEmpty) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Não é possível excluir este cliente porque ele tem pedidos registrados.')),
          );
          return;
        }
      } catch (e) {
        debugPrint('Failed to check pedidos before deleting cliente: $e');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('O registro não pode ser excluído, pois está associado a outras informações.')),
        );
        return;
      }
      message = [
        'Atenção: ao excluir o cliente, todos os endereços de entrega dele também serão excluídos.',
        'Esta ação não poderá ser desfeita.',
      ].join('\n');
    } else {
      message = 'Esta ação não poderá ser desfeita.';
    }

    // Best-effort record identifier for the confirmation sheet.
    // We prefer human-friendly "label" fields over IDs.
    final rawIdentifier = (nomeDespesa?.trim().isNotEmpty ?? false)
        ? nomeDespesa!
        : (
                row['nomefantasia'] ??
                row['razaosocial'] ??
                row['nome'] ??
                row['titulo'] ??
                row['unidade'] ??
                row['descricao'] ??
                row['codigo'] ??
                '')
            .toString()
            .trim();
    // Imposto e taxas: identificar pelo nome da empresa (vem do join empresa:empresaid).
    final empresaJoin = row['empresa'];
    final empresaTaxasNome =
        widget.definition.keyName == 'empresataxas' && empresaJoin is Map ? empresaJoin['nomefantasia']?.toString().trim() : null;
    // Delivery da Empresa: nome do delivery (join delivery:deliveryid) e da empresa.
    String? joinNome(Object? rel, String campo) {
      final m = rel is List && rel.isNotEmpty ? rel.first : rel;
      final v = m is Map ? m[campo]?.toString().trim() : null;
      return (v == null || v.isEmpty) ? null : v;
    }

    final empresaDeliveryNome = widget.definition.keyName == 'empresadelivery'
        ? [joinNome(row['delivery'], 'nome'), joinNome(row['empresa'], 'nomefantasia')].nonNulls.join(' · ')
        : '';
    final identifier = (empresaTaxasNome != null && empresaTaxasNome.isNotEmpty)
        ? empresaTaxasNome
        : empresaDeliveryNome.isNotEmpty
            ? empresaDeliveryNome
            : (rawIdentifier.isNotEmpty ? rawIdentifier : '#$id');

    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return ConfirmDeleteSheet(
          title: 'Excluir registro?',
          recordIdentifier: identifier,
          message: message,
          confirmLabel: 'Excluir',
          confirmColor: cs.error,
        );
      },
    );
    if (ok != true) return;

    try {
      // Item: imagens no Storage não somem com a cascata do banco.
      if (widget.definition.keyName == 'item' && id is num) {
        await CatalogoImagemService.item.excluirTodas(id.toInt());
      }
      if (widget.definition.keyName == 'receita' && id is num) {
        await ReceitaService().deleteCascade(id.toInt());
      } else if (widget.definition.keyName == 'kit' && id is num) {
        await KitService().deleteCascade(id.toInt());
      } else if (widget.definition.keyName == 'produto' && id is num) {
        // Imagens do catálogo: os arquivos no Storage não somem com a cascata do banco.
        await CatalogoImagemService.produto.excluirTodas(id.toInt());
        // Vínculos produto→receita: a FK `fk_produtoreceita_produto` não tem
        // ON DELETE CASCADE, então apagamos os vínculos antes (as receitas ficam).
        // O FkDeleteGuard ignora `produtoreceita` contando com esta exclusão.
        await SupabaseService.delete('produtoreceita', filters: {'produtoid': id});
        await SupabaseService.delete(widget.definition.table, filters: {widget.definition.idColumn: id});
      } else if (widget.definition.keyName == 'cliente') {
        // Endereços primeiro: a FK clienteendereco -> cliente não tem ON DELETE CASCADE.
        await SupabaseService.delete('clienteendereco', filters: {'clienteid': id});
        await SupabaseService.delete(widget.definition.table, filters: {widget.definition.idColumn: id});
      } else {
        await SupabaseService.delete(widget.definition.table, filters: {widget.definition.idColumn: id});
      }
      // Kits usam imposto/taxa adm do empresasetup em cache.
      if (widget.definition.table == 'empresasetup') KitService.clearEmpresaSetupCache();
      // Despesas fixas/variáveis: recalcula o total (só ativas) em `totaldespesas` da empresa logada.
      // `session` já foi lida no início de _delete (antes dos awaits).
      final empresaLogada = session.empresaId;
      String? falhaRecalculo;
      if (empresaLogada != null && widget.definition.table == 'despesafixa') {
        try {
          await TotalDespesasService.recalcularDespesaFixa(empresaLogada);
        } catch (e) {
          debugPrint('Recalc totaldespesafixa after delete failed: $e');
          falhaRecalculo = 'despesas fixas';
        }
      }
      if (empresaLogada != null && widget.definition.table == 'despesavariavel') {
        try {
          await TotalDespesasService.recalcularDespesaVariavel(empresaLogada);
        } catch (e) {
          debugPrint('Recalc totaldespesavariavel after delete failed: $e');
          falhaRecalculo = 'despesas variáveis';
        }
      }
      if (!mounted) return;
      if (falhaRecalculo != null) {
        _avisarFalhaRecalculo('A despesa foi excluída, mas não foi possível atualizar o total de $falhaRecalculo. '
            'Clique em Atualizar para recalcular.');
      }
      // Padrão adotado nos outros cadastros: após excluir, apenas recarrega a lista
      // (sem exibir SnackBar de sucesso, para evitar “poluição” visual).
      await _reloadSilently();
    } catch (e) {
      debugPrint('Delete ${widget.definition.table} failed: $e');
      if (!mounted) return;

      // Friendlier message for FK violations (empresa/delivery associated in empresadelivery).
      final msg = e.toString().toLowerCase();
      final isFkViolation = msg.contains('foreign key') || msg.contains('violates foreign key') || msg.contains('23503');
      if ((widget.definition.keyName == 'empresa' || widget.definition.keyName == 'delivery') && isFkViolation) {
        final what = widget.definition.keyName == 'empresa' ? 'empresa' : 'delivery';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não é possível excluir este(a) $what porque está associado(a) a um cadastro de delivery da empresa.')),
        );
        return;
      }

      if (isFkViolation) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não é possível excluir porque este registro está associado a outros dados.')),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  /// Verifica se a empresa é referenciada (coluna `empresaid`) em alguma tabela
  /// cadastrada nas definições, exceto [ignoreTable].
  Future<bool> _isEmpresaReferencedElsewhere(int empresaId, {required String ignoreTable}) async {
    final tables = <String>{
      for (final def in Cadastros.all)
        if (def.table != ignoreTable &&
            def.table != 'empresa' &&
            (def.scopedByEmpresa || def.fields.any((f) => f.column == 'empresaid')))
          def.table,
    };
    for (final table in tables) {
      final rows = await SupabaseService.select(table, select: 'empresaid', filters: {'empresaid': empresaId}, limit: 1);
      if (rows.isNotEmpty) {
        debugPrint('Empresa $empresaId referenciada em $table');
        return true;
      }
    }
    return false;
  }

  Future<bool> _hasEmpresaDeliveryAssociation({dynamic empresaId, dynamic deliveryId}) async {
    if (empresaId == null && deliveryId == null) return false;

    // Check existence using a lightweight select+limit.
    if (empresaId != null) {
      final rows = await SupabaseService.select(
        'empresadelivery',
        select: 'empresadeliveryid',
        filters: {'empresaid': empresaId},
        limit: 1,
      );
      if (rows.isNotEmpty) return true;
    }
    if (deliveryId != null) {
      final rows = await SupabaseService.select(
        'empresadelivery',
        select: 'empresadeliveryid',
        filters: {'deliveryid': deliveryId},
        limit: 1,
      );
      if (rows.isNotEmpty) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final session = context.watch<AppSessionController>();
    final title = widget.definition.title;
    final isBackToCompras = _backLocation == '/compras';
    final isDespesaVariavel = widget.definition.keyName == 'despesavariavel';
    final isDespesaFixa = widget.definition.keyName == 'rateiodespesa';
    final isCategoria = widget.definition.keyName == 'categoria';
    final isIngrediente = widget.definition.keyName == 'ingrediente';
    final isMaterial = widget.definition.keyName == 'material';
    final isReceita = widget.definition.keyName == 'receita';
    final isProduto = widget.definition.keyName == 'produto';
    final isItem = widget.definition.keyName == 'item';
    final isMarca = widget.definition.keyName == 'marca';
    final isFornecedor = widget.definition.keyName == 'fornecedor';
    final isEmpresa = widget.definition.keyName == 'empresa';
    final isEmpresaDelivery = widget.definition.keyName == 'empresadelivery';
    final isKit = widget.definition.keyName == 'kit';
    // Observação exibida logo abaixo do título (regra de composição de cada nível).
    final String? observacaoComposicao = isReceita
        ? 'Receitas podem ser compostas somente de Ingredientes e Materiais de Preparo.'
        : isProduto
            ? 'Fabricados com receitas ou comprados prontos para revenda.'
            : isKit
                ? 'Kits podem ser compostos somente de Produtos.'
                : null;

    // Permission: only Super Admin (tipo 'A') can create/delete Empresa.
    final canCreate = !(isEmpresa && !session.isSuperAdmin);

    if (isDespesaVariavel) {
      debugPrint('Render despesavariavel header empresaId=$_empresaIdForDebug total=$_totalDespesaVariavel');
    }

    final totalDespesaVariavelLine = isDespesaVariavel
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _TotalDespesaVariavelLine(
              total: _totalDespesaVariavel != null ? _formatPtBrCurrencyWithThousands(_totalDespesaVariavel) : null,
            ),
          )
        : const SizedBox.shrink();

    final totalDespesaFixaLine = isDespesaFixa
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _TotalDespesaFixaLine(
              total: _totalDespesaFixa != null ? _formatPtBrCurrencyWithThousands(_totalDespesaFixa) : null,
            ),
          )
        : const SizedBox.shrink();

    final totalCategoriaRateioLine = isCategoria
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _TotalCategoriaRateioLine(
              total: _totalCategoriaRateio != null ? _formatPtBrCompactNumber(_totalCategoriaRateio) : null,
            ),
          )
        : const SizedBox.shrink();

    final bool isReceitaChild = _contextReceitaId != null && (isIngrediente || isMaterial);
    final receitaCostsCard = isReceitaChild
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _ReceitaCostsSummaryCard(
              custoIngredientes: _totalCustoIngredientesReceita,
              custoMateriais: _totalCustoMateriaisReceita,
              actions: StackedListActions(
                isLoading: _isLoading,
                onRefresh: _load,
                onCreate: canCreate ? _openCreate : null,
                leadingActions: [
                  OutlinedButton.icon(
                    onPressed: _isLoading ? null : () => _openReceitaPdf([_contextReceitaId!]),
                    icon: Icon(Icons.picture_as_pdf_rounded, color: cs.primary),
                    label: Text('PDF', style: TextStyle(color: cs.primary)),
                  ),
                ],
              ),
            ),
          )
        : const SizedBox.shrink();

    final visibleRows = _linhasVisiveis;

    // Ordem exibida (para rolar até um registro que ainda não foi montado).
    _idsVisiveis = [for (final r in visibleRows) r[widget.definition.idColumn]];

    // UX: when inside a nested context (e.g., Receita -> Ingredientes/Materiais)
    // we already show the count next to the section title. Avoid duplicating it
    // below the actions/filter area.
    final itemsCountLine = (!_isLoading && _error == null && _contextReceitaId == null)
        ? (isKit
              ? _kitCabecalhoLista(
                  context,
                  cs,
                  titulo: Text(
                    'Preços a serem publicados para o kit',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
                  ),
                  cards: [
                    // Contador padrão (card abóbora).
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
                      child: CountBadge(
                        _formatItemsCount(visibleRows.length),
                        key: ValueKey('itemsCount_${widget.definition.keyName}_${visibleRows.length}'),
                      ),
                    ),
                    // Imposto e Taxa motoboy (valores do banco): mesma cor do card
                    // "Produção mensal" do Produto (dados de configuração).
                    InfoPill(
                      label: 'Imposto',
                      value: "${_formatPtBrNumber(_empresaSetupImpostoPct) ?? '—'}%",
                      backgroundColor: cs.tertiaryContainer,
                      foregroundColor: cs.onTertiaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                    InfoPill(
                      label: 'Taxa motoboy',
                      value: "${_empresaSetupTaxaMotoboyPct == null ? '—' : formatPtBrMoney(_empresaSetupTaxaMotoboyPct!, decimalDigits: 2)}%",
                      backgroundColor: cs.tertiaryContainer,
                      foregroundColor: cs.onTertiaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                    InfoPill(
                      label: 'Taxa PIX',
                      value: "${_empresaSetupTaxaPixPct == null ? '—' : formatPtBrMoney(_empresaSetupTaxaPixPct!, decimalDigits: 2)}%",
                      backgroundColor: cs.tertiaryContainer,
                      foregroundColor: cs.onTertiaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                    InfoPill(
                      label: 'Taxa cartão',
                      value: "${_empresaSetupTaxaCartaoPct == null ? '—' : formatPtBrMoney(_empresaSetupTaxaCartaoPct!, decimalDigits: 2)}%",
                      backgroundColor: cs.tertiaryContainer,
                      foregroundColor: cs.onTertiaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ],
                )
              : Align(
                  alignment: Alignment.centerRight,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
                    // Contador padrão (card abóbora).
                    child: CountBadge(
                      _formatItemsCount(visibleRows.length),
                      key: ValueKey('itemsCount_${widget.definition.keyName}_${visibleRows.length}'),
                    ),
                  ),
                ))
        : const SizedBox.shrink();
    final receitaFilterField = (!isReceita || _contextReceitaId != null)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _receitaSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar receitas pelo nome',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_receitaSearchQuery.trim().isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _receitaSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    // Receita: filtro "Controla estoque" — Sim, Não ou TODAS (sem filtro).
    final receitaEstoqueFilterField = (!isReceita || _contextReceitaId != null)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 2),
                child: Row(
                  children: [
                    Icon(Icons.inventory_2_outlined, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text('Controla estoque:', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SearchableSelectField<bool?>(
                        decoration: _filtroSemBordaDecoration,
                        hint: 'TODAS',
                        value: _receitaEstoqueFiltro,
                        options: const [
                          SearchableOption<bool?>(value: null, label: 'TODAS'),
                          SearchableOption<bool?>(value: true, label: 'Sim'),
                          SearchableOption<bool?>(value: false, label: 'Não'),
                        ],
                        onChanged: (v) => setState(() {
                          _receitaEstoqueFiltro = v;
                          _applyReceitaFilter();
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    // Marca: filtro pelo nome (mesmo visual do filtro de produtos/itens).
    final marcaFilterField = !isMarca
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _marcaSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar marcas pelo nome',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_marcaSearchQuery.isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _marcaSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    // Fornecedor: mesmo visual do filtro de Marca.
    final fornecedorFilterField = !isFornecedor
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _fornecedorSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar por nome, razão social, CNPJ ou CPF',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_fornecedorSearchQuery.isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _fornecedorSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    final produtoFilterField = !isProduto
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _produtoSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar produtos pelo nome',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_produtoSearchQuery.trim().isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _produtoSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    // Kit: filtro pelo nome (mesmo visual do filtro de Marca/Produto).
    final kitNomeFilterField = !isKit || _contextReceitaId != null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _kitSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar kits pelo nome',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_kitSearchQuery.isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _kitSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    // Cliente/Usuário: filtro pelo nome (mesmo visual do filtro de Kit/Marca).
    final nomeFilterPlural = _listasComFiltroNome[widget.definition.keyName];
    final nomeFilterField = nomeFilterPlural == null || _contextReceitaId != null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _nomeSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar $nomeFilterPlural pelo nome',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_nomeSearchQuery.isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _nomeSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    // Kit: filtros por classificação e por canais de venda (TODOS = sem
    // filtro). Ficam logo abaixo do filtro de nome, como Categoria abaixo do
    // filtro de Produto.
    Widget kitFiltroLinha(String rotulo, IconData icon, Widget campo) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 2),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: cs.onSurfaceVariant),
                  const SizedBox(width: 10),
                  Text(rotulo, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  const SizedBox(width: 10),
                  Expanded(child: campo),
                ],
              ),
            ),
          ),
        );
    final kitFilterField = !isKit || _contextReceitaId != null
        ? const SizedBox.shrink()
        : Column(
            children: [
              kitFiltroLinha(
                'Classificação:',
                Icons.filter_list_rounded,
                SearchableSelectField<int?>(
                  decoration: _filtroSemBordaDecoration,
                  hint: 'TODOS',
                  value: _kitClassificacaoFiltroId,
                  options: [
                    const SearchableOption<int?>(value: null, label: 'TODOS'),
                    for (final c in _kitClassificacoes)
                      if (c['classificacaokitid'] is num)
                        SearchableOption<int?>(
                          value: (c['classificacaokitid'] as num).toInt(),
                          label: (c['nome'] ?? '').toString(),
                        ),
                  ],
                  onChanged: (v) {
                    setState(() => _kitClassificacaoFiltroId = v);
                    _voltarListaAoTopo();
                  },
                ),
              ),
              kitFiltroLinha(
                // Rótulo curto: com "Canais de venda:" o valor era cortado no celular.
                'Canais:',
                Icons.storefront_rounded,
                SearchableSelectField<String?>(
                  decoration: _filtroSemBordaDecoration,
                  hint: 'TODOS',
                  value: _kitCanalFiltro,
                  options: [
                    const SearchableOption<String?>(value: null, label: 'TODOS'),
                    for (final o in kitCanaisVenda) SearchableOption<String?>(value: o.value, label: o.label),
                  ],
                  onChanged: (v) {
                    setState(() => _kitCanalFiltro = v);
                    _voltarListaAoTopo();
                  },
                ),
              ),
            ],
          );

    // Produto: filtro por categoria (TODOS = sem filtro). As opções vêm das
    // categorias dos produtos carregados (join `categoria:categoriaid(nome)`).
    final produtoCategorias = <int, String>{};
    if (isProduto) {
      for (final r in _rows) {
        final id = (r['categoriaid'] as num?)?.toInt();
        final cat = r['categoria'];
        final nome = cat is Map ? cat['nome']?.toString().trim() : null;
        if (id != null && nome != null && nome.isNotEmpty) produtoCategorias[id] = nome;
      }
    }
    final produtoCategoriasOrdenadas = produtoCategorias.entries.toList()
      ..sort((a, b) => chaveOrdenacaoAlfabetica(a.value).compareTo(chaveOrdenacaoAlfabetica(b.value)));
    final produtoCategoriaFilterField = !isProduto
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 2),
                child: Row(
                  children: [
                    Icon(Icons.filter_list_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text('Categoria:', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SearchableSelectField<int?>(
                        decoration: _filtroSemBordaDecoration,
                        hint: 'TODOS',
                        // Se a categoria escolhida sumiu da lista, volta para TODOS.
                        value: produtoCategorias.containsKey(_produtoCategoriaFiltroId) ? _produtoCategoriaFiltroId : null,
                        options: [
                          const SearchableOption<int?>(value: null, label: 'TODOS'),
                          for (final c in produtoCategoriasOrdenadas) SearchableOption<int?>(value: c.key, label: c.value),
                        ],
                        onChanged: (v) => setState(() {
                          _produtoCategoriaFiltroId = v;
                          _applyProdutoFilter();
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    // Item: filtro por tipo (TODOS = sem filtro).
    final itemTipoFilterField = !isItem
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 2),
                child: Row(
                  children: [
                    Icon(Icons.filter_list_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text('Tipo:', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SearchableSelectField<int?>(
                        decoration: _filtroSemBordaDecoration,
                        hint: 'TODOS',
                        value: _itemTipoFiltroId,
                        options: [
                          const SearchableOption<int?>(value: null, label: 'TODOS'),
                          for (final t in _itemTipos)
                            if (t['tipoitemid'] is num)
                              SearchableOption<int?>(
                                value: (t['tipoitemid'] as num).toInt(),
                                label: (t['nome'] ?? '').toString(),
                              ),
                        ],
                        onChanged: (v) => setState(() {
                          _itemTipoFiltroId = v;
                          _applyItemFilter();
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    // Item: filtro por origem — comprado ou produzido pela empresa (TODOS = sem filtro).
    final itemOrigemFilterField = !isItem
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 2),
                child: Row(
                  children: [
                    Icon(Icons.factory_outlined, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text('Origem:', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SearchableSelectField<String?>(
                        decoration: _filtroSemBordaDecoration,
                        hint: 'TODOS',
                        value: _itemOrigemFiltro,
                        options: [
                          const SearchableOption<String?>(value: null, label: 'TODOS'),
                          for (final e in _itemOrigemLabels.entries) SearchableOption<String?>(value: e.key, label: e.value),
                        ],
                        onChanged: (v) => setState(() {
                          _itemOrigemFiltro = v;
                          _applyItemFilter();
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    // Item: só os itens com custo a revisar (TODOS = sem filtro).
    final itemCustoRevisarFilterField = !isItem
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 2),
                child: Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text('Custo:', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SearchableSelectField<bool>(
                        decoration: _filtroSemBordaDecoration,
                        hint: 'TODOS',
                        value: _itemCustoRevisarFiltro,
                        options: [
                          const SearchableOption<bool>(value: false, label: 'TODOS'),
                          SearchableOption<bool>(
                            value: true,
                            label: 'Custo a revisar (${_rows.where((r) => r['custorevisar'] == true).length})',
                          ),
                        ],
                        onChanged: (v) => setState(() {
                          _itemCustoRevisarFiltro = v;
                          _applyItemFilter();
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    final itemFilterField = !isItem
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _itemSearchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Filtrar itens pelo nome',
                          border: InputBorder.none,
                          isDense: true,
                          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (_itemSearchQuery.trim().isNotEmpty)
                      IconButton(
                        tooltip: 'Limpar filtro',
                        onPressed: () {
                          _itemSearchController.text = '';
                          FocusScope.of(context).unfocus();
                        },
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant, size: 18),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ),
          );

    Widget content = SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
              IconButton(
                tooltip: isBackToCompras
                    ? 'Menu de Compras'
                      : (_backLocation == '/cadastros-operacional/receita'
                          ? 'Lista de Receitas'
                          : 'Voltar para o menu'),
                onPressed: () {
                  // Prefer pop to preserve state and let RouteObserver notify the
                  // previous screen (so lists refresh reliably). Fallback to go()
                  // when there is no back stack.
                  // Cadastro operacional aberto pela árvore /cadastros/... (básico):
                  // o pop cairia no menu de Cadastros básicos, então vai direto
                  // ao menu operacional.
                  final path = GoRouterState.of(context).uri.path;
                  final abertoPeloBasico = _backLocation == '/cadastros-operacional' && path.startsWith('/cadastros/');
                  // Ingredientes/Materiais abertos direto pela URL (sem push):
                  // a página de baixo é o menu básico, então vai para a Receita.
                  final ultimaRota = GoRouter.of(context).routerDelegate.currentConfiguration.lastOrNull;
                  final filhoReceitaSemPush = _backLocation == '/cadastros-operacional/receita' && ultimaRota is! ImperativeRouteMatch;
                  if (!abertoPeloBasico && !filhoReceitaSemPush && context.canPop()) {
                    context.pop();
                  } else {
                    context.go(_backLocation);
                  }
                },
                icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
              ),
              AjudaBotao(widget.definition.keyName, abrir: _abrirAjuda),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            if (_contextReceitaId != null) ...[
              Text(
                _contextReceitaNome ?? 'Receita',
                // Celular: nome inteiro, em quantas linhas precisar.
                maxLines: MediaQuery.sizeOf(context).width < 600 ? null : 1,
                overflow: MediaQuery.sizeOf(context).width < 600 ? null : TextOverflow.ellipsis,
                style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: ((isIngrediente || isMaterial) ? Theme.of(context).textTheme.titleMedium : Theme.of(context).textTheme.labelLarge)
                          ?.copyWith(color: cs.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (visibleRows.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      // Contador padrão (card abóbora).
                      child: CountBadge(_formatItemsCount(visibleRows.length)),
                    ),
                ],
              ),
              receitaCostsCard,
              totalDespesaVariavelLine,
              totalDespesaFixaLine,
              totalCategoriaRateioLine,
              const SizedBox(height: AppSpacing.md),
              if (!isReceitaChild)
                Row(
                  children: [
                    const Spacer(),
                    StackedListActions(isLoading: _isLoading, onRefresh: _load, onCreate: canCreate ? _openCreate : null),
                  ],
                ),
            ] else ...[
              _ListHeader(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      // Título da tela em destaque (laranja, negrito).
                      style: AppDestaque.tituloTela(
                        context,
                        isIngrediente ? Theme.of(context).textTheme.headlineMedium : Theme.of(context).textTheme.headlineSmall,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // Observação sobre a composição de Receita/Produto/Kit.
                    if (observacaoComposicao != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        observacaoComposicao,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
                      ),
                    ],
                  ],
                ),
                actions: StackedListActions(
                    isLoading: _isLoading,
                    onRefresh: _load,
                    onCreate: canCreate ? _openCreate : null,
                    leadingActions: [
                      if (isItem)
                        OutlinedButton.icon(
                          onPressed: _isLoading ? null : () => _openItemPdf(visibleRows),
                          icon: Icon(Icons.picture_as_pdf_rounded, color: cs.primary),
                          label: Text('PDF', style: TextStyle(color: cs.primary)),
                        ),
                      if (isReceita)
                        OutlinedButton.icon(
                          onPressed: _isLoading
                              ? null
                              : () => _openReceitaPdf(
                                    [for (final r in visibleRows) (r['receitaid'] as num?)?.toInt()].whereType<int>().toList(),
                                    filtroNome: _receitaSearchQuery,
                                    filtroEstoque: switch (_receitaEstoqueFiltro) { true => 'Sim', false => 'Não', null => '' },
                                    escolherTipo: true,
                                  ),
                          icon: Icon(Icons.picture_as_pdf_rounded, color: cs.primary),
                          label: Text('PDF', style: TextStyle(color: cs.primary)),
                        ),
                      if (isProduto)
                        OutlinedButton.icon(
                          onPressed: _isLoading ? null : () => _openProdutoPdf(visibleRows),
                          icon: Icon(Icons.picture_as_pdf_rounded, color: cs.primary),
                          label: Text('PDF', style: TextStyle(color: cs.primary)),
                        ),
                      // Despesas fixas/variáveis: tabela, total das ativas e fórmulas.
                      if (isDespesaFixa || isDespesaVariavel)
                        OutlinedButton.icon(
                          onPressed: _isLoading ? null : () => _openDespesaPdf(visibleRows, variavel: isDespesaVariavel),
                          icon: Icon(Icons.picture_as_pdf_rounded, color: cs.primary),
                          label: Text('PDF', style: TextStyle(color: cs.primary)),
                        ),
                      if (isKit)
                        OutlinedButton.icon(
                          onPressed: _isLoading ? null : () => _openKitPdf(visibleRows),
                          icon: Icon(Icons.picture_as_pdf_rounded, color: cs.primary),
                          label: Text('PDF', style: TextStyle(color: cs.primary)),
                        ),
                    ],
                  ),
              ),
              totalDespesaVariavelLine,
              totalDespesaFixaLine,
              totalCategoriaRateioLine,
            ],
            const SizedBox(height: AppSpacing.sm),
            receitaFilterField,
            receitaEstoqueFilterField,
            produtoFilterField,
            produtoCategoriaFilterField,
            itemFilterField,
            marcaFilterField,
            fornecedorFilterField,
            itemTipoFilterField,
            itemOrigemFilterField,
            itemCustoRevisarFilterField,
            kitNomeFilterField,
            kitFilterField,
            nomeFilterField,
            const SizedBox(height: AppSpacing.xs),
            itemsCountLine,
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? _ErrorPanel(message: _error!, onRetry: _load)
                  : visibleRows.isEmpty
                  ? const _EmptyPanel()
                  : Scrollbar(
                      controller: _listScrollController,
                      thumbVisibility: true,
                      child: isEmpresaDelivery
                          ? _buildEmpresaDeliveryGroupedList(rows: visibleRows)
                          : ListView.separated(
                              controller: _listScrollController,
                              itemCount: visibleRows.length,
                              // Compact separators so more rows fit without scrolling.
                              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                              itemBuilder: (context, i) {
                                final row = visibleRows[i];
                                final emDestaque = _isRegistroEmDestaque(row);
                                final ultimoEditado =
                                    _ultimoEditadoRowId != null && row[widget.definition.idColumn] == _ultimoEditadoRowId;
                                return _RowCard(
                                  // Chave estável: não muda quando o destaque sai.
                                  key: ultimoEditado ? _destaqueKey : null,
                                  highlighted: emDestaque,
                                  // Posição na lista exibida (acompanha filtros e o contador).
                                  posicao: '${i + 1} de ${visibleRows.length}',
                                  definition: widget.definition,
                                  row: row,
                                  kitImpostoPct: _empresaSetupImpostoPct,
                                  kitTaxaMotoboyPct: _empresaSetupTaxaMotoboyPct,
                                  kitTaxaPixPct: _empresaSetupTaxaPixPct,
                                  kitTaxaCartaoPct: _empresaSetupTaxaCartaoPct,
                                  kitDeliveries: _kitDeliveries,
                                  kitPrecos: row['kitid'] is num ? (_kitPrecos[(row['kitid'] as num).toInt()] ?? const {}) : const {},
                                  kitCusto: row['kitid'] is num ? _kitCustos[(row['kitid'] as num).toInt()] : null,
                                  onEdit: () => _openEdit(row),
                                  onDelete: () => _delete(row),
                                  onRefreshRequested: _reloadSilently,
                                  onCopy: !canCreate
                                      ? null
                                      : widget.definition.keyName == 'receita'
                                          ? () => _copiarReceita(row)
                                          : (widget.definition.keyName == 'kit' && row['kitid'] is num ? () => _copiarKit(row) : null),
                                  onPdf: widget.definition.keyName == 'receita' && row['receitaid'] is num
                                      ? () => _openReceitaCardPdf(row)
                                      : widget.definition.keyName == 'item' && row['itemid'] is num
                                          ? () => _openItemUsoPdf(row)
                                          : null,
                                  onControlarEstoque: widget.definition.keyName == 'receita' && row['receitaid'] is num
                                      ? () => _alternarControleEstoque(row)
                                      : null,
                                  onAbrirTela: widget.definition.keyName == 'receita' ? (rota) => _abrirTelaDaReceita(row, rota) : null,
                                  onDestacar: () => _marcarRegistroEditado(row),
                                  onVoltarDestaque: (recarregar) async {
                                    if (recarregar) await _reloadSilently();
                                    _aoVoltarDaEdicao();
                                  },
                                  onPrecoVenda: widget.definition.keyName == 'produto' && row['produtoid'] is num
                                      ? () => _editarPrecoVenda(row)
                                      : (widget.definition.keyName == 'kit' && row['kitid'] is num
                                          ? () => _editarPrecosKit(row)
                                          : null),
                                );
                              },
                            ),
                    ),
            ),
          ],
        ),
      ),
    );

    // When returning from nested pages, the navigation path may not always hit
    // an explicit refresh callback.
    //
    // - Receita: ensure backend-triggered totals (`custototalingrediente`, etc.)
    //   refresh when coming back from Ingredientes/Materiais.
    // - Produto: NÃO entra aqui. A lista já recarrega explicitamente ao voltar da
    //   tela do produto (await context.push + _load); recarregar também no foco
    //   fazia a lista carregar duas vezes seguidas.
    // - Item: também NÃO entra. A edição é sempre pelo formulário sobreposto, que
    //   já recarrega ao salvar; recarregar no foco fazia a lista piscar no 1º
    //   clique depois de salvar (o botão focado some na recarga e o clique
    //   devolve o foco à tela) e ainda apagava o filtro por nome.
    // A recarga aqui é silenciosa (sem o indicador de carregamento).
    if (widget.definition.keyName == 'receita') {
      content = Focus(
        autofocus: true,
        onFocusChange: (hasFocus) {
          if (!hasFocus || !mounted || _isLoading) return;
          // Foco voltou ao fechar um formulário desta lista: o fluxo dele
          // recarrega e rola até o registro (ver _formulariosAbertos).
          if (_formulariosAbertos > 0) {
            debugPrint('Lista ${widget.definition.keyName}: foco voltou do formulário; recarga automática ignorada');
            return;
          }

          // Requirement: when the user opens the Receita cadastro list, the filter
          // must start blank so all recipes are shown. Clearing on focus also
          // prevents returning to a partially-filtered list after navigating away.
          if (widget.definition.keyName == 'receita' && _contextReceitaId == null) {
            final hadQuery = _receitaSearchQuery.trim().isNotEmpty || _receitaSearchController.text.trim().isNotEmpty;
            if (hadQuery) {
              setState(() => _setReceitaSearchSilently(''));
            }
          }

          if (widget.definition.keyName == 'produto') {
            final hadQuery = _produtoSearchQuery.trim().isNotEmpty || _produtoSearchController.text.trim().isNotEmpty;
            if (hadQuery) {
              setState(() {
                _produtoSearchController.text = '';
                _produtoSearchQuery = '';
                _applyProdutoFilter();
              });
            }
          }

          final now = DateTime.now();
          final last = _lastAutoRefresh;
          if (last != null && now.difference(last) < const Duration(milliseconds: 600)) return;
          _lastAutoRefresh = now;
          _reloadSilently();
        },
        child: content,
      );
    }

    return content;
  }
}

class _TotalDespesaVariavelLine extends StatelessWidget {
  const _TotalDespesaVariavelLine({required this.total});

  final String? total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = (total == null || total!.trim().isEmpty) ? '0,00' : total!.trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        // Total calculado pelo app: card ameixa padrão.
        color: AppStatusColors.calculatedValueBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(AppIcons.valorCalculado, size: 18, color: AppStatusColors.onCalculatedValue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Total de despesas variáveis mensais',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(color: AppStatusColors.onCalculatedValue.withValues(alpha: 0.85), fontWeight: FontWeight.normal),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'R\$ $value',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: AppStatusColors.onCalculatedValue, fontWeight: FontWeight.normal),
            ),
          ],
        ),
      ),
    );
  }
}

class _TotalDespesaFixaLine extends StatelessWidget {
  const _TotalDespesaFixaLine({required this.total});

  final String? total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = (total == null || total!.trim().isEmpty) ? '0,00' : total!.trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        // Total calculado pelo app: card ameixa padrão.
        color: AppStatusColors.calculatedValueBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(AppIcons.valorCalculado, size: 18, color: AppStatusColors.onCalculatedValue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Total de despesas fixas mensais',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(color: AppStatusColors.onCalculatedValue.withValues(alpha: 0.85), fontWeight: FontWeight.normal),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'R\$ $value',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: AppStatusColors.onCalculatedValue, fontWeight: FontWeight.normal),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceitaCostsSummaryCard extends StatelessWidget {
  const _ReceitaCostsSummaryCard({required this.custoIngredientes, required this.custoMateriais, this.actions});

  final num? custoIngredientes;
  final num? custoMateriais;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ing = custoIngredientes ?? 0;
    final mat = custoMateriais ?? 0;
    final total = ing + mat;

    String fmt(num? v) => v == null ? '—' : 'R\$ ${_format(v)}';

    final titulo = Row(
      children: [
        Icon(Icons.summarize_rounded, size: 18, color: cs.onSurfaceVariant),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            'Custos da receita',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );

    final listaCards = [
      _ReceitaCostMiniCard(icon: Icons.spa, label: 'Ingredientes', value: fmt(custoIngredientes)),
      _ReceitaCostMiniCard(icon: Icons.all_inbox_rounded, label: 'Materiais', value: fmt(custoMateriais)),
      _ReceitaCostMiniCard(icon: Icons.summarize, label: 'Total', value: 'R\$ ${_format(total)}', emphasize: true),
    ];

    // Tela larga: título e cards de totais à esquerda, botões à direita — os
    // cards sobem para a altura dos botões, sem linha própria. No celular os
    // botões ficam empilhados e os cards continuam abaixo, na largura toda.
    final estreito = MediaQuery.sizeOf(context).width < 600;

    final Widget conteudo;
    if (!estreito && actions != null) {
      conteudo = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                titulo,
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: 10, children: listaCards),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            flex: 2,
            child: Align(alignment: Alignment.centerRight, child: actions!),
          ),
        ],
      );
    } else {
      conteudo = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: titulo),
              if (actions != null) ...[
                const SizedBox(width: 10),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: actions!,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          // Celular: os cards quebram de linha em vez de encolher.
          Wrap(spacing: 10, runSpacing: 8, children: listaCards),
        ],
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: conteudo,
      ),
    );
  }

  String _format(num v) {
    // Keep formatting consistent with the rest of this page (pt-BR, thousands).
    final s = v.toStringAsFixed(2);
    // This file already has helper methods in State, but this widget is
    // stateless. Implement minimal formatting here without extra deps.
    final parts = s.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? parts[1] : '00';
    final buf = StringBuffer();
    for (int i = 0; i < intPart.length; i++) {
      final idx = intPart.length - i;
      buf.write(intPart[i]);
      if (idx > 1 && idx % 3 == 1) buf.write('.');
    }
    return '${buf.toString()},$decPart';
  }
}

class _ReceitaCostMiniCard extends StatelessWidget {
  const _ReceitaCostMiniCard({required this.icon, required this.label, required this.value, this.emphasize = false});

  final IconData icon;
  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Custos somados pelo app: card ameixa padrão de valor calculado.
    const bg = AppStatusColors.calculatedValueBackground;
    const fg = AppStatusColors.onCalculatedValue;
    return Container(
      constraints: const BoxConstraints(minWidth: 150),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        // Total (Ingredientes + Materiais): borda dourado-mel de total calculado.
        border: emphasize
            ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth)
            : Border.all(color: cs.outlineVariant.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Valor calculado: sempre o mesmo ícone (papel com "$").
          const Icon(AppIcons.valorCalculado, size: 18, color: fg),
          const SizedBox(width: 10),
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg.withValues(alpha: 0.85), fontWeight: FontWeight.normal),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.normal),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TotalIngredientesReceitaLine extends StatelessWidget {
  const _TotalIngredientesReceitaLine({required this.total});

  final String? total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = (total == null || total!.trim().isEmpty) ? '0,00' : total!.trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.functions_rounded, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Custo total dos ingredientes na receita',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'R\$ $value',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

class _TotalMateriaisReceitaLine extends StatelessWidget {
  const _TotalMateriaisReceitaLine({required this.total});

  final String? total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = (total == null || total!.trim().isEmpty) ? '0,00' : total!.trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.functions_rounded, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Custo total dos materiais de preparo da receita',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'R\$ $value',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

class _TotalCategoriaRateioLine extends StatelessWidget {
  const _TotalCategoriaRateioLine({required this.total});

  /// Formatação pt-BR (ex: "12,5"), sem o símbolo de %.
  final String? total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = (total == null || total!.trim().isEmpty) ? '0' : total!.trim();

    final n = parsePtBrNumber(value) ?? 0;
    final isAbove100 = n > 100;
    // Total calculado: card ameixa padrão. Acima de 100% o alerta tem prioridade
    // (fundo neutro, para o aviso em vermelho continuar legível).
    final green = !isAbove100;
    const onCalc = AppStatusColors.onCalculatedValue;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: green ? AppStatusColors.calculatedValueBackground : cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(green ? AppIcons.valorCalculado : Icons.percent_rounded, size: 18, color: green ? onCalc : cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '% Total de despesas rateadas: ',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: green ? onCalc.withValues(alpha: 0.85) : cs.onSurfaceVariant,
                            fontWeight: green ? FontWeight.normal : FontWeight.w600,
                          ),
                    ),
                    TextSpan(
                      text: '$value %',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: green ? onCalc : cs.onSurface,
                            fontWeight: green ? FontWeight.normal : FontWeight.w800,
                          ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isAbove100) ...[
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Total de despesas rateadas acima de 100%',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  // Force a clearly-red color even if the current theme's `colorScheme.error`
                  // is customized to something less saturated.
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.red, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Cards de quantidade/custos. Em tela larga ([umaLinha]) ficam numa linha só,
/// ao lado dos botões; no celular quebram para a linha de baixo, sem encolher.
class _LinhaDeCards extends StatelessWidget {
  const _LinhaDeCards({required this.children, required this.umaLinha});

  final List<Widget> children;
  final bool umaLinha;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Align(
          alignment: Alignment.centerLeft,
          child: umaLinha
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(mainAxisSize: MainAxisSize.min, spacing: AppSpacing.sm, children: children),
                )
              : Wrap(spacing: AppSpacing.sm, runSpacing: 6, children: children),
        ),
      );
}

class _IngredienteInlineCostsRow extends StatelessWidget {
  const _IngredienteInlineCostsRow({required this.row, this.alinharEsquerda = false});

  final Map<String, dynamic> row;

  /// Ao lado dos botões (tela larga): cards alinhados à esquerda, sob o nome.
  final bool alinharEsquerda;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final item = row['item'];
    num? custoUnit;
    String? unidadeTxt;
    if (item is Map) {
      final raw = item['custounitario'];
      custoUnit = raw is num ? raw : num.tryParse(raw?.toString() ?? '');

      // Embedded as: item: { ..., unidade: { unidade: 'g' } }
      final unidade = item['unidade'];
      if (unidade is Map) {
        unidadeTxt = unidade['unidade']?.toString().trim();
      } else if (unidade is List && unidade.isNotEmpty && unidade.first is Map) {
        unidadeTxt = (unidade.first as Map)['unidade']?.toString().trim();
      }
    }

    final qtyRaw = row['quantidadegrama'];
    final qtyNum = qtyRaw is num ? qtyRaw : num.tryParse(qtyRaw?.toString() ?? '');
    final qtyTxt = qtyNum == null ? '—' : _formatFixedPtBr(qtyNum, 4);

    num? custoIng;
    final stored = row['custoingrediente'];
    custoIng = stored is num ? stored : num.tryParse(stored?.toString() ?? '');

    final storedIsZero = (custoIng != null && custoIng == 0);
    if ((custoIng == null || storedIsZero) && custoUnit != null && qtyNum != null) {
      final computed = custoUnit * qtyNum;
      if (custoIng == null || (storedIsZero && computed > 0)) custoIng = computed;
    }

    final unitSuffix = (unidadeTxt != null && unidadeTxt!.isNotEmpty && unidadeTxt != 'null') ? ' ${unidadeTxt!.trim()}' : '';
    final custoUnitTxt = custoUnit == null ? '—' : 'R\$ ${_formatCurrencyPtBr(custoUnit, decimals: 4)}';
    final custoIngTxt = custoIng == null ? '—' : 'R\$ ${_formatCurrencyPtBr(custoIng)}';

    return _LinhaDeCards(
      umaLinha: alinharEsquerda,
      children: [
        _InlineInfoPill(icon: Icons.scale_rounded, label: 'Qtde', value: '$qtyTxt$unitSuffix', colorScheme: cs),
        // Custo por unidade de uso do item (ex.: "R$ 0,0090/g").
        _InlineInfoPill(icon: Icons.request_quote_rounded, label: 'Custo unit.', value: (custoUnit == null || unitSuffix.isEmpty) ? custoUnitTxt : '$custoUnitTxt/${unitSuffix.trim()}', colorScheme: cs, calculated: true),
        _InlineInfoPill(icon: Icons.summarize_rounded, label: 'Custo na receita', value: custoIngTxt, colorScheme: cs, calculated: true),
      ],
    );
  }

  String _formatFixedPtBr(num value, int decimals) => value.toStringAsFixed(decimals).replaceAll('.', ',');

  String _formatCurrencyPtBr(num value, {int decimals = 2}) {
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }
}

class _MaterialInlineCostsRow extends StatelessWidget {
  const _MaterialInlineCostsRow({required this.row, this.alinharEsquerda = false});

  final Map<String, dynamic> row;

  /// Ao lado dos botões (tela larga): cards alinhados à esquerda, sob o nome.
  final bool alinharEsquerda;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final item = row['item'];
    num? custoUnit;
    String? unidadeTxt;
    if (item is Map) {
      final raw = item['custounitario'];
      custoUnit = raw is num ? raw : num.tryParse(raw?.toString() ?? '');

      final unidade = item['unidade'];
      if (unidade is Map) {
        unidadeTxt = unidade['unidade']?.toString().trim();
      } else if (unidade is List && unidade.isNotEmpty && unidade.first is Map) {
        unidadeTxt = (unidade.first as Map)['unidade']?.toString().trim();
      }
    }

    final qtyRaw = row['quantidade'];
    final qtyNum = qtyRaw is num ? qtyRaw : num.tryParse(qtyRaw?.toString() ?? '');
    final qtyTxt = qtyNum == null ? '—' : _formatFixedPtBr(qtyNum, 4);

    num? custoMat;
    final stored = row['customaterial'];
    custoMat = stored is num ? stored : num.tryParse(stored?.toString() ?? '');

    final storedIsZero = (custoMat != null && custoMat == 0);
    if ((custoMat == null || storedIsZero) && custoUnit != null && qtyNum != null) {
      final computed = custoUnit * qtyNum;
      if (custoMat == null || (storedIsZero && computed > 0)) custoMat = computed;
    }

    final unitSuffix = (unidadeTxt != null && unidadeTxt!.isNotEmpty && unidadeTxt != 'null') ? ' ${unidadeTxt!.trim()}' : '';
    final custoUnitTxt = custoUnit == null ? '—' : 'R\$ ${_formatCurrencyPtBr(custoUnit, decimals: 4)}';
    final custoMatTxt = custoMat == null ? '—' : 'R\$ ${_formatCurrencyPtBr(custoMat)}';

    return _LinhaDeCards(
      umaLinha: alinharEsquerda,
      children: [
        _InlineInfoPill(icon: Icons.scale_rounded, label: 'Qtde', value: '$qtyTxt$unitSuffix', colorScheme: cs),
        // Custo por unidade de uso do item (ex.: "R$ 0,0090/g").
        _InlineInfoPill(icon: Icons.request_quote_rounded, label: 'Custo unit.', value: (custoUnit == null || unitSuffix.isEmpty) ? custoUnitTxt : '$custoUnitTxt/${unitSuffix.trim()}', colorScheme: cs, calculated: true),
        _InlineInfoPill(icon: Icons.summarize_rounded, label: 'Custo na receita', value: custoMatTxt, colorScheme: cs, calculated: true),
      ],
    );
  }

  String _formatFixedPtBr(num value, int decimals) => value.toStringAsFixed(decimals).replaceAll('.', ',');

  String _formatCurrencyPtBr(num value, {int decimals = 2}) {
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }
}

class _DespesaVariavelInlineInfoRow extends StatelessWidget {
  const _DespesaVariavelInlineInfoRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final item = row['item'];
    num? custoUnit;
    String? unidadeTxt;
    if (item is Map) {
      final raw = item['custounitario'];
      custoUnit = raw is num ? raw : num.tryParse(raw?.toString() ?? '');

      final unidade = item['unidade'];
      if (unidade is Map) {
        unidadeTxt = unidade['unidade']?.toString().trim();
      } else if (unidade is List && unidade.isNotEmpty && unidade.first is Map) {
        unidadeTxt = (unidade.first as Map)['unidade']?.toString().trim();
      }
    }

    final consumoRaw = row['consumomensal'];
    final consumoNum = consumoRaw is num ? consumoRaw : num.tryParse(consumoRaw?.toString() ?? '');
    final consumoTxt = consumoNum == null ? '—' : _formatFixedPtBr(consumoNum, 4);

    final valorRaw = row['valormensal'];
    final valorNum = valorRaw is num ? valorRaw : num.tryParse(valorRaw?.toString() ?? '');
    final valorTxt = valorNum == null ? '—' : 'R\$ ${_formatCurrencyPtBr(valorNum)}';

    final unitClean = (unidadeTxt == null || unidadeTxt!.trim().isEmpty || unidadeTxt == 'null') ? null : unidadeTxt!.trim();
    final consumoSuffix = unitClean == null ? '' : ' $unitClean';

    final custoUnitTxt = custoUnit == null ? '—' : 'R\$ ${_formatCurrencyPtBr(custoUnit, decimals: 4)}';
    final unitSuffix = unitClean == null ? '' : '/$unitClean';

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _InlineInfoPill(icon: Icons.scale_rounded, label: 'Consumo mensal', value: '$consumoTxt$consumoSuffix', colorScheme: cs),
              const SizedBox(width: 8),
              _InlineInfoPill(icon: Icons.request_quote_rounded, label: 'Custo unit.', value: '$custoUnitTxt$unitSuffix', colorScheme: cs, calculated: true),
              const SizedBox(width: 8),
              _InlineInfoPill(icon: Icons.summarize_rounded, label: 'Total/mês', value: valorTxt, colorScheme: cs, calculated: true),
            ],
          ),
        ),
      ),
    );
  }

  String _formatFixedPtBr(num value, int decimals) => value.toStringAsFixed(decimals).replaceAll('.', ',');

  String _formatCurrencyPtBr(num value, {int decimals = 2}) {
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }
}

class _DespesaVariavelInlineInfoPills extends StatelessWidget {
  const _DespesaVariavelInlineInfoPills({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final item = row['item'];
    num? custoUnit;
    String? unidadeTxt;
    if (item is Map) {
      final raw = item['custounitario'];
      custoUnit = raw is num ? raw : num.tryParse(raw?.toString() ?? '');

      final unidade = item['unidade'];
      if (unidade is Map) {
        unidadeTxt = unidade['unidade']?.toString().trim();
      } else if (unidade is List && unidade.isNotEmpty && unidade.first is Map) {
        unidadeTxt = (unidade.first as Map)['unidade']?.toString().trim();
      }
    }

    final consumoRaw = row['consumomensal'];
    final consumoNum = consumoRaw is num ? consumoRaw : num.tryParse(consumoRaw?.toString() ?? '');
    final consumoTxt = consumoNum == null ? '—' : consumoNum.toStringAsFixed(4).replaceAll('.', ',');

    final valorRaw = row['valormensal'];
    final valorNum = valorRaw is num ? valorRaw : num.tryParse(valorRaw?.toString() ?? '');
    final valorTxt = valorNum == null ? '—' : 'R\$ ${_formatCurrencyPtBr(valorNum)}';

    final unitClean = (unidadeTxt == null || unidadeTxt!.trim().isEmpty || unidadeTxt == 'null') ? null : unidadeTxt!.trim();
    final consumoSuffix = unitClean == null ? '' : ' $unitClean';

    final custoUnitTxt = custoUnit == null ? '—' : 'R\$ ${_formatCurrencyPtBr(custoUnit, decimals: 4)}';
    final unitSuffix = unitClean == null ? '' : '/$unitClean';

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _InlineInfoPill(icon: Icons.scale_rounded, label: 'Consumo mensal', value: '$consumoTxt$consumoSuffix', colorScheme: cs),
        _InlineInfoPill(icon: Icons.request_quote_rounded, label: 'Custo unit.', value: '$custoUnitTxt$unitSuffix', colorScheme: cs, calculated: true),
        _InlineInfoPill(icon: Icons.summarize_rounded, label: 'Total/mês', value: valorTxt, colorScheme: cs, calculated: true),
      ],
    );
  }

  String _formatCurrencyPtBr(num value, {int decimals = 2}) {
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }
}

class _ItemInlineInfoPills extends StatelessWidget {
  const _ItemInlineInfoPills({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    String? marcaNome = _relatedNome(row['marca']);
    marcaNome ??= row['marcaid']?.toString().trim();
    if (marcaNome == 'null' || (marcaNome?.isEmpty ?? true)) marcaNome = null;

    String? tipoNome = _relatedNome(row['tipoitem']);
    tipoNome ??= row['tipoitemid']?.toString().trim();
    if (tipoNome == 'null' || (tipoNome?.isEmpty ?? true)) tipoNome = null;

    String? unidadeTxt = _relatedStringField(row['unidade'], 'unidade');
    unidadeTxt ??= row['unidadeid']?.toString().trim();
    if (unidadeTxt == 'null' || (unidadeTxt?.isEmpty ?? true)) unidadeTxt = null;

    // Fornecedor é opcional: sem fornecedor, o card não aparece.
    String? fornecedorNome = _relatedStringField(row['fornecedor'], 'nomefantasia');
    if (fornecedorNome == 'null') fornecedorNome = null;

    final rawCusto = row['custounitario'];
    final custoUnit = rawCusto is num ? rawCusto : num.tryParse(rawCusto?.toString() ?? '');
    final custoTxt = custoUnit == null ? null : 'R\$ ${_formatCurrencyPtBr(custoUnit, decimals: 4)}';
    final custoSuffix = (unidadeTxt == null) ? '' : '/${unidadeTxt!.trim()}';

    // Dados da compra (mesmo formato do relatório PDF): Qtde comprada na
    // unidade de conteúdo e valor pago. Sem valor (vazio/0), o card não aparece.
    final qtdeComprada = parsePtBrNumber(row['qtdecomprada']);
    final conteudoUnidade = _relatedStringField(row['conteudounidade'], 'unidade');
    final valorCompra = parsePtBrNumber(row['valorcompra']);

    // Item comprado: marca, fornecedor e dados da compra ficam nas Embalagens de
    // compra (os campos antigos do item não são mais atualizados).
    final comprado = (row['origem'] ?? 'C').toString().trim().toUpperCase() != 'P' && row['receitaid'] == null;
    if (comprado) {
      marcaNome = null;
      fornecedorNome = null;
    }

    final pills = <Widget>[];
    if (unidadeTxt != null) pills.add(_InlineInfoPill(icon: Icons.straighten_rounded, label: 'Unid', value: unidadeTxt!, colorScheme: cs));
    if (marcaNome != null) pills.add(_InlineInfoPill(icon: Icons.sell_rounded, label: 'Marca', value: marcaNome!, colorScheme: cs));
    if (tipoNome != null) pills.add(_InlineInfoPill(icon: Icons.category_rounded, label: 'Tipo', value: tipoNome!, colorScheme: cs));
    if (fornecedorNome != null) pills.add(_InlineInfoPill(icon: Icons.local_shipping_rounded, label: 'Fornecedor', value: fornecedorNome, colorScheme: cs));
    if (!comprado && qtdeComprada != null && qtdeComprada != 0) {
      final unidadeSuffix = (conteudoUnidade == null || conteudoUnidade == 'null') ? '' : ' $conteudoUnidade';
      pills.add(_InlineInfoPill(icon: Icons.inventory_2_rounded, label: 'Qtde comprada', value: '${formatPtBrMoneyThousands(qtdeComprada)}$unidadeSuffix', colorScheme: cs));
    }
    if (!comprado && valorCompra != null && valorCompra != 0) {
      pills.add(_InlineInfoPill(icon: Icons.shopping_cart_rounded, label: 'Valor compra', value: formatPtBrCurrency(valorCompra), colorScheme: cs));
    }
    if (custoTxt != null) pills.add(_InlineInfoPill(icon: Icons.request_quote_rounded, label: 'Custo unit.', value: '$custoTxt$custoSuffix', colorScheme: cs, calculated: true));
    final apelidos = _itemApelidos(row);
    if (apelidos.isNotEmpty) {
      pills.add(_InlineInfoPill(icon: Icons.label_rounded, label: apelidos.length == 1 ? 'Apelido' : 'Apelidos', value: apelidos.join(', '), colorScheme: cs));
    }
    // Três custos: compra nova mudou o último/médio e falta escolher o custo em uso.
    if (row['custorevisar'] == true) {
      pills.add(_InlineInfoPill(
        icon: Icons.warning_amber_rounded,
        label: '',
        value: 'Custo a revisar',
        colorScheme: cs,
        backgroundColor: AppStatusColors.lucroAtencaoBackground,
        foregroundColor: Colors.white,
      ));
    }

    if (pills.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: pills,
      ),
    );
  }

  String? _relatedNome(Object? related) {
    if (related is Map) {
      final nome = related['nome']?.toString().trim();
      return (nome == null || nome.isEmpty) ? null : nome;
    }
    if (related is List && related.isNotEmpty) {
      final first = related.first;
      if (first is Map) {
        final nome = first['nome']?.toString().trim();
        return (nome == null || nome.isEmpty) ? null : nome;
      }
    }
    return null;
  }

  String? _relatedStringField(Object? related, String field) {
    if (related is Map) {
      final v = related[field]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }
    if (related is List && related.isNotEmpty) {
      final first = related.first;
      if (first is Map) {
        final v = first[field]?.toString().trim();
        return (v == null || v.isEmpty) ? null : v;
      }
    }
    return null;
  }

  String _formatCurrencyPtBr(num value, {int decimals = 2}) {
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }
}

class _ReceitaInlineCostsRow extends StatelessWidget {
  const _ReceitaInlineCostsRow({required this.row, this.alinharEsquerda = false});

  final Map<String, dynamic> row;

  /// Ao lado dos botões (tela larga): cards alinhados à esquerda, sob o nome.
  final bool alinharEsquerda;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    // Preferir os campos persistidos na tabela `receita`.
    final ing = row['custototalingrediente'] ?? row['_custo_total_ingredientes'];
    final mat = row['custototalmaterial'] ?? row['_custo_total_materiais'];
    final total = row['custoreceita'] ?? row['_custo_total_receita'];

    final ingTxt = _formatCurrency(ing);
    final matTxt = _formatCurrency(mat);
    final totalTxt = _formatCurrency(total);

    // Qtd receita (rendimento) + unidade, ex.: "1,5 kg".
    final qtdNum = parsePtBrNumber(row['qtdreceita']);
    final qtdNumTxt = qtdNum == null ? null : _formatCurrency(qtdNum, decimals: qtdNum % 1 == 0 ? 0 : 2);
    final unidadeRel = row['unidade'];
    final unidadeMap = unidadeRel is List ? (unidadeRel.isEmpty ? null : unidadeRel.first) : unidadeRel;
    final unidadeTxt = unidadeMap is Map ? unidadeMap['unidade']?.toString().trim() : null;
    final qtdTxt = qtdNumTxt == null
        ? null
        : (unidadeTxt == null || unidadeTxt.isEmpty || unidadeTxt == 'null') ? qtdNumTxt : '$qtdNumTxt $unidadeTxt';

    if (qtdTxt == null && ingTxt == null && matTxt == null && totalTxt == null) return const SizedBox.shrink();

    Widget pill({required IconData icon, required String label, required String value, bool emphasize = false}) =>
        _InlineInfoPill(icon: icon, label: label, value: value, colorScheme: cs, calculated: true, total: emphasize);

    // Sem caixa em volta (economiza espaço), como os cards de ingredientes.
    return _LinhaDeCards(
      umaLinha: alinharEsquerda,
      children: [
        if (qtdTxt != null) _InlineInfoPill(icon: Icons.scale_rounded, label: 'Qtd', value: qtdTxt, colorScheme: cs),
        if (ingTxt != null) pill(icon: Icons.restaurant_rounded, label: 'Ing', value: 'R\$ $ingTxt'),
        if (matTxt != null) pill(icon: Icons.handyman_rounded, label: 'Mat', value: 'R\$ $matTxt'),
        if (totalTxt != null) pill(icon: Icons.receipt_long_rounded, label: 'Tot', value: 'R\$ $totalTxt', emphasize: true),
      ],
    );
  }

  String? _formatCurrency(Object? value, {int decimals = 2}) {
    if (value == null) return null;
    final n = value is num ? value : num.tryParse(value.toString());
    if (n == null) return null;

    final negative = n < 0;
    final fixed = n.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }
}

class _KitInlineInfoRow extends StatefulWidget {
  const _KitInlineInfoRow({
    required this.row,
    this.impostoPct,
    this.taxaMotoboyPct,
    this.taxaPixPct,
    this.taxaCartaoPct,
    this.deliveries = const [],
    this.precos = const {},
    this.custo,
  });

  final Map<String, dynamic> row;

  /// Valores exibidos no topo da lista de kits (cards Imposto, Taxa motoboy, PIX e cartão).
  final num? impostoPct;
  final num? taxaMotoboyPct;
  final num? taxaPixPct;
  final num? taxaCartaoPct;

  /// Deliveries ativos da empresa logada: uma linha por delivery em cada kit.
  final List<_KitDelivery> deliveries;

  /// Preços praticados por canal e forma de pagamento (chave de [kitPrecoChave]),
  /// ao lado do valor de lista.
  final Map<String, KitPrecoPraticado> precos;

  /// Custo do kit, para o lucro líquido (null = ainda não carregou).
  final VendasCusto? custo;

  @override
  State<_KitInlineInfoRow> createState() => _KitInlineInfoRowState();
}

class _KitInlineInfoRowState extends State<_KitInlineInfoRow> {
  Future<KitTotals?>? _future;

  /// Últimos totais carregados de cada kit. Ao recarregar a lista (ou recriar o
  /// card ao destacar o kit), mostra estes valores enquanto busca os novos, em
  /// vez de "Carregando totais…": assim o card não encolhe e cresce de novo, o
  /// que tirava da tela o kit em destaque na volta das janelas.
  static final Map<int, KitTotals> _ultimosTotais = {};

  @override
  void initState() {
    super.initState();
    _prime();
  }

  @override
  void didUpdateWidget(covariant _KitInlineInfoRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Recarrega os totais quando a linha muda (outro kit ou lista recarregada do banco,
    // ex.: ao voltar da tela de edição do kit com produtos/embalagens alterados).
    if (!identical(oldWidget.row, widget.row)) _prime();
  }

  void _prime() {
    final id = widget.row['kitid'];
    if (id is! num) {
      _future = null;
      return;
    }
    // Keep totals loading independent from the list fetch. This avoids needing
    // extra columns in `kit` and keeps the UI consistent with the edit screen.
    final empresaRaw = widget.row['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : context.read<AppSessionController>().empresaId;
    final kitId = id.toInt();
    _future = KitService().loadTotals(kitId, empresaId: empresaId).then<KitTotals?>((v) {
      _ultimosTotais[kitId] = v;
      return v;
    }).catchError((_) => null);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final desc = widget.row['descricao']?.toString().trim();

    Widget descriptionChip() => _DescricaoChip(texto: desc);

    final future = _future;
    Widget totalsRow() {
      if (future == null) return const SizedBox.shrink();
      final kitId = widget.row['kitid'];
      return FutureBuilder<KitTotals?>(
        future: future,
        initialData: kitId is num ? _ultimosTotais[kitId.toInt()] : null,
        builder: (context, snap) {
          final totals = snap.data;
          if (snap.connectionState == ConnectionState.waiting && totals == null) {
            return Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 10),
                  Text('Carregando totais…', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25)),
                ],
              ),
            );
          }

          final prod = totals?.totalKitComTaxa;
          // O I.R. não é mais exibido por kit (só entra no cálculo do valor de lista do site).
          if (prod == null) return const SizedBox.shrink();
          // Valor de lista = valor total do kit / (1 - soma das taxas do canal/100),
          // usando os percentuais exibidos no topo da lista. O Site tem dois
          // valores: PIX e cartão de crédito (a taxa da forma entra na soma); cada
          // app tem um só, pago no app (taxa total do app + imposto).
          // Sem imposto cadastrado não há valor de lista.
          final imposto = widget.impostoPct;
          num? valorLista(List<num?> taxasCanal, KitFormaPagamento f) =>
              imposto == null ? null : calcularValorDeLista(prod, [imposto, ...taxasCanal, kitTaxaFormaPct(f, widget.taxaPixPct, widget.taxaCartaoPct)]);

          // Canais (Site + deliveries ativos), cada um com sua cor: faixa à esquerda
          // na grade (tela larga) e nos blocos (celular). Kit só delivery: sem Site.
          final soDelivery = kitSomenteDelivery(widget.row);
          final canais = <_KitCanalLinha>[
            if (!soDelivery)
            _KitCanalLinha(
              deliveryId: null,
              nome: 'Site',
              icon: Icons.storefront_rounded,
              cor: cs.primary,
              taxaPct: widget.taxaMotoboyPct ?? 0,
              taxaRotulo: 'motoboy',
              taxasCanal: [widget.taxaMotoboyPct ?? 0],
            ),
            for (var i = 0; i < widget.deliveries.length; i++)
              _KitCanalLinha(
                deliveryId: widget.deliveries[i].deliveryId,
                nome: widget.deliveries[i].nome,
                icon: Icons.delivery_dining_rounded,
                cor: _kitCoresCanal[i % _kitCoresCanal.length],
                taxaPct: widget.deliveries[i].taxaPct,
                taxaRotulo: 'total app',
                taxasCanal: [widget.deliveries[i].taxaPct],
              ),
          ];

          final textTheme = Theme.of(context).textTheme;
          String data(DateTime dt) => '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
          String lista(num? v) => v == null ? '—' : formatPtBrCurrency(v);
          String pct(num? v) => v == null ? '—' : '${formatPtBrMoney(v, decimalDigits: 2)}%';
          final valorStyle = textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface);

          // Preço praticado (digitado): chip verde-jade como o preço definido do
          // produto; âmbar se ficar abaixo do valor de lista (arredondamento não
          // conta); "—" se não informado. A data da última atualização vai junto.
          Widget praticado(_KitCanalLinha c, KitFormaPagamento f, num? valorDeLista, {bool comRotulo = false}) {
            final preco = widget.precos[kitPrecoChave(c.deliveryId, f)];
            if (preco == null) {
              return Text(comRotulo ? 'Praticado —' : '—', style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant));
            }
            final abaixo = valorDeLista != null && precoDefinidoAbaixoDoCalculado(preco.valor, valorDeLista);
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: abaixo ? AppStatusColors.lucroAtencaoBackground : AppStatusColors.precoVendaBackground,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              // Valor em cima; data da última atualização embaixo, em letra menor.
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${comRotulo ? 'Praticado ' : ''}${formatPtBrCurrency(preco.valor)}',
                    style: textTheme.bodySmall?.copyWith(color: AppStatusColors.onCalculatedValue, fontWeight: FontWeight.w600),
                  ),
                  if (preco.atualizadoEm != null)
                    Text(
                      data(preco.atualizadoEm!),
                      style: textTheme.labelSmall?.copyWith(color: AppStatusColors.onCalculatedValue.withValues(alpha: 0.8), fontSize: 10),
                    ),
                ],
              ),
            );
          }

          // Lucro líquido: preço praticado - imposto e taxas do canal - custo dos
          // produtos (com despesas) e das embalagens. A taxa administrativa fica
          // para a empresa e conta como lucro (igual ao Faturamento e Lucro).
          // Toque (ou mouse em cima) mostra a conta.
          Widget lucroLiquido(_KitCanalLinha c, KitFormaPagamento f, {bool comRotulo = false}) {
            final custo = widget.custo;
            final preco = widget.precos[kitPrecoChave(c.deliveryId, f)]?.valor;
            // Item sem custo no cadastro: o lucro sairia maior que o real.
            final semCusto = custo?.semCusto ?? const <String>{};
            final l = custo?.lucroLiquido(preco, [imposto, ...c.taxasCanal, kitTaxaFormaPct(f, widget.taxaPixPct, widget.taxaCartaoPct)]);
            if (l == null) {
              final traco = Text(comRotulo ? 'Lucro líquido —' : '—', style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant));
              final motivo = semCusto.isNotEmpty
                  ? 'Falta o custo de: ${semCusto.join(', ')}'
                  : preco == null
                      ? 'Informe o preço praticado para ver o lucro'
                      : null;
              return motivo == null ? traco : Tooltip(message: motivo, triggerMode: TooltipTriggerMode.tap, child: traco);
            }
            // Não separa o valor do R$ na quebra de linha do celular.
            String junto(String t) => t.replaceAll(' ', '\u00A0');
            final reais = formatPtBrCurrency(l.valor);
            final percentual = l.percentualTexto;
            final cor = AppStatusColors.onCalculatedValue;
            return Tooltip(
              triggerMode: TooltipTriggerMode.tap,
              showDuration: const Duration(seconds: 20),
              message: [
                'Preço praticado: ${formatPtBrCurrency(l.preco)}',
                '- Imposto e taxas (${pct(l.taxasPct)}): ${formatPtBrCurrency(l.taxas)}',
                '- Custo dos produtos: ${formatPtBrCurrency(custo!.producao)}',
                for (final (:doce, :valor) in custo.docesPorCusto)
                  '      ${formatarQuantidade(doce.quantidade)} × ${doce.nome}: ${junto(formatPtBrCurrency(valor))}'
                      '${doce.quantidade == 1 ? '' : ' ${junto('(${formatPtBrCurrency(doce.unitario)} cada)')}'}',
                '- Despesas fixas e variáveis: ${formatPtBrCurrency(custo.despesas)}',
                '- Embalagens: ${formatPtBrCurrency(custo.embalagens)}',
                '= Lucro líquido: $reais ($percentual sobre o custo)',
                if (custo.semRateio.isNotEmpty) 'Sem despesas no rateio: ${custo.semRateio.join(', ')}',
              ].join('\n'),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: l.valor < 0 ? AppStatusColors.lucroPrejuizoBackground : AppStatusColors.calculatedValueBackground,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: comRotulo
                    ? Text('Lucro líquido $reais ($percentual)', style: textTheme.bodySmall?.copyWith(color: cor))
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(reais, style: textTheme.bodySmall?.copyWith(color: cor, fontWeight: FontWeight.w600)),
                          Text(percentual, style: textTheme.labelSmall?.copyWith(color: cor.withValues(alpha: 0.8), fontSize: 10)),
                        ],
                      ),
              ),
            );
          }

          final totalKit = Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _InlineInfoPill(
                  icon: Icons.shopping_bag_rounded,
                  label: 'Valor total do kit - R\$',
                  value: formatPtBrCurrency(prod),
                  colorScheme: cs,
                  total: true,
                ),
                if (soDelivery) const CountBadge('Somente delivery', dense: true, outlined: true),
              ],
            ),
          );

          // Tela larga: grade com uma linha por canal e as colunas
          // Taxa | Lista, Praticado e Lucro líquido do PIX | os mesmos do cartão.
          Widget grade() {
            final borda = BorderSide(color: cs.outline.withValues(alpha: 0.18), width: 0.6);
            Widget cab(String t, {bool esquerda = false}) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Text(
                    t,
                    textAlign: esquerda ? TextAlign.left : TextAlign.right,
                    style: textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                  ),
                );
            Widget cel(Widget w) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  child: Align(alignment: Alignment.centerRight, child: w),
                );
            return Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
              ),
              clipBehavior: Clip.antiAlias,
              // Kit só delivery: sem as colunas do cartão (só o Site tem).
              child: Table(
                columnWidths: {
                  0: const FlexColumnWidth(1.9),
                  1: const FlexColumnWidth(1.2),
                  2: const FlexColumnWidth(1.5),
                  3: const FlexColumnWidth(1.7),
                  4: const FlexColumnWidth(1.7),
                  if (!soDelivery) 5: const FlexColumnWidth(1.5),
                  if (!soDelivery) 6: const FlexColumnWidth(1.7),
                  if (!soDelivery) 7: const FlexColumnWidth(1.7),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  TableRow(
                    decoration: BoxDecoration(border: Border(bottom: borda)),
                    children: [
                      cab('Canal', esquerda: true),
                      cab('Taxa'),
                      cab(soDelivery ? 'Lista app' : 'Lista PIX / app'),
                      cab(soDelivery ? 'Praticado app' : 'Praticado PIX / app'),
                      cab(soDelivery ? 'Lucro líquido app' : 'Lucro líquido PIX / app'),
                      if (!soDelivery) cab('Lista cartão'),
                      if (!soDelivery) cab('Praticado cartão'),
                      if (!soDelivery) cab('Lucro líquido cartão'),
                    ],
                  ),
                  for (var i = 0; i < canais.length; i++)
                    TableRow(
                      decoration: BoxDecoration(border: i == canais.length - 1 ? null : Border(bottom: borda)),
                      children: [
                        // Faixa colorida do canal + ícone e nome.
                        TableCell(
                          verticalAlignment: TableCellVerticalAlignment.fill,
                          child: Container(
                            decoration: BoxDecoration(border: Border(left: BorderSide(color: canais[i].cor, width: 4))),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                            alignment: Alignment.centerLeft,
                            child: Row(
                              children: [
                                Icon(canais[i].icon, size: 16, color: canais[i].cor),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    canais[i].nome,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        cel(Text(pct(canais[i].taxaPct), style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                        for (final f in kitFormasDoCanal(canais[i].deliveryId)) ...[
                          cel(Text(lista(valorLista(canais[i].taxasCanal, f)), style: valorStyle)),
                          cel(praticado(canais[i], f, valorLista(canais[i].taxasCanal, f))),
                          cel(lucroLiquido(canais[i], f)),
                        ],
                        // App de delivery: preço único; colunas do cartão vazias.
                        if (canais[i].deliveryId != null && !soDelivery) ...[const SizedBox.shrink(), const SizedBox.shrink(), const SizedBox.shrink()],
                      ],
                    ),
                ],
              ),
            );
          }

          // Celular: um bloco por canal (faixa colorida, nome e taxa) com as
          // linhas PIX e cartão (Site) ou a linha única do app, cada uma com o
          // valor de lista e o praticado.
          Widget blocos() => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final c in canais)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                        border: Border(left: BorderSide(color: c.cor, width: 4)),
                      ),
                      // stretch: as linhas PIX/cartão ocupam a largura toda (praticado à direita).
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(c.icon, size: 16, color: c.cor),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  c.nome,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text('· taxa ${c.taxaRotulo} ${pct(c.taxaPct)}', style: textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                            ],
                          ),
                          for (final f in kitFormasDoCanal(c.deliveryId)) ...[
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: AppSpacing.sm,
                                runSpacing: 4,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(f.icon, size: 14, color: cs.onSurfaceVariant),
                                      const SizedBox(width: 4),
                                      Text(switch (f) { KitFormaPagamento.pix => 'PIX ', KitFormaPagamento.cartao => 'Cartão ', KitFormaPagamento.app => 'Pago no app ' }, style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                                      Text(lista(valorLista(c.taxasCanal, f)), style: valorStyle),
                                    ],
                                  ),
                                  praticado(c, f, valorLista(c.taxasCanal, f), comRotulo: true),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Align(alignment: Alignment.centerRight, child: lucroLiquido(c, f, comRotulo: true)),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              totalKit,
              // Sem imposto cadastrado não há valor de lista: mostra só o total.
              if (imposto != null) ...[
                const SizedBox(height: 6),
                LayoutBuilder(builder: (context, box) => box.maxWidth < 720 ? blocos() : grade()),
              ],
            ],
          );
        },
      );
    }

    final hasDesc = desc != null && desc.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasDesc) descriptionChip(),
        if (hasDesc) const SizedBox(height: 6),
        totalsRow(),
      ],
    );
  }
}

/// Descrição completa (kit/produto) em um card abaixo do nome: quebra em várias
/// linhas e mantém as quebras de linha digitadas.
class _DescricaoChip extends StatelessWidget {
  const _DescricaoChip({required this.texto, this.icon = Icons.inventory_2_rounded});
  final String? texto;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final desc = texto?.trim();
    if (desc == null || desc.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: cs.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              desc,
              softWrap: true,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }
}

/// Produto: dados em cards numa única linha (encolhe para caber em telas estreitas).
class _ProdutoInlineInfoPills extends StatelessWidget {
  const _ProdutoInlineInfoPills({
    required this.row,
    this.semEspacoTopo = false,
    this.comIdentificacao = true,
    this.comChips = true,
    this.comGrade = true,
  });

  /// Mostra os chips (dados da categoria).
  final bool comChips;

  /// Mostra a grade de valores.
  final bool comGrade;

  final Map<String, dynamic> row;

  /// Logo abaixo do nome: sem o espaço de cima.
  final bool semEspacoTopo;

  /// Inclui os cards Código e Categoria (no celular; em tela larga eles ficam
  /// ao lado do nome, ver [identificacao]).
  final bool comIdentificacao;

  /// Cards Código e Categoria do produto.
  static List<Widget> identificacao(Map<String, dynamic> row, ColorScheme cs) {
    final ncm = _ncmTexto(row['ncm']);
    final codigo = row['codigo']?.toString().trim();
    final categoria = row['categoria'];
    final categoriaNome = categoria is Map ? categoria['nome']?.toString().trim() : null;
    return [
      // Código com a mesma cor da Categoria; ambos compactos (como na Precificação).
      if (codigo != null && codigo.isNotEmpty)
        _InlineInfoPill(
          icon: Icons.tag_rounded,
          label: 'Código',
          value: codigo,
          colorScheme: cs,
          backgroundColor: AppStatusColors.categoriaBackground,
          foregroundColor: AppStatusColors.onCategoria,
          compacto: true,
        ),
      if (categoriaNome != null && categoriaNome.isNotEmpty)
        _InlineInfoPill(
          icon: Icons.category_rounded,
          label: 'Categoria',
          value: categoriaNome,
          colorScheme: cs,
          backgroundColor: AppStatusColors.categoriaBackground,
          foregroundColor: AppStatusColors.onCategoria,
          compacto: true,
        ),
      if (ProdutoRevenda.ehRevenda(row))
        _InlineInfoPill(
          icon: Icons.storefront_rounded,
          label: 'Tipo',
          value: 'Revenda',
          colorScheme: cs,
          compacto: true,
        ),
      _InlineInfoPill(
        icon: Icons.qr_code_2_rounded,
        label: 'NCM',
        value: ncm,
        colorScheme: cs,
        compacto: true,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final categoria = row['categoria'];
    final cat = categoria is Map ? categoria : null;

    String? pct(Object? v) {
      final n = parsePtBrNumber(v);
      return n == null ? null : '${formatPtBrMoney(n)}%';
    }

    String qtdTxt(num v) => v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : formatPtBrMoney(v);

    final rateioTxt = pct(cat?['percentualrateiodespesa']);
    final margemPct = parsePtBrNumber(cat?['percentuallucro']);
    final margemTxt = pct(cat?['percentuallucro']);
    final producaoMes = parsePtBrNumber(cat?['quantidadeproducaomes']);

    // Dados da categoria: mesma cor dos chips da Precificação.
    Widget categoriaPill(IconData icon, String label, String value) => _InlineInfoPill(
          icon: icon,
          label: label,
          value: value,
          colorScheme: cs,
          backgroundColor: cs.tertiaryContainer,
          foregroundColor: cs.onTertiaryContainer,
          fontWeight: FontWeight.w700,
          compacto: true,
        );

    // 1) Chips de identificação e dados da categoria (como na Precificação).
    final chips = <Widget>[
      if (comIdentificacao) ...identificacao(row, cs),
      if (producaoMes != null) categoriaPill(Icons.calendar_month_rounded, 'Produção mensal', qtdTxt(producaoMes)),
      if (rateioTxt != null) categoriaPill(Icons.pie_chart_rounded, 'Rateio despesa', rateioTxt),
      if (margemTxt != null) categoriaPill(Icons.trending_up_rounded, 'Margem lucro', margemTxt),
    ];

    // 2) Grade fixa de valores (mesmos cálculos e cores da Precificação).
    num? valor(String key) => parsePtBrNumber(row[key]);
    String moeda(num? v) => v == null ? '—' : formatPtBrCurrency(v);

    final custoProducao = valor('_custo_producao');
    final revenda = ProdutoRevenda.ehRevenda(row);
    final qtd = revenda ? null : valor('qtdproduzida');
    final custoUn = valor('_custo_unitario');
    final fixaUn = valor('_despesa_fixa_un');
    final variavelUn = valor('_despesa_variavel_un');
    final precoCalculado = valor('_preco_calculado_un');
    final precoDefinido = valor('valorvenda');
    final base = (custoUn ?? 0) + (fixaUn ?? 0) + (variavelUn ?? 0);
    final lucroAtual = (precoDefinido == null || base == 0) ? null : ((precoDefinido / base) - 1.0) * 100.0;
    final lucroTxt = lucroAtual == null ? '—' : '${lucroAtual >= 0 ? '+' : '-'}${formatPtBrMoney(lucroAtual.abs())}%';
    final atualizadoEm = _dataHora(row['dataatualizacaovalorvenda']);

    final metricas = <Widget>[
      _ProdutoMetric(label: revenda ? 'Custo do item' : 'Custo de produção', value: moeda(custoProducao), total: true),
      _ProdutoMetric(label: 'Qtd produzida', value: qtd == null ? '—' : qtdTxt(qtd)),
      _ProdutoMetric(label: revenda ? 'Custo / un.' : 'Custo produção / un.', value: moeda(custoUn), calculated: true),
      _ProdutoMetric(label: 'Despesa fixa / un.', value: moeda(fixaUn), calculated: true),
      _ProdutoMetric(label: 'Despesa variável / un.', value: moeda(variavelUn), calculated: true),
      _ProdutoMetric(label: 'Preço venda calculado / un.', value: moeda(precoCalculado), total: true),
      // Preço definido em verde-jade (mesma cor do card Preço de venda nos kits).
      _ProdutoMetric(
        label: 'Preço venda definido / un.',
        value: moeda(precoDefinido),
        backgroundColor: precoDefinido == null ? null : AppStatusColors.precoVendaBackground,
      ),
      _ProdutoMetric(
        label: 'Lucro atual - %',
        value: lucroTxt,
        calculated: true,
        // Prejuízo (< 0) em bordô; atenção (abaixo da margem da categoria) em âmbar.
        backgroundColor: switch (lucroAtual) {
          final p? when p < 0 => AppStatusColors.lucroPrejuizoBackground,
          // Âmbar só se o definido estiver de fato abaixo do calculado (arredondamento não conta).
          final p? when margemPct != null &&
                  p < margemPct &&
                  precoDefinido != null &&
                  precoCalculado != null &&
                  precoDefinidoAbaixoDoCalculado(precoDefinido, precoCalculado) =>
            AppStatusColors.lucroAtencaoBackground,
          _ => null,
        },
      ),
      _ProdutoMetric(label: 'Preço venda atualizado em', value: atualizadoEm ?? '—'),
    ];

    return Padding(
      padding: EdgeInsets.only(top: semEspacoTopo ? 2 : 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Chips sempre no mesmo tamanho de fonte: quebram linha em vez de encolher.
          if (comChips && chips.isNotEmpty) Wrap(spacing: AppSpacing.sm, runSpacing: 6, children: chips),
          if (comChips && comGrade) const SizedBox(height: 8),
          if (comGrade)
          LayoutBuilder(
            builder: (context, constraints) {
              // Número fixo de colunas por faixa de largura: os cards mantêm a
              // posição e só esticam/encolhem (como na Precificação).
              final w = constraints.maxWidth;
              final List<List<Widget>> linhas;
              if (w >= 640) {
                linhas = [metricas.sublist(0, 5), metricas.sublist(5)];
              } else {
                final colunas = w >= 420 ? 3 : 2;
                linhas = [
                  for (var i = 0; i < metricas.length; i += colunas)
                    metricas.sublist(i, i + colunas > metricas.length ? metricas.length : i + colunas),
                ];
              }
              // Tela larga: 5 cards na 1ª linha e 4 na 2ª, ocupando a largura toda
              // (como na Precificação). Grade menor: colunas iguais em todas as linhas.
              final colunasMax = linhas.first.length;
              int colunasDa(int l) => w >= 640 ? linhas[l].length : colunasMax;
              return Column(
                children: [
                  for (var l = 0; l < linhas.length; l++) ...[
                    if (l > 0) const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < colunasDa(l); i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(child: i < linhas[l].length ? linhas[l][i] : const SizedBox.shrink()),
                        ],
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  static String? _dataHora(Object? raw) {
    final dt = raw is DateTime ? raw : DateTime.tryParse(raw?.toString().trim() ?? '');
    if (dt == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }
}

/// Card de valor da grade do Produto: rótulo em cima e valor embaixo,
/// centralizados (mesmo padrão dos cards da Precificação).
class _ProdutoMetric extends StatelessWidget {
  const _ProdutoMetric({
    required this.label,
    required this.value,
    this.calculated = false,
    this.total = false,
    this.backgroundColor,
  });

  final String label;
  final String value;
  final bool calculated;
  final bool total;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final calc = calculated || total;
    // Fundo colorido (ex.: verde-jade do preço definido): texto claro, como nos calculados.
    final claro = calc || backgroundColor != null;
    final labelColor = claro ? AppStatusColors.onCalculatedValue.withValues(alpha: 0.85) : cs.onSurfaceVariant;
    final corValor = claro ? AppStatusColors.onCalculatedValue : cs.onSurface;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: backgroundColor ?? (calc ? AppStatusColors.calculatedValueBackground : cs.surfaceContainerHighest),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: total
            ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth)
            : Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, maxLines: 1, style: theme.textTheme.labelSmall?.copyWith(color: labelColor, fontSize: 10, height: 1.0)),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: theme.textTheme.titleSmall?.copyWith(color: corValor, fontSize: 13.5, fontWeight: FontWeight.normal, height: 1.0),
            ),
          ),
        ],
      ),
    );
  }
}

/// Delivery ativo da empresa (empresadelivery + delivery.nome) usado na lista de kits.
/// Cores dos deliveries na lista de kits (faixa à esquerda de cada canal);
/// o Site usa a cor primária do tema. Repete se houver mais deliveries.
const List<Color> _kitCoresCanal = [
  Color(0xFF7F77DD), // violeta
  Color(0xFF1D9E75), // verde-água
  Color(0xFF378ADD), // azul
  Color(0xFFD4537E), // rosa
  Color(0xFFBA7517), // âmbar
];

/// Canal exibido no card do kit (Site ou delivery), com a cor da faixa e as
/// taxas que entram no valor de lista (além do imposto e da taxa da forma).
class _KitCanalLinha {
  const _KitCanalLinha({
    required this.deliveryId,
    required this.nome,
    required this.icon,
    required this.cor,
    required this.taxaPct,
    required this.taxaRotulo,
    required this.taxasCanal,
  });
  final int? deliveryId;
  final String nome;
  final IconData icon;
  final Color cor;
  final num? taxaPct;
  final String taxaRotulo;
  final List<num?> taxasCanal;
}

class _KitDelivery {
  const _KitDelivery({this.deliveryId, required this.nome, this.taxaPct});
  final int? deliveryId;
  final String nome;
  final num? taxaPct;
}

/// Mantido por compatibilidade: delega ao componente compartilhado [InfoPill].
/// NCM para exibir: 8 dígitos no formato 0000.00.00; vazio vira um traço.
String _ncmTexto(Object? valor) {
  final bruto = (valor ?? '').toString().trim();
  final d = bruto.replaceAll(RegExp(r'\D'), '');
  if (d.length == 8) return '${d.substring(0, 4)}.${d.substring(4, 6)}.${d.substring(6)}';
  return bruto.isEmpty ? '—' : bruto;
}

class _InlineInfoPill extends StatelessWidget {
  const _InlineInfoPill({
    this.icon,
    required this.label,
    required this.value,
    required this.colorScheme,
    this.emphasize = false,
    this.backgroundColor,
    this.foregroundColor,
    this.calculated = false,
    this.total = false,
    this.fontWeight,
    this.compacto = false,
  });

  final IconData? icon;
  final String label;
  final String value;
  final ColorScheme colorScheme;
  final bool emphasize;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final FontWeight? fontWeight;
  final bool compacto;

  /// Valor calculado pelo app: card ameixa padrão.
  final bool calculated;

  /// Total calculado: card ameixa com borda dourado-mel.
  final bool total;

  @override
  Widget build(BuildContext context) => InfoPill(
        icon: icon,
        label: label,
        value: value,
        emphasize: emphasize,
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        calculated: calculated,
        total: total,
        fontWeight: fontWeight,
        compacto: compacto,
      );
}

/// Cabeçalho da lista: título + botões (PDF/Atualizar/Novo).
/// Em tela larga ficam lado a lado; em tela estreita (celular) o título ocupa
/// a linha inteira e os botões vão para a linha de baixo, alinhados à direita
/// e quebrando entre si se precisar — antes, os botões empurravam o título
/// até sobrar uma letra e, no Item, passavam da borda da tela.
class _ListHeader extends StatelessWidget {
  const _ListHeader({required this.title, required this.actions});

  final Widget title;
  final Widget actions;

  /// Abaixo desta largura o título e os botões ficam em linhas separadas.
  static const double _larguraMinimaLadoALado = 560;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < _larguraMinimaLadoALado) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title,
              const SizedBox(height: AppSpacing.sm),
              Align(alignment: Alignment.centerRight, child: actions),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: title),
            const SizedBox(width: AppSpacing.md),
            actions,
          ],
        );
      },
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({
    super.key,
    required this.definition,
    required this.row,
    required this.onEdit,
    required this.onDelete,
    this.onRefreshRequested,
    this.onCopy,
    this.onPdf,
    this.onControlarEstoque,
    this.onAbrirTela,
    this.onDestacar,
    this.onVoltarDestaque,
    this.onPrecoVenda,
    this.kitImpostoPct,
    this.kitTaxaMotoboyPct,
    this.kitTaxaPixPct,
    this.kitTaxaCartaoPct,
    this.kitDeliveries = const [],
    this.kitPrecos = const {},
    this.kitCusto,
    this.highlighted = false,
    this.posicao,
  });

  final CadastroDefinition definition;
  final Map<String, dynamic> row;

  /// Registro que acabou de ser editado: borda laranja e fundo levemente tingido.
  final bool highlighted;

  /// Posição na lista exibida (ex.: "12 de 35"); null = não mostrar.
  final String? posicao;

  /// Listas de uma linha só (só o nome): posição na mesma linha dos botões,
  /// desde que a tela comporte o nome inteiro (até 30 caracteres); senão,
  /// abaixo dos botões. Demais listas: sempre abaixo dos botões.
  bool _posicaoNaLinha(BuildContext context) {
    final largura = MediaQuery.sizeOf(context).width;
    switch (definition.keyName) {
      case 'marca':
      case 'unidade':
        return largura >= 600;
      // Despesas Fixas: a linha também tem o card de custo (até 190px).
      case 'rateiodespesa':
        return largura >= 760;
      default:
        return false;
    }
  }

  /// Kit: imposto e taxa motoboy exibidos no topo da lista (empresa logada).
  final num? kitImpostoPct;
  final num? kitTaxaMotoboyPct;
  final num? kitTaxaPixPct;
  final num? kitTaxaCartaoPct;
  final List<_KitDelivery> kitDeliveries;

  /// Kit: preços praticados deste kit por canal e forma de pagamento (chave de [kitPrecoChave]).
  final Map<String, KitPrecoPraticado> kitPrecos;

  /// Kit: custo do kit, para o lucro líquido por canal (null = ainda não carregou).
  final VendasCusto? kitCusto;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onRefreshRequested;

  /// Receita: copia para uma nova receita (com ingredientes e materiais).
  final VoidCallback? onCopy;

  /// Receita: PDF só desta receita.
  final VoidCallback? onPdf;

  /// Receita: liga/desliga o estoque próprio do que ela faz.
  final VoidCallback? onControlarEstoque;

  /// Receita: abre uma tela filha (Ingredientes/Materiais) pela rota,
  /// deixando a receita em destaque na volta.
  final Future<void> Function(String rota)? onAbrirTela;

  /// Deixa o registro em destaque (ex.: Kit ao abrir Imagens/Valor unitário).
  final VoidCallback? onDestacar;

  /// Ao fechar a janela aberta com o registro em destaque: recarrega (se
  /// [recarregar]) e rola a lista até ele ficar todo visível.
  final Future<void> Function(bool recarregar)? onVoltarDestaque;

  /// Produto: edita o preço de venda definido (grava em `produto.valorvenda`).
  final VoidCallback? onPrecoVenda;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final isEmpresa = definition.keyName == 'empresa';
    final isUsuario = definition.keyName == 'usuario';
    final isMarca = definition.keyName == 'marca';
    final isUnidade = definition.keyName == 'unidade';
    final isEmpresaTaxas = definition.keyName == 'empresataxas';
    final isItem = definition.keyName == 'item';
    final isRateio = definition.keyName == 'rateiodespesa';
    final isDespesaVariavel = definition.keyName == 'despesavariavel';
    final isProduto = definition.keyName == 'produto';
    final isKit = definition.keyName == 'kit';
    final isReceita = definition.keyName == 'receita';
    final isIngrediente = definition.keyName == 'ingrediente';
    final isMaterial = definition.keyName == 'material';
    final isFornecedor = definition.keyName == 'fornecedor';
    final isCategoria = definition.keyName == 'categoria';

    final empresaRazao = isEmpresa ? row['razaosocial']?.toString().trim() : null;
    final empresaTipoDoc = isEmpresa ? row['tipodocumento']?.toString().trim().toUpperCase() : null;
    final empresaCnpjRaw = isEmpresa ? row['cnpj']?.toString().trim() : null;
    final empresaCpfRaw = isEmpresa ? row['cpf']?.toString().trim() : null;
    final empresaCnpj = isEmpresa ? _formatCnpj(empresaCnpjRaw) : null;
    final empresaCpf = isEmpresa ? _formatCpf(empresaCpfRaw) : null;

    final fornecedorRazao = isFornecedor ? row['razaosocial']?.toString().trim() : null;
    final fornecedorTipoDoc = isFornecedor ? row['tipodocumento']?.toString().trim().toUpperCase() : null;
    final fornecedorCnpjRaw = isFornecedor ? row['cnpj']?.toString().trim() : null;
    final fornecedorCpfRaw = isFornecedor ? row['cpf']?.toString().trim() : null;
    final fornecedorCnpj = isFornecedor ? _formatCnpj(fornecedorCnpjRaw) : null;
    final fornecedorCpf = isFornecedor ? _formatCpf(fornecedorCpfRaw) : null;

    final isInativo = (row['status'] ?? '').toString().trim().toUpperCase() == 'I';

    final empresaDocumento = isEmpresa
        ? (empresaTipoDoc == 'J' ? empresaCnpj : empresaCpf)
        : null;

    final fornecedorDocumento = isFornecedor
        ? (fornecedorTipoDoc == 'F' ? fornecedorCpf : fornecedorCnpj)
        : null;

    final usuarioEmail = isUsuario ? row['email']?.toString().trim() : null;
    final usuarioTipo = isUsuario ? _relatedNome(row['perfil']) ?? _tipoUsuarioLabel(row['tipousuario']?.toString()) : null;

    final titleText = _titleText(definition, row);
    final subtitleText = _subtitleText(definition, row);
    final titleStyle = _titleStyle(context, definition);
    // Tela estreita (celular): o que disputa largura com o nome na 1ª linha
    // (cards do Item/Despesa variável, custo da Despesa fixa) desce para baixo
    // do nome e dos botões, ocupando a largura toda do card.
    final estreito = MediaQuery.sizeOf(context).width < 600;

    // UX: economizar espaço colocando os ícones de editar/excluir na mesma linha
    // do título/descrição para cadastros usados com frequência.
    final isDespesaFixaCadastro = definition.table == 'despesafixa' || definition.keyName == 'rateiodespesa';
    final isDespesaVariavelCadastro = definition.table == 'despesavariavel' || definition.keyName == 'despesavariavel';

    // UI: em Despesas Fixas, exibir também o custo (R$) na mesma linha do título.
    // Nota: a coluna monetária é `valormensal`.
    final despesaFixaCustoTxt = isDespesaFixaCadastro
        ? _formatPtBrCurrencyWithThousands(parsePtBrNumber(row['valormensal'])) ?? row['valormensal']?.toString()
        : null;

    final embedActionsInTitleLine =
        // Marca, Unidade e Imposto/taxas: lápis e lixeira na mesma linha do nome.
        isMarca ||
        isUnidade ||
        isEmpresaTaxas ||
        isItem ||
        isProduto ||
        isKit ||
        isReceita ||
        isIngrediente ||
        isMaterial ||
        isRateio ||
        isDespesaFixaCadastro ||
        isDespesaVariavelCadastro;

    if (kDebugMode && (isDespesaFixaCadastro || isDespesaVariavelCadastro)) {
      debugPrint(
        'GenericCadastroListPage:_RowCard embedActionsInTitleLine=$embedActionsInTitleLine keyName=${definition.keyName} table=${definition.table}',
      );
    }

    final categoriaQuantidade = isCategoria ? _formatPtBrNumber(row['quantidadeproducaomes']) : null;
    final categoriaRateio = isCategoria ? _formatPtBrNumber(row['percentualrateiodespesa']) : null;
    final categoriaLucro = isCategoria ? _formatPtBrNumber(row['percentuallucro']) : null;

    // Despesas Fixas: o selo INATIVO é exibido na própria linha (junto do card Custo),
    // mais abaixo; por isso não entram aqui.
    final showInactiveOnlyBadge = (isEmpresa || isUsuario || isFornecedor) && isInativo;
    // Seguir o padrão dos outros cadastros — só mostrar quando estiver inativo.
    final showProdutoBadge = isProduto && isInativo;
    final showKitBadge = isKit && isInativo;
    final showReceitaBadge = isReceita && isInativo;

    // Generic fallback lines (used only when the cadastro doesn't have a tailored subtitle).
    // Important: avoid repeating the title value (usually the "nome") as a second line.
    final lines = <String>[];
    if (!isEmpresa && !isUsuario && !isMarca && !isItem && !isRateio && !isProduto && !isKit && !isReceita && !isFornecedor) {
      for (final col in definition.displayColumns) {
        if (col == definition.idColumn) continue;
        final v = row[col];
        if (v == null) continue;
        final txt = _formatListValue(definition, col, v).trim();
        if (txt.isEmpty) continue;
        if (txt == titleText) continue;
        lines.add('${_pretty(col)}: $txt');
        if (lines.length >= 3) break;
      }
    }

    // Kit: card "Classificação" ao lado do nome (classificacaokit.nome via join).
    final classificacaoJoin = row['classificacao'];
    final kitClassificacaoNome =
        isKit && classificacaoJoin is Map ? classificacaoJoin['nome']?.toString().trim() : null;
    Widget titleWithKitClassificacao(Widget title) {
      if (!isKit) return title;
      final classificacao = (kitClassificacaoNome == null || kitClassificacaoNome.isEmpty)
          ? null
          : _InlineInfoPill(
            icon: Icons.label_rounded,
            // Celular: só o ícone e o nome (com o rótulo, o nome sumia ao lado dos botões).
            label: estreito ? '' : 'Classificação',
            value: kitClassificacaoNome,
            colorScheme: cs,
            backgroundColor: AppStatusColors.categoriaBackground,
            foregroundColor: AppStatusColors.onCategoria,
          );
      if (classificacao == null) return title;
      // Celular: os cards descem para baixo do nome (ao lado, não cabiam ao
      // lado dos botões e estouravam a linha).
      if (estreito) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            const SizedBox(height: 4),
            classificacao,
          ],
        );
      }
      // Tela larga: classificação na linha do nome.
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(child: title),
          const SizedBox(width: AppSpacing.sm),
          Flexible(child: classificacao),
        ],
      );
    }

    // Receita (tela larga): totais logo abaixo do nome, ao lado dos botões.
    // No celular os totais descem para baixo dos botões (ver mais abaixo).
    // Produto (tela larga): cards logo abaixo do nome, ao lado dos botões.
    Widget titleWithReceitaCustos(Widget title) {
      if ((!isReceita && !isProduto) || estreito) return title;
      final identificacao = isProduto ? _ProdutoInlineInfoPills.identificacao(row, cs) : const <Widget>[];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Produto: Código e Categoria ao lado do nome.
          if (identificacao.isEmpty)
            title
          else
            Row(
              children: [
                Flexible(child: title),
                for (final w in identificacao) ...[const SizedBox(width: AppSpacing.sm), w],
              ],
            ),
          const SizedBox(height: 4),
          if (isReceita)
            _ReceitaInlineCostsRow(row: row, alinharEsquerda: true)
          else
            _ProdutoInlineInfoPills(row: row, semEspacoTopo: true, comIdentificacao: false, comGrade: false),
        ],
      );
    }

    final destaque = AppDestaque.cor(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      decoration: BoxDecoration(
        color: highlighted ? Color.alphaBlend(destaque.withValues(alpha: 0.10), cs.surface) : cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: highlighted
            ? Border.all(color: destaque, width: 1.5)
            : AppCardBorder.registro(cs),
      ),
      child: Padding(
        // More compact internal spacing so more cards fit on screen.
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showInactiveOnlyBadge || showProdutoBadge || showKitBadge || showReceitaBadge)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: titleWithReceitaCustos(titleWithKitClassificacao(Text(
                            titleText,
                            // Celular: nome inteiro, em quantas linhas precisar.
                            maxLines: estreito ? null : (isReceita ? 2 : 1),
                            overflow: estreito ? null : TextOverflow.ellipsis,
                            style: titleStyle,
                          ))),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        const _StatusBadge(text: 'INATIVO'),
                        if (embedActionsInTitleLine) ...[
                          const SizedBox(width: AppSpacing.sm),
                          _RowActions(
                            definition: definition,
                            row: row,
                            onEdit: onEdit,
                            onDelete: onDelete,
                            onRefreshRequested: onRefreshRequested,
                            onCopy: onCopy,
                            onPdf: onPdf,
                            onControlarEstoque: onControlarEstoque,
                            onAbrirTela: onAbrirTela,
                            onDestacar: onDestacar,
                            onVoltarDestaque: onVoltarDestaque,
                            onPrecoVenda: onPrecoVenda,
                            horizontal: true,
                            posicao: posicao,
                            posicaoNaLinha: _posicaoNaLinha(context),
                          ),
                        ],
                      ],
                    )
                  else if (embedActionsInTitleLine)
                    Row(
                      // Marca (só o nome): centraliza o nome na altura dos botões.
                      crossAxisAlignment: (isMarca || isEmpresaTaxas) ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          // Despesa variável: nome na 1ª linha e os cards de valores sempre na 2ª.
                          child: isDespesaVariavelCadastro && !estreito
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      titleText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: titleStyle,
                                    ),
                                    const SizedBox(height: 6),
                                    _DespesaVariavelInlineInfoPills(row: row),
                                  ],
                                )
                              : isItem && !estreito
                                   ? Column(
                                       crossAxisAlignment: CrossAxisAlignment.start,
                                       children: [
                                         Text(
                                           titleText,
                                           maxLines: 1,
                                           overflow: TextOverflow.ellipsis,
                                           style: titleStyle,
                                         ),
                                         _ItemInlineInfoPills(row: row),
                                       ],
                                     )
                              // Ingrediente/Material da receita: Qtde e custos logo abaixo
                              // do nome, ao lado do lápis e da posição (sem linha própria).
                              : (isIngrediente || isMaterial) && !estreito
                                   ? Column(
                                       crossAxisAlignment: CrossAxisAlignment.start,
                                       children: [
                                         Text(
                                           titleText,
                                           maxLines: 1,
                                           overflow: TextOverflow.ellipsis,
                                           style: titleStyle,
                                         ),
                                         const SizedBox(height: 4),
                                         if (isIngrediente)
                                           _IngredienteInlineCostsRow(row: row, alinharEsquerda: true)
                                         else
                                           _MaterialInlineCostsRow(row: row, alinharEsquerda: true),
                                       ],
                                     )
                              : titleWithReceitaCustos(titleWithKitClassificacao(Text(
                                  titleText,
                                  // Celular: nome inteiro, em quantas linhas precisar.
                                  // Tela larga: receita em até 2 linhas, o resto em 1.
                                  maxLines: estreito ? null : (isReceita ? 2 : 1),
                                  overflow: estreito ? null : TextOverflow.ellipsis,
                                  style: titleStyle,
                                ))),
                        ),
                        if (!estreito && isDespesaFixaCadastro && (despesaFixaCustoTxt?.trim().isNotEmpty ?? false)) ...[
                          const SizedBox(width: AppSpacing.sm),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 190),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: _InlineInfoPill(
                                icon: Icons.payments_rounded,
                                label: 'Custo',
                                value: 'R\$ ${despesaFixaCustoTxt!.trim()}',
                                colorScheme: cs,
                                emphasize: true,
                              ),
                            ),
                          ),
                        ],
                        // Despesa fixa/variável inativa (status = 'I').
                        if ((isDespesaFixaCadastro || isDespesaVariavelCadastro) && isInativo) ...[
                          const SizedBox(width: AppSpacing.sm),
                          const _StatusBadge(text: 'INATIVO'),
                        ],
                        const SizedBox(width: AppSpacing.sm),
                        _RowActions(definition: definition, row: row, onEdit: onEdit, onDelete: onDelete, onRefreshRequested: onRefreshRequested, onCopy: onCopy, onPdf: onPdf, onControlarEstoque: onControlarEstoque, onAbrirTela: onAbrirTela, onDestacar: onDestacar, onVoltarDestaque: onVoltarDestaque, onPrecoVenda: onPrecoVenda, horizontal: true, posicao: posicao, posicaoNaLinha: _posicaoNaLinha(context)),
                      ],
                    )
                  else
                    Text(
                      titleText,
                      // Celular: nome inteiro, em quantas linhas precisar.
                      maxLines: estreito ? null : (isReceita ? 2 : 1),
                      overflow: estreito ? null : TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                  // Tela estreita: cards abaixo do nome e dos botões, na largura toda.
                  if (estreito && embedActionsInTitleLine && !(showInactiveOnlyBadge || showProdutoBadge || showKitBadge || showReceitaBadge)) ...[
                    if (isItem) _ItemInlineInfoPills(row: row),
                    if (isDespesaVariavelCadastro) ...[
                      const SizedBox(height: 6),
                      _DespesaVariavelInlineInfoPills(row: row),
                    ],
                    if (isDespesaFixaCadastro && (despesaFixaCustoTxt?.trim().isNotEmpty ?? false)) ...[
                      const SizedBox(height: 6),
                      _InlineInfoPill(
                        icon: Icons.payments_rounded,
                        label: 'Custo',
                        value: 'R\$ ${despesaFixaCustoTxt!.trim()}',
                        colorScheme: cs,
                        emphasize: true,
                      ),
                    ],
                  ],
                  const SizedBox(height: 4),
                  if (isEmpresa) ...[
                    if (empresaRazao != null && empresaRazao.isNotEmpty)
                      Text(
                        empresaRazao,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        // Same size as CNPJ and without bold, as requested.
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurface, height: 1.25),
                      ),
                    if (empresaDocumento != null && empresaDocumento.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        empresaDocumento,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                      ),
                    ],
                  ] else if (isFornecedor) ...[
                    if (fornecedorRazao != null && fornecedorRazao.isNotEmpty)
                      Text(
                        fornecedorRazao,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurface, height: 1.25),
                      ),
                    if (fornecedorDocumento != null && fornecedorDocumento.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        fornecedorDocumento,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                      ),
                    ],
                  ] else if (isUsuario) ...[
                    if (usuarioEmail != null && usuarioEmail.isNotEmpty)
                      Text(
                        usuarioEmail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                      ),
                    if (usuarioTipo != null && usuarioTipo.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        usuarioTipo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurface, height: 1.25),
                      ),
                    ],
                  ] else if (isCategoria) ...[
                    if (categoriaQuantidade != null && categoriaQuantidade.isNotEmpty)
                      Text(
                        'Quantidade produção/mês: $categoriaQuantidade',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                      ),
                    if ((categoriaRateio != null && categoriaRateio.isNotEmpty) || (categoriaLucro != null && categoriaLucro.isNotEmpty)) ...[
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (categoriaRateio != null && categoriaRateio.isNotEmpty) 'Rateio despesa (%): $categoriaRateio',
                          if (categoriaLucro != null && categoriaLucro.isNotEmpty) 'Lucro (%): $categoriaLucro',
                        ].join(' • '),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                      ),
                    ],
                  ] else if (isIngrediente || isMaterial) ...[
                    // Tela larga: os cards já estão ao lado dos botões (acima).
                    if (estreito && isIngrediente) _IngredienteInlineCostsRow(row: row),
                    if (estreito && isMaterial) _MaterialInlineCostsRow(row: row),
                  ]
                  else if (isDespesaVariavel)
                    const SizedBox.shrink()
                  else if (isItem)
                    // Item: observação abaixo dos cards — só quando cadastrada.
                    if (observacaoDe(row) case final obsItem?) ...[
                      const SizedBox(height: 2),
                      _DescricaoChip(texto: obsItem, icon: Icons.sticky_note_2_outlined),
                    ] else
                      const SizedBox.shrink()
                  else if (isReceita)
                    // Receita: totais (no celular; em tela larga já estão ao lado
                    // dos botões) e depois a descrição — só quando cadastrada.
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (estreito) _ReceitaInlineCostsRow(row: row),
                        if ((row['descricao']?.toString().trim() ?? '').isNotEmpty) ...[
                          const SizedBox(height: 6),
                          _DescricaoChip(texto: row['descricao']?.toString()),
                        ],
                      ],
                    )
                  else if (isProduto)
                    // Produto: cards (no celular; em tela larga já estão abaixo
                    // do nome, ao lado dos botões) e depois a descrição.
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Celular: chips + grade; tela larga: só a grade, na largura toda
                        // do card (como na Precificação), sem encolher os rótulos.
                        if (estreito)
                          _ProdutoInlineInfoPills(row: row, semEspacoTopo: true)
                        else
                          _ProdutoInlineInfoPills(row: row, semEspacoTopo: true, comIdentificacao: false, comChips: false),
                        if ((row['descricao']?.toString().trim() ?? '').isNotEmpty) ...[
                          const SizedBox(height: 6),
                          _DescricaoChip(texto: row['descricao']?.toString()),
                        ],
                      ],
                    )
                  else if (isKit)
                    _KitInlineInfoRow(
                      row: row,
                      impostoPct: kitImpostoPct,
                      taxaMotoboyPct: kitTaxaMotoboyPct,
                      taxaPixPct: kitTaxaPixPct,
                      taxaCartaoPct: kitTaxaCartaoPct,
                      deliveries: kitDeliveries,
                      precos: kitPrecos,
                      custo: kitCusto,
                    )
                  else if (definition.keyName == 'cartaopagamento')
                    // Cartão: bandeira, final e tipo em cards.
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: 6,
                      children: [
                        InfoPill(icon: Icons.style_rounded, label: 'Bandeira', value: (row['bandeira'] ?? '—').toString().trim()),
                        InfoPill(icon: Icons.pin_rounded, label: 'Final cartão', value: (row['finalcartao'] ?? '—').toString().trim()),
                        InfoPill(
                          icon: Icons.credit_card_rounded,
                          label: 'Tipo',
                          value: switch ((row['tipo'] ?? '').toString().trim().toUpperCase()) {
                            'C' => 'Crédito',
                            'D' => 'Débito',
                            _ => '—',
                          },
                        ),
                        // Crédito: dias de fechamento e vencimento da fatura, quando cadastrados.
                        if ((row['tipo'] ?? '').toString().trim().toUpperCase() == 'C') ...[
                          if (row['diafechamento'] is num)
                            InfoPill(icon: Icons.event_busy_rounded, label: 'Fechamento', value: 'dia ${(row['diafechamento'] as num).toInt()}'),
                          if (row['diafatura'] is num)
                            InfoPill(icon: Icons.event_available_rounded, label: 'Vencimento', value: 'dia ${(row['diafatura'] as num).toInt()}'),
                        ],
                      ],
                    )
                  else if (isEmpresaTaxas)
                    // I.R., Taxa adm e Taxa motoboy em cards (valores digitados: card padrão).
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: 6,
                      children: [
                        InfoPill(icon: Icons.account_balance_rounded, label: 'I.R.', value: '${_formatPtBrCurrencyWithThousands(row['imposto']) ?? '—'}%'),
                        InfoPill(icon: Icons.percent_rounded, label: 'Taxa adm', value: '${_formatPtBrCurrencyWithThousands(row['taxaadm']) ?? '—'}%'),
                        InfoPill(icon: Icons.two_wheeler_rounded, label: 'Taxa motoboy', value: '${_formatPtBrCurrencyWithThousands(row['taxamotoboy']) ?? '—'}%'),
                        InfoPill(icon: Icons.pix_rounded, label: 'Taxa PIX', value: '${_formatPtBrCurrencyWithThousands(row['taxapix']) ?? '—'}%'),
                        InfoPill(icon: Icons.credit_card_rounded, label: 'Cartão crédito', value: '${_formatPtBrCurrencyWithThousands(row['taxacartaocredito']) ?? '—'}%'),
                      ],
                    )
                  else if (subtitleText != null && subtitleText.isNotEmpty)
                    Text(subtitleText, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25))
                  else if (lines.isNotEmpty)
                    Text(
                      lines.join(' • '),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                    ),
                ],
              ),
            ),
            if (!embedActionsInTitleLine) ...[
              const SizedBox(width: AppSpacing.sm),
              // Padrão do app: lápis e lixeira em uma única linha.
              _RowActions(definition: definition, row: row, onEdit: onEdit, onDelete: onDelete, onRefreshRequested: onRefreshRequested, onCopy: onCopy, onPdf: onPdf, onControlarEstoque: onControlarEstoque, onAbrirTela: onAbrirTela, onDestacar: onDestacar, onVoltarDestaque: onVoltarDestaque, onPrecoVenda: onPrecoVenda, horizontal: true, posicao: posicao, posicaoNaLinha: _posicaoNaLinha(context)),
            ],
          ],
        ),
      ),
    );
  }

  String _primaryTitle(CadastroDefinition def, Map<String, dynamic> row) {
    if (def.keyName == 'ingrediente' || def.keyName == 'material') {
      final item = row['item'];
      if (item is Map) {
        final nome = item['nome']?.toString().trim();
        if (nome != null && nome.isNotEmpty) return nome;
      }
      final id = row['itemid'];
      if (id != null) return 'Item #$id';
    }
    for (final c in def.displayColumns) {
      final v = row[c];
      if (v == null) continue;
      final t = v.toString().trim();
      if (t.isEmpty) continue;
      return t;
    }
    return 'Registro';
  }

  String _titleText(CadastroDefinition def, Map<String, dynamic> row) {
    if (def.keyName == 'empresataxas') {
      final empresaNome = _relatedStringField(row['empresa'], 'nomefantasia');
      if (empresaNome != null && empresaNome.isNotEmpty) return empresaNome;
      final empresaId = row['empresaid'];
      return empresaId != null ? 'Empresa #$empresaId' : 'Empresa';
    }
    if (def.keyName == 'empresadelivery') {
      final empresaNome = _relatedStringField(row['empresa'], 'nomefantasia');
      final deliveryNome = _relatedStringField(row['delivery'], 'nome');
      final empresaId = row['empresaid'];
      final deliveryId = row['deliveryid'];

      final left = (empresaNome != null && empresaNome.isNotEmpty)
          ? empresaNome
          : (empresaId != null ? 'Empresa #$empresaId' : 'Empresa');
      final right = (deliveryNome != null && deliveryNome.isNotEmpty)
          ? deliveryNome
          : (deliveryId != null ? 'Delivery #$deliveryId' : 'Delivery');
      return '$left • $right';
    }
    if (def.keyName == 'usuario') {
      final nome = row['nome']?.toString().trim();
      final sobrenome = row['sobrenome']?.toString().trim();
      final full = [if (nome != null && nome.isNotEmpty) nome, if (sobrenome != null && sobrenome.isNotEmpty) sobrenome].join(' ');
      if (full.isNotEmpty) return full;
    }
    if (def.keyName == 'produto') {
      final nome = row['nome']?.toString().trim();
      if (nome != null && nome.isNotEmpty) return nome;
    }
    if (def.keyName == 'rateiodespesa') {
      final nome = row['nome']?.toString().trim();
      final total = _formatPtBrCurrencyWithThousands(row['valormensal']);
      if (nome != null && nome.isNotEmpty && total != null && total.isNotEmpty) return '$nome - R\$ $total';
      if (nome != null && nome.isNotEmpty) return nome;
    }
    if (def.keyName == 'despesavariavel') {
      String? nome;
      final item = row['item'];
      if (item is Map) {
        nome = item['nome']?.toString().trim();
      }
      if (nome != null && nome.isNotEmpty) return nome;
    }
    if (def.keyName == 'item') {
      final nome = row['nome']?.toString().trim();
      if (nome == null || nome.isEmpty) return _primaryTitle(def, row);

      // 1ª linha: Nome do item + unidade entre parêntesis (ex.: (gr), (ml)).
      String? unidade;
      unidade = _relatedStringField(row['unidade'], 'unidade');
      if (unidade == null || unidade.isEmpty) {
        // Fallback: caso a unidade não venha embutida.
        unidade = row['unidade_nome']?.toString().trim();
      }
      if (unidade != null && unidade.isNotEmpty && unidade != 'null') return '$nome (${unidade.trim()})';
      return nome;
    }

    if (def.keyName == 'receita') {
      final nome = row['nome']?.toString().trim();
      if (nome == null || nome.isEmpty) return _primaryTitle(def, row);

      // 1ª linha: só o nome; a Qtd receita (+ unidade) aparece no card "Qtd".
      return nome;
    }

    if (def.keyName == 'ingrediente' || def.keyName == 'material') {
      // 1ª linha: Nome do item + unidade do item entre parêntesis.
      final item = row['item'];
      if (item is Map) {
        final nome = item['nome']?.toString().trim();
        final unidade = _relatedStringField(item['unidade'], 'unidade');
        if (nome != null && nome.isNotEmpty) {
          if (unidade != null && unidade.isNotEmpty && unidade != 'null') return '$nome (${unidade.trim()})';
          return nome;
        }
      }
      return _primaryTitle(def, row);
    }

    if (def.keyName == 'marca' || def.keyName == 'rateiodespesa') {
      final nome = row['nome']?.toString().trim();
      if (nome != null && nome.isNotEmpty) return nome;
    }
    return _primaryTitle(def, row);
  }

  TextStyle? _titleStyle(BuildContext context, CadastroDefinition def) {
    // Nome do registro em destaque (laranja, 15px) para separá-lo das
    // informações dos cards. O peso varia por cadastro.
    final base = Theme.of(context).textTheme.titleSmall;
    // Marca e Unidade: nome com peso normal (mais leve).
    if (def.keyName == 'marca' || def.keyName == 'unidade') {
      return AppDestaque.nomeRegistro(context, base, fontWeight: FontWeight.normal);
    }
    if (def.keyName == 'rateiodespesa' || def.keyName == 'produto' || def.keyName == 'kit') {
      return AppDestaque.nomeRegistro(context, base, fontWeight: FontWeight.w700);
    }
    return AppDestaque.nomeRegistro(context, base);
  }

  String? _subtitleText(CadastroDefinition def, Map<String, dynamic> row) {
    if (def.keyName == 'cliente') {
      // "Física • CPF 123.456.789-09 • (11) 99999-9999"
      final juridica = row['tipo']?.toString().toUpperCase() == 'J';
      final doc = juridica ? DocumentoBr.formatarCnpj(row['cnpj']?.toString()) : DocumentoBr.formatarCpf(row['cpf']?.toString());
      final cel = DocumentoBr.formatarDddCelular(row['dddcel']?.toString(), row['cel']?.toString());
      return [
        juridica ? 'Jurídica' : 'Física',
        if (doc.isNotEmpty) '${juridica ? 'CNPJ' : 'CPF'} $doc',
        if (cel.isNotEmpty) cel,
      ].join(' • ');
    }
    if (def.keyName == 'empresataxas') {
      final imposto = _formatPtBrCurrencyWithThousands(row['imposto']);
      final taxaAdm = _formatPtBrCurrencyWithThousands(row['taxaadm']);
      final taxaMotoboy = _formatPtBrCurrencyWithThousands(row['taxamotoboy']);
      final taxaPix = _formatPtBrCurrencyWithThousands(row['taxapix']);
      final taxaCartao = _formatPtBrCurrencyWithThousands(row['taxacartaocredito']);
      final bits = <String>[
        if (imposto != null) 'I.R.: $imposto%',
        if (taxaAdm != null) 'Taxa adm: $taxaAdm%',
        if (taxaMotoboy != null) 'Taxa motoboy: $taxaMotoboy',
        if (taxaPix != null) 'Taxa PIX: $taxaPix%',
        if (taxaCartao != null) 'Cartão crédito: $taxaCartao%',
      ];
      return bits.isEmpty ? null : bits.join(' • ');
    }
    if (def.keyName == 'empresadelivery') {
      final taxa = _formatPtBrCurrencyWithThousands(row['taxadelivery']);
      final status = row['status'];
      final statusTxt = status == null ? null : _formatListValue(def, 'status', status);

      final bits = <String>[];
      if (taxa != null && taxa.trim().isNotEmpty) bits.add('Taxa: $taxa%');
      if (statusTxt != null && statusTxt.trim().isNotEmpty) bits.add('Status: $statusTxt');
      return bits.isEmpty ? null : bits.join(' • ');
    }
    if (def.keyName == 'despesavariavel') {
      final consumoTxt = _formatPtBrNumber(row['consumomensal']);
      if (consumoTxt == null || consumoTxt.trim().isEmpty) return null;

      // Try to show the unit from the embedded item relationship:
      // item: { ..., unidade: { unidade: 'kg' } }
      String? unidadeTxt;
      final item = row['item'];
      if (item is Map) {
        unidadeTxt = _relatedStringField(item['unidade'], 'unidade');
      }
      final unitSuffix = (unidadeTxt != null && unidadeTxt.trim().isNotEmpty && unidadeTxt != 'null') ? ' ${unidadeTxt.trim()}' : '';
      return 'Consumo mensal: $consumoTxt$unitSuffix';
    }

    if (def.keyName == 'receita') {
      // Preferir os campos persistidos na tabela `receita`.
      // Mantemos fallback para chaves antigas calculadas em memória (caso existam).
      final ing = row['custototalingrediente'] ?? row['_custo_total_ingredientes'];
      final mat = row['custototalmaterial'] ?? row['_custo_total_materiais'];
      final total = row['custoreceita'] ?? row['_custo_total_receita'];

      final ingTxt = _formatPtBrCurrencyWithThousands(ing);
      final matTxt = _formatPtBrCurrencyWithThousands(mat);
      final totalTxt = _formatPtBrCurrencyWithThousands(total);

      // 2ª linha: consolidar em UMA linha (padrão de 2 linhas).
      final parts = <String>[];
      if (ingTxt != null) parts.add('Ingredientes: R\$ $ingTxt');
      if (matTxt != null) parts.add('Materiais: R\$ $matTxt');
      if (totalTxt != null) parts.add('Total: R\$ $totalTxt');
      return parts.isEmpty ? null : parts.join(' • ');
    }

    if (def.keyName == 'usuario') {
      final email = row['email']?.toString().trim();
      final tipo = _relatedNome(row['perfil']) ?? _tipoUsuarioLabel(row['tipousuario']?.toString());
      final parts = <String>[];
      if (email != null && email.isNotEmpty) parts.add(email);
      if (tipo != null && tipo.isNotEmpty) parts.add(tipo);
      return parts.isEmpty ? null : parts.join(' • ');
    }

    if (def.keyName == 'produto') {
      final parts = <String>[];
      final codigo = row['codigo']?.toString().trim();
      if (codigo != null && codigo.isNotEmpty) parts.add('Código: $codigo');

      final categoriaNome = _relatedNome(row['categoria']);
      if (categoriaNome != null && categoriaNome.isNotEmpty) parts.add('Categoria: $categoriaNome');

      final custoProducaoTxt = _formatPtBrCurrencyWithThousands(row['_custo_producao']);
      if (custoProducaoTxt != null && custoProducaoTxt.isNotEmpty) parts.add('Custo de produção: R\$ $custoProducaoTxt');

      final qtdProduzidaTxt = _formatPtBrNumber(row['qtdproduzida']);
      if (qtdProduzidaTxt != null && qtdProduzidaTxt.isNotEmpty) parts.add('Qtd produzida: $qtdProduzidaTxt');

      return parts.isEmpty ? null : parts.join(' • ');
    }

    if (def.keyName == 'item') {
      // As infos do Item (unidade/marca/tipo/custo) são exibidas como cards/pílulas
      // na 1ª linha, então não renderizamos subtítulo para evitar duplicidade.
      return null;
    }

    // Unidade: grupo e quanto vale na base (ex.: "Massa · 1 kg = 1000 g").
    if (def.keyName == 'unidade') {
      const bases = {'M': ('Massa', 'g'), 'V': ('Volume', 'ml'), 'C': ('Comprimento', 'cm')};
      final g = bases[(row['grupo'] ?? '').toString().trim().toUpperCase()];
      if (g == null) return 'Contagem (só converte para ela mesma)';
      final f = (row['fatorbase'] as num?)?.toDouble();
      final nome = (row['unidade'] ?? '').toString().trim();
      if (f == null) return g.$1;
      final fTxt = f == f.roundToDouble() ? f.toInt().toString() : f.toString().replaceAll('.', ',');
      return '${g.$1} · 1 $nome = $fTxt ${g.$2}';
    }

    // Marca e Rateio: só o nome em negrito (sem subtítulo).
    if (def.keyName == 'marca' || def.keyName == 'rateiodespesa') return null;

    // Ingrediente (lista aninhada da receita): exibir custos também.
    if (def.keyName == 'ingrediente') {
      final qtyRaw = row['quantidadegrama'];
      final qtyTxt = qtyRaw == null ? null : _formatListValue(def, 'quantidadegrama', qtyRaw).trim();

      num? custoUnit;
      final item = row['item'];
      String? unidadeTxt;
      if (item is Map) {
        final raw = item['custounitario'];
        if (raw is num) {
          custoUnit = raw;
        } else if (raw != null) {
          custoUnit = num.tryParse(raw.toString());
        }

        // Embedded as: item: { ..., unidade: { unidade: 'g' } }
        unidadeTxt = _relatedStringField(item['unidade'], 'unidade');
      }

      // Prefer the stored value (ingrediente.custoingrediente). If missing, compute:
      // item.custounitario * ingrediente.quantidadegrama
      num? custoIng;
      final stored = row['custoingrediente'];
      if (stored is num) {
        custoIng = stored;
      } else if (stored != null) {
        custoIng = num.tryParse(stored.toString());
      }

      final storedIsZero = (custoIng != null && custoIng == 0);
      if ((custoIng == null || storedIsZero) && custoUnit != null && qtyRaw != null) {
        final qtyNum = qtyRaw is num ? qtyRaw : num.tryParse(qtyRaw.toString());
        if (qtyNum != null) {
          final computed = custoUnit * qtyNum;
          if (custoIng == null || (storedIsZero && computed > 0)) custoIng = computed;
        }
      }

      final custoUnitTxt = custoUnit == null
          ? '—'
          : (_formatPtBrCurrencyWithThousands(custoUnit, decimals: 4) ?? custoUnit.toString());
      final custoIngTxt = custoIng == null ? '—' : (_formatPtBrCurrencyWithThousands(custoIng) ?? custoIng.toString());

      final parts = <String>[];
      if (qtyTxt != null && qtyTxt.isNotEmpty) {
        final unitSuffix = (unidadeTxt != null && unidadeTxt!.isNotEmpty) ? ' $unidadeTxt' : '';
        parts.add('Qtde: $qtyTxt$unitSuffix');
      }
      parts.add('Custo unitário - R\$: ${custoUnit == null ? '—' : custoUnitTxt}');
      parts.add('Custo do ingrediente na receita - R\$: ${custoIng == null ? '—' : custoIngTxt}');
      return parts.join(' • ');
    }

    // Material (lista aninhada da receita): exibir custos também.
    if (def.keyName == 'material') {
      final qtyRaw = row['quantidade'];
      final qtyTxt = qtyRaw == null ? null : _formatListValue(def, 'quantidade', qtyRaw).trim();

      num? custoUnit;
      final item = row['item'];
      String? unidadeTxt;
      if (item is Map) {
        final raw = item['custounitario'];
        if (raw is num) {
          custoUnit = raw;
        } else if (raw != null) {
          custoUnit = num.tryParse(raw.toString());
        }

        // Embedded as: item: { ..., unidade: { unidade: 'un' } }
        unidadeTxt = _relatedStringField(item['unidade'], 'unidade');
      }

      num? custoMat;
      final stored = row['customaterial'];
      if (stored is num) {
        custoMat = stored;
      } else if (stored != null) {
        custoMat = num.tryParse(stored.toString());
      }

      final storedIsZero = (custoMat != null && custoMat == 0);
      if ((custoMat == null || storedIsZero) && custoUnit != null && qtyRaw != null) {
        final qtyNum = qtyRaw is num ? qtyRaw : num.tryParse(qtyRaw.toString());
        if (qtyNum != null) {
          final computed = custoUnit * qtyNum;
          if (custoMat == null || (storedIsZero && computed > 0)) custoMat = computed;
        }
      }

      final custoUnitTxt = custoUnit == null
          ? '—'
          : (_formatPtBrCurrencyWithThousands(custoUnit, decimals: 4) ?? custoUnit.toString());
      final custoMatTxt = custoMat == null ? '—' : (_formatPtBrCurrencyWithThousands(custoMat) ?? custoMat.toString());

      final parts = <String>[];
      if (qtyTxt != null && qtyTxt.isNotEmpty) {
        final unitSuffix = (unidadeTxt != null && unidadeTxt!.isNotEmpty) ? ' $unidadeTxt' : '';
        parts.add('Qtde: $qtyTxt$unitSuffix');
      }
      parts.add('Custo unitário - R\$: ${custoUnit == null ? '—' : custoUnitTxt}');
      parts.add('Custo do material - R\$: ${custoMat == null ? '—' : custoMatTxt}');
      return parts.join(' • ');
    }

    return null;
  }

  String? _relatedNome(Object? related) {
    // PostgREST embeds can come as:
    // - Map<String, dynamic> (single object)
    // - List<dynamic> (when relationship is inferred as 1:N)
    // We accept both and pick the first row when it is a list.
    if (related is Map) {
      final nome = related['nome']?.toString().trim();
      return (nome == null || nome.isEmpty) ? null : nome;
    }
    if (related is List && related.isNotEmpty) {
      final first = related.first;
      if (first is Map) {
        final nome = first['nome']?.toString().trim();
        return (nome == null || nome.isEmpty) ? null : nome;
      }
    }
    return null;
  }

  String? _relatedStringField(Object? related, String field) {
    if (related is Map) {
      final v = related[field]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }
    if (related is List && related.isNotEmpty) {
      final first = related.first;
      if (first is Map) {
        final v = first[field]?.toString().trim();
        return (v == null || v.isEmpty) ? null : v;
      }
    }
    return null;
  }

  String? _tipoUsuarioLabel(String? raw) => AppUser.tipoUsuarioLabel(raw);

  String _pretty(String col) {
    if (col == 'quantidadegrama') return 'Quantidade';
    if (col == 'percentualsinalsugerido') return 'Sinal (%)';
    if (col == 'antecedenciaminimadias') return 'Antecedência (dias)';
    if (col == 'conservacao') return 'conservação';
    if (col.endsWith('id')) return col;
    return col.replaceAll('_', ' ');
  }

  String _formatListValue(CadastroDefinition def, String col, Object v) {
    if (col.toLowerCase() == 'status') {
      final s = v.toString().trim().toUpperCase();
      if (s == 'A') return 'Ativo';
      if (s == 'I') return 'Inativo';
      // Evita exibir valores vazios/inesperados como "null".
      return s.isEmpty ? '' : v.toString();
    }
    // Local de estoque: o nome da conservação, e não o código.
    if (def.keyName == 'localestoque' && col == 'conservacao') return EstoqueCodigos.conservacoes[v] ?? v.toString();
    // Ingrediente: show quantity with pt-BR decimal comma and 4 decimals (mask 99999,9999).
    if (def.keyName == 'ingrediente' && col == 'quantidadegrama') {
      final n = v is num ? v : num.tryParse(v.toString());
      if (n == null) return v.toString();
      return _formatPtBrFixedDecimals(n, 4);
    }
    // Material: keep same numeric style as ingrediente (4 decimals) for quantity.
    if (def.keyName == 'material' && col == 'quantidade') {
      final n = v is num ? v : num.tryParse(v.toString());
      if (n == null) return v.toString();
      return _formatPtBrFixedDecimals(n, 4);
    }
    return v.toString();
  }

  String _formatPtBrFixedDecimals(num value, int decimals) {
    // No thousand separators; just fixed decimals and decimal comma.
    final s = value.toStringAsFixed(decimals);
    return s.replaceAll('.', ',');
  }

  String? _formatPtBrNumber(Object? value) {
    if (value == null) return null;
    if (value is num) {
      // Keep the UI compact: show integer without decimals, otherwise 2 decimals.
      final decimals = value % 1 == 0 ? 0 : 2;
      return _formatPtBrFixedDecimals(value, decimals);
    }
    final parsed = num.tryParse(value.toString());
    if (parsed != null) {
      final decimals = parsed % 1 == 0 ? 0 : 2;
      return _formatPtBrFixedDecimals(parsed, decimals);
    }
    // Fallback: still convert decimal point to comma when present.
    return value.toString().replaceAll('.', ',');
  }

  String? _formatPtBrCurrencyWithThousands(Object? value, {int decimals = 2}) {
    if (value == null) return null;
    final n = value is num ? value : num.tryParse(value.toString());
    if (n == null) return value.toString();
    final negative = n < 0;
    final fixed = n.abs().toStringAsFixed(decimals); // e.g. "1234.5600"
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : ''.padLeft(decimals, '0');

    // Add thousand separators with dot: 1234567 -> 1.234.567
    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      final posFromRight = intPart.length - i;
      buf.write(intPart[i]);
      if (posFromRight > 1 && posFromRight % 3 == 1) buf.write('.');
    }
    intPart = buf.toString();
    final out = decimals <= 0 ? intPart : '$intPart,$decPart';
    return negative ? '-$out' : out;
  }

  String _formatCnpj(String? raw) {
    if (raw == null) return '';
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 14) return raw;
    return '${digits.substring(0, 2)}.${digits.substring(2, 5)}.${digits.substring(5, 8)}/${digits.substring(8, 12)}-${digits.substring(12, 14)}';
  }

  String _formatCpf(String? raw) {
    if (raw == null) return '';
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 11) return raw;
    return '${digits.substring(0, 3)}.${digits.substring(3, 6)}.${digits.substring(6, 9)}-${digits.substring(9, 11)}';
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.error.withValues(alpha: 0.22)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onErrorContainer, fontWeight: FontWeight.w700, letterSpacing: 0.6),
        ),
      ),
    );
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = active ? cs.primaryContainer : cs.errorContainer;
    final fg = active ? cs.onPrimaryContainer : cs.onErrorContainer;
    final border = active ? cs.primary.withValues(alpha: 0.22) : cs.error.withValues(alpha: 0.22);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          active ? 'Ativo' : 'Inativo',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700, letterSpacing: 0.2),
        ),
      ),
    );
  }
}

class _RowActions extends StatelessWidget {
  const _RowActions({
    required this.definition,
    required this.row,
    required this.onEdit,
    required this.onDelete,
    this.onRefreshRequested,
    this.onCopy,
    this.onPdf,
    this.onControlarEstoque,
    this.onAbrirTela,
    this.onDestacar,
    this.onVoltarDestaque,
    this.onPrecoVenda,
    this.horizontal = true,
    this.posicao,
    this.posicaoNaLinha = false,
  });

  final CadastroDefinition definition;
  final Map<String, dynamic> row;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  /// Called after returning from nested pages (e.g. Receita > Ingredientes/Materiais)
  /// so the parent list can reload fresh totals from the backend.
  final VoidCallback? onRefreshRequested;

  /// Receita: copia para uma nova receita (com ingredientes e materiais).
  final VoidCallback? onCopy;

  /// Receita: PDF só desta receita.
  final VoidCallback? onPdf;

  /// Receita: liga/desliga o estoque próprio do que ela faz.
  final VoidCallback? onControlarEstoque;

  /// Receita: abre uma tela filha (Ingredientes/Materiais) pela rota,
  /// deixando a receita em destaque na volta.
  final Future<void> Function(String rota)? onAbrirTela;

  /// Deixa o registro em destaque (ex.: Kit ao abrir Imagens/Valor unitário).
  final VoidCallback? onDestacar;

  /// Ao fechar a janela aberta com o registro em destaque: recarrega (se
  /// [recarregar]) e rola a lista até ele ficar todo visível.
  final Future<void> Function(bool recarregar)? onVoltarDestaque;

  /// Produto: edita o preço de venda definido (grava em `produto.valorvenda`).
  final VoidCallback? onPrecoVenda;

  /// Padrão do app (true): ações em uma única linha (Editar + Excluir).
  /// false empilha os botões em coluna (fora do padrão; evite).
  final bool horizontal;

  /// Posição do registro na lista exibida (ex.: "12 de 35"), em card contornado.
  final String? posicao;

  /// true: posição à esquerda dos botões, na mesma linha (listas de uma linha só,
  /// como Marca); false: logo abaixo dos botões, sem tirar largura do nome.
  final bool posicaoNaLinha;

  @override
  Widget build(BuildContext context) {
    final botoes = _buildBotoes(context);
    final posicao = this.posicao;
    if (posicao == null) return botoes;
    final badge = CountBadge(posicao, dense: true, outlined: true);
    if (posicaoNaLinha) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [badge, const SizedBox(width: AppSpacing.sm), botoes],
      );
    }
    // Item: origem (Comprado/Produzido) logo abaixo da posição, no mesmo estilo.
    final isItem = definition.keyName == 'item';
    // Receita: "Controla estoque" logo abaixo da posição, no mesmo estilo.
    final itemDaReceita = definition.keyName == 'receita' ? _GenericCadastroListPageState._receitaItemLigado(row) : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        botoes,
        const SizedBox(height: 6),
        badge,
        if (isItem) ...[
          const SizedBox(height: 4),
          CountBadge(
            _GenericCadastroListPageState._itemOrigem(row) == 'P' ? 'Produzido' : 'Comprado',
            dense: true,
            outlined: true,
          ),
          // Item feito por uma receita (receita que virou item).
          if (row['receitaid'] != null) ...[
            const SizedBox(height: 4),
            Tooltip(
              message: 'Feito pela receita "${_GenericCadastroListPageState._rel(row['receitaorigem'], 'nome') ?? '?'}"',
              child: const CountBadge('Da receita', dense: true, outlined: true),
            ),
          ],
        ],
        if (itemDaReceita != null) ...[
          const SizedBox(height: 4),
          Tooltip(
            message: 'Item "${itemDaReceita.nome}" no Estoque de Produção',
            child: const CountBadge('Controla estoque', dense: true, outlined: true),
          ),
        ],
      ],
    );
  }

  Widget _buildBotoes(BuildContext context) {
    final session = context.watch<AppSessionController>();
    final isEmpresa = definition.keyName == 'empresa';
    final canDelete = !(isEmpresa && !session.isSuperAdmin);

    final isReceita = definition.keyName == 'receita';
    final receitaId = row[definition.idColumn];

    if (isReceita) {
      // Force a consistent 2x2 layout to keep card height predictable.
      // Ingredientes (verde-azulado) e Materiais (âmbar) com cores próprias.
      final Widget ingBtn = AppActionIconButton.ingredientes(
        onPressed: receitaId is num
            ? () async {
                final rota = '/cadastros/receita/${receitaId.toInt()}/ingredientes';
                if (onAbrirTela != null) return onAbrirTela!(rota);
                await context.push(rota);
                if (context.mounted) onRefreshRequested?.call();
              }
            : null,
      );
      final Widget matBtn = AppActionIconButton.materiais(
        onPressed: receitaId is num
            ? () async {
                final rota = '/cadastros/receita/${receitaId.toInt()}/materiais';
                if (onAbrirTela != null) return onAbrirTela!(rota);
                await context.push(rota);
                if (context.mounted) onRefreshRequested?.call();
              }
            : null,
      );
      final Widget editBtn = AppActionIconButton.edit(onPressed: onEdit);
      final Widget delBtn = AppActionIconButton.delete(onPressed: onDelete);
      final copyBtn = onCopy == null ? null : AppActionIconButton.copiar(onPressed: onCopy, tooltip: 'Copiar para uma nova receita');
      final pdfBtn = onPdf == null ? null : AppActionIconButton.pdf(onPressed: onPdf, tooltip: 'PDF desta receita (relatório ou produtos que a usam)');
      final estoqueBtn = onControlarEstoque == null
          ? null
          : AppActionIconButton.controlarEstoque(ligado: _GenericCadastroListPageState._receitaControlaEstoque(row), onPressed: onControlarEstoque);

      // Ordem: Ingredientes, Materiais, PDF, Copiar, Controlar estoque, Editar, Excluir.
      final botoes = <Widget>[
        ingBtn,
        matBtn,
        if (pdfBtn != null) pdfBtn,
        if (copyBtn != null) copyBtn,
        if (estoqueBtn != null) estoqueBtn,
        editBtn,
        delBtn,
      ];

      // Celular: até 7 botões; em linhas de no máximo 3 (ex.: 3 + 2 + 2, com
      // Editar e Excluir juntos na última) para não espremer o nome da receita.
      if (botoes.length > 4 && MediaQuery.sizeOf(context).width < 600) {
        final qtdLinhas = (botoes.length / 3).ceil();
        final linhas = <List<Widget>>[];
        var inicio = 0;
        for (var l = 0; l < qtdLinhas; l++) {
          // Distribui o resto nas primeiras linhas (7 → 3, 2, 2; 6 → 3, 3).
          final tamanho = botoes.length ~/ qtdLinhas + (l < botoes.length % qtdLinhas ? 1 : 0);
          linhas.add(botoes.sublist(inicio, inicio + tamanho));
          inicio += tamanho;
        }
        Widget linha(List<Widget> ws) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < ws.length; i++) ...[if (i > 0) const SizedBox(width: 4), ws[i]],
              ],
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var l = 0; l < linhas.length; l++) ...[if (l > 0) const SizedBox(height: 4), linha(linhas[l])],
          ],
        );
      }

      // Receita cards have 4 actions. Keep predictable layout by default.
      // If horizontal is requested, prefer a compact Wrap so it can fit in-line.
      if (horizontal) {
        return Wrap(spacing: 4, runSpacing: 4, children: botoes);
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [ingBtn, const SizedBox(width: 4), matBtn]),
          const SizedBox(height: 4),
          Row(mainAxisSize: MainAxisSize.min, children: [editBtn, const SizedBox(width: 4), delBtn]),
        ],
      );
    }

    final editBtn = AppActionIconButton.edit(onPressed: onEdit);
    final delBtn = AppActionIconButton.delete(onPressed: onDelete);

    // Item: botão de observação (bloco de notas) só quando houver texto em `obs`.
    final obs = definition.keyName == 'item' ? observacaoDe(row) : null;
    final obsBtn = obs == null
        ? null
        : AppActionIconButton.observacao(
            onPressed: () => showObservacaoDialog(
              context,
              titulo: row['nome']?.toString().trim() ?? 'Observação',
              texto: obs,
            ),
          );

    final precoBtn = onPrecoVenda == null ? null : AppActionIconButton.precoVenda(onPressed: onPrecoVenda);

    // Item: PDF das receitas que usam o item.
    final itemPdfBtn = definition.keyName == 'item' && onPdf != null
        ? AppActionIconButton.pdf(onPressed: onPdf, tooltip: 'Receitas que usam este item (PDF)')
        : null;

    // Item: custos (atual, anterior, médio, último e as compras), sem abrir a edição.
    final itemIdCustos = definition.keyName == 'item' ? row['itemid'] : null;
    final custosBtn = itemIdCustos is num
        ? AppActionIconButton.verCustos(
            onPressed: () async {
              final voltar = onVoltarDestaque;
              onDestacar?.call();
              await ItemCustosVerSheet.abrir(context, itemIdCustos.toInt());
              await voltar?.call(false);
            },
          )
        : null;

    // Kit e Produto: galeria com as imagens do catálogo (ver, adicionar e excluir).
    final kitId = row['kitid'];
    final imagensService = switch (definition.keyName) {
      'kit' => CatalogoImagemService.kit,
      'produto' => CatalogoImagemService.produto,
      'item' => CatalogoImagemService.item,
      _ => null,
    };
    final imagensDonoId = imagensService == null ? null : row[definition.idColumn];
    final imagensBtn = imagensService != null && imagensDonoId is num
        ? AppActionIconButton.imagens(
            quantidade: row['_qtd_imagens'] is int ? row['_qtd_imagens'] as int : null,
            onPressed: () async {
              final empresaRaw = row['empresaid'];
              final empresaId = empresaRaw is num ? empresaRaw.toInt() : session.empresaId;
              if (empresaId == null) return;
              // O destaque recria o card (muda a chave): guardar a volta antes,
              // pois o `context` deste botão não vale mais quando a janela fechar.
              final voltar = onVoltarDestaque;
              final recarregar = onRefreshRequested;
              onDestacar?.call();
              await showCatalogoImagensSheet(
                context,
                service: imagensService,
                donoId: imagensDonoId.toInt(),
                empresaId: empresaId,
                nomeDono: (row['nome'] ?? definition.title).toString().trim(),
              );
              // Pode ter adicionado/excluído imagens: recarrega (atualiza o botão)
              // e mostra o registro em destaque.
              if (voltar != null) {
                await voltar(true);
              } else {
                recarregar?.call();
              }
            },
          )
        : null;

    // Kit: valor unitário de venda do item (preço praticado do canal ÷ itens).
    final valorUnitarioBtn = definition.keyName == 'kit' && kitId is num
        ? AppActionIconButton.valorUnitario(
            onPressed: () async {
              final empresaRaw = row['empresaid'];
              final empresaId = empresaRaw is num ? empresaRaw.toInt() : session.empresaId;
              if (empresaId == null) return;
              KitTotals? totais;
              try {
                totais = await KitService().loadTotals(kitId.toInt(), empresaId: empresaId);
              } catch (e) {
                debugPrint('Kit valor unitario: loadTotals failed kitId=$kitId: $e');
              }
              if (!context.mounted) return;
              // Destaque só agora: ele recria o card, e o `context` deste botão
              // deixaria de valer durante o carregamento acima.
              final voltar = onVoltarDestaque;
              onDestacar?.call();
              await showKitValorUnitarioSheet(
                context,
                kitId: kitId.toInt(),
                empresaId: empresaId,
                nomeKit: (row['nome'] ?? 'Kit').toString().trim(),
                totalKit: totais?.totalKitComTaxa,
                totalItens: totais?.totalItens,
                somenteDelivery: kitSomenteDelivery(row),
              );
              await voltar?.call(false);
            },
          )
        : null;

    // Kit: copiar para um novo kit (com produtos e embalagens).
    final kitCopyBtn = definition.keyName == 'kit' && onCopy != null
        ? AppActionIconButton.copiar(onPressed: onCopy, tooltip: 'Copiar para um novo kit')
        : null;

    // Celular: o preço de venda (e as imagens do kit) descem para baixo de
    // Editar/Excluir, para não cortar o nome do produto.
    // Item: o PDF (e a observação) também descem, para não cortar o nome.
    if (horizontal &&
        (precoBtn != null || imagensBtn != null || valorUnitarioBtn != null || itemPdfBtn != null || kitCopyBtn != null || custosBtn != null) &&
        MediaQuery.sizeOf(context).width < 600) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            // Kit: Copiar sobe para junto de Editar/Excluir (3 + 3 botões), para
            // a coluna não ficar mais larga e cortar o nome.
            children: [
              if (kitCopyBtn != null) ...[kitCopyBtn, const SizedBox(width: 4)],
              editBtn,
              if (canDelete) ...[const SizedBox(width: 4), delBtn],
            ],
          ),
          // Item: dois botões por linha (Ver custos, PDF, imagens, observação),
          // para a coluna não ficar mais larga e cortar o nome.
          for (final linha in _linhasDeBotoes(
            [obsBtn, custosBtn, itemPdfBtn, imagensBtn, valorUnitarioBtn, precoBtn].whereType<Widget>().toList(),
            porLinha: definition.keyName == 'item' ? 2 : 99,
          )) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, b) in linha.indexed) ...[
                  if (i > 0) const SizedBox(width: 4),
                  b,
                ],
              ],
            ),
          ],
        ],
      );
    }

    if (horizontal) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (obsBtn != null) ...[obsBtn, const SizedBox(width: 4)],
          if (itemPdfBtn != null) ...[itemPdfBtn, const SizedBox(width: 4)],
          if (imagensBtn != null) ...[imagensBtn, const SizedBox(width: 4)],
          if (custosBtn != null) ...[custosBtn, const SizedBox(width: 4)],
          if (valorUnitarioBtn != null) ...[valorUnitarioBtn, const SizedBox(width: 4)],
          if (precoBtn != null) ...[precoBtn, const SizedBox(width: 4)],
          if (kitCopyBtn != null) ...[kitCopyBtn, const SizedBox(width: 4)],
          editBtn,
          if (canDelete) ...[const SizedBox(width: 4), delBtn],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        editBtn,
        if (canDelete) ...[const SizedBox(height: 2), delBtn],
      ],
    );
  }
}

/// Diálogo "Copiar receita": pede o nome da nova receita e devolve o nome
/// (ou null ao cancelar). O campo de texto é descartado só quando o diálogo
/// sai da tela (descartar logo após o pop quebrava a animação de saída com Esc).
/// Grupo de escolhas extras na janela de copiar (ex.: kit: canais de venda,
/// preços praticados).
class _GrupoOpcoesCopia {
  const _GrupoOpcoesCopia({required this.titulo, required this.opcoes, this.inicial = 0});

  final String titulo;
  final List<String> opcoes;
  final int inicial;
}

/// Pede o nome do registro novo ao copiar (receita ou kit) e, se houver
/// [grupos], uma escolha em cada grupo. Devolve o nome e o índice escolhido
/// em cada grupo.
class _CopiarRegistroDialog extends StatefulWidget {
  const _CopiarRegistroDialog({
    required this.titulo,
    required this.descricao,
    required this.rotuloNome,
    required this.erroVazio,
    required this.erroDuplicado,
    required this.nomeOriginal,
    required this.nomeJaExiste,
    this.grupos = const [],
    this.opcaoOculta,
  });

  final String titulo;
  final String descricao;
  final String rotuloNome;
  final String erroVazio;
  final String erroDuplicado;
  final String nomeOriginal;
  final bool Function(String nome) nomeJaExiste;
  final List<_GrupoOpcoesCopia> grupos;

  /// Opção que não se aplica com as escolhas atuais (fica escondida; se
  /// estava marcada, passa para a opção visível anterior do grupo).
  final bool Function(int grupo, int opcao, List<int> escolhas)? opcaoOculta;

  @override
  State<_CopiarRegistroDialog> createState() => _CopiarRegistroDialogState();
}

class _CopiarRegistroDialogState extends State<_CopiarRegistroDialog> {
  late final TextEditingController _controller = TextEditingController(text: '${widget.nomeOriginal} (cópia)');
  late final List<int> _escolhas = [for (final g in widget.grupos) g.inicial];
  String? _erro;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _oculta(int g, int i) => widget.opcaoOculta?.call(g, i, _escolhas) ?? false;

  void _escolher(int g, int i) {
    setState(() {
      _escolhas[g] = i;
      // Escolha que deixou de valer em outro grupo: vai para a opção visível
      // anterior (ex.: "todos os canais" → "só os dos deliveries").
      for (var o = 0; o < _escolhas.length; o++) {
        while (_escolhas[o] > 0 && _oculta(o, _escolhas[o])) {
          _escolhas[o]--;
        }
      }
    });
  }

  void _confirmar() {
    final nome = _controller.text.trim();
    if (nome.isEmpty) {
      setState(() => _erro = widget.erroVazio);
    } else if (widget.nomeJaExiste(nome)) {
      setState(() => _erro = widget.erroDuplicado);
    } else {
      Navigator.of(context).pop((nome: nome, escolhas: List<int>.unmodifiable(_escolhas)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.content_copy_rounded),
      title: Text(widget.titulo),
      content: SizedBox(
        width: 420,
        // Celular: com os grupos de opções a janela pode passar da altura.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.descricao),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _controller,
                autofocus: true,
                decoration: InputDecoration(labelText: widget.rotuloNome, errorText: _erro),
                onChanged: (_) {
                  if (_erro != null) setState(() => _erro = null);
                },
                onSubmitted: (_) => _confirmar(),
              ),
              for (var g = 0; g < widget.grupos.length; g++) ...[
                const SizedBox(height: AppSpacing.md),
                Text(widget.grupos[g].titulo, style: Theme.of(context).textTheme.labelLarge),
                RadioGroup<int>(
                  groupValue: _escolhas[g],
                  onChanged: (v) {
                    if (v != null) _escolher(g, v);
                  },
                  child: Column(
                    children: [
                      for (var i = 0; i < widget.grupos[g].opcoes.length; i++)
                        if (!_oculta(g, i))
                          RadioListTile<int>(
                            value: i,
                            title: Text(widget.grupos[g].opcoes[i]),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton(onPressed: _confirmar, child: const Text('Copiar')),
      ],
    );
  }
}

class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel();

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
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.inbox_outlined, color: cs.onSurfaceVariant, size: 28),
              const SizedBox(height: AppSpacing.sm),
              Text('Nenhum registro encontrado.', style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 4),
              Text(
                'Use o botão "Novo" para incluir o primeiro.',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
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
          color: cs.errorContainer.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.error.withValues(alpha: 0.22)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, color: cs.onErrorContainer, size: 28),
              const SizedBox(height: AppSpacing.sm),
              Text(message, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: cs.onErrorContainer)),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                onPressed: onRetry,
                icon: Icon(Icons.refresh_rounded, color: cs.onPrimary),
                label: Text('Tentar novamente', style: TextStyle(color: cs.onPrimary)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Apelidos do item (embutidos de `itemapelido` na lista de itens).
List<String> _itemApelidos(Map<String, dynamic> row) {
  final a = row['apelidos'];
  if (a is! List) return const [];
  return [
    for (final x in a)
      if (x is Map && (x['apelido']?.toString().trim() ?? '').isNotEmpty) x['apelido'].toString().trim(),
  ];
}

/// Divide os botões em linhas de [porLinha] (cartões no celular).
List<List<Widget>> _linhasDeBotoes(List<Widget> botoes, {required int porLinha}) => [
      for (var i = 0; i < botoes.length; i += porLinha) botoes.sublist(i, (i + porLinha).clamp(0, botoes.length)),
    ];
