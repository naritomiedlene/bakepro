import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

enum _ActionKind { edit, visualizar, avancar, voltarEtapa, cancelar, reativar, reembolso, chamarEntregador, enviarLink, atualizar, delete, ingredientes, materiais, observacao, copiar, pdf, precoVenda, imagens, imagensVazio, comprovante, comprovanteVazio, baixar, valorUnitario, estoqueLigado, estoqueDesligado }

/// Botões de ação padrão do app.
///
/// Look and feel definido na tela de edição de Kit: botão quadrado com cantos
/// arredondados e fundo suave. Cada ação tem sua cor:
/// - editar (lápis): primária (terracota);
/// - visualizar (olho): secundária;
/// - avançar etapa (ex.: pedido pago/embalado/despachado): terciária;
/// - voltar etapa (desfazer): neutro;
/// - cancelar (mantém o histórico): âmbar;
/// - reativar (cancelado volta a ficar ativo): terciária;
/// - registrar reembolso e pagamento recebido (pagar depois): verde-jade;
/// - chamar entregador: terciária; enviar link: verde-jade; atualizar: neutro;
/// - excluir (lixeira): erro (vermelho);
/// - ingredientes da receita: terciária (verde-azulado);
/// - materiais da receita: âmbar;
/// - observação do item: fundo azul-petróleo, ícone dourado-mel (bloco de notas);
/// - copiar (duas folhas): neutro (cor do texto sobre fundo cinza);
/// - PDF do registro: secundária;
/// - preço de venda do produto: verde-jade;
/// - imagens do catálogo (kit/produto): terciária (verde-azulado) com imagem;
///   âmbar (contorno) sem imagem;
/// - valor unitário de venda (kit) e ver custos (item): secundária;
/// - baixar arquivo: primária (terracota);
/// - receita controla estoque: verde-jade quando ligado, neutro quando não.
/// Use sempre estes construtores em vez de `IconButton` solto.
class AppActionIconButton extends StatelessWidget {
  const AppActionIconButton._(this._kind, {required this.icon, required this.tooltip, required this.onPressed});

