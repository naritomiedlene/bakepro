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

/// Dia [dia] do mês (mês fora de 1..12 é normalizado); nos meses mais curtos
/// vira o último dia (ex.: dia 31 em fevereiro = 28/29).
DateTime cartaoDiaNoMes(int ano, int mes, int dia) {
  final ultimoDia = DateTime(ano, mes + 1, 0).day;
  final base = DateTime(ano, mes, 1);
  return DateTime(base.year, base.month, dia > ultimoDia ? ultimoDia : dia);
}

/// Primeira data com o dia [dia] estritamente depois de [depoisDe].
DateTime _proximoDia(DateTime depoisDe, int dia) {
  final d = cartaoDiaNoMes(depoisDe.year, depoisDe.month, dia);
  return d.isAfter(depoisDe) ? d : cartaoDiaNoMes(depoisDe.year, depoisDe.month + 1, dia);
}

/// Data da 1ª fatura de uma compra no crédito.
/// Com fechamento: a compra entra na fatura que fecha depois dela (compra no
/// próprio dia do fechamento vai para a seguinte) e vence no 1º vencimento
/// depois desse fechamento. Sem fechamento: o 1º vencimento depois da compra.
/// Null se o cartão não tem dia de vencimento.
DateTime? compraPrimeiraFatura(DateTime dataCompra, {int? diaVencimento, int? diaFechamento}) {
  if (diaVencimento == null) return null;
  final compra = DateTime(dataCompra.year, dataCompra.month, dataCompra.day);
  if (diaFechamento == null) return _proximoDia(compra, diaVencimento);
  final fechamento = _proximoDia(compra, diaFechamento);
  return _proximoDia(fechamento, diaVencimento);
}

/// Mesma fatura um mês depois, mantendo o dia de vencimento do cartão (ou o
/// dia atual, se o cartão não tiver um).
DateTime compraFaturaSeguinte(DateTime atual, {int? diaVencimento}) =>
    cartaoDiaNoMes(atual.year, atual.month + 1, diaVencimento ?? atual.day);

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
