// Função "lalamove" (Supabase Edge Function) — BakePro.
//
// Guarda as chaves do Lalamove (fora do app) e faz as chamadas à API v3:
//   - cotar:     preço estimado da entrega (confeitaria → endereço do cliente
//                ou, na encomenda, um ponto do mapa: o local do evento);
//   - chamar:    cria a entrega de um pedido em "Aguardando despachar";
//   - consultar: atualiza status e link de acompanhamento da entrega;
//   - cancelar:  cancela a entrega no Lalamove;
//   - cidades:   diagnóstico — tipos de veículo disponíveis no mercado.
//
// Segredos (Edge Functions > Secrets no painel do Supabase):
//   LALAMOVE_API_KEY     pk_test_... (sandbox) ou pk_prod_...
//   LALAMOVE_API_SECRET  sk_test_... (sandbox) ou sk_prod_...
//   LALAMOVE_AMBIENTE    sandbox (padrão) ou producao
//   LALAMOVE_MERCADO     BR (padrão)
//   LALAMOVE_SERVICOS    tipos cotados, separados por vírgula (padrão: LALAGO,CAR)
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já existem em toda função.
//
// Resposta sempre HTTP 200 com { ok: true, ... } ou { ok: false, erro }.

import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const API_KEY = Deno.env.get("LALAMOVE_API_KEY") ?? "";
const API_SECRET = Deno.env.get("LALAMOVE_API_SECRET") ?? "";
const PRODUCAO = (Deno.env.get("LALAMOVE_AMBIENTE") ?? "sandbox").toLowerCase().startsWith("prod");
const HOST = PRODUCAO ? "https://rest.lalamove.com" : "https://rest.sandbox.lalamove.com";
const MERCADO = Deno.env.get("LALAMOVE_MERCADO") ?? "BR";
const SERVICOS = (Deno.env.get("LALAMOVE_SERVICOS") ?? "LALAGO,CAR")
  .split(",")
  .map((s) => s.trim().toUpperCase())
  .filter((s) => s.length > 0);

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

class Falha extends Error {
  /** Código do erro no Lalamove (ERR_...), quando houver. */
  constructor(mensagem: string, codigo = "") {
    super(mensagem);
    this.codigo = codigo;
  }
  codigo: string;
}

/** Erros mais comuns da API, em português. */
const ERROS: Record<string, string> = {
  ERR_INSUFFICIENT_CREDIT: "saldo insuficiente na carteira. Recarregue no portal do Lalamove.",
  ERR_OUT_OF_SERVICE_AREA: "endereço fora da área atendida.",
  ERR_INVALID_SERVICE_TYPE: "tipo de veículo não disponível.",
  ERR_INVALID_PHONE_NUMBER: "telefone inválido. Confira o celular (com DDD) da empresa e do cliente.",
  ERR_INVALID_SCHEDULE_TIME: "data/hora da entrega não aceita (até 30 dias à frente).",
  ERR_INVALID_MARKET: "mercado inválido. Confira o segredo LALAMOVE_MERCADO (BR).",
  ERR_INVALID_QUOTATION_ID: "a cotação expirou. Tente de novo.",
  ERR_REVERSE_GEOCODE_FAILURE: "endereço não localizado no mapa.",
  ERR_CANCELLATION_FORBIDDEN: "não dá mais para cancelar (o entregador aceitou há mais de 5 minutos). Fale com o suporte do Lalamove.",
  ERR_ORDER_NOT_FOUND: "entrega não encontrada.",
  ERR_RATE_LIMIT_EXCEEDED: "muitas chamadas seguidas. Aguarde um minuto e tente de novo.",
};

function responder(corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), { headers: { ...CORS, "Content-Type": "application/json" } });
}

// ------------------------------------------------------------ Lalamove API

