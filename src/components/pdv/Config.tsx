import { useEffect, useState, type FormEvent } from "react";
import {
  Copy,
  Download,
  Loader2,
  LogOut,
  RefreshCw,
  ShieldAlert,
  ShieldCheck,
  Trash2,
  UserPlus,
} from "lucide-react";
import { toast } from "sonner";
import { Modal, Stat, btnGhost, btnGold, inputCls } from "./Modal";
import { useAuth } from "@/lib/auth";
import { usePDV } from "@/lib/pdv/store";
import {
  downloadSaleXml,
  fetchDevices,
  fetchFiscalDocuments,
  fetchStaffList,
  inviteStaff,
  linkStaff,
  updateStaff,
} from "@/lib/pdv/api";
import { friendlyError } from "@/lib/pdv/errors";
import { dateShort, dateTime, roleLabel } from "@/lib/pdv/format";
import type { Address, FiscalDevice, FiscalDocument, Staff, StaffRole } from "@/lib/pdv/types";

const EMPTY_ADDRESS: Address = {
  cep: "",
  street: "",
  number: "",
  complement: "",
  district: "",
  city: "",
  state: "PE",
  ibge_code: "",
};

const ROLES: StaffRole[] = ["admin", "manager", "cashier", "stock", "finance", "fiscal", "viewer"];

const DOC_STATUS: Record<string, string> = {
  queued: "Na fila",
  processing: "Processando",
  authorized: "Autorizada",
  rejected: "Rejeitada",
  cancelled: "Cancelada",
  contingency: "Contingência",
  error: "Erro",
};

