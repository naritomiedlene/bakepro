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
  static Future<ImportedCompraNota> extractCompraNota({
    Uint8List? imageBytes,
    String? textContent,
  }) async {
    if ((imageBytes == null || imageBytes.isEmpty) && (textContent == null || textContent.trim().isEmpty)) {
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
            'Extraia o cabeçalho e os itens de compra do conteúdo abaixo e gere JSON no formato:\n\n{\n  "cabecalho": {"cnpj_emitente": "00000000000000", "nome_emitente": "...", "numero_nf": "79722", "data_emissao": "2026-12-11", "valor_pago": 750.87, "forma_pagamento": "credito", "parcelas": 3},\n  "items": [\n    {"descricao": "...", "quantidade": 1, "custo_unitario": 12.34, "custo_total": 12.34, "codigo_barras": "7891234567890", "desconto": 0}\n  ]\n}\n\nRegras:\n- "descricao" sempre string, sem preços embutidos e sem o código de barras.\n- "codigo_barras": o código EAN/GTIN do produto (8 a 14 dígitos, normalmente antes da descrição), só dígitos; null se não houver.\n- "desconto": valor positivo do desconto do item (ex.: a linha "Desconto Item:002 -10,00" é desconto de 10.00 do item 002); 0 se não houver. Não crie item para as linhas de desconto.\n- "custo_total" é o total da linha ANTES do desconto.\n- "quantidade" número (pode ser decimal).\n- "custo_unitario" e "custo_total" em reais, números (use ponto como separador decimal no JSON).\n- Se o total não estiver explícito, calcule quantidade*custo_unitario.\n- Cabeçalho: "cnpj_emitente" só dígitos (CNPJ de quem vendeu, não do consumidor); "nome_emitente" razão social de quem vendeu; "numero_nf" o número da nota (NFC-e/NF-e), só dígitos, sem a série; "data_emissao" no formato AAAA-MM-DD; "valor_pago" o valor total pago (já com descontos); "forma_pagamento" um de "credito", "debito", "pix", "dinheiro" (null se não aparecer); "parcelas" número de parcelas (1 se à vista). Use null no que não encontrar.\n- Não crie item para linhas de total, troco, forma de pagamento ou tributos.\n- Não invente itens: se estiver ilegível, omita.'
      },
      if (textContent != null && textContent.trim().isNotEmpty)
        {
          'type': 'text',
          'text': 'CONTEÚDO (texto/CSV):\n$textContent',
        },
      if (imageBytes != null && imageBytes.isNotEmpty)
        {
          'type': 'image_url',
          'image_url': {'url': r'data:image/jpeg;base64,' + base64Encode(imageBytes)},
        },
    ];

    final body = jsonEncode({
      'model': 'gpt-4o-mini',
      'temperature': 0.1,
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
      root = jsonDecode(contentText) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('OpenAI JSON parse failed: $e\n$decoded');
      throw Exception('Falha ao interpretar a resposta do importador.');
    }

    return ImportedCompraNota.fromJson(root, itens: _parseItens(root['items']));
  }

  static List<ImportedCompraLine> _parseItens(dynamic itemsAny) {
    if (itemsAny is! List) return const [];

    final out = <ImportedCompraLine>[];
    for (final it in itemsAny) {
      if (it is! Map) continue;
      final desc = (it['descricao'] ?? it['descrição'] ?? it['descricao_item'] ?? '').toString().trim();
      if (desc.isEmpty) continue;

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
          codigoBarras: (codigo.length >= 8 && codigo.length <= 14) ? codigo : null,
          // Desconto maior que o total da linha é leitura errada: ignora.
          desconto: desconto < total ? desconto : 0,
        ),
      );
    }
    return out;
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
  });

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

    final cnpj = (texto(cab['cnpj_emitente']) ?? '').replaceAll(RegExp(r'\D'), '');
    final nf = (texto(cab['numero_nf']) ?? '').replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp(r'^0+(?=\d)'), '');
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
      dataCompra: DateTime.tryParse(texto(cab['data_emissao']) ?? ''),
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

  final String descricao;
  final num quantidade;
  final num custoUnitario;

  /// Total da linha na nota, ANTES do desconto.
  final num custoTotal;
  int? itemId;

  /// Código de barras (EAN/GTIN) da linha, só dígitos; nulo se a nota não traz.
  final String? codigoBarras;

  /// Desconto do item (positivo), ex.: "Desconto Item: -10,00".
  final num desconto;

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
