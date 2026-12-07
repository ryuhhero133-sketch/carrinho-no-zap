import { createFileRoute } from "@tanstack/react-router";
import { useEffect, useMemo, useRef, useState } from "react";
import { ShoppingCart, XCircle, CreditCard, Search, Users, Package, Barcode, LineChart, FileText, Settings, Calendar, Clock, MessageCircle, Trash2 } from "lucide-react";
import { Logo } from "@/components/pdv/Logo";
import { Modal, inputCls, btnGold, btnGhost, Stat, Bars } from "@/components/pdv/Modal";
import { SEED, ZAP_LABEL, brl, uid, load, save, cartMessage, zapLink, type Product, type Item, type Sale, type Client, type Mov } from "@/components/pdv/data";

export const Route = createFileRoute("/")({
  head: () => ({ meta: [{ title: "Eduardo e Borges Perfumaria — PDV v2.0" }, { name: "description", content: "Frente de caixa da Eduardo e Borges Perfumaria." }] }),
  component: PDV,
});

type View = null | "pagamento" | "consulta" | "clientes" | "produtos" | "estoque" | "financeiro" | "relatorios" | "config";

function PDV() {
  const [ready, setReady] = useState(false);
  const [products, setProducts] = useState<Product[]>(SEED);
  const [sales, setSales] = useState<Sale[]>([]);
  const [clients, setClients] = useState<Client[]>([]);
  const [movs, setMovs] = useState<Mov[]>([]);
  const [cart, setCart] = useState<Item[]>([]);
  const [query, setQuery] = useState("");
  const [msg, setMsg] = useState("");
  const [view, setView] = useState<View>(null);
  const [now, setNow] = useState<Date | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    setProducts(load("products", SEED)); setSales(load("sales", [])); setClients(load("clients", [])); setMovs(load("movs", []));
    setReady(true); setNow(new Date());
    const t = setInterval(() => setNow(new Date()), 1000); return () => clearInterval(t);
  }, []);
  useEffect(() => { if (ready) { save("products", products); save("sales", sales); save("clients", clients); save("movs", movs); } }, [ready, products, sales, clients, movs]);
  useEffect(() => { if (!view) inputRef.current?.focus(); }, [view, cart]);

  const qtdTotal = cart.reduce((s, i) => s + i.qtd, 0);
  const subtotal = cart.reduce((s, i) => s + i.p.preco * i.qtd, 0);
  const descontos = cart.reduce((s, i) => s + i.desc, 0);
  const total = subtotal - descontos;
  const last = cart[cart.length - 1];

  function add(p: Product) {
    if (!p.ativo) return setMsg("Produto inativo");
    setCart((c) => { const ex = c.find((i) => i.p.id === p.id); return ex ? c.map((i) => (i === ex ? { ...i, qtd: i.qtd + 1 } : i)) : [...c, { p, qtd: 1, desc: 0 }]; });
    setMsg(`Adicionado: ${p.nome}`);
  }
  function scan(e: React.FormEvent) {
    e.preventDefault(); const q = query.trim().toLowerCase(); if (!q) return;
    const p = products.find((x) => x.barras === q || x.codigo === q) ?? products.find((x) => x.nome.toLowerCase().includes(q));
    if (p) add(p); else setMsg("Produto não encontrado"); setQuery("");
  }
  function finish(forma: string, cliente?: string) {
    const sale: Sale = { id: uid().toUpperCase(), data: new Date().toISOString(), forma, cliente, total, itens: cart.map((i) => ({ nome: i.p.nome, qtd: i.qtd, preco: (i.p.preco * i.qtd - i.desc) / i.qtd, custo: i.p.custo })) };
    setSales((s) => [sale, ...s]);
    setProducts((ps) => ps.map((p) => { const it = cart.find((i) => i.p.id === p.id); return it ? { ...p, estoque: Math.max(0, p.estoque - it.qtd) } : p; }));
    setMovs((m) => [...cart.map((i) => ({ data: sale.data, produto: i.p.nome, tipo: "Saída" as const, qtd: i.qtd })), ...m]);
    return sale;
  }
  const filtered = query.length > 1 ? products.filter((p) => p.nome.toLowerCase().includes(query.toLowerCase())).slice(0, 5) : [];

  const menu: [string, typeof ShoppingCart, () => void][] = [
    ["Nova Venda", ShoppingCart, () => { setCart([]); setMsg("Nova venda iniciada"); }],
    ["Cancelar Item", XCircle, () => { setCart((c) => c.slice(0, -1)); setMsg("Último item cancelado"); }],
    ["Pagamento", CreditCard, () => cart.length ? setView("pagamento") : setMsg("Adicione produtos primeiro")],
    ["Consultar Venda", Search, () => setView("consulta")],
    ["Clientes", Users, () => setView("clientes")],
    ["Produtos", Package, () => setView("produtos")],
    ["Estoque", Barcode, () => setView("estoque")],
    ["Financeiro", LineChart, () => setView("financeiro")],
    ["Relatórios", FileText, () => setView("relatorios")],
    ["Configurações", Settings, () => setView("config")],
  ];

  return (
    <div className="flex min-h-screen flex-col bg-ink font-sans text-pearl">
      <header className="flex items-center justify-between border-b border-gold/40 bg-plum px-5 py-2">
        <div className="flex items-center gap-3"><Logo size={40} />
          <div><div className="font-brand text-2xl leading-none gold-text">EDUARDO E BORGES</div><div className="text-[11px] tracking-[0.5em] text-gold">— PERFUMARIA —</div></div></div>
        <div className="text-right text-sm"><div>PDV — Vendas <span className="text-gold-glow">v2.0</span></div><div className="text-pearl/60">Operador: Eduardo · <span className="text-zap">Caixa aberto</span></div></div>
      </header>

      <main className="grid flex-1 grid-cols-1 gap-3 p-3 lg:grid-cols-[minmax(0,1fr)_320px]">
        <section className="flex min-h-[420px] flex-col overflow-hidden rounded-lg border border-gold/30 pdv-bg">
          {cart.length === 0 ? (
            <div className="relative flex flex-1 flex-col items-center justify-center gap-2 p-6 text-center">
              <Bottles />
              <Logo size={110} />
              <div className="font-brand text-4xl gold-text md:text-5xl">EDUARDO E BORGES</div>
              <div className="tracking-[0.6em] text-gold">— PERFUMARIA —</div>
            </div>
          ) : (
            <div className="flex-1 overflow-auto">
              <table className="w-full text-sm">
                <thead className="sticky top-0 bg-violet text-left text-gold"><tr>{["#", "Código", "Descrição", "Qtd", "Unit.", "Desc.", "Subtotal", ""].map((h) => <th key={h} className="px-3 py-2">{h}</th>)}</tr></thead>
                <tbody>{cart.map((i, n) => (
                  <tr key={i.p.id} className="border-b border-gold/10 odd:bg-ink/30">
                    <td className="px-3 py-2">{n + 1}</td><td className="px-3">{i.p.codigo}</td><td className="px-3 font-medium">{i.p.nome} {i.p.ml}ml</td>
                    <td className="px-3"><input type="number" min={1} value={i.qtd} onChange={(e) => setCart((c) => c.map((x) => (x === i ? { ...x, qtd: Math.max(1, +e.target.value) } : x)))} className="w-14 rounded bg-ink/60 px-1" /></td>
                    <td className="px-3">{brl(i.p.preco)}</td>
                    <td className="px-3"><input type="number" min={0} value={i.desc} onChange={(e) => setCart((c) => c.map((x) => (x === i ? { ...x, desc: Math.max(0, +e.target.value) } : x)))} className="w-20 rounded bg-ink/60 px-1" /></td>
                    <td className="px-3 font-bold text-gold-glow">{brl(i.p.preco * i.qtd - i.desc)}</td>
                    <td className="px-3"><button aria-label="Remover" onClick={() => setCart((c) => c.filter((x) => x !== i))} className="text-gold hover:text-destructive"><Trash2 size={16} /></button></td>
                  </tr>))}</tbody>
              </table>
            </div>
          )}
          <div className="flex items-center justify-center gap-3 gold-bar py-2 text-3xl font-extrabold text-ink"><ShoppingCart size={30} /> {cart.length ? "VENDA EM ANDAMENTO" : "CAIXA LIVRE"}</div>
          <form onSubmit={scan} className="relative p-3">
            <label className="flex items-center gap-2 rounded-md border border-gold bg-ink/70 px-3 py-2"><Search className="text-gold" size={18} />
              <input ref={inputRef} aria-label="Informe o produto" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Informe o Produto (código de barras, código ou nome) + Enter" className="w-full bg-transparent outline-hidden placeholder:text-pearl/50" /></label>
            {filtered.length > 0 && <ul className="absolute bottom-full left-3 right-3 rounded-md border border-gold/40 bg-plum">{filtered.map((p) => <li key={p.id}><button type="button" onClick={() => { add(p); setQuery(""); }} className="flex w-full justify-between px-3 py-2 text-left hover:bg-violet"><span>{p.nome}</span><span className="text-gold">{brl(p.preco)}</span></button></li>)}</ul>}
            {msg && <p className="mt-1 text-xs text-gold-glow">{msg}</p>}
          </form>
        </section>

        <aside className="flex flex-col gap-2 rounded-lg border border-gold/30 bg-plum p-4">
          <Field label="Preço" value={brl(last?.p.preco ?? 0)} />
          <div className="grid grid-cols-2 gap-2"><Field label="Quantidade" value={String(last?.qtd ?? 1)} /><Field label="Produtos" value={String(qtdTotal)} /></div>
          <Field label="Subtotal" value={brl(subtotal)} />
          <Field label="Descontos" value={brl(descontos)} />
          <div className="font-semibold">Total da Compra</div>
          <div className="rounded-md gold-bar py-3 text-center text-3xl font-extrabold text-ink">{brl(total)}</div>
          <a href={zapLink(cart.length ? cartMessage(cart, total) : "Olá! Vim pelo site da Eduardo e Borges Perfumaria 💜")} target="_blank" rel="noreferrer"
            className="mt-1 flex items-center justify-center gap-2 rounded-md bg-zap py-3 font-bold text-ink hover:brightness-110">
            <MessageCircle size={20} /> {cart.length ? "Enviar carrinho pro Zap" : "Chamar no Zap"}</a>
          <p className="text-center text-xs text-pearl/60">WhatsApp {ZAP_LABEL}</p>
          <div className="mt-auto flex justify-between border-t border-gold/30 pt-3 text-sm" suppressHydrationWarning>
            <span className="flex items-center gap-1"><Calendar size={16} className="text-gold" />{now?.toLocaleDateString("pt-BR")}</span>
            <span className="flex items-center gap-1"><Clock size={16} className="text-gold" />{now?.toLocaleTimeString("pt-BR")}</span>
          </div>
        </aside>
      </main>

      <nav className="grid grid-cols-5 gap-1 bg-plum p-2 lg:grid-cols-10">
        {menu.map(([label, Icon, fn]) => (
          <button key={label} onClick={fn} className="flex flex-col items-center gap-1 rounded-md border border-gold/50 bg-violet py-2 text-xs font-medium hover:border-gold-glow hover:brightness-125">
            <Icon className="text-gold" size={24} />{label}</button>))}
      </nav>

      {view === "pagamento" && <Pagamento total={total} cart={cart} clients={clients} onClose={() => setView(null)} onFinish={finish} onNew={() => { setCart([]); setView(null); }} />}
      {view === "consulta" && <Consulta sales={sales} onClose={() => setView(null)} />}
      {view === "clientes" && <Clientes clients={clients} setClients={setClients} sales={sales} onClose={() => setView(null)} />}
      {view === "produtos" && <Produtos products={products} setProducts={setProducts} setMovs={setMovs} onClose={() => setView(null)} />}
      {view === "estoque" && <Estoque products={products} movs={movs} onClose={() => setView(null)} />}
      {view === "financeiro" && <Financeiro sales={sales} onClose={() => setView(null)} />}
      {view === "relatorios" && <Relatorios sales={sales} onClose={() => setView(null)} />}
      {view === "config" && <Config onClose={() => setView(null)} />}
    </div>
  );
}

