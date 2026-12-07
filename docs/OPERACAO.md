# Operação diária do PDV

Guia rápido para a equipe da loja.

---

## 1. Entrar

1. Abra o endereço do PDV (Cloudflare ou `http://localhost:5173`).
2. Informe e-mail e senha.
3. O cabeçalho mostra o operador e o status do caixa.

Cada funcionário usa a própria conta. O papel define o que pode fazer
(operador, gerente, financeiro, estoque, fiscal, proprietário).

---

## 2. Abrir o caixa

No topo, clique em **Caixa fechado**:

1. Informe o **fundo de troco** (dinheiro inicial).
2. Clique em **Abrir caixa**.

O PDV não finaliza venda com o caixa fechado. O caixa é único por loja.

---

## 3. Vender

1. Digite o **código de barras**, o código interno ou parte do nome e pressione
   **Enter**.
2. Ajuste quantidade e desconto na linha, se necessário.
3. Repita para outros produtos.
4. Clique em **Pagamento** (ou na tecla correspondente).

### Formas de pagamento

- Dinheiro (com valor recebido e troco).
- PIX.
- Cartão de débito.
- Cartão de crédito (1x a 12x).
- Pagamento misto (dinheiro + PIX + cartão).

O desconto da venda é aplicado sobre o total dos itens. O servidor valida o
limite do seu perfil; se exceder, peça a um gerente.

### Finalizar

Ao confirmar:

- o servidor recalcula preços e descontos;
- confere o estoque e baixa;
- registra o pagamento, o caixa e o financeiro;
- se a emissão automática estiver ligada, enfileira a NFC-e.

A tela mostra o cupom com número da venda, itens, total, troco e status fiscal.

---

## 4. Cupom, impressão e WhatsApp

- **Imprimir comprovante** — impressão do navegador (80 mm).
- **Imprimir na térmica** — envia para a fila do conector local.
- **Baixar XML** — aparece quando a NFC-e está autorizada.
- **Enviar pelo Zap** — abre o WhatsApp com o resumo; usa o número do cliente
  selecionado, se houver.

O comprovante do navegador não substitui o **DANFE NFC-e**. O DANFE oficial é
gerado pelo conector (PDF 58/80 mm com QR Code).

---

## 5. Consultar e cancelar venda

**Consultar Venda**:

- busque por número, cliente ou ID;
- veja itens, pagamento, status fiscal;
- baixe o XML quando autorizado;
- gerente/owner/admin podem cancelar.

O cancelamento:

- devolve o estoque;
- estorna o caixa (se foi dinheiro) e o financeiro;
- se a NFC-e já estiver autorizada, exige motivo com **≥ 15 caracteres** e envia
  o evento de cancelamento para a SEFAZ.

---

## 6. Fechar o caixa

Clique no status do caixa:

- confira vendas em dinheiro, suprimentos, sangrias e despesas;
- informe o **dinheiro conferido** na gaveta;
- o sistema calcula o esperado e a diferença;
- clique em **Fechar caixa**.

O fechamento não apaga movimentos; ele congela o resumo e a diferença.

Sangria (retirada) exige gerente. Suprimento (entrada) pode ser feito pelo
operador.

---

## 7. Produtos

**Produtos**:

- nome, marca, categoria, fornecedor;
- volume (ml), EAN, código interno;
- custo, preço, estoque atual, estoque mínimo;
- NCM (padrão `33030010`).

Ao editar, o campo “Estoque atual” só altera o saldo se você mudar o valor. Isso
evita sobrescrever vendas feitas por outro caixa.

Remover um produto faz **soft delete**: ele sai das buscas, mas o histórico de
vendas permanece.

---

## 8. Estoque

**Estoque** mostra:

- itens, valor investido, potencial de venda;
- estoque baixo e esgotados;
- movimentações com saldo após cada lançamento;
- formulário de entrada/saída com motivo.

Use “Ajustar estoque” para compras, perdas, inventário ou correções. Toda
movimentação fica registrada com autor e motivo.

---

## 9. Clientes

**Clientes**:

