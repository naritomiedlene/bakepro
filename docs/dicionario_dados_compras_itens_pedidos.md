# Dicionário de dados: Compras, Itens e Pedidos

Atualizado em 14/12/2026. Banco: Supabase (Postgres), esquema `public`.

**De onde vieram as informações**
- Tabelas e colunas criadas ou alteradas pelos scripts da pasta `sql/` (`compras_1` a `compras_13`, `receita_item_ligacao`, `Pedido_ajustado`, `pedido_*`, `entrega_rapida`, `delivery_preco_unico`, `nfce_focus`).
- Colunas mais antigas, que não têm script no repositório, foram levantadas pelo uso no app. Nelas o tipo aparece entre parênteses com **(conferir)**: é o tipo provável, não o confirmado no banco. Para a listagem exata, rode a consulta do [Anexo](#anexo-consulta-para-conferir-no-banco).

**Convenções**
- PK = chave primária; FK = chave estrangeira; "auto" = número gerado pelo banco.
- Valores em R$ usam `decimal(12,2)`; custos por unidade de uso usam `numeric(14,4)`.
- **RLS** (quem pode ler e gravar):
  - "por empresa": a linha tem `empresaid` e só a empresa do usuário a vê (`app_pode_empresa`);
  - "pela mãe": a linha segue a empresa da tabela mãe.

---

## Visão geral das ligações

```
fornecedor ─┐
            ├── compra ──┬── compraitem ── embalagemcompra ── item ──┬── itemcustohistorico
cartaopagamento ┘        └── pagamentoparcelado                        ├── itemapelido
                                                                     ├── itemimagem
                          embalagemcompra ── embalagemdescricao      └── receita (receitaid)
marca, unidade ── embalagemcompra

cliente ── clienteendereco ── tipoendereco, uf
cliente ── pedido ──┬── pedidokit ── kit
                    ├── notafiscal
                    ├── empresadelivery / entregarapida
                    └── usuario
```

**Ideia central das compras:** o **item** é o que vai nas receitas, numa unidade de uso (g, ml, unid). A **embalagem de compra** é uma forma de comprar esse item: marca, fornecedor e tamanho. A **compra** lança embalagens, e o banco calcula o custo do item por unidade de uso.

---

# 1. Itens

## 1.1 `item` (alterada)

Produto usado nas receitas (ingrediente ou material). RLS por empresa.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| itemid | bigint (conferir) | não | PK, auto. |
| empresaid | bigint (conferir) | não | FK → empresa. |
| nome | varchar(60) | não | Nome do item, sem marca nem tamanho. |
| tipoitemid | bigint (conferir) | não | FK → tipoitem (ingrediente, material...). |
| origem | char(1) | não | `C` = comprado, `P` = produzido pela empresa. |
| unidadeid | bigint (conferir) | não | FK → unidade. **Unidade de uso** nas receitas (g, ml, unid). |
| custounitario | numeric (conferir) | não | **Custo em uso** por unidade de uso, o que as receitas usam. Padrão 0. Ao mudar, gatilhos repassam o valor para ingrediente, material e receita. |
| custoultimo | numeric(14,4) | sim | **Último**: custo por unidade de uso da compra de data mais recente (empate: a lançada por último). Ignora compras excluídas (`X`). Calculado pelo banco. |
| customedio | numeric(14,4) | sim | **Médio**: média ponderada pela quantidade das compras dos últimos N dias, contados da data da última compra. N vem da configuração `item.custo_medio_dias` (padrão 90). Ignora compras excluídas. Calculado pelo banco. |
| custoanterior | numeric(14,4) | sim | Custo em uso antes da última troca (opção **Anterior**). |
| custoorigem | char(1) | não | De onde veio o custo em uso: `C` = cadastro, `U` = último, `M` = médio, `A` = anterior. Padrão `C`. |
| custorevisar | boolean | não | `true` quando uma compra mudou o último ou o médio e ninguém escolheu o custo ainda (selo **Custo a revisar**). Padrão `false`. |
| dataultimacompra | date | sim | Data da compra que define o `custoultimo`. |
| custoatualizadoem | timestamptz | sim | Quando o custo em uso foi trocado pela última vez. |
| receitaid | bigint | sim | FK → receita (`fk_item_receita`, único). Preenchido quando o item é uma receita que virou item: custo, unidade e rendimento vêm da receita. |
| obs | varchar(500) | sim | Observação. |
| marcaid, fornecedorid, compraunidadeid, conteudounidadeid | bigint | sim | **Legado.** Dados de compra antigos do item; hoje ficam em `embalagemcompra`. Desde `compras_9` aceitam nulo. |
| qtdembalagem, qtditemporembalagem, conteudoitem, qtdecomprada, fatorconversao, valorcompra | numeric (conferir) | sim | **Legado**, pelo mesmo motivo. Desde `compras_9` aceitam nulo e perderam as regras de valor. |

Regras: `ck_item_custoorigem` (C, U, M, A); `uk_item_receitaid`.

## 1.2 `embalagemcompra` (nova, `compras_4` e `compras_9`)

Forma de comprar um item: fornecedor, marca e tamanho, convertidos para a unidade de uso do item. RLS pela mãe (`item`).

**Conta:** 1 embalagem = `qtditemporembalagem` × `conteudoitem` × `fatorconversao` unidades de uso.
Exemplo: fardo com 10 pacotes de 1 kg, item usado em g → 10 × 1 × 1000 = 10.000 g.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| embalagemcompraid | bigint | não | PK, auto. |
| itemid | bigint | não | FK → item (apaga junto com o item). |
| fornecedorid | bigint | sim | FK → fornecedor. Vazio = vale para qualquer fornecedor. |
| marcaid | bigint | sim | FK → marca. |
| descricao | varchar(100) | sim | Descrição livre (ex.: "Fardo 10 x 1 kg"). Se vazia, o app monta pelos campos. |
| compraunidadeid | bigint | sim | FK → unidade. Unidade em que se compra (fardo, caixa, pacote). |
| qtditemporembalagem | numeric(12,4) | não | Itens dentro de 1 embalagem (ex.: 10 pacotes). Padrão 1, > 0. |
| conteudoitem | numeric(12,4) | não | Conteúdo de cada item, na unidade de conteúdo (ex.: 1 kg). > 0. |
| conteudounidadeid | bigint | sim | FK → unidade do conteúdo (kg, L, unid). |
| fatorconversao | numeric(14,6) | não | Converte a unidade de conteúdo para a de uso (kg → g = 1000). Padrão 1, > 0. |
| qtdusoporembalagem | numeric(20,6) | — | **Calculada pelo banco:** quantidade na unidade de uso em 1 embalagem. |
| precoembalagem | numeric(14,4) | sim | Preço de 1 embalagem (R$). Base do custo do cadastro do item. ≥ 0. |
| precoatualizadoem | timestamptz | sim | Quando o preço mudou (gatilho). A embalagem com o preço mais recente define o custo do cadastro. |
| codigobarras | varchar(20) | sim | EAN da embalagem, usado para reconhecer o produto na importação da nota. |
| codigofornecedor | varchar(40) | sim | Código do produto no fornecedor. |
| status | char(1) | não | `A` = ativa, `I` = inativa (não aparece em compras novas). |
| datacadastro | timestamptz | não | Padrão `now()`. |
| dataatualizacao | timestamptz | sim | |

Regras: `uk_embalagemcompra_embalagem` impede repetir no mesmo item a combinação fornecedor + marca + unidade + tamanho (vazios contam como iguais).

## 1.3 `embalagemdescricao` (nova, `compras_7`)

Descrições de nota já ligadas a uma embalagem ("De/Para" aprendido). A próxima importação reconhece o produto sozinha. RLS pela mãe (`embalagemcompra`).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| embalagemdescricaoid | bigint | não | PK, auto. |
| embalagemcompraid | bigint | não | FK → embalagemcompra (apaga junto). |
| fornecedorid | bigint | sim | FK → fornecedor da nota em que a descrição apareceu. |
| descricao | varchar(200) | não | Texto como veio na nota. |
| chave | text | — | **Calculada:** descrição normalizada (minúsculas, sem acento, espaços únicos) por `app_texto_chave`. |
| usos | integer | não | Quantas vezes foi usada. Padrão 1. |
| datacadastro | timestamptz | não | Padrão `now()`. |
| dataultimouso | timestamptz | não | Padrão `now()`. |

Regra: única por embalagem + fornecedor + chave. É gravada pela função `app_embalagem_aprender_descricao`.

## 1.4 `itemapelido` (nova, `compras_7`)

Outros nomes do item, usados na busca e na importação. RLS pela mãe (`item`).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| itemapelidoid | bigint | não | PK, auto. |
| itemid | bigint | não | FK → item (apaga junto). |
| apelido | varchar(80) | não | Nome alternativo (não pode ser vazio). |
| chave | text | — | **Calculada:** apelido normalizado. Único por item. |
| datacadastro | timestamptz | não | Padrão `now()`. |

## 1.5 `itemcustohistorico` (nova, `compras_6`)

Uma linha por troca do custo em uso. RLS pela mãe (`item`).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| itemcustohistoricoid | bigint | não | PK, auto. |
| itemid | bigint | não | FK → item (apaga junto). |
| datahora | timestamptz | não | Padrão `now()`. |
| custoantes | numeric(14,4) | sim | Custo em uso antes. |
| custodepois | numeric(14,4) | sim | Custo em uso depois. |
| origem | char(1) | não | Opção escolhida: `C`, `U`, `M`, `A`. |
| custoultimo | numeric(14,4) | sim | Último no momento da troca. |
| customedio | numeric(14,4) | sim | Médio no momento da troca. |
| authid | uuid | sim | Usuário que trocou (`auth.uid()`). |

Não guarda qual compra causou a troca. Por isso o **Ver custos** acha a compra pelo valor.

## 1.6 `itemimagem` (nova, `compras_10`)

Fotos do item. O arquivo fica no Storage, bucket `item-imagens`. RLS por empresa.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| itemimagemid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| itemid | bigint | não | FK → item (apaga junto). |
| caminho | text | não | Caminho do arquivo no bucket. |
| nomearquivo | text | sim | Nome original do arquivo. |
| ordem | integer | não | Ordem de exibição. Padrão 0. |
| datacriacao | timestamptz | não | Padrão `now()`. |

## 1.7 `unidade` (alterada, `compras_8`)

| Coluna nova | Tipo | Nulo | Descrição |
|---|---|---|---|
| grupo | char(1) | sim | `M` = massa, `V` = volume, `C` = comprimento; vazio = contagem (só converte para ela mesma). |
| fatorbase | numeric(14,6) | sim | Quanto 1 desta unidade vale na base do grupo (g, ml, cm). Ex.: kg = 1000. Obrigatório quando há grupo. |

Usadas pela função `app_fator_unidades(de, para)`, que sugere o `fatorconversao` da embalagem.

---

# 2. Compras

## 2.1 `compra` (alterada)

Cabeçalho da compra (nota). RLS por empresa.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| compraid | bigint (conferir) | não | PK, auto. |
| empresaid | bigint (conferir) | não | FK → empresa. |
| fornecedorid | bigint (conferir) | não | FK → fornecedor. |
| numeronf | varchar(35) | não | Número da nota fiscal. |
| datacompra | date (conferir) | não | Data da compra. Define o "Último" e o período do "Médio". |
| valorcompra | decimal(12,2) (conferir) | não | Valor total da compra. Na conclusão é conferido com o total dos itens e das parcelas. |
| formapagamento | char(1) | sim | `1` = PIX, `2` = cartão de débito, `3` = cartão de crédito, `4` = dinheiro. |
| cartaopagamentoid | bigint | sim | FK → cartaopagamento. Obrigatório em `2` e `3`; vazio em `1` e `4`. |
| qtdparcelas | integer | sim | Parcelas (≥ 1). Só faz diferença no crédito. |
| valorparcela | decimal(12,2) | sim | Valor da parcela. |
| datapagamento | date | sim | Data da 1ª parcela (ou da única); as outras caem nos meses seguintes. |
| status | char(1) | não | `E` = em elaboração (padrão), `P` = processado (concluída), `X` = excluído. |

Regras:
- `ck_compra_formapagamento`, `ck_compra_qtdparcelas`, `ck_compra_cartao`, `ck_compra_status`.
- Índice `ix_compra_empresa_status`.

Comportamento:
- **Em elaboração:** dá para editar dados e itens.
- **Processado:** só consulta. Só o administrador (tipo A ou E) pode reabrir; o gatilho `trg_compra_reabrir_so_admin` barra os outros usuários.
- **Excluído:** a lixeira só marca a compra, sem apagar. Os itens dela deixam de contar no último e no médio. **Reativar** volta para Em elaboração.
- Mudar `datacompra` ou `status` recalcula o custo dos itens da compra (`trg_compra_recalcular_custo`).

## 2.2 `compraitem` (alterada)

Produtos lançados na compra. Cada linha é uma embalagem comprada. RLS pela mãe (`compra`).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| compraitemid | bigint (conferir) | não | PK, auto. |
| compraid | bigint (conferir) | não | FK → compra. |
| itemid | bigint (conferir) | não | FK → item. Copiado da embalagem pelo gatilho `trg_compraitem_item_da_embalagem`. |
| embalagemcompraid | bigint | sim | FK → embalagemcompra. Embalagem comprada. |
| quantidade | numeric (conferir) | não | **Número de embalagens.** |
| valorunitario | numeric (conferir) | não | **Valor pago por embalagem, já sem o desconto.** É a base do custo. |
| descontoembalagem | numeric(14,4) | não | Desconto por embalagem (R$). Padrão 0, ≥ 0. Valor da nota = `valorunitario` + `descontoembalagem`. |
| valortotalitem | decimal(12,2) (conferir) | sim | Total da linha = `quantidade` × `valorunitario` (= qtde × (valor da nota − desconto)). |
| datavalidade | date | sim | Validade do lote. Opcional desde `compras_5`. |

Custo por unidade de uso da linha = `valorunitario` ÷ `embalagemcompra.qtdusoporembalagem`.

Incluir, alterar ou excluir uma linha recalcula o último e o médio do item (`trg_compraitem_recalcular_custo`). Se mudarem, o item fica marcado `custorevisar`.

## 2.3 `cartaopagamento` (nova, `compras_2` e `compras_3`)

Cartões da empresa usados para pagar compras. RLS por empresa.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| cartaopagamentoid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| tipo | char(1) | não | `C` = crédito, `D` = débito. |
| finalcartao | char(4) | não | Só os 4 últimos dígitos; o número completo não é guardado. |
| bandeira | varchar(20) | não | Visa, Mastercard, Amex... |
| emissor | varchar(50) | não | Banco emissor. |
| status | char(1) | não | `A` = ativo (padrão), `I` = inativo. |
| diafatura | integer | sim | Dia do vencimento da fatura (1 a 31). |
| diafechamento | integer | sim | Dia do fechamento (1 a 31): compras a partir dele vão para a fatura seguinte. |

Regra: único por empresa + tipo + bandeira + emissor + final.

## 2.4 `pagamentoparcelado` (recriada, `compras_3`)

Parcelas da compra no cartão. **O app só lê:** o gatilho `trg_compra_pagamentoparcelado` gera as linhas ao gravar a compra. RLS pela mãe (`compra`).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| pagamentoparceladoid | bigint | não | PK, auto. |
| compraid | bigint | não | FK → compra (apaga junto). |
| parcela | integer | não | Número da parcela (1, 2, 3...). |
| valor | decimal(12,2) | não | Valor da parcela; a última absorve a diferença de centavos. |
| datapagamento | date | não | Vencimento da fatura em que a parcela cai. |

- **Crédito:** uma linha por parcela.
- **Débito:** uma linha com o valor total.
- **PIX e dinheiro:** nenhuma linha.

## 2.5 `configuracao` (usada)

Tabela chave/valor por empresa. A chave de compras é `item.custo_medio_dias`: período do custo médio, em dias (padrão 90).

---

# 3. Pedidos

As tabelas de pedido foram recriadas pelo `Pedido_ajustado.sql` (08/12/2026) e depois ganharam colunas. Os nomes do script estão em CamelCase, mas no banco ficam em minúsculas.

## 3.1 `cliente`

Clientes da empresa.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| clienteid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| nome | varchar(50) | não | Nome do cliente. |
| tipo | char(1) | não | `F` = pessoa física, `J` = pessoa jurídica. |
| cpf | varchar(15) | sim | CPF (pessoa física). Único por empresa. |
| cnpj | varchar(25) | sim | CNPJ (pessoa jurídica). Único por empresa. |
| email | varchar(50) | sim | E-mail de contato. |
| dddcel | char(2) | não | DDD do celular. |
| cel | varchar(12) | não | Celular. |

A coluna `cep` foi removida (`remover_cliente_cep.sql`): o CEP fica só no endereço.

## 3.2 `tipoendereco`

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| tipoenderecoid | bigint | não | PK, auto. |
| nome | varchar(20) | não | Residencial, Comercial, De parente... Único por empresa. |
| empresaid | bigint | não | FK → empresa. |
| status | char(1) | não | `A` = ativo, `I` = inativo. |

## 3.3 `clienteendereco`

Endereços de entrega do cliente (casa, trabalho, parentes...).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| clienteenderecoid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| clienteid | bigint | não | FK → cliente. |
| tipoenderecoid | bigint | não | FK → tipoendereco. |
| logradouro | varchar(60) | não | Rua, avenida... |
| numero | varchar(20) | não | Número (aceita texto). |
| complemento | varchar(30) | não | Complemento. |
| cidade | varchar(50) | não | Cidade. A área de entrega (`entrega.cidades_atendidas`) é conferida por ela. |
| bairro | varchar(50) | não | Bairro. |
| ufid | bigint | não | FK → uf. |
| cep | varchar(10) | não | CEP. |
| nomecontato | varchar(30) | sim | Quem recebe. |
| status | char(1) | sim | `A` = ativo, `I` = inativo. |
| latitude | varchar(50) | sim | Usada na cotação de entrega (Lalamove). |
| longitude | varchar(50) | sim | Idem. |

## 3.4 `pedido`

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| pedidoid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| clienteid | bigint | não | FK → cliente. |
| tipopedido | char(1) | não | `E` = encomenda, `D` = delivery por app, `B` = balcão via WhatsApp. |
| datapedido | timestamp | não | Data e hora do registro. |
| usuarioid | bigint | não | FK → usuario que registrou. |
| dataenvio | timestamp | sim | Quando foi despachado. |
| status | char(1) | não | `A` = aguardando pagamento, `E` = aguardando embalar, `D` = aguardando despachar, `X` = despachado, `C` = cancelado. |
| clienteenderecoid | bigint | sim | FK → clienteendereco. Vazio quando o cliente retira. |
| dataentrega | timestamp | sim | Data e hora combinadas para entrega ou retirada. |
| observacao | varchar(500) | sim | Recado do cartão, instruções de entrega. |
| formaentrega | char(1) | não | `R` = retirada (padrão), `P` = entrega própria, `A` = entregador de app (ex.: Lalamove), `D` = delivery por app (iFood, 99...). |
| valorfrete | decimal(12,2) | sim | Frete cobrado do cliente (formas `P` e `A`). |
| empresadeliveryid | bigint | sim | FK → empresadelivery. Obrigatório só quando `formaentrega = D`. |
| entregarapidaid | bigint | sim | FK → entregarapida. Obrigatório só quando `formaentrega = A`. |
| codigoexterno | varchar(30) | sim | Número do pedido ou da entrega no app. |
| taxadelivery | decimal(5,2) | sim | Taxa (%) do app, copiada de empresadelivery no momento do pedido. |
| formapagamento | char(1) | sim | `P` = PIX, `C` = cartão de crédito, `A` = pago no app. `A` é obrigatório e exclusivo do tipo `D`. |
| nomeclienteapp | varchar(100) | sim | Nome do cliente como aparece no app de delivery. Só no tipo `D`. |
| datacancelamento | timestamp | sim | Quando foi cancelado. |
| motivocancelamento | varchar(300) | sim | Motivo do cancelamento. |
| statuscancelamento | char(1) | sim | Status em que estava ao cancelar (`A`, `E`, `D`). Usado para **Reativar**. |
| valorreembolso | decimal(12,2) | sim | Valor devolvido (≥ 0); vazio = sem reembolso. |
| datareembolso | timestamp | sim | Data do reembolso. |
| entregaservico | varchar(30) | sim | Veículo no app de entrega (ex.: LALAGO, CAR). |
| entregavalor | decimal(12,2) | sim | Custo da entrega cobrado pelo app (custo da confeitaria). |
| entregastatus | varchar(30) | sim | Situação no app de entrega (ASSIGNING_DRIVER, PICKED_UP, COMPLETED...). |
| entregalink | varchar(500) | sim | Link de acompanhamento para o cliente. |

Regras:
- `ck_pedido_formaentrega`;
- `ck_pedido_delivery`: `D` ↔ empresadelivery;
- `ck_pedido_entregarapida`: `A` ↔ entregarapida;
- `ck_pedido_formapagamento`;
- `ck_pedido_pagamentoapp`: tipo `D` ↔ pagamento `A`;
- `ck_pedido_nomeclienteapp`;
- `ck_pedido_valorreembolso`;
- `ck_pedido_statuscancelamento`.

## 3.5 `pedidokit`

Kits do pedido. Os itens do pedido ficam só aqui: a antiga `pedidoproduto` não é usada.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| pedidokitid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| pedidoid | bigint | não | FK → pedido. |
| kitid | bigint | não | FK → kit. |
| quantidade | decimal(12) | não | Quantidade de kits. |
| precounitario | decimal(12,2) | não | Preço do kit no momento do pedido. |

## 3.6 `entregarapida` (nova)

Empresas de entrega por API (ex.: Lalamove).

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| entregarapidaid | bigint | não | PK, auto. |
| empresaid | bigint | não | FK → empresa. |
| nome | varchar(20) | não | Nome. Único por empresa. |
| status | char(1) | não | `A` = ativo, `I` = inativo. |

## 3.7 Cupom fiscal (NFC-e, `nfce_focus.sql`; integração ainda pendente)

**`empresafiscal`**: configuração do cupom fiscal da empresa. Só o administrador grava.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| empresaid | bigint | não | Empresa. |
| ativo | boolean | não | Emissão ligada. Padrão `false`. |
| ambiente | char(1) | não | `H` = homologação (padrão), `P` = produção. |
| cfop | varchar(4) | não | Padrão 5102 (conferir com o contador). |
| csosn | varchar(3) | não | Padrão 102. |
| tokenhomologacao | varchar(100) | sim | Token da Focus NFe (testes). Só a função `nfce` lê. |
| tokenproducao | varchar(100) | sim | Token da Focus NFe (produção). Só a função `nfce` lê. |

**`notafiscal`**: cupons emitidos, um por tentativa de emissão do pedido.

| Coluna | Tipo | Nulo | Descrição |
|---|---|---|---|
| notafiscalid | bigint | não | PK, auto. |
| empresaid | bigint | não | Empresa. |
| pedidoid | bigint | não | Pedido. |
| referencia | varchar(50) | não | Referência única enviada à Focus. |
| ambiente | char(1) | não | `H` ou `P`. |
| status | varchar(30) | não | autorizado, erro_autorizacao, denegado, cancelado. |
| numero, serie | varchar(15), varchar(5) | sim | Número e série do cupom. |
| chave | varchar(44) | sim | Chave de acesso. |
| mensagem | varchar(1000) | sim | Retorno da SEFAZ. |
| caminhodanfe, caminhoxml | varchar(500) | sim | Arquivos do cupom. |
| qrcodeurl | varchar(1000) | sim | URL do QR Code. |
| valortotal | decimal(12,2) | não | Valor do cupom. |
| cpfdestinatario | varchar(14) | sim | CPF na nota. |
| dataemissao | timestamp | não | Padrão `now()`. |
| usuarioid | bigint | sim | Quem emitiu. |
| datacancelamento | timestamp | sim | Cancelamento. |
| justificativacancelamento | varchar(255) | sim | Motivo do cancelamento. |

Outras alterações ligadas a pedidos:
- `kit.ncm` varchar(8): NCM do kit para o cupom.
- `kitpreco.formapagamento`: aceita `A` (pago no app) para preço de delivery.

---

# 4. Funções e gatilhos do banco (compras e itens)

| Nome | Tipo | O que faz |
|---|---|---|
| `app_item_recalcular_custo_compra(itemid)` | função | Recalcula `custoultimo`, `customedio` e `dataultimacompra`, ignorando compras `X`. Marca `custorevisar` se algum mudou. |
| `app_item_aplicar_custo(itemid, origem)` | função (app) | Aplica a escolha (U, M, A, ou K = manter). Grava `custoanterior`, `custounitario` e `custoorigem`, limpa `custorevisar` e registra em `itemcustohistorico`. |
| `app_empresa_recalcular_custo_compra(empresaid)` | função (app) | Recalcula todos os itens comprados da empresa (sem marcar revisão). Usada quando muda o período do médio. |
| `app_item_custo_cadastro(itemid)` | função | Custo do cadastro (`custoorigem = C`) a partir do preço da embalagem mais recente. |
| `app_fator_unidades(de, para)` | função | Fator entre duas unidades do mesmo grupo (o app faz a mesma conta localmente). |
| `app_texto_chave(texto)` | função | Normaliza texto (minúsculas, sem acento). |
| `app_embalagem_aprender_descricao(...)` | função (app) | Grava ou incrementa uma descrição de nota da embalagem. |
| `trg_compraitem_item_da_embalagem` | gatilho | `compraitem.itemid` = item da embalagem. |
| `trg_compraitem_recalcular_custo` | gatilho | Recalcula o custo do item ao incluir, alterar ou excluir uma linha. |
| `trg_compra_recalcular_custo` | gatilho | Recalcula ao mudar `datacompra` ou `status`. |
| `trg_compra_pagamentoparcelado` | gatilho | Gera as parcelas no cartão. |
| `trg_compra_reabrir_so_admin` | gatilho | Impede reabrir (P → E) quem não é administrador. |
| `trg_embalagemcompra_marcar_preco` | gatilho | Atualiza `precoatualizadoem` quando o preço muda. |
| `embalagemcompra_custo_cadastro` | gatilho | Atualiza o custo do cadastro do item quando a embalagem muda. |
| `trg_item_da_receita`, `trg_receita_atualiza_item`, `trg_item_sync_virouitem`, `trg_ingrediente_trava_ciclo`, `trg_material_trava_ciclo` | gatilhos | Ligação receita ↔ item (`receita_item_ligacao.sql`). |

---

## Anexo: consulta para conferir no banco

Rode no SQL Editor do Supabase para ver tipo, nulo, padrão e comentário reais de cada coluna. É só leitura.

```sql
SELECT c.table_name  AS tabela,
       c.ordinal_position AS ordem,
       c.column_name AS coluna,
       CASE WHEN c.character_maximum_length IS NOT NULL
            THEN c.data_type || '(' || c.character_maximum_length || ')'
            WHEN c.numeric_precision IS NOT NULL AND c.data_type = 'numeric'
            THEN 'numeric(' || c.numeric_precision || ',' || c.numeric_scale || ')'
            ELSE c.data_type END AS tipo,
       c.is_nullable AS nulo,
       c.column_default AS padrao,
       col_description(format('public.%I', c.table_name)::regclass, c.ordinal_position) AS comentario
  FROM information_schema.columns c
 WHERE c.table_schema = 'public'
   AND c.table_name IN ('item', 'embalagemcompra', 'embalagemdescricao', 'itemapelido',
                        'itemcustohistorico', 'itemimagem', 'unidade', 'compra', 'compraitem',
                        'cartaopagamento', 'pagamentoparcelado', 'configuracao',
                        'cliente', 'tipoendereco', 'clienteendereco', 'pedido', 'pedidokit',
                        'entregarapida', 'empresafiscal', 'notafiscal')
 ORDER BY c.table_name, c.ordinal_position;
```
