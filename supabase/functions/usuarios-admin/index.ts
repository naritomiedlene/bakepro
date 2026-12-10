// Função "usuarios-admin" (Supabase Edge Function) — BakePro.
//
// Mantém a conta de login (Supabase Auth) dos usuários cadastrados no app.
// Só administradores podem chamar: tipo A (qualquer empresa) ou tipo E
// (usuários da própria empresa, exceto administradores gerais).
//
//   - sincronizar { usuarioid, senha? }
//       Usuário sem conta: cria a conta com o e-mail do cadastro e a senha
//       (obrigatória) e grava usuario.authid.
//       Usuário com conta: atualiza o e-mail e, se veio senha, a senha.
//
// A exclusão não passa por aqui: ao apagar a linha de `usuario`, um gatilho
// do banco apaga a conta (sql/login_seguro_1_contas.sql).
//
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já existem em toda função.
// Resposta sempre HTTP 200 com { ok: true, ... } ou { ok: false, erro }.

import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const SENHA_MINIMA = 8;

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

class Falha extends Error {}

type Usuario = {
  usuarioid: number;
  empresaid: number | null;
  tipousuario: string | null;
  status: string | null;
  email: string | null;
  authid: string | null;
};

function responder(corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), { headers: { ...CORS, "Content-Type": "application/json" } });
}

const tipo = (u: Usuario) => (u.tipousuario ?? "").trim().toUpperCase();
const ativo = (u: Usuario) => (u.status ?? "A").trim().toUpperCase() === "A";

async function carregarUsuario(coluna: "authid" | "usuarioid", valor: string | number): Promise<Usuario | null> {
  const { data, error } = await db
    .from("usuario")
    .select("usuarioid, empresaid, tipousuario, status, email, authid")
    .eq(coluna, valor)
    .maybeSingle();
  if (error) {
    console.error(error);
    throw new Falha("Não foi possível consultar o usuário.");
  }
  return data as Usuario | null;
}

/** Administrador logado que fez a chamada (pelo token do app). */
async function chamador(req: Request): Promise<Usuario> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) throw new Falha("Sessão inválida. Entre de novo no app.");
  const { data, error } = await db.auth.getUser(token);
  if (error || !data?.user) throw new Falha("Sessão inválida. Entre de novo no app.");
  const u = await carregarUsuario("authid", data.user.id);
  if (!u || !ativo(u) || !["A", "E"].includes(tipo(u))) {
    throw new Falha("Só administradores podem alterar o login de usuários.");
  }
  return u;
}

async function acaoSincronizar(admin: Usuario, b: Record<string, unknown>) {
  const usuarioid = Number(b.usuarioid);
  if (!Number.isInteger(usuarioid) || usuarioid <= 0) throw new Falha("Usuário inválido.");
  const senha = typeof b.senha === "string" && b.senha.length > 0 ? b.senha : null;
  if (senha !== null && senha.length < SENHA_MINIMA) {
    throw new Falha(`A senha deve ter pelo menos ${SENHA_MINIMA} caracteres.`);
  }

  const alvo = await carregarUsuario("usuarioid", usuarioid);
  if (!alvo) throw new Falha("Usuário não encontrado.");
  if (tipo(admin) !== "A" && (alvo.empresaid !== admin.empresaid || tipo(alvo) === "A")) {
    throw new Falha("Sem permissão para alterar este usuário.");
  }

  const email = (alvo.email ?? "").trim().toLowerCase();
  if (!email) throw new Falha("O usuário não tem e-mail.");

  if (!alvo.authid) {
    if (!senha) throw new Falha("Informe a senha do novo usuário.");
    const { data, error } = await db.auth.admin.createUser({ email, password: senha, email_confirm: true });
    if (error || !data?.user) {
      console.error(error);
      const msg = (error?.message ?? "").toLowerCase();
      if (msg.includes("already") || msg.includes("exists")) {
        throw new Falha("Já existe uma conta de login com este e-mail.");
      }
      if (msg.includes("password")) throw new Falha("Senha recusada: use uma senha mais forte.");
      throw new Falha("Não foi possível criar o login do usuário.");
    }
    const { error: errUpd } = await db.from("usuario").update({ authid: data.user.id }).eq("usuarioid", usuarioid);
    if (errUpd) {
      console.error(errUpd);
      await db.auth.admin.deleteUser(data.user.id);
      throw new Falha("Não foi possível ligar o login ao usuário.");
    }
    return { ok: true, criado: true };
  }

  const atributos: { email: string; email_confirm: boolean; password?: string } = { email, email_confirm: true };
  if (senha) atributos.password = senha;
  const { error } = await db.auth.admin.updateUserById(alvo.authid, atributos);
  if (error) {
    console.error(error);
    const msg = (error.message ?? "").toLowerCase();
    if (msg.includes("already") || msg.includes("exists")) {
      throw new Falha("Já existe uma conta de login com este e-mail.");
    }
    if (msg.includes("password")) throw new Falha("Senha recusada: use uma senha mais forte.");
    throw new Falha("Não foi possível atualizar o login do usuário.");
  }
  return { ok: true, criado: false };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const admin = await chamador(req);
    const b = await req.json().catch(() => ({}));
    switch (b.acao) {
      case "sincronizar":
        return responder(await acaoSincronizar(admin, b));
      default:
        return responder({ ok: false, erro: `Ação desconhecida: ${b.acao ?? "(vazia)"}` });
    }
  } catch (e) {
    const msg = e instanceof Falha ? e.message : "Erro inesperado na função usuarios-admin.";
    if (!(e instanceof Falha)) console.error(e);
    return responder({ ok: false, erro: msg });
  }
});
