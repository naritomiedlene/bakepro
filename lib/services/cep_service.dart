import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Endereço devolvido pela consulta de CEP.
///
/// Em CEP geral de cidade (cidades pequenas, um único CEP para o município)
/// `logradouro` e `bairro` vêm vazios: o usuário digita o endereço à mão.
class CepEndereco {
  final String cep; // só dígitos (8)
  final String logradouro;
  final String bairro;
  final String cidade;
  final String uf; // sigla, ex.: SP

  const CepEndereco({
    required this.cep,
    required this.logradouro,
    required this.bairro,
    required this.cidade,
    required this.uf,
  });

  /// CEP único da cidade: não traz rua.
  bool get isCepGeralDaCidade => logradouro.trim().isEmpty;
}

/// CEP com formato válido, mas que não existe nas bases consultadas.
class CepNaoEncontradoException implements Exception {
  const CepNaoEncontradoException();
  @override
  String toString() => 'CEP não encontrado.';
}

/// Falha de rede, tempo esgotado ou erro do servidor nas duas APIs.
class CepIndisponivelException implements Exception {
  const CepIndisponivelException();
  @override
  String toString() => 'Não foi possível consultar o CEP agora.';
}

/// Consulta de CEP: ViaCEP (principal) e BrasilAPI (reserva), ambas gratuitas
/// e sem chave. Se o ViaCEP falhar, demorar ou não conhecer o CEP, tenta a
/// BrasilAPI (que agrega outras bases e às vezes tem CEPs novos).
class CepService {
  CepService._();

  static const Duration _timeout = Duration(seconds: 4);

  /// Remove tudo que não for dígito.
  static String somenteDigitos(String v) => v.replaceAll(RegExp(r'\D'), '');

  /// `01001000` -> `01001-000` (parcial enquanto digita).
  static String formatar(String v) {
    final d = somenteDigitos(v);
    if (d.length <= 5) return d;
    return '${d.substring(0, 5)}-${d.substring(5, d.length > 8 ? 8 : d.length)}';
  }

  static Future<CepEndereco> buscar(String cep, {http.Client? client}) async {
    final digits = somenteDigitos(cep);
    if (digits.length != 8) throw const CepNaoEncontradoException();

    final c = client ?? http.Client();
    try {
      var naoEncontrado = false;

      try {
        final r = await _viaCep(c, digits);
        if (r != null) return r;
        naoEncontrado = true;
      } catch (e) {
        debugPrint('CepService: ViaCEP falhou ($e); tentando BrasilAPI');
      }

      try {
        final r = await _brasilApi(c, digits);
        if (r != null) return r;
        naoEncontrado = true;
      } catch (e) {
        debugPrint('CepService: BrasilAPI falhou ($e)');
      }

      throw naoEncontrado ? const CepNaoEncontradoException() : const CepIndisponivelException();
    } finally {
      if (client == null) c.close();
    }
  }

  /// null = CEP inexistente (`"erro": true`); exceção = falha de rede/servidor.
  static Future<CepEndereco?> _viaCep(http.Client c, String digits) async {
    final resp = await c.get(Uri.parse('https://viacep.com.br/ws/$digits/json/')).timeout(_timeout);
    if (resp.statusCode == 400) return null;
    if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
    final json = jsonDecode(utf8.decode(resp.bodyBytes));
    if (json is! Map) throw const FormatException('resposta inválida');
    final erro = json['erro'];
    if (erro == true || erro == 'true') return null;
    return CepEndereco(
      cep: digits,
      logradouro: (json['logradouro'] ?? '').toString().trim(),
      bairro: (json['bairro'] ?? '').toString().trim(),
      cidade: (json['localidade'] ?? '').toString().trim(),
      uf: (json['uf'] ?? '').toString().trim().toUpperCase(),
    );
  }

  /// null = CEP inexistente (404); exceção = falha de rede/servidor.
  static Future<CepEndereco?> _brasilApi(http.Client c, String digits) async {
    final resp = await c.get(Uri.parse('https://brasilapi.com.br/api/cep/v1/$digits')).timeout(_timeout);
    if (resp.statusCode == 404 || resp.statusCode == 400) return null;
    if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
    final json = jsonDecode(utf8.decode(resp.bodyBytes));
    if (json is! Map) throw const FormatException('resposta inválida');
    return CepEndereco(
      cep: digits,
      logradouro: (json['street'] ?? '').toString().trim(),
      bairro: (json['neighborhood'] ?? '').toString().trim(),
      cidade: (json['city'] ?? '').toString().trim(),
      uf: (json['state'] ?? '').toString().trim().toUpperCase(),
    );
  }
}

/// Máscara `00000-000` enquanto o usuário digita.
class CepInputFormatter extends TextInputFormatter {
  const CepInputFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = CepService.formatar(newValue.text);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
