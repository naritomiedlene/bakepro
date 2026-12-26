# Dicionário de dados: atualizações de 14/12 a 26/12/2026

**O que é:** tudo o que mudou no banco desde o último dicionário (14/12/2026). As tabelas alteradas aparecem inteiras, com a definição atual.

**Conferido no banco em:** 26/12/2026. Colunas, tipos, nulos, padrões, restrições e índices vêm da estrutura exportada do Supabase. Funções, gatilhos e regras de acesso vêm dos scripts da pasta `sql/`.

**Continuam valendo** para o que não está aqui: `docs/dicionario_dados_compras_itens_pedidos.md`, `pedido-tabelas-associadas.md` e `cupom-fiscal.md`. Para `pedido`, use este documento. O desenho das ligações está em `docs/diagrama-banco`.

## Resumo das mudanças

| Tabela | Situação | O que mudou | Script |
|--------|----------|-------------|--------|
| `pedido` | Alterada | 4 colunas novas, pagamento em dinheiro, reembolso protegido | `pedido_pagar_depois.sql`, `pedido_frete_cotado.sql`, `pedido_desfazer_reembolso_so_admin.sql` |
| `pedidocomprovante` | **Nova** | Comprovantes de pagamento | `pedido_comprovante.sql` |
| `pedidofoto` | **Nova** | Custos e taxas gravados quando o pedido é pago | `pedido_foto_custos.sql` |
| `produto` | Alterada | Coluna `ncm` | `produto_ncm.sql` |
| `estoque` | Alterada | Ligação com `empresa`; coluna renomeada | `estoque_correcoes.sql` |
| `estoqueprod` | Alterada | Saiu a regra que só permitia um produto por empresa | `estoque_correcoes.sql` |
| `statusencomenda` | Alterada | `datastatus` guarda data e hora | `estoque_correcoes.sql` |
| `configuracao` | Só conteúdo | 3 opções novas; a estrutura não mudou | — |

---

## 1. `pedido`

Registro dos pedidos dos clientes. Os kits ficam em `pedidokit`. Acesso: cada empresa vê só os seus.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `pedidoid` | bigint | Não | automático | **PK.** Número do pedido. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona do pedido. |
| 3 | `clienteid` | bigint | Não | — | **FK → `cliente`.** Cliente que fez o pedido. |
| 4 | `tipopedido` | char(1) | Não | — | `B` = balcão / WhatsApp, `D` = delivery por aplicativo, `E` = encomenda (ainda não usada no app). |
| 5 | `datapedido` | timestamp | Não | — | Data e hora do registro. |
| 6 | `usuarioid` | bigint | Não | — | **FK → `usuario`.** Usuário que registrou o pedido. |
| 7 | `dataenvio` | timestamp | Sim | — | Quando foi despachado (status X). Com o Lalamove, é gravada sozinha na coleta. Também conta o prazo do pedido a receber. |
| 8 | `status` | char(1) | Não | — | Etapa: `A`, `E`, `D`, `X` ou `C` (ver Códigos). |
| 9 | `clienteenderecoid` | bigint | Sim | — | **FK → `clienteendereco`.** Endereço de entrega. Vazio na retirada e no delivery. |
| 10 | `dataentrega` | timestamp | Sim | — | Data e hora combinadas para a entrega ou retirada. |
| 11 | `observacao` | varchar(500) | Sim | — | Observações (recado no cartão, instruções de entrega). |
| 12 | `formaentrega` | char(1) | Não | `'R'` | `R` = retirada, `P` = entrega própria, `A` = entregador de app, `D` = delivery por aplicativo. |
| 13 | `valorfrete` | numeric(12,2) | Sim | — | Frete **cobrado do cliente** (P e A). |
| 14 | `empresadeliveryid` | bigint | Sim | — | **FK → `empresadelivery`.** Aplicativo de delivery. Obrigatório só quando `formaentrega` = D. |
| 15 | `codigoexterno` | varchar(30) | Sim | — | Número do pedido (D) ou da entrega (A) no app. No Lalamove é o `orderId`. |
| 16 | `taxadelivery` | numeric(5,2) | Sim | — | Taxa (%) do aplicativo, copiada de `empresadelivery` no momento do pedido. |
| 17 | `formapagamento` | char(1) | Sim | — | **Alterada: aceita D.** `P` = PIX, `C` = cartão de crédito, `D` = dinheiro, `A` = pago no app. |
| 18 | `datacancelamento` | timestamp | Sim | — | Data e hora do cancelamento. |
| 19 | `motivocancelamento` | varchar(300) | Sim | — | Motivo informado. Recebe também a anotação de reembolso desfeito. |
| 20 | `valorreembolso` | numeric(12,2) | Sim | — | **Protegida.** Valor devolvido. Vazio = sem reembolso. Depois de gravado, só administrador altera. |
| 21 | `datareembolso` | timestamp | Sim | — | **Protegida.** Data do reembolso. Mesma proteção. |
| 22 | `statuscancelamento` | char(1) | Sim | — | Status em que estava ao cancelar (A, E ou D). Usado para reativar. |
| 23 | `entregaservico` | varchar(30) | Sim | — | Veículo no app de entrega (`LALAGO` = moto, `CAR` = carro). |
| 24 | `entregavalor` | numeric(12,2) | Sim | — | Frete **cobrado pelo app** da confeitaria. Atualizado sozinho se o valor mudar no Lalamove. |
| 25 | `entregastatus` | varchar(30) | Sim | — | Situação da entrega no app (`ASSIGNING_DRIVER`, `ON_GOING`, `PICKED_UP`, `COMPLETED`, `CANCELED`...). Atualizada sozinha. |
| 26 | `entregalink` | varchar(500) | Sim | — | Link de acompanhamento para o cliente. |
| 27 | `entregarapidaid` | bigint | Sim | — | **FK → `entregarapida`.** Empresa de entrega rápida (ex.: Lalamove). Obrigatória só quando `formaentrega` = A. |
| 28 | `nomeclienteapp` | varchar(100) | Sim | — | Nome do cliente no app de delivery. Só no tipo D. |
| 29 | `pagardepois` | boolean | Não | `false` | **Nova.** `true` = o pedido segue para embalar e despachar antes de ser pago. |
| 30 | `datarecebimento` | timestamp | Sim | — | **Nova.** Quando o pagamento do "pagar depois" foi recebido. Vazia = a receber. |
| 31 | `fretecotado` | numeric(12,2) | Sim | — | **Nova.** Frete **cotado no app** ao montar o pedido, sem margem e sem taxas. Vazio = sem cotação (inclui os pedidos antigos). |
| 32 | `fretemargem` | numeric(5,2) | Sim | — | **Nova.** Margem de segurança (%) somada à cotação. |

