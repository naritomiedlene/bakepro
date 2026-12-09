# Dicionário de dados — tabela `pedido`

**Descrição:** registro dos pedidos dos clientes. Os kits de cada pedido ficam em
`pedidokit`.

**Atualizado em:** 09/12/2026. As 26 colunas foram conferidas no banco.

**Fontes:** `sql/Pedido_ajustado.sql`, `sql/pedido_cancelamento.sql`,
`sql/pedido_status_cancelamento.sql`, `sql/pedido_entrega_lalamove.sql`.

---

## Colunas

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
| 14 | `empresadeliveryid` | bigint | Sim | — | **FK → `empresadelivery`.** Aplicativo usado. Obrigatório quando `formaentrega` = A ou D. |
| 15 | `codigoexterno` | varchar(30) | Sim | — | Número do pedido no app (D) ou da entrega no app (A). No Lalamove é o `orderId`. |
| 16 | `taxadelivery` | decimal(5,2) | Sim | — | Taxa (%) do aplicativo, copiada de `empresadelivery` no momento do pedido. |
| 17 | `formapagamento` | char(1) | Sim | — | Forma de pagamento (ver [códigos](#formapagamento)). Define o preço sugerido dos kits. |
| 18 | `datacancelamento` | timestamp | Sim | — | Data e hora do cancelamento (status C). |
| 19 | `motivocancelamento` | varchar(300) | Sim | — | Motivo informado ao cancelar. |
| 20 | `valorreembolso` | decimal(12,2) | Sim | — | Valor devolvido ao cliente. Vazio = sem reembolso registrado. |
| 21 | `datareembolso` | timestamp | Sim | — | Data do reembolso ao cliente. |
| 22 | `statuscancelamento` | char(1) | Sim | — | Status em que o pedido estava quando foi cancelado: A, E ou D (ver [códigos](#status)). |
| 23 | `entregaservico` | varchar(30) | Sim | — | Veículo da entrega no app integrado (`LALAGO` = moto, `CAR` = carro). |
| 24 | `entregavalor` | decimal(12,2) | Sim | — | Valor cobrado pelo app integrado pela entrega (custo da confeitaria). |
| 25 | `entregastatus` | varchar(30) | Sim | — | Situação da entrega no app integrado (ver [códigos](#entregastatus)). |
| 26 | `entregalink` | varchar(500) | Sim | — | Link de acompanhamento da entrega, enviado ao cliente. |

---

## Códigos

### `tipopedido`

| Código | Significado | Itens |
|--------|-------------|-------|
| `B` | Balcão / WhatsApp | kits |
| `D` | Delivery por aplicativo (iFood, Keeta, 99…) | kits |
| `E` | Encomenda — **ainda não usado no app** | produtos |

### `status`

Fluxo normal: **A → E → D → X**. O pedido pode ser cancelado (C) em A, E ou D.

| Código | Significado | Observação |
|--------|-------------|------------|
| `A` | Aguardando pagamento | Único status em que o pedido pode ser editado e excluído. |
| `E` | Aguardando embalar | Pagamento confirmado. |
| `D` | Aguardando despachar | Embalado. É aqui que o entregador do Lalamove é chamado. |
| `X` | Despachado | Grava `dataenvio`. Não pode mais ser cancelado. |
| `C` | Cancelado | Grava `datacancelamento`, `motivocancelamento` e `statuscancelamento`. |

Regras ligadas ao cancelamento:

- **Reativar:** o pedido cancelado volta para o status gravado em `statuscancelamento`.
- **Reembolso pendente:** o pedido foi cancelado depois de pago (`statuscancelamento` = E ou D) e ainda está sem `valorreembolso`.

### `formaentrega`

| Código | Significado | Endereço | Frete | App (`empresadeliveryid`) |
|--------|-------------|----------|-------|---------------------------|
| `R` | Retirada pelo cliente | — | — | — |
| `P` | Entrega própria | obrigatório | `valorfrete` | — |
| `A` | Entregador de aplicativo (pedido do balcão) | obrigatório | `valorfrete` | obrigatório |
| `D` | Delivery por aplicativo | — | — | obrigatório |

### `formapagamento`

| Código | Significado |
|--------|-------------|
| `P` | PIX |
| `C` | Cartão de crédito |

### `entregastatus`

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

## Restrições

| Nome | Tipo | Regra |
|------|------|-------|
| `pk_pedido` | PK | `pedidoid` |
| `fk_pedido_empresa` | FK | `empresaid` → `empresa.empresaid` |
| `fk_pedido_cliente` | FK | `clienteid` → `cliente.clienteid` |
| `fk_pedido_usuario` | FK | `usuarioid` → `usuario.usuarioid` |
| `fk_pedido_clienteendereco` | FK | `clienteenderecoid` → `clienteendereco.clienteenderecoid` |
| `fk_pedido_empresadelivery` | FK | `empresadeliveryid` → `empresadelivery.empresadeliveryid` |
| `ck_pedido_formaentrega` | CHECK | `formaentrega` em (R, P, A, D) |
| `ck_pedido_delivery` | CHECK | `empresadeliveryid` preenchido **se e somente se** `formaentrega` = A ou D |
| `ck_pedido_formapagamento` | CHECK | `formapagamento` vazio ou em (P, C) |
| `ck_pedido_valorreembolso` | CHECK | `valorreembolso` vazio ou ≥ 0 |
| `ck_pedido_statuscancelamento` | CHECK | `statuscancelamento` vazio ou em (A, E, D) |

## Índices

`ixfk_pedido_empresa` (`empresaid`) · `ixfk_pedido_cliente` (`clienteid`) ·
`ixfk_pedido_clienteendereco` (`clienteenderecoid`) · `ixfk_pedido_usuario` (`usuarioid`)

## Tabelas relacionadas

| Tabela | Relação |
|--------|---------|
| `pedidokit` | Kits do pedido (`pedidokit.pedidoid` → `pedido.pedidoid`), com quantidade e preço unitário. |
| `cliente` / `clienteendereco` | Quem pediu e onde entregar. |
| `empresadelivery` | Aplicativo de delivery ou de entregador da empresa, com a taxa (%). |

## Total do pedido (calculado, não gravado)

**Total = Σ (`pedidokit.quantidade` × `pedidokit.precounitario`) + frete**

O frete (`valorfrete`) só entra no total quando o pedido não é delivery e `formaentrega` é P ou A.
