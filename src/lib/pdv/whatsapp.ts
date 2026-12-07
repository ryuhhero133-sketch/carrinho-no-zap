import type { Item, Sale } from "./types";
import { brl } from "./format";

export const ZAP = "5581988630470";
export const ZAP_LABEL = "(81) 98863-0470";

export function cartMessage(items: Item[], total: number, forma?: string) {
  const linhas = items
    .map((i) => `• ${i.qtd}x ${i.p.nome} (${i.p.ml}ml) — ${brl(i.p.preco * i.qtd - i.desc)}`)
    .join("\n");
  return `*EDUARDO E BORGES — PERFUMARIA*\n🛍️ Meu carrinho:\n\n${linhas}\n\n*Total: ${brl(total)}*${
    forma ? `\nPagamento: ${forma}` : ""
  }`;
}

export function saleMessage(sale: Sale) {
  const linhas = sale.itens.map((i) => `• ${i.qtd}x ${i.nome} — ${brl(i.total)}`).join("\n");
  const fiscal = sale.fiscal?.accessKey
    ? `\n\nNFC-e ${sale.fiscal.number} · chave ${sale.fiscal.accessKey}`
    : "";
  return `*EDUARDO E BORGES — PERFUMARIA*\n🧾 Pedido #${sale.number}\n\n${linhas}\n\n*Total: ${brl(
    sale.total,
  )}*\nPagamento: ${sale.forma}${fiscal}`;
}

export const zapLink = (msg: string, phone = ZAP) =>
  `https://wa.me/${phone.replace(/\D/g, "")}?text=${encodeURIComponent(msg)}`;
