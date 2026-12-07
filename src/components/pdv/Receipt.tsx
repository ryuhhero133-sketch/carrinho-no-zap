import { useEffect, useState } from "react";
import QRCode from "qrcode";
import type { Organization, Sale } from "@/lib/pdv/types";
import { brl, dateTime, formatAccessKey, formatDocument, paymentLabel } from "@/lib/pdv/format";

function QrCodeImage({ value }: { value: string }) {
  const [src, setSrc] = useState("");

  useEffect(() => {
    let active = true;
    if (!value) {
      setSrc("");
      return;
    }
    void QRCode.toDataURL(value, { margin: 0, width: 220, errorCorrectionLevel: "M" })
      .then((url) => {
        if (active) setSrc(url);
      })
      .catch(() => {
        if (active) setSrc("");
      });
    return () => {
      active = false;
    };
  }, [value]);

  if (!src) return null;
  return <img src={src} alt="QR Code da NFC-e" className="mx-auto my-1 h-32 w-32" />;
}

export function Receipt({ sale, org, footer }: { sale: Sale; org: Organization; footer: string }) {
  const fiscal = sale.fiscal;
  const authorized = sale.fiscalStatus === "authorized" || fiscal?.status === "authorized";
  const address = [
    org.address.street,
    org.address.number,
    org.address.district,
    org.address.city,
    org.address.state,
  ]
    .filter(Boolean)
    .join(", ");

  return (
    <div
      id="cupom"
      className="rounded-md bg-pearl p-4 font-mono text-[11px] leading-tight text-ink"
    >
      <div className="text-center text-[13px] font-bold">
        {org.tradeName || org.legalName || "EDUARDO E BORGES PERFUMARIA"}
      </div>
      <div className="text-center">EDUARDO E BORGES PERFUMARIA</div>
      {org.cnpj && <div className="text-center">CNPJ {formatDocument(org.cnpj)}</div>}
      {org.ie && <div className="text-center">IE {org.ie}</div>}
      {address && <div className="text-center">{address}</div>}
      <div className="my-1 border-t border-dashed border-ink/40" />
      <div className="flex justify-between">
        <span>Pedido #{sale.number}</span>
        <span>{dateTime(sale.data)}</span>
      </div>
      {sale.cliente && <div>Cliente: {sale.cliente}</div>}
      <div className="my-1 border-t border-dashed border-ink/40" />
      {sale.itens.map((item, index) => (
        <div key={`${item.nome}-${index}`} className="mb-1">
          <div>
            {item.qtd}x {item.nome}
          </div>
          <div className="flex justify-between pl-3">
            <span>
              {brl(item.preco)} un.
              {item.desc > 0 ? ` · desc. ${brl(item.desc)}` : ""}
            </span>
            <span>{brl(item.total)}</span>
          </div>
        </div>
      ))}
      <div className="my-1 border-t border-dashed border-ink/40" />
      <div className="flex justify-between">
        <span>Subtotal</span>
        <span>{brl(sale.subtotal)}</span>
      </div>
      {sale.desconto > 0 && (
        <div className="flex justify-between">
          <span>Desconto</span>
          <span>-{brl(sale.desconto)}</span>
        </div>
      )}
      <div className="flex justify-between text-[13px] font-bold">
        <span>TOTAL</span>
        <span>{brl(sale.total)}</span>
      </div>
      <div className="flex justify-between">
        <span>Pagamento</span>
        <span>{paymentLabel(sale.forma)}</span>
      </div>
      {sale.pagamentos
        .filter((payment) => payment.method === "dinheiro" && payment.tendered > payment.amount)
        .map((payment, index) => (
          <div key={`pay-${index}`} className="flex justify-between">
            <span>Recebido / troco</span>
            <span>
              {brl(payment.tendered)} / {brl(payment.change || sale.troco)}
            </span>
          </div>
        ))}
      <div className="my-1 border-t border-dashed border-ink/40" />

      {authorized && fiscal ? (
        <div className="space-y-1 text-center">
          <div className="font-bold">
            NFC-e nº {fiscal.number} · Série {fiscal.series}
          </div>
          {fiscal.accessKey && (
            <div className="break-all">Chave: {formatAccessKey(fiscal.accessKey)}</div>
          )}
          {fiscal.protocol && <div>Protocolo: {fiscal.protocol}</div>}
          {fiscal.qrCode && <QrCodeImage value={fiscal.qrCode} />}
          <div className="text-[9px]">
            Consulte a autenticidade no portal da SEFAZ-PE informando a chave de acesso.
          </div>
          <div className="text-[9px]">Emitida em {dateTime(sale.data)}</div>
        </div>
      ) : sale.fiscalStatus === "pending" ? (
        <div className="text-center">
          NFC-e em processamento
          {fiscal ? ` · nº ${fiscal.number} série ${fiscal.series}` : ""}. O conector local enviará
          à SEFAZ-PE.
        </div>
      ) : sale.fiscalStatus === "rejected" ? (
        <div className="text-center">
          NFC-e rejeitada{fiscal?.rejectionMessage ? `: ${fiscal.rejectionMessage}` : ""}. Consulte
          o painel fiscal.
        </div>
      ) : sale.fiscalStatus === "cancelled" ? (
        <div className="text-center font-bold">NFC-e CANCELADA</div>
      ) : (
        <div className="text-center">Documento sem valor fiscal</div>
      )}

      <div className="my-1 border-t border-dashed border-ink/40" />
      <div className="text-center">{footer || "Obrigado pela preferência!"}</div>
      <div className="mt-1 text-center text-[9px]">
        PDV Eduardo e Borges · {sale.cliente || "Consumidor final"}
      </div>
    </div>
  );
}
