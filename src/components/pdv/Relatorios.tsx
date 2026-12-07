import { Modal, Stat, Bars } from "./Modal";
import { useReport } from "@/lib/pdv/useReport";
import { brl, num, paymentLabel } from "@/lib/pdv/format";

export function Relatorios({ onClose }: { onClose: () => void }) {
  const report = useReport();
  const data = report.data;
  const topProducts =
    data?.top_products.map((item) => ({ label: item.label, value: item.value })) ?? [];
  const payments =
    data?.payments.map((item) => ({ label: paymentLabel(item.label), value: item.value })) ?? [];
  const monthly = data?.monthly.map((item) => ({ label: item.label, value: item.value })) ?? [];
  const stock = data?.stock;

  return (
    <Modal title="Relatórios" onClose={onClose} wide>
      {report.ui}

      {report.error && (
        <div className="mb-3 rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-sm">
          {report.error}
        </div>
      )}

      <div className="grid grid-cols-2 gap-2 md:grid-cols-4">
        <Stat label="Total de vendas" value={String(data?.totals.sales_count ?? 0)} />
        <Stat label="Itens vendidos" value={num(data?.totals.items_sold ?? 0, 0)} />
        <Stat label="Ticket médio" value={brl(data?.totals.ticket ?? 0)} />
        <Stat label="Descontos" value={brl(data?.totals.discounts ?? 0)} />
      </div>

      <div className="mt-2 grid grid-cols-2 gap-2 md:grid-cols-4">
        <Stat label="Valor em estoque (custo)" value={brl(stock?.invested ?? 0)} />
        <Stat label="Potencial de venda" value={brl(stock?.potential ?? 0)} />
        <Stat label="Estoque baixo" value={String(stock?.low ?? 0)} warn={(stock?.low ?? 0) > 0} />
        <Stat label="Esgotados" value={String(stock?.zero ?? 0)} warn={(stock?.zero ?? 0) > 0} />
      </div>

      {report.loading && <p className="mt-3 text-sm text-pearl/60">Carregando relatório…</p>}

      <div className="mt-5 grid gap-6 md:grid-cols-2">
        <div>
          <h3 className="mb-2 font-semibold text-gold">Produtos mais vendidos (unidades)</h3>
          <Bars data={topProducts} />
        </div>
        <div>
          <h3 className="mb-2 font-semibold text-gold">Formas de pagamento (R$)</h3>
          <Bars data={payments} />
        </div>
        <div className="md:col-span-2">
          <h3 className="mb-2 font-semibold text-gold">Faturamento mensal (R$)</h3>
          <Bars data={monthly} />
        </div>
      </div>
    </Modal>
  );
}
