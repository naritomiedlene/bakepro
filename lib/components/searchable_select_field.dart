import 'dart:math' as math;

import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Uma opção do [SearchableSelectField].
class SearchableOption<T> {
  const SearchableOption({required this.value, required this.label, this.searchText});

  final T value;
  final String label;

  /// Texto extra que a busca também procura, sem aparecer na lista
  /// (ex.: apelidos do item, código de barras).
  final String? searchText;
}

/// Combobox com busca: substitui o `DropdownButtonFormField` quando a lista de
/// opções pode ficar grande.
///
/// - Ao abrir, mostra uma caixa de busca (a partir de [searchThreshold] opções)
///   que filtra enquanto digita, sem diferenciar maiúsculas e acentos, e aceita
///   várias palavras em qualquer posição ("choco meio" → "Chocolate Meio Amargo").
/// - O trecho encontrado aparece destacado; o total aparece como "12 de 340".
/// - Teclado: com o campo focado, Enter/Espaço/↓ abrem e digitar uma letra abre
///   já buscando por ela. Na lista: ↑/↓ navegam, Enter escolhe, Esc fecha e Tab
///   escolhe o destacado (se houver busca) e segue para o próximo campo.
/// - Em tela larga abre como menu logo abaixo do campo; em tela estreita, como
///   folha de baixo para cima.
///
/// [onChanged] nulo desabilita o campo. [value] que não estiver em [options]
/// é tratado como "nada selecionado" (mostra [hint]).
///
/// Cadastro sem sair da tela: com [onCreate] e [createLabel], o rodapé da lista
/// mostra "+ [createLabel]" (com busca digitada: `[createLabel] "texto"`).
/// [onCreate] recebe o texto buscado e devolve o valor do registro criado (ou
/// null se cancelado); quem chama deve incluí-lo em [options] antes de
/// devolvê-lo, e o campo então o seleciona via [onChanged].
class SearchableSelectField<T> extends StatefulWidget {
  const SearchableSelectField({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.decoration = const InputDecoration(),
    this.hint = 'Selecione...',
    this.autofocus = false,
    this.searchThreshold = 8,
    this.searchHint = 'Digite para buscar...',
    this.emptyText = 'Nenhuma opção disponível',
    this.createLabel,
    this.onCreate,
    this.optionMaxLines = 1,
    this.selectedMaxLines = 1,
  });

  /// Linhas da opção escolhida, no campo fechado.
  final int selectedMaxLines;

  /// Linhas de cada opção na lista (rótulos longos, ex.: embalagens de compra).
  final int optionMaxLines;

  /// Texto da ação de cadastrar (ex.: "Cadastrar fornecedor"). Requer [onCreate].
  final String? createLabel;

  /// Abre o cadastro do novo registro; devolve o valor criado ou null.
  final Future<T?> Function(String query)? onCreate;

  final List<SearchableOption<T>> options;
  final T? value;
  final ValueChanged<T>? onChanged;
  final InputDecoration decoration;
  final String? hint;
  final bool autofocus;

  /// A caixa de busca só aparece com pelo menos esta quantidade de opções.
  final int searchThreshold;
  final String searchHint;
  final String emptyText;

  @override
  State<SearchableSelectField<T>> createState() => _SearchableSelectFieldState<T>();
}

