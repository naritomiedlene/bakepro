import 'package:bakepro/ajuda/ajuda_tela.dart';

/// Ajuda do menu Cadastros e das telas de cadastros básicos.
const Map<String, AjudaTela> ajudaCadastrosBasicos = {
  // Menu Cadastros: por onde começar.
  'cadastros': AjudaTela(
    titulo: 'Por onde começar',
    resumo: 'Um cadastro usa o outro. Seguindo esta ordem, tudo o que cada tela pede já vai estar pronto. '
        'Se alguma opção não aparecer para você, ela não está liberada no seu perfil de acesso.',
    passos: [
      'Empresa e Imposto e taxas da empresa: a base dos preços.',
      'Marca e Fornecedor: usados nas compras dos itens.',
      'Item: ingredientes, materiais, embalagens e o que você compra pronto para revender.',
      'Receita: os ingredientes e materiais de cada preparo. O custo sai daqui.',
      'Despesas Fixas e Despesas Variáveis: aluguel, luz, produtos de limpeza etc.',
      'Categoria de Produto: quanto das despesas cada linha de produtos paga e o lucro desejado.',
      'Produto: junta as receitas e calcula o preço de venda.',
      'Kit: junta produtos e embalagens e calcula o preço em cada canal de venda.',
    ],
    duvidas: [
      AjudaTopico('Não consigo excluir um registro', 'Ele está sendo usado em outro cadastro. Tire-o de lá antes ou, se o cadastro tiver status, mude para Inativo.'),
    ],
  ),
  'empresa': AjudaTela(
    titulo: 'Empresa',
    resumo: 'Os dados da sua confeitaria: documento, endereço, contato e logo.',
    passos: [
      'Abra a empresa pelo lápis.',
      'Digite o CEP: rua, bairro, cidade e UF são preenchidos sozinhos.',
      'Complete o número e salve.',
    ],
    campos: [
      AjudaTopico('Tipo de Pessoa', 'Jurídica pede CNPJ. Física pede CPF.'),
      AjudaTopico('Endereço', 'É o ponto de partida para calcular a distância das entregas. Mantenha atualizado.'),
      AjudaTopico('Logo da empresa', 'Aparece no topo do sistema.'),
    ],
    duvidas: [
      AjudaTopico('Um campo do endereço está com cadeado', 'Ele veio do CEP. Para mudar, troque o CEP.'),
      AjudaTopico('Não aparece o botão Novo', 'Só o administrador da plataforma cadastra empresas.'),
    ],
  ),
  'marca': AjudaTela(
    titulo: 'Marca',
    resumo: 'As marcas dos produtos que você compra. São usadas nas embalagens de compra de cada item.',
    passos: ['Clique em Novo, digite o nome e salve.'],
    duvidas: [
      AjudaTopico('Preciso de um item para cada marca?', 'Não. Cadastre um item só (ex.: Leite condensado) e, dentro dele, uma embalagem de compra para cada marca.'),
      AjudaTopico('Aparece que a marca já existe', 'O nome não pode se repetir na mesma empresa. Procure na lista antes de cadastrar.'),
    ],
  ),
  'fornecedor': AjudaTela(
    titulo: 'Fornecedor',
    resumo: 'De quem você compra. O fornecedor é usado nas compras e nas embalagens de compra dos itens.',
    passos: [
      'Clique em Novo e escolha o tipo de pessoa.',
      'Preencha o nome fantasia e os campos com asterisco. O endereço é opcional.',
      'Salve.',
    ],
    campos: [
      AjudaTopico('CNPJ e Razão social', 'Só aparecem se estiverem ligados em Configurações > Cadastro de Fornecedor. Quando aparecem, são obrigatórios (o CNPJ, só para pessoa jurídica).'),
      AjudaTopico('Status', 'Fornecedor inativo não aparece para novas compras.'),
    ],
    duvidas: [
      AjudaTopico('Não consigo excluir', 'Ele já foi usado em compras ou itens. Mude o status para Inativo.'),
    ],
  ),
  'cartaopagamento': AjudaTela(
    titulo: 'Cartão de Pagamento',
    resumo: 'Os cartões que a empresa usa para pagar as compras. Por segurança, só os 4 últimos dígitos são guardados.',
    passos: [
      'Clique em Novo e informe banco, tipo, bandeira e os 4 últimos dígitos.',
      'No crédito, informe os dias de fechamento e de vencimento da fatura.',
      'Salve.',
    ],
    campos: [
      AjudaTopico('Dias de fechamento e vencimento', 'Servem para sugerir a data da primeira fatura quando você lança uma compra no crédito.'),
    ],
    duvidas: [
      AjudaTopico('O mesmo cartão é débito e crédito', 'Cadastre duas vezes, uma para cada tipo. Na compra, só aparecem os cartões do tipo escolhido.'),
    ],
  ),
  'unidade': AjudaTela(
    titulo: 'Unidade',
    resumo: 'As unidades de medida (g, kg, ml, unidade, caixa). O sistema usa esta tabela para converter uma unidade em outra. Ela é a mesma para todas as empresas.',
    campos: [
      AjudaTopico('Grupo', 'Massa, volume ou comprimento. Deixe vazio para unidades de contagem, como unidade e caixa.'),
      AjudaTopico('Vale quanto na base do grupo', 'A base da massa é g, do volume é ml e do comprimento é cm. Exemplos: kg = 1000, litro = 1000, metro = 100.'),
    ],
    duvidas: [
      AjudaTopico('Um valor errado causa problema?', 'Sim. A conversão entra no cálculo do custo dos itens. Confira antes de salvar.'),
    ],
  ),
  'rateiodespesa': AjudaTela(
    titulo: 'Despesas Fixas',
    resumo: 'O que você paga todo mês, vendendo ou não: aluguel, internet, contador, salários. O total entra no preço dos produtos.',
    passos: [
      'Clique em Novo, informe o nome e o valor mensal.',
      'Salve e confira o total no topo da lista.',
      'Atualize o valor sempre que a conta mudar.',
    ],
    campos: [
      AjudaTopico('Valor mensal', 'Se a conta não for mensal, divida. Exemplo: um seguro de R\$ 1.200,00 por ano vira R\$ 100,00.'),
      AjudaTopico('Status', 'Só as despesas ativas entram no total e nos preços.'),
    ],
    duvidas: [
      AjudaTopico('Como isso chega ao preço?', 'Cada categoria de produto paga uma parte do total. A conta está na ajuda de Categoria de Produto.'),
    ],
  ),
  'despesavariavel': AjudaTela(
    titulo: 'Despesas Variáveis',
    resumo: 'Itens que você consome no mês e que não fazem parte de uma receita, como produtos de limpeza. O total entra no preço dos produtos.',
    passos: [
      'Cadastre antes o item, com o tipo próprio de despesa variável e o custo.',
      'Clique em Novo, escolha o item e informe o consumo do mês.',
      'Confira o valor mensal calculado e salve.',
    ],
    campos: [
      AjudaTopico('Consumo mensal', 'Na unidade de uso do item. Se o item é medido em ml, informe em ml.'),
      AjudaTopico('Valor mensal', 'Consumo mensal × custo unitário do item. O botão da calculadora refaz a conta com o custo atual.'),
      AjudaTopico('Status', 'Só as despesas ativas entram no total e nos preços.'),
    ],
    duvidas: [
      AjudaTopico('O item não aparece na lista', 'Ou ele já está cadastrado como despesa variável, ou o tipo dele é outro. Confira o Tipo de Item no cadastro do item.'),
    ],
  ),
  'categoria': AjudaTela(
    titulo: 'Categoria de Produto',
    resumo: 'Agrupa os produtos (ex.: Bolos, Brigadeiros) e define duas partes importantes do preço: quanto das despesas eles pagam e o lucro desejado.',
    passos: [
      'Clique em Novo e dê um nome.',
      'Informe quantas unidades da categoria você produz por mês.',
      'Defina o rateio de despesa e o lucro.',
      'Confira o total de despesas rateadas no topo da lista: o ideal é que as categorias somem 100%.',
    ],
    campos: [
      AjudaTopico('Quantidade produção / mês', 'Total de unidades de todos os produtos da categoria. Quanto maior, menor a despesa em cada unidade.'),
      AjudaTopico('Rateio despesa (%)', 'Parte das despesas do mês que esta categoria paga.'),
      AjudaTopico('Lucro (%)', 'Acréscimo sobre o custo com despesas. Com 50%, um custo de R\$ 10,00 vira um preço de R\$ 15,00.'),
    ],
    duvidas: [
      AjudaTopico(
        'Como a despesa por unidade é calculada?',
        'Total das despesas ativas × rateio ÷ produção do mês. Exemplo: R\$ 3.000,00 de despesas, rateio de 40% e 1.200 unidades = R\$ 1,00 por unidade.',
      ),
      AjudaTopico('E se o rateio não somar 100%?', 'Abaixo de 100%, parte das despesas fica fora dos preços. Acima, os produtos pagam mais do que você gasta.'),
    ],
  ),
  'tipoendereco': AjudaTela(
    titulo: 'Tipo de Endereço',
    resumo: 'Os nomes usados para identificar os endereços de entrega dos clientes, como Residencial, Comercial ou Casa dos pais.',
    passos: ['Clique em Novo, digite o nome e salve.'],
    duvidas: [
      AjudaTopico('Não aceita o nome', 'Ele é igual ou muito parecido com um tipo já cadastrado (ex.: "Resid" e "Residencial"). Use o existente ou outro nome.'),
      AjudaTopico('Um tipo não aparece no endereço do cliente', 'Só os tipos ativos aparecem. Confira o status.'),
    ],
  ),
  'delivery': AjudaTela(
    titulo: 'Delivery',
    resumo: 'Os aplicativos de venda disponíveis no sistema, como iFood e 99. A lista é a mesma para todas as empresas.',
    passos: [
      'Clique em Novo, digite o nome do aplicativo e salve.',
      'Depois, em "Delivery da Empresa", informe quais aplicativos cada empresa usa e a taxa de cada um.',
    ],
  ),
  'empresataxas': AjudaTela(
    titulo: 'Imposto e taxas da empresa',
    resumo: 'Os percentuais que saem de cada venda. O sistema usa estes valores para calcular o valor de lista dos kits. Cada empresa tem um único registro.',
    passos: [
      'Abra o registro pelo lápis (ou clique em Novo, se ainda não existir).',
      'Preencha os percentuais. Confirme o imposto com o seu contador.',
      'Salve e confira os preços na lista de kits.',
    ],
    campos: [
      AjudaTopico('Imposto de renda (%)', 'Entra no valor de lista de todos os canais.'),
      AjudaTopico('Taxa administrativa (%)', 'Acréscimo sobre o custo das embalagens do kit.'),
      AjudaTopico('Taxa motoboy', 'Percentual que entra só no valor de lista do Site.'),
      AjudaTopico('Taxa PIX e Taxa cartão de crédito', 'O que o banco ou a maquininha cobra. Entram só no Site, conforme a forma de pagamento.'),
    ],
    duvidas: [
      AjudaTopico('Onde informo a taxa do iFood?', 'Em "Delivery da Empresa".'),
      AjudaTopico('Mudei uma taxa. O preço que cobro muda?', 'O valor de lista muda. O preço praticado continua igual até você editar.'),
    ],
  ),
};
