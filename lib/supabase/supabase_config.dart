import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart';

/// Generic Supabase configuration template
/// Replace YOUR_ and YOUR_ with your actual values
class SupabaseConfig {
  static const String supabaseUrl = 'https://uiuqdjzgedvcsnubnzhm.supabase.co';
  static const String anonKey = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVpdXFkanpnZWR2Y3NudWJuemhtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODQ3NDE4NjAsImV4cCI6MjEwMDMxNzg2MH0.F8_NrsQjCU8LlNWJT0drGywjtxMN8Sq_buqKSmLc_88';

  static Future<void> initialize() async {
    await Supabase.initialize(
      url: supabaseUrl,
      anonKey: anonKey,
      debug: kDebugMode,
    );
  }

  static SupabaseClient get client => Supabase.instance.client;
  static GoTrueClient get auth => client.auth;
}

/// Generic database service for CRUD operations
class SupabaseService {
  /// Cria/atualiza a conta de login (Supabase Auth) de um usuário pela Edge
  /// Function `usuarios-admin` (só administradores). Sem conta: cria com o
  /// e-mail do cadastro e [senha] (obrigatória). Com conta: atualiza o e-mail
  /// e, se informada, a senha. Retorna null se deu certo, ou a mensagem de erro.
  static Future<String?> sincronizarLoginUsuario({required int usuarioId, String? senha}) async {
    try {
      final res = await SupabaseConfig.client.functions.invoke(
        'usuarios-admin',
        body: {
          'acao': 'sincronizar',
          'usuarioid': usuarioId,
          if (senha != null && senha.isNotEmpty) 'senha': senha,
        },
      );
      final data = res.data;
      if (data is Map && data['ok'] == true) return null;
      if (data is Map && data['erro'] != null) return data['erro'].toString();
      return 'Resposta inesperada da função usuarios-admin.';
    } catch (e) {
      debugPrint('sincronizarLoginUsuario failed: $e');
      final msg = e.toString();
      if (msg.contains('404') || msg.contains('NOT_FOUND') || msg.contains('Failed to fetch')) {
        return 'A função "usuarios-admin" ainda não foi publicada no Supabase (ou não respondeu).';
      }
      return 'Não foi possível atualizar o login do usuário.';
    }
  }

  /// Select multiple records from a table
  static Future<List<Map<String, dynamic>>> select(
    String table, {
    String? select,
    Map<String, dynamic>? filters,
    String? orderBy,
    bool ascending = true,
    int? limit,
  }) async {
    try {
      dynamic query = SupabaseConfig.client.from(table).select(select ?? '*');

      // Apply filters
      if (filters != null) {
        for (final entry in filters.entries) {
          query = query.eq(entry.key, entry.value);
        }
      }

      // Apply ordering
      if (orderBy != null) {
        query = query.order(orderBy, ascending: ascending);
      }

      // Apply limit
      if (limit != null) {
        query = query.limit(limit);
      }

      return await query;
    } catch (e) {
      throw _handleDatabaseError('select', table, e);
    }
  }

  /// Select a single record from a table
  static Future<Map<String, dynamic>?> selectSingle(
    String table, {
    String? select,
    required Map<String, dynamic> filters,
  }) async {
    try {
      dynamic query = SupabaseConfig.client.from(table).select(select ?? '*');

      for (final entry in filters.entries) {
        query = query.eq(entry.key, entry.value);
      }

      return await query.maybeSingle();
    } catch (e) {
      throw _handleDatabaseError('selectSingle', table, e);
    }
  }

  /// Insert a record into a table
  static Future<List<Map<String, dynamic>>> insert(
    String table,
    Map<String, dynamic> data,
  ) async {
    try {
      return await SupabaseConfig.client.from(table).insert(data).select();
    } catch (e) {
      throw _handleDatabaseError('insert', table, e);
    }
  }

  /// Insert multiple records into a table
  static Future<List<Map<String, dynamic>>> insertMultiple(
    String table,
    List<Map<String, dynamic>> data,
  ) async {
    try {
      return await SupabaseConfig.client.from(table).insert(data).select();
    } catch (e) {
      throw _handleDatabaseError('insertMultiple', table, e);
    }
  }

  /// Update records in a table
  static Future<List<Map<String, dynamic>>> update(
    String table,
    Map<String, dynamic> data, {
    required Map<String, dynamic> filters,
  }) async {
    try {
      dynamic query = SupabaseConfig.client.from(table).update(data);

      for (final entry in filters.entries) {
        query = query.eq(entry.key, entry.value);
      }

      return await query.select();
    } catch (e) {
      throw _handleDatabaseError('update', table, e);
    }
  }

  /// Delete records from a table
  static Future<void> delete(
    String table, {
    required Map<String, dynamic> filters,
  }) async {
    try {
      dynamic query = SupabaseConfig.client.from(table).delete();

      for (final entry in filters.entries) {
        query = query.eq(entry.key, entry.value);
      }

      await query;
    } catch (e) {
      throw _handleDatabaseError('delete', table, e);
    }
  }

  /// Get direct table reference for complex queries
  static SupabaseQueryBuilder from(String table) =>
      SupabaseConfig.client.from(table);

  /// Handle database errors
  static Object _handleDatabaseError(
    String operation,
    String table,
    dynamic error,
  ) {
    // BK001: mensagem do próprio banco, em português, para mostrar na tela.
    if (error is PostgrestException && error.code == 'BK001') return error;
    if (error is PostgrestException) {
      return 'Failed to $operation from $table: ${error.message}';
    } else {
      return 'Failed to $operation from $table: ${error.toString()}';
    }
  }
}
