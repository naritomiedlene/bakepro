# Estoque: telas e tabelas

Projeto de 2026-12-29. **Etapa 1 pronta no app** (telas de estoque, locais, contagem, perda, histórico e entrada pelas compras). **Etapa 2** (Produção) e **etapa 3** (reserva e baixa pelos pedidos e encomendas) também prontas no app.

- `../../sql/estoque.sql`: script do banco (Supabase): tabelas, funções da etapa 1 e a função "Local de Estoque" no menu. Não lança saldo nenhum. Rode **antes** de publicar o app desta etapa: os campos "Estoque mínimo" e "Qtde de estoque inicial" saíram do cadastro de produto.
- `../../lib/services/estoque_service.dart` e `../../lib/pages/estoque/`: serviço e telas.

## Regra central

O saldo fica no **lote**, e só muda por uma **movimentação**. Toda movimentação guarda quantidade, motivo, data e usuário, e não se altera nem se apaga: erro se corrige com estorno ou ajuste.

| O que | Saldo | Lote e validade | O lote nasce de |
|---|---|---|---|
| Ingrediente | sim | sim | compra |
| Revenda | sim, no item | sim | compra |
| Base pronta (receita com "Controlar estoque") | sim | sim | produção |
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
| T Mudança de local | parte do lote foi para outro local: sai de um lote e entra em outro |

## Telas

### 1. Estoque de Produção e Estoque de Produtos (menu Estoque)
Ficam no menu Estoque (`sql/menu_estoque.sql`). É a mesma tela: o primeiro mostra itens e bases prontas; o segundo, os produtos.
- **Lista:** nome, saldo, reservado, disponível, próxima validade e avisos.
- **Filtros:** abaixo do mínimo, vence em breve, vencido, tipo e nome.
- **Faixa no alto:** quantos vencem em breve, quantos venceram e quantos estão abaixo do mínimo.
- **Botões no card:** ver lotes, lançar perda, contar, histórico e configurar.
- No celular, os mesmos cards, com os botões abaixo do nome.

Botão **PDF**, com duas opções. **Folha de contagem** (`EstoqueFolhaContagemPdf`): os itens da lista por tipo ou categoria, com quantidade e validade em branco para anotar à mão, sem mostrar o saldo. **Estoque por lote** (`estoque_pdf.dart` + `EstoqueLotesReport`), com o que está filtrado na lista; havendo lotes em mais de um local, pergunta qual. Substituiu os dois relatórios do menu Relatórios (`sql/estoque_lote_na_lista.sql`).

No Estoque de Produtos, o **lápis** (`estoque_produto_dialog.dart`) muda só o nome e a descrição no cadastro do produto; aparece para quem tem a função `produto`.

### 2. Lotes (janela)
Um por linha: número, onde está, fabricação, validade, saldo e origem (compra, produção ou contagem). Vencidos em vermelho. A validade pode ser corrigida e o lote pode ir para outro local da mesma conservação. Corrigir a conservação, só administrador.

**Mover para outro local** (`app_estoque_mover`, `sql/estoque_mover_lote.sql`): passa parte do lote, ou todo ele, para outro local ativo, em um lote novo (`estoquelote.loteorigemid`) com o mesmo custo, fabricação e produção. Qualquer usuário faz, porque descongelar é rotina; lote vencido, só administrador. Validade sugerida: a mesma, se a conservação não muda; senão, hoje mais o prazo de Configurar, sem passar da validade do lote ao sair do freezer. Depois de mover, a produção de origem não volta para Registrada e a compra não pode ser excluída, porque parte já saiu do lote: a janela de mover avisa antes, e, ao tentar voltar a produção, uma janela diz o que não pode e o que pode ser feito.

### 3. Configurar estoque (janela)
Controla validade, conservação padrão, prazos em dias, estoque mínimo e de segurança. Com um prazo só, a conservação padrão é a dele; padrão sem prazo, havendo outros, não salva. Só os prazos preenchidos aparecem ao produzir.

Ao salvar, se houver lotes com saldo cuja validade não é a fabricação mais o prazo, uma janela (`estoque_validade_lotes.dart`) mostra a data atual e a nova, e o usuário marca os que mudam. Grava por `app_estoque_corrigir_lote`, com registro no histórico. Lote com a data já corrigida vem desmarcado; compra (sem fabricação) e lote que mudou de local ficam fora. Lote sem validade em uma conservação sem prazo aparece como aviso, com o que fazer.

