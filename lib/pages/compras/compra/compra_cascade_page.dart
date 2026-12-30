import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/nav.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/openai/openai_config.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/pages/cadastros/item/item_custo_escolha_sheet.dart';
import 'package:bakepro/pages/compras/compra/compra_item_import_sheet.dart';
import 'package:bakepro/pages/compras/compra/compra_pagamento.dart';
import 'package:bakepro/pages/compras/compra/compra_status.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/info_pill.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/relatorios/compra_pdf_report.dart';
import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Editor em cascata de Compra:
/// Compra -> CompraItem
class CompraCascadePage extends StatefulWidget {
  const CompraCascadePage({super.key, required this.compraId, this.itensNota, this.urlSefaz, this.origemNota});

  final int? compraId;

  /// Itens lidos da nota quando a compra foi criada pela foto: a importação
  /// abre sozinha com eles, uma vez.
  final List<ImportedCompraLine>? itensNota;

  /// Página da nota na SEFAZ (da foto lida no "Ler nota").
  final String? urlSefaz;

  /// Como a nota foi lida (XML, foto pela IA, QR Code).
  final String? origemNota;

  @override
  State<CompraCascadePage> createState() => _CompraCascadePageState();
}

class _CompraCascadePageState extends State<CompraCascadePage> with RegistroDestaqueMixin {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _compra;
  List<Map<String, dynamic>> _itens = const [];

  /// Pagamentos no cartão (pagamentoparcelado), gerados pelo banco ao gravar
  /// a compra: parcelas do crédito ou a linha do débito.
  List<Map<String, dynamic>> _parcelas = const [];
  bool _movendoFatura = false;

  @override
  void initState() {
    super.initState();
    _iniciar();
  }

  Future<void> _iniciar() async {
    await _load();
    final itens = widget.itensNota;
    if (!mounted || itens == null || itens.isEmpty || _compra == null || !_editavel) return;
    await _importItems(linhasIniciais: itens);
  }

