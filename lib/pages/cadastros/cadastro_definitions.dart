import 'package:flutter/material.dart';

enum CadastroFieldType { text, number, option }

class CadastroOption {
  const CadastroOption({required this.value, required this.label});
  final String value;
  final String label;
}

/// Canais de venda do kit (`kit.canalvenda`).
const String kitCanalVendaTodos = 'T';
const String kitCanalVendaDelivery = 'D';
const List<CadastroOption> kitCanaisVenda = [
  CadastroOption(value: kitCanalVendaTodos, label: 'Todos os canais'),
  CadastroOption(value: kitCanalVendaDelivery, label: 'Somente delivery'),
];

/// Origem da mercadoria no cupom fiscal (`produto.origemfiscal`).
const List<CadastroOption> produtoOrigensFiscais = [
  CadastroOption(value: '0', label: '0 - Nacional'),
  CadastroOption(value: '1', label: '1 - Importação direta'),
  CadastroOption(value: '2', label: '2 - Importada por terceiros'),
  CadastroOption(value: '3', label: '3 - Nacional, 40 a 70% import.'),
  CadastroOption(value: '4', label: '4 - Nacional, processo básico'),
  CadastroOption(value: '5', label: '5 - Nacional, até 40% import.'),
  CadastroOption(value: '6', label: '6 - Direta, sem similar'),
  CadastroOption(value: '7', label: '7 - Terceiros, sem similar'),
  CadastroOption(value: '8', label: '8 - Nacional, + de 70% import.'),
];

/// O kit é vendido só no delivery (sem Site/balcão)?
bool kitSomenteDelivery(Map<String, dynamic>? kit) => (kit?['canalvenda'] ?? '').toString().trim().toUpperCase() == kitCanalVendaDelivery;

/// Formas de pagamento da compra (`compra.formapagamento`).
const List<CadastroOption> compraFormasPagamento = [
  CadastroOption(value: '1', label: 'PIX'),
  CadastroOption(value: '2', label: 'Cartão de débito'),
  CadastroOption(value: '3', label: 'Cartão de crédito'),
  CadastroOption(value: '4', label: 'Dinheiro'),
];

/// Nome da forma de pagamento da compra; null se vazia/desconhecida.
String? compraFormaPagamentoNome(Object? codigo) {
  final c = codigo?.toString().trim();
  for (final o in compraFormasPagamento) {
    if (o.value == c) return o.label;
  }
  return null;
}

/// Tipo de cartão exigido pela forma de pagamento: 'D' (débito), 'C' (crédito)
/// ou null (PIX/Dinheiro não usam cartão).
String? compraTipoCartaoDaForma(Object? codigo) => switch (codigo?.toString().trim()) {
      '2' => 'D',
      '3' => 'C',
      _ => null,
    };

/// Cartão em uma linha: "Visa •••• 1234 · Itaú".
String cartaoPagamentoRotulo(Map<String, dynamic> row) {
  final bandeira = (row['bandeira'] ?? '').toString().trim();
  final fim = (row['finalcartao'] ?? '').toString().trim();
  final emissor = (row['emissor'] ?? '').toString().trim();
  final partes = <String>[
    [if (bandeira.isNotEmpty) bandeira, if (fim.isNotEmpty) '•••• $fim'].join(' '),
    if (emissor.isNotEmpty) emissor,
  ].where((s) => s.isNotEmpty);
  return partes.join(' · ');
}

class CadastroForeignKey {
  const CadastroForeignKey({
    required this.table,
    required this.idColumn,
    required this.labelColumn,
    this.scopedByEmpresa = true,
  });

  final String table;
  final String idColumn;
  final String labelColumn;
  final bool scopedByEmpresa;
}

class CadastroField {
  const CadastroField({
    required this.column,
    required this.label,
    required this.type,
    this.required = false,
    this.fk,
    this.options,
    this.maxLength,
  });

  final String column;
  final String label;
  final CadastroFieldType type;
  final bool required;
  final CadastroForeignKey? fk;
  final List<CadastroOption>? options;

  /// Limite de caracteres. Se null, o formulário usa o tamanho da coluna em
  /// `db_column_lengths.dart`. Mostra o contador e não deixa digitar além disso.
  final int? maxLength;
}

class CadastroDefinition {
  const CadastroDefinition({
    required this.keyName,
    required this.title,
    required this.table,
    required this.idColumn,
    required this.displayColumns,
    required this.fields,
    required this.scopedByEmpresa,
    this.createdAtColumn,
    this.updatedAtColumn,
    this.visibleInMenu = true,
    this.pinnedColumn,
  });

  /// Campo que identifica o registro (ex.: nome). No formulário ele fica fixo
  /// no topo, fora da rolagem, para o usuário sempre ver o que está editando.
  /// Se null, usa a primeira coluna de `displayColumns` quando ela é um campo
  /// de texto do formulário; caso contrário, nada fica fixo.
  final String? pinnedColumn;

  CadastroField? get pinnedField {
    final column = pinnedColumn ?? (displayColumns.isEmpty ? null : displayColumns.first);
    for (final f in fields) {
      if (f.column != column) continue;
      if (pinnedColumn != null || f.type == CadastroFieldType.text) return f;
    }
    return null;
  }

  final String keyName;
  final String title;
  final String table;
  final String idColumn;
  final List<String> displayColumns;
  final List<CadastroField> fields;
  final bool scopedByEmpresa;
  final String? createdAtColumn;
  final String? updatedAtColumn;
  final bool visibleInMenu;
}

