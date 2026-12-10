// Função "nfce" (Supabase Edge Function) — BakePro.
//
// Emite o cupom fiscal (NFC-e, modelo 65) de um pedido pela Focus NFe:
//   - emitir:    monta a nota com os kits do pedido e envia (resposta na hora);
//   - consultar: atualiza a última nota do pedido com a situação na Focus;
//   - cancelar:  cancela a nota autorizada (prazo da SEFAZ: 30 minutos).
//
// Cada empresa tem a sua configuração em empresafiscal (ambiente, CFOP, CSOSN
// e os tokens da Focus). O app nunca lê os tokens: só esta função (chave de
// serviço). SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já existem em toda função.
//
// Resposta sempre HTTP 200 com { ok: true, nota } ou { ok: false, erro }.

import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const HOST_PRODUCAO = "https://api.focusnfe.com.br";
const HOST_HOMOLOGACAO = "https://homologacao.focusnfe.com.br";

// Formas de pagamento do pedido -> código da NFC-e (tPag).
// P (PIX) = 17 PIX dinâmico; C (cartão de crédito) = 03; A (pago no app) = 99 outros.
const PAGAMENTO: Record<string, string> = { P: "17", C: "03", A: "99" };

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

class Falha extends Error {}

function responder(corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), { headers: { ...CORS, "Content-Type": "application/json" } });
}

const soDigitos = (v: unknown) => `${v ?? ""}`.replace(/\D/g, "");
const arred = (v: number) => Math.round(v * 100) / 100;

// ------------------------------------------------------------ Focus NFe

type Config = { host: string; token: string; ambiente: string; cfop: string; csosn: string };

async function configuracao(empresaId: number): Promise<Config> {
  const { data: f, error } = await db.from("empresafiscal").select("*").eq("empresaid", empresaId).maybeSingle();
  if (error) throw new Falha("Não foi possível ler a configuração fiscal da empresa.");
  if (!f || !f.ativo) throw new Falha("Cupom fiscal não está ligado para a empresa (Configurações > Cupom fiscal).");
  const producao = `${f.ambiente ?? "H"}`.trim().toUpperCase() === "P";
  const token = `${(producao ? f.tokenproducao : f.tokenhomologacao) ?? ""}`.trim();
  if (!token) {
    throw new Falha(`Token da Focus NFe de ${producao ? "produção" : "homologação"} não cadastrado (Configurações > Cupom fiscal).`);
  }
  return {
    host: producao ? HOST_PRODUCAO : HOST_HOMOLOGACAO,
    token,
    ambiente: producao ? "P" : "H",
    cfop: `${f.cfop ?? "5102"}`.trim() || "5102",
    csosn: `${f.csosn ?? "102"}`.trim() || "102",
  };
}

/** Chamada à API v2 (token como usuário do HTTP Basic, senha vazia). */
async function focus(cfg: Config, metodo: string, caminho: string, dados?: unknown): Promise<{ http: number; json: any }> {
  const resp = await fetch(`${cfg.host}/v2${caminho}`, {
    method: metodo,
    headers: {
      "Authorization": `Basic ${btoa(`${cfg.token}:`)}`,
      "Content-Type": "application/json",
      "Accept": "application/json",
    },
    body: dados === undefined ? undefined : JSON.stringify(dados),
  });
  const texto = await resp.text();
  let json: any = null;
  try {
    json = texto ? JSON.parse(texto) : null;
  } catch {
    json = null;
  }
  if (!resp.ok) console.error(`Focus ${metodo} ${caminho} -> ${resp.status}: ${texto}`);
  return { http: resp.status, json };
}

/** Mensagem de erro legível de uma resposta da Focus. */
function mensagemErro(json: any, http: number): string {
  const partes: string[] = [];
  if (json?.mensagem_sefaz) partes.push(`${json.status_sefaz ? json.status_sefaz + " - " : ""}${json.mensagem_sefaz}`);
  else if (json?.mensagem) partes.push(`${json.mensagem}`);
  for (const e of Array.isArray(json?.erros) ? json.erros : []) {
    const m = [e?.campo, e?.mensagem].filter(Boolean).join(": ");
    if (m) partes.push(m);
  }
  return partes.length ? partes.join(" | ") : `Erro HTTP ${http} na Focus NFe.`;
}