class _SearchableSelectFieldState<T> extends State<SearchableSelectField<T>> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'SearchableSelectField');
  bool _isOpen = false;

  bool get _enabled => widget.onChanged != null;

  int get _selectedIndex => widget.options.indexWhere((o) => o.value == widget.value);

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    if (!_enabled || _isOpen || event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.arrowDown) {
      _open();
      return KeyEventResult.handled;
    }
    // Digitar uma letra/número com o campo focado já abre buscando por ela.
    final keyboard = HardwareKeyboard.instance;
    final ch = event.character;
    if (ch != null &&
        ch.length == 1 &&
        ch.codeUnitAt(0) > 32 &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed &&
        widget.options.length >= widget.searchThreshold) {
      _open(initialQuery: ch);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _open({String initialQuery = ''}) async {
    if (!_enabled || _isOpen) return;
    _focusNode.requestFocus();

    final navigator = Navigator.of(context);
    final fieldBox = context.findRenderObject() as RenderBox?;
    final overlayBox = navigator.overlay?.context.findRenderObject() as RenderBox?;
    if (fieldBox == null || overlayBox == null) return;
    final anchor = fieldBox.localToGlobal(Offset.zero, ancestor: overlayBox) & fieldBox.size;

    final showSearch = widget.options.length >= widget.searchThreshold;
    final selectedIndex = _selectedIndex;
    final title = widget.decoration.labelText?.replaceAll(RegExp(r'\s*\*$'), '');

    Widget panel({required bool sheet}) => _SearchableSelectPanel<T>(
          options: widget.options,
          selectedIndex: selectedIndex,
          showSearch: showSearch,
          initialQuery: showSearch ? initialQuery : '',
          searchHint: widget.searchHint,
          emptyText: widget.emptyText,
          title: sheet ? title : null,
          createLabel: widget.onCreate != null ? widget.createLabel : null,
          optionMaxLines: widget.optionMaxLines,
        );

    setState(() => _isOpen = true);
    _SelectResult<T>? result;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    if (wide) {
      result = await navigator.push(
        _SearchableSelectRoute<_SelectResult<T>>(anchor: anchor, child: panel(sheet: false)),
      );
    } else {
      result = await showModalBottomSheet<_SelectResult<T>>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: AppDropdownStyle.menuColor(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        ),
        builder: (ctx) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
            child: panel(sheet: true),
          ),
        ),
      );
    }
    if (!mounted) return;
    setState(() => _isOpen = false);

    // "Cadastrar ...": abre o cadastro e seleciona o registro criado.
    if (result != null && result.create) {
      final created = await widget.onCreate?.call(result.query);
      if (!mounted) return;
      if (created != null) widget.onChanged?.call(created);
      _focusNode.requestFocus();
      return;
    }

    if (result != null && result.hasValue) widget.onChanged?.call(result.value as T);
    if (result != null && result.moveNext) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.nextFocus();
      });
    } else {
      _focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseStyle = AppDropdownStyle.menuTextStyle(context) ?? const TextStyle();
    final selectedIndex = _selectedIndex;
    final selected = selectedIndex >= 0 ? widget.options[selectedIndex] : null;

    final decoration = widget.decoration.copyWith(
      enabled: _enabled,
      suffixIcon: widget.decoration.suffixIcon ??
          Icon(Icons.keyboard_arrow_down_rounded, color: _enabled ? cs.onSurfaceVariant : cs.onSurface.withValues(alpha: 0.38)),
    );

    final Widget content;
    if (selected != null) {
      content = Text(
        selected.label,
        maxLines: widget.selectedMaxLines,
        overflow: TextOverflow.ellipsis,
        style: _enabled ? baseStyle : baseStyle.copyWith(color: cs.onSurface.withValues(alpha: 0.38)),
      );
    } else {
      content = Text(
        widget.hint ?? '',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle.copyWith(color: cs.onSurfaceVariant.withValues(alpha: _enabled ? 1 : 0.38)),
      );
    }

    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: _enabled,
      skipTraversal: !_enabled,
      onKeyEvent: _onFieldKey,
      child: Builder(
        builder: (ctx) {
          final hasFocus = Focus.of(ctx).hasFocus;
          return MouseRegion(
            cursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _enabled ? () => _open() : null,
              child: InputDecorator(
                decoration: decoration,
                isFocused: hasFocus || _isOpen,
                // Com hint, o rótulo fica sempre no alto (igual ao dropdown padrão).
                isEmpty: selected == null && (widget.hint == null || widget.hint!.isEmpty),
                child: content,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SelectResult<T> {
  const _SelectResult.value(this.value, {this.moveNext = false})
      : hasValue = true,
        create = false,
        query = '';
  const _SelectResult.none({this.moveNext = false})
      : hasValue = false,
        value = null,
        create = false,
        query = '';
  const _SelectResult.create(this.query)
      : hasValue = false,
        value = null,
        moveNext = false,
        create = true;

  final bool hasValue;
  final T? value;
  final bool moveNext;

  /// Pediu para cadastrar um novo registro (com o texto buscado em [query]).
  final bool create;
  final String query;
}

/// Rota do menu em tela larga: painel posicionado abaixo (ou acima) do campo.
class _SearchableSelectRoute<R> extends PopupRoute<R> {
  _SearchableSelectRoute({required this.anchor, required this.child});

  final Rect anchor;
  final Widget child;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Fechar';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const margin = 8.0;
        const maxPanelHeight = 380.0;
        final screen = constraints.biggest;
        final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

        final spaceBelow = screen.height - bottomInset - anchor.bottom - margin;
        final spaceAbove = anchor.top - margin;
        final placeBelow = spaceBelow >= 260 || spaceBelow >= spaceAbove;
        final maxHeight = math.max(120.0, math.min(maxPanelHeight, placeBelow ? spaceBelow - 4 : spaceAbove - 4));

        final width = math.min(math.max(anchor.width, 300.0), screen.width - margin * 2);
        final left = anchor.left.clamp(margin, math.max(margin, screen.width - width - margin)).toDouble();

        return Stack(
          children: [
            Positioned(
              left: left,
              width: width,
              top: placeBelow ? anchor.bottom + 4 : null,
              bottom: placeBelow ? null : screen.height - anchor.top + 4,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Material(
                  color: AppDropdownStyle.menuColor(context),
                  elevation: 8,
                  borderRadius: AppDropdownStyle.menuRadius,
                  clipBehavior: Clip.antiAlias,
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    return FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child);
  }
}

class _Match<T> {
  const _Match(this.index, this.option, this.ranges);

  final int index;
  final SearchableOption<T> option;

  /// Trechos (início, fim) do rótulo que batem com a busca, já ordenados e unidos.
  final List<(int, int)> ranges;
}

class _SearchableSelectPanel<T> extends StatefulWidget {
  const _SearchableSelectPanel({
    required this.options,
    required this.selectedIndex,
    required this.showSearch,
    required this.initialQuery,
    required this.searchHint,
    required this.emptyText,
    this.title,
    this.createLabel,
    this.optionMaxLines = 1,
  });

  final int optionMaxLines;
  final List<SearchableOption<T>> options;
  final int selectedIndex;
  final bool showSearch;
  final String initialQuery;
  final String searchHint;
  final String emptyText;
  final String? title;
  final String? createLabel;

  @override
  State<_SearchableSelectPanel<T>> createState() => _SearchableSelectPanelState<T>();
}

class _SearchableSelectPanelState<T> extends State<_SearchableSelectPanel<T>> {
  /// Altura fixa de cada opção (para a rolagem pelo teclado); +20 por linha extra.
  late final double _itemExtent = 44.0 + 20.0 * (widget.optionMaxLines - 1);

  late final TextEditingController _query = TextEditingController(text: widget.initialQuery)
    ..selection = TextSelection.collapsed(offset: widget.initialQuery.length);
  final ScrollController _scroll = ScrollController();
  late final List<String> _normalized = widget.options
      .map((o) => semAcentoMinusculo(o.searchText == null || o.searchText!.isEmpty ? o.label : '${o.label}\n${o.searchText}'))
      .toList(growable: false);

  List<_Match<T>> _filtered = const [];
  bool _hasQuery = false;
  int _highlight = 0;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _applyFilter();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Sem busca: deixa a opção escolhida no topo da área visível.
      if (!_hasQuery && widget.selectedIndex >= 0 && _scroll.hasClients) {
        final target = math.min(_highlight * _itemExtent, _scroll.position.maxScrollExtent);
        _scroll.jumpTo(target);
      }
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _applyFilter() {
    final tokens = semAcentoMinusculo(_query.text).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    _hasQuery = tokens.isNotEmpty;

    final starts = <_Match<T>>[];
    final others = <_Match<T>>[];
    for (var i = 0; i < widget.options.length; i++) {
      final norm = _normalized[i];
      if (!tokens.every(norm.contains)) continue;
      final match = _Match<T>(i, widget.options[i], _rangesFor(norm, tokens));
      // Quem começa com a primeira palavra buscada vem primeiro.
      if (tokens.isNotEmpty && norm.startsWith(tokens.first)) {
        starts.add(match);
      } else {
        others.add(match);
      }
    }
    _filtered = [...starts, ...others];

    if (!_hasQuery && widget.selectedIndex >= 0) {
      _highlight = _filtered.indexWhere((m) => m.index == widget.selectedIndex);
      if (_highlight < 0) _highlight = 0;
    } else {
      _highlight = 0;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  static List<(int, int)> _rangesFor(String norm, List<String> tokens) {
    final raw = <(int, int)>[];
    for (final t in tokens) {
      var start = norm.indexOf(t);
      while (start >= 0) {
        raw.add((start, start + t.length));
        start = norm.indexOf(t, start + t.length);
      }
    }
    raw.sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(int, int)>[];
    for (final r in raw) {
      if (merged.isNotEmpty && r.$1 <= merged.last.$2) {
        final last = merged.removeLast();
        merged.add((last.$1, math.max(last.$2, r.$2)));
      } else {
        merged.add(r);
      }
    }
    return merged;
  }

  void _close(_SelectResult<T>? result) {
    if (_done) return;
    _done = true;
    Navigator.of(context).pop(result);
  }

  void _choose(_Match<T> m, {bool moveNext = false}) => _close(_SelectResult<T>.value(m.option.value, moveNext: moveNext));

  void _create() => _close(_SelectResult<T>.create(_query.text.trim()));

  void _chooseHighlighted({bool moveNext = false}) {
    if (_filtered.isEmpty) {
      // Busca sem resultado + Enter: vai direto para o cadastro.
      if (!moveNext && widget.createLabel != null && _hasQuery) _create();
      return;
    }
    _choose(_filtered[_highlight.clamp(0, _filtered.length - 1)], moveNext: moveNext);
  }

  void _moveHighlight(int delta) {
    if (_filtered.isEmpty) return;
    setState(() => _highlight = (_highlight + delta).clamp(0, _filtered.length - 1));
    _ensureVisible();
  }

  void _ensureVisible() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final top = _highlight * _itemExtent;
    final bottom = top + _itemExtent;
    if (top < pos.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > pos.pixels + pos.viewportDimension) {
      _scroll.jumpTo(math.min(bottom - pos.viewportDimension, pos.maxScrollExtent));
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
    } else if (key == LogicalKeyboardKey.pageDown) {
      _moveHighlight(8);
    } else if (key == LogicalKeyboardKey.pageUp) {
      _moveHighlight(-8);
    } else if (event is KeyDownEvent && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      _chooseHighlighted();
    } else if (event is KeyDownEvent && key == LogicalKeyboardKey.escape) {
      _close(null);
    } else if (event is KeyDownEvent && key == LogicalKeyboardKey.tab) {
      if (_hasQuery && _filtered.isNotEmpty && !HardwareKeyboard.instance.isShiftPressed) {
        _chooseHighlighted(moveNext: true);
      } else {
        _close(_SelectResult<T>.none(moveNext: !HardwareKeyboard.instance.isShiftPressed));
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final baseStyle = AppDropdownStyle.menuTextStyle(context) ?? const TextStyle();
    final matchStyle = baseStyle.copyWith(fontWeight: FontWeight.w800, color: cs.primary);
    final total = widget.options.length;

    final Widget list;
    if (_filtered.isEmpty) {
      list = Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Text(
          _hasQuery ? 'Nenhum resultado para "${_query.text.trim()}"' : widget.emptyText,
          textAlign: TextAlign.center,
          style: baseStyle.copyWith(color: cs.onSurfaceVariant),
        ),
      );
    } else {
      list = Scrollbar(
        controller: _scroll,
        thumbVisibility: _filtered.length > 8,
        child: ListView.builder(
          controller: _scroll,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          itemExtent: _itemExtent,
          itemCount: _filtered.length,
          itemBuilder: (context, i) {
            final m = _filtered[i];
            final isSelected = m.index == widget.selectedIndex;
            final isHighlighted = i == _highlight;
            return InkWell(
              onTap: () => _choose(m),
              onHover: (h) {
                if (h && _highlight != i) setState(() => _highlight = i);
              },
              child: Container(
                color: isHighlighted ? cs.primary.withValues(alpha: 0.10) : null,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        _highlightSpans(m, baseStyle.copyWith(fontWeight: isSelected ? FontWeight.w700 : null), matchStyle),
                        maxLines: widget.optionMaxLines,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isSelected) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Icon(Icons.check_rounded, size: 18, color: cs.primary),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    return Focus(
      // Sem caixa de busca o foco fica aqui, para as setas/Enter funcionarem.
      autofocus: !widget.showSearch,
      onKeyEvent: _onKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.title != null && widget.title!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 0),
              child: Text(widget.title!, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
          if (widget.showSearch) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, 0),
              child: TextField(
                controller: _query,
                autofocus: true,
                style: baseStyle,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: widget.searchHint,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpar busca',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () => setState(() {
                            _query.clear();
                            _applyFilter();
                          }),
                        ),
                ),
                onChanged: (_) => setState(_applyFilter),
                onSubmitted: (_) => _chooseHighlighted(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, 0),
              child: Text(
                _hasQuery ? '${_filtered.length} de $total' : '$total opções',
                style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
          Flexible(child: list),
          if (widget.createLabel case final createLabel?) _buildCreateAction(context, createLabel),
        ],
      ),
    );
  }

  /// Rodapé "+ Cadastrar ..." (com o texto buscado entre aspas, se houver).
  Widget _buildCreateAction(BuildContext context, String createLabel) {
    final cs = Theme.of(context).colorScheme;
    final accent = AppDestaque.cor(context);
    final query = _query.text.trim();
    final label = query.isEmpty ? createLabel : '$createLabel "$query"';
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outline.withValues(alpha: 0.25)))),
      child: InkWell(
        onTap: _create,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.add_rounded, size: 20, color: accent),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: accent, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  TextSpan _highlightSpans(_Match<T> m, TextStyle base, TextStyle match) {
    final label = m.option.label;
    if (m.ranges.isEmpty) return TextSpan(text: label, style: base);
    final spans = <TextSpan>[];
    var pos = 0;
    for (final (start, rawEnd) in m.ranges) {
      // Trecho achado só no [searchText] (fora do rótulo): não destaca.
      if (start >= label.length || start < pos) continue;
      final end = math.min(rawEnd, label.length);
      if (start > pos) spans.add(TextSpan(text: label.substring(pos, start)));
      spans.add(TextSpan(text: label.substring(start, end), style: match));
      pos = end;
    }
    if (pos < label.length) spans.add(TextSpan(text: label.substring(pos)));
    return TextSpan(style: base, children: spans);
  }
}
