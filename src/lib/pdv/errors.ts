export class ApiError extends Error {
  code: string;

  constructor(message: string, code = "UNKNOWN") {
    super(message);
    this.name = "ApiError";
    this.code = code;
  }
}

const MESSAGES: Record<string, string> = {
  CASH_CLOSED: "O caixa está fechado. Abra o caixa para vender.",
  CASH_ALREADY_CLOSED: "Este caixa já foi fechado.",
  CASH_SESSION_NOT_FOUND: "Caixa não encontrado.",
  INVALID_OPENING_AMOUNT: "Valor de abertura inválido.",
  INVALID_COUNTED_AMOUNT: "Valor conferido inválido.",
  INVALID_AMOUNT: "Informe um valor maior que zero.",
  INSUFFICIENT_CASH: "Saldo insuficiente em dinheiro no caixa.",
  INVALID_CASH_MOVEMENT: "Tipo de movimentação de caixa inválido.",
  FORBIDDEN: "Seu perfil não tem permissão para esta ação.",
  AUTH_REQUIRED: "Sessão expirada. Entre novamente.",
  AUTH_USER_NOT_FOUND:
    "Este e-mail ainda não tem usuário no Supabase Auth. Crie o usuário em Authentication → Users e tente conectar.",
  ALREADY_INITIALIZED: "O PDV já foi configurado.",
  NAME_AND_COMPANY_REQUIRED: "Informe seu nome e o nome da empresa.",
  INVALID_CNPJ: "CNPJ inválido. Informe os 14 dígitos.",
  INVALID_DOCUMENT: "CPF/CNPJ inválido.",
  CUSTOMER_DOCUMENT_TAKEN: "Já existe um cliente com este CPF/CNPJ.",
  CUSTOMER_NAME_REQUIRED: "Informe o nome do cliente.",
  CUSTOMER_NOT_FOUND: "Cliente não encontrado.",
  LAST_OWNER_REQUIRED: "A loja precisa de pelo menos um proprietário ativo.",
  STAFF_ORG_IMMUTABLE: "Não é possível mover um funcionário de empresa.",
  STAFF_USER_IMMUTABLE: "Não é possível trocar o usuário vinculado ao funcionário.",
  PRODUCT_NAME_REQUIRED: "Informe o nome do produto.",
  PRODUCT_NOT_FOUND: "Produto não encontrado.",
  PRODUCT_INACTIVE: "Este produto está inativo.",
  PRODUCT_CODE_OR_BARCODE_TAKEN: "Código interno ou código de barras já cadastrado.",
  BARCODE_TAKEN: "Este código de barras já pertence a outro produto.",
  INSUFFICIENT_STOCK: "Estoque insuficiente para concluir a venda.",
  INVALID_QUANTITY: "Quantidade inválida.",
  EMPTY_SALE: "Adicione pelo menos um produto.",
  TOO_MANY_ITEMS: "Muitos itens nesta venda.",
  PAYMENT_REQUIRED: "Informe a forma de pagamento.",
  INVALID_PAYMENT_METHOD: "Forma de pagamento inválida.",
  INVALID_PAYMENT_AMOUNT: "Valor de pagamento inválido.",
  INSUFFICIENT_PAYMENT: "O valor pago é menor que o total da venda.",
  PAYMENT_EXCEEDS_TOTAL: "O valor pago é maior que o total da venda.",
  INVALID_SALE_DISCOUNT: "Desconto maior que o valor da venda.",
  INVALID_ITEM_DISCOUNT: "Desconto maior que o valor do item.",
  DISCOUNT_LIMIT: "Desconto acima do limite permitido para o seu perfil.",
  IDEMPOTENCY_KEY_REQUIRED: "Não foi possível identificar esta venda. Tente novamente.",
  SALE_NOT_FOUND: "Venda não encontrada.",
  SALE_ALREADY_CANCELLED: "Esta venda já foi cancelada.",
  CANCEL_REASON_REQUIRED: "Informe o motivo do cancelamento.",
  FISCAL_NOT_CONFIGURED: "Fiscal não configurado. Preencha os dados fiscais em Configurações.",
  FISCAL_EMISSION_DISABLED: "A emissão fiscal está desativada em Configurações.",
  NEXT_NUMBER_TOO_LOW:
    "O próximo número não pode ser menor que o último número já reservado. Ajuste a série ou aguarde a SEFAZ.",
  FISCAL_CANCEL_REASON_TOO_SHORT:
    "Para cancelar uma NFC-e autorizada, o motivo precisa ter pelo menos 15 caracteres.",
  DOCUMENT_NOT_FOUND: "Documento fiscal não encontrado.",
  DOCUMENT_NOT_AUTHORIZED: "Somente NFC-e autorizada pode ser cancelada.",
  DOCUMENT_ALREADY_AUTHORIZED: "Esta NFC-e já está autorizada.",
  JOB_ALREADY_QUEUED: "Já existe uma emissão na fila para esta venda.",
  INVALID_DEVICE_TOKEN: "Token do conector inválido ou revogado.",
  DEVICE_NAME_REQUIRED: "Informe um nome para o conector.",
  EXPENSE_NOT_FOUND: "Despesa não encontrada.",
  DESCRIPTION_REQUIRED: "Informe a descrição da despesa.",
  CSC_REQUIRED: "Informe o CSC de homologação/produção.",
  IE_REQUIRED: "Informe a Inscrição Estadual.",
  INVALID_ENVIRONMENT: "Ambiente fiscal inválido.",
  FISCAL_SETTINGS_NOT_FOUND: "Configuração fiscal não encontrada.",
  INVALID_PERIOD: "Período inválido.",
  PERIOD_TOO_LONG: "O período máximo para relatórios é de 366 dias.",
  EMPTY_RESPONSE: "O servidor não retornou dados.",
};

