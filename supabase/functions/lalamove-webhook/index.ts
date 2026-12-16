// Função "lalamove-webhook" (Supabase Edge Function) — BakePro.
//
// Recebe os avisos do Lalamove quando a entrega muda de situação e grava no
// pedido, sem ninguém clicar em "Atualizar". Quando o entregador coleta, o
// pedido em "Aguardando despachar" passa para "Despachado".
//
// É PÚBLICA: o Lalamove não tem login no app. Publique com "Verify JWT"
// DESLIGADO. A proteção é a assinatura: só é aceito o aviso assinado com o
// LALAMOVE_API_SECRET da conta.
//
// Usa os mesmos segredos da função "lalamove" (LALAMOVE_API_KEY,
// LALAMOVE_API_SECRET, LALAMOVE_AMBIENTE, LALAMOVE_MERCADO).
//
// Resposta: 200 para tudo o que foi recebido (mesmo ignorado); 500 só quando
// falha a gravação, para o Lalamove mandar de novo (até 10 vezes em 24 h).

import { createClient } from "npm:@supabase/supabase-js@2";

const API_KEY = (Deno.env.get("LALAMOVE_API_KEY") ?? "").trim();
const API_SECRET = (Deno.env.get("LALAMOVE_API_SECRET") ?? "").trim();
const PRODUCAO = (Deno.env.get("LALAMOVE_AMBIENTE") ?? "sandbox").toLowerCase().startsWith("prod");
const HOST = PRODUCAO ? "https://rest.lalamove.com" : "https://rest.sandbox.lalamove.com";
const MERCADO = Deno.env.get("LALAMOVE_MERCADO") ?? "BR";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

// Códigos de pedido.status usados aqui (iguais aos do app).
const AGUARDANDO_DESPACHAR = "D";
const DESPACHADO = "X";

/** Andamento da entrega. REJECTED não é final: o Lalamove procura outro motorista. */
const ORDEM: Record<string, number> = { ASSIGNING_DRIVER: 1, REJECTED: 1, ON_GOING: 2, PICKED_UP: 3 };
const FINAIS = ["COMPLETED", "CANCELED", "EXPIRED"];

function responder(corpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } });
}

// ------------------------------------------------------------ Assinatura

