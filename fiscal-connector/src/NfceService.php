<?php

declare(strict_types=1);

namespace PdvFiscal;

use DOMDocument;
use DOMElement;
use DateTimeImmutable;
use DateTimeZone;
use NFePHP\Common\Certificate;
use NFePHP\DA\NFe\Danfce;
use NFePHP\NFe\Common\Standardize;
use NFePHP\NFe\Complements;
use NFePHP\NFe\Make;
use NFePHP\NFe\Tools;
use RuntimeException;
use stdClass;
use Throwable;

/**
 * Emissão/cancelamento de NFC-e modelo 65 via NFePHP.
 *
 * O certificado A1 é carregado apenas na memória desta máquina. O CSC chega
 * pelo job (schema private do Supabase) e nunca é gravado em disco nem logado.
 */
final class NfceService
{
    private const UF_CODES = [
        'RO' => 11, 'AC' => 12, 'AM' => 13, 'RR' => 14, 'PA' => 15, 'AP' => 16, 'TO' => 17,
        'MA' => 21, 'PI' => 22, 'CE' => 23, 'RN' => 24, 'PB' => 25, 'PE' => 26, 'AL' => 27,
        'SE' => 28, 'BA' => 29, 'MG' => 31, 'ES' => 32, 'RJ' => 33, 'SP' => 35, 'PR' => 41,
        'SC' => 42, 'RS' => 43, 'MS' => 50, 'MT' => 51, 'GO' => 52, 'DF' => 53,
    ];

    private Certificate $certificate;

    public function __construct(private readonly Config $config)
    {
        $pfx = file_get_contents($this->config->certPath);
        if ($pfx === false) {
            throw new RuntimeException('Não foi possível ler o certificado A1.');
        }
        $this->certificate = Certificate::readPfx($pfx, $this->config->certPassword);
    }

    public function certificateInfo(): array
    {
        $subject = '';
        $validFrom = null;
        $validTo = null;

        try {
            if (method_exists($this->certificate, 'getCompanyName')) {
                $subject = (string) $this->certificate->getCompanyName();
            }
            if ($subject === '' && method_exists($this->certificate, 'getCnpj')) {
                $subject = (string) $this->certificate->getCnpj();
            }
        } catch (Throwable) {
            $subject = '';
        }
        try {
            if (method_exists($this->certificate, 'getValidFrom')) {
                $validFrom = $this->certificate->getValidFrom()->format('Y-m-d');
            }
        } catch (Throwable) {
            $validFrom = null;
        }
        try {
            if (method_exists($this->certificate, 'getValidTo')) {
                $validTo = $this->certificate->getValidTo()->format('Y-m-d');
            }
        } catch (Throwable) {
            $validTo = null;
        }

        return ['subject' => $subject, 'valid_from' => $validFrom, 'valid_to' => $validTo];
    }

