import 'package:bakepro/ajuda/ajuda_tela.dart';

/// Ajuda dos Relatórios e da lista de Itens.
const Map<String, AjudaTela> ajudaRelatorios = {
  'relatorios': AjudaTela(
    titulo: 'Qual relatório usar?',
    resumo: 'Cada relatório responde a uma pergunta. Escolha pela sua dúvida. Se algum não aparecer para você, ele não está liberado no seu perfil de acesso.',
    duvidas: [
      AjudaTopico('O que preciso comprar e preparar?', 'Composição de kits: informe quantos kits vai fazer e veja as receitas, os ingredientes e as embalagens.'),
      AjudaTopico('Quanto vendi?', 'Faturamento: o valor vendido por canal, por forma de pagamento e por dia.'),
      AjudaTopico('Quanto ganhei?', 'Faturamento e Lucro: a conta do período, do que entrou até o lucro líquido, e o lucro de cada pedido.'),
      AjudaTopico('Quais doces saem mais?', 'Doces vendidos: a quantidade de cada doce e de cada kit.'),
      AjudaTopico('Meus preços cobrem os custos?', 'Custo, preço e lucro por produto: compara o preço que você cobra com o calculado.'),
      AjudaTopico('O frete que cobro está certo?', 'Variação do frete: compara o frete cotado com o que o app de entrega cobrou.'),
      AjudaTopico('O que tenho em cada lote?', 'Estoque de Produtos por lote e Estoque de Produção por lote: a quantidade, o local e a validade de cada lote.'),
    ],
  ),
  'rel_composicao_kits': AjudaTela(
    titulo: 'Composição de kits',
    resumo: 'Informe quantos kits vai produzir e receba a lista do que preparar e separar: produtos, receitas, ingredientes, materiais e embalagens.',
    passos: [
      'Escolha uma ou mais classificações de kit. "Todas" marca tudo.',
      'Digite a quantidade de cada kit.',
      'Clique em "Gerar relatório". Ele abre em PDF, para ver, imprimir ou salvar.',
      'Use "Zerar" para limpar as quantidades e começar de novo.',
    ],
    campos: [
      AjudaTopico('Receitas a preparar', 'Quanto fazer de cada receita e quantas receitas inteiras isso dá. As que entram em outras receitas vêm primeiro.'),
      AjudaTopico('Total consolidado dos itens', 'A soma de cada item em todos os kits. É a parte do relatório que serve como lista de compras.'),
      AjudaTopico('Equivale a / separar', 'Converte para a unidade em que você compra. Exemplo: 300 g de ovo, com 50 g cada, viram 6 ovos. Quando não dá um número inteiro, arredonda para cima.'),
      AjudaTopico('Custo total estimado', 'Usa o custo atual dos itens. Não inclui despesas, imposto nem taxas.'),
    ],
    duvidas: [
      AjudaTopico('Um kit não aparece', 'Só os kits ativos aparecem, dentro da classificação deles. Os kits sem classificação ficam em "Sem classificação".'),
      AjudaTopico('Há um asterisco (*) ao lado de um item', 'Ele é produzido por você, mas não está ligado a uma receita, e por isso os ingredientes dele não aparecem. Ligue pela lista de receitas, em "Controlar estoque".'),
      AjudaTopico('O final do relatório mostra "Atenção"', 'Falta algum cadastro para fazer a conta: a "Qtd receita" de uma receita, a "Qtde produzida" de um produto ou as receitas dele. Corrija e gere de novo.'),
      AjudaTopico('O relatório desconta o que já tenho em estoque?', 'Não. Ele mostra o total necessário. Confira o que você já tem antes de comprar.'),
      AjudaTopico('As quantidades ficam salvas?', 'Não. Ao sair da tela, elas são apagadas. Salve o PDF se precisar consultar depois.'),
    ],
  ),
  'rel_faturamento': AjudaTela(
    titulo: 'Faturamento',
    resumo: 'Quanto você vendeu no período, por canal de venda, forma de pagamento e dia.',
    passos: [
      'Escolha o período pelos atalhos ou pelas datas De e Até.',
      'Escolha se conta pela data do pedido ou da entrega.',
      'Escolha os pedidos: pagos, não pagos ou todos.',
      'Toque em um cartão do alto para ver como o valor foi calculado.',
      'Toque em um canal, um pagamento ou um dia para ver os pedidos.',
    ],
    campos: [
      AjudaTopico('Faturamento Bruto', 'Kits + frete cobrado do cliente. Nas encomendas entram também os produtos e os adicionais, já com o desconto. A encomenda fica em "Não pagos" até o cliente pagar tudo, e entra com o valor inteiro.'),
      AjudaTopico('Faturamento Líquido', 'O bruto menos o imposto e as taxas de aplicativo, PIX, cartão e motoboy. Ainda não desconta os custos. Só aparece para administradores.'),
      AjudaTopico('Lucro', 'O líquido menos o custo dos doces e das embalagens. Só aparece para administradores.'),
      AjudaTopico('Lucro Líquido', 'O lucro menos a parte das despesas fixas e variáveis que cabe aos doces vendidos. Só aparece para administradores.'),
      AjudaTopico('Ticket médio', 'O valor médio de cada pedido: faturamento bruto ÷ número de pedidos.'),
      AjudaTopico('Fora do faturamento', 'Os pedidos do período que o filtro de pagamento deixou de fora. Eles não somam no total.'),
    ],
    duvidas: [
      AjudaTopico('Um pedido não aparece', 'Confira o período, a data usada e o filtro de pagamento. Pela data da entrega, pedidos sem essa data não entram. Cancelados nunca entram.'),
      AjudaTopico('O líquido ou o lucro mostra um traço', 'Falta cadastrar o "Imposto e taxas da empresa" ou a taxa do aplicativo em "Delivery da Empresa".'),
      AjudaTopico('Mudei um custo e o lucro do pedido não mudou', 'Os custos e as taxas são gravados quando o pedido sai de "Aguardando pagamento". Assim, o lucro antigo não muda sozinho.'),
      AjudaTopico('O custo estava errado quando o pedido foi pago', 'Corrija o cadastro, abra o pedido neste relatório e use "Recalcular custos". Só administradores podem, e não dá para desfazer.'),
      AjudaTopico('Aparece "Custo incompleto"', 'Algum doce ou embalagem está sem custo no cadastro. O lucro real é menor que o mostrado.'),
    ],
  ),
  'rel_faturamento_lucro': AjudaTela(
    titulo: 'Faturamento e Lucro',
    resumo: 'A conta completa do período, do que os clientes pagaram até o lucro líquido, e o lucro de cada pedido.',
    passos: [
      'Escolha o período e a data que conta: a do pedido ou a da entrega.',
      'Escolha os pedidos: pagos, não pagos ou todos.',
      'Leia o "Total do período" de cima para baixo: cada linha soma ou desconta um valor.',
      'Veja abaixo o lucro de cada pedido. Toque em um deles para abrir.',
    ],
    campos: [
      AjudaTopico('Faturamento Líquido', 'O que sobra depois do imposto e das taxas de aplicativo, PIX, cartão e entrega.'),
      AjudaTopico('Lucro', 'O faturamento líquido menos o custo dos doces e das embalagens. Ainda não desconta as despesas.'),
      AjudaTopico('Lucro Líquido', 'O ganho final: o lucro menos o rateio das despesas fixas e variáveis.'),
      AjudaTopico('Rateio das despesas', 'A parte das despesas do mês que cabe aos doces vendidos, pelo percentual e pela produção mensal da categoria de cada um.'),
      AjudaTopico('Taxa adm. no lucro', 'A taxa administrativa sobre as embalagens, que já está no preço do kit. Ela fica para a empresa e já faz parte do lucro: não some de novo.'),
    ],
    duvidas: [
      AjudaTopico('Um pedido aparece em cinza', 'Ele está fora do total, por causa do filtro de pagamento.'),
      AjudaTopico('O que quer dizer "previsto"?', 'O pedido ainda aguarda o pagamento. O lucro usa os custos de hoje e pode mudar até ele ser pago.'),
      AjudaTopico('O lucro líquido está negativo', 'O que sobrou das vendas não pagou as despesas. Compare os preços com os calculados na Precificação e confira as despesas e o rateio das categorias.'),
      AjudaTopico('Preciso corrigir o custo de um pedido antigo', 'Corrija o cadastro e use "Recalcular custos" no pedido, pelo relatório Faturamento.'),
      AjudaTopico('Aparece "sem rateio de despesas"', 'A categoria do doce está sem o rateio ou sem a produção mensal. Preencha em Categoria de Produto: sem isso, o lucro líquido fica maior que o real.'),
    ],
  ),
  'rel_custo_preco_produtos': AjudaTela(
    titulo: 'Custo, preço e lucro por produto',
    resumo: 'Todos os produtos ativos em uma tabela, para comparar o custo, o preço calculado e o preço que você cobra.',
    passos: [
      'Escolha a categoria ou busque pelo nome do produto.',
      'Procure os destaques de cor na coluna "Lucro atual".',
      'Clique em "Gerar PDF" para imprimir ou salvar os produtos filtrados.',
    ],
    campos: [
      AjudaTopico('Custo de produção', 'O custo para fazer toda a "Qtd produzida". Ao lado, "Custo produção / un." é o de uma unidade.'),
      AjudaTopico('Preço venda calculado', 'O custo e as despesas de uma unidade, mais a margem de lucro da categoria.'),
      AjudaTopico('Preço venda definido', 'O que você decidiu cobrar.'),
      AjudaTopico('Lucro atual', 'Quanto o preço definido fica acima do custo com despesas, antes do imposto e das taxas.'),
    ],
    duvidas: [
      AjudaTopico('O que indica a cor do lucro atual?', 'Vermelho escuro: o preço não cobre o custo com despesas. Marrom-amarelado: está abaixo da margem da categoria. Sem cor: está dentro da margem.'),
      AjudaTopico('Um valor mostra um traço', 'Falta o custo das receitas, a quantidade produzida, a categoria ou o preço definido do produto.'),
      AjudaTopico('Como mudo um preço?', 'Neste relatório, não dá. Use a "Precificação de produtos", no menu Operacional.'),
    ],
  ),
  'rel_doces_vendidos': AjudaTela(
    titulo: 'Doces vendidos',
    resumo: 'Quantas unidades de cada doce e de cada kit foram vendidas no período.',
    passos: [
      'Escolha o período pelos atalhos ou pelas datas De e Até.',
      'Escolha se conta pela data do pedido ou da entrega.',
      'Veja os doces por categoria e, no fim, os kits.',
      'Toque em um doce ou kit para ver os pedidos.',
    ],
    campos: [
      AjudaTopico('Quantidade de doces', 'Kits vendidos × quantidade do doce em cada kit. Exemplo: 3 kits com 4 brigadeiros são 12 brigadeiros.'),
      AjudaTopico('Percentual', 'A parte de cada doce no total de doces vendidos.'),
    ],
    duvidas: [
      AjudaTopico('Quais pedidos entram?', 'Os que já saíram de "Aguardando pagamento", inclusive os "Pagar depois" que ainda falta receber. Cancelados não entram.'),
      AjudaTopico('O número de um mês antigo mudou', 'A conta usa os produtos que o kit tem hoje. Se você mudou a composição do kit, o resultado de antes muda também.'),
      AjudaTopico('Um kit não soma doces', 'Ele está sem produtos no cadastro. O aviso no fim da tela mostra quais são.'),
    ],
  ),
  'rel_variacao_frete': AjudaTela(
    titulo: 'Variação do frete',
    resumo: 'Compara o frete cotado ao montar o pedido com o que a Lalamove ou a Uber cobrou. Use para saber se a sua margem de segurança é suficiente.',
    passos: [
      'Escolha o período e a data que conta.',
      'Veja a variação média e quantas entregas a margem cobriu.',
      'Toque em uma entrega para abrir o pedido.',
    ],
    campos: [
      AjudaTopico('Variação', 'Quanto o valor cobrado ficou acima ou abaixo do cotado. Exemplo: cotado a R\$ 20,00 e cobrado a R\$ 22,00 dá +10%.'),
      AjudaTopico('Cotado', 'O valor informado pelo app ao montar o pedido, sem a margem e sem o imposto.'),
      AjudaTopico('Margem cobriu', 'O frete cotado + a margem de segurança do pedido pagou o que o app cobrou.'),
      AjudaTopico('Cores', 'Vermelho: o app cobrou mais que o cotado. Verde: cobrou menos.'),
    ],
    duvidas: [
      AjudaTopico('A margem quase nunca cobre', 'Aumente a margem somada ao frete em Configurações, na parte de Pedidos. Ela vale para os próximos pedidos.'),
      AjudaTopico('Uma entrega não aparece', 'Só entram as entregas chamadas pelo app e que tinham o frete cotado gravado. Canceladas e recusadas não entram.'),
      AjudaTopico('Por que o valor cobrado muda?', 'O app recalcula o preço na hora da chamada. Horário de pico e troca de moto para carro também mudam o valor.'),
    ],
  ),
  'rel_estoque_produtos': AjudaTela(
    titulo: 'Estoque de Produtos por lote',
    resumo: 'Quanto há de cada produto em cada lote, onde está guardado e quando vence. Use para conferir a geladeira e o freezer, ou para saber o que usar primeiro.',
    passos: [
      'Escolha a categoria ou o local, ou busque pelo nome.',
      'Veja os lotes embaixo de cada nome. O que vence primeiro aparece antes.',
      'Clique em "Gerar PDF" para imprimir ou salvar o que está filtrado.',
    ],
    campos: [
      AjudaTopico('Disponível', 'O saldo dentro da validade, menos o que está reservado para pedidos e encomendas. Exemplo: 30 no estoque e 5 reservados dão 25 disponíveis.'),
      AjudaTopico('Quantidade do lote', 'O que resta naquele lote hoje. A reserva não escolhe lote, por isso ela só é descontada no total.'),
      AjudaTopico('Neste local', 'Aparece no lugar de "Disponível" quando você filtra um local. Soma só os lotes dele, sem descontar a reserva.'),
      AjudaTopico('Vermelho', 'Lote vencido, que não conta no disponível, ou total negativo: há mais reservado do que no estoque.'),
    ],
    duvidas: [
      AjudaTopico('Um produto não aparece', 'Só entra o que tem algum lote com saldo. Para ver tudo, use Operacional > Estoque de Produtos.'),
      AjudaTopico('A quantidade está errada', 'Este relatório é só para consulta. Corrija pela contagem, em Operacional > Estoque de Produtos.'),
    ],
  ),
  'rel_estoque_producao': AjudaTela(
    titulo: 'Estoque de Produção por lote',
    resumo: 'Quanto há de cada item e de cada base pronta em cada lote, onde está guardado e quando vence. Use para conferir a geladeira e o freezer, ou para saber o que usar primeiro.',
    passos: [
      'Escolha o tipo ou o local, ou busque pelo nome.',
      'Veja os lotes embaixo de cada nome. O que vence primeiro aparece antes.',
      'Clique em "Gerar PDF" para imprimir ou salvar o que está filtrado.',
    ],
    campos: [
      AjudaTopico('Disponível', 'O saldo dentro da validade, menos o que está reservado para pedidos e encomendas. Exemplo: 30 no estoque e 5 reservados dão 25 disponíveis.'),
      AjudaTopico('Quantidade do lote', 'O que resta naquele lote hoje. A reserva não escolhe lote, por isso ela só é descontada no total.'),
      AjudaTopico('Neste local', 'Aparece no lugar de "Disponível" quando você filtra um local. Soma só os lotes dele, sem descontar a reserva.'),
      AjudaTopico('Vermelho', 'Lote vencido, que não conta no disponível, ou total negativo: há mais reservado do que no estoque.'),
    ],
    duvidas: [
      AjudaTopico('Um item não aparece', 'Só entra o que tem algum lote com saldo. Para ver tudo, use Operacional > Estoque de Produção.'),
      AjudaTopico('A quantidade está errada', 'Este relatório é só para consulta. Corrija pela contagem, em Operacional > Estoque de Produção.'),
    ],
  ),
  'lista_itens': AjudaTela(
    titulo: 'Lista de itens',
    resumo: 'Todos os itens cadastrados em uma lista só, com o custo e a data da última atualização. Use para consultar e corrigir rápido.',
    passos: [
      'Digite parte do nome para encontrar o item. Não precisa de acento, e as palavras podem estar em qualquer ordem.',
      'Confira o custo e a data de atualização no card.',
      'Clique no lápis para abrir o cadastro, faça a mudança e salve.',
    ],
    campos: [
      AjudaTopico('Custo unit.', 'O custo de uma unidade de uso, como 1 g ou 1 unidade. É ele que vai para as receitas.'),
      AjudaTopico('Atualização', 'Quando o item foi atualizado pela última vez. Uma data antiga pode indicar um preço desatualizado.'),
    ],
    duvidas: [
      AjudaTopico('Como cadastro ou excluo um item?', 'Use Cadastros > Item. Esta lista serve para consultar e editar.'),
      AjudaTopico('Qual a diferença para Cadastros > Item?', 'Os itens são os mesmos. Lá você também cadastra, exclui e usa mais filtros. Aqui a consulta é mais direta.'),
      AjudaTopico('A borda de um item ficou azul', 'É o último item que você abriu, para você não perder o lugar na lista.'),
    ],
  ),
};