async function hmac(texto: string): Promise<string> {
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

/** Comparação em tempo constante. */
function iguais(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let dif = 0;
  for (let i = 0; i < a.length; i++) dif |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return dif === 0;
}

/**
 * Assinatura do aviso: HMAC-SHA256 de "timestamp\r\nPOST\r\ncaminho\r\n\r\n" +
 * JSON de "data". O caminho é o da URL cadastrada no portal; dentro do
 * Supabase ele chega sem "/functions/v1", por isso confere as duas formas.
 */
async function assinaturaValida(aviso: any, req: Request): Promise<boolean> {
  if (!API_KEY || !API_SECRET) {
    console.error("Segredos LALAMOVE_API_KEY / LALAMOVE_API_SECRET não configurados.");
    return false;
  }
  if (aviso?.apiKey !== API_KEY) return false;
  const recebida = `${aviso?.signature ?? ""}`.toLowerCase();
  if (!recebida) return false;
  const interno = new URL(req.url).pathname;
  const caminhos = new Set([interno, `/functions/v1${interno}`, "/functions/v1/lalamove-webhook"]);
  const corpo = JSON.stringify(aviso.data);
  for (const caminho of caminhos) {
    if (iguais(await hmac(`${aviso.timestamp}\r\nPOST\r\n${caminho}\r\n\r\n${corpo}`), recebida)) return true;
  }
  return false;
}

// ------------------------------------------------------------ Lalamove API

/** Entrega no Lalamove; null se não der para consultar (o aviso segue valendo). */
async function consultar(orderId: string): Promise<any | null> {
  try {
    const caminho = `/v3/orders/${encodeURIComponent(orderId)}`;
    const tempo = Date.now().toString();
    const assinatura = await hmac(`${tempo}\r\nGET\r\n${caminho}\r\n\r\n`);
    const resp = await fetch(HOST + caminho, {
      headers: {
        "Authorization": `hmac ${API_KEY}:${tempo}:${assinatura}`,
        "Market": MERCADO,
        "Request-ID": crypto.randomUUID(),
        "Accept": "application/json",
      },
      signal: AbortSignal.timeout(8000),
    });
    if (!resp.ok) {
      console.error(`Consulta da entrega ${orderId}: HTTP ${resp.status}`);
      return null;
    }
    const json = await resp.json();
    return json?.data ?? json;
  } catch (e) {
    console.error(`Consulta da entrega ${orderId} falhou:`, e);
    return null;
  }
}

// ------------------------------------------------------------ Pedido

/** Data/hora de São Paulo sem fuso, como o app grava (aaaa-mm-ddThh:mm:00). */
function agoraLocal(): string {
  const p = new Intl.DateTimeFormat("sv-SE", {
    timeZone: "America/Sao_Paulo",
    dateStyle: "short",
    timeStyle: "short",
  }).format(new Date());
  return `${p.replace(" ", "T")}:00`;
}

/** Pedido com esta entrega do Lalamove (o mesmo campo guarda nº de iFood etc.). */
async function pedidoDaEntrega(orderId: string): Promise<any | null> {
  const { data, error } = await db
    .from("pedido")
    .select("pedidoid,status,entregastatus,entregalink,entregarapida:entregarapidaid(nome)")
    .eq("codigoexterno", orderId)
    .eq("formaentrega", "A");
  if (error) throw error;
  return (data ?? []).find((p: any) => `${p.entregarapida?.nome ?? ""}`.toLowerCase().includes("lalamove")) ?? null;
}

async function gravar(pedidoId: number, orderId: string, dados: Record<string, unknown>) {
  // Confere o nº da entrega de novo: o pedido pode ter chamado outra.
  const { error } = await db.from("pedido").update(dados).eq("pedidoid", pedidoId).eq("codigoexterno", orderId);
  if (error) throw error;
}

/**
 * Situação que vale. Os avisos podem chegar fora de ordem:
 * - entregue/cancelada/expirada encerra, e depois disso nada muda;
 * - se o aviso continua a situação gravada, vale o aviso;
 * - senão, vale a mais adiantada entre a gravada, o aviso e a consulta.
 */
async function situacaoFinal(atual: string, novo: string, anterior: string, orderId: string): Promise<string> {
  if (FINAIS.includes(atual)) return atual;
  if (FINAIS.includes(novo)) return novo;
  if (!atual || anterior === atual) return novo;
  const consultado = `${(await consultar(orderId))?.status ?? ""}`;
  if (FINAIS.includes(consultado)) return consultado;
  return [atual, novo, consultado].reduce((m, s) => ((ORDEM[s] ?? 0) > (ORDEM[m] ?? 0) ? s : m));
}

async function mudouSituacao(order: any): Promise<string> {
  const orderId = `${order?.orderId ?? ""}`;
  const novo = `${order?.status ?? ""}`.toUpperCase();
  if (!orderId || !novo) return "aviso sem entrega ou situação";
  if (!(novo in ORDEM) && !FINAIS.includes(novo)) return `situação desconhecida: ${novo}`;
  const p = await pedidoDaEntrega(orderId);
  if (!p) return `entrega ${orderId} não é de nenhum pedido`;

  const situacao = await situacaoFinal(`${p.entregastatus ?? ""}`, novo, `${order?.previousStatus ?? ""}`.toUpperCase(), orderId);
  await gravar(p.pedidoid, orderId, {
    entregastatus: situacao,
    entregalink: order.shareLink || p.entregalink,
  });
  // Coletado (ou já entregue): o pedido saiu da confeitaria.
  if (situacao === "PICKED_UP" || situacao === "COMPLETED") {
    const { error } = await db
      .from("pedido")
      .update({ status: DESPACHADO, dataenvio: agoraLocal() })
      .eq("pedidoid", p.pedidoid)
      .eq("codigoexterno", orderId)
      .eq("status", AGUARDANDO_DESPACHAR);
    if (error) throw error;
  }
  return `pedido ${p.pedidoid}: ${situacao}`;
}

/** O atendimento do Lalamove trocou a entrega por outra: passa a seguir a nova. */
async function trocouEntrega(data: any): Promise<string> {
  const nova = `${data?.order?.orderId ?? ""}`;
  const antiga = `${data?.prevOrderId ?? ""}`;
  if (!nova || !antiga) return "troca sem os números das entregas";
  const p = await pedidoDaEntrega(antiga);
  if (!p) return `entrega ${antiga} não é de nenhum pedido`;
  const o = await consultar(nova);
  const total = Number(o?.priceBreakdown?.total ?? 0);
  await gravar(p.pedidoid, antiga, {
    codigoexterno: nova,
    entregastatus: o?.status ?? "ASSIGNING_DRIVER",
    entregalink: o?.shareLink ?? null,
    ...(total > 0 ? { entregavalor: total } : {}),
  });
  return `pedido ${p.pedidoid}: entrega ${antiga} trocada por ${nova}`;
}

/** Gorjeta, taxa ou edição: atualiza o custo da entrega. */
async function mudouValor(orderId: string): Promise<string> {
  if (!orderId) return "aviso sem entrega";
  const p = await pedidoDaEntrega(orderId);
  if (!p) return `entrega ${orderId} não é de nenhum pedido`;
  const total = Number((await consultar(orderId))?.priceBreakdown?.total ?? 0);
  if (!(total > 0)) return `pedido ${p.pedidoid}: valor não consultado`;
  await gravar(p.pedidoid, orderId, { entregavalor: total });
  return `pedido ${p.pedidoid}: custo ${total}`;
}

// ------------------------------------------------------------ Entrada

Deno.serve(async (req) => {
  // Ao salvar a URL, o portal testa a conexão (pode vir sem corpo): responde 200.
  if (req.method !== "POST") return responder({ ok: true });
  let aviso: any = null;
  try {
    aviso = JSON.parse(await req.text());
  } catch {
    return responder({ ok: true });
  }
  if (!aviso || typeof aviso !== "object" || !aviso.data) return responder({ ok: true });

  const tipo = `${aviso.eventType ?? ""}`;
  try {
    if (!(await assinaturaValida(aviso, req))) {
      // Sem detalhes para quem chamou; o motivo fica só no log.
      console.error(`Aviso ${tipo} recusado: chave ou assinatura não confere.`);
      return responder({ ok: true });
    }
    let resultado: string;
    switch (tipo) {
      case "ORDER_STATUS_CHANGED":
        resultado = await mudouSituacao(aviso.data.order);
        break;
      case "ORDER_REPLACED":
        resultado = await trocouEntrega(aviso.data);
        break;
      case "ORDER_AMOUNT_CHANGED":
      case "ORDER_EDITED":
        resultado = await mudouValor(`${aviso.data.order?.orderId ?? ""}`);
        break;
      default:
        resultado = "ignorado";
    }
    console.log(`Aviso ${tipo}: ${resultado}`);
    return responder({ ok: true });
  } catch (e) {
    console.error(`Aviso ${tipo} falhou:`, e);
    return responder({ ok: false }, 500);
  }
});
