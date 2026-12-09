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
  final e = email.trim().toLowerCase();
  if (e.isEmpty || senha.isEmpty) {
    throw const AutorizacaoAdminException('Informe o e-mail e a senha de um administrador para autorizar.');
  }
  final Map<String, dynamic>? u;
  try {
    u = await SupabaseService.selectSingle(
      'usuario',
      select: 'nome, sobrenome, email, empresaid, tipousuario, status, senha',
      filters: {'email': e},
    );
  } catch (err) {
    debugPrint('Autorização de administrador: falha ao consultar usuário: $err');
    throw const AutorizacaoAdminException('Não foi possível conferir a senha agora. Tente novamente.');
  }
  if (u == null || (u['senha']?.toString() ?? '') != senha) {
    throw const AutorizacaoAdminException('E-mail ou senha do administrador inválidos.');
  }
  final status = (u['status']?.toString() ?? '').trim().toUpperCase();
  final tipo = (u['tipousuario']?.toString() ?? '').trim().toUpperCase();
  final empresa = (u['empresaid'] as num?)?.toInt();
  final daEmpresa = tipo == 'A' || (tipo == 'E' && (empresaId == null || empresa == empresaId));
  if ((status.isNotEmpty && status != 'A') || !daEmpresa) {
    throw const AutorizacaoAdminException('Este usuário não é administrador da empresa: não pode autorizar.');
  }
  final nome = [u['nome'], u['sobrenome']].map((v) => v?.toString().trim() ?? '').where((x) => x.isNotEmpty).join(' ');
  return nome.isEmpty ? e : nome;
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

/// Pede e-mail e senha de um administrador antes de uma ação no pedido
/// Delivery. Devolve o nome de quem autorizou, ou null se desistiu.
Future<String?> mostrarAutorizacaoAdmin(
  BuildContext context, {
  required String titulo,
  required String texto,
  required String confirmar,
  int? empresaId,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _AutorizacaoAdminDialog(titulo: titulo, texto: texto, confirmar: confirmar, empresaId: empresaId),
    );

class _AutorizacaoAdminDialog extends StatefulWidget {
  const _AutorizacaoAdminDialog({required this.titulo, required this.texto, required this.confirmar, this.empresaId});

  final String titulo;
  final String texto;
  final String confirmar;
  final int? empresaId;

  @override
  State<_AutorizacaoAdminDialog> createState() => _AutorizacaoAdminDialogState();
}

class _AutorizacaoAdminDialogState extends State<_AutorizacaoAdminDialog> {
  final _email = TextEditingController();
  final _senha = TextEditingController();
  bool _conferindo = false;
  String? _erro;

  @override
  void dispose() {
    _email.dispose();
    _senha.dispose();
    super.dispose();
  }

  Future<void> _confirmar() async {
    if (_conferindo) return;
    setState(() {
      _conferindo = true;
      _erro = null;
    });
    try {
      final nome = await conferirAdministrador(email: _email.text, senha: _senha.text, empresaId: widget.empresaId);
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
          onPressed: _conferindo ? null : _confirmar,
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          child: Text(_conferindo ? 'Conferindo…' : widget.confirmar),
        ),
      ],
    );
  }
}
