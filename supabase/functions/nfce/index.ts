// Função "nfce" (Supabase Edge Function) — BakePro.
//
// Emite o cupom fiscal (NFC-e, modelo 65) de um pedido pela Focus NFe:
//   - emitir:    monta a nota com os produtos dos kits e envia (resposta na hora);
//   - consultar: atualiza a última nota do pedido com a situação na Focus;
//   - cancelar:  cancela a nota autorizada (prazo da SEFAZ: 30 minutos);
//   - danfe:     devolve a página do cupom (DANFE) da Focus, para o app abrir
//                com um botão de imprimir (o navegador não deixa o app ler o
//                site da Focus direto);
//   - xml:       devolve o arquivo XML da nota, para o app baixar e o usuário
//                mandar para a contabilidade.
//
// Cada empresa tem a sua configuração em empresafiscal (ambiente, CFOP, CSOSN
// padrão e os tokens da Focus); NCM, CEST, CFOP, CSOSN e origem vêm do produto
// (sql/produto_fiscal.sql). O app nunca lê os tokens: só esta função (chave de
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
// P (PIX) = 17 PIX dinâmico; C (cartão de crédito) = 03; D (dinheiro) = 01;
// A (pago no app) = 99 outros.
const PAGAMENTO: Record<string, string> = { P: "17", C: "03", D: "01", A: "99" };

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

