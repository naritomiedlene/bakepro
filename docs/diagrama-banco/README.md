# Diagrama do banco de dados

Estrutura do banco em 26/12/2026: 57 tabelas. Arquivo gerado por `gerar_diagramas.py`; não edite à mão.

- [diagrama-banco.pdf](diagrama-banco.pdf): todos os diagramas, um por página
- [0-visao-geral.svg](0-visao-geral.svg): todas as tabelas, só com os nomes
- [1-cadastros.svg](1-cadastros.svg): Cadastros, itens, receitas e produtos
- [2-compras.svg](2-compras.svg): Compras, embalagens e custo dos itens
- [3-kits.svg](3-kits.svg): Kits, preços de venda e aplicativos de delivery
- [4-pedidos.svg](4-pedidos.svg): Clientes, pedidos e entregas
- [5-fiscal.svg](5-fiscal.svg): Cupom fiscal (NFC-e)
- [6-despesas.svg](6-despesas.svg): Despesas, impostos e taxas
- [7-estoque.svg](7-estoque.svg): Estoque, lotes e venda direta

## Como atualizar

1. Rode `sql/diagrama_estrutura_banco.sql` no SQL Editor do Supabase e use Export > Download CSV.
2. Na raiz do projeto: `python docs/diagrama-banco/gerar_diagramas.py "caminho do CSV"`.
3. Se houver tabela nova, o script avisa: inclua-a em `AREAS` e `GERAL`, no começo do script.

## Tabelas

| Tabela | Diagrama | Descrição (comentário no banco) |
|---|---|---|
| `adquirente` | 6-despesas |  |
| `cartaopagamento` | 2-compras | Cadastro de cartões de crédito e débito para pagamentos realizados pela empresa |
| `categoria` | 1-cadastros |  |
| `classificacaokit` | 3-kits |  |
| `cliente` | 4-pedidos | Cadastro de clientes da empresa |
| `clienteendereco` | 4-pedidos | Os endereços de entrega que um cliente pode ter: Endereço da casa, Endereço do trabalho, Endereço dos avós, etc. |
| `compra` | 2-compras |  |
| `compraitem` | 2-compras |  |
| `configuracao` | 1-cadastros |  |
| `delivery` | 3-kits |  |
| `despesafixa` | 6-despesas |  |
| `despesavariavel` | 6-despesas |  |
| `embalagemcompra` | 2-compras | Formas de comprar um item: fornecedor, marca e tamanho da embalagem, convertidos para a unidade de uso do item |
| `embalagemdescricao` | 2-compras |  |
| `empresa` | 1-cadastros |  |
| `empresadelivery` | 3-kits |  |
| `empresafiscal` | 5-fiscal | Configuração do cupom fiscal (NFC-e) da empresa, emitido pela Focus NFe. |
| `empresasetup` | 6-despesas |  |
| `entregarapida` | 4-pedidos | Cadastro de empresas de entregas rápidas- Lalamove |
| `estoque` | 7-estoque |  |
| `estoquelote` | 7-estoque |  |
| `estoqueprod` | 7-estoque |  |
| `fornecedor` | 2-compras |  |
| `ingrediente` | 1-cadastros |  |
| `item` | 1-cadastros |  |
| `itemapelido` | 2-compras |  |
| `itemcustohistorico` | 2-compras |  |
| `itemimagem` | 1-cadastros | Imagens do item (arquivo no Storage, bucket item-imagens) |
| `kit` | 3-kits |  |
| `kitembalagem` | 3-kits |  |
| `kitimagem` | 3-kits |  |
| `kitpreco` | 3-kits |  |
| `kitproduto` | 3-kits |  |
| `loteprod` | 7-estoque |  |
| `marca` | 1-cadastros |  |
| `material` | 1-cadastros |  |
| `notafiscal` | 5-fiscal | Cupons fiscais (NFC-e) emitidos pela Focus NFe, um por tentativa de emissão do pedido. |
| `pagamentoparcelado` | 2-compras | Pagamentos das compras no cartão: parcelas/faturas do crédito e o débito |
| `parcela` | 6-despesas |  |
| `pedido` | 4-pedidos | Registro de pedidos. Tipos: E - Encomenda de cliente; D - Pedido feito via Delivery; B - Pedido feito no balcão via Whatsapp |
| `pedidocomprovante` | 4-pedidos | Comprovantes de pagamento do pedido (arquivo no Storage, bucket privado pedido-comprovantes) |
| `pedidofoto` | 4-pedidos | Custos, taxas e despesas usados no lucro do pedido, como estavam quando ele foi pago. |
| `pedidokit` | 4-pedidos | Registra os kits que devem ser produzidos para atender o pedido. |
| `produto` | 1-cadastros |  |
| `produtoimagem` | 1-cadastros |  |
| `produtoreceita` | 1-cadastros |  |
| `receita` | 1-cadastros |  |
| `statusencomenda` | 7-estoque |  |
| `taxaadquirente` | 6-despesas |  |
| `tipoendereco` | 4-pedidos | Cadastro de tipos de endereço do cliente: Residencial, Comercial, De Parente, De Amigo, etc. |
| `tipoitem` | 1-cadastros |  |
| `totaldespesas` | 6-despesas |  |
| `uf` | 1-cadastros |  |
| `unidade` | 1-cadastros |  |
| `usuario` | 1-cadastros |  |
| `vendadireta` | 7-estoque |  |
| `vendadiretakit` | 7-estoque |  |