  /// [silent]: recarga "no lugar" (sem o indicador de carregamento, que fazia
  /// a tela piscar e voltar ao topo) — usada depois de incluir/editar/excluir.
  Future<void> _load({bool silent = false}) async {
    final compraId = widget.compraId;
    if (compraId == null) {
      setState(() {
        _loading = false;
        _error = 'Compra inválida (sem id).';
      });
      return;
    }

    final showSpinner = !silent || _compra == null || _error != null;
    setState(() {
      if (showSpinner) _loading = true;
      _error = null;
    });

    try {
      final compra = await SupabaseService.selectSingle(
        'compra',
        select: '*, fornecedor:fornecedorid(nomefantasia), cartao:cartaopagamentoid(bandeira,finalcartao,emissor,diafatura)',
        filters: {'compraid': compraId},
      );
      // As parcelas não impedem a tela de abrir se a consulta falhar.
      var parcelas = const <Map<String, dynamic>>[];
      try {
        parcelas = await SupabaseService.select(
          'pagamentoparcelado',
          select: 'pagamentoparceladoid,parcela,valor,datapagamento',
          filters: {'compraid': compraId},
          orderBy: 'parcela',
          ascending: true,
          limit: 100,
        );
      } catch (e) {
        debugPrint('Load pagamentoparcelado failed: $e');
      }
      final itens = await SupabaseService.select(
        'compraitem',
        select: 'compraitemid,compraid,itemid,embalagemcompraid,quantidade,valorunitario,descontoembalagem,valortotalitem,datavalidade, item:itemid(nome, unidade:unidadeid(unidade)), '
            'embalagem:embalagemcompraid(descricao, qtditemporembalagem, conteudoitem, qtdusoporembalagem, '
            'marca:marcaid(nome), fornecedor:fornecedorid(nomefantasia), '
            'compraunidade:compraunidadeid(unidade), conteudounidade:conteudounidadeid(unidade))',
        filters: {'compraid': compraId},
        orderBy: 'compraitemid',
        ascending: true,
        limit: 1000,
      );

      itens.sort((a, b) {
        final ai = a['item'];
        final bi = b['item'];
        final an = (ai is Map ? (ai['nome']?.toString() ?? '') : '').toLowerCase();
        final bn = (bi is Map ? (bi['nome']?.toString() ?? '') : '').toLowerCase();
        return an.compareTo(bn);
      });

      if (!mounted) return;
      setState(() {
        _compra = compra;
        _itens = itens;
        _parcelas = parcelas;
      });
    } catch (e) {
      debugPrint('Load compra cascade failed: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar a compra.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _status => CompraStatus.de(_compra);

  /// Só Em elaboração deixa mexer nos dados e nos itens.
  bool get _editavel => CompraStatus.editavel(_status);

  bool _mudandoStatus = false;

  /// Concluir (E→P), Reabrir (P→E) ou Reativar (X→E).
  Future<void> _mudarStatus(String novo) async {
    final compraId = widget.compraId;
    if (compraId == null) return;
    // Concluir: confere valor da compra × itens × parcelas antes.
    if (novo == CompraStatus.processado) {
      if (!await _conferirTotaisAntesDeConcluir() || !mounted) return;
    }
    final (titulo, texto, botao) = switch (novo) {
      CompraStatus.processado => (
          'Concluir compra?',
          'A compra fica como "Processado": os dados e os itens ficam só para consulta. Para mudar algo depois, use "Reabrir".',
          'Concluir',
        ),
      _ when _status == CompraStatus.excluido => (
          'Reativar compra?',
          'A compra volta para "Em elaboração" e os itens dela voltam a contar no custo dos itens.',
          'Reativar',
        ),
      _ => ('Reabrir compra?', 'A compra volta para "Em elaboração" e os dados e os itens podem ser alterados.', 'Reabrir'),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(titulo),
        content: Text(texto),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(botao)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _mudandoStatus = true);
    try {
      final mudou = await CompraStatus.mudar(context, compraId, novo);
      if (!mudou || !mounted) return;
      // Concluída: volta para a lista, que destaca esta compra.
      if (novo == CompraStatus.processado) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(AppRoutes.compras);
        }
        return;
      }
      await _load(silent: true);
    } finally {
      if (mounted) setState(() => _mudandoStatus = false);
    }
  }

  Future<void> _editCompra() async {
    final def = Cadastros.byKey('compra');
    final row = _compra;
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

  /// Crédito: a compra não entrou na fatura esperada — passa a 1ª parcela (e,
  /// pelo gatilho do banco, todas as outras) para o mês seguinte.
  Future<void> _passarParaFaturaSeguinte() async {
    final compra = _compra;
    final compraId = widget.compraId;
    if (compra == null || compraId == null) return;
    final atualIso = (compra['datapagamento'] ?? '').toString();
    final atual = DateTime.tryParse(atualIso);
    if (atual == null) return;
    final diaVencimento = ((compra['cartao'] as Map?)?['diafatura'] as num?)?.toInt();
    final nova = compraFaturaSeguinte(atual, diaVencimento: diaVencimento);
    String br(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    final qtd = _parcelas.length;

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Passar para a fatura seguinte?'),
        content: Text(
          qtd > 1
              ? 'As $qtd parcelas vão para o mês seguinte.\n1ª parcela: ${br(atual)} → ${br(nova)}'
              : 'A parcela vai para o mês seguinte.\n${br(atual)} → ${br(nova)}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Passar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _movendoFatura = true);
    try {
      final iso = '${nova.year.toString().padLeft(4, '0')}-${nova.month.toString().padLeft(2, '0')}-${nova.day.toString().padLeft(2, '0')}';
      await SupabaseService.update('compra', {'datapagamento': iso}, filters: {'compraid': compraId});
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      debugPrint('Passar fatura seguinte failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível mudar as parcelas.')));
    } finally {
      if (mounted) setState(() => _movendoFatura = false);
    }
  }

  /// Fornecedor da compra: as embalagens dele aparecem primeiro na escolha.
  int? get _fornecedorId => (_compra?['fornecedorid'] as num?)?.toInt();

  num? get _valorCompra {
    final v = _compra?['valorcompra'];
    return v is num ? v : num.tryParse(v?.toString() ?? '');
  }

  /// Total dos itens (o gravado em cada item; sem ele, qtde × valor pago).
  double get _totalItens => _round2(_itens.fold<double>(0, (a, r) => a + _totalDoItem(r)));

  /// Soma das parcelas do cartão (null = compra sem cartão / sem parcelas).
  double? get _totalParcelas {
    final temCartao = compraTipoCartaoDaForma((_compra?['formapagamento'] ?? '').toString().trim()) != null;
    if (!temCartao || _parcelas.isEmpty) return null;
    return _round2(_parcelas.fold<double>(0, (a, p) => a + (_num(p['valor']) ?? 0).toDouble()));
  }

  /// Ao concluir: valor da compra, total dos itens e soma das parcelas devem
  /// bater. Se não baterem, avisa onde está a diferença. Devolve true para
  /// seguir com a conclusão.
  Future<bool> _conferirTotaisAntesDeConcluir() async {
    final valor = _valorCompra == null ? null : _round2(_valorCompra!.toDouble());
    final itens = _totalItens;
    final parcelas = _totalParcelas;
    bool difere(double a, double b) => (a - b).abs() >= 0.005;

    final problemas = <String>[];
    if (valor != null && difere(itens, valor)) {
      problemas.add('Total dos itens (${_formatPtBrCurrency(itens)}) é diferente do valor da compra '
          '(${_formatPtBrCurrency(valor)}): diferença de ${_formatPtBrCurrency((itens - valor).abs())}. '
          'Confira os itens (quantidade, valor e desconto) ou o valor em "Editar dados".');
    }
    if (parcelas != null && difere(parcelas, valor ?? itens)) {
      final ref = valor ?? itens;
      problemas.add('Soma das parcelas (${_formatPtBrCurrency(parcelas)}) é diferente do '
          '${valor != null ? 'valor da compra' : 'total dos itens'} (${_formatPtBrCurrency(ref)}): '
          'diferença de ${_formatPtBrCurrency((parcelas - ref).abs())}. Confira o valor e as parcelas em "Editar dados".');
    }
    if (problemas.isEmpty) return true;
    if (!mounted) return false;

    final seguir = await showDialog<bool>(
      context: context,
      builder: (context) {
        final cs = Theme.of(context).colorScheme;
        final t = Theme.of(context).textTheme;
        return AlertDialog(
          icon: Icon(Icons.warning_amber_rounded, color: cs.error),
          title: const Text('Os totais não batem'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final p in problemas)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(Icons.error_outline_rounded, size: 16, color: cs.error),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text(p, style: t.bodyMedium)),
                      ],
                    ),
                  ),
                Text('Corrija antes de concluir ou, se a diferença estiver certa (ex.: frete), conclua assim mesmo.',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Concluir assim mesmo')),
            FilledButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Voltar e corrigir')),
          ],
        );
      },
    );
    return seguir == true;
  }

  Future<void> _addItem() async {
    final compraId = widget.compraId;
    if (compraId == null) return;

    // O formulário devolve o itemid salvo.
    final salvo = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CompraItemFormSheet(compraId: compraId, fornecedorId: _fornecedorId),
    );
    if (salvo == null) return;
    await _load(silent: true);
    await _revisarCustos({salvo});
  }

  /// Depois de mexer em itens de compra: o banco recalcula último e médio; se
  /// algum item ficou "a revisar", pergunta qual custo vai para as receitas.
  Future<void> _revisarCustos(Set<int> itemIds) async {
    if (!mounted || itemIds.isEmpty) return;
    final aplicou = await ItemCustoEscolhaSheet.abrirSeHouverRevisao(context, itemIds);
    if (aplicou && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Custo aplicado nas receitas.')));
    }
  }

  Future<void> _importItems({List<ImportedCompraLine>? linhasIniciais}) async {
    final compraId = widget.compraId;
    if (compraId == null) return;

    // A importação devolve os itemids gravados.
    final itens = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CompraItemImportSheet(
        compraId: compraId,
        fornecedorId: _fornecedorId,
        linhasIniciais: linhasIniciais,
        urlSefaz: linhasIniciais != null ? widget.urlSefaz : null,
        origem: linhasIniciais != null ? widget.origemNota : null,
        valorCompra: _valorCompra,
        fornecedorNome: ((_compra?['fornecedor'] as Map?)?['nomefantasia'] ?? '').toString().trim(),
        dataCompra: _formatBrDate(_compra?['datacompra']),
      ),
    );
    if (itens == null) return;
    await _load(silent: true);
    await _revisarCustos(itens);
  }

  Future<void> _editItem(Map<String, dynamic> row) async {
    final compraId = widget.compraId;
    if (compraId == null) return;
    // Ao voltar (salvando ou cancelando), o item fica em destaque.
    marcarRegistroEditado(row['compraitemid']);

    final antes = (row['itemid'] as num?)?.toInt();
    final salvo = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CompraItemFormSheet(compraId: compraId, fornecedorId: _fornecedorId, initialRow: row),
    );
    if (salvo != null) await _load(silent: true);
    mostrarRegistroEditado();
    // Trocou a embalagem para outro item: os dois itens mudam de custo.
    if (salvo != null) await _revisarCustos({salvo, if (antes != null) antes});
  }

  Future<void> _deleteItem(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['compraitemid'];
    if (id is! num) return;

    final itemNome = ((row['item'] as Map?)?['nome'] ?? '').toString().trim();
    final identifier = itemNome.isNotEmpty ? 'Item • $itemNome' : 'Item • #${id.toInt()}';

    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir item?',
        recordIdentifier: identifier,
        message: 'Esta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('compraitem', filters: {'compraitemid': id});
      if (!mounted) return;
      // Sem a tela de custo aqui: excluir costuma ser para lançar de novo
      // (e o lançamento novo abre a escolha). Se o custo mudou, o item fica
      // "Custo a revisar" (filtro na lista de Itens).
      await _load(silent: true);
    } catch (e) {
      debugPrint('Delete compraitem failed: $e');
      if (!mounted) return;
      final motivo = e is PostgrestException && e.code == 'BK001' ? e.message : 'Não foi possível excluir.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(motivo)));
    }
  }

  /// PDF da compra: mesmos dados da tela + o quadro com as fórmulas.
  Future<void> _abrirPdf() async {
    final compra = _compra;
    if (compra == null) return;
    final empresa = context.read<AppSessionController>().empresaLabel;
    String? txt(Object? v) {
      final t = v?.toString().trim() ?? '';
      return t.isEmpty ? null : t;
    }

    final data = _formatBrDate(compra['datacompra']);
    final fornecedor = txt((compra['fornecedor'] as Map?)?['nomefantasia']);
    final forma = compraFormaPagamentoNome(compra['formapagamento']);
    final parcelas = compraParcelasResumo(compra);
    final cartao = compra['cartao'] is Map ? cartaoPagamentoRotulo(Map<String, dynamic>.from(compra['cartao'] as Map)) : '';
    final dados = [
      [
        'Data: ${data.isEmpty ? '-' : data}',
        'Fornecedor: ${fornecedor ?? '-'}',
        'NF: ${txt(compra['numeronf']) ?? '-'}',
        'Status: ${CompraStatus.label(_status)}',
      ].join('   |   '),
      [
        'Valor da compra: ${_formatPtBrCurrency(compra['valorcompra'])}',
        'Pagamento: ${forma ?? '-'}',
        if (parcelas != null) parcelas,
        if (cartao.isNotEmpty) cartao,
      ].join('   |   '),
    ];
    final itens = [
      for (final r in _itens)
        () {
          final emb = r['embalagem'] is Map ? Map<String, dynamic>.from(r['embalagem'] as Map) : null;
          if (emb != null && r['item'] is Map) emb['item'] = r['item'];
          return CompraPdfItem(
            nome: txt((r['item'] as Map?)?['nome']) ?? 'Item #${r['itemid']}',
            embalagem: emb == null ? null : txt(EmbalagemCompraService.titulo(emb)),
            marca: emb == null ? null : txt(EmbalagemCompraService.marcaNome(emb)),
            quantidade: _num(r['quantidade']),
            valorPago: _num(r['valorunitario']),
            desconto: _num(r['descontoembalagem']),
            qtdUsoPorEmbalagem: emb == null ? null : EmbalagemCompraService.qtdUsoPorEmbalagem(emb),
            unidadeUso: emb == null ? null : txt(EmbalagemCompraService.unidadeUso(emb)),
            validade: txt(_formatBrDate(r['datavalidade'])),
            totalGravado: _totalDoItem(r),
          );
        }(),
    ];
    Future<Uint8List> build(PdfPageFormat format) => CompraPdfReport.build(
          format: format,
          empresa: empresa,
          titulo: data.isEmpty ? 'Compra' : 'Compra de $data',
          dados: dados,
          itens: itens,
          valorCompra: _valorCompra,
          totalParcelas: _totalParcelas,
        );
    final arquivo = ['compra', data.replaceAll('/', '-'), fornecedor ?? ''].where((s) => s.isNotEmpty).join('_');
    await showPdfPreviewDialog(context, titulo: 'Compra', arquivo: arquivo, build: build);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final compra = _compra;
    final data = _formatBrDate(compra?['datacompra']);
    final fornecedorNome = ((compra?['fornecedor'] as Map?)?['nomefantasia'] ?? '').toString().trim();
    final estreito = MediaQuery.sizeOf(context).width < 600;
    Widget botao(IconData icone, String rotulo, VoidCallback? onPressed) => estreito
        ? IconButton.outlined(onPressed: onPressed, tooltip: rotulo, icon: Icon(icone, color: cs.primary))
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(icone, color: cs.primary),
            label: Text(rotulo, style: TextStyle(color: cs.primary)),
          );

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(onPressed: () => context.pop(), icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface), tooltip: 'Voltar'),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Celular: a data diminui para caber em uma linha ao lado dos botões.
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          data.isEmpty ? 'Compra' : data,
                          maxLines: 1,
                          style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall)?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (fornecedorNome.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(fornecedorNome, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.25), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                // PDF da compra (dados, itens com o custo em uso e as fórmulas).
                // Tela estreita: só os ícones, para o título caber.
                botao(Icons.picture_as_pdf_rounded, 'PDF', _loading || _compra == null ? null : _abrirPdf),
                const SizedBox(width: AppSpacing.sm),
                botao(Icons.refresh_rounded, 'Atualizar', _loading ? null : _load),
                const AjudaBotao('compra'),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? _ErrorPanel(message: _error!, onRetry: _load)
                  : ListView(
                      children: [
                        _CompraStatusCard(
                          status: _status,
                          ocupado: _mudandoStatus,
                          onConcluir: () => _mudarStatus(CompraStatus.processado),
                          onReabrir: () => _mudarStatus(CompraStatus.elaboracao),
                          // Reabrir compra concluída: só o administrador da empresa.
                          podeReabrir: context.watch<AppSessionController>().isAdminEmpresa,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _CompraHeaderCard(compra: compra ?? const {}, onEdit: _editavel ? _editCompra : null),
                        const SizedBox(height: AppSpacing.lg),
                        if (compraTipoCartaoDaForma((compra?['formapagamento'] ?? '').toString().trim()) != null) ...[
                          _PagamentoCartaoCard(
                            credito: (compra?['formapagamento'] ?? '').toString().trim() == '3',
                            parcelas: _parcelas,
                            valorCompra: _valorCompra,
                            movendo: _movendoFatura,
                            onFaturaSeguinte: _editavel ? _passarParaFaturaSeguinte : null,
                          ),
                          const SizedBox(height: AppSpacing.lg),
                        ],
                        _SectionHeader(
                          title: 'Itens da compra',
                          subtitle: _editavel
                              ? 'Cadastre os itens comprados com validade e valores.'
                              : '${_status == CompraStatus.excluido ? 'Compra excluída' : 'Compra concluída'}: os itens ficam só para consulta.',
                          primaryActionLabel: 'Adicionar',
                          primaryActionIcon: Icons.add_rounded,
                          onPrimaryAction: _editavel ? _addItem : null,
                          secondaryActionLabel: 'Importar',
                          secondaryActionIcon: Icons.upload_file_rounded,
                          onSecondaryAction: _editavel ? _importItems : null,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        if (_itens.isEmpty)
                          const _EmptyInlineCard(message: 'Nenhum item cadastrado para esta compra.')
                        else
                          for (var i = 0; i < _itens.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                              child: CompraItemCard(
                                key: chaveDoRegistro(_itens[i]['compraitemid']),
                                row: _itens[i],
                                posicao: i + 1,
                                total: _itens.length,
                                destaque: registroEmDestaque(_itens[i]['compraitemid']),
                                onEdit: _editavel ? () => _editItem(_itens[i]) : null,
                                onDelete: _editavel ? () => _deleteItem(_itens[i]) : null,
                              ),
                            ),
                        if (_itens.isNotEmpty)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(AppRadius.xl),
                              border: AppCardBorder.registro(Theme.of(context).colorScheme),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xs),
                              child: _TotalConferido(
                                rotulo: 'Total dos itens',
                                valor: _totalItens,
                                referencia: _valorCompra == null ? null : _round2(_valorCompra!.toDouble()),
                                rotuloReferencia: 'valor da compra',
                                comLinha: false,
                              ),
                            ),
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

class CompraItemCard extends StatelessWidget {
  const CompraItemCard({
    super.key,
    required this.row,
    required this.onEdit,
    required this.onDelete,
    this.posicao,
    this.total,
    this.destaque = false,
  });

  final Map<String, dynamic> row;

  /// Posição na lista de itens da compra ("2 de 5"); null = não mostrar.
  final int? posicao;
  final int? total;

  /// Item que acabou de ser editado: borda laranja até a próxima ação.
  final bool destaque;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final itemNome = ((row['item'] as Map?)?['nome'] ?? row['itemid'] ?? 'Item').toString();
    final qtdN = _num(row['quantidade']) ?? 0;
    final unitN = _num(row['valorunitario']) ?? 0;
    final qtd = EmbalagemCompraService.numero(qtdN);
    final unit = _formatPtBrCurrency(unitN);
    final total = _formatPtBrCurrency(qtdN * unitN);
    final validade = _formatBrDate(row['datavalidade']);

    // Embalagem comprada (itens lançados antes das embalagens não têm).
    final embRaw = row['embalagem'];
    final emb = embRaw is Map ? Map<String, dynamic>.from(embRaw) : null;
    final item = row['item'];
    if (emb != null && item is Map) emb['item'] = item;
    final embTitulo = emb == null ? '' : EmbalagemCompraService.titulo(emb);
    final marca = emb == null ? '' : EmbalagemCompraService.marcaNome(emb);
    final porEmb = emb == null ? null : EmbalagemCompraService.qtdUsoPorEmbalagem(emb);
    final unidadeUso = emb == null ? '' : EmbalagemCompraService.unidadeUso(emb);
    final qtdUso = porEmb == null ? null : qtdN * porEmb;
    final custoUso = (qtdUso == null || qtdUso <= 0) ? null : (qtdN * unitN) / qtdUso;

    // Padrão do app: lápis e lixeira em uma única linha. Compra só para
    // consulta (sem ações): sem os botões.
    final acoes = <Widget>[
      if (onEdit != null) AppActionIconButton.edit(onPressed: onEdit),
      if (onEdit != null && onDelete != null) const SizedBox(width: 6),
      if (onDelete != null) AppActionIconButton.delete(onPressed: onDelete),
    ];
    final posicao = this.posicao;
    final totalItens = this.total;
    final estreito = MediaQuery.sizeOf(context).width < 600;

    final cards = Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (embTitulo.isNotEmpty) InfoPill(icon: Icons.inventory_2_rounded, label: 'Embalagem', value: embTitulo),
        if (marca.isNotEmpty) InfoPill(icon: Icons.sell_rounded, label: 'Marca', value: marca),
        InfoPill(icon: Icons.numbers_rounded, label: 'Qtde', value: emb == null ? qtd : '$qtd emb.'),
        InfoPill(icon: Icons.payments_rounded, label: emb == null ? 'Unit.' : 'Pago/emb.', value: unit),
        // Valor pago já com o desconto; o desconto (por embalagem) aparece ao lado.
        if ((_num(row['descontoembalagem']) ?? 0) > 0)
          InfoPill(icon: Icons.discount_rounded, label: 'Desconto', value: _formatPtBrCurrency(_num(row['descontoembalagem']))),
        if (qtdUso != null && unidadeUso.isNotEmpty)
          InfoPill(icon: Icons.scale_rounded, label: 'Entrou', value: '${EmbalagemCompraService.numero(qtdUso)} $unidadeUso'),
        if (custoUso != null && unidadeUso.isNotEmpty)
          InfoPill(label: 'Custo', value: '${_formatPtBrCurrency4(custoUso)}/$unidadeUso', calculated: true),
        if (validade.isNotEmpty) InfoPill(icon: Icons.event_rounded, label: 'Validade', value: validade),
        InfoPill(label: 'Total', value: total, total: true),
      ],
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      decoration: registroCardDecoration(context, destaque: destaque),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(itemNome, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppDestaque.nomeRegistro(context, Theme.of(context).textTheme.titleSmall)),
                      // Computador: os cards ao lado dos ícones; celular: embaixo, na largura toda.
                      if (!estreito) ...[const SizedBox(height: AppSpacing.xs), cards],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                if (posicao != null && totalItens != null)
                  AcoesComPosicao(acoes: acoes, posicao: posicao, total: totalItens)
                else
                  ...acoes,
              ],
            ),
            if (estreito) ...[const SizedBox(height: AppSpacing.xs), cards],
          ],
        ),
      ),
    );
  }
}

