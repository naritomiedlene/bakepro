
import 'package:bakepro/openai/openai_config.dart';
import 'package:bakepro/services/nfce_qrcode_service.dart';
import 'package:bakepro/services/nfe_xml_service.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:bakepro/utils/web_file_input.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

/// Resultado da leitura da nota para criar a compra: valores iniciais do
/// formulário da compra e os itens, que vão para a importação depois de salvar.
class CompraNotaLida {
  const CompraNotaLida({required this.prefill, required this.itens, this.urlSefaz, this.origem});

  /// Como a nota foi lida (XML, foto pela IA, QR Code), para mostrar na importação.
  final String? origem;

  final Map<String, dynamic> prefill;
  final List<ImportedCompraLine> itens;

  /// Página da nota na SEFAZ, para conferir os itens.
  final String? urlSefaz;
}

/// Compra nova a partir da foto da nota: escolhe a foto, lê o cabeçalho e os
/// itens, acha (ou oferece cadastrar) o fornecedor pelo CNPJ e devolve os
/// valores para o formulário. Null se o usuário desistiu ou a leitura falhou
/// (o motivo aparece numa mensagem).
Future<CompraNotaLida?> lerNotaParaNovaCompra(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);

  final origem = await _escolherOrigem(context);
  if (origem == null || !context.mounted) return null;

  final pelaXml = origem == _Origem.xml;
  Uint8List? xml;
  var fotos = <Uint8List>[];
  try {
    if (pelaXml) {
      xml = await _escolherXml();
    } else {
      fotos = origem == _Origem.camera ? await tirarFotosDaNota(context) : await escolherFotosDaNotaNaGaleria();
    }
  } catch (e) {
    debugPrint('Escolher arquivo da nota falhou: $e');
  }
  if (!context.mounted) return null;
  if (pelaXml ? (xml == null || xml.isEmpty) : fotos.isEmpty) return null;
  if (!pelaXml) {
    final problema = problemaNasFotosDaNota(fotos);
    if (problema != null) {
      messenger.showSnackBar(SnackBar(content: Text(problema)));
      return null;
    }
  }

  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const _LendoNotaDialog(),
  );
  ImportedCompraNota nota;
  NotaLidaDaImagem lida;
  try {
    lida = pelaXml ? NotaLidaDaImagem(NfeXmlService.ler(xml!)) : await NfceQrCodeService.lerNotaDasImagens(fotos);
    nota = lida.nota;
  } catch (e) {
    debugPrint('Ler nota falhou: $e');
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text('Não consegui ler a nota. ${e.toString().replaceFirst('Exception: ', '')}')));
    return null;
  }
  navigator.pop();
  debugPrint('Nota lida: cnpj=${nota.cnpj} emitente=${nota.fornecedorNome} nf=${nota.numeroNf} '
      'data=${nota.dataCompra} valor=${nota.valorPago} pagamento=${nota.formaPagamento} parcelas=${nota.qtdParcelas} itens=${nota.itens.length}');
  if (!context.mounted) return null;

  if (nota.itens.isEmpty && nota.numeroNf == null && nota.valorPago == null) {
    messenger.showSnackBar(SnackBar(
      content: Text(pelaXml ? 'Não encontrei os dados da nota no XML.' : 'Não encontrei uma nota na foto. Tente uma foto mais nítida, com a nota inteira.'),
    ));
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

  // Conta o que a leitura não trouxe, para o usuário completar no formulário.
  final faltou = <String>[
    if (data == null) 'a data da compra${nota.formaPagamento == '3' ? ' (a 1ª parcela é calculada assim que você informar a data)' : ''}',
    if (nota.numeroNf == null) 'o número da nota',
    if (nota.valorPago == null) 'o valor pago',
    if (nota.formaPagamento == null) 'a forma de pagamento',
    if (nota.formaPagamento == '3' && nota.qtdParcelas == null) 'o número de parcelas (a nota fiscal não informa)',
  ];
  if (faltou.isNotEmpty && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        shape: _bordaJanela(context),
        title: const Text('Confira a nota'),
        content: Text(
          'Falta informar:\n${faltou.map((f) => '• $f').join('\n')}\n\n'
          '${pelaXml ? 'Preencha no formulário. Os dados vieram do XML da nota.' : 'Preencha no formulário. A leitura pela foto pode ter erros: na importação dos itens, o botão "Ver na SEFAZ" abre a nota oficial para você conferir.'}',
        ),
        actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Entendi'))],
      ),
    );
    if (!context.mounted) return null;
  }

  final origemTexto = pelaXml ? 'XML da NF-e' : (fotos.length > 1 ? '${lida.origem} · ${fotos.length} fotos' : lida.origem);
  return CompraNotaLida(prefill: prefill, itens: nota.itens, urlSefaz: lida.urlSefaz, origem: origemTexto);
}

