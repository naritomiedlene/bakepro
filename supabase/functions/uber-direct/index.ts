// Função "uber-direct" (Supabase Edge Function) — BakePro.
//
// Guarda as chaves da Uber Direct (fora do app) e faz as chamadas à API:
//   - cotar:     preço estimado da entrega (confeitaria → endereço do cliente);
//   - chamar:    cria a entrega de um pedido em "Aguardando despachar";
//   - consultar: atualiza status e link de acompanhamento da entrega;
//   - cancelar:  cancela a entrega na Uber Direct.
//
// Mesmo contrato da função "lalamove" (o app troca só o nome da função).
//
// Segredos (Edge Functions > Secrets no painel do Supabase):
//   UBER_CLIENT_ID       Client ID (Direct Dashboard > Developer)
//   UBER_CLIENT_SECRET   Client Secret (Direct Dashboard > Developer)
//   UBER_CUSTOMER_ID     Customer ID (Direct Dashboard > Developer)
//   UBER_AMBIENTE        teste (padrão) ou producao. Em teste, a entrega é
//                        feita por um entregador simulado (robo courier).
//   UBER_TAMANHO         tamanho do volume: small (padrão), medium, large, xlarge
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já existem em toda função.
//
// Resposta sempre HTTP 200 com { ok: true, ... } ou { ok: false, erro }.

import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const CLIENT_ID = Deno.env.get("UBER_CLIENT_ID") ?? "";
const CLIENT_SECRET = Deno.env.get("UBER_CLIENT_SECRET") ?? "";
const CUSTOMER_ID = Deno.env.get("UBER_CUSTOMER_ID") ?? "";
const PRODUCAO = (Deno.env.get("UBER_AMBIENTE") ?? "teste").toLowerCase().startsWith("prod");
const TAMANHO = (Deno.env.get("UBER_TAMANHO") ?? "small").toLowerCase();
const API = `https://api.uber.com/v1/customers/${encodeURIComponent(CUSTOMER_ID)}`;

/** Único tipo de entrega: a Uber escolhe o veículo. */
const SERVICO = "UBER";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

class Falha extends Error {}

function responder(corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), { headers: { ...CORS, "Content-Type": "application/json" } });
}

// ------------------------------------------------------------ Uber Direct API

// Token OAuth (vale ~30 dias). Guardado enquanto a função está "quente";
// a Uber limita quantos tokens podem ser gerados por hora.
let token: { valor: string; expira: number } | null = null;

async function obterToken(): Promise<string> {
  if (!CLIENT_ID || !CLIENT_SECRET || !CUSTOMER_ID) {
    throw new Falha("Chaves da Uber Direct não configuradas na função (UBER_CLIENT_ID / UBER_CLIENT_SECRET / UBER_CUSTOMER_ID).");
  }
  if (token && token.expira > Date.now() + 60_000) return token.valor;
  const resp = await fetch("https://auth.uber.com/oauth/v2/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: CLIENT_ID,
      client_secret: CLIENT_SECRET,
      grant_type: "client_credentials",
      scope: "eats.deliveries",
    }),
  });
  const json: any = await resp.json().catch(() => null);
  if (!resp.ok || !json?.access_token) {
    console.error(`Uber token -> ${resp.status}: ${JSON.stringify(json)}`);
    throw new Falha("Uber Direct: não foi possível entrar com as chaves configuradas (confira Client ID e Client Secret).");
  }
  token = { valor: json.access_token, expira: Date.now() + Number(json.expires_in ?? 3600) * 1000 };
  return token.valor;
}

