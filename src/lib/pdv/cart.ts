import type { Item, Product } from "./types";

export type CartState = { items: Item[]; message: string };
export type CartAction =
  | { type: "add"; product: Product }
  | { type: "message"; message: string }
  | { type: "update"; update: Item[] | ((items: Item[]) => Item[]) };

/** Uma leitura equivale a uma unidade. O estado mais recente decide o limite. */
export function cartReducer(state: CartState, action: CartAction): CartState {
  if (action.type === "message") return { ...state, message: action.message };
  if (action.type === "update") {
    return {
      ...state,
      items: typeof action.update === "function" ? action.update(state.items) : action.update,
    };
  }

  const product = action.product;
  if (!product.ativo) return { ...state, message: "Produto inativo" };
  if (!Number.isFinite(product.estoque) || product.estoque <= 0) {
    return { ...state, message: `Sem estoque: ${product.nome}` };
  }
  const existing = state.items.find((item) => item.p.id === product.id);
  if ((existing?.qtd ?? 0) + 1 > product.estoque) {
    return { ...state, message: `Estoque máximo disponível: ${product.estoque}` };
  }
  const items = existing
    ? state.items.map((item) =>
        item.p.id === product.id ? { ...item, p: product, qtd: item.qtd + 1 } : item,
      )
    : [...state.items, { p: product, qtd: 1, desc: 0 }];
  return { items, message: `Adicionado: ${product.nome}` };
}
