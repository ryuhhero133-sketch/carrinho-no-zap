import { useState, type FormEvent } from "react";
import { toast } from "sonner";
import { Modal, btnGold, inputCls } from "./Modal";
import { brl } from "@/lib/pdv/format";
import { friendlyError } from "@/lib/pdv/errors";
import { zapLink } from "@/lib/pdv/whatsapp";
import type { Client, Sale } from "@/lib/pdv/types";
import type { CustomerInput } from "@/lib/pdv/api";

const EMPTY: Client = {
  id: "",
  nome: "",
  cpf: "",
  whatsapp: "",
  phone: "",
  email: "",
  obs: "",
};

export function Clientes({
  clients,
  sales,
  onClose,
  onSave,
  onRemove,
}: {
  clients: Client[];
  sales: Sale[];
  onClose: () => void;
  onSave: (input: CustomerInput) => Promise<void>;
  onRemove: (id: string) => Promise<void>;
}) {
  const [form, setForm] = useState<Client>(EMPTY);
  const [busy, setBusy] = useState(false);

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (!form.nome.trim()) return;
    setBusy(true);
    try {
      await onSave({
        id: form.id,
        name: form.nome,
        cpf_cnpj: form.cpf,
        whatsapp: form.whatsapp,
        phone: form.phone,
        email: form.email,
        notes: form.obs,
      });
      toast.success(form.id ? "Cliente atualizado." : "Cliente adicionado.");
      setForm(EMPTY);
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleRemove(client: Client) {
    if (!window.confirm(`Remover o cliente ${client.nome}? O histórico de vendas é preservado.`)) {
      return;
    }
    try {
      await onRemove(client.id);
      toast.success("Cliente removido.");
      if (form.id === client.id) setForm(EMPTY);
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  return (
    <Modal title="Clientes" onClose={onClose} wide>
      <form className="grid gap-2 sm:grid-cols-3" onSubmit={handleSubmit}>
        <input
          className={inputCls}
          placeholder="Nome"
          value={form.nome}
          onChange={(event) => setForm({ ...form, nome: event.target.value })}
        />
        <input
          className={inputCls}
          placeholder="CPF/CNPJ (opcional)"
          value={form.cpf}
          onChange={(event) => setForm({ ...form, cpf: event.target.value })}
        />
        <input
          className={inputCls}
          placeholder="WhatsApp"
          value={form.whatsapp}
          onChange={(event) => setForm({ ...form, whatsapp: event.target.value })}
        />
        <input
          className={inputCls}
          placeholder="E-mail"
          value={form.email}
          onChange={(event) => setForm({ ...form, email: event.target.value })}
        />
        <input
          className={inputCls}
          placeholder="Observações"
          value={form.obs}
          onChange={(event) => setForm({ ...form, obs: event.target.value })}
        />
        <button disabled={busy || !form.nome.trim()} className={btnGold}>
          {form.id ? "Salvar" : "Adicionar"}
        </button>
      </form>

      <div className="mt-4 space-y-2">
        {clients.map((client) => {
          const history = sales.filter(
            (sale) => sale.cliente.toLowerCase() === client.nome.toLowerCase(),
          );
          return (
            <div
              key={client.id}
              className="flex flex-wrap items-center justify-between gap-2 rounded-md border border-gold/30 p-3 text-sm"
            >
              <div>
                <b>{client.nome}</b>{" "}
                <span className="text-pearl/60">
                  {client.whatsapp} {client.email}
                </span>
                <div className="text-pearl/60">
                  {history.length} compras · total{" "}
                  {brl(history.reduce((sum, sale) => sum + sale.total, 0))}
                </div>
              </div>
              <div className="flex gap-2">
                {client.whatsapp && (
                  <a
                    className="text-zap"
                    target="_blank"
                    rel="noreferrer"
                    href={zapLink(
                      `Olá ${client.nome}! Aqui é da Eduardo e Borges Perfumaria 💜`,
                      `55${client.whatsapp.replace(/\D/g, "")}`,
                    )}
                  >
                    Zap
                  </a>
                )}
                <button className="text-gold" onClick={() => setForm(client)}>
                  Editar
                </button>
                <button className="text-destructive" onClick={() => void handleRemove(client)}>
                  Remover
                </button>
              </div>
            </div>
          );
        })}
        {clients.length === 0 && <p className="text-pearl/60">Nenhum cliente cadastrado.</p>}
      </div>
    </Modal>
  );
}
