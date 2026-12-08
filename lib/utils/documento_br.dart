import 'package:flutter/services.dart';

/// CPF, CNPJ e celular brasileiros: máscara, validação e formatação.
///
/// No banco ficam só os dígitos; a máscara é apenas visual.
class DocumentoBr {
  DocumentoBr._();

  static String somenteDigitos(String? v) => (v ?? '').replaceAll(RegExp(r'\D'), '');

  /// `12345678901` -> `123.456.789-01` (parcial enquanto digita).
  static String formatarCpf(String? raw) {
    final d = somenteDigitos(raw);
    final v = d.length > 11 ? d.substring(0, 11) : d;
    if (v.length <= 3) return v;
    if (v.length <= 6) return '${v.substring(0, 3)}.${v.substring(3)}';
    if (v.length <= 9) return '${v.substring(0, 3)}.${v.substring(3, 6)}.${v.substring(6)}';
    return '${v.substring(0, 3)}.${v.substring(3, 6)}.${v.substring(6, 9)}-${v.substring(9)}';
  }

  /// `12345678000199` -> `12.345.678/0001-99` (parcial enquanto digita).
  static String formatarCnpj(String? raw) {
    final d = somenteDigitos(raw);
    final v = d.length > 14 ? d.substring(0, 14) : d;
    if (v.length <= 2) return v;
    if (v.length <= 5) return '${v.substring(0, 2)}.${v.substring(2)}';
    if (v.length <= 8) return '${v.substring(0, 2)}.${v.substring(2, 5)}.${v.substring(5)}';
    if (v.length <= 12) return '${v.substring(0, 2)}.${v.substring(2, 5)}.${v.substring(5, 8)}/${v.substring(8)}';
    return '${v.substring(0, 2)}.${v.substring(2, 5)}.${v.substring(5, 8)}/${v.substring(8, 12)}-${v.substring(12)}';
  }

  /// Celular sem DDD: `999999999` -> `99999-9999`; `99999999` -> `9999-9999`.
  static String formatarCelular(String? raw) {
    final d = somenteDigitos(raw);
    final v = d.length > 9 ? d.substring(0, 9) : d;
    if (v.length <= 4) return v;
    if (v.length <= 8) return '${v.substring(0, 4)}-${v.substring(4)}';
    return '${v.substring(0, 5)}-${v.substring(5)}';
  }

  /// `(11) 99999-9999` a partir do DDD e do número.
  static String formatarDddCelular(String? ddd, String? cel) {
    final d = somenteDigitos(ddd);
    final n = formatarCelular(cel);
    if (d.isEmpty) return n;
    if (n.isEmpty) return '($d)';
    return '($d) $n';
  }

  static bool cpfValido(String? raw) {
    final d = somenteDigitos(raw);
    if (d.length != 11) return false;
    if (RegExp(r'^(\d)\1{10}$').hasMatch(d)) return false;
    final n = d.split('').map(int.parse).toList(growable: false);
    int dv(int len) {
      var soma = 0;
      for (var i = 0; i < len; i++) {
        soma += n[i] * (len + 1 - i);
      }
      final r = (soma * 10) % 11;
      return r == 10 ? 0 : r;
    }

    return dv(9) == n[9] && dv(10) == n[10];
  }

  static bool cnpjValido(String? raw) {
    final d = somenteDigitos(raw);
    if (d.length != 14) return false;
    if (RegExp(r'^(\d)\1{13}$').hasMatch(d)) return false;
    final n = d.split('').map(int.parse).toList(growable: false);
    int dv(int len) {
      final pesos = len == 12 ? const [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2] : const [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];
      var soma = 0;
      for (var i = 0; i < len; i++) {
        soma += n[i] * pesos[i];
      }
      final r = soma % 11;
      return r < 2 ? 0 : 11 - r;
    }

    return dv(12) == n[12] && dv(13) == n[13];
  }

  static bool emailValido(String? raw) {
    final v = (raw ?? '').trim();
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v);
  }
}

/// Máscara enquanto digita, a partir de uma função de formatação.
class MascaraInputFormatter extends TextInputFormatter {
  const MascaraInputFormatter(this.formatar);

  /// Máscara de CPF: 000.000.000-00.
  const MascaraInputFormatter.cpf() : formatar = DocumentoBr.formatarCpf;

  /// Máscara de CNPJ: 00.000.000/0000-00.
  const MascaraInputFormatter.cnpj() : formatar = DocumentoBr.formatarCnpj;

  /// Máscara de celular sem DDD: 00000-0000.
  const MascaraInputFormatter.celular() : formatar = DocumentoBr.formatarCelular;

  final String Function(String?) formatar;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = formatar(newValue.text);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
