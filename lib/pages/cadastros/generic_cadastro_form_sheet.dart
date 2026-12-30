import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/models/app_user.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bakepro/components/observacao_dialog.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/db_column_lengths.dart';
import 'package:bakepro/pages/compras/compra/compra_pagamento.dart';
import 'package:bakepro/pages/cadastros/item/item_apelidos_section.dart';
import 'package:bakepro/pages/cadastros/item/item_custos_section.dart';
import 'package:bakepro/services/item_apelido_service.dart';
import 'package:bakepro/services/unidade_conversao_service.dart';
import 'package:bakepro/pages/cadastros/item/item_embalagens_section.dart';
import 'package:bakepro/services/cep_service.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/kit_service.dart';
import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/services/totaldespesas_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/picked_file_bytes.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:bakepro/utils/web_file_input.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:postgrest/postgrest.dart';
import 'package:provider/provider.dart';

class _DigitsOnlyMaxLengthFormatter extends TextInputFormatter {
  _DigitsOnlyMaxLengthFormatter(this.maxDigits);
  final int maxDigits;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final truncated = digits.length > maxDigits ? digits.substring(0, maxDigits) : digits;
    return TextEditingValue(text: truncated, selection: TextSelection.collapsed(offset: truncated.length));
  }
}

/// Formats Brazilian dates while typing: dd/MM/aaaa.
///
/// Keeps only digits and inserts `/` after day and month.
class _BrDateFormatter extends TextInputFormatter {
  const _BrDateFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final truncated = digits.length > 8 ? digits.substring(0, 8) : digits;

    final b = StringBuffer();
    for (int i = 0; i < truncated.length; i += 1) {
      b.write(truncated[i]);
      if (i == 1 || i == 3) {
        if (i != truncated.length - 1) b.write('/');
      }
    }

    final formatted = b.toString();
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

/// Formats pt-BR decimals while typing.
///
/// Rules:
/// - Digits only for integer part (and optional comma for decimals)
/// - Thousands separator: '.' (optional)
/// - Decimal separator: ','
/// - Limits integer/decimal digits
///
/// Note: this formatter is UI-only; saving still parses into a `num`.
class _PtBrDecimalFormatter extends TextInputFormatter {
  const _PtBrDecimalFormatter({
    required this.maxIntDigits,
    required this.decimalDigits,
    required this.useThousandsSeparator,
  });

  final int maxIntDigits;
  final int decimalDigits;
  final bool useThousandsSeparator;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final raw = newValue.text;

    // Keep only digits and comma.
    final cleaned = raw.replaceAll(RegExp(r'[^0-9,]'), '');
    final parts = cleaned.split(',');
    final intPartRaw = parts.isNotEmpty ? parts.first : '';
    final decPartRaw = parts.length > 1 ? parts.sublist(1).join() : '';

    var intDigits = intPartRaw.replaceAll(RegExp(r'\D'), '');
    if (intDigits.length > maxIntDigits) intDigits = intDigits.substring(0, maxIntDigits);

    var decDigits = decPartRaw.replaceAll(RegExp(r'\D'), '');
    if (decDigits.length > decimalDigits) decDigits = decDigits.substring(0, decimalDigits);

