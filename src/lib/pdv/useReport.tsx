import { useCallback, useEffect, useMemo, useState } from "react";
import { dateInput } from "./format";
import { fetchReport } from "./api";
import { friendlyError } from "./errors";
import type { ReportData } from "./types";

export type ReportPeriod = "dia" | "semana" | "mes" | "custom";

export function useReport() {
  const [period, setPeriod] = useState<ReportPeriod>("mes");
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [data, setData] = useState<ReportData | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  const range = useMemo(() => {
    const today = new Date();
    if (period === "dia") {
      const value = dateInput(today);
      return { from: value, to: value };
    }
    if (period === "semana") {
      const start = new Date(today);
      start.setDate(start.getDate() - 6);
      return { from: dateInput(start), to: dateInput(today) };
    }
    if (period === "mes") {
      const start = new Date(today);
      start.setDate(start.getDate() - 29);
      return { from: dateInput(start), to: dateInput(today) };
    }
    return {
      from: from || dateInput(today),
      to: to || dateInput(today),
    };
  }, [period, from, to]);

  const reload = useCallback(async () => {
    setLoading(true);
    setError("");
    try {
      setData(await fetchReport(range.from, range.to));
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setLoading(false);
    }
  }, [range.from, range.to]);

  useEffect(() => {
    void reload();
  }, [reload]);

  const ui = (
    <div className="mb-4 flex flex-wrap items-center gap-2">
      {(
        [
          ["dia", "Dia"],
          ["semana", "Semana"],
          ["mes", "Mês"],
          ["custom", "Período"],
        ] as [ReportPeriod, string][]
      ).map(([key, label]) => (
        <button
          key={key}
          onClick={() => setPeriod(key)}
          className={`rounded-md px-3 py-1 text-sm ${
            period === key ? "gold-bar font-bold text-ink" : "border border-gold/50"
          }`}
        >
          {label}
        </button>
      ))}
      {period === "custom" && (
        <>
          <input
            type="date"
            className="w-auto rounded-md border border-gold/40 bg-ink/60 px-3 py-2 text-sm text-pearl"
            value={from}
            onChange={(event) => setFrom(event.target.value)}
          />
          <input
            type="date"
            className="w-auto rounded-md border border-gold/40 bg-ink/60 px-3 py-2 text-sm text-pearl"
            value={to}
            onChange={(event) => setTo(event.target.value)}
          />
        </>
      )}
      {loading && <span className="text-xs text-pearl/50">Carregando…</span>}
    </div>
  );

  return { data, loading, error, reload, ui, period, range };
}