/// Conversão do item da compra para a unidade de uso do item:
/// "2 embalagens × 5.000 g = 10.000 g · custo R$ 0,0851/g".
class _ConversaoEmbalagem extends StatelessWidget {
  const _ConversaoEmbalagem({required this.embalagem, required this.qtdEmbalagens, required this.valorEmbalagem});

  final Map<String, dynamic> embalagem;
  final num qtdEmbalagens;
  final num valorEmbalagem;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final porEmb = EmbalagemCompraService.qtdUsoPorEmbalagem(embalagem);
    final unidade = EmbalagemCompraService.unidadeUso(embalagem);
    final qtdUso = porEmb == null ? null : qtdEmbalagens * porEmb;
    final custo = (qtdUso == null || qtdUso <= 0) ? null : (qtdEmbalagens * valorEmbalagem) / qtdUso;
    final linhas = <String>[
      '1 embalagem = ${EmbalagemCompraService.equivale(embalagem)}',
      if (qtdUso != null && qtdEmbalagens > 0) 'Entrou: ${EmbalagemCompraService.numero(qtdUso)} $unidade',
      if (custo != null && valorEmbalagem > 0) 'Custo: ${_formatPtBrCurrency4(custo)}/$unidade',
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.scale_rounded, size: 18, color: cs.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(linhas.join('  ·  '), style: t.bodySmall?.copyWith(color: cs.onSurface, height: 1.35))),
          ],
        ),
      ),
    );
  }
}

