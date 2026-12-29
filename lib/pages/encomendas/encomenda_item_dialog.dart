import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Classe do item da encomenda (cada uma tem a sua tabela).
enum ClasseItem {
  produto('Produto', Icons.cookie_rounded),
  kit('Kit', Icons.card_giftcard_rounded),
  adicional('Adicional', Icons.add_box_rounded);

  const ClasseItem(this.rotulo, this.icon);
  final String rotulo;
  final IconData icon;
}

/// Item na tela: linha de `pedidoproduto`, `pedidokit` ou `pedidoadicional`.
class ItemEncomenda {
  ItemEncomenda(this.classe, {this.id});

  final ClasseItem classe;

  /// Id da linha no banco; null = ainda não gravado.
  int? id;

  /// produtoid, kitid ou, no adicional, o itemid (opcional).
  int? refId;
  String nome = '';
  num quantidade = 1;
  num preco = 0;

  /// Só no adicional.
  num custo = 0;

  /// Só no produto e no kit.
  String personalizacao = '';

  /// Só no adicional: o produto a que ele pertence (null = encomenda toda).
  ItemEncomenda? produto;

  num get subtotal => (quantidade * preco * 100).round() / 100;

  String get assinatura => '$classe|$id|$refId|$nome|$quantidade|$preco|$custo|$personalizacao|${identityHashCode(produto)}';
}

/// Opção de produto, kit ou item do estoque com o preço (ou custo) sugerido.
typedef OpcaoItem = ({int id, String nome, num? valor});

/// "3" ou "2,5".
String formatarQuantidade(num q) =>
    q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceAll('.', ',');

/// Inclui ou altera um item. Devolve o item preenchido, ou null se desistiu.
/// [item] é alterado só ao confirmar.
Future<ItemEncomenda?> mostrarItemEncomenda(
  BuildContext context, {
  required ItemEncomenda item,
  required bool novo,
  required List<OpcaoItem> opcoes,
  List<ItemEncomenda> produtosDaEncomenda = const [],
  Set<int> jaUsados = const {},
}) =>
    showDialog<ItemEncomenda>(
      context: context,
      builder: (_) => _ItemDialog(
        item: item,
        novo: novo,
        opcoes: opcoes,
        produtosDaEncomenda: produtosDaEncomenda,
        jaUsados: jaUsados,
      ),
    );

class _ItemDialog extends StatefulWidget {
  const _ItemDialog({required this.item, required this.novo, required this.opcoes, required this.produtosDaEncomenda, required this.jaUsados});

  final ItemEncomenda item;
  final bool novo;
  final List<OpcaoItem> opcoes;
  final List<ItemEncomenda> produtosDaEncomenda;
  final Set<int> jaUsados;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late int? _refId = widget.item.refId;
  late ItemEncomenda? _produto = widget.item.produto;
  late final _nome = TextEditingController(text: widget.item.nome);
  late final _qtd = TextEditingController(text: formatarQuantidade(widget.item.quantidade));
  late final _preco = TextEditingController(text: widget.novo ? '' : formatPtBrMoney(widget.item.preco));
  late final _custo = TextEditingController(text: widget.novo ? '' : formatPtBrMoney(widget.item.custo));
  late final _personalizacao = TextEditingController(text: widget.item.personalizacao);
  String? _erro;

  ClasseItem get _classe => widget.item.classe;
  bool get _adicional => _classe == ClasseItem.adicional;

