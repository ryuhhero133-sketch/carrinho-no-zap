import { useState, useEffect } from "react";
import { CreditCard, Download, Loader2, MessageCircle, Printer, ReceiptText } from "lucide-react";
import { toast } from "sonner";
import { Modal, Stat, btnGhost, btnGold, inputCls } from "./Modal";
import { Receipt } from "./Receipt";
import { useAuth } from "@/lib/auth";
import { usePDV } from "@/lib/pdv/store";
import {
  downloadSaleXml,
  fetchPrintJob,
  type CheckoutPaymentInput,
  type PrintJobStatus,
} from "@/lib/pdv/api";
import { friendlyError } from "@/lib/pdv/errors";
import { brl, paymentLabel, uuid } from "@/lib/pdv/format";
import { saleMessage, zapLink } from "@/lib/pdv/whatsapp";
import type { Client, Item, Sale } from "@/lib/pdv/types";

const FORMAS = [
  "Dinheiro",
  "PIX",
  "Cartão de débito",
  "Cartão de crédito",
  "Pagamento misto",
] as const;
const PENDING_KEY = "eb-pdv-pending-sale";

function cartFingerprint(cart: Item[]) {
  return JSON.stringify(
    cart
      .map((item) => [item.p.id, item.qtd, Number(item.desc) || 0])
      .sort((a, b) => String(a[0]).localeCompare(String(b[0]))),
  );
}

function initialIdempotencyKey(cart: Item[]) {
  try {
    const stored = sessionStorage.getItem(PENDING_KEY);
    if (stored) {
      const parsed = JSON.parse(stored) as { fingerprint?: string; key?: string };
      if (parsed.fingerprint === cartFingerprint(cart) && typeof parsed.key === "string") {
        return parsed.key;
      }
    }
  } catch {
    // sessionStorage indisponível: gera uma chave nova.
  }
  return uuid();
}

