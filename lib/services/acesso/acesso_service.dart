import 'package:bakepro/services/acesso/funcoes_app.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Função do sistema (tabela `funcao`).
class FuncaoAcesso {
  const FuncaoAcesso({required this.id, required this.chave, required this.nome, this.grupo, this.ordem = 0, this.exibir = true});
  final int id;
  final String chave;
  final String nome;

  /// Subtítulo que agrupa funções dentro do menu; null = sem grupo.
  final String? grupo;
  final int ordem;

  /// false = não aparece no menu (o acesso continua sendo o do perfil).
  final bool exibir;

  /// Tela do app; null se o app ainda não conhece esta função.
  FuncaoApp? get app => FuncoesApp.porChave[chave];
}

/// Menu (tabela `menu`) com as funções dele, na ordem de exibição.
class MenuAcesso {
  const MenuAcesso({required this.id, required this.chave, required this.nome, required this.funcoes});
  final int id;
  final String chave;
  final String nome;
  final List<FuncaoAcesso> funcoes;

  MenuApp? get app => FuncoesApp.menuPorChave[chave];

  /// Tela com a lista de funções do menu.
  String get rota => app?.rota ?? '/menu/$chave';

  /// Funções separadas pelo grupo, na ordem em que aparecem.
  Map<String?, List<FuncaoAcesso>> get grupos {
    final r = <String?, List<FuncaoAcesso>>{};
    for (final f in funcoes) {
      (r[f.grupo] ??= []).add(f);
    }
    return r;
  }

  MenuAcesso comFuncoes(List<FuncaoAcesso> f) => MenuAcesso(id: id, chave: chave, nome: nome, funcoes: f);
}

/// Tipos de perfil (`perfil.tipo`).
class PerfilTipo {
  static const plataforma = 'P';
  static const empresa = 'A';
  static const usuario = 'U';

  static String label(String? tipo) => switch (tipo) {
        plataforma => 'Administrativo da plataforma',
        empresa => 'Administrativo da empresa',
        _ => 'Usuário',
      };

  /// O perfil deste tipo pode ter a função?
  static bool permite(String? tipo, FuncaoAcesso f) => switch (f.app?.nivel ?? NivelFuncao.todos) {
        NivelFuncao.todos => true,
        NivelFuncao.admin => tipo == plataforma || tipo == empresa,
        NivelFuncao.plataforma => tipo == plataforma,
      };

  /// Sempre liberadas no perfil da plataforma: sem elas ninguém conseguiria
  /// devolver um acesso tirado por engano.
  static const semprePlataforma = {'usuario', 'perfil', 'perfilfuncao', 'funcao'};
}

/// O que o usuário logado pode acessar.
class AcessoUsuario {
  const AcessoUsuario({required this.ativo, this.perfilId, this.perfilNome, this.menus = const [], this.chaves = const {}});

  /// false = banco ainda sem as tabelas de perfil (sql/controle_acesso.sql):
  /// vale só a regra antiga, pelo tipo do usuário.
  final bool ativo;
  final int? perfilId;
  final String? perfilNome;

  /// Todos os menus e funções do sistema (sem filtrar pelo perfil).
  final List<MenuAcesso> menus;

  /// Chaves das funções marcadas no perfil.
  final Set<String> chaves;
}

class AcessoService {
  /// Telas que só existem com as tabelas de perfil no banco.
  static const telasDoControle = {'perfil', 'perfilfuncao', 'funcao'};

  /// Menus e funções do sistema, na ordem da tela.
  static Future<List<MenuAcesso>> carregarMenus() async {
    try {
      final rows = await SupabaseConfig.client
          .from('menu')
          .select('menuid,chave,nome,ordem,funcao(funcaoid,chave,nome,ordem,grupo,exibirmenu)');
      return lerMenus(rows);
    } on PostgrestException catch (e) {
      if (e.code != '42703') rethrow;
      // Banco ainda sem sql/menu_fixo.sql: os quatro menus como vêm no app,
      // com as funções que já existem no banco.
      debugPrint('Menu fixo ainda não criado no banco: ${e.message}');
      final rows = await SupabaseConfig.client.from('funcao').select('funcaoid,chave,nome');
      final porChave = {for (final r in rows) r['chave'].toString(): r};
      return [
        for (final (i, m) in FuncoesApp.menus.indexed)
          MenuAcesso(id: -1 - i, chave: m.chave, nome: m.nome, funcoes: [
            for (final f in m.funcoes)
              if (porChave[f.chave] case final r?)
                FuncaoAcesso(id: (r['funcaoid'] as num).toInt(), chave: f.chave, nome: r['nome'].toString(), grupo: f.grupo),
          ]),
      ];
    }
  }