    /**
     * @return array{status:string,access_key?:string,protocol?:string,xml?:string,qr_code?:string,qr_url?:string,code?:string,message:string}
     */
    public function emit(array $job): array
    {
        $document = $job['document'] ?? [];
        $company = $job['company'] ?? [];
        $fiscal = $job['fiscal'] ?? [];
        $payload = $document['payload'] ?? [];

        $sale = $payload['sale'] ?? [];
        $items = $payload['items'] ?? [];
        $payments = $payload['payments'] ?? [];
        $customer = $payload['customer'] ?? null;

        if (!is_array($items) || count($items) === 0) {
            throw new RuntimeException('Venda sem itens para emitir NFC-e.');
        }

        $this->validateCompany($company, $fiscal);

        $tools = $this->tools($company, $fiscal);
        $make = new Make();
        $tz = new DateTimeZone('America/Recife');
        $now = new DateTimeImmutable('now', $tz);

        $cnpj = Config::digits($company['cnpj'] ?? '');
        $uf = strtoupper((string) ($fiscal['uf'] ?? 'PE'));
        $cUF = self::UF_CODES[$uf] ?? 26;
        $serie = max(1, (int) ($document['series'] ?? 1));
        $number = max(1, (int) ($document['number'] ?? 1));
        $model = 65;
        $tpEmis = '1';
        $cNF = str_pad((string) random_int(0, 99999999), 8, '0', STR_PAD_LEFT);
        $key43 = (string) $cUF
            . $now->format('ym')
            . str_pad($cnpj, 14, '0', STR_PAD_LEFT)
            . str_pad((string) $model, 2, '0', STR_PAD_LEFT)
            . str_pad((string) $serie, 3, '0', STR_PAD_LEFT)
            . str_pad((string) $number, 9, '0', STR_PAD_LEFT)
            . $tpEmis
            . $cNF;
        $cDV = $this->checkDigit($key43);

        // infNFe
        $std = new stdClass();
        $std->Id = '';
        $std->versao = '4.00';
        $make->taginfNFe($std);

        // ide
        $std = new stdClass();
        $std->cUF = $cUF;
        $std->cNF = $cNF;
        $std->natOp = 'VENDA CONSUMIDOR';
        $std->mod = $model;
        $std->serie = $serie;
        $std->nNF = $number;
        $std->dhEmi = $now->format('Y-m-d\TH:i:sP');
        $std->dhSaiEnt = null;
        $std->tpNF = 1;
        $std->idDest = 1;
        $std->cMunFG = (int) ($company['address']['ibge_code'] ?? 0);
        $std->tpImp = 4; // DANFE NFC-e
        $std->tpEmis = 1;
        $std->cDV = $cDV;
        $std->tpAmb = $this->environmentCode($fiscal);
        $std->finNFe = 1;
        $std->indFinal = 1;
        $std->indPres = 1;
        $std->procEmi = 0;
        $std->verProc = 'EB-PDV-2.0';
        $std->dhCont = null;
        $std->xJust = null;
        $make->tagIde($std);

        $this->buildEmitter($make, $company, $fiscal);
        $this->buildDestination($make, $customer);

        $grossTotal = 0.0;
        $itemDiscountTotal = 0.0;
        foreach ($items as $item) {
            $grossTotal += round((float) ($item['unit_price'] ?? 0) * (float) ($item['quantity'] ?? 0), 2);
            $itemDiscountTotal += (float) ($item['discount'] ?? 0);
        }
        $grossTotal = round($grossTotal, 2);
        $itemDiscountTotal = round($itemDiscountTotal, 2);
        $saleDiscount = max(0.0, round((float) ($sale['discount'] ?? 0), 2));

        $saleDiscountAllocated = 0.0;
        $discountTotal = 0.0;
        $lastIndex = count($items) - 1;

        foreach ($items as $index => $item) {
            $quantity = (float) ($item['quantity'] ?? 0);
            $unitPrice = (float) ($item['unit_price'] ?? 0);
            $gross = round($unitPrice * $quantity, 2);
            $lineDiscount = max(0.0, (float) ($item['discount'] ?? 0));

            $share = 0.0;
            if ($saleDiscount > 0 && $grossTotal > 0) {
                if ($index === $lastIndex) {
                    $share = round($saleDiscount - $saleDiscountAllocated, 2);
                } else {
                    $share = round($saleDiscount * ($gross / $grossTotal), 2);
                }
                $saleDiscountAllocated += $share;
            }

            $lineDiscount = round($lineDiscount + $share, 2);
            if ($lineDiscount > $gross) {
                $lineDiscount = $gross;
            }
            $discountTotal += $lineDiscount;

            $this->buildItem($make, $company, $fiscal, $item, $index + 1, $gross, $lineDiscount);
        }

        $discountTotal = round($discountTotal, 2);
        $total = round((float) ($sale['total'] ?? ($grossTotal - $discountTotal)), 2);

        $this->buildTotals($make, $grossTotal, $discountTotal, $total);
        $this->buildTransport($make);
        $this->buildPayments($make, $payments, (float) ($sale['change_amount'] ?? 0));
        $this->buildAdditionalInfo($make, $sale, $customer);
        $this->buildResponsibleTech($make);

        $make->montaNFe();
        $xml = $make->getXML();
        if (!is_string($xml) || trim($xml) === '') {
            throw new RuntimeException('A montagem do XML da NFC-e retornou vazio.');
        }

        $signed = $tools->signNFe($xml);

        $idLote = str_pad((string) random_int(1, 999999999), 15, '0', STR_PAD_LEFT);
        $response = $tools->sefazEnviaLote([$signed], $idLote, 1);
        $std = (new Standardize($response))->toStd();

        $cStat = (string) ($std->cStat ?? '');
        if ($cStat === '103') {
            $receipt = $std->infRec->nRec ?? null;
            if ($receipt === null) {
                return ['status' => 'rejected', 'code' => $cStat, 'message' => (string) ($std->xMotivo ?? 'Lote sem recibo')];
            }
            for ($attempt = 0; $attempt < 12; $attempt++) {
                sleep(2);
                $response = $tools->sefazConsultaRecibo((string) $receipt);
                $std = (new Standardize($response))->toStd();
                if ((string) ($std->cStat ?? '') !== '105') {
                    break;
                }
            }
        }

        $prot = $this->protocolFrom($std);
        if ($prot === null) {
            return [
                'status' => 'rejected',
                'code' => (string) ($std->cStat ?? 'SEM_PROTOCOLO'),
                'message' => (string) ($std->xMotivo ?? 'SEFAZ não retornou protocolo.'),
                'xml' => $signed,
            ];
        }

        $protStatus = (string) ($prot->cStat ?? '');
        if (!in_array($protStatus, ['100', '150'], true)) {
            return [
                'status' => 'rejected',
                'code' => $protStatus,
                'message' => (string) ($prot->xMotivo ?? 'NFC-e rejeitada.'),
                'xml' => $signed,
            ];
        }

        try {
            $authorized = Complements::toAuthorize($signed, $response);
        } catch (Throwable $exception) {
            Log::error('Falha ao anexar protocolo ao XML; mantendo XML assinado.', [
                'error' => $exception->getMessage(),
            ]);
            $authorized = $signed;
        }

        $key = (string) ($prot->chNFe ?? $this->xmlValue($authorized, 'chNFe'));
        $qrCode = $this->xmlValue($authorized, 'qrCode');
        $qrUrl = $this->xmlValue($authorized, 'urlChave');

        if ($key !== '') {
            $this->saveXml($key, $authorized);
            $this->generateDanfe($authorized, $key);
        }

        return [
            'status' => 'authorized',
            'access_key' => $key,
            'protocol' => (string) ($prot->nProt ?? ''),
            'xml' => $authorized,
            'qr_code' => $qrCode,
            'qr_url' => $qrUrl,
            'message' => (string) ($prot->xMotivo ?? 'Autorizada'),
        ];
    }

