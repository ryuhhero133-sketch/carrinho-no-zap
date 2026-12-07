import type {
  Address,
  CashSummary,
  CashSummaryJson,
  Client,
  CustomerRow,
  Expense,
  FiscalDevice,
  FiscalInfo,
  FiscalSettings,
  Mov,
  MovementRow,
  Organization,
  OrganizationRow,
  Product,
  ProductRow,
  Sale,
  SaleItemRow,
  SaleLine,
  SaleResultJson,
  SaleRow,
  Staff,
  StaffRow,
  FiscalStatus,
} from "./types";

const n = (value: number | string | null | undefined) => Number(value ?? 0);

export function toAddress(value: Partial<Address> | null | undefined): Address {
  return {
    cep: value?.cep ?? "",
    street: value?.street ?? "",
    number: value?.number ?? "",
    complement: value?.complement ?? "",
    district: value?.district ?? "",
    city: value?.city ?? "",
    state: value?.state ?? "PE",
    ibge_code: value?.ibge_code ?? "",
  };
}

export function mapStaff(row: StaffRow): Staff {
  return {
    id: row.id,
    orgId: row.org_id,
    userId: row.user_id,
    name: row.name,
    email: row.email ?? "",
    phone: row.phone ?? "",
    role: row.role,
    active: row.active,
    maxDiscountPct: n(row.max_discount_pct),
    createdAt: row.created_at,
    lastSeenAt: row.last_seen_at,
  };
}

export function mapOrganization(row: OrganizationRow): Organization {
  return {
    id: row.id,
    slug: row.slug,
    legalName: row.legal_name,
    tradeName: row.trade_name,
    cnpj: row.cnpj ?? "",
    ie: row.ie ?? "",
    im: row.im ?? "",
    crt: row.crt,
    taxRegime: row.tax_regime,
    address: toAddress(row.address),
    phone: row.phone ?? "",
    email: row.email ?? "",
    timezone: row.timezone,
  };
}

export function mapProduct(row: ProductRow): Product {
  return {
    id: row.id,
    nome: row.name,
    marca: row.brand_name || "",
    categoria: row.category_name || "",
    ml: n(row.volume_ml),
    barras: row.barcode || "",
    codigo: row.internal_code || "",
    custo: n(row.cost_price),
    preco: n(row.sale_price),
    estoque: n(row.stock_quantity),
    minimo: n(row.min_stock),
    fornecedor: row.supplier_name || "",
    ncm: row.ncm || "",
    ativo: row.active,
    unidade: row.unit || "UN",
    cfop: row.cfop || "5102",
    csosn: row.csosn || "102",
    origem: row.origin ?? 0,
  };
}

export function mapClient(row: CustomerRow): Client {
  return {
    id: row.id,
    nome: row.name,
    cpf: row.cpf_cnpj ?? "",
    whatsapp: row.whatsapp ?? "",
    phone: row.phone ?? "",
    email: row.email ?? "",
    obs: row.notes ?? "",
  };
}

function mapSaleItem(row: SaleItemRow): SaleLine {
  return {
    productId: row.product_id ?? "",
    nome: row.product_name,
    barcode: row.barcode ?? "",
    qtd: n(row.quantity),
    preco: n(row.unit_price),
    desc: n(row.discount),
    custo: n(row.unit_cost),
    total: n(row.total),
  };
}

const FISCAL_STATUSES: FiscalStatus[] = [
  "not_required",
  "pending",
  "authorized",
  "rejected",
  "cancelled",
  "contingency",
];

function toFiscalStatus(value: string | null | undefined): FiscalStatus {
  return FISCAL_STATUSES.includes(value as FiscalStatus) ? (value as FiscalStatus) : "not_required";
}

export function mapSale(row: SaleRow): Sale {
  return {
    id: row.id,
    number: row.number,
    data: row.created_at,
    itens: [...(row.sale_items ?? [])].sort((a, b) => a.id - b.id).map(mapSaleItem),
    subtotal: n(row.subtotal),
    desconto: n(row.item_discount) + n(row.discount),
    total: n(row.total),
    forma: row.payment_method ?? "—",
    cliente: row.customer_name ?? "",
    troco: n(row.change_amount),
    status: row.status,
    fiscalStatus: toFiscalStatus(row.fiscal_status),
    fiscal: null,
    pagamentos: [...(row.payments ?? [])]
      .sort((a, b) => a.created_at.localeCompare(b.created_at))
      .map((p) => ({
        method: p.method,
        amount: n(p.amount),
        tendered: n(p.tendered),
        change: n(p.change_amount),
        installments: p.installments,
      })),
    cancelReason: row.cancel_reason ?? "",
  };
}

