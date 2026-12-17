# Dicionário de dados — cupom fiscal (NFC-e)

**Descrição:** tabelas criadas e alteradas para emitir o cupom fiscal (NFC-e)
pela Focus NFe. A emissão é feita pela Edge Function `nfce`, a partir dos
pedidos embalados ou despachados.

**Atualizado em:** 10/12/2026. As tabelas foram criadas no banco pelo script
abaixo. O dicionário foi montado a partir do script e não foi conferido coluna
a coluna no banco.

**Fontes:** `sql/nfce_focus.sql`, `supabase/functions/nfce/index.ts`,
`lib/services/nfce_service.dart`.

---

## Visão geral

| Tabela | Situação | Papel |
|--------|----------|-------|
| [`kit`](#kit-coluna-nova) | Alterada | Nova coluna `ncm`, exigida em cada kit do pedido para emitir o cupom. |
| [`empresafiscal`](#empresafiscal) | Nova | Configuração da NFC-e da empresa: ligada ou não, ambiente, CFOP, CSOSN e tokens da Focus NFe. |
| [`notafiscal`](#notafiscal) | Nova | Cupons emitidos, um registro por tentativa de emissão do pedido. |

```
empresa ─┬── empresafiscal          (1 para 1)
         └─< notafiscal >── pedido  (1 pedido, várias tentativas)
kit.ncm                             (lido na emissão, item a item)
```

---

## `kit` (coluna nova)

| Coluna | Tipo | Nulo | Padrão | Descrição |
|--------|------|------|--------|-----------|
| `ncm` | varchar(8) | Sim | — | NCM do kit (8 dígitos), usado no cupom fiscal. É opcional no cadastro, mas a emissão é recusada se algum kit do pedido estiver sem NCM válido. No formulário só aceita números e exige exatamente 8 dígitos. |

---

## `empresafiscal`

Configuração do cupom fiscal da empresa. Uma linha por empresa, mantida em
**Configurações > Cupom fiscal**.

### Colunas

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `empresaid` | bigint | Não | — | **PK e FK → `empresa`.** Empresa da configuração. Excluir a empresa exclui a configuração (cascata). |
| 2 | `ativo` | boolean | Não | `false` | Emissão de cupom fiscal ligada. Quando ligada, o botão **Cupom fiscal** aparece nos pedidos embalados e despachados. |
| 3 | `ambiente` | char(1) | Não | `'H'` | Ambiente da Focus NFe (ver [códigos](#ambiente)). |
| 4 | `cfop` | varchar(4) | Não | `'5102'` | CFOP enviado em todos os itens. Confirme com o contador. |
| 5 | `csosn` | varchar(3) | Não | `'102'` | CSOSN do Simples Nacional enviado em todos os itens (102 = tributada sem permissão de crédito). |
| 6 | `tokenhomologacao` | varchar(100) | Sim | — | Token da empresa na Focus NFe, ambiente de homologação. **O app só grava; não lê.** |
| 7 | `tokenproducao` | varchar(100) | Sim | — | Token da empresa na Focus NFe, ambiente de produção. **O app só grava; não lê.** |

### Restrições

| Nome | Tipo | Regra |
|------|------|-------|
| `pk_empresafiscal` | PK | `empresaid` |
| `fk_empresafiscal_empresa` | FK | `empresaid` → `empresa.empresaid` (on delete cascade) |
| `ck_empresafiscal_ambiente` | CHECK | `ambiente` em (H, P) |

### Acesso (RLS e permissões)

| Item | Regra |
|------|-------|
| `empresafiscal_ler` | Leitura para qualquer usuário da empresa (`app_pode_empresa`). O pedido precisa saber se a emissão está ligada. |
| `empresafiscal_gravar` | Inclusão, alteração e exclusão só para administradores da empresa (tipo A ou E: `app_is_admin` e `app_pode_empresa`). |
| Permissão por coluna | O app lê só `empresaid`, `ativo`, `ambiente`, `cfop` e `csosn`. As colunas de token podem ser gravadas, mas não lidas. Por isso o app não usa *upsert*: confere se a linha existe e então faz *insert* ou *update*. |
| Edge Function `nfce` | Lê os tokens com a chave de serviço, que ignora RLS. |

### Função `app_empresafiscal_tokens(p_empresaid bigint)`

Informa se os tokens já estão cadastrados, sem mostrar o valor. A tela de
configuração usa a resposta para indicar "token cadastrado".

| Retorno | Tipo | Descrição |
|---------|------|-----------|
| `temhomologacao` | boolean | Há token de homologação preenchido. |
| `temproducao` | boolean | Há token de produção preenchido. |

Roda com `security definer` e só responde para empresas que o usuário pode
acessar (`app_pode_empresa`). Só a role `authenticated` pode executá-la.

---

## `notafiscal`

Cupons fiscais emitidos. Cada tentativa de emissão gera uma linha. Depois de
um erro ou de um cancelamento, o pedido pode ter outra tentativa.

### Colunas

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `notafiscalid` | bigint | Não | `nextval('notafiscal_notafiscalid_seq')` | **PK.** Identificador do registro. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa emitente. |
| 3 | `pedidoid` | bigint | Não | — | **FK → `pedido`.** Pedido do cupom. |
| 4 | `referencia` | varchar(50) | Não | — | Referência enviada à Focus NFe, única. Formato: `bp{empresaid}-p{pedidoid}-{tentativa}`, com sufixo `h` em homologação (ex.: `bp1-p11-1h`). |
| 5 | `ambiente` | char(1) | Não | — | Ambiente em que foi emitido (ver [códigos](#ambiente)). É copiado de `empresafiscal` na emissão. |
| 6 | `status` | varchar(30) | Não | — | Situação na Focus NFe (ver [códigos](#status)). |
| 7 | `numero` | varchar(15) | Sim | — | Número da NFC-e, devolvido pela Focus NFe. |
| 8 | `serie` | varchar(5) | Sim | — | Série da NFC-e. |
| 9 | `chave` | varchar(44) | Sim | — | Chave de acesso (44 dígitos). |
| 10 | `mensagem` | varchar(1000) | Sim | — | Mensagem da SEFAZ quando autorizado ou cancelado; texto do erro quando recusado. |
| 11 | `caminhodanfe` | varchar(500) | Sim | — | Link completo do DANFE (cupom para imprimir). A Focus devolve o caminho relativo e a função acrescenta o endereço do ambiente. |
| 12 | `caminhoxml` | varchar(500) | Sim | — | Link completo do XML da nota. |
| 13 | `qrcodeurl` | varchar(1000) | Sim | — | Link do QR Code de consulta da NFC-e. |
| 14 | `valortotal` | decimal(12,2) | Não | — | Total da nota: Σ (quantidade × preço unitário) dos kits do pedido. O frete não entra. |
| 15 | `cpfdestinatario` | varchar(14) | Sim | — | CPF (11 dígitos) ou CNPJ (14 dígitos) do cliente, sempre gravado nos pedidos com entrega; na retirada, só quando ele pediu o documento na nota. Vazio = consumidor não identificado. |
| 16 | `dataemissao` | timestamp | Não | `now()` | Data e hora da emissão (gravada em UTC). Base para o prazo de cancelamento de 30 minutos. |
| 17 | `usuarioid` | bigint | Sim | — | Usuário que emitiu (sem FK). |
| 18 | `datacancelamento` | timestamp | Sim | — | Data e hora do cancelamento. |
| 19 | `justificativacancelamento` | varchar(255) | Sim | — | Justificativa enviada à SEFAZ, com 15 a 255 caracteres. |

### Restrições

| Nome | Tipo | Regra |
|------|------|-------|
| `pk_notafiscal` | PK | `notafiscalid` |
| `uk_notafiscal_referencia` | UNIQUE | `referencia` |
| `fk_notafiscal_empresa` | FK | `empresaid` → `empresa.empresaid` |
| `fk_notafiscal_pedido` | FK | `pedidoid` → `pedido.pedidoid` |
| `ck_notafiscal_ambiente` | CHECK | `ambiente` em (H, P) |

### Índices

`ixfk_notafiscal_pedido` (`pedidoid`) · `ixfk_notafiscal_empresa` (`empresaid`)

### Acesso (RLS e permissões)

| Item | Regra |
|------|-------|
| `empresa_ler` | Leitura para os usuários da empresa (`app_pode_empresa`). |
| Gravação | Inclusão, alteração e exclusão estão bloqueadas para o app. Só a Edge Function `nfce` grava, com a chave de serviço. |

---

## Códigos

### `ambiente`

| Código | Significado |
|--------|-------------|
| `H` | Homologação: testes, sem valor fiscal. A referência termina com `h`. |
| `P` | Produção: cupom com valor fiscal. |

### `status`

| Código | Significado no app | Observação |
|--------|--------------------|------------|
| `processando_autorizacao` | Processando | Gravado antes de enviar à Focus. Ao abrir o cupom, o app consulta a situação de novo. Se a Focus não conhece a nota, ela vira `erro_autorizacao`. |
| `autorizado` | Autorizado | Pode imprimir e, em até 30 minutos, cancelar. Bloqueia nova emissão para o pedido. |
| `erro_autorizacao` | Com erro | Recusada pela SEFAZ ou pela Focus; o motivo fica em `mensagem`. Permite emitir de novo. |
| `denegado` | Denegado | Uso denegado pela SEFAZ. |
| `cancelado` | Cancelado | Grava `datacancelamento` e `justificativacancelamento`. Permite emitir de novo. |

---

## Regras da emissão (Edge Function `nfce`)

- O pedido precisa estar com status **D** (aguardando despachar) ou **X** (despachado). Pedido cancelado não emite.
- O pedido não pode ter outro cupom `autorizado` ou `processando_autorizacao`.
- A empresa precisa ter CNPJ com 14 dígitos e cada kit do pedido, NCM com 8 dígitos.
- A configuração da empresa precisa estar ligada (`ativo`) e ter o token do ambiente escolhido.
- Cada kit vira um item da nota: `codigo_produto` = `kitid`, unidade `UN`, CFOP e CSOSN da configuração.
- Pedido com entrega (`formaentrega` P ou A) exige CPF ou CNPJ, nome e endereço completo do cliente, no mesmo estado da empresa.
- Pedido de aplicativo de delivery (`formaentrega` D) ainda não emite cupom.
- A forma de pagamento do pedido vira o código da nota: PIX → 17, cartão → 03, app → 99.