/** [ambiente] = o da nota já emitida (H ou P); sem ele, o ligado na empresa. */
async function configuracao(empresaId: number, ambiente?: unknown): Promise<Config> {
  const { data: f, error } = await db.from("empresafiscal").select("*").eq("empresaid", empresaId).maybeSingle();
  if (error) throw new Falha("Não foi possível ler a configuração fiscal da empresa.");
  if (!f || !f.ativo) throw new Falha("Cupom fiscal não está ligado para a empresa (Configurações > Cupom fiscal).");
  const producao = `${ambiente ?? f.ambiente ?? "H"}`.trim().toUpperCase() === "P";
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
    .select(
      "pedidoid,empresaid,status,tipopedido,formaentrega,formapagamento,cliente:clienteid(nome,cpf,cnpj)," +
        "endereco:clienteenderecoid(logradouro,numero,complemento,bairro,cidade,cep,uf:ufid(sigla))",
    )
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

/**
 * Dados do cliente na nota. Na entrega em domicílio (presença 4) vão sempre o
 * CPF/CNPJ, o nome e o endereço; na retirada, só o documento, se ele pediu.
 */
function destinatario(p: any, entrega: boolean, ufEmpresa: string): { campos: Record<string, unknown>; documento: string } {
  const campos: Record<string, unknown> = {};
  const cpf = soDigitos(p.cliente?.cpf);
  const cnpj = soDigitos(p.cliente?.cnpj);
  const documento = cpf.length === 11 ? cpf : cnpj.length === 14 ? cnpj : "";
  if (!documento) {
    throw new Falha(
      entrega
        ? "Pedido com entrega: preencha o CPF ou CNPJ no cadastro do cliente antes de emitir o cupom."
        : "O cliente não tem CPF/CNPJ válido no cadastro.",
    );
  }
  if (documento.length === 11) campos.cpf_destinatario = documento;
  else campos.cnpj_destinatario = documento;
  campos.indicador_inscricao_estadual_destinatario = "9"; // não contribuinte

  const txt = (v: unknown) => `${v ?? ""}`.trim().slice(0, 60).trim();
  const nome = txt(p.cliente?.nome);
  if (nome) campos.nome_destinatario = nome;
  if (!entrega) return { campos, documento };

  const e = p.endereco;
  if (!e) throw new Falha("Pedido com entrega sem endereço do cliente.");
  const uf = txt(e.uf?.sigla).toUpperCase();
  const cep = soDigitos(e.cep);
  const faltam = [
    nome.length < 2 && "nome",
    txt(e.logradouro).length < 2 && "logradouro",
    txt(e.bairro).length < 2 && "bairro",
    txt(e.cidade).length < 2 && "cidade",
    uf.length !== 2 && "UF",
    cep.length !== 8 && "CEP",
  ].filter(Boolean);
  if (faltam.length) throw new Falha(`Complete os dados do cliente para emitir o cupom da entrega: ${faltam.join(", ")}.`);
  if (ufEmpresa && uf !== ufEmpresa) {
    throw new Falha("O cupom fiscal (NFC-e) só vale para entrega no mesmo estado da empresa. Fale com o contador.");
  }
  campos.logradouro_destinatario = txt(e.logradouro);
  campos.numero_destinatario = txt(e.numero) || "S/N";
  if (txt(e.complemento)) campos.complemento_destinatario = txt(e.complemento);
  campos.bairro_destinatario = txt(e.bairro);
  campos.municipio_destinatario = txt(e.cidade); // a Focus acha o código IBGE pelo nome e UF
  campos.uf_destinatario = uf;
  campos.cep_destinatario = cep;
  return { campos, documento };
}

// ------------------------------------------------------------ Kits abertos em produtos

type Parte = { produtoid: number; quantidade: number; preco: number };

/**
 * Divide o valor de um kit (em centavos) entre os produtos dele, na proporção
 * do preço de venda. Os centavos que sobram vão para as maiores frações, e a
 * soma fecha sempre com o valor do kit.
 */
function dividirKit(centavos: number, partes: Parte[]): number[] {
  const pesos = partes.map((x) => x.quantidade * x.preco);
  const soma = pesos.reduce((a, b) => a + b, 0);
  const exatos = pesos.map((w) => (centavos * w) / soma);
  const valores = exatos.map((v) => Math.floor(v + 1e-9));
  const ordem = exatos.map((v, i) => ({ i, resto: v - valores[i] })).sort((a, b) => b.resto - a.resto || a.i - b.i);
  let sobra = centavos - valores.reduce((a, b) => a + b, 0);
  for (let k = 0; sobra > 0; k = (k + 1) % ordem.length, sobra--) valores[ordem[k].i]++;
  return valores;
}

/** Valor unitário que, vezes a quantidade, dá o valor da linha nos centavos. */
function unitarioDe(valor: number, quantidade: number): number {
  for (const casas of [2, 4]) {
    const u = Number((valor / quantidade).toFixed(casas));
    if (Math.abs(u * quantidade - valor) < 0.005 - 1e-9) return u;
  }
  return Number((valor / quantidade).toFixed(10));
}

/**
 * Produtos do pedido para o cupom: a contabilidade pediu os kits abertos, com
 * descrição, classificação, quantidade e valor de cada produto. O mesmo produto
 * em kits diferentes sai numa linha só.
 */
async function produtosDoPedido(p: any, cfg: Config) {
  const { data: kits, error } = await db
    .from("pedidokit")
    .select("pedidokitid,kitid,quantidade,precounitario,kit:kitid(nome)")
    .eq("pedidoid", p.pedidoid)
    .order("pedidokitid");
  if (error) throw new Falha("Não foi possível ler os kits do pedido.");
  if (!kits?.length) throw new Falha("O pedido não tem kits.");

  // Composição guardada quando o pedido foi pago; sem ela, a do cadastro.
  const { data: foto } = await db.from("pedidofoto").select("dados").eq("pedidoid", p.pedidoid).maybeSingle();
  const daFoto: any[] = Array.isArray((foto as any)?.dados?.kitproduto) ? (foto as any).dados.kitproduto : [];
  const { data: doCadastro, error: errComp } = await db
    .from("kitproduto")
    .select("kitid,produtoid,quantidade")
    .in("kitid", [...new Set(kits.map((k: any) => k.kitid))])
    .order("kitprodutoid");
  if (errComp) throw new Falha("Não foi possível ler os produtos dos kits.");
  const composicao = (kitId: number) => {
    const guardada = daFoto.filter((x) => Number(x.kitid) === kitId);
    return (guardada.length ? guardada : (doCadastro ?? []).filter((x: any) => Number(x.kitid) === kitId))
      .map((x: any) => ({ produtoid: Number(x.produtoid), quantidade: Number(x.quantidade) }))
      .filter((x) => x.quantidade > 0);
  };

  const ids = [...new Set(kits.flatMap((k: any) => composicao(Number(k.kitid)).map((x) => x.produtoid)))];
  const { data: prods, error: errProd } = await db
    .from("produto")
    .select("produtoid,codigo,nome,tipo,valorvenda,ncm,cest,cfop,csosn,origemfiscal")
    .in("produtoid", ids);
  if (errProd) {
    console.error(errProd);
    throw new Falha("Não foi possível ler os códigos fiscais dos produtos. O script sql/produto_fiscal.sql já foi rodado?");
  }
  const produto = new Map<number, any>((prods ?? []).map((x: any) => [Number(x.produtoid), x]));

  const faltas: string[] = [];
  for (const id of ids) {
    const x = produto.get(id);
    if (!x) throw new Falha("Um produto do kit não existe mais no cadastro.");
    const falta = [
      soDigitos(x.ncm).length !== 8 && "NCM",
      !(Number(x.valorvenda) > 0) && "valor de venda",
      // Na revenda, os códigos da empresa (fabricação própria) não servem.
      `${x.tipo}` === "R" && soDigitos(x.cfop).length !== 4 && "CFOP",
      `${x.tipo}` === "R" && soDigitos(x.csosn).length !== 3 && "CSOSN",
    ].filter(Boolean);
    if (falta.length) faltas.push(`${x.nome} (${falta.join(", ")})`);
  }
  if (faltas.length) throw new Falha(`Complete o cadastro dos produtos: ${faltas.join("; ")}.`);

  const somas = new Map<number, { quantidade: number; centavos: number }>();
  let totalCentavos = 0;
  for (const k of kits as any[]) {
    const qtdKits = Number(k.quantidade);
    const centavos = Math.round(arred(qtdKits * arred(Number(k.precounitario))) * 100);
    const partes = composicao(Number(k.kitid)).map((x) => ({
      produtoid: x.produtoid,
      quantidade: x.quantidade * qtdKits,
      preco: Number(produto.get(x.produtoid).valorvenda),
    }));
    if (!partes.length) throw new Falha(`O kit ${k.kit?.nome ?? k.kitid} não tem produtos no cadastro.`);
    totalCentavos += centavos;
    dividirKit(centavos, partes).forEach((v, i) => {
      const s = somas.get(partes[i].produtoid) ?? { quantidade: 0, centavos: 0 };
      s.quantidade += partes[i].quantidade;
      s.centavos += v;
      somas.set(partes[i].produtoid, s);
    });
  }

  const linhas = [...somas].map(([id, s]) => {
    const x = produto.get(id);
    const valor = arred(s.centavos / 100);
    return {
      codigo: `${x.codigo ?? ""}`.trim() || `${id}`,
      nome: `${x.nome ?? "Produto"}`.trim(),
      ncm: soDigitos(x.ncm),
      cest: soDigitos(x.cest).length === 7 ? soDigitos(x.cest) : "",
      cfop: soDigitos(x.cfop) || cfg.cfop,
      csosn: soDigitos(x.csosn) || cfg.csosn,
      origem: soDigitos(x.origemfiscal) || "0",
      quantidade: s.quantidade,
      valor,
      unitario: unitarioDe(valor, s.quantidade),
    };
  });
  return { linhas, total: arred(totalCentavos / 100) };
}

// ------------------------------------------------------------ Ações

async function acaoEmitir(b: any, usuarioId: number | null) {
  const p = await carregarPedido(Number(b.pedidoId));
  if (`${p.status}` === "C") throw new Falha("Pedido cancelado não pode ter cupom fiscal.");
  if (`${p.tipopedido ?? ""}`.trim().toUpperCase() === "E") {
    // Tem produtos avulsos, adicionais, desconto e sinal: falta definir com o contador.
    throw new Falha("O cupom fiscal ainda não está disponível para encomendas.");
  }
  if (!["D", "X"].includes(`${p.status}`)) throw new Falha("O cupom fiscal é emitido depois que o pedido é embalado.");
  const entrega = `${p.formaentrega ?? "R"}`.trim().toUpperCase();
  if (entrega === "D") {
    // Cliente genérico, sem CPF nem endereço, e faltam os dados do intermediador.
    throw new Falha("O cupom fiscal ainda não está disponível para pedidos de aplicativo de delivery (iFood, Keeta, 99).");
  }
  const cfg = await configuracao(Number(p.empresaid));

  const anterior = await ultimaNota(p.pedidoid);
  // Cupom de teste (homologação) não vale na SEFAZ: não impede o verdadeiro.
  const soTeste = `${anterior?.ambiente ?? ""}`.trim() === "H" && cfg.ambiente === "P";
  if (anterior && !soTeste && ["autorizado", "processando_autorizacao"].includes(`${anterior.status}`)) {
    throw new Falha("O pedido já tem cupom fiscal autorizado.");
  }

  const { data: emp } = await db.from("empresa").select("cnpj,uf:ufid(sigla)").eq("empresaid", p.empresaid).maybeSingle();
  const cnpj = soDigitos(emp?.cnpj);
  if (cnpj.length !== 14) throw new Falha("CNPJ da empresa inválido ou não cadastrado.");

  const { linhas, total } = await produtosDoPedido(p, cfg);
  const items = linhas.map((l, n) => ({
    numero_item: n + 1,
    codigo_produto: l.codigo,
    descricao: l.nome.slice(0, 120),
    codigo_ncm: l.ncm,
    ...(l.cest ? { cest: l.cest } : {}),
    cfop: l.cfop,
    unidade_comercial: "UN",
    quantidade_comercial: l.quantidade,
    valor_unitario_comercial: l.unitario,
    unidade_tributavel: "UN",
    quantidade_tributavel: l.quantidade,
    valor_unitario_tributavel: l.unitario,
    valor_bruto: l.valor,
    icms_origem: l.origem,
    icms_situacao_tributaria: l.csosn,
    pis_situacao_tributaria: "49",
    cofins_situacao_tributaria: "49",
  }));
  if (total <= 0) throw new Falha("O total do pedido é zero.");

  const forma = PAGAMENTO[`${p.formapagamento ?? ""}`.trim().toUpperCase()];
  if (!forma) throw new Falha("Defina a forma de pagamento do pedido antes de emitir o cupom.");
  const pagamento: Record<string, unknown> = { forma_pagamento: forma, valor_pagamento: total };
  if (forma === "03" || forma === "17") pagamento.tipo_integracao = 2; // não integrado à maquininha
  if (forma === "99") pagamento.descricao_pagamento = "Pago no aplicativo";

  // Retirada no balcão = presencial; entregas = entrega a domicílio.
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

  // Entrega: cliente e endereço sempre. Retirada: documento só se o cliente pediu.
  let cpfNota: string | null = null;
  if (!retirada || b.documentoNaNota) {
    const ufEmpresa = `${(emp as any)?.uf?.sigla ?? ""}`.trim().toUpperCase();
    const d = destinatario(p, !retirada, ufEmpresa);
    Object.assign(nota, d.campos);
    cpfNota = d.documento;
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
  const cfg = await configuracao(Number(p.empresaid), nota.ambiente);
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
  const cfg = await configuracao(Number(p.empresaid), nota.ambiente);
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

/** Endereço de arquivo da nota; só aceita a própria Focus. */
function enderecoFocus(caminho: unknown, nome: string): URL {
  let destino: URL;
  try {
    destino = new URL(`${caminho ?? ""}`.trim());
  } catch {
    throw new Falha(`O cupom não tem o endereço do ${nome}.`);
  }
  if (destino.protocol !== "https:" || !/(^|\.)focusnfe\.com\.br$/.test(destino.hostname)) {
    throw new Falha(`Endereço do ${nome} inesperado.`);
  }
  return destino;
}

/** XML da última nota do pedido (o da cancelada também interessa ao contador). */
async function acaoXml(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  const nota = await ultimaNota(p.pedidoid);
  if (!nota || !["autorizado", "cancelado"].includes(`${nota.status}`)) {
    throw new Falha("O pedido não tem cupom fiscal autorizado.");
  }
  const destino = enderecoFocus(nota.caminhoxml, "XML");
  let resp = await fetch(destino.href);
  if (resp.status === 401 || resp.status === 403) {
    const cfg = await configuracao(Number(p.empresaid), nota.ambiente);
    resp = await fetch(destino.href, { headers: { "Authorization": `Basic ${btoa(`${cfg.token}:`)}` } });
  }
  if (!resp.ok) throw new Falha(`Não foi possível baixar o XML da Focus NFe (HTTP ${resp.status}).`);
  const xml = await resp.text();
  if (!/<(nfeProc|NFe)[\s>]/.test(xml)) throw new Falha("A Focus NFe não devolveu o XML da nota. Tente de novo.");
  return { ok: true, xml };
}

async function acaoDanfe(b: any) {
  const p = await carregarPedido(Number(b.pedidoId));
  const nota = await ultimaNota(p.pedidoid);
  if (!nota || `${nota.status}` !== "autorizado") throw new Falha("O pedido não tem cupom fiscal autorizado.");
  const destino = enderecoFocus(nota.caminhodanfe, "DANFE");
  const resp = await fetch(destino.href);
  if (!resp.ok) throw new Falha(`Não foi possível baixar o cupom da Focus NFe (HTTP ${resp.status}).`);
  return { ok: true, html: await resp.text(), url: destino.href };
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
      case "danfe":
        return responder(await acaoDanfe(b));
      case "xml":
        return responder(await acaoXml(b));
      default:
        return responder({ ok: false, erro: `Ação desconhecida: ${b.acao ?? "(vazia)"}` });
    }
  } catch (e) {
    const msg = e instanceof Falha ? e.message : "Erro inesperado na função nfce.";
    if (!(e instanceof Falha)) console.error(e);
    return responder({ ok: false, erro: msg });
  }
});
