import { useState } from "react";
import { Download, Loader2 } from "lucide-react";
import { toast } from "sonner";
import { Modal, btnGhost, inputCls } from "./Modal";
import { downloadSaleXml } from "@/lib/pdv/api";
import { friendlyError } from "@/lib/pdv/errors";
import { brl, dateTime, paymentLabel } from "@/lib/pdv/format";
import type { Sale } from "@/lib/pdv/types";

const FISCAL_LABEL: Record<string, string> = {
  not_required: "sem nota",
  pending: "NFC-e pendente",
  authorized: "NFC-e autorizada",
  rejected: "NFC-e rejeitada",
  cancelled: "NFC-e cancelada",
  contingency: "contingência",
};

export function Consulta({
  sales,
  canCancel,
  onClose,
  onCancelSale,
}: {
  sales: Sale[];
  canCancel: boolean;
  onClose: () => void;
  onCancelSale: (saleId: string, reason: string) => Promise<Sale>;
}) {
  const [query, setQuery] = useState("");
  const [cancelId, setCancelId] = useState("");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);

  const list = sales.filter(
    (sale) =>
      String(sale.number).includes(query.trim()) ||
      sale.id.toLowerCase().includes(query.trim().toLowerCase()) ||
      sale.cliente.toLowerCase().includes(query.toLowerCase()),
  );

  async function handleCancel(sale: Sale) {
    setBusy(true);
    try {
      await onCancelSale(sale.id, reason);
      toast.success(`Venda #${sale.number} cancelada.`);
      setCancelId("");
      setReason("");
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleXml(sale: Sale) {
    try {
      const file = await downloadSaleXml(sale.id);
      const blob = new Blob([file.xml], { type: "application/xml;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = `NFCe-${file.number}-${file.accessKey || sale.number}.xml`;
      link.click();
      URL.revokeObjectURL(url);
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  return (
    <Modal title="Consultar Venda" onClose={onClose} wide>
      <input
        className={inputCls}
        placeholder="Nº da venda, cliente ou ID"
        value={query}
        onChange={(event) => setQuery(event.target.value)}
      />

      <div className="mt-3 space-y-2">
        {list.map((sale) => (
          <div key={sale.id} className="rounded-md border border-gold/30 p-3 text-sm">
            <div className="flex flex-wrap justify-between gap-2">
              <b>
                #{sale.number} · {dateTime(sale.data)}
              </b>
              <span className="text-gold-glow">{brl(sale.total)}</span>
            </div>
            <div className="text-pearl/70">
              {paymentLabel(sale.forma)} · {sale.cliente || "Consumidor final"} ·{" "}
              {sale.itens.map((item) => `${item.qtd}x ${item.nome}`).join(", ")}
            </div>
            <div className="mt-1 flex flex-wrap items-center gap-3 text-xs">
              <span
                className={
                  sale.status === "cancelled"
                    ? "text-destructive"
                    : sale.fiscalStatus === "authorized"
                      ? "text-zap"
                      : "text-pearl/50"
                }
              >
                {sale.status === "cancelled" ? "Venda cancelada" : FISCAL_LABEL[sale.fiscalStatus]}
              </span>
              {sale.cancelReason && (
                <span className="text-destructive">Motivo: {sale.cancelReason}</span>
              )}
              <span className="text-pearl/40">ID {sale.id.slice(0, 8)}</span>

              {sale.fiscalStatus === "authorized" && (
                <button className="text-gold" onClick={() => void handleXml(sale)}>
                  <Download className="mr-1 inline" size={13} /> XML
                </button>
              )}

              {canCancel && sale.status === "completed" && cancelId !== sale.id && (
                <button className="text-destructive" onClick={() => setCancelId(sale.id)}>
                  Cancelar venda
                </button>
              )}
            </div>

            {cancelId === sale.id && (
              <div className="mt-2 flex flex-wrap items-center gap-2">
                <input
                  className={`${inputCls} flex-1`}
                  placeholder="Motivo do cancelamento (mín. 15 caracteres se houver NFC-e autorizada)"
                  value={reason}
                  onChange={(event) => setReason(event.target.value)}
                />
                <button
                  disabled={busy || reason.trim().length < 3}
                  className="rounded-md border border-destructive/60 px-3 py-2 text-sm font-semibold text-destructive"
                  onClick={() => void handleCancel(sale)}
                >
                  {busy && <Loader2 className="mr-1 inline animate-spin" size={14} />} Confirmar
                </button>
                <button
                  className={btnGhost}
                  onClick={() => {
                    setCancelId("");
                    setReason("");
                  }}
                >
                  Voltar
                </button>
              </div>
            )}
          </div>
        ))}
        {list.length === 0 && <p className="text-pearl/60">Nenhuma venda encontrada.</p>}
      </div>
    </Modal>
  );
}
