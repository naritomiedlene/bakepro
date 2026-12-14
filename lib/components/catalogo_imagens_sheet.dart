import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/services/catalogo_imagem_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/web_file_download.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// Tela "Imagens do catálogo" de um kit ou produto ([service]): mostra as
/// imagens em grade, abre cada uma em tela cheia e, com [podeEditar], permite
/// adicionar várias de uma vez e excluir.
Future<void> showCatalogoImagensSheet(
  BuildContext context, {
  required CatalogoImagemService service,
  required int donoId,
  required int empresaId,
  required String nomeDono,
  bool podeEditar = true,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _CatalogoImagensSheet(service: service, donoId: donoId, empresaId: empresaId, nomeDono: nomeDono, podeEditar: podeEditar),
  );
}

/// Baixa [imagem] para a pasta de downloads do navegador (só na web).
Future<void> _baixarImagem(BuildContext context, CatalogoImagemService service, CatalogoImagem imagem, String nomeDono) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final bytes = await service.baixar(imagem);
    downloadWebFileBytes(
      bytes,
      fileName: CatalogoImagemService.nomeParaDownload(imagem, nomeDono),
      mimeType: CatalogoImagemService.mimePorNome(imagem.caminho),
    );
  } catch (e) {
    debugPrint('Imagens: download falhou id=${imagem.id}: $e');
    messenger?.showSnackBar(
      const SnackBar(content: Text('Não foi possível baixar a imagem.'), behavior: SnackBarBehavior.floating, showCloseIcon: true),
    );
  }
}

class _ArquivoEscolhido {
  const _ArquivoEscolhido(this.bytes, this.nome, this.mime);
  final Uint8List bytes;
  final String nome;
  final String mime;
}

class _CatalogoImagensSheet extends StatefulWidget {
  const _CatalogoImagensSheet({required this.service, required this.donoId, required this.empresaId, required this.nomeDono, required this.podeEditar});

  final CatalogoImagemService service;
  final int donoId;
  final int empresaId;
  final String nomeDono;
  final bool podeEditar;

  @override
  State<_CatalogoImagensSheet> createState() => _CatalogoImagensSheetState();
}

class _CatalogoImagensSheetState extends State<_CatalogoImagensSheet> {
  CatalogoImagemService get _service => widget.service;

  /// Limite por arquivo (o mesmo do bucket no Storage).
  static const _tamanhoMaximo = 10 * 1024 * 1024;

  List<CatalogoImagem> _imagens = const [];
  bool _carregando = true;
  String? _erro;

  /// Envio em andamento: "Enviando 2 de 5...".
  int? _enviando;
  int _totalEnvio = 0;

  bool get _ocupado => _enviando != null;

  /// Imagens sendo baixadas pela barra da miniatura.
  final Set<int> _baixandoIds = {};