enum _Origem { camera, galeria, xml }

/// De onde vem a nota (null = desistiu).
Future<_Origem?> _escolherOrigem(BuildContext context) {
  return showModalBottomSheet<_Origem>(
    context: context,
    useSafeArea: true,
    // Altura pelo conteúdo (no celular passa da metade da tela) e rolagem se faltar espaço.
    isScrollControlled: true,
    shape: _bordaJanela(context, soTopo: true),
    builder: (context) {
      final t = Theme.of(context).textTheme;
      return SingleChildScrollView(
        padding: AppSpacing.paddingLg,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nova compra pela nota', style: t.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Tire ou escolha uma foto da nota inteira (nota grande: uma foto de cada parte), ou carregue o XML da NF-e. '
              'O fornecedor, o número, a data, o valor e o pagamento vêm preenchidos; confira e salve. '
              'Depois os itens da nota abrem para o De/Para.',
              style: t.bodySmall,
            ),
            const SizedBox(height: AppSpacing.md),
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Câmera'),
              subtitle: const Text('Nota grande: tire uma foto de cada parte, do topo ao rodapé'),
              onTap: () => Navigator.of(context).pop(_Origem.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Galeria'),
              subtitle: const Text('Imagens JPG, PNG ou WEBP. Nota grande: escolha várias fotos, até $maxFotosDaNota'),
              onTap: () => Navigator.of(context).pop(_Origem.galeria),
            ),
            ListTile(
              leading: const Icon(Icons.code_rounded),
              title: const Text('Arquivo XML da NF-e'),
              subtitle: const Text('O XML que o fornecedor manda por e-mail: dados exatos, sem leitura de foto'),
              onTap: () => Navigator.of(context).pop(_Origem.xml),
            ),

          ],
        ),
      );
    },
  );
}

Future<Uint8List?> _escolherXml() async {
  if (webFileInputAvailable) {
    final file = await pickWebFileBytes(accept: '.xml,text/xml,application/xml');
    return file?.bytes;
  }
  final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xml'], withData: true);
  return res?.files.firstOrNull?.bytes;
}

/// Fotos de uma nota só (nota grande fotografada em partes).
const maxFotosDaNota = 6;

/// Tipos que a leitura aceita (a IA não lê HEIC).
const _acceptImagens = '.jpg,.jpeg,.png,.webp,image/jpeg,image/png,image/webp';

/// Motivo para não ler as fotos escolhidas (formato que a IA não lê, ou
/// fotos demais), ou null se estão boas.
String? problemaNasFotosDaNota(List<Uint8List> fotos) {
  final recusadas = fotos.where((f) => !_imagemAceita(f)).length;
  if (recusadas > 0) {
    return '${recusadas == 1 ? 'Uma foto não está' : '$recusadas fotos não estão'} em JPG, PNG ou WEBP '
        '(ex.: HEIC do iPhone). Exporte como JPG e tente de novo.';
  }
  if (fotos.length > maxFotosDaNota) {
    return 'Escolha no máximo $maxFotosDaNota fotos da nota (você escolheu ${fotos.length}).';
  }
  return null;
}

/// JPG, PNG ou WEBP, pelo começo do arquivo.
bool _imagemAceita(Uint8List b) {
  if (b.length < 12) return false;
  final jpg = b[0] == 0xFF && b[1] == 0xD8;
  final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
  final webp = b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50;
  return jpg || png || webp;
}

/// Galeria: uma ou várias fotos da mesma nota. No navegador vão na ordem do
/// nome do arquivo (o celular nomeia pela hora, ou seja, na ordem em que
/// foram tiradas); no app, na ordem em que foram marcadas.
Future<List<Uint8List>> escolherFotosDaNotaNaGaleria() async {
  if (webFileInputAvailable) {
    final files = await pickWebFilesBytes(accept: _acceptImagens, multiple: true);
    final ordenados = [...files]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [for (final f in ordenados) f.bytes];
  }
  final picked = await ImagePicker().pickMultiImage(imageQuality: 85);
  return [for (final p in picked) await p.readAsBytes()];
}

