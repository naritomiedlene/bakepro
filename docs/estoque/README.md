# Estoque: telas e tabelas

Projeto de 2026-12-29. **Etapa 1 pronta no app** (telas de estoque, locais, contagem, perda, histórico e entrada pelas compras). As etapas 2 e 3 ainda não.

- `../../sql/estoque.sql`: script do banco (Supabase): tabelas, funções da etapa 1 e a função "Local de Estoque" no menu. Não lança saldo nenhum. Rode **antes** de publicar o app desta etapa: os campos "Estoque mínimo" e "Qtde de estoque inicial" saíram do cadastro de produto.
- `../../lib/services/estoque_service.dart` e `../../lib/pages/estoque/`: serviço e telas.

## Regra central

O saldo fica no **lote**, e só muda por uma **movimentação**. Toda movimentação guarda quantidade, motivo, data e usuário, e não se altera nem se apaga: erro se corrige com estorno ou ajuste.

| O que | Saldo | Lote e validade | O lote nasce de |
|---|---|---|---|
| Ingrediente | sim | sim | compra |
| Revenda | sim, no item | sim | compra |
| Base pronta (receita que virou item) | sim | sim | produção |
| Produto fabricado | sim | sim | produção |
| Embalagem, material de preparo e de limpeza | sim | não | compra |
| Kit | não: é calculado pelos produtos e embalagens | | |

"Controla validade" vem preenchido pelo tipo e pode ser mudado em cada item.

## Tabelas

| Tabela | Para que serve |
|---|---|
| `localestoque` (nova) | Locais e equipamentos (Freezer 1, Freezer 2, Adega), cada um com o seu tipo de conservação |
| `estoque` (refeita) | 1 linha por item ou produto fabricado: mínimo, segurança, conservação padrão e prazos (ambiente, adega, geladeira, freezer). Criada sozinha com o item ou produto |
| `estoquelote` (refeita) | Saldo, local, fabricação, validade e custo de cada lote |
| `producao` (nova) | Cada produção de base ou produto: previsto, produzido e quem registrou |
| `estoquemov` (nova) | Histórico de tudo o que entrou e saiu |
| `estoquereserva` (consulta) | O que cada pedido confirmado e não embalado vai usar |
| `estoquesaldo` (consulta) | Saldo, vencido, reservado e disponível |
| `estoqueprod` e `loteprod` | **Saem.** Item e produto usam as mesmas tabelas, com as mesmas regras |

As quatro tabelas antigas nunca foram usadas. Se alguma tiver linhas, o script para sem mudar nada.

- **Disponível** = saldo dentro da validade − reservado. Pode ficar negativo: é o que falta produzir ou comprar.
- **Vencido** aparece separado e nunca é usado sozinho.
- **Unidade:** a de uso do item (g, ml, un), a mesma das receitas. Produto é contado em unidades.
- **Custo:** o lote guarda o custo da entrada, para mostrar quanto as perdas custam.

### Conservação e local
- **Conservação** define a validade: ambiente, adega, geladeira ou freezer. São tipos fixos.
- **Local** diz onde o lote está. Cada empresa cadastra quantos quiser; comprar outro freezer não muda o banco.
- Mudar o lote para outro local da **mesma** conservação é livre e não altera a validade.
- Local que já tem lotes pode mudar de nome ou ficar inativo, mas não de conservação.

### Base usada no mesmo dia ou guardada
Cascas de bombom e de macaron às vezes são recheadas no dia, às vezes ficam para outro. O cadastro é um só: a casca é uma base. Usada no dia, entra e sai do estoque, e o saldo volta a zero. Se sobra ou espera, o saldo fica no local escolhido, com a validade dele.

### Tipos de movimentação

| Tipo | Quando acontece |
|---|---|
| I Contagem inicial | no dia em que o controle começa |
| C Compra | a compra passa a Processado; negativa quando ela é corrigida ou excluída |
| P Produção | entra o que foi produzido |
| U Uso na produção | saem ingredientes, materiais e bases |
| V Pedido embalado | saem produtos, embalagens e revenda |
| D Perda | vencido, sobra descongelada, quebra ou outro |
| A Ajuste | a contagem não bateu |
| E Estorno | algo foi desfeito |
| L Correção do lote | validade ou conservação corrigida |

## Telas

### 1. Estoque de Produção e Estoque de Produtos (Operacional)
Os dois menus já existem. É a mesma tela: o primeiro mostra itens e bases prontas; o segundo, os produtos.
- **Lista:** nome, saldo, reservado, disponível, próxima validade e avisos.
- **Filtros:** abaixo do mínimo, vence em breve, vencido, tipo e nome.
- **Faixa no alto:** quantos vencem em breve, quantos venceram e quantos estão abaixo do mínimo.
- **Botões no card:** ver lotes, lançar perda, contar, histórico e configurar.
- No celular, os mesmos cards, com os botões abaixo do nome.