- nome, CPF/CNPJ, WhatsApp, e-mail, observações;
- histórico de compras e total gasto;
- atalho para o WhatsApp.

O CPF/CNPJ é validado e não pode duplicar entre clientes ativos.

---

## 10. Financeiro e despesas

**Financeiro**:

- faturamento, custo, lucro, ticket;
- entradas financeiras, despesas e saldo;
- gráficos de vendas por dia, formas de pagamento, custos x faturamento e
  mensal;
- lançamento de despesas (categoria, valor, vencimento, pago/pendente, forma);
- cancelamento de despesa com estorno.

Despesa paga em dinheiro gera saída no caixa se houver sessão aberta.

---

## 11. Relatórios

**Relatórios**:

- total de vendas, itens vendidos, ticket, descontos;
- valor em estoque, potencial, baixo/esgotado;
- produtos mais vendidos;
- formas de pagamento;
- faturamento mensal.

Filtros: dia, semana, mês ou período personalizado (até 366 dias).

---

## 12. Fiscal

Em **Configurações → Documentos fiscais recentes**:

- acompanhe `Na fila`, `Processando`, `Autorizada`, `Rejeitada`, `Cancelada`;
- **Reprocessar** reenfileira rejeições/erros;
- **XML** baixa o arquivo autorizado;
- **Cancelar** envia o evento (motivo ≥ 15 caracteres);
- **Emitir NFC-e do último pedido** faz uma emissão de teste/manual;
- **Consultar SEFAZ** pede status ao conector.

O status do conector aparece como **Online/Offline**. Se estiver offline, as
notas ficam na fila até o conector voltar.

---

## 13. Equipe

**Configurações → Equipe** (owner/admin):

- **Convidar** — cria o usuário no Supabase Auth e envia e-mail.
- **Vincular existente** — para usuário já criado no painel.
- alterar papel e ativar/desativar.

Nunca compartilhe a conta do proprietário. Cada operador deve ter a sua.

---

## 14. Rotina recomendada

### Diária

- Abrir caixa com fundo de troco.
- Conferir estoque crítico antes de abrir a loja.
- Fechar caixa e conferir a diferença.
- Verificar documentos fiscais pendentes/rejeitados.

### Semanal

- Revisar despesas e contas a pagar.
- Conferir produtos sem estoque e mais vendidos.
- Fazer backup dos XMLs/DANFEs.

### Mensal

- Fechar o mês no Financeiro/Relatórios.
- Exportar/guardar XMLs (retenção de 5 anos).
- Revisar acessos da equipe e revogar quem saiu.
- Conferir validade do certificado A1 (Configurações/conector).

---

## 15. O que fazer se algo falhar

| Situação                                   | Ação                                                                              |
| ------------------------------------------ | --------------------------------------------------------------------------------- |
| Internet caiu                              | O PDV não vende offline nesta versão; aguarde a conexão. Não invente venda local. |
| “Caixa fechado”                            | Abra o caixa no topo.                                                             |
| “Estoque insuficiente”                     | Ajuste o estoque ou reduza a quantidade; confira vendas em outra máquina.         |
| “Desconto acima do limite”                 | Peça ao gerente; o limite é por perfil.                                           |
| NFC-e pendente                             | Veja se o conector está online; aguarde ou use Reprocessar.                       |
| NFC-e rejeitada                            | Leia a mensagem em Documentos fiscais; corrija NCM/IE/CSC e reprocesse.           |
| Impressora não imprime                     | Confira `PRINTER_MODE`, nome/IP, driver e o log do conector.                      |
| “Sessão expirada”                          | Faça login novamente.                                                             |
| Tela “Não foi possível carregar a empresa” | Banco/migrations ou vínculo `staff`; chame o responsável técnico.                 |

---

## 16. Privacidade e segurança

- O navegador guarda apenas a sessão do Supabase e a chave pendente da venda
  (`sessionStorage`) para evitar duplicidade.
- Produtos, vendas, clientes e financeiro **não** ficam em `localStorage`.
- O certificado, a senha e o CSC nunca passam pelo navegador.
- Ao sair da máquina, use **Configurações → Sair**.