Future<Uint8List?> _tirarFoto() async {
  if (webFileInputAvailable) {
    final file = await pickWebFileBytes(accept: 'image/*', captureFromCamera: true);
    return file?.bytes;
  }
  final picked = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85);
  return picked == null ? null : await picked.readAsBytes();
}

/// Câmera: tira a foto e pergunta se a nota tem mais partes, até o usuário
/// terminar (ou chegar ao limite). Desistir da câmera numa parte seguinte
/// lê só as fotos já tiradas.
Future<List<Uint8List>> tirarFotosDaNota(BuildContext context) async {
  final fotos = <Uint8List>[];
  while (fotos.length < maxFotosDaNota) {
    final foto = await _tirarFoto();
    if (foto == null || foto.isEmpty) break;
    fotos.add(foto);
    if (fotos.length >= maxFotosDaNota || !context.mounted) break;
    final mais = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: _bordaJanela(context),
        title: Text(fotos.length == 1 ? 'Foto tirada' : '${fotos.length} fotos tiradas'),
        content: const Text('A nota tem mais partes? Tire a próxima continuando de onde esta parou '
            '(pode repetir um pedaço da anterior, a leitura junta as partes).'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Tirar mais uma parte')),
          FilledButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Ler a nota')),
        ],
      ),
    );
    if (mais != true) break;
  }
  return fotos;
}

/// Fornecedor da empresa com o CNPJ da nota. Se não houver, oferece
/// cadastrar (formulário já preenchido com nome e CNPJ).
Future<int?> _fornecedorDaNota(BuildContext context, ImportedCompraNota nota) async {
  final cnpj = nota.cnpj;
  if (cnpj == null && nota.fornecedorNome == null) return null;
  final session = context.read<AppSessionController>();
  final messenger = ScaffoldMessenger.of(context);
  var rows = <Map<String, dynamic>>[];
  try {
    var query = SupabaseConfig.client.from('fornecedor').select('fornecedorid, cnpj, cpf, nomefantasia, razaosocial, status');
    final empresaId = session.empresaId;
    if (empresaId != null) query = query.eq('empresaid', empresaId);
    rows = List<Map<String, dynamic>>.from(await query);
    if (cnpj != null) {
      for (final r in rows) {
        if (_digitos(r['cnpj']) == cnpj) return (r['fornecedorid'] as num?)?.toInt();
      }
    }
  } catch (e) {
    debugPrint('Buscar fornecedor pelo CNPJ falhou: $e');
    return null;
  }
  if (!context.mounted) return null;

  final nome = nota.fornecedorNome ?? 'Fornecedor da nota';

  // Sem CNPJ igual: fornecedores com CNPJ quase igual (leitura com um ou dois
  // dígitos errados, ou outra filial da mesma empresa) e com nome parecido.
  // Pergunta se é um deles; se o escolhido não tem CNPJ, grava o da nota.
  final parecidos = <Map<String, dynamic>>[
    if (cnpj != null) ...rows.where((r) => _cnpjProximo(_digitos(r['cnpj']), cnpj)),
  ];
  for (final r in fornecedoresParecidos(nome, rows)) {
    if (!parecidos.any((p) => p['fornecedorid'] == r['fornecedorid'])) parecidos.add(r);
  }
  if (parecidos.isNotEmpty) {
    final escolhido = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _FornecedorParecidoDialog(
        nome: nome,
        cnpj: cnpj == null ? null : _cnpjFmt(cnpj),
        opcoes: parecidos.take(4).toList(),
      ),
    );
    if (!context.mounted) return null;
    if (escolhido != null) {
      final id = (escolhido['fornecedorid'] as num?)?.toInt();
      if (id == null) return null;
      if (cnpj == null || _digitos(escolhido['cnpj']).isNotEmpty) return id;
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
  // Sem CNPJ lido não há como cadastrar pela nota: escolhe no formulário.
  if (cnpj == null || !context.mounted) return null;
  final cadastrar = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      shape: _bordaJanela(context),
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
/// Distância de edição até 1 (inclui duas letras vizinhas trocadas).
bool _quaseIgual(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  if (a.length == b.length) {
    final dif = <int>[for (var i = 0; i < a.length; i += 1) if (a[i] != b[i]) i];
    if (dif.length <= 1) return true;
    return dif.length == 2 && dif[1] == dif[0] + 1 && a[dif[0]] == b[dif[1]] && a[dif[1]] == b[dif[0]];
  }
  final (curta, longa) = a.length < b.length ? (a, b) : (b, a);
  var i = 0;
  while (i < curta.length && curta[i] == longa[i]) {
    i += 1;
  }
  return curta.substring(i) == longa.substring(i + 1);
}

List<Map<String, dynamic>> fornecedoresParecidos(String nome, Iterable<Map<String, dynamic>> fornecedores) {
  final daNota = _palavras(nome);
  if (daNota.isEmpty) return const [];
  bool bate(String a, String b) =>
      a == b ||
      (a.length >= 4 && b.length >= 4 && (a.startsWith(b) || b.startsWith(a))) ||
      // Palavra longa com uma letra errada ou duas trocadas (LUIZA/LUZIA, leitura da foto).
      (a.length >= 5 && b.length >= 5 && _quaseIgual(a, b));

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
  final String? cnpj;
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
      shape: _bordaJanela(context),
      title: const Text('É um fornecedor do cadastro?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Na nota: ${widget.nome}${widget.cnpj == null ? '' : '\nCNPJ ${widget.cnpj}'}', style: t.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            Text('Estes fornecedores do cadastro parecem ser o da nota:', style: t.bodySmall),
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
                      subtitle: Text(
                        [
                          if ((f['razaosocial'] ?? '').toString().trim().isNotEmpty) f['razaosocial'].toString(),
                          _digitos(f['cnpj']).isEmpty ? 'sem CNPJ' : 'CNPJ ${_cnpjFmt(_digitos(f['cnpj']))}',
                        ].join('\n'),
                      ),
                    ),
                ],
              ),
            ),
            if (widget.cnpj != null) Text('Se o escolhido não tiver CNPJ, o da nota é gravado nele.', style: t.bodySmall),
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

