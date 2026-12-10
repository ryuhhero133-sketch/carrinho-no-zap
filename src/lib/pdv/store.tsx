import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from "react";
import { useAuth } from "@/lib/auth";
import {
  addCashMovement,
  adjustStock,
  cancelExpense,
  cancelFiscal,
  cancelSale,
  closeCash,
  completeSale,
  createDevice,
  deleteCustomer,
  deleteProduct,
  enqueueFiscal,
  fetchCash,
  fetchCustomers,
  fetchFiscalDashboard,
  fetchFiscalSettings,
  fetchMovements,
  fetchProducts,
  fetchSales,
  openCash,
  queuePrint,
  requestSefazStatus,
  retryFiscal,
  revokeDevice,
  saveCustomer,
  saveExpense,
  saveFiscalSettings,
  saveProduct,
  type CheckoutInput,
  type CustomerInput,
  type ExpenseInput,
  type FiscalSettingsInput,
  type ProductInput,
} from "./api";
import { friendlyError } from "./errors";
import type {
  CashSummary,
  Client,
  FiscalDashboard,
  FiscalSettings,
  Mov,
  Product,
  Sale,
} from "./types";

type PDVContextValue = {
  loading: boolean;
  error: string;
  products: Product[];
  clients: Client[];
  sales: Sale[];
  movs: Mov[];
  cash: CashSummary | null;
  fiscal: FiscalDashboard | null;
  fiscalSettings: FiscalSettings | null;
  cashOpen: boolean;
  refreshAll: () => Promise<void>;
  refreshFiscal: () => Promise<void>;
  refreshFiscalSettings: () => Promise<void>;
  checkout: (input: CheckoutInput) => Promise<Sale>;
  cancelSaleAction: (saleId: string, reason: string) => Promise<Sale>;
  saveProductAction: (input: ProductInput) => Promise<void>;
  deleteProductAction: (id: string) => Promise<void>;
  adjustStockAction: (productId: string, delta: number, reason: string) => Promise<void>;
  saveCustomerAction: (input: CustomerInput) => Promise<void>;
  deleteCustomerAction: (id: string) => Promise<void>;
  openCashAction: (amount: number) => Promise<CashSummary>;
  closeCashAction: (sessionId: string, counted: number, notes: string) => Promise<CashSummary>;
  addCashMovementAction: (
    type: "suprimento" | "sangria",
    amount: number,
    description: string,
  ) => Promise<CashSummary>;
  saveExpenseAction: (input: ExpenseInput) => Promise<void>;
  cancelExpenseAction: (id: string) => Promise<void>;
  saveFiscalAction: (input: FiscalSettingsInput) => Promise<FiscalSettings>;
  emitFiscalAction: (saleId: string, isTest?: boolean) => Promise<void>;
  retryFiscalAction: (documentId: string) => Promise<void>;
  cancelFiscalAction: (documentId: string, reason: string) => Promise<void>;
  requestStatusAction: () => Promise<void>;
  createDeviceAction: (name: string) => Promise<{ id: string; token: string; name: string }>;
  revokeDeviceAction: (id: string) => Promise<void>;
  queuePrintAction: (
    saleId: string,
    kind: "receipt" | "danfe",
    payload?: Record<string, unknown>,
  ) => Promise<number>;
};

const PDVContext = createContext<PDVContextValue | null>(null);

