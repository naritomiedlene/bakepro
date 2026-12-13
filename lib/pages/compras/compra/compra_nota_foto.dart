
import 'package:bakepro/openai/openai_config.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:bakepro/utils/web_file_input.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

/// Resultado da leitura da nota para criar a compra: valores iniciais do
/// formulário da compra e os itens, que vão para a importação depois de salvar.
class CompraNotaLida {
  const CompraNotaLida({required this.prefill, required this.itens});

  final Map<String, dynamic> prefill;
  final List<ImportedCompraLine> itens;
}

/// Compra nova a partir da foto da nota: escolhe a foto, lê o cabeçalho e os
/// itens, acha (ou oferece cadastrar) o fornecedor pelo CNPJ e devolve os
/// valores para o formulário. Null se o usuário desistiu ou a leitura falhou
/// (o motivo aparece numa mensagem).
Future<CompraNotaLida?> lerNotaParaNovaCompra(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  if (OpenAiConfig.endpoint.isEmpty) {
    messenger.showSnackBar(const SnackBar(
      content: Text('A leitura por foto não está configurada neste app (falta a chave do OpenAI).'),
    ));
    return null;
  }

  final camera = await _escolherOrigem(context);
  if (camera == null || !context.mounted) return null;

  Uint8List? bytes;
  try {
    bytes = await _escolherFoto(camera: camera);
  } catch (e) {
    debugPrint('Escolher foto da nota falhou: $e');
  }
  if (bytes == null || bytes.isEmpty || !context.mounted) return null;

  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const _LendoNotaDialog(),
  );
  ImportedCompraNota nota;
  try {
    nota = await OpenAiConfig.extractCompraNota(imageBytes: bytes);
  } catch (e) {
    debugPrint('Ler nota falhou: $e');
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text(kDebugMode ? 'Não consegui ler a nota.\n$e' : 'Não consegui ler a nota. Tente uma foto mais nítida.')));
    return null;
  }
  navigator.pop();
  if (!context.mounted) return null;

  if (nota.itens.isEmpty && nota.numeroNf == null && nota.valorPago == null) {
    messenger.showSnackBar(const SnackBar(content: Text('Não encontrei uma nota na foto. Tente uma foto mais nítida, com a nota inteira.')));
    return null;
  }

  final fornecedorId = await _fornecedorDaNota(context, nota);
  if (!context.mounted) return null;

  final prefill = <String, dynamic>{};
  if (fornecedorId != null) prefill['fornecedorid'] = fornecedorId;
  if (nota.numeroNf != null) prefill['numeronf'] = nota.numeroNf;
  final data = nota.dataCompra;
  if (data != null) {
    final br = _dataBr(data);
    prefill['datacompra'] = br;
    // No crédito a data da 1ª parcela vem do cartão escolhido no formulário.
    if (nota.formaPagamento != '3') prefill['datapagamento'] = br;
  }
  if (nota.valorPago != null) prefill['valorcompra'] = _moedaBr(nota.valorPago!);
  if (nota.formaPagamento != null) prefill['formapagamento'] = nota.formaPagamento;
  if (nota.formaPagamento == '3' && nota.qtdParcelas != null) prefill['qtdparcelas'] = nota.qtdParcelas.toString();

  return CompraNotaLida(prefill: prefill, itens: nota.itens);
}

/// true = câmera, false = galeria, null = desistiu.
Future<bool?> _escolherOrigem(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    builder: (context) {
      final t = Theme.of(context).textTheme;
      return Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nova compra pela nota', style: t.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Tire ou escolha uma foto da nota inteira. O fornecedor, o número, a data, o valor e o pagamento '
              'vêm preenchidos; confira e salve. Depois os itens da nota abrem para o De/Para.',
              style: t.bodySmall,
            ),
            const SizedBox(height: AppSpacing.md),
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Câmera'),
              onTap: () => Navigator.of(context).pop(true),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Galeria'),
              onTap: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      );
    },
  );
}

Future<Uint8List?> _escolherFoto({required bool camera}) async {
  if (webFileInputAvailable) {
    final file = await pickWebFileBytes(accept: 'image/*', captureFromCamera: camera);
    return file?.bytes;
  }
  final picked = await ImagePicker().pickImage(source: camera ? ImageSource.camera : ImageSource.gallery, imageQuality: 85);
  return picked == null ? null : await picked.readAsBytes();
}

