# Instalação — verificação e bloqueios

## Estado confirmado em 07/12/2026

- Login no painel Supabase funcionou; projeto `perfumaria`, referência
  `uoadlauxtnywuvgnqtaw`.
- Consulta somente leitura no catálogo remoto: nenhuma tabela em `public` ou
  `private`, nem as funções principais do PDV.
- Nenhuma migration, cadastro comercial ou emissão foi executada no banco real
  durante esta revisão.
- Com sua autorização, os arquivos foram publicados na branch
  `review/pdv-instalacao-segura-20261207`, sem alterar a `main`.
- Dependências PHP conferidas por `composer install` a partir do lockfile.
- TypeScript e o teste de roteamento foram revalidados. Esses resultados não
  substituem a aprovação dos testes de segurança.
- Não existe `fiscal-connector/.env` nem certificado A1 em
  `fiscal-connector/certs/`. Não foram procurados certificados fora dessa pasta.

## Por que a instalação não foi liberada

Os testes de fluxo nominal anteriores passam, mas não eram suficientes para
aprovar uso real. A verificação local adicional reproduz:

1. **RPC fiscal entre empresas:** empresa A consegue enfileirar nota de venda
   da empresa B, quando deveria receber uma recusa.
2. **Pagamento em dinheiro:** uma venda de R$ 10 aceita valor recebido de R$ 1.
3. **Regravar despesa paga:** despesa de R$ 5 gera saída duplicada de R$ 10.
4. **Cancelar despesa paga:** deixa receita indevida de R$ 5, em vez de efeito
   financeiro líquido zero com histórico preservado.
5. **Rejeição de cancelamento fiscal:** marca documento como cancelado em vez
   de preservar a autorização e registrar a rejeição da SEFAZ.

São reproduções em banco **efêmero local** (PGlite), sem chamadas à SEFAZ ou ao
Supabase remoto. Os dados fictícios existem somente na memória desse teste.

```powershell
npm run db:security:check
```

O comando retorna código diferente de zero enquanto as falhas persistirem.
`scripts/apply-supabase.mjs` também verifica esses casos antes de enviar qualquer
SQL remoto, e `db:push` exige o preflight completo. **Não contorne esse bloqueio
colando o bundle no SQL Editor.**

### Locais que precisam de correção

- Migration 06: `public.enqueue_fiscal_document` / helper de enfileiramento
  precisam validar a empresa e o estado da venda no servidor.
- Migration 06: `public.complete_sale` precisa rejeitar valor recebido inferior
  ao aplicado em dinheiro.
- Migration 04: `public.upsert_expense` e `public.cancel_expense` precisam ser
  idempotentes e consistentes com o livro financeiro e os movimentos de caixa.
- Migration 05: `public.fiscal_complete_job` precisa validar o resultado do
  cancelamento, não apenas tratar a conclusão do processamento como aceitação
  da SEFAZ.
- Antes de habilitar emissão real, revisar também a recuperação de timeout:
  o conector hoje gera `cNF`/data de emissão novos a cada tentativa. É necessário
  persistir o XML assinado e consultar a chave/recibo antes de qualquer reenvio,
  para não criar uma segunda identidade fiscal.
- O tratamento de CRT normal ainda usa uma alíquota fixa; não aprovar produção
  sem regras tributárias revisadas com o contador.

## Aplicação pelo Lovable

`AGENTS.md` determina que o esquema seja alterado pelo Lovable, não manualmente
nos arquivos de migrations. Não há conexão MCP do Lovable nesta sessão.

Abra o projeto:

<https://lovable.dev/projects/a87e094c-8fa6-4ff4-8acc-315432e7b7ea>

As mudanças do PDV e os testes estão disponíveis nesta branch de revisão:

<https://github.com/ryuhhero133-sketch/carrinho-no-zap/tree/review/pdv-instalacao-segura-20261207>

A `main` não foi alterada. Uma branch publicada no GitHub não significa que o
Lovable já a selecionou nem que o banco foi instalado. Disponibilize essa branch
no editor pelo fluxo suportado pelo projeto; não faça merge nem publique em
produção antes da revisão. Depois, envie:

> Continue a instalação do PDV Eduardo e Borges sem alterar o layout, as cores,
> a logomarca ou as funcionalidades. Use o Supabase perfumaria, referência
> uoadlauxtnywuvgnqtaw. Não execute o bundle atual antes das correções.
>
> Revise as migrations existentes e corrija os cinco casos reproduzidos em
> scripts/security-preflight.mjs: isolamento de empresa na fila fiscal,
> recebimento em dinheiro inferior ao aplicado, duplicação de saída ao regravar
> despesa, saldo incorreto no cancelamento de despesa e rejeição de cancelamento
> fiscal tratada como sucesso. Exija testes para cada caso e valide toda a
> transação, incluindo estoque, caixa e ledger.
>
> Proteja também bootstrap do proprietário, mudanças de papéis, referências
> entre empresas, concorrência entre venda/fechamento de caixa, ownership dos
> jobs do conector e reapresentação idempotente do XML fiscal após timeout.
> Não configure alíquotas presumidas para produção.
>
> Só aplique o esquema após passar nos testes nominais e de segurança. Não
> insira produtos/clientes/vendas demonstrativos no banco remoto. Não habilite
> emissão ou automação fiscal em produção. Mantenha certificado A1, senha, CSC
> e credenciais administrativas fora do frontend.

## Depois da correção e instalação do banco

1. Verificar as tabelas, policies e RPCs no projeto correto.
2. Configurar a conta real do proprietário, sem senha padrão nem bootstrap
   aberto ao primeiro visitante.
3. Validar o PDV com dados reais autorizados; testes fictícios ficam no ambiente
   local/de homologação.
4. Configurar A1 e senha somente na máquina do conector; informar o CSC pelo
   fluxo seguro e configurar token de dispositivo e impressora.
5. Validar NFC-e em homologação e recuperação de falhas antes de produção.
6. Publicar no Cloudflare somente com autorização, domínio e Auth redirects
   definidos.

Não foram executados envio fiscal, teste de impressora física nem deploy no
Cloudflare nesta revisão.
