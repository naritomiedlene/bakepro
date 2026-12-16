# Função `lalamove` — como publicar no Supabase

A função guarda as chaves do Lalamove e faz as chamadas à API (cotar, chamar
entregador, consultar, cancelar). O app nunca vê as chaves.

## 1. Rodar o SQL

No **SQL Editor** do Supabase, rode `sql/pedido_entrega_lalamove.sql` e
depois `sql/entrega_rapida.sql`.

## 2. Cadastrar o Lalamove como entrega rápida

No BakePro:
1. Cadastros operacionais > **Entrega Rápida**: novo registro com nome
   **Lalamove** (ativo). O SQL `entrega_rapida.sql` já cria esse registro para
   as empresas que tinham o Lalamove em "Delivery da Empresa".
2. Configurações > **Área de entrega**: confira se o local da confeitaria está
   localizado no mapa (é o ponto de coleta).
3. Cadastro de **Empresa**: confira o celular (é o contato do entregador na coleta).

## 3. Criar a função no painel

1. Supabase > **Edge Functions** > **Deploy a new function** > **Via Editor**.
2. Nome da função: `lalamove` (exatamente assim).
3. Apague o código de exemplo e cole todo o conteúdo de
   `supabase/functions/lalamove/index.ts`.
4. Clique em **Deploy function**.

## 4. Cadastrar os segredos

Supabase > **Edge Functions** > **Secrets** (ou Project Settings > Edge Functions):

| Nome                  | Valor                                   |
|-----------------------|-----------------------------------------|
| `LALAMOVE_API_KEY`    | chave do portal (`pk_test_...`)         |
| `LALAMOVE_API_SECRET` | segredo do portal (`sk_test_...`)       |
| `LALAMOVE_AMBIENTE`   | `sandbox` (depois, `producao`)          |
| `LALAMOVE_MERCADO`    | `BR`                                    |
| `LALAMOVE_SERVICOS`   | `LALAGO,CAR` (tipos cotados)            |

As chaves ficam só aqui — não precisam ir para o chat nem para o código.

## 5. Testar

No BakePro, num pedido "Entregador de app" com a empresa de entrega **Lalamove** e um
endereço do cliente, use **Cotar Lalamove**. No sandbox os valores são fictícios.

Se a mensagem disser "tipo de veículo não disponível", ela lista os tipos aceitos:
ajuste `LALAMOVE_SERVICOS` com eles.

A situação da entrega é atualizada pelo botão do pedido. Para ela mudar sozinha,
publique também a função `lalamove-webhook` (veja o LEIA-ME dela).

Se aparecer erro, veja Edge Functions > `lalamove` > **Logs**.

## Para ir para a conta real

Troque `LALAMOVE_API_KEY`/`LALAMOVE_API_SECRET` pelas chaves de produção e
`LALAMOVE_AMBIENTE` para `producao`. A conta precisa ter saldo na carteira.