    String formattedInt;
    if (intDigits.isEmpty) {
      formattedInt = '';
    } else if (!useThousandsSeparator) {
      formattedInt = intDigits;
    } else {
      final b = StringBuffer();
      for (int i = 0; i < intDigits.length; i++) {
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

/// Currency-like formatter that always keeps 2 decimal digits (pt-BR): `0,00`.
///
/// It treats the typed digits as "cents" and formats as: `<inteiro>,<2 dec>`.
/// Example inputs (digits only):
/// - `` -> `0,00`
/// - `1` -> `0,01`
/// - `12` -> `0,12`
/// - `123` -> `1,23`
class _PtBrCentsFormatter extends TextInputFormatter {
  const _PtBrCentsFormatter({required this.maxIntDigits});

  final int maxIntDigits;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      return const TextEditingValue(text: '0,00', selection: TextSelection.collapsed(offset: 4));
    }

    // Limit integer digits (excluding the 2 decimal digits).
    final maxTotalDigits = maxIntDigits + 2;
    final truncated = digits.length > maxTotalDigits ? digits.substring(digits.length - maxTotalDigits) : digits;

    final padded = truncated.padLeft(3, '0');
    final intPart = padded.substring(0, padded.length - 2);
    final decPart = padded.substring(padded.length - 2);

    final normalizedInt = intPart.replaceFirst(RegExp(r'^0+'), '');
    final formattedInt = normalizedInt.isEmpty ? '0' : normalizedInt;
    final formatted = '$formattedInt,$decPart';

    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

/// Formats Brazilian phone numbers as:
/// - 9 digits: 99999-9999
/// - 8 digits: 9999-9999
///
/// (DDD is stored in a separate field in this app.)
class _BrPhoneNumberFormatter extends TextInputFormatter {
  const _BrPhoneNumberFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final truncated = digits.length > 9 ? digits.substring(0, 9) : digits;

    String formatted;
    if (truncated.length <= 4) {
      formatted = truncated;
    } else if (truncated.length <= 8) {
      // 8 digits: 9999-9999
      formatted = '${truncated.substring(0, 4)}-${truncated.substring(4)}';
    } else {
      // 9 digits: 99999-9999
      formatted = '${truncated.substring(0, 5)}-${truncated.substring(5)}';
    }

    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

/// Formats Brazilian CPF while typing: 999.999.999-99
class _CpfFormatter extends TextInputFormatter {
  const _CpfFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final truncated = digits.length > 11 ? digits.substring(0, 11) : digits;

    String formatted;
    if (truncated.length <= 3) {
      formatted = truncated;
    } else if (truncated.length <= 6) {
      formatted = '${truncated.substring(0, 3)}.${truncated.substring(3)}';
    } else if (truncated.length <= 9) {
      formatted = '${truncated.substring(0, 3)}.${truncated.substring(3, 6)}.${truncated.substring(6)}';
    } else {
      formatted =
          '${truncated.substring(0, 3)}.${truncated.substring(3, 6)}.${truncated.substring(6, 9)}-${truncated.substring(9)}';
    }

    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

/// Formats Brazilian CNPJ while typing: 99.999.999/9999-99
///
/// Stores only digits in the controller (formatting is UI-only).
class _CnpjFormatter extends TextInputFormatter {
  const _CnpjFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final truncated = digits.length > 14 ? digits.substring(0, 14) : digits;

    String formatted;
    if (truncated.length <= 2) {
      formatted = truncated;
    } else if (truncated.length <= 5) {
      formatted = '${truncated.substring(0, 2)}.${truncated.substring(2)}';
    } else if (truncated.length <= 8) {
      formatted = '${truncated.substring(0, 2)}.${truncated.substring(2, 5)}.${truncated.substring(5)}';
    } else if (truncated.length <= 12) {
      formatted =
          '${truncated.substring(0, 2)}.${truncated.substring(2, 5)}.${truncated.substring(5, 8)}/${truncated.substring(8)}';
    } else {
      formatted =
          '${truncated.substring(0, 2)}.${truncated.substring(2, 5)}.${truncated.substring(5, 8)}/${truncated.substring(8, 12)}-${truncated.substring(12)}';
    }

    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

class GenericCadastroFormSheet extends StatefulWidget {
  const GenericCadastroFormSheet({
    super.key,
    required this.definition,
    this.initialRow,
    this.forcedValues,
    this.hiddenColumns = const <String>{},
    this.readOnlyColumns = const <String>{},
    this.prefillValues,
    this.inlineCreateSugestoes,
    this.abrirCadastroFk,
    this.parentLabel,
    this.aviso,
    this.subtitulo,
  });

  final CadastroDefinition definition;
  final Map<String, dynamic>? initialRow;

  /// Valores iniciais sugeridos (editáveis, ao contrário de [forcedValues]).
  /// Ex.: o texto buscado no combobox vira o Nome fantasia do novo fornecedor.
  final Map<String, dynamic>? prefillValues;

  /// Nome sugerido ao cadastrar um registro novo pelo combobox de uma FK
  /// (coluna da FK -> nome), usado quando nada foi digitado na busca.
  /// Ex.: De/Para da importação de compra -> "Cadastrar item" já vem com a
  /// descrição da nota.
  final Map<String, String>? inlineCreateSugestoes;

  /// Coluna de FK cujo cadastro ("Cadastrar ...") já abre junto com o
  /// formulário; ao salvar, o registro novo fica escolhido no campo. Ex.: De/Para
  /// -> nova embalagem de um item que ainda não existe: abre o Novo Item.
  final String? abrirCadastroFk;

  /// Cadastro aberto de dentro de outro formulário (ex.: "Item: Adesivo").
  /// Mostra essa trilha acima do título, borda em destaque e o botão
  /// "Salvar e selecionar" — para deixar claro que o usuário segue no
  /// formulário de origem.
  final String? parentLabel;

  /// Values that will always be applied on save (and can be used to prefill the UI).
  /// Useful for creating nested records like ingrediente where `receitaid` must be fixed.
  final Map<String, dynamic>? forcedValues;

  /// Columns to omit from the form UI.
  final Set<String> hiddenColumns;

  /// Columns that should render but not be editable.
  final Set<String> readOnlyColumns;

  /// Aviso no topo do formulário (ex.: item feito por uma receita, com os
  /// campos de custo e unidade travados).
  final String? aviso;

  /// Linha em destaque abaixo do título (ex.: "Item: Avelã" na embalagem).
  final String? subtitulo;

  @override
  State<GenericCadastroFormSheet> createState() => _GenericCadastroFormSheetState();
}

/// Detalhes do Item selecionado no cadastro de Despesas Variáveis.
class DespesaVariavelItemDetailsCard extends StatelessWidget {
  const DespesaVariavelItemDetailsCard({
    super.key,
    required this.itemRow,
    required this.marcaNome,
    required this.unidadeLabel,
    required this.isLoading,
    required this.formatCurrency4,
  });

  final Map<String, dynamic>? itemRow;
  final String? marcaNome;
  final String? unidadeLabel;
  final bool isLoading;
  final String Function(num value) formatCurrency4;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    final nome = itemRow?['nome']?.toString().trim();
    final custo = itemRow?['custounitario'];
    final custoNum = (custo is num) ? custo : num.tryParse(custo?.toString() ?? '');
    final unitSuffix = (unidadeLabel != null && unidadeLabel!.trim().isNotEmpty) ? '/${unidadeLabel!.trim()}' : '/un';

    Widget line(String label, String value) => Row(
          children: [
            Expanded(flex: 3, child: Text(label, style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant))),
            Expanded(flex: 5, child: Text(value, style: t.bodyMedium?.copyWith(color: cs.onSurface))),
          ],
        );

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: DecoratedBox(
        key: ValueKey('${itemRow?['itemid']}-${isLoading ? 'loading' : 'ready'}'),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
        ),
        child: Padding(
          padding: AppSpacing.paddingMd,
          child: isLoading
              ? Row(
                  children: [
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text('Carregando detalhes do item…', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.info_outline_rounded, color: cs.primary),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text('Detalhes do Item', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    if (nome != null && nome.isNotEmpty) ...[line('Nome', nome), const SizedBox(height: AppSpacing.xs)],
                    if (marcaNome != null && marcaNome!.isNotEmpty) ...[
                      line('Marca', marcaNome!),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                    if (unidadeLabel != null && unidadeLabel!.isNotEmpty) ...[
                      line('Unidade', unidadeLabel!),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                    // Mesmo padrão do formulário de item: "Custo unitário (R$/gr)" e valor "R$ 0,0464/gr".
                    if (custoNum != null) line('Custo unitário (R\$$unitSuffix)', '${formatCurrency4(custoNum)}$unitSuffix'),
                    if (itemRow == null) Text('Selecione um item para ver os detalhes.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
        ),
      ),
    );
  }
}

class _GenericCadastroFormSheetState extends State<GenericCadastroFormSheet> {

  /// Campos de texto longo exibidos em várias linhas (hoje: Descrição de Kit, Produto e Receita).
  bool _isMultilineField(CadastroField f) =>
      f.type == CadastroFieldType.text && const {'descricao', 'obs'}.contains(f.column.toLowerCase());

  bool _shouldNormalizeCadastroText(CadastroField f) {
    // Only normalize free text fields.
    if (f.type != CadastroFieldType.text) return false;
    final c = f.column.toLowerCase();

    // Do not normalize sensitive/auth-like inputs.
    if (isProbablySensitiveTextField(c)) return false;

    // Do not normalize technical/blob-like fields.
    if (c.contains('base64') || c.contains('mime')) return false;

    // Email/site are handled separately and are expected to have no spaces.
    if (c == 'email' || c == 'site' || c == 'urlfornecedor') return false;
    return true;
  }
  final Map<String, TextEditingController> _ctrls = {};
  final Map<String, List<Map<String, dynamic>>> _fkOptions = {};
  final Set<String> _fkLoading = {};
  final Map<String, bool> _obscureByColumn = {};
  bool _isSaving = false;
  String? _error;
  bool _usuarioEmpresaAutoAssigned = false;
  bool _empresaDeliveryEmpresaAutoAssigned = false;

  void _clearErrorOnUserInteraction() {
    if (!mounted) return;
    if (_error == null) return;
    setState(() => _error = null);
  }

  Map<String, dynamic>? _dvItemRow;
  String? _dvMarcaNome;
  String? _dvUnidadeLabel;
  bool _dvLoadingDetails = false;

  bool _dvRecomputing = false;
  bool _dvValorMensalManualOverride = false;
  final FocusNode _dvValorMensalFocusNode = FocusNode(debugLabel: 'dv_valormensal');

  // Empresa logo (stored in DB as base64).
  Uint8List? _empresaLogoBytes;
  String? _empresaLogoMime;
  bool _empresaLogoDirty = false;

  // Empresa/Fornecedor: busca do endereço pelo CEP (ViaCEP, com BrasilAPI de reserva).
  bool get _temBuscaCep => _isEmpresa || _isFornecedor;
  final FocusNode _empresaEnderecoFocusNode = FocusNode(debugLabel: 'cep_endereco');
  final FocusNode _empresaNumeroFocusNode = FocusNode(debugLabel: 'cep_numero');
  bool _cepBuscando = false;
  String? _cepErro;
  String? _cepAviso;
  String _cepUltimoBuscado = '';
  int _cepRequisicao = 0;

  // Campos preenchidos pelo CEP ficam travados; para mudar, troca-se o CEP.
  // Destravam se o CEP for apagado/alterado ou se a busca falhar.
  bool _cepTravaCidadeUf = false;
  bool _cepTravaBairro = false;

  bool _empresaCampoTravadoPeloCep(String column) {
    if (!_temBuscaCep) return false;
    if (column == 'cidade' || column == 'ufid') return _cepTravaCidadeUf;
    if (column == 'bairro') return _cepTravaBairro;
    return false;
  }

  /// Edição de empresa com CEP já gravado: mantém a trava dos campos
  /// que vieram preenchidos.
  void _initEmpresaTravasCep() {
    final cep = CepService.somenteDigitos(_ctrls['cep']?.text ?? '');
    if (cep.length != 8) return;
    _cepUltimoBuscado = cep;
    _cepTravaCidadeUf =
        (_ctrls['cidade']?.text.trim().isNotEmpty ?? false) && (_ctrls['ufid']?.text.trim().isNotEmpty ?? false);
    _cepTravaBairro = _ctrls['bairro']?.text.trim().isNotEmpty ?? false;
  }

  /// Colunas opcionais de endereço: apagadas na edição gravam null.
  /// (No fornecedor todo o endereço é opcional; na empresa endereço/cidade são NOT NULL.)
  Set<String> get _enderecoOpcionais => _isFornecedor
      ? const {'cep', 'endereco', 'numero', 'complemento', 'bairro', 'cidade'}
      : const {'cep', 'numero', 'complemento', 'bairro'};

  void _onEmpresaCepChanged(String text) {
    final digits = CepService.somenteDigitos(text);
    if (digits.length < 8) {
      // Usuário apagou/alterou: permite buscar de novo o mesmo CEP depois.
      _cepUltimoBuscado = '';
      _cepRequisicao++; // descarta resposta pendente
      if (_cepBuscando || _cepErro != null || _cepAviso != null || _cepTravaCidadeUf || _cepTravaBairro) {
        setState(() {
          _cepBuscando = false;
          _cepErro = null;
          _cepAviso = null;
          _cepTravaCidadeUf = false;
          _cepTravaBairro = false;
        });
      }
      return;
    }
    if (digits == _cepUltimoBuscado) return;
    _buscarEmpresaCep(digits);
  }

  Future<void> _buscarEmpresaCep(String digits) async {
    _cepUltimoBuscado = digits;
    final req = ++_cepRequisicao;
    setState(() {
      _cepBuscando = true;
      _cepErro = null;
      _cepAviso = null;
      _cepTravaCidadeUf = false;
      _cepTravaBairro = false;
    });

    try {
      final end = await CepService.buscar(digits);
      if (!mounted || req != _cepRequisicao) return;

      // Sempre substitui rua e bairro: vazio limpa o que veio de um CEP anterior.
      _ctrls['endereco']?.text = end.logradouro;
      _ctrls['bairro']?.text = end.bairro;
      if (end.cidade.isNotEmpty) _ctrls['cidade']?.text = end.cidade;
      final ufId = _ufIdPorSigla(end.uf);
      if (ufId != null) _ctrls['ufid']?.text = ufId.toString();

      setState(() {
        _cepBuscando = false;
        _cepTravaCidadeUf = end.cidade.isNotEmpty && ufId != null;
        _cepTravaBairro = end.bairro.isNotEmpty;
        _cepAviso = end.isCepGeralDaCidade
            ? 'CEP geral da cidade: preencha o endereço e o bairro.'
            : (ufId == null && end.uf.isNotEmpty ? 'UF ${end.uf} não encontrada: selecione manualmente.' : null);
      });

      // CEP geral: o endereço precisa ser digitado; senão, segue para o Número.
      if (end.isCepGeralDaCidade) {
        _empresaEnderecoFocusNode.requestFocus();
      } else {
        _empresaNumeroFocusNode.requestFocus();
      }
    } on CepNaoEncontradoException {
      if (!mounted || req != _cepRequisicao) return;
      setState(() {
        _cepBuscando = false;
        _cepErro = 'CEP não encontrado. Confira o número ou preencha o endereço manualmente.';
      });
    } catch (e) {
      debugPrint('Busca de CEP falhou: $e');
      if (!mounted || req != _cepRequisicao) return;
      setState(() {
        _cepBuscando = false;
        _cepErro = 'Não foi possível consultar o CEP (sem conexão?). Preencha o endereço manualmente.';
        // Permite tentar de novo redigitando o último dígito.
        _cepUltimoBuscado = '';
      });
    }
  }

  num? _ufIdPorSigla(String sigla) {
    if (sigla.isEmpty) return null;
    for (final r in _fkOptions['ufid'] ?? const <Map<String, dynamic>>[]) {
      if ((r['sigla'] ?? '').toString().toUpperCase() == sigla) {
        final id = r['ufid'];
        if (id is num) return id;
      }
    }
    return null;
  }

  bool get _isEdit => widget.initialRow != null;

  // Imposto e taxas da empresa (tabela `empresasetup`).
  bool get _isEmpresaTaxas => widget.definition.keyName == 'empresataxas';
  static const Set<String> _empresaTaxasValueColumns = {'imposto', 'taxaadm', 'taxamotoboy', 'taxapix', 'taxacartaocredito'};

  bool get _isUsuario => widget.definition.keyName == 'usuario';

  bool get _isProduto => widget.definition.keyName == 'produto';

  /// Produto: códigos do cupom fiscal e quantos dígitos cada um tem.
  static const _digitosFiscais = {'ncm': 8, 'cest': 7, 'cfop': 4, 'csosn': 3};

  /// Produto de revenda: escolhe o item comprado e não tem quantidade produzida.
  bool get _isProdutoRevenda => _isProduto && _ctrls['tipo']?.text.trim().toUpperCase() == ProdutoRevenda.revenda;

  bool get _isItem => widget.definition.keyName == 'item';

  // ---- Fator de conversão calculado (Item e Embalagem de compra) --------------
  // Mesma unidade = 1; mesmo grupo (kg -> g) = razão dos fatores; grupos
  // diferentes (unid -> g) = sugere o fator já usado no item. Continua editável
  // (pode ser rendimento: 1 kg de limão = 42 g de zeste).
  bool get _temFatorAuto => _isItem || widget.definition.table == 'embalagemcompra';

  bool get _isEmbalagemCompraForm => widget.definition.table == 'embalagemcompra';

  /// Embalagem: "1 emb. = 5.000 g · Custo: R$ 0,0851/g" (preço ÷ qtde na unidade de uso).
  String? _embPrecoAjuda() {
    double? n(String c) => _parsePtBrNumber(_ctrls[c]?.text ?? '')?.toDouble();
    final itens = n('qtditemporembalagem');
    final conteudo = n('conteudoitem');
    final fator = n('fatorconversao');
    final preco = n('precoembalagem');
    if (itens == null || conteudo == null || fator == null || itens <= 0 || conteudo <= 0 || fator <= 0) {
      return 'Preencha o tamanho da embalagem para ver o custo.';
    }
    final qtd = itens * conteudo * fator;
    final unidade = _unidadesInfo[_embItemUnidadeId]?.nome ?? '';
    final emb = '1 emb. = ${_formatPtBrThousands(qtd, qtd == qtd.roundToDouble() ? 0 : 2)} $unidade'.trim();
    if (preco == null || preco <= 0) return '$emb · Informe o preço para calcular o custo.';
    return '$emb · Custo: R\$ ${_formatPtBrFixed(preco / qtd, 4)}${unidade.isEmpty ? '' : '/$unidade'}';
  }
  Map<int, UnidadeInfo> _unidadesInfo = const {};

  /// Embalagem: unidade de uso, unidade de conteúdo e fator do item escolhido.
  int? _embItemUnidadeId;
  int? _embItemConteudoUnidadeId;
  double? _embItemFator;

  /// Último fator preenchido automaticamente (para não apagar o que o usuário digitou).
  double? _fatorAuto;

  int? _fatorCtrlId(String column) => int.tryParse(_ctrls[column]?.text.trim() ?? '');
  int? get _fatorDeId => _fatorCtrlId('conteudounidadeid');
  int? get _fatorParaId => _isItem ? _fatorCtrlId('unidadeid') : _embItemUnidadeId;

  Future<void> _iniciarFatorAuto() async {
    final unidades = await UnidadeConversaoService.carregar();
    if (!mounted) return;
    setState(() => _unidadesInfo = unidades);
    if (!_isItem) {
      await _carregarItemDaEmbalagem();
    } else {
      _atualizarFatorAutomatico();
    }
  }

  Future<void> _carregarItemDaEmbalagem() async {
    final itemId = _fatorCtrlId('itemid');
    if (itemId == null) {
      setState(() {
        _embItemUnidadeId = null;
        _embItemConteudoUnidadeId = null;
        _embItemFator = null;
      });
      return;
    }
    try {
      final row = await SupabaseConfig.client
          .from('item')
          .select('unidadeid, conteudounidadeid, fatorconversao')
          .eq('itemid', itemId)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _embItemUnidadeId = (row?['unidadeid'] as num?)?.toInt();
        _embItemConteudoUnidadeId = (row?['conteudounidadeid'] as num?)?.toInt();
        _embItemFator = (row?['fatorconversao'] as num?)?.toDouble();
      });
      _atualizarFatorAutomatico();
    } catch (e) {
      debugPrint('Carregar unidade do item da embalagem falhou: $e');
    }
  }

  /// Preenche o fator quando dá para calcular (ou sugerir), sem sobrescrever
  /// um valor que o usuário digitou.
  void _atualizarFatorAutomatico() {
    final ctrl = _ctrls['fatorconversao'];
    if (ctrl == null || _unidadesInfo.isEmpty) return;
    final de = _fatorDeId;
    var novo = UnidadeConversaoService.fatorPadrao(_unidadesInfo, de, _fatorParaId);
    // Embalagem com a mesma unidade de conteúdo do item: sugere o fator que o
    // item já usa (vale para unid -> g e para rendimento, ex.: 1 kg -> 42 g).
    if (!_isItem && de != null && de == _embItemConteudoUnidadeId && (_embItemFator ?? 0) > 0) {
      novo = _embItemFator;
    }
    if (novo == null) return;
    final atual = _parsePtBrNumber(ctrl.text.trim());
    final podeTrocar = atual == null || atual == 0 || (_fatorAuto != null && atual == _fatorAuto);
    if (!podeTrocar || atual == novo) {
      _fatorAuto ??= atual?.toDouble() == novo ? novo : _fatorAuto;
      return;
    }
    _fatorAuto = novo;
    ctrl.text = _formatPtBrFixed(novo, 4);
    if (_isItem) _recomputeItemQtdeComprada();
    setState(() {});
  }

  /// 1000 -> "1.000"; 1,03 -> "1,03" (sem zeros sobrando).
  String _fatorFmt(num v) {
    var t = _formatPtBrThousands(v, 4);
    if (t.contains(',')) t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r',$'), '');
    return t;
  }

  /// Texto embaixo do fator: leitura da conversão e aviso quando difere do padrão.
  String? _fatorAjuda() {
    if (!_temFatorAuto || _unidadesInfo.isEmpty) return null;
    final de = _unidadesInfo[_fatorDeId]?.nome;
    final para = _unidadesInfo[_fatorParaId]?.nome;
    if (de == null || para == null) return null;
    final atual = _parsePtBrNumber(_ctrls['fatorconversao']?.text.trim() ?? '');
    final padrao = UnidadeConversaoService.fatorPadrao(_unidadesInfo, _fatorDeId, _fatorParaId);
    if (padrao != null) {
      if (atual == null || atual == 0 || atual == padrao) return '1 $de = ${_fatorFmt(padrao)} $para (calculado)';
      return 'Diferente da conversão padrão (1 $de = ${_fatorFmt(padrao)} $para). É rendimento? Confira.';
    }
    if (atual == null || atual == 0) return 'Informe quanto 1 $de vale em $para (ex.: 1 ovo = 50 g).';
    return '1 $de = ${_fatorFmt(atual)} $para. Unidades de tipos diferentes: confira.';
  }

  /// Id do item para a seção de embalagens de compra: só na edição de item
  /// comprado (origem 'C'); item produzido pela empresa não tem embalagem.
  /// Origem do custo em uso do item ('C' cadastro, 'U' último, 'M' médio,
  /// 'A' anterior). Fora de 'C', o custo veio das compras e o Salvar do item
  /// não o recalcula pelos campos de compra do cadastro.
  late String _itemCustoOrigem = (widget.initialRow?['custoorigem'] ?? 'C').toString();

  bool get _itemCustoDasCompras => _isItem && _isEdit && _itemCustoOrigem != 'C';

  Future<void> _recarregarItemCustoOrigem(int itemId) async {
    try {
      final r = await SupabaseConfig.client.from('item').select('custoorigem, custounitario').eq('itemid', itemId).maybeSingle();
      if (r == null || !mounted) return;
      setState(() => _itemCustoOrigem = (r['custoorigem'] ?? 'C').toString());
    } catch (e) {
      debugPrint('Recarregar origem do custo do item $itemId falhou: $e');
    }
  }

  int? get _itemEmbalagensId {
    if (!_isItem || !_isEdit) return null;
    final row = widget.initialRow!;
    if ((row['origem'] ?? 'C').toString().trim().toUpperCase() == 'P') return null;
    final id = row['itemid'];
    return id is num ? id.toInt() : null;
  }

  bool get _isRateioDespesa => widget.definition.keyName == 'rateiodespesa';

  bool get _isEmpresa => widget.definition.keyName == 'empresa';

  bool get _isFornecedor => widget.definition.keyName == 'fornecedor';

  /// Colunas escondidas pelas Configurações da empresa (ex.: Fornecedor sem
  /// CNPJ/Razão social obrigatórios). Não aparecem, não são validadas e não são
  /// enviadas ao salvar (na edição, o valor já gravado é mantido).
  final Set<String> _configHiddenColumns = {};

  /// Muda quando uma embalagem é alterada, para a seção Custos recarregar.
  int _custosVersao = 0;

  /// Usuário: com perfil de acesso no banco, o perfil substitui o tipo.
  bool _usuarioColunaOculta(String column) {
    if (!_isUsuario) return false;
    final comPerfil = context.read<AppSessionController>().controlePerfilAtivo;
    return column == (comPerfil ? 'tipousuario' : 'perfilid');
  }

  /// Item: a origem não é escolhida. Item novo é comprado (padrão do banco) e o
  /// "Controlar estoque" da receita marca o produzido. Só aparece no produzido que
  /// ficou sem receita, para poder voltar a "Comprado".
  bool _itemOrigemOculta(String column) {
    if (!_isItem || column != 'origem') return false;
    final row = widget.initialRow;
    final produzidoSemReceita =
        row != null && row['receitaid'] == null && (row['origem'] ?? '').toString().trim().toUpperCase() == 'P';
    return !produzidoSemReceita;
  }

  bool _isHidden(String column) =>
      _usuarioColunaOculta(column) ||
      _itemOrigemOculta(column) ||
      widget.hiddenColumns.contains(column) || _configHiddenColumns.contains(column) || _itemColunaDaEmbalagem(column);

  /// Item comprado: fornecedor, marca, tamanho, fator e preço ficam nas
  /// Embalagens de compra (uma por forma de comprar). O custo do cadastro vem
  /// do preço da embalagem, calculado pelo banco. Item produzido (P) mantém
  /// os campos, menos marca e fornecedor: o que é feito aqui não tem.
  static const Set<String> _itemColunasDaEmbalagem = {
    'marcaid',
    'fornecedorid',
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

  bool _itemColunaDaEmbalagem(String column) {
    if (!_isItem || !_itemColunasDaEmbalagem.contains(column)) return false;
    if (column == 'marcaid' || column == 'fornecedorid') return true;
    final origem = (_ctrls['origem']?.text ?? 'C').trim().toUpperCase();
    return origem != 'P' && widget.initialRow?['receitaid'] == null;
  }

  /// Fornecedor: aplica as Configurações "CNPJ obrigatório" e "Razão social obrigatória".
  Future<void> _loadFornecedorConfiguracoes() async {
    final rowEmpresa = widget.initialRow?['empresaid'];
    final empresaId = rowEmpresa is num ? rowEmpresa.toInt() : context.read<AppSessionController>().empresaId;
    final cnpj = await ConfiguracaoService.lerBool(empresaId, ConfiguracaoService.fornecedorCnpjObrigatorio);
    final razao = await ConfiguracaoService.lerBool(empresaId, ConfiguracaoService.fornecedorRazaoSocialObrigatoria);
    if (!mounted) return;
    setState(() {
      _configHiddenColumns
        ..clear()
        ..addAll([if (!cnpj) 'cnpj', if (!razao) 'razaosocial']);
    });
  }

  bool get _isCompra => widget.definition.keyName == 'compra';

  bool get _isCompraItem => widget.definition.keyName == 'compraitem';

  bool get _isCartaoPagamento => widget.definition.keyName == 'cartaopagamento';

  /// Compra: forma de pagamento escolhida ('1' PIX, '2' débito, '3' crédito, '4' dinheiro).
  String get _compraForma => _ctrls['formapagamento']?.text.trim() ?? '';

  /// Compra: crédito permite parcelar; nas demais formas é sempre 1x.
  bool get _compraParcelada => _compraForma == '3';

  /// Compra: tipo de cartão exigido pela forma ('D'/'C'), ou null sem cartão.
  String? get _compraTipoCartao => compraTipoCartaoDaForma(_compraForma);

  /// Compra: valor da parcela = valor da compra / parcelas (2 casas).
  num? _compraValorParcela() {
    final valor = _parsePtBrNumber(_ctrls['valorcompra']?.text.trim() ?? '');
    final qtd = _compraParcelada ? int.tryParse(_ctrls['qtdparcelas']?.text.trim() ?? '') : 1;
    if (valor == null || qtd == null || qtd <= 0) return null;
    return (valor / qtd * 100).roundToDouble() / 100;
  }

  /// Compra: ao trocar a forma de pagamento, limpa o cartão de outro tipo e
  /// volta para 1x fora do crédito.
  void _onCompraFormaChanged() {
    final tipo = _compraTipoCartao;
    final cartaoCtrl = _ctrls['cartaopagamentoid'];
    if (cartaoCtrl != null && cartaoCtrl.text.trim().isNotEmpty) {
      final id = int.tryParse(cartaoCtrl.text.trim());
      final row = (_fkOptions['cartaopagamentoid'] ?? const <Map<String, dynamic>>[])
          .where((r) => (r['cartaopagamentoid'] as num?)?.toInt() == id)
          .firstOrNull;
      if (tipo == null || row == null || (row['tipo'] ?? '').toString().trim().toUpperCase() != tipo) {
        cartaoCtrl.clear();
      }
    }
    if (!_compraParcelada) _ctrls['qtdparcelas']?.text = '1';
    _sugerirCompraPrimeiraFatura();
  }

  /// Cartão de pagamento: tipo escolhido no formulário ('C'/'D').
  String get _cartaoTipo => _ctrls['tipo']?.text.trim().toUpperCase() ?? '';

  /// Cartão de pagamento: dias de fechamento/vencimento da fatura.
  bool _isCartaoDia(String column) => _isCartaoPagamento && (column == 'diafatura' || column == 'diafechamento');

  /// Compra: linha do cartão escolhido (com os dias da fatura), ou null.
  Map<String, dynamic>? get _compraCartaoRow {
    final id = int.tryParse(_ctrls['cartaopagamentoid']?.text.trim() ?? '');
    if (id == null) return null;
    return (_fkOptions['cartaopagamentoid'] ?? const <Map<String, dynamic>>[])
        .where((r) => (r['cartaopagamentoid'] as num?)?.toInt() == id)
        .firstOrNull;
  }

  /// Compra no crédito: sugere a data da 1ª fatura pelo fechamento e
  /// vencimento do cartão (o usuário pode mudar). As parcelas são geradas no
  /// banco (pagamentoparcelado) a partir dessa data.
  void _sugerirCompraPrimeiraFatura() {
    if (!_compraParcelada) return;
    final cartao = _compraCartaoRow;
    final compra = _parseBrDate(_ctrls['datacompra']?.text ?? '');
    final pagamento = _ctrls['datapagamento'];
    if (cartao == null || compra == null || pagamento == null) return;

    final d = compraPrimeiraFatura(
      compra,
      diaVencimento: (cartao['diafatura'] as num?)?.toInt(),
      diaFechamento: (cartao['diafechamento'] as num?)?.toInt(),
    );
    if (d == null) return;
    pagamento.text = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  bool get _isDespesaVariavel => widget.definition.keyName == 'despesavariavel';

  bool get _hasStatusField => _ctrls.containsKey('status');

  String? get _empresaTipoDocumento {
    if (!_isEmpresa) return null;
    final raw = _ctrls['tipodocumento']?.text.trim().toUpperCase();
    if (raw == 'J' || raw == 'F') return raw;
    return null;
  }

  String? get _fornecedorTipoDocumento {
    if (!_isFornecedor) return null;
    final raw = _ctrls['tipodocumento']?.text.trim().toUpperCase();
    if (raw == 'J' || raw == 'F') return raw;
    return null;
  }

  static bool _isValidCpf(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 11) return false;
    // Reject sequences like 00000000000, 11111111111, ...
    if (RegExp(r'^(\d)\1{10}\$').hasMatch(digits)) return false;

    final nums = digits.split('').map(int.parse).toList(growable: false);
    int sum1 = 0;
    for (int i = 0; i < 9; i += 1) {
      sum1 += nums[i] * (10 - i);
    }
    int dv1 = (sum1 * 10) % 11;
    if (dv1 == 10) dv1 = 0;
    if (dv1 != nums[9]) return false;

    int sum2 = 0;
    for (int i = 0; i < 10; i += 1) {
      sum2 += nums[i] * (11 - i);
    }
    int dv2 = (sum2 * 10) % 11;
    if (dv2 == 10) dv2 = 0;
    return dv2 == nums[10];
  }

  static bool _isValidCnpj(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 14) return false;
    if (RegExp(r'^(\d)\1{13}\$').hasMatch(digits)) return false;

    final nums = digits.split('').map(int.parse).toList(growable: false);
    const w1 = [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];
    const w2 = [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];

    int sum1 = 0;
    for (int i = 0; i < 12; i += 1) {
      sum1 += nums[i] * w1[i];
    }
    int mod1 = sum1 % 11;
    final dv1 = (mod1 < 2) ? 0 : 11 - mod1;
    if (dv1 != nums[12]) return false;

    int sum2 = 0;
    for (int i = 0; i < 13; i += 1) {
      sum2 += nums[i] * w2[i];
    }
    int mod2 = sum2 % 11;
    final dv2 = (mod2 < 2) ? 0 : 11 - mod2;
    return dv2 == nums[13];
  }

  num? _parsePtBrNumber(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;

    // Pontos em grupos de 3 sem vírgula ("1.000", "12.345.678") são separador de
    // milhar das máscaras pt-BR — não decimal. Antes, "1.000" virava 1.
    final isPtBrThousandsOnly = RegExp(r'^-?\d{1,3}(\.\d{3})+$').hasMatch(t);

    // Fast path: accept standard dot-decimal input (e.g. "10.12").
    // This avoids turning decimals into thousands when users type '.' as decimal.
    final direct = isPtBrThousandsOnly ? null : num.tryParse(t);
    if (direct != null) return direct;

    // pt-BR normalization: remove thousand separators '.' and swap ',' -> '.'
    // Examples:
    //  - 21,20 -> 21.20
    //  - 1.234,56 -> 1234.56
    final normalized = t.replaceAll('.', '').replaceAll(',', '.');
    return num.tryParse(normalized);
  }

  String _formatPtBrFixed(num value, int decimalDigits) {
    final s = value.toStringAsFixed(decimalDigits);
    return s.replaceAll('.', ',');
  }

  String _formatPtBrThousands(num value, int decimalDigits) {
    final fixed = value.toStringAsFixed(decimalDigits);
    final parts = fixed.split('.');
    var intPart = parts.first;
    final decPart = parts.length > 1 ? parts.last : '';

    final sb = StringBuffer();
    for (int i = 0; i < intPart.length; i += 1) {
      sb.write(intPart[i]);
      final remaining = intPart.length - i - 1;
      if (remaining > 0 && remaining % 3 == 0) sb.write('.');
    }
    final formattedInt = sb.toString();
    if (decimalDigits <= 0) return formattedInt;
    return '$formattedInt,${decPart.padRight(decimalDigits, '0')}';
  }

  String _formatPtBrCurrencyThousands(num value, int decimalDigits) => 'R\$ ${_formatPtBrThousands(value, decimalDigits)}';

  void _recomputeDespesaVariavelValorMensal() {
    if (!_isDespesaVariavel) return;
    if (_dvRecomputing) return;
    // Se o usuário editou manualmente o valor mensal, não sobrescrever.
    // Ele pode tocar no ícone de recalcular para voltar ao automático.
    if (_dvValorMensalManualOverride) return;
    // Se o campo está com foco (usuário digitando), não recalcular no meio da edição.
    if (_dvValorMensalFocusNode.hasFocus) return;

    final totalCtrl = _ctrls['valormensal'];
    if (totalCtrl == null) return;

    final consumoRaw = _ctrls['consumomensal']?.text.trim() ?? '';
    final consumo = _parsePtBrNumber(consumoRaw);

    final custoRaw = _dvItemRow?['custounitario'];
    final custo = (custoRaw is num) ? custoRaw.toDouble() : double.tryParse(custoRaw?.toString() ?? '');

    if (consumo == null || custo == null) return;

    final total = consumo * custo;
    final formatted = _formatPtBrThousands(total, 2);
    if (totalCtrl.text.trim() == formatted) return;

    _dvRecomputing = true;
    try {
      totalCtrl.text = formatted;
    } finally {
      _dvRecomputing = false;
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadDespesaVariavelItemDetails(int itemId) async {
    if (!_isDespesaVariavel) return;
    setState(() {
      _dvLoadingDetails = true;
      _dvItemRow = null;
      _dvMarcaNome = null;
      _dvUnidadeLabel = null;
    });

    try {
      final item = await SupabaseService.selectSingle(
        'item',
        select: 'itemid,nome,marcaid,unidadeid,custounitario',
        filters: {'itemid': itemId},
      );
      if (!mounted) return;

      if (item == null) {
        setState(() => _dvItemRow = null);
        return;
      }

      String? marcaNome;
      final marcaId = item['marcaid'];
      if (marcaId is num) {
        final marca = await SupabaseService.selectSingle('marca', select: 'marcaid,nome', filters: {'marcaid': marcaId.toInt()});
        marcaNome = marca?['nome']?.toString();
      }

      String? unidadeLabel;
      final unidadeId = item['unidadeid'];
      if (unidadeId is num) {
        final unidade = await SupabaseService.selectSingle('unidade', select: 'unidadeid,unidade', filters: {'unidadeid': unidadeId.toInt()});
        unidadeLabel = unidade?['unidade']?.toString();
      }

      if (!mounted) return;
      setState(() {
        _dvItemRow = item;
        _dvMarcaNome = marcaNome?.trim().isEmpty ?? true ? null : marcaNome?.trim();
        _dvUnidadeLabel = unidadeLabel?.trim().isEmpty ?? true ? null : unidadeLabel?.trim();
      });

      _recomputeDespesaVariavelValorMensal();
    } catch (e) {
      debugPrint('Failed to load DespesaVariavel item details itemId=$itemId: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar detalhes do item.');
    } finally {
      if (!mounted) return;
      setState(() => _dvLoadingDetails = false);
    }
  }

  DateTime? _parseBrDate(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    // dd/MM/yyyy
    // NOTE: do NOT escape the `$` end-of-string anchor.
    final m = RegExp(r'^(\d{2})\/(\d{2})\/(\d{4})$').firstMatch(t);
    if (m == null) return null;
    final dd = int.tryParse(m.group(1)!);
    final mm = int.tryParse(m.group(2)!);
    final yyyy = int.tryParse(m.group(3)!);
    if (dd == null || mm == null || yyyy == null) return null;
    try {
      final dt = DateTime(yyyy, mm, dd);
      // Validate that DateTime didn't overflow (e.g., 32/01/2025 => Feb 1).
      if (dt.year != yyyy || dt.month != mm || dt.day != dd) return null;
      return dt;
    } catch (_) {
      return null;
    }
  }

  String _formatBrDate(dynamic initial) {
    if (initial == null) return '';
    if (initial is DateTime) {
      final dd = initial.day.toString().padLeft(2, '0');
      final mm = initial.month.toString().padLeft(2, '0');
      final yyyy = initial.year.toString().padLeft(4, '0');
      return '$dd/$mm/$yyyy';
    }
    final raw = initial.toString().trim();
    if (raw.isEmpty) return '';
    // Accept ISO date: yyyy-MM-dd or yyyy-MM-ddTHH:mm...
    final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw);
    if (iso != null) {
      final yyyy = iso.group(1)!;
      final mm = iso.group(2)!;
      final dd = iso.group(3)!;
      return '$dd/$mm/$yyyy';
    }
    // If already in dd/MM/yyyy, keep.
    if (RegExp(r'^\d{2}\/\d{2}\/\d{4}$').hasMatch(raw)) return raw;
    return raw;
  }

  String _formatBrDateTime(dynamic initial) {
    if (initial == null) return '';
    DateTime? dt;
    if (initial is DateTime) {
      dt = initial;
    } else {
      final raw = initial.toString().trim();
      if (raw.isEmpty) return '';
      dt = DateTime.tryParse(raw);
    }
    if (dt == null) return initial.toString();
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final yyyy = dt.year.toString().padLeft(4, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$dd/$mm/$yyyy $hh:$min';
  }

  String _formatCpfDigits(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    final v = digits.length > 11 ? digits.substring(0, 11) : digits;
    if (v.length <= 3) return v;
    if (v.length <= 6) return '${v.substring(0, 3)}.${v.substring(3)}';
    if (v.length <= 9) return '${v.substring(0, 3)}.${v.substring(3, 6)}.${v.substring(6)}';
    return '${v.substring(0, 3)}.${v.substring(3, 6)}.${v.substring(6, 9)}-${v.substring(9)}';
  }

  String _formatCnpjDigits(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    final v = digits.length > 14 ? digits.substring(0, 14) : digits;
    if (v.length <= 2) return v;
    if (v.length <= 5) return '${v.substring(0, 2)}.${v.substring(2)}';
    if (v.length <= 8) return '${v.substring(0, 2)}.${v.substring(2, 5)}.${v.substring(5)}';
    if (v.length <= 12) {
      return '${v.substring(0, 2)}.${v.substring(2, 5)}.${v.substring(5, 8)}/${v.substring(8)}';
    }
    return '${v.substring(0, 2)}.${v.substring(2, 5)}.${v.substring(5, 8)}/${v.substring(8, 12)}-${v.substring(12)}';
  }

  String _formatBrPhone9or8(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    final v = digits.length > 9 ? digits.substring(0, 9) : digits;
    if (v.length <= 4) return v;
    if (v.length <= 8) return '${v.substring(0, 4)}-${v.substring(4)}';
    return '${v.substring(0, 5)}-${v.substring(5)}';
  }

  String _formatInitialValueForField(CadastroField f, dynamic initial) {
    if (initial == null) return '';
    final rawText = initial.toString();

    if (f.column.toLowerCase() == 'dataatualizacao') return _formatBrDateTime(initial);

    // Documents (stored as digits on DB; shown masked in UI).
    if ((_isEmpresa || _isFornecedor) && f.column == 'cpf') return _formatCpfDigits(rawText);
    if ((_isEmpresa || _isFornecedor) && f.column == 'cnpj') return _formatCnpjDigits(rawText);

    // Empresa phone number (DDD is a separate field).
    if (_isEmpresa && f.column == 'celular') return _formatBrPhone9or8(rawText);

    // CEP: só dígitos no BD; mostrado como 00000-000.
    if (_temBuscaCep && f.column == 'cep') return CepService.formatar(rawText);

    // Numeric fields with pt-BR decimal mask should open already formatted.
    if (f.type == CadastroFieldType.number) {
      final parsed = (initial is num) ? initial : _parsePtBrNumber(rawText);
      if (parsed == null) return rawText;

      if (widget.definition.keyName == 'ingrediente' && f.column == 'quantidadegrama') {
        return _formatPtBrFixed(parsed, 4);
      }
      if (widget.definition.keyName == 'produtoreceita' && f.column == 'quantidadereceita') {
        return _formatPtBrFixed(parsed, 2);
      }
      if (_isProduto && f.column == 'valorvenda') {
        return _formatPtBrFixed(parsed, 2);
      }
      if (_isItem && (f.column == 'custounitario' || f.column == 'fatorconversao' || f.column == 'conteudoitem')) {
        return _formatPtBrFixed(parsed, 4);
      }
      if (_isItem && (f.column == 'qtdecomprada' || f.column == 'valorcompra')) {
        return _formatPtBrThousands(parsed, 2);
      }
      if (widget.definition.table == 'embalagemcompra' && f.column == 'precoembalagem') {
        return _formatPtBrThousands(parsed, 2);
      }
      if (_isRateioDespesa && (f.column == 'totaldespesafixa' || f.column == 'valormensal')) {
        // Despesas Fixas agora usam `despesafixa.valormensal` (monetário).
        return _formatPtBrThousands(parsed, 2);
      }

      if (_isDespesaVariavel && f.column == 'consumomensal') {
        return _formatPtBrFixed(parsed, 4);
      }
      if (_isDespesaVariavel && f.column == 'valormensal') {
        return _formatPtBrThousands(parsed, 2);
      }

      if (_isCompra && (f.column == 'valorcompra' || f.column == 'valorparcela')) {
        return _formatPtBrThousands(parsed, 2);
      }
      if ((_isCompra && f.column == 'qtdparcelas') || _isCartaoDia(f.column)) {
        return parsed.toInt().toString();
      }
      if (_isCompraItem && (f.column == 'quantidade' || f.column == 'valorunitario')) {
        return _formatPtBrThousands(parsed, 2);
      }
      if (widget.definition.keyName == 'empresadelivery' && f.column == 'taxadelivery') {
        return _formatPtBrThousands(parsed, 2);
      }
      if (_isEmpresaTaxas && _empresaTaxasValueColumns.contains(f.column)) {
        return _formatPtBrThousands(parsed, 2);
      }
      // Other numeric fields: keep as-is.
      return rawText;
    }

    // Date fields (stored as ISO date / DateTime on DB; shown as dd/MM/yyyy in UI).
    if ((_isCompra && (f.column == 'datacompra' || f.column == 'datapagamento')) || (_isCompraItem && f.column == 'datavalidade')) {
      return _formatBrDate(initial);
    }

    return rawText;
  }

  bool get _hasUsuarioEmpresaSelected {
    if (!_isUsuario) return true;
    final raw = _ctrls['empresaid']?.text.trim() ?? '';
    return raw.isNotEmpty;
  }

  /// Coluna do primeiro campo editável: recebe o cursor ao abrir o formulário.
  /// Ignora campos ocultos, de auditoria, status na inclusão, empresa (fixa/automática)
  /// e campos calculados/bloqueados.
  String? _autoFocusColumnCache;
  bool _autoFocusResolved = false;
  String? get _autoFocusColumn {
    if (_autoFocusResolved) return _autoFocusColumnCache;
    _autoFocusResolved = true;
    // O campo fixo (identificador) aparece primeiro na tela.
    final pinned = _pinnedField;
    if (pinned != null && !widget.readOnlyColumns.contains(pinned.column)) {
      return _autoFocusColumnCache = pinned.column;
    }
    for (final f in widget.definition.fields) {
      final c = f.column;
      if (_isHidden(c) || widget.readOnlyColumns.contains(c)) continue;
      if (c.toLowerCase() == 'dataatualizacao') continue;
      if (_isStatusField(f) && !_isEdit) continue;
      if (c == 'empresaid') continue;
      if (_isItem && (c == 'custounitario' || c == 'qtdecomprada')) continue;
      if (_isDespesaVariavel && c == 'valormensal') continue;
      // EmpresaDelivery: na edição a associação (empresa/delivery) não muda.
      if (_isEdit && widget.definition.keyName == 'empresadelivery' && c == 'deliveryid') continue;
      _autoFocusColumnCache = c;
      break;
    }
    return _autoFocusColumnCache;
  }

  bool _autoFocusFor(CadastroField f) => f.column == _autoFocusColumn;

  @override
  void initState() {
    super.initState();
    for (final f in widget.definition.fields) {
      // Never prefill password fields (even on edit) to avoid leaking hashes.
      if (_isSenhaField(f)) {
        _ctrls[f.column] = TextEditingController(text: '');
        _obscureByColumn[f.column] = true;
        continue;
      }

      final initial = widget.initialRow?[f.column];
      final initialText = _formatInitialValueForField(f, initial);
      _ctrls[f.column] = TextEditingController(text: initialText);
    }

    if (_isEmpresa) {
      _initEmpresaLogoFromRow(widget.initialRow);
    }
    if (_temBuscaCep) {
      _initEmpresaTravasCep();
    }

    // Default: any cadastro that has `status` should start as Ativo ('A') when inserting.
    if (!_isEdit && _hasStatusField) {
      final ctrl = _ctrls['status']!;
      if (ctrl.text.trim().isEmpty) ctrl.text = 'A';
    }

    // Compra: 1 parcela por padrão (compras antigas também, sem valor gravado).
    if (_isCompra) {
      final ctrl = _ctrls['qtdparcelas'];
      if (ctrl != null && ctrl.text.trim().isEmpty) ctrl.text = '1';
    }

    // Kit: canais de venda padrão "Todos os canais" (T) — no novo kit e em kit
    // antigo sem valor.
    if (widget.definition.keyName == 'kit') {
      final ctrl = _ctrls['canalvenda'];
      if (ctrl != null && ctrl.text.trim().isEmpty) ctrl.text = kitCanalVendaTodos;
    }

    // Produto: tipo padrão "Fabricado" (F).
    if (_isProduto) {
      final ctrl = _ctrls['tipo'];
      if (ctrl != null && ctrl.text.trim().isEmpty) ctrl.text = ProdutoRevenda.fabricado;
      final origem = _ctrls['origemfiscal'];
      if (origem != null && origem.text.trim().isEmpty) origem.text = '0';
    }

    // Item: origem padrão "Comprado" (C) — no novo item e em item antigo sem valor.
    if (_isItem) {
      final ctrl = _ctrls['origem'];
      if (ctrl != null && ctrl.text.trim().isEmpty) ctrl.text = 'C';
    }

    if (_isDespesaVariavel) {
      _ctrls['consumomensal']?.addListener(_recomputeDespesaVariavelValorMensal);
      // `valormensal` é calculado (consumo × custo unitário) e não deve ser editável.
      // Mantemos o valor sempre derivado do consumo/item selecionado.
    }

    if (_isItem) {
      // `custounitario` é calculado e não editável: recalcula ao mudar qtde/fator/valor.
      for (final col in const ['qtdecomprada', 'fatorconversao', 'valorcompra']) {
        _ctrls[col]?.addListener(_recomputeItemCustoUnitario);
      }
      // `qtdecomprada` é calculada: embalagens × itens por embalagem × conteúdo por item.
      for (final col in _itemQtdeCompradaColumns) {
        _ctrls[col]?.addListener(_recomputeItemQtdeComprada);
      }
    }

    // Defaults: newly added numeric columns that are NOT NULL in the DB.
    // Keep this conservative and only apply on insert.
    if (!_isEdit) {
      for (final col in const ['custounitario', 'taxadelivery', 'qtdembalagem', 'qtditemporembalagem']) {
        final ctrl = _ctrls[col];
        if (ctrl == null) continue;
        if (ctrl.text.trim().isEmpty) {
          ctrl.text = switch (col) {
            'custounitario' => '0,0000',
            'taxadelivery' => '0,00',
            'qtdembalagem' || 'qtditemporembalagem' => '1',
            _ => '0',
          };
        }
      }
      // Item novo: conteúdo por item parte de 0 (default do banco, not null).
      final conteudo = _isItem ? _ctrls['conteudoitem'] : null;
      if (conteudo != null && conteudo.text.trim().isEmpty) conteudo.text = '0,0000';
      // Item novo: Qtde comprada fica vazia até informar o conteúdo por item.
      if (_isItem) _recomputeItemQtdeComprada();
    }

    // Apply forced values as initial UI state (without overriding existing edit values).
    final forced = widget.forcedValues;
    if (forced != null) {
      for (final entry in forced.entries) {
        final col = entry.key;
        if (!_ctrls.containsKey(col)) continue;
        final current = _ctrls[col]!.text.trim();
        if (current.isEmpty) {
          _ctrls[col]!.text = entry.value?.toString() ?? '';
        }
      }
    }

    // Valores sugeridos (ex.: texto buscado no combobox de origem).
    final prefill = widget.prefillValues;
    if (prefill != null) {
      for (final entry in prefill.entries) {
        final ctrl = _ctrls[entry.key];
        final v = entry.value?.toString().trim() ?? '';
        // Sugestão explícita: substitui também os padrões do novo registro
        // (ex.: origem "Comprado", 1 embalagem).
        if (ctrl != null && v.isNotEmpty && widget.forcedValues?.containsKey(entry.key) != true) ctrl.text = v;
      }
    }

    // NOTE: empresa auto-assign/lock for Usuario is handled reactively in didChangeDependencies.

    // Kick off FK option loads (if any).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadForeignKeyOptions();
      final abrirFk = widget.abrirCadastroFk;
      if (abrirFk != null) _abrirCadastroFkAoAbrir(abrirFk);

      if (_isFornecedor) _loadFornecedorConfiguracoes();
      if (_temFatorAuto) _iniciarFatorAuto();

      // EmpresaDelivery: the available Delivery options depend on the selected empresa.
      // So we reload only the delivery combo whenever empresa changes.
      if (widget.definition.keyName == 'empresadelivery') {
        _ctrls['empresaid']?.addListener(_onEmpresaDeliveryEmpresaChanged);
      }

      if (_isDespesaVariavel) {
        final raw = _ctrls['itemid']?.text.trim() ?? '';
        final id = int.tryParse(raw);
        if (id != null) _loadDespesaVariavelItemDetails(id);
      }
    });
  }

  void _onEmpresaDeliveryEmpresaChanged() {
    if (!mounted) return;
    if (widget.definition.keyName != 'empresadelivery') return;
    // Debounce-ish: only reload if the value changed since last reload.
    // We keep it simple; the query is cheap and capped.
    _loadForeignKeyOptions(columns: const {'deliveryid'});
  }

  void _initEmpresaLogoFromRow(Map<String, dynamic>? row) {
    if (row == null) return;
    try {
      final b64 = (row['logo_base64'] ?? row['logobase64'] ?? row['imagemlogo_base64'] ?? row['imagem_logo_base64'] ?? row['logo'])?.toString().trim();
      final mime = (row['logo_mime'] ?? row['logomime'])?.toString().trim();
      if (mime != null && mime.isNotEmpty && mime.toLowerCase() != 'null') _empresaLogoMime = mime;
      if (b64 != null && b64.isNotEmpty && b64.toLowerCase() != 'null') {
        final lower = b64.toLowerCase();
        if (lower.startsWith('http://') || lower.startsWith('https://')) return;
        _empresaLogoBytes = base64Decode(b64);
      }
    } catch (e) {
      debugPrint('Failed to init empresa logo from row: $e');
      _empresaLogoBytes = null;
      _empresaLogoMime = null;
    }
  }

  Future<PickedFileBytes?> _pickImageBytes() async {
    try {
      if (webFileInputAvailable) {
        return pickWebFileBytes(accept: 'image/*');
      }
      final result = await FilePicker.pickFiles(type: FileType.image, withData: true, allowMultiple: false);
      if (result == null || result.files.isEmpty) return null;
      final f = result.files.first;
      final bytes = f.bytes;
      if (bytes == null) return null;
      return PickedFileBytes(bytes: bytes, name: f.name, mimeType: f.extension);
    } on MissingPluginException catch (e, st) {
      debugPrint('Image picker MissingPluginException: $e\n$st');
      return null;
    } catch (e, st) {
      debugPrint('Image picker failed: $e\n$st');
      return null;
    }
  }

  String? _inferImageMime(PickedFileBytes file) {
    final m = file.mimeType;
    if (m == null) return null;
    final lower = m.toLowerCase();
    if (lower.startsWith('image/')) return lower;
    if (lower == 'png') return 'image/png';
    if (lower == 'jpg' || lower == 'jpeg') return 'image/jpeg';
    if (lower == 'webp') return 'image/webp';
    return null;
  }

  Future<void> _onPickEmpresaLogo() async {
    final picked = await _pickImageBytes();
    if (!mounted) return;
    if (picked == null || picked.bytes.isEmpty) {
      debugPrint('Empresa logo pick returned null/empty (webFileInputAvailable=$webFileInputAvailable)');
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Não foi possível carregar a imagem selecionada. Tente novamente.'),
          behavior: SnackBarBehavior.floating,
          showCloseIcon: true,
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }
    setState(() {
      _empresaLogoBytes = picked.bytes;
      _empresaLogoMime = _inferImageMime(picked) ?? _empresaLogoMime ?? 'image/png';
      _empresaLogoDirty = true;
    });
  }

  void _onRemoveEmpresaLogo() {
    setState(() {
      _empresaLogoBytes = null;
      _empresaLogoMime = null;
      _empresaLogoDirty = true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = context.watch<AppSessionController>();

    // EmpresaDelivery / Imposto e taxas: para usuário tipo E, travar/preencher a empresa logada.
    if (widget.definition.keyName == 'empresadelivery' || _isEmpresaTaxas) {
      if (session.isSuperAdmin) return;

      final tipo = (session.profile?.tipoUsuario ?? '').trim().toUpperCase();
      if (tipo != 'E') return;
      if (_empresaDeliveryEmpresaAutoAssigned) return;

      final empresaId = session.empresaId;
      if (empresaId == null) return;

      final ctrl = _ctrls['empresaid'];
      if (ctrl == null) return;
      if (ctrl.text.trim().isNotEmpty) {
        _empresaDeliveryEmpresaAutoAssigned = true;
        return;
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ctrl.text.trim().isNotEmpty) return;
        ctrl.text = empresaId.toString();
        _empresaDeliveryEmpresaAutoAssigned = true;
        setState(() {});
      });
      return;
    }

    if (!_isUsuario) return;

    // If the session profile loads after the sheet opens, we still need to:
    // - auto-assign empresa for non-admin users
    // - keep empresa editable for admin users
    // Apenas Admin geral (A) pode escolher empresa livremente.
    if (session.isSuperAdmin) return;
    if (_usuarioEmpresaAutoAssigned) return;

    final empresaId = session.empresaId;
    if (empresaId == null) return;

    final ctrl = _ctrls['empresaid'];
    if (ctrl == null) return;
    if (ctrl.text.trim().isNotEmpty) {
      _usuarioEmpresaAutoAssigned = true;
      return;
    }

    // Defer controller mutation to the end of the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ctrl.text.trim().isNotEmpty) return;
      ctrl.text = empresaId.toString();
      _usuarioEmpresaAutoAssigned = true;
      setState(() {});
    });
  }

  @override
  void dispose() {
    if (_isDespesaVariavel) {
      _ctrls['consumomensal']?.removeListener(_recomputeDespesaVariavelValorMensal);
    }

    if (_isItem) {
      for (final col in const ['qtdecomprada', 'fatorconversao', 'valorcompra']) {
        _ctrls[col]?.removeListener(_recomputeItemCustoUnitario);
      }
      for (final col in _itemQtdeCompradaColumns) {
        _ctrls[col]?.removeListener(_recomputeItemQtdeComprada);
      }
    }

    if (widget.definition.keyName == 'empresadelivery') {
      _ctrls['empresaid']?.removeListener(_onEmpresaDeliveryEmpresaChanged);
    }

    _dvValorMensalFocusNode.dispose();
    _empresaEnderecoFocusNode.dispose();
    _empresaNumeroFocusNode.dispose();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadForeignKeyOptions({Set<String>? columns}) async {
    final session = context.read<AppSessionController>();
    // For FK dropdowns that are scoped by empresa, prefer the empresa currently
    // selected/filled in the form (important for admin users that can change it),
    // falling back to the session empresa.
    int? resolveEmpresaIdForScopedQueries() {
      final raw = _ctrls['empresaid']?.text.trim();
      if (raw != null && raw.isNotEmpty) {
        final parsed = int.tryParse(raw);
        if (parsed != null) return parsed;
      }
      return session.empresaId;
    }

    final empresaIdForScopedQueries = resolveEmpresaIdForScopedQueries();

    final fkFields = widget.definition.fields.where((f) => f.fk != null && !_usuarioColunaOculta(f.column)).where((f) => columns == null || columns.contains(f.column)).toList();
    if (fkFields.isEmpty) return;

    setState(() {
      _error = null;
      _fkLoading.addAll(fkFields.map((f) => f.column));
    });

    try {
      await Future.wait(
        fkFields.map((f) => _loadForeignKeyOptionsForField(f, empresaIdForScopedQueries)),
      );
    } catch (e) {
      debugPrint('Load FK options failed (${widget.definition.table}): $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar listas de seleção.');
    } finally {
      if (!mounted) return;
      setState(() => _fkLoading.clear());
    }
  }

  Future<void> _loadForeignKeyOptionsForField(CadastroField f, int? empresaIdForScopedQueries) async {
    final fk = f.fk!;

    // Base filters that are supported by the generic FK loader.
    final filters = <String, dynamic>{};
    if (fk.scopedByEmpresa && empresaIdForScopedQueries != null) {
      filters['empresaid'] = empresaIdForScopedQueries;
    }

    // Ingrediente -> Item: somente itens do tipo "1" (ex.: insumo) devem aparecer no combo.
    // (Pedido: "No cadastro de ingredientes, somente mostrar no combo box itens com tipoitemid=1")
    if (widget.definition.keyName == 'ingrediente' && f.column == 'itemid' && fk.table == 'item') {
      filters['tipoitemid'] = 1;
    }

    // Material -> Item: somente itens do tipo "3" devem aparecer no combo.
    if (widget.definition.keyName == 'material' && f.column == 'itemid' && fk.table == 'item') {
      filters['tipoitemid'] = 3;
    }

    // Despesa Variável -> Item: somente itens do tipo "4" devem aparecer no combo.
    if (widget.definition.keyName == 'despesavariavel' && f.column == 'itemid' && fk.table == 'item') {
      filters['tipoitemid'] = 4;
    }

    // Produto de revenda -> Item: somente itens do tipo "Revenda".
    if (_isProduto && f.column == 'itemid' && fk.table == 'item') {
      filters['tipoitemid'] = ProdutoRevenda.tipoItemId;
    }

    // KitProduto -> Produto: somente produtos ativos (status='A') no combo.
    if (widget.definition.keyName == 'kitproduto' && f.column == 'produtoid' && fk.table == 'produto') {
      filters['status'] = 'A';
    }

    // KitEmbalagem -> Item: somente itens do tipo "2" (Embalagem) no combo.
    if (widget.definition.keyName == 'kitembalagem' && f.column == 'itemid' && fk.table == 'item') {
      filters['tipoitemid'] = 2;
    }

    // Compra -> Fornecedor: somente fornecedores ativos (status='A') no combo.
    if (widget.definition.keyName == 'compra' && f.column == 'fornecedorid' && fk.table == 'fornecedor') {
      filters['status'] = 'A';
    }

    final select = _fkOptionsSelect(f);

    // EmpresaDelivery -> Delivery: não exibir deliveries já cadastrados para a empresa selecionada.
    if (widget.definition.keyName == 'empresadelivery' && f.column == 'deliveryid' && fk.table == 'delivery') {
      final rawEmpresaId = _ctrls['empresaid']?.text.trim() ?? '';
      final empresaId = int.tryParse(rawEmpresaId);

      // If empresa isn't selected yet (admin users), fall back to the plain list.
      if (empresaId == null) {
        final rows = await SupabaseService.select(
          fk.table,
          select: select,
          filters: filters.isEmpty ? null : filters,
          orderBy: fk.labelColumn,
          ascending: true,
          limit: 500,
        );
        if (!mounted) return;
        setState(() => _fkOptions[f.column] = rows);
        return;
      }

      // Load existing associations to exclude them from the Delivery combo.
      final assoc = await SupabaseConfig.client
          .from('empresadelivery')
          .select('deliveryid')
          .eq('empresaid', empresaId)
          .limit(500);

      final excluded = <int>{};
      for (final row in assoc) {
        final id = row['deliveryid'];
        if (id is int) excluded.add(id);
        if (id is num) excluded.add(id.toInt());
      }

      // When editing, keep the current selected delivery available.
      final currentRaw = _ctrls['deliveryid']?.text.trim() ?? '';
      final currentDeliveryId = int.tryParse(currentRaw);
      if (currentDeliveryId != null) excluded.remove(currentDeliveryId);

      var query = SupabaseConfig.client.from('delivery').select(select);
      if (excluded.isNotEmpty) {
        final idsCsv = excluded.join(',');
        // In PostgREST, exclude values using NOT + IN.
        // (Supabase Dart supports this via `not(column, operator, value)`.)
        query = query.not('deliveryid', 'in', '($idsCsv)');
      }

      final rows = await query.order('nome', ascending: true).limit(500);
      if (!mounted) return;
      setState(() => _fkOptions[f.column] = List<Map<String, dynamic>>.from(rows));

      // If the currently selected delivery became unavailable (e.g. switched empresa), clear it.
      final stillValid = currentDeliveryId == null || rows.any((r) => (r['deliveryid'] is num) && (r['deliveryid'] as num).toInt() == currentDeliveryId);
      if (!stillValid) {
        _ctrls['deliveryid']?.clear();
      }
      return;
    }

    // Kit -> Classificação: somente classificações ativas da empresa logada.
    // Na edição, mantém a classificação atual mesmo se inativa (o combo precisa conter o valor selecionado).
    if (widget.definition.keyName == 'kit' && f.column == 'classificacaokitid' && fk.table == 'classificacaokit') {
      if (empresaIdForScopedQueries == null) {
        if (!mounted) return;
        setState(() => _fkOptions[f.column] = const []);
        return;
      }
      final currentId = int.tryParse(_ctrls['classificacaokitid']?.text.trim() ?? '');
      var query = SupabaseConfig.client.from('classificacaokit').select(select).eq('empresaid', empresaIdForScopedQueries);
      query = currentId == null ? query.eq('status', 'A') : query.or('status.eq.A,classificacaokitid.eq.$currentId');
      final rows = await query.order('nome', ascending: true).limit(500);
      if (!mounted) return;
      setState(() => _fkOptions[f.column] = List<Map<String, dynamic>>.from(rows));
      return;
    }

    // Imposto e taxas (novo) -> Empresa: não exibir empresas que já possuem cadastro.
    if (!_isEdit && _isEmpresaTaxas && f.column == 'empresaid' && fk.table == 'empresa') {
      final assoc = await SupabaseConfig.client.from('empresasetup').select('empresaid').limit(1000);
      final excluded = <int>{
        for (final row in assoc)
          if (row['empresaid'] is num) (row['empresaid'] as num).toInt(),
      };
      // Mantém a empresa já selecionada (ex.: tipo E com a empresa travada) para o combo
      // continuar válido; a duplicidade é barrada no salvamento.
      final currentEmpresaId = int.tryParse(_ctrls['empresaid']?.text.trim() ?? '');
      if (currentEmpresaId != null) excluded.remove(currentEmpresaId);

      var query = SupabaseConfig.client.from('empresa').select(select);
      if (excluded.isNotEmpty) {
        query = query.not('empresaid', 'in', '(${excluded.join(',')})');
      }
      final rows = await query.order(fk.labelColumn, ascending: true).limit(500);
      if (!mounted) return;
      setState(() => _fkOptions[f.column] = List<Map<String, dynamic>>.from(rows));
      return;
    }

    // Despesa Variável (novo) -> Item: não exibir itens já cadastrados para a empresa logada/selecionada.
    // (Pedido: no cadastro de nova despesa variável, o combo de Item não deve listar itens já usados.)
    if (!_isEdit && widget.definition.keyName == 'despesavariavel' && f.column == 'itemid' && fk.table == 'item') {
      // IMPORTANT: in most cadastros, `empresaid` is not explicitly shown/edited in the form.
      // In those cases, the controller can be empty; we must use the resolved empresaId
      // (form value if present, otherwise session.empresaId) provided by the caller.
      final empresaId = empresaIdForScopedQueries;
      if (empresaId == null) {
        debugPrint('FK options (despesavariavel.itemid): empresaId unavailable; using unfiltered item list');
        final rows = await SupabaseService.select(
          fk.table,
          select: select,
          filters: filters.isEmpty ? null : filters,
          orderBy: fk.labelColumn,
          ascending: true,
          limit: 500,
        );
        if (!mounted) return;
        setState(() => _fkOptions[f.column] = rows);
        return;
      }

      // Load existing DespesaVariavel records to exclude their itemid from the Item combo.
      final assoc = await SupabaseConfig.client
          .from('despesavariavel')
          .select('itemid')
          .eq('empresaid', empresaId)
          .limit(1000);

      final excluded = <int>{};
      for (final row in assoc) {
        final id = row['itemid'];
        if (id is int) excluded.add(id);
        if (id is num) excluded.add(id.toInt());
      }

      // Keep currently selected item available (defensive; should be empty in create mode).
      final currentRaw = _ctrls['itemid']?.text.trim() ?? '';
      final currentItemId = int.tryParse(currentRaw);
      if (currentItemId != null) excluded.remove(currentItemId);

      var query = SupabaseConfig.client.from('item').select(select);
      // Apply the same scoped filters (empresaid/tipoitemid/etc) via query.
      if (filters.isNotEmpty) {
        for (final entry in filters.entries) {
          query = query.eq(entry.key, entry.value);
        }
      }
      if (excluded.isNotEmpty) {
        final idsCsv = excluded.join(',');
        // Exclude items already used by despesavariavel for this empresa.
        // NOTE: `filter('col', 'not.in', ...)` is not reliably supported across versions.
        query = query.not('itemid', 'in', '($idsCsv)');
      }

      debugPrint(
        'FK options (despesavariavel.itemid): empresaId=$empresaId excluded=${excluded.length} filters=$filters',
      );

      final rows = await query.order('nome', ascending: true).limit(500);
      if (!mounted) return;
      setState(() => _fkOptions[f.column] = List<Map<String, dynamic>>.from(rows));

      // If the currently selected item became unavailable (e.g. switched empresa), clear it.
      final stillValid = currentItemId == null || rows.any((r) => (r['itemid'] is num) && (r['itemid'] as num).toInt() == currentItemId);
      if (!stillValid) {
        _ctrls['itemid']?.clear();
      }
      return;
    }

    var rows = await SupabaseService.select(
      fk.table,
      select: select,
      filters: filters.isEmpty ? null : filters,
      orderBy: fk.labelColumn,
      ascending: true,
      limit: 500,
    );

    // Produtos/Embalagens do Kit: não exibir o que já está no kit (na edição,
    // mantém o registro atual). A repetição também é barrada no salvamento.
    final repetidoKit = _colunaRepetidaNoKit;
    if (repetidoKit != null && f.column == repetidoKit) {
      final jaNoKit = await _idsJaNoKit(repetidoKit);
      final atual = int.tryParse(_ctrls[repetidoKit]?.text.trim() ?? '');
      if (atual != null) jaNoKit.remove(atual);
      if (jaNoKit.isNotEmpty) {
        rows = rows.where((r) {
          final id = r[fk.idColumn];
          return !(id is num && jaNoKit.contains(id.toInt()));
        }).toList();
      }
    }

    if (!mounted) return;
    setState(() => _fkOptions[f.column] = rows);
  }

  /// Coluna que não pode se repetir dentro do mesmo kit (produto em
  /// kitproduto, item em kitembalagem); null nos demais cadastros.
  String? get _colunaRepetidaNoKit => switch (widget.definition.keyName) {
        'kitproduto' => 'produtoid',
        'kitembalagem' => 'itemid',
        _ => null,
      };

  int? get _kitIdDoFormulario {
    final raw = widget.forcedValues?['kitid'] ?? _ctrls['kitid']?.text.trim() ?? widget.initialRow?['kitid'];
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '');
  }

  /// Ids (de [coluna]) já usados no kit do formulário, exceto o próprio registro em edição.
  Future<Set<int>> _idsJaNoKit(String coluna) async {
    final kitId = _kitIdDoFormulario;
    if (kitId == null) return <int>{};
    final idColumn = widget.definition.idColumn;
    final rows = await SupabaseService.select(
      widget.definition.table,
      select: '$idColumn,$coluna',
      filters: {'kitid': kitId},
      limit: 1000,
    );
    final atualId = widget.initialRow?[idColumn]?.toString();
    return {
      for (final r in rows)
        if (r[coluna] is num && r[idColumn]?.toString() != atualId) (r[coluna] as num).toInt(),
    };
  }

  /// Colunas buscadas para as opções do combobox de [f] (FK). Alguns combos
  /// trazem também a unidade/custo do registro para o rótulo de outros campos.
  String _fkOptionsSelect(CadastroField f) {
    final fk = f.fk!;
    final key = widget.definition.keyName;
    final base = '${fk.idColumn},${fk.labelColumn}';

    // ProdutoReceita -> Receita: precisamos também da unidade da receita
    // para exibir no label do campo "Quantidade receita".
    if (key == 'produtoreceita' && f.column == 'receitaid' && fk.table == 'receita') {
      return '$base, unidade:unidadeid(unidade)';
    }

    // Ingrediente/Material -> Item: unidade de uso do item, para o rótulo da
    // Quantidade, e a observação do item, exibida abaixo do combo.
    if ((key == 'ingrediente' || key == 'material') && f.column == 'itemid' && fk.table == 'item') {
      return '$base, obs, unidade:unidadeid(unidade)';
    }

    // KitEmbalagem -> Item: unidade e custo unitário da embalagem, para o
    // rótulo da Quantidade e o card de custo ao lado.
    // Produto de revenda: idem, para mostrar o custo do produto.
    if ((key == 'kitembalagem' || key == 'produto') && f.column == 'itemid' && fk.table == 'item') {
      return '$base, custounitario, unidade:unidadeid(unidade)';
    }

    // Usuário -> Perfil: tipo e status, para filtrar as opções.
    if (key == 'usuario' && f.column == 'perfilid') return '$base, tipo, status';

    // Compra -> Cartão: tipo (para filtrar débito/crédito), status e os dados do rótulo.
    if (key == 'compra' && f.column == 'cartaopagamentoid' && fk.table == 'cartaopagamento') {
      return '$base, tipo, bandeira, finalcartao, status, diafatura, diafechamento';
    }
    return base;
  }

  /// FKs que permitem cadastrar o registro referenciado sem sair do formulário,
  /// no formato `cadastro.coluna`. Para liberar em outro campo, inclua aqui.
  static const _inlineCreateFks = {
    'item.fornecedorid',
    'item.marcaid',
    'ingrediente.itemid',
    'kitembalagem.itemid',
    'produto.itemid',
    'compra.fornecedorid',
    'compra.cartaopagamentoid',
    'embalagemcompra.itemid',
    'embalagemcompra.fornecedorid',
    'embalagemcompra.marcaid',
  };

  /// Valores fixos do registro criado pelo combobox (`cadastro.coluna`): o
  /// item cadastrado a partir do ingrediente já nasce como ingrediente; o
  /// cadastrado a partir da embalagem do kit, como embalagem.
  static const _inlineCreateForced = <String, Map<String, dynamic>>{
    'ingrediente.itemid': {'tipoitemid': 1},
    'kitembalagem.itemid': {'tipoitemid': 2},
    'produto.itemid': {'tipoitemid': ProdutoRevenda.tipoItemId},
  };

  CadastroDefinition? _inlineCreateDefinitionFor(CadastroField f) {
    final fk = f.fk;
    if (fk == null || !_inlineCreateFks.contains('${widget.definition.keyName}.${f.column}')) return null;
    return Cadastros.byTable(fk.table);
  }

  /// [GenericCadastroFormSheet.abrirCadastroFk]: abre o cadastro da FK e, se
  /// salvo, escolhe o registro novo no campo (como o "Cadastrar ..." do combobox).
  Future<void> _abrirCadastroFkAoAbrir(String column) async {
    final f = widget.definition.fields.where((x) => x.column == column).firstOrNull;
    if (f == null || f.fk == null) return;
    final def = _inlineCreateDefinitionFor(f);
    if (def == null) return;
    final id = await _createFkInline(f, def, '');
    if (!mounted || id == null) return;
    _ctrls[column]?.text = id.toString();
    if (_temFatorAuto && !_isItem && column == 'itemid') _carregarItemDaEmbalagem();
    setState(() {});
  }

  /// Abre o cadastro de [def] numa janela menor por cima deste formulário,
  /// com [query] (texto buscado no combobox) como nome sugerido. Ao salvar,
  /// inclui o novo registro nas opções do campo e devolve o id para o
  /// combobox selecioná-lo. Devolve null se cancelado.
  Future<num?> _createFkInline(CadastroField f, CadastroDefinition def, String query) async {
    final fk = f.fk!;
    if (query.trim().isEmpty) query = widget.inlineCreateSugestoes?[f.column]?.trim() ?? '';
    final nomeOrigem = _ctrls['nome']?.text.trim() ?? '';
    final parentLabel = nomeOrigem.isEmpty ? _entityTitle : '$_entityTitle: $nomeOrigem';
    var forced = _inlineCreateForced['${widget.definition.keyName}.${f.column}'];
    // Compra -> Cartão: o cartão novo já nasce do tipo da forma escolhida (débito/crédito).
    if (_isCompra && f.column == 'cartaopagamentoid' && _compraTipoCartao != null) {
      forced = {'tipo': _compraTipoCartao};
    }

    final result = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      // Mais estreita que o formulário de origem, que segue visível (escurecido) atrás.
      constraints: const BoxConstraints(maxWidth: 480),
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => GenericCadastroFormSheet(
        definition: def,
        prefillValues: query.isEmpty ? null : {fk.labelColumn: query},
        forcedValues: forced,
        readOnlyColumns: forced?.keys.toSet() ?? const <String>{},
        parentLabel: parentLabel,
      ),
    );
    if (!mounted || result is! Map) return null;

    var created = Map<String, dynamic>.from(result);
    final id = created[fk.idColumn];
    if (id is! num) return null;

    // O registro salvo vem só com as próprias colunas: busca de novo com as
    // mesmas colunas das opções (ex.: unidade do item para o rótulo da Quantidade).
    try {
      final completo = await SupabaseService.selectSingle(fk.table, select: _fkOptionsSelect(f), filters: {fk.idColumn: id});
      if (completo != null) created = {...created, ...completo};
    } catch (e) {
      debugPrint('createFkInline: recarregar ${fk.table} $id falhou: $e');
    }
    if (!mounted) return null;

    // Inclui o novo registro nas opções (em ordem alfabética), sem recarregar.
    final options = [...?_fkOptions[f.column], created]
      ..sort((a, b) => semAcentoMinusculo('${a[fk.labelColumn] ?? ''}').compareTo(semAcentoMinusculo('${b[fk.labelColumn] ?? ''}')));
    setState(() => _fkOptions[f.column] = options);
    return id;
  }

  bool _isStatusField(CadastroField f) => f.column.toLowerCase() == 'status';

  bool _isSenhaField(CadastroField f) {
    final c = f.column.toLowerCase();
    return c == 'senha' || c == 'password';
  }

  bool _isTipoUsuarioField(CadastroField f) {
    final c = f.column.toLowerCase();
    return c == 'tipousuario' || c == 'tipo_usuario';
  }

  bool _isTipoPessoaField(CadastroField f) {
    // Both Empresa and Fornecedor share the same business rule and helper label:
    // Juridica => CNPJ, Fisica => CPF.
    if (!_isEmpresa && !_isFornecedor) return false;
    final c = f.column.toLowerCase();
    return c == 'tipodocumento' || c == 'tipo_documento';
  }

  bool _isOptionField(CadastroField f) => f.type == CadastroFieldType.option && (f.options?.isNotEmpty ?? false);

  /// Item: rótulo da unidade selecionada em [column] (`unidadeid`, `compraunidadeid`
  /// ou `conteudounidadeid`).
  String? _itemUnidadeLabel(String column) {
    if (!_isItem) return null;
    return _unidadeLabelFor(column);
  }

  /// Rótulo da unidade selecionada no combo [column] (FK para `unidade`).
  String? _unidadeLabelFor(String column) {
    final id = num.tryParse(_ctrls[column]?.text.trim() ?? '');
    if (id == null) return null;
    for (final r in _fkOptions[column] ?? const <Map<String, dynamic>>[]) {
      final rid = r['unidadeid'];
      if (rid is num && rid == id) {
        final label = r['unidade']?.toString().trim();
        return (label == null || label.isEmpty) ? null : label;
      }
    }
    return null;
  }

  /// Item: custo unitário = valor da compra / (qtde comprada × fator de conversão),
  /// arredondado a 4 casas. Retorna null se qtde ou fator não forem > 0.
  double? _computeItemCustoUnitario() {
    final qtde = _parsePtBrNumber(_ctrls['qtdecomprada']?.text.trim() ?? '');
    final fator = _parsePtBrNumber(_ctrls['fatorconversao']?.text.trim() ?? '');
    final valor = _parsePtBrNumber(_ctrls['valorcompra']?.text.trim() ?? '') ?? 0;
    if (qtde == null || qtde <= 0 || fator == null || fator <= 0) return null;
    final custo = valor / (qtde * fator);
    return (custo * 10000).roundToDouble() / 10000;
  }

  void _recomputeItemCustoUnitario() {
    final ctrl = _ctrls['custounitario'];
    if (!_isItem || ctrl == null) return;
    final custo = _computeItemCustoUnitario();
    final formatted = custo == null ? '' : _formatPtBrThousands(custo, 4);
    if (ctrl.text != formatted) ctrl.text = formatted;
    // Atualiza o card "Qtde comprada (unidade no item)" ao lado da qtde.
    if (mounted) setState(() {});
  }

  static const _itemEmbalagemColumns = ['qtdembalagem', 'qtditemporembalagem'];

  /// Campos que alteram a qtde comprada.
  static const _itemQtdeCompradaColumns = ['qtdembalagem', 'qtditemporembalagem', 'conteudoitem'];

  /// Item: qtde comprada (na unidade de conteúdo) = qtde de embalagens
  /// × qtde de itens por embalagem × qtde de conteúdo por item,
  /// arredondada a 2 casas (numeric(10,2)). Null enquanto algum não for > 0.
  double? _computeItemQtdeComprada() {
    final emb = int.tryParse(_ctrls['qtdembalagem']?.text.trim() ?? '');
    final porEmb = int.tryParse(_ctrls['qtditemporembalagem']?.text.trim() ?? '');
    final conteudo = _parsePtBrNumber(_ctrls['conteudoitem']?.text.trim() ?? '');
    if (emb == null || emb <= 0 || porEmb == null || porEmb <= 0 || conteudo == null || conteudo <= 0) return null;
    return (emb * porEmb * conteudo * 100).roundToDouble() / 100;
  }

  /// Atualiza o campo (bloqueado) Qtde comprada; o listener dele recalcula o custo.
  void _recomputeItemQtdeComprada() {
    final ctrl = _ctrls['qtdecomprada'];
    if (!_isItem || ctrl == null) return;
    final qtde = _computeItemQtdeComprada();
    final formatted = qtde == null ? '' : _formatPtBrThousands(qtde, 2);
    if (ctrl.text != formatted) ctrl.text = formatted;
  }

  /// Item: qtde comprada convertida para a unidade do item (qtde × fator).
  /// Null enquanto qtde ou fator não forem > 0.
  double? _computeItemQtdeConvertida() {
    final qtde = _parsePtBrNumber(_ctrls['qtdecomprada']?.text.trim() ?? '');
    final fator = _parsePtBrNumber(_ctrls['fatorconversao']?.text.trim() ?? '');
    if (qtde == null || qtde <= 0 || fator == null || fator <= 0) return null;
    return (qtde * fator).toDouble();
  }

  /// pt-BR com milhar e 2 a 4 casas (remove zeros finais além da 2ª casa).
  String _formatPtBrQtde(num value) {
    var s = _formatPtBrThousands(value, 4);
    while (s.endsWith('0') && s.length - s.lastIndexOf(',') - 1 > 2) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// Linha do Valor da compra: campo + card ameixa do custo unitário ao lado,
  /// para ver o custo sem rolar o formulário.
  Widget _buildItemValorCompraRow(BuildContext context, CadastroField f) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Campo sempre como 1º filho, para não perder o foco ao reconstruir.
        Expanded(child: _buildField(context, f)),
        const SizedBox(width: AppSpacing.md),
        Expanded(child: _buildItemCustoUnitarioCard(context)),
      ],
    );
  }

