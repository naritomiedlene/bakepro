import 'package:bakepro/utils/number_parsing.dart';

/// Lucro que sobra de um preço depois do imposto, das taxas do canal e dos
/// custos (com o rateio das despesas). Usado no Kit (preço praticado de cada
/// canal) e na Precificação (venda avulsa pelo preço definido).
class LucroLiquido {
  const LucroLiquido._({required this.preco, required this.taxasPct, required this.custo});

  final num preco;

  /// Soma dos percentuais descontados do preço (imposto + taxas).
  final num taxasPct;

  /// Custo com despesas.
  final num custo;

  num get taxas => preco * taxasPct / 100;
  num get valor => preco - taxas - custo;

  /// Sobre o custo com despesas, como o "Lucro atual" do produto.
  num get percentual => valor / custo * 100;

  /// "+103,81%" (com sinal).
  String get percentualTexto => '${percentual >= 0 ? '+' : '-'}${formatPtBrMoney(percentual.abs())}%';

  /// Null quando falta o preço, o custo ou algum percentual obrigatório.
  static LucroLiquido? calcular({required num? preco, required List<num?> percentuais, required num? custo}) {
    if (preco == null || custo == null || custo <= 0 || percentuais.any((p) => p == null)) return null;
    return LucroLiquido._(preco: preco, taxasPct: percentuais.fold<num>(0, (s, p) => s + p!), custo: custo);
  }
}