class CompraItemFormSheet extends StatefulWidget {
  const CompraItemFormSheet({super.key, required this.compraId, this.fornecedorId, this.initialRow});

  final int compraId;

  /// Fornecedor da compra: as embalagens dele aparecem primeiro.
  final int? fornecedorId;
  final Map<String, dynamic>? initialRow;

  @override
  State<CompraItemFormSheet> createState() => _CompraItemFormSheetState();
}

class _CompraItemFormSheetState extends State<CompraItemFormSheet> {
  /// Embalagem escolhida (fornecedor, marca e tamanho de um item).
  int? _embalagemId;

  /// Item do registro em edição (itens lançados antes das embalagens).
  int? _itemLegadoId;
  final _qtdCtrl = TextEditingController(text: '0,00');
  final _unitCtrl = TextEditingController(text: '0,00');

  /// Desconto por embalagem (R$). Valor pago = valor por embalagem − desconto.
  final _descontoCtrl = TextEditingController(text: '0,00');
  final _validadeCtrl = TextEditingController();

  bool _loadingOptions = true;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _embalagens = const [];

  Map<String, dynamic>? get _embalagem {
    final id = _embalagemId;
    if (id == null) return null;
    for (final e in _embalagens) {
      if ((e['embalagemcompraid'] as num?)?.toInt() == id) return e;
    }
    return null;
  }