    public function cancel(array $job): array
    {
        $document = $job['document'] ?? [];
        $company = $job['company'] ?? [];
        $fiscal = $job['fiscal'] ?? [];

        $this->validateCompany($company, $fiscal);

        $key = Config::digits($document['access_key'] ?? '');
        $protocol = (string) ($document['protocol'] ?? '');
        $reason = trim((string) ($document['cancel_reason'] ?? ''));

        if (strlen($key) !== 44) {
            throw new RuntimeException('Chave de acesso inválida para cancelamento.');
        }
        if ($protocol === '') {
            throw new RuntimeException('Protocolo de autorização ausente para cancelamento.');
        }
        if (mb_strlen($reason) < 15) {
            throw new RuntimeException('O motivo do cancelamento precisa ter pelo menos 15 caracteres.');
        }

        $tools = $this->tools($company, $fiscal);
        $response = $tools->sefazCancela($key, $reason, $protocol);

        $dom = new DOMDocument();
        libxml_use_internal_errors(true);
        $dom->loadXML($response);
        $infEvento = $dom->getElementsByTagName('infEvento')->item(0);

        $cStat = $infEvento instanceof DOMElement
            ? (string) ($infEvento->getElementsByTagName('cStat')->item(0)?->nodeValue ?? '')
            : '';
        $xMotivo = $infEvento instanceof DOMElement
            ? (string) ($infEvento->getElementsByTagName('xMotivo')->item(0)?->nodeValue ?? '')
            : '';

        if (in_array($cStat, ['135', '155'], true)) {
            return [
                'status' => 'cancelled',
                'reason' => $reason,
                'message' => $xMotivo,
                'xml' => $response,
            ];
        }

        return [
            'status' => 'rejected',
            'code' => $cStat,
            'message' => $xMotivo !== '' ? $xMotivo : 'Cancelamento não autorizado pela SEFAZ.',
            'xml' => $response,
        ];
    }