  /// Item: custo unitário calculado, exibido como card ameixa (não editável).
  /// O valor continua no controller `custounitario` e é recalculado no save.
  Widget _buildItemCustoUnitarioCard(BuildContext context) {
    final unidade = _itemUnidadeLabel('unidadeid');
    final nome = _itemCustoDasCompras ? 'Custo do cadastro' : 'Custo unitário';
    final label = unidade == null ? '$nome (R\$)' : '$nome (R\$/$unidade)';
    // Sem dados de compra (ex.: item antigo na edição), mostra o custo gravado
    // que está no controller até o usuário mexer em qtde/fator/valor.
    final custo = _computeItemCustoUnitario() ?? _parsePtBrNumber(_ctrls['custounitario']?.text ?? '');
    return _buildCustoUnitarioCard(context, label: label, custo: custo);
  }

  /// Card ameixa (valor calculado, não editável) com o custo unitário.
  Widget _buildCustoUnitarioCard(BuildContext context, {required String label, required num? custo}) {
    final t = Theme.of(context).textTheme;
    const fg = AppStatusColors.onCalculatedValue;

    // Compacto: divide a linha com o campo Valor da compra.
    // Total calculado (valor ÷ (qtde × fator)): ameixa com borda dourado-mel.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppStatusColors.calculatedValueBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Celular: o rótulo quebra em 2 linhas em vez de cortar a unidade.
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.labelSmall?.copyWith(color: fg.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  custo == null ? '—' : _formatPtBrCurrencyThousands(custo, 4),
                  style: t.titleLarge?.copyWith(color: fg, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Linha da Qtde comprada: campo + card com a qtde na unidade do item (após informar o fator).
  Widget _buildItemQtdeCompradaRow(BuildContext context, CadastroField f) {
    final field = _buildField(context, f);
    final convertida = _computeItemQtdeConvertida();
    // O card fica sempre visível ("—" até ter qtde e fator), como o do custo
    // unitário, para não aparecer/sumir enquanto o usuário preenche.

    final t = Theme.of(context).textTheme;
    // Valor calculado (qtde × fator): card ameixa padrão, texto branco.
    const fg = AppStatusColors.onCalculatedValue;
    final unidade = _itemUnidadeLabel('unidadeid');
    final label = unidade == null ? 'Qtde comprada' : 'Qtde comprada ($unidade)';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: field),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppStatusColors.calculatedValueBackground,
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              child: Column(
                // Rótulo e valor centralizados (mesmo padrão do card Custo unitário).
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, textAlign: TextAlign.center, style: t.labelSmall?.copyWith(color: fg.withValues(alpha: 0.85)), overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(convertida == null ? '—' : _formatPtBrQtde(convertida), textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: fg, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// KitEmbalagem: item (embalagem) selecionado no combo, com unidade e custo.
  Map<String, dynamic>? _kitEmbalagemItemSelecionado() {
    if (widget.definition.keyName != 'kitembalagem') return null;
    final id = num.tryParse(_ctrls['itemid']?.text.trim() ?? '');
    if (id == null) return null;
    for (final r in _fkOptions['itemid'] ?? const <Map<String, dynamic>>[]) {
      final rid = r['itemid'];
      if (rid is num && rid == id) return r;
    }
    return null;
  }

  String? _kitEmbalagemUnidade() {
    final unidade = (_kitEmbalagemItemSelecionado()?['unidade'] as Map?)?['unidade']?.toString().trim();
    return (unidade == null || unidade.isEmpty) ? null : unidade;
  }

  /// Ingrediente/Material: item selecionado no combo (com unidade e observação).
  Map<String, dynamic>? _receitaItemSelecionado() {
    final key = widget.definition.keyName;
    if (key != 'ingrediente' && key != 'material') return null;
    final id = num.tryParse(_ctrls['itemid']?.text.trim() ?? '');
    if (id == null) return null;
    for (final r in _fkOptions['itemid'] ?? const <Map<String, dynamic>>[]) {
      final rid = r['itemid'];
      if (rid is num && rid == id) return r;
    }
    return null;
  }

  /// Ingrediente/Material: unidade de uso do item selecionado (ex.: "g", "unid").
  String? _receitaItemUnidade() {
    final unidade = (_receitaItemSelecionado()?['unidade'] as Map?)?['unidade']?.toString().trim();
    return (unidade == null || unidade.isEmpty) ? null : unidade;
  }

  /// Produto de revenda: o custo que o produto terá (1 unidade de uso do item).
  String? _revendaCustoTexto() {
    final id = num.tryParse(_ctrls['itemid']?.text.trim() ?? '');
    if (id == null) return null;
    final item = (_fkOptions['itemid'] ?? const <Map<String, dynamic>>[]).where((r) => r['itemid'] == id).firstOrNull;
    if (item == null) return null;
    final bruto = item['custounitario'];
    final num custo = bruto is num ? bruto : _parsePtBrNumber((bruto ?? '').toString()) ?? 0;
    final unidade = (item['unidade'] as Map?)?['unidade']?.toString().trim() ?? '';
    if (custo <= 0) {
      return 'Este item ainda não tem custo. Abra o item em Cadastros > Item e informe a embalagem de compra dele.';
    }
    return 'Custo do produto: ${_formatPtBrCurrencyThousands(custo, 2)} (1 ${unidade.isEmpty ? 'unidade' : unidade} do item).';
  }

  /// Ingrediente/Material: observação do item selecionado, abaixo do combo
  /// (mesmo estilo da observação nos cards da lista de itens).
  Widget _buildReceitaItemObservacao(BuildContext context, String obs) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.sticky_note_2_outlined, size: 16, color: cs.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              obs,
              softWrap: true,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }

  /// Linha da Quantidade da embalagem: campo + card com o custo unitário da
  /// embalagem na unidade do item (ex.: R$ 0,4500/unid).
  Widget _buildKitEmbalagemQuantidadeRow(BuildContext context, CadastroField f) {
    final unidade = _kitEmbalagemUnidade();
    final custo = _parsePtBrNumber(_kitEmbalagemItemSelecionado()?['custounitario']?.toString() ?? '');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Campo sempre como 1º filho, para não perder o foco ao reconstruir.
        Expanded(child: _buildField(context, f)),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _buildCustoUnitarioCard(
            context,
            label: unidade == null ? 'Custo unitário (R\$)' : 'Custo unitário (R\$/$unidade)',
            custo: custo,
          ),
        ),
      ],
    );
  }

  String? _produtoReceitaSelectedUnidade() {
    if (widget.definition.keyName != 'produtoreceita') return null;
    final rawId = _ctrls['receitaid']?.text.trim();
    if (rawId == null || rawId.isEmpty) return null;
    final id = num.tryParse(rawId);
    if (id == null) return null;

    final options = _fkOptions['receitaid'];
    if (options == null || options.isEmpty) return null;

    Map<String, dynamic>? row;
    for (final r in options) {
      final rid = r['receitaid'];
      if (rid is num && rid == id) {
        row = r;
        break;
      }
    }
    final unidade = (row?['unidade'] as Map?)?['unidade']?.toString();
    final trimmed = unidade?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  Widget _buildOptionField(BuildContext context, CadastroField f) {
    // Keep the specialized behavior for Empresa/Tipo de Pessoa.
    if (_isTipoPessoaField(f)) return _buildTipoPessoaField(context, f);

    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.readOnlyColumns.contains(f.column);
    final raw = _ctrls[f.column]!.text.trim();
    final options = f.options ?? const [];
    final isValid = options.any((o) => o.value == raw);
    final value = isValid ? raw : null;

    return DropdownButtonFormField<String>(
             // Menu de opções delimitado (fundo de card + cantos arredondados).
             dropdownColor: AppDropdownStyle.menuColor(context),
             borderRadius: AppDropdownStyle.menuRadius,
             style: AppDropdownStyle.menuTextStyle(context),
      autofocus: _autoFocusFor(f),
      value: value,
      isExpanded: true,
      icon: Icon(Icons.keyboard_arrow_down_rounded, color: cs.onSurfaceVariant),
      hint: const Text('Selecione...'),
      items: options
          .map((o) => DropdownMenuItem<String>(value: o.value, child: Text(o.label, overflow: TextOverflow.ellipsis)))
          .toList(growable: false),
      onChanged: readOnly
          ? null
          : (v) {
              _clearErrorOnUserInteraction();
              _ctrls[f.column]!.text = v ?? '';
              if (_isCompra && f.column == 'formapagamento') _onCompraFormaChanged();
              setState(() {});
            },
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: Icon(
          _isCompra && f.column == 'formapagamento' ? Icons.payments_rounded : Icons.list_alt_rounded,
          color: cs.onSurfaceVariant,
        ),
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded) : null,
      ),
    );
  }