export function Pagamento({
  total,
  cart,
  clients,
  onClose,
  onFinish,
  onNew,
}: {
  total: number;
  cart: Item[];
  clients: Client[];
  onClose: () => void;
  onFinish: (input: {
    idempotencyKey: string;
    items: { productId: string; quantity: number; discount: number }[];
    payments: CheckoutPaymentInput[];
    customerId: string | null;
    discount: number;
    notes: string;
  }) => Promise<Sale>;
  onNew: () => void;
}) {
  const { org, settings } = useAuth();
  const { cashOpen, queuePrintAction } = usePDV();
  const [forma, setForma] = useState<(typeof FORMAS)[number]>("Dinheiro");
  const [recebido, setRecebido] = useState(total);
  const [desc, setDesc] = useState(0);
  const [misto, setMisto] = useState({ Dinheiro: 0, PIX: 0, Cartão: 0 });
  const [cliente, setCliente] = useState("");
  const [installments, setInstallments] = useState(1);
  const [sale, setSale] = useState<Sale | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [idempotencyKey, setIdempotencyKey] = useState(() => initialIdempotencyKey(cart));
  const [printJob, setPrintJob] = useState<PrintJobStatus | null>(null);

  useEffect(() => {
    if (!printJob || printJob.status === "done" || printJob.status === "error") return;
    let active = true;
    let ticks = 0;
    let timer: ReturnType<typeof setInterval> | undefined;
    const poll = async () => {
      ticks += 1;
      try {
        const job = await fetchPrintJob(printJob.id);
        if (active) setPrintJob(job);
      } catch {
        // O job pode ainda não estar visível; tenta de novo no próximo ciclo.
      }
      if (ticks >= 60) {
        active = false;
        if (timer) clearInterval(timer);
      }
    };
    timer = setInterval(() => void poll(), 2000);
    void poll();
    return () => {
      active = false;
      if (timer) clearInterval(timer);
    };
  }, [printJob?.id, printJob?.status]);

  useEffect(() => {
    try {
      sessionStorage.setItem(
        PENDING_KEY,
        JSON.stringify({ key: idempotencyKey, fingerprint: cartFingerprint(cart) }),
      );
    } catch {
      // Sem sessionStorage, a venda continua protegida pelo idempotency_key em memória.
    }
  }, [idempotencyKey, cart]);

  const final = Math.max(0, total - (Number(desc) || 0));
  const mixedTotal = misto.Dinheiro + misto.PIX + misto.Cartão;
  const pago =
    forma === "Pagamento misto" ? mixedTotal : forma === "Dinheiro" ? Number(recebido) || 0 : final;
  const troco = Math.max(0, pago - final);
  const ok =
    cashOpen &&
    (forma === "Pagamento misto"
      ? Math.abs(mixedTotal - final) <= 0.01 && mixedTotal > 0
      : forma === "Dinheiro"
        ? Number(recebido) >= final - 0.001
        : final > 0);
  const cli = clients.find((client) => client.id === cliente);

  function buildPayments(): CheckoutPaymentInput[] {
    if (forma === "Pagamento misto") {
      return Object.entries(misto)
        .filter(([, value]) => Number(value) > 0)
        .map(([key, value]) => ({
          method: key === "Dinheiro" ? "dinheiro" : key === "PIX" ? "pix" : "credito",
          amount: Number(value),
          tendered: Number(value),
          installments: key === "Cartão" ? installments : 1,
        }));
    }

    const method =
      forma === "Dinheiro"
        ? "dinheiro"
        : forma === "PIX"
          ? "pix"
          : forma === "Cartão de débito"
            ? "debito"
            : "credito";

    return [
      {
        method,
        amount: final,
        tendered: method === "dinheiro" ? Number(recebido) || 0 : final,
        installments: method === "credito" ? installments : 1,
      },
    ];
  }

  async function handleConfirm() {
    if (!ok || cart.length === 0) return;
    setBusy(true);
    setError("");
    try {
      const result = await onFinish({
        idempotencyKey,
        items: cart.map((item) => ({
          productId: item.p.id,
          quantity: item.qtd,
          discount: item.desc,
        })),
        payments: buildPayments(),
        customerId: cliente || null,
        discount: Number(desc) || 0,
        notes: "",
      });
      setSale(result);
      try {
        sessionStorage.removeItem(PENDING_KEY);
      } catch {
        // ok
      }
      toast.success(`Venda #${result.number} finalizada.`);
    } catch (caught) {
      const message = friendlyError(caught);
      setError(message);
      toast.error(message);
      // Mantém a mesma chave: se a venda foi gravada e a resposta se perdeu,
      // o servidor devolve a venda existente em vez de duplicar.
    } finally {
      setBusy(false);
    }
  }

  function handleNew() {
    setIdempotencyKey(uuid());
    try {
      sessionStorage.removeItem(PENDING_KEY);
    } catch {
      // ok
    }
    setSale(null);
    setForma("Dinheiro");
    setDesc(0);
    setMisto({ Dinheiro: 0, PIX: 0, Cartão: 0 });
    setCliente("");
    setInstallments(1);
    setPrintJob(null);
    onNew();
  }

  async function handleThermal() {
    if (!sale) return;
    try {
      const jobId = await queuePrintAction(sale.id, "receipt", { copies: 1 });
      setPrintJob({
        id: jobId,
        status: "queued",
        kind: "receipt",
        attempts: 0,
        lastError: "",
      });
      toast.success("Enviado para a impressora Elgin. Aguardando o conector da loja.");
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleXml() {
    if (!sale) return;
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

  if (!org) return null;

  return (
    <Modal title={sale ? `Venda #${sale.number} finalizada` : "Pagamento"} onClose={onClose} wide>
      {!sale ? (
        <div className="space-y-4">
          {!cashOpen && (
            <div className="rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-sm">
              O caixa está fechado. Feche este modal e clique em “Caixa fechado” no topo para abrir
              o caixa antes de finalizar.
            </div>
          )}

          <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
            {FORMAS.map((option) => (
              <button
                key={option}
                onClick={() => setForma(option)}
                className={`rounded-md border px-2 py-2 text-sm ${
                  forma === option
                    ? "gold-bar font-bold text-ink"
                    : "border-gold/50 hover:bg-violet"
                }`}
              >
                {option}
              </button>
            ))}
          </div>

          <div className="grid gap-2 sm:grid-cols-2">
            <label className="block text-sm">
              Desconto na venda (R$)
              <input
                type="number"
                min={0}
                step="0.01"
                className={inputCls}
                value={desc}
                onChange={(event) => setDesc(Number(event.target.value))}
              />
            </label>
            <label className="block text-sm">
              Cliente (opcional)
              <select
                className={inputCls}
                value={cliente}
                onChange={(event) => setCliente(event.target.value)}
              >
                <option value="">Consumidor final</option>
                {clients.map((client) => (
                  <option key={client.id} value={client.id}>
                    {client.nome}
                  </option>
                ))}
              </select>
            </label>
          </div>

          {forma === "Dinheiro" && (
            <label className="block text-sm">
              Valor recebido (R$)
              <input
                type="number"
                min={0}
                step="0.01"
                className={inputCls}
                value={recebido}
                onChange={(event) => setRecebido(Number(event.target.value))}
              />
            </label>
          )}

          {forma === "Pagamento misto" && (
            <div className="grid grid-cols-3 gap-2">
              {(Object.keys(misto) as (keyof typeof misto)[]).map((key) => (
                <label key={key} className="text-sm">
                  {key}
                  <input
                    type="number"
                    min={0}
                    step="0.01"
                    className={inputCls}
                    value={misto[key]}
                    onChange={(event) =>
                      setMisto({ ...misto, [key]: Number(event.target.value) || 0 })
                    }
                  />
                </label>
              ))}
            </div>
          )}

          {(forma === "Cartão de crédito" || (forma === "Pagamento misto" && misto.Cartão > 0)) && (
            <label className="block text-sm">
              Parcelas no crédito
              <select
                className={inputCls}
                value={installments}
                onChange={(event) => setInstallments(Number(event.target.value))}
              >
                {Array.from({ length: 12 }, (_, index) => index + 1).map((number) => (
                  <option key={number} value={number}>
                    {number}x
                  </option>
                ))}
              </select>
            </label>
          )}

          <div className="grid grid-cols-3 gap-2">
            <Stat label="Total" value={brl(final)} />
            <Stat label="Pago" value={brl(pago)} />
            <Stat label="Troco" value={brl(troco)} />
          </div>

          {error && (
            <div className="rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-sm">
              {error}
            </div>
          )}

          <button
            disabled={!ok || busy}
            className={`${btnGold} flex w-full items-center justify-center gap-2`}
            onClick={() => void handleConfirm()}
          >
            {busy ? <Loader2 className="animate-spin" size={18} /> : <CreditCard size={18} />}
            Confirmar pagamento e finalizar venda
          </button>
        </div>
      ) : (
        <div className="space-y-3">
          <Receipt sale={sale} org={org} footer={settings.receipt_footer ?? ""} />

          <div className="flex flex-wrap gap-2">
            <button
              className={btnGold}
              disabled={printJob?.status === "queued" || printJob?.status === "processing"}
              onClick={() => void handleThermal()}
            >
              <ReceiptText className="mr-1 inline" size={16} /> Imprimir na Elgin
            </button>
            <button className={btnGhost} onClick={() => window.print()}>
              <Printer className="mr-1 inline" size={16} /> Imprimir comprovante (navegador)
            </button>
            {sale.fiscalStatus === "authorized" && (
              <button className={btnGhost} onClick={() => void handleXml()}>
                <Download className="mr-1 inline" size={16} /> Baixar XML
              </button>
            )}
            <a
              className="rounded-md bg-zap px-4 py-2 font-bold text-ink"
              target="_blank"
              rel="noreferrer"
              href={zapLink(
                saleMessage(sale),
                cli?.whatsapp ? `55${cli.whatsapp.replace(/\D/g, "")}` : undefined,
              )}
            >
              <MessageCircle className="mr-1 inline" size={16} /> Enviar pelo Zap
            </a>
            <button className={btnGold} onClick={handleNew}>
              Nova venda
            </button>
          </div>

          <p className="text-xs text-pearl/50">
            A impressão térmica e a emissão da NFC-e são processadas pelo conector local. O
            comprovante do navegador não substitui o DANFE NFC-e.
          </p>

          {printJob && (
            <div
              className={`flex items-start gap-2 rounded-md border px-3 py-2 text-sm ${
                printJob.status === "done"
                  ? "border-zap/60 bg-zap/10 text-zap"
                  : printJob.status === "error"
                    ? "border-destructive/60 bg-destructive/15 text-pearl"
                    : "border-gold/50 bg-gold/10 text-gold-glow"
              }`}
            >
              {printJob.status === "queued" && (
                <span>
                  Impressão enviada (job #{printJob.id}). Aguardando o conector da loja buscar a
                  fila. Se ficar assim, abra o conector na máquina da loja.
                </span>
              )}
              {printJob.status === "processing" && (
                <span>
                  <Loader2 className="mr-1 inline animate-spin" size={14} /> Imprimindo na Elgin…
                </span>
              )}
              {printJob.status === "done" && <span>Impresso na Elgin.</span>}
              {printJob.status === "error" && (
                <span>
                  A impressora não aceitou o job. {printJob.lastError || "Veja o log do conector."}
                </span>
              )}
            </div>
          )}

          {sale.pagamentos.length > 0 && (
            <div className="text-xs text-pearl/60">
              Pagamento:{" "}
              {sale.pagamentos.map((payment) => paymentLabel(payment.method)).join(" + ")}
              {sale.troco > 0 ? ` · troco ${brl(sale.troco)}` : ""}
            </div>
          )}
        </div>
      )}
    </Modal>
  );
}
