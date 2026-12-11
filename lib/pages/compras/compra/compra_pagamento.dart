import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';

/// "3x de R$ 33,33" quando a compra é parcelada (mais de 1 parcela); senão null.
String? compraParcelasResumo(Map<String, dynamic> compra) {
  final qtd = (compra['qtdparcelas'] as num?)?.toInt() ?? 1;
  if (qtd <= 1) return null;
  final valor = compra['valorparcela'];
  final n = valor is num ? valor : num.tryParse(valor?.toString() ?? '');
  return n == null ? '${qtd}x' : '${qtd}x de R\$ ${_moeda(n)}';
}

/// Pagamento da compra em uma linha, para a lista:
/// "Cartão de crédito · 3x de R$ 33,33 · Visa •••• 1234". Null se não informado.
String? compraPagamentoResumo(Map<String, dynamic> compra) {
  final forma = compraFormaPagamentoNome(compra['formapagamento']);
  if (forma == null) return null;
  final cartao = compra['cartao'];
  final parcelas = compraParcelasResumo(compra);
  final partes = <String>[
    forma,
    if (parcelas != null) parcelas,
    if (cartao is Map) cartaoPagamentoRotulo(Map<String, dynamic>.from(cartao)),
  ].where((s) => s.isNotEmpty);
  return partes.join(' · ');
}

String _moeda(num v) {
  final fixed = v.toStringAsFixed(2);
  final parts = fixed.split('.');
  final inteiro = parts.first;
  final sb = StringBuffer();
  for (int i = 0; i < inteiro.length; i += 1) {
    sb.write(inteiro[i]);
    final restante = inteiro.length - i - 1;
    if (restante > 0 && restante % 3 == 0) sb.write('.');
  }
  return '${sb.toString()},${parts.last}';
}
