import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Autorização recusada: [mensagem] vai para a tela.
class AutorizacaoAdminException implements Exception {
  const AutorizacaoAdminException(this.mensagem);
  final String mensagem;
}

/// Confere e-mail e senha de um administrador (como no login) e devolve o
/// nome dele. Vale o administrador da empresa do pedido (tipo E) ou o
/// administrador geral (tipo A). Usado para cancelar/excluir pedido Delivery.
Future<String> conferirAdministrador({required String email, required String senha, int? empresaId}) async {
  // A senha é conferida no banco (função app_conferir_senha_admin), contra a
  // conta do Supabase Auth; o app nunca lê senha de ninguém.
  return _autorizarNoBanco('app_conferir_senha_admin', email: email, senha: senha, params: {'p_empresaid': empresaId});
}

/// Desfaz o reembolso do pedido com a senha de um administrador: o banco
/// confere e grava na mesma operação (sql/pedido_desfazer_reembolso_so_admin.sql).
/// Devolve o nome de quem autorizou.
Future<String> desfazerReembolsoComSenha({required int pedidoId, required String email, required String senha}) =>
    _autorizarNoBanco('app_desfazer_reembolso', email: email, senha: senha, params: {'p_pedidoid': pedidoId});

/// Apaga todos os lotes e o histórico de estoque da empresa com a senha de um
/// administrador: o banco confere e apaga na mesma operação (sql/estoque_zerar.sql).
/// Devolve o nome de quem autorizou.
Future<String> zerarEstoqueComSenha({required int empresaId, required String email, required String senha}) =>
    _autorizarNoBanco('app_estoque_zerar',
        email: email, senha: senha, params: {'p_empresaid': empresaId}, falha: 'Não foi possível zerar agora. Nada foi apagado.');

/// Chama a função do banco que confere e-mail e senha de um administrador.
Future<String> _autorizarNoBanco(
  String funcao, {
  required String email,
  required String senha,
  required Map<String, dynamic> params,
  String falha = 'Não foi possível conferir a senha agora. Tente novamente.',
}) async {
  final e = email.trim().toLowerCase();
  if (e.isEmpty || senha.isEmpty) {
    throw const AutorizacaoAdminException('Informe o e-mail e a senha de um administrador para autorizar.');
  }
  final Map<String, dynamic> r;
  try {
    final res = await SupabaseConfig.client.rpc(funcao, params: {'p_email': e, 'p_senha': senha, ...params});
    r = res is Map ? Map<String, dynamic>.from(res) : const {};
  } catch (err) {
    debugPrint('Autorização de administrador: falha ao conferir a senha: $err');
    throw AutorizacaoAdminException(falha);
  }
  if (r['ok'] == true) {
    final nome = r['nome']?.toString().trim() ?? '';
    return nome.isEmpty ? e : nome;
  }
  if (r['motivo'] == 'sem_reembolso') {
    throw const AutorizacaoAdminException('Este pedido não tem mais reembolso registrado. Atualize a lista.');
  }
  if (r['motivo'] == 'nao_admin') {
    throw const AutorizacaoAdminException('Este usuário não é administrador da empresa: não pode autorizar.');
  }
  throw const AutorizacaoAdminException('E-mail ou senha do administrador inválidos.');
}

/// E-mail do administrador da empresa (tipo E, ativo), quando há um só: já vem
/// preenchido na autorização e basta digitar a senha. Vários ou falha: null.
Future<String?> emailDoUnicoAdministrador(int? empresaId) async {
  if (empresaId == null) return null;
  try {
    final rows = await SupabaseService.select('usuario', select: 'email, tipousuario, status', filters: {'empresaid': empresaId});
    String campo(Map<String, dynamic> r, String c) => r[c]?.toString().trim() ?? '';
    final emails = [
      for (final r in rows)
        if (campo(r, 'tipousuario').toUpperCase() == 'E' && campo(r, 'status').toUpperCase() == 'A' && campo(r, 'email').isNotEmpty)
          campo(r, 'email'),
    ];
    return emails.length == 1 ? emails.single : null;
  } catch (e) {
    debugPrint('Autorização de administrador: falha ao buscar o administrador: $e');
    return null;
  }
}

/// Campos de e-mail e senha do administrador (o e-mail do administrador
/// logado já vem preenchido; a senha é sempre digitada).
class CamposAutorizacaoAdmin extends StatefulWidget {
  const CamposAutorizacaoAdmin({
    super.key,
    required this.email,
    required this.senha,
    this.habilitado = true,
    this.onMudou,
    this.onEnviar,
  });

  final TextEditingController email;
  final TextEditingController senha;
  final bool habilitado;
  final VoidCallback? onMudou;
  final VoidCallback? onEnviar;

