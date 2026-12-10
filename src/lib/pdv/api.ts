import type { PostgrestError } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase";
import { ApiError } from "./errors";
import { resolveScan } from "./scanner";
import {
  mapCash,
  mapClient,
  mapDevice,
  mapExpense,
  mapFiscalSettings,
  mapMovement,
  mapOrganization,
  mapProduct,
  mapSale,
  mapSaleResult,
  mapStaff,
  type ExpenseJson,
  type FiscalDeviceJson,
  type FiscalSettingsJson,
} from "./mappers";
import type {
  Address,
  CashSummary,
  CashSummaryJson,
  Client,
  CustomerRow,
  Expense,
  FiscalDashboard,
  FiscalDevice,
  FiscalDocument,
  FiscalSettings,
  MovementRow,
  Mov,
  Organization,
  OrganizationRow,
  Product,
  ProductRow,
  ReportData,
  Sale,
  SaleResultJson,
  SaleRow,
  Settings,
  SettingsRow,
  Staff,
  StaffRole,
  StaffRow,
} from "./types";

function unwrap<T>(data: T | null, error: PostgrestError | null): T {
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
  if (data === null) throw new ApiError("Resposta vazia do servidor", "EMPTY_RESPONSE");
  return data;
}

function unwrapJson<T>(data: unknown, error: PostgrestError | null): T {
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
  if (data === null || data === undefined) {
    throw new ApiError("Resposta vazia do servidor", "EMPTY_RESPONSE");
  }
  return data as T;
}

// ---------------------------------------------------------------------------
// Auth / sessão
// ---------------------------------------------------------------------------
export async function fetchStaff(userId: string): Promise<Staff | null> {
  const { data, error } = await supabase
    .from("staff")
    .select("*")
    .eq("user_id", userId)
    .maybeSingle<StaffRow>();

  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
  return data ? mapStaff(data) : null;
}

export async function fetchOrganization(orgId: string): Promise<Organization> {
  const { data, error } = await supabase
    .from("organizations")
    .select("*")
    .eq("id", orgId)
    .maybeSingle<OrganizationRow>();
  return mapOrganization(unwrap(data, error));
}

export async function fetchSettings(orgId: string): Promise<Partial<Settings>> {
  const { data, error } = await supabase
    .from("settings")
    .select("data")
    .eq("org_id", orgId)
    .maybeSingle<SettingsRow>();
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
  return data?.data ?? {};
}

export async function fetchBootstrapStatus(): Promise<{ initialized: boolean }> {
  const { data, error } = await supabase.rpc("bootstrap_status");
  return unwrapJson<{ initialized: boolean; authenticated: boolean }>(data, error);
}

export async function bootstrapOwner(
  name: string,
  company: string,
  cnpj: string,
): Promise<{ org_id: string }> {
  const { data, error } = await supabase.rpc("bootstrap_owner", {
    p_name: name,
    p_company: company,
    p_cnpj: cnpj || null,
  });
  return unwrapJson<{ org_id: string }>(data, error);
}

// ---------------------------------------------------------------------------
// Catálogo / estoque
// ---------------------------------------------------------------------------
export async function fetchProducts(orgId: string): Promise<Product[]> {
  const { data, error } = await supabase
    .from("v_products_full")
    .select("*")
    .eq("org_id", orgId)
    .order("name")
    .returns<ProductRow[]>();
  return unwrap(data, error).map(mapProduct);
}

/** Consulta real: cobre EANs alternativos e produtos fora da página do catálogo. */
export async function findProductForScan(orgId: string, rawValue: string): Promise<Product | null> {
  if (!orgId) throw new ApiError("AUTH_REQUIRED");
  const signal = AbortSignal.timeout(8000);
  const findOne = async (column: "id" | "internal_code", value: string) => {
    const { data, error } = await supabase
      .from("v_products_full")
      .select("*")
      .eq("org_id", orgId)
      .eq(column, value)
      .abortSignal(signal)
      .maybeSingle<ProductRow>();
    if (error) throw new ApiError(error.message, error.code);
    return data ? mapProduct(data) : null;
  };

  return resolveScan(rawValue, {
    byBarcode: async (barcode) => {
      const { data, error } = await supabase
        .from("product_barcodes")
        .select("product_id")
        .eq("org_id", orgId)
        .eq("barcode", barcode)
        .abortSignal(signal)
        .maybeSingle<{ product_id: string }>();
      if (error) throw new ApiError(error.message, error.code);
      return data ? findOne("id", data.product_id) : null;
    },
    byInternalCode: (code) => findOne("internal_code", code),
    byName: async (name) => {
      const pattern = name.replace(/[\\%_]/g, "\\$&");
      const { data, error } = await supabase
        .from("v_products_full")
        .select("*")
        .eq("org_id", orgId)
        .ilike("name", `%${pattern}%`)
        .order("name")
        .order("id")
        .limit(6)
        .abortSignal(signal)
        .returns<ProductRow[]>();
      return unwrap(data, error).map(mapProduct);
    },
  });
}