### Códigos de `status`

Fluxo normal: **A → E → D → X**. Pode ser cancelado em A, E ou D.

| Código | Significado | Observação |
|--------|-------------|------------|
| `A` | Aguardando pagamento | Pode ser editado e excluído. |
| `E` | Aguardando embalar | Pago, delivery ou "pagar depois". Os dois últimos ainda podem ser editados e excluídos aqui, enquanto o "pagar depois" não for recebido. |
| `D` | Aguardando despachar | Embalado. É aqui que o entregador é chamado. |
| `X` | Despachado | Grava `dataenvio`. Não pode mais ser cancelado. |
| `C` | Cancelado | Grava `datacancelamento`, `motivocancelamento` e `statuscancelamento`. |

### Pagar depois

- **A receber** = `pagardepois` verdadeiro, `datarecebimento` vazia e pedido não cancelado. Não é um status: o pedido segue o fluxo normal.
- Fica **atrasado** quando foi despachado e passou o prazo da opção `pedido.receber_atraso_dias`.
- Voltar para Aguardando pagamento desfaz o "pagar depois" e o recebimento registrado.
- Cancelar um pedido a receber não pede reembolso, porque não houve pagamento.

### Conta do frete cotado

**Frete calculado = (cotação + margem) ÷ (1 − taxas)**

- **Margem** = `fretecotado` × `fretemargem` ÷ 100.
- **Taxas** = imposto da empresa + taxa do PIX ou do cartão, conforme a forma de pagamento. Dinheiro não tem taxa.
- O resultado preenche `valorfrete`, mas o usuário pode alterar o valor.

| Coluna | Qual frete é |
|--------|--------------|
| `fretecotado` | O que o app cotou ao montar o pedido |
| `valorfrete` | O que o cliente pagou |
| `entregavalor` | O que o app cobrou da confeitaria |

### Restrições

