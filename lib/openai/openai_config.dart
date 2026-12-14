import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// OpenAI proxy configuration + helpers.
///
/// IMPORTANT (Dreamflow): values are injected at runtime via environment.
class OpenAiConfig {
  static const apiKey = String.fromEnvironment('OPENAI_PROXY_API_KEY');
  static const endpoint = String.fromEnvironment('OPENAI_PROXY_ENDPOINT');

  static Uri get _uri => Uri.parse(endpoint);

  static Map<String, String> get _headers => {
    'Content-Type': 'application/json; charset=utf-8',
    if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
  };

  /// Parses a purchase/invoice image or a plain-text (CSV/TXT) representation
  /// and returns a normalized list of items.
  ///
  /// Output fields per item:
  /// - descricao
  /// - quantidade
  /// - custo_unitario
  /// - custo_total
  static Future<List<ImportedCompraLine>> extractCompraItems({
    Uint8List? imageBytes,
    String? textContent,
  }) async {
    final nota = await extractCompraNota(imageBytes: imageBytes, textContent: textContent);
    return nota.itens;
  }

  /// Lê a nota inteira: o cabeçalho (emitente, número, data, valor pago e
  /// pagamento) e os itens. Campos que a IA não achar ficam nulos.
  ///
  /// [imagensBytes]: nota grande fotografada em partes (topo, meio, rodapé),
  /// na ordem; vão todas na mesma leitura, como uma nota só.
  static Future<ImportedCompraNota> extractCompraNota({
    Uint8List? imageBytes,
    List<Uint8List>? imagensBytes,
    String? textContent,
  }) async {
    final imagens = <Uint8List>[
      if (imageBytes != null && imageBytes.isNotEmpty) imageBytes,
      ...?imagensBytes?.where((b) => b.isNotEmpty),
    ];
    if (imagens.isEmpty && (textContent == null || textContent.trim().isEmpty)) {
      throw Exception('Arquivo inválido: sem conteúdo para ler.');
    }
    if (endpoint.isEmpty) {
      throw Exception('OPENAI_PROXY_ENDPOINT não configurado.');
    }

    final sys = {
      'role': 'system',
      'content':
          'Você é um extrator de notas fiscais/compras. Responda SOMENTE com um JSON válido (objeto) no formato {"cabecalho": {...}, "items": [...]}.'
    };

    final content = <Map<String, dynamic>>[
      {
        'type': 'text',
        'text':
            'Leia o cupom/nota fiscal e gere JSON exatamente neste formato (os valores abaixo são só tipos, não copie):\n\n'
            '{\n  "cabecalho": {"cnpj_emitente": <texto só dígitos ou null>, "nome_emitente": <texto ou null>, "numero_nf": <texto só dígitos ou null>, "data_emissao": <"AAAA-MM-DD" ou null>, "valor_pago": <número ou null>, "forma_pagamento": <"credito"|"debito"|"pix"|"dinheiro"|null>, "parcelas": <inteiro ou null>, "chave_acesso": <texto com os 44 dígitos ou null>, "qtd_total_itens": <inteiro ou null>},\n'
            '  "items": [{"numero_item": <inteiro: o número impresso do item, ex.: 1, 2, 3; null se a nota não numera os itens>, "descricao": <texto>, "quantidade": <número>, "custo_unitario": <número>, "custo_total": <número>, "codigo_barras": <texto só dígitos ou null>, "desconto": <número>}]\n}\n\n'
            'Como ler a tabela de itens de um cupom (NFC-e):\n'
            '- Cada item costuma ocupar 1 ou 2 linhas: número do item, CÓDIGO (o EAN/GTIN, 8 a 14 dígitos), DESCRIÇÃO, depois QTD, UN, VL UNIT e VL TOTAL.\n'
            '- "descricao": copie o texto da descrição EXATAMENTE como impresso, caractere por caractere (inclusive números, %, pesos como 2.01KG, códigos internos). Não junte nem resuma pedaços; não inclua o código de barras nem os valores.\n'
            '- "codigo_barras": copie os dígitos da coluna CÓDIGO daquele item, exatamente. Se não estiver legível com certeza, use null. NUNCA invente ou complete dígitos.\n'
            '- "quantidade", "custo_unitario" e "custo_total": das colunas QTD, VL UNIT e VL TOTAL da mesma linha do item. Confira: quantidade × custo_unitario deve dar custo_total.\n'
            '- "desconto": linhas como "Desconto Item:002 -10,00" ou "Desc." abaixo de um item são desconto daquele item (valor positivo, ex.: 10.00); 0 se não houver. Linha de desconto não é item.\n'
            '- "custo_total" é o total da linha ANTES do desconto.\n'
            '- Cada item da nota vira UM item no JSON. Se a nota numera os itens (001, 002, 003...), copie o número em "numero_item" e nunca liste o mesmo número duas vezes; se não numera, use null. Em qualquer caso, produtos iguais em linhas diferentes (o mesmo produto comprado duas vezes) são itens SEPARADOS: inclua cada linha.\n'
            '- Se a nota informa a quantidade de itens ("Qtd. total de itens"), devolva em "qtd_total_itens" e a lista deve ter essa quantidade; se não informa, use null.\n'
            '- Inclua TODOS os itens da nota, na ordem. Não crie item para total, subtotal, troco, forma de pagamento, tributos ou mensagens.\n'
            '- Números em reais com ponto decimal no JSON (ex.: 289.99).\n'
            'Cabeçalho: "cnpj_emitente" é o CNPJ de quem vendeu (topo do cupom), não o do consumidor; "nome_emitente" é a razão social de quem vendeu; "numero_nf" é o número da NFC-e/NF-e (sem a série); "valor_pago" é o valor total pago, já com descontos; "parcelas" é o número de parcelas (1 se à vista); "data_emissao" é a data de EMISSÃO da nota (linha "Emissão:" ou junto do número da NFC-e/série), não a data de autorização nem outras datas; "chave_acesso" são os 44 dígitos impressos em blocos de 4 abaixo de "Consulte pela Chave de Acesso" (copie todos, sem espaços; null se não conseguir ler os 44). Use null no que não encontrar.\n'
            'Não invente nada: se algo estiver ilegível, use null (cabeçalho) ou omita o item.'

      },
      if (textContent != null && textContent.trim().isNotEmpty)
        {
          'type': 'text',
          'text': 'CONTEÚDO (texto/CSV):\n$textContent',
        },
      if (imagens.length > 1)
        {
          'type': 'text',
          'text': 'ATENÇÃO: as ${imagens.length} imagens a seguir são PARTES DA MESMA NOTA, fotografada em pedaços, na ordem '
              '(a 1ª é o topo, a última o rodapé). Leia como uma nota só: um único cabeçalho e uma única lista de itens. '
              'As partes podem se sobrepor: um item que aparece no fim de uma foto e de novo no começo da seguinte '
              '(mesmo número de item, ou mesma descrição, quantidade e valores na emenda das fotos) é UM item só; não repita. '
              'O cabeçalho (emitente, número, data) costuma estar na 1ª foto; total, pagamento e chave de acesso na última.',
        },
      for (final bytes in imagens)
        {
          'type': 'image_url',
          // detail high: o cupom tem letras pequenas; em baixa resolução a IA erra dígitos.
          'image_url': {'url': 'data:${_mimeImagem(bytes)};base64,${base64Encode(bytes)}', 'detail': 'high'},
        },
    ];

    final body = jsonEncode({
      // gpt-4o lê foto de cupom bem melhor que o mini (custo ainda de centavos por nota).
      'model': 'gpt-4o',
      'temperature': 0,
      // Nota grande cabe com folga; limita o custo se a IA entrar em repetição.
      'max_tokens': imagens.length > 1 ? 12000 : 6000,
      'response_format': {'type': 'json_object'},
      'messages': [
        sys,
        {'role': 'user', 'content': content},
      ],
    });

    http.Response resp;
    try {
      resp = await http.post(_uri, headers: _headers, body: body);
    } catch (e) {
      debugPrint('OpenAI request failed: $e');
      rethrow;
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final raw = utf8.decode(resp.bodyBytes);
      debugPrint('OpenAI bad status ${resp.statusCode}: $raw');
      throw Exception('Falha ao ler arquivo (OpenAI ${resp.statusCode}).');
    }

    final decoded = utf8.decode(resp.bodyBytes);
    Map<String, dynamic> root;
    try {
      final envelope = jsonDecode(decoded);
      final choices = envelope is Map ? envelope['choices'] : null;
      final first = (choices is List && choices.isNotEmpty) ? choices.first : null;
      final msg = (first is Map) ? first['message'] : null;
      final contentText = (msg is Map) ? msg['content'] : null;
      if (contentText is! String) throw const FormatException('Resposta sem content');
      root = _decodeJsonTolerante(contentText);
    } catch (e) {
      debugPrint('OpenAI JSON parse failed: $e\n$decoded');
      throw Exception('Falha ao interpretar a resposta do importador.');
    }

    return notaDeJson(root);
  }

