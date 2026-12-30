/// Tamanho máximo das colunas `varchar` do banco (Supabase), por tabela.
///
/// Os formulários usam estes valores para limitar a digitação e mostrar o
/// contador (ex.: 7/10), evitando o erro "value too long for type character
/// varying(n)" ao salvar.
///
/// Espelha o schema; ao criar/alterar uma coluna varchar no Supabase,
/// atualize aqui. Consulta para conferir:
///   select table_name, column_name, character_maximum_length
///   from information_schema.columns
///   where table_schema = 'public' and data_type = 'character varying'
///     and character_maximum_length is not null
///   order by table_name, column_name;
const Map<String, Map<String, int>> dbColumnMaxLengths = {
  'adquirente': {'nome': 12},
  'categoria': {'nome': 50},
  'classificacaokit': {'nome': 25},
  'cliente': {
    'cel': 12,
    'cnpj': 25,
    'cpf': 15,
    'email': 50,
    'nome': 50,
  },
  'clienteendereco': {
    'bairro': 50,
    'cep': 10,
    'cidade': 50,
    'complemento': 30,
    'latitude': 50,
    'logradouro': 60,
    'longitude': 50,
    'nomecontato': 30,
    'numero': 20,
  },
  'cartaopagamento': {'bandeira': 20, 'emissor': 50, 'finalcartao': 4},
  'compra': {'numeronf': 35},
  'embalagemcompra': {'descricao': 100, 'codigobarras': 20, 'codigofornecedor': 40},
  'delivery': {'nome': 12},
  'despesafixa': {'nome': 30},
  'empresa': {
    'bairro': 60,
    'celular': 20,
    'cidade': 50,
    'complemento': 60,
    'cnpj': 25,
    'cpf': 15,
    'email': 50,
    'endereco': 70,
    'nomefantasia': 30,
    'numero': 20,
    'razaosocial': 70,
  },
  'entregarapida': {'nome': 20},
  'fornecedor': {
    'bairro': 60,
    'cidade': 50,
    'cnpj': 30,
    'complemento': 60,
    'cpf': 15,
    'endereco': 70,
    'nomefantasia': 30,
    'numero': 20,
    'razaosocial': 50,
    'urlfornecedor': 100,
  },
  'item': {'nome': 60, 'obs': 500},
  'kit': {'descricao': 500, 'ncm': 8, 'nome': 50},
  'marca': {'nome': 30},
  'pedido': {'observacao': 500},
  'produto': {'cest': 7, 'cfop': 4, 'codigo': 10, 'csosn': 3, 'descricao': 500, 'ncm': 8, 'nome': 50},
  'receita': {'descricao': 500, 'nome': 60},
  'encomenda': {
    'bairro': 50,
    'cep': 10,
    'cidade': 50,
    'complemento': 30,
    'latitude': 50,
    'localevento': 150,
    'logradouro': 60,
    'longitude': 50,
    'nomeevento': 60,
    'numero': 20,
    'observacaolocal': 500,
  },
  'pedidoadicional': {'descricao': 100},
  'pedidopagamento': {'observacao': 200},
  'pedidokit': {'personalizacao': 500},
  'pedidoproduto': {'personalizacao': 500},
  'localestoque': {'nome': 40},
  'tipoencomenda': {'nome': 40},
  'tipoendereco': {'nome': 20},
  'tipoitem': {'nome': 30},
  'uf': {'nome': 50},
  'unidade': {'unidade': 10},
  'usuario': {'email': 40, 'nome': 25, 'sobrenome': 30},
};

/// Limite da coluna [column] da tabela [table], ou null se não houver.
int? dbColumnMaxLength(String table, String column) => dbColumnMaxLengths[table]?[column.toLowerCase()];