  Future<void> _baixar(CatalogoImagem imagem) async {
    setState(() => _baixandoIds.add(imagem.id));
    await _baixarImagem(context, _service, imagem, widget.nomeDono);
    if (mounted) setState(() => _baixandoIds.remove(imagem.id));
  }

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final imagens = await _service.listar(widget.donoId);
      if (!mounted) return;
      setState(() {
        _imagens = imagens;
        _carregando = false;
      });
    } catch (e) {
      debugPrint('Imagens: listar falhou donoId=${widget.donoId}: $e');
      if (!mounted) return;
      setState(() {
        _carregando = false;
        _erro = 'Não foi possível carregar as imagens.';
      });
    }
  }

  void _aviso(String texto) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(texto), behavior: SnackBarBehavior.floating, showCloseIcon: true),
    );
  }

  /// Seleção múltipla. O image_picker reduz as fotos para no máximo 1600px
  /// (fotos de celular têm vários MB); se ele não estiver disponível, usa o
  /// seletor de arquivos sem redução.
  Future<List<_ArquivoEscolhido>> _escolherArquivos() async {
    try {
      final xs = await ImagePicker().pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
      final lista = <_ArquivoEscolhido>[];
      for (final x in xs) {
        final mime = (x.mimeType?.startsWith('image/') ?? false) ? x.mimeType! : CatalogoImagemService.mimePorNome(x.name);
        if (mime == null) continue;
        lista.add(_ArquivoEscolhido(await x.readAsBytes(), x.name, mime));
      }
      return lista;
    } on MissingPluginException catch (e) {
      debugPrint('Imagens: image_picker indisponível ($e); usando FilePicker');
    }
    final result = await FilePicker.pickFiles(type: FileType.image, withData: true, allowMultiple: true);
    if (result == null) return const [];
    return [
      for (final f in result.files)
        if (f.bytes != null && CatalogoImagemService.mimePorNome(f.name) != null)
          _ArquivoEscolhido(f.bytes!, f.name, CatalogoImagemService.mimePorNome(f.name)!),
    ];
  }

  Future<void> _adicionar() async {
    List<_ArquivoEscolhido> arquivos;
    try {
      arquivos = await _escolherArquivos();
    } catch (e) {
      debugPrint('Imagens: seleção falhou: $e');
      _aviso('Não foi possível abrir as imagens selecionadas.');
      return;
    }
    if (!mounted || arquivos.isEmpty) return;

    final grandes = arquivos.where((a) => a.bytes.length > _tamanhoMaximo).toList();
    arquivos = arquivos.where((a) => a.bytes.length <= _tamanhoMaximo).toList();

    var ordem = _imagens.fold<int>(-1, (m, i) => i.ordem > m ? i.ordem : m) + 1;
    var falhas = 0;
    setState(() {
      _totalEnvio = arquivos.length;
      _enviando = 0;
    });
    for (final a in arquivos) {
      setState(() => _enviando = _enviando! + 1);
      try {
        await _service.enviar(
          donoId: widget.donoId,
          empresaId: widget.empresaId,
          bytes: a.bytes,
          nomeArquivo: a.nome,
          mimeType: a.mime,
          ordem: ordem++,
        );
      } catch (e) {
        debugPrint('Imagens: envio falhou (${a.nome}): $e');
        falhas++;
      }
      if (!mounted) return;
    }
    setState(() => _enviando = null);
    await _carregar();

    final avisos = [
      if (falhas > 0) '$falhas imagem(ns) não puderam ser enviadas.',
      if (grandes.isNotEmpty) '${grandes.length} imagem(ns) acima de 10 MB foram ignoradas.',
    ];
    if (avisos.isNotEmpty && mounted) _aviso(avisos.join(' '));
  }

  Future<bool> _confirmarExclusao(BuildContext ctx) async {
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (context) => AlertDialog(
        title: const Text('Excluir imagem?'),
        content: const Text('Esta ação não poderá ser desfeita.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Exclui a imagem; devolve true se excluiu.
  Future<bool> _excluir(BuildContext ctx, CatalogoImagem imagem) async {
    if (!await _confirmarExclusao(ctx)) return false;
    try {
      await _service.excluir(imagem);
    } catch (e) {
      debugPrint('Imagens: excluir falhou id=${imagem.id}: $e');
      _aviso('Não foi possível excluir a imagem.');
      return false;
    }
    if (mounted) setState(() => _imagens = _imagens.where((i) => i.id != imagem.id).toList());
    return true;
  }

  Future<void> _abrirVisualizador(int indice) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (context) => _CatalogoImagemViewer(
        service: _service,
        imagens: _imagens,
        inicial: indice,
        nomeDono: widget.nomeDono,
        onExcluir: widget.podeEditar ? _excluir : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final altura = MediaQuery.sizeOf(context).height;

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: altura * 0.85, maxWidth: 900),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(color: cs.outline.withValues(alpha: 0.45)),
            ),
            child: Padding(
              padding: AppSpacing.paddingLg,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.service.entidade == 'item' ? 'Imagens do item' : 'Imagens do catálogo',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppDestaque.tituloTela(context, theme.textTheme.titleLarge),
                        ),
                      ),
                      IconButton(
                        onPressed: _ocupado ? null : () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Fechar',
                      ),
                    ],
                  ),
                  Text(widget.nomeDono, style: theme.textTheme.titleMedium?.copyWith(color: cs.onSurfaceVariant)),
                  const SizedBox(height: AppSpacing.md),
                  Flexible(child: _corpo(context)),
                  if (widget.podeEditar) ...[
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _ocupado || _carregando || _erro != null ? null : _adicionar,
                        icon: _ocupado
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                            : const Icon(Icons.add_photo_alternate_outlined),
                        label: Text(_ocupado ? 'Enviando $_enviando de $_totalEnvio...' : 'Adicionar imagens'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _corpo(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (_carregando) {
      return const Padding(padding: EdgeInsets.all(AppSpacing.xl), child: Center(heightFactor: 1, child: CircularProgressIndicator()));
    }
    if (_erro != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_erro!, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(onPressed: _carregar, icon: const Icon(Icons.refresh_rounded), label: const Text('Tentar novamente')),
          ],
        ),
      );
    }
    if (_imagens.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Center(
          heightFactor: 1,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined, size: 48, color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
              const SizedBox(height: AppSpacing.sm),
              Text('Nenhuma imagem cadastrada para este ${widget.service.entidade}.', style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ),
        ),
      );
    }
    return GridView.builder(
      shrinkWrap: true,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        mainAxisSpacing: AppSpacing.sm,
        crossAxisSpacing: AppSpacing.sm,
        // Imagem quadrada + barra com Baixar/Excluir.
        childAspectRatio: 0.8,
      ),
      itemCount: _imagens.length,
      itemBuilder: (context, i) => _miniatura(context, i),
    );
  }

  Widget _miniatura(BuildContext context, int i) {
    final cs = Theme.of(context).colorScheme;
    final imagem = _imagens[i];
    final baixando = _baixandoIds.contains(imagem.id);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.45)),
      ),
      child: Column(
        children: [
          // Toque na imagem: abre em tela cheia.
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
              child: Material(
                color: cs.surfaceContainerHighest,
                child: InkWell(
                  onTap: _ocupado ? null : () => _abrirVisualizador(i),
                  child: SizedBox.expand(
                    child: Image.network(
                      imagem.url,
                      // contain: mostra a imagem inteira (cover cortava as laterais
                      // de fotos largas no quadrado da miniatura).
                      fit: BoxFit.contain,
                      cacheWidth: 400,
                      loadingBuilder: (context, child, progress) => progress == null
                          ? child
                          : const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                      errorBuilder: (context, _, __) => Center(child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Ações da imagem (botões padrão do app).
          Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                if (webFileDownloadAvailable)
                  baixando
                      ? const SizedBox(width: 40, height: 40, child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))))
                      : AppActionIconButton.baixar(
                          tooltip: 'Baixar imagem',
                          onPressed: _ocupado ? null : () => _baixar(imagem),
                        ),
                if (widget.podeEditar)
                  AppActionIconButton.delete(
                    tooltip: 'Excluir imagem',
                    onPressed: _ocupado ? null : () => _excluir(context, imagem),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Visualização em tela cheia: desliza entre as imagens (setas no computador),
/// com zoom por pinça/roda do mouse.
class _CatalogoImagemViewer extends StatefulWidget {
  const _CatalogoImagemViewer({required this.service, required this.imagens, required this.inicial, required this.nomeDono, this.onExcluir});

  final CatalogoImagemService service;
  final List<CatalogoImagem> imagens;
  final int inicial;
  final String nomeDono;
  final Future<bool> Function(BuildContext context, CatalogoImagem imagem)? onExcluir;

  @override
  State<_CatalogoImagemViewer> createState() => _CatalogoImagemViewerState();
}

class _CatalogoImagemViewerState extends State<_CatalogoImagemViewer> {
  late final PageController _page = PageController(initialPage: widget.inicial);
  late List<CatalogoImagem> _imagens = List.of(widget.imagens);
  late int _atual = widget.inicial;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _ir(int delta) {
    final alvo = _atual + delta;
    if (alvo < 0 || alvo >= _imagens.length) return;
    _page.animateToPage(alvo, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  bool _baixando = false;

  /// Baixa a imagem atual para a pasta de downloads do navegador.
  Future<void> _baixarAtual() async {
    setState(() => _baixando = true);
    await _baixarImagem(context, widget.service, _imagens[_atual], widget.nomeDono);
    if (mounted) setState(() => _baixando = false);
  }

  Future<void> _excluirAtual() async {
    final imagem = _imagens[_atual];
    final ok = await widget.onExcluir!(context, imagem);
    if (!ok || !mounted) return;
    if (_imagens.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _imagens = _imagens.where((i) => i.id != imagem.id).toList();
      if (_atual >= _imagens.length) _atual = _imagens.length - 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final estreito = MediaQuery.sizeOf(context).width < 600;
    const branco = Colors.white;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _ir(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _ir(1),
      },
      child: Focus(
        autofocus: true,
        child: Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: SafeArea(
            child: Stack(
              children: [
                PageView.builder(
                  controller: _page,
                  itemCount: _imagens.length,
                  onPageChanged: (i) => setState(() => _atual = i),
                  itemBuilder: (context, i) => InteractiveViewer(
                    maxScale: 5,
                    child: Center(
                      child: Image.network(
                        _imagens[i].url,
                        fit: BoxFit.contain,
                        loadingBuilder: (context, child, progress) =>
                            progress == null ? child : const CircularProgressIndicator(color: branco),
                        errorBuilder: (context, _, __) => const Icon(Icons.broken_image_outlined, color: branco, size: 48),
                      ),
                    ),
                  ),
                ),
                // Barra superior: nome do kit/produto, posição e ações.
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: Container(
                    color: Colors.black54,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.nomeDono,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(color: branco),
                          ),
                        ),
                        Text('${_atual + 1} de ${_imagens.length}', style: const TextStyle(color: branco)),
                        if (webFileDownloadAvailable)
                          IconButton(
                            onPressed: _baixando ? null : _baixarAtual,
                            tooltip: 'Baixar imagem',
                            icon: _baixando
                                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: branco))
                                : const Icon(Icons.download_rounded, color: branco),
                          ),
                        if (widget.onExcluir != null)
                          IconButton(
                            onPressed: _excluirAtual,
                            tooltip: 'Excluir imagem',
                            icon: const Icon(Icons.delete_outline_rounded, color: branco),
                          ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          tooltip: 'Fechar',
                          icon: const Icon(Icons.close_rounded, color: branco),
                        ),
                      ],
                    ),
                  ),
                ),
                // Setas: no celular basta deslizar.
                if (!estreito && _atual > 0)
                  Positioned(
                    left: AppSpacing.sm,
                    top: 0,
                    bottom: 0,
                    child: Center(child: _seta(Icons.chevron_left_rounded, 'Anterior', () => _ir(-1))),
                  ),
                if (!estreito && _atual < _imagens.length - 1)
                  Positioned(
                    right: AppSpacing.sm,
                    top: 0,
                    bottom: 0,
                    child: Center(child: _seta(Icons.chevron_right_rounded, 'Próxima', () => _ir(1))),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _seta(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton.filled(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 32),
      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
    );
  }
}