  /// Monta a nota a partir do JSON no formato {cabecalho, items} (o da IA e o
  /// da consulta à SEFAZ pelo QR Code).
  static ImportedCompraNota notaDeJson(Map<String, dynamic> root) {
    var itens = _parseItens(root['items']);
    // A nota informa a quantidade de itens: o que passar disso é repetição da IA.
    final cab = root['cabecalho'];
    final qtdNota = cab is Map ? _coerceNum(cab['qtd_total_itens'])?.toInt() : null;
    if (qtdNota != null && qtdNota > 0 && itens.length > qtdNota) itens = itens.take(qtdNota).toList();
    return ImportedCompraNota.fromJson(root, itens: itens);
  }

  /// Lê o JSON da IA; se veio cortado (resposta longa demais), aproveita os
  /// itens completos até o corte.
  static Map<String, dynamic> _decodeJsonTolerante(String texto) {
    try {
      return jsonDecode(texto) as Map<String, dynamic>;
    } on FormatException {
      final inicioItens = texto.indexOf('"items"');
      if (inicioItens < 0) rethrow;
      var corte = texto.lastIndexOf('}', texto.length - 1);
      while (corte > inicioItens) {
        final tentativa = '${texto.substring(0, corte + 1)}]}';
        try {
          debugPrint('Resposta da IA cortada: aproveitando os itens completos.');
          return jsonDecode(tentativa) as Map<String, dynamic>;
        } on FormatException {
          corte = texto.lastIndexOf('}', corte - 1);
        }
      }
      rethrow;
    }
  }

