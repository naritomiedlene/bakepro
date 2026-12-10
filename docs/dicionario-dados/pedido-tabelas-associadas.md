# Dicionário de dados — `pedido` e tabelas associadas

**Descrição:** a tabela `pedido` e as tabelas que ela usa diretamente (itens,
cliente, endereço, canal de venda e entrega). O mesmo conteúdo de `pedido`
também está sozinho em [pedido.md](pedido.md).

**Atualizado em:** 09/12/2026. Os nomes das colunas foram conferidos no banco
(leitura de um registro de cada tabela). Tipos e restrições vêm dos scripts SQL;
onde não há script no repositório, o tipo está marcado como *não conferido*.

**Fontes:** `sql/Pedido_ajustado.sql`, `sql/pedido_cancelamento.sql`,
`sql/pedido_status_cancelamento.sql`, `sql/pedido_entrega_lalamove.sql`,
`sql/pedido_nomeclienteapp.sql`, `sql/remover_cliente_cep.sql`,
`sql/entrega_rapida.sql`, `sql/delivery_preco_unico.sql`,
`lib/pages/cadastros/cadastro_definitions.dart`,
`lib/pages/cadastros/db_column_lengths.dart`.

---

## Visão geral das relações

```
empresa ─┬─< pedido >── usuario
         │     │  ├── cliente ──< clienteendereco >── tipoendereco
         │     │  │                     └── uf
         │     │  ├── clienteendereco   (endereço de entrega do pedido)
         │     │  ├── empresadelivery >── delivery   (formaentrega = D)
         │     │  └── entregarapida                  (formaentrega = A)
         │     └──< pedidokit >── kit
```