  @visibleForTesting
  static List<MenuAcesso> lerMenus(List<Map<String, dynamic>> rows) {
    int ordenar(Map a, Map b) => ((a['ordem'] as num?) ?? 0).compareTo((b['ordem'] as num?) ?? 0);
    return [
      for (final m in [...rows]..sort(ordenar))
        MenuAcesso(
          id: (m['menuid'] as num).toInt(),
          chave: m['chave'].toString(),
          nome: m['nome'].toString(),
          funcoes: [
            for (final f in List<Map<String, dynamic>>.from(m['funcao'] as List? ?? const [])..sort(ordenar))
              FuncaoAcesso(
                id: (f['funcaoid'] as num).toInt(),
                chave: f['chave'].toString(),
                nome: f['nome'].toString(),
                grupo: f['grupo']?.toString(),
                ordem: ((f['ordem'] as num?) ?? 0).toInt(),
                exibir: f['exibirmenu'] != false,
              ),
          ],
        ),
    ];
  }

  /// Sem as tabelas no banco: menus e nomes que já vêm no app.
  static AcessoUsuario semControle() => AcessoUsuario(ativo: false, menus: [
        for (final (i, m) in FuncoesApp.menus.indexed)
          MenuAcesso(id: i, chave: m.chave, nome: m.nome, funcoes: [
            for (final f in m.funcoes)
              if (!telasDoControle.contains(f.chave)) FuncaoAcesso(id: 0, chave: f.chave, nome: f.nome, grupo: f.grupo),
          ]),
      ]);

  /// Perfil do usuário e as funções dele. Perfil inativo ou não informado =
  /// nenhuma função.
  static Future<AcessoUsuario> carregarDoUsuario(int usuarioId) async {
    final Map<String, dynamic>? row;
    try {
      // Sem maybeSingle(): com ele a biblioteca troca o código do erro do
      // banco (42703) pelo do HTTP (400), e o teste abaixo deixaria de valer.
      final rows = await SupabaseConfig.client
          .from('usuario')
          .select('perfilid, perfil:perfilid(nome,status,perfilfuncao(funcaoid))')
          .eq('usuarioid', usuarioId)
          .limit(1);
      row = rows.isEmpty ? null : rows.first;
    } on PostgrestException catch (e) {
      // Coluna/tabela/relação inexistente: o script ainda não foi rodado.
      if (const {'42703', '42P01', 'PGRST200', 'PGRST205'}.contains(e.code)) {
        debugPrint('Controle de acesso por perfil ainda não criado no banco: ${e.message}');
        return semControle();
      }
      rethrow;
    }
    final menus = await carregarMenus();
    final perfil = row?['perfil'] as Map?;
    final ids = <int>{
      if (perfil != null && perfil['status']?.toString().trim().toUpperCase() == 'A')
        for (final pf in perfil['perfilfuncao'] as List? ?? const []) ((pf as Map)['funcaoid'] as num).toInt(),
    };
    return AcessoUsuario(
      ativo: true,
      perfilId: (row?['perfilid'] as num?)?.toInt(),
      perfilNome: perfil?['nome']?.toString(),
      menus: menus,
      chaves: {
        for (final m in menus)
          for (final f in m.funcoes)
            if (ids.contains(f.id)) f.chave,
      },
    );
  }

  /// Altera onde e como a função aparece no menu (só a plataforma grava).
  static Future<void> salvarFuncao(int funcaoId, Map<String, dynamic> dados) async {
    final r = await SupabaseConfig.client.from('funcao').update(dados).eq('funcaoid', funcaoId).select('funcaoid');
    if (r.isEmpty) throw Exception('Nenhuma linha alterada (sem permissão).');
  }

  /// Grava as funções do perfil: só inclui e exclui o que mudou.
  static Future<void> salvarFuncoes({
    required int perfilId,
    required int empresaId,
    required Set<int> antes,
    required Set<int> depois,
  }) async {
    final novas = depois.difference(antes);
    final tiradas = antes.difference(depois);
    if (novas.isNotEmpty) {
      await SupabaseConfig.client.from('perfilfuncao').insert([
        for (final f in novas) {'perfilid': perfilId, 'funcaoid': f, 'empresaid': empresaId},
      ]);
    }
    if (tiradas.isNotEmpty) {
      await SupabaseConfig.client.from('perfilfuncao').delete().eq('perfilid', perfilId).inFilter('funcaoid', tiradas.toList());
    }
  }
}
