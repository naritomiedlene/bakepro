import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bakepro/models/app_user.dart';
import 'package:bakepro/services/acesso/acesso_service.dart';
import 'package:bakepro/services/acesso/funcoes_app.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AppSessionController extends ChangeNotifier {
  bool _initialized = false;
  AppUser? _profile;
  bool _mustChangePassword = false;
  String? _empresaNome;
  String? _empresaLogoUrl;
  Uint8List? _empresaLogoBytes;
  String? _empresaLogoMime;

  /// Chave do login antigo (email salvo no aparelho); só é apagada.
  static const _prefsKeyEmailAntigo = 'session_email';
  String? _email;
  StreamSubscription<AuthState>? _authSub;

  bool get isInitialized => _initialized;
  bool get isSignedIn => _profile != null;
  AppUser? get profile => _profile;

  /// Empresa em uso: a escolhida no filtro (só administrador da plataforma)
  /// ou a do próprio usuário.
  int? get empresaId => _empresaFiltro ?? _profile?.empresaId;

  int? _empresaFiltro;

  /// Empresa escolhida no filtro das telas; null = todas as empresas.
  int? get empresaFiltro => _empresaFiltro;

  /// As listas devem trazer todas as empresas? (administrador da plataforma
  /// sem empresa escolhida no filtro)
  bool get todasEmpresas => isSuperAdmin && _empresaFiltro == null;

  /// Troca a empresa do filtro. A partir daí o app todo trabalha com ela
  /// (listas, inclusões, relatórios e o nome/logo do topo).
  Future<void> filtrarEmpresa(int? id, {String? nome}) async {
    if (!isSuperAdmin || id == _empresaFiltro) return;
    _empresaFiltro = id;
    final cabecalho = _refreshEmpresaHeader();
    _empresaNome = nome;
    notifyListeners();
    await cabecalho;
    notifyListeners();
  }

  AcessoUsuario _acesso = const AcessoUsuario(ativo: true);

  /// Perfil de acesso do usuário (nome), se houver.
  String? get perfilNome => _acesso.perfilNome;
  int? get perfilId => _acesso.perfilId;

  /// As tabelas de perfil já existem no banco?
  bool get controlePerfilAtivo => _acesso.ativo;

  /// O usuário logado pode usar a função [chave] (ver `FuncoesApp`)?
  bool podeAcessar(String chave) {
    final f = FuncoesApp.porChave[chave];
    if (f == null) return false;
    if (f.nivel == NivelFuncao.admin && !isAdminEmpresa) return false;
    if (f.nivel == NivelFuncao.plataforma && !isSuperAdmin) return false;
    if (!_acesso.ativo) return !AcessoService.telasDoControle.contains(chave);
    // Administrador da plataforma nunca fica trancado para fora dos perfis.
    if (isSuperAdmin && (_acesso.perfilId == null || PerfilTipo.semprePlataforma.contains(chave))) return true;
    return _acesso.chaves.contains(chave);
  }

  /// Menus do usuário, só com as funções liberadas e exibidas; menu vazio não
  /// aparece.
  List<MenuAcesso> get menus {
    bool aparece(FuncaoAcesso f) => f.app != null && f.exibir && podeAcessar(f.chave);
    return [
      for (final m in _acesso.menus)
        if (m.funcoes.any(aparece)) m.comFuncoes([...m.funcoes.where(aparece)]),
    ];
  }

  /// Tela do menu onde a função [chave] aparece (para o botão Voltar).
  String rotaDoMenu(String chave) => menus.where((m) => m.funcoes.any((f) => f.chave == chave)).firstOrNull?.rota ?? '/';

  String? get email => _email;
  Future<void>? _logoCarregado;

  /// Termina quando o logo da empresa acabou de carregar (com ou sem logo).
  Future<void> get logoCarregado => _logoCarregado ?? Future<void>.value();

  String? get empresaNome => _empresaNome;
  String? get empresaLogoUrl => _empresaLogoUrl;
  Uint8List? get empresaLogoBytes => _empresaLogoBytes;
  String? get empresaLogoMime => _empresaLogoMime;
  String get empresaLabel {
    final nome = (_empresaNome ?? '').trim();
    if (nome.isNotEmpty) return nome;
    final id = empresaId;
    if (id != null) return 'Empresa #$id';
    return 'Admin';
  }
  /// A (Administrador) ou E (Administrador da Empresa)
  bool get isAdminEmpresa {
    final tipo = (_profile?.tipoUsuario ?? '').trim().toUpperCase();
    return tipo == 'A' || tipo == 'E';
  }

  /// Administrador geral (nível sistema).
  ///
  /// Usado quando queremos permitir trocar/selecionar empresa livremente.
  bool get isSuperAdmin {
    final tipo = (_profile?.tipoUsuario ?? '').trim().toUpperCase();
    return tipo == 'A';
  }

  /// Mantido por compatibilidade com código existente.
  bool get isAdministrador => isAdminEmpresa;
  bool get mustChangePassword => _mustChangePassword;

  /// Login pelo Supabase Auth: a sessão (token) fica guardada pelo próprio
  /// Supabase no aparelho e é renovada sozinha. O perfil vem de `usuario`
  /// pela coluna `authid`.
  Future<void> start() async {
    try {
      _authSub ??= SupabaseConfig.auth.onAuthStateChange.listen((data) {
        // Sessão encerrada/expirada (ou saída em outra aba): limpa o perfil.
        if (data.event == AuthChangeEvent.signedOut && _profile != null) {
          _limparEstado();
          notifyListeners();
        }
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKeyEmailAntigo);
      if (SupabaseConfig.auth.currentSession != null) {
        await _refreshProfile();
      }
    } catch (e) {
      debugPrint('AppSessionController.start failed: $e');
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  Future<void> signInWithEmailPassword({required String email, required String password}) async {
    final normalizedEmail = email.trim().toLowerCase();
    if (normalizedEmail.isEmpty || password.isEmpty) {
      throw Exception('Email/senha inválidos.');
    }

    try {
      try {
        await SupabaseConfig.auth.signInWithPassword(email: normalizedEmail, password: password);
      } on AuthException catch (e) {
        debugPrint('signInWithPassword failed: ${e.message} (${e.statusCode})');
        throw Exception('Email/senha inválidos.');
      }

      final row = await _carregarUsuarioLogado();
      if (row == null) {
        await _encerrarSessaoAuth();
        throw Exception('Usuário sem cadastro no BakePro. Fale com o administrador.');
      }

      final status = (row['status']?.toString() ?? '').trim().toUpperCase();
      if (status.isNotEmpty && status != 'A') {
        await _encerrarSessaoAuth();
        throw Exception('Usuário inativo.');
      }

      final user = AppUser.fromJson(row);
      final acesso = await AcessoService.carregarDoUsuario(user.usuarioId);
      _email = normalizedEmail;
      _profile = user;
      _acesso = acesso;
      _empresaFiltro = null;
      _mustChangePassword = user.dataPrimeiroAcesso == null;
      await _refreshEmpresaHeader();
    } catch (e) {
      debugPrint('AppSessionController.signInWithEmailPassword failed: $e');
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    try {
      _limparEstado();
      notifyListeners();
      await _encerrarSessaoAuth();
    } catch (e) {
      debugPrint('AppSessionController.signOut failed: $e');
      rethrow;
    }
  }

  void _limparEstado() {
    _email = null;
    _profile = null;
    _acesso = const AcessoUsuario(ativo: true);
    _empresaFiltro = null;
    _mustChangePassword = false;
    _empresaNome = null;
    _empresaLogoUrl = null;
    _empresaLogoBytes = null;
    _empresaLogoMime = null;
  }

  Future<void> _encerrarSessaoAuth() async {
    try {
      await SupabaseConfig.auth.signOut();
    } catch (e) {
      // Sem rede: a sessão local é apagada mesmo assim.
      debugPrint('Supabase signOut failed: $e');
    }
  }

  /// Linha de `usuario` ligada à conta logada no Supabase Auth.
  Future<Map<String, dynamic>?> _carregarUsuarioLogado() async {
    final authId = SupabaseConfig.auth.currentUser?.id;
    if (authId == null) return null;
    return SupabaseService.selectSingle(
      'usuario',
      select: 'usuarioid, empresaid, tipousuario, nome, sobrenome, email, status, dataprimeiroacesso',
      filters: {'authid': authId},
    );
  }

  Future<void> reloadProfile() async => _refreshProfile();

  Future<void> markPasswordChanged() async {
    _mustChangePassword = false;
    notifyListeners();
  }

  Future<void> _refreshProfile() async {
    if (SupabaseConfig.auth.currentSession == null) {
      _limparEstado();
      notifyListeners();
      return;
    }

    try {
      final row = await _carregarUsuarioLogado();

      if (row == null) {
        debugPrint('No usuario row for the signed-in account; signing out.');
        await signOut();
        return;
      }

      final user = AppUser.fromJson(row);
      debugPrint('Loaded usuario profile: usuarioId=${user.usuarioId} empresaId=${user.empresaId} tipousuario=${user.tipoUsuario}');
      if ((user.status ?? '').toUpperCase() != 'A') {
        debugPrint('User is not active (status=${user.status}); signing out.');
        await signOut();
        return;
      }

      final acesso = await AcessoService.carregarDoUsuario(user.usuarioId);
      _email = user.email.trim().toLowerCase();
      _profile = user;
      _acesso = acesso;
      _mustChangePassword = user.dataPrimeiroAcesso == null;
      await _refreshEmpresaHeader();
    } catch (e) {
      debugPrint('Failed to refresh usuario profile: $e');
      // Keep previous state if any.
    } finally {
      notifyListeners();
    }
  }

  Future<void> _refreshEmpresaHeader() async {
    _empresaNome = null;
    _empresaLogoUrl = null;
    _empresaLogoBytes = null;
    _empresaLogoMime = null;

    final empresaId = this.empresaId;
    if (empresaId == null) return;

    // Só o nome (rápido): o login espera por isto. O logo fica em base64 na
    // própria linha da empresa (pode ter alguns MB) e carrega em segundo plano,
    // senão o login fica parado em "Entrando…" até baixar a imagem inteira.
    try {
      final empresaRow = await SupabaseService.selectSingle(
        'empresa',
        select: 'nomefantasia, razaosocial, logo_mime',
        filters: {'empresaid': empresaId},
      );
      // Saiu ou trocou de empresa enquanto carregava.
      if (this.empresaId != empresaId) return;

      final nomeFantasia = empresaRow?['nomefantasia']?.toString().trim();
      final razaoSocial = empresaRow?['razaosocial']?.toString().trim();
      final resolved = (nomeFantasia != null && nomeFantasia.isNotEmpty) ? nomeFantasia : razaoSocial;
      if (resolved != null && resolved.isNotEmpty) {
        _empresaNome = resolved;
      }

      final rawMime = empresaRow?['logo_mime']?.toString().trim();
      if (rawMime != null && rawMime.isNotEmpty && rawMime.toLowerCase() != 'null') {
        _empresaLogoMime = rawMime;
      }
    } catch (e) {
      debugPrint('Failed to load empresa name for empresaId=$empresaId: $e');
    }

    unawaited(_logoCarregado = _carregarLogoEmpresa(empresaId));
  }

  /// Logo da empresa em segundo plano (`logo_base64`, com `logo` como reserva).
  /// Ao terminar, avisa a tela para mostrar o logo.
  Future<void> _carregarLogoEmpresa(int empresaId) async {
    try {
      Uint8List? bytes;
      for (final coluna in const ['logo_base64', 'logo']) {
        final row = await SupabaseService.selectSingle('empresa', select: coluna, filters: {'empresaid': empresaId});
        final v = row?[coluna]?.toString().trim();
        if (v == null || v.isEmpty || v.toLowerCase() == 'null') continue;
        final lower = v.toLowerCase();
        if (lower.startsWith('http://') || lower.startsWith('https://')) {
          if (this.empresaId != empresaId) return;
          _empresaLogoUrl = v;
          notifyListeners();
          return;
        }
        try {
          bytes = base64Decode(v);
          break;
        } catch (e) {
          debugPrint('Failed to decode empresa $coluna for empresaId=$empresaId: $e');
        }
      }
      // O usuário pode ter saído ou trocado de empresa enquanto baixava.
      if (bytes == null || this.empresaId != empresaId) return;
      _empresaLogoBytes = bytes;
      notifyListeners();
    } catch (e) {
      debugPrint('Failed to load empresa logo for empresaId=$empresaId: $e');
    }
  }


  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }
}