  bool get _isEdit => widget.initialRow != null;

  @override
  void initState() {
    super.initState();

    final row = widget.initialRow;
    if (row != null) {
      _embalagemId = (row['embalagemcompraid'] as num?)?.toInt();
      _itemLegadoId = (row['itemid'] as num?)?.toInt();
      final qtd = _num(row['quantidade']);
      if (qtd != null) _qtdCtrl.text = _formatPtBrMoney(qtd);
      // Gravado: valorunitario = valor pago (já com o desconto); na tela o
      // valor por embalagem é o da nota (pago + desconto).
      final desconto = _num(row['descontoembalagem']) ?? 0;
      final unit = _num(row['valorunitario']);
      if (unit != null) _unitCtrl.text = _formatPtBrMoney(unit + desconto);
      _descontoCtrl.text = _formatPtBrMoney(desconto);
      _validadeCtrl.text = _formatBrDate(row['datavalidade']);
    }

    _qtdCtrl.addListener(_recalc);
    _unitCtrl.addListener(_recalc);
    _descontoCtrl.addListener(_recalc);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadItemOptions());
  }

  @override
  void dispose() {
    _qtdCtrl.dispose();
    _unitCtrl.dispose();
    _descontoCtrl.dispose();
    _validadeCtrl.dispose();
    super.dispose();
  }

  void _recalc() => setState(() {});

  Future<void> _loadItemOptions() async {
    setState(() {
      _loadingOptions = true;
      _error = null;
    });

    try {
      final session = context.read<AppSessionController>();
      final rows = await EmbalagemCompraService.listarParaCompra(
        session: session,
        fornecedorId: widget.fornecedorId,
        incluirIds: {if (_embalagemId != null) _embalagemId!},
      );
      if (!mounted) return;
      setState(() {
        _embalagens = rows;
        // Item lançado antes das embalagens: se o item tem uma só embalagem, já vem escolhida.
        if (_embalagemId == null && _itemLegadoId != null) {
          final doItem = rows.where((r) => (r['itemid'] as num?)?.toInt() == _itemLegadoId).toList();
          if (doItem.length == 1) _embalagemId = (doItem.first['embalagemcompraid'] as num?)?.toInt();
        }
      });
    } catch (e) {
      debugPrint('Load embalagem options failed: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar as embalagens.');
    } finally {
      if (mounted) setState(() => _loadingOptions = false);
    }
  }

  /// "5 kg · Calconut · Mercado Livre": tamanho, marca e fornecedor.
  String _detalheEmbalagem(Map<String, dynamic> e) => [
        EmbalagemCompraService.titulo(e),
        EmbalagemCompraService.marcaNome(e),
        EmbalagemCompraService.fornecedorNome(e),
      ].where((t) => t.isNotEmpty).join(' · ');

  /// "Cadastrar embalagem": abre o cadastro da embalagem (escolhendo o item, ou
  /// cadastrando-o) com o fornecedor da compra já preenchido; ao salvar, ela
  /// entra na lista e fica escolhida.
  Future<int?> _cadastrarEmbalagem(String query) async {
    final def = Cadastros.byKey('embalagemcompra');
    if (def == null) return null;
    final res = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 560),
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => GenericCadastroFormSheet(
        definition: def,
        parentLabel: 'Produto da compra',
        prefillValues: {if (widget.fornecedorId != null) 'fornecedorid': widget.fornecedorId},
      ),
    );
    if (!mounted || res is! Map) return null;
    final id = (res['embalagemcompraid'] as num?)?.toInt();
    if (id == null) return null;
    try {
      final nova = await EmbalagemCompraService.carregar(id);
      if (nova != null && mounted) setState(() => _embalagens = [nova, ..._embalagens]);
    } catch (e) {
      debugPrint('Carregar embalagem nova $id falhou: $e');
    }
    return id;
  }

  num? _parsePtBrNumber(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final normalized = t.replaceAll('.', '').replaceAll(',', '.');
    return num.tryParse(normalized);
  }

  DateTime? _parseBrDate(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    // dd/MM/yyyy (do NOT escape `$` end-of-string anchor)
    final m = RegExp(r'^(\d{2})\/(\d{2})\/(\d{4})$').firstMatch(t);
    if (m == null) return null;
    final dd = int.tryParse(m.group(1)!);
    final mm = int.tryParse(m.group(2)!);
    final yyyy = int.tryParse(m.group(3)!);
    if (dd == null || mm == null || yyyy == null) return null;
    final dt = DateTime(yyyy, mm, dd);
    if (dt.year != yyyy || dt.month != mm || dt.day != dd) return null;
    return dt;
  }

  Future<void> _pickValidade() async {
    if (_saving) return;

    DateTime initialDate;
    final parsed = _parseBrDate(_validadeCtrl.text);
    if (parsed != null) {
      initialDate = parsed;
    } else {
      initialDate = DateTime.now();
    }

    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000, 1, 1),
      lastDate: DateTime(now.year + 30, 12, 31),
      helpText: 'Selecione a data de validade',
    );
    if (picked == null) return;
    final dd = picked.day.toString().padLeft(2, '0');
    final mm = picked.month.toString().padLeft(2, '0');
    final yyyy = picked.year.toString().padLeft(4, '0');
    _validadeCtrl.text = '$dd/$mm/$yyyy';
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final embalagem = _embalagem;
      final itemId = (embalagem?['itemid'] as num?)?.toInt();
      if (embalagem == null || itemId == null) {
        setState(() => _error = 'Preencha: Embalagem');
        return;
      }
      final qtd = _parsePtBrNumber(_qtdCtrl.text) ?? 0;
      final bruto = _parsePtBrNumber(_unitCtrl.text) ?? 0;
      final desconto = _parsePtBrNumber(_descontoCtrl.text) ?? 0;
      if (desconto > bruto) {
        setState(() => _error = 'O desconto não pode ser maior que o valor por embalagem.');
        return;
      }
      // Valor pago por embalagem: é o que vai para o custo do item.
      final unit = double.parse((bruto - desconto).toStringAsFixed(4));
      final totalItem = double.parse((qtd * unit).toStringAsFixed(2));

      final validadeRaw = _validadeCtrl.text.trim();
      String? validadeIso;
      if (validadeRaw.isNotEmpty) {
        final dt = _parseBrDate(validadeRaw);
        if (dt == null) {
          setState(() => _error = 'Data inválida: Data de validade');
          return;
        }
        validadeIso = '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
      }

      final data = <String, dynamic>{
        'compraid': widget.compraId,
        'itemid': itemId,
        'embalagemcompraid': _embalagemId,
        'quantidade': qtd,
        'valorunitario': unit,
        'descontoembalagem': desconto,
        'valortotalitem': totalItem,
        if (validadeIso != null) 'datavalidade': validadeIso,
      };

      if (_isEdit) {
        final id = widget.initialRow?['compraitemid'];
        if (id is! num) {
          setState(() => _error = 'Item inválido (sem id).');
          return;
        }
        await SupabaseService.update('compraitem', data, filters: {'compraitemid': id});
      } else {
        await SupabaseService.insert('compraitem', data);
      }

      if (!mounted) return;
      context.pop(itemId);
    } catch (e) {
      debugPrint('Save compraitem failed: $e');
      if (!mounted) return;
      setState(() => _error = kDebugMode ? 'Não foi possível salvar.\n$e' : 'Não foi possível salvar.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    // Valor total = qtde de embalagens × (valor por embalagem − desconto).
    final valorPago = (_parsePtBrNumber(_unitCtrl.text) ?? 0) - (_parsePtBrNumber(_descontoCtrl.text) ?? 0);
    final total = (_parsePtBrNumber(_qtdCtrl.text) ?? 0) * valorPago;
    // Quantidade de embalagens: a unidade de compra (ex.: Pacote, Fardo).
    // Quando ela é a mesma do conteúdo (ex.: kg numa embalagem de 2,05 kg),
    // não diz em que se comprou: "emb.".
    final emb = _embalagem;
    final unidadeCompra = emb == null ? '' : EmbalagemCompraService.unidadeCompra(emb);
    final unidadeConteudo = ((emb?['conteudounidade'] as Map?)?['unidade'] ?? '').toString().trim();
    final unidadeQtd = unidadeCompra.isEmpty || unidadeCompra.toLowerCase() == unidadeConteudo.toLowerCase() ? 'emb.' : unidadeCompra;

    return Padding(
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, bottom: viewInsets.bottom + AppSpacing.md, top: AppSpacing.md),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(_isEdit ? 'Editar produto da compra' : 'Lançar produto na compra', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                  const AjudaBotao('compraitem'),
                  IconButton(onPressed: _saving ? null : () => context.pop(), icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant), tooltip: 'Fechar'),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_error != null) ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: cs.error.withValues(alpha: 0.22)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded, color: cs.onErrorContainer),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text(_error!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onErrorContainer, height: 1.25))),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              SearchableSelectField<int>(
                // Cursor no primeiro campo ao abrir.
                autofocus: true,
                value: _embalagemId,
                hint: _loadingOptions ? 'Carregando...' : 'Busque pelo nome do item, marca ou fornecedor',
                options: _embalagens
                    .map((r) {
                      final id = r['embalagemcompraid'];
                      if (id is! num) return null;
                      return SearchableOption<int>(value: id.toInt(), label: EmbalagemCompraService.rotulo(r), searchText: EmbalagemCompraService.textoBusca(r));
                    })
                    .whereType<SearchableOption<int>>()
                    .toList(growable: false),
                optionMaxLines: 2,
                createLabel: 'Cadastrar nova embalagem (item + marca + tamanho)',
                onCreate: (_loadingOptions || _saving) ? null : _cadastrarEmbalagem,
                onChanged: (_loadingOptions || _saving) ? null : (v) => setState(() => _embalagemId = v),
                decoration: InputDecoration(
                  labelText: 'Produto comprado (embalagem) *',
                  // O rótulo é cortado em tela estreita: o detalhe fica embaixo.
                  helperText: _embalagem == null ? null : _detalheEmbalagem(_embalagem!),
                  helperMaxLines: 2,
                  prefixIcon: _loadingOptions
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
                        )
                      : Icon(Icons.inventory_2_outlined, color: cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qtdCtrl,
                      enabled: !_saving,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
                      inputFormatters: const [PtBrDecimalThousands2Formatter(maxIntDigits: 5)],
                      decoration: InputDecoration(labelText: 'Qtde de embalagens *', suffixText: unidadeQtd),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: TextField(
                      controller: _unitCtrl,
                      enabled: !_saving,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
                      inputFormatters: const [PtBrDecimalThousands2Formatter(maxIntDigits: 5)],
                      decoration: InputDecoration(labelText: 'Valor por embalagem *', prefixText: 'R\$ '),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _descontoCtrl,
                      enabled: !_saving,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
                      inputFormatters: const [PtBrDecimalThousands2Formatter(maxIntDigits: 5)],
                      decoration: const InputDecoration(labelText: 'Desconto por emb.', prefixText: 'R\$ '),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: 'Valor total'),
                      child: Text(
                        'R\$ ${_formatPtBrMoney(total)}',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
              // Conversão para a unidade de uso do item: quanto entrou e o custo.
              if (_embalagem case final emb?) ...[
                const SizedBox(height: AppSpacing.sm),
                _ConversaoEmbalagem(
                  embalagem: emb,
                  qtdEmbalagens: _parsePtBrNumber(_qtdCtrl.text) ?? 0,
                  // Custo pelo valor pago (com o desconto).
                  valorEmbalagem: valorPago,
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _validadeCtrl,
                readOnly: true,
                onTap: _pickValidade,
                decoration: InputDecoration(
                  labelText: 'Data de validade',
                  prefixIcon: Icon(Icons.event_rounded, color: cs.onSurfaceVariant),
                  suffixIcon: IconButton(
                    tooltip: 'Selecionar data',
                    onPressed: _saving ? null : _pickValidade,
                    icon: Icon(Icons.calendar_month_rounded, color: _saving ? cs.onSurfaceVariant.withValues(alpha: 0.5) : cs.primary),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => context.pop(),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: Icon(Icons.check_rounded, color: cs.onPrimary),
                      label: Text('Salvar', style: TextStyle(color: cs.onPrimary)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BrDateFormatter extends TextInputFormatter {
  const BrDateFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final t = digits.length > 8 ? digits.substring(0, 8) : digits;

    final b = StringBuffer();
    for (int i = 0; i < t.length; i += 1) {
      b.write(t[i]);
      if (i == 1 || i == 3) {
        if (i != t.length - 1) b.write('/');
      }
    }
    final formatted = b.toString();
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

class PtBrDecimalThousands2Formatter extends TextInputFormatter {
  const PtBrDecimalThousands2Formatter({required this.maxIntDigits});

  final int maxIntDigits;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final raw = newValue.text;
    final cleaned = raw.replaceAll(RegExp(r'[^0-9,]'), '');
    final parts = cleaned.split(',');
    final intPartRaw = parts.isNotEmpty ? parts.first : '';
    final decPartRaw = parts.length > 1 ? parts.sublist(1).join() : '';

    var intDigits = intPartRaw.replaceAll(RegExp(r'\D'), '');
    if (intDigits.length > maxIntDigits) intDigits = intDigits.substring(0, maxIntDigits);

    var decDigits = decPartRaw.replaceAll(RegExp(r'\D'), '');
    if (decDigits.length > 2) decDigits = decDigits.substring(0, 2);

    String formattedInt;
    if (intDigits.isEmpty) {
      formattedInt = '';
    } else {
      final b = StringBuffer();
      for (int i = 0; i < intDigits.length; i += 1) {
        b.write(intDigits[i]);
        final remaining = intDigits.length - i - 1;
        if (remaining > 0 && remaining % 3 == 0) b.write('.');
      }
      formattedInt = b.toString();
    }

    final hasComma = cleaned.contains(',');
    final formatted = switch ((hasComma, decDigits.isNotEmpty)) {
      (true, true) => '$formattedInt,$decDigits',
      (true, false) => '$formattedInt,',
      _ => formattedInt,
    };

    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

/// R\$ com 4 casas (custo por grama/ml), ex.: R\$ 0,0851.
String _formatPtBrCurrency4(num v) => 'R\$ ${v.toStringAsFixed(4).replaceAll('.', ',')}';

num? _num(dynamic v) {
  if (v is num) return v;
  if (v == null) return null;
  return num.tryParse(v.toString());
}

String _formatBrDate(dynamic v) {
  if (v == null) return '';
  final raw = v.toString().trim();
  if (raw.isEmpty) return '';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw);
  if (m == null) return raw;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

String _formatPtBrMoney(dynamic v) {
  num? n;
  if (v is num) n = v;
  if (n == null) n = num.tryParse(v?.toString() ?? '');
  n ??= 0;

  final fixed = n.toStringAsFixed(2);
  final parts = fixed.split('.');
  final intPart = parts.first;
  final dec = parts.length > 1 ? parts.last : '00';

  final sb = StringBuffer();
  for (int i = 0; i < intPart.length; i += 1) {
    sb.write(intPart[i]);
    final remaining = intPart.length - i - 1;
    if (remaining > 0 && remaining % 3 == 0) sb.write('.');
  }
  return '${sb.toString()},$dec';
}

class _CompraHeaderCard extends StatelessWidget {
  const _CompraHeaderCard({required this.compra, required this.onEdit});

  final Map<String, dynamic> compra;

  /// null = compra processada/excluída (só consulta).
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final data = _formatBrDate(compra['datacompra']);
    final fornecedor = ((compra['fornecedor'] as Map?)?['nomefantasia'] ?? '').toString().trim();
    final nf = (compra['numeronf'] ?? '').toString().trim();
    final valor = _formatPtBrCurrency(compra['valorcompra']);
    final forma = compraFormaPagamentoNome(compra['formapagamento']);
    final parcelas = compraParcelasResumo(compra);
    final cartao = compra['cartao'] is Map ? cartaoPagamentoRotulo(Map<String, dynamic>.from(compra['cartao'] as Map)) : '';
    final dataPagamento = _formatBrDate(compra['datapagamento']);
    final parcelado = ((compra['qtdparcelas'] as num?) ?? 1) > 1;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Dados da compra',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                // Compra só para consulta: sem o botão.
                if (onEdit != null)
                  FilledButton.icon(
                    onPressed: onEdit,
                    icon: Icon(Icons.edit_rounded, color: cs.onPrimary),
                    label: Text('Editar dados', style: TextStyle(color: cs.onPrimary)),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [
                _InfoPill(icon: Icons.event_rounded, label: data.isEmpty ? '-' : data),
                _InfoPill(icon: Icons.storefront_rounded, label: fornecedor.isEmpty ? '-' : fornecedor),
                _InfoPill(icon: Icons.receipt_long_rounded, label: nf.isEmpty ? 'NF: -' : 'NF: $nf'),
                _InfoPill(icon: Icons.payments_rounded, label: valor),
                _InfoPill(icon: Icons.account_balance_wallet_rounded, label: forma ?? 'Pagamento: -'),
                if (parcelas != null) _InfoPill(icon: Icons.calendar_view_month_rounded, label: parcelas),
                if (cartao.isNotEmpty) _InfoPill(icon: Icons.credit_card_rounded, label: cartao),
                if (dataPagamento.isNotEmpty)
                  _InfoPill(icon: Icons.event_available_rounded, label: '${parcelado ? '1ª parcela' : 'Pagto'}: $dataPagamento'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Pagamentos no cartão da compra (tabela pagamentoparcelado): parcelas do
/// crédito, com o botão para passar tudo para a fatura seguinte, ou a linha
/// única do débito.
class _PagamentoCartaoCard extends StatelessWidget {
  const _PagamentoCartaoCard({
    required this.credito,
    required this.parcelas,
    required this.movendo,
    required this.onFaturaSeguinte,
    this.valorCompra,
  });

  final bool credito;
  final List<Map<String, dynamic>> parcelas;

  /// Valor da compra: a soma das parcelas é comparada com ele.
  final num? valorCompra;
  final bool movendo;
  final VoidCallback? onFaturaSeguinte;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final total = parcelas.length;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(credito ? 'Parcelas no cartão de crédito' : 'Pagamento no cartão de débito',
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(
              credito
                  ? 'Calculadas pela data da 1ª parcela. Se a compra não entrou na fatura esperada, passe tudo para o mês seguinte.'
                  : 'Valor debitado na data do pagamento.',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
            ),
            if (credito && total > 0) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: movendo ? null : onFaturaSeguinte,
                  icon: movendo
                      ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
                      : Icon(Icons.skip_next_rounded, color: cs.primary),
                  label: Text('Passar para a fatura seguinte', style: TextStyle(color: cs.primary)),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (total == 0)
              Text('Nenhuma parcela gerada. Confira a data do pagamento e o valor da compra.',
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
            else
              for (final p in parcelas)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.event_available_rounded, size: 16, color: cs.primary.withValues(alpha: 0.8)),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          '${credito ? '${(p['parcela'] as num?)?.toInt() ?? '-'}/$total' : 'Débito'} · ${_formatBrDate(p['datapagamento'])}',
                          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(_formatPtBrCurrency(p['valor']), style: tt.bodySmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
            if (total > 0)
              _TotalConferido(
                rotulo: 'Total das parcelas',
                valor: _round2(parcelas.fold<double>(0, (a, p) => a + (_num(p['valor']) ?? 0).toDouble())),
                referencia: valorCompra == null ? null : _round2(valorCompra!.toDouble()),
                rotuloReferencia: 'valor da compra',
              ),
          ],
        ),
      ),
    );
  }
}

String _formatPtBrCurrency(dynamic v) => 'R\$ ${_formatPtBrMoney(v)}';

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.primary.withValues(alpha: 0.18)),
      ),
      child: Padding(
        // Dados da compra: texto discreto (peso normal, cor secundária).
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: cs.primary.withValues(alpha: 0.8), size: 16),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.subtitle,
    required this.primaryActionLabel,
    required this.primaryActionIcon,
    required this.onPrimaryAction,
    this.secondaryActionLabel,
    this.secondaryActionIcon,
    this.onSecondaryAction,
  });

  final String title;
  final String subtitle;
  final String primaryActionLabel;
  final IconData primaryActionIcon;
  final VoidCallback? onPrimaryAction;
  final String? secondaryActionLabel;
  final IconData? secondaryActionIcon;
  final VoidCallback? onSecondaryAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final hasSecondary = secondaryActionLabel != null && onSecondaryAction != null;

    final secondaryBtn = !hasSecondary
        ? null
        : OutlinedButton.icon(
            onPressed: onSecondaryAction,
            icon: Icon(secondaryActionIcon ?? Icons.upload_file_rounded, color: cs.primary),
            label: Text(secondaryActionLabel!, style: TextStyle(color: cs.primary)),
          );

    final primaryBtn = FilledButton.icon(
      onPressed: onPrimaryAction,
      icon: Icon(primaryActionIcon, color: cs.onPrimary),
      label: Text(primaryActionLabel, style: TextStyle(color: cs.onPrimary)),
    );

    // Sempre usa Wrap para as ações: evita que o botão “Importar” fique fora da tela
    // dependendo da largura do Preview/containers.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25)),
        // Sem ação (compra só para consulta): sem botões.
        if (onPrimaryAction != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              alignment: WrapAlignment.end,
              children: [
                if (secondaryBtn != null) secondaryBtn,
                primaryBtn,
              ],
            ),
          ),
        ],
      ],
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
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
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
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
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

/// Status da compra no topo da tela, com o botão da próxima ação:
/// Em elaboração → "Concluir compra"; Processado → "Reabrir";
/// Excluído → "Reativar".
class _CompraStatusCard extends StatelessWidget {
  const _CompraStatusCard({
    required this.status,
    required this.ocupado,
    required this.onConcluir,
    required this.onReabrir,
    required this.podeReabrir,
  });

  final String status;
  final bool ocupado;
  final VoidCallback onConcluir;
  final VoidCallback onReabrir;

  /// Reabrir uma compra concluída é só do administrador da empresa.
  final bool podeReabrir;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final cor = CompraStatus.color(context, status);
    final texto = switch (status) {
      CompraStatus.processado => podeReabrir
          ? 'Compra concluída: dados e itens só para consulta.'
          : 'Compra concluída: dados e itens só para consulta. Só o administrador da empresa pode reabrir.',
      CompraStatus.excluido => 'Compra excluída: os itens não contam no custo dos itens.',
      _ => 'Lance ou importe os itens e conclua a compra quando terminar.',
    };
    final Widget? botao = switch (status) {
      CompraStatus.elaboracao => FilledButton.icon(
          onPressed: ocupado ? null : onConcluir,
          icon: Icon(Icons.task_alt_rounded, color: cs.onPrimary),
          label: Text('Concluir compra', style: TextStyle(color: cs.onPrimary)),
        ),
      CompraStatus.excluido => OutlinedButton.icon(
          onPressed: ocupado ? null : onReabrir,
          icon: Icon(Icons.restore_rounded, color: cs.primary),
          label: Text('Reativar', style: TextStyle(color: cs.primary)),
        ),
      _ when !podeReabrir => null,
      _ => OutlinedButton.icon(
          onPressed: ocupado ? null : onReabrir,
          icon: Icon(Icons.lock_open_rounded, color: cs.primary),
          label: Text('Reabrir', style: TextStyle(color: cs.primary)),
        ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: cor.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.sm,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CompraStatusSelo(status: status),
                const SizedBox(height: 4),
                Text(texto, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
              ],
            ),
            if (botao != null) botao,
          ],
        ),
      ),
    );
  }
}


