import { useState, type FormEvent } from "react";
import { toast } from "sonner";
import { Modal, Stat, btnGold, inputCls } from "./Modal";
import { brl, dateTime } from "@/lib/pdv/format";
import { friendlyError } from "@/lib/pdv/errors";
import type { Mov, Product } from "@/lib/pdv/types";

export function Estoque({
  products,
  movs,
  onClose,
  onAdjust,
}: {
  products: Product[];
  movs: Mov[];
  onClose: () => void;
  onAdjust: (productId: string, delta: number, reason: string) => Promise<void>;
}) {
  const [productId, setProductId] = useState(products[0]?.id ?? "");
  const [direction, setDirection] = useState<"entrada" | "saida">("entrada");
  const [quantity, setQuantity] = useState(1);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);

  const lowStock = products.filter(
    (product) => product.estoque > 0 && product.estoque <= product.minimo,
  );
  const zero = products.filter((product) => product.estoque === 0);

  async function handleAdjust(event: FormEvent) {
    event.preventDefault();
    if (!productId || quantity <= 0) return;
    setBusy(true);
    try {
      const delta = direction === "entrada" ? quantity : -quantity;
      await onAdjust(productId, delta, reason || "Ajuste manual no PDV");
      toast.success("Estoque atualizado.");
      setQuantity(1);
      setReason("");
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal title="Estoque" onClose={onClose} wide>
      <div className="grid grid-cols-2 gap-2 md:grid-cols-5">
        <Stat
          label="Itens em estoque"
          value={String(products.reduce((sum, product) => sum + product.estoque, 0))}
        />
        <Stat
          label="Investido"
          value={brl(products.reduce((sum, product) => sum + product.custo * product.estoque, 0))}
        />
        <Stat
          label="Potencial de venda"
          value={brl(products.reduce((sum, product) => sum + product.preco * product.estoque, 0))}
        />
        <Stat label="Estoque baixo" value={String(lowStock.length)} warn={lowStock.length > 0} />
        <Stat label="Esgotados" value={String(zero.length)} warn={zero.length > 0} />
      </div>

      {[...zero, ...lowStock].length > 0 && (
        <div className="mt-3 text-sm text-gold-glow">
          ⚠️{" "}
          {[...zero, ...lowStock]
            .map((product) => `${product.nome} (${product.estoque})`)
            .join(" · ")}
        </div>
      )}

      <form onSubmit={handleAdjust} className="mt-4 rounded-md border border-gold/30 p-3">
        <h3 className="mb-2 font-semibold text-gold">Ajustar estoque</h3>
        <div className="grid gap-2 sm:grid-cols-5">
          <select
            className={`${inputCls} sm:col-span-2`}
            value={productId}
            onChange={(event) => setProductId(event.target.value)}
          >
            {products.map((product) => (
              <option key={product.id} value={product.id}>
                {product.nome} ({product.estoque})
              </option>
            ))}
          </select>
          <select
            className={inputCls}
            value={direction}
            onChange={(event) => setDirection(event.target.value as "entrada" | "saida")}
          >
            <option value="entrada">Entrada</option>
            <option value="saida">Saída</option>
          </select>
          <input
            type="number"
            min={0.001}
            step="0.001"
            className={inputCls}
            value={quantity}
            onChange={(event) => setQuantity(Number(event.target.value))}
          />
          <button disabled={busy || !productId || quantity <= 0} className={btnGold}>
            Aplicar
          </button>
        </div>
        <input
          className={`${inputCls} mt-2`}
          placeholder="Motivo (compra, perda, inventário…)"
          value={reason}
          onChange={(event) => setReason(event.target.value)}
        />
      </form>

      <h3 className="mt-4 font-semibold text-gold">Movimentações</h3>
      <div className="mt-2 max-h-72 space-y-1 overflow-auto text-sm">
        {movs.slice(0, 100).map((movement) => (
          <div
            key={movement.id}
            className="flex flex-wrap justify-between gap-2 border-b border-gold/10 py-1"
          >
            <span>
              {dateTime(movement.data)} · {movement.produto}
              {movement.motivo ? ` · ${movement.motivo}` : ""}
            </span>
            <span className={movement.tipo === "Entrada" ? "text-zap" : "text-gold-glow"}>
              {movement.tipo} {movement.qtd} · saldo {movement.saldo}
            </span>
          </div>
        ))}
        {movs.length === 0 && <p className="text-pearl/60">Sem movimentações ainda.</p>}
      </div>
    </Modal>
  );
}