export function PDVProvider({ children }: { children: ReactNode }) {
  const { org, staff } = useAuth();
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [products, setProducts] = useState<Product[]>([]);
  const [clients, setClients] = useState<Client[]>([]);
  const [sales, setSales] = useState<Sale[]>([]);
  const [movs, setMovs] = useState<Mov[]>([]);
  const [cash, setCash] = useState<CashSummary | null>(null);
  const [fiscal, setFiscal] = useState<FiscalDashboard | null>(null);
  const [fiscalSettings, setFiscalSettings] = useState<FiscalSettings | null>(null);

  const orgId = org?.id ?? "";
  const canSeeFiscal =
    staff?.role === "owner" ||
    staff?.role === "admin" ||
    staff?.role === "manager" ||
    staff?.role === "fiscal";

  const refreshFiscal = useCallback(async () => {
    if (!orgId || !canSeeFiscal) {
      setFiscal(null);
      return;
    }
    try {
      const dashboard = await fetchFiscalDashboard();
      setFiscal(dashboard);
    } catch {
      setFiscal(null);
    }
  }, [orgId, canSeeFiscal]);

  const refreshFiscalSettings = useCallback(async () => {
    if (!orgId || !canSeeFiscal) {
      setFiscalSettings(null);
      return;
    }
    try {
      const settings = await fetchFiscalSettings();
      setFiscalSettings(settings);
    } catch {
      setFiscalSettings(null);
    }
  }, [orgId, canSeeFiscal]);

  const refreshAll = useCallback(async () => {
    if (!orgId) return;
    setLoading(true);
    try {
      const [nextProducts, nextClients, nextSales, nextMovs, nextCash] = await Promise.all([
        fetchProducts(orgId),
        fetchCustomers(orgId),
        fetchSales(orgId),
        fetchMovements(orgId),
        fetchCash(orgId),
      ]);
      setProducts(nextProducts);
      setClients(nextClients);
      setSales(nextSales);
      setMovs(nextMovs);
      setCash(nextCash);
      setError("");
      void refreshFiscal();
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setLoading(false);
    }
  }, [orgId, refreshFiscal]);

  useEffect(() => {
    if (orgId) void refreshAll();
  }, [orgId, refreshAll]);

  useEffect(() => {
    if (!orgId) return;
    const onFocus = () => {
      void refreshFiscal();
    };
    window.addEventListener("focus", onFocus);
    return () => window.removeEventListener("focus", onFocus);
  }, [orgId, refreshFiscal]);

  const refreshCatalog = useCallback(async () => {
    if (!orgId) return;
    const [nextProducts, nextMovs] = await Promise.all([
      fetchProducts(orgId),
      fetchMovements(orgId),
    ]);
    setProducts(nextProducts);
    setMovs(nextMovs);
  }, [orgId]);

  const refreshCash = useCallback(async () => {
    if (!orgId) return;
    setCash(await fetchCash(orgId));
  }, [orgId]);

  const checkout = useCallback(
    async (input: CheckoutInput) => {
      const sale = await completeSale(input);
      await Promise.all([
        refreshCatalog(),
        refreshCash(),
        fetchSales(orgId).then(setSales),
        refreshFiscal(),
      ]);
      return sale;
    },
    [orgId, refreshCatalog, refreshCash, refreshFiscal],
  );

  const cancelSaleAction = useCallback(
    async (saleId: string, reason: string) => {
      const sale = await cancelSale(saleId, reason);
      await Promise.all([
        refreshCatalog(),
        refreshCash(),
        fetchSales(orgId).then(setSales),
        refreshFiscal(),
      ]);
      return sale;
    },
    [orgId, refreshCatalog, refreshCash, refreshFiscal],
  );

  const saveProductAction = useCallback(
    async (input: ProductInput) => {
      await saveProduct(input);
      await refreshCatalog();
    },
    [refreshCatalog],
  );

  const deleteProductAction = useCallback(
    async (id: string) => {
      await deleteProduct(id);
      await refreshCatalog();
    },
    [refreshCatalog],
  );

  const adjustStockAction = useCallback(
    async (productId: string, delta: number, reason: string) => {
      await adjustStock(productId, delta, reason);
      await refreshCatalog();
    },
    [refreshCatalog],
  );

  const saveCustomerAction = useCallback(
    async (input: CustomerInput) => {
      await saveCustomer(input);
      setClients(await fetchCustomers(orgId));
    },
    [orgId],
  );

  const deleteCustomerAction = useCallback(
    async (id: string) => {
      await deleteCustomer(id);
      setClients(await fetchCustomers(orgId));
    },
    [orgId],
  );

  const openCashAction = useCallback(async (amount: number) => {
    const summary = await openCash(amount);
    setCash(summary);
    return summary;
  }, []);

  const closeCashAction = useCallback(async (sessionId: string, counted: number, notes: string) => {
    const summary = await closeCash(sessionId, counted, notes);
    setCash(summary);
    return summary;
  }, []);

  const addCashMovementAction = useCallback(
    async (type: "suprimento" | "sangria", amount: number, description: string) => {
      const summary = await addCashMovement(type, amount, description);
      setCash(summary);
      return summary;
    },
    [],
  );

  const saveExpenseAction = useCallback(async (input: ExpenseInput) => {
    await saveExpense(input);
  }, []);

  const cancelExpenseAction = useCallback(async (id: string) => {
    await cancelExpense(id);
  }, []);

  const saveFiscalAction = useCallback(
    async (input: FiscalSettingsInput) => {
      const settings = await saveFiscalSettings(input);
      setFiscalSettings(settings);
      await refreshFiscal();
      return settings;
    },
    [refreshFiscal],
  );

  const emitFiscalAction = useCallback(
    async (saleId: string, isTest = false) => {
      await enqueueFiscal(saleId, isTest);
      await Promise.all([refreshFiscal(), fetchSales(orgId).then(setSales)]);
    },
    [orgId, refreshFiscal],
  );

  const retryFiscalAction = useCallback(
    async (documentId: string) => {
      await retryFiscal(documentId);
      await refreshFiscal();
    },
    [refreshFiscal],
  );

  const cancelFiscalAction = useCallback(
    async (documentId: string, reason: string) => {
      await cancelFiscal(documentId, reason);
      await Promise.all([refreshFiscal(), fetchSales(orgId).then(setSales)]);
    },
    [orgId, refreshFiscal],
  );

  const requestStatusAction = useCallback(async () => {
    await requestSefazStatus();
    await refreshFiscal();
  }, [refreshFiscal]);

  const createDeviceAction = useCallback(async (name: string) => {
    return createDevice(name);
  }, []);

  const revokeDeviceAction = useCallback(async (id: string) => {
    await revokeDevice(id);
  }, []);

  const queuePrintAction = useCallback(
    async (saleId: string, kind: "receipt" | "danfe", payload: Record<string, unknown> = {}) => {
      return await queuePrint(saleId, kind, payload);
    },
    [],
  );

  const value = useMemo<PDVContextValue>(
    () => ({
      loading,
      error,
      products,
      clients,
      sales,
      movs,
      cash,
      fiscal,
      fiscalSettings,
      cashOpen: Boolean(cash && cash.status === "open"),
      refreshAll,
      refreshFiscal,
      refreshFiscalSettings,
      checkout,
      cancelSaleAction,
      saveProductAction,
      deleteProductAction,
      adjustStockAction,
      saveCustomerAction,
      deleteCustomerAction,
      openCashAction,
      closeCashAction,
      addCashMovementAction,
      saveExpenseAction,
      cancelExpenseAction,
      saveFiscalAction,
      emitFiscalAction,
      retryFiscalAction,
      cancelFiscalAction,
      requestStatusAction,
      createDeviceAction,
      revokeDeviceAction,
      queuePrintAction,
    }),
    [
      loading,
      error,
      products,
      clients,
      sales,
      movs,
      cash,
      fiscal,
      fiscalSettings,
      refreshAll,
      refreshFiscal,
      refreshFiscalSettings,
      checkout,
      cancelSaleAction,
      saveProductAction,
      deleteProductAction,
      adjustStockAction,
      saveCustomerAction,
      deleteCustomerAction,
      openCashAction,
      closeCashAction,
      addCashMovementAction,
      saveExpenseAction,
      cancelExpenseAction,
      saveFiscalAction,
      emitFiscalAction,
      retryFiscalAction,
      cancelFiscalAction,
      requestStatusAction,
      createDeviceAction,
      revokeDeviceAction,
      queuePrintAction,
    ],
  );

  return <PDVContext.Provider value={value}>{children}</PDVContext.Provider>;
}

export function usePDV() {
  const context = useContext(PDVContext);
  if (!context) throw new Error("usePDV precisa estar dentro de PDVProvider");
  return context;
}