    public function status(array $job): array
    {
        $company = $job['company'] ?? [];
        $fiscal = $job['fiscal'] ?? [];
        $this->validateCompany($company, $fiscal);

        $tools = $this->tools($company, $fiscal);
        $response = $tools->sefazStatus();

        $dom = new DOMDocument();
        libxml_use_internal_errors(true);
        $dom->loadXML($response);
        $cStat = (string) ($dom->getElementsByTagName('cStat')->item(0)?->nodeValue ?? '');
        $xMotivo = (string) ($dom->getElementsByTagName('xMotivo')->item(0)?->nodeValue ?? '');

        $certificate = $this->certificateInfo();

        return [
            'cStat' => $cStat,
            'xMotivo' => $xMotivo,
            'ambiente' => (string) ($fiscal['environment'] ?? ''),
            'certificate_subject' => $certificate['subject'],
            'certificate_valid_until' => $certificate['valid_to'],
        ];
    }

    public function generateDanfe(string $xml, string $key): ?string
    {
        try {
            $danfe = new Danfce($xml);
            $danfe->setPaperWidth($this->config->paperWidth);
            $pdf = $danfe->render();
            if (!is_string($pdf) || $pdf === '') {
                return null;
            }
            $path = $this->config->danfeDir . DIRECTORY_SEPARATOR . $key . '.pdf';
            file_put_contents($path, $pdf);
            return $path;
        } catch (Throwable $exception) {
            Log::warning('Não foi possível gerar o DANFE NFC-e.', ['error' => $exception->getMessage()]);
            return null;
        }
    }

    private function tools(array $company, array $fiscal): Tools
    {
        $environment = $this->environmentCode($fiscal);
        $config = [
            'atualizacao' => date('Y-m-d H:i:s'),
            'tpAmb' => $environment,
            'razaosocial' => (string) ($company['legal_name'] ?? ''),
            'siglaUF' => strtoupper((string) ($fiscal['uf'] ?? 'PE')),
            'cnpj' => Config::digits($company['cnpj'] ?? ''),
            'schemes' => $this->config->scheme,
            'versao' => '4.00',
            'tokenIBPT' => '',
            'CSC' => (string) ($fiscal['csc_secret'] ?? ''),
            'CSCid' => (string) ($fiscal['csc_id'] ?? ''),
        ];

        $tools = new Tools(json_encode($config, JSON_UNESCAPED_UNICODE), $this->certificate);
        $tools->model(65);
        return $tools;
    }

    private function buildEmitter(Make $make, array $company, array $fiscal): void
    {
        $std = new stdClass();
        $std->xNome = (string) ($company['legal_name'] ?? '');
        $std->xFant = (string) ($company['trade_name'] ?? $company['legal_name'] ?? '');
        $std->IE = (string) ($company['ie'] ?? '');
        $std->IEST = null;
        $im = trim((string) ($company['im'] ?? ''));
        if ($im !== '') {
            $std->IM = $im;
        }
        $cnae = Config::digits($company['cnae'] ?? '');
        if ($cnae !== '') {
            $std->CNAE = $cnae;
        }
        $std->CRT = (int) ($company['crt'] ?? 1);
        $std->CNPJ = Config::digits($company['cnpj'] ?? '');
        $make->tagemit($std);

        $address = $company['address'] ?? [];
        $std = new stdClass();
        $std->xLgr = (string) ($address['street'] ?? '');
        $std->nro = (string) ($address['number'] ?? '');
        $std->xCpl = trim((string) ($address['complement'] ?? '')) ?: null;
        $std->xBairro = (string) ($address['district'] ?? '');
        $std->cMun = (int) ($address['ibge_code'] ?? 0);
        $std->xMun = (string) ($address['city'] ?? '');
        $std->UF = strtoupper((string) ($address['state'] ?? $fiscal['uf'] ?? 'PE'));
        $std->CEP = Config::digits($address['cep'] ?? '');
        $std->cPais = 1058;
        $std->xPais = 'Brasil';
        $fone = Config::digits($company['phone'] ?? '');
        if ($fone !== '') {
            $std->fone = $fone;
        }
        $make->tagenderemit($std);
    }

