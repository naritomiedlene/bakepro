-- Descrições das tabelas e dos campos no banco (COMMENT ON).
-- Gerado em 29/12/2026: 60 tabelas e 482 campos.
--
-- Só grava textos explicativos: não muda dados, campos nem regras.
-- Preenche apenas o que está SEM descrição; as que já existem ficam como estão.
-- Tabela ou campo que não existir no banco é pulado, sem erro.
-- Pode ser rodado mais de uma vez.
--
-- As tabelas novas de encomendas não estão aqui: sql/encomendas.sql já traz
-- as descrições delas.

DO $descricoes$
DECLARE
  r      record;
  v_oid  oid;
  v_num  smallint;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      -- adquirente
      ('adquirente', NULL, 'Cadastro de adquirentes.

- Cielo
- Stone
- Rede'),
      ('adquirente', 'adquirenteid', 'Id do sistema para identificar um adquirente

- Cielo
- Stone
- Rede
- etc..'),
      ('adquirente', 'nome', 'Nome identificadora da adquirente.

Cielo
Stone
Etc...'),
      -- cartaopagamento
      ('cartaopagamento', NULL, 'Cadastro de cartões de crédito e débito para pagamentos realizados pela empresa'),
      ('cartaopagamento', 'cartaopagamentoid', 'Id do sistema para identificar um cartão de crédito ou débito para pagamentos a serem realizados pela empresa.'),
      ('cartaopagamento', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('cartaopagamento', 'tipo', 'Tipo de cartão: C - Crédito, D - Débito'),
      ('cartaopagamento', 'finalcartao', 'Últimos 4 dígitos do cartão (o número completo não é guardado)'),
      ('cartaopagamento', 'bandeira', 'Bandeira: Amex, Visa, Mastercard...'),
      ('cartaopagamento', 'emissor', 'Emissor: Itaú Personalité, Assaí...'),
      ('cartaopagamento', 'status', 'Status: A - Ativo, I - Inativo'),
      ('cartaopagamento', 'diafatura', 'Dia de pagamento (vencimento) da fatura do cartão de crédito (1 a 31)'),
      ('cartaopagamento', 'diafechamento', 'Dia de fechamento da fatura do cartão de crédito (1 a 31): compras a partir desse dia vão para a fatura seguinte'),
      -- categoria
      ('categoria', NULL, 'Categoria de produtos.

Bombons
Macarons
Biscoitos
Viennosserie

Esta tabela define para cada categoria:

- Previsão mensal de produtos produzidos para a categoria do produto.
- Percentual de rateio da despesa mensal (fixa + variável) para produção mensal do produto da categoria.
- Percentual de lucro a ser aplicado para o custo da receita por produto + rateio da despesa mensal por produto da categoria.'),
      ('categoria', 'categoriaid', 'Id do sistema para identifica a categoria do produto.'),
      ('categoria', 'nome', 'Nome da categoria'),
      ('categoria', 'quantidadeproducaomes', 'Quantidade de produção mensal da categoria.'),
      ('categoria', 'percentualrateiodespesa', 'Percentual de rateio das despesas fixas para a categoria.
Ex.

Categoria Mascaro - 40% - Significa que 40% das despesas fixas serão alocados para a categoria, sendo que a despesa fixa por produto da categoria será os 40% / pela quantidadeProducaoMes.Categoria.'),
      ('categoria', 'percentuallucro', 'Percentual de lucro a ser aplicado sobre a somatório do custo unitário da receita do produto + a despesa fixa untaria do produto.'),
      ('categoria', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('categoria', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      -- classificacaokit
      ('classificacaokit', NULL, 'Cadastro de classificações de kits

Exemplos:
Kit de natal
Kit de macarons
Kit de bombons
Kit de Páscoa'),
      ('classificacaokit', 'classificacaokitid', 'Id do sistema para identificar uma classificação de kit.'),
      ('classificacaokit', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('classificacaokit', 'nome', 'Nome da classificação do kit.'),
      ('classificacaokit', 'status', 'Status da classificação
"A" - Ativo
"I" - Inativo'),
      -- cliente
      ('cliente', NULL, 'Cadastro de clientes da empresa'),
      ('cliente', 'clienteid', 'Id do sistema para identificar um cliente da empresa'),
      ('cliente', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('cliente', 'nome', 'Nome do cliente'),
      ('cliente', 'tipo', 'Tipo de cliente; "F" - pessoa física "J" - pessoa jurídica'),
      ('cliente', 'cpf', 'CPF do cliente se for pessoa física'),
      ('cliente', 'cnpj', 'CNPJ do cliente se for pessoa jurídica'),
      ('cliente', 'email', 'Email da pessoa de contato'),
      ('cliente', 'dddcel', 'Código de área do celular da pessoa de contato'),
      ('cliente', 'cel', 'Número do celular da pessoa de contato'),
      -- clienteendereco
      ('clienteendereco', NULL, 'Os endereços de entrega que um cliente pode ter: Endereço da casa, Endereço do trabalho, Endereço dos avós, etc.'),
      ('clienteendereco', 'clienteenderecoid', 'Id do sistema para identificar um endereço de entrega do cliente.'),
      ('clienteendereco', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('clienteendereco', 'clienteid', 'Id do sistema para identificar o cliente.'),
      ('clienteendereco', 'tipoenderecoid', 'Id do sistema para identificar o tipo de endereço'),
      ('clienteendereco', 'logradouro', 'Nome da Rua, Avenida, etc...'),
      ('clienteendereco', 'numero', 'Número da rua. Pode ser descrição também.'),
      ('clienteendereco', 'complemento', 'Complemento do logradouro'),
      ('clienteendereco', 'cidade', 'Nome da cidade.'),
      ('clienteendereco', 'bairro', 'Nome do bairro.'),
      ('clienteendereco', 'ufid', 'Id do sistema para identificar o estado.'),
      ('clienteendereco', 'cep', 'CEP do logradouro.'),
      ('clienteendereco', 'nomecontato', 'Nome do contato'),
      ('clienteendereco', 'status', 'Status do endereço do cliente. A - Ativo I - Inativo'),
      ('clienteendereco', 'latitude', 'Latitude do endereço.'),
      ('clienteendereco', 'longitude', 'Longitude do endereço'),
      -- compra
      ('compra', NULL, 'Registro de compras dos itens'),
      ('compra', 'compraid', 'Id do sistema para identificar uma compra'),
      ('compra', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('compra', 'fornecedorid', 'Id do fornecedor'),
      ('compra', 'numeronf', 'Numero da NF'),
      ('compra', 'datacompra', 'Data da compra'),
      ('compra', 'valorcompra', 'Valor total pago pela compra'),
      ('compra', 'formapagamento', 'Forma de pagamento: 1 - PIX, 2 - Cartão de Débito, 3 - Cartão de Crédito, 4 - Dinheiro'),
      ('compra', 'qtdparcelas', 'Quantidade de parcelas (só exibida para Cartão de Crédito; nas outras formas é 1)'),
      ('compra', 'valorparcela', 'Valor da parcela'),
      ('compra', 'datapagamento', 'Data da primeira parcela (ou da única, se PIX, Dinheiro ou Débito); as demais caem nos meses seguintes'),
      ('compra', 'cartaopagamentoid', 'Cartão usado, quando a forma de pagamento é 2 ou 3'),
      ('compra', 'status', 'E = em elaboração (padrão), P = processado (concluída), X = excluído

Em elaboração: dá para editar dados  e itens.
Processado: só consulta. Só o administrador (tipo A ou E) pode reabrir; o gatilho trg_compra_reabrir_so_admin barra os outros usuários.
Excluído: a lixeira só marca a compra, sem apagar. Os itens dela deixam de contar no último e no médio. Reativar volta para Em elaboração.
Muda datacompra ou status recalcula o custo dos itens da compra (trg_compra_recalcular_custo).'),
      -- compraitem
      ('compraitem', NULL, 'Produtos lançados na compra. Cada linha é uma embalagem comprada. RLS pel mãe (compra)'),
      ('compraitem', 'compraitemid', 'Id do sistema para identificar um item de uma compra.'),
      ('compraitem', 'compraid', 'Id do sistema para identificar a compra.'),
      ('compraitem', 'itemid', 'Id do sistema para identificar o item'),
      ('compraitem', 'quantidade', 'Número de embalagens.'),
      ('compraitem', 'valortotalitem', 'Total da linha = quantidade x valorunitario (= qtde x (valor da nota - desconto).'),
      ('compraitem', 'datavalidade', 'Validade do lote. Opcional.'),
      ('compraitem', 'valorunitario', 'Valor pago por embalagem, já sem o desconto. É a base do custo.'),
      ('compraitem', 'embalagemcompraid', 'Embalagem comprada (fornecedor, marca e tamanho); o itemid acompanha o da embalagem'),
      ('compraitem', 'descontoembalagem', 'Desconto por embalagem (R$). Padrão 0, >+0. Valor da nota = valorUnitario + descontoEmbalagem.'),
      -- configuracao
      ('configuracao', NULL, 'Opções da empresa em pares chave e valor (ex.: item.custo_medio_dias). Opção nova não exige mudar o banco.'),
      ('configuracao', 'configuracaoid', 'Id do sistema para identificar a configuração.'),
      ('configuracao', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('configuracao', 'chave', 'Código da opção (ex.: item.custo_medio_dias). Único por empresa.'),
      ('configuracao', 'valor', 'Valor da opção, em texto.'),
      ('configuracao', 'dataatualizacao', 'Data e hora da última alteração.'),
      -- delivery
      ('delivery', NULL, 'Cadastro de empresas de delivery'),
      ('delivery', 'deliveryid', 'Id o sistema para identificar uma empresa de delivey'),
      ('delivery', 'nome', 'Nome da empresa de delivery

Ifood
Keeta
99'),
      ('delivery', 'status', 'Status da empresa de delivey:
"A" - ativo
"I " - inativo'),
      ('delivery', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      -- despesafixa
      ('despesafixa', NULL, 'Cadastro de despesas fixas MENSAIS:

Alguel
Luz
Água
Salarios dos funcionário
Pro-labore
Etc.'),
      ('despesafixa', 'despesafixaid', 'Id do sistema para identificar uma despesa fixa'),
      ('despesafixa', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('despesafixa', 'nome', 'Nome da despesa fixa'),
      ('despesafixa', 'valormensal', 'Valor mensal da despesa fixa (R$).'),
      ('despesafixa', 'dataatualizacao', 'Data em que foi registrada ou atualizada a despesa'),
      ('despesafixa', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      ('despesafixa', 'status', 'Status da despesa fixa.
"A" - Ativo
"I" - Inativo'),
      -- despesavariavel
      ('despesavariavel', NULL, 'Cadastro de despesas variáveis MENSAL:

Detergente
Papel Toalha
Rodo
Desengordurante
Higienizador de frutas'),
      ('despesavariavel', 'despesavariavelid', 'Id do sistema para identificar uma despesa variavel.'),
      ('despesavariavel', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('despesavariavel', 'itemid', 'Id do sistema para identificar o item da despesa variável. Pode ser:

Detergente
Desengordurante
Esponja

Portanto o tipo de item de ver ser tipoItemId = 4'),
      ('despesavariavel', 'consumomensal', 'Quantidade consumida mensalmente.'),
      ('despesavariavel', 'valormensal', 'Valor mensal da despesa variavel.
É o resultado de custoUnitario.Item x consumoMensal.DespesaVariavel'),
      ('despesavariavel', 'dataatualizacao', 'Data do registro / atualização da despesa variavel'),
      ('despesavariavel', 'status', 'Status da despesa variável

A- Ativo
I - Inativo'),
      -- embalagemcompra
      ('embalagemcompra', NULL, 'Formas de comprar um item: fornecedor, marca e tamanho da embalagem, convertidos para a unidade de uso do item'),
      ('embalagemcompra', 'embalagemcompraid', 'Id do sistema para identificar uma embalagem de compra.'),
      ('embalagemcompra', 'itemid', 'Item (o que a receita usa) a que a embalagem pertence'),
      ('embalagemcompra', 'fornecedorid', 'Fornecedor desta embalagem (opcional: a mesma embalagem pode valer para qualquer fornecedor)'),
      ('embalagemcompra', 'marcaid', 'Marca desta embalagem (opcional)'),
      ('embalagemcompra', 'descricao', 'Descrição livre (ex.: Fardo 10 x 1 kg); se vazia, o app monta pelos campos'),
      ('embalagemcompra', 'compraunidadeid', 'Unidade em que a embalagem é comprada (ex.: fardo, caixa, pacote)'),
      ('embalagemcompra', 'qtditemporembalagem', 'Quantidade de itens dentro de 1 embalagem (ex.: 10 pacotes no fardo)'),
      ('embalagemcompra', 'conteudoitem', 'Conteúdo de cada item da embalagem, na unidade de conteúdo (ex.: 1 kg)'),
      ('embalagemcompra', 'conteudounidadeid', 'Unidade do conteúdo (ex.: kg, L, un)'),
      ('embalagemcompra', 'fatorconversao', 'Converte a unidade de conteúdo para a unidade de uso do item (ex.: kg -> g = 1000)'),
      ('embalagemcompra', 'qtdusoporembalagem', 'Calculado: quantidade na unidade de uso do item em 1 embalagem'),
      ('embalagemcompra', 'codigobarras', 'Código de barras (EAN) da embalagem, para achar a embalagem na compra/importação'),
      ('embalagemcompra', 'codigofornecedor', 'Código do produto no fornecedor (como vem na nota/pedido)'),
      ('embalagemcompra', 'status', 'A = ativa, I = inativa (não aparece para novas compras)'),
      ('embalagemcompra', 'datacadastro', 'Data e hora do cadastro da embalagem.'),
      ('embalagemcompra', 'dataatualizacao', 'Data e hora da última alteração da embalagem.'),
      ('embalagemcompra', 'precoembalagem', 'Preço de 1 embalagem (R$). Base do custo do cadastro do item'),
      ('embalagemcompra', 'precoatualizadoem', 'Quando o preço mudou por último (a mais recente define o custo do cadastro)'),
      -- embalagemdescricao
      ('embalagemdescricao', NULL, 'Descrições de nota já ligadas a uma embalagem ("De/Para" aprendido). A próxima importação reconhece o produto sozinha. RLS pela mãe EmbalagemCompra.'),
      ('embalagemdescricao', 'embalagemdescricaoid', 'Id do sistema para identificar uma descrição da embalagem'),
      ('embalagemdescricao', 'embalagemcompraid', 'Id do sistema para identificar a embalagem da compra'),
      ('embalagemdescricao', 'fornecedorid', 'Fornecedor da nota em que a descrição apareceu.'),
      ('embalagemdescricao', 'descricao', 'Texto como veio na nota.'),
      ('embalagemdescricao', 'chave', 'Calculada: descrição normalizada (minúsculas, sem acento, espaços únicos) por app_texto_chave'),
      ('embalagemdescricao', 'usos', 'Quantas vezes foi usada. Padrão 1.'),
      ('embalagemdescricao', 'datacadastro', 'Data e hora em que a descrição foi aprendida.'),
      ('embalagemdescricao', 'dataultimouso', 'Data e hora do último uso da descrição.'),
      -- empresa
      ('empresa', NULL, 'Cadastros de empresas usuárias da ERP'),
      ('empresa', 'empresaid', 'Id do sistema para identificar uma empresa usuária da ERP'),
      ('empresa', 'razaosocial', 'Razão social da empresa.'),
      ('empresa', 'nomefantasia', 'Nome fantasia da empresa'),
      ('empresa', 'cnpj', 'CNPJ da empresa.'),
      ('empresa', 'endereco', 'Endereço da empresa - nome de rua + número'),
      ('empresa', 'cidade', 'Cidade da empresa.'),
      ('empresa', 'ufid', 'Id do sistema para identificar a UF da empresa'),
      ('empresa', 'dddcelular', 'DDD do celular da empresa'),
      ('empresa', 'celular', 'Celular da empresa.'),
      ('empresa', 'email', 'Email da empresa.'),
      ('empresa', 'status', 'Status da empresa:
A - Ativo
I - Inativo'),
      ('empresa', 'tipodocumento', 'Tipo de pessoa: J - Jurídica (CNPJ); F - Física (CPF)'),
      ('empresa', 'cpf', 'CPF da empresa, quando cadastrada como pessoa física.'),
      ('empresa', 'logo_base64', 'Conteúdo do arquivo de imagem do logo em Base64, sem o prefixo data:image/...;base64,.

- Exemplo (início do valor): iVBORw0KGgoAAAANSUhEUgA...
- Uso: Campo principal quando o logo é armazenado “dentro” do registro.
- Observação: Recomendado preencher junto com logo_mime.'),
      ('empresa', 'logo_mime', 'MIME type do arquivo do logo.

- Valores comuns: image/png, image/jpeg
- Uso: Necessário para interpretar corretamente o conteúdo de logo_base64 (e para validações).logo (text)'),
      ('empresa', 'logo', 'Campo legado/compatibilidade. Pode armazenar:

- uma URL (ex.: Supabase Storage / CDN), ou
- um Data URL completo (ex.: data:image/png;base64,....) — não recomendado.
- Uso atual (recomendação): manter vazio se o padrão adotado for logo_base64 + logo_mime.'),
      ('empresa', 'cep', 'CEP da empresa.'),
      ('empresa', 'numero', 'Número do endereço.'),
      ('empresa', 'complemento', 'Complemento do endereço.'),
      ('empresa', 'bairro', 'Bairro da empresa.'),
      -- empresadelivery
      ('empresadelivery', NULL, 'Cadastro de deliveries de uma empresa'),
      ('empresadelivery', 'empresadeliveryid', 'Id do sistema para identificar o serviço de delivery utilizado por uma empresa.'),
      ('empresadelivery', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('empresadelivery', 'deliveryid', 'Id do sistema para identificar a empresa de delivery'),
      ('empresadelivery', 'status', 'Status da empresa de delivery para a empresa.
"A" - Ativo
"I" - Inativo'),
      ('empresadelivery', 'taxadelivery', 'Taxa total (%) que o app desconta: comissão + taxa de pagamento online'),
      -- empresafiscal
      ('empresafiscal', NULL, 'Configuração do cupom fiscal (NFC-e) da empresa, emitido pela Focus NFe.'),
      ('empresafiscal', 'empresaid', 'Empresa da configuração'),
      ('empresafiscal', 'ativo', 'Emissão de cupom fiscal ligada para a empresa.'),
      ('empresafiscal', 'ambiente', 'H - Homologação (testes, sem valor fiscal) P - Produção'),
      ('empresafiscal', 'cfop', 'CFOP dos itens (padrão 5102 - venda de mercadoria adquirida/produzida... conferir com o contador).'),
      ('empresafiscal', 'csosn', 'CSOSN do Simples Nacional (padrão 102 - tributada sem permissão de crédito).'),
      ('empresafiscal', 'tokenhomologacao', 'Token da empresa na Focus NFe (homologação). Só a função nfce lê.'),
      ('empresafiscal', 'tokenproducao', 'Token da empresa na Focus NFe (produção). Só a função nfce lê.'),
      -- empresasetup
      ('empresasetup', NULL, 'Tabela que guarda as taxas e imposto de uma empresa.'),
      ('empresasetup', 'empresasetupid', 'Id do sistema para identificar o setup de uma empresa'),
      ('empresasetup', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('empresasetup', 'imposto', 'Imposto de renda (%) pago pela empresa.'),
      ('empresasetup', 'taxaadm', 'Taxa de administração em porcentagem a ser cobrada sobre o valor das embalagens de um kit.
Esta taxa serve para cobrar a administração e compra das embalagens de um kit'),
      ('empresasetup', 'taxamotoboy', 'Taxa de motoboy (%) aplicada nas vendas com entrega própria da empresa.'),
      ('empresasetup', 'taxapix', 'Taxa (%) cobrada nos recebimentos por PIX.'),
      ('empresasetup', 'taxacartaocredito', 'Taxa (%) cobrada nos recebimentos por cartão de crédito.'),
      -- entregarapida
      ('entregarapida', NULL, 'Cadastro de empresas de entregas rápidas- Lalamove'),
      ('entregarapida', 'entregarapidaid', 'Id do sistema para identificar uma empresa de entregas expressas que utilizam API para chamada de serviço de motoboy ou carro.'),
      ('entregarapida', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('entregarapida', 'nome', 'Nome da empresa de entrega rápida.'),
      ('entregarapida', 'status', 'Status: A - Ativo I - inativo'),
      -- estoque
      ('estoque', NULL, 'Cadastro de estoque de ingredientes, embalagens e materiais'),
      ('estoque', 'estoqueid', 'Id do sistema para identificar um controle de estoque'),
      ('estoque', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('estoque', 'itemid', 'Id do sistema para identificar o item de estoque'),
      ('estoque', 'saldoatual', 'Saldo total disponível na unidade do item'),
      ('estoque', 'saldoatualgramas', 'Saldo atual em gramas se o item for ingrediente de receita'),
      ('estoque', 'customedio', 'Custo médio do item na unidade do item'),
      ('estoque', 'custoatual', 'Custo atual do item na unidade do item'),
      ('estoque', 'customediogramas', 'Custo médio por grama para itens que sejam ingredientes.'),
      ('estoque', 'custoatualgramas', 'Custo atual por grama para itens que sejam ingredientes'),
      ('estoque', 'estoqueminimo', 'Estoque mínimo na unidade do item'),
      ('estoque', 'estoqueseguranca', 'Estoque de segurança, na unidade do item: reserva para atrasos de compra ou consumo acima do previsto.'),
      -- estoquelote
      ('estoquelote', NULL, 'Esta tabela registra por item a quantidade disponível do mesmo por cada compra realizada do item (configurando o lote).
Então lote identifica compra realizada de um produto em uma data com sua data de validade.
Os lotes de um item compõem o estoque de um item'),
      ('estoquelote', 'estoqueloteid', 'Id do sistema para identificar a quantidade de uma compra do item'),
      ('estoquelote', 'compraitemid', 'Id do sistema para identificar a compra e o item que gerou lote'),
      ('estoquelote', 'itemid', 'Identifica o lote do item'),
      ('estoquelote', 'estoqueid', 'Id do sistema para identificar o estoque'),
      ('estoquelote', 'saldoitem', 'Saldo disponível do item no estoque na unidade do item.'),
      ('estoquelote', 'saldoitemgrama', 'Saldo em estoque do item em gramas se o item for do tipo ingrediente.'),
      -- estoqueprod
      ('estoqueprod', NULL, 'Estoque de produto'),
      ('estoqueprod', 'estoqueprodid', 'Id do sistema para identificar um estoque de produto ou receita'),
      ('estoqueprod', 'empresaid', 'Id para identificar a empresa'),
      ('estoqueprod', 'produtoid', 'Id para identificar o produto se o tipo de estoque for de produto.'),
      -- fornecedor
      ('fornecedor', NULL, 'Cadastro de fornecedores do ingrediente e embalagens

Pão de Açúcar
Loja Santo Antonio
Marche
Amazon
Mercado Livre'),
      ('fornecedor', 'fornecedorid', 'Id do sistema para identificar o fornecedor de um ingrediente ou embalagem'),
      ('fornecedor', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('fornecedor', 'razaosocial', 'Razão social do fornecedor'),
      ('fornecedor', 'nomefantasia', 'Nome do fantasia do fornecedor'),
      ('fornecedor', 'cnpj', 'CNPJ do fornecedor'),
      ('fornecedor', 'urlfornecedor', 'Url de pesquisa do fornecedor na Web.'),
      ('fornecedor', 'status', 'Status do fornecedor
A - Atvio
I - Inativo'),
      ('fornecedor', 'tipodocumento', 'Tipo de pessoa: J - Jurídica (CNPJ); F - Física (CPF)'),
      ('fornecedor', 'cpf', 'CPF do fornecedor, quando pessoa física.'),
      ('fornecedor', 'cep', 'CEP  do fornecedor.'),
      ('fornecedor', 'endereco', 'Endereço do fornecedor.'),
      ('fornecedor', 'numero', 'Número do endereço do fornecedor.'),
      ('fornecedor', 'complemento', 'Complemento do endereço do fornecedor.'),
      ('fornecedor', 'bairro', 'Bairro do fornecedor.'),
      ('fornecedor', 'cidade', 'Cidade do fornecedor.'),
      ('fornecedor', 'ufid', 'Id do sistema para identificar  estado.'),
      -- funcao
      ('funcao', NULL, 'Função do sistema. Tabela interna'),
      ('funcao', 'funcaoid', 'Id do sistema para identificar uma funcionalidade do menu.'),
      ('funcao', 'menuid', 'Menu onde a função aparece.'),
      ('funcao', 'chave', 'Código fixo que liga a função à tela do app (não alterar).'),
      ('funcao', 'nome', 'Nome da funcionalidade.'),
      ('funcao', 'ordem', 'Posição dentro do menu.'),
      ('funcao', 'grupo', 'Subtítulo que agrupa as funções dentro do menu (opcional).'),
      ('funcao', 'exibirmenu', 'false = a função não aparece no menu (o acesso continua sendo o do perfil).'),
      -- ingrediente
      ('ingrediente', NULL, 'Ingredientes de uma receita'),
      ('ingrediente', 'ingredienteid', 'Id do sistema para identificar um ingrediente da receita'),
      ('ingrediente', 'receitaid', 'Identificação da receita'),
      ('ingrediente', 'itemid', 'Identificação do ingrediente'),
      ('ingrediente', 'quantidadegrama', 'Quantidade do ingrediente na receita, na unidade de uso do item (g, ml, unid...).'),
      ('ingrediente', 'custoingrediente', 'Custo do ingrediente (moeda), com 2 casas decimais.'),
      -- item
      ('item', NULL, 'Cadastro de itens que são utilizados na produção da gastronomia
Pode ser ingredientes ou embalagens ou material de limpeza ou outros materiais como saco de confeiteiro

- Chocolate Callebaut 805
- Creme de leite Fazenda
- Caixa para 6 macarons
- Fita de 2 cm para embalagem
- Cartão de sabores'),
      ('item', 'itemid', 'Id do sistema para identificar um item'),
      ('item', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('item', 'nome', 'Nome descritivo do item

Chocolate Callebaut amargo
Detergente Limpol
Perfex
Caixa para 6 macarons
Fita de embalagem Natal
Ceme de leite Fazenda'),
      ('item', 'tipoitemid', 'Id do sistema para identificar o tipo de item'),
      ('item', 'marcaid', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Marca do item.'),
      ('item', 'unidadeid', 'Id do sistema para identificar a unidade de utilização do item.'),
      ('item', 'custounitario', 'Custo em uso do item, por 1 unidade de uso. É o valor que receitas, produtos e kits usam. A origem dele está em custoOrigem.'),
      ('item', 'dataatualizacao', 'Data e hora da última atualização'),
      ('item', 'qtdecomprada', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Quantidade comprada (embalagens x itens por embalagem x conteúdo).'),
      ('item', 'compraunidadeid', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Unidade em que o item era comprado.'),
      ('item', 'valorcompra', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Valor pago na compra (R$).'),
      ('item', 'fatorconversao', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Fator que converte a unidade de compra para a de uso.'),
      ('item', 'obs', 'Campo de observação.
Util para descreve por exemplo quanto ml de suco pode se obter de um limão.'),
      ('item', 'qtdembalagem', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Quantidade de embalagens compradas.'),
      ('item', 'qtditemporembalagem', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Itens dentro de 1 embalagem.'),
      ('item', 'conteudounidadeid', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Unidade do conteúdo da embalagem.'),
      ('item', 'conteudoitem', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Conteúdo de cada item. No item feito por uma receita, é o rendimento dela.'),
      ('item', 'qtdecompradaitem', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Quantidade comprada convertida para a unidade de uso.'),
      ('item', 'fornecedorid', 'Legado: dado de compra antigo do item. Hoje fica em EmbalagemCompra. Fornecedor do item.'),
      ('item', 'origem', 'Indica a origem do item.
"C" - é um item que foi comprado.
"P - é um item que foi produzido pela empresa.'),
      ('item', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      ('item', 'receitaid', 'Receita que produz o item (receita que virou item). Custo, unidade e rendimento vêm da receita.'),
      ('item', 'custoultimo', 'Último: custo por unidade de uso da compra de data mais recente (empate: a lançada por último). Ignora compras excluídas (X). Calculado pelo banco.'),
      ('item', 'customedio', 'Médio: média ponderada pela quantidade das compras dos último N dias, contados da data da última compra. N vem da configuração (item.custo_medi_dias) padrão 90). Ignora compras excluídas. Calculado pelo banco.'),
      ('item', 'custoanterior', 'Custo em uso antes da última troca (opção Anterior).'),
      ('item', 'custoorigem', 'De onde veio o custo em uso:
C - Cadastro
U - Último
M- Médio
A - Anterior

Padrão C'),
      ('item', 'custorevisar', 'true quando uma compra mudou o último ou o médio e ninguém escolheu o custo ainda (selo Custo a revisar). Padrão false.'),
      ('item', 'dataultimacompra', 'Data da compra que define o custo Último.'),
      ('item', 'custoatualizadoem', 'Quando o custo em uso foi trocado pela última vez.'),
      -- itemapelido
      ('itemapelido', NULL, 'Outros nomes do item, usados na busca e na importação. RLS pela mãe (item).'),
      ('itemapelido', 'itemapelidoid', 'Id do sistema para identificar um apelido de item'),
      ('itemapelido', 'itemid', 'Id do sistema para identificar um item.'),
      ('itemapelido', 'apelido', 'Nome alternativo (não pode ser vazio).'),
      ('itemapelido', 'chave', 'Calculad: apelido normalizado. Único por item.'),
      ('itemapelido', 'datacadastro', 'Data e hora do cadastro do apelido.'),
      -- itemcustohistorico
      ('itemcustohistorico', NULL, 'Uma linha por troca do custo em uso. RLS pela mãe (item).
Não guarda qual compra causou a troca. Por isso o Ver custos acha a compra pelo valor.'),
      ('itemcustohistorico', 'itemcustohistoricoid', 'Id do sistema para identificar um custo histórico.'),
      ('itemcustohistorico', 'itemid', 'Id do sistema para identificar o item.'),
      ('itemcustohistorico', 'datahora', 'Data e hora da troca do custo.'),
      ('itemcustohistorico', 'custoantes', 'Custo em uso antes.'),
      ('itemcustohistorico', 'custodepois', 'Custo em uso depois.'),
      ('itemcustohistorico', 'origem', 'Opção escolhida: C - Cadastro; U - Último; M - Médio; A - Anterior'),
      ('itemcustohistorico', 'custoultimo', 'Último no momento da troca.'),
      ('itemcustohistorico', 'customedio', 'Médio no momento da troca.'),
      ('itemcustohistorico', 'authid', 'Usuário que trocou (auth.uid()).'),
      -- itemimagem
      ('itemimagem', NULL, 'Imagens do item (arquivo no Storage, bucket item-imagens)'),
      ('itemimagem', 'itemimagemid', 'Id do sistema para identificar uma imagem do item.'),
      ('itemimagem', 'empresaid', 'Id do sistema para identificara a empresa'),
      ('itemimagem', 'itemid', 'Id do sistema para identificar um item.'),
      ('itemimagem', 'caminho', 'Caminho do arquivo no bucket item-imagens'),
      ('itemimagem', 'nomearquivo', 'Nome original do arquivo.'),
      ('itemimagem', 'ordem', 'Ordem de exibição. Padrão 0.'),
      ('itemimagem', 'datacriacao', 'Data e hora do envio da imagem.'),
      -- kit
      ('kit', NULL, 'Cadastro de kits de produtos.
Eles serão montados sobre demanda, conforme estoque disponível de produtos e embalagens.'),
      ('kit', 'kitid', 'Id do sistema para identificar um kit de produtos'),
      ('kit', 'empresaid', 'Id para identificar a empresa para o kit'),
      ('kit', 'nome', 'Nome de identificação do kit'),
      ('kit', 'descricao', 'Descritivo do kit'),
      ('kit', 'status', 'Status do kit
A - ativo
I - inativo'),
      ('kit', 'custototalprodutos', 'Custo total final dos produtos do kit - já considerando, despesas fixas e lucro.
ESTE CAMPO NÃO É PERSISTIDO. É CALCULADO EM TEMPO DE EXECUÇÃO.'),
      ('kit', 'custototalembalagem', 'Custo total das embalagens do kit
ESTE CAMPO NÃO É PERSISTIDO. É CALCULADO EM TEMPO DE EXECUÇÃO.'),
      ('kit', 'custototakit', 'Custo total do Kit (produtos + embalagens).
ESTE CAMPO NÃO É PERSISTIDO. É CALCULADO EM TEMPO DE EXECUÇÃO.'),
      ('kit', 'custototalcomimposto', 'Custo total do kit já incluído os impostos.
ESTE CAMPO NÃO É PERSISTIDO. É CALCULADO EM TEMPO DE EXECUÇÃO.'),
      ('kit', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      ('kit', 'classificacaokitid', 'Id do sistema para identificar a classificação do kit.'),
      ('kit', 'ncm', 'Legado: o cupom fiscal sai com os produtos do kit e usa o NCM de cada um.'),
      ('kit', 'canalvenda', 'Canais de venda do kit: T - Todos os canais (Site e delivery); D - Somente delivery'),
      -- kitembalagem
      ('kitembalagem', NULL, 'Todos os itens de embalagens que são utilizados no kit

- Caixa
- Palel celofane
- Nicho
- Etiquetas
- Cartões
- Fitas'),
      ('kitembalagem', 'kitembalagemid', 'Id do sistema para identificar um item de embalagem do kit'),
      ('kitembalagem', 'kitid', 'Id para identificar o kit'),
      ('kitembalagem', 'itemid', 'Id para identificar a embalagem'),
      ('kitembalagem', 'quantidade', 'Quantidade utilizada no kit'),
      -- kitimagem
      ('kitimagem', NULL, 'Imagens do kit. O arquivo fica no Supabase Storage, bucket kit-imagens; cada linha registra um arquivo.'),
      ('kitimagem', 'kitimagemid', 'Id do sistema para identificar a imagem do kit.'),
      ('kitimagem', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('kitimagem', 'kitid', 'Id do sistema para identificar o kit.'),
      ('kitimagem', 'caminho', 'Caminho do arquivo no bucket kit-imagens: empresa<id>/kit<id>/<data>_<código>.<extensão>.'),
      ('kitimagem', 'nomearquivo', 'Nome original do arquivo. Usado para dar nome ao download.'),
      ('kitimagem', 'ordem', 'Posição da imagem na galeria do kit, em ordem crescente.'),
      ('kitimagem', 'datacriacao', 'Data e hora do envio da imagem.'),
      -- kitpreco
      ('kitpreco', NULL, 'Preços praticados do kit por canal: PIX e cartão (venda direta) ou um aplicativo de delivery.'),
      ('kitpreco', 'kitprecoid', 'Id do sistema para identificar o preço do kit.'),
      ('kitpreco', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('kitpreco', 'kitid', 'Id do sistema para identificar o kit.'),
      ('kitpreco', 'deliveryid', 'Aplicativo de delivery do preço. Vazio = venda direta (PIX ou cartão).'),
      ('kitpreco', 'valorpraticado', 'Preço praticado do kit no canal (R$).'),
      ('kitpreco', 'dataatualizacao', 'Data e hora da última alteração do preço.'),
      ('kitpreco', 'formapagamento', 'Forma de pagamento do preço: P - PIX, C - Cartão de crédito (site); A - Pago no app (delivery)'),
      -- kitproduto
      ('kitproduto', NULL, 'Cadatro de produtos que compõem um kit'),
      ('kitproduto', 'kitprodutoid', 'Id do sistema para identificar um produto do kit'),
      ('kitproduto', 'kitid', 'Id para identificar o kit'),
      ('kitproduto', 'produtoid', 'Id para identificar o produto do kit'),
      ('kitproduto', 'quantidade', 'Quantidade do produto no kit'),
      -- loteprod
      ('loteprod', NULL, 'Lotes do estoque para produtos'),
      ('loteprod', 'loteprodid', 'Id do sistema para identificar os lotes do produto no estoque.'),
      ('loteprod', 'estoqueprodid', 'Id do sistema para identificar o estoque do produto.'),
      ('loteprod', 'datafabricacao', 'Data de fabricação do produto'),
      ('loteprod', 'datavalidade', 'Data de validade do lote'),
      ('loteprod', 'saldo', 'Saldo do lote'),
      ('loteprod', 'status', 'Status do lote

A  - lote dentro da validade
V -  lote vencido'),
      -- marca
      ('marca', NULL, 'Cadastro de marcas dos itens

Callebaut
Renata
Sol
Nossa Cria
Ype'),
      ('marca', 'marcaid', 'Id do sistema para identificar a marca de um ingrediente'),
      ('marca', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('marca', 'nome', 'Nome da marca do ingrediente'),
      ('marca', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      -- material
      ('material', NULL, 'Materiais utilizado na confecção da receita. Ex:

- Saco de confeiteiro

Este cadastro de materiais de uma receita só pode aceitar itemId.Item que tenha tipoItemId.TipoItem = 3 - Material de preparo (como saco de confeiteiro).'),
      ('material', 'materialid', 'Id do sistema para identificar um material utilizada na receita.'),
      ('material', 'itemid', 'Ido do sistema para identificar o item (tipo Material)'),
      ('material', 'receitaid', 'Id do sistema para identificar a receita'),
      ('material', 'quantidade', 'Quantidade de material utilizada na receita.'),
      ('material', 'customaterial', 'Custo do material na receita (R$). Calculado pelo banco: quantidade x custo do item.'),
      -- menu
      ('menu', NULL, 'Cadastro de menu principal do sistema. Tabela interna'),
      ('menu', 'menuid', 'Id do sistema para identificar um menu principal do sistema.'),
      ('menu', 'chave', 'Código fixo usado pelo app (não alterar).'),
      ('menu', 'nome', 'Nome do item de menu.'),
      ('menu', 'ordem', 'Posição no menu.'),
      -- notafiscal
      ('notafiscal', NULL, 'Cupons fiscais (NFC-e) emitidos pela Focus NFe, um por tentativa de emissão do pedido.'),
      ('notafiscal', 'notafiscalid', 'Id do sistema para identificar uma nota fiscal (cupom fiscal).'),
      ('notafiscal', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('notafiscal', 'pedidoid', 'Id do sistema para identificar um pedido.'),
      ('notafiscal', 'referencia', 'Referência enviada à Focus NFe (única).'),
      ('notafiscal', 'ambiente', 'Ambiente em que foi emitido. É copiado de EmpresaFiscal na emissão.
H - Homologação - testes, sem valor fiscal
P - Produção - cupom com valor fiscal'),
      ('notafiscal', 'status', 'Status da Focus: autorizado, erro_autorizacao, denegado, cancelado.'),
      ('notafiscal', 'numero', 'Número da NFC-e, devolvido pela Focus NFe.'),
      ('notafiscal', 'serie', 'Série da NFC-e'),
      ('notafiscal', 'chave', 'Chave de acesso (44 digitos)'),
      ('notafiscal', 'mensagem', 'Mensagem da SEFAZ quando autorizado ou cancelado; texto do erro quando recusado.'),
      ('notafiscal', 'caminhodanfe', 'Link completo do DANFE (cupom para imprimir). A Focus devolve o caminho relatvo e a função acrescenta o endereço do ambiente.'),
      ('notafiscal', 'caminhoxml', 'Link completo do XML da nota.'),
      ('notafiscal', 'qrcodeurl', 'Link do QR Code de consulta da NFC-e.'),
      ('notafiscal', 'valortotal', 'Valor total do cupom fiscal (R$).'),
      ('notafiscal', 'cpfdestinatario', 'CPF (11 dígitos) ou CNPJ (14 dígitos) do cliente, quando ele pediu o documento na nota. Vazio = consumidor não identificado.'),
      ('notafiscal', 'dataemissao', 'Data e hora de emissão (gravada em UTC). Base para o prazo de cancelamento de 30 minutos.'),
      ('notafiscal', 'usuarioid', 'Id do sistema para identificar o usuário'),
      ('notafiscal', 'datacancelamento', 'Data e hora do cancelamento.'),
      ('notafiscal', 'justificativacancelamento', 'Justificativa enviada a SEFAZ, com 15 a 255 caracteres.'),
      -- pagamentoparcelado
      ('pagamentoparcelado', NULL, 'Pagamentos das compras no cartão: parcelas/faturas do crédito e o débito'),
      ('pagamentoparcelado', 'pagamentoparceladoid', 'Id do sistema para identificar um pagamento parcelado.'),
      ('pagamentoparcelado', 'compraid', 'Compra a que a parcela pertence'),
      ('pagamentoparcelado', 'parcela', 'Número da parcela (1, 2, 3...)'),
      ('pagamentoparcelado', 'valor', 'Valor da parcela (a última absorve a diferença de centavos)'),
      ('pagamentoparcelado', 'datapagamento', 'Data de pagamento da fatura em que a parcela cai'),
      -- parcela
      ('parcela', NULL, 'Cadastro de quantidade de parcelas aceita em pagamento parcelado.'),
      ('parcela', 'parcelaid', 'Id do sistema para identificar uma parcela'),
      ('parcela', 'quantidade', 'Quantidade de parcelas.'),
      -- pedido
      ('pedido', NULL, 'Registro de pedidos. Tipos: E - Encomenda de cliente; D - Pedido feito via Delivery; B - Pedido feito no balcão via Whatsapp'),
      ('pedido', 'pedidoid', 'Id do sistema para identificar um pedido.'),
      ('pedido', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('pedido', 'clienteid', 'Id do sistema para identificar o cliente que fez o pedido.'),
      ('pedido', 'tipopedido', 'Tipo de pedido: E - Encomenda (somente produtos); D - Delivery (somente kits); B - Balcão via Whatsapp (somente kits)'),
      ('pedido', 'datapedido', 'Data e hora de registro do pedido.'),
      ('pedido', 'usuarioid', 'Id do usuário que registrou o pedido'),
      ('pedido', 'dataenvio', 'Data e hora em que o pedido foi despachado.'),
      ('pedido', 'status', 'Status do pedido, na sequência do fluxo desde o registro até o despacho: A - Aguardando pagamento; E - Aguardando embalar; D - Aguardando despachar; X - Despachado; C - Cancelado'),
      ('pedido', 'clienteenderecoid', 'Endereço de entrega do pedido. Vazio quando o cliente retira no balcão ou, na encomenda com entrega própria, quando a entrega é no local do evento.'),
      ('pedido', 'dataentrega', 'Data e hora combinadas para a entrega ou retirada do pedido.'),
      ('pedido', 'observacao', 'Observações do pedido (ex.: recado no cartão, instruções de entrega).'),
      ('pedido', 'formaentrega', 'Forma de entrega: R = Retirada pelo cliente, P = Entrega própria (carro da empresa), A = Entregador de aplicativo em pedido do balcão (ex.: entrega avulsa do iFood), D = Delivery por aplicativo (iFood, 99, Keeta...).'),
      ('pedido', 'valorfrete', 'Frete cobrado do cliente. Usado na entrega própria (P) e no entregador de aplicativo (A).'),
      ('pedido', 'empresadeliveryid', 'Aplicativo de delivery da empresa usado no pedido. Obrigatório quando formaEntrega = A ou D.'),
      ('pedido', 'codigoexterno', 'Número do pedido (D) ou da entrega (A) no aplicativo, para conferência.'),
      ('pedido', 'taxadelivery', 'Taxa (%) do aplicativo copiada de EmpresaDelivery no momento do pedido.'),
      ('pedido', 'formapagamento', 'Forma de pagamento: P - PIX, C - Cartão de crédito, D - Dinheiro, A - Pago no app (delivery)'),
      ('pedido', 'datacancelamento', 'Data/hora em que o pedido foi cancelado (status C)'),
      ('pedido', 'motivocancelamento', 'Motivo informado ao cancelar o pedido'),
      ('pedido', 'valorreembolso', 'Valor devolvido ao cliente quando o pedido pago foi cancelado (nulo = sem reembolso)'),
      ('pedido', 'datareembolso', 'Data do reembolso ao cliente'),
      ('pedido', 'statuscancelamento', 'Status em que o pedido estava quando foi cancelado. Usado para reativar.'),
      ('pedido', 'entregaservico', 'Tipo de veículo da entrega no app integrado (ex.: LALAGO, CAR)'),
      ('pedido', 'entregavalor', 'Valor cobrado pelo app integrado pela entrega (custo da confeitaria)'),
      ('pedido', 'entregastatus', 'Situação da entrega no app integrado (ex.: ASSIGNING_DRIVER, ON_GOING, PICKED_UP, COMPLETED, CANCELED)'),
      ('pedido', 'entregalink', 'Link de acompanhamento da entrega para o cliente'),
      ('pedido', 'entregarapidaid', 'Empresa de entrega rápida (ex.: Lalamove) quando formaentrega = A (entregador de app)'),
      ('pedido', 'nomeclienteapp', 'Nome do cliente como aparece no app de delivery (só em pedido tipo D, que usa o cliente genérico "Cliente de aplicativo").'),
      ('pedido', 'pagardepois', 'Pagar depois: o pedido segue para embalar/despachar antes do pagamento (só Balcão com Retirada ou Entrega própria). Fica "A receber" enquanto datarecebimento estiver vazia.'),
      ('pedido', 'datarecebimento', 'Pagar depois: data/hora em que o pagamento foi recebido (vazia = a receber).'),
      ('pedido', 'fretecotado', 'Frete cotado no app de entrega (Lalamove, Uber Direct) ao montar o pedido, sem margem e sem imposto. O valor cobrado pelo app ao chamar o entregador fica em entregavalor.'),
      ('pedido', 'fretemargem', 'Margem de segurança (%) somada ao frete cotado para chegar ao frete cobrado (valorfrete).'),
      -- pedidocomprovante
      ('pedidocomprovante', NULL, 'Comprovantes de pagamento do pedido (arquivo no Storage, bucket privado pedido-comprovantes)'),
      ('pedidocomprovante', 'pedidocomprovanteid', 'Id do sistema para identificar o comprovante.'),
      ('pedidocomprovante', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('pedidocomprovante', 'pedidoid', 'Id do sistema para identificar o pedido.'),
      ('pedidocomprovante', 'caminho', 'Caminho do arquivo no bucket pedido-comprovantes'),
      ('pedidocomprovante', 'nomearquivo', 'Nome original do arquivo carregado'),
      ('pedidocomprovante', 'datacriacao', 'Data e hora do envio do comprovante.'),
      -- pedidofoto
      ('pedidofoto', NULL, 'Custos, taxas e despesas usados no lucro do pedido, como estavam quando ele foi pago.'),
      ('pedidofoto', 'pedidoid', 'Id do sistema para identificar o pedido (uma linha por pedido).'),
      ('pedidofoto', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('pedidofoto', 'datafoto', 'Quando a foto foi tirada ou refeita (hora de Brasília).'),
      ('pedidofoto', 'dados', 'Linhas dos cadastros (kitproduto, kitembalagem, produtoreceita, empresasetup, despesas) no mesmo formato que o relatório de Faturamento consulta.'),
      -- pedidokit
      ('pedidokit', NULL, 'Registra os kits que devem ser produzidos para atender o pedido.'),
      ('pedidokit', 'pedidokitid', 'Id do sistema para identificar um kit do pedido'),
      ('pedidokit', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('pedidokit', 'pedidoid', 'Id para identificar o pedido'),
      ('pedidokit', 'kitid', 'Id para identificar o kit'),
      ('pedidokit', 'quantidade', 'Quantidade de kits constantes no pedido'),
      ('pedidokit', 'precounitario', 'Preço do kit no momento do pedido.'),
      -- perfil
      ('perfil', NULL, 'Cadastro de perfil de acesso'),
      ('perfil', 'perfilid', 'Id do sistema para identificar um perfil de acesso'),
      ('perfil', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('perfil', 'nome', 'Nome do perfil de acesso'),
      ('perfil', 'tipo', 'Tipo de perfil: A - Administrativo da empresa, P - Administrativo da plataforma, U - Usuário normal do sistema'),
      ('perfil', 'status', 'Status: A - Ativo, I - Inativo'),
      -- perfilfuncao
      ('perfilfuncao', NULL, 'Determina quais funções fazem parte do perfil.'),
      ('perfilfuncao', 'perfilfuncaoid', 'Id do sistema para identificar uma função de um perfil'),
      ('perfilfuncao', 'perfilid', 'Id do sistema para identificar um perfil.'),
      ('perfilfuncao', 'funcaoid', 'Id do sistema para identificar uma função do perfil.'),
      ('perfilfuncao', 'empresaid', 'Id do sistema para identificar a empresa.'),
      -- produto
      ('produto', NULL, 'Cadastro de produto final

- 20 Mcarons
- 10 Tortas de Mirtilho
- 30 Biscoitos de chocolate'),
      ('produto', 'produtoid', 'Id do sistema para identificar o produto'),
      ('produto', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('produto', 'codigo', 'Código do produto a ser exibido no catálogo ou site'),
      ('produto', 'nome', 'Nome do produto'),
      ('produto', 'descricao', 'Descrição do produto'),
      ('produto', 'qtdestoque', 'Quantidade do produto em estoque.'),
      ('produto', 'estoqueminimo', 'Estoque mínimo do produto.'),
      ('produto', 'custototalreceita', 'Custo total de todas receitas necessárias para fazer o produto. Este custo é calculado baseado na quantidade necessária de cada receita para fazer o produto  x custo unitpario da receita (ingredientes e material de preparo).
Campo calculado no momento da exibição da lista.'),
      ('produto', 'valorproduto', 'Valor final de produção do produto, considerando ingredientes das receitas +  materiais de preparo + rateio das despesas fixas + despesa variável e com lucro conforme definido na categoria do produto.
Este valor é o valor unitário do produto - tipo valor de um macaron. Portanto, a soma dos valores de todos os ingrediente + valores de todos os materiais de preparo _ rateio das despesas fixas e variáveis + lucro precisa ser dividido pela quantidade produzida.
O conteúdo deste campo é calculado no momento em que lista de produtos de uma categoria é exibida.'),
      ('produto', 'valorvenda', 'Valor de venda unitário do produto considerando custos dos ingredientes + materiais +  despesas + lucro.
Este valor é informado e não calculado.'),
      ('produto', 'status', 'Status do produto
A - ativo
I = inativo'),
      ('produto', 'qtdestoqueinicial', 'Quantidade de estoque inicial para entrada em produção. Valor inputado manualmente no cadastro do produto.'),
      ('produto', 'categoriaid', 'Id do sistema para identificar a categoria do produto.'),
      ('produto', 'difpercentualvalor', 'Valor percentual que mostra a diferença do valor de produto calculado e o valor de venda informado.

Este campo = (valorVenda - valorProduto)/ valorProduto * 100. Este campo não é utilizado. Existe simplesmente para indicar que o valor será calculado em tempo de runtime do sistema.'),
      ('produto', 'qtdproduzida', 'Quantidade produzida do produto para o custo total da receita.'),
      ('produto', 'dataatualizacaovalorvenda', 'Data/hora (UTC) da última atualização manual do valor de venda (produto.valorvenda).'),
      ('produto', 'lucroatual', 'Lucro atual em % baseado no preço de venda definido.
Valor de venda = Valor do produto * (1 + lucro atual/100).
Valor do produto = custo unitário de produção + despesas fixas e variáveis  rateadas para unidade do produto
1+ lucro atual/100 = Valor de venda / Valor do produto
lucro atual = (Valor de venda / Valor do produto - 1)*100'),
      ('produto', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      ('produto', 'ncm', 'NCM do produto (8 dígitos). Obrigatório para emitir o cupom fiscal.'),
      ('produto', 'cest', 'CEST do produto (7 dígitos), quando houver.'),
      ('produto', 'cfop', 'CFOP do produto no cupom. Vazio = o da empresa.'),
      ('produto', 'csosn', 'CSOSN do produto no cupom. Vazio = o da empresa.'),
      ('produto', 'origemfiscal', 'Origem da mercadoria no cupom: 0 = nacional; 1 a 8 conforme a nota do fornecedor.'),
      ('produto', 'tipo', 'F = fabricado (custo das receitas); R = revenda (custo do item comprado).'),
      ('produto', 'itemid', 'Item comprado que o produto de revenda vende (1 unidade de uso). Vazio no fabricado.'),
      -- produtoimagem
      ('produtoimagem', NULL, 'Imagens do produto. O arquivo fica no Supabase Storage, bucket produto-imagens; cada linha registra um arquivo.'),
      ('produtoimagem', 'produtoimagemid', 'Id do sistema para identificar uma imagem do produto.'),
      ('produtoimagem', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('produtoimagem', 'produtoid', 'Id do sistema para identificar um produto.'),
      ('produtoimagem', 'caminho', 'Caminho do arquivo no bucket produto-imagens: empresa<id>/produto<id>/<data>_<código>.<extensão>.'),
      ('produtoimagem', 'nomearquivo', 'Nome original do arquivo. Usado para dar nome ao download.'),
      ('produtoimagem', 'ordem', 'Posição da imagem na galeria do produto, em ordem crescente.'),
      ('produtoimagem', 'datacriacao', 'Data e hora do envio da imagem.'),
      -- produtoreceita
      ('produtoreceita', NULL, 'Cadastro das receitas para fazer um produto'),
      ('produtoreceita', 'produtoreceitaid', 'Id do sistema para identificar uma receita necessária para a produção do produto'),
      ('produtoreceita', 'produtoid', 'Id do sistema para identificar o produto'),
      ('produtoreceita', 'receitaid', 'Id do sistema para identificar a receita'),
      ('produtoreceita', 'quantidadereceita', 'Quantidade da receita usada para produzir a quantidade do produto informada em qtdProduzida.Produto.'),
      -- receita
      ('receita', NULL, 'Cadastro de receitas.
Receita é a confecção de um componente necessário para fazer um produto final.
A receita pode ser por exemplo:
- Receita para fazer o coque do macaron
- Receita para fazer a ganache de limão siciliano do macaron.
Portanto, a Receita é uma ficha técnica que define os ingredientes necessários e a suas quantidades para produzir a Receita'),
      ('receita', 'receitaid', 'Id do sistema para identificar uma receita'),
      ('receita', 'empresaid', 'Id do sistema para identificar a empresa'),
      ('receita', 'nome', 'Nome da receita'),
      ('receita', 'descricao', 'Descrição da receita'),
      ('receita', 'qtdreceita', 'Quantidade produzida na receita. Exemplo

- 80 Coques de macarons
- 5 tortas
- 200 grama de ganache de limão siciliano'),
      ('receita', 'custoreceita', 'Custo da receita - ingredientes + materiais'),
      ('receita', 'status', 'Status da receita
A - Ativo
I - Inativo'),
      ('receita', 'unidadeid', 'Id do sistema para identificar a unidade do rendimento da receita (g, unid...).'),
      ('receita', 'custototalingrediente', 'Custo total dos ingredientes da receita.'),
      ('receita', 'custototalmaterial', 'Custo total dos materiais de preparo da receita.'),
      ('receita', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      ('receita', 'virouitem', 'Indica se a receita virou um item, ou seja foi cadastrado na tabela de Itens.
Default = false'),
      -- statusencomenda
      ('statusencomenda', 'statusencomendaid', 'Id do sistema para identificar o status da encomenda.'),
      -- taxaadquirente
      ('taxaadquirente', NULL, 'Cadastro de taxas cobradas pelo adquirente por forma de pagamento'),
      ('taxaadquirente', 'taxaadquirenteid', 'Id do sistema para identificar a taxa cobrada pelo adquirente por forma de pagamento'),
      ('taxaadquirente', 'adquirenteid', 'Id para identificar a adquirente.'),
      ('taxaadquirente', 'formapagamentoid', 'Id para identificar a forma de pagamento'),
      ('taxaadquirente', 'diasmais', 'Quantidade de dias

- D+1 - pagamento no dia seguinte a data da venda
- D+30 - pagamento 30 dias após a data da venda
- etc..'),
      ('taxaadquirente', 'taxa', 'Taxa cobrada pela adquirente para a forma de pagamento'),
      -- tipoendereco
      ('tipoendereco', NULL, 'Cadastro de tipos de endereço do cliente: Residencial, Comercial, De Parente, De Amigo, etc.'),
      ('tipoendereco', 'tipoenderecoid', 'Id do sistema para identificar o tipo de endereço do cliente para entrega de pedidos.'),
      ('tipoendereco', 'nome', 'Nome do tipo de endereço: Residencial, Comercial, De Parente, etc...'),
      ('tipoendereco', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('tipoendereco', 'status', 'Status do tipo de endereço. A - ativo I - inativo'),
      -- tipoitem
      ('tipoitem', NULL, 'Tabela interna de tipos de itens.

ID = 1 - Ingrediente
ID = 2 - Embalagens
ID = 3 - Material de preparo (como saco de confeiteiro)
ID = 4 - Material de limpeza
ID = 5 - Item de revenda (refrigerantes, vinhos, etc...)'),
      ('tipoitem', 'tipoitemid', 'Id do sistema para identificar o tipo de item: 1 - Ingrediente; 2 - Embalagens; 3 - Material de preparo; 4 - Material de limpeza; 5 - Revenda'),
      ('tipoitem', 'nome', 'Nome do tipo de item.'),
      ('tipoitem', 'nome_norm', 'Nome normalizado (minúsculas, sem espaços sobrando). Calculado pelo banco para impedir nomes repetidos.'),
      -- totaldespesas
      ('totaldespesas', NULL, 'Tabela que registra o total das despesas fixas e variáveis.'),
      ('totaldespesas', 'totaldespesasid', 'Id do sistema para identificar um total de despesas fixas e variáveis.'),
      ('totaldespesas', 'empresaid', 'Id do sistema para identificar a empresa.'),
      ('totaldespesas', 'totaldespesafixa', 'Total de despesas fixas mensais.'),
      ('totaldespesas', 'totaldespesavariavel', 'Total de despesas variáveis mensais.'),
      -- uf
      ('uf', NULL, 'Tabela interna de Unidade da Federação'),
      ('uf', 'ufid', 'Id do sistema para identificar uma UF'),
      ('uf', 'sigla', 'Sigla de UF'),
      ('uf', 'nome', 'Nome da UF'),
      -- unidade
      ('unidade', NULL, 'Tabela interna de cadastro de unidade do item

Kg
g
Litro
Ml
Quantidade
Sacos
Caixa'),
      ('unidade', 'unidadeid', 'Id do sistema para identificar a unidade do item.'),
      ('unidade', 'unidade', 'Unidade do ingrediente

Kg
G
Litro
Mililitro
Quantidade
Garrafa
Caixa'),
      ('unidade', 'unidade_norm', 'Unidade normalizada (minúsculas, sem espaços sobrando). Calculada pelo banco para impedir repetição.'),
      ('unidade', 'grupo', 'M = massa, V = volume, C = comprimento; nulo = contagem (só converte para ela mesma)'),
      ('unidade', 'fatorbase', 'Quanto 1 desta unidade vale na unidade base do grupo (g, ml, cm). Ex.: kg = 1000'),
      -- usuario
      ('usuario', NULL, 'Cadastro de usuários do sistema'),
      ('usuario', 'usuarioid', 'Id do sistema para identificar o usuário'),
      ('usuario', 'empresaid', 'Id do sistema para identificar a empresa do usuário.'),
      ('usuario', 'nome', 'Nome do usuário'),
      ('usuario', 'sobrenome', 'Sobrenome do usuário'),
      ('usuario', 'email', 'Email do usuário'),
      ('usuario', 'status', 'Status do usuário
A - Ativo
I - Inativo'),
      ('usuario', 'dataprimeiroacesso', 'Data e hora em que o usuário trocou a senha inicial. Vazia = o sistema obriga a trocar a senha no próximo acesso.'),
      ('usuario', 'tipousuario', 'Tipo do usuário, definido pelo perfil: A - Administrador da plataforma; E - Administrador da empresa; U - Usuário da empresa'),
      ('usuario', 'authid', 'Conta do usuário no Supabase Auth (login). A senha fica só lá, criptografada.'),
      ('usuario', 'perfilid', 'Perfil de acesso do usuário (funções que ele enxerga).'),
      -- vendadireta
      ('vendadireta', NULL, 'Registra as vendas diretas realizadas.
São vendas feitos diretamente para os clientes pela empresa via Whatsapp,  Delivery ou e-commerce
As vendas devem ser sempre de kits, pois esta venda deve englobar além dos produtos as embalagens, taxa de delivery e impostos.'),
      ('vendadireta', 'vendadiretaid', 'Id do sistema para identificar uma venda direta'),
      ('vendadireta', 'empresaid', 'Id para identificar a empresa'),
      ('vendadireta', 'tipo', 'Indica o tipo de venda efetivada.

W - venda feita diretamente para o cliente no balcão ou via whatsapp
D - venda feito via delivery'),
      ('vendadireta', 'datavenda', 'Data da venda.
No caso da venda ser de encomenda esta data é a data de aprovação do orçamento como o pagamento de sinal
Caso contrário é a data em que a venda foi realizada.'),
      ('vendadireta', 'valortotal', 'Valor total da venda.'),
      -- vendadiretakit
      ('vendadiretakit', NULL, 'Registra as vendas diretas dos kit'),
      ('vendadiretakit', 'vendadiretakitid', 'Id do sistema para identificar uma venda direta de kit'),
      ('vendadiretakit', 'vendadiretaid', 'Id do sistema para identificar a venda direta.'),
      ('vendadiretakit', 'kitid', 'Id do sistema para identificar o kit vendido'),
      ('vendadiretakit', 'quantidade', 'Quantidade de kits vendidos')
    ) AS d(tabela, campo, descricao)
  LOOP
    v_oid := to_regclass('public.' || quote_ident(r.tabela));
    CONTINUE WHEN v_oid IS NULL;

    IF r.campo IS NULL THEN
      IF COALESCE(btrim(obj_description(v_oid, 'pg_class')), '') = '' THEN
        EXECUTE format('COMMENT ON TABLE public.%I IS %L', r.tabela, r.descricao);
      END IF;
    ELSE
      v_num := NULL;
      SELECT a.attnum INTO v_num
        FROM pg_attribute a
       WHERE a.attrelid = v_oid AND a.attname = r.campo
         AND a.attnum > 0 AND NOT a.attisdropped;
      CONTINUE WHEN v_num IS NULL;

      IF COALESCE(btrim(col_description(v_oid, v_num)), '') = '' THEN
        EXECUTE format('COMMENT ON COLUMN public.%I.%I IS %L', r.tabela, r.campo, r.descricao);
      END IF;
    END IF;
  END LOOP;
END
$descricoes$;

-- Conferência: totais e o que ainda ficou sem descrição.
WITH t AS (
  SELECT c.oid, c.relname::text AS nome,
         COALESCE(btrim(obj_description(c.oid, 'pg_class')), '') = '' AS vazia
    FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
), f AS (
  SELECT t.nome || '.' || a.attname::text AS nome,
         COALESCE(btrim(col_description(t.oid, a.attnum)), '') = '' AS vazia
    FROM t JOIN pg_attribute a ON a.attrelid = t.oid
   WHERE a.attnum > 0 AND NOT a.attisdropped
)
SELECT (SELECT count(*) FROM t)              AS tabelas,
       (SELECT count(*) FROM t WHERE vazia)  AS tabelas_sem_descricao,
       (SELECT count(*) FROM f)              AS campos,
       (SELECT count(*) FROM f WHERE vazia)  AS campos_sem_descricao,
       (SELECT string_agg(x.nome, ', ' ORDER BY x.nome)
          FROM (SELECT nome FROM t WHERE vazia
                UNION ALL
                SELECT nome FROM f WHERE vazia) x) AS faltando;