| Tabela | Papel no pedido | Coluna em `pedido` |
|--------|-----------------|--------------------|
| [`pedido`](#pedido) | O pedido (cabeçalho) | — |
| [`pedidokit`](#pedidokit) | Itens (kits) do pedido | — (filha: `pedidokit.pedidoid`) |
| [`cliente`](#cliente) | Quem fez o pedido | `clienteid` |
| [`clienteendereco`](#clienteendereco) | Onde entregar | `clienteenderecoid` |
| [`tipoendereco`](#tipoendereco) | Tipo do endereço (Residencial…) | — (via `clienteendereco`) |
| [`empresadelivery`](#empresadelivery) | App de delivery da empresa e sua taxa | `empresadeliveryid` |
| [`delivery`](#delivery) | Catálogo geral de apps (iFood, Keeta, 99) | — (via `empresadelivery`) |
| [`entregarapida`](#entregarapida) | Empresa de entrega por API (Lalamove) | `entregarapidaid` |
| `empresa`, `usuario`, `kit`, `uf` | Cadastros de apoio (fora deste dicionário) | `empresaid`, `usuarioid` |

---

## `pedido`

**Descrição:** registro dos pedidos dos clientes. Os kits de cada pedido ficam em
[`pedidokit`](#pedidokit).

As 28 colunas foram conferidas no banco em 09/12/2026.

### Colunas

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `pedidoid` | bigint | Não | `nextval('pedido_pedidoid_seq')` | **PK.** Número do pedido. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona do pedido. |
| 3 | `clienteid` | bigint | Não | — | **FK → `cliente`.** Cliente que fez o pedido. |
| 4 | `tipopedido` | char(1) | Não | — | Tipo do pedido (ver [códigos](#tipopedido)). |
| 5 | `datapedido` | timestamp | Não | — | Data e hora do registro do pedido. |
| 6 | `usuarioid` | bigint | Não | — | **FK → `usuario`.** Usuário que registrou o pedido. |
| 7 | `dataenvio` | timestamp | Sim | — | Data e hora em que o pedido foi despachado (status X). |
| 8 | `status` | char(1) | Não | — | Etapa do pedido (ver [códigos](#status)). |
| 9 | `clienteenderecoid` | bigint | Sim | — | **FK → `clienteendereco`.** Endereço de entrega. Fica vazio na retirada e no delivery. |
| 10 | `dataentrega` | timestamp | Sim | — | Data e hora prevista para a entrega ou retirada. Também define o agendamento da cotação no Lalamove. |
| 11 | `observacao` | varchar(500) | Sim | — | Observações (recado no cartão, instruções de entrega etc.). |
| 12 | `formaentrega` | char(1) | Não | `'R'` | Forma de entrega (ver [códigos](#formaentrega)). |
| 13 | `valorfrete` | decimal(12,2) | Sim | — | Frete cobrado do cliente. Usado na entrega própria (P) e no entregador de app (A). |
| 14 | `empresadeliveryid` | bigint | Sim | — | **FK → `empresadelivery`.** Aplicativo de delivery usado. Obrigatório quando `formaentrega` = D. |
| 15 | `codigoexterno` | varchar(30) | Sim | — | Número do pedido no app (D) ou da entrega na empresa de entrega rápida (A). No Lalamove é o `orderId`. |
| 16 | `taxadelivery` | decimal(5,2) | Sim | — | Taxa total (%) do aplicativo (comissão + pagamento online), copiada de `empresadelivery` no momento do pedido. |
| 17 | `formapagamento` | char(1) | Sim | — | Forma de pagamento (ver [códigos](#formapagamento)). Define o preço sugerido dos kits. No delivery é sempre A. |
| 18 | `datacancelamento` | timestamp | Sim | — | Data e hora do cancelamento (status C). |
| 19 | `motivocancelamento` | varchar(300) | Sim | — | Motivo informado ao cancelar. |
| 20 | `valorreembolso` | decimal(12,2) | Sim | — | Valor devolvido ao cliente. Vazio = sem reembolso registrado. |
| 21 | `datareembolso` | timestamp | Sim | — | Data do reembolso ao cliente. |
| 22 | `statuscancelamento` | char(1) | Sim | — | Status em que o pedido estava quando foi cancelado: A, E ou D (ver [códigos](#status)). |
| 23 | `entregaservico` | varchar(30) | Sim | — | Veículo da entrega no app integrado (`LALAGO` = moto, `CAR` = carro). |
| 24 | `entregavalor` | decimal(12,2) | Sim | — | Valor cobrado pelo app integrado pela entrega (custo da confeitaria). |
| 25 | `entregastatus` | varchar(30) | Sim | — | Situação da entrega no app integrado (ver [códigos](#entregastatus)). |
| 26 | `entregalink` | varchar(500) | Sim | — | Link de acompanhamento da entrega, enviado ao cliente. |
| 27 | `entregarapidaid` | bigint | Sim | — | **FK → `entregarapida`.** Empresa de entrega rápida (ex.: Lalamove). Obrigatório quando `formaentrega` = A. |
| 28 | `nomeclienteapp` | varchar(100) | Sim | — | Nome do cliente como aparece no app de delivery. Só no tipo D, que usa o cliente genérico "Cliente de aplicativo"; o app exige o nome nesse caso. Sai na lista de pedidos e na comanda de embalagem. |

---

### Códigos

#### `tipopedido`

| Código | Significado | Itens |
|--------|-------------|-------|
| `B` | Balcão / WhatsApp | kits |
| `D` | Delivery por aplicativo (iFood, Keeta, 99…) | kits |
| `E` | Encomenda — **ainda não usado no app** | produtos |

#### `status`

Fluxo normal: **A → E → D → X**. O pedido pode ser cancelado (C) em A, E ou D.
O Delivery (tipo D) é pago no app e já nasce em **E**; ele não volta para A.

| Código | Significado | Observação |
|--------|-------------|------------|
| `A` | Aguardando pagamento | O pedido pode ser editado e excluído. |
| `E` | Aguardando embalar | Pagamento confirmado. No Delivery, o pedido ainda pode ser editado e excluído. |
| `D` | Aguardando despachar | Embalado. É aqui que o entregador do Lalamove é chamado. |
| `X` | Despachado | Grava `dataenvio`. Não pode mais ser cancelado. |
| `C` | Cancelado | Grava `datacancelamento`, `motivocancelamento` e `statuscancelamento`. |

Regras ligadas ao cancelamento:

- **Reativar:** o pedido cancelado volta para o status gravado em `statuscancelamento`.
- **Reembolso pendente:** o pedido foi cancelado depois de pago (`statuscancelamento` = E ou D) e ainda está sem `valorreembolso`. Não vale para o Delivery: quem devolve o dinheiro é o app.

#### `formaentrega`

| Código | Significado | Endereço | Frete | App (`empresadeliveryid`) | Entrega rápida (`entregarapidaid`) |
|--------|-------------|----------|-------|---------------------------|------------------------------------|
| `R` | Retirada pelo cliente | — | — | — | — |
| `P` | Entrega própria | obrigatório | `valorfrete` | — | — |
| `A` | Entregador de app (pedido do balcão) | obrigatório | `valorfrete` | — | obrigatório |
| `D` | Delivery por aplicativo | — | — | obrigatório | — |

#### `formapagamento`

| Código | Significado |
|--------|-------------|
| `P` | PIX |
| `C` | Cartão de crédito |
| `A` | Pago no app (delivery: o cliente paga na plataforma) |

#### `entregastatus`

Valores vindos do Lalamove:

| Código | Significado no app |
|--------|--------------------|
| `ASSIGNING_DRIVER` | Procurando entregador |
| `ON_GOING` | Entregador a caminho da coleta |
| `PICKED_UP` | Pedido coletado, a caminho do cliente |
| `COMPLETED` | Entregue |
| `CANCELED` | Entrega cancelada |
| `REJECTED` | Entrega recusada |
| `EXPIRED` | Expirou sem entregador |

---

### Restrições

| Nome | Tipo | Regra |
|------|------|-------|
| `pk_pedido` | PK | `pedidoid` |
| `fk_pedido_empresa` | FK | `empresaid` → `empresa.empresaid` |
| `fk_pedido_cliente` | FK | `clienteid` → `cliente.clienteid` |
| `fk_pedido_usuario` | FK | `usuarioid` → `usuario.usuarioid` |
| `fk_pedido_clienteendereco` | FK | `clienteenderecoid` → `clienteendereco.clienteenderecoid` |
| `fk_pedido_empresadelivery` | FK | `empresadeliveryid` → `empresadelivery.empresadeliveryid` |
| `fk_pedido_entregarapida` | FK | `entregarapidaid` → `entregarapida.entregarapidaid` |
| `ck_pedido_formaentrega` | CHECK | `formaentrega` em (R, P, A, D) |
| `ck_pedido_delivery` | CHECK | `empresadeliveryid` preenchido **se e somente se** `formaentrega` = D |
| `ck_pedido_entregarapida` | CHECK | `entregarapidaid` preenchido **se e somente se** `formaentrega` = A |
| `ck_pedido_formapagamento` | CHECK | `formapagamento` vazio ou em (P, C, A) |
| `ck_pedido_pagamentoapp` | CHECK | `formapagamento` = A **se e somente se** `tipopedido` = D |
| `ck_pedido_nomeclienteapp` | CHECK | `nomeclienteapp` só pode ser preenchido quando `tipopedido` = D |
| `ck_pedido_valorreembolso` | CHECK | `valorreembolso` vazio ou ≥ 0 |
| `ck_pedido_statuscancelamento` | CHECK | `statuscancelamento` vazio ou em (A, E, D) |

### Índices

`ixfk_pedido_empresa` (`empresaid`) · `ixfk_pedido_cliente` (`clienteid`) ·
`ixfk_pedido_clienteendereco` (`clienteenderecoid`) · `ixfk_pedido_usuario` (`usuarioid`) ·
`ixfk_pedido_entregarapida` (`entregarapidaid`)

### Total do pedido (calculado, não gravado)

**Total = Σ (`pedidokit.quantidade` × `pedidokit.precounitario`) + frete**

O frete (`valorfrete`) só entra no total quando o pedido não é delivery e `formaentrega` é P ou A.

---

## `pedidokit`

**Descrição:** kits que devem ser produzidos para atender o pedido. É a única
tabela de itens do pedido (`pedidoproduto` foi descartada).

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `pedidokitid` | bigint | Não | `nextval('pedidokit_pedidokitid_seq')` | **PK.** Item do pedido. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** |
| 3 | `pedidoid` | bigint | Não | — | **FK → `pedido`.** Pedido ao qual o item pertence. |
| 4 | `kitid` | bigint | Não | — | **FK → `kit`.** Kit pedido. |
| 5 | `quantidade` | decimal(12) | Não | — | Quantidade de kits (inteiro). |
| 6 | `precounitario` | decimal(12,2) | Não | — | Preço do kit no momento do pedido. Sugerido a partir de `kitpreco` (canal + forma de pagamento) e editável. |

**Restrições:** `pk_pedidokit` (`pedidokitid`); `fk_pedidokit_empresa`,
`fk_pedidokit_pedido`, `fk_pedidokit_kit` — todas sem cascata (o app apaga os
itens antes de apagar o pedido).
**Índices:** `ixfk_pedidokit_empresa`, `ixfk_pedidokit_pedido`, `ixfk_pedidokit_kit`.

---

## `cliente`

**Descrição:** cadastro de clientes da empresa. CPF, CNPJ e celular ficam só com
dígitos. O CEP fica só no endereço (`clienteendereco.cep`).
Nos pedidos Delivery o app usa um cliente genérico, **"Cliente de aplicativo"**,
criado automaticamente e que não pode ser excluído; o nome real vai em
`pedido.nomeclienteapp`.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `clienteid` | bigint | Não | `nextval('cliente_clienteid_seq')` | **PK.** |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** |
| 3 | `nome` | varchar(50) | Não | — | Nome do cliente. |
| 4 | `tipo` | char(1) | Não | — | `F` = pessoa física, `J` = pessoa jurídica. |
| 5 | `cpf` | varchar(15) | Sim | — | CPF (pessoa física). |
| 6 | `cnpj` | varchar(25) | Sim | — | CNPJ (pessoa jurídica). |
| 7 | `email` | varchar(50) | Sim | — | Email do contato. |
| 8 | `dddcel` | char(2) | Não | — | DDD do celular. |
| 9 | `cel` | varchar(12) | Não | — | Número do celular. |

**Restrições:** `pk_cliente` (`clienteid`); `fk_cliente_empresa`;
`uk_empresa_cpf` (`empresaid`, `cpf`); `uk_empresa_cnpj` (`empresaid`, `cnpj`).
**Índices:** `ixfk_cliente_empresa`.

---

## `clienteendereco`

**Descrição:** endereços de entrega do cliente (casa, trabalho, avós…). Editados
na tela do cliente; latitude/longitude vêm do mapa ao salvar e são usadas na
cotação do Lalamove.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `clienteenderecoid` | bigint | Não | `nextval('clienteendereco_clienteenderecoid_seq')` | **PK.** |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** |
| 3 | `clienteid` | bigint | Não | — | **FK → `cliente`.** Dono do endereço. |
| 4 | `tipoenderecoid` | bigint | Não | — | **FK → `tipoendereco`.** |
| 5 | `logradouro` | varchar(60) | Não | — | Rua, avenida etc. |
| 6 | `numero` | varchar(20) | Não | — | Número (aceita texto, ex.: "s/n"). |
| 7 | `complemento` | varchar(30) | Não | — | Complemento. Opcional na tela (gravado vazio). |
| 8 | `cidade` | varchar(50) | Não | — | Cidade. |
| 9 | `bairro` | varchar(50) | Não | — | Bairro. |
| 10 | `ufid` | bigint | Não | — | **FK → `uf`.** Estado. |
| 11 | `cep` | varchar(10) | Não | — | CEP (só dígitos). |
| 12 | `nomecontato` | varchar(30) | Sim | — | Quem recebe no endereço. |
| 13 | `status` | char(1) | Sim | — | `A` = ativo, `I` = inativo. |
| 14 | `latitude` | varchar(50) | Sim | — | Latitude (texto). |
| 15 | `longitude` | varchar(50) | Sim | — | Longitude (texto). |

**Restrições:** `pk_clienteendereco`; `fk_clienteendereco_empresa`,
`fk_clienteendereco_cliente`, `fk_clienteendereco_tipoendereco`, `fk_clienteendereco_uf`.
**Índices:** `ixfk_clienteendereco_cliente`, `_empresa`, `_tipoendereco`, `_uf`.

---

## `tipoendereco`

**Descrição:** tipos de endereço do cliente (Residencial, Comercial, De parente…).

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `tipoenderecoid` | bigint | Não | `nextval('tipoendereco_tipoenderecoid_seq')` | **PK.** |
| 2 | `nome` | varchar(20) | Não | — | Nome do tipo. |
| 3 | `empresaid` | bigint | Não | — | **FK → `empresa`.** |
| 4 | `status` | char(1) | Não | — | `A` = ativo, `I` = inativo. |

**Restrições:** `pk_tipoendereco`; `fk_tipoendereco_empresa`;
`uk_tipoendereco_nome_empresa` (`nome`, `empresaid`).

---

## `empresadelivery`

**Descrição:** aplicativos de delivery que cada empresa usa, com a taxa que o
app desconta. Cadastro restrito ao administrador geral (tipo A).
O pedido Delivery (`formaentrega` = D) aponta para cá e copia a taxa em
`pedido.taxadelivery`.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `empresadeliveryid` | bigint | Não | — | **PK.** |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** |
| 3 | `deliveryid` | bigint | Não | — | **FK → `delivery`.** Qual app. |
| 4 | `status` | char(1) | Não | — | `A` = ativo, `I` = inativo. |
| 5 | `taxadelivery` | decimal *(não conferido)* | Não (no app) | — | Taxa **total** (%) do app: comissão + pagamento online. |

---

## `delivery`

**Descrição:** catálogo geral de apps de delivery (iFood, Keeta, 99), comum a
todas as empresas (não tem `empresaid`). Também é o canal em `kitpreco.deliveryid`.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `deliveryid` | bigint | Não | — | **PK.** |
| 2 | `nome` | varchar(12) | Não | — | Nome do app. |
| 3 | `status` | char(1) | Não | — | `A` = ativo, `I` = inativo. |
| 4 | `nome_norm` | *(não conferido)* | — | — | Nome normalizado. Provavelmente coluna gerada, como `item.nome_norm`, usada para evitar nomes duplicados; o app não grava nela. |

---

## `entregarapida`

**Descrição:** empresas de entrega expressa chamadas por API (motoboy/carro),
ex.: Lalamove. Usada no pedido em "Entregador de app" (`formaentrega` = A).

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `entregarapidaid` | bigint | Não | `nextval('entregarapida_entregarapidaid_seq')` | **PK.** |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** |
| 3 | `nome` | varchar(20) | Não | — | Nome da empresa de entrega. |
| 4 | `status` | char(1) | Não | — | `A` = ativo, `I` = inativo. |

**Restrições:** `pk_entregarapida`; `fk_entregarapida_empresa`;
`uk_nome_empresa` (`nome`, `empresaid`).

---

## Regras que cruzam as tabelas

| Regra | Onde é garantida |
|-------|------------------|
| `formaentrega` = D ⇔ `empresadeliveryid` preenchido | CHECK `ck_pedido_delivery` |
| `formaentrega` = A ⇔ `entregarapidaid` preenchido | CHECK `ck_pedido_entregarapida` |
| `formaentrega` P ou A exige `clienteenderecoid` | App (tela do pedido) |
| Tipo D usa o cliente "Cliente de aplicativo" e exige `nomeclienteapp` | App + CHECK `ck_pedido_nomeclienteapp` |
| Endereço do pedido pertence ao cliente do pedido | App (a FK não verifica) |
| `pedidokit.precounitario` sugerido de `kitpreco` (canal + forma de pagamento) | App |
| Excluir pedido apaga antes os `pedidokit` | App (FKs sem cascata) |
