import 'dart:convert';
import 'dart:typed_data';

import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/pages/compras/compra/compra_nota_foto.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/openai/openai_config.dart';
import 'package:bakepro/services/nfce_qrcode_service.dart';
import 'package:bakepro/services/nfe_xml_service.dart';
import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/services/item_apelido_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/picked_file_bytes.dart';
import 'package:bakepro/utils/web_file_input.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:provider/provider.dart';

class CompraItemImportSheet extends StatefulWidget {
  const CompraItemImportSheet({
    super.key,
    required this.compraId,
    this.fornecedorId,
    this.linhasIniciais,
    this.valorCompra,
    this.fornecedorNome,
    this.dataCompra,
    this.urlSefaz,
    this.origem,
  });

  /// Como os itens iniciais foram lidos (XML, foto pela IA, QR Code).
  final String? origem;

  /// Página da nota na SEFAZ (QR Code ou chave da foto lida), para conferir os itens.
  final String? urlSefaz;

  /// Cabeçalho da janela: de qual compra são os itens.
  final String? fornecedorNome;
  final String? dataCompra;

  final int compraId;

  /// Itens já lidos da nota (ex.: na compra criada pela foto): abrem prontos
  /// para o De/Para, sem ler a foto de novo.
  final List<ImportedCompraLine>? linhasIniciais;

  /// Valor da compra (o pago na nota): avisa quando a soma dos itens não bate.
  final num? valorCompra;

  /// Fornecedor da compra: as embalagens dele aparecem primeiro no De/Para.
  final int? fornecedorId;

  @override
  State<CompraItemImportSheet> createState() => _CompraItemImportSheetState();
}

class _CompraItemImportSheetState extends State<CompraItemImportSheet> {
  bool _loading = false;
  String? _error;
  List<ImportedCompraLine> _lines = [];

  /// Página da nota na SEFAZ: vem da compra lida pela foto ou da última foto importada.
  late String? _urlSefaz = widget.urlSefaz;

  /// Como os itens da lista foram importados (mostrado no cabeçalho).
  late String? _origem = widget.origem;

  bool _loadingItems = true;

  /// Embalagens de compra para o De/Para (cada uma já aponta para o item).
  List<Map<String, dynamic>> _itemOptions = const [];

  Future<PickedFileBytes?> _pickBytes({required FileType type, List<String>? allowedExtensions}) async {
    try {
      // Dreamflow Preview Web may not register MethodChannel plugins (file_picker/image_picker).
      // If `dart:html` is available, use a pure-web <input type="file"> picker.
      if (webFileInputAvailable) {
        final accept = _acceptForWeb(type: type, allowedExtensions: allowedExtensions);
        return pickWebFileBytes(accept: accept);
      }

      final result = await FilePicker.pickFiles(type: type, allowedExtensions: allowedExtensions, withData: true, allowMultiple: false);
      if (result == null || result.files.isEmpty) return null;
      final f = result.files.first;
      final bytes = f.bytes;
      if (bytes == null) return null;
      return PickedFileBytes(bytes: bytes, name: f.name, mimeType: f.extension);
    } on MissingPluginException catch (e, st) {
      debugPrint('FilePicker MissingPluginException: $e\n$st');
      rethrow;
    } catch (e, st) {
      debugPrint('FilePicker failed: $e\n$st');
      rethrow;
    }
  }