function Field({ label, value }: { label: string; value: string }) {
  return <div><div className="text-sm font-semibold">{label}</div><div className="rounded-md bg-pearl py-1.5 text-center text-xl font-bold text-ink">{value}</div></div>;
}

function Bottles() {
  return (
    <svg className="absolute bottom-4 left-4 hidden h-56 opacity-90 md:block" viewBox="0 0 160 200" aria-hidden>
      <defs><linearGradient id="pk" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor="#e879c9" /><stop offset="1" stopColor="#6b1460" /></linearGradient>
        <linearGradient id="am" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor="#ffd77c" stopOpacity=".8" /><stop offset="1" stopColor="#8a4b1a" /></linearGradient></defs>
      <rect x="30" y="40" width="22" height="20" rx="3" fill="#D4A44E" /><path d="M10 70 L72 70 L82 140 Q82 190 41 190 Q0 190 0 140 Z" fill="url(#pk)" stroke="#FFD77C" />
      <rect x="105" y="80" width="18" height="18" rx="2" fill="#D4A44E" /><rect x="88" y="98" width="52" height="92" rx="8" fill="url(#am)" stroke="#FFD77C" />
    </svg>
  );
}

function Pagamento({ total, cart, clients, onClose, onFinish, onNew }: { total: number; cart: Item[]; clients: Client[]; onClose: () => void; onFinish: (f: string, c?: string) => Sale; onNew: () => void }) {
  const [forma, setForma] = useState("Dinheiro");
  const [recebido, setRecebido] = useState(total);
  const [desc, setDesc] = useState(0);
  const [misto, setMisto] = useState({ Dinheiro: 0, PIX: 0, Cartão: 0 });
  const [cliente, setCliente] = useState("");
  const [sale, setSale] = useState<Sale | null>(null);
  const final = Math.max(0, total - desc);
  const pago = forma === "Pagamento misto" ? misto.Dinheiro + misto.PIX + misto.Cartão : forma === "Dinheiro" ? recebido : final;
  const troco = Math.max(0, pago - final);
  const ok = pago >= final - 0.001;
  const cli = clients.find((c) => c.id === cliente);
  return (
    <Modal title="Pagamento" onClose={onClose}>
      {!sale ? (<div className="space-y-4">
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">{["Dinheiro", "PIX", "Cartão de débito", "Cartão de crédito", "Pagamento misto"].map((f) => (
          <button key={f} onClick={() => setForma(f)} className={`rounded-md border px-2 py-2 text-sm ${forma === f ? "gold-bar font-bold text-ink" : "border-gold/50 hover:bg-violet"}`}>{f}</button>))}</div>
        <label className="block text-sm">Desconto na venda (R$)<input type="number" className={inputCls} value={desc} onChange={(e) => setDesc(+e.target.value)} /></label>
        {forma === "Dinheiro" && <label className="block text-sm">Valor recebido (R$)<input type="number" className={inputCls} value={recebido} onChange={(e) => setRecebido(+e.target.value)} /></label>}
        {forma === "Pagamento misto" && <div className="grid grid-cols-3 gap-2">{(Object.keys(misto) as (keyof typeof misto)[]).map((k) => <label key={k} className="text-sm">{k}<input type="number" className={inputCls} value={misto[k]} onChange={(e) => setMisto({ ...misto, [k]: +e.target.value })} /></label>)}</div>}
        <label className="block text-sm">Cliente (opcional)<select className={inputCls} value={cliente} onChange={(e) => setCliente(e.target.value)}><option value="">Consumidor final</option>{clients.map((c) => <option key={c.id} value={c.id}>{c.nome}</option>)}</select></label>
        <div className="grid grid-cols-3 gap-2"><Stat label="Total" value={brl(final)} /><Stat label="Pago" value={brl(pago)} /><Stat label="Troco" value={brl(troco)} /></div>
        <button disabled={!ok} className={`${btnGold} w-full`} onClick={() => setSale(onFinish(forma, cli?.nome))}>Confirmar pagamento e finalizar venda</button>
      </div>) : (<div className="space-y-3">
        <div id="cupom" className="rounded-md bg-pearl p-4 font-mono text-xs text-ink">
          <div className="text-center font-bold">EDUARDO E BORGES PERFUMARIA</div><div className="text-center">Venda #{sale.id} · {new Date(sale.data).toLocaleString("pt-BR")}</div><hr className="my-2 border-ink/30" />
          {sale.itens.map((i) => <div key={i.nome} className="flex justify-between"><span>{i.qtd}x {i.nome}</span><span>{brl(i.preco * i.qtd)}</span></div>)}
          <hr className="my-2 border-ink/30" /><div className="flex justify-between font-bold"><span>TOTAL</span><span>{brl(sale.total)}</span></div><div>Pagamento: {sale.forma}</div><div className="mt-2 text-center">Documento sem valor fiscal</div>
        </div>
        <div className="flex flex-wrap gap-2">
          <button className={btnGhost} onClick={() => window.print()}>Imprimir comprovante</button>
          <a className="rounded-md bg-zap px-4 py-2 font-bold text-ink" target="_blank" rel="noreferrer" href={zapLink(cartMessage(cart, sale.total, sale.forma), cli?.whatsapp ? "55" + cli.whatsapp.replace(/\D/g, "") : undefined)}>Enviar pelo Zap</a>
          <button className={btnGold} onClick={onNew}>Nova venda</button>
        </div>
      </div>)}
    </Modal>
  );
}