/** Chamada autenticada à API. Lança Falha com a mensagem da Uber. */
async function uber(metodo: string, caminho: string, dados?: unknown): Promise<any> {
  const fazer = async () =>
    await fetch(API + caminho, {
      method: metodo,
      headers: {
        "Authorization": `Bearer ${await obterToken()}`,
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
      body: dados === undefined ? undefined : JSON.stringify(dados),
    });
  let resp = await fazer();
  if (resp.status === 401) {
    // Token revogado/expirado: pede outro uma vez.
    token = null;
    resp = await fazer();
  }
  const texto = await resp.text();
  let json: any = null;
  try {
    json = texto ? JSON.parse(texto) : null;
  } catch {
    json = null;
  }
  if (!resp.ok) {
    console.error(`Uber ${metodo} ${caminho} -> ${resp.status}: ${texto}`);
    throw new Falha(`Uber Direct: ${traduzirErro(json?.code, json?.message, resp.status, json?.metadata)}`);
  }
  return json;
}

/** Erros mais comuns da Uber em português; os demais vão como vieram. */
function traduzirErro(codigo: unknown, mensagem: unknown, http: number, detalhes?: unknown): string {
  const c = `${codigo ?? ""}`.toLowerCase();
  const m = `${mensagem ?? ""}`;
  const ml = m.toLowerCase();
  if (c.startsWith("address_undeliverable") || ml.includes("deliverable area")) {
    return "endereço fora da área atendida pela Uber Direct (distância ou região). Tente o Lalamove.";
  }
  if (c === "unknown_location" || ml.includes("unknown location")) {
    return "a Uber não reconheceu o endereço. Confira rua, número e CEP.";
  }
  if (c === "couriers_busy" || ml.includes("couriers are busy")) {
    return "não há entregadores disponíveis agora. Tente de novo em alguns minutos.";
  }
  if (c === "quote_expired" || (ml.includes("quote") && ml.includes("expired"))) {
    return "a cotação expirou. Tente de novo.";
  }
  if (c.startsWith("customer_")) {
    return "a conta da confeitaria na Uber Direct está bloqueada ou limitada. Veja o painel da Uber.";
  }
  if (c === "noncancelable_delivery" || ml.includes("cannot be canceled") || ml.includes("cannot be cancelled")) {
    return "a entrega não pode mais ser cancelada (o entregador já coletou).";
  }
  if (c === "delivery_not_found" || ml.includes("delivery not found")) {
    return "entrega não encontrada na Uber.";
  }
  if (JSON.stringify(detalhes ?? "").includes("test_specifications not allowed")) {
    // UBER_AMBIENTE = teste, mas as chaves são da conta real: não chama
    // entregador de verdade por engano.
    return "as chaves cadastradas são de PRODUÇÃO (conta real), mas UBER_AMBIENTE está como teste. " +
      "Para testar sem custo, cadastre as chaves do modo Test do painel da Uber; para usar de verdade, mude UBER_AMBIENTE para producao.";
  }
  if (c === "invalid_params") {
    // A Uber diz em "metadata" quais campos recusou.
    const campos = detalhes && typeof detalhes === "object" ? JSON.stringify(detalhes) : "";
    return `dados da entrega recusados pela Uber${campos ? `: ${campos}` : "."}`;
  }
  if (http === 401 || http === 403) {
    return "acesso negado. Confira UBER_CLIENT_ID, UBER_CLIENT_SECRET e UBER_CUSTOMER_ID.";
  }
  return m || c || `HTTP ${http}`;
}

// ------------------------------------------------------------ Dados do app

type Local = { lat: number; lng: number; endereco: string };

function telefone(ddd: unknown, numero: unknown): string {
  const d = `${ddd ?? ""}${numero ?? ""}`.replace(/\D/g, "");
  if (!d) return "";
  return d.startsWith("55") && d.length > 11 ? `+${d}` : `+55${d}`;
}

function limpar(v: unknown): string {
  return `${v ?? ""}`.trim();
}

/** Endereço no formato da Uber (texto JSON). */
function enderecoUber(e: { rua: string; complemento?: string; bairro?: string; cidade: string; uf: string; cep?: string }): string {
  const linha1 = [e.rua, e.bairro].map(limpar).filter((s) => s.length > 0).join(" - ");
  const linhas = [linha1, limpar(e.complemento)].filter((s) => s.length > 0);
  return JSON.stringify({
    street_address: linhas,
    city: limpar(e.cidade),
    state: limpar(e.uf),
    zip_code: limpar(e.cep),
    country: "BR",
  });
}

/** Confeitaria: local gravado em Configurações (área de entrega) + endereço da empresa. */
async function origem(empresaId: number) {
  const { data: cfg, error } = await db
    .from("configuracao")
    .select("chave,valor")
    .eq("empresaid", empresaId)
    .in("chave", ["entrega.origem_lat", "entrega.origem_lon"]);
  if (error) throw new Falha("Não foi possível ler as configurações da empresa.");
  const lat = Number(cfg?.find((c) => c.chave === "entrega.origem_lat")?.valor);
  const lng = Number(cfg?.find((c) => c.chave === "entrega.origem_lon")?.valor);
  if (!lat || !lng) {
    throw new Falha("Local da confeitaria não definido. Em Configurações > Área de entrega, localize a confeitaria no mapa.");
  }
  const { data: emp } = await db
    .from("empresa")
    .select("nomefantasia,razaosocial,endereco,numero,complemento,bairro,cidade,cep,dddcelular,celular,uf:ufid(sigla)")
    .eq("empresaid", empresaId)
    .maybeSingle();
  if (!emp) throw new Falha("Empresa não encontrada.");
  const e = emp as any;
  const local: Local = {
    lat,
    lng,
    endereco: enderecoUber({
      rua: `${limpar(e.endereco)} ${limpar(e.numero)}`.trim(),
      complemento: e.complemento,
      bairro: e.bairro,
      cidade: e.cidade,
      uf: e.uf?.sigla ?? "",
      cep: e.cep,
    }),
  };
  return {
    local,
    nome: `${e.nomefantasia || e.razaosocial || "Confeitaria"}`.slice(0, 50),
    fone: telefone(e.dddcelular, e.celular),
  };
}

/** Endereço de entrega do cliente (precisa estar localizado no mapa). */
async function destino(enderecoId: number, empresaId: number) {
  const { data: e } = await db
    .from("clienteendereco")
    .select("empresaid,logradouro,numero,complemento,bairro,cidade,cep,nomecontato,latitude,longitude,uf:ufid(sigla)")
    .eq("clienteenderecoid", enderecoId)
    .maybeSingle();
  if (!e || Number(e.empresaid) !== empresaId) throw new Falha("Endereço de entrega não encontrado.");
  if (!e.latitude || !e.longitude) {
    throw new Falha("O endereço do cliente ainda não foi localizado no mapa. Abra o endereço no cadastro do cliente e salve para localizar.");
  }
  const local: Local = {
    lat: Number(e.latitude),
    lng: Number(e.longitude),
    endereco: enderecoUber({
      rua: `${limpar(e.logradouro)} ${limpar(e.numero)}`.trim(),
      complemento: e.complemento,
      bairro: e.bairro,
      cidade: e.cidade,
      uf: (e as any).uf?.sigla ?? "",
      cep: e.cep,
    }),
  };
  return { local, complemento: limpar(e.complemento), contato: limpar(e.nomecontato) };
}

/** Agendamento só se for no futuro (mais de 40 min); senão, entrega imediata. */
function agendamentoValido(iso?: string): Date | undefined {
  if (!iso) return undefined;
  const d = new Date(iso);
  if (isNaN(d.getTime()) || d.getTime() < Date.now() + 40 * 60 * 1000) return undefined;
  return d;
}

async function cotacao(o: Local, d: Local, foneColeta: string, entregaEm?: Date) {
  const dados: Record<string, unknown> = {
    pickup_address: o.endereco,
    pickup_latitude: o.lat,
    pickup_longitude: o.lng,
    dropoff_address: d.endereco,
    dropoff_latitude: d.lat,
    dropoff_longitude: d.lng,
  };
  if (foneColeta) dados.pickup_phone_number = foneColeta;
  if (entregaEm) {
    // Coleta a partir de 30 min antes do horário combinado com o cliente.
    dados.pickup_ready_dt = new Date(entregaEm.getTime() - 30 * 60 * 1000).toISOString();
    dados.dropoff_deadline_dt = new Date(entregaEm.getTime() + 30 * 60 * 1000).toISOString();
  }
  return await uber("POST", "/delivery_quotes", dados);
}

/** Valores da Uber vêm em centavos. */
function reais(centavos: unknown): number {
  return Math.round(Number(centavos ?? 0)) / 100;
}

function resumoCotacao(q: any) {
  return {
    servico: SERVICO,
    quotationId: q.id,
    total: reais(q.fee),
    moeda: q.currency_type ?? "BRL",
    duracaoMinutos: q.duration ?? null,
    chegadaPrevista: q.dropoff_eta ?? null,
    expiraEm: q.expires ?? null,
  };
}

async function carregarPedido(pedidoId: number) {
  const { data: p } = await db
    .from("pedido")
    .select(
      "pedidoid,empresaid,status,tipopedido,formaentrega,clienteenderecoid,codigoexterno,entregaservico,entregastatus,entregalink," +
        "cliente:clienteid(nome,dddcel,cel),entregarapida:entregarapidaid(nome)",
    )
    .eq("pedidoid", pedidoId)
    .maybeSingle();
  if (!p) throw new Falha("Pedido não encontrado.");
  return p as any;
}

/** Empresa de entrega rápida do pedido (cadastro Entrega Rápida) é a Uber. */
function ehUber(p: any): boolean {
  return `${p.entregarapida?.nome ?? ""}`.toLowerCase().includes("uber");
}

/** Situações em que a entrega na Uber ainda está valendo. */
const ATIVAS = ["pending", "pickup", "pickup_complete", "dropoff"];

// ------------------------------------------------------------ Ações

async function acaoCotar(b: any) {
  const empresaId = Number(b.empresaId);
  const enderecoId = Number(b.clienteEnderecoId);
  if (!empresaId || !enderecoId) throw new Falha("Informe a empresa e o endereço de entrega.");
  const o = await origem(empresaId);
  const d = await destino(enderecoId, empresaId);
  let agendado = agendamentoValido(b.agendadoPara);
  let q: any;
  try {
    q = await cotacao(o.local, d.local, o.fone, agendado);
  } catch (e) {
    if (!agendado) return { ok: true, cotacoes: [{ servico: SERVICO, erro: (e as Error).message }], agendado: null, ambiente: ambiente() };
    // Horário não aceito para agendar: cota para agora.
    agendado = undefined;
    try {
      q = await cotacao(o.local, d.local, o.fone);
    } catch (e2) {
      return { ok: true, cotacoes: [{ servico: SERVICO, erro: (e2 as Error).message }], agendado: null, ambiente: ambiente() };
    }
  }
  return { ok: true, cotacoes: [resumoCotacao(q)], agendado: agendado?.toISOString() ?? null, ambiente: ambiente() };
}

function ambiente() {
  return PRODUCAO ? "producao" : "sandbox";
}

async function acaoChamar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (p.status !== "D") throw new Falha('O entregador só pode ser chamado com o pedido em "Aguardando despachar".');
  if (p.tipopedido !== "B" || p.formaentrega !== "A" || !ehUber(p)) {
    throw new Falha('O pedido não é de entrega por "Entregador de app" com a Uber Direct.');
  }
  if (p.codigoexterno && [...ATIVAS, "delivered"].includes(`${p.entregastatus ?? ""}`)) {
    throw new Falha(`Este pedido já tem entrega na Uber Direct (nº ${p.codigoexterno}).`);
  }
  if (!p.clienteenderecoid) throw new Falha("O pedido não tem endereço de entrega.");
  const o = await origem(Number(p.empresaid));
  const d = await destino(Number(p.clienteenderecoid), Number(p.empresaid));
  if (!o.fone) throw new Falha("Cadastre o celular da empresa (é o contato do entregador na coleta).");
  const foneCliente = telefone(p.cliente?.dddcel, p.cliente?.cel);
  if (!foneCliente) throw new Falha("O cliente não tem celular cadastrado.");

  const q = await cotacao(o.local, d.local, o.fone);
  const obs = [d.complemento && `Complemento: ${d.complemento}`, `Pedido nº ${p.pedidoid}`, "Confeitaria: manter na horizontal, frágil"]
    .filter(Boolean)
    .join(" • ");
  const dados: Record<string, unknown> = {
    quote_id: q.id,
    pickup_name: o.nome,
    pickup_address: o.local.endereco,
    pickup_latitude: o.local.lat,
    pickup_longitude: o.local.lng,
    pickup_phone_number: o.fone,
    pickup_notes: `Pedido nº ${p.pedidoid}`,
    dropoff_name: (d.contato || p.cliente?.nome || "Cliente").slice(0, 50),
    dropoff_address: d.local.endereco,
    dropoff_latitude: d.local.lat,
    dropoff_longitude: d.local.lng,
    dropoff_phone_number: foneCliente,
    dropoff_notes: obs.slice(0, 280),
    manifest_reference: `Pedido ${p.pedidoid}`,
    manifest_items: [{ name: `Pedido nº ${p.pedidoid} (confeitaria)`, quantity: 1, size: TAMANHO }],
    external_id: `${p.pedidoid}`,
    deliverable_action: "deliverable_action_meet_at_door",
    undeliverable_action: "return",
  };
  // Conta de teste: entregador simulado que avança sozinho pelas etapas.
  if (!PRODUCAO) dados.test_specifications = { robo_courier_specification: { mode: "auto" } };
  const ent = await uber("POST", "/deliveries", dados);

  const gravar = {
    codigoexterno: `${ent.id}`,
    entregaservico: SERVICO,
    entregavalor: reais(ent.fee ?? q.fee),
    entregastatus: ent.status ?? "pending",
    entregalink: ent.tracking_url ?? null,
  };
  const { error } = await db.from("pedido").update(gravar).eq("pedidoid", p.pedidoid);
  if (error) console.error("Falha ao gravar a entrega no pedido:", error);
  return { ok: true, ...gravar };
}