**Por categoria** (Configurações > Controle de estoque, `estoque_categoria_config.dart`): a mesma janela para todos os produtos ativos da categoria, gravados de uma vez. Duas partes (mínimo e segurança; conservação e validade); a que hoje é diferente entre os produtos vem desligada e não muda. Produto criado depois não herda.

O "Estoque mínimo" sai do cadastro de produto, para não haver dois. O valor atual é copiado. "Qtde de estoque inicial" também sai: entra a contagem.

### 4. Contagem
Lista para preencher o que existe de fato, por lote. O app mostra a diferença e grava os ajustes. A **contagem inicial** usa a mesma tela, criando os lotes.

### 5. Perda (janela)
Lote, quantidade e motivo. Mostra o custo (o de produção, gravado no lote). Em produto, uma segunda linha, "Com despesas", soma o rateio das despesas fixas e variáveis da Precificação; é só informativa e não é gravada.

### 6. Produção (menu novo)
1. Escolhe a base ou o produto e a quantidade.
2. O app mostra o que vai usar, com o lote que vence primeiro. O lote pode ser trocado.
3. Informa quanto rendeu, quanto sobrou de cada base e quanto se perdeu.
4. Escolhe o local. Se só houver um da conservação padrão, já vem preenchido. Se há prazo em mais de uma conservação, um local de cada já aparece com campo de quantidade; o primeiro fica com o resto e o que ficar vazio é ignorado. Pode dividir: 60 na geladeira e 40 no freezer viram dois lotes.

Base de lote do freezer que sobra é sugerida como perda ("sobra descongelada"). Base feita no dia continua no saldo.

O botão **Controlar estoque** da lista de receitas cria (ou liga) o item da receita; não desliga com saldo ou com produção registrada. Ao desligar, o item que nunca foi usado (nem em receita, nem no estoque) é excluído; os outros continuam no cadastro. Receita que **não** controla estoque não tem saldo: o app baixa direto os ingredientes dela. Se faltar uma base, o app oferece **produzi-la junto**: num só registro, baixa os ingredientes, entra a casca, sai a casca usada e entra o bombom.

Como ficou:
- **Status** (`producao.status`): R Registrada, F Produzida, C Cancelada. `app_producao_registrar` só guarda o que vai ser feito: não mexe no estoque, não barra por falta e aceita data futura.
- **Itens faltantes** (`ProducaoService.faltas`): ao registrar, o app compara a receita com o saldo dentro da validade, avisa e lista necessário, no estoque, a comprar e pacotes (`embalagemcompra` ativas, arredondado para cima, um por tamanho). Base que falta é aberta nos ingredientes. Lotes vencidos com saldo aparecem no item, sem contar como estoque. Não desconta outras produções registradas. Reabre pelo carrinho da registrada. Baixa ou imprime em PDF (`ProducaoFaltasPdf`).
- Ao marcar como produzida, o app calcula o plano (lotes, faltas, bases feitas junto) e a função `app_producao_produzir` confere com a receita e grava tudo, ou nada.
- **Custo do lote feito:** custo dos lotes usados dividido pelo que rendeu. O que não tinha saldo entra pelo custo de hoje.
- **SEM CONTROLE:** baixa o que tem saldo e não barra o resto. **COM CONTROLE** ("Estoque de itens"): faltou, barra; "Contar agora" abre a contagem do item ali mesmo.
- Lote vencido nunca é escolhido sozinho.
- **Voltar para Registrada** (`app_producao_voltar`, só administrador, conferido também no banco): estorna tudo e cancela as bases feitas junto (`producao.producaopaiid`), que podem não ser refeitas. Se parte do que foi feito já saiu, não volta: a janela `_NaoVolta` lista as saídas (`ProducaoService.saidas`) e diz qual pedido ou produção voltar antes.
- **Editar** (`app_producao_editar`, `sql/estoque_producao_editar.sql`): data, quantidade e observação, só da registrada. O que será produzido não muda, porque o histórico mostra o nome pela produção.
- **Cancelar:** só a registrada. A produzida precisa voltar antes.
- **Filtro da lista:** por status, abrindo em Registrada com todas as datas. Cada status guarda o seu período (`dataproducao`); as produzidas começam nos últimos 30 dias, as demais com todas as datas. O número ao lado do status conta só o período dele.

