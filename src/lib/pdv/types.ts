export type StaffRole =
  "owner" | "admin" | "manager" | "cashier" | "stock" | "finance" | "fiscal" | "viewer";

export type Address = {
  cep: string;
  street: string;
  number: string;
  complement: string;
  district: string;
  city: string;
  state: string;
  ibge_code: string;
};

export type Staff = {
  id: string;
  orgId: string;
  userId: string;
  name: string;
  email: string;
  phone: string;
  role: StaffRole;
  active: boolean;
  maxDiscountPct: number;
  createdAt: string;
  lastSeenAt: string | null;
};

export type Organization = {
  id: string;
  slug: string;
  legalName: string;
  tradeName: string;
  cnpj: string;
  ie: string;
  im: string;
  crt: number;
  taxRegime: string;
  address: Address;
  phone: string;
  email: string;
  timezone: string;
};

export type Product = {
  id: string;
  nome: string;
  marca: string;
  categoria: string;
  ml: number;
  barras: string;
  codigo: string;
  custo: number;
  preco: number;
  estoque: number;
  minimo: number;
  fornecedor: string;
  ncm: string;
  ativo: boolean;
  unidade: string;
  cfop: string;
  csosn: string;
  origem: number;
};

export type Item = { p: Product; qtd: number; desc: number };

export type SaleLine = {
  productId: string;
  nome: string;
  barcode: string;
  qtd: number;
  preco: number;
  desc: number;
  custo: number;
  total: number;
};

export type PaymentLine = {
  method: string;
  amount: number;
  tendered: number;
  change: number;
  installments: number;
};

export type FiscalStatus =
  "not_required" | "pending" | "authorized" | "rejected" | "cancelled" | "contingency";

export type FiscalInfo = {
  documentId: string;
  number: number;
  series: number;
  status: string;
  environment: string;
  accessKey: string;
  protocol: string;
  qrCode: string;
  qrUrl: string;
  rejectionMessage: string;
};

export type Sale = {
  id: string;
  number: number;
  data: string;
  itens: SaleLine[];
  subtotal: number;
  desconto: number;
  total: number;
  forma: string;
  cliente: string;
  troco: number;
  status: "completed" | "cancelled";
  fiscalStatus: FiscalStatus;
  fiscal: FiscalInfo | null;
  pagamentos: PaymentLine[];
  cancelReason: string;
};

export type Client = {
  id: string;
  nome: string;
  cpf: string;
  whatsapp: string;
  phone: string;
  email: string;
  obs: string;
};

export type Mov = {
  id: number;
  data: string;
  produto: string;
  tipo: "Entrada" | "Saída";
  qtd: number;
  saldo: number;
  motivo: string;
};

export type CashMovement = {
  id: number;
  type: string;
  amount: number;
  description: string;
  saleId: string | null;
  createdAt: string;
};

export type CashSummary = {
  id: string;
  status: "open" | "closed";
  openedAt: string;
  closedAt: string | null;
  openingAmount: number;
  countedAmount: number | null;
  expectedAmount: number;
  difference: number | null;
  notes: string;
  totals: {
    sales: number;
    suprimentos: number;
    sangrias: number;
    despesas: number;
    estornos: number;
  };
  movements: CashMovement[];
};

export type Expense = {
  id: string;
  description: string;
  amount: number;
  status: "pending" | "paid" | "cancelled";
  expenseDate: string;
  category: string;
  paymentMethod: string;
};

export type ReportData = {
  period: { from: string; to: string };
  totals: {
    revenue: number;
    cost: number;
    profit: number;
    ticket: number;
    sales_count: number;
    items_sold: number;
    discounts: number;
    income: number;
    expenses: number;
    balance: number;
  };
  daily: { label: string; date: string; value: number; sales: number }[];
  payments: { label: string; value: number; sales: number }[];
  top_products: { label: string; value: number; revenue: number }[];
  monthly: { label: string; value: number; sales: number }[];
  expenses: Expense[];
  stock: {
    items: number;
    invested: number;
    potential: number;
    low: number;
    zero: number;
  };
};

