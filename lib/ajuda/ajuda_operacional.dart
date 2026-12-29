import 'package:bakepro/ajuda/ajuda_tela.dart';

/// Ajuda das telas de Pedidos e Compras.
const Map<String, AjudaTela> ajudaOperacional = {
  'pedido': AjudaTela(
    titulo: 'Pedidos',
    resumo: 'Acompanhe cada pedido, do registro ao despacho. O status muda pelos ícones do card, nesta lista.',
    passos: [
      'Clique em Novo para registrar o pedido. Os de balcão e WhatsApp entram em "Aguardando pagamento". Os de aplicativo já estão pagos e entram em "Aguardando embalar".',
      'Quando o cliente pagar, sinalize como pagamento confirmado. Se quiser, carregue o comprovante na mesma janela.',
      'Imprima a comanda, separe os kits e sinalize como embalado.',
      'Quando o pedido sair, sinalize como despachado. A data e a hora ficam registradas.',
    ],
    campos: [
      AjudaTopico('Em andamento', 'O filtro que abre a tela: todos os pedidos que ainda pedem alguma ação, inclusive os despachados que falta receber. Os outros despachados e os cancelados ficam nos demais filtros.'),
      AjudaTopico('A receber', 'Pedido em que o cliente paga depois da entrega. Quando ele pagar, use o ícone de registrar o pagamento recebido. Se passar do prazo definido em Configurações, o pedido aparece como atrasado e sobe para o topo.'),
      AjudaTopico('Comanda e impressão', 'A comanda é para a cozinha embalar. "Imprimir pedido" é a versão para o cliente, com os preços e sem as taxas.'),
      AjudaTopico('Seta de ordem', 'Mostra primeiro as entregas mais recentes ou as mais antigas.'),
    ],
    duvidas: [
      AjudaTopico('Avancei a etapa por engano', 'Use o ícone de voltar etapa no card. Pedido de aplicativo não volta para "Aguardando pagamento", porque já foi pago no app.'),
      AjudaTopico('O que ainda posso mudar depois do pagamento?', 'Até o despacho: a data e a hora previstas, o endereço e a observação. Para mudar kits, cliente ou valores, volte o pedido para "Aguardando pagamento". Pedidos de aplicativo e "Pagar depois" podem ser alterados por inteiro até serem embalados.'),
      AjudaTopico('Excluir ou cancelar?', 'Excluir apaga o pedido e só é possível enquanto a lixeira aparece no card. Cancelar guarda o histórico e o motivo, e o pedido pode ser reativado enquanto não houver reembolso registrado.'),
      AjudaTopico('Cancelei um pedido pago', 'Ele fica com "reembolso pendente". Devolva o dinheiro ao cliente e registre o valor e a data pelo ícone de reembolso. Em pedido de aplicativo, quem devolve é o app.'),
      AjudaTopico('Não consigo cancelar um pedido despachado', 'Depois do despacho não dá para cancelar. Se foi engano, volte a etapa primeiro.'),
      AjudaTopico('Pede o email e a senha de um administrador', 'Cancelar ou excluir pedido de aplicativo precisa da autorização de um administrador da empresa.'),
    ],
  ),
  'pedido_tela': AjudaTela(
    titulo: 'Dados do pedido',
    resumo: 'Aqui você registra o que o cliente comprou, como ele paga e como recebe.',
    passos: [
      'Escolha o tipo: Balcão/WhatsApp, para venda direta, ou Delivery, para pedido feito em aplicativo, como o iFood.',
      'Escolha a forma de pagamento e o cliente. Se ele ainda não existe, cadastre pelo próprio campo.',
      'Informe a entrega: retirada, entrega própria ou entregador de app. Defina a data e a hora previstas.',
      'Adicione os kits e as quantidades. O preço vem preenchido.',
      'Confira o total e salve.',
    ],
    campos: [
      AjudaTopico('Preço unitário', 'É o preço praticado do kit para o canal e a forma de pagamento escolhidos. Dinheiro usa o preço do PIX. Você pode digitar outro valor só para este pedido.'),
      AjudaTopico('Pagar depois', 'O pedido segue para embalar sem o pagamento e fica "A receber". Só vale para balcão com retirada ou entrega própria.'),
      AjudaTopico('Nome do cliente no app', 'No Delivery, use o "Cliente de aplicativo" e digite o nome como aparece no app. É ele que sai na comanda.'),
      AjudaTopico('Frete cobrado', 'O valor que o cliente paga pela entrega. Ele soma no total do pedido.'),
      AjudaTopico('Valor líquido', 'O que sobra do total depois das taxas e do imposto. É uma estimativa com os percentuais do cadastro da empresa e ainda não desconta o custo dos produtos.'),
    ],
    duvidas: [
      AjudaTopico('O preço do kit veio em branco', 'O kit não tem preço praticado para esse canal e pagamento. Digite o preço ou preencha no cadastro do kit.'),
      AjudaTopico('Mudei o pagamento e o sistema quer trocar os preços', 'Cada canal e forma de pagamento tem o seu preço. O sistema mostra de quanto para quanto cada kit vai antes de trocar.'),
      AjudaTopico('Não consigo adicionar kits', 'Escolha antes a forma de pagamento. No Delivery, escolha também o aplicativo.'),
      AjudaTopico('Um kit não aparece na lista', 'Ele pode estar inativo, em outra classificação ou ser vendido só no delivery.'),
      AjudaTopico('Um campo não deixa alterar', 'O pedido já foi pago ou despachado. Toque no campo para ver o motivo.'),
      AjudaTopico('A comanda e o PDF estão apagados', 'Salve o pedido primeiro. Eles usam o que está gravado.'),
    ],
  ),
  'compra': AjudaTela(
    titulo: 'Compras',
    resumo: 'Registre o que você comprou e quanto pagou. As compras atualizam o último custo e o custo médio dos itens.',
    passos: [
      'Clique em "Nova compra - Ler nota" para preencher por foto ou pelo XML da nota, ou em Novo para digitar.',
      'Confira o fornecedor, a data, o valor e o pagamento, e salve.',
      'Lance os itens: "Importar" lê os itens da nota e "Adicionar" lança um por vez.',
      'Confira se o total dos itens bate com o valor da compra.',
      'Clique em "Concluir compra".',
    ],
    campos: [
      AjudaTopico('Status', '"Em elaboração" pode ser alterada. "Processado" foi concluída e fica só para consulta. "Excluído" não conta no custo dos itens.'),
      AjudaTopico('Ler nota', 'Aceita foto da nota inteira ou o arquivo XML que o fornecedor manda por email. O XML traz os dados exatos. Na foto, confira tudo. Nota grande: tire uma foto de cada parte.'),
      AjudaTopico('Parcelas', 'Aparecem na compra com cartão de crédito. As datas saem do vencimento e do fechamento cadastrados em Cartão de Pagamento.'),
    ],
    duvidas: [
      AjudaTopico('Os totais não batem', 'Confira a quantidade, o valor e o desconto de cada item. Se a diferença estiver certa, como um frete, use "Concluir assim mesmo".'),
      AjudaTopico('Preciso mudar uma compra concluída', 'Abra a compra e use "Reabrir". Só o administrador da empresa pode fazer isso.'),
      AjudaTopico('Excluí uma compra por engano', 'Escolha o status "Excluído" no filtro, abra a compra e use "Reativar".'),
      AjudaTopico('A compra não entrou na fatura que eu esperava', 'Use "Passar para a fatura seguinte": todas as parcelas vão para o mês seguinte. A compra precisa estar em elaboração.'),
      AjudaTopico('O sistema perguntou qual custo usar', 'A compra mudou o custo de um item. Escolha o que deve valer nas receitas: o último, o médio ou o atual.'),
    ],
  ),
  'compraitem': AjudaTela(
    titulo: 'Itens da compra',
    resumo: 'O que veio na compra, com a quantidade e o valor pago. Cada linha aponta para uma embalagem de compra, que leva o custo até o item certo.',
    passos: [
      'Para lançar um por vez, use "Adicionar": escolha a embalagem, a quantidade e o valor por embalagem.',
      'Para ler da nota, use "Importar" e escolha arquivo, câmera ou galeria.',
      'Na importação, confira cada linha e escolha a embalagem no campo De/Para.',
      'Clique em Processar para lançar todas as linhas na compra.',
    ],
    campos: [
      AjudaTopico('De/Para', 'Liga o nome que está na nota à embalagem do seu cadastro. O sistema guarda a escolha e reconhece o produto nas próximas notas.'),
      AjudaTopico('Qtde de embalagens', 'Quantas embalagens você comprou, e não o peso. Exemplo: 3 latas de 395 g são 3 embalagens.'),
      AjudaTopico('Desconto por embalagem', 'O desconto de cada unidade, e não o total. O custo do item já sai com ele descontado.'),
      AjudaTopico('Data de validade', 'É opcional.'),
    ],
    duvidas: [
      AjudaTopico('A embalagem não está na lista', 'Use "Cadastrar nova embalagem" no próprio campo. Ela junta o item, a marca e o tamanho.'),
      AjudaTopico('A foto não trouxe todos os itens', 'Tire outra foto, mais nítida e com a nota reta. Você também pode incluir as linhas que faltam à mão.'),
      AjudaTopico('Aparece que a soma não bate com o valor da compra', 'Alguma quantidade, valor ou desconto foi lido errado. Confira linha por linha antes de processar.'),
      AjudaTopico('Não consigo processar', 'Todas as linhas precisam ter a embalagem escolhida, a quantidade e o valor. Remova as que não interessam.'),
    ],
  ),
};