    private function buildDestination(Make $make, ?array $customer): void
    {
        if ($customer === null) {
            return;
        }

        $document = Config::digits($customer['document'] ?? '');
        $name = trim((string) ($customer['name'] ?? ''));
        if (!in_array(strlen($document), [11, 14], true) || $name === '') {
            return;
        }

        $std = new stdClass();
        $std->xNome = mb_substr($name, 0, 60);
        if (strlen($document) === 11) {
            $std->CPF = $document;
        } else {
            $std->CNPJ = $document;
        }
        $std->indIEDest = 9;
        $email = trim((string) ($customer['email'] ?? ''));
        if ($email !== '') {
            $std->email = mb_substr($email, 0, 60);
        }
        $make->tagdest($std);
    }

    private function buildItem(
        Make $make,
        array $company,
        array $fiscal,
        array $item,
        int $index,
        float $gross,
        float $lineDiscount,
    ): void {
        $quantity = (float) ($item['quantity'] ?? 0);
        $unitPrice = (float) ($item['unit_price'] ?? 0);
        $barcode = Config::digits($item['barcode'] ?? '');
        $ean = in_array(strlen($barcode), [8, 12, 13, 14], true) ? $barcode : 'SEM GTIN';
        $ncm = Config::digits($item['ncm'] ?? '');
        if (strlen($ncm) !== 8) {
            $ncm = '33030010';
        }
        $cfop = Config::digits($item['cfop'] ?? '');
        if (strlen($cfop) !== 4) {
            $cfop = '5102';
        }
        $unit = trim((string) ($item['unit'] ?? 'UN')) ?: 'UN';

        $std = new stdClass();
        $std->item = $index;
        $std->cProd = (string) ($item['internal_code'] ?? '') ?: substr((string) ($item['product_id'] ?? $index), 0, 8);
        $std->cEAN = $ean;
        $std->xProd = mb_substr((string) ($item['product_name'] ?? 'PRODUTO'), 0, 120);
        $std->NCM = $ncm;
        $std->EXTIPI = '';
        $std->CFOP = $cfop;
        $std->uCom = $unit;
        $std->qCom = $this->quantity($quantity);
        $std->vUnCom = $this->unitPrice($unitPrice);
        $std->vProd = $this->money($gross);
        $std->cEANTrib = $ean;
        $std->uTrib = $unit;
        $std->qTrib = $this->quantity($quantity);
        $std->vUnTrib = $this->unitPrice($unitPrice);
        if ($lineDiscount > 0) {
            $std->vDesc = $this->money($lineDiscount);
        }
        $std->indTot = 1;
        $make->tagprod($std);

        $std = new stdClass();
        $std->item = $index;
        $std->vTotTrib = '0.00';
        $make->tagimposto($std);

        $crt = (int) ($company['crt'] ?? 1);
        if (in_array($crt, [1, 2, 4], true)) {
            $std = new stdClass();
            $std->item = $index;
            $std->orig = (int) ($item['origin'] ?? 0);
            $std->CSOSN = (string) ($item['csosn'] ?? '102') ?: '102';
            $std->pCredSN = '0.00';
            $std->vCredICMSSN = '0.00';
            $std->modBCST = null;
            $std->pMVAST = null;
            $std->pRedBCST = null;
            $std->vBCST = null;
            $std->pICMSST = null;
            $std->vICMSST = null;
            $std->vBCFCPST = null;
            $std->pFCPST = null;
            $std->vFCPST = null;
            $std->vBCSTRet = null;
            $std->pST = null;
            $std->vICMSSTRet = null;
            $std->vBCFCPSTRet = null;
            $std->pFCPSTRet = null;
            $std->vFCPSTRet = null;
            $std->modBC = null;
            $std->vBC = null;
            $std->pRedBC = null;
            $std->pICMS = null;
            $std->vICMS = null;
            $std->pRedBCEfet = null;
            $std->vBCEfet = null;
            $std->pICMSEfet = null;
            $std->vICMSEfet = null;
            $std->vICMSSubstituto = null;
            $make->tagICMSSN($std);
        } else {
            $std = new stdClass();
            $std->item = $index;
            $std->orig = (int) ($item['origin'] ?? 0);
            $std->CST = '00';
            $std->modBC = '3';
            $std->vBC = $this->money($gross);
            $std->pICMS = '18.00';
            $std->vICMS = $this->money($gross * 0.18);
            $make->tagICMS($std);
        }

        $std = new stdClass();
        $std->item = $index;
        $std->CST = '49';
        $std->vBC = '0.00';
        $std->pPIS = '0.00';
        $std->vPIS = '0.00';
        $std->qBCProd = '0';
        $std->vAliqProd = '0';
        $make->tagPIS($std);

        $std = new stdClass();
        $std->item = $index;
        $std->CST = '49';
        $std->vBC = '0.00';
        $std->pCOFINS = '0.00';
        $std->vCOFINS = '0.00';
        $std->qBCProd = '0';
        $std->vAliqProd = '0';
        $make->tagCOFINS($std);
    }