### 2. Lotes (janela)
Um por linha: número, onde está, fabricação, validade, saldo e origem (compra, produção ou contagem). Vencidos em vermelho. A validade pode ser corrigida e o lote pode ir para outro local da mesma conservação. Corrigir a conservação, só administrador.

### 3. Configurar estoque (janela)
Controla validade, conservação padrão, prazos em dias, estoque mínimo e de segurança. Só os prazos preenchidos aparecem ao produzir.

O "Estoque mínimo" sai do cadastro de produto, para não haver dois. O valor atual é copiado. "Qtde de estoque inicial" também sai: entra a contagem.

### 4. Contagem
Lista para preencher o que existe de fato, por lote. O app mostra a diferença e grava os ajustes. A **contagem inicial** usa a mesma tela, criando os lotes.

### 5. Perda (janela)
Lote, quantidade e motivo. Mostra o custo (o de produção, gravado no lote). Em produto, uma segunda linha, "Com despesas", soma o rateio das despesas fixas e variáveis da Precificação; é só informativa e não é gravada.

### 6. Produção (menu novo)
1. Escolhe a base ou o produto e a quantidade.
2. O app mostra o que vai usar, com o lote que vence primeiro. O lote pode ser trocado.
3. Informa quanto rendeu, quanto sobrou de cada base e quanto se perdeu.
4. Escolhe o local. Se só houver um da conservação padrão, já vem preenchido. Pode dividir: 60 na geladeira e 40 no freezer viram dois lotes.

Base de lote do freezer que sobra é sugerida como perda ("sobra descongelada"). Base feita no dia continua no saldo.

Receita que **não** virou item não tem saldo: o app baixa direto os ingredientes dela. Se faltar uma base, o app oferece **produzi-la junto**: num só registro, baixa os ingredientes, entra a casca, sai a casca usada e entra o bombom.

### 7. Histórico
Por item, período, tipo e usuário, com total das perdas em R$.

### 8. Pedidos e encomendas (telas atuais)
- **Confirmado** (status E): reserva sozinho. Se faltar, aparece "a produzir", sem impedir a confirmação.
- **Validade x entrega:** o app avisa quando o lote vence antes da data de entrega.
- **Embalado:** baixa produtos, embalagens, revenda e adicionais ligados a um item.
- **Voltar a etapa:** devolve aos mesmos lotes.
- **Cancelar depois de embalado:** pergunta se volta ao estoque ou vira perda.

### 9. Compras (tela atual)
- **Processado:** cria um lote por item, com a validade digitada na compra.
- **Reabrir e processar de novo:** lança só a diferença.
- **Excluir:** retira do estoque; se parte já foi usada, o app avisa e não exclui.
- Só com "Estoque de itens" COM CONTROLE. Compra com data anterior ao dia em que o controle foi ligado não entra: já está na contagem inicial.
- O lote vai para o primeiro local ativo da conservação padrão do item. Validade corrigida à mão no lote não é desfeita pela compra.

### 10. Configurações
- "Estoque de itens" e "Estoque de produtos" continuam, com SEM CONTROLE ou COM CONTROLE.
- **"Estoque de kits" sai**, porque kit não tem saldo.
- Novo: quantos dias antes avisar que vai vencer.

Com o controle ligado, produzir ou embalar sem saldo é **barrado**, como a tela já diz hoje. O aviso oferece contar na hora, porque muitas vezes o produto existe e só não foi lançado.

### 11. Locais de estoque (Cadastros)
Lista e formulário genéricos: nome, conservação e status. Já vem com Prateleira, Adega, Geladeira e Freezer.

## Regras garantidas pelo banco
Saldo nunca fica negativo; o saldo é sempre a soma do histórico; o mesmo estorno não entra duas vezes; perda exige motivo; ajuste exige observação; cada empresa vê só o seu e só usa os seus locais; o app não altera saldo nem apaga histórico.

## Etapas
1. **Tabelas, locais, telas de estoque, contagem, perda e entrada pelas compras.**
2. **Produção.**
3. **Pedidos e encomendas:** reserva e baixa ao embalar.

O controle só deve ser **ligado depois da etapa 3**, com a contagem inicial no mesmo dia. Antes disso haveria entradas sem as saídas, e o saldo ficaria errado. Até lá, tudo funciona como hoje.

Operações com várias linhas (produzir, embalar, processar compra) serão funções do banco: ou grava tudo, ou nada.

Junto com as telas: ajuda, manual, funções de acesso, avisos de exclusão (`FkDeleteGuard`) e dados de exemplo. O PCP vem depois: capacidade de equipamentos e moldes é assunto dele. Ele usará a reserva e o mínimo para sugerir o que produzir.