  Widget _buildTipoPessoaField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.readOnlyColumns.contains(f.column);

    final raw = _ctrls[f.column]!.text.trim().toUpperCase();
    String? value;
    if (raw == 'J' || raw == 'F') value = raw;

    return DropdownButtonFormField<String>(
             // Menu de opções delimitado (fundo de card + cantos arredondados).
             dropdownColor: AppDropdownStyle.menuColor(context),
             borderRadius: AppDropdownStyle.menuRadius,
             style: AppDropdownStyle.menuTextStyle(context),
      autofocus: _autoFocusFor(f),
      value: value,
      isExpanded: true,
      icon: Icon(Icons.keyboard_arrow_down_rounded, color: cs.onSurfaceVariant),
      hint: const Text('Selecione...'),
      items: const [
        DropdownMenuItem(value: 'J', child: Text('Jurídica')),
        DropdownMenuItem(value: 'F', child: Text('Física')),
      ],
      onChanged: readOnly
          ? null
          : (v) {
              _clearErrorOnUserInteraction();
              final next = (v ?? '').toUpperCase();
              _ctrls[f.column]!.text = next;

              // Limpa o documento não aplicável para evitar salvar ambos.
              if (next == 'J') {
                _ctrls['cpf']?.clear();
              } else if (next == 'F') {
                _ctrls['cnpj']?.clear();
              }

              setState(() {});
            },
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: Icon(Icons.person_rounded, color: cs.onSurfaceVariant),
        // CNPJ escondido pelas Configurações: a dica fala só do CPF.
        helperText: _isHidden('cnpj') ? 'Física = CPF' : 'Jurídica = CNPJ | Física = CPF',
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded) : null,
      ),
    );
  }

  bool _empresaFieldEnabled(String column) {
    if (!_isEmpresa) return true;
    final tipo = _empresaTipoDocumento;
    if (tipo == null) {
      // Sem tipo selecionado: deixa os documentos desabilitados para guiar o fluxo.
      return column != 'cnpj' && column != 'cpf';
    }
    if (column == 'cnpj') return tipo == 'J';
    if (column == 'cpf') return tipo == 'F';
    return true;
  }

  bool _fornecedorFieldEnabled(String column) {
    if (widget.definition.keyName != 'fornecedor') return false;
    final tipo = _fornecedorTipoDocumento;
    if (tipo == null) return true;
    if (tipo == 'J') {
      if (column == 'cnpj') return true;
      if (column == 'cpf') return false;
    }
    if (tipo == 'F') {
      if (column == 'cpf') return true;
      if (column == 'cnpj') return false;
    }
    return true;
  }

  Widget _buildTipoUsuarioField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.readOnlyColumns.contains(f.column);

    final raw = _ctrls[f.column]!.text.trim().toUpperCase();
    String? value;
    if (raw == 'A' || raw == 'E' || raw == 'U') value = raw;

    return DropdownButtonFormField<String>(
             // Menu de opções delimitado (fundo de card + cantos arredondados).
             dropdownColor: AppDropdownStyle.menuColor(context),
             borderRadius: AppDropdownStyle.menuRadius,
             style: AppDropdownStyle.menuTextStyle(context),
      autofocus: _autoFocusFor(f),
      value: value,
      items: [
        for (final t in const ['A', 'E', 'U']) DropdownMenuItem(value: t, child: Text(AppUser.tipoUsuarioLabel(t)!)),
      ],
      onChanged: readOnly
          ? null
          : (v) {
              _clearErrorOnUserInteraction();
              _ctrls[f.column]!.text = v ?? '';
              setState(() {});
            },
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: Icon(Icons.admin_panel_settings_rounded, color: cs.onSurfaceVariant),
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded) : null,
      ),
    );
  }

  Widget _buildStatusField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.readOnlyColumns.contains(f.column);

    final raw = _ctrls[f.column]!.text.trim().toUpperCase();
    String? value;
    if (raw == 'A' || raw == 'I') value = raw;

    return DropdownButtonFormField<String>(
             // Menu de opções delimitado (fundo de card + cantos arredondados).
             dropdownColor: AppDropdownStyle.menuColor(context),
             borderRadius: AppDropdownStyle.menuRadius,
             style: AppDropdownStyle.menuTextStyle(context),
      autofocus: _autoFocusFor(f),
      value: value,
      items: const [
        DropdownMenuItem(value: 'A', child: Text('Ativo')),
        DropdownMenuItem(value: 'I', child: Text('Inativo')),
      ],
      onChanged: readOnly
          ? null
          : (v) {
              _clearErrorOnUserInteraction();
              _ctrls[f.column]!.text = v ?? '';
              setState(() {});
            },
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: Icon(Icons.toggle_on_rounded, color: cs.onSurfaceVariant),
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded) : null,
      ),
    );
  }

  Widget _buildForeignKeyField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final fk = f.fk!;
    // Watch here so the form reacts if the profile loads after opening the sheet.
    final session = context.watch<AppSessionController>();
    // No cadastro de usuário, somente Admin geral (A) escolhe empresa.
    final lockedEmpresaId = _isUsuario && f.column == 'empresaid' && !session.isSuperAdmin;
    // EmpresaDelivery: usuário tipo E deve manter sempre a empresa logada.
    final lockedEmpresaDeliveryEmpresa = widget.definition.keyName == 'empresadelivery' && f.column == 'empresaid' && !session.isSuperAdmin;
    // EmpresaDelivery: when editing, the association (empresa/delivery) must not change.
    // Only taxa/status are allowed to be edited.
    final lockedEmpresaDeliveryFk =
        _isEdit && widget.definition.keyName == 'empresadelivery' && (f.column == 'empresaid' || f.column == 'deliveryid');

    // Imposto e taxas: tipo E fica com a empresa logada; na edição a empresa não pode mudar
    // (somente imposto e as taxas são editáveis).
    final lockedEmpresaTaxasEmpresa = _isEmpresaTaxas && f.column == 'empresaid' && (_isEdit || !session.isSuperAdmin);

    final readOnly = widget.readOnlyColumns.contains(f.column) ||
        lockedEmpresaId ||
        lockedEmpresaDeliveryEmpresa ||
        lockedEmpresaDeliveryFk ||
        lockedEmpresaTaxasEmpresa ||
        _empresaCampoTravadoPeloCep(f.column);

    var options = _fkOptions[f.column] ?? const <Map<String, dynamic>>[];
    final isLoading = _fkLoading.contains(f.column);

    // Compra -> Cartão: só cartões do tipo da forma (débito/crédito) e ativos;
    // o cartão já gravado continua na lista mesmo se inativo.
    final isCompraCartao = _isCompra && f.column == 'cartaopagamentoid';
    if (isCompraCartao) {
      final tipo = _compraTipoCartao;
      final atual = int.tryParse(_ctrls[f.column]!.text.trim());
      options = options
          .where((r) => (r['tipo'] ?? '').toString().trim().toUpperCase() == tipo)
          .where((r) =>
              (r['status'] ?? 'A').toString().trim().toUpperCase() == 'A' ||
              (r['cartaopagamentoid'] as num?)?.toInt() == atual)
          .toList(growable: false);
    }

    // Usuário -> Perfil: só os ativos (o já gravado continua na lista), e o da
    // plataforma só para quem é administrador da plataforma.
    if (_isUsuario && f.column == 'perfilid') {
      final atual = int.tryParse(_ctrls[f.column]!.text.trim());
      options = options
          .where((r) => (r['status'] ?? '').toString() == 'A' || (r['perfilid'] as num?)?.toInt() == atual)
          .where((r) => session.isSuperAdmin || (r['tipo'] ?? '').toString() != 'P')
          .toList(growable: false);
    }

    final showNoAvailableItemsHint =
        !_isEdit && _isDespesaVariavel && f.column == 'itemid' && !isLoading && options.isEmpty;

    num? value;
    final raw = _ctrls[f.column]!.text.trim();
    if (raw.isNotEmpty) {
      value = num.tryParse(raw);
    }

    // Cadastro sem sair do formulário (ex.: Item -> "Cadastrar fornecedor").
    final inlineCreateDef = readOnly ? null : _inlineCreateDefinitionFor(f);

    // Combobox com busca: FKs podem ter muitas opções (itens, fornecedores...).
    return SearchableSelectField<num>(
      autofocus: _autoFocusFor(f),
      value: value,
      createLabel: inlineCreateDef == null ? null : 'Cadastrar ${inlineCreateDef.title.toLowerCase()}',
      onCreate: inlineCreateDef == null ? null : (query) => _createFkInline(f, inlineCreateDef, query),
      hint: showNoAvailableItemsHint
          ? 'Nenhum item disponível'
          : (isLoading
              ? 'Carregando...'
              : (isCompraCartao && options.isEmpty ? 'Nenhum cartão cadastrado' : 'Selecione...')),
      options: options
          .map((row) {
            final id = row[fk.idColumn];
            if (id is! num) return null;
            final label = isCompraCartao ? cartaoPagamentoRotulo(row) : (row[fk.labelColumn] ?? id).toString();
            return SearchableOption<num>(value: id, label: label);
          })
          .whereType<SearchableOption<num>>()
          .toList(growable: false),
      onChanged: (isLoading || readOnly || showNoAvailableItemsHint)
          ? null
          : (v) {
              _clearErrorOnUserInteraction();
              final trocouEmpresa = _isUsuario && f.column == 'empresaid' && _ctrls[f.column]!.text != v.toString();
              _ctrls[f.column]!.text = v.toString();

              // O perfil é da empresa: trocou a empresa, escolhe de novo.
              if (trocouEmpresa) {
                _ctrls['perfilid']?.text = '';
                _loadForeignKeyOptions(columns: const {'perfilid'});
              }
              if (_isDespesaVariavel && f.column == 'itemid') {
                _loadDespesaVariavelItemDetails(v.toInt());
              }
              if (isCompraCartao) _sugerirCompraPrimeiraFatura();
              if (_temFatorAuto) {
                if (!_isItem && f.column == 'itemid') {
                  _carregarItemDaEmbalagem();
                } else if (f.column == 'conteudounidadeid' || f.column == 'unidadeid') {
                  _atualizarFatorAutomatico();
                }
              }
              setState(() {});
            },
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: isLoading
            ? Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
              )
            : Icon(Icons.arrow_drop_down_circle_rounded, color: cs.onSurfaceVariant),
        helperText: showNoAvailableItemsHint
            ? 'Todos os itens já foram cadastrados como despesa variável para ${session.empresaLabel}.'
            : null,
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded) : null,
      ),
    );
  }

  /// Limite de caracteres do campo de texto: o da definição ou o tamanho da
  /// coluna varchar no banco. Campos com máscara (CPF, CNPJ etc.) e números já
  /// têm o tamanho controlado pelo formatter e ficam sem contador.
  int? _textMaxLength(CadastroField f, {required bool hasMask}) {
    if (f.maxLength != null) return f.maxLength;
    if (f.type != CadastroFieldType.text || hasMask) return null;
    return dbColumnMaxLength(widget.definition.table, f.column) ??
        // Observação sem tamanho no banco: mantém o limite de 500.
        (f.column.toLowerCase() == 'obs' ? 500 : null);
  }

  Widget _buildDefaultField(BuildContext context, CadastroField f) {
    final enabled = (!_isEmpresa || _empresaFieldEnabled(f.column)) && (!_isFornecedor || _fornecedorFieldEnabled(f.column));
    final isCalculatedDespesaVariavelValorMensal = _isDespesaVariavel && f.column == 'valormensal';
    // Item: custo unitário = valor da compra / (qtde comprada × fator de conversão).
    final isCalculatedItemCustoUnitario = _isItem && f.column == 'custounitario';
    // Item: qtde comprada = qtde de embalagem × qtde de itens por embalagem.
    final isCalculatedItemQtdeComprada = _isItem && f.column == 'qtdecomprada';
    final readOnly = widget.readOnlyColumns.contains(f.column) ||
        !enabled ||
        _empresaCampoTravadoPeloCep(f.column) ||
        isCalculatedDespesaVariavelValorMensal ||
        isCalculatedItemCustoUnitario ||
        isCalculatedItemQtdeComprada;

    final isSenha = _isSenhaField(f);
    final obscure = isSenha ? (_obscureByColumn[f.column] ?? true) : false;

    final isEmail = f.column.toLowerCase() == 'email';

     List<TextInputFormatter>? inputFormatters;
     TextInputType keyboardType = TextInputType.text;

     if ((_isEmpresa || _isFornecedor) && f.column == 'cnpj') {
       keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
       inputFormatters = const [_CnpjFormatter()];
     }

     if ((_isEmpresa || _isFornecedor) && f.column == 'cpf') {
       keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
       inputFormatters = const [_CpfFormatter()];
     }

     if (_isProduto && _digitosFiscais.containsKey(f.column)) {
       keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
       inputFormatters = [_DigitsOnlyMaxLengthFormatter(_digitosFiscais[f.column]!)];
     }

     // Cartão de pagamento: só os 4 últimos dígitos.
     if (_isCartaoPagamento && f.column == 'finalcartao') {
       keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
       inputFormatters = [_DigitsOnlyMaxLengthFormatter(4)];
     }

     final isEmpresaCep = _temBuscaCep && f.column == 'cep';
     if (isEmpresaCep) {
       keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
       inputFormatters = const [CepInputFormatter()];
     }

       // Compra: prefer calendar picker to avoid typing issues.
       if (_isCompra && (f.column == 'datacompra' || f.column == 'datapagamento')) {
         return _buildCompraDateField(context, f);
       }

        // CompraItem: keep the exact same behavior as Compra date (calendar picker).
        if (_isCompraItem && f.column == 'datavalidade') {
          return _buildCompraItemDateField(context, f);
        }

      if (isEmail) {
        keyboardType = TextInputType.emailAddress;
      } else if (f.type == CadastroFieldType.number) {
        keyboardType = const TextInputType.numberWithOptions(decimal: true, signed: false);

        if (widget.definition.table == 'tipoencomenda') {
          if (f.column.startsWith('percentual')) {
            inputFormatters = const [_PtBrDecimalFormatter(maxIntDigits: 3, decimalDigits: 2, useThousandsSeparator: false)];
          } else {
            keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
            inputFormatters = [_DigitsOnlyMaxLengthFormatter(3)];
          }
        } else
        if (widget.definition.table == 'categoria' && f.column == 'percentualrateiodespesa') {
          // Mask: 0,00 .. 999,99 (pt-BR). Limite >100 é validado no _save().
          inputFormatters = const [
            _PtBrDecimalFormatter(maxIntDigits: 3, decimalDigits: 2, useThousandsSeparator: false),
          ];
        } else
         if (widget.definition.keyName == 'receita' && f.column == 'qtdreceita') {
           keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
           // Limit to 5 digits (max 99999)
           inputFormatters = [
             _DigitsOnlyMaxLengthFormatter(5),
           ];
         } else
          if (widget.definition.keyName == 'material' && f.column == 'quantidade') {
            keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
            // Limit to 5 digits (max 99999)
            inputFormatters = [
              _DigitsOnlyMaxLengthFormatter(5),
            ];
          } else
          if (widget.definition.keyName == 'ingrediente' && f.column == 'quantidadegrama') {
            // Mask: up to 99999,9999 (pt-BR)
            inputFormatters = const [
              _PtBrDecimalFormatter(maxIntDigits: 5, decimalDigits: 4, useThousandsSeparator: false),
            ];
           } else if (widget.definition.keyName == 'produtoreceita' && f.column == 'quantidadereceita') {
             // Mask: up to 99999,99 (pt-BR)
             inputFormatters = const [
               _PtBrDecimalFormatter(maxIntDigits: 5, decimalDigits: 2, useThousandsSeparator: false),
             ];
          } else if ((widget.definition.keyName == 'kitproduto' || widget.definition.keyName == 'kitembalagem') && f.column == 'quantidade') {
            keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
            // Limit to 5 digits (max 99999)
            inputFormatters = [
              _DigitsOnlyMaxLengthFormatter(5),
            ];
          } else
           if (_isCompra && f.column == 'valorcompra') {
             inputFormatters = const [_PtBrDecimalFormatter(maxIntDigits: 5, decimalDigits: 2, useThousandsSeparator: true)];
           } else if ((_isCompra && f.column == 'qtdparcelas') || _isCartaoDia(f.column)) {
             keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
             inputFormatters = [_DigitsOnlyMaxLengthFormatter(2)];
           } else if (_isCompraItem && (f.column == 'quantidade' || f.column == 'valorunitario')) {
             inputFormatters = const [_PtBrDecimalFormatter(maxIntDigits: 5, decimalDigits: 2, useThousandsSeparator: true)];
          } else if (_isEmpresaTaxas && _empresaTaxasValueColumns.contains(f.column)) {
            // Mask: up to 9.999,99 (pt-BR) -> numeric(6,2)
            inputFormatters = const [_PtBrDecimalFormatter(maxIntDigits: 4, decimalDigits: 2, useThousandsSeparator: true)];
          } else if (widget.definition.keyName == 'empresadelivery' && f.column == 'taxadelivery') {
            // Mask: up to 9.999,99 (pt-BR) -> numeric(6,2)
            inputFormatters = const [_PtBrDecimalFormatter(maxIntDigits: 4, decimalDigits: 2, useThousandsSeparator: true)];
        } else if (_isItem && f.column == 'custounitario') {
          // Mask: up to 9.999.999,9999 (pt-BR)
          inputFormatters = const [
            _PtBrDecimalFormatter(maxIntDigits: 7, decimalDigits: 4, useThousandsSeparator: true),
          ];
        } else if (_isItem && _itemEmbalagemColumns.contains(f.column)) {
          // Inteiros (integer no banco); até 5 dígitos (máx. 99999).
          keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
          inputFormatters = [_DigitsOnlyMaxLengthFormatter(5)];
        } else if (_isItem && f.column == 'conteudoitem') {
          // Mask: até 99.999.999,9999 (pt-BR) -> numeric(12,4)
          inputFormatters = const [
            _PtBrDecimalFormatter(maxIntDigits: 8, decimalDigits: 4, useThousandsSeparator: true),
          ];
        } else if (_isItem && f.column == 'qtdecomprada') {
          // Mask: até 99.999.999,99 (pt-BR) -> numeric(10,2)
          inputFormatters = const [
            _PtBrDecimalFormatter(maxIntDigits: 8, decimalDigits: 2, useThousandsSeparator: true),
          ];
        } else if (_isItem && f.column == 'fatorconversao') {
          // Mask: até 9.999.999,9999 (pt-BR) -> numeric(11,4)
          inputFormatters = const [
            _PtBrDecimalFormatter(maxIntDigits: 7, decimalDigits: 4, useThousandsSeparator: true),
          ];
        } else if (_isItem && f.column == 'valorcompra') {
          // Mask: até 9.999.999.999,99 (pt-BR) -> numeric(12,2)
          inputFormatters = const [
            _PtBrDecimalFormatter(maxIntDigits: 10, decimalDigits: 2, useThousandsSeparator: true),
          ];
		 } else if (_isRateioDespesa && (f.column == 'valormensal' || f.column == 'totaldespesafixa')) {
		   // Mask: 0,00 (monetário)
		   inputFormatters = const [_PtBrCentsFormatter(maxIntDigits: 7)];
         } else
        if (_isProduto && f.column == 'qtdproduzida') {
         keyboardType = const TextInputType.numberWithOptions(decimal: false, signed: false);
         inputFormatters = [
            // Limit to 5 digits (max 99999)
            _DigitsOnlyMaxLengthFormatter(5),
         ];
       } else if (_isProduto && f.column == 'valorvenda') {
         inputFormatters = const [
            // Mask: up to 99999,99 (pt-BR)
            _PtBrDecimalFormatter(maxIntDigits: 5, decimalDigits: 2, useThousandsSeparator: false),
         ];
       }
     }

    final cs = Theme.of(context).colorScheme;

    Widget? suffix;
    if (isCalculatedDespesaVariavelValorMensal) {
      suffix = IconButton(
        tooltip: 'Recalcular (consumo × custo unitário)',
        onPressed: () {
          _dvValorMensalManualOverride = false;
          _recomputeDespesaVariavelValorMensal();
          if (mounted) setState(() {});
        },
        style: IconButton.styleFrom(splashFactory: NoSplash.splashFactory),
        icon: Icon(Icons.calculate_rounded, color: cs.primary),
      );
    } else if (readOnly) {
      suffix = const Icon(Icons.lock_rounded);
    } else if (isEmpresaCep && _cepBuscando) {
      suffix = Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
      );
    } else if (isSenha) {
      suffix = IconButton(
        onPressed: () => setState(() => _obscureByColumn[f.column] = !obscure),
        style: IconButton.styleFrom(splashFactory: NoSplash.splashFactory),
        tooltip: obscure ? 'Mostrar senha' : 'Ocultar senha',
        icon: Icon(obscure ? Icons.visibility_off_rounded : Icons.visibility_rounded),
      );
    }

    // Descrição: começa com 3 linhas e cresce até 6 (depois rola). Enter cria nova linha.
    final multiline = _isMultilineField(f) && !isSenha;

    final textField = TextField(
      controller: _ctrls[f.column],
      focusNode: (_isDespesaVariavel && f.column == 'valormensal')
          ? _dvValorMensalFocusNode
          : (_temBuscaCep && f.column == 'numero')
              ? _empresaNumeroFocusNode
              : (_temBuscaCep && f.column == 'endereco')
                  ? _empresaEnderecoFocusNode
                  : null,
      autofocus: _autoFocusFor(f),
      readOnly: readOnly,
      obscureText: isSenha ? obscure : false,
      minLines: multiline ? 3 : null,
      maxLines: multiline ? 6 : 1,
      // Observação: coluna varchar(500) no banco; o contador mostra o limite.
      maxLength: _textMaxLength(f, hasMask: inputFormatters != null),
      textInputAction: multiline ? TextInputAction.newline : null,
      keyboardType: multiline ? TextInputType.multiline : keyboardType,
      textCapitalization: isEmail ? TextCapitalization.none : TextCapitalization.sentences,
      autocorrect: !isEmail,
      enableSuggestions: !isEmail,
      inputFormatters: inputFormatters,
      onTap: _clearErrorOnUserInteraction,
      onChanged: (v) {
        _clearErrorOnUserInteraction();
        if (isEmpresaCep) _onEmpresaCepChanged(v);
        // Fator: o aviso de "diferente do padrão" acompanha o que é digitado.
        if (_temFatorAuto && f.column == 'fatorconversao') setState(() {});
        // Embalagem: o custo por unidade de uso acompanha preço e tamanho.
        if (_isEmbalagemCompraForm &&
            const {'precoembalagem', 'qtditemporembalagem', 'conteudoitem', 'fatorconversao'}.contains(f.column)) {
          setState(() {});
        }
      },
      decoration: InputDecoration(
        hintText: isEmpresaCep ? '00000-000' : null,
        helperText: isEmpresaCep
            ? (_cepBuscando
                ? 'Buscando CEP...'
                : (_cepAviso ??
                    ((_cepTravaCidadeUf || _cepTravaBairro)
                        ? 'Campos com cadeado vêm do CEP; para mudar, troque o CEP.'
                        : 'Digite o CEP para preencher o endereço')))
            : (widget.definition.keyName == 'empresadelivery' && f.column == 'taxadelivery')
                ? 'Tudo o que o app desconta: comissão + taxa de pagamento online (use a do cartão).'
                : (_temFatorAuto && f.column == 'fatorconversao')
                    ? _fatorAjuda()
                    : (_isEmbalagemCompraForm && f.column == 'precoembalagem')
                        ? _embPrecoAjuda()
                        : null,
        helperMaxLines: 2,
        errorText: isEmpresaCep ? _cepErro : null,
        errorMaxLines: 2,
        labelText: (_isEmpresa && (f.column == 'cnpj' || f.column == 'cpf'))
            ? _empresaDocumentoLabel(f)
            : (_isFornecedor && (f.column == 'cnpj' || f.column == 'cpf'))
                ? _fornecedorDocumentoLabel(f)
                : (widget.definition.keyName == 'kitembalagem' && f.column == 'quantidade')
                    ? () {
                        // Unidade da embalagem selecionada (ex.: "Quantidade (unid)").
                        final unidade = _kitEmbalagemUnidade();
                        final base = unidade == null ? f.label : '${f.label} ($unidade)';
                        return f.required ? '$base *' : base;
                      }()
                : ((widget.definition.keyName == 'ingrediente' && f.column == 'quantidadegrama') ||
                        (widget.definition.keyName == 'material' && f.column == 'quantidade'))
                    ? () {
                        // Unidade de uso do item selecionado (ex.: "Quantidade (g)").
                        final unidade = _receitaItemUnidade();
                        final base = unidade == null ? f.label : '${f.label} ($unidade)';
                        return f.required ? '$base *' : base;
                      }()
                : (widget.definition.keyName == 'receita' && f.column == 'qtdreceita')
                    ? () {
                        // Unidade escolhida no campo anterior (ex.: "Qtd receita (kg)").
                        final unidade = _unidadeLabelFor('unidadeid');
                        final base = unidade == null ? f.label : '${f.label} ($unidade)';
                        return f.required ? '$base *' : base;
                      }()
                : (widget.definition.keyName == 'produtoreceita' && f.column == 'quantidadereceita')
                    ? () {
                        final unidade = _produtoReceitaSelectedUnidade();
                        final base = unidade == null ? f.label : '${f.label} ($unidade)';
                        return f.required ? '$base *' : base;
                      }()
                    : (_isDespesaVariavel && f.column == 'consumomensal')
                        ? () {
                            // Unidade do item selecionado (ex.: "Consumo mensal (gr)").
                            final unidade = _dvUnidadeLabel;
                            final base = unidade == null ? f.label : '${f.label} ($unidade)';
                            return f.required ? '$base *' : base;
                          }()
                    : ((_isItem && (f.column == 'qtdecomprada' || f.column == 'conteudoitem')) ||
                            (_isEmbalagemCompraForm && f.column == 'conteudoitem'))
                        ? () {
                            // Conteúdo por item e qtde comprada: unidade de conteúdo.
                            // (Itens por embalagem fica sem unidade no rótulo.)
                            final unidade = _unidadeLabelFor('conteudounidadeid');
                            final base = unidade == null ? f.label : '${f.label} ($unidade)';
                            return f.required ? '$base *' : base;
                          }()
                        : (_temFatorAuto && f.column == 'fatorconversao')
                            ? () {
                                // "Fator de conversão de <unidade de conteúdo> -> <unidade no item>"
                                final unidade = (_isItem ? _itemUnidadeLabel('unidadeid') : _unidadesInfo[_embItemUnidadeId]?.nome) ?? '?';
                                final conteudo = (_isItem ? _itemUnidadeLabel('conteudounidadeid') : _unidadesInfo[_fatorDeId]?.nome) ?? '?';
                                final base = '${f.label} de $conteudo -> $unidade';
                                return f.required ? '$base *' : base;
                              }()
                            : (_isItem && f.column == 'custounitario')
                                ? () {
                                    final unidade = _itemUnidadeLabel('unidadeid');
                                    return unidade == null ? '${f.label} (R\$)' : '${f.label} (R\$/$unidade)';
                                  }()
                                : (f.required ? '${f.label} *' : f.label),
        suffixIcon: suffix,
      ),
    );
    // Item: a qtde comprada é calculada; fica fora da navegação (Tab/Enter),
    // que passa direto das embalagens para o Fator de conversão.
    return isCalculatedItemQtdeComprada ? ExcludeFocus(child: textField) : textField;
  }

  /// Compra (crédito): Parcelas + Valor da parcela (calculado, bloqueado).
  /// Em tela estreita os dois ficam um abaixo do outro.
  Widget _buildCompraParcelasRow(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final parcelas = _buildDefaultField(context, f);
    final valorParcela = ListenableBuilder(
      listenable: Listenable.merge([_ctrls['valorcompra'], _ctrls['qtdparcelas']]),
      builder: (context, _) {
        final v = _compraValorParcela();
        return InputDecorator(
          decoration: InputDecoration(
            labelText: 'Valor da parcela',
            prefixIcon: Icon(Icons.calculate_rounded, color: cs.onSurfaceVariant),
            suffixIcon: const Icon(Icons.lock_rounded),
          ),
          child: Text(
            v == null ? '-' : 'R\$ ${_formatPtBrThousands(v, 2)}',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 420) {
          return Column(children: [parcelas, const SizedBox(height: AppSpacing.md), valorParcela]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 140, child: parcelas),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: valorParcela),
          ],
        );
      },
    );
  }

  Widget _buildCompraDateField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final ctrl = _ctrls[f.column]!;
    final readOnly = widget.readOnlyColumns.contains(f.column);

    DateTime initialDate;
    final parsed = _parseBrDate(ctrl.text);
    if (parsed != null) {
      initialDate = parsed;
    } else {
      initialDate = DateTime.now();
    }

    Future<void> pick() async {
      if (readOnly) return;
      _clearErrorOnUserInteraction();
      final now = DateTime.now();
      final picked = await showDatePicker(
        context: context,
        initialDate: initialDate,
        firstDate: DateTime(2000, 1, 1),
        lastDate: DateTime(now.year + 20, 12, 31),
        helpText: f.column == 'datapagamento' ? 'Selecione a data do pagamento' : 'Selecione a data da compra',
      );
      if (picked == null) return;
      final dd = picked.day.toString().padLeft(2, '0');
      final mm = picked.month.toString().padLeft(2, '0');
      final yyyy = picked.year.toString().padLeft(4, '0');
      ctrl.text = '$dd/$mm/$yyyy';
      // Pagamento começa igual à data da compra (o usuário pode mudar).
      final pagamento = _ctrls['datapagamento'];
      if (f.column == 'datacompra' && pagamento != null && pagamento.text.trim().isEmpty) {
        pagamento.text = ctrl.text;
      }
      // No crédito, a 1ª fatura segue o dia de vencimento do cartão.
      if (f.column == 'datacompra') _sugerirCompraPrimeiraFatura();
      if (mounted) setState(() {});
    }

    // No crédito parcelado, a data é a da 1ª parcela.
    final label = f.column == 'datapagamento' && _compraParcelada ? 'Data da 1ª parcela' : f.label;

    return TextField(
      controller: ctrl,
      readOnly: true,
      onTap: pick,
      decoration: InputDecoration(
        labelText: f.required ? '$label *' : label,
        prefixIcon: Icon(Icons.event_rounded, color: cs.onSurfaceVariant),
        suffixIcon: IconButton(
          tooltip: 'Selecionar data',
          onPressed: readOnly ? null : pick,
          icon: Icon(Icons.calendar_month_rounded, color: readOnly ? cs.onSurfaceVariant.withValues(alpha: 0.5) : cs.primary),
        ),
      ),
    );
  }

  Widget _buildCompraItemDateField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    final ctrl = _ctrls[f.column]!;
    final readOnly = widget.readOnlyColumns.contains(f.column);

    DateTime initialDate;
    final parsed = _parseBrDate(ctrl.text);
    if (parsed != null) {
      initialDate = parsed;
    } else {
      initialDate = DateTime.now();
    }

    Future<void> pick() async {
      if (readOnly) return;
      _clearErrorOnUserInteraction();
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
      ctrl.text = '$dd/$mm/$yyyy';
      if (mounted) setState(() {});
    }

    return TextField(
      controller: ctrl,
      readOnly: true,
      onTap: pick,
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: Icon(Icons.event_rounded, color: cs.onSurfaceVariant),
        suffixIcon: IconButton(
          tooltip: 'Selecionar data',
          onPressed: readOnly ? null : pick,
          icon: Icon(Icons.calendar_month_rounded, color: readOnly ? cs.onSurfaceVariant.withValues(alpha: 0.5) : cs.primary),
        ),
      ),
    );
  }

  String _empresaDocumentoLabel(CadastroField f) {
    final tipo = _empresaTipoDocumento;
    final requiredNow = (tipo == 'J' && f.column == 'cnpj') || (tipo == 'F' && f.column == 'cpf');
    return requiredNow ? '${f.label} *' : f.label;
  }

  String _fornecedorDocumentoLabel(CadastroField f) {
    final tipo = _fornecedorTipoDocumento;
    final requiredNow = (tipo == 'J' && f.column == 'cnpj') || (tipo == 'F' && f.column == 'cpf');
    return requiredNow ? '${f.label} *' : f.label;
  }

  Widget _buildEmpresaDddField(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.readOnlyColumns.contains('dddcelular');
    return TextField(
      controller: _ctrls['dddcelular'],
      readOnly: readOnly,
      keyboardType: TextInputType.phone,
      onTap: _clearErrorOnUserInteraction,
      onChanged: (_) => _clearErrorOnUserInteraction(),
      inputFormatters: [
        _DigitsOnlyMaxLengthFormatter(2),
      ],
      decoration: InputDecoration(
        labelText: 'DDD',
        hintText: '11',
        prefixText: '(',
        suffixText: ')',
        prefixIcon: Icon(Icons.phone_iphone_rounded, color: cs.onSurfaceVariant),
        // Ícones compactos (o padrão reserva 48px) para o campo caber só "(11)".
        prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded, size: 18) : null,
        suffixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 24),
      ),
    );
  }

  Widget _buildEmpresaCelularNumeroField(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.readOnlyColumns.contains('celular');
    return TextField(
      controller: _ctrls['celular'],
      readOnly: readOnly,
      keyboardType: TextInputType.phone,
      onTap: _clearErrorOnUserInteraction,
      onChanged: (_) => _clearErrorOnUserInteraction(),
      inputFormatters: const [
        _BrPhoneNumberFormatter(),
      ],
      decoration: InputDecoration(
        labelText: 'Número',
        hintText: '99999-9999',
        suffixIcon: readOnly ? const Icon(Icons.lock_rounded) : null,
      ),
    );
  }

  Widget _buildAuditDateTimeField(BuildContext context, CadastroField f) {
    final cs = Theme.of(context).colorScheme;
    return TextField(
      controller: _ctrls[f.column],
      readOnly: true,
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        prefixIcon: Icon(Icons.schedule_rounded, color: cs.onSurfaceVariant),
        suffixIcon: const Icon(Icons.lock_rounded),
      ),
    );
  }

  Widget _buildField(BuildContext context, CadastroField f) {
    if (_isHidden(f.column)) return const SizedBox.shrink();

    if (f.column.toLowerCase() == 'dataatualizacao') {
      return _buildAuditDateTimeField(context, f);
    }

    final gatedByEmpresa = _isUsuario && f.column != 'empresaid' && !_hasUsuarioEmpresaSelected;
    final child = switch (true) {
      _ when f.fk != null => _buildForeignKeyField(context, f),
      _ when _isStatusField(f) => _buildStatusField(context, f),
      _ when _isTipoUsuarioField(f) => _buildTipoUsuarioField(context, f),
      _ when _isTipoPessoaField(f) => _buildTipoPessoaField(context, f),
      _ when _isOptionField(f) => _buildOptionField(context, f),
      _ => _buildDefaultField(context, f),
    };

    if (!gatedByEmpresa) return child;

    final cs = Theme.of(context).colorScheme;
    return AbsorbPointer(
      child: Opacity(
        opacity: 0.55,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
          ),
          child: Padding(padding: const EdgeInsets.all(2), child: child),
        ),
      ),
    );
  }

  bool _isValidEmail(String value) {
    final v = value.trim();
    if (v.isEmpty) return false;
    // Simple, practical email validation:
    // - requires exactly one "@"
    // - requires at least one dot in the domain
    // - forbids trailing dot (e.g. "gmail.")
    // - forbids spaces
    final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');
    if (!emailRegex.hasMatch(v)) return false;
    if (v.endsWith('.')) return false;
    return true;
  }

  bool _isEmpresaCelularPairAt(int index) {
    if (widget.definition.keyName != 'empresa') return false;
    final fields = widget.definition.fields;
    if (index < 0 || index >= fields.length - 1) return false;
    return fields[index].column == 'dddcelular' && fields[index + 1].column == 'celular';
  }

  Widget _buildEmpresaCelularRow(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Celular', style: textTheme.labelLarge),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            // Largura fixa: só cabe o ícone e "(11)"; + o cadeado quando somente leitura.
            SizedBox(
              width: widget.readOnlyColumns.contains('dddcelular') ? 96 : 72,
              child: _buildEmpresaDddField(context),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: _buildEmpresaCelularNumeroField(context)),
          ],
        ),
      ],
    );
  }

  Widget _buildEmpresaLogoCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final bytes = _empresaLogoBytes;
    final hasLogo = bytes != null && bytes.isNotEmpty;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: DecoratedBox(
                decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.55)),
                child: hasLogo
                    ? Image.memory(
                        bytes!,
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) {
                          debugPrint('Failed to render empresa logo preview: $error');
                          return SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(child: Icon(Icons.image_not_supported_outlined, color: cs.onSurfaceVariant)),
                          );
                        },
                      )
                    : SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(child: Icon(Icons.image_outlined, color: cs.onSurfaceVariant)),
                      ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Logo da empresa', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    hasLogo ? 'Será exibido no topo no lugar do ícone do usuário.' : 'Nenhum logo carregado (mantém o ícone atual).',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Column(
              children: [
                FilledButton.tonalIcon(
                  onPressed: _isSaving ? null : _onPickEmpresaLogo,
                  icon: Icon(Icons.upload_rounded, color: cs.onSecondaryContainer, size: 18),
                  label: Text('Upload', style: TextStyle(color: cs.onSecondaryContainer)),
                ),
                if (hasLogo) ...[
                  const SizedBox(height: AppSpacing.xs),
                  OutlinedButton.icon(
                    onPressed: _isSaving ? null : _onRemoveEmpresaLogo,
                    icon: Icon(Icons.delete_outline_rounded, color: cs.error, size: 18),
                    label: Text('Remover', style: TextStyle(color: cs.error)),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Campo identificador (ex.: Nome) fixo no topo do formulário, fora da
  /// rolagem, para o usuário sempre ver o que está cadastrando/editando.
  /// Ver `CadastroDefinition.pinnedField`.
  CadastroField? get _pinnedField {
    final f = widget.definition.pinnedField;
    if (f == null || _isHidden(f.column)) return null;
    return f;
  }

  /// Campo identificador em destaque: cartão tingido com a cor principal,
  /// rótulo na cor principal e texto maior, sem a linha do campo.
  Widget _buildPinnedFieldCard(BuildContext context, CadastroField f) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Mesmo terracota dos demais rótulos de campo.
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(color: AppRotuloCampo.cor(context), fontWeight: FontWeight.w600);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, 0),
        child: Theme(
          data: theme.copyWith(
            inputDecorationTheme: theme.inputDecorationTheme.copyWith(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              labelStyle: labelStyle,
              floatingLabelStyle: labelStyle,
            ),
            textTheme: theme.textTheme.copyWith(
              bodyLarge: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface),
            ),
          ),
          child: _buildField(context, f),
        ),
      ),
    );
  }

  List<Widget> _buildFormChildren(BuildContext context) {
    final children = <Widget>[];

    final aviso = widget.aviso;
    if (aviso != null && aviso.isNotEmpty) {
      final cs = Theme.of(context).colorScheme;
      children.add(DecoratedBox(
        decoration: BoxDecoration(
          color: cs.primaryContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.link_rounded, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(aviso, style: Theme.of(context).textTheme.bodyMedium)),
            ],
          ),
        ),
      ));
      children.add(const SizedBox(height: AppSpacing.md));
    }

    if (_isEmpresa) {
      children.add(_buildEmpresaLogoCard(context));
      children.add(const SizedBox(height: AppSpacing.md));
    }

    int i = 0;
    while (i < widget.definition.fields.length) {
      if (_isEmpresaCelularPairAt(i)) {
        if (!_isHidden('dddcelular') && !_isHidden('celular')) {
          children.add(_buildEmpresaCelularRow(context));
          children.add(const SizedBox(height: AppSpacing.md));
        }
        i += 2;
        continue;
     }

      final f = widget.definition.fields[i];

      // UI rule: for cadastros with status, auto-load 'A' on insert and only allow changing
      // status when editing.
      final omitFromUi =
          _isHidden(f.column) ||
          // Identificador fica fixo acima da rolagem (ver `_pinnedField`).
          identical(f, _pinnedField) ||
          // Item: o custo unitário aparece no card ao lado do Valor da compra.
          (_isItem && f.column == 'custounitario') ||
          (_isStatusField(f) && !_isEdit) ||
          // Produto: o item é só da revenda; a qtde produzida, só do fabricado.
          (_isProduto && f.column == 'itemid' && !_isProdutoRevenda) ||
          (_isProdutoRevenda && f.column == 'qtdproduzida') ||
          // Compra: cartão só em débito/crédito; parcelas só no crédito (linha
          // própria com o valor da parcela, montada em `qtdparcelas`).
          (_isCompra && f.column == 'cartaopagamentoid' && _compraTipoCartao == null) ||
          (_isCompra && f.column == 'qtdparcelas' && !_compraParcelada) ||
          (_isCompra && f.column == 'valorparcela') ||
          // Cartão: dia da fatura só no crédito.
          (_isCartaoDia(f.column) && _cartaoTipo != 'C') ||
          // Pedido: no cadastramento de uma nova despesa fixa, não exibir a data de atualização.
          // Porém, o campo continua sendo preenchido automaticamente no save via `updatedAtColumn`.
          (_isRateioDespesa && !_isEdit && f.column.toLowerCase() == 'dataatualizacao');
      if (!omitFromUi) {
        children.add(switch (f.column) {
          'qtdecomprada' when _isItem => _buildItemQtdeCompradaRow(context, f),
          'valorcompra' when _isItem => _buildItemValorCompraRow(context, f),
          'quantidade' when widget.definition.keyName == 'kitembalagem' => _buildKitEmbalagemQuantidadeRow(context, f),
          'qtdparcelas' when _isCompra => _buildCompraParcelasRow(context, f),
          _ => _buildField(context, f),
        });

        // Ingrediente/Material: observação do item escolhido, se houver.
        if (f.column == 'itemid') {
          final item = _receitaItemSelecionado();
          final obs = item == null ? null : observacaoDe(item);
          if (obs != null) {
            children.add(const SizedBox(height: AppSpacing.sm));
            children.add(_buildReceitaItemObservacao(context, obs));
          }
        }

        if (_isProduto && f.column == 'itemid') {
          final custo = _revendaCustoTexto();
          if (custo != null) {
            children.add(const SizedBox(height: AppSpacing.sm));
            children.add(_buildReceitaItemObservacao(context, custo));
          }
        }

        // Despesa Variável: após selecionar o Item, exibir detalhes derivados.
        if (_isDespesaVariavel && f.column == 'itemid') {
          children.add(const SizedBox(height: AppSpacing.sm));
          children.add(DespesaVariavelItemDetailsCard(
            itemRow: _dvItemRow,
            marcaNome: _dvMarcaNome,
            unidadeLabel: _dvUnidadeLabel,
            isLoading: _dvLoadingDetails,
            formatCurrency4: (num v) => _formatPtBrCurrencyThousands(v, 4),
          ));
        }

        children.add(const SizedBox(height: AppSpacing.md));
      }
      i += 1;
    }
    return children;
  }

  Future<void> _save() async {
    debugPrint('GenericCadastroFormSheet: save pressed table=${widget.definition.table} isEdit=$_isEdit');
    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final session = context.read<AppSessionController>();
      final empresaId = session.empresaId;

      // Empresa/Fornecedor: validações condicionais.
      if (_isEmpresa || _isFornecedor) {
        final tipo = _isEmpresa ? _empresaTipoDocumento : _fornecedorTipoDocumento;
        if (tipo == null) {
          debugPrint('${widget.definition.keyName} validation failed: tipodocumento is null');
          _failSave('Preencha: Tipo de Pessoa');
          return;
        }
        // CNPJ escondido pelas Configurações (não obrigatório): não valida.
        final cnpjOculto = _isHidden('cnpj');
        final cnpj = cnpjOculto ? '' : (_ctrls['cnpj']?.text.trim() ?? '');
        final cpf = _ctrls['cpf']?.text.trim() ?? '';
        if (tipo == 'J' && cnpj.isEmpty && !cnpjOculto) {
          debugPrint('${widget.definition.keyName} validation failed: CNPJ empty');
          _failSave('Preencha: CNPJ');
          return;
        }
        if (tipo == 'J' && cnpj.isNotEmpty && !_isValidCnpj(cnpj)) {
          debugPrint('${widget.definition.keyName} validation failed: CNPJ DV invalid');
          _failSave('CNPJ inválido (dígito verificador)');
          return;
        }
        if (tipo == 'F' && cpf.isEmpty) {
          debugPrint('${widget.definition.keyName} validation failed: CPF empty');
          _failSave('Preencha: CPF');
          return;
        }
        if (tipo == 'F' && cpf.isNotEmpty && !_isValidCpf(cpf)) {
          debugPrint('${widget.definition.keyName} validation failed: CPF DV invalid');
          _failSave('CPF inválido (dígito verificador)');
          return;
        }
      }

      // Unidade: grupo e fator andam juntos (regra ck_unidade_fatorbase no banco).
      if (widget.definition.keyName == 'unidade') {
        final grupo = _ctrls['grupo']?.text.trim() ?? '';
        final fator = _parsePtBrNumber(_ctrls['fatorbase']?.text.trim() ?? '');
        if (grupo.isNotEmpty && (fator == null || fator <= 0)) {
          _failSave('Informe quanto a unidade vale na base do grupo (ex.: kg = 1000).');
          return;
        }
        if (grupo.isEmpty && fator != null && fator != 0) {
          _failSave('Escolha o grupo da unidade, ou deixe o fator em branco.');
          return;
        }
      }

      // Item novo: avisa se já existe item parecido (pelo nome ou por um apelido).
      if (_isItem && !_isEdit && !await _confirmarItemSemParecido()) return;

      final data = <String, dynamic>{};
      String? senhaUsuario;
      for (final f in widget.definition.fields) {
        if (_isHidden(f.column)) {
          // Hidden fields may still be enforced via [forcedValues].
          if (!_isEdit && _itemOrigemOculta(f.column)) data[f.column] = 'C';
          continue;
        }

        // Campos de auditoria: são exibidos apenas para leitura na UI.
        // Para evitar enviar um valor formatado (dd/MM...) no payload, ignoramos
        // o texto do input e deixamos a lógica de updatedAt preencher o ISO.
        if (f.column.toLowerCase() == 'dataatualizacao') {
          continue;
        }
        // Produto: fabricado não tem item; revenda é sempre 1 por unidade do item.
        if (_isProduto && f.column == 'itemid' && !_isProdutoRevenda) {
          data[f.column] = null;
          continue;
        }
        if (_isProdutoRevenda && f.column == 'qtdproduzida') {
          data[f.column] = 1;
          continue;
        }
        // Origem fiscal: nacional é o padrão do banco; só envia o que muda.
        if (_isProduto && f.column == 'origemfiscal') {
          final origem = _ctrls[f.column]!.text.trim();
          if (origem != '0' || (_isEdit && widget.initialRow!.containsKey(f.column))) data[f.column] = origem;
          continue;
        }
        final rawInput = _ctrls[f.column]!.text;
        final raw = _isMultilineField(f)
            ? normalizeMultilineText(rawInput) // mantém as quebras de linha
            : (_shouldNormalizeCadastroText(f) ? normalizeCollapsedSpaces(rawInput) : rawInput.trim());

        // Compra / CompraItem: date parsing (dd/MM/yyyy -> yyyy-MM-dd)
        if (_isCompra && (f.column == 'datacompra' || f.column == 'datapagamento')) {
          if (raw.isEmpty) {
            _failSave('Preencha: ${f.label}');
            return;
          }
          final dt = _parseBrDate(raw);
          if (dt == null) {
            _failSave('Data inválida: ${f.label}');
            return;
          }
          data[f.column] = '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          continue;
        }

        if (_isCompraItem && f.column == 'datavalidade') {
          if (raw.isEmpty) continue;
          final dt = _parseBrDate(raw);
          if (dt == null) {
            _failSave('Data inválida: ${f.label}');
            return;
          }
          data[f.column] = '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          continue;
        }

        // Usuário: a senha não é gravada na tabela; vai para o Supabase Auth
        // depois de salvar (Edge Function usuarios-admin). Obrigatória no
        // cadastro; na edição, vazio = manter a senha atual.
        if (_isUsuario && _isSenhaField(f)) {
          if (raw.isEmpty && !_isEdit) {
            _failSave('Preencha: ${f.label}');
            return;
          }
          if (raw.isNotEmpty && raw.length < 8) {
            _failSave('A senha deve ter pelo menos 8 caracteres.');
            return;
          }
          senhaUsuario = raw.isEmpty ? null : raw;
          continue;
        }

        // Para Empresa/Fornecedor, CNPJ/CPF são validados acima (condicional) e não usam o flag `required`.
        if (f.required && raw.isEmpty) {
          _failSave('Preencha: ${f.label}');
          return;
        }
        // Texto longo opcional (Observação/Descrição) apagado na edição: grava null,
        // senão o texto antigo continuaria no banco.
        if (raw.isEmpty && _isEdit && _isMultilineField(f)) {
          data[f.column] = null;
          continue;
        }
        // Empresa/Fornecedor: campos opcionais de endereço apagados na edição gravam null.
        if (raw.isEmpty && _isEdit && _temBuscaCep && _enderecoOpcionais.contains(f.column)) {
          data[f.column] = null;
          continue;
        }
        // Produto: códigos do cupom fiscal opcionais; apagados na edição gravam null.
        if (_isProduto && _digitosFiscais.containsKey(f.column)) {
          final tamanho = _digitosFiscais[f.column]!;
          final digits = raw.replaceAll(RegExp(r'\D'), '');
          if (digits.isEmpty) {
            // Só se a coluna já existe no banco (SQL do cupom fiscal rodado).
            if (_isEdit && widget.initialRow!.containsKey(f.column)) data[f.column] = null;
            continue;
          }
          if (digits.length != tamanho) {
            _failSave('${f.column.toUpperCase()} inválido: informe os $tamanho dígitos.');
            return;
          }
          data[f.column] = digits;
          continue;
        }
        // Cartão: dias de fechamento/vencimento (1 a 31), só no crédito; vazio ou débito grava nulo.
        if (_isCartaoDia(f.column)) {
          if (raw.isEmpty || _cartaoTipo != 'C') {
            data[f.column] = null;
            continue;
          }
          final dia = int.tryParse(raw);
          if (dia == null || dia < 1 || dia > 31) {
            _failSave('${f.label}: informe um dia de 1 a 31.');
            return;
          }
          data[f.column] = dia;
          continue;
        }

        if (raw.isEmpty) continue;

        if (_isCartaoPagamento && f.column == 'finalcartao' && !RegExp(r'^\d{4}$').hasMatch(raw)) {
          _failSave('Informe os 4 últimos dígitos do cartão.');
          return;
        }

        if (_temBuscaCep && f.column == 'cep') {
          final digits = CepService.somenteDigitos(raw);
          if (digits.length != 8) {
            _failSave('CEP inválido: informe os 8 dígitos.');
            return;
          }
          data[f.column] = digits;
          continue;
        }

        if ((_isEmpresa || _isFornecedor) && f.column == 'cnpj') {
          data[f.column] = raw.replaceAll(RegExp(r'\D'), '');
          continue;
        }

        if ((_isEmpresa || _isFornecedor) && f.column == 'cpf') {
          data[f.column] = raw.replaceAll(RegExp(r'\D'), '');
          continue;
        }

        if (f.type == CadastroFieldType.number) {
          final parsed = _parsePtBrNumber(raw);

          // Regra: quantidade produzida não pode ser <= 0.
          // Produto: `qtdproduzida` (rotulado como "Qtde produzida")
          // Receita: `qtdreceita`
          if ((widget.definition.keyName == 'produto' && f.column == 'qtdproduzida') ||
              (widget.definition.keyName == 'receita' && f.column == 'qtdreceita')) {
            if (parsed == null) {
              _failSave('Valor inválido: ${f.label}');
              return;
            }
            if (parsed <= 0) {
              _failSave('O campo "${f.label}" deve ser maior que zero.');
              return;
            }
          }

          // Categoria: percentuais não podem exceder 100,00.
          // (Regra solicitada: percentualrateiodespesa <= 100,00)
          if (widget.definition.table == 'categoria' && f.column == 'percentualrateiodespesa') {
            if (parsed == null) {
              _failSave('Valor inválido: ${f.label}');
              return;
            }
            if (parsed > 100) {
              _failSave('O campo "${f.label}" não pode ser maior que 100,00.');
              return;
            }
          }

          // Tipo de encomenda: percentuais até 100 e o sinal sugerido nunca
          // menor que o mínimo (o banco também confere).
          if (widget.definition.table == 'tipoencomenda') {
            if (parsed == null || parsed < 0) {
              _failSave('Valor inválido: ${f.label}');
              return;
            }
            if (f.column.startsWith('percentual') && parsed > 100) {
              _failSave('O campo "${f.label}" não pode ser maior que 100.');
              return;
            }
            final minimo = _parsePtBrNumber(_ctrls['percentualsinalminimo']?.text ?? '');
            if (f.column == 'percentualsinalsugerido' && minimo != null && parsed < minimo) {
              _failSave('O sinal sugerido não pode ser menor que o sinal mínimo.');
              return;
            }
          }

          // Imposto e taxas: percentuais (imposto/taxa adm/PIX/cartão) devem ficar entre 0 e 100.
          // Imposto = 100% inviabiliza o cálculo do "Valor de lista do site".
          if (_isEmpresaTaxas &&
              (f.column == 'imposto' || f.column == 'taxaadm' || f.column == 'taxapix' || f.column == 'taxacartaocredito')) {
            if (parsed == null) {
              _failSave('Valor inválido: ${f.label}');
              return;
            }
            if (parsed < 0 || parsed >= 100) {
              _failSave('O campo "${f.label}" deve estar entre 0 e 99,99.');
              return;
            }
          }

          // Item: qtde comprada e fator de conversão entram no divisor do custo: > 0.
          if (_isItem && (f.column == 'qtdecomprada' || f.column == 'fatorconversao' || f.column == 'valorcompra')) {
            if (parsed == null) {
              _failSave('Valor inválido: ${f.label}');
              return;
            }
            if (parsed <= 0) {
              _failSave('O campo "${f.label}" deve ser maior que zero.');
              return;
            }
          }

          // Item: embalagens e itens por embalagem são inteiros > 0 (integer no banco).
          if (_isItem && _itemEmbalagemColumns.contains(f.column)) {
            if (parsed == null || parsed <= 0 || parsed != parsed.truncate()) {
              _failSave('O campo "${f.label}" deve ser um número inteiro maior que zero.');
              return;
            }
            data[f.column] = parsed.toInt();
            continue;
          }

          data[f.column] = parsed;
        } else {
          // O maxLength do campo só barra a digitação: texto pré-preenchido
          // (ex.: nome da receita ao cadastrar o item) pode passar do limite.
          final limite = _textMaxLength(f, hasMask: false);
          if (f.type == CadastroFieldType.text && limite != null && raw.length > limite) {
            _failSave('O campo "${f.label}" aceita no máximo $limite caracteres (hoje tem ${raw.length}).');
            return;
          }
          data[f.column] = raw;
        }
      }

      // Compra: cartão, parcelas e valor da parcela seguem a forma de pagamento.
      if (_isCompra) {
        if (_compraTipoCartao != null) {
          final cartaoId = int.tryParse(_ctrls['cartaopagamentoid']?.text.trim() ?? '');
          if (cartaoId == null) {
            _failSave('Selecione: Cartão');
            return;
          }
          data['cartaopagamentoid'] = cartaoId;
        } else {
          data['cartaopagamentoid'] = null;
        }

        var parcelas = 1;
        if (_compraParcelada) {
          final qtd = int.tryParse(_ctrls['qtdparcelas']?.text.trim() ?? '');
          if (qtd == null || qtd < 1) {
            _failSave('Informe a quantidade de parcelas (1 ou mais).');
            return;
          }
          parcelas = qtd;
        }
        data['qtdparcelas'] = parcelas;

        final valorParcela = _compraValorParcela();
        if (valorParcela == null) {
          _failSave('Não foi possível calcular o valor da parcela.');
          return;
        }
        data['valorparcela'] = valorParcela;
      }

      // Item: custo unitário recalculado a partir dos dados de compra do
      // cadastro, exceto quando o custo em uso veio das compras (três custos).
      if (_isItem && _itemCustoDasCompras) {
        data.remove('custounitario');
      } else if (_isItem && !_isHidden('custounitario')) {
        final custo = _computeItemCustoUnitario();
        if (custo == null) {
          _failSave('Não foi possível calcular o custo unitário.');
          return;
        }
        data['custounitario'] = custo;
        // Qtde comprada na unidade do item (qtde × fator), para relatórios.
        final convertida = _computeItemQtdeConvertida();
        data['qtdecompradaitem'] = convertida == null ? 0 : (convertida * 10000).roundToDouble() / 10000;
      }

      // Imposto e taxas da empresa: regras de inclusão/edição.
      if (_isEmpresaTaxas) {
        if (_isEdit) {
          // Na edição só imposto e as taxas podem ser alterados.
          data.removeWhere((k, _) => !_empresaTaxasValueColumns.contains(k));
          for (final col in _empresaTaxasValueColumns) {
            data.putIfAbsent(col, () => null);
          }
        } else {
          if (!session.isSuperAdmin) {
            if (empresaId == null) {
              _failSave('Não foi possível identificar a empresa do usuário logado.');
              return;
            }
            data['empresaid'] = empresaId;
          }
          final novaEmpresaId = data['empresaid'];
          if (novaEmpresaId == null) {
            _failSave('Selecione: Empresa');
            return;
          }
          // Não permitir cadastrar uma empresa que já possui registro.
          final existing = await SupabaseService.select(
            'empresasetup',
            select: 'empresasetupid',
            filters: {'empresaid': novaEmpresaId},
            limit: 1,
          );
          if (existing.isNotEmpty) {
            _failSave('Esta empresa já possui imposto e taxas cadastrados. Edite o registro existente.');
            return;
          }
        }
      }

      // Despesa Variável
      if (_isDespesaVariavel) {
        final rawItemId = _ctrls['itemid']?.text.trim() ?? '';
        final itemId = int.tryParse(rawItemId);
        if (itemId == null) {
          _failSave('Selecione: Item');
          return;
        }
        // IMPORTANTE: não gravamos `nome` aqui.
        // A tabela `despesavariavel` (no seu schema) não possui essa coluna,
        // e a listagem já consegue exibir o nome via join em `item:itemid(nome)`.

        // Campo calculado (valor mensal): garante coerência antes de salvar.
        _recomputeDespesaVariavelValorMensal();

        // Auditoria: sempre atualizar a data/hora de atualização no BD.
        // Coluna usada no BD: dataatualizacao.
        data['dataatualizacao'] = DateTime.now().toIso8601String();

        // Status: respeita o valor vindo do formulário (default 'A' no insert).
        final s = (data['status']?.toString() ?? '').trim().toUpperCase();
        if (s.isNotEmpty) data['status'] = s;
      }

      // Empresa/Fornecedor: garante que só um documento vá para o BD.
      if (_isEmpresa || _isFornecedor) {
        final tipo = _isEmpresa ? _empresaTipoDocumento : _fornecedorTipoDocumento;
        if (tipo == 'J') {
          data.remove('cpf');
        } else if (tipo == 'F') {
          data.remove('cnpj');
        }
      }

      // Forced values always win.
      if (widget.forcedValues != null) {
        data.addAll(widget.forcedValues!);
      }

      // Empresa: if logo was changed in the UI, persist as base64.
      if (_isEmpresa && _empresaLogoDirty) {
        final bytes = _empresaLogoBytes;
        if (bytes == null || bytes.isEmpty) {
          // Clear.
          data['logo_base64'] = null;
          data['logo_mime'] = null;
          data['logo'] = null;
        } else {
          final b64 = base64Encode(bytes);
          data['logo_base64'] = b64;
          data['logo_mime'] = (_empresaLogoMime ?? 'image/png').trim();
          // A imagem fica só em `logo_base64`; limpa a cópia antiga em `logo`
          // (antes a mesma imagem era gravada nas duas colunas).
          data['logo'] = null;
        }
      }

      // Material: `customaterial` is computed in the database (trigger).
      // Never send it from the app to avoid overriding the server-calculated value.
      if (widget.definition.table == 'material') {
        data.remove('customaterial');
      }

      // Produto: `difpercentualvalor` will be computed in the database.
      // Keep it server-owned and let the DB default (0) apply on insert.
      if (widget.definition.table == 'produto') {
        data.remove('difpercentualvalor');
      }

      debugPrint('GenericCadastroFormSheet: payload for ${widget.definition.table} => $data');

      // Categoria: normalize name to avoid accidental duplicates (e.g., trailing spaces).
      // Case-insensitive uniqueness is enforced in DB via uk_categoria_nome (empresaid, lower(nome)).
      if (widget.definition.table == 'categoria') {
        final rawNome = data['nome'];
        if (rawNome is String) {
          final normalized = normalizeCollapsedSpaces(rawNome);
          if (normalized.isNotEmpty) data['nome'] = normalized;
        }
      }

      // Delivery: normalize + enforce unique name (case-insensitive).
      // Observação: como o cadastro é global (scopedByEmpresa=false), a unicidade deve
      // ser garantida no app e idealmente no BD com um UNIQUE em lower(nome).
      if (widget.definition.table == 'delivery') {
        final rawNome = data['nome'];
        if (rawNome is String) {
          final normalized = normalizeCollapsedSpaces(rawNome);
          if (normalized.isEmpty) {
            _failSave('Informe um nome válido.');
            return;
          }

          data['nome'] = normalized;
          try {
            final existing = await SupabaseConfig.client
                .from('delivery')
                .select('deliveryid,nome')
                .ilike('nome', normalized)
                .maybeSingle();

            if (existing != null) {
              final existingId = existing['deliveryid'];
              final rawId = widget.initialRow?[widget.definition.idColumn];
              final currentId = (rawId is num) ? rawId.toInt() : rawId;
              final isSame = currentId != null && existingId != null && existingId.toString() == currentId.toString();
              if (!isSame) {
                _failSave('Já existe um delivery cadastrado com este nome. Informe um nome diferente.');
                return;
              }
            }
          } catch (e) {
            // Se o pre-check falhar por permissão/RLS/rede, não bloqueia o salvamento;
            // deixe o BD rejeitar caso exista constraint.
            debugPrint('Failed to pre-check delivery.nome uniqueness: $e');
          }
        }
      }

      // Entrega Rápida: nome único por empresa (sem diferenciar maiúsculas).
      if (widget.definition.table == 'entregarapida') {
        final normalized = normalizeCollapsedSpaces(data['nome']?.toString() ?? '');
        if (normalized.isEmpty) {
          _failSave('Informe um nome válido.');
          return;
        }
        data['nome'] = normalized;
        final empresaIdNome = context.read<AppSessionController>().empresaId;
        if (empresaIdNome != null) {
          try {
            final existentes = await SupabaseConfig.client
                .from('entregarapida')
                .select('entregarapidaid')
                .eq('empresaid', empresaIdNome)
                .ilike('nome', normalized);
            final currentId = widget.initialRow?[widget.definition.idColumn]?.toString();
            if (existentes.any((r) => r['entregarapidaid']?.toString() != currentId)) {
              _failSave('Já existe uma entrega rápida com este nome. Informe um nome diferente.');
              return;
            }
          } catch (e) {
            debugPrint('Failed to pre-check entregarapida.nome uniqueness: $e');
          }
        }
      }

      // Produtos/Embalagens do Kit: o mesmo produto/embalagem não pode entrar
      // duas vezes no mesmo kit (ajuste a quantidade do registro existente).
      final repetidoKit = _colunaRepetidaNoKit;
      if (repetidoKit != null) {
        final escolhido = data[repetidoKit];
        final escolhidoId = escolhido is num ? escolhido.toInt() : int.tryParse(escolhido?.toString() ?? '');
        if (escolhidoId != null && (await _idsJaNoKit(repetidoKit)).contains(escolhidoId)) {
          _failSave(repetidoKit == 'produtoid'
              ? 'Este produto já está no kit. Edite o registro existente para alterar a quantidade.'
              : 'Esta embalagem já está no kit. Edite o registro existente para alterar a quantidade.');
          return;
        }
      }

      // Classificação de Kit e Tipo de Endereço: nome único por empresa
      // (sem diferenciar maiúsculas/minúsculas).
      final nomeUnicoMsg = const {
        'classificacaokit': 'Já existe uma classificação de kit com este nome para esta empresa.',
        'tipoendereco': 'Já existe um tipo de endereço com este nome para esta empresa.',
        'tipoencomenda': 'Já existe um tipo de encomenda com este nome para esta empresa.',
        'localestoque': 'Já existe um local de estoque com este nome para esta empresa.',
      }[widget.definition.keyName];
      if (nomeUnicoMsg != null) {
        final table = widget.definition.table;
        final idColumn = widget.definition.idColumn;
        final normalized = normalizeCollapsedSpaces(data['nome']?.toString() ?? '');
        if (normalized.isEmpty) {
          _failSave('Informe um nome válido.');
          return;
        }
        data['nome'] = normalized;
        if (empresaId == null) {
          _failSave('Não foi possível identificar a empresa do usuário logado.');
          return;
        }
        final existentes = await SupabaseService.select(
          table,
          select: '$idColumn,nome',
          filters: {'empresaid': empresaId},
          limit: 1000,
        );
        final rawId = widget.initialRow?[idColumn];
        final currentId = rawId?.toString();
        final duplicado = existentes.any((r) =>
            normalizeCollapsedSpaces(r['nome']?.toString() ?? '').toLowerCase() == normalized.toLowerCase() &&
            r[idColumn]?.toString() != currentId);
        if (duplicado) {
          _failSave(nomeUnicoMsg);
          return;
        }

        // Tipo de Endereço: bloqueia quando o nome digitado está contido em um
        // tipo já cadastrado (ou o contém), ex.: "resid" x "Residencial".
        if (widget.definition.keyName == 'tipoendereco') {
          final novo = normalized.toLowerCase();
          final parecidos = existentes
              .where((r) => r[idColumn]?.toString() != currentId)
              .map((r) => normalizeCollapsedSpaces(r['nome']?.toString() ?? ''))
              .where((nome) {
                final atual = nome.toLowerCase();
                return atual.isNotEmpty && (atual.contains(novo) || novo.contains(atual));
              })
              .toList(growable: false);
          if (parecidos.isNotEmpty) {
            _failSave(
              '"$normalized" é parecido com '
              '${parecidos.length == 1 ? 'o tipo já cadastrado' : 'os tipos já cadastrados'} '
              '${parecidos.map((n) => '"$n"').join(', ')}. Use outro nome.',
            );
            return;
          }
        }
      }

      // Usuario: normalize email and enforce uniqueness (client-side guard).
      if (_isUsuario) {
        final rawEmail = data['email'];
        if (rawEmail is String) {
          final normalizedEmail = rawEmail.trim().toLowerCase();
          data['email'] = normalizedEmail;
          if (normalizedEmail.isNotEmpty) {
            if (!_isValidEmail(normalizedEmail)) {
              _failSave('Informe um email válido.');
              return;
            }
            try {
              final existing = await SupabaseService.selectSingle(
                'usuario',
                select: 'usuarioid,email',
                filters: {'email': normalizedEmail},
              );
              if (existing != null) {
                final existingId = existing['usuarioid'];
                final rawId = widget.initialRow?[widget.definition.idColumn];
                final currentId = (rawId is num) ? rawId.toInt() : rawId;
                final isSame = currentId != null && existingId != null && existingId.toString() == currentId.toString();
                if (!isSame) {
                  _failSave('Já existe um usuário cadastrado com este email.');
                  return;
                }
              }
            } catch (e) {
              // If uniqueness check fails (RLS/network), don't block save silently;
              // let DB constraints catch it if present.
              debugPrint('Failed to pre-check usuario.email uniqueness: $e');
            }
          }
        }
      }

      // Usuario: empresa rules
      // - Administrador: must choose empresa in the form (already required + gating)
      // - Non-admin: empresa is auto-set to logged-in user's empresa and cannot be changed
      if (_isUsuario && !session.isSuperAdmin) {
        if (empresaId == null) {
          _failSave('Não foi possível identificar a empresa do usuário logado.');
          return;
        }
        data['empresaid'] = empresaId;
      }

      if (widget.definition.scopedByEmpresa && empresaId != null) {
        // If the form explicitly collected empresaid (e.g. Usuario), don't override.
        // Na edição, o registro continua na empresa dele (o administrador da
        // plataforma edita registros de outras empresas).
        final empresaDoRegistro = _isEdit ? (widget.initialRow?['empresaid'] as num?)?.toInt() : null;
        data['empresaid'] ??= empresaDoRegistro ?? empresaId;
      }
      // IMPORTANT: never force `empresaid` when inserting/updating Empresa itself.
      // `empresaid` is PK generated by SEQUENCE; sending it can cause duplicate key errors.

      final nowIso = DateTime.now().toIso8601String();
      if (widget.definition.updatedAtColumn != null && (data[widget.definition.updatedAtColumn!] == null)) {
        data[widget.definition.updatedAtColumn!] = nowIso;
      }
      if (!_isEdit && widget.definition.createdAtColumn != null && (data[widget.definition.createdAtColumn!] == null)) {
        data[widget.definition.createdAtColumn!] = nowIso;
      }

      if (_isEdit) {
        final rawId = widget.initialRow![widget.definition.idColumn];
        final id = (rawId is num) ? rawId.toInt() : rawId;
        if (id == null) {
          _failSave('Registro inválido (sem id).');
          return;
        }
        debugPrint('GenericCadastroFormSheet: updating ${widget.definition.table} where ${widget.definition.idColumn}=$id');
        final updated = await SupabaseService.update(
          widget.definition.table,
          data,
          filters: {widget.definition.idColumn: id},
        );
        debugPrint('GenericCadastroFormSheet: updated rows => ${updated.length}');
        if (updated.isEmpty) {
          // This usually indicates: wrong id type/value, filters not matching any
          // record, or a security policy preventing updates.
          _failSave('Nenhuma linha foi atualizada. Verifique permissões/filtro (id).');
          return;
        }

        // Kits usam imposto/taxa adm do empresasetup em cache.
        if (widget.definition.table == 'empresasetup') KitService.clearEmpresaSetupCache();

        // Usuário: e-mail/senha do login (Supabase Auth) acompanham o cadastro.
        if (_isUsuario && id is int) {
          final erro = await SupabaseService.sincronizarLoginUsuario(usuarioId: id, senha: senhaUsuario);
          if (erro != null) {
            _failSave('Dados salvos, mas o login não foi atualizado: $erro');
            return;
          }
        }

        if (_isEmpresa) {
          try {
            await context.read<AppSessionController>().reloadProfile();
          } catch (e) {
            debugPrint('Failed to reload profile after updating empresa: $e');
          }
        }

        // Endereço da empresa = local da confeitaria (raio de entrega).
        if (_isEmpresa && id is int) AreaEntrega.atualizarConfeitariaEmSegundoPlano(id);

        // Pós-salvamento: Despesa Variável -> atualizar total agregado da empresa.
        if (_isDespesaVariavel) {
          final resolvedEmpresaId = _resolveEmpresaIdForAfterSave(data, session);
          if (resolvedEmpresaId != null) {
            await _syncTotalDespesasVariavel(resolvedEmpresaId);
          } else {
            debugPrint('DespesaVariavel: skipped total sync (empresaId unresolved).');
          }
        }

        // Pós-salvamento: Despesas Fixas (rateiodespesa) -> atualizar total agregado da empresa.
        if (_isRateioDespesa) {
          final resolvedEmpresaId = _resolveEmpresaIdForAfterSave(data, session);
          if (resolvedEmpresaId != null) {
            await _syncTotalDespesasFixas(resolvedEmpresaId);
          } else {
            debugPrint('RateioDespesa: skipped total sync (empresaId unresolved).');
          }
        }

      } else {
        debugPrint('GenericCadastroFormSheet: inserting into ${widget.definition.table}');
        final inserted = await SupabaseService.insert(widget.definition.table, data);
        final first = inserted.isNotEmpty ? inserted.first : null;
        if (widget.definition.table == 'empresasetup') KitService.clearEmpresaSetupCache();

        // Usuário novo: cria a conta de login. Se falhar, desfaz o cadastro
        // (usuário sem login não conseguiria entrar).
        if (_isUsuario) {
          final novoId = (first?['usuarioid'] as num?)?.toInt();
          final erro = novoId == null
              ? 'Cadastro sem id.'
              : await SupabaseService.sincronizarLoginUsuario(usuarioId: novoId, senha: senhaUsuario);
          if (erro != null) {
            if (novoId != null) {
              try {
                await SupabaseService.delete('usuario', filters: {'usuarioid': novoId});
              } catch (e) {
                debugPrint('Failed to undo usuario insert after login error: $e');
              }
            }
            _failSave('Não foi possível criar o login do usuário: $erro');
            return;
          }
        }

        if (_isEmpresa) {
          try {
            await context.read<AppSessionController>().reloadProfile();
          } catch (e) {
            debugPrint('Failed to reload profile after inserting empresa: $e');
          }
        }

        final novaEmpresaId = (first?['empresaid'] as num?)?.toInt();
        if (_isEmpresa && novaEmpresaId != null) AreaEntrega.atualizarConfeitariaEmSegundoPlano(novaEmpresaId);

        // Pós-salvamento: Despesa Variável -> atualizar total agregado da empresa.
        if (_isDespesaVariavel) {
          final resolvedEmpresaId = _resolveEmpresaIdForAfterSave(data, session);
          if (resolvedEmpresaId != null) {
            await _syncTotalDespesasVariavel(resolvedEmpresaId);
          } else {
            debugPrint('DespesaVariavel: skipped total sync (empresaId unresolved).');
          }
        }

        // Pós-salvamento: Despesas Fixas (rateiodespesa) -> atualizar total agregado da empresa.
        if (_isRateioDespesa) {
          final resolvedEmpresaId = _resolveEmpresaIdForAfterSave(data, session);
          if (resolvedEmpresaId != null) {
            await _syncTotalDespesasFixas(resolvedEmpresaId);
          } else {
            debugPrint('RateioDespesa: skipped total sync (empresaId unresolved).');
          }
        }

        if (!mounted) return;
        context.pop(first ?? true);
        return;
      }

      if (!mounted) return;
      context.pop(true);
    } catch (e) {
      debugPrint('Save ${widget.definition.table} failed: $e');
      if (!mounted) return;
      final friendly = _mapSaveErrorToFriendlyMessage(e);
      final msg = kDebugMode && friendly == null ? 'Não foi possível salvar.\n$e' : (friendly ?? 'Não foi possível salvar.');
      _failSave(msg);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String? _mapSaveErrorToFriendlyMessage(Object error) {
    // Supabase duplicate key (Postgres code 23505) is typically surfaced as:
    // "duplicate key value violates unique constraint \"constraint_name\""
    // When possible, we read the structured fields from PostgrestException.
    var raw = error.toString();
    String? pgCode;
    String? details;

    if (error is PostgrestException) {
      pgCode = error.code?.toString();
      details = error.details?.toString();
      raw = '${error.message} ${error.details ?? ''} ${error.hint ?? ''}'.trim();
    }

    bool containsConstraint(String name) => raw.contains(name) || (details?.contains(name) ?? false);

    // Receita que virou item: mensagens do banco (trava de ciclo, ligação) já em português.
    if (error is PostgrestException && pgCode == 'BK001') return error.message;

    final isUniqueViolation = pgCode == '23505' || raw.contains('duplicate key value violates unique constraint');
    if (!isUniqueViolation) return null;

    // Usuario: email duplicado
    if (widget.definition.table == 'usuario' && (containsConstraint('uk_usuario_email') || containsConstraint('usuario_email_key'))) {
      return 'Já existe um usuário cadastrado com este email.';
    }

    // Unicidade por nome (normalizado) — constraints novas.
    if (widget.definition.table == 'delivery' && (containsConstraint('delivery_nome_unique') || containsConstraint('uk_delivery_nome') || containsConstraint('delivery_nome_key'))) {
      return 'Já existe um delivery cadastrado com este nome. Informe um nome diferente.';
    }

    if (widget.definition.table == 'entregarapida' && containsConstraint('uk_nome_empresa')) {
      return 'Já existe uma entrega rápida com este nome. Informe um nome diferente.';
    }

    if (widget.definition.table == 'categoria' && (containsConstraint('categoria_nome_unique') || containsConstraint('uk_categoria_nome'))) {
      return 'Já existe uma categoria com este nome para esta empresa. Informe um nome diferente.';
    }

    if (widget.definition.table == 'marca' && containsConstraint('marca_nome_unique')) {
      return 'Já existe uma marca com este nome para esta empresa. Informe um nome diferente.';
    }

    if (widget.definition.table == 'embalagemcompra' && containsConstraint('uk_embalagemcompra_embalagem')) {
      return 'Este item já tem uma embalagem igual (mesmo fornecedor, marca, unidade e tamanho).';
    }

    if (widget.definition.table == 'item' && containsConstraint('item_nome_unique')) {
      return 'Já existe um item com este nome para esta empresa. Informe um nome diferente.';
    }

    if (widget.definition.table == 'despesafixa' && containsConstraint('despesafixa_nome_unique')) {
      return 'Já existe uma despesa fixa com este nome para esta empresa. Informe um nome diferente.';
    }

    if (widget.definition.table == 'produto' && containsConstraint('produto_nome_unique')) {
      return 'Já existe um produto com este nome para esta empresa. Informe um nome diferente.';
    }

    if (widget.definition.table == 'kit' && containsConstraint('kit_nome_unique')) {
      return 'Já existe um kit com este nome para esta empresa. Informe um nome diferente.';
    }

    // Receita não usa o cadastro genérico hoje, mas se cair aqui, já fica amigável.
    if (widget.definition.table == 'receita' && containsConstraint('receita_nome_unique')) {
      return 'Já existe uma receita com este nome para esta empresa. Informe um nome diferente.';
    }

    if (widget.definition.table == 'tipoitem' && containsConstraint('tipoitem_nome_unique')) {
      return 'Já existe um tipo de item com este nome. Informe um nome diferente.';
    }

    if (widget.definition.table == 'cartaopagamento' && containsConstraint('uk_cartaopagamento_empresa_cartao')) {
      return 'Este cartão (mesmo tipo, bandeira, emissor e final) já está cadastrado.';
    }

    if (widget.definition.table == 'unidade' && containsConstraint('unidade_unidade_unique')) {
      return 'Já existe uma unidade com este nome. Informe um nome diferente.';
    }

    // Chave primária duplicada no insert: a sequência do id ficou atrás do maior id
    // (ex.: registros inseridos com id explícito). Não é dado repetido do usuário.
    if (!_isEdit && containsConstraint('_pkey')) {
      return 'Não foi possível gerar o código do novo registro (sequência de IDs do banco desatualizada). '
          'Avise o administrador para ressincronizar a sequência da tabela ${widget.definition.table}.';
    }

    // Generic duplicate-key fallback
    return 'Já existe um registro com essas informações (duplicado). Verifique os campos e tente novamente.';
  }

  int? _resolveEmpresaIdForAfterSave(Map<String, dynamic> data, AppSessionController session) {
    final raw = data['empresaid'];
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw);
    return session.empresaId;
  }

  Future<void> _syncTotalDespesasVariavel(int empresaId) async {
    // Regra: após criar/editar uma despesa variável, recalcular o total das despesas
    // variáveis ATIVAS da empresa e gravar em `totaldespesas.totaldespesavariavel`.
    // Capturado antes do await: o aviso aparece na tela da lista mesmo após o formulário fechar.
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await TotalDespesasService.recalcularDespesaVariavel(empresaId);
    } catch (e) {
      // Não bloqueia o salvamento do item, mas avisa o usuário.
      debugPrint('Failed to sync totaldespesas.totaldespesavariavel (empresaId=$empresaId): $e');
      _avisarFalhaRecalculo(messenger, 'despesas variáveis');
    }
  }

  Future<void> _syncTotalDespesasFixas(int empresaId) async {
    // Regra: após criar/editar uma despesa fixa, recalcular o total das despesas
    // fixas ATIVAS da empresa e gravar em `totaldespesas.totaldespesafixa`.
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await TotalDespesasService.recalcularDespesaFixa(empresaId);
    } catch (e) {
      debugPrint('Failed to sync totaldespesas.totaldespesafixa (empresaId=$empresaId): $e');
      _avisarFalhaRecalculo(messenger, 'despesas fixas');
    }
  }

  void _avisarFalhaRecalculo(ScaffoldMessengerState? messenger, String oQue) {
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          'A despesa foi salva, mas não foi possível atualizar o total de $oQue. '
          'Abra a lista novamente ou clique em Atualizar para recalcular.',
        ),
        behavior: SnackBarBehavior.floating,
        showCloseIcon: true,
        duration: const Duration(seconds: 8),
      ),
    );
  }

  /// Nome já confirmado como "cadastrar mesmo assim" (não pergunta de novo).
  String? _itemNomeConfirmado;

  /// Item novo: procura itens parecidos (nome ou apelido) e pergunta se é
  /// mesmo um item novo. Devolve true para seguir com o cadastro.
  Future<bool> _confirmarItemSemParecido() async {
    final nome = _ctrls['nome']?.text.trim() ?? '';
    if (nome.isEmpty || nome == _itemNomeConfirmado) return true;
    final achados = await ItemApelidoService.parecidos(context.read<AppSessionController>(), nome);
    if (achados.isEmpty || !mounted) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Já existe item parecido'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('"$nome" parece com:'),
            const SizedBox(height: AppSpacing.sm),
            for (final a in achados)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(a.apelido == null ? '• ${a.nome}' : '• ${a.nome} (apelido: ${a.apelido})', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            const SizedBox(height: AppSpacing.sm),
            const Text('Se for o mesmo item, use o que já existe e cadastre outra embalagem ou um apelido nele.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Cadastrar mesmo assim')),
        ],
      ),
    );
    if (ok == true) _itemNomeConfirmado = nome;
    return ok == true;
  }

  void _failSave(String message) {
    if (!mounted) return;
    debugPrint('GenericCadastroFormSheet: failSave => $message');
    // Only show the in-sheet error banner.
    // SnackBar here caused duplicate messages (banner + snackbar) and could
    // momentarily render an empty snackbar during quick consecutive errors.
    setState(() => _error = message.trim());
  }

  /// Cadastros com título feminino: "Nova Marca" em vez de "Novo Marca".
  static const _feminineKeyNames = {
    'receita',
    'marca',
    'unidade',
    'empresa',
    'compra',
    'uf',
    'categoria',
    'classificacaokit',
    'embalagemcompra',
  };

  /// Nome da entidade no singular para o título do formulário (o título da
  /// definição de ingrediente está no plural, pois também nomeia a lista).
  String get _entityTitle => widget.definition.keyName == 'ingrediente' ? 'Ingrediente' : widget.definition.title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final newPrefix = _feminineKeyNames.contains(widget.definition.keyName) ? 'Nova' : 'Novo';
    final title = _isEdit ? 'Editar $_entityTitle' : '$newPrefix $_entityTitle';
    // Aberto de dentro de outro formulário: borda e título em destaque.
    final parentLabel = widget.parentLabel;
    final isNested = parentLabel != null;
    final destaque = AppDestaque.cor(context);

    return Padding(
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, bottom: viewInsets.bottom + AppSpacing.md, top: AppSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          // Aninhado: fundo opaco um pouco mais claro, para se destacar do formulário de origem.
          color: isNested ? Color.alphaBlend(cs.surfaceContainerHighest.withValues(alpha: 0.30), cs.surface) : cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: isNested ? Border.all(color: destaque, width: 1.5) : Border.all(color: cs.outline.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isNested)
                // Trilha: de qual formulário este cadastro foi aberto.
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        parentLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 16, color: cs.onSurfaceVariant),
                  ],
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: isNested
                          ? AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge)
                          : Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  AjudaBotao(widget.definition.keyName),
                  IconButton(
                    tooltip: 'Fechar',
                    onPressed: _isSaving ? null : () => context.pop(false),
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              if (widget.subtitulo case final sub? when sub.trim().isNotEmpty)
                Text(
                  sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(color: destaque, fontWeight: FontWeight.w700),
                ),
              // Embalagem de compra: o que ela liga (evita confundir com o item).
              if (widget.definition.keyName == 'embalagemcompra')
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Ligue o item usado nas receitas à marca e ao tamanho que você compra.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              const SizedBox(height: AppSpacing.md),
              if (_pinnedField case final pinned?) ...[
                _buildPinnedFieldCard(context, pinned),
                const SizedBox(height: AppSpacing.md),
              ],
              Flexible(
                // Grupo de foco: o Tab percorre todos os campos (inclusive os que
                // estão abaixo da área visível) antes de ir para Cancelar/Salvar.
                child: FocusTraversalGroup(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        ..._buildFormChildren(context),
                        // Item comprado (edição): os três custos e a escolha do custo em uso.
                        if (_itemEmbalagensId case final itemId?)
                          ItemCustosSection(
                            key: ValueKey('custos-$_custosVersao'),
                            itemId: itemId,
                            onAplicado: () => _recarregarItemCustoOrigem(itemId),
                          ),
                        // Item (edição): apelidos (outros nomes, para busca e contra duplicados).
                        if (_isItem && _isEdit && widget.initialRow?['itemid'] is num)
                          ItemApelidosSection(itemId: (widget.initialRow!['itemid'] as num).toInt()),
                        // Item comprado (edição): embalagens de compra (fornecedor, marca, tamanho).
                        if (_itemEmbalagensId case final itemId?)
                          ItemEmbalagensSection(
                            itemId: itemId,
                            itemNome: widget.initialRow?['nome']?.toString().trim() ?? '',
                            // O preço da embalagem muda o custo do cadastro: recarrega os Custos.
                            onAlterada: () => setState(() => _custosVersao++),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: cs.error.withValues(alpha: 0.25)),
                  ),
                  child: Padding(
                    padding: AppSpacing.paddingMd,
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded, color: cs.onErrorContainer),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            _error!,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onErrorContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    // Aninhado: "Salvar e selecionar" precisa de mais espaço.
                    flex: isNested ? 2 : 1,
                    child: OutlinedButton(
                      onPressed: _isSaving ? null : () => context.pop(false),
                      child: Text('Cancelar', style: TextStyle(color: cs.primary)),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    flex: isNested ? 3 : 1,
                    child: FilledButton.icon(
                      onPressed: _isSaving ? null : _save,
                      icon: _isSaving
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary),
                            )
                          : Icon(Icons.save_rounded, color: cs.onPrimary),
                      label: Text(
                        _isSaving ? 'Salvando…' : (isNested && !_isEdit ? 'Salvar e selecionar' : 'Salvar'),
                        style: TextStyle(color: cs.onPrimary),
                      ),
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
