import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/pedidos/autorizacao_admin.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Configurações > Controle de estoque: apaga todos os lotes e o histórico da
/// empresa, para começar de novo. Pede a senha de um administrador.
class EstoqueZerarConfig extends StatefulWidget {
  const EstoqueZerarConfig({super.key, required this.controlado});

  /// Itens ou produtos COM CONTROLE: sem saldo, produzir ou embalar fica barrado.
  final bool controlado;

  @override
  State<EstoqueZerarConfig> createState() => _EstoqueZerarConfigState();
}

class _EstoqueZerarConfigState extends State<EstoqueZerarConfig> {
  bool _abrindo = false;

  /// "31/12/2026 às 17:00, por Ana".
  String? _ultima;
  String? _aviso;
  bool _erro = false;

  @override
  void initState() {
    super.initState();
    _lerUltima();
  }

  Future<void> _lerUltima({bool forcar = false}) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    final v = await ConfiguracaoService.lerTexto(empresaId, ConfiguracaoService.estoqueZerado, forcar: forcar);
    if (mounted) setState(() => _ultima = v);
  }

  Future<void> _abrir() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null || _abrindo) return;
    setState(() {
      _abrindo = true;
      _aviso = null;
    });
    final ResumoZerar resumo;
    try {
      resumo = await EstoqueService.resumoZerar(empresaId);
    } catch (e) {
      debugPrint('Configurações: resumo para zerar o estoque falhou: $e');
      if (mounted) {
        setState(() {
          _abrindo = false;
          _erro = true;
          _aviso = 'Não foi possível consultar o estoque agora. Nada foi apagado.';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _abrindo = false;
      _erro = false;
      if (resumo.lotes == 0) _aviso = 'O estoque já está vazio: não há lotes para apagar.';
    });
    if (resumo.lotes == 0) return;

    final admin = await mostrarAutorizacaoAdmin(
      context,
      titulo: 'Zerar todo o estoque?',
      texto: 'Para autorizar, informe o e-mail e a senha de um administrador.',
      conteudo: _OQueVaiAcontecer(resumo: resumo, controlado: widget.controlado),
      ciente: 'Entendi que os lotes e o histórico serão apagados e não dá para desfazer.',
      confirmar: 'Zerar estoque',
      empresaId: empresaId,
      autorizar: (email, senha) => zerarEstoqueComSenha(empresaId: empresaId, email: email, senha: senha),
    );
    if (admin == null || !mounted) return;
    setState(() => _aviso = 'Estoque zerado. Faça a contagem inicial nas telas de estoque.');
    await _lerUltima(forcar: true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Zerar estoque', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Apaga todos os lotes e o histórico do estoque, de itens e de produtos, para começar de novo com uma contagem inicial. '
            'Antes de apagar, o app mostra o que vai acontecer e pede a senha de um administrador.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (_ultima != null) ...[
            const SizedBox(height: 4),
            Text('Última vez: $_ultima.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: _abrindo ? null : _abrir,
            style: OutlinedButton.styleFrom(foregroundColor: cs.error, side: BorderSide(color: cs.error)),
            icon: const Icon(Icons.delete_forever_rounded),
            label: Text(_abrindo ? 'Consultando…' : 'Zerar estoque'),
          ),
          if (_aviso != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_aviso!, style: t.bodySmall?.copyWith(color: _erro ? cs.error : cs.primary, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}

/// O aviso: o que é apagado, o que fica e o que muda depois.
class _OQueVaiAcontecer extends StatelessWidget {
  const _OQueVaiAcontecer({required this.resumo, required this.controlado});

  final ResumoZerar resumo;
  final bool controlado;

  static String _n(int n, String um, String varios) => '${formatarQuantidade(n)} ${n == 1 ? um : varios}';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    Widget lista(String titulo, IconData icone, Color cor, List<String> linhas) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(titulo, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: cor)),
              for (final l in linhas)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icone, size: 18, color: cor),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text(l, style: t.bodyMedium)),
                    ],
                  ),
                ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AvisoEncomenda('Não dá para desfazer: o que for apagado não volta mais.'),
        lista('Será apagado', Icons.delete_forever_rounded, cs.error, [
          '${_n(resumo.lotes, 'lote', 'lotes')}, ${resumo.comSaldo == 0 ? 'nenhum com saldo' : '${formatarQuantidade(resumo.comSaldo)} com saldo'}. '
              'O saldo de todos os itens e produtos fica em zero.',
          '${_n(resumo.movimentacoes, 'movimentação', 'movimentações')} do histórico, inclusive as perdas e o custo delas.',
        ]),
        lista('Continua igual', Icons.check_circle_outline_rounded, cs.tertiary, const [
          'Cadastros, receitas, locais, estoque mínimo e prazos de validade.',
          'Compras, pedidos, encomendas e produções.',
        ]),
        lista('Depois de zerar', Icons.info_outline_rounded, corAviso(context), [
          if (controlado) 'O estoque está COM CONTROLE: produzir ou embalar fica barrado até você contar o que tem.',
          'Produções já feitas não voltam para "Registrada".',
          'Pedidos já embalados não devolvem nada ao estoque se forem cancelados.',
        ]),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