async function acaoConsultar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (!p.codigoexterno || !p.entregastatus) throw new Falha("O pedido não tem entrega na Uber Direct.");
  const ent = await uber("GET", `/deliveries/${encodeURIComponent(p.codigoexterno)}`);
  const gravar = {
    entregastatus: ent.status ?? p.entregastatus,
    entregalink: ent.tracking_url ?? p.entregalink,
    ...(ent.fee ? { entregavalor: reais(ent.fee) } : {}),
  };
  await db.from("pedido").update(gravar).eq("pedidoid", p.pedidoid);
  return { ok: true, codigoexterno: p.codigoexterno, ...gravar };
}

async function acaoCancelar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (!p.codigoexterno || !ATIVAS.includes(`${p.entregastatus ?? ""}`)) throw new Falha("O pedido não tem entrega ativa na Uber Direct.");
  const ent = await uber("POST", `/deliveries/${encodeURIComponent(p.codigoexterno)}/cancel`, {});
  const status = ent?.status ?? "canceled";
  await db.from("pedido").update({ entregastatus: status }).eq("pedidoid", p.pedidoid);
  return { ok: true, entregastatus: status };
}

// Quem chamou: usuário logado no app (token do Supabase Auth), ativo. Só
// acessa pedidos/endereços da própria empresa (o tipo A acessa todas).
async function conferirChamador(req: Request, b: any): Promise<void> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data } = token ? await db.auth.getUser(token) : { data: null };
  const authId = data?.user?.id;
  if (!authId) throw new Falha("Sessão inválida. Entre de novo no app.");
  const { data: u } = await db
    .from("usuario")
    .select("empresaid, tipousuario, status")
    .eq("authid", authId)
    .maybeSingle();
  if (!u || `${u.status ?? "A"}`.trim().toUpperCase() !== "A") throw new Falha("Usuário sem acesso.");
  if (`${u.tipousuario ?? ""}`.trim().toUpperCase() === "A") return;
  let empresa = Number(b?.empresaId);
  if (b?.pedidoId != null) {
    const { data: p } = await db.from("pedido").select("empresaid").eq("pedidoid", Number(b.pedidoId)).maybeSingle();
    empresa = Number(p?.empresaid);
  }
  if (b?.acao !== "cidades" && (!Number.isFinite(empresa) || empresa !== Number(u.empresaid))) {
    throw new Falha("Sem permissão para esta empresa.");
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const b = await req.json().catch(() => ({}));
    await conferirChamador(req, b);
    switch (b.acao) {
      case "cotar":
        return responder(await acaoCotar(b));
      case "chamar":
        return responder(await acaoChamar(b));
      case "consultar":
        return responder(await acaoConsultar(b));
      case "cancelar":
        return responder(await acaoCancelar(b));
      default:
        return responder({ ok: false, erro: `Ação desconhecida: ${b.acao ?? "(vazia)"}` });
    }
  } catch (e) {
    const msg = e instanceof Falha ? e.message : "Erro inesperado na função uber-direct.";
    if (!(e instanceof Falha)) console.error(e);
    return responder({ ok: false, erro: msg });
  }
});