/// Borda padrão das janelas do app (a mesma do tema dos diálogos).
ShapeBorder _bordaJanela(BuildContext context, {bool soTopo = false}) => RoundedRectangleBorder(
      borderRadius: soTopo ? const BorderRadius.vertical(top: Radius.circular(AppRadius.xl)) : BorderRadius.circular(AppRadius.xl),
      side: BorderSide(color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.45)),
    );

String _digitos(Object? v) => (v ?? '').toString().replaceAll(RegExp(r'\D'), '');

/// CNPJ do cadastro que provavelmente é o da nota: mesma raiz (8 primeiros
/// dígitos = mesma empresa, outra filial) ou até 2 dígitos diferentes (leitura).
bool _cnpjProximo(String doCadastro, String daNota) {
  if (doCadastro.length != 14 || daNota.length != 14) return false;
  if (doCadastro.substring(0, 8) == daNota.substring(0, 8)) return true;
  var diferentes = 0;
  for (var i = 0; i < 14; i += 1) {
    if (doCadastro[i] != daNota[i]) diferentes += 1;
  }
  return diferentes <= 2;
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
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: _bordaJanela(context),
        content: const Row(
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

/// Digitação da chave de acesso: aceita espaços (a nota imprime em blocos de
/// 4) e só libera quando os 44 dígitos conferem pelo dígito verificador.
/// Pede a chave de acesso (44 números da nota); null se desistiu.
Future<String?> pedirChaveAcesso(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _ChaveAcessoDialog(), useRootNavigator: false);

class _ChaveAcessoDialog extends StatefulWidget {
  const _ChaveAcessoDialog();

  @override
  State<_ChaveAcessoDialog> createState() => _ChaveAcessoDialogState();
}

class _ChaveAcessoDialogState extends State<_ChaveAcessoDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String get _digitos => _digitos44(_ctrl.text);

  static String _digitos44(String s) => s.replaceAll(RegExp(r'\D'), '');

  @override
  Widget build(BuildContext context) {
    final d = _digitos;
    final valida = ImportedCompraNota.chaveAcessoValida(d);
    String? erro;
    if (d.length > 44) {
      erro = 'A chave tem 44 números (você digitou ${d.length}).';
    } else if (d.length == 44 && !valida) {
      erro = 'A chave não confere. Confira os números digitados.';
    }
    return AlertDialog(
      shape: _bordaJanela(context),
      title: const Text('Chave de acesso da nota'),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLines: 2,
          minLines: 1,
          decoration: InputDecoration(
            labelText: 'Chave de acesso (44 números)',
            hintText: '3526 1208 9911 8200 0111 ...',
            helperText: '${d.length > 44 ? 44 : d.length}/44',
            errorText: erro,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (valida) Navigator.of(context).pop(d);
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton(onPressed: valida ? () => Navigator.of(context).pop(d) : null, child: const Text('Abrir na SEFAZ')),
      ],
    );
  }
}