  String _acceptForWeb({required FileType type, List<String>? allowedExtensions}) {
    if (type == FileType.image) return 'image/*';
    if (type == FileType.custom && allowedExtensions != null && allowedExtensions.isNotEmpty) {
      return allowedExtensions.map((e) => e.startsWith('.') ? e : '.$e').join(',');
    }
    return '*/*';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadItemOptions();
    });
  }

  Future<void> _loadItemOptions() async {
    setState(() {
      _loadingItems = true;
      _error = null;
    });

    try {
      final session = context.read<AppSessionController>();
      final rows = await EmbalagemCompraService.listarParaCompra(session: session, fornecedorId: widget.fornecedorId);
      if (!mounted) return;
      setState(() => _itemOptions = rows);
      final iniciais = widget.linhasIniciais;
      if (iniciais != null && iniciais.isNotEmpty && _lines.isEmpty) {
        setState(() => _lines = List.of(iniciais));
        await _reconhecerAprendidas(iniciais);
      }
    } catch (e) {
      debugPrint('Load item options for import failed: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar a lista de Itens (De/Para).');
    } finally {
      if (mounted) setState(() => _loadingItems = false);
    }
  }

  Future<void> _startImportFromFile() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _lines = [];
      _removida = null;
    });

    try {
      final file = await _pickBytes(
        type: FileType.custom,
        allowedExtensions: const ['xml', 'txt', 'csv', 'png', 'jpg', 'jpeg', 'webp'],
      );
      if (file == null) return;

      final bytes = file.bytes;
      final name = (file.name).toLowerCase();

      if (bytes.isEmpty) {
        setState(() => _error = 'Arquivo vazio.');
        return;
      }

      // XML da NF-e: dados oficiais, lidos aqui mesmo (sem IA).
      if (name.endsWith('.xml') || NfeXmlService.pareceXmlDeNota(bytes)) {
        final nota = NfeXmlService.ler(bytes);
        if (!mounted) return;
        setState(() {
          _origem = 'XML da NF-e';
          _lines = List.of(nota.itens);
        });
        await _reconhecerAprendidas(nota.itens);
        return;
      }

      // If it's a text-like file, send as text. Otherwise, try as image.
      final isText = name.endsWith('.txt') || name.endsWith('.csv');
      final isImage = name.endsWith('.png') || name.endsWith('.jpg') || name.endsWith('.jpeg') || name.endsWith('.webp');

      // Foto da nota: igual à Galeria (procura o QR Code e guarda o
      // endereço da nota para o "Ver na SEFAZ").
      if (isImage) {
        final lida = await NfceQrCodeService.lerNotaDaImagem(bytes);
        final lines = lida.nota.itens;
        if (!mounted) return;
        setState(() {
          _urlSefaz = lida.urlSefaz ?? _urlSefaz;
          _origem = lida.origem;
          _lines = List.of(lines);
          if (lines.isEmpty) _error = 'Não encontrei itens na imagem. Tente recortar/centralizar a lista de itens.';
        });
        await _reconhecerAprendidas(lines);
        return;
      }

      final lines = await OpenAiConfig.extractCompraItems(
        imageBytes: isImage ? bytes : null,
        textContent: isText ? utf8.decode(bytes, allowMalformed: true) : null,
      );
      if (!mounted) return;
      setState(() {
        _origem = 'Arquivo (IA)';
        _lines = List.of(lines);
        if (lines.isEmpty) _error = 'Não encontrei itens no arquivo. Tente uma foto mais nítida ou um CSV.';
      });
      await _reconhecerAprendidas(lines);
    } catch (e, st) {
      debugPrint('Import from file failed: $e\n$st');
      if (!mounted) return;
      if (e is MissingPluginException) {
        setState(
          () => _error = 'O recurso de seleção de arquivo não está disponível neste ambiente (MissingPluginException).\n'
              'Se estiver usando o Preview Web, este é um problema de plugin/ambiente.\n'
              'Como alternativa, tente importar a partir de uma imagem no seu dispositivo (Android/iOS) ou envie um CSV/TXT.',
        );
        return;
      }

      setState(() => _error = kDebugMode ? 'Falha ao importar.\n$e' : 'Falha ao importar.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startImportFromCamera() async {
    if (webFileInputAvailable) {
      await _startImportFromWebCamera();
      return;
    }

    await _startImportFromImage(source: ImageSource.camera);
  }

  Future<void> _startImportFromGallery() async {
    if (webFileInputAvailable) {
      await _startImportFromWebGallery();
      return;
    }
    await _startImportFromImage(source: ImageSource.gallery);
  }

  Future<void> _startImportFromWebCamera() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _lines = [];
      _removida = null;
    });

    try {
      final file = await pickWebFileBytes(accept: 'image/*', captureFromCamera: true);
      if (file == null) return;
      final bytes = file.bytes;
      if (bytes.isEmpty) {
        setState(() => _error = 'Arquivo de imagem vazio.');
        return;
      }

      final lida = await NfceQrCodeService.lerNotaDaImagem(bytes);
      final lines = lida.nota.itens;
      if (!mounted) return;
      setState(() {
        _urlSefaz = lida.urlSefaz ?? _urlSefaz;
        _origem = lida.origem;
        _lines = List.of(lines);
        if (lines.isEmpty) _error = 'Não encontrei itens na imagem. Tente recortar/centralizar a lista de itens.';
      });
      await _reconhecerAprendidas(lines);
    } catch (e, st) {
      debugPrint('Import from web camera failed: $e\n$st');
      if (!mounted) return;
      setState(() => _error = kDebugMode ? 'Falha ao importar.\n$e' : 'Falha ao importar.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startImportFromWebGallery() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _lines = [];
      _removida = null;
    });

    try {
      // No Web (Preview), o image_picker pode lançar MissingPluginException. Usamos FilePicker.
      final file = await _pickBytes(type: FileType.image);
      if (file == null) return;
      final bytes = file.bytes;
      if (bytes.isEmpty) {
        setState(() => _error = 'Arquivo de imagem vazio.');
        return;
      }

      final lida = await NfceQrCodeService.lerNotaDaImagem(bytes);
      final lines = lida.nota.itens;
      if (!mounted) return;
      setState(() {
        _urlSefaz = lida.urlSefaz ?? _urlSefaz;
        _origem = lida.origem;
        _lines = List.of(lines);
        if (lines.isEmpty) _error = 'Não encontrei itens na imagem. Tente recortar/centralizar a lista de itens.';
      });
      await _reconhecerAprendidas(lines);
    } catch (e, st) {
      debugPrint('Import from web gallery failed: $e\n$st');
      if (!mounted) return;
      if (e is MissingPluginException) {
        setState(() => _error = 'O seletor de arquivos/imagens não está disponível neste ambiente (MissingPluginException).');
        return;
      }
      setState(() => _error = kDebugMode ? 'Falha ao importar.\n$e' : 'Falha ao importar.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startImportFromImage({required ImageSource source}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _lines = [];
      _removida = null;
    });

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 85);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();

      final lida = await NfceQrCodeService.lerNotaDaImagem(bytes);
      final lines = lida.nota.itens;
      if (!mounted) return;
      setState(() {
        _urlSefaz = lida.urlSefaz ?? _urlSefaz;
        _origem = lida.origem;
        _lines = List.of(lines);
        if (lines.isEmpty) _error = 'Não encontrei itens na imagem. Tente recortar/centralizar a lista de itens.';
      });
      await _reconhecerAprendidas(lines);
    } catch (e, st) {
      debugPrint('Import from image failed: $e\n$st');
      if (!mounted) return;
      if (e is MissingPluginException) {
        setState(
          () => _error = 'O recurso de Galeria/Câmera não está disponível neste ambiente (MissingPluginException).\n'
              'No Preview Web, use “Arquivo”/“Galeria” (seletor) ou rode no Android/iOS.',
        );
        return;
      }
      setState(() => _error = kDebugMode ? 'Falha ao importar.\n$e' : 'Falha ao importar.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Código de barras para comparar: só dígitos e sem zeros à esquerda
  /// (a nota traz o GTIN-14 "07896036099346"; o cadastro pode ter o EAN-13).
  static String _codigoChave(String? codigo) => (codigo ?? '').replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp(r'^0+'), '');

  /// Embalagem com o código de barras [codigo] (só se for uma única).
  Map<String, dynamic>? _embalagemPorCodigo(String? codigo) {
    final c = _codigoChave(codigo);
    if (c.length < 8) return null;
    final achadas = _itemOptions.where((r) => _codigoChave(r['codigobarras']?.toString()) == c).toList();
    return achadas.length == 1 ? achadas.first : null;
  }

  /// Já escolhe a embalagem das linhas reconhecidas: primeiro pelo código de
  /// barras (o mais confiável); depois pela descrição já ligada a uma
  /// embalagem em importações anteriores.
  /// Última linha tirada da importação, para "Desfazer".
  ({ImportedCompraLine linha, int posicao})? _removida;

  /// De/Para → "Cadastrar embalagem": abre o cadastro da embalagem (escolhendo
  /// o item ou cadastrando um item novo pelo próprio campo Item) com o
  /// fornecedor da compra, o código de barras e o preço da linha já
  /// preenchidos. A embalagem salva entra nas opções e fica escolhida na linha.
  Future<int?> _cadastrarEmbalagem(ImportedCompraLine line, String query) async {
    final def = Cadastros.byKey('embalagemcompra');
    if (def == null) return null;
    final preco = line.unitarioPago;
    final res = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 560),
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => GenericCadastroFormSheet(
        definition: def,
        parentLabel: line.descricao.trim().isEmpty ? 'Linha da nota' : 'Nota: ${line.descricao.trim()}',
        prefillValues: {
          if (widget.fornecedorId != null) 'fornecedorid': widget.fornecedorId,
          if ((line.codigoBarras ?? '').trim().isNotEmpty) 'codigobarras': line.codigoBarras!.trim(),
          if (preco > 0) 'precoembalagem': formatPtBrMoneyThousands(preco, decimalDigits: 2),
        },
      ),
    );
    if (!mounted || res is! Map) return null;
    final id = (res['embalagemcompraid'] as num?)?.toInt();
    if (id == null) return null;
    try {
      final nova = await EmbalagemCompraService.carregar(id);
      if (nova != null && mounted) setState(() => _itemOptions = [nova, ..._itemOptions]);
    } catch (e) {
      debugPrint('Carregar embalagem nova $id falhou: $e');
    }
    return id;
  }

  void _removerLinha(ImportedCompraLine line) {
    final i = _lines.indexWhere((l) => identical(l, line));
    if (i < 0) return;
    setState(() {
      _lines.removeAt(i);
      _removida = (linha: line, posicao: i);
    });
  }

  void _desfazerRemocao() {
    final r = _removida;
    if (r == null) return;
    setState(() {
      _lines.insert(r.posicao.clamp(0, _lines.length), r.linha);
      _removida = null;
    });
  }

  Future<void> _reconhecerAprendidas(List<ImportedCompraLine> lines) async {
    if (lines.isEmpty) return;
    setState(() {
      for (final l in lines) {
        if (l.embalagemId != null) continue;
        final emb = _embalagemPorCodigo(l.codigoBarras);
        if (emb == null) continue;
        l.embalagemId = (emb['embalagemcompraid'] as num?)?.toInt();
        l.itemId = (emb['itemid'] as num?)?.toInt();
        l.reconhecida = true;
        l.reconhecidaPorCodigo = true;
      }
    });
    try {
      final aprendidas = await ItemApelidoService.reconhecer(lines.map((l) => l.descricao), fornecedorId: widget.fornecedorId);
      if (aprendidas.isEmpty || !mounted) return;
      setState(() {
        for (final l in lines) {
          if (l.embalagemId != null) continue;
          final embId = aprendidas[ItemApelidoService.chave(l.descricao)];
          // Só vale se a embalagem está na lista (ativa e de item comprado).
          final emb = _itemOptions.where((r) => (r['embalagemcompraid'] as num?)?.toInt() == embId).firstOrNull;
          if (embId == null || emb == null) continue;
          l.embalagemId = embId;
          l.itemId = (emb['itemid'] as num?)?.toInt();
          l.reconhecida = true;
        }
      });
    } catch (e) {
      debugPrint('Reconhecer descrições aprendidas falhou: $e');
    }
  }

  Future<void> _process() async {
    if (_loading) return;
    if (_lines.isEmpty) {
      setState(() => _error = 'Nenhum item para processar.');
      return;
    }
    final missing = _lines.where((l) => l.embalagemId == null || l.itemId == null).length;
    if (missing > 0) {
      setState(() => _error = 'Defina o De/Para de todos os itens antes de processar.');
      return;
    }
    if (_lines.any((l) => l.quantidade <= 0 || l.totalPago <= 0)) {
      setState(() => _error = 'Confira a quantidade e o valor de todas as linhas (não podem ficar zerados).');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // Valores já com o desconto do item (é o que foi pago e vira custo).
      double r4(num v) => double.parse(v.toStringAsFixed(4));
      double r2(num v) => double.parse(v.toStringAsFixed(2));
      final data = _lines.map((l) {
        return <String, dynamic>{
          'compraid': widget.compraId,
          'itemid': l.itemId,
          'embalagemcompraid': l.embalagemId,
          'quantidade': l.quantidade,
          'valorunitario': r4(l.unitarioPago),
          'valortotalitem': r2(l.totalPago),
        };
      }).toList(growable: false);

      await SupabaseService.insertMultiple('compraitem', data);
      // Grava o código de barras da nota na embalagem que ainda não tem:
      // na próxima importação ela é reconhecida pelo código.
      for (final l in _lines) {
        final emb = l.embalagemId;
        final codigo = l.codigoBarras;
        if (emb == null || codigo == null) continue;
        final row = _itemOptions.where((r) => (r['embalagemcompraid'] as num?)?.toInt() == emb).firstOrNull;
        if (row == null || (row['codigobarras']?.toString().trim() ?? '').isNotEmpty) continue;
        try {
          await SupabaseConfig.client.from('embalagemcompra').update({'codigobarras': codigo}).eq('embalagemcompraid', emb).isFilter('codigobarras', null);
        } catch (e) {
          debugPrint('Gravar código de barras na embalagem $emb falhou: $e');
        }
      }
      // Aprende as descrições da nota para a próxima importação (não impede a gravação).
      for (final l in _lines) {
        final emb = l.embalagemId;
        // Linha incluída à mão sem descrição: nada a aprender.
        if (emb == null || l.descricao.trim().isEmpty) continue;
        try {
          await ItemApelidoService.aprender(emb, l.descricao, fornecedorId: widget.fornecedorId);
        } catch (e) {
          debugPrint('Aprender descrição "${l.descricao}" falhou: $e');
        }
      }
      if (!mounted) return;
      // Devolve os itens gravados (para perguntar o custo de cada um).
      context.pop(<int>{
        for (final l in _lines)
          if (l.itemId != null) l.itemId!
      });
    } catch (e) {
      debugPrint('Process import failed: $e');
      if (!mounted) return;
      setState(() => _error = kDebugMode ? 'Não foi possível processar.\n$e' : 'Não foi possível processar.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Abre a nota oficial na página da SEFAZ (outra aba), para conferir os
  /// itens. Sem QR Code/chave da foto, pede a chave de acesso.
  Future<void> _abrirSefaz() async {
    final messenger = ScaffoldMessenger.of(context);
    var url = _urlSefaz;
    if (url == null) {
      final chave = await pedirChaveAcesso(context);
      if (chave == null || !mounted) return;
      url = NfceQrCodeService.urlConsultaPelaChave(chave);
      if (url == null) {
        messenger.showSnackBar(const SnackBar(content: Text('Por enquanto só abro notas de SP pela chave. Use o QR Code da nota no celular.')));
        return;
      }
      setState(() => _urlSefaz = url);
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank')) {
      messenger.showSnackBar(const SnackBar(content: Text('Não consegui abrir a página da SEFAZ.')));
    }
  }

  /// Item que a leitura não trouxe (ou trouxe errado): linha nova, em branco, no fim da lista.
  /// Lista dos itens: rola até a linha nova ao "Incluir linha".
  final ScrollController _listaScroll = ScrollController();

  /// Linha nova (vazia): recebe o foco na descrição ao aparecer.
  ImportedCompraLine? _linhaNova;

  void _incluirLinha() {
    final nova = ImportedCompraLine(descricao: '', quantidade: 1, custoUnitario: 0, custoTotal: 0);
    setState(() {
      _lines.add(nova);
      _linhaNova = nova;
    });
    // Depois de desenhar, leva a lista até o fim para a linha nova ficar à vista.
    // Espera a linha nova ser medida (o fim da lista muda depois do 1º quadro).
    Future<void>.delayed(const Duration(milliseconds: 80), () {
      if (!mounted || !_listaScroll.hasClients) return;
      _listaScroll.animateTo(
        _listaScroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _listaScroll.dispose();
    super.dispose();
  }

  Widget _botaoIncluirLinha(ColorScheme cs) {
    return OutlinedButton.icon(
      onPressed: _loading ? null : _incluirLinha,
      icon: Icon(Icons.add_rounded, color: cs.primary),
      label: Text('Incluir linha', style: TextStyle(color: cs.primary)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);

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
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Importar itens', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                        if (_origem != null || (widget.fornecedorNome ?? '').isNotEmpty || (widget.dataCompra ?? '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Wrap(
                              spacing: AppSpacing.sm,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                // Forma usada para importar: o XML é exato; a foto pela IA pede conferência.
                                if (_origem != null)
                                  _MiniPill(
                                    icon: _origem!.startsWith('XML')
                                        ? Icons.code_rounded
                                        : _origem!.contains('QR')
                                            ? Icons.qr_code_2_rounded
                                            : Icons.auto_awesome_rounded,
                                    label: _origem!,
                                  ),
                                if ((widget.fornecedorNome ?? '').isNotEmpty || (widget.dataCompra ?? '').isNotEmpty)
                                  Text(
                                    [
                                      if ((widget.fornecedorNome ?? '').isNotEmpty) widget.fornecedorNome!,
                                      if ((widget.dataCompra ?? '').isNotEmpty) widget.dataCompra!,
                                    ].join(' · '),
                                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppDestaque.cor(context), fontWeight: FontWeight.w600),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(onPressed: _loading ? null : () => context.pop(), icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant), tooltip: 'Fechar'),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_error != null) ...[
                _InlineError(message: _error!),
                const SizedBox(height: AppSpacing.md),
              ],
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  _ActionChip(
                    icon: Icons.attach_file_rounded,
                    label: 'Arquivo',
                    onPressed: _loading ? null : _startImportFromFile,
                  ),
                  _ActionChip(
                    icon: Icons.photo_camera_rounded,
                    label: 'Câmera',
                    onPressed: _loading ? null : _startImportFromCamera,
                  ),
                  _ActionChip(
                    icon: Icons.photo_library_rounded,
                    label: 'Galeria',
                    onPressed: _loading ? null : _startImportFromGallery,
                  ),
                  _ActionChip(
                    icon: Icons.open_in_new_rounded,
                    label: 'Ver na SEFAZ',
                    onPressed: _abrirSefaz,
                  ),
                ],
              ),
              if (webFileInputAvailable) ...[
                const SizedBox(height: 6),
                Text(
                  'No Web, a seleção abre o seletor do navegador (pode pedir permissão).',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              if (_loadingItems)
                Row(
                  children: [
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
                    const SizedBox(width: AppSpacing.sm),
                    Text('Carregando Itens (De/Para)...', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              const SizedBox(height: AppSpacing.md),
              if (_loading) ...[
                const Center(child: Padding(padding: EdgeInsets.symmetric(vertical: AppSpacing.lg), child: CircularProgressIndicator())),
              ] else if (_lines.isEmpty) ...[
                Text('Importe um arquivo/nota para listar os itens aqui, ou inclua as linhas à mão.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.25)),
                const SizedBox(height: AppSpacing.sm),
                Align(alignment: Alignment.centerLeft, child: _botaoIncluirLinha(cs)),
              ] else ...[
                // Flexible: em tela baixa a lista encolhe (rola) em vez de estourar.
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 420),
                    child: ListView.separated(
                      controller: _listaScroll,
                      shrinkWrap: true,
                      itemCount: _lines.length,
                      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
                      itemBuilder: (context, index) {
                        final line = _lines[index];
                        return _ImportedLineCard(
                          key: ObjectKey(line),
                          line: line,
                          numero: index + 1,
                          focarDescricao: identical(line, _linhaNova),
                          valorCompra: widget.valorCompra,
                          total: _lines.length,
                          itemOptions: _itemOptions,
                          // Correção manual (descrição, quantidade, valores): atualiza o resumo.
                          onEdited: () => setState(() {}),
                          // Linha lida errado (item que não existe na nota): sai da importação.
                          onRemove: () => _removerLinha(line),
                          onCadastrar: (query) => _cadastrarEmbalagem(line, query),
                          onChanged: (embalagemId) {
                            // O item é sempre o da embalagem escolhida.
                            final emb = _itemOptions.where((r) => (r['embalagemcompraid'] as num?)?.toInt() == embalagemId).firstOrNull;
                            setState(() {
                              _lines[index].embalagemId = embalagemId;
                              _lines[index].reconhecida = false;
                              _lines[index].reconhecidaPorCodigo = false;
                              _lines[index].itemId = (emb?['itemid'] as num?)?.toInt();
                              // Outras linhas com o mesmo código de barras ainda sem
                              // De/Para (ex.: o mesmo produto em 2 linhas) recebem a mesma embalagem.
                              final codigo = _codigoChave(_lines[index].codigoBarras);
                              // Ao limpar o De/Para (null), só esta linha volta a "Selecione...".
                              if (embalagemId != null && codigo.length >= 8) {
                                for (final l in _lines) {
                                  if (l.embalagemId == null && _codigoChave(l.codigoBarras) == codigo) {
                                    l.embalagemId = embalagemId;
                                    l.itemId = _lines[index].itemId;
                                  }
                                }
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                // Rodapé separado da lista: incluir linha, resumo e botões num card.
                Divider(height: 1, color: cs.outlineVariant),
                const SizedBox(height: AppSpacing.sm),
                Container(
                  // Tela estreita: menos folga, para "Processar" caber numa linha.
                  padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? AppSpacing.sm : AppSpacing.md),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _botaoIncluirLinha(cs),
                          if (_removida != null) ...[
                            Text(
                              'Linha removida: ${_removida!.linha.descricao.trim().isEmpty ? '(sem descrição)' : _removida!.linha.descricao.trim()}',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                              overflow: TextOverflow.ellipsis,
                            ),
                            TextButton.icon(
                              onPressed: _desfazerRemocao,
                              icon: const Icon(Icons.undo_rounded, size: 18),
                              label: const Text('Desfazer'),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      // Resumo para conferir com o "valor a pagar" da nota.
                      Builder(builder: (context) {
                        final pago = _lines.fold<num>(0, (a, l) => a + l.totalPago);
                        final desc = _lines.fold<num>(0, (a, l) => a + l.desconto);
                        final faltam = _lines.where((l) => l.embalagemId == null).length;
                        final valor = widget.valorCompra;
                        final naoBate = valor != null && valor > 0 && (pago - valor).abs() > 0.05;
                        final t = Theme.of(context).textTheme;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_lines.length} ${_lines.length == 1 ? 'item' : 'itens'} · Total pago R\$ ${_formatPtBrMoney(pago)}'
                              '${desc > 0 ? ' (descontos R\$ ${_formatPtBrMoney(desc)})' : ''}'
                              '${faltam > 0 ? ' · Faltam $faltam De/Para' : ''}',
                              style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            if (naoBate)
                              Padding(
                                padding: const EdgeInsets.only(top: AppSpacing.xs),
                                child: Text(
                                  'A soma dos itens não bate com o valor da compra (R\$ ${_formatPtBrMoney(valor)}). '
                                  'Confira quantidades, valores e descontos antes de processar.',
                                  style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        );
                      }),
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _loading ? null : () => context.pop(),
                              child: const Text('Cancelar'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: (_loading || _loadingItems) ? null : _process,
                              icon: MediaQuery.sizeOf(context).width < 600 ? const SizedBox.shrink() : Icon(Icons.playlist_add_check_rounded, color: cs.onPrimary),
                              label: Text('Processar', style: TextStyle(color: cs.onPrimary)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final bg = cs.surfaceContainerHighest;
    final fg = cs.onSurface;
    final iconColor = cs.onSurfaceVariant;

    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        disabledBackgroundColor: bg,
        disabledForegroundColor: fg.withValues(alpha: 0.55),
      ),
      icon: Icon(icon, color: onPressed == null ? iconColor.withValues(alpha: 0.55) : iconColor),
      label: Text(label, style: TextStyle(color: onPressed == null ? fg.withValues(alpha: 0.55) : fg)),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message});

  final String message;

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
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: cs.onErrorContainer),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(message, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onErrorContainer, height: 1.25))),
          ],
        ),
      ),
    );
  }
}

class _ImportedLineCard extends StatefulWidget {
  const _ImportedLineCard({
    super.key,
    required this.line,
    required this.itemOptions,
    required this.onChanged,
    required this.onEdited,
    required this.onRemove,
    this.onCadastrar,
    required this.numero,
    required this.total,
    this.valorCompra,
    this.focarDescricao = false,
  });

  /// Linha recém-incluída: o cursor já vai para a descrição.
  final bool focarDescricao;

  /// Valor pago da compra: uma linha sozinha acima dele foi lida/digitada errado.
  final num? valorCompra;


  /// Posição da linha (1, 2, 3...) e quantas há: ao excluir uma linha igual
  /// à seguinte, a numeração mostra que a lista mudou.
  final int numero;
  final int total;

  final ImportedCompraLine line;
  final List<Map<String, dynamic>> itemOptions;
  final ValueChanged<int?> onChanged;
  final VoidCallback onEdited;
  final VoidCallback onRemove;

  /// "Cadastrar embalagem" no De/Para (item novo ou embalagem nova sem sair da
  /// importação); devolve o id da embalagem criada.
  final Future<int?> Function(String query)? onCadastrar;

  @override
  State<_ImportedLineCard> createState() => _ImportedLineCardState();
}

/// Linha da nota, editável para corrigir o que veio errado da leitura:
/// descrição, quantidade, valor unitário, total e desconto.
class _ImportedLineCardState extends State<_ImportedLineCard> {
  late final TextEditingController _desc = TextEditingController(text: widget.line.descricao);
  late final TextEditingController _qtd = TextEditingController(text: _fmtQtd(widget.line.quantidade));
  late final TextEditingController _unit = TextEditingController(text: _formatPtBrMoney(widget.line.custoUnitario));
  // Total pago da linha (quantidade × unitário − desconto): só exibe.
  late final TextEditingController _total = TextEditingController(text: _formatPtBrMoney(widget.line.totalPago));
  late final TextEditingController _desconto = TextEditingController(text: _formatPtBrMoney(widget.line.desconto));

  @override
  void dispose() {
    for (final c in [_desc, _qtd, _unit, _total, _desconto]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _fmtQtd(num q) {
    if (q == q.roundToDouble()) return q.toInt().toString();
    return q.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceAll('.', ',');
  }

  num _ler(TextEditingController c) => parsePtBrNumber(c.text) ?? 0;

  // Quantidade, unitário ou desconto mudou: o total acompanha.
  void _recalcular() {
    final l = widget.line;
    l.quantidade = _ler(_qtd);
    l.custoUnitario = _ler(_unit);
    l.desconto = _ler(_desconto);
    l.custoTotal = double.parse((l.quantidade * l.custoUnitario).toStringAsFixed(2));
    _total.text = _formatPtBrMoney(l.totalPago);
    widget.onEdited();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final line = widget.line;
    const denso = InputDecoration(isDense: true, border: OutlineInputBorder());
    final numeroTeclado = const TextInputType.numberWithOptions(decimal: true);
    final formatoNumero = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];

    Widget campo(String rotulo, TextEditingController c, {double largura = 110, String? prefixo, bool editavel = true}) {
      return SizedBox(
        width: largura,
        child: TextField(
          controller: c,
          readOnly: !editavel,
          canRequestFocus: editavel,
          keyboardType: numeroTeclado,
          inputFormatters: formatoNumero,
          style: editavel ? t.bodyMedium : t.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
          decoration: denso.copyWith(
            labelText: rotulo,
            prefixText: prefixo,
            filled: !editavel,
            fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.35),
          ),
          onChanged: editavel ? (_) => _recalcular() : null,
          // Ao sair do campo, o valor aparece formatado (ex.: 17.599,00),
          // para ficar claro quando faltou a vírgula.
          onTapOutside: editavel && prefixo != null
              ? (_) {
                  final v = _ler(c);
                  final f = formatPtBrMoneyThousands(v);
                  if (c.text != f) c.text = f;
                  FocusManager.instance.primaryFocus?.unfocus();
                }
              : null,
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _desc,
                    autofocus: widget.focarDescricao,
                    style: t.bodyMedium,
                    decoration: denso.copyWith(labelText: 'Linha ${widget.numero} de ${widget.total} · Descrição na nota'),
                    onChanged: (v) => line.descricao = v.trim(),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                AppActionIconButton.delete(onPressed: widget.onRemove, tooltip: 'Tirar esta linha da importação'),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                campo('Qtde', _qtd, largura: 80),
                campo('Unit.', _unit, prefixo: 'R\$ '),
                campo('Desconto', _desconto, prefixo: 'R\$ '),
                campo('Total', _total, prefixo: 'R\$ ', editavel: false),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: 6,
              children: [
                if (widget.valorCompra != null && widget.valorCompra! > 0 && line.totalPago > widget.valorCompra!)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.errorContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline_rounded, size: 14, color: cs.error),
                        const SizedBox(width: 4),
                        Text('Total maior que o valor da nota: confira o Unit.', style: t.labelSmall?.copyWith(color: cs.error, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                if (line.codigoBarras != null) _MiniPill(icon: Icons.qr_code_2_rounded, label: line.codigoBarras!),
                if (line.reconhecida && line.embalagemId != null)
                  _MiniPill(icon: Icons.auto_awesome_rounded, label: line.reconhecidaPorCodigo ? 'Reconhecida pelo código' : 'Reconhecida'),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            // De/Para: a embalagem comprada (item, tamanho, marca e fornecedor).
            // O ícone à esquerda mostra se a linha já está ligada a uma embalagem.
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Tooltip(
                  message: line.embalagemId != null ? 'De/Para definido' : 'Falta escolher a embalagem',
                  child: Icon(
                    line.embalagemId != null ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 22,
                    color: line.embalagemId != null
                        ? (Theme.of(context).brightness == Brightness.dark ? AppStatusColors.precoVendaActionDark : AppStatusColors.precoVendaBackground)
                        : cs.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: SearchableSelectField<int>(
                    value: line.embalagemId,
                    options: widget.itemOptions
                        .map((r) {
                          final id = r['embalagemcompraid'];
                          if (id is! num) return null;
                          return SearchableOption<int>(
                              value: id.toInt(), label: EmbalagemCompraService.rotulo(r), searchText: EmbalagemCompraService.textoBusca(r));
                        })
                        .whereType<SearchableOption<int>>()
                        .toList(growable: false),
                    onChanged: widget.onChanged,
                    optionMaxLines: 2,
                    createLabel: widget.onCadastrar == null ? null : 'Cadastrar embalagem (ou item novo)',
                    onCreate: widget.onCadastrar,
                    decoration: const InputDecoration(labelText: 'De/Para (embalagem) *'),
                  ),
                ),
                // Limpa o De/Para: a linha volta a "Selecione..." e o visto some.
                if (line.embalagemId != null)
                  IconButton(
                    onPressed: () => widget.onChanged(null),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    tooltip: 'Limpar o De/Para',
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniPill extends StatelessWidget {
  const _MiniPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

String _formatPtBrMoney(dynamic v) {
  final n = _num(v) ?? 0;
  final fixed = n.toStringAsFixed(2);
  final parts = fixed.split('.');
  final intPart = parts[0];
  final decPart = parts.length > 1 ? parts[1] : '00';
  final withThousands = intPart.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '$withThousands,$decPart';
}

num? _num(dynamic v) {
  if (v == null) return null;
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}