export function mapSaleResult(json: SaleResultJson): Sale {
  const fiscal: FiscalInfo | null = json.fiscal
    ? {
        documentId: json.fiscal.document_id,
        number: json.fiscal.number,
        series: json.fiscal.series,
        status: json.fiscal.status,
        environment: json.fiscal.environment,
        accessKey: json.fiscal.access_key ?? "",
        protocol: json.fiscal.protocol ?? "",
        qrCode: json.fiscal.qr_code ?? "",
        qrUrl: json.fiscal.qr_url ?? "",
        rejectionMessage: json.fiscal.rejection_message ?? "",
      }
    : null;

  return {
    id: json.id,
    number: json.number,
    data: json.data,
    itens: (json.itens ?? []).map((i) => ({
      productId: i.product_id ?? "",
      nome: i.nome,
      barcode: i.barcode ?? "",
      qtd: n(i.qtd),
      preco: n(i.preco),
      desc: n(i.desc),
      custo: n(i.custo),
      total: n(i.total),
    })),
    subtotal: n(json.subtotal),
    desconto: n(json.item_discount) + n(json.discount),
    total: n(json.total),
    forma: json.forma ?? "—",
    cliente: json.cliente ?? "",
    troco: n(json.troco),
    status: json.status,
    fiscalStatus: toFiscalStatus(json.fiscal_status),
    fiscal,
    pagamentos: (json.pagamentos ?? []).map((p) => ({
      method: p.method,
      amount: n(p.amount),
      tendered: n(p.tendered),
      change: n(p.change),
      installments: p.installments,
    })),
    cancelReason: "",
  };
}

export function mapMovement(row: MovementRow): Mov {
  const delta = n(row.quantity_delta);
  return {
    id: row.id,
    data: row.created_at,
    produto: row.product?.name ?? "Produto removido",
    tipo: delta > 0 ? "Entrada" : "Saída",
    qtd: Math.abs(delta),
    saldo: n(row.balance_after),
    motivo: row.reason ?? "",
  };
}

export function mapCash(json: CashSummaryJson): CashSummary {
  return {
    id: json.id,
    status: json.status,
    openedAt: json.opened_at,
    closedAt: json.closed_at,
    openingAmount: n(json.opening_amount),
    countedAmount: json.counted_amount === null ? null : n(json.counted_amount),
    expectedAmount: n(json.expected_amount),
    difference: json.difference === null ? null : n(json.difference),
    notes: json.notes ?? "",
    totals: {
      sales: n(json.totals?.sales),
      suprimentos: n(json.totals?.suprimentos),
      sangrias: n(json.totals?.sangrias),
      despesas: n(json.totals?.despesas),
      estornos: n(json.totals?.estornos),
    },
    movements: (json.movements ?? []).map((m) => ({
      id: m.id,
      type: m.type,
      amount: n(m.amount),
      description: m.description ?? "",
      saleId: m.sale_id,
      createdAt: m.created_at,
    })),
  };
}

export type FiscalSettingsJson = {
  environment: "homologacao" | "producao";
  uf: string;
  model: number;
  series: number;
  next_number: number;
  auto_emit: boolean;
  emission_enabled: boolean;
  cnpj: string | null;
  ie: string | null;
  im: string | null;
  cnae: string | null;
  crt: number;
  company_name: string | null;
  trade_name: string | null;
  address: Partial<Address> | null;
  certificate_subject: string | null;
  certificate_valid_until: string | null;
  certificate_checked_at: string | null;
  last_status: Record<string, unknown> | null;
  last_status_at: string | null;
  printer_name: string | null;
  print_copies: number;
  csc_id: string | null;
  has_csc: boolean;
  missing_fields: string[];
  configured: boolean;
};

export function mapFiscalSettings(row: FiscalSettingsJson): FiscalSettings {
  return {
    environment: row.environment,
    uf: row.uf,
    model: row.model,
    series: row.series,
    next_number: row.next_number,
    auto_emit: row.auto_emit,
    emission_enabled: row.emission_enabled,
    cnpj: row.cnpj,
    ie: row.ie,
    im: row.im,
    cnae: row.cnae,
    crt: row.crt,
    company_name: row.company_name,
    trade_name: row.trade_name,
    address: toAddress(row.address),
    certificate_subject: row.certificate_subject,
    certificate_valid_until: row.certificate_valid_until,
    certificate_checked_at: row.certificate_checked_at,
    last_status: row.last_status,
    last_status_at: row.last_status_at,
    printer_name: row.printer_name,
    print_copies: row.print_copies,
    csc_id: row.csc_id,
    has_csc: row.has_csc,
    missing_fields: row.missing_fields ?? [],
    configured: row.configured,
  };
}

export type FiscalDeviceJson = {
  id: string;
  name: string;
  token_prefix: string;
  active: boolean;
  last_seen_at: string | null;
  created_at: string;
};

export function mapDevice(row: FiscalDeviceJson): FiscalDevice {
  return {
    id: row.id,
    name: row.name,
    token_prefix: row.token_prefix,
    active: row.active,
    last_seen_at: row.last_seen_at,
    created_at: row.created_at,
  };
}

export type ExpenseJson = {
  id: string;
  description: string;
  amount: number;
  status: "pending" | "paid" | "cancelled";
  expense_date: string;
  category: string;
  payment_method: string | null;
};

export function mapExpense(row: ExpenseJson): Expense {
  return {
    id: row.id,
    description: row.description,
    amount: n(row.amount),
    status: row.status,
    expenseDate: row.expense_date,
    category: row.category,
    paymentMethod: row.payment_method ?? "",
  };
}
