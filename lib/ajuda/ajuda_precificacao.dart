import 'package:bakepro/ajuda/ajuda_tela.dart';

/// Ajuda da Precificação de produtos e da tela de preço de venda.
const Map<String, AjudaTela> ajudaPrecificacao = {
  'precificacao_produtos': AjudaTela(
    titulo: 'Precificação',
    resumo: 'Mostra quanto custa cada produto, o preço que o sistema calcula e o preço que você cobra. Use para ver quais preços precisam de ajuste.',
    passos: [
      'Escolha a categoria ou digite o nome do produto.',
      'Passe de um produto para outro: no computador, com a roda do mouse; no celular, arrastando para o lado.',
      'Compare o preço calculado com o preço definido.',
      'Para mudar o que você cobra, use "Editar preço de venda".',
      'Use PDF para gerar o relatório dos produtos filtrados.',
    ],
    campos: [
      AjudaTopico('Custo de produção', 'O custo das receitas para fazer toda a quantidade produzida. Dividido por ela, dá o custo por unidade. Na revenda, é o custo do item comprado.'),
      AjudaTopico('Despesa fixa e variável / un.', 'A parte das despesas do mês que cada unidade paga: total das despesas ativas × rateio da categoria ÷ produção mensal prevista.'),
      AjudaTopico('Preço venda calculado', 'Custo por unidade + despesas por unidade + a margem de lucro da categoria.'),
      AjudaTopico('Preço venda definido', 'O que você decidiu cobrar. Só muda quando você edita.'),
      AjudaTopico('Lucro atual - %', 'Quanto o preço definido fica acima do custo com despesas, antes do imposto e das taxas. É o lucro do produto vendido em kit: lá, o imposto e as taxas são somados no preço.'),
      AjudaTopico('Lucro líquido avulso', 'Só para vender o produto fora de um kit, pelo preço definido. Mostra o que sobra no PIX e no cartão depois do imposto, das taxas (as mesmas do Site), do custo e das despesas.'),
    ],
    duvidas: [
      AjudaTopico(
        'Exemplo completo',
        'Custo de R\$ 2,00 + despesas de R\$ 1,00 = R\$ 3,00 por unidade. Com margem de 50%, o preço calculado é R\$ 4,50. Se você cobra R\$ 4,20, o lucro atual é 40%.',
      ),
      AjudaTopico(
        'O que indica a cor do lucro atual?',
        'Vermelho escuro: o preço não cobre o custo com despesas. Marrom-amarelado: o preço está abaixo do calculado. Roxo: está igual ou acima, ou ainda não foi definido.',
      ),
      AjudaTopico('O preço calculado mudou sozinho', 'Mudou o custo de um item, uma receita, uma despesa ou a categoria. O preço definido continua igual: confira se ele ainda serve.'),
      AjudaTopico('A despesa por unidade está zerada', 'Falta o rateio ou a produção mensal na Categoria de Produto, ou não há despesas ativas.'),
      AjudaTopico('E se eu não definir o preço?', 'O produto não soma no valor dos kits. Defina o preço de todos os que você vende em kit.'),
      AjudaTopico('O lucro líquido avulso mostra um traço', 'Falta o preço definido, o custo do produto ou o cadastro de "Imposto e taxas da empresa".'),
      AjudaTopico('Um produto não aparece', 'Só os produtos ativos aparecem. Confira também os filtros.'),
      AjudaTopico('Onde entram o imposto e as taxas?', 'No Kit, eles são somados no preço de cada canal, e a lista de kits mostra o lucro líquido. No produto avulso, eles saem do preço definido.'),
    ],
  ),
  'preco_venda': AjudaTela(
    titulo: 'Preço de venda',
    resumo: 'Aqui você define quanto cobra por uma unidade do produto.',
    passos: [
      'Veja o preço calculado. Ele cobre o custo e as despesas e inclui o lucro da categoria.',
      'Digite o preço que você quer cobrar.',
      'Clique em Salvar.',
    ],
    campos: [
      AjudaTopico('Preço de venda definido', 'Se ainda não houver preço, o campo já vem com o calculado. Se você apagar e salvar, também grava o calculado do momento.'),
    ],
    duvidas: [
      AjudaTopico('O preço definido muda sozinho?', 'Não. Se os custos subirem, só o calculado muda. Volte aqui para ajustar o seu.'),
      AjudaTopico('O novo preço vale nos kits?', 'Sim, em todos os kits que têm este produto: o valor total e o valor de lista mudam. O preço praticado do kit continua igual até você editar.'),
      AjudaTopico('Posso cobrar menos que o calculado?', 'Pode. Na Precificação, a cor do lucro atual avisa quando o preço fica abaixo do calculado ou não cobre o custo.'),
    ],
  ),
};
