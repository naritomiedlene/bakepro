import 'package:bakepro/ajuda/ajuda_acesso.dart';
import 'package:bakepro/ajuda/ajuda_cadastros_basicos.dart';
import 'package:bakepro/ajuda/ajuda_cadastros_operacionais.dart';
import 'package:bakepro/ajuda/ajuda_operacional.dart';
import 'package:bakepro/ajuda/ajuda_precificacao.dart';
import 'package:bakepro/ajuda/ajuda_relatorios.dart';

/// Um termo e a explicação dele (campo do formulário ou dúvida comum).
class AjudaTopico {
  const AjudaTopico(this.titulo, this.texto);

  final String titulo;
  final String texto;
}

/// Texto de ajuda de uma tela, aberto pelo botão "?" (`AjudaBotao`).
class AjudaTela {
  const AjudaTela({required this.titulo, required this.resumo, this.passos = const [], this.tituloCasos = '', this.casos = const [], this.campos = const [], this.duvidas = const []});

  final String titulo;

  /// Para que serve a tela, em uma ou duas frases.
  final String resumo;

  /// Passo a passo, na ordem.
  final List<String> passos;

  /// Uma regra que gera muita dúvida, explicada caso a caso logo depois dos passos.
  final String tituloCasos;
  final List<AjudaTopico> casos;

  /// Só os campos que geram dúvida.
  final List<AjudaTopico> campos;
  final List<AjudaTopico> duvidas;
}

/// Textos de ajuda por tela. A chave é o `keyName` do cadastro ou a chave da
/// função/menu (`FuncoesApp`). Tela sem texto aqui não mostra o botão "?".
///
/// Mudou uma regra ou um campo da tela? Atualize o texto junto.
class AjudaTextos {
  const AjudaTextos._();

  /// Formulários internos que usam a ajuda da tela principal.
  static const Map<String, String> _mesmaAjuda = {
    'kitproduto': 'kit',
    'kitembalagem': 'kit',
    'produtoreceita': 'produto',
  };

  /// Ajudas de formulários internos (sem função própria no menu) e as telas que
  /// os abrem, por preferência: é onde aparecem na Central de Ajuda.
  static const Map<String, List<String>> internas = {
    'embalagemcompra': ['item'],
    'ingrediente': ['receita'],
    'material': ['receita'],
    'clienteendereco': ['cliente'],
    'pedido_tela': ['pedido'],
    'encomenda_tela': ['encomenda'],
    'compraitem': ['compra'],
    'preco_venda': ['precificacao_produtos', 'produto', 'kit'],
  };

  static AjudaTela? de(String chave) {
    final c = _mesmaAjuda[chave] ?? chave;
    return ajudaCadastrosBasicos[c] ?? ajudaCadastrosOperacionais[c] ?? ajudaAcesso[c] ?? ajudaPrecificacao[c] ?? ajudaOperacional[c] ?? ajudaRelatorios[c];
  }
}
