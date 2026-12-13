import 'package:bakepro/services/item_apelido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Formulário do Item (edição): apelidos do item (ex.: "Leite Moça" no item
/// "Leite condensado"). Ajudam a achar o item nas buscas e a evitar itens
/// duplicados. Incluir/remover grava na hora, sem depender do "Salvar".
class ItemApelidosSection extends StatefulWidget {
  const ItemApelidosSection({super.key, required this.itemId});

  final int itemId;

  @override
  State<ItemApelidosSection> createState() => _ItemApelidosSectionState();
}

class _ItemApelidosSectionState extends State<ItemApelidosSection> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  List<Map<String, dynamic>> _apelidos = const [];
  bool _loading = true;
  bool _gravando = false;
  String? _aviso;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await ItemApelidoService.listar(widget.itemId);
      if (mounted) setState(() => _apelidos = rows);
    } catch (e) {
      debugPrint('Carregar apelidos do item ${widget.itemId} falhou: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _adicionar() async {
    final texto = _ctrl.text.trim();
    if (texto.isEmpty || _gravando) return;
    final chave = ItemApelidoService.chave(texto);
    if (_apelidos.any((a) => ItemApelidoService.chave((a['apelido'] ?? '').toString()) == chave)) {
      setState(() => _aviso = 'Este apelido já está no item.');
      return;
    }
    setState(() {
      _gravando = true;
      _aviso = null;
    });
    try {
      await ItemApelidoService.adicionar(widget.itemId, texto);
      _ctrl.clear();
      await _load();
      // Cursor de volta no campo para digitar o próximo.
      if (mounted) _focus.requestFocus();
    } on PostgrestException catch (e) {
      debugPrint('Incluir apelido falhou: $e');
      if (mounted) setState(() => _aviso = e.code == '23505' ? 'Este apelido já está no item.' : 'Não foi possível incluir o apelido.');
    } catch (e) {
      debugPrint('Incluir apelido falhou: $e');
      if (mounted) setState(() => _aviso = 'Não foi possível incluir o apelido.');
    } finally {
      if (mounted) setState(() => _gravando = false);
    }
  }

  Future<void> _remover(Map<String, dynamic> a) async {
    final id = (a['itemapelidoid'] as num?)?.toInt();
    if (id == null) return;
    setState(() => _aviso = null);
    try {
      await ItemApelidoService.remover(id);
      await _load();
    } catch (e) {
      debugPrint('Remover apelido falhou: $e');
      if (mounted) setState(() => _aviso = 'Não foi possível remover o apelido.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    if (_loading) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Apelidos', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(
            'Outros nomes do item (ex.: "Leite Moça"). Acham o item nas buscas e evitam cadastrar o mesmo item duas vezes.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_apelidos.isNotEmpty) ...[
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final a in _apelidos)
                  InputChip(
                    label: Text((a['apelido'] ?? '').toString()),
                    onDeleted: () => _remover(a),
                    deleteButtonTooltipMessage: 'Remover apelido',
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          TextField(
            controller: _ctrl,
            focusNode: _focus,
            enabled: !_gravando,
            maxLength: 80,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _adicionar(),
            decoration: InputDecoration(
              labelText: 'Novo apelido',
              hintText: 'Digite e tecle Enter',
              counterText: '',
              errorText: _aviso,
              suffixIcon: IconButton(
                tooltip: 'Incluir apelido',
                onPressed: _gravando ? null : _adicionar,
                icon: _gravando
                    ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
                    : Icon(Icons.add_rounded, color: cs.primary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