  static List<ImportedCompraLine> _parseItens(dynamic itemsAny) {
    if (itemsAny is! List) return const [];

    final out = <ImportedCompraLine>[];
    // Repetição da IA = o mesmo número de item de novo (itens iguais com
    // números diferentes são compras separadas e ficam).
    final numerosVistos = <int>{};
    for (final it in itemsAny) {
      if (it is! Map) continue;
      final desc = (it['descricao'] ?? it['descrição'] ?? it['descricao_item'] ?? '').toString().trim();
      if (desc.isEmpty) continue;
      final numero = _coerceNum(it['numero_item'])?.toInt();
      if (numero != null && numero > 0 && !numerosVistos.add(numero)) continue;

      final qtd = _coerceNum(it['quantidade']) ?? 0;
      final unit = _coerceNum(it['custo_unitario']) ?? _coerceNum(it['unitario']) ?? 0;
      final totalRaw = _coerceNum(it['custo_total']) ?? _coerceNum(it['total']);
      final total = totalRaw ?? (qtd * unit);
      if (qtd <= 0) continue;

      final codigo = (it['codigo_barras'] ?? it['ean'] ?? '').toString().replaceAll(RegExp(r'\D'), '');
      final desconto = (_coerceNum(it['desconto']) ?? 0).abs();
      out.add(
        ImportedCompraLine(
          descricao: desc,
          quantidade: qtd,
          custoUnitario: unit,
          custoTotal: total,
          // Código com dígito verificador errado é leitura errada (ou inventada): descarta.
          codigoBarras: _gtinValido(codigo) ? codigo : null,
          // Desconto maior que o total da linha é leitura errada: ignora.
          desconto: desconto < total ? desconto : 0,
        ),
      );
    }
    return out;
  }