/** Caminhos relativos da Focus viram endereço completo. */
function url(cfg: Config, caminho: unknown): string | null {
  const c = `${caminho ?? ""}`.trim();
  if (!c) return null;
  return c.startsWith("http") ? c : `${cfg.host}${c.startsWith("/") ? "" : "/"}${c}`;
}

/** Data/hora de Brasília com fuso (-03:00), como a NFC-e exige. */
function agoraBrasilia(): string {
  const d = new Date(Date.now() - 3 * 3600 * 1000);
  return d.toISOString().replace(/\.\d{3}Z$/, "-03:00");
}

// ------------------------------------------------------------ Dados do app

async function carregarPedido(pedidoId: number) {
  if (!Number.isFinite(pedidoId)) throw new Falha("Pedido inválido.");
  const { data: p, error } = await db
    .from("pedido")
    .select("pedidoid,empresaid,status,tipopedido,formaentrega,formapagamento,cliente:clienteid(nome,cpf,cnpj)")
    .eq("pedidoid", pedidoId)
    .maybeSingle();
  if (error || !p) throw new Falha("Pedido não encontrado.");
  return p as any;
}

async function ultimaNota(pedidoId: number) {
  const { data } = await db
    .from("notafiscal")
    .select("*")
    .eq("pedidoid", pedidoId)
    .order("notafiscalid", { ascending: false })
    .limit(1)
    .maybeSingle();
  return data as any;
}

/** Grava a resposta da Focus na nota (status, número, chave, links). */
async function gravarResposta(cfg: Config, notaId: number, json: any, http: number) {
  const status = `${json?.status ?? "erro_autorizacao"}`;
  const dados: Record<string, unknown> = {
    status,
    mensagem: status === "autorizado" ? (json?.mensagem_sefaz ?? null) : mensagemErro(json, http).slice(0, 1000),
  };
  if (json?.numero != null) dados.numero = `${json.numero}`;
  if (json?.serie != null) dados.serie = `${json.serie}`;
  if (json?.chave_nfe) dados.chave = `${json.chave_nfe}`.replace(/\D/g, "").slice(-44);
  if (json?.caminho_danfe) dados.caminhodanfe = url(cfg, json.caminho_danfe);
  if (json?.caminho_xml_nota_fiscal) dados.caminhoxml = url(cfg, json.caminho_xml_nota_fiscal);
  if (json?.qrcode_url) dados.qrcodeurl = `${json.qrcode_url}`;
  const { data, error } = await db.from("notafiscal").update(dados).eq("notafiscalid", notaId).select("*").single();
  if (error) console.error("Falha ao gravar a nota:", error);
  return data;
}

// ------------------------------------------------------------ Ações