async function assinar(texto: string): Promise<string> {
  const chave = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(API_SECRET),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", chave, new TextEncoder().encode(texto));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** Chamada assinada (HMAC-SHA256) à API v3. Lança Falha com a mensagem do Lalamove. */
async function lalamove(metodo: string, caminho: string, dados?: unknown): Promise<any> {
  if (!API_KEY || !API_SECRET) throw new Falha("Chaves do Lalamove não configuradas na função (LALAMOVE_API_KEY / LALAMOVE_API_SECRET).");
  if ((PRODUCAO && API_KEY.startsWith("pk_test")) || (!PRODUCAO && API_KEY.startsWith("pk_prod"))) {
    throw new Falha(
      `A chave do Lalamove não combina com o ambiente "${PRODUCAO ? "producao" : "sandbox"}". Confira os segredos LALAMOVE_API_KEY e LALAMOVE_AMBIENTE.`,
    );
  }
  const corpo = dados === undefined ? "" : JSON.stringify({ data: dados });
  const tempo = Date.now().toString();
  const assinatura = await assinar(`${tempo}\r\n${metodo}\r\n${caminho}\r\n\r\n${corpo}`);
  const resp = await fetch(HOST + caminho, {
    method: metodo,
    headers: {
      "Authorization": `hmac ${API_KEY}:${tempo}:${assinatura}`,
      "Market": MERCADO,
      "Request-ID": crypto.randomUUID(),
      "Content-Type": "application/json",
      "Accept": "application/json",
    },
    body: corpo === "" ? undefined : corpo,
  });
  const texto = await resp.text();
  let json: any = null;
  try {
    json = texto ? JSON.parse(texto) : null;
  } catch {
    json = null;
  }
  if (!resp.ok) {
    // A API responde { errors: [{ id, message, detail }] } ou só { message: "ERR_..." }.
    const e = json?.errors?.[0];
    const codigo = `${e?.id ?? json?.message ?? ""}`;
    const original = e ? [e.message, e.detail].filter(Boolean).join(" — ") : codigo;
    const msg = ERROS[codigo] ??
      (resp.status === 401 ? "chave ou segredo recusado. Confira LALAMOVE_API_KEY e LALAMOVE_API_SECRET." : original || `HTTP ${resp.status}`);
    console.error(`Lalamove ${metodo} ${caminho} -> ${resp.status}: ${texto}`);
    throw new Falha(`Lalamove: ${msg}`, codigo);
  }
  return json?.data ?? json;
}

// ------------------------------------------------------------ Dados do app

type Parada = { lat: string; lng: string; endereco: string };

function telefone(ddd: unknown, numero: unknown): string {
  const d = `${ddd ?? ""}${numero ?? ""}`.replace(/\D/g, "");
  if (!d) return "";
  return d.startsWith("55") && d.length > 11 ? `+${d}` : `+55${d}`;
}

function juntar(...partes: unknown[]): string {
  return partes.map((p) => `${p ?? ""}`.trim()).filter((p) => p.length > 0).join(", ");
}

/** Confeitaria: local gravado em Configurações (área de entrega) + endereço da empresa. */
async function origem(empresaId: number) {
  const { data: cfg, error } = await db
    .from("configuracao")
    .select("chave,valor")
    .eq("empresaid", empresaId)
    .in("chave", ["entrega.origem_lat", "entrega.origem_lon"]);
  if (error) throw new Falha("Não foi possível ler as configurações da empresa.");
  const lat = cfg?.find((c) => c.chave === "entrega.origem_lat")?.valor;
  const lng = cfg?.find((c) => c.chave === "entrega.origem_lon")?.valor;
  if (!lat || !lng) {
    throw new Falha("Local da confeitaria não definido. Em Configurações > Área de entrega, localize a confeitaria no mapa.");
  }
  const { data: emp } = await db
    .from("empresa")
    .select("nomefantasia,razaosocial,endereco,numero,bairro,cidade,dddcelular,celular,uf:ufid(sigla)")
    .eq("empresaid", empresaId)
    .maybeSingle();
  if (!emp) throw new Falha("Empresa não encontrada.");
  const parada: Parada = {
    lat: `${lat}`,
    lng: `${lng}`,
    endereco: juntar(`${emp.endereco ?? ""} ${emp.numero ?? ""}`, emp.bairro, emp.cidade, (emp as any).uf?.sigla),
  };
  return {
    parada,
    nome: `${emp.nomefantasia || emp.razaosocial || "Confeitaria"}`.slice(0, 50),
    fone: telefone(emp.dddcelular, emp.celular),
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
  const parada: Parada = {
    lat: `${e.latitude}`,
    lng: `${e.longitude}`,
    endereco: juntar(`${e.logradouro ?? ""} ${e.numero ?? ""}`, e.bairro, e.cidade, (e as any).uf?.sigla, e.cep),
  };
  return { parada, complemento: `${e.complemento ?? ""}`.trim(), contato: `${e.nomecontato ?? ""}`.trim() };
}

async function cotacao(servico: string, paradas: Parada[], agendadoPara?: string) {
  const dados: Record<string, unknown> = {
    serviceType: servico,
    language: "pt_BR",
    stops: paradas.map((p) => ({ coordinates: { lat: p.lat, lng: p.lng }, address: p.endereco })),
  };
  if (agendadoPara) dados.scheduleAt = agendadoPara;
  try {
    return await lalamove("POST", "/v3/quotations", dados);
  } catch (e) {
    if (!(e instanceof Falha) || e.codigo !== "ERR_INVALID_SERVICE_TYPE") throw e;
    // Mostra os tipos que existem no mercado, para acertar LALAMOVE_SERVICOS.
    const cidades = await lalamove("GET", "/v3/cities").catch(() => []);
    const tipos = [...new Set((Array.isArray(cidades) ? cidades : []).flatMap((c: any) => (c.services ?? []).map((x: any) => x.key)))];
    throw new Falha(`${e.message}${tipos.length ? ` Tipos disponíveis: ${tipos.join(", ")}.` : ""}`, e.codigo);
  }
}

function resumoCotacao(servico: string, q: any) {
  return {
    servico,
    quotationId: q.quotationId,
    total: Number(q.priceBreakdown?.total ?? 0),
    moeda: q.priceBreakdown?.currency ?? "BRL",
    distanciaMetros: Number(q.distance?.value ?? 0),
    expiraEm: q.expiresAt ?? null,
    agendadoPara: q.scheduleAt ?? null,
  };
}

/** Agendamento só se for no futuro (mais de 10 min); senão, entrega imediata. */
function agendamentoValido(iso?: string): string | undefined {
  if (!iso) return undefined;
  const d = new Date(iso);
  if (isNaN(d.getTime()) || d.getTime() < Date.now() + 10 * 60 * 1000) return undefined;
  return d.toISOString();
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

/** Empresa de entrega rápida do pedido (cadastro Entrega Rápida) é o Lalamove. */
function ehLalamove(p: any): boolean {
  return `${p.entregarapida?.nome ?? ""}`.toLowerCase().includes("lalamove");
}

/** Situações em que a entrega no Lalamove ainda está valendo. */
const ATIVAS = ["ASSIGNING_DRIVER", "ON_GOING", "PICKED_UP"];
/** Situações em que a entrega terminou (não mudam mais). */
const FINAIS = ["COMPLETED", "CANCELED", "EXPIRED"];

// ------------------------------------------------------------ Ações

/** Ponto do mapa mandado pelo app (local do evento, que pode não estar gravado). */
function pontoInformado(p: any): Parada {
  const lat = Number(p?.lat);
  const lng = Number(p?.lng);
  const endereco = `${p?.endereco ?? ""}`.trim().slice(0, 200);
  if (!p?.lat || !p?.lng || !(Math.abs(lat) <= 90) || !(Math.abs(lng) <= 180) || !endereco) {
    throw new Falha("Localização do evento inválida. Localize o endereço de novo.");
  }
  return { lat: `${lat}`, lng: `${lng}`, endereco };
}

async function acaoCotar(b: any) {
  const empresaId = Number(b.empresaId);
  const enderecoId = Number(b.clienteEnderecoId);
  if (!empresaId || (!enderecoId && !b.ponto)) throw new Falha("Informe a empresa e o endereço de entrega.");
  const o = await origem(empresaId);
  const chegada = b.ponto ? pontoInformado(b.ponto) : (await destino(enderecoId, empresaId)).parada;
  const agendado = agendamentoValido(b.agendadoPara);
  const pedidos: string[] = Array.isArray(b.servicos) && b.servicos.length ? b.servicos : SERVICOS;
  const cotacoes = [];
  for (const s of pedidos) {
    try {
      cotacoes.push(resumoCotacao(s, await cotacao(s, [o.parada, chegada], agendado)));
    } catch (e) {
      cotacoes.push({ servico: s, erro: (e as Error).message });
    }
  }
  return { ok: true, cotacoes, agendado: agendado ?? null, ambiente: PRODUCAO ? "producao" : "sandbox" };
}

async function acaoChamar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (p.status !== "D") throw new Falha('O entregador só pode ser chamado com o pedido em "Aguardando despachar".');
  if (p.tipopedido !== "B" || p.formaentrega !== "A" || !ehLalamove(p)) {
    throw new Falha('O pedido não é de entrega por "Entregador de app" com o aplicativo Lalamove.');
  }
  if (p.codigoexterno && ATIVAS.includes(`${p.entregastatus ?? ""}`)) {
    throw new Falha(`Este pedido já tem entrega no Lalamove (nº ${p.codigoexterno}).`);
  }
  if (!p.clienteenderecoid) throw new Falha("O pedido não tem endereço de entrega.");
  const servico = `${b.servico || p.entregaservico || SERVICOS[0]}`.toUpperCase();
  const o = await origem(Number(p.empresaid));
  const d = await destino(Number(p.clienteenderecoid), Number(p.empresaid));
  if (!o.fone) throw new Falha("Cadastre o celular da empresa (é o contato do entregador na coleta).");
  const foneCliente = telefone(p.cliente?.dddcel, p.cliente?.cel);
  if (!foneCliente) throw new Falha("O cliente não tem celular cadastrado.");

  const q = await cotacao(servico, [o.parada, d.parada]);
  const [coleta, entrega] = q.stops ?? [];
  const obs = [d.complemento && `Complemento: ${d.complemento}`, `Pedido nº ${p.pedidoid}`].filter(Boolean).join(" • ");
  const ordem = await lalamove("POST", "/v3/orders", {
    quotationId: q.quotationId,
    sender: { stopId: coleta.stopId, name: o.nome, phone: o.fone },
    recipients: [
      {
        stopId: entrega.stopId,
        name: (d.contato || p.cliente?.nome || "Cliente").slice(0, 50),
        phone: foneCliente,
        remarks: obs.slice(0, 1000),
      },
    ],
    isPODEnabled: false,
    metadata: { pedido: `${p.pedidoid}` },
  });

  const valor = Number(ordem.priceBreakdown?.total ?? q.priceBreakdown?.total ?? 0);
  const dados = {
    codigoexterno: `${ordem.orderId}`,
    entregaservico: servico,
    entregavalor: valor,
    entregastatus: ordem.status ?? "ASSIGNING_DRIVER",
    entregalink: ordem.shareLink ?? null,
  };
  const { error } = await db.from("pedido").update(dados).eq("pedidoid", p.pedidoid);
  if (error) {
    // Sem o número no pedido a corrida ficaria cobrada e invisível no app: desfaz.
    console.error(`Falha ao gravar a entrega ${ordem.orderId} no pedido ${p.pedidoid}:`, error);
    try {
      await lalamove("DELETE", `/v3/orders/${encodeURIComponent(`${ordem.orderId}`)}`);
    } catch {
      throw new Falha(`A entrega nº ${ordem.orderId} foi criada no Lalamove, mas não foi gravada no pedido nem cancelada. Cancele no portal do Lalamove antes de chamar de novo.`);
    }
    throw new Falha("Não foi possível gravar a entrega no pedido; ela foi cancelada no Lalamove. Tente de novo.");
  }
  return { ok: true, ...dados };
}

async function acaoConsultar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (!p.codigoexterno || !p.entregastatus) throw new Falha("O pedido não tem entrega no Lalamove.");
  const o = await lalamove("GET", `/v3/orders/${encodeURIComponent(p.codigoexterno)}`);
  // A consulta pode vir atrasada: não desfaz um fim já avisado pelo webhook.
  const acabou = FINAIS.includes(`${p.entregastatus}`);
  const dados = {
    entregastatus: acabou ? p.entregastatus : o.status ?? p.entregastatus,
    entregalink: o.shareLink ?? p.entregalink,
    ...(o.priceBreakdown?.total ? { entregavalor: Number(o.priceBreakdown.total) } : {}),
  };
  await db.from("pedido").update(dados).eq("pedidoid", p.pedidoid);
  return { ok: true, codigoexterno: p.codigoexterno, ...dados };
}

async function acaoCancelar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (!p.codigoexterno || !ATIVAS.includes(`${p.entregastatus ?? ""}`)) throw new Falha("O pedido não tem entrega ativa no Lalamove.");
  await lalamove("DELETE", `/v3/orders/${encodeURIComponent(p.codigoexterno)}`);
  await db.from("pedido").update({ entregastatus: "CANCELED" }).eq("pedidoid", p.pedidoid);
  return { ok: true, entregastatus: "CANCELED" };
}

async function acaoCidades() {
  return { ok: true, ambiente: PRODUCAO ? "producao" : "sandbox", cidades: await lalamove("GET", "/v3/cities") };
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
      case "cidades":
        return responder(await acaoCidades());
      default:
        return responder({ ok: false, erro: `Ação desconhecida: ${b.acao ?? "(vazia)"}` });
    }
  } catch (e) {
    const msg = e instanceof Falha ? e.message : "Erro inesperado na função lalamove.";
    if (!(e instanceof Falha)) console.error(e);
    return responder({ ok: false, erro: msg });
  }
});