  /// GTIN/EAN (8, 12, 13 ou 14 dígitos) com dígito verificador certo.
  static bool _gtinValido(String codigo) {
    if (!const [8, 12, 13, 14].contains(codigo.length)) return false;
    if (RegExp(r'^(\d)\1+$').hasMatch(codigo)) return false;
    var soma = 0;
    final corpo = codigo.substring(0, codigo.length - 1);
    for (var i = 0; i < corpo.length; i += 1) {
      final d = int.parse(corpo[corpo.length - 1 - i]);
      soma += i.isEven ? d * 3 : d;
    }
    final dv = (10 - soma % 10) % 10;
    return dv == int.parse(codigo[codigo.length - 1]);
  }

  static String _mimeImagem(Uint8List b) {
    if (b.length > 4 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
    if (b.length > 12 && b[8] == 0x57 && b[9] == 0x45) return 'image/webp';
    return 'image/jpeg';
  }

  static num? _coerceNum(dynamic v) {
    if (v == null) return null;
    if (v is num) return v;
    var s = v.toString().trim();
    if (s.isEmpty) return null;

    // Keep digits and decimal separators.
    s = s.replaceAll('R\$', '');
    s = s.replaceAll(RegExp(r'[^0-9,\.-]'), '');
    if (s.isEmpty) return null;

    // If there is a comma, treat it as decimal separator and remove thousand dots.
    if (s.contains(',')) {
      s = s.replaceAll('.', '').replaceAll(',', '.');
    }
    return num.tryParse(s);
  }
}

/// Nota lida por foto/arquivo: cabeçalho da compra e itens.
class ImportedCompraNota {
  ImportedCompraNota({
    this.cnpj,
    this.fornecedorNome,
    this.numeroNf,
    this.dataCompra,
    this.valorPago,
    this.formaPagamento,
    this.qtdParcelas,
    this.itens = const [],
    this.chaveConferida = false,
    this.chaveAcesso,
  });

  /// Chave de acesso lida e conferida (44 dígitos), ou null.
  final String? chaveAcesso;

  /// A chave de acesso foi lida e o dígito verificador confere (CNPJ e número
  /// da nota vieram dela).
  final bool chaveConferida;

  /// Chave de acesso com 44 dígitos e dígito verificador (módulo 11) certo.
  static bool chaveAcessoValida(String chave) {
    if (chave.length != 44 || RegExp(r'^(\d)\1+$').hasMatch(chave)) return false;
    var soma = 0;
    var peso = 2;
    for (var i = 42; i >= 0; i -= 1) {
      soma += int.parse(chave[i]) * peso;
      peso = peso == 9 ? 2 : peso + 1;
    }
    final resto = soma % 11;
    final dv = resto < 2 ? 0 : 11 - resto;
    return dv == int.parse(chave[43]);
  }

  /// CNPJ do emitente, só dígitos (14).
  final String? cnpj;
  final String? fornecedorNome;
  final String? numeroNf;
  final DateTime? dataCompra;
  final num? valorPago;

  /// Código da forma de pagamento da compra ('1' PIX, '2' débito, '3' crédito, '4' dinheiro).
  final String? formaPagamento;
  final int? qtdParcelas;
  final List<ImportedCompraLine> itens;

  factory ImportedCompraNota.fromJson(Map<String, dynamic> root, {required List<ImportedCompraLine> itens}) {
    final c = root['cabecalho'];
    final cab = c is Map ? c : const {};
    String? texto(dynamic v) {
      final t = v?.toString().trim() ?? '';
      return (t.isEmpty || t.toLowerCase() == 'null') ? null : t;
    }

    var cnpj = (texto(cab['cnpj_emitente']) ?? '').replaceAll(RegExp(r'\D'), '');
    var nf = (texto(cab['numero_nf']) ?? '').replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp(r'^0+(?=\d)'), '');
    var data = DateTime.tryParse(texto(cab['data_emissao']) ?? '');