| Nome | Regra | |
|------|-------|---|
| `ck_pedido_pagardepois` | "Pagar depois" só com `tipopedido` = B e `formaentrega` = R ou P | **Nova** |
| `ck_pedido_datarecebimento` | `datarecebimento` só com `pagardepois` verdadeiro | **Nova** |
| `ck_pedido_fretecotado` | `fretecotado` vazio ou ≥ 0 | **Nova** |
| `ck_pedido_fretemargem` | `fretemargem` vazia ou de 0 a 100 | **Nova** |
| `ck_pedido_formapagamento` | Vazia ou em (P, C, D, A) | **Alterada** |
| `ck_pedido_pagamentoapp` | `formapagamento` = A se, e somente se, `tipopedido` = D | |
| `ck_pedido_formaentrega` | Em (R, P, A, D) | |
| `ck_pedido_delivery` | `empresadeliveryid` preenchido se, e somente se, `formaentrega` = D | |
| `ck_pedido_entregarapida` | `entregarapidaid` preenchido se, e somente se, `formaentrega` = A | |
| `ck_pedido_nomeclienteapp` | `nomeclienteapp` só com `tipopedido` = D | |
| `ck_pedido_statuscancelamento` | Vazio ou em (A, E, D) | |
| `ck_pedido_valorreembolso` | Vazio ou ≥ 0 | |

**Índices:** `ixfk_pedido_cliente`, `ixfk_pedido_clienteendereco`, `ixfk_pedido_empresa`, `ixfk_pedido_entregarapida` e `ixfk_pedido_usuario`, cada um na coluna da ligação.

---

## 2. `pedidocomprovante` (nova)

Comprovantes de pagamento do pedido. Um pedido pode ter vários.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `pedidocomprovanteid` | bigint | Não | automático | **PK.** Identificador do comprovante. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona do pedido. |
| 3 | `pedidoid` | bigint | Não | — | **FK → `pedido`.** Pedido pago. Excluir o pedido apaga o registro. |
| 4 | `caminho` | text | Não | — | Caminho do arquivo no bucket: `empresa<id>/pedido<id>/...` |
| 5 | `nomearquivo` | text | Sim | — | Nome original do arquivo. |
| 6 | `datacriacao` | timestamptz | Não | `now()` | Quando foi anexado. |

- **Arquivo:** bucket **privado** `pedido-comprovantes`, até 10 MB, em JPG, PNG, WebP ou PDF.
- **Acesso:** só usuário logado da própria empresa abre, inclui ou exclui, porque o comprovante tem dados do cliente.
- **Índice:** `ix_pedidocomprovante_pedidoid`.

---

## 3. `pedidofoto` (nova)

Guarda os custos, taxas e despesas usados no lucro do pedido, como estavam quando ele foi pago. Assim, mudar um preço hoje não altera o lucro dos pedidos antigos.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `pedidoid` | bigint | Não | — | **PK.** **FK → `pedido`.** Um registro por pedido. Excluir o pedido apaga a foto. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona do pedido. |
| 3 | `datafoto` | timestamp | Não | — | Quando a foto foi tirada ou refeita (hora de Brasília). |
| 4 | `dados` | jsonb | Não | — | Cadastros usados na conta do lucro (ver abaixo). |

**Conteúdo de `dados`**

| Chave | O que guarda |
|-------|--------------|
| `kitproduto` | Produtos de cada kit, com quantidade produzida, categoria, rateio e produção do mês |
| `kitembalagem` | Embalagens de cada kit, com o custo do item |
| `produtoreceita` | Receitas de cada produto, com custo e rendimento |
| `empresasetup` | Imposto e taxas (administrativa, motoboy, PIX e cartão) |
| `despesafixa`, `despesavariavel` | Despesas ativas, com o valor mensal |

**Quando a foto é tirada**

- O pedido sai de Aguardando pagamento (pago ou "pagar depois").
- O pedido já nasce pago (delivery).
- Um kit é incluído ou trocado num pedido já pago: a foto é refeita.
- O administrador usa **Recalcular custos** no Faturamento.
- Pedido cancelado e reativado mantém a foto que tinha.

**Atenção:** pedidos pagos antes de o script rodar (19/12/2026) ganharam a foto com os cadastros daquele momento, não com os da época do pedido.

**Acesso:** só administradores leem. Ninguém grava pelo app: quem grava é o banco. **Índice:** `ixfk_pedidofoto_empresa`.

---