export function Config({ onClose }: { onClose: () => void }) {
  const { staff, org, signOut, refresh } = useAuth();
  const {
    sales,
    fiscal,
    fiscalSettings,
    refreshFiscal,
    refreshFiscalSettings,
    saveFiscalAction,
    emitFiscalAction,
    retryFiscalAction,
    cancelFiscalAction,
    requestStatusAction,
    createDeviceAction,
    revokeDeviceAction,
    queuePrintAction,
  } = usePDV();

  const canEdit = staff?.role === "owner" || staff?.role === "admin";
  const canFiscal = canEdit || staff?.role === "manager" || staff?.role === "fiscal";

  const [form, setForm] = useState({
    environment: "homologacao" as "homologacao" | "producao",
    uf: "PE",
    series: 1,
    next_number: 1,
    auto_emit: false,
    emission_enabled: false,
    cnpj: "",
    ie: "",
    im: "",
    cnae: "",
    crt: 1,
    company_name: "",
    trade_name: "",
    address: { ...EMPTY_ADDRESS },
    csc_id: "",
    csc_secret: "",
    printer_name: "",
    print_copies: 1,
  });
  const [saving, setSaving] = useState(false);
  const [documents, setDocuments] = useState<FiscalDocument[]>([]);
  const [devices, setDevices] = useState<FiscalDevice[]>([]);
  const [newDevice, setNewDevice] = useState<{ name: string; token: string } | null>(null);
  const [deviceName, setDeviceName] = useState("Caixa principal");
  const [team, setTeam] = useState<Staff[]>([]);
  const [teamForm, setTeamForm] = useState<{ name: string; email: string; role: StaffRole }>({
    name: "",
    email: "",
    role: "cashier",
  });
  const [teamBusy, setTeamBusy] = useState(false);

  useEffect(() => {
    if (canFiscal) {
      void refreshFiscalSettings();
      void loadDocuments();
      void loadDevices();
      void refreshFiscal();
    }
    if (canEdit) void loadTeam();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [canFiscal, canEdit]);

  useEffect(() => {
    if (fiscalSettings) {
      setForm({
        environment: fiscalSettings.environment,
        uf: fiscalSettings.uf,
        series: fiscalSettings.series,
        next_number: fiscalSettings.next_number,
        auto_emit: fiscalSettings.auto_emit,
        emission_enabled: fiscalSettings.emission_enabled,
        cnpj: fiscalSettings.cnpj ?? "",
        ie: fiscalSettings.ie ?? "",
        im: fiscalSettings.im ?? "",
        cnae: fiscalSettings.cnae ?? "",
        crt: fiscalSettings.crt,
        company_name: fiscalSettings.company_name ?? org?.legalName ?? "",
        trade_name: fiscalSettings.trade_name ?? org?.tradeName ?? "",
        address: { ...EMPTY_ADDRESS, ...fiscalSettings.address },
        csc_id: fiscalSettings.csc_id ?? "",
        csc_secret: "",
        printer_name: fiscalSettings.printer_name ?? "",
        print_copies: fiscalSettings.print_copies,
      });
    } else if (org) {
      setForm((current) => ({
        ...current,
        cnpj: current.cnpj || org.cnpj,
        ie: current.ie || org.ie,
        im: current.im || org.im,
        company_name: current.company_name || org.legalName,
        trade_name: current.trade_name || org.tradeName,
        address: { ...EMPTY_ADDRESS, ...org.address },
        crt: org.crt,
      }));
    }
  }, [fiscalSettings, org]);

  async function loadDocuments() {
    try {
      setDocuments(await fetchFiscalDocuments(20));
    } catch {
      setDocuments([]);
    }
  }

  async function loadDevices() {
    try {
      setDevices(await fetchDevices());
    } catch {
      setDevices([]);
    }
  }

  async function loadTeam() {
    if (!org) return;
    try {
      setTeam(await fetchStaffList(org.id));
    } catch {
      setTeam([]);
    }
  }

  async function handleSave(event: FormEvent) {
    event.preventDefault();
    setSaving(true);
    try {
      await saveFiscalAction({
        environment: form.environment,
        uf: form.uf,
        series: Number(form.series) || 1,
        next_number: Number(form.next_number) || 1,
        auto_emit: form.auto_emit,
        emission_enabled: form.emission_enabled,
        cnpj: form.cnpj,
        ie: form.ie,
        im: form.im,
        cnae: form.cnae,
        crt: Number(form.crt) || 1,
        company_name: form.company_name,
        trade_name: form.trade_name,
        address: form.address,
        csc_id: form.csc_id,
        csc_secret: form.csc_secret,
        printer_name: form.printer_name,
        print_copies: Number(form.print_copies) || 1,
      });
      toast.success("Configurações salvas.");
      setForm((current) => ({ ...current, csc_secret: "" }));
      await Promise.all([refreshFiscal(), loadDocuments()]);
    } catch (caught) {
      toast.error(friendlyError(caught));
    } finally {
      setSaving(false);
    }
  }

  async function handleEmitLast() {
    const sale = sales.find(
      (item) => item.status === "completed" && item.fiscalStatus === "not_required",
    );
    if (!sale) {
      toast.error(
        "Nenhuma venda sem NFC-e disponível. Use “Reprocessar” nos documentos rejeitados.",
      );
      return;
    }
    try {
      await emitFiscalAction(sale.id, true);
      toast.success(`NFC-e da venda #${sale.number} enviada para a fila.`);
      await loadDocuments();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleStatus() {
    try {
      await requestStatusAction();
      toast.success("Consulta de status enviada ao conector local.");
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleRetry(document: FiscalDocument) {
    try {
      await retryFiscalAction(document.id);
      toast.success("Documento reenfileirado.");
      await loadDocuments();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleCancelDoc(document: FiscalDocument) {
    const reason = window.prompt("Motivo do cancelamento (mínimo 15 caracteres):");
    if (!reason) return;
    try {
      await cancelFiscalAction(document.id, reason);
      toast.success("Cancelamento enviado à fila.");
      await loadDocuments();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleXml(document: FiscalDocument) {
    if (!document.saleId) return;
    try {
      const file = await downloadSaleXml(document.saleId);
      const blob = new Blob([file.xml], { type: "application/xml;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const link = window.document.createElement("a");
      link.href = url;
      link.download = `NFCe-${file.number}-${file.accessKey || document.number}.xml`;
      link.click();
      URL.revokeObjectURL(url);
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleCreateDevice() {
    try {
      const device = await createDeviceAction(deviceName);
      setNewDevice({ name: device.name, token: device.token });
      toast.success("Conector criado. Copie o token agora.");
      await loadDevices();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleTestPrint() {
    const sale = sales.find((item) => item.status === "completed");
    if (!sale) {
      toast.error("Faça uma venda primeiro para testar a impressora.");
      return;
    }
    try {
      const id = await queuePrintAction(sale.id, "receipt", { copies: 1 });
      toast.success(`Teste de impressão enviado (job #${id}).`);
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function handleRevokeDevice(id: string) {
    if (!window.confirm("Revogar este conector? Ele deixará de acessar a fila fiscal.")) return;
    try {
      await revokeDeviceAction(id);
      toast.success("Conector revogado.");
      await loadDevices();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  async function copyToken() {
    if (!newDevice) return;
    try {
      await navigator.clipboard.writeText(newDevice.token);
      toast.success("Token copiado.");
    } catch {
      toast.error("Não foi possível copiar. Selecione o token manualmente.");
    }
  }

  async function handleInvite(event: { preventDefault: () => void }, mode: "invite" | "link") {
    event.preventDefault();
    if (!teamForm.name.trim() || !teamForm.email.trim()) return;
    setTeamBusy(true);
    try {
      if (mode === "invite") {
        await inviteStaff(teamForm);
        toast.success("Convite enviado por e-mail.");
      } else {
        await linkStaff(teamForm);
        toast.success("Usuário vinculado à equipe.");
      }
      setTeamForm({ name: "", email: "", role: "cashier" });
      await loadTeam();
    } catch (caught) {
      toast.error(
        mode === "invite"
          ? `${friendlyError(caught)} Use “Vincular existente” se o usuário já foi criado no Supabase Auth.`
          : friendlyError(caught),
      );
    } finally {
      setTeamBusy(false);
    }
  }

  async function handleTeamUpdate(member: Staff, patch: { role?: StaffRole; active?: boolean }) {
    try {
      await updateStaff(member.id, patch);
      toast.success("Equipe atualizada.");
      await loadTeam();
      await refresh();
    } catch (caught) {
      toast.error(friendlyError(caught));
    }
  }

  if (!staff) return null;

  if (!canFiscal) {
    return (
      <Modal title="Configurações" onClose={onClose}>
        <div className="rounded-md border border-gold/30 bg-ink/40 p-4 text-sm text-pearl/70">
          Seu perfil ({roleLabel(staff.role)}) não tem acesso às configurações fiscais ou à equipe.
        </div>
        <button
          onClick={() => void signOut()}
          className={`${btnGhost} mt-4 flex w-full items-center justify-center gap-2`}
        >
          <LogOut size={16} /> Sair
        </button>
      </Modal>
    );
  }

  const configured = fiscal?.configured ?? fiscalSettings?.configured ?? false;
  const missing = fiscal?.missing_fields ?? fiscalSettings?.missing_fields ?? [];

  return (
    <Modal title="Configurações" onClose={onClose} wide>
      <div
        className={`mb-4 flex flex-wrap items-center justify-between gap-2 rounded-md border px-4 py-2 text-sm font-bold ${
          configured && form.emission_enabled
            ? "border-zap/50 bg-zap/10 text-zap"
            : "border-destructive/60 bg-destructive/20 text-pearl"
        }`}
      >
        <span className="flex items-center gap-2">
          {configured && form.emission_enabled ? (
            <ShieldCheck size={18} />
          ) : (
            <ShieldAlert size={18} />
          )}
          {configured && form.emission_enabled
            ? `FISCAL CONFIGURADO · ${form.environment === "homologacao" ? "HOMOLOGAÇÃO" : "PRODUÇÃO"}`
            : "FISCAL NÃO CONFIGURADO OU DESATIVADO"}
        </span>
        <span className="font-normal text-pearl/70">NFC-e modelo 65 · SEFAZ-{form.uf}</span>
      </div>

      {missing.length > 0 && (
        <div className="mb-3 text-xs text-gold-glow">Pendências: {missing.join(" · ")}</div>
      )}

      <div className="grid grid-cols-2 gap-2 md:grid-cols-5">
        <Stat label="Autorizadas" value={String(fiscal?.documents["authorized"] ?? 0)} />
        <Stat
          label="Pendentes"
          value={String(
            (fiscal?.documents["queued"] ?? 0) + (fiscal?.documents["processing"] ?? 0),
          )}
        />
        <Stat
          label="Rejeitadas"
          value={String(fiscal?.documents["rejected"] ?? 0)}
          warn={(fiscal?.documents["rejected"] ?? 0) > 0}
        />
        <Stat label="Canceladas" value={String(fiscal?.documents["cancelled"] ?? 0)} />
        <Stat
          label="Conector"
          value={(fiscal?.devices_online ?? 0) > 0 ? "Online" : "Offline"}
          warn={(fiscal?.devices_online ?? 0) === 0}
        />
      </div>

      <form onSubmit={handleSave} className="mt-4 space-y-4">
        <section>
          <h3 className="mb-2 font-semibold text-gold">Empresa e endereço fiscal</h3>
          <div className="grid gap-2 sm:grid-cols-3">
            <label className="text-xs">
              Razão social
              <input
                className={inputCls}
                value={form.company_name}
                onChange={(event) => setForm({ ...form, company_name: event.target.value })}
              />
            </label>
            <label className="text-xs">
              Nome fantasia
              <input
                className={inputCls}
                value={form.trade_name}
                onChange={(event) => setForm({ ...form, trade_name: event.target.value })}
              />
            </label>
            <label className="text-xs">
              CNPJ
              <input
                className={inputCls}
                value={form.cnpj}
                onChange={(event) => setForm({ ...form, cnpj: event.target.value })}
              />
            </label>
            <label className="text-xs">
              Inscrição Estadual
              <input
                className={inputCls}
                value={form.ie}
                onChange={(event) => setForm({ ...form, ie: event.target.value })}
              />
            </label>
            <label className="text-xs">
              Inscrição Municipal
              <input
                className={inputCls}
                value={form.im}
                onChange={(event) => setForm({ ...form, im: event.target.value })}
              />
            </label>
            <label className="text-xs">
              CNAE
              <input
                className={inputCls}
                value={form.cnae}
                onChange={(event) => setForm({ ...form, cnae: event.target.value })}
              />
            </label>
            <label className="text-xs">
              Regime tributário (CRT)
              <select
                className={inputCls}
                value={form.crt}
                onChange={(event) => setForm({ ...form, crt: Number(event.target.value) })}
              >
                <option value={1}>1 · Simples Nacional</option>
                <option value={2}>2 · Simples Nacional (excesso)</option>
                <option value={3}>3 · Regime Normal</option>
                <option value={4}>4 · MEI</option>
              </select>
            </label>
            <label className="text-xs">
              CEP
              <input
                className={inputCls}
                value={form.address.cep}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, cep: event.target.value } })
                }
              />
            </label>
            <label className="text-xs">
              Cidade
              <input
                className={inputCls}
                value={form.address.city}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, city: event.target.value } })
                }
              />
            </label>
            <label className="text-xs sm:col-span-2">
              Logradouro
              <input
                className={inputCls}
                value={form.address.street}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, street: event.target.value } })
                }
              />
            </label>
            <label className="text-xs">
              Número
              <input
                className={inputCls}
                value={form.address.number}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, number: event.target.value } })
                }
              />
            </label>
            <label className="text-xs">
              Complemento
              <input
                className={inputCls}
                value={form.address.complement}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, complement: event.target.value } })
                }
              />
            </label>
            <label className="text-xs">
              Bairro
              <input
                className={inputCls}
                value={form.address.district}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, district: event.target.value } })
                }
              />
            </label>
            <label className="text-xs">
              UF
              <input
                className={inputCls}
                maxLength={2}
                value={form.address.state}
                onChange={(event) =>
                  setForm({
                    ...form,
                    uf: event.target.value.toUpperCase(),
                    address: { ...form.address, state: event.target.value.toUpperCase() },
                  })
                }
              />
            </label>
            <label className="text-xs">
              Código IBGE do município
              <input
                className={inputCls}
                value={form.address.ibge_code}
                onChange={(event) =>
                  setForm({ ...form, address: { ...form.address, ibge_code: event.target.value } })
                }
              />
            </label>
          </div>
        </section>

        <section>
          <h3 className="mb-2 font-semibold text-gold">NFC-e e CSC</h3>
          <div className="grid gap-2 sm:grid-cols-3">
            <label className="text-xs">
              Ambiente
              <select
                className={inputCls}
                value={form.environment}
                onChange={(event) =>
                  setForm({
                    ...form,
                    environment: event.target.value as "homologacao" | "producao",
                  })
                }
              >
                <option value="homologacao">Homologação</option>
                <option value="producao">Produção</option>
              </select>
            </label>
            <label className="text-xs">
              Série fiscal
              <input
                type="number"
                min={1}
                className={inputCls}
                value={form.series}
                onChange={(event) => setForm({ ...form, series: Number(event.target.value) })}
              />
            </label>
            <label className="text-xs">
              Próximo número NFC-e
              <input
                type="number"
                min={1}
                className={inputCls}
                value={form.next_number}
                onChange={(event) => setForm({ ...form, next_number: Number(event.target.value) })}
              />
            </label>
            <label className="text-xs">
              Identificador CSC
              <input
                className={inputCls}
                value={form.csc_id}
                onChange={(event) => setForm({ ...form, csc_id: event.target.value })}
              />
            </label>
            <label className="text-xs sm:col-span-2">
              CSC (fica no schema private; em branco mantém o atual)
              <input
                type="password"
                className={inputCls}
                placeholder="••••••••••••"
                value={form.csc_secret}
                onChange={(event) => setForm({ ...form, csc_secret: event.target.value })}
              />
            </label>
            <label className="text-xs">
              Impressora térmica
              <input
                className={inputCls}
                placeholder="Nome compartilhado ou IP:9100"
                value={form.printer_name}
                onChange={(event) => setForm({ ...form, printer_name: event.target.value })}
              />
            </label>
            <label className="text-xs">
              Cópias
              <input
                type="number"
                min={1}
                max={3}
                className={inputCls}
                value={form.print_copies}
                onChange={(event) => setForm({ ...form, print_copies: Number(event.target.value) })}
              />
            </label>
            <label className="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                checked={form.auto_emit}
                onChange={(event) => setForm({ ...form, auto_emit: event.target.checked })}
              />
              Emitir automaticamente ao finalizar a venda
            </label>
            <label className="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                checked={form.emission_enabled}
                onChange={(event) => setForm({ ...form, emission_enabled: event.target.checked })}
              />
              Habilitar emissão fiscal
            </label>
          </div>

          <div className="mt-2 rounded-md border border-gold/30 bg-ink/30 p-3 text-xs text-pearl/65">
            <b className="text-gold">Certificado digital A1:</b>{" "}
            {fiscalSettings?.certificate_subject
              ? `${fiscalSettings.certificate_subject} · válido até ${dateShort(fiscalSettings.certificate_valid_until)}`
              : "ainda não reportado pelo conector local"}
            . O arquivo .pfx e a senha ficam somente na máquina do conector, nunca neste site.
            <input type="file" disabled className={`${inputCls} mt-2 opacity-50`} />
          </div>
        </section>

        <div className="flex flex-wrap gap-2">
          <button disabled={saving || !canEdit} className={btnGold}>
            {saving && <Loader2 className="mr-1 inline animate-spin" size={14} />} Salvar
            configurações
          </button>
          <button type="button" className={btnGhost} onClick={() => void handleEmitLast()}>
            Emitir NFC-e do último pedido
          </button>
          <button type="button" className={btnGhost} onClick={() => void handleStatus()}>
            <RefreshCw className="mr-1 inline" size={14} /> Consultar SEFAZ
          </button>
        </div>
      </form>

      <section className="mt-5">
        <h3 className="mb-2 font-semibold text-gold">Documentos fiscais recentes</h3>
        <div className="max-h-56 space-y-1 overflow-auto text-sm">
          {documents.map((document) => (
            <div
              key={document.id}
              className="flex flex-wrap items-center justify-between gap-2 border-b border-gold/10 py-1"
            >
              <div>
                <b>
                  NFC-e {document.series}/{document.number}
                </b>{" "}
                <span className="text-pearl/50">
                  {dateTime(document.createdAt)} · {DOC_STATUS[document.status] ?? document.status}
                  {document.isTest ? " · teste" : ""}
                </span>
                {document.rejectionMessage && (
                  <div className="text-xs text-destructive">{document.rejectionMessage}</div>
                )}
              </div>
              <div className="flex items-center gap-2 text-xs">
                {(document.status === "rejected" || document.status === "error") && (
                  <button className="text-gold" onClick={() => void handleRetry(document)}>
                    Reprocessar
                  </button>
                )}
                {document.status === "authorized" && (
                  <>
                    <button className="text-gold" onClick={() => void handleXml(document)}>
                      <Download className="mr-1 inline" size={13} /> XML
                    </button>
                    <button
                      className="text-destructive"
                      onClick={() => void handleCancelDoc(document)}
                    >
                      Cancelar
                    </button>
                  </>
                )}
              </div>
            </div>
          ))}
          {documents.length === 0 && (
            <p className="text-pearl/60">Nenhum documento fiscal ainda.</p>
          )}
        </div>
      </section>

      <section className="mt-5">
        <h3 className="mb-2 font-semibold text-gold">Conector fiscal local</h3>
        <div className="grid gap-2 sm:grid-cols-[minmax(0,1fr)_auto_auto]">
          <input
            className={inputCls}
            placeholder="Nome do conector"
            value={deviceName}
            onChange={(event) => setDeviceName(event.target.value)}
          />
          <button type="button" className={btnGhost} onClick={() => void handleCreateDevice()}>
            Criar token
          </button>
          <button type="button" className={btnGhost} onClick={() => void handleTestPrint()}>
            Testar impressora
          </button>
        </div>

        {newDevice && (
          <div className="mt-2 rounded-md border border-zap/50 bg-zap/10 p-3 text-sm">
            <div className="font-bold text-zap">Token do conector “{newDevice.name}”</div>
            <p className="text-xs text-pearl/70">
              Copie agora. Ele não será exibido novamente. Cole em{" "}
              <code>fiscal-connector/.env</code> como <code>FISCAL_DEVICE_TOKEN</code>.
            </p>
            <div className="mt-2 flex gap-2">
              <input
                readOnly
                className={inputCls}
                value={newDevice.token}
                onFocus={(event) => event.target.select()}
              />
              <button type="button" className={btnGhost} onClick={() => void copyToken()}>
                <Copy size={16} />
              </button>
            </div>
          </div>
        )}

        <div className="mt-2 space-y-1 text-sm">
          {devices.map((device) => (
            <div
              key={device.id}
              className="flex flex-wrap items-center justify-between gap-2 border-b border-gold/10 py-1"
            >
              <span>
                <b>{device.name}</b>{" "}
                <span className="text-pearl/50">
                  {device.token_prefix}… ·{" "}
                  {device.last_seen_at
                    ? `visto ${dateTime(device.last_seen_at)}`
                    : "nunca conectado"}
                  {!device.active ? " · revogado" : ""}
                </span>
              </span>
              {device.active && (
                <button
                  className="text-destructive"
                  onClick={() => void handleRevokeDevice(device.id)}
                >
                  <Trash2 className="mr-1 inline" size={13} /> Revogar
                </button>
              )}
            </div>
          ))}
          {devices.length === 0 && <p className="text-pearl/60">Nenhum conector cadastrado.</p>}
        </div>
      </section>

      {canEdit && (
        <section className="mt-5">
          <h3 className="mb-2 font-semibold text-gold">Equipe</h3>
          <form
            className="grid gap-2 sm:grid-cols-4"
            onSubmit={(event) => void handleInvite(event, "invite")}
          >
            <input
              className={inputCls}
              placeholder="Nome"
              value={teamForm.name}
              onChange={(event) => setTeamForm({ ...teamForm, name: event.target.value })}
            />
            <input
              className={inputCls}
              placeholder="E-mail"
              type="email"
              value={teamForm.email}
              onChange={(event) => setTeamForm({ ...teamForm, email: event.target.value })}
            />
            <select
              className={inputCls}
              value={teamForm.role}
              onChange={(event) =>
                setTeamForm({ ...teamForm, role: event.target.value as StaffRole })
              }
            >
              {ROLES.map((role) => (
                <option key={role} value={role}>
                  {roleLabel(role)}
                </option>
              ))}
            </select>
            <button disabled={teamBusy} className={btnGold}>
              <UserPlus className="mr-1 inline" size={14} /> Convidar
            </button>
          </form>
          <button
            type="button"
            className="mt-1 text-xs text-gold underline-offset-2 hover:underline"
            onClick={(event) => void handleInvite(event, "link")}
          >
            Já criei o usuário no Supabase Auth: vincular existente
          </button>

          <div className="mt-2 space-y-1 text-sm">
            {team.map((member) => (
              <div
                key={member.id}
                className="flex flex-wrap items-center justify-between gap-2 border-b border-gold/10 py-1"
              >
                <div>
                  <b>{member.name}</b> <span className="text-pearl/50">{member.email}</span>
                </div>
                <div className="flex items-center gap-2">
                  {member.role === "owner" ? (
                    <span className="text-xs text-gold">Proprietário</span>
                  ) : (
                    <select
                      className="rounded-md border border-gold/40 bg-ink/60 px-2 py-1 text-xs"
                      value={member.role}
                      onChange={(event) =>
                        void handleTeamUpdate(member, { role: event.target.value as StaffRole })
                      }
                    >
                      {ROLES.map((role) => (
                        <option key={role} value={role}>
                          {roleLabel(role)}
                        </option>
                      ))}
                    </select>
                  )}
                  {member.role !== "owner" && (
                    <button
                      className={member.active ? "text-destructive" : "text-zap"}
                      onClick={() => void handleTeamUpdate(member, { active: !member.active })}
                    >
                      {member.active ? "Desativar" : "Ativar"}
                    </button>
                  )}
                </div>
              </div>
            ))}
            {team.length === 0 && <p className="text-pearl/60">Nenhum funcionário carregado.</p>}
          </div>
        </section>
      )}

      <div className="mt-5 flex flex-wrap items-center justify-between gap-2 border-t border-gold/20 pt-3 text-sm">
        <span className="text-pearl/60">
          {staff.name} · {roleLabel(staff.role)}
        </span>
        <button className={btnGhost} onClick={() => void signOut()}>
          <LogOut className="mr-1 inline" size={15} /> Sair
        </button>
      </div>
    </Modal>
  );
}