  /// Lápis: abre a edição do registro.
  const AppActionIconButton.edit({required VoidCallback? onPressed, String tooltip = 'Editar'})
      : this._(_ActionKind.edit, icon: Icons.edit_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Olho: abre o registro só para consulta (edição bloqueada).
  const AppActionIconButton.visualizar({required VoidCallback? onPressed, String tooltip = 'Visualizar'})
      : this._(_ActionKind.visualizar, icon: Icons.visibility_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Registra a próxima etapa do registro (ex.: pedido pago, embalado,
  /// despachado). Ícone conforme a etapa; [tooltip] explica a ação.
  const AppActionIconButton.avancarStatus({required IconData icon, required String tooltip, required VoidCallback? onPressed})
      : this._(_ActionKind.avancar, icon: icon, tooltip: tooltip, onPressed: onPressed);

  /// Seta de desfazer: volta o registro para a etapa anterior.
  const AppActionIconButton.voltarEtapa({required VoidCallback? onPressed, required String tooltip})
      : this._(_ActionKind.voltarEtapa, icon: Icons.undo_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Proibido: cancela o registro (mantém o histórico, diferente de excluir).
  const AppActionIconButton.cancelar({required VoidCallback? onPressed, String tooltip = 'Cancelar'})
      : this._(_ActionKind.cancelar, icon: Icons.block_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Volta um registro cancelado a ficar ativo.
  const AppActionIconButton.reativar({required VoidCallback? onPressed, String tooltip = 'Reativar'})
      : this._(_ActionKind.reativar, icon: Icons.restart_alt_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Dinheiro voltando: registra o reembolso feito ao cliente.
  const AppActionIconButton.reembolso({required VoidCallback? onPressed, String tooltip = 'Registrar reembolso'})
      : this._(_ActionKind.reembolso, icon: Icons.currency_exchange_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Pagar depois: registra que o cliente pagou (verde-jade, como o reembolso).
  const AppActionIconButton.registrarRecebimento({required VoidCallback? onPressed, String tooltip = 'Registrar pagamento recebido'})
      : this._(_ActionKind.reembolso, icon: Icons.price_check_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Cifrão cortado: desfaz o reembolso registrado por engano.
  const AppActionIconButton.desfazerReembolso({required VoidCallback? onPressed, String tooltip = 'Desfazer reembolso'})
      : this._(_ActionKind.reembolso, icon: Icons.money_off_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Motoboy: chama o entregador do app de entrega integrado (ex.: Lalamove).
  const AppActionIconButton.chamarEntregador({required VoidCallback? onPressed, String tooltip = 'Chamar entregador'})
      : this._(_ActionKind.chamarEntregador, icon: Icons.delivery_dining_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Local com "x": cancela só a entrega chamada (o registro continua ativo).
  const AppActionIconButton.cancelarEntrega({required VoidCallback? onPressed, String tooltip = 'Cancelar entrega'})
      : this._(_ActionKind.cancelar, icon: Icons.wrong_location_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Envia ao cliente o link (ex.: acompanhamento da entrega) pelo WhatsApp.
  const AppActionIconButton.enviarLink({required VoidCallback? onPressed, String tooltip = 'Enviar link ao cliente'})
      : this._(_ActionKind.enviarLink, icon: Icons.send_to_mobile_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Setas em círculo: atualiza a situação do registro (ex.: entrega).
  const AppActionIconButton.atualizar({required VoidCallback? onPressed, String tooltip = 'Atualizar'})
      : this._(_ActionKind.atualizar, icon: Icons.sync_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Estoque: lotes do item ou produto.
  const AppActionIconButton.lotes({required VoidCallback? onPressed, String tooltip = 'Ver lotes'})
      : this._(_ActionKind.visualizar, icon: Icons.layers_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Carrinho: o que falta comprar para a produção.
  const AppActionIconButton.itensFaltantes({required VoidCallback? onPressed, String tooltip = 'Itens faltantes'})
      : this._(_ActionKind.atualizar, icon: Icons.shopping_cart_outlined, tooltip: tooltip, onPressed: onPressed);

  /// Estoque: lança uma perda.
  const AppActionIconButton.perda({required VoidCallback? onPressed, String tooltip = 'Lançar perda'})
      : this._(_ActionKind.cancelar, icon: Icons.trending_down_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Estoque: passa parte de um lote para outro local.
  const AppActionIconButton.mover({required VoidCallback? onPressed, String tooltip = 'Mover para outro local'})
      : this._(_ActionKind.visualizar, icon: Icons.drive_file_move_outlined, tooltip: tooltip, onPressed: onPressed);

  /// Estoque: conta o que existe de fato.
  const AppActionIconButton.contar({required VoidCallback? onPressed, String tooltip = 'Contar'})
      : this._(_ActionKind.avancar, icon: Icons.fact_check_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Relógio: histórico de movimentações.
  const AppActionIconButton.historico({required VoidCallback? onPressed, String tooltip = 'Histórico'})
      : this._(_ActionKind.atualizar, icon: Icons.history_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Ajustes do registro (ex.: mínimo e validade do estoque).
  const AppActionIconButton.configurar({required VoidCallback? onPressed, String tooltip = 'Configurar'})
      : this._(_ActionKind.edit, icon: Icons.tune_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Lixeira: exclui o registro.
  const AppActionIconButton.delete({required VoidCallback? onPressed, String tooltip = 'Excluir'})
      : this._(_ActionKind.delete, icon: Icons.delete_outline_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Receita: abre os ingredientes.
  const AppActionIconButton.ingredientes({required VoidCallback? onPressed, String tooltip = 'Ingredientes'})
      : this._(_ActionKind.ingredientes, icon: Icons.science_outlined, tooltip: tooltip, onPressed: onPressed);

  /// Receita: abre os materiais de preparo.
  const AppActionIconButton.materiais({required VoidCallback? onPressed, String tooltip = 'Materiais'})
      : this._(_ActionKind.materiais, icon: Icons.all_inbox_outlined, tooltip: tooltip, onPressed: onPressed);

  /// Duas folhas: copia o registro para um novo (ex.: receita com seus itens).
  const AppActionIconButton.copiar({required VoidCallback? onPressed, String tooltip = 'Copiar para uma nova'})
      : this._(_ActionKind.copiar, icon: Icons.content_copy_rounded, tooltip: tooltip, onPressed: onPressed);

  /// PDF: relatório só deste registro (ex.: receita).
  /// Comanda de embalagem do pedido (PDF para imprimir).
  const AppActionIconButton.comanda({required VoidCallback? onPressed, String tooltip = 'Comanda de embalagem'})
      : this._(_ActionKind.pdf, icon: Icons.receipt_long_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Impressora: imprime o registro (ex.: pedido para o cliente).
  const AppActionIconButton.imprimir({required VoidCallback? onPressed, String tooltip = 'Imprimir'})
      : this._(_ActionKind.pdf, icon: Icons.print_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Cupom fiscal (NFC-e) do pedido: emitir, imprimir, cancelar.
  const AppActionIconButton.cupomFiscal({required VoidCallback? onPressed, String tooltip = 'Cupom fiscal'})
      : this._(_ActionKind.pdf, icon: Icons.receipt_rounded, tooltip: tooltip, onPressed: onPressed);

  const AppActionIconButton.pdf({required VoidCallback? onPressed, String tooltip = 'PDF'})
      : this._(_ActionKind.pdf, icon: Icons.picture_as_pdf_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Etiqueta de preço: edita o preço de venda definido do produto.
  const AppActionIconButton.precoVenda({required VoidCallback? onPressed, String tooltip = 'Editar preço de venda'})
      : this._(_ActionKind.precoVenda, icon: Icons.price_change_outlined, tooltip: tooltip, onPressed: onPressed);

  /// Galeria: imagens do catálogo do registro (ex.: kit). Com imagem carregada
  /// ([quantidade] > 0): ícone cheio verde-azulado; sem imagem: contorno âmbar. Sem [quantidade] (não informada), usa o visual "com imagem".
  const AppActionIconButton.imagens({required VoidCallback? onPressed, int? quantidade})
      : this._(
          quantidade == 0 ? _ActionKind.imagensVazio : _ActionKind.imagens,
          icon: quantidade == 0 ? Icons.photo_library_outlined : Icons.photo_library_rounded,
          tooltip: quantidade == null
              ? 'Imagens do catálogo'
              : quantidade == 0
                  ? 'Sem imagens no catálogo (clique para adicionar)'
                  : quantidade == 1
                      ? 'Imagens do catálogo (1 imagem)'
                      : 'Imagens do catálogo ($quantidade imagens)',
          onPressed: onPressed,
        );

  /// Comprovante de pagamento do pedido. Com algum carregado: verde-azulado;
  /// sem nenhum: âmbar (como as imagens do catálogo).
  const AppActionIconButton.comprovante({required VoidCallback? onPressed, required int quantidade})
      : this._(
          quantidade == 0 ? _ActionKind.comprovanteVazio : _ActionKind.comprovante,
          icon: quantidade == 0 ? Icons.upload_file_rounded : Icons.task_rounded,
          tooltip: quantidade == 0
              ? 'Carregar comprovante de pagamento'
              : quantidade == 1
                  ? 'Comprovante de pagamento (1 arquivo)'
                  : 'Comprovantes de pagamento ($quantidade arquivos)',
          onPressed: onPressed,
        );

  /// Valor unitário de venda do item do kit (preço praticado ÷ itens), por canal.
  const AppActionIconButton.valorUnitario({required VoidCallback? onPressed, String tooltip = 'Valor unitário de venda'})
      : this._(_ActionKind.valorUnitario, icon: Icons.pie_chart_outline_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Custos do item (atual, anterior, médio, último e as compras): só leitura.
  const AppActionIconButton.verCustos({required VoidCallback? onPressed, String tooltip = 'Ver custos'})
      : this._(_ActionKind.valorUnitario, icon: Icons.query_stats_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Seta para baixo: baixa o arquivo (ex.: imagem do catálogo).
  const AppActionIconButton.baixar({required VoidCallback? onPressed, String tooltip = 'Baixar'})
      : this._(_ActionKind.baixar, icon: Icons.download_rounded, tooltip: tooltip, onPressed: onPressed);

  /// Receita: liga/desliga o estoque próprio do que ela faz. Ligado = verde-jade;
  /// desligado = neutro apagado.
  const AppActionIconButton.controlarEstoque({required bool ligado, required VoidCallback? onPressed})
      : this._(
          ligado ? _ActionKind.estoqueLigado : _ActionKind.estoqueDesligado,
          icon: Icons.inventory_2_outlined,
          tooltip: ligado ? 'Controla estoque (clique para desligar)' : 'Controlar estoque',
          onPressed: onPressed,
        );

  /// Bloco de notas: mostra a observação do registro (só exibir quando houver).
  const AppActionIconButton.observacao({required VoidCallback? onPressed, String tooltip = 'Ver observação'})
      : this._(_ActionKind.observacao, icon: Icons.sticky_note_2_outlined, tooltip: tooltip, onPressed: onPressed);

  final _ActionKind _kind;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  double? get _tamanhoIcone => switch (_kind) {
        _ActionKind.precoVenda => 28,
        _ActionKind.imagens || _ActionKind.imagensVazio => 26,
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final (Color fg, Color bg) = switch (_kind) {
      _ActionKind.edit => (cs.primary, cs.primaryContainer.withValues(alpha: 0.55)),
      _ActionKind.visualizar => (cs.secondary, cs.secondary.withValues(alpha: 0.20)),
      _ActionKind.avancar => (cs.tertiary, cs.tertiary.withValues(alpha: 0.22)),
      _ActionKind.chamarEntregador => (cs.tertiary, cs.tertiary.withValues(alpha: 0.22)),
      _ActionKind.enviarLink => () {
          final c = isDark ? AppStatusColors.precoVendaActionDark : AppStatusColors.precoVendaBackground;
          return (c, c.withValues(alpha: 0.22));
        }(),
      _ActionKind.atualizar => (cs.onSurface.withValues(alpha: 0.75), cs.onSurface.withValues(alpha: 0.10)),
      _ActionKind.reativar => (cs.tertiary, cs.tertiary.withValues(alpha: 0.22)),
      _ActionKind.reembolso => () {
          final c = isDark ? AppStatusColors.precoVendaActionDark : AppStatusColors.precoVendaBackground;
          return (c, c.withValues(alpha: 0.22));
        }(),
      _ActionKind.voltarEtapa => (cs.onSurface.withValues(alpha: 0.75), cs.onSurface.withValues(alpha: 0.10)),
      _ActionKind.cancelar => () {
          final c = isDark ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight;
          return (c, c.withValues(alpha: 0.20));
        }(),
      _ActionKind.delete => (cs.error, cs.errorContainer.withValues(alpha: 0.65)),
      // Sem tertiary/secondaryContainer no tema: fundo = a própria cor, translúcida.
      _ActionKind.ingredientes => (cs.tertiary, cs.tertiary.withValues(alpha: 0.20)),
      _ActionKind.materiais => () {
          final c = isDark ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight;
          return (c, c.withValues(alpha: 0.20));
        }(),
      // Fundo azul-petróleo com ícone dourado-mel (tom claro, para contraste
      // sobre o fundo escuro do botão nos dois temas).
      _ActionKind.observacao => (AppStatusColors.observacaoActionDark, AppStatusColors.observacaoBackground),
      _ActionKind.copiar => (cs.onSurface, cs.onSurface.withValues(alpha: 0.10)),
      _ActionKind.pdf => (cs.secondary, cs.secondary.withValues(alpha: 0.20)),
      _ActionKind.imagens || _ActionKind.comprovante => (cs.tertiary, cs.tertiary.withValues(alpha: 0.20)),
      // Sem imagem: âmbar (chama atenção para adicionar), sem parecer desabilitado.
      _ActionKind.imagensVazio || _ActionKind.comprovanteVazio => () {
          final c = isDark ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight;
          return (c, c.withValues(alpha: 0.20));
        }(),
      _ActionKind.valorUnitario => (cs.secondary, cs.secondary.withValues(alpha: 0.20)),
      _ActionKind.baixar => (cs.primary, cs.primaryContainer.withValues(alpha: 0.55)),
      _ActionKind.estoqueLigado => () {
          final c = isDark ? AppStatusColors.precoVendaActionDark : AppStatusColors.precoVendaBackground;
          return (c, c.withValues(alpha: 0.25));
        }(),
      _ActionKind.estoqueDesligado => (cs.onSurface.withValues(alpha: 0.55), cs.onSurface.withValues(alpha: 0.06)),
      _ActionKind.precoVenda => () {
          final c = isDark ? AppStatusColors.precoVendaActionDark : AppStatusColors.precoVendaBackground;
          return (c, c.withValues(alpha: 0.20));
        }(),
    };

    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      // Preço de venda e imagens: o desenho fica pequeno no tamanho padrão;
      // ícone maior com menos margem, mantendo o botão do mesmo tamanho
      // (ícone + 2 × margem = 44). Imagens em 26: o desenho ocupa mais o
      // quadrado que a etiqueta de preço e, em 28, parecia maior que ela.
      icon: Icon(icon, color: fg, size: _tamanhoIcone),
      style: IconButton.styleFrom(
        backgroundColor: bg,
        padding: EdgeInsets.all(_tamanhoIcone == null ? 10 : (44 - _tamanhoIcone!) / 2),
        minimumSize: const Size(40, 40),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        splashFactory: NoSplash.splashFactory,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      ),
    );
  }
}