double _round2(num v) => (v * 100).roundToDouble() / 100;

/// Total do item da compra: o gravado; sem ele, qtde × valor pago.
double _totalDoItem(Map<String, dynamic> r) {
  final gravado = _num(r['valortotalitem']);
  if (gravado != null) return gravado.toDouble();
  return ((_num(r['quantidade']) ?? 0) * (_num(r['valorunitario']) ?? 0)).toDouble();
}

/// Linha de total ("Total dos itens", "Total das parcelas") comparada com o
/// valor da compra: verde quando bate; quando não, mostra a diferença.
class _TotalConferido extends StatelessWidget {
  const _TotalConferido({
    required this.rotulo,
    required this.valor,
    required this.referencia,
    required this.rotuloReferencia,
    this.comLinha = true,
  });

  final String rotulo;
  final double valor;
  final double? referencia;
  final String rotuloReferencia;
  final bool comLinha;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final ref = referencia;
    final diferenca = ref == null ? 0.0 : _round2(valor - ref);
    final bate = ref == null || diferenca.abs() < 0.005;
    final corAviso = cs.error;

    final linha = Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                ref == null ? Icons.functions_rounded : (bate ? Icons.check_circle_rounded : Icons.warning_amber_rounded),
                size: 18,
                color: ref == null ? cs.primary : (bate ? Colors.green : corAviso),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(rotulo, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
              Text(_formatPtBrCurrency(valor), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ],
          ),
          if (ref != null && !bate)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 26),
              child: Text(
                'Não bate com o $rotuloReferencia (${_formatPtBrCurrency(ref)}): '
                '${diferenca > 0 ? 'sobram' : 'faltam'} ${_formatPtBrCurrency(diferenca.abs())}.',
                style: tt.bodySmall?.copyWith(color: corAviso, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
    if (!comLinha) return linha;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.xs),
        Divider(height: 1, color: cs.outline.withValues(alpha: 0.25)),
        linha,
      ],
    );
  }
}