/// Fornecedor da empresa com o CNPJ da nota. Se não houver, oferece
/// cadastrar (formulário já preenchido com nome e CNPJ).
Future<int?> _fornecedorDaNota(BuildContext context, ImportedCompraNota nota) async {
  final cnpj = nota.cnpj;
  if (cnpj == null) return null;
  final session = context.read<AppSessionController>();
  final messenger = ScaffoldMessenger.of(context);
  var rows = <Map<String, dynamic>>[];
  try {
    var query = SupabaseConfig.client.from('fornecedor').select('fornecedorid, cnpj, cpf, nomefantasia, razaosocial, status');
    final empresaId = session.empresaId;
    if (empresaId != null) query = query.eq('empresaid', empresaId);
    rows = List<Map<String, dynamic>>.from(await query);
    for (final r in rows) {
      final doc = (r['cnpj'] ?? '').toString().replaceAll(RegExp(r'\D'), '');
      if (doc == cnpj) return (r['fornecedorid'] as num?)?.toInt();
    }
  } catch (e) {
    debugPrint('Buscar fornecedor pelo CNPJ falhou: $e');
    return null;
  }
  if (!context.mounted) return null;

  final nome = nota.fornecedorNome ?? 'Fornecedor da nota';

  // Fornecedores sem CNPJ com nome parecido: pergunta se é um deles e, se for,
  // grava o CNPJ da nota nele (a próxima nota já é reconhecida pelo CNPJ).
  final parecidos = fornecedoresParecidos(nome, rows.where((r) => (r['cnpj'] ?? '').toString().replaceAll(RegExp(r'\D'), '').isEmpty));
  if (parecidos.isNotEmpty) {
    final escolhido = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _FornecedorParecidoDialog(nome: nome, cnpj: _cnpjFmt(cnpj), opcoes: parecidos),
    );
    if (!context.mounted) return null;
    if (escolhido != null) {
      final id = (escolhido['fornecedorid'] as num?)?.toInt();
      if (id == null) return null;
      try {
        await SupabaseConfig.client.from('fornecedor').update({
          'cnpj': cnpj,
          // Sem CPF/CNPJ até agora: passa a ser pessoa jurídica.
          if ((escolhido['cpf'] ?? '').toString().trim().isEmpty) 'tipodocumento': 'J',
          if ((escolhido['razaosocial'] ?? '').toString().trim().isEmpty && nota.fornecedorNome != null) 'razaosocial': nota.fornecedorNome,
        }).eq('fornecedorid', id);
        messenger.showSnackBar(SnackBar(content: Text('CNPJ gravado em ${escolhido['nomefantasia']}.')));
      } catch (e) {
        debugPrint('Gravar CNPJ no fornecedor falhou: $e');
        messenger.showSnackBar(const SnackBar(content: Text('Fornecedor escolhido, mas não consegui gravar o CNPJ nele.')));
      }
      return id;
    }
  }
  final cadastrar = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Fornecedor não cadastrado'),
      content: Text('$nome\nCNPJ ${_cnpjFmt(cnpj)}\n\nQuer cadastrá-lo agora? Os dados da nota já vêm preenchidos.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Escolher depois')),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Cadastrar')),
      ],
    ),
  );
  if (cadastrar != true || !context.mounted) return null;

  final def = Cadastros.byKey('fornecedor');
  if (def == null) return null;
  // Campos que a Configuração esconde não são gravados pelo formulário: vão
  // como valores fixos, para o CNPJ reconhecer o fornecedor na próxima nota.
  final empresaId = session.empresaId;
  final mostraCnpj = await ConfiguracaoService.lerBool(empresaId, ConfiguracaoService.fornecedorCnpjObrigatorio);
  final mostraRazao = await ConfiguracaoService.lerBool(empresaId, ConfiguracaoService.fornecedorRazaoSocialObrigatoria);
  if (!context.mounted) return null;
  final prefill = <String, dynamic>{'tipodocumento': 'J', 'nomefantasia': nome};
  final fixos = <String, dynamic>{};
  (mostraCnpj ? prefill : fixos)['cnpj'] = cnpj;
  (mostraRazao ? prefill : fixos)['razaosocial'] = nome;
  if (mostraCnpj) prefill['cnpj'] = _cnpjFmt(cnpj);

  final res = await showModalBottomSheet<dynamic>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) => GenericCadastroFormSheet(
      definition: def,
      prefillValues: prefill,
      forcedValues: fixos.isEmpty ? null : fixos,
    ),
  );
  if (res is Map) return (res['fornecedorid'] as num?)?.toInt();
  return null;
}

