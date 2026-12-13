import 'dart:convert';
import 'dart:typed_data';

import 'package:bakepro/openai/openai_config.dart';
import 'package:xml/xml.dart';

/// Leitura do XML da NF-e (modelo 55) ou NFC-e (65): o arquivo que o
/// fornecedor manda por e-mail ou que se baixa na SEFAZ. São os dados
/// oficiais da nota, sem leitura de foto: emitente, número, data, itens
/// (com código de barras e desconto de cada item), total e pagamento.
class NfeXmlService {
  NfeXmlService._();

  /// O arquivo parece um XML de nota (tem infNFe)?
  static bool pareceXmlDeNota(Uint8List bytes) {
    final inicio = utf8.decode(bytes.length > 4000 ? bytes.sublist(0, 4000) : bytes, allowMalformed: true);
    return inicio.contains('<infNFe') || inicio.contains(':infNFe');
  }

  /// Lê o XML; lança Exception com a mensagem se não for uma NF-e válida.
  static ImportedCompraNota ler(Uint8List bytes) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      throw Exception('O arquivo não é um XML válido.');
    }
    final inf = _primeiro(doc.rootElement, 'infNFe');
    if (inf == null) throw Exception('O XML não é de uma NF-e (não achei "infNFe").');

    final ide = _primeiro(inf, 'ide');
    final emit = _primeiro(inf, 'emit');
    final total = _primeiro(_primeiro(inf, 'total'), 'ICMSTot');

    // Chave de acesso: atributo Id="NFe" + 44 dígitos.
    final chave = (inf.getAttribute('Id') ?? '').replaceAll(RegExp(r'\D'), '');

    final cnpj = _texto(emit, 'CNPJ')?.replaceAll(RegExp(r'\D'), '');
    final nome = _texto(emit, 'xFant') ?? _texto(emit, 'xNome');
    final nf = _texto(ide, 'nNF')?.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final data = DateTime.tryParse(_texto(ide, 'dhEmi') ?? _texto(ide, 'dEmi') ?? '');

    final itens = <ImportedCompraLine>[];
    for (final det in inf.findAllElements('det', namespaceUri: '*')) {
      final prod = _primeiro(det, 'prod');
      if (prod == null) continue;
      final qtd = _num(prod, 'qCom') ?? 0;
      final unit = _num(prod, 'vUnCom') ?? 0;
      final bruto = _num(prod, 'vProd') ?? qtd * unit;
      itens.add(ImportedCompraLine(
        descricao: _texto(prod, 'xProd') ?? '',
        quantidade: qtd,
        custoUnitario: unit,
        custoTotal: bruto,
        codigoBarras: _gtin(_texto(prod, 'cEAN')) ?? _gtin(_texto(prod, 'cEANTrib')),
        desconto: _num(prod, 'vDesc') ?? 0,
      ));
    }
    if (itens.isEmpty) throw Exception('O XML da nota não tem itens.');

    // Forma de pagamento (tPag): 01 dinheiro, 03 crédito, 04 débito, 17 PIX.
    // Boleto/duplicata (15) não tem equivalente na compra: fica para o usuário.
    String? forma;
    final tPag = _texto(_primeiro(inf, 'detPag'), 'tPag');
    forma = switch (tPag) {
      '01' => '4',
      '03' => '3',
      '04' => '2',
      '17' => '1',
      _ => null,
    };
    // Parcelas: duplicatas da cobrança (cobr/dup) ou parcelas do cartão.
    final dups = _primeiro(inf, 'cobr')?.findAllElements('dup', namespaceUri: '*').length ?? 0;

    return ImportedCompraNota(
      cnpj: (cnpj != null && cnpj.length == 14) ? cnpj : null,
      fornecedorNome: nome,
      numeroNf: nf,
      dataCompra: data == null ? null : DateTime(data.year, data.month, data.day),
      valorPago: _num(total, 'vNF'),
      formaPagamento: forma,
      qtdParcelas: forma == '3' && dups > 0 ? dups : null,
      itens: itens,
      chaveConferida: ImportedCompraNota.chaveAcessoValida(chave),
      chaveAcesso: ImportedCompraNota.chaveAcessoValida(chave) ? chave : null,
    );
  }

  static XmlElement? _primeiro(XmlElement? pai, String nome) =>
      pai?.findAllElements(nome, namespaceUri: '*').firstOrNull;

  static String? _texto(XmlElement? pai, String nome) {
    final t = pai?.findElements(nome, namespaceUri: '*').firstOrNull?.innerText.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  static num? _num(XmlElement? pai, String nome) => num.tryParse(_texto(pai, nome) ?? '');

  /// cEAN vem "SEM GTIN" quando o produto não tem código de barras.
  static String? _gtin(String? v) {
    final d = (v ?? '').replaceAll(RegExp(r'\D'), '');
    return (d.length == 8 || d.length >= 12) ? d : null;
  }
}