function Consulta({ sales, onClose }: { sales: Sale[]; onClose: () => void }) {
  const [q, setQ] = useState("");
  const list = sales.filter((s) => s.id.includes(q.toUpperCase()) || (s.cliente ?? "").toLowerCase().includes(q.toLowerCase()));
  return <Modal title="Consultar Venda" onClose={onClose} wide>
    <input className={inputCls} placeholder="Nº da venda ou cliente" value={q} onChange={(e) => setQ(e.target.value)} />
    <div className="mt-3 space-y-2">{list.map((s) => <div key={s.id} className="rounded-md border border-gold/30 p-3 text-sm"><div className="flex justify-between"><b>#{s.id} · {new Date(s.data).toLocaleString("pt-BR")}</b><span className="text-gold-glow">{brl(s.total)}</span></div><div className="text-pearl/70">{s.forma} · {s.cliente ?? "Consumidor final"} · {s.itens.map((i) => `${i.qtd}x ${i.nome}`).join(", ")}</div></div>)}
      {list.length === 0 && <p className="text-pearl/60">Nenhuma venda encontrada.</p>}</div>
  </Modal>;
}

function Clientes({ clients, setClients, sales, onClose }: { clients: Client[]; setClients: (f: (c: Client[]) => Client[]) => void; sales: Sale[]; onClose: () => void }) {
  const empty = { id: "", nome: "", cpf: "", whatsapp: "", email: "", obs: "" };
  const [f, setF] = useState<Client>(empty);
  return <Modal title="Clientes" onClose={onClose} wide>
    <form className="grid gap-2 sm:grid-cols-3" onSubmit={(e) => { e.preventDefault(); if (!f.nome) return; setClients((c) => f.id ? c.map((x) => (x.id === f.id ? f : x)) : [...c, { ...f, id: uid() }]); setF(empty); }}>
      {(["nome", "cpf", "whatsapp", "email", "obs"] as const).map((k) => <input key={k} className={inputCls} placeholder={{ nome: "Nome", cpf: "CPF (opcional)", whatsapp: "WhatsApp", email: "E-mail", obs: "Observações" }[k]} value={f[k]} onChange={(e) => setF({ ...f, [k]: e.target.value })} />)}
      <button className={btnGold}>{f.id ? "Salvar" : "Adicionar"}</button>
    </form>
    <div className="mt-4 space-y-2">{clients.map((c) => { const hist = sales.filter((s) => s.cliente === c.nome); return (
      <div key={c.id} className="flex flex-wrap items-center justify-between gap-2 rounded-md border border-gold/30 p-3 text-sm">
        <div><b>{c.nome}</b> <span className="text-pearl/60">{c.whatsapp} {c.email}</span><div className="text-pearl/60">{hist.length} compras · total {brl(hist.reduce((s, x) => s + x.total, 0))}</div></div>
        <div className="flex gap-2">{c.whatsapp && <a className="text-zap" target="_blank" rel="noreferrer" href={zapLink(`Olá ${c.nome}! Aqui é da Eduardo e Borges Perfumaria 💜`, "55" + c.whatsapp.replace(/\D/g, ""))}>Zap</a>}<button className="text-gold" onClick={() => setF(c)}>Editar</button><button className="text-destructive" onClick={() => setClients((l) => l.filter((x) => x.id !== c.id))}>Remover</button></div>
      </div>); })}</div>
  </Modal>;
}

function Produtos({ products, setProducts, setMovs, onClose }: { products: Product[]; setProducts: (f: (p: Product[]) => Product[]) => void; setMovs: (f: (m: Mov[]) => Mov[]) => void; onClose: () => void }) {
  const empty: Product = { id: "", nome: "", marca: "", categoria: "Feminino", ml: 100, barras: "", codigo: "", custo: 0, preco: 0, estoque: 0, minimo: 3, fornecedor: "", ncm: "", ativo: true };
  const [f, setF] = useState<Product>(empty);
  const [q, setQ] = useState("");
  const margem = f.custo ? ((f.preco - f.custo) / f.custo) * 100 : 0;
  const fields: [keyof Product, string, string][] = [["nome", "Nome", "text"], ["marca", "Marca", "text"], ["categoria", "Categoria", "text"], ["ml", "Volume (ml)", "number"], ["barras", "Código de barras", "text"], ["codigo", "Código interno", "text"], ["custo", "Preço de custo", "number"], ["preco", "Preço de venda", "number"], ["estoque", "Estoque", "number"], ["minimo", "Estoque mínimo", "number"], ["fornecedor", "Fornecedor", "text"], ["ncm", "NCM", "text"]];
  return <Modal title="Produtos" onClose={onClose} wide>
    <form className="grid gap-2 sm:grid-cols-4" onSubmit={(e) => { e.preventDefault(); if (!f.nome) return;
      if (f.id) setProducts((p) => p.map((x) => (x.id === f.id ? f : x))); else { setProducts((p) => [...p, { ...f, id: uid() }]); if (f.estoque) setMovs((m) => [{ data: new Date().toISOString(), produto: f.nome, tipo: "Entrada", qtd: f.estoque }, ...m]); }
      setF(empty); }}>
      {fields.map(([k, l, t]) => <label key={k} className="text-xs">{l}<input type={t} className={inputCls} value={String(f[k])} onChange={(e) => setF({ ...f, [k]: t === "number" ? +e.target.value : e.target.value })} /></label>)}
      <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.ativo} onChange={(e) => setF({ ...f, ativo: e.target.checked })} /> Ativo</label>
      <div className="text-sm">Margem: <b className="text-gold-glow">{margem.toFixed(1)}%</b></div>
      <button className={btnGold}>{f.id ? "Salvar alterações" : "Cadastrar produto"}</button>
    </form>
    <input className={`${inputCls} mt-4`} placeholder="Pesquisar produto" value={q} onChange={(e) => setQ(e.target.value)} />
    <table className="mt-2 w-full text-sm"><thead className="text-left text-gold"><tr><th>Produto</th><th>Código</th><th>Preço</th><th>Estoque</th><th /></tr></thead>
      <tbody>{products.filter((p) => p.nome.toLowerCase().includes(q.toLowerCase())).map((p) => <tr key={p.id} className="border-b border-gold/10"><td className="py-1.5">{p.nome} <span className="text-pearl/50">{p.marca} · {p.ml}ml {!p.ativo && "· inativo"}</span></td><td>{p.codigo}</td><td>{brl(p.preco)}</td><td>{p.estoque}</td>
        <td className="space-x-2 text-right"><button className="text-gold" onClick={() => setF(p)}>Editar</button><button className="text-destructive" onClick={() => setProducts((l) => l.filter((x) => x.id !== p.id))}>Remover</button></td></tr>)}</tbody></table>
    <p className="mt-3 text-xs text-pearl/50">Importação por CSV e XML de notas fiscais: em breve.</p>
  </Modal>;
}

function Estoque({ products, movs, onClose }: { products: Product[]; movs: Mov[]; onClose: () => void }) {
  const baixo = products.filter((p) => p.estoque > 0 && p.estoque <= p.minimo), zero = products.filter((p) => p.estoque === 0);
  return <Modal title="Estoque" onClose={onClose} wide>
    <div className="grid grid-cols-2 gap-2 md:grid-cols-5">
      <Stat label="Itens em estoque" value={String(products.reduce((s, p) => s + p.estoque, 0))} />
      <Stat label="Investido" value={brl(products.reduce((s, p) => s + p.custo * p.estoque, 0))} />
      <Stat label="Potencial de venda" value={brl(products.reduce((s, p) => s + p.preco * p.estoque, 0))} />
      <Stat label="Estoque baixo" value={String(baixo.length)} warn={baixo.length > 0} />
      <Stat label="Esgotados" value={String(zero.length)} warn={zero.length > 0} />
    </div>
    {[...zero, ...baixo].length > 0 && <div className="mt-3 text-sm">⚠️ {[...zero, ...baixo].map((p) => `${p.nome} (${p.estoque})`).join(" · ")}</div>}
    <h3 className="mt-4 font-semibold text-gold">Movimentações</h3>
    <div className="mt-2 space-y-1 text-sm">{movs.slice(0, 30).map((m, i) => <div key={i} className="flex justify-between border-b border-gold/10 py-1"><span>{new Date(m.data).toLocaleString("pt-BR")} · {m.produto}</span><span className={m.tipo === "Entrada" ? "text-zap" : "text-gold-glow"}>{m.tipo} {m.qtd}</span></div>)}
      {movs.length === 0 && <p className="text-pearl/60">Sem movimentações ainda.</p>}</div>
  </Modal>;
}

function useFiltered(sales: Sale[]) {
  const [per, setPer] = useState("mes"); const [de, setDe] = useState(""); const [ate, setAte] = useState("");
  const list = useMemo(() => { const n = Date.now(), day = 864e5;
    return sales.filter((s) => { const t = new Date(s.data).getTime();
      if (per === "dia") return new Date(s.data).toDateString() === new Date().toDateString();
      if (per === "semana") return n - t < 7 * day; if (per === "mes") return n - t < 30 * day;
      return (!de || t >= new Date(de).getTime()) && (!ate || t <= new Date(ate).getTime() + day); }); }, [sales, per, de, ate]);
  const ui = <div className="mb-4 flex flex-wrap items-center gap-2">{[["dia", "Dia"], ["semana", "Semana"], ["mes", "Mês"], ["custom", "Período"]].map(([k, l]) => <button key={k} onClick={() => setPer(k ?? "mes")} className={`rounded-md px-3 py-1 text-sm ${per === k ? "gold-bar text-ink font-bold" : "border border-gold/50"}`}>{l}</button>)}
    {per === "custom" && <><input type="date" className={`${inputCls} w-auto`} value={de} onChange={(e) => setDe(e.target.value)} /><input type="date" className={`${inputCls} w-auto`} value={ate} onChange={(e) => setAte(e.target.value)} /></>}</div>;
  return { list, ui };
}

function Financeiro({ sales, onClose }: { sales: Sale[]; onClose: () => void }) {
  const { list, ui } = useFiltered(sales);
  const fat = list.reduce((s, x) => s + x.total, 0), custo = list.reduce((s, x) => s + x.itens.reduce((a, i) => a + i.custo * i.qtd, 0), 0);
  const group = (fn: (s: Sale) => string) => Object.entries(list.reduce<Record<string, number>>((a, s) => ({ ...a, [fn(s)]: (a[fn(s)] ?? 0) + s.total }), {})).map(([label, value]) => ({ label, value }));
  return <Modal title="Financeiro" onClose={onClose} wide>{ui}
    <div className="grid grid-cols-2 gap-2 md:grid-cols-4"><Stat label="Faturamento" value={brl(fat)} /><Stat label="Custo mercadorias" value={brl(custo)} /><Stat label="Lucro bruto" value={brl(fat - custo)} /><Stat label="Ticket médio" value={brl(list.length ? fat / list.length : 0)} /></div>
    <div className="mt-5 grid gap-6 md:grid-cols-2">
      <div><h3 className="mb-2 font-semibold text-gold">Vendas por dia (R$)</h3><Bars data={group((s) => new Date(s.data).toLocaleDateString("pt-BR"))} /></div>
      <div><h3 className="mb-2 font-semibold text-gold">Formas de pagamento (R$)</h3><Bars data={group((s) => s.forma)} /></div>
      <div><h3 className="mb-2 font-semibold text-gold">Custos x Faturamento</h3><Bars data={[{ label: "Custos", value: custo }, { label: "Faturamento", value: fat }]} /></div>
      <div><h3 className="mb-2 font-semibold text-gold">Faturamento mensal</h3><Bars data={group((s) => new Date(s.data).toLocaleDateString("pt-BR", { month: "short", year: "numeric" }))} /></div>
    </div>
  </Modal>;
}

function Relatorios({ sales, onClose }: { sales: Sale[]; onClose: () => void }) {
  const { list, ui } = useFiltered(sales);
  const top = Object.entries(list.flatMap((s) => s.itens).reduce<Record<string, number>>((a, i) => ({ ...a, [i.nome]: (a[i.nome] ?? 0) + i.qtd }), {})).sort((a, b) => b[1] - a[1]).slice(0, 8).map(([label, value]) => ({ label, value }));
  return <Modal title="Relatórios" onClose={onClose} wide>{ui}
    <div className="grid grid-cols-2 gap-2"><Stat label="Total de vendas" value={String(list.length)} /><Stat label="Itens vendidos" value={String(list.reduce((s, x) => s + x.itens.reduce((a, i) => a + i.qtd, 0), 0))} /></div>
    <h3 className="mb-2 mt-5 font-semibold text-gold">Produtos mais vendidos (unidades)</h3><Bars data={top} />
  </Modal>;
}

function Config({ onClose }: { onClose: () => void }) {
  const fields = ["Razão social", "Nome fantasia", "CNPJ", "Inscrição Estadual", "Endereço comercial", "Regime tributário", "CSC", "Identificador CSC", "Série fiscal"];
  return <Modal title="Configurações" onClose={onClose} wide>
    <div className="mb-4 flex items-center justify-between rounded-md border border-destructive/60 bg-destructive/20 px-4 py-2 text-sm font-bold">FISCAL NÃO CONFIGURADO <span className="font-normal text-pearl/70">NFC-e modelo 65 · SEFAZ-PE</span></div>
    <div className="grid gap-2 sm:grid-cols-3">{fields.map((f) => <label key={f} className="text-xs">{f}<input className={inputCls} /></label>)}
      <label className="text-xs">Certificado digital A1<input type="file" className={inputCls} /></label>
      <label className="text-xs">Ambiente<select className={inputCls}><option>Homologação</option><option>Produção</option></select></label></div>
    <div className="mt-4 grid grid-cols-2 gap-2 md:grid-cols-4">{["Notas autorizadas", "Notas pendentes", "Notas rejeitadas", "Cancelamentos"].map((l) => <Stat key={l} label={l} value="0" />)}</div>
    <p className="mt-3 text-xs text-pearl/50">Consulta fiscal, download de XML e reimpressão de DANFE ficam disponíveis após a integração com a SEFAZ.</p>
  </Modal>;
}
