import { useState, type FormEvent } from "react";
import { toast } from "sonner";
import { Modal, Stat, Bars, btnGold, inputCls } from "./Modal";
import { useReport } from "@/lib/pdv/useReport";
import { brl, dateInput, dateShort, paymentLabel } from "@/lib/pdv/format";
import { friendlyError } from "@/lib/pdv/errors";
import type { ExpenseInput } from "@/lib/pdv/api";
import type { Expense } from "@/lib/pdv/types";

const EXPENSE_STATUS: Record<Expense["status"], string> = {
  paid: "Pago",
  pending: "Pendente",
  cancelled: "Cancelado",
};

export function Financeiro({
  onClose,
  onSaveExpense,
  onCancelExpense,
}: {
  onClose: () => void;
  onSaveExpense: (input: ExpenseInput) => Promise<void>;
  onCancelExpense: (id: string) => Promise<void>;
}) {
  const report = useReport();
  const data = report.data;
  const [expense, setExpense] = useState({
    description: "",
    amount: 0,
    category: "Outros",
    paid: true,
    payment_method: "pix",
    expense_date: dateInput(new Date()),
  });
  const [busy, setBusy] = useState(false);

  const totals = data?.totals;
  const daily = data?.daily.map((item) => ({ label: item.label, value: item.value })) ?? [];
  const payments =
    data?.payments.map((item) => ({ label: paymentLabel(item.label), value: item.value })) ?? [];
  const costs = [
    { label: "Custos", value: totals?.cost ?? 0 },
    { label: "Faturamento", value: totals?.revenue ?? 0 },
  ];
  const monthly = data?.monthly.map((item) => ({ label: item.label, value: item.value })) ?? [];

  async function handleExpense(event: FormEvent) {
    event.preventDefault();
    if (!expense.description.trim() || expense.amount <= 0) return;
    setBusy(true);
    try {
      await onSaveExpense({
        id: "",
        description: expense.description,
        amount: expense.amount,
        category: expense.category,
        paid: expense.paid,
        payment_method: expense.payment_method,
        expense_date: expense.expense_date,
        due_date: "",
        document_number: "",
        notes: "",
      });
      toast.success("Despesa lançada.");
      setExpense({
        description: "",
        amount: 0,
        category: "Outros",
        paid: true,
        payment_method: "pix",
        expense_date: dateInput(new Date()),
      });
      await report.reload();
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleCancel(id: string) {
    if (!window.confirm("Cancelar esta despesa? O lançamento financeiro será estornado.")) return;
    try {
      await onCancelExpense(id);
      toast.success("Despesa cancelada.");
      await report.reload();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  return (
    <Modal title="Financeiro" onClose={onClose} wide>
      {report.ui}

      {report.error && (
        <div className="mb-3 rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-sm">
          {report.error}
        </div>
      )}

      <div className="grid grid-cols-2 gap-2 md:grid-cols-4">
        <Stat label="Faturamento" value={brl(totals?.revenue ?? 0)} />
        <Stat label="Custo mercadorias" value={brl(totals?.cost ?? 0)} />
        <Stat label="Lucro bruto" value={brl(totals?.profit ?? 0)} />
        <Stat label="Ticket médio" value={brl(totals?.ticket ?? 0)} />
      </div>
      <div className="mt-2 grid grid-cols-3 gap-2">
        <Stat label="Entradas financeiras" value={brl(totals?.income ?? 0)} />
        <Stat
          label="Despesas"
          value={brl(totals?.expenses ?? 0)}
          warn={(totals?.expenses ?? 0) > 0}
        />
        <Stat
          label="Saldo do período"
          value={brl(totals?.balance ?? 0)}
          warn={(totals?.balance ?? 0) < 0}
        />
      </div>

      {report.loading && <p className="mt-3 text-sm text-pearl/60">Carregando relatório…</p>}

      <div className="mt-5 grid gap-6 md:grid-cols-2">
        <div>
          <h3 className="mb-2 font-semibold text-gold">Vendas por dia (R$)</h3>
          <Bars data={daily} />
        </div>
        <div>
          <h3 className="mb-2 font-semibold text-gold">Formas de pagamento (R$)</h3>
          <Bars data={payments} />
        </div>
        <div>
          <h3 className="mb-2 font-semibold text-gold">Custos x Faturamento</h3>
          <Bars data={costs} />
        </div>
        <div>
          <h3 className="mb-2 font-semibold text-gold">Faturamento mensal</h3>
          <Bars data={monthly} />
        </div>
      </div>

      <div className="mt-6 grid gap-4 md:grid-cols-2">
        <form onSubmit={handleExpense} className="rounded-md border border-gold/30 p-3">
          <h3 className="mb-2 font-semibold text-gold">Nova despesa</h3>
          <div className="grid gap-2 sm:grid-cols-2">
            <input
              className={`${inputCls} sm:col-span-2`}
              placeholder="Descrição"
              value={expense.description}
              onChange={(event) => setExpense({ ...expense, description: event.target.value })}
            />
            <input
              type="number"
              min={0.01}
              step="0.01"
              className={inputCls}
              placeholder="Valor"
              value={expense.amount}
              onChange={(event) => setExpense({ ...expense, amount: Number(event.target.value) })}
            />
            <input
              className={inputCls}
              placeholder="Categoria"
              list="expense-categories"
              value={expense.category}
              onChange={(event) => setExpense({ ...expense, category: event.target.value })}
            />
            <datalist id="expense-categories">
              {[
                "Aluguel",
                "Energia",
                "Água",
                "Internet",
                "Salários",
                "Marketing",
                "Impostos",
                "Fornecedores",
                "Manutenção",
                "Outros",
              ].map((category) => (
                <option key={category} value={category} />
              ))}
            </datalist>
            <select
              className={inputCls}
              value={expense.payment_method}
              onChange={(event) => setExpense({ ...expense, payment_method: event.target.value })}
            >
              <option value="pix">PIX</option>
              <option value="dinheiro">Dinheiro</option>
              <option value="debito">Débito</option>
              <option value="credito">Crédito</option>
              <option value="boleto">Boleto</option>
              <option value="transferencia">Transferência</option>
              <option value="outro">Outro</option>
            </select>
            <input
              type="date"
              className={inputCls}
              value={expense.expense_date}
              onChange={(event) => setExpense({ ...expense, expense_date: event.target.value })}
            />
            <label className="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                checked={expense.paid}
                onChange={(event) => setExpense({ ...expense, paid: event.target.checked })}
              />
              Já paga
            </label>
          </div>
          <button
            disabled={busy || !expense.description.trim() || expense.amount <= 0}
            className={`${btnGold} mt-2 w-full`}
          >
            Lançar despesa
          </button>
        </form>

        <div className="rounded-md border border-gold/30 p-3">
          <h3 className="mb-2 font-semibold text-gold">Despesas do período</h3>
          <div className="max-h-64 space-y-1 overflow-auto text-sm">
            {(data?.expenses ?? []).map((item) => (
              <div
                key={item.id}
                className="flex flex-wrap items-center justify-between gap-2 border-b border-gold/10 py-1"
              >
                <div>
                  <div>{item.description}</div>
                  <div className="text-xs text-pearl/50">
                    {item.category} · {dateShort(item.expenseDate)} · {EXPENSE_STATUS[item.status]}
                  </div>
                </div>
                <div className="flex items-center gap-2">
                  <span className="text-gold-glow">{brl(item.amount)}</span>
                  {item.status !== "cancelled" && (
                    <button className="text-destructive" onClick={() => void handleCancel(item.id)}>
                      Cancelar
                    </button>
                  )}
                </div>
              </div>
            ))}
            {(data?.expenses ?? []).length === 0 && (
              <p className="text-pearl/60">Nenhuma despesa no período.</p>
            )}
          </div>
        </div>
      </div>
    </Modal>
  );
}
