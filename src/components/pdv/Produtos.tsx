import { useState, type FormEvent } from "react";
import { toast } from "sonner";
import { Modal, btnGold, inputCls } from "./Modal";
import { brl } from "@/lib/pdv/format";
import { friendlyError } from "@/lib/pdv/errors";
import type { ProductInput } from "@/lib/pdv/api";
import type { Product } from "@/lib/pdv/types";

type FormState = Product;

const EMPTY: FormState = {
  id: "",
  nome: "",
  marca: "",
  categoria: "Feminino",
  ml: 100,
  barras: "",
  codigo: "",
  custo: 0,
  preco: 0,
  estoque: 0,
  minimo: 3,
  fornecedor: "",
  ncm: "33030010",
  ativo: true,
  unidade: "UN",
  cfop: "5102",
  csosn: "102",
  origem: 0,
};

export function Produtos({
  products,
  onClose,
  onSave,
  onRemove,
}: {
  products: Product[];
  onClose: () => void;
  onSave: (input: ProductInput) => Promise<void>;
  onRemove: (id: string) => Promise<void>;
}) {
  const [form, setForm] = useState<FormState>(EMPTY);
  const [query, setQuery] = useState("");
  const [busy, setBusy] = useState(false);
  const [stockDirty, setStockDirty] = useState(true);

  const margem = form.custo ? ((form.preco - form.custo) / form.custo) * 100 : 0;

  const fields: [keyof FormState, string, string][] = [
    ["nome", "Nome", "text"],
    ["marca", "Marca", "text"],
    ["categoria", "Categoria", "text"],
    ["ml", "Volume (ml)", "number"],
    ["barras", "Código de barras", "text"],
    ["codigo", "Código interno", "text"],
    ["custo", "Preço de custo", "number"],
    ["preco", "Preço de venda", "number"],
    ["estoque", "Estoque atual", "number"],
    ["minimo", "Estoque mínimo", "number"],
    ["fornecedor", "Fornecedor", "text"],
    ["ncm", "NCM", "text"],
  ];

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (!form.nome.trim()) return;
    setBusy(true);
    try {
      await onSave({
        id: form.id,
        name: form.nome,
        brand: form.marca,
        category: form.categoria,
        supplier: form.fornecedor,
        volume_ml: Number(form.ml) || 0,
        barcode: form.barras,
        internal_code: form.codigo,
        cost_price: Number(form.custo) || 0,
        sale_price: Number(form.preco) || 0,
        stock: stockDirty ? Number(form.estoque) || 0 : null,
        min_stock: Number(form.minimo) || 0,
        ncm: form.ncm,
        active: form.ativo,
      });
      toast.success(form.id ? "Produto atualizado." : "Produto cadastrado.");
      setForm(EMPTY);
      setStockDirty(true);
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleRemove(product: Product) {
    if (!window.confirm(`Remover o produto ${product.nome}?`)) return;
    try {
      await onRemove(product.id);
      toast.success("Produto removido.");
      if (form.id === product.id) {
        setForm(EMPTY);
        setStockDirty(true);
      }
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  function edit(product: Product) {
    setForm(product);
    setStockDirty(false);
  }

  return (
    <Modal title="Produtos" onClose={onClose} wide>
      <form className="grid gap-2 sm:grid-cols-4" onSubmit={handleSubmit}>
        {fields.map(([key, label, type]) => (
          <label key={key} className="text-xs">
            {label}
            <input
              type={type}
              step={type === "number" ? "0.01" : undefined}
              className={inputCls}
              value={String(form[key] ?? "")}
              autoComplete={key === "barras" ? "off" : undefined}
              onKeyDown={(event) => {
                if (key === "barras" && event.key === "Enter") {
                  // O Enter enviado pela pistola não deve salvar um cadastro incompleto.
                  event.preventDefault();
                  const inputs = Array.from(event.currentTarget.form?.elements ?? []);
                  const next = inputs[inputs.indexOf(event.currentTarget) + 1];
                  if (next instanceof HTMLInputElement) next.focus();
                }
              }}
              onChange={(event) => {
                if (key === "estoque") setStockDirty(true);
                setForm({
                  ...form,
                  [key]: type === "number" ? Number(event.target.value) : event.target.value,
                });
              }}
            />
          </label>
        ))}
        <label className="flex items-center gap-2 text-sm">
          <input
            type="checkbox"
            checked={form.ativo}
            onChange={(event) => setForm({ ...form, ativo: event.target.checked })}
          />
          Ativo
        </label>
        <div className="text-sm">
          Margem: <b className="text-gold-glow">{margem.toFixed(1)}%</b>
        </div>
        <button disabled={busy} className={btnGold}>
          {form.id ? "Salvar alterações" : "Cadastrar produto"}
        </button>
        {form.id && (
          <button
            type="button"
            className="rounded-md border border-gold/50 px-3 py-2 text-sm text-pearl/70"
            onClick={() => {
              setForm(EMPTY);
              setStockDirty(true);
            }}
          >
            Novo produto
          </button>
        )}
      </form>

      <p className="mt-2 text-xs text-pearl/50">
        Categorias, marcas e fornecedores são criados automaticamente e reaproveitados entre
        produtos. O estoque só é alterado quando você edita o campo “Estoque atual”.
      </p>

      <input
        className={`${inputCls} mt-4`}
        placeholder="Pesquisar produto"
        value={query}
        onChange={(event) => setQuery(event.target.value)}
      />

      <table className="mt-2 w-full text-sm">
        <thead className="text-left text-gold">
          <tr>
            <th>Produto</th>
            <th>Código</th>
            <th>Preço</th>
            <th>Estoque</th>
            <th />
          </tr>
        </thead>
        <tbody>
          {products
            .filter((product) => product.nome.toLowerCase().includes(query.toLowerCase()))
            .map((product) => (
              <tr key={product.id} className="border-b border-gold/10">
                <td className="py-1.5">
                  {product.nome}{" "}
                  <span className="text-pearl/50">
                    {product.marca} · {product.ml}ml {!product.ativo && "· inativo"}
                  </span>
                </td>
                <td>{product.codigo || product.barras || "—"}</td>
                <td>{brl(product.preco)}</td>
                <td className={product.estoque <= product.minimo ? "text-gold-glow" : ""}>
                  {product.estoque}
                </td>
                <td className="space-x-2 text-right">
                  <button className="text-gold" onClick={() => edit(product)}>
                    Editar
                  </button>
                  <button className="text-destructive" onClick={() => void handleRemove(product)}>
                    Remover
                  </button>
                </td>
              </tr>
            ))}
        </tbody>
      </table>
      {products.length === 0 && (
        <p className="mt-3 text-sm text-pearl/60">
          Nenhum produto cadastrado. Cadastre o primeiro acima para começar.
        </p>
      )}
    </Modal>
  );
}