### 7. Histórico
Por item, período, tipo e usuário, com total das perdas em R$.

### 8. Pedidos e encomendas (telas atuais)
- **Confirmado** (status E): reserva sozinho. Se faltar, aparece "a produzir", sem impedir a confirmação.
- **Validade x entrega:** o app avisa quando o lote vence antes da data de entrega.
- **Embalado:** baixa produtos, embalagens, revenda e adicionais ligados a um item.
- **Voltar a etapa:** devolve aos mesmos lotes.
- **Cancelar depois de embalado:** pergunta se volta ao estoque ou vira perda.

Como ficou (`sql/estoque_pedidos.sql`, `lib/services/estoque_pedido_service.dart`, `lib/pages/estoque/estoque_pedido.dart`):
- **Embalar** (`app_pedido_embalar`) muda o status e baixa os lotes de uma vez (tipo V). Escolhe o que vence primeiro; dá para trocar. Lote vencido nunca entra sozinho: escolhido no lápis, exige um administrador (o logado confirma; os demais informam e-mail e senha de um, conferidos pelo banco na mesma operação), e quem autorizou fica na observação da movimentação. Lote que vence antes da entrega só avisa.
- **A produzir / A comprar:** selo no card do confirmado, só para o estoque COM CONTROLE. A conta é do app (`EstoquePedidoService.distribuir`): o saldo atende primeiro quem entrega antes, sem os lotes que vencem antes da entrega.
- **Voltar a etapa e cancelar:** o gatilho `trg_pedido_estoque_devolver` estorna tudo quando o pedido deixa de estar embalado, por onde quer que o status mude. Embalado antes da etapa 3 não baixou nada e não devolve nada.
- **Cancelar** (`app_pedido_cancelar`): a escolha é por produto ou item. A perda entra com motivo Outro e o custo do lote.
- **Reativar** um cancelado que tinha baixado volta para Confirmado (`statuscancelamento` vira E), porque precisa ser embalado de novo.
- Sem estoque lançado nem controle, a janela de embalar é só a confirmação de sempre.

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
- **Zerar estoque** (`app_estoque_zerar`, em `sql/estoque_zerar.sql`): apaga os lotes e o histórico da empresa, com aviso e senha de administrador conferida pelo banco na mesma operação. Compras, pedidos e produções ficam. Quem autorizou e quando ficam em `configuracao` (`estoque.zerado`). Com controle de itens ligado, a data de início passa a ser a do dia: compra anterior reaberta não entra de novo (a do próprio dia, sim). Produção feita antes não volta para Registrada.

Com o controle ligado, produzir ou embalar sem saldo é **barrado**, como a tela já diz hoje. O aviso oferece contar na hora, porque muitas vezes o produto existe e só não foi lançado.

### 11. Locais de estoque (Cadastros)
Lista e formulário genéricos: nome, conservação e status. Já vem com Prateleira, Adega, Geladeira e Freezer.

## Regras garantidas pelo banco
Saldo nunca fica negativo; o saldo é sempre a soma do histórico; o mesmo estorno não entra duas vezes; perda exige motivo; ajuste exige observação; cada empresa vê só o seu e só usa os seus locais; o app não altera saldo nem apaga histórico (a exceção é Zerar estoque, que apaga tudo de uma vez).

## Etapas
1. **Tabelas, locais, telas de estoque, contagem, perda e entrada pelas compras.**
2. **Produção.** SQL em `sql/estoque_producao.sql`.
3. **Pedidos e encomendas:** reserva e baixa ao embalar. SQL em `sql/estoque_pedidos.sql`.

O controle deve ser **ligado no dia da contagem inicial**, depois de rodar os três scripts. Os pedidos já confirmados nesse dia passam a exigir saldo ao embalar; os já embalados não mexem no estoque.

Operações com várias linhas (produzir, embalar, processar compra) são funções do banco: ou grava tudo, ou nada.

Junto com as telas: ajuda, manual, funções de acesso, avisos de exclusão (`FkDeleteGuard`) e dados de exemplo. O PCP vem depois: capacidade de equipamentos e moldes é assunto dele. Ele usará a reserva e o mínimo para sugerir o que produzir.
