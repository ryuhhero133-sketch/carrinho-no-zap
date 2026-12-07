export type Product = { id: string; nome: string; marca: string; categoria: string; ml: number; barras: string; codigo: string; custo: number; preco: number; estoque: number; minimo: number; fornecedor: string; ncm: string; ativo: boolean };
export type Item = { p: Product; qtd: number; desc: number };
export type Sale = { id: string; data: string; itens: { nome: string; qtd: number; preco: number; custo: number }[]; total: number; forma: string; cliente?: string | undefined };
export type Client = { id: string; nome: string; cpf: string; whatsapp: string; email: string; obs: string };
export type Mov = { data: string; produto: string; tipo: "Entrada" | "Saída"; qtd: number };

export const ZAP = "5581988630470";
export const ZAP_LABEL = "(81) 98863-0470";
export const brl = (v: number) => v.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
export const uid = () => Math.random().toString(36).slice(2, 9);

const mk = (nome: string, marca: string, categoria: string, ml: number, barras: string, codigo: string, custo: number, preco: number, estoque: number): Product =>
  ({ id: codigo, nome, marca, categoria, ml, barras, codigo, custo, preco, estoque, minimo: 3, fornecedor: "Distribuidora PE", ncm: "3303.00.10", ativo: true });

export const SEED: Product[] = [
  mk("Lumière Rose Eau de Parfum", "Maison B", "Feminino", 100, "7891000000011", "001", 120, 289.9, 12),
  mk("Noir Absolu Eau de Parfum", "Maison B", "Masculino", 100, "7891000000028", "002", 140, 329.9, 8),
  mk("Ambre Doré Extrait", "Eduardo & Borges", "Unissex", 50, "7891000000035", "003", 160, 389.9, 5),
  mk("Fleur de Lys Eau de Toilette", "Atelier Sud", "Feminino", 75, "7891000000042", "004", 70, 179.9, 2),
  mk("Bois Sauvage Eau de Toilette", "Atelier Sud", "Masculino", 100, "7891000000059", "005", 80, 199.9, 0),
  mk("Body Splash Vanille", "Doux", "Cosméticos", 200, "7891000000066", "006", 25, 69.9, 30),
  mk("Hidratante Perfumado Oud", "Doux", "Cosméticos", 250, "7891000000073", "007", 30, 89.9, 15),
];

export function load<T>(k: string, d: T): T { try { const v = localStorage.getItem("eb_" + k); return v ? JSON.parse(v) : d; } catch { return d; } }
export function save(k: string, v: unknown) { localStorage.setItem("eb_" + k, JSON.stringify(v)); }

export function cartMessage(items: Item[], total: number, forma?: string) {
  const linhas = items.map((i) => `• ${i.qtd}x ${i.p.nome} (${i.p.ml}ml) — ${brl(i.p.preco * i.qtd - i.desc)}`).join("\n");
  return `*EDUARDO E BORGES — PERFUMARIA*\n🛍️ Meu carrinho:\n\n${linhas}\n\n*Total: ${brl(total)}*${forma ? `\nPagamento: ${forma}` : ""}`;
}
export const zapLink = (msg: string, phone = ZAP) => `https://wa.me/${phone}?text=${encodeURIComponent(msg)}`;