    private function buildTotals(Make $make, float $gross, float $discount, float $total): void
    {
        $std = new stdClass();
        $std->vBC = '0.00';
        $std->vICMS = '0.00';
        $std->vICMSDeson = '0.00';
        $std->vFCP = '0.00';
        $std->vBCST = '0.00';
        $std->vST = '0.00';
        $std->vFCPST = '0.00';
        $std->vFCPSTRet = '0.00';
        $std->vProd = $this->money($gross);
        $std->vFrete = '0.00';
        $std->vSeg = '0.00';
        $std->vDesc = $this->money($discount);
        $std->vII = '0.00';
        $std->vIPI = '0.00';
        $std->vIPIDevol = '0.00';
        $std->vPIS = '0.00';
        $std->vCOFINS = '0.00';
        $std->vOutro = '0.00';
        $std->vNF = $this->money($total);
        $std->vTotTrib = '0.00';
        $std->vFCPUFDest = '0.00';
        $std->vICMSUFDest = '0.00';
        $std->vICMSUFRemet = '0.00';
        $make->tagicmstot($std);
    }

    private function buildTransport(Make $make): void
    {
        $std = new stdClass();
        $std->modFrete = 9;
        $make->tagtransp($std);
    }

    private function buildPayments(Make $make, array $payments, float $change): void
    {
        $std = new stdClass();
        $std->vTroco = $this->money(max(0, $change));
        $make->tagpag($std);

        foreach ($payments as $payment) {
            $method = (string) ($payment['method'] ?? 'outro');
            $amount = (float) ($payment['amount'] ?? 0);
            $tendered = (float) ($payment['tendered'] ?? 0);
            $value = $method === 'dinheiro' && $tendered > 0 ? $tendered : $amount;
            if ($value <= 0) {
                continue;
            }

            $std = new stdClass();
            $std->indPag = 0;
            $std->tPag = $this->paymentCode($method);
            $std->vPag = $this->money($value);
            $make->tagdetpag($std);
        }
    }

    private function buildAdditionalInfo(Make $make, array $sale, ?array $customer): void
    {
        $number = (string) ($sale['number'] ?? '');
        $customerName = trim((string) ($customer['name'] ?? ''));
        $info = 'Venda PDV #' . $number . ($customerName !== '' ? ' - ' . $customerName : '');
        $notes = trim((string) ($sale['notes'] ?? ''));
        if ($notes !== '') {
            $info .= ' - ' . $notes;
        }

        $std = new stdClass();
        $std->infAdFisco = '';
        $std->infCpl = mb_substr($info, 0, 5000);
        $make->taginfadic($std);
    }

    private function buildResponsibleTech(Make $make): void
    {
        $tech = $this->config->respTech;
        if (strlen($tech['cnpj']) !== 14) {
            return;
        }

        $std = new stdClass();
        $std->CNPJ = $tech['cnpj'];
        $std->xContato = $tech['contato'] !== '' ? $tech['contato'] : 'Eduardo e Borges';
        $std->email = $tech['email'] !== '' ? $tech['email'] : 'suporte@eduardoborges.local';
        $std->fone = $tech['fone'] !== '' ? $tech['fone'] : '8100000000';
        $make->taginfRespTec($std);
    }

