# Função `uber-direct` — como publicar no Supabase

A função guarda as chaves da Uber Direct e faz as chamadas à API (cotar, chamar
entregador, consultar, cancelar). O app nunca vê as chaves. Funciona igual à
função `lalamove`: as duas podem estar ativas ao mesmo tempo.

Não precisa de SQL: a Uber Direct usa as mesmas colunas de entrega do pedido
(`codigoexterno`, `entregaservico`, `entregavalor`, `entregastatus`, `entregalink`).

## 1. Conta e chaves na Uber

1. Crie a conta empresarial em **direct.uber.com** (conta do **Brasil** — chaves
   de outra região autenticam, mas não devolvem cotação).
2. No Direct Dashboard, aba **Developer**, copie **Customer ID**, **Client ID** e
   **Client Secret**. Comece pelas chaves de **teste**: ligue o modo **Test**
   no painel antes de copiar. As chaves do modo Live (produção) cotam preços
   reais e, ao chamar o entregador, chamam um entregador de verdade.

## 2. Cadastrar a Uber Direct como entrega rápida

No BakePro:
1. Cadastros operacionais > **Entrega Rápida**: novo registro com nome
   **Uber Direct** (ativo). O app reconhece a Uber pela palavra "Uber" no nome.
2. Configurações > **Área de entrega**: confira se o local da confeitaria está
   localizado no mapa (é o ponto de coleta).
3. Cadastro de **Empresa**: confira endereço, CEP e celular (o celular é o
   contato do entregador na coleta).
4. O cliente precisa ter **celular** e o endereço localizado no mapa.

## 3. Criar a função no painel

1. Supabase > **Edge Functions** > **Deploy a new function** > **Via Editor**.
2. Nome da função: `uber-direct` (exatamente assim).
3. Apague o código de exemplo e cole todo o conteúdo de
   `supabase/functions/uber-direct/index.ts`.
4. Clique em **Deploy function**.

## 4. Cadastrar os segredos

Supabase > **Edge Functions** > **Secrets**:

| Nome                 | Valor                                              |
|----------------------|----------------------------------------------------|
| `UBER_CLIENT_ID`     | Client ID do Direct Dashboard                      |
| `UBER_CLIENT_SECRET` | Client Secret do Direct Dashboard                  |
| `UBER_CUSTOMER_ID`   | Customer ID do Direct Dashboard                    |
| `UBER_AMBIENTE`      | `teste` (depois, `producao`)                       |
| `UBER_TAMANHO`       | `small` (opcional: `medium`, `large`, `xlarge`)    |

As chaves ficam só aqui — não precisam ir para o chat nem para o código.

## 5. Testar

No BakePro, num pedido "Entregador de app" com a empresa de entrega
**Uber Direct** e um endereço do cliente, use **Cotar Uber Direct**.

Com `UBER_AMBIENTE = teste`, ao chamar o entregador a Uber usa um entregador
simulado que avança sozinho (procurando → coleta → entrega). Use o botão de
atualizar a situação na lista de pedidos para acompanhar.

Se aparecer erro, veja Edge Functions > `uber-direct` > **Logs**.

## Diferenças em relação ao Lalamove

- A Uber escolhe o veículo; não há opção de moto/carro nem bolsa térmica.
  As observações da entrega levam "Confeitaria: manter na horizontal, frágil".
- Valores vêm em centavos e são convertidos para reais.
- A situação da entrega é atualizada pelo botão (webhook automático fica para depois).

## Para ir para a conta real

Troque `UBER_CLIENT_ID`, `UBER_CLIENT_SECRET` e `UBER_CUSTOMER_ID` pelas chaves
de produção e `UBER_AMBIENTE` para `producao`. A conta precisa ter forma de
pagamento cadastrada no Direct Dashboard.
