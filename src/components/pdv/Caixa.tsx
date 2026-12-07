import { useState, type FormEvent } from "react";
import { Loader2, LockKeyhole, UnlockKeyhole } from "lucide-react";
import { toast } from "sonner";
import { Modal, Stat, btnGhost, btnGold, inputCls } from "./Modal";
import { usePDV } from "@/lib/pdv/store";
import { brl, dateTime } from "@/lib/pdv/format";
import { friendlyError } from "@/lib/pdv/errors";

const movementLabel: Record<string, string> = {
  venda: "Venda em dinheiro",
  suprimento: "Suprimento",
  sangria: "Sangria",
  despesa: "Despesa em dinheiro",
  estorno: "Estorno de venda",
};

export function Caixa({ onClose }: { onClose: () => void }) {
  const { cash, openCashAction, closeCashAction, addCashMovementAction } = usePDV();
  const [opening, setOpening] = useState(0);
  const [counted, setCounted] = useState(cash?.expectedAmount ?? 0);
  const [notes, setNotes] = useState("");
  const [movType, setMovType] = useState<"suprimento" | "sangria">("suprimento");
  const [movAmount, setMovAmount] = useState(0);
  const [movDesc, setMovDesc] = useState("");
  const [busy, setBusy] = useState(false);

  const open = Boolean(cash && cash.status === "open");

  async function handleOpen(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    try {
      await openCashAction(Number(opening) || 0);
      toast.success("Caixa aberto.");
      setOpening(0);
      setCounted(0);
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleClose(event: FormEvent) {
    event.preventDefault();
    if (!cash) return;
    setBusy(true);
    try {
      const summary = await closeCashAction(cash.id, Number(counted) || 0, notes);
      toast.success(`Caixa fechado. Diferença: ${brl(summary.difference ?? 0)}`);
      setNotes("");
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleMovement(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    try {
      await addCashMovementAction(movType, Number(movAmount) || 0, movDesc);
      toast.success(movType === "sangria" ? "Sangria registrada." : "Suprimento registrado.");
      setMovAmount(0);
      setMovDesc("");
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal title="Caixa" onClose={onClose} wide>
      {open && cash ? (
        <>
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-md border border-zap/50 bg-zap/10 px-4 py-2 text-sm">
            <span className="flex items-center gap-2 font-bold text-zap">
              <UnlockKeyhole size={18} /> Caixa aberto
            </span>
            <span className="text-pearl/70">Abertura em {dateTime(cash.openedAt)}</span>
          </div>

          <div className="grid grid-cols-2 gap-2 md:grid-cols-5">
            <Stat label="Abertura" value={brl(cash.openingAmount)} />
            <Stat label="Vendas em dinheiro" value={brl(cash.totals.sales)} />
            <Stat label="Suprimentos" value={brl(cash.totals.suprimentos)} />
            <Stat label="Sangrias" value={brl(cash.totals.sangrias)} />
            <Stat label="Esperado na gaveta" value={brl(cash.expectedAmount)} />
          </div>

          <div className="mt-4 grid gap-4 md:grid-cols-2">
            <form onSubmit={handleMovement} className="rounded-md border border-gold/30 p-3">
              <h3 className="mb-2 font-semibold text-gold">Sangria / suprimento</h3>
              <div className="grid grid-cols-2 gap-2">
                <select
                  className={inputCls}
                  value={movType}
                  onChange={(event) => setMovType(event.target.value as "suprimento" | "sangria")}
                >
                  <option value="suprimento">Suprimento (entrada)</option>
                  <option value="sangria">Sangria (retirada)</option>
                </select>
                <input
                  type="number"
                  min={0.01}
                  step="0.01"
                  className={inputCls}
                  placeholder="Valor"
                  value={movAmount}
                  onChange={(event) => setMovAmount(Number(event.target.value))}
                />
              </div>
              <input
                className={`${inputCls} mt-2`}
                placeholder="Descrição (opcional)"
                value={movDesc}
                onChange={(event) => setMovDesc(event.target.value)}
              />
              <button disabled={busy || movAmount <= 0} className={`${btnGhost} mt-2 w-full`}>
                Registrar
              </button>
            </form>

            <form onSubmit={handleClose} className="rounded-md border border-gold/30 p-3">
              <h3 className="mb-2 font-semibold text-gold">Fechamento</h3>
              <label className="block text-xs text-pearl/70">
                Dinheiro conferido na gaveta
                <input
                  type="number"
                  min={0}
                  step="0.01"
                  className={inputCls}
                  value={counted}
                  onChange={(event) => setCounted(Number(event.target.value))}
                />
              </label>
              <label className="mt-2 block text-xs text-pearl/70">
                Observações
                <input
                  className={inputCls}
                  value={notes}
                  onChange={(event) => setNotes(event.target.value)}
                />
              </label>
              <div className="mt-2 flex items-center justify-between text-sm">
                <span>Diferença</span>
                <b className={counted - cash.expectedAmount === 0 ? "text-zap" : "text-gold-glow"}>
                  {brl(counted - cash.expectedAmount)}
                </b>
              </div>
              <button disabled={busy} className={`${btnGold} mt-2 w-full`}>
                {busy && <Loader2 className="mr-1 inline animate-spin" size={14} />} Fechar caixa
              </button>
            </form>
          </div>

          <h3 className="mt-4 font-semibold text-gold">Movimentações do caixa</h3>
          <div className="mt-2 max-h-64 space-y-1 overflow-auto text-sm">
            {cash.movements.map((movement) => (
              <div
                key={movement.id}
                className="flex flex-wrap justify-between gap-2 border-b border-gold/10 py-1"
              >
                <span>
                  {dateTime(movement.createdAt)} · {movementLabel[movement.type] ?? movement.type}
                  {movement.description ? ` · ${movement.description}` : ""}
                </span>
                <span
                  className={
                    movement.type === "sangria" ||
                    movement.type === "despesa" ||
                    movement.type === "estorno"
                      ? "text-destructive"
                      : "text-zap"
                  }
                >
                  {movement.type === "sangria" ||
                  movement.type === "despesa" ||
                  movement.type === "estorno"
                    ? "-"
                    : "+"}
                  {brl(movement.amount)}
                </span>
              </div>
            ))}
            {cash.movements.length === 0 && (
              <p className="text-pearl/60">Nenhuma movimentação neste caixa.</p>
            )}
          </div>
        </>
      ) : (
        <>
          {cash && (
            <div className="mb-3 rounded-md border border-gold/30 bg-ink/30 p-3 text-sm">
              <div className="flex items-center gap-2 font-bold text-gold">
                <LockKeyhole size={18} /> Caixa fechado
              </div>
              <div className="mt-1 text-pearl/70">
                Esperado {brl(cash.expectedAmount)} · Conferido {brl(cash.countedAmount ?? 0)} ·
                Diferença <b className="text-gold-glow">{brl(cash.difference ?? 0)}</b>
              </div>
            </div>
          )}
          <form onSubmit={handleOpen} className="rounded-md border border-gold/30 p-4">
            <h3 className="mb-2 font-semibold text-gold">Abertura de caixa</h3>
            <label className="block text-xs text-pearl/70">
              Fundo de troco (R$)
              <input
                type="number"
                min={0}
                step="0.01"
                className={inputCls}
                value={opening}
                onChange={(event) => setOpening(Number(event.target.value))}
              />
            </label>
            <button disabled={busy} className={`${btnGold} mt-3 w-full`}>
              {busy && <Loader2 className="mr-1 inline animate-spin" size={14} />} Abrir caixa
            </button>
          </form>
        </>
      )}
    </Modal>
  );
}