## 4. `produto`

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `produtoid` | bigint | Não | automático | **PK.** Identificador do produto. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona do produto. |
| 3 | `codigo` | varchar(10) | Não | — | Código. Único por empresa. |
| 4 | `nome` | varchar(50) | Não | — | Nome. Único por empresa. |
| 5 | `descricao` | varchar(500) | Sim | — | Descrição. |
| 6 | `qtdestoque` | integer | Sim | — | Quantidade em estoque. As telas de estoque ainda não existem. |
| 7 | `estoqueminimo` | numeric(10,0) | Não | — | Estoque mínimo. |
| 8 | `custototalreceita` | numeric(15,2) | Sim | — | Custo total das receitas do produto. |
| 9 | `valorproduto` | numeric(15,2) | Sim | — | Sem uso no código do app hoje. |
| 10 | `valorvenda` | numeric(10,2) | Sim | — | Preço de venda praticado. |
| 11 | `status` | char(1) | Não | — | `A` = ativo, `I` = inativo. |
| 12 | `qtdestoqueinicial` | integer | Não | — | Quantidade de estoque inicial. |
| 13 | `categoriaid` | bigint | Não | — | **FK → `categoria`.** Categoria, que define o rateio de despesas e o lucro. |
| 14 | `difpercentualvalor` | numeric(10,2) | Não | `0` | Calculada no banco; o app não grava. |
| 15 | `qtdproduzida` | integer | Não | `0` | Unidades produzidas pela composição de receitas. Base do custo por unidade. |
| 16 | `dataatualizacaovalorvenda` | timestamp | Sim | — | Quando o preço de venda foi alterado (UTC). |
| 17 | `lucroatual` | numeric(6,2) | Não | `0` | Sem uso no código do app hoje. |
| 18 | `nome_norm` | text | Sim | calculado | Nome normalizado (minúsculas, espaços únicos), para barrar repetidos. |
| 19 | `ncm` | varchar(8) | Sim | — | **Nova.** NCM do produto, 8 dígitos. Opcional e só informativo: o cupom fiscal usa o NCM do **kit**. |

**Únicos:** `uk_produto_empresa_codigo`, `uk_produto_empresa_nome` e `produto_nome_unique` (nome normalizado).

---

## 5. Estoque e encomendas

As tabelas existem no banco, mas as telas ainda não foram feitas. As descrições sem marcação foram deduzidas do nome da coluna e devem ser confirmadas quando as telas forem criadas.

### 5.1 `estoque`

Estoque dos itens (ingredientes e materiais).

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `estoqueid` | bigint | Não | automático | **PK.** Identificador. |
| 2 | `empresaid` | bigint | Não | — | **Ligação nova.** **FK → `empresa`.** Empresa dona do estoque. |
| 3 | `itemid` | bigint | Não | — | **FK → `item`.** Item em estoque. |
| 4 | `saldoatual` | numeric(16,4) | Não | — | Saldo atual. |
| 5 | `saldoatualgramas` | numeric(16,4) | Sim | — | Saldo atual em gramas. |
| 6 | `customedio` | numeric(16,4) | Não | — | Custo médio. |
| 7 | `custoatual` | numeric(16,4) | Não | — | Custo atual. |
| 8 | `customediogramas` | numeric(16,4) | Não | — | Custo médio por grama. |
| 9 | `custoatualgramas` | numeric(16,4) | Não | — | Custo atual por grama. |
| 10 | `estoqueminimo` | numeric(16,4) | Não | — | Estoque mínimo. |
| 11 | `estoqueseguranca` | numeric(16,0) | Não | — | **Renomeada.** Estoque de segurança. Antes se chamava `estoqueSegurança`. |

**Ligação nova:** `fk_estoque_empresa`. **Único:** `uk_estoque_empresa_item`, um registro por empresa e item.

### 5.2 `estoqueprod`

Estoque de produtos.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `estoqueprodid` | bigint | Não | automático | **PK.** Identificador. Os lotes ficam em `loteprod`. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona do estoque. |
| 3 | `produtoid` | bigint | Sim | — | **FK → `produto`.** Produto em estoque. |

**Removida:** `uk_estoqueprod_empresa_receita`, que só deixava cada empresa ter um produto em estoque. **Continua:** `uk_estoqueprod_empresa_produto`, um registro por empresa e produto.

### 5.3 `statusencomenda`

Histórico de status das encomendas.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `statusencomendaid` | bigint | Não | automático | **PK.** Identificador. |
| 2 | `encomendaid` | bigint | Não | — | Encomenda. **Ainda sem ligação (FK)** com outra tabela. |
| 3 | `datastatus` | timestamp | Não | — | **Alterada.** Data e hora da mudança de status. Antes guardava só a hora. |
| 4 | `status` | char(1) | Não | — | Status da encomenda (códigos ainda não definidos). |

**Pendente**, para quando as encomendas forem feitas: ligar `encomendaid` à tabela certa e restringir a leitura à própria empresa. Hoje qualquer usuário logado pode ler esta tabela.

