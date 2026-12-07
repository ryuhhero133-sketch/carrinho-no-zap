import { ApiError } from "./errors";
import type { Product } from "./types";

export type ScanRepository = {
  byBarcode: (code: string) => Promise<Product | null>;
  byInternalCode: (code: string) => Promise<Product | null>;
  byName: (name: string) => Promise<Product[]>;
};

export function normalizeScan(value: string): string {
  // Mantém zeros à esquerda: EAN/código não é um número.
  return value.trim();
}

export async function resolveScan(
  rawValue: string,
  repository: ScanRepository,
): Promise<Product | null> {
  const value = normalizeScan(rawValue);
  if (!value) return null;
  if (value.length > 128 || /[\x00-\x1f\x7f]/.test(value)) {
    throw new ApiError(
      "Leitura inválida. Configure a pistola para enviar o código seguido de Enter.",
    );
  }

  const byBarcode = await repository.byBarcode(value);
  if (byBarcode) return byBarcode;
  const byCode = await repository.byInternalCode(value);
  if (byCode) return byCode;

  // Nunca troca um EAN desconhecido por um nome que apenas contenha esses dígitos.
  if (/^\d+$/.test(value)) return null;
  const matches = await repository.byName(value);
  const exact = matches.filter((product) => product.nome.toLowerCase() === value.toLowerCase());
  if (exact.length === 1) return exact[0] ?? null;
  if (matches.length === 1) return matches[0] ?? null;
  if (matches.length > 1) {
    throw new ApiError(
      "Mais de um produto encontrado. Use o código de barras ou selecione o produto.",
    );
  }
  return null;
}