  static final _valores = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];

  @override
  void dispose() {
    for (final c in [_nome, _qtd, _preco, _custo, _personalizacao]) {
      c.dispose();
    }
    super.dispose();
  }

  void _escolher(int id) {
    final o = widget.opcoes.where((o) => o.id == id).firstOrNull;
    if (o == null) return;
    setState(() {
      _refId = id;
      _erro = null;
      final valor = o.valor == null ? '' : formatPtBrMoney(o.valor!);
      if (_adicional) {
        if (_nome.text.trim().isEmpty) _nome.text = o.nome;
        _custo.text = valor;
      } else {
        _nome.text = o.nome;
        _preco.text = valor;
      }
    });
  }

  void _confirmar() {
    void falhar(String m) => setState(() => _erro = m);
    final nome = _nome.text.trim();
    final qtd = parsePtBrNumber(_qtd.text);
    final preco = parsePtBrNumber(_preco.text);
    if (!_adicional && _refId == null) return falhar('Escolha o ${_classe.rotulo.toLowerCase()}.');
    if (nome.isEmpty) return falhar('Informe a descrição.');
    if (_refId != null && widget.jaUsados.contains(_refId)) {
      return falhar('Este kit já está na encomenda: altere a quantidade dele.');
    }
    if (qtd == null || qtd <= 0) return falhar('Informe a quantidade.');
    if (!_adicional && qtd != qtd.truncate()) return falhar('A quantidade deve ser um número inteiro.');
    if (preco == null || preco < 0) return falhar('Informe o preço por unidade.');
    final custo = _custo.text.trim().isEmpty ? 0 : parsePtBrNumber(_custo.text);
    if (_adicional && (custo == null || custo < 0)) return falhar('Custo inválido.');
    num arredondar(num v) => (v * 100).round() / 100;
    Navigator.of(context).pop(widget.item
      ..refId = _refId
      ..nome = nome
      ..quantidade = _adicional ? arredondar(qtd) : qtd.toInt()
      ..preco = arredondar(preco)
      ..custo = arredondar(custo ?? 0)
      ..personalizacao = _personalizacao.text.trim()
      ..produto = _produto);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final nomeClasse = _classe.rotulo.toLowerCase();
    final campoQtd = TextField(
      controller: _qtd,
      keyboardType: TextInputType.numberWithOptions(decimal: _adicional),
      inputFormatters: [
        if (_adicional) ..._valores else FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(_adicional ? 9 : 5),
      ],
      decoration: const InputDecoration(labelText: 'Quantidade *'),
      onChanged: (_) => setState(() => _erro = null),
    );
    final campoPreco = TextField(
      controller: _preco,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: _valores,
      decoration: const InputDecoration(labelText: 'Preço unitário *', prefixText: 'R\$ '),
      onChanged: (_) => setState(() => _erro = null),
    );
    final total = (parsePtBrNumber(_qtd.text) ?? 0) * (parsePtBrNumber(_preco.text) ?? 0);
    return AlertDialog(
      title: Text(widget.novo ? (_classe == ClasseItem.adicional ? 'Novo adicional' : 'Adicionar $nomeClasse') : 'Alterar $nomeClasse'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Espaço para o rótulo flutuante do primeiro campo.
              const SizedBox(height: 6),
              if (_adicional) ...[
                TextField(
                  controller: _nome,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Descrição *', hintText: 'Ex.: topo de bolo, vela, flores'),
                  onChanged: (_) => setState(() => _erro = null),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              SearchableSelectField<int>(
                options: [for (final o in widget.opcoes) SearchableOption(value: o.id, label: o.nome)],
                value: _refId,
                onChanged: _escolher,
                hint: _adicional ? 'Só se for um item cadastrado' : 'Selecione...',
                decoration: InputDecoration(
                  labelText: _adicional ? 'Item do cadastro (opcional)' : '${_classe.rotulo} *',
                  suffixIcon: _adicional && _refId != null
                      ? IconButton(
                          tooltip: 'Tirar o item',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(() => _refId = null),
                        )
                      : null,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: campoQtd),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(flex: 3, child: campoPreco),
                ],
              ),
              if (_adicional) ...[
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: _custo,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: _valores,
                  decoration: const InputDecoration(
                    labelText: 'Custo unitário',
                    prefixText: 'R\$ ',
                    helperText: 'Quanto você paga por ele. Entra na conta do lucro.',
                    helperMaxLines: 2,
                  ),
                  onChanged: (_) => setState(() => _erro = null),
                ),
                if (widget.produtosDaEncomenda.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  DropdownButtonFormField<ItemEncomenda?>(
                    initialValue: _produto,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Para qual produto'),
                    items: [
                      const DropdownMenuItem(child: Text('Encomenda toda')),
                      for (final p in widget.produtosDaEncomenda)
                        DropdownMenuItem(value: p, child: Text(p.nome, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setState(() => _produto = v),
                  ),
                ],
              ],
              if (!_adicional) ...[
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: _personalizacao,
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: 'Personalização',
                    hintText: _classe == ClasseItem.kit ? 'Ex.: cor da caixa, nome na etiqueta, tema' : 'Ex.: tema, cores, nome, massa e recheio',
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              Text('Total do item: ${formatPtBrCurrency(total)}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _confirmar, child: Text(widget.novo ? 'Adicionar' : 'Alterar')),
      ],
    );
  }
}