async function acaoEmitir(b: any, usuarioId: number | null) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (`${p.status}` === "C") throw new Falha("Pedido cancelado não pode ter cupom fiscal.");
  if (!["D", "X"].includes(`${p.status}`)) throw new Falha("O cupom fiscal é emitido depois que o pedido é embalado.");
  const cfg = await configuracao(Number(p.empresaid));

  const anterior = await ultimaNota(p.pedidoid);
  if (anterior && ["autorizado", "processando_autorizacao"].includes(`${anterior.status}`)) {
    throw new Falha("O pedido já tem cupom fiscal autorizado.");
  }

  const { data: emp } = await db.from("empresa").select("cnpj").eq("empresaid", p.empresaid).maybeSingle();
  const cnpj = soDigitos(emp?.cnpj);
  if (cnpj.length !== 14) throw new Falha("CNPJ da empresa inválido ou não cadastrado.");

  const { data: itens, error } = await db
    .from("pedidokit")
    .select("pedidokitid,kitid,quantidade,precounitario,kit:kitid(nome,ncm)")
    .eq("pedidoid", p.pedidoid)
    .order("pedidokitid");
  if (error) throw new Falha("Não foi possível ler os kits do pedido.");
  if (!itens?.length) throw new Falha("O pedido não tem kits.");

  const semNcm = itens.filter((i: any) => soDigitos(i.kit?.ncm).length !== 8).map((i: any) => i.kit?.nome ?? `kit ${i.kitid}`);
  if (semNcm.length) throw new Falha(`Kit sem NCM (8 dígitos) no cadastro: ${semNcm.join(", ")}.`);

  let total = 0;
  const items = itens.map((i: any, n: number) => {
    const qtd = Number(i.quantidade);
    const unit = arred(Number(i.precounitario));
    const bruto = arred(qtd * unit);
    total = arred(total + bruto);
    return {
      numero_item: n + 1,
      codigo_produto: `${i.kitid}`,
      descricao: `${i.kit?.nome ?? "Kit"}`.slice(0, 120),
      codigo_ncm: soDigitos(i.kit.ncm),
      cfop: cfg.cfop,
      unidade_comercial: "UN",
      quantidade_comercial: qtd,
      valor_unitario_comercial: unit,
      unidade_tributavel: "UN",
      quantidade_tributavel: qtd,
      valor_unitario_tributavel: unit,
      valor_bruto: bruto,
      icms_origem: "0",
      icms_situacao_tributaria: cfg.csosn,
      pis_situacao_tributaria: "49",
      cofins_situacao_tributaria: "49",
    };
  });
  if (total <= 0) throw new Falha("O total do pedido é zero.");

  const forma = PAGAMENTO[`${p.formapagamento ?? ""}`.trim().toUpperCase()];
  if (!forma) throw new Falha("Defina a forma de pagamento do pedido antes de emitir o cupom.");
  const pagamento: Record<string, unknown> = { forma_pagamento: forma, valor_pagamento: total };
  if (forma === "03" || forma === "17") pagamento.tipo_integracao = 2; // não integrado à maquininha
  if (forma === "99") pagamento.descricao_pagamento = "Pago no aplicativo";

  // Retirada no balcão = presencial; entregas = entrega a domicílio.
  const entrega = `${p.formaentrega ?? "R"}`.trim().toUpperCase();
  const retirada = entrega === "R";
  const nota: Record<string, unknown> = {
    cnpj_emitente: cnpj,
    data_emissao: agoraBrasilia(),
    natureza_operacao: "Venda ao consumidor",
    presenca_comprador: retirada ? "1" : "4",
    modalidade_frete: retirada ? "9" : entrega === "P" ? "0" : "2",
    local_destino: "1",
    items,
    formas_pagamento: [pagamento],
  };

  // CPF/CNPJ na nota só se o cliente pediu (opção do app).
  let cpfNota: string | null = null;
  if (b.documentoNaNota) {
    const cpf = soDigitos(p.cliente?.cpf);
    const cnpjCli = soDigitos(p.cliente?.cnpj);
    if (cpf.length === 11) {
      nota.cpf_destinatario = cpf;
      cpfNota = cpf;
    } else if (cnpjCli.length === 14) {
      nota.cnpj_destinatario = cnpjCli;
      cpfNota = cnpjCli;
    } else {
      throw new Falha("O cliente não tem CPF/CNPJ válido no cadastro.");
    }
    if (p.cliente?.nome) nota.nome_destinatario = `${p.cliente.nome}`.slice(0, 60);
  }

  // Referência única: tentativa nova depois de erro/cancelamento usa outro número.
  const { count } = await db.from("notafiscal").select("notafiscalid", { count: "exact", head: true }).eq("pedidoid", p.pedidoid);
  const referencia = `bp${p.empresaid}-p${p.pedidoid}-${(count ?? 0) + 1}${cfg.ambiente === "H" ? "h" : ""}`;

  const { data: reg, error: errIns } = await db
    .from("notafiscal")
    .insert({
      empresaid: p.empresaid,
      pedidoid: p.pedidoid,
      referencia,
      ambiente: cfg.ambiente,
      status: "processando_autorizacao",
      valortotal: total,
      cpfdestinatario: cpfNota,
      usuarioid: usuarioId,
    })
    .select("notafiscalid")
    .single();
  if (errIns || !reg) {
    console.error(errIns);
    throw new Falha("Não foi possível registrar a nota fiscal no banco.");
  }

  const { http, json } = await focus(cfg, "POST", `/nfce?ref=${encodeURIComponent(referencia)}`, nota);
  const gravada = await gravarResposta(cfg, reg.notafiscalid, json, http);
  return { ok: true, nota: gravada };
}