export type FiscalSettings = {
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
  address: Partial<Address>;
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

export type FiscalDashboard = {
  configured: boolean;
  emission_enabled: boolean;
  environment: string;
  missing_fields: string[];
  documents: Record<string, number>;
  queue: Record<string, number>;
  devices_online: number;
  last_status: Record<string, unknown> | null;
  last_status_at: string | null;
};

export type FiscalDevice = {
  id: string;
  name: string;
  token_prefix: string;
  active: boolean;
  last_seen_at: string | null;
  created_at: string;
};

export type FiscalDocument = {
  id: string;
  saleId: string;
  number: number;
  series: number;
  status: string;
  environment: string;
  accessKey: string;
  protocol: string;
  rejectionMessage: string;
  createdAt: string;
  authorizedAt: string | null;
  isTest: boolean;
};

export type Settings = {
  max_discount_cashier: number;
  receipt_footer: string;
  print_mode: string;
  low_stock_alert: boolean;
};

// ---------------------------------------------------------------------------
// Linhas do banco (snake_case). Tipadas para evitar any no restante do app.
// ---------------------------------------------------------------------------
export type ProductRow = {
  id: string;
  org_id: string;
  internal_code: string;
  name: string;
  description: string | null;
  volume_ml: number;
  unit: string;
  cost_price: number | string;
  sale_price: number | string;
  min_stock: number | string;
  ncm: string;
  cest: string | null;
  cfop: string;
  csosn: string;
  origin: number;
  tax: Record<string, unknown>;
  active: boolean;
  created_at: string;
  updated_at: string;
  brand_name: string;
  category_name: string;
  supplier_name: string;
  stock_quantity: number | string;
  barcode: string;
};

export type StaffRow = {
  id: string;
  org_id: string;
  user_id: string;
  name: string;
  email: string | null;
  phone: string | null;
  cpf: string | null;
  role: StaffRole;
  active: boolean;
  max_discount_pct: number | string;
  commission_pct: number | string;
  hired_at: string | null;
  last_seen_at: string | null;
  created_at: string;
  updated_at: string;
};

export type OrganizationRow = {
  id: string;
  slug: string;
  legal_name: string;
  trade_name: string;
  cnpj: string | null;
  ie: string | null;
  im: string | null;
  crt: number;
  tax_regime: string;
  address: Partial<Address> | null;
  phone: string | null;
  email: string | null;
  timezone: string;
};

export type SettingsRow = { data: Partial<Settings> | null };

export type CustomerRow = {
  id: string;
  name: string;
  cpf_cnpj: string | null;
  phone: string | null;
  whatsapp: string | null;
  email: string | null;
  notes: string | null;
  active: boolean;
};

export type SaleItemRow = {
  id: number;
  sale_id: string;
  product_id: string | null;
  product_name: string;
  barcode: string | null;
  internal_code: string | null;
  quantity: number | string;
  unit_price: number | string;
  discount: number | string;
  total: number | string;
  unit_cost: number | string;
  cost_total: number | string;
  ncm: string | null;
  cfop: string | null;
  csosn: string | null;
  origin: number | null;
  unit: string | null;
};

export type PaymentRow = {
  method: string;
  amount: number | string;
  tendered: number | string;
  change_amount: number | string;
  installments: number;
  created_at: string;
};

export type SaleRow = {
  id: string;
  number: number;
  created_at: string;
  status: "completed" | "cancelled";
  subtotal: number | string;
  item_discount: number | string;
  discount: number | string;
  total: number | string;
  payment_method: string | null;
  customer_name: string | null;
  change_amount: number | string;
  fiscal_status: FiscalStatus;
  cancel_reason: string | null;
  sale_items: SaleItemRow[] | null;
  payments: PaymentRow[] | null;
};

export type MovementRow = {
  id: number;
  created_at: string;
  movement_type: string;
  quantity_delta: number | string;
  balance_after: number | string;
  reason: string | null;
  product: { name: string; volume_ml: number } | null;
};

export type CashSessionRow = { id: string };

export type SaleResultJson = {
  id: string;
  number: number;
  data: string;
  status: "completed" | "cancelled";
  subtotal: number;
  item_discount: number;
  discount: number;
  total: number;
  forma: string;
  cliente: string | null;
  troco: number;
  fiscal_status: FiscalStatus;
  fiscal: {
    document_id: string;
    number: number;
    series: number;
    status: string;
    environment: string;
    access_key: string | null;
    protocol: string | null;
    qr_code: string | null;
    qr_url: string | null;
    rejection_message: string | null;
  } | null;
  itens: {
    product_id: string | null;
    nome: string;
    barcode: string | null;
    qtd: number;
    preco: number;
    desc: number;
    total: number;
    custo: number;
  }[];
  pagamentos: {
    method: string;
    amount: number;
    tendered: number;
    change: number;
    installments: number;
  }[];
};

export type CashSummaryJson = {
  id: string;
  status: "open" | "closed";
  opened_at: string;
  closed_at: string | null;
  opening_amount: number;
  counted_amount: number | null;
  expected_amount: number;
  difference: number | null;
  notes: string | null;
  totals: {
    sales: number;
    suprimentos: number;
    sangrias: number;
    despesas: number;
    estornos: number;
  };
  movements: {
    id: number;
    type: string;
    amount: number;
    description: string | null;
    sale_id: string | null;
    created_at: string;
  }[];
};