  @override
  State<CamposAutorizacaoAdmin> createState() => _CamposAutorizacaoAdminState();
}

class _CamposAutorizacaoAdminState extends State<CamposAutorizacaoAdmin> {
  bool _senhaVisivel = false;

  @override
  void initState() {
    super.initState();
    final session = context.read<AppSessionController>();
    if (widget.email.text.isEmpty && session.isAdminEmpresa) widget.email.text = session.email ?? '';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: widget.email,
          enabled: widget.habilitado,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'E-mail *', prefixIcon: Icon(Icons.admin_panel_settings_rounded)),
          onChanged: (_) => widget.onMudou?.call(),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: widget.senha,
          enabled: widget.habilitado,
          obscureText: !_senhaVisivel,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'Senha *',
            prefixIcon: const Icon(Icons.lock_rounded),
            suffixIcon: IconButton(
              tooltip: _senhaVisivel ? 'Ocultar senha' : 'Mostrar senha',
              icon: Icon(_senhaVisivel ? Icons.visibility_off_rounded : Icons.visibility_rounded),
              onPressed: () => setState(() => _senhaVisivel = !_senhaVisivel),
            ),
          ),
          onChanged: (_) => widget.onMudou?.call(),
          onSubmitted: (_) => widget.onEnviar?.call(),
        ),
      ],
    );
  }
}

/// Pede e-mail e senha de um administrador antes de uma ação no pedido (ex.:
/// Delivery, desfazer reembolso). [emailSugerido] já vem preenchido.
/// Com [autorizar], a senha é conferida por ele (que já executa a ação). Devolve
/// o nome de quem autorizou, ou null se desistiu.
/// [conteudo] aparece antes do texto. Com [ciente], é preciso marcar a caixa para confirmar.
Future<String?> mostrarAutorizacaoAdmin(
  BuildContext context, {
  required String titulo,
  required String texto,
  required String confirmar,
  int? empresaId,
  String? emailSugerido,
  Widget? conteudo,
  String? ciente,
  Future<String> Function(String email, String senha)? autorizar,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _AutorizacaoAdminDialog(
        titulo: titulo,
        texto: texto,
        confirmar: confirmar,
        empresaId: empresaId,
        emailSugerido: emailSugerido,
        conteudo: conteudo,
        ciente: ciente,
        autorizar: autorizar,
      ),
    );

class _AutorizacaoAdminDialog extends StatefulWidget {
  const _AutorizacaoAdminDialog({
    required this.titulo,
    required this.texto,
    required this.confirmar,
    this.empresaId,
    this.emailSugerido,
    this.conteudo,
    this.ciente,
    this.autorizar,
  });

  final String titulo;
  final String texto;
  final String confirmar;
  final int? empresaId;
  final String? emailSugerido;
  final Widget? conteudo;
  final String? ciente;
  final Future<String> Function(String email, String senha)? autorizar;

  @override
  State<_AutorizacaoAdminDialog> createState() => _AutorizacaoAdminDialogState();
}

class _AutorizacaoAdminDialogState extends State<_AutorizacaoAdminDialog> {
  late final _email = TextEditingController(text: widget.emailSugerido ?? '');
  final _senha = TextEditingController();
  bool _conferindo = false;
  late bool _ciente = widget.ciente == null;
  String? _erro;

  @override
  void dispose() {
    _email.dispose();
    _senha.dispose();
    super.dispose();
  }

  Future<void> _confirmar() async {
    if (_conferindo || !_ciente) return;
    setState(() {
      _conferindo = true;
      _erro = null;
    });
    try {
      final nome = await (widget.autorizar?.call(_email.text, _senha.text) ??
          conferirAdministrador(email: _email.text, senha: _senha.text, empresaId: widget.empresaId));
      if (mounted) Navigator.of(context).pop(nome);
    } on AutorizacaoAdminException catch (e) {
      if (mounted) setState(() => _erro = e.mensagem);
    } finally {
      if (mounted) setState(() => _conferindo = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text(widget.titulo),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.conteudo != null) widget.conteudo!,
              if (widget.ciente != null)
                CheckboxListTile(
                  value: _ciente,
                  onChanged: _conferindo ? null : (v) => setState(() => _ciente = v ?? false),
                  title: Text(widget.ciente!, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                ),
              Text(widget.texto, style: t.bodyMedium),
              const SizedBox(height: AppSpacing.md),
              CamposAutorizacaoAdmin(
                email: _email,
                senha: _senha,
                habilitado: !_conferindo,
                onMudou: () => setState(() => _erro = null),
                onEnviar: _confirmar,
              ),
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(
          onPressed: _conferindo || !_ciente ? null : _confirmar,
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          child: Text(_conferindo ? 'Conferindo…' : widget.confirmar),
        ),
      ],
    );
  }
}