/// Palavras que não identificam a empresa (forma jurídica, ramo genérico).
const _palavrasGenericas = {
  'ltda', 'ltd', 'me', 'epp', 'eireli', 'sa', 'cia', 'com', 'comercio', 'comercial', 'industria', 'ind',
  'de', 'da', 'do', 'das', 'dos', 'e', 'generos', 'alimenticios', 'alimentos', 'produtos', 'prod',
  'distribuidora', 'distribuicao', 'servicos', 'loja', 'lojas', 'mercado', 'supermercado', 'supermercados',
  'atacado', 'varejo', 'brasil', 'importacao', 'exportacao', 'grupo', 'filial', 'matriz',
};

Set<String> _palavras(String texto) => semAcentoMinusculo(texto)
    .split(RegExp(r'[^a-z0-9]+'))
    .where((p) => p.length >= 3 && !_palavrasGenericas.contains(p))
    .toSet();

/// Fornecedores cujo nome fantasia ou razão social se parece com [nome] lido
/// na nota (palavras em comum, ignorando forma jurídica e ramo), do mais
/// parecido para o menos; no máximo 3.
List<Map<String, dynamic>> fornecedoresParecidos(String nome, Iterable<Map<String, dynamic>> fornecedores) {
  final daNota = _palavras(nome);
  if (daNota.isEmpty) return const [];
  bool bate(String a, String b) => a == b || (a.length >= 4 && b.length >= 4 && (a.startsWith(b) || b.startsWith(a)));

  final pontuados = <(double, Map<String, dynamic>)>[];
  for (final f in fornecedores) {
    double melhor = 0;
    for (final campo in [f['nomefantasia'], f['razaosocial']]) {
      final doCadastro = _palavras((campo ?? '').toString());
      if (doCadastro.isEmpty) continue;
      final comuns = doCadastro.where((p) => daNota.any((n) => bate(p, n))).length;
      final nota = comuns / doCadastro.length;
      if (nota > melhor) melhor = nota;
    }
    if (melhor >= 0.5) pontuados.add((melhor, f));
  }
  pontuados.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final p in pontuados.take(3)) p.$2];
}

class _FornecedorParecidoDialog extends StatefulWidget {
  const _FornecedorParecidoDialog({required this.nome, required this.cnpj, required this.opcoes});

  final String nome;
  final String cnpj;
  final List<Map<String, dynamic>> opcoes;

  @override
  State<_FornecedorParecidoDialog> createState() => _FornecedorParecidoDialogState();
}

class _FornecedorParecidoDialogState extends State<_FornecedorParecidoDialog> {
  late Map<String, dynamic> _escolhido = widget.opcoes.first;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('É um fornecedor do cadastro?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Na nota: ${widget.nome}\nCNPJ ${widget.cnpj}', style: t.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            Text('Estes fornecedores do cadastro não têm CNPJ e têm nome parecido:', style: t.bodySmall),
            RadioGroup<Map<String, dynamic>>(
              groupValue: _escolhido,
              onChanged: (v) => setState(() => _escolhido = v ?? _escolhido),
              child: Column(
                children: [
                  for (final f in widget.opcoes)
                    RadioListTile<Map<String, dynamic>>(
                      value: f,
                      contentPadding: EdgeInsets.zero,
                      title: Text((f['nomefantasia'] ?? '').toString()),
                      subtitle: (f['razaosocial'] ?? '').toString().trim().isEmpty ? null : Text(f['razaosocial'].toString()),
                    ),
                ],
              ),
            ),
            Text('Ao confirmar, o CNPJ da nota é gravado no fornecedor escolhido.', style: t.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Não é nenhum')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_escolhido), child: const Text('É este')),
      ],
    );
  }
}

String _dataBr(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String _cnpjFmt(String d) =>
    d.length == 14 ? '${d.substring(0, 2)}.${d.substring(2, 5)}.${d.substring(5, 8)}/${d.substring(8, 12)}-${d.substring(12)}' : d;

String _moedaBr(num v) {
  final parts = v.toStringAsFixed(2).split('.');
  final inteiro = parts.first;
  final sb = StringBuffer();
  for (int i = 0; i < inteiro.length; i += 1) {
    sb.write(inteiro[i]);
    final restante = inteiro.length - i - 1;
    if (restante > 0 && restante % 3 == 0) sb.write('.');
  }
  return '${sb.toString()},${parts.last}';
}

class _LendoNotaDialog extends StatelessWidget {
  const _LendoNotaDialog();

  @override
  Widget build(BuildContext context) {
    return const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            SizedBox(width: AppSpacing.md),
            Expanded(child: Text('Lendo a nota...')),
          ],
        ),
      ),
    );
  }
}
