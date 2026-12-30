import 'package:bakepro/ajuda/ajuda_tela.dart';
import 'package:bakepro/utils/text_normalization.dart';

/// Trecho de uma ajuda encontrado na busca.
class AjudaTrecho {
  const AjudaTrecho(this.alvo, this.titulo, this.texto);

  /// O próprio [AjudaTopico] ou o passo (String): o painel rola até ele.
  final Object alvo;
  final String titulo;
  final String texto;
}

/// Resultado da busca em uma ajuda. Maior [pontos] = mais relevante.
class AjudaAchado {
  const AjudaAchado(this.pontos, this.trechos);

  final int pontos;
  final List<AjudaTrecho> trechos;
}

/// Busca nos textos de ajuda sem diferenciar acento, maiúscula, plural e
/// terminação (vira/virar/virou). Todas as palavras digitadas precisam aparecer
/// (no nome da tela + trecho), salvo as que [em] aceitar que faltem.
class AjudaBusca {
  AjudaBusca(String consulta)
      : _palavras = _preparar(consulta).trim().split(' ').where((p) => p.isNotEmpty && !_ignoradas.contains(p)).toList();

  final List<String> _palavras;

  bool get vazia => _palavras.isEmpty;

  /// Quantas palavras podem faltar quando nada tem todas elas (até a metade).
  int get maxFaltando => _palavras.length ~/ 2;

  static const _ignoradas = {'a', 'o', 'e', 'as', 'os', 'um', 'uma', 'de', 'do', 'da', 'dos', 'das', 'em', 'no', 'na', 'para', 'por', 'com', 'que', 'como', 'se', 'meu', 'minha', 'eu'};

  static final Map<String, String> _prontos = {};
  static final RegExp _separador = RegExp(r'[^a-z0-9]+');

  /// " palavra palavra": o espaço na frente faz a busca valer só pelo começo
  /// de cada palavra.
  static String _preparar(String texto) => ' ${semAcentoMinusculo(texto).split(_separador).map(_singular).join(' ')}';

  static String _texto(String texto) => _prontos[texto] ??= _preparar(texto);

  /// Tira o plural simples (preços/preço, itens/item, valores/valor).
  static String _singular(String p) {
    if (p.length < 4 || !p.endsWith('s')) return p;
    if (p.endsWith('oes')) return '${p.substring(0, p.length - 3)}ao';
    if (p.endsWith('ns')) return '${p.substring(0, p.length - 2)}m';
    if (p.endsWith('res') || p.endsWith('zes')) return p.substring(0, p.length - 2);
    return p.substring(0, p.length - 1);
  }

  static final RegExp _terminacao = RegExp(r'(ando|endo|indo|aram|eram|iram|ada|ado|ida|ido|ou|ei|eu|iu|ar|er|ir|am|em|a|e|o)$');

  /// Começo da palavra, sem a terminação: vira, virar e virou -> "vir".
  /// Palavra curta, ou que ficaria com menos de 3 letras, não muda.
  static String _raiz(String p) {
    if (p.length < 4 || p == 'item') return p;
    final r = p.replaceFirst(_terminacao, '');
    return r.length < 3 ? p : r;
  }

  /// null = nada encontrado. [nome] é o nome da tela no menu; [faltando] é
  /// quantas das palavras digitadas podem não aparecer.
  AjudaAchado? em(String nome, AjudaTela ajuda, {int faltando = 0}) {
    bool tem(String texto, String palavra) => _texto(texto).contains(' ${_raiz(palavra)}');
    final noNome = {for (final p in _palavras) if (tem(nome, p) || tem(ajuda.titulo, p)) p};

    var melhor = 0;
    final trechos = <(int, AjudaTrecho)>[];
    void conferir(AjudaTrecho t) {
      var pontos = 0;
      var proprias = 0;
      var faltam = 0;
      for (final p in _palavras) {
        if (tem(t.titulo, p)) {
          pontos += 3;
          proprias++;
        } else if (tem(t.texto, p)) {
          pontos += 1;
          proprias++;
        } else if (!noNome.contains(p) && ++faltam > faltando) {
          return;
        }
      }
      if (proprias == 0) return;
      if (pontos > melhor) melhor = pontos;
      trechos.add((pontos, t));
    }

    for (final t in [...ajuda.casos, ...ajuda.duvidas, ...ajuda.campos]) {
      conferir(AjudaTrecho(t, t.titulo, t.texto));
    }
    for (final (i, p) in ajuda.passos.indexed) {
      conferir(AjudaTrecho(p, 'Passo ${i + 1}', p));
    }

    final nomeInteiro = noNome.length == _palavras.length;
    final noResumo = _palavras.where((p) => !noNome.contains(p) && !tem(ajuda.resumo, p)).length <= faltando;
    if (!nomeInteiro && !noResumo && trechos.isEmpty) return null;
    // sort() não garante a ordem original nos empates.
    final ordem = trechos.indexed.toList()..sort((a, b) => a.$2.$1 != b.$2.$1 ? b.$2.$1 - a.$2.$1 : a.$1 - b.$1);
    return AjudaAchado((nomeInteiro ? 100 : 0) + melhor, [for (final t in ordem) t.$2.$2]);
  }
}
