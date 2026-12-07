import { createFileRoute } from "@tanstack/react-router";
import { useEffect, useRef, useState } from "react";
import {
  Barcode,
  Calendar,
  Clock,
  CreditCard,
  FileText,
  LineChart,
  MessageCircle,
  Package,
  Search,
  Settings,
  ShoppingCart,
  Trash2,
  Users,
  XCircle,
} from "lucide-react";
import { Toaster } from "sonner";
import { Logo } from "@/components/pdv/Logo";
import { AuthProvider, useAuth } from "@/lib/auth";
import { AuthGate } from "@/components/pdv/AuthGate";
import { PDVProvider, usePDV } from "@/lib/pdv/store";
import { findProductForScan, type CheckoutInput } from "@/lib/pdv/api";
import { useCart } from "@/lib/pdv/useCart";
import { normalizeScan } from "@/lib/pdv/scanner";
import { friendlyError } from "@/lib/pdv/errors";
import { brl } from "@/lib/pdv/format";
import { cartMessage, zapLink, ZAP_LABEL } from "@/lib/pdv/whatsapp";
import { Pagamento } from "@/components/pdv/Pagamento";
import { Consulta } from "@/components/pdv/Consulta";
import { Clientes } from "@/components/pdv/Clientes";
import { Produtos } from "@/components/pdv/Produtos";
import { Estoque } from "@/components/pdv/Estoque";
import { Financeiro } from "@/components/pdv/Financeiro";
import { Relatorios } from "@/components/pdv/Relatorios";
import { Config } from "@/components/pdv/Config";
import { Caixa } from "@/components/pdv/Caixa";

export const Route = createFileRoute("/")({
  head: () => ({
    meta: [
      { title: "Eduardo e Borges Perfumaria — PDV v2.0" },
      { name: "description", content: "Frente de caixa da Eduardo e Borges Perfumaria." },
    ],
  }),
  component: PDVApp,
});

type View =
  | null
  | "pagamento"
  | "consulta"
  | "clientes"
  | "produtos"
  | "estoque"
  | "financeiro"
  | "relatorios"
  | "config"
  | "caixa";

function PDVApp() {
  return (
    <AuthProvider>
      <AuthGate>
        <PDVProvider>
          <PDV />
        </PDVProvider>
      </AuthGate>
    </AuthProvider>
  );
}