export function friendlyError(error: unknown): string {
  const raw = error instanceof Error ? error.message : String(error);
  const [rawCode, ...rest] = raw.split(":");
  const code = (rawCode ?? "").trim();
  const detail = rest.join(":").trim();

  if (code === "Invalid login credentials") return "E-mail ou senha inválidos.";
  if (code === "Email not confirmed")
    return "Confirme seu e-mail antes de entrar. Verifique a caixa de entrada.";
  if (code === "User already registered") return "Este e-mail já possui conta. Faça login.";
  if (code === "JWT expired") return "Sessão expirada. Entre novamente.";
  if (raw.includes("Could not find the function") || raw.includes("Could not find the table")) {
    return "Banco ainda não configurado. Aplique as migrations do Supabase (supabase/APPLY_ALL.sql) e recarregue.";
  }
  if (raw.includes("duplicate key")) return "Este registro já existe.";
  if (raw.includes("permission denied")) return "Sem permissão para acessar este dado.";
  if (raw.includes("Failed to fetch") || raw.includes("fetch failed"))
    return "Não foi possível conectar ao servidor. Verifique a internet.";

  const base = MESSAGES[code];
  if (base) return detail ? `${base} (${detail})` : base;

  if (raw.startsWith("FISCAL_NOT_CONFIGURED")) {
    return detail
      ? `Fiscal não configurado. Faltando: ${detail}.`
      : (MESSAGES["FISCAL_NOT_CONFIGURED"] ?? raw);
  }
  if (raw.startsWith("DISCOUNT_LIMIT")) {
    return `Desconto acima do limite permitido (${detail}%).`;
  }
  if (raw.startsWith("INSUFFICIENT_STOCK")) {
    return detail ? `Estoque insuficiente: ${detail}.` : (MESSAGES["INSUFFICIENT_STOCK"] ?? raw);
  }
  if (raw.startsWith("PRODUCT_INACTIVE")) {
    return detail ? `Produto inativo: ${detail}.` : "Produto inativo.";
  }

  return raw || "Erro inesperado. Tente novamente.";
}