    // Chave de acesso da NFC-e/NF-e (44 dígitos, com dígito verificador):
    // cUF(2) AAMM(4) CNPJ(14) modelo(2) série(3) número(9) ... DV(1).
    // Se ela confere, CNPJ e número vêm dela, e a data tem de cair no AAMM.
    final chave = (texto(cab['chave_acesso']) ?? '').replaceAll(RegExp(r'\D'), '');
    final chaveOk = chaveAcessoValida(chave);
    // Mesmo sem o dígito verificador conferir, o ano/mês da chave costuma vir certo
    // (são os primeiros dígitos): uma data em outro mês é leitura errada.
    if (!chaveOk && chave.length == 44 && data != null) {
      final ano = 2000 + int.parse(chave.substring(2, 4));
      final mes = int.parse(chave.substring(4, 6));
      final hoje = DateTime.now();
      final plausivel = mes >= 1 && mes <= 12 && ano <= hoje.year && ano >= hoje.year - 1;
      if (plausivel && (data.year != ano || data.month != mes)) data = null;
    }
    if (chaveOk) {
      cnpj = chave.substring(6, 20);
      nf = chave.substring(25, 34).replaceFirst(RegExp(r'^0+(?=\d)'), '');
      final ano = 2000 + int.parse(chave.substring(2, 4));
      final mes = int.parse(chave.substring(4, 6));
      if (data != null && (data.year != ano || data.month != mes)) data = null;
    }
    // Data improvável (futura ou antiga demais) é leitura errada: o usuário informa.
    if (data != null) {
      final hoje = DateTime.now();
      if (data.isAfter(hoje.add(const Duration(days: 1))) || (!chaveOk && data.isBefore(hoje.subtract(const Duration(days: 180))))) {
        data = null;
      }
    }
    final valor = OpenAiConfig._coerceNum(cab['valor_pago']);
    final parcelas = OpenAiConfig._coerceNum(cab['parcelas'])?.toInt();
    final forma = switch ((texto(cab['forma_pagamento']) ?? '').toLowerCase()) {
      final f when f.contains('pix') => '1',
      final f when f.contains('deb') || f.contains('déb') => '2',
      final f when f.contains('cred') || f.contains('créd') => '3',
      final f when f.contains('dinheiro') => '4',
      _ => null,
    };
    return ImportedCompraNota(
      cnpj: cnpj.length == 14 ? cnpj : null,
      fornecedorNome: texto(cab['nome_emitente']),
      numeroNf: nf.isEmpty ? null : nf,
      dataCompra: data,
      chaveConferida: chaveOk,
      chaveAcesso: chaveOk ? chave : null,
      valorPago: (valor != null && valor > 0) ? valor : null,
      formaPagamento: forma,
      qtdParcelas: (parcelas != null && parcelas >= 1 && parcelas <= 48) ? parcelas : null,
      itens: itens,
    );
  }
}

class ImportedCompraLine {
  ImportedCompraLine({
    required this.descricao,
    required this.quantidade,
    required this.custoUnitario,
    required this.custoTotal,
    this.itemId,
    this.codigoBarras,
    this.desconto = 0,
  });

  String descricao;
  num quantidade;
  num custoUnitario;

  /// Total da linha na nota, ANTES do desconto.
  num custoTotal;
  int? itemId;

  /// Código de barras (EAN/GTIN) da linha, só dígitos; nulo se a nota não traz.
  final String? codigoBarras;

  /// Desconto do item (positivo), ex.: "Desconto Item: -10,00".
  num desconto;

  /// Total pago pela linha (total menos desconto).
  num get totalPago => ((custoTotal == 0) ? quantidade * custoUnitario : custoTotal) - desconto;

  /// Valor pago por unidade, já com o desconto rateado.
  num get unitarioPago => quantidade == 0 ? custoUnitario : totalPago / quantidade;

  /// A embalagem foi reconhecida pelo código de barras (e não pela descrição).
  bool reconhecidaPorCodigo = false;

  /// Embalagem escolhida no De/Para (o itemid acompanha o da embalagem).
  int? embalagemId;

  /// A embalagem veio de uma descrição aprendida em importação anterior.
  bool reconhecida = false;
}
