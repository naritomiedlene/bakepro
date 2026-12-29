# Encomendas: telas e tabelas

Projeto de 2026-12-29. Telas prontas no app em 2026-12-29.

- `../../sql/encomendas.sql`: script do banco (Supabase).
- `../../sql/encomendas_telas.sql`: menu, tipos da empresa nova e custos das encomendas. Rode depois do primeiro.
- `../../sql/encomendas_kit_personalizacao.sql`: coluna `personalizacao` em `pedidokit`. Rode depois do primeiro.
- `../../sql/encomendas_local_evento.sql`: endereço e localização do evento em `encomenda`. Rode depois do primeiro.
- `encomendas_ea.xml`: modelo para o Enterprise Architect 12.1 (XMI 1.1).
- `diagrama.png`: imagem do diagrama.

## Regra central

A encomenda é um **pedido do tipo E**. Cliente, entrega, frete, kits, cancelamento e reembolso continuam em `pedido` e `pedidokit` (que ganhou a personalização do kit).

| Status | Na encomenda | Passa para o próximo quando |
|---|---|---|
| O | Orçamento | o cliente aceita |
| A | Aguardando sinal | o sinal é recebido |
| E | Confirmada (entra no PCP) | é embalada |
| D | Aguardando despachar | sai para entrega ou é retirada |
| X | Despachada | fim |
| C | Cancelada | |

"Em produção" não é status do pedido: virá das ordens do PCP.

## Tabelas

| Tabela | Para que serve |
|---|---|
| `tipoencomenda` | Regras de cada tipo: sinal mínimo e sugerido, antecedência, quitação, cancelamento |
| `encomenda` | Evento e endereço dele (com localização), validade do orçamento, desconto e regras combinadas (1 por pedido) |
| `pedidoproduto` | Produtos avulsos, com a personalização |
| `pedidoadicional` | Topo, flores, decoração, com custo e preço |
| `pedidopagamento` | Sinal (S), parcelas (P) e quitação (Q), previstos e recebidos |
| `pedidoimagem` | Fotos de referência |
| `agendaencomenda` | Dias com limite próprio ou bloqueados |
| `statusencomenda` (já existia) | Histórico de status, gravado pelo banco |
| `pedidocomprovante` (já existia) | Ganha a ligação com o pagamento |

Sinal, prazo de cancelamento e retenção são **copiados** do tipo para a encomenda: mudar o tipo depois não muda o que já foi combinado.

Total = produtos + kits + adicionais + frete − desconto. Recebido = pagamentos com `datapagamento`. Saldo = total − recebido. São calculados, não gravados.

## Telas

### 1. Tipos de encomenda (Cadastros)
Lista e formulário genéricos. Campos: nome, sinal mínimo e sugerido, antecedência mínima, validade do orçamento, dias para quitar, prazo de cancelamento, retenção e status.

### 2. Encomendas (Operacional)
- **Lista:** cliente, evento, entrega, status, total, recebido e saldo. Filtros por status, período e tipo, mais "Sinal pendente" e "Saldo vencido".
- **Agenda:** calendário do mês com "2 de 3" encomendas por dia e dias bloqueados. Tocar no dia mostra as encomendas; o administrador muda o limite ou bloqueia.
- No celular: cards, e a agenda em lista por dia.

### 3. Encomenda (uma tela, em seções)
1. **Cliente e evento:** cliente, tipo, identificação, local e endereço do evento (CEP, distância em linha reta, cotação da Lalamove), convidados, data e forma de entrega. Na entrega própria, escolhe-se o local do evento (`pedido.clienteenderecoid` vazio) ou um endereço do cliente. Avisa se faltar antecedência ou se o dia estiver cheio; o aviso não impede de salvar.
2. **Itens:** produtos, kits e adicionais. Personalização no produto e no kit; fotos no produto ou na encomenda toda.
3. **Valores:** subtotal, desconto, frete e total. Custo e lucro só para administrador.
4. **Pagamentos:** sinal já calculado pelo tipo, parcelas livres e saldo. A soma tem de fechar com o total.
5. **Histórico:** mudanças de status, com data e usuário.

Ícones conforme o status, iguais na lista e na tela e no padrão dos pedidos (`encomenda_acoes.dart`): voltar etapa, avançar etapa (aceite, sinal, embalada, despachada), registrar pagamento, devolução, reativar, cancelar, comprovante, orçamento em PDF, comanda e excluir.

### 4. Receber pagamento (janela)
Valor, forma, data e comprovante. Se o cliente pagar menos, o app divide: o recebido e outro com o que falta. Quando todo o sinal for recebido, a encomenda é confirmada.

### 5. Cancelar encomenda (janela)
Mostra o recebido, a regra combinada e a devolução sugerida. O administrador pode mudar o valor.
- Dentro do prazo: devolve tudo.
- Fora do prazo: devolve o recebido menos a retenção (% do sinal).

### 6. Orçamento em PDF
Logo, cliente, evento, itens com fotos, total, sinal e datas de pagamento, validade e regra de cancelamento.

### 7. Configurações
Limite padrão de encomendas por dia (tabela `configuracao`).

## Regras que ficam no app
O banco não impede: sinal abaixo do mínimo sem autorização, soma dos pagamentos diferente do total, dia acima do limite, despacho com saldo em aberto (pede confirmação) e produtos avulsos em pedido que não é encomenda.

## O que precisa mudar junto com as telas
- **Foto dos custos** (`app_gravar_pedidofoto`): hoje só lê kits. Precisa incluir `pedidoproduto` e `pedidoadicional`, senão o lucro da encomenda sai errado.
- **Faturamento:** somar produtos avulsos, adicionais e desconto, e usar a forma de cada pagamento na taxa.
- **Lista de Pedidos:** não misturar orçamentos com os pedidos do dia.
- **Cupom fiscal:** incluir produtos avulsos; o momento da emissão depende do contador.
- **Exclusões** (`FkDeleteGuard`): produto e item usados em encomendas.
- **Empresa nova:** criar os quatro tipos iniciais.
- **Acesso e ajuda:** funções novas em `FuncoesApp`, SQL em `funcao`/`perfilfuncao` e textos de ajuda.
