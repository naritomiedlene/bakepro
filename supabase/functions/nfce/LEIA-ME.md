# Função `nfce` — cupom fiscal pela Focus NFe

A função emite, consulta e cancela o cupom fiscal (NFC-e) dos pedidos. Os
tokens da Focus ficam na tabela `empresafiscal`, que o app grava mas não lê.

## 1. Rodar o SQL

No **SQL Editor** do Supabase, rode `sql/nfce_focus.sql`.

## 2. Preparar a empresa na Focus NFe (feito por vocês, fora do app)

1. Criar a conta na Focus NFe e cadastrar a empresa (CNPJ, inscrição estadual,
   regime Simples Nacional, endereço).
2. Enviar o certificado A1 (.pfx) e a senha **no painel da Focus**.
3. Gerar o **CSC** (código de segurança do contribuinte) de homologação e de
   produção no portal da SEFAZ do estado e cadastrá-lo na Focus.
4. Copiar o **token de homologação** e o **token de produção** da empresa.

## 3. Criar a função no painel

1. Supabase > **Edge Functions** > **Deploy a new function** > **Via Editor**.
2. Nome da função: `nfce` (exatamente assim).
3. Apague o código de exemplo e cole todo o conteúdo de
   `supabase/functions/nfce/index.ts`.
4. Clique em **Deploy function**.

Não há segredos para cadastrar: cada empresa grava os próprios tokens no app.

## 4. Configurar no BakePro

1. Configurações > **Cupom fiscal**: ligue a emissão, deixe o ambiente em
   **Homologação**, confira CFOP (5102) e CSOSN (102) com o contador e cole os
   tokens da Focus.
2. Cadastro de **Kit**: preencha o **NCM** (8 dígitos) de cada kit vendido.
3. Cadastro de **Empresa**: confira o CNPJ.

## 5. Testar (homologação)

Num pedido com forma de pagamento definida e já **embalado** (Aguardando
despachar ou Despachado), use **Cupom fiscal > Emitir**. Em homologação o cupom
não tem valor fiscal. Se aparecer erro, a mensagem da SEFAZ/Focus aparece no
app; veja também Edge Functions > `nfce` > **Logs**.

Pontos para conferir no teste (dependem da SEFAZ do estado):
- código do PIX (`17` PIX dinâmico) e do "pago no app" (`99` outros);
- PIS/COFINS CST `49` nos itens;
- pedidos com entrega (própria ou entregador de app): presença `4` (entrega a
  domicílio), modalidade de frete e os dados do cliente. O nome, o CPF/CNPJ e o
  endereço vão sempre; se faltar algum, o app avisa e não emite. O valor do
  frete não vai no cupom;
- entrega em outro estado: a função recusa, porque a NFC-e só vale dentro do
  estado da empresa.

Pedidos de aplicativo de delivery (iFood, Keeta, 99) ainda **não emitem** cupom:
usam um cliente genérico, sem CPF nem endereço, e faltam os dados do
intermediador.

## Para ir para produção

Em Configurações > Cupom fiscal, troque o ambiente para **Produção**.
