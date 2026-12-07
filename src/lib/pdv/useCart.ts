import { useCallback, useReducer, type Dispatch, type SetStateAction } from "react";
import { cartReducer } from "./cart";
import type { Item, Product } from "./types";

export function useCart() {
  const [state, dispatch] = useReducer(cartReducer, { items: [], message: "" });
  const add = useCallback((product: Product) => dispatch({ type: "add", product }), []);
  const setCart: Dispatch<SetStateAction<Item[]>> = useCallback(
    (update) => dispatch({ type: "update", update }),
    [],
  );
  const setMsg = useCallback((message: string) => dispatch({ type: "message", message }), []);
  return { cart: state.items, msg: state.message, add, setCart, setMsg };
}
