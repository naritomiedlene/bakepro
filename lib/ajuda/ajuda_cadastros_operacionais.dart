import 'package:bakepro/ajuda/ajuda_tela.dart';

/// Ajuda das telas de cadastros operacionais e dos formulários internos delas.
const Map<String, AjudaTela> ajudaCadastrosOperacionais = {
  'item': AjudaTela(
    titulo: 'Item',
    resumo: 'Tudo o que você compra ou prepara para usar: ingredientes, materiais, embalagens e produtos para revenda. O custo do item é a base de todos os outros custos.',
    passos: [
      'Procure na lista antes: o item pode já existir com outro nome ou marca.',
      'Clique em Novo, informe o nome, o tipo e a unidade de uso, e salve.',
      'A tela reabre para completar. Em "Embalagens de compra", adicione como você compra: marca, tamanho e preço.',
      'Confira o custo por unidade de uso. É ele que vai para as receitas.',
    ],
    campos: [
      AjudaTopico('Tipo de Item', 'Define onde o item aparece: nos ingredientes da receita, nos materiais, nas embalagens do kit, nas despesas variáveis ou nos produtos de revenda.'),
      AjudaTopico('Origem', 'Você não precisa informar. Item novo é "Comprado". O que você mesmo prepara, como um recheio, vira "Produzido pela empresa" quando você liga "Controlar estoque" na receita. O campo só aparece no item produzido que ficou sem receita: se passou a comprar pronto, mude para "Comprado".'),
      AjudaTopico('Unidade de uso', 'A unidade em que o item entra nas receitas. Exemplo: você compra farinha em kg, mas usa em g.'),
      AjudaTopico('Custos', 'O item guarda o último custo, o médio e o anterior. Você escolhe qual vai para as receitas.'),
      AjudaTopico('Apelidos', 'Outros nomes do mesmo item (ex.: "Leite Moça"). Ajudam na busca e evitam cadastro repetido.'),
    ],
    duvidas: [
      AjudaTopico('O que é "Custo a revisar"?', 'Uma compra mudou o último custo ou o custo médio. Abra o item e escolha o custo que deve valer nas receitas. Há um filtro para ver só esses itens.'),
      AjudaTopico('O item não aparece na receita ou no kit', 'Confira o Tipo de Item. Cada tela mostra só o tipo que ela usa.'),
      AjudaTopico('Como transformar uma receita em item?', 'Na lista de receitas, clique em "Controlar estoque" no card. O item é criado com o nome da receita, fica ligado a ela e pode entrar em outras receitas.'),
      AjudaTopico('Mudei o custo. Preciso refazer as receitas?', 'Não. O novo custo vai sozinho para as receitas e para os produtos que usam o item.'),
      AjudaTopico('Não consigo excluir', 'O item está em uma receita, um kit, uma compra ou outro cadastro.'),
    ],
  ),
  'embalagemcompra': AjudaTela(
    titulo: 'Embalagem de compra',
    resumo: 'Como você compra o item: marca, tamanho e preço. O sistema converte para a unidade de uso e calcula o custo.',
    passos: [
      'Escolha o fornecedor e a marca, se quiser separar por eles.',
      'Informe quantos itens vêm na embalagem e quanto tem em cada um.',
      'Confira o fator de conversão e informe o preço da embalagem.',
      'Leia o resumo embaixo do preço: ele mostra quanto a embalagem rende e o custo.',
    ],
    campos: [
      AjudaTopico('Qtde de itens por embalagem', 'Quantas unidades vêm juntas. Um pacote avulso é 1. Uma caixa com 12 latas é 12.'),
      AjudaTopico('Conteúdo por item', 'Quanto tem em cada unidade, na unidade de conteúdo. Exemplo: 395 g em cada lata.'),
      AjudaTopico('Fator de conversão', 'Quanto vale 1 unidade de conteúdo na unidade de uso. De kg para g é 1000 e o sistema preenche. Entre tipos diferentes, você informa (ex.: 1 ovo = 50 g).'),
    ],
    duvidas: [
      AjudaTopico('Exemplo completo', 'Caixa com 12 latas de 395 g por R\$ 84,00: itens = 12, conteúdo = 395, unidade = g, fator = 1. Rende 4.740 g e custa cerca de R\$ 0,0177 por g.'),
      AjudaTopico('Não consigo excluir a embalagem', 'Ela já foi usada em uma compra. Edite e marque como Inativa.'),
    ],
  ),
  'receita': AjudaTela(
    titulo: 'Receita',
    resumo: 'Cada preparo da sua cozinha, como massa, recheio ou cobertura, com os ingredientes, os materiais, o rendimento e o custo.',
    passos: [
      'Clique em Novo, informe o nome, a unidade e quanto a receita rende.',
      'No card da receita, abra Ingredientes e adicione cada um com a quantidade.',
      'Abra Materiais e adicione o que é gasto no preparo, como papel manteiga.',
      'Confira o custo total no card.',
    ],
    campos: [
      AjudaTopico('Qtd receita', 'O rendimento final, na unidade escolhida. Pese ou conte depois de pronto: o custo por unidade é o custo total dividido por este número.'),
      AjudaTopico('Controlar estoque', 'Ligue quando o que a receita faz fica guardado para usar depois, como coques e ganaches congelados, ou entra em outra receita, como o brigadeiro que recheia o bolo. O app cria um item com o nome, a unidade e o custo da receita, ou liga a um já cadastrado. "Ligar a um item existente" só aparece quando há item "Produzido pela empresa" ainda sem receita. O custo dele acompanha a receita.'),
      AjudaTopico('O que muda no estoque', 'Exemplo: o macaron usa a receita do coque e a da ganache. Com o controle ligado nas duas, são três estoques separados: coque, ganache e macaron. Fazer coques tira os ingredientes e coloca os coques. Fazer macarons tira coques e ganache prontos, sem tirar os ingredientes de novo. Com o controle desligado, fazer macarons tira direto os ingredientes.'),
    ],
    duvidas: [
      AjudaTopico('Quero fazer uma variação da receita', 'Use o botão de copiar no card. A nova receita já vem com os ingredientes e materiais.'),
      AjudaTopico('Não consigo marcar uma receita dentro de outra', 'Clique em "Controlar estoque" no card da que vai dentro e depois adicione o item dela nos ingredientes da outra. A receita precisa ter rendimento e custo.'),
      AjudaTopico('O que acontece com o item quando desligo "Controlar estoque"?', 'Se ele nunca foi usado, é excluído. Se está em outra receita ou cadastro, ou já teve estoque, continua no cadastro com o último custo. A janela avisa antes de você confirmar.'),
      AjudaTopico('Não consigo desligar o controle de estoque', 'Ainda há saldo ou produção registrada do que a receita faz. Zere o saldo (use, lance a perda ou faça uma contagem) e conclua ou cancele a produção.'),
      AjudaTopico('Não consigo excluir', 'A receita está em um produto ou está ligada a um item. Se excluir uma receita livre, os ingredientes e materiais dela saem junto.'),
    ],
  ),
  'ingrediente': AjudaTela(
    titulo: 'Ingredientes da receita',
    resumo: 'O que entra na receita e quanto. O custo de cada ingrediente é a quantidade × o custo do item.',
    passos: [
      'Clique em Novo e escolha o item.',
      'Informe a quantidade para a receita inteira, na unidade de uso do item.',
      'Salve e confira o custo.',
    ],
    duvidas: [
      AjudaTopico('O item não aparece', 'Só aparecem itens do tipo usado em ingredientes. Confira o Tipo de Item no cadastro do item ou cadastre um novo.'),
      AjudaTopico('O custo está muito alto ou muito baixo', 'Confira a unidade: se o item é medido em g, 1 kg deve ser informado como 1000. Se estiver certa, confira a embalagem de compra do item.'),
    ],
  ),
  'material': AjudaTela(
    titulo: 'Materiais de preparo',
    resumo: 'O que é gasto para fazer a receita e não é ingrediente, como papel manteiga, luvas e forminhas.',
    passos: [
      'Clique em Novo e escolha o item.',
      'Informe a quantidade usada na receita inteira e salve.',
    ],
    duvidas: [
      AjudaTopico('A caixa do kit entra aqui?', 'Não. A embalagem de venda é adicionada no kit.'),
      AjudaTopico('O item não aparece', 'Só aparecem itens do tipo usado em materiais. Confira o Tipo de Item no cadastro do item.'),
    ],
  ),
  'produto': AjudaTela(
    titulo: 'Produto',
    resumo: 'O que você vende. Pode ser fabricado, com uma ou mais receitas, ou comprado pronto para revenda. Aqui sai o preço de venda calculado.',
    passos: [
      'Clique em Novo e preencha código, nome, categoria e tipo.',
      'Se for fabricado, informe a quantidade produzida. Depois de salvar, a tela do produto abre: use Adicionar para incluir as receitas.',
      'Se for revenda, escolha o item comprado. Não há receita.',
      'Na lista, use a etiqueta de preço para definir o preço de venda.',
    ],
    campos: [
      AjudaTopico('Qtde produzida', 'Quantas unidades saem com as receitas informadas. Exemplo: se 600 g de massa fazem 30 brigadeiros, informe 30 aqui e 600 na receita.'),
      AjudaTopico('Quantidade da receita utilizada', 'Quanto da receita é usado para fazer toda a quantidade produzida, e não uma unidade.'),
      AjudaTopico('Item comprado', 'Só na revenda. O produto usa o custo de 1 unidade de uso do item, que precisa ser do tipo Revenda.'),
      AjudaTopico('NCM, CEST, CFOP e CSOSN', 'Códigos do cupom fiscal, informados pelo contador. O NCM é obrigatório para emitir o cupom. CFOP e CSOSN vazios usam os da empresa; na revenda, preencha os do produto.'),
      AjudaTopico('Origem da mercadoria', 'O que você fabrica é "Nacional". Na revenda, veja a origem na nota do fornecedor.'),
    ],
    duvidas: [
      AjudaTopico(
        'Como o preço é calculado?',
        '(Custo + despesa fixa + despesa variável, por unidade) + o lucro da categoria. As despesas e o lucro vêm da Categoria de Produto.',
      ),
      AjudaTopico('Preço calculado ou preço definido?', 'O calculado muda sozinho quando os custos mudam. O definido é o que você escolheu cobrar e só muda quando você edita.'),
      AjudaTopico('O custo está zerado', 'Falta adicionar as receitas ou, na revenda, o item ainda não tem custo.'),
      AjudaTopico('O produto não aparece no kit', 'Só produtos ativos podem ser adicionados. Confira o status.'),
    ],
  ),
  'kit': AjudaTela(
    titulo: 'Kit',
    resumo: 'O que o cliente compra: um ou mais produtos com as embalagens. O sistema calcula um preço para cada canal de venda.',
    passos: [
      'Clique em Novo, preencha os dados e salve. A tela do kit abre.',
      'Adicione os produtos e a quantidade de cada um.',
      'Adicione as embalagens: caixa, fita, etiqueta.',
      'Na lista, use a etiqueta de preço para informar o preço praticado em cada canal.',
    ],
    campos: [
      AjudaTopico('Canais de venda', '"Somente delivery" esconde os preços do Site. É útil para um kit com embalagem ou preço só dos aplicativos.'),
      AjudaTopico('Valor total do kit', 'Produtos + embalagens com a taxa administrativa. Ainda sem imposto e taxas de venda.'),
      AjudaTopico('Valor de lista', 'O preço sugerido em cada canal para que, descontados o imposto e as taxas, sobre o valor total do kit.'),
      AjudaTopico('Preço praticado', 'O que você cobra de verdade. Só muda quando você edita. Se deixar em branco ao salvar, grava o valor de lista do momento.'),
      AjudaTopico('Lucro líquido', 'O que sobra do preço praticado em cada canal depois do imposto, das taxas, do custo dos produtos com as despesas e das embalagens. O percentual é sobre o custo. Para ver a conta, com o custo de cada produto do kit, passe o mouse no valor (no celular, toque nele). Em vermelho escuro, a venda dá prejuízo.'),
    ],
    duvidas: [
      AjudaTopico('O lucro líquido mostra um traço', 'Falta o preço praticado do canal, ou algum produto ou embalagem do kit está sem custo. Passe o mouse ou toque no traço para ver o motivo.'),
      AjudaTopico('O valor de lista não aparece', 'Falta preencher "Imposto e taxas da empresa" ou, nos aplicativos, a taxa em "Delivery da Empresa".'),
      AjudaTopico('Um aplicativo não aparece', 'Ele precisa estar ativo em "Delivery da Empresa".'),
      AjudaTopico('A embalagem não aparece', 'Só aparecem itens do tipo usado em embalagens. Confira o Tipo de Item no cadastro do item.'),
      AjudaTopico('Mudei o preço do produto dentro do kit', 'O preço é do produto: vale também para os outros kits que o usam.'),
      AjudaTopico('Quero um kit parecido', 'Use o botão de copiar no card. Você escolhe se os preços praticados vão junto.'),
    ],
  ),
  'classificacaokit': AjudaTela(
    titulo: 'Classificação de Kit',
    resumo: 'Grupos para organizar os kits, como Festas, Presentes ou Páscoa. O uso é opcional.',
    passos: [
      'Clique em Novo, digite o nome e salve.',
      'No cadastro do kit, escolha a classificação.',
    ],
    duvidas: [
      AjudaTopico('Uma classificação não aparece no kit', 'Só as ativas aparecem. Confira o status.'),
    ],
  ),
  'cliente': AjudaTela(
    titulo: 'Cliente',
    resumo: 'Quem compra de você, com o contato e os endereços de entrega.',
    passos: [
      'Clique em Novo, informe nome, DDD e celular, e salve.',
      'Em "Endereços de entrega", clique em Adicionar. Um cliente pode ter vários.',
      'Digite o CEP para preencher o endereço e complete o número.',
    ],
    campos: [
      AjudaTopico('CPF ou CNPJ', 'O CPF é opcional. Para pessoa jurídica, o CNPJ é obrigatório. Não pode haver dois clientes com o mesmo documento.'),
    ],
    duvidas: [
      AjudaTopico('O que é "Fora da área"?', 'A cidade não é atendida ou o endereço passa do raio de entrega. As duas regras ficam em Configurações > Área de entrega.'),
      AjudaTopico('Não consigo excluir', 'O cliente ou o endereço já está em um pedido. O endereço pode ser marcado como Inativo.'),
    ],
  ),
  'clienteendereco': AjudaTela(
    titulo: 'Endereço do cliente',
    resumo: 'Um local de entrega do cliente. A distância até a confeitaria é calculada pelo mapa.',
    passos: [
      'Escolha o tipo de endereço.',
      'Digite o CEP e aguarde o preenchimento.',
      'Complete o número (ou "s/n"), o complemento e o nome de quem recebe.',
      'Salve. A localização no mapa é buscada sozinha.',
    ],
    duvidas: [
      AjudaTopico('Um campo está com cadeado', 'Ele veio do CEP. Para mudar, troque o CEP.'),
      AjudaTopico('O endereço não foi encontrado no mapa', 'Confira a rua e o número e use Localizar. Sem a localização, o raio de entrega não pode ser conferido.'),
      AjudaTopico('O endereço está fora da área', 'Só um administrador pode salvar mesmo assim.'),
    ],
  ),
  'empresadelivery': AjudaTela(
    titulo: 'Delivery da Empresa',
    resumo: 'Os aplicativos em que você vende e a taxa de cada um. A taxa entra no valor de lista dos kits.',
    passos: [
      'Adicione o aplicativo que você usa.',
      'Informe a taxa total cobrada por ele e salve.',
      'Confira os preços na lista de kits.',
    ],
    campos: [
      AjudaTopico('Taxa total do app (%)', 'Tudo o que o aplicativo desconta: comissão + taxa de pagamento online. Veja no seu contrato ou no extrato do aplicativo.'),
      AjudaTopico('Status', 'Inativo deixa de aparecer nos preços dos kits.'),
    ],
    duvidas: [
      AjudaTopico('O aplicativo não está na lista', 'Ou ele já foi adicionado à empresa, ou ainda não existe no sistema. Nesse caso, peça ao administrador da plataforma.'),
    ],
  ),
  'entregarapida': AjudaTela(
    titulo: 'Entrega Rápida',
    resumo: 'As empresas de motoboy por aplicativo que levam o pedido até o cliente, como Lalamove e Uber Direct. Elas aparecem no pedido em "Entregador de app".',
    passos: ['Clique em Novo, digite o nome da empresa e salve.'],
    duvidas: [
      AjudaTopico('Qual a diferença para o Delivery?', 'No Delivery, o aplicativo vende por você (ex.: iFood). Na Entrega Rápida, você já vendeu e só precisa de alguém para entregar.'),
    ],
  ),
  'tipoencomenda': AjudaTela(
    titulo: 'Tipo de Encomenda',
    resumo: 'As regras de cada tipo: quanto pedir de sinal, com quanta antecedência e o que acontece no cancelamento. Elas já vêm preenchidas em cada encomenda nova.',
    campos: [
      AjudaTopico('Sinal mínimo e sugerido', 'O sugerido já vem na encomenda. Abaixo do mínimo, só com a autorização de um administrador.'),
      AjudaTopico('Antecedência mínima', 'Quantos dias antes da entrega o cliente precisa encomendar.'),
      AjudaTopico('Validade do orçamento', 'Por quantos dias os preços do orçamento valem.'),
      AjudaTopico('Quitação do saldo', 'Quantos dias antes da entrega tudo precisa estar pago. Zero é no próprio dia.'),
      AjudaTopico('Cancelamento sem retenção', 'Cancelando até esses dias antes da entrega, o cliente recebe tudo de volta.'),
      AjudaTopico('Retenção do sinal', 'A parte do sinal que fica com a empresa quando o cancelamento é fora do prazo.'),
    ],
    duvidas: [
      AjudaTopico('Mudei o tipo e a encomenda antiga não mudou', 'Cada encomenda guarda as regras combinadas com o cliente. A mudança vale para as próximas.'),
      AjudaTopico('Não consigo excluir um tipo', 'Ele já foi usado em alguma encomenda. Mude o status para inativo e ele deixa de aparecer nas novas.'),
    ],
  ),
  'localestoque': AjudaTela(
    titulo: 'Local de Estoque',
    resumo: 'Onde você guarda o que comprou e o que produziu: cada prateleira, geladeira, freezer ou adega.',
    campos: [
      AjudaTopico('Nome', 'Como a equipe chama o lugar. Exemplo: Freezer 2.'),
      AjudaTopico('Conservação', 'Ambiente, adega, geladeira ou freezer. É ela que define o prazo de validade do que fica guardado ali.'),
      AjudaTopico('Status', 'Local inativo não aparece para lotes novos.'),
    ],
    duvidas: [
      AjudaTopico('Comprei outro freezer', 'Clique em Novo e cadastre, com a conservação Freezer. Pode ter quantos quiser.'),
      AjudaTopico('Não consigo mudar a conservação ou excluir', 'O local já teve lotes. Cadastre outro e deixe este inativo.'),
    ],
  ),
  'configuracoes': AjudaTela(
    titulo: 'Configurações',
    resumo: 'Como o sistema se comporta na sua empresa. As opções de ligar e escolher são salvas na hora. Onde há um campo para digitar, clique no botão de salvar ao lado.',
    campos: [
      AjudaTopico('Cadastro de Fornecedor', 'Escolhe se CNPJ e Razão social aparecem e são obrigatórios.'),
      AjudaTopico('Custo dos itens', 'Quantos dias de compras entram no custo médio.'),
      AjudaTopico('Controle de estoque', 'Com controle, as compras concluídas entram no estoque, e a falta de saldo impede produzir e embalar. Embalagens e itens de revenda seguem o "Estoque de itens". Ligue no mesmo dia em que fizer a contagem inicial, para o saldo começar certo. Aqui você também define quantos dias antes avisar que um lote vai vencer. Voltar para "Sem controle" pede o email e a senha de um administrador.'),
      AjudaTopico('Configurar produtos por categoria', 'Define de uma vez o estoque mínimo, a segurança, a conservação e os prazos de validade de todos os produtos ativos de uma categoria, como Macaron. O mínimo vale para cada produto, não para a soma. Se hoje uma parte é diferente entre os produtos, ela vem desligada e não muda; ligue para deixar todos iguais. Se já houver lotes com outra validade, você escolhe quais mudam. Depois, dá para ajustar um produto só em Configurar, no Estoque de Produtos. Produto cadastrado depois não recebe a configuração sozinho: abra a categoria e salve de novo.'),
      AjudaTopico('Zerar estoque', 'Apaga todos os lotes e todo o histórico do estoque, de itens e de produtos, inclusive as perdas. Serve para começar de novo, por exemplo depois dos testes. Não dá para desfazer. Cadastros, mínimos, prazos, compras, pedidos e produções continuam. A janela mostra quanto será apagado e pede o email e a senha de um administrador. Depois, faça a contagem inicial: com controle ligado, produzir e embalar ficam barrados até lá.'),
      AjudaTopico('Pedidos', 'O papel das impressões, o prazo para um pedido não pago ficar em vermelho e a margem somada ao frete cotado.'),
      AjudaTopico('Encomendas', 'Quantas encomendas aceitas cabem em um dia. Um dia diferente é ajustado na agenda de Encomendas.'),
      AjudaTopico('Área de entrega', 'As cidades atendidas e o raio máximo. Sem cidade cadastrada, a entrega é aceita em qualquer uma. O raio só vale depois de localizar a confeitaria.'),
      AjudaTopico('Cupom fiscal', 'Os dados da emissão. O cupom sai com os produtos de cada kit, e o preço do kit é dividido entre eles pelo preço de venda. Em homologação, os cupons são de teste e não têm valor fiscal. Preencha com o seu contador.'),
    ],
  ),
};