async function acaoConsultar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  const nota = await ultimaNota(p.pedidoid);
  if (!nota) return { ok: true, nota: null };
  const cfg = await configuracao(Number(p.empresaid));
  const { http, json } = await focus(cfg, "GET", `/nfce/${encodeURIComponent(nota.referencia)}`);
  if (http === 404) {
    // A nota não chegou à Focus (ex.: queda de conexão): libera nova emissão.
    if (`${nota.status}` !== "processando_autorizacao") return { ok: true, nota };
    const { data } = await db
      .from("notafiscal")
      .update({ status: "erro_autorizacao", mensagem: "A nota não chegou à Focus NFe. Emita de novo." })
      .eq("notafiscalid", nota.notafiscalid)
      .select("*")
      .single();
    return { ok: true, nota: data };
  }
  return { ok: true, nota: await gravarResposta(cfg, nota.notafiscalid, json, http) };
}

async function acaoCancelar(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  const nota = await ultimaNota(p.pedidoid);
  if (!nota || `${nota.status}` !== "autorizado") throw new Falha("O pedido não tem cupom fiscal autorizado.");
  const justificativa = `${b.justificativa ?? ""}`.trim();
  if (justificativa.length < 15 || justificativa.length > 255) {
    throw new Falha("A justificativa do cancelamento deve ter entre 15 e 255 caracteres.");
  }
  const cfg = await configuracao(Number(p.empresaid));
  const { http, json } = await focus(cfg, "DELETE", `/nfce/${encodeURIComponent(nota.referencia)}`, { justificativa });
  if (`${json?.status}` !== "cancelado") throw new Falha(`Cancelamento recusado: ${mensagemErro(json, http)}`);
  const { data } = await db
    .from("notafiscal")
    .update({
      status: "cancelado",
      datacancelamento: new Date().toISOString(),
      justificativacancelamento: justificativa,
      mensagem: json?.mensagem_sefaz ?? null,
    })
    .eq("notafiscalid", nota.notafiscalid)
    .select("*")
    .single();
  return { ok: true, nota: data };
}

// Quem chamou: usuário logado no app (token do Supabase Auth), ativo, da
// mesma empresa do pedido (o tipo A acessa todas). Devolve o usuarioid.
async function conferirChamador(req: Request, b: any): Promise<number | null> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data } = token ? await db.auth.getUser(token) : { data: null };
  const authId = data?.user?.id;
  if (!authId) throw new Falha("Sessão inválida. Entre de novo no app.");
  const { data: u } = await db
    .from("usuario")
    .select("usuarioid, empresaid, tipousuario, status")
    .eq("authid", authId)
    .maybeSingle();
  if (!u || `${u.status ?? "A"}`.trim().toUpperCase() !== "A") throw new Falha("Usuário sem acesso.");
  const usuarioId = Number(u.usuarioid) || null;
  if (`${u.tipousuario ?? ""}`.trim().toUpperCase() === "A") return usuarioId;
  const { data: p } = await db.from("pedido").select("empresaid").eq("pedidoid", Number(b?.pedidoId)).maybeSingle();
  if (!p || Number(p.empresaid) !== Number(u.empresaid)) throw new Falha("Sem permissão para esta empresa.");
  return usuarioId;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const b = await req.json().catch(() => ({}));
    const usuarioId = await conferirChamador(req, b);
    switch (b.acao) {
      case "emitir":
        return responder(await acaoEmitir(b, usuarioId));
      case "consultar":
        return responder(await acaoConsultar(b));
      case "cancelar":
        return responder(await acaoCancelar(b));
      default:
        return responder({ ok: false, erro: `Ação desconhecida: ${b.acao ?? "(vazia)"}` });
    }
  } catch (e) {
    const msg = e instanceof Falha ? e.message : "Erro inesperado na função nfce.";
    if (!(e instanceof Falha)) console.error(e);
    return responder({ ok: false, erro: msg });
  }
});