export type ProductInput = {
  id: string;
  name: string;
  brand: string;
  category: string;
  supplier: string;
  volume_ml: number;
  barcode: string;
  internal_code: string;
  cost_price: number;
  sale_price: number;
  stock: number | null;
  min_stock: number;
  ncm: string;
  active: boolean;
};

export async function saveProduct(input: ProductInput): Promise<void> {
  const { error } = await supabase.rpc("upsert_product", {
    p: {
      ...(input.id ? { id: input.id } : {}),
      name: input.name,
      brand: input.brand,
      category: input.category,
      supplier: input.supplier,
      volume_ml: input.volume_ml,
      barcode: input.barcode,
      internal_code: input.internal_code,
      cost_price: input.cost_price,
      sale_price: input.sale_price,
      ...(input.stock === null ? {} : { stock: input.stock }),
      min_stock: input.min_stock,
      ncm: input.ncm,
      active: input.active,
    },
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function deleteProduct(id: string): Promise<void> {
  const { error } = await supabase.rpc("delete_product", { p_id: id });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function adjustStock(productId: string, delta: number, reason: string): Promise<void> {
  const { error } = await supabase.rpc("adjust_stock", {
    p_product_id: productId,
    p_delta: delta,
    p_reason: reason,
    p_unit_cost: null,
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function fetchMovements(orgId: string, limit = 100): Promise<Mov[]> {
  const { data, error } = await supabase
    .from("stock_movements")
    .select(
      "id, created_at, movement_type, quantity_delta, balance_after, reason, product:products(name, volume_ml)",
    )
    .eq("org_id", orgId)
    .order("created_at", { ascending: false })
    .limit(limit)
    .returns<MovementRow[]>();
  return unwrap(data, error).map(mapMovement);
}

// ---------------------------------------------------------------------------
// Clientes
// ---------------------------------------------------------------------------
export async function fetchCustomers(orgId: string): Promise<Client[]> {
  const { data, error } = await supabase
    .from("customers")
    .select("*")
    .eq("org_id", orgId)
    .eq("active", true)
    .order("name")
    .returns<CustomerRow[]>();
  return unwrap(data, error).map(mapClient);
}

export type CustomerInput = {
  id: string;
  name: string;
  cpf_cnpj: string;
  whatsapp: string;
  phone: string;
  email: string;
  notes: string;
};

export async function saveCustomer(input: CustomerInput): Promise<void> {
  const { error } = await supabase.rpc("upsert_customer", {
    p: {
      ...(input.id ? { id: input.id } : {}),
      name: input.name,
      cpf_cnpj: input.cpf_cnpj,
      whatsapp: input.whatsapp,
      phone: input.phone,
      email: input.email,
      notes: input.notes,
    },
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function deleteCustomer(id: string): Promise<void> {
  const { error } = await supabase.rpc("delete_customer", { p_id: id });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

// ---------------------------------------------------------------------------
// Vendas
// ---------------------------------------------------------------------------
export async function fetchSales(orgId: string, limit = 300): Promise<Sale[]> {
  const { data, error } = await supabase
    .from("sales")
    .select(
      `id, number, created_at, status, subtotal, item_discount, discount, total,
       payment_method, customer_name, change_amount, fiscal_status, cancel_reason,
       sale_items(id, sale_id, product_id, product_name, barcode, internal_code,
         quantity, unit_price, discount, total, unit_cost, cost_total, ncm, cfop, csosn, origin, unit),
       payments(method, amount, tendered, change_amount, installments, created_at)`,
    )
    .eq("org_id", orgId)
    .order("created_at", { ascending: false })
    .limit(limit)
    .returns<SaleRow[]>();
  return unwrap(data, error).map(mapSale);
}

export type CheckoutItemInput = { productId: string; quantity: number; discount: number };
export type CheckoutPaymentInput = {
  method: string;
  amount: number;
  tendered: number;
  installments: number;
};

export type CheckoutInput = {
  idempotencyKey: string;
  items: CheckoutItemInput[];
  payments: CheckoutPaymentInput[];
  customerId: string | null;
  discount: number;
  notes: string;
};

export async function completeSale(input: CheckoutInput): Promise<Sale> {
  const { data, error } = await supabase.rpc("complete_sale", {
    p_idempotency_key: input.idempotencyKey,
    p_items: input.items.map((item) => ({
      product_id: item.productId,
      quantity: item.quantity,
      discount: item.discount,
    })),
    p_payments: input.payments.map((payment) => ({
      method: payment.method,
      amount: payment.amount,
      tendered: payment.tendered,
      installments: payment.installments,
    })),
    p_customer_id: input.customerId,
    p_discount: input.discount,
    p_notes: input.notes || null,
  });
  return mapSaleResult(unwrapJson<SaleResultJson>(data, error));
}

export async function cancelSale(saleId: string, reason: string): Promise<Sale> {
  const { data, error } = await supabase.rpc("cancel_sale", {
    p_sale_id: saleId,
    p_reason: reason,
  });
  return mapSaleResult(unwrapJson<SaleResultJson>(data, error));
}

export async function downloadSaleXml(
  saleId: string,
): Promise<{ xml: string; accessKey: string; number: number }> {
  const { data, error } = await supabase
    .from("fiscal_documents")
    .select("xml_content, access_key, number")
    .eq("sale_id", saleId)
    .maybeSingle<{ xml_content: string | null; access_key: string | null; number: number }>();
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
  if (!data?.xml_content) throw new ApiError("XML ainda não disponível para esta venda.", "NO_XML");
  return {
    xml: data.xml_content,
    accessKey: data.access_key ?? "",
    number: data.number,
  };
}

// ---------------------------------------------------------------------------
// Caixa
// ---------------------------------------------------------------------------
export async function fetchCash(orgId: string): Promise<CashSummary | null> {
  const { data: open, error: openError } = await supabase
    .from("cash_sessions")
    .select("id")
    .eq("org_id", orgId)
    .eq("status", "open")
    .maybeSingle<{ id: string }>();
  if (openError) throw new ApiError(openError.message, openError.code ?? "DB_ERROR");
  if (!open) return null;

  const { data, error } = await supabase.rpc("cash_session_summary", {
    p_session_id: open.id,
  });
  return mapCash(unwrapJson<CashSummaryJson>(data, error));
}

export async function openCash(amount: number): Promise<CashSummary> {
  const { data, error } = await supabase.rpc("open_cash_session", {
    p_opening_amount: amount,
  });
  return mapCash(unwrapJson<CashSummaryJson>(data, error));
}

export async function closeCash(
  sessionId: string,
  counted: number,
  notes: string,
): Promise<CashSummary> {
  const { data, error } = await supabase.rpc("close_cash_session", {
    p_session_id: sessionId,
    p_counted_amount: counted,
    p_notes: notes || null,
  });
  return mapCash(unwrapJson<CashSummaryJson>(data, error));
}

export async function addCashMovement(
  type: "suprimento" | "sangria",
  amount: number,
  description: string,
): Promise<CashSummary> {
  const { data, error } = await supabase.rpc("cash_movement", {
    p_type: type,
    p_amount: amount,
    p_description: description || null,
  });
  return mapCash(unwrapJson<CashSummaryJson>(data, error));
}

// ---------------------------------------------------------------------------
// Financeiro / relatórios
// ---------------------------------------------------------------------------
type ReportJson = {
  period: { from: string; to: string };
  totals: ReportData["totals"];
  daily: ReportData["daily"];
  payments: ReportData["payments"];
  top_products: ReportData["top_products"];
  monthly: ReportData["monthly"];
  expenses: ExpenseJson[];
  stock: ReportData["stock"];
};

export async function fetchReport(from: string, to: string): Promise<ReportData> {
  const { data, error } = await supabase.rpc("report_dashboard", {
    p_from: from,
    p_to: to,
  });
  const json = unwrapJson<ReportJson>(data, error);
  return {
    period: json.period,
    totals: json.totals,
    daily: json.daily ?? [],
    payments: json.payments ?? [],
    top_products: json.top_products ?? [],
    monthly: json.monthly ?? [],
    expenses: (json.expenses ?? []).map(mapExpense),
    stock: json.stock ?? { items: 0, invested: 0, potential: 0, low: 0, zero: 0 },
  };
}

export type ExpenseInput = {
  id: string;
  description: string;
  amount: number;
  category: string;
  paid: boolean;
  payment_method: string;
  expense_date: string;
  due_date: string;
  document_number: string;
  notes: string;
};

export async function saveExpense(input: ExpenseInput): Promise<void> {
  const { error } = await supabase.rpc("upsert_expense", {
    p: {
      ...(input.id ? { id: input.id } : {}),
      description: input.description,
      amount: input.amount,
      category: input.category,
      paid: input.paid,
      payment_method: input.payment_method || null,
      expense_date: input.expense_date,
      due_date: input.due_date || null,
      document_number: input.document_number,
      notes: input.notes,
    },
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function cancelExpense(id: string): Promise<void> {
  const { error } = await supabase.rpc("cancel_expense", { p_id: id });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

// ---------------------------------------------------------------------------
// Fiscal
// ---------------------------------------------------------------------------
export async function fetchFiscalSettings(): Promise<FiscalSettings> {
  const { data, error } = await supabase.rpc("get_fiscal_settings");
  return mapFiscalSettings(unwrapJson<FiscalSettingsJson>(data, error));
}

export type FiscalSettingsInput = {
  environment: "homologacao" | "producao";
  uf: string;
  series: number;
  next_number: number;
  auto_emit: boolean;
  emission_enabled: boolean;
  cnpj: string;
  ie: string;
  im: string;
  cnae: string;
  crt: number;
  company_name: string;
  trade_name: string;
  address: Address;
  csc_id: string;
  csc_secret: string;
  printer_name: string;
  print_copies: number;
};

export async function saveFiscalSettings(input: FiscalSettingsInput): Promise<FiscalSettings> {
  const { data, error } = await supabase.rpc("update_fiscal_settings", {
    p: {
      environment: input.environment,
      uf: input.uf,
      series: input.series,
      next_number: input.next_number,
      auto_emit: input.auto_emit,
      emission_enabled: input.emission_enabled,
      cnpj: input.cnpj,
      ie: input.ie,
      im: input.im,
      cnae: input.cnae,
      crt: input.crt,
      company_name: input.company_name,
      trade_name: input.trade_name,
      address: input.address,
      csc_id: input.csc_id,
      ...(input.csc_secret ? { csc_secret: input.csc_secret } : {}),
      printer_name: input.printer_name,
      print_copies: input.print_copies,
    },
  });
  return mapFiscalSettings(unwrapJson<FiscalSettingsJson>(data, error));
}

export async function fetchFiscalDashboard(): Promise<FiscalDashboard> {
  const { data, error } = await supabase.rpc("fiscal_dashboard");
  return unwrapJson<FiscalDashboard>(data, error);
}

type FiscalDocumentRow = {
  id: string;
  sale_id: string | null;
  number: number;
  series: number;
  status: string;
  environment: string;
  access_key: string | null;
  protocol: string | null;
  rejection_message: string | null;
  created_at: string;
  authorized_at: string | null;
  is_test: boolean;
};

export async function fetchFiscalDocuments(limit = 20): Promise<FiscalDocument[]> {
  const { data, error } = await supabase
    .from("fiscal_documents")
    .select(
      "id, sale_id, number, series, status, environment, access_key, protocol, rejection_message, created_at, authorized_at, is_test",
    )
    .order("created_at", { ascending: false })
    .limit(limit)
    .returns<FiscalDocumentRow[]>();

  return unwrap(data, error).map((row) => ({
    id: row.id,
    saleId: row.sale_id ?? "",
    number: row.number,
    series: row.series,
    status: row.status,
    environment: row.environment,
    accessKey: row.access_key ?? "",
    protocol: row.protocol ?? "",
    rejectionMessage: row.rejection_message ?? "",
    createdAt: row.created_at,
    authorizedAt: row.authorized_at,
    isTest: row.is_test,
  }));
}

export async function enqueueFiscal(
  saleId: string,
  isTest = false,
): Promise<{ document_id: string; number: number; series: number; status: string }> {
  const { data, error } = await supabase.rpc("enqueue_fiscal_document", {
    p_sale_id: saleId,
    p_is_test: isTest,
  });
  return unwrapJson(data, error);
}

export async function retryFiscal(documentId: string): Promise<void> {
  const { error } = await supabase.rpc("retry_fiscal_document", {
    p_document_id: documentId,
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function cancelFiscal(documentId: string, reason: string): Promise<void> {
  const { error } = await supabase.rpc("cancel_fiscal_document", {
    p_document_id: documentId,
    p_reason: reason,
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function requestSefazStatus(): Promise<void> {
  const { error } = await supabase.rpc("request_fiscal_status");
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function fetchDevices(): Promise<FiscalDevice[]> {
  const { data, error } = await supabase.rpc("list_fiscal_devices");
  return unwrapJson<FiscalDeviceJson[]>(data, error).map(mapDevice);
}

export async function createDevice(name: string): Promise<{
  id: string;
  name: string;
  token: string;
  token_prefix: string;
}> {
  const { data, error } = await supabase.rpc("create_fiscal_device", { p_name: name });
  return unwrapJson(data, error);
}

export async function revokeDevice(id: string): Promise<void> {
  const { error } = await supabase.rpc("revoke_fiscal_device", { p_id: id });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function queuePrint(
  saleId: string,
  kind: "receipt" | "danfe",
  payload: Record<string, unknown> = {},
): Promise<number> {
  const { data, error } = await supabase.rpc("queue_print_job", {
    p_sale_id: saleId,
    p_kind: kind,
    p_payload: payload,
  });
  return unwrapJson<number>(data, error);
}

export type PrintJobStatus = {
  id: number;
  status: "queued" | "processing" | "done" | "error";
  kind: string;
  attempts: number;
  lastError: string;
};

export async function fetchPrintJob(id: number): Promise<PrintJobStatus> {
  const { data, error } = await supabase
    .from("print_jobs")
    .select("id, status, kind, attempts, last_error")
    .eq("id", id)
    .single<{
      id: number;
      status: string;
      kind: string;
      attempts: number;
      last_error: string | null;
    }>();
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
  if (!data) throw new ApiError("Job de impressão não encontrado.", "PRINT_JOB_NOT_FOUND");
  return {
    id: data.id,
    status: data.status as PrintJobStatus["status"],
    kind: data.kind,
    attempts: data.attempts,
    lastError: data.last_error ?? "",
  };
}

// ---------------------------------------------------------------------------
// Equipe
// ---------------------------------------------------------------------------
export async function fetchStaffList(orgId: string): Promise<Staff[]> {
  const { data, error } = await supabase
    .from("staff")
    .select("*")
    .eq("org_id", orgId)
    .order("name")
    .returns<StaffRow[]>();
  return unwrap(data, error).map(mapStaff);
}

export async function updateStaff(
  id: string,
  patch: { role?: StaffRole; active?: boolean; name?: string },
): Promise<void> {
  const { error } = await supabase.from("staff").update(patch).eq("id", id);
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export async function inviteStaff(input: {
  name: string;
  email: string;
  role: StaffRole;
}): Promise<void> {
  const { data, error } = await supabase.functions.invoke("invite-staff", {
    body: input,
  });
  if (error) {
    throw new ApiError(`INVITE_FAILED:${error.message}`, "INVITE_FAILED");
  }
  if (data && typeof data === "object" && "error" in data) {
    throw new ApiError(`INVITE_FAILED:${String(data.error)}`, "INVITE_FAILED");
  }
}

export async function linkStaff(input: {
  name: string;
  email: string;
  role: StaffRole;
}): Promise<void> {
  const { error } = await supabase.rpc("link_staff_by_email", {
    p_email: input.email,
    p_name: input.name,
    p_role: input.role,
    p_max_discount_pct: input.role === "cashier" ? 10 : 0,
  });
  if (error) throw new ApiError(error.message, error.code ?? "DB_ERROR");
}

export { mapExpense };