class Cadastros {
  // IMPORTANT:
  // Do NOT keep these definitions as a const list.
  // In Flutter, changes inside const graphs may not reflect with hot reload
  // (e.g. switching a field from optional to required), which can cause the
  // running app to keep old validation rules until a hot restart.
  // Using a runtime-initialized list makes hot reload consistently reflect
  // schema/validation tweaks.
  /// IMPORTANT:
  /// Keep this as a getter (not a `static final` field).
  ///
  /// Reason: during hot reload, Dart does NOT re-run static field initializers.
  /// If we keep the definitions in a `static final`, the running app may keep an
  /// old in-memory version of the schema (e.g. a field that was changed from
  /// optional -> required), and validation will be wrong until a hot restart.
  ///
  /// With a getter, the list is rebuilt whenever accessed, so hot reload picks
  /// up schema/validation tweaks immediately.
  static List<CadastroDefinition> get all => [
    CadastroDefinition(
      keyName: 'empresa',
      title: 'Empresa',
      table: 'empresa',
      idColumn: 'empresaid',
      // Empresa é a entidade raiz; não deve ser automaticamente filtrada por empresa.
      // O filtro (quando necessário) é aplicado na lista conforme o perfil do usuário.
      scopedByEmpresa: false,
      displayColumns: ['nomefantasia', 'razaosocial', 'cnpj', 'cpf', 'status'],
      fields: [
        CadastroField(
          column: 'tipodocumento',
          label: 'Tipo de Pessoa',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'J', label: 'Jurídica'),
            CadastroOption(value: 'F', label: 'Física'),
          ],
        ),
        CadastroField(column: 'nomefantasia', label: 'Nome fantasia', type: CadastroFieldType.text, required: true),
        // Razão social pode ser nula no BD.
        CadastroField(column: 'razaosocial', label: 'Razão social', type: CadastroFieldType.text, required: false),
        // Obrigatoriedade de CNPJ/CPF é condicional (controlada no formulário):
        // - tipodocumento = 'J' => CNPJ obrigatório
        // - tipodocumento = 'F' => CPF obrigatório
        CadastroField(column: 'cnpj', label: 'CNPJ', type: CadastroFieldType.text),
        CadastroField(column: 'cpf', label: 'CPF', type: CadastroFieldType.text),
        // char(8), só dígitos (check no BD). Máscara 00000-000 e busca automática
        // do endereço (ViaCEP/BrasilAPI) no formulário.
        // CEP, número e bairro obrigatórios: o endereço da empresa é o ponto de
        // partida do raio de entrega (localizado no mapa ao salvar).
        CadastroField(column: 'cep', label: 'CEP', type: CadastroFieldType.text, required: true),
        // NOT NULL no BD
        CadastroField(column: 'endereco', label: 'Endereço', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'numero', label: 'Número', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'complemento', label: 'Complemento', type: CadastroFieldType.text),
        CadastroField(column: 'bairro', label: 'Bairro', type: CadastroFieldType.text, required: true),
        // NOT NULL no BD
        CadastroField(column: 'cidade', label: 'Cidade', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'ufid',
          label: 'UF',
          type: CadastroFieldType.number,
          // NOT NULL no BD
          required: true,
          fk: CadastroForeignKey(table: 'uf', idColumn: 'ufid', labelColumn: 'sigla', scopedByEmpresa: false),
        ),
        CadastroField(column: 'email', label: 'Email', type: CadastroFieldType.text),
        // Postgres folds unquoted identifiers to lowercase; the column in Supabase is `dddcelular`.
        CadastroField(column: 'dddcelular', label: 'DDD', type: CadastroFieldType.text),
        CadastroField(column: 'celular', label: 'Número', type: CadastroFieldType.text),
        CadastroField(column: 'status', label: 'Status (A/I)', type: CadastroFieldType.text, required: true),
      ],
    ),

    // Compras
    CadastroDefinition(
      keyName: 'fornecedor',
      title: 'Fornecedor',
      table: 'fornecedor',
      idColumn: 'fornecedorid',
      scopedByEmpresa: true,
      // Aparece no menu de Cadastros básicos.
      displayColumns: ['nomefantasia', 'razaosocial', 'cnpj', 'cpf', 'status'],
      fields: [
        CadastroField(
          column: 'tipodocumento',
          label: 'Tipo de pessoa',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'J', label: 'Jurídica'),
            CadastroOption(value: 'F', label: 'Física'),
          ],
        ),
        CadastroField(column: 'nomefantasia', label: 'Nome fantasia', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'razaosocial', label: 'Razão social', type: CadastroFieldType.text, required: true),
        // Obrigatoriedade de CNPJ/CPF é condicional (controlada no formulário):
        // - tipodocumento = 'J' => CNPJ obrigatório
        // - tipodocumento = 'F' => CPF obrigatório
        CadastroField(column: 'cnpj', label: 'CNPJ', type: CadastroFieldType.text),
        CadastroField(column: 'cpf', label: 'CPF', type: CadastroFieldType.text),
        // Endereço (todo opcional). CEP char(8) só dígitos, com busca automática
        // (ViaCEP/BrasilAPI) no formulário, como na Empresa.
        CadastroField(column: 'cep', label: 'CEP', type: CadastroFieldType.text),
        CadastroField(column: 'endereco', label: 'Endereço', type: CadastroFieldType.text),
        CadastroField(column: 'numero', label: 'Número', type: CadastroFieldType.text),
        CadastroField(column: 'complemento', label: 'Complemento', type: CadastroFieldType.text),
        CadastroField(column: 'bairro', label: 'Bairro', type: CadastroFieldType.text),
        CadastroField(column: 'cidade', label: 'Cidade', type: CadastroFieldType.text),
        CadastroField(
          column: 'ufid',
          label: 'UF',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'uf', idColumn: 'ufid', labelColumn: 'sigla', scopedByEmpresa: false),
        ),
        // Site do fornecedor (opcional); a coluna no banco é `urlfornecedor`.
        CadastroField(column: 'urlfornecedor', label: 'Site', type: CadastroFieldType.text),
        // Na criação o status é forçado para 'A' e oculto; na edição é exibido.
        CadastroField(column: 'status', label: 'Status (A/I)', type: CadastroFieldType.text, required: true),
      ],
    ),

    CadastroDefinition(
      keyName: 'compra',
      title: 'Compra',
      table: 'compra',
      idColumn: 'compraid',
      scopedByEmpresa: true,
      // Este cadastro aparece no menu de Compras (não no menu de Cadastros).
      visibleInMenu: false,
      displayColumns: ['datacompra', 'fornecedorid', 'valorcompra'],
      fields: [
        CadastroField(
          column: 'fornecedorid',
          label: 'Fornecedor',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'fornecedor', idColumn: 'fornecedorid', labelColumn: 'nomefantasia', scopedByEmpresa: true),
        ),
        CadastroField(column: 'numeronf', label: 'Nota Fiscal', type: CadastroFieldType.text, required: true),
        // UI usa máscara dd/MM/aaaa; o formulário converte para ISO (yyyy-MM-dd) ao salvar.
        CadastroField(column: 'datacompra', label: 'Data da compra', type: CadastroFieldType.text, required: true),
        // UI usa máscara 99.999,99 (pt-BR)
        CadastroField(column: 'valorcompra', label: 'Valor da compra', type: CadastroFieldType.number, required: true),
        // Pagamento. Regras no formulário (generic_cadastro_form_sheet.dart):
        // - Cartão só aparece (e é obrigatório) em Débito/Crédito, filtrado pelo tipo do cartão;
        // - Parcelas e valor da parcela só aparecem no Crédito; nas demais formas é 1x;
        // - Valor da parcela = valor da compra / parcelas (calculado, não editável).
        CadastroField(
          column: 'formapagamento',
          label: 'Forma de pagamento',
          type: CadastroFieldType.option,
          required: true,
          options: compraFormasPagamento,
        ),
        CadastroField(
          column: 'cartaopagamentoid',
          label: 'Cartão',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'cartaopagamento', idColumn: 'cartaopagamentoid', labelColumn: 'emissor', scopedByEmpresa: true),
        ),
        CadastroField(column: 'qtdparcelas', label: 'Parcelas', type: CadastroFieldType.number),
        CadastroField(column: 'valorparcela', label: 'Valor da parcela', type: CadastroFieldType.number),
        // dd/MM/aaaa na tela; ISO no banco. Data da 1ª parcela (ou da única).
        CadastroField(column: 'datapagamento', label: 'Data do pagamento', type: CadastroFieldType.text, required: true),
      ],
    ),

    // Cartões de crédito/débito usados para pagar as compras da empresa.
    // Guarda só os 4 últimos dígitos (o número completo não é guardado).
    CadastroDefinition(
      keyName: 'cartaopagamento',
      title: 'Cartão de Pagamento',
      table: 'cartaopagamento',
      idColumn: 'cartaopagamentoid',
      scopedByEmpresa: true,
      displayColumns: ['emissor', 'bandeira', 'finalcartao', 'tipo', 'status'],
      fields: [
        CadastroField(column: 'emissor', label: 'Emissor (banco)', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'tipo',
          label: 'Tipo',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'C', label: 'Crédito'),
            CadastroOption(value: 'D', label: 'Débito'),
          ],
        ),
        CadastroField(column: 'bandeira', label: 'Bandeira', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'finalcartao', label: 'Últimos 4 dígitos', type: CadastroFieldType.text, required: true),
        // Só para crédito (o formulário esconde no débito). Usados para sugerir a
        // data da 1ª fatura na compra.
        CadastroField(column: 'diafechamento', label: 'Dia do fechamento da fatura', type: CadastroFieldType.number),
        CadastroField(column: 'diafatura', label: 'Dia do vencimento da fatura', type: CadastroFieldType.number),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    CadastroDefinition(
      keyName: 'compraitem',
      title: 'Item da Compra',
      table: 'compraitem',
      idColumn: 'compraitemid',
      scopedByEmpresa: true,
      visibleInMenu: false,
      displayColumns: ['itemid', 'quantidade', 'valorunitario', 'datavalidade'],
      fields: [
        CadastroField(
          column: 'compraid',
          label: 'Compra',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'compra', idColumn: 'compraid', labelColumn: 'compraid', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'itemid',
          label: 'Item',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'quantidade', label: 'Quantidade', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'valorunitario', label: 'Valor unitário', type: CadastroFieldType.number, required: true),
        // UI usa máscara dd/MM/aaaa; o formulário converte para ISO (yyyy-MM-dd) ao salvar.
        CadastroField(column: 'datavalidade', label: 'Data de validade', type: CadastroFieldType.text),
      ],
    ),
    CadastroDefinition(
      keyName: 'usuario',
      title: 'Usuário',
      table: 'usuario',
      idColumn: 'usuarioid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'sobrenome', 'email', 'status'],
      fields: [
        CadastroField(
          column: 'empresaid',
          label: 'Empresa',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'empresa', idColumn: 'empresaid', labelColumn: 'nomefantasia', scopedByEmpresa: false),
        ),
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'sobrenome', label: 'Sobrenome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'email', label: 'Email', type: CadastroFieldType.text, required: true),
        // Não é coluna da tabela: a senha vai para o Supabase Auth (Edge Function
        // usuarios-admin). Obrigatória no cadastro; na edição, preencher = alterar.
        CadastroField(column: 'senha', label: 'Senha', type: CadastroFieldType.text, required: true, maxLength: 72),
        // Só enquanto o banco não tem perfil de acesso (sql/controle_acesso.sql);
        // depois o tipo é definido pelo perfil (gatilho) e o campo não aparece.
        CadastroField(column: 'tipousuario', label: 'Tipo de usuário', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'perfilid',
          label: 'Perfil de acesso',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'perfil', idColumn: 'perfilid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'status', label: 'Status (A/I)', type: CadastroFieldType.text, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'marca',
      title: 'Marca',
      table: 'marca',
      idColumn: 'marcaid',
      scopedByEmpresa: true,
      displayColumns: ['nome'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'tipoitem',
      title: 'Tipo de Item',
      table: 'tipoitem',
      idColumn: 'tipoitemid',
      // Tabela interna (sem filtro por empresa).
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['nome'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'unidade',
      title: 'Unidade',
      table: 'unidade',
      idColumn: 'unidadeid',
      // Tabela interna (sem filtro por empresa).
      scopedByEmpresa: false,
      // Exposto no menu de Cadastros para permitir manutenção das unidades.
      visibleInMenu: true,
      displayColumns: ['unidade', 'grupo', 'fatorbase'],
      fields: [
        CadastroField(column: 'unidade', label: 'Unidade', type: CadastroFieldType.text, required: true),
        // Grupo e fator em relação à base do grupo (g, ml, cm): o app calcula o
        // fator de conversão entre unidades do mesmo grupo (kg -> g = 1000).
        // Sem grupo = unidade de contagem (unid, caixa...). Ver sql/compras_8.
        CadastroField(
          column: 'grupo',
          label: 'Grupo',
          type: CadastroFieldType.option,
          options: [
            CadastroOption(value: 'M', label: 'Massa (base g)'),
            CadastroOption(value: 'V', label: 'Volume (base ml)'),
            CadastroOption(value: 'C', label: 'Comprimento (base cm)'),
          ],
        ),
        CadastroField(column: 'fatorbase', label: 'Vale quanto na base do grupo (ex.: kg = 1000)', type: CadastroFieldType.number),
      ],
    ),
    CadastroDefinition(
      keyName: 'uf',
      title: 'UF',
      table: 'uf',
      idColumn: 'ufid',
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['sigla'],
      fields: [
        CadastroField(column: 'sigla', label: 'Sigla', type: CadastroFieldType.text, required: true),
        // NOT NULL no BD
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
      ],
    ),

    CadastroDefinition(
      keyName: 'delivery',
      title: 'Delivery',
      table: 'delivery',
      idColumn: 'deliveryid',
      scopedByEmpresa: false,
      visibleInMenu: true,
      displayColumns: ['nome', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    // Vincula qual serviço de delivery uma empresa utiliza.
    // OBS: o acesso a este cadastro é restrito no router/menu (somente tipo 'A').
    CadastroDefinition(
      keyName: 'empresadelivery',
      title: 'Delivery da Empresa',
      table: 'empresadelivery',
      idColumn: 'empresadeliveryid',
      // Este cadastro deve permitir ver/configurar associações de múltiplas empresas.
      // Então não aplicamos filtro automático por empresa.
      scopedByEmpresa: false,
      visibleInMenu: true,
      displayColumns: ['empresaid', 'deliveryid', 'taxadelivery', 'status'],
      fields: [
        CadastroField(
          column: 'empresaid',
          label: 'Empresa',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'empresa', idColumn: 'empresaid', labelColumn: 'nomefantasia', scopedByEmpresa: false),
        ),
        CadastroField(
          column: 'deliveryid',
          label: 'Delivery',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'delivery', idColumn: 'deliveryid', labelColumn: 'nome', scopedByEmpresa: false),
        ),
        CadastroField(
          column: 'taxadelivery',
          // Taxa total do app: comissão + taxa de pagamento online. É a única
          // taxa do canal no preço de delivery (a de PIX/cartão da loja fica só no site).
          label: 'Taxa total do app (%)',
          type: CadastroFieldType.number,
          required: true,
        ),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),
    // Empresas de entrega rápida chamadas por API (motoboy/carro), ex.: Lalamove.
    // Usadas no pedido em "Entregador de app" (pedido.entregarapidaid).
    // OBS: acesso no router/menu somente para administradores (A/E).
    CadastroDefinition(
      keyName: 'entregarapida',
      title: 'Entrega Rápida',
      table: 'entregarapida',
      idColumn: 'entregarapidaid',
      scopedByEmpresa: true,
      visibleInMenu: true,
      displayColumns: ['nome', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),
    // Imposto e taxas por empresa (tabela `empresasetup`, um registro por empresa).
    // OBS: acesso no router/menu para tipos A e E; tipo E só vê/edita a própria empresa.
    CadastroDefinition(
      keyName: 'empresataxas',
      title: 'Imposto e taxas da empresa',
      table: 'empresasetup',
      idColumn: 'empresasetupid',
      // Admin geral (A) gerencia várias empresas; o filtro por empresa para tipo E é aplicado na lista.
      scopedByEmpresa: false,
      visibleInMenu: true,
      displayColumns: ['empresaid', 'imposto', 'taxaadm', 'taxamotoboy', 'taxapix', 'taxacartaocredito'],
      fields: [
        CadastroField(
          column: 'empresaid',
          label: 'Empresa',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'empresa', idColumn: 'empresaid', labelColumn: 'nomefantasia', scopedByEmpresa: false),
        ),
        CadastroField(column: 'imposto', label: 'Imposto de renda (%)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'taxaadm', label: 'Taxa administrativa (%)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'taxamotoboy', label: 'Taxa motoboy', type: CadastroFieldType.number),
        // Taxas de recebimento (opcionais): PIX e cartão de crédito, em %.
        CadastroField(column: 'taxapix', label: 'Taxa PIX (%)', type: CadastroFieldType.number),
        CadastroField(column: 'taxacartaocredito', label: 'Taxa cartão de crédito (%)', type: CadastroFieldType.number),
      ],
    ),
    // Embalagens de compra do item: fornecedor, marca e tamanho, convertidos
    // para a unidade de uso do item (sql/compras_4_embalagem_compra.sql).
    // Editadas na seção "Embalagens de compra" do formulário do Item.
    CadastroDefinition(
      keyName: 'embalagemcompra',
      title: 'Embalagem de compra',
      table: 'embalagemcompra',
      idColumn: 'embalagemcompraid',
      // Sem empresaid: segue a empresa do item (RLS pela tabela item).
      scopedByEmpresa: false,
      visibleInMenu: false,
      updatedAtColumn: 'dataatualizacao',
      // Sem campo fixo no topo (a descrição é opcional e fica no fim do formulário).
      displayColumns: ['fornecedorid', 'marcaid', 'descricao'],
      fields: [
        CadastroField(
          column: 'itemid',
          // O item do cadastro (vai nas receitas); a embalagem é como ele é comprado.
          label: 'Item (usado nas receitas)',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'fornecedorid',
          label: 'Fornecedor',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'fornecedor', idColumn: 'fornecedorid', labelColumn: 'nomefantasia', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'marcaid',
          label: 'Marca',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'marca', idColumn: 'marcaid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'compraunidadeid',
          label: 'Unidade de compra',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'unidade', idColumn: 'unidadeid', labelColumn: 'unidade', scopedByEmpresa: false),
        ),
        CadastroField(column: 'qtditemporembalagem', label: 'Qtde de itens por embalagem', type: CadastroFieldType.number, required: true),
        // Unidade antes da quantidade: o rótulo da quantidade mostra a unidade (ex.: "(g)").
        CadastroField(
          column: 'conteudounidadeid',
          label: 'Unidade de conteúdo',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'unidade', idColumn: 'unidadeid', labelColumn: 'unidade', scopedByEmpresa: false),
        ),
        CadastroField(column: 'conteudoitem', label: 'Qtde de conteúdo por item', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'fatorconversao', label: 'Fator de conversão', type: CadastroFieldType.number, required: true),
        // Preço de 1 embalagem: base do custo do cadastro do item (calculado pelo banco).
        CadastroField(column: 'precoembalagem', label: 'Preço da embalagem (R\$)', type: CadastroFieldType.number, required: false),
        CadastroField(column: 'descricao', label: 'Descrição (opcional)', type: CadastroFieldType.text),
        CadastroField(column: 'codigobarras', label: 'Código de barras (EAN)', type: CadastroFieldType.text),
        CadastroField(column: 'codigofornecedor', label: 'Código no fornecedor', type: CadastroFieldType.text),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativa'),
            CadastroOption(value: 'I', label: 'Inativa'),
          ],
        ),
      ],
    ),
    CadastroDefinition(
      keyName: 'item',
      title: 'Item',
      table: 'item',
      idColumn: 'itemid',
      scopedByEmpresa: true,
      updatedAtColumn: 'dataatualizacao',
      displayColumns: ['nome', 'tipoitemid', 'marcaid', 'unidadeid'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'tipoitemid',
          label: 'Tipo de Item',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'tipoitem', idColumn: 'tipoitemid', labelColumn: 'nome', scopedByEmpresa: false),
        ),
        // Origem do item: comprado (C, padrão) ou produzido pela empresa (P).
        // Coluna `origem` char(1) not null default 'C'. Filtro na lista de itens.
        // No formulário só aparece no item produzido sem receita (_itemOrigemOculta).
        CadastroField(
          column: 'origem',
          label: 'Origem',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'C', label: 'Comprado'),
            CadastroOption(value: 'P', label: 'Produzido pela empresa'),
          ],
        ),
        CadastroField(
          column: 'marcaid',
          label: 'Marca',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'marca', idColumn: 'marcaid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        // Fornecedor habitual do item (opcional); FK para `fornecedor`.
        CadastroField(
          column: 'fornecedorid',
          label: 'Fornecedor',
          type: CadastroFieldType.number,
          required: false,
          fk: CadastroForeignKey(table: 'fornecedor', idColumn: 'fornecedorid', labelColumn: 'nomefantasia', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'unidadeid',
          label: 'Unidade de uso',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'unidade', idColumn: 'unidadeid', labelColumn: 'unidade', scopedByEmpresa: false),
        ),
        // Dados da compra do item, base do cálculo do custo unitário.
        CadastroField(
          column: 'compraunidadeid',
          label: 'Unidade de compra',
          type: CadastroFieldType.number,
          required: false,
          fk: CadastroForeignKey(table: 'unidade', idColumn: 'unidadeid', labelColumn: 'unidade', scopedByEmpresa: false),
        ),
        // Unidade em que é medido o conteúdo de cada item comprado (ex.: ml de uma garrafa).
        CadastroField(
          column: 'conteudounidadeid',
          label: 'Unidade de conteúdo do item',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'unidade', idColumn: 'unidadeid', labelColumn: 'unidade', scopedByEmpresa: false),
        ),
        // Embalagem: inteiros > 0 (default 1 no banco). Qtde comprada = qtdembalagem × qtditemporembalagem × conteudoitem.
        CadastroField(column: 'qtdembalagem', label: 'Qtde de embalagens', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'qtditemporembalagem', label: 'Qtde de itens por embalagem', type: CadastroFieldType.number, required: true),
        // Conteúdo de cada item na unidade de conteúdo: numeric(12,4), default 0.
        CadastroField(column: 'conteudoitem', label: 'Qtde de conteúdo por item', type: CadastroFieldType.number, required: true),
        // Calculada no formulário (embalagens × itens por embalagem × conteúdo por item); não editável.
        // O rótulo ganha a unidade de conteúdo selecionada no formulário. Deve ser > 0.
        CadastroField(column: 'qtdecomprada', label: 'Qtde comprada', type: CadastroFieldType.number, required: true),
        // Divisor do cálculo do custo: deve ser > 0.
        CadastroField(column: 'fatorconversao', label: 'Fator de conversão', type: CadastroFieldType.number, required: true),
        // Dividendo do cálculo do custo: obrigatório e > 0.
        CadastroField(column: 'valorcompra', label: 'Valor da compra (R\$)', type: CadastroFieldType.number, required: true),
        // Único custo do item (a coluna `custounitarioinicial` foi removida).
        // Usado em receitas, kits, despesas variáveis e importação de compras.
        // Calculado no formulário: valorcompra / (qtdecomprada * fatorconversao); não editável.
        CadastroField(column: 'custounitario', label: 'Custo unitário', type: CadastroFieldType.number, required: false),
        // Observações livres sobre o item (várias linhas; opcional).
        CadastroField(column: 'obs', label: 'Observação', type: CadastroFieldType.text, required: false),
      ],
    ),
    CadastroDefinition(
      keyName: 'rateiodespesa',
      title: 'Despesas Fixas',
      // IMPORTANT: A despesa fixa é registrada na tabela `despesafixa`.
      // A tabela legada `rateiodespesa` foi removida do Supabase.
      table: 'despesafixa',
      idColumn: 'despesafixaid',
      scopedByEmpresa: true,
      updatedAtColumn: 'dataatualizacao',
      displayColumns: ['nome'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'valormensal', label: 'Valor mensal (R\$)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'dataatualizacao', label: 'Data de atualização', type: CadastroFieldType.text, required: false),
        // Somente despesas ativas entram no total de despesas fixas.
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    CadastroDefinition(
      keyName: 'despesavariavel',
      title: 'Despesas Variáveis',
      table: 'despesavariavel',
      idColumn: 'despesavariavelid',
      scopedByEmpresa: true,
      updatedAtColumn: 'dataatualizacao',
      // A tabela `despesavariavel` não tem coluna `nome`.
      // O título da lista é derivado do join com `item`.
      displayColumns: ['status'],
      fields: [
        // UI: o nome passa a ser derivado do Item selecionado.
        CadastroField(
          column: 'itemid',
          label: 'Item',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'consumomensal', label: 'Consumo mensal', type: CadastroFieldType.number, required: true),
        // Campo calculado no app: Consumo mensal * custo unitário do Item.
        // Coluna no BD: `valormensal`.
        CadastroField(column: 'valormensal', label: 'Valor mensal (R\$)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'dataatualizacao', label: 'Data de atualização', type: CadastroFieldType.text, required: false),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    // Setup removido: imposto e taxas da empresa (tabela `empresasetup`) são
    // mantidos somente em "Imposto e taxas da empresa" (keyName `empresataxas`).

    CadastroDefinition(
      keyName: 'categoria',
      title: 'Categoria de Produto',
      table: 'categoria',
      idColumn: 'categoriaid',
      // Categorias são específicas por empresa: ao salvar, o app injeta o
      // `empresaid` automaticamente a partir do usuário logado.
      scopedByEmpresa: true,
      displayColumns: ['nome', 'quantidadeproducaomes', 'percentualrateiodespesa', 'percentuallucro'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'quantidadeproducaomes', label: 'Quantidade produção / mês', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'percentualrateiodespesa', label: 'Rateio despesa (%)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'percentuallucro', label: 'Lucro (%)', type: CadastroFieldType.number, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'produto',
      title: 'Produto',
      table: 'produto',
      idColumn: 'produtoid',
      scopedByEmpresa: true,
      displayColumns: ['codigo', 'nome', 'status'],
      pinnedColumn: 'nome',
      fields: [
        CadastroField(column: 'codigo', label: 'Código', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'categoriaid',
          label: 'Categoria de Produto',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'categoria', idColumn: 'categoriaid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        // F = fabricado (custo das receitas); R = revenda (custo do item comprado).
        // SQL: sql/produto_revenda.sql.
        CadastroField(
          column: 'tipo',
          label: 'Tipo de produto',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'F', label: 'Fabricado'),
            CadastroOption(value: 'R', label: 'Revenda (comprado pronto)'),
          ],
        ),
        // Só na revenda (o formulário esconde no fabricado).
        CadastroField(
          column: 'itemid',
          label: 'Item comprado',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'descricao', label: 'Descrição', type: CadastroFieldType.text),
        // Quantidade produzida usada no rateio/cálculos de receita.
        // NOT NULL no BD (default 0)
        CadastroField(column: 'qtdproduzida', label: 'Qtde produzida', type: CadastroFieldType.number, required: true),
        // Estoque mínimo e quantidade inicial ficam na tela de estoque (sql/estoque.sql).
        CadastroField(column: 'valorvenda', label: 'Valor venda', type: CadastroFieldType.number),
        // Cupom fiscal: opcionais (só para quem emite). SQL: sql/produto_fiscal.sql.
        CadastroField(column: 'ncm', label: 'NCM', type: CadastroFieldType.text),
        CadastroField(column: 'cest', label: 'CEST', type: CadastroFieldType.text),
        CadastroField(column: 'cfop', label: 'CFOP (vazio: o da empresa)', type: CadastroFieldType.text),
        CadastroField(column: 'csosn', label: 'CSOSN (vazio: o da empresa)', type: CadastroFieldType.text),
        CadastroField(column: 'origemfiscal', label: 'Origem da mercadoria', type: CadastroFieldType.option, options: produtoOrigensFiscais),
        CadastroField(column: 'status', label: 'Status (A/I)', type: CadastroFieldType.text, required: true),
      ],
    ),

    CadastroDefinition(
      keyName: 'kit',
      title: 'Kit',
      table: 'kit',
      idColumn: 'kitid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'descricao', label: 'Descrição', type: CadastroFieldType.text, required: true),
        // Opcional: kits antigos não têm classificação.
        CadastroField(
          column: 'classificacaokitid',
          label: 'Classificação',
          type: CadastroFieldType.number,
          fk: CadastroForeignKey(table: 'classificacaokit', idColumn: 'classificacaokitid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        // Onde o kit é vendido: todos os canais (Site e delivery) ou só delivery
        // (ex.: cópia com outras embalagens e outro preço para os apps).
        CadastroField(
          column: 'canalvenda',
          label: 'Canais de venda',
          type: CadastroFieldType.option,
          required: true,
          options: kitCanaisVenda,
        ),
        CadastroField(column: 'status', label: 'Status (A/I)', type: CadastroFieldType.text, required: true),
      ],
    ),

    // Classificações de kit (várias por empresa, sempre da empresa logada).
    CadastroDefinition(
      keyName: 'classificacaokit',
      title: 'Classificação de Kit',
      table: 'classificacaokit',
      idColumn: 'classificacaokitid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    // Tipos de encomenda (Casamento, Festa...) com as regras de sinal, prazo e
    // cancelamento, copiadas para cada encomenda. SQL: sql/encomendas.sql.
    CadastroDefinition(
      keyName: 'tipoencomenda',
      title: 'Tipo de Encomenda',
      table: 'tipoencomenda',
      idColumn: 'tipoencomendaid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'percentualsinalsugerido', 'antecedenciaminimadias', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'percentualsinalminimo', label: 'Sinal mínimo (%)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'percentualsinalsugerido', label: 'Sinal sugerido (%)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'antecedenciaminimadias', label: 'Antecedência mínima (dias)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'validadeorcamentodias', label: 'Validade do orçamento (dias)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'diasquitacaosaldo', label: 'Quitar o saldo (dias antes da entrega)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'diascancelamento', label: 'Prazo de cancelamento (dias antes da entrega)', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'percentualretencao', label: 'Retenção fora do prazo (% do sinal)', type: CadastroFieldType.number, required: true),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    // Onde os lotes ficam guardados. A conservação define a validade: com lotes,
    // o banco não deixa mudar. SQL: sql/estoque.sql.
    CadastroDefinition(
      keyName: 'localestoque',
      title: 'Local de Estoque',
      table: 'localestoque',
      idColumn: 'localestoqueid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'conservacao', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'conservacao',
          label: 'Conservação',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ambiente'),
            CadastroOption(value: 'D', label: 'Adega'),
            CadastroOption(value: 'G', label: 'Geladeira'),
            CadastroOption(value: 'F', label: 'Freezer'),
          ],
        ),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    // Tipos de endereço de entrega do cliente (Residencial, Comercial, ...),
    // sempre da empresa logada.
    CadastroDefinition(
      keyName: 'tipoendereco',
      title: 'Tipo de Endereço',
      table: 'tipoendereco',
      idColumn: 'tipoenderecoid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
      ],
    ),

    // Clientes da empresa. Inclusão e edição na tela própria (ClienteCascadePage),
    // com os endereços de entrega (clienteendereco). CPF/CNPJ e celular ficam
    // só com dígitos no banco. O CEP fica só no endereço de entrega.
    CadastroDefinition(
      keyName: 'cliente',
      title: 'Cliente',
      table: 'cliente',
      idColumn: 'clienteid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'tipo', 'cpf', 'cnpj', 'cel'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'tipo',
          label: 'Tipo de pessoa',
          type: CadastroFieldType.option,
          required: true,
          options: [
            CadastroOption(value: 'F', label: 'Física'),
            CadastroOption(value: 'J', label: 'Jurídica'),
          ],
        ),
        CadastroField(column: 'cpf', label: 'CPF', type: CadastroFieldType.text),
        CadastroField(column: 'cnpj', label: 'CNPJ', type: CadastroFieldType.text),
        CadastroField(column: 'email', label: 'Email', type: CadastroFieldType.text),
        CadastroField(column: 'dddcel', label: 'DDD', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'cel', label: 'Celular', type: CadastroFieldType.text, required: true),
      ],
    ),

    // Endereços de entrega do cliente (casa, trabalho, parentes...). Editados
    // dentro da tela do cliente; latitude/longitude vêm do mapa ao salvar.
    CadastroDefinition(
      keyName: 'clienteendereco',
      title: 'Endereço do Cliente',
      table: 'clienteendereco',
      idColumn: 'clienteenderecoid',
      scopedByEmpresa: true,
      visibleInMenu: false,
      displayColumns: ['logradouro', 'numero', 'bairro', 'cidade', 'status'],
      fields: [
        CadastroField(
          column: 'clienteid',
          label: 'Cliente',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'cliente', idColumn: 'clienteid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'tipoenderecoid',
          label: 'Tipo de endereço',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'tipoendereco', idColumn: 'tipoenderecoid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'cep', label: 'CEP', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'logradouro', label: 'Logradouro', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'numero', label: 'Número', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'complemento', label: 'Complemento', type: CadastroFieldType.text),
        CadastroField(column: 'bairro', label: 'Bairro', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'cidade', label: 'Cidade', type: CadastroFieldType.text, required: true),
        CadastroField(
          column: 'ufid',
          label: 'UF',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'uf', idColumn: 'ufid', labelColumn: 'sigla', scopedByEmpresa: false),
        ),
        CadastroField(column: 'nomecontato', label: 'Nome do contato', type: CadastroFieldType.text),
        CadastroField(
          column: 'status',
          label: 'Status',
          type: CadastroFieldType.option,
          options: [
            CadastroOption(value: 'A', label: 'Ativo'),
            CadastroOption(value: 'I', label: 'Inativo'),
          ],
        ),
        CadastroField(column: 'latitude', label: 'Latitude', type: CadastroFieldType.text),
        CadastroField(column: 'longitude', label: 'Longitude', type: CadastroFieldType.text),
      ],
    ),

    CadastroDefinition(
      keyName: 'kitproduto',
      title: 'Kit Produto',
      table: 'kitproduto',
      idColumn: 'kitprodutoid',
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['kitid', 'produtoid', 'quantidade'],
      fields: [
        CadastroField(column: 'kitid', label: 'Kit', type: CadastroFieldType.number, required: true),
        CadastroField(
          column: 'produtoid',
          label: 'Produto',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'produto', idColumn: 'produtoid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'quantidade', label: 'Quantidade', type: CadastroFieldType.number, required: true),
      ],
    ),

    CadastroDefinition(
      keyName: 'kitembalagem',
      title: 'Kit Embalagem',
      table: 'kitembalagem',
      idColumn: 'kitembalagemid',
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['kitid', 'itemid', 'quantidade'],
      fields: [
        CadastroField(column: 'kitid', label: 'Kit', type: CadastroFieldType.number, required: true),
        CadastroField(
          column: 'itemid',
          label: 'Embalagem',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'quantidade', label: 'Quantidade', type: CadastroFieldType.number, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'produtoreceita',
      title: 'Produto Receita',
      table: 'produtoreceita',
      idColumn: 'produtoreceitaid',
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['produtoid', 'receitaid', 'quantidadereceita'],
      fields: [
        CadastroField(
          column: 'produtoid',
          label: 'Produto',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'produto', idColumn: 'produtoid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'receitaid',
          label: 'Receita',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'receita', idColumn: 'receitaid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'quantidadereceita', label: 'Quantidade da receita utilizada no produto', type: CadastroFieldType.number, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'receita',
      title: 'Receita',
      table: 'receita',
      idColumn: 'receitaid',
      scopedByEmpresa: true,
      displayColumns: ['nome', 'unidadeid', 'status'],
      fields: [
        CadastroField(column: 'nome', label: 'Nome', type: CadastroFieldType.text, required: true),
        CadastroField(column: 'descricao', label: 'Descrição', type: CadastroFieldType.text),
        CadastroField(
          column: 'unidadeid',
          label: 'Unidade',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'unidade', idColumn: 'unidadeid', labelColumn: 'unidade', scopedByEmpresa: false),
        ),
        // NOT NULL no BD
        CadastroField(column: 'qtdreceita', label: 'Qtd receita', type: CadastroFieldType.number, required: true),
        CadastroField(column: 'status', label: 'Status (A/I)', type: CadastroFieldType.text, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'material',
      title: 'Material de preparo',
      table: 'material',
      idColumn: 'materialid',
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['quantidade'],
      fields: [
        CadastroField(
          column: 'receitaid',
          label: 'Receita',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'receita', idColumn: 'receitaid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'itemid',
          label: 'Item',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'quantidade', label: 'Quantidade', type: CadastroFieldType.number, required: true),
      ],
    ),
    CadastroDefinition(
      keyName: 'ingrediente',
      title: 'Ingredientes',
      table: 'ingrediente',
      idColumn: 'ingredienteid',
      // IMPORTANT: ingrediente does NOT have `empresaid` column.
      // It is scoped indirectly through `receitaid` (and its receita.empresaid).
      scopedByEmpresa: false,
      visibleInMenu: false,
      displayColumns: ['quantidadegrama'],
      fields: [
        CadastroField(
          column: 'receitaid',
          label: 'Receita',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'receita', idColumn: 'receitaid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(
          column: 'itemid',
          label: 'Item',
          type: CadastroFieldType.number,
          required: true,
          fk: CadastroForeignKey(table: 'item', idColumn: 'itemid', labelColumn: 'nome', scopedByEmpresa: true),
        ),
        CadastroField(column: 'quantidadegrama', label: 'Quantidade', type: CadastroFieldType.number, required: true),
      ],
    ),
  ];

  static const Map<String, IconData> icons = {
    'empresa': Icons.apartment_rounded,
    'usuario': Icons.people_alt_rounded,
    'marca': Icons.sell_rounded,
    'tipoitem': Icons.category_rounded,
    'unidade': Icons.straighten_rounded,
    'uf': Icons.map_rounded,
    'item': Icons.inventory_2_rounded,
    'rateiodespesa': Icons.account_balance_wallet_rounded,
    'despesavariavel': Icons.payments_rounded,
    'categoria': Icons.category_outlined,
    'produto': Icons.local_offer_rounded,
    'kit': Icons.card_giftcard_rounded,
    'classificacaokit': Icons.label_rounded,
    'tipoendereco': Icons.home_work_rounded,
    'tipoencomenda': Icons.cake_rounded,
    'localestoque': Icons.kitchen_rounded,
    'cliente': Icons.person_pin_circle_rounded,
    'produtoreceita': Icons.link_rounded,
    'receita': Icons.receipt_long_rounded,
    'material': Icons.all_inbox_rounded,
    'ingrediente': Icons.science_rounded,
    'fornecedor': Icons.local_shipping_rounded,
    'cartaopagamento': Icons.credit_card_rounded,
    'delivery': Icons.delivery_dining_rounded,
    'empresadelivery': Icons.handshake_rounded,
    'entregarapida': Icons.moped_rounded,
    'empresataxas': Icons.request_quote_rounded,
  };

  static CadastroDefinition? byKey(String key) {
    for (final c in all) {
      if (c.keyName == key) return c;
    }
    return null;
  }

  static CadastroDefinition? byTable(String table) {
    for (final c in all) {
      if (c.table == table) return c;
    }
    return null;
  }
}
