import 'package:bakepro/pages/cadastros/db_column_lengths.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';

/// Só o nome e a descrição do produto; o resto fica no cadastro. true = salvou.
Future<bool> mostrarEditarProdutoEstoque(BuildContext context, {required int empresaId, required EstoqueLinha linha}) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _EditarProdutoDialog(empresaId, linha)) ?? false;

class _EditarProdutoDialog extends StatefulWidget {
  const _EditarProdutoDialog(this.empresaId, this.linha);

  final int empresaId;
  final EstoqueLinha linha;

  @override
  State<_EditarProdutoDialog> createState() => _EditarProdutoDialogState();
}

class _EditarProdutoDialogState extends State<_EditarProdutoDialog> {
  late final _nome = TextEditingController(text: widget.linha.nome);
  late final _descricao = TextEditingController(text: widget.linha.descricao);
  bool _gravando = false;
  String? _erro;

  @override
  void dispose() {
    _nome.dispose();
    _descricao.dispose();
    super.dispose();
  }

  Future<void> _salvar() async {
    final nome = normalizeCollapsedSpaces(_nome.text);
    final descricao = normalizeMultilineText(_descricao.text);
    if (nome.isEmpty) return setState(() => _erro = 'Informe o nome do produto.');
    if (nome == widget.linha.nome && descricao == widget.linha.descricao) return Navigator.of(context).pop(false);
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoqueService.editarProduto(widget.empresaId, widget.linha.produtoId!, nome: nome, descricao: descricao);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Estoque: editar produto falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.nomeRepetido(e)
            ? 'Já existe um produto com este nome. Informe um nome diferente.'
            : EstoqueService.mensagem(e, 'Não foi possível salvar.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Editar produto'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Muda o cadastro do produto: o nome e a descrição novos aparecem em todo o sistema.',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _nome,
                enabled: !_gravando,
                maxLength: dbColumnMaxLength('produto', 'nome'),
                onChanged: (_) => setState(() => _erro = null),
                decoration: const InputDecoration(labelText: 'Nome'),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _descricao,
                enabled: !_gravando,
                maxLength: dbColumnMaxLength('produto', 'descricao'),
                minLines: 2,
                maxLines: 5,
                onChanged: (_) => setState(() => _erro = null),
                decoration: const InputDecoration(labelText: 'Descrição'),
              ),
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(false), child: const Text('Voltar')),
        FilledButton(onPressed: _gravando ? null : _salvar, child: Text(_gravando ? 'Gravando…' : 'Salvar')),
      ],
    );
  }
}