---

## 6. `configuracao` (opções novas)

Uma linha por opção de cada empresa. Sem linha gravada, vale o padrão.

| # | Coluna | Tipo | Nulo | Padrão | Descrição |
|---|--------|------|------|--------|-----------|
| 1 | `configuracaoid` | bigint | Não | automático | **PK.** Identificador. |
| 2 | `empresaid` | bigint | Não | — | **FK → `empresa`.** Empresa dona da opção. Excluir a empresa apaga as opções. |
| 3 | `chave` | text | Não | — | Nome da opção. Única por empresa. |
| 4 | `valor` | text | Sim | — | Valor escolhido, sempre em texto. |
| 5 | `dataatualizacao` | timestamptz | Não | `now()` | Quando a opção foi alterada. |

| Chave nova | Padrão | O que define |
|------------|--------|--------------|
| `pedido.receber_atraso_dias` | 7 | Dias após o despacho para o pedido a receber contar como atrasado |
| `pedido.frete_margem_pct` | 0 | Margem de segurança (%) sugerida sobre o frete cotado |
| `pedido.impressao_formato` | 80mm | Papel do pedido impresso para o cliente: `80mm` ou `A4` |

---

## 7. Funções e gatilhos novos

| Nome | Tipo | O que faz |
|------|------|-----------|
| `trg_pedido_reembolso_so_admin` | gatilho em `pedido` | Com reembolso registrado, barra o usuário comum de mudar valor, data do reembolso ou status. Registrar o primeiro reembolso é livre. |
| `app_desfazer_reembolso(pedido, e-mail, senha)` | função do app | Desfaz o reembolso com a senha de um administrador e anota isso em `motivocancelamento`. |
| `trg_pedido_foto_status` | gatilho em `pedido` | Tira a foto dos custos quando o pedido sai de Aguardando pagamento, ou quando muda para E, D ou X e ainda não tem foto. |
| `trg_pedidokit_foto` | gatilho em `pedidokit` | Refaz a foto quando um kit entra ou é trocado num pedido pago. |
| `app_gravar_pedidofoto(pedido)` | função interna | Monta e grava a foto. O app não chama direto. |
| `app_pedido_recalcular_custos(pedido)` | função do app | Refaz a foto com os cadastros de hoje. Só administradores. |

Se a foto falhar, o pedido é salvo mesmo assim, e o Faturamento avisa que ele está sem os custos gravados.

---

## 8. Correções ao dicionário anterior

Pontos que estavam marcados "(conferir)", incompletos ou diferentes do banco. Não são mudanças: o banco já era assim.

| Tabela | Coluna | Tipo | Nulo | Observação |
|--------|--------|------|------|------------|
| `item` | `custounitario` | real | Sim | O dicionário anterior dizia "não nulo"; a coluna aceita nulo |
| `item` | `qtdembalagem` | integer | Sim | Tipo confirmado |
| `item` | `qtditemporembalagem` | integer | Sim | Tipo confirmado |
| `item` | `conteudoitem` | numeric(12,4) | Sim | Tipo confirmado |
| `item` | `qtdecomprada` | numeric(10,2) | Sim | Tipo confirmado |
| `item` | `fatorconversao` | numeric(11,4) | Sim | Tipo confirmado |
| `item` | `valorcompra` | numeric(12,2) | Sim | Tipo confirmado |
| `item` | `dataatualizacao` | timestamp | Não | Não estava no dicionário |
| `item` | `qtdecompradaitem` | numeric(18,4) | Não | Não estava no dicionário |
| `item` | `nome_norm` | text | Sim | Não estava no dicionário. Nome normalizado, calculado |
| `compraitem` | `quantidade` | numeric(12,2) | Não | Tipo confirmado |
| `compraitem` | `valorunitario` | numeric(12,2) | Não | Tipo confirmado |
| `compraitem` | `valortotalitem` | numeric(12,2) | Não | O dicionário anterior dizia que aceitava nulo; é obrigatória |
| `unidade` | `unidadeid` | bigint | Não | Não estava no dicionário. PK |
| `unidade` | `unidade` | varchar(10) | Não | Não estava no dicionário. Sigla da unidade |
| `unidade` | `unidade_norm` | text | Sim | Não estava no dicionário. Usada para barrar repetidos |
| `empresadelivery` | `taxadelivery` | numeric(6,2) | Não | Tipo confirmado |
| `delivery` | `nome_norm` | text | Sim | Tipo confirmado |

As demais colunas marcadas "(conferir)" estavam certas.
