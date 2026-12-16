# Função `lalamove-webhook` — como publicar no Supabase

Recebe os avisos do Lalamove e grava a situação da entrega no pedido, sem clicar
em atualizar. Quando o entregador coleta, o pedido passa para **Despachado**.

Usa os mesmos segredos da função `lalamove`. Não há SQL para rodar.

## 1. Criar a função

1. Supabase > **Edge Functions** > **Deploy a new function** > **Via Editor**.
2. Nome: `lalamove-webhook` (exatamente assim; o nome entra na assinatura).
3. Apague o exemplo e cole todo o conteúdo de
   `supabase/functions/lalamove-webhook/index.ts`.
4. Clique em **Deploy function**.

## 2. Desligar a exigência de login (obrigatório)

Na função `lalamove-webhook`, aba **Details** (ou **Settings**), desligue
**Verify JWT** e salve. O Lalamove não tem login no app; com a opção ligada, todo
aviso é recusado. Confira depois de publicar de novo: ela pode voltar ligada.

A proteção é a assinatura: aviso que não foi assinado com o segredo da conta é
ignorado.

**Não** desligue essa opção nas outras funções.

## 3. Testar o endereço

Abra no navegador `https://uiuqdjzgedvcsnubnzhm.supabase.co/functions/v1/lalamove-webhook`.
Deve aparecer `{"ok":true}`. Se falar em *authorization*, falta o passo 2.

## 4. Cadastrar no portal do Lalamove

1. Entre no Partner Portal e confira se o ambiente é **SANDBOX**.
2. Em **API KEYS** (ou Developers) > Webhook, cole o endereço acima.
3. Escolha a versão **3** (v3) e salve.

## 5. Testar

1. Chame uma entrega de teste pelo BakePro e deixe a lista de **Pedidos** aberta.
2. No portal, em **RECORDS** > **Select an action**, mude uma etapa por vez.
3. A lista confere as entregas em andamento a cada 20 segundos.

Se não mudar, veja Edge Functions > `lalamove-webhook` > **Logs**:

| No log | O que é |
|---|---|
| Nada | O aviso não chegou: confira o endereço e o *Verify JWT* |
| `chave ou assinatura não confere` | Segredos de outro ambiente, ou nome da função diferente |
| `não é de nenhum pedido` | Entrega criada fora do BakePro |
| `pedido 17: PICKED_UP` | Funcionou |

O portal também lista as tentativas em **Webhook Attempts**. Se o endereço falhar
muitas vezes, o Lalamove o desativa: corrija e salve de novo no portal.

## Para ir para a conta real

Depois de trocar os segredos (LEIA-ME da função `lalamove`), cadastre o mesmo
endereço no portal com o ambiente **Production** selecionado.