function PDV() {
  const { staff, org } = useAuth();
  const {
    products,
    clients,
    sales,
    movs,
    cashOpen,
    loading,
    error,
    refreshAll,
    checkout,
    cancelSaleAction,
    saveProductAction,
    deleteProductAction,
    adjustStockAction,
    saveCustomerAction,
    deleteCustomerAction,
    saveExpenseAction,
    cancelExpenseAction,
  } = usePDV();

  const { cart, msg, add, setCart, setMsg } = useCart();
  const [query, setQuery] = useState("");
  const [view, setView] = useState<View>(null);
  const [now, setNow] = useState<Date | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const scanQueue = useRef<Promise<void>>(Promise.resolve());
  const scanEpoch = useRef(0);
  const pendingScans = useRef(0);

  useEffect(() => {
    return () => {
      scanEpoch.current += 1;
    };
  }, []);

  useEffect(() => {
    setNow(new Date());
    const timer = setInterval(() => setNow(new Date()), 1000);
    return () => clearInterval(timer);
  }, []);

  useEffect(() => {
    if (!view) inputRef.current?.focus();
  }, [view, cart]);

  const qtdTotal = cart.reduce((sum, item) => sum + item.qtd, 0);
  const subtotal = cart.reduce((sum, item) => sum + item.p.preco * item.qtd, 0);
  const descontos = cart.reduce((sum, item) => sum + item.desc, 0);
  const total = subtotal - descontos;
  const last = cart[cart.length - 1];

  function scan(event: React.FormEvent) {
    event.preventDefault();
    const needle = normalizeScan(query);
    if (!needle) return;
    setQuery("");
    inputRef.current?.focus();
    const epoch = scanEpoch.current;
    const orgId = org?.id ?? "";
    pendingScans.current += 1;
    const perform = async () => {
      try {
        if (epoch !== scanEpoch.current) return;
        const product = await findProductForScan(orgId, needle);
        if (epoch !== scanEpoch.current) return;
        if (product) add(product);
        else setMsg("Produto não encontrado. Cadastre o código em Produtos.");
      } catch (caught) {
        if (epoch === scanEpoch.current) setMsg(friendlyError(caught));
      } finally {
        pendingScans.current -= 1;
      }
    };
    // Leituras rápidas são processadas em ordem, sem perder ou duplicar eventos.
    scanQueue.current = scanQueue.current.then(perform, perform);
  }

  async function finish(input: CheckoutInput) {
    const sale = await checkout(input);
    scanEpoch.current += 1;
    setCart([]);
    setMsg(`Venda #${sale.number} finalizada`);
    return sale;
  }

  const filtered =
    query.length > 1
      ? products
          .filter(
            (product) =>
              product.ativo &&
              (product.nome.toLowerCase().includes(query.toLowerCase()) ||
                product.barras.includes(query) ||
                product.codigo.toLowerCase().includes(query.toLowerCase())),
          )
          .slice(0, 5)
      : [];

  const menu: [string, typeof ShoppingCart, () => void][] = [
    [
      "Nova Venda",
      ShoppingCart,
      () => {
        scanEpoch.current += 1;
        setCart([]);
        setMsg("Nova venda iniciada");
      },
    ],
    [
      "Cancelar Item",
      XCircle,
      () => {
        setCart((current) => current.slice(0, -1));
        setMsg("Último item cancelado");
      },
    ],
    [
      "Pagamento",
      CreditCard,
      () => {
        if (pendingScans.current > 0) {
          setMsg("Aguarde a leitura do produto terminar.");
          return;
        }
        if (!cart.length) {
          setMsg("Adicione produtos primeiro");
          return;
        }
        if (!cashOpen) {
          setMsg("Abra o caixa antes de vender");
          setView("caixa");
          return;
        }
        setView("pagamento");
      },
    ],
    ["Consultar Venda", Search, () => setView("consulta")],
    ["Clientes", Users, () => setView("clientes")],
    ["Produtos", Package, () => setView("produtos")],
    ["Estoque", Barcode, () => setView("estoque")],
    ["Financeiro", LineChart, () => setView("financeiro")],
    ["Relatórios", FileText, () => setView("relatorios")],
    ["Configurações", Settings, () => setView("config")],
  ];

  const waMessage = cart.length
    ? cartMessage(cart, total)
    : "Olá! Vim pelo site da Eduardo e Borges Perfumaria 💜";

  return (
    <div className="flex min-h-screen flex-col bg-ink font-sans text-pearl">
      <header className="flex items-center justify-between border-b border-gold/40 bg-plum px-5 py-2">
        <div className="flex items-center gap-3">
          <Logo size={40} />
          <div>
            <div className="font-brand text-2xl leading-none gold-text">EDUARDO E BORGES</div>
            <div className="text-[11px] tracking-[0.5em] text-gold">— PERFUMARIA —</div>
          </div>
        </div>
        <div className="text-right text-sm">
          <div>
            PDV — Vendas <span className="text-gold-glow">v2.0</span>
          </div>
          <div className="text-pearl/60">
            Operador: {staff?.name ?? "—"} ·{" "}
            <button
              onClick={() => setView("caixa")}
              className={cashOpen ? "text-zap hover:underline" : "text-destructive hover:underline"}
            >
              {cashOpen ? "Caixa aberto" : "Caixa fechado"}
            </button>
          </div>
        </div>
      </header>

      {error && (
        <div className="flex items-center justify-between gap-2 border-b border-destructive/40 bg-destructive/15 px-4 py-2 text-xs">
          <span>{error}</span>
          <button className="font-bold text-gold" onClick={() => void refreshAll()}>
            Tentar novamente
          </button>
        </div>
      )}
      {loading && <div className="h-0.5 animate-pulse bg-gold" />}

      <main className="grid flex-1 grid-cols-1 gap-3 p-3 lg:grid-cols-[minmax(0,1fr)_320px]">
        <section className="flex min-h-[420px] flex-col overflow-hidden rounded-lg border border-gold/30 pdv-bg">
          {cart.length === 0 ? (
            <div className="relative flex flex-1 flex-col items-center justify-center gap-2 p-6 text-center">
              <Bottles />
              <Logo size={110} />
              <div className="font-brand text-4xl gold-text md:text-5xl">EDUARDO E BORGES</div>
              <div className="tracking-[0.6em] text-gold">— PERFUMARIA —</div>
              {products.length === 0 && (
                <button
                  onClick={() => setView("produtos")}
                  className="mt-2 text-sm text-gold underline-offset-2 hover:underline"
                >
                  Nenhum produto cadastrado. Cadastre o primeiro em Produtos.
                </button>
              )}
            </div>
          ) : (
            <div className="flex-1 overflow-auto">
              <table className="w-full text-sm">
                <thead className="sticky top-0 bg-violet text-left text-gold">
                  <tr>
                    {["#", "Código", "Descrição", "Qtd", "Unit.", "Desc.", "Subtotal", ""].map(
                      (header) => (
                        <th key={header} className="px-3 py-2">
                          {header}
                        </th>
                      ),
                    )}
                  </tr>
                </thead>
                <tbody>
                  {cart.map((item, index) => (
                    <tr key={item.p.id} className="border-b border-gold/10 odd:bg-ink/30">
                      <td className="px-3 py-2">{index + 1}</td>
                      <td className="px-3">{item.p.codigo || item.p.barras}</td>
                      <td className="px-3 font-medium">
                        {item.p.nome} {item.p.ml}ml
                      </td>
                      <td className="px-3">
                        <input
                          type="number"
                          min={1}
                          max={item.p.estoque}
                          value={item.qtd}
                          onChange={(event) =>
                            setCart((current) =>
                              current.map((entry) =>
                                entry === item
                                  ? {
                                      ...entry,
                                      qtd: Math.min(
                                        Math.max(1, Number(event.target.value) || 1),
                                        Math.max(1, item.p.estoque),
                                      ),
                                    }
                                  : entry,
                              ),
                            )
                          }
                          className="w-14 rounded bg-ink/60 px-1"
                        />
                      </td>
                      <td className="px-3">{brl(item.p.preco)}</td>
                      <td className="px-3">
                        <input
                          type="number"
                          min={0}
                          step="0.01"
                          value={item.desc}
                          onChange={(event) =>
                            setCart((current) =>
                              current.map((entry) =>
                                entry === item
                                  ? { ...entry, desc: Math.max(0, Number(event.target.value) || 0) }
                                  : entry,
                              ),
                            )
                          }
                          className="w-20 rounded bg-ink/60 px-1"
                        />
                      </td>
                      <td className="px-3 font-bold text-gold-glow">
                        {brl(item.p.preco * item.qtd - item.desc)}
                      </td>
                      <td className="px-3">
                        <button
                          aria-label="Remover"
                          onClick={() =>
                            setCart((current) => current.filter((entry) => entry !== item))
                          }
                          className="text-gold hover:text-destructive"
                        >
                          <Trash2 size={16} />
                        </button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          <div className="flex items-center justify-center gap-3 gold-bar py-2 text-3xl font-extrabold text-ink">
            <ShoppingCart size={30} /> {cart.length ? "VENDA EM ANDAMENTO" : "CAIXA LIVRE"}
          </div>
          <form onSubmit={scan} className="relative p-3">
            <label className="flex items-center gap-2 rounded-md border border-gold bg-ink/70 px-3 py-2">
              <Search className="text-gold" size={18} />
              <input
                ref={inputRef}
                aria-label="Informe o produto"
                autoComplete="off"
                autoCapitalize="none"
                spellCheck={false}
                enterKeyHint="search"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder="Informe o Produto (código de barras, código ou nome) + Enter"
                className="w-full bg-transparent outline-hidden placeholder:text-pearl/50"
              />
            </label>
            {filtered.length > 0 && (
              <ul className="absolute bottom-full left-3 right-3 rounded-md border border-gold/40 bg-plum">
                {filtered.map((product) => (
                  <li key={product.id}>
                    <button
                      type="button"
                      onClick={() => {
                        add(product);
                        setQuery("");
                      }}
                      className="flex w-full justify-between px-3 py-2 text-left hover:bg-violet"
                    >
                      <span>
                        {product.nome}{" "}
                        <span className="text-xs text-pearl/50">
                          {product.marca} · {product.ml}ml · estoque {product.estoque}
                        </span>
                      </span>
                      <span className="text-gold">{brl(product.preco)}</span>
                    </button>
                  </li>
                ))}
              </ul>
            )}
            {msg && <p className="mt-1 text-xs text-gold-glow">{msg}</p>}
          </form>
        </section>

        <aside className="flex flex-col gap-2 rounded-lg border border-gold/30 bg-plum p-4">
          <Field label="Preço" value={brl(last?.p.preco ?? 0)} />
          <div className="grid grid-cols-2 gap-2">
            <Field label="Quantidade" value={String(last?.qtd ?? 1)} />
            <Field label="Produtos" value={String(qtdTotal)} />
          </div>
          <Field label="Subtotal" value={brl(subtotal)} />
          <Field label="Descontos" value={brl(descontos)} />
          <div className="font-semibold">Total da Compra</div>
          <div className="rounded-md gold-bar py-3 text-center text-3xl font-extrabold text-ink">
            {brl(total)}
          </div>
          <a
            href={zapLink(waMessage)}
            target="_blank"
            rel="noreferrer"
            className="mt-1 flex items-center justify-center gap-2 rounded-md bg-zap py-3 font-bold text-ink hover:brightness-110"
          >
            <MessageCircle size={20} /> {cart.length ? "Enviar carrinho pro Zap" : "Chamar no Zap"}
          </a>
          <p className="text-center text-xs text-pearl/60">WhatsApp {ZAP_LABEL}</p>
          <div
            className="mt-auto flex justify-between border-t border-gold/30 pt-3 text-sm"
            suppressHydrationWarning
          >
            <span className="flex items-center gap-1">
              <Calendar size={16} className="text-gold" />
              {now?.toLocaleDateString("pt-BR")}
            </span>
            <span className="flex items-center gap-1">
              <Clock size={16} className="text-gold" />
              {now?.toLocaleTimeString("pt-BR")}
            </span>
          </div>
        </aside>
      </main>

      <nav className="grid grid-cols-5 gap-1 bg-plum p-2 lg:grid-cols-10">
        {menu.map(([label, Icon, action]) => (
          <button
            key={label}
            onClick={action}
            className="flex flex-col items-center gap-1 rounded-md border border-gold/50 bg-violet py-2 text-xs font-medium hover:border-gold-glow hover:brightness-125"
          >
            <Icon className="text-gold" size={24} />
            {label}
          </button>
        ))}
      </nav>

      {view === "pagamento" && (
        <Pagamento
          total={total}
          cart={cart}
          clients={clients}
          onClose={() => setView(null)}
          onFinish={finish}
          onNew={() => {
            setCart([]);
            setView(null);
          }}
        />
      )}
      {view === "consulta" && (
        <Consulta
          sales={sales}
          canCancel={
            staff?.role === "owner" || staff?.role === "admin" || staff?.role === "manager"
          }
          onCancelSale={cancelSaleAction}
          onClose={() => setView(null)}
        />
      )}
      {view === "clientes" && (
        <Clientes
          clients={clients}
          sales={sales}
          onSave={saveCustomerAction}
          onRemove={deleteCustomerAction}
          onClose={() => setView(null)}
        />
      )}
      {view === "produtos" && (
        <Produtos
          products={products}
          onSave={saveProductAction}
          onRemove={deleteProductAction}
          onClose={() => setView(null)}
        />
      )}
      {view === "estoque" && (
        <Estoque
          products={products}
          movs={movs}
          onAdjust={adjustStockAction}
          onClose={() => setView(null)}
        />
      )}
      {view === "financeiro" && (
        <Financeiro
          onSaveExpense={saveExpenseAction}
          onCancelExpense={cancelExpenseAction}
          onClose={() => setView(null)}
        />
      )}
      {view === "relatorios" && <Relatorios onClose={() => setView(null)} />}
      {view === "config" && <Config onClose={() => setView(null)} />}
      {view === "caixa" && <Caixa onClose={() => setView(null)} />}

      <Toaster richColors position="top-right" theme="dark" />
    </div>
  );
}

function Field({ label, value }: { label: string; value: string }) {
  return (
    <div>
      <div className="text-sm font-semibold">{label}</div>
      <div className="rounded-md bg-pearl py-1.5 text-center text-xl font-bold text-ink">
        {value}
      </div>
    </div>
  );
}

function Bottles() {
  return (
    <svg
      className="absolute bottom-4 left-4 hidden h-56 opacity-90 md:block"
      viewBox="0 0 160 200"
      aria-hidden
    >
      <defs>
        <linearGradient id="pk" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#e879c9" />
          <stop offset="1" stopColor="#6b1460" />
        </linearGradient>
        <linearGradient id="am" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#ffd77c" stopOpacity=".8" />
          <stop offset="1" stopColor="#8a4b1a" />
        </linearGradient>
      </defs>
      <rect x="30" y="40" width="22" height="20" rx="3" fill="#D4A44E" />
      <path
        d="M10 70 L72 70 L82 140 Q82 190 41 190 Q0 190 0 140 Z"
        fill="url(#pk)"
        stroke="#FFD77C"
      />
      <rect x="105" y="80" width="18" height="18" rx="2" fill="#D4A44E" />
      <rect x="88" y="98" width="52" height="92" rx="8" fill="url(#am)" stroke="#FFD77C" />
    </svg>
  );
}