    private function protocolFrom(stdClass $std): ?stdClass
    {
        $protocol = $std->protNFe ?? null;
        if (is_array($protocol)) {
            $protocol = $protocol[0] ?? null;
        }
        if (!is_object($protocol)) {
            return null;
        }
        $inf = $protocol->infProt ?? null;
        return is_object($inf) ? $inf : null;
    }

    private function xmlValue(string $xml, string $tag): string
    {
        if ($xml === '') {
            return '';
        }
        $dom = new DOMDocument();
        libxml_use_internal_errors(true);
        if (!$dom->loadXML($xml)) {
            return '';
        }
        return (string) ($dom->getElementsByTagName($tag)->item(0)?->nodeValue ?? '');
    }

    private function saveXml(string $key, string $xml): void
    {
        $path = $this->config->xmlDir . DIRECTORY_SEPARATOR . $key . '.xml';
        if (file_put_contents($path, $xml) === false) {
            Log::warning('Não foi possível salvar o XML autorizado.', ['key' => $key]);
        }
    }

    private function validateCompany(array $company, array $fiscal): void
    {
        $required = [
            'CNPJ' => Config::digits($company['cnpj'] ?? ''),
            'Inscrição Estadual' => (string) ($company['ie'] ?? ''),
            'Razão social' => (string) ($company['legal_name'] ?? ''),
            'Logradouro' => (string) (($company['address']['street'] ?? '')),
            'Número' => (string) (($company['address']['number'] ?? '')),
            'Bairro' => (string) (($company['address']['district'] ?? '')),
            'Cidade' => (string) (($company['address']['city'] ?? '')),
            'Código IBGE' => (string) (($company['address']['ibge_code'] ?? '')),
            'CEP' => (string) (($company['address']['cep'] ?? '')),
        ];

        $missing = [];
        foreach ($required as $label => $value) {
            if (trim($value) === '') {
                $missing[] = $label;
            }
        }
        if (strlen($required['CNPJ']) !== 14) {
            $missing[] = 'CNPJ (14 dígitos)';
        }
        if (strlen(Config::digits($required['CEP'])) !== 8) {
            $missing[] = 'CEP (8 dígitos)';
        }
        if (strlen(Config::digits($required['Código IBGE'])) !== 7) {
            $missing[] = 'Código IBGE (7 dígitos)';
        }
        if ((string) ($fiscal['environment'] ?? '') === '') {
            $missing[] = 'Ambiente';
        }
        if (trim((string) ($fiscal['csc_secret'] ?? '')) === '') {
            $missing[] = 'CSC';
        }
        if (trim((string) ($fiscal['csc_id'] ?? '')) === '') {
            $missing[] = 'Identificador CSC';
        }

        if ($missing !== []) {
            throw new RuntimeException('Configuração fiscal incompleta: ' . implode(', ', array_unique($missing)) . '.');
        }
    }

    private function environmentCode(array $fiscal): int
    {
        return (string) ($fiscal['environment'] ?? 'homologacao') === 'producao' ? 1 : 2;
    }

    private function paymentCode(string $method): string
    {
        return match ($method) {
            'dinheiro' => '01',
            'credito' => '03',
            'debito' => '04',
            'pix' => '17',
            'transferencia' => '18',
            default => '99',
        };
    }

    private function checkDigit(string $key43): int
    {
        $sum = 0;
        $weight = 2;
        for ($index = strlen($key43) - 1; $index >= 0; $index--) {
            $sum += ((int) $key43[$index]) * $weight;
            $weight = $weight === 9 ? 2 : $weight + 1;
        }
        $digit = 11 - ($sum % 11);
        return $digit >= 10 ? 0 : $digit;
    }

    private function money(float $value): string
    {
        return number_format($value, 2, '.', '');
    }

    private function quantity(float $value): string
    {
        return number_format($value, 4, '.', '');
    }

    private function unitPrice(float $value): string
    {
        return number_format($value, 10, '.', '');
    }
}
