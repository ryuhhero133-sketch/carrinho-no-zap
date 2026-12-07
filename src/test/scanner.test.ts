import { describe, expect, it, vi } from "vitest";
import { act, renderHook } from "@testing-library/react";
import { cartReducer, type CartState } from "@/lib/pdv/cart";
import { normalizeScan, resolveScan, type ScanRepository } from "@/lib/pdv/scanner";
import { useCart } from "@/lib/pdv/useCart";
import type { Product } from "@/lib/pdv/types";

function product(overrides: Partial<Product> = {}): Product {
  return {
    id: "produto-teste",
    nome: "Produto de teste",
    marca: "",
    categoria: "",
    ml: 100,
    barras: "0001234567890",
    codigo: "001",
    custo: 10,
    preco: 20,
    estoque: 2,
    minimo: 1,
    fornecedor: "",
    ncm: "33030010",
    ativo: true,
    unidade: "UN",
    cfop: "5102",
    csosn: "102",
    origem: 0,
    ...overrides,
  };
}

function repository() {
  return {
    byBarcode: vi.fn<(value: string) => Promise<Product | null>>().mockResolvedValue(null),
    byInternalCode: vi.fn<(value: string) => Promise<Product | null>>().mockResolvedValue(null),
    byName: vi.fn<(value: string) => Promise<Product[]>>().mockResolvedValue([]),
  } satisfies ScanRepository;
}

describe("Leitor de códigos de barras (teclado USB)", () => {
  it("preserva zeros à esquerda e remove o terminador CR/LF", () => {
    expect(normalizeScan("0001234567890\r\n")).toBe("0001234567890");
  });

  it("não consulta o servidor em leitura vazia", async () => {
    const repo = repository();
    expect(await resolveScan("\r\n", repo)).toBeNull();
    expect(repo.byBarcode).not.toHaveBeenCalled();
  });

  it("aceita um EAN alternativo, mesmo que não seja o principal do produto", async () => {
    const repo = repository();
    const found = product();
    repo.byBarcode.mockResolvedValue(found);
    expect(await resolveScan("7891234567890\r", repo)).toEqual(found);
    expect(repo.byBarcode).toHaveBeenCalledWith("7891234567890");
    expect(repo.byInternalCode).not.toHaveBeenCalled();
  });

  it("aceita código interno exato quando não há EAN correspondente", async () => {
    const repo = repository();
    const found = product();
    repo.byInternalCode.mockResolvedValue(found);
    expect(await resolveScan("001\n", repo)).toEqual(found);
    expect(repo.byInternalCode).toHaveBeenCalledWith("001");
  });

  it("não substitui EAN desconhecido por produto cujo nome contém os dígitos", async () => {
    const repo = repository();
    repo.byName.mockResolvedValue([product({ nome: "Perfume 7891234567890" })]);
    expect(await resolveScan("7891234567890", repo)).toBeNull();
    expect(repo.byName).not.toHaveBeenCalled();
  });

  it("recusa pesquisa ambígua por nome em vez de escolher um produto errado", async () => {
    const repo = repository();
    repo.byName.mockResolvedValue([
      product({ id: "a", nome: "Perfume A" }),
      product({ id: "b", nome: "Perfume B" }),
    ]);
    await expect(resolveScan("Perfume", repo)).rejects.toThrow("Mais de um produto");
  });

  it("mantém pesquisa manual por nome exato", async () => {
    const repo = repository();
    const found = product({ nome: "Perfume A" });
    repo.byName.mockResolvedValue([found, product({ id: "b", nome: "Perfume A Gold" })]);
    expect(await resolveScan("perfume a", repo)).toEqual(found);
  });

  it("rejeita controles no meio da leitura sem consultar produtos", async () => {
    const repo = repository();
    await expect(resolveScan("7891\n2345", repo)).rejects.toThrow("Leitura inválida");
    expect(repo.byBarcode).not.toHaveBeenCalled();
  });

  it("propaga falhas de rede sem inventar um produto ou venda local", async () => {
    const repo = repository();
    repo.byBarcode.mockRejectedValue(new Error("Falha de rede"));
    await expect(resolveScan("7891234567890", repo)).rejects.toThrow("Falha de rede");
    expect(repo.byInternalCode).not.toHaveBeenCalled();
  });
});

describe("Quantidade das leituras no carrinho", () => {
  it("processa leituras repetidas em um mesmo batch sem perder eventos nem exceder o saldo", () => {
    const { result } = renderHook(() => useCart());
    act(() => {
      result.current.add(product());
      result.current.add(product());
      result.current.add(product());
    });
    expect(result.current.cart).toHaveLength(1);
    expect(result.current.cart[0]?.qtd).toBe(2);
    expect(result.current.msg).toContain("Estoque máximo");
  });

  it("não adiciona produto inativo ou sem estoque", () => {
    const empty: CartState = { items: [], message: "" };
    expect(cartReducer(empty, { type: "add", product: product({ ativo: false }) }).items).toEqual(
      [],
    );
    expect(cartReducer(empty, { type: "add", product: product({ estoque: 0 }) }).items).toEqual([]);
  });
});
