import type { ReactNode } from "react";
import { X } from "lucide-react";
export function Modal({
  title,
  onClose,
  children,
  wide,
}: {
  title: string;
  onClose: () => void;
  children: ReactNode;
  wide?: boolean;
}) {
  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-ink/80 p-4 print:static print:block print:bg-white print:p-0"
      onClick={onClose}
    >
      <div
        role="dialog"
        aria-label={title}
        onClick={(e) => e.stopPropagation()}
        className={`max-h-[90vh] w-full overflow-auto rounded-xl border border-gold/60 bg-plum text-pearl shadow-2xl print:max-h-none print:overflow-visible print:border-0 print:bg-transparent print:shadow-none ${wide ? "max-w-5xl" : "max-w-xl"}`}
      >
        <div className="sticky top-0 flex items-center justify-between border-b border-gold/30 bg-plum px-5 py-3 print:hidden">
          <h2 className="font-brand text-xl gold-text">{title}</h2>
          <button onClick={onClose} aria-label="Fechar" className="text-gold hover:text-gold-glow">
            <X />
          </button>
        </div>
        <div className="p-5 print:p-0">{children}</div>
      </div>
    </div>
  );
}
export const inputCls =
  "w-full rounded-md border border-gold/40 bg-ink/60 px-3 py-2 text-pearl outline-hidden focus:border-gold-glow";
export const btnGold =
  "rounded-md gold-bar px-4 py-2 font-bold text-ink hover:brightness-110 disabled:opacity-40";
export const btnGhost =
  "rounded-md border border-gold/60 px-4 py-2 font-semibold text-gold hover:bg-violet";
export function Stat({ label, value, warn }: { label: string; value: string; warn?: boolean }) {
  return (
    <div className="rounded-lg border border-gold/30 bg-ink/50 p-3">
      <div className="text-xs uppercase tracking-wide text-pearl/60">{label}</div>
      <div className={`text-lg font-bold ${warn ? "text-destructive" : "text-gold-glow"}`}>
        {value}
      </div>
    </div>
  );
}
export function Bars({ data }: { data: { label: string; value: number }[] }) {
  const max = Math.max(1, ...data.map((d) => d.value));
  return (
    <div className="space-y-2">
      {data.map((d) => (
        <div
          key={d.label}
          className="grid grid-cols-[8rem_minmax(0,1fr)_6rem] items-center gap-2 text-sm"
        >
          <span className="truncate text-pearl/80">{d.label}</span>
          <div className="h-4 rounded bg-ink/60">
            <div className="h-4 rounded gold-bar" style={{ width: `${(d.value / max) * 100}%` }} />
          </div>
          <span className="text-right text-gold-glow">
            {d.value.toLocaleString("pt-BR", { maximumFractionDigits: 2 })}
          </span>
        </div>
      ))}
      {data.length === 0 && <p className="text-pearl/60">Sem dados ainda.</p>}
    </div>
  );
}
