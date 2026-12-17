import { useEffect, useState, type FormEvent, type ReactNode } from "react";
import { Loader2, LogOut, ShieldCheck } from "lucide-react";
import { Logo } from "./Logo";
import { btnGhost, btnGold, inputCls } from "./Modal";
import { useAuth } from "@/lib/auth";
import { friendlyError } from "@/lib/pdv/errors";

export function AuthGate({ children }: { children: ReactNode }) {
  const { configured, loading, session, staff, org, initialized, error, recovering } = useAuth();

  if (!configured) return <ConfigurationScreen />;
  if (loading) return <Splash />;
  if (recovering && session) return <ResetPasswordScreen />;
  if (!session) return <AuthScreen initialized={initialized} externalError={error} />;
  if (!staff) return <PendingScreen initialized={initialized} />;
  if (!staff.active) return <InactiveScreen />;
  if (!org) return <BrokenScreen message={error} />;

  return <>{children}</>;
}

function Shell({ children }: { children: ReactNode }) {
  return (
    <div className="pdv-bg flex min-h-screen items-center justify-center p-4 font-sans text-pearl">
      <div className="w-full max-w-md rounded-2xl border border-gold/40 bg-plum/95 p-6 shadow-2xl shadow-black/40">
        <div className="mb-5 flex flex-col items-center text-center">
          <Logo size={82} />
          <div className="mt-2 font-brand text-2xl leading-none gold-text">EDUARDO E BORGES</div>
          <div className="text-[10px] tracking-[0.45em] text-gold">— PERFUMARIA —</div>
        </div>
        {children}
      </div>
    </div>
  );
}

function Splash({ message = "Carregando o PDV…" }: { message?: string }) {
  return (
    <div className="pdv-bg flex min-h-screen flex-col items-center justify-center gap-4 font-sans text-pearl">
      <Logo size={110} />
      <div className="font-brand text-3xl gold-text">EDUARDO E BORGES</div>
      <div className="flex items-center gap-2 text-sm text-pearl/70">
        <Loader2 className="animate-spin text-gold" size={16} /> {message}
      </div>
    </div>
  );
}

function ConfigurationScreen() {
  return (
    <Shell>
      <h1 className="mb-2 text-center text-lg font-semibold text-gold">Conecte o Supabase</h1>
      <p className="text-center text-sm text-pearl/70">
        Crie um arquivo <code className="text-gold-glow">.env</code> na raiz do projeto e rode o
        build novamente:
      </p>
      <pre className="mt-3 overflow-auto rounded-md border border-gold/30 bg-ink/70 p-3 text-[11px] leading-relaxed text-pearl/90">
        {`VITE_SUPABASE_URL=https://SEU-PROJETO.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...`}
      </pre>
      <p className="mt-3 text-xs text-pearl/60">
        A Publishable Key é pública. Nunca coloque a service_role, o certificado A1 ou o CSC no
        frontend.
      </p>
    </Shell>
  );
}

function AuthScreen({
  initialized,
  externalError,
}: {
  initialized: boolean;
  externalError: string;
}) {
  const { signIn, signUp, claimOwner, requestPasswordReset, resetSuccess } = useAuth();
  const [mode, setMode] = useState<"login" | "setup" | "forgot">(initialized ? "login" : "setup");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [info, setInfo] = useState(
    resetSuccess ? "Senha alterada com sucesso. Entre com a nova senha." : "",
  );
  const [name, setName] = useState("");
  const [company, setCompany] = useState("Eduardo e Borges Perfumaria");
  const [cnpj, setCnpj] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");

  useEffect(() => {
    if (initialized) setMode("login");
  }, [initialized]);

  async function handleLogin(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    setInfo("");
    try {
      await signIn(email, password);
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleForgot(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    setInfo("");
    try {
      await requestPasswordReset(email);
      setInfo(
        "Se existir uma conta com este e-mail, enviaremos um link para criar uma nova senha. Confira a caixa de entrada e o spam.",
      );
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  async function handleSetup(event: FormEvent) {
    event.preventDefault();
    if (!name.trim() || !company.trim()) {
      setError("Informe seu nome e o nome da empresa.");
      return;
    }
    if (password.length < 8) {
      setError("Use uma senha com pelo menos 8 caracteres.");
      return;
    }

    setBusy(true);
    setError("");
    setInfo("");
    try {
      const { needsConfirmation } = await signUp(email, password);
      if (needsConfirmation) {
        setInfo(
          "Conta criada. Confirme o e-mail e faça login. O primeiro acesso será concluído na próxima tela.",
        );
        setMode("login");
      } else {
        await claimOwner(name, company, cnpj);
      }
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Shell>
      <div className="mb-4 flex rounded-lg border border-gold/30 bg-ink/40 p-1 text-sm">
        <button
          type="button"
          onClick={() => {
            setMode("login");
            setError("");
          }}
          className={`flex-1 rounded-md py-2 font-semibold ${mode !== "setup" ? "gold-bar text-ink" : "text-gold"}`}
        >
          Entrar
        </button>
        {!initialized && (
          <button
            type="button"
            onClick={() => {
              setMode("setup");
              setError("");
              setInfo("");
            }}
            className={`flex-1 rounded-md py-2 font-semibold ${mode === "setup" ? "gold-bar text-ink" : "text-gold"}`}
          >
            Primeiro acesso
          </button>
        )}
      </div>

      {(error || externalError) && (
        <div className="mb-3 rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-xs text-pearl">
          {error || externalError}
        </div>
      )}
      {info && (
        <div className="mb-3 rounded-md border border-zap/50 bg-zap/10 px-3 py-2 text-xs text-pearl">
          {info}
        </div>
      )}

      {mode === "login" ? (
        <form onSubmit={handleLogin} className="space-y-3">
          <label className="block text-xs text-pearl/70">
            E-mail
            <input
              type="email"
              required
              autoComplete="email"
              className={inputCls}
              value={email}
              onChange={(event) => setEmail(event.target.value)}
            />
          </label>
          <label className="block text-xs text-pearl/70">
            Senha
            <input
              type="password"
              required
              autoComplete="current-password"
              className={inputCls}
              value={password}
              onChange={(event) => setPassword(event.target.value)}
            />
          </label>
          <button
            disabled={busy}
            className={`${btnGold} flex w-full items-center justify-center gap-2`}
          >
            {busy && <Loader2 className="animate-spin" size={16} />} Entrar no PDV
          </button>
          <button
            type="button"
            onClick={() => {
              setMode("forgot");
              setError("");
              setInfo("");
            }}
            className="w-full text-center text-xs text-gold underline underline-offset-2 hover:text-gold-glow"
          >
            Esqueci minha senha
          </button>
          <p className="text-center text-[11px] text-pearl/50">
            Acesso restrito à equipe da Eduardo e Borges.
          </p>
        </form>
      ) : mode === "forgot" ? (
        <form onSubmit={handleForgot} className="space-y-3">
          <p className="text-xs text-pearl/70">
            Informe o e-mail cadastrado no PDV. Enviaremos um link para você criar uma nova senha.
          </p>
          <label className="block text-xs text-pearl/70">
            E-mail
            <input
              type="email"
              required
              autoComplete="email"
              className={inputCls}
              value={email}
              onChange={(event) => setEmail(event.target.value)}
            />
          </label>
          <button
            disabled={busy}
            className={`${btnGold} flex w-full items-center justify-center gap-2`}
          >
            {busy && <Loader2 className="animate-spin" size={16} />} Enviar link de redefinição
          </button>
          <button
            type="button"
            onClick={() => {
              setMode("login");
              setError("");
              setInfo("");
            }}
            className="w-full text-center text-xs text-pearl/60 underline"
          >
            Voltar para entrar
          </button>
        </form>
      ) : (
        <form onSubmit={handleSetup} className="space-y-3">
          <div className="rounded-md border border-gold/30 bg-ink/40 px-3 py-2 text-[11px] text-pearl/70">
            <ShieldCheck className="mr-1 inline text-gold" size={14} />
            Este é o primeiro acesso: a conta criada será a proprietária do PDV.
          </div>
          <label className="block text-xs text-pearl/70">
            Seu nome
            <input
              required
              className={inputCls}
              value={name}
              onChange={(event) => setName(event.target.value)}
            />
          </label>
          <label className="block text-xs text-pearl/70">
            Empresa
            <input
              required
              className={inputCls}
              value={company}
              onChange={(event) => setCompany(event.target.value)}
            />
          </label>
          <label className="block text-xs text-pearl/70">
            CNPJ (opcional agora)
            <input
              inputMode="numeric"
              className={inputCls}
              value={cnpj}
              onChange={(event) => setCnpj(event.target.value)}
            />
          </label>
          <label className="block text-xs text-pearl/70">
            E-mail
            <input
              type="email"
              required
              autoComplete="email"
              className={inputCls}
              value={email}
              onChange={(event) => setEmail(event.target.value)}
            />
          </label>
          <label className="block text-xs text-pearl/70">
            Senha (mínimo 8 caracteres)
            <input
              type="password"
              required
              minLength={8}
              autoComplete="new-password"
              className={inputCls}
              value={password}
              onChange={(event) => setPassword(event.target.value)}
            />
          </label>
          <button
            disabled={busy}
            className={`${btnGold} flex w-full items-center justify-center gap-2`}
          >
            {busy && <Loader2 className="animate-spin" size={16} />} Criar conta e configurar
          </button>
        </form>
      )}
    </Shell>
  );
}

function ResetPasswordScreen() {
  const { completePasswordReset } = useAuth();
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (password.length < 8) {
      setError("Use uma senha com pelo menos 8 caracteres.");
      return;
    }
    if (password !== confirm) {
      setError("As senhas não conferem.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      await completePasswordReset(password);
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Shell>
      <h1 className="mb-2 text-center text-lg font-semibold text-gold">Criar nova senha</h1>
      <p className="mb-3 text-center text-xs text-pearl/60">
        Defina a nova senha de acesso ao PDV. Depois você entrará com ela.
      </p>
      {error && (
        <div className="mb-3 rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-xs text-pearl">
          {error}
        </div>
      )}
      <form onSubmit={handleSubmit} className="space-y-3">
        <label className="block text-xs text-pearl/70">
          Nova senha (mínimo 8 caracteres)
          <input
            type="password"
            required
            minLength={8}
            autoComplete="new-password"
            className={inputCls}
            value={password}
            onChange={(event) => setPassword(event.target.value)}
          />
        </label>
        <label className="block text-xs text-pearl/70">
          Confirmar nova senha
          <input
            type="password"
            required
            minLength={8}
            autoComplete="new-password"
            className={inputCls}
            value={confirm}
            onChange={(event) => setConfirm(event.target.value)}
          />
        </label>
        <button
          disabled={busy}
          className={`${btnGold} flex w-full items-center justify-center gap-2`}
        >
          {busy && <Loader2 className="animate-spin" size={16} />} Salvar nova senha
        </button>
      </form>
    </Shell>
  );
}

function PendingScreen({ initialized }: { initialized: boolean }) {
  const { user, signOut, claimOwner } = useAuth();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [name, setName] = useState("");
  const [company, setCompany] = useState("Eduardo e Borges Perfumaria");
  const [cnpj, setCnpj] = useState("");

  async function handleClaim(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      await claimOwner(name, company, cnpj);
    } catch (caught) {
      setError(friendlyError(caught));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Shell>
      <div className="mb-3 text-center text-sm text-pearl/80">
        Conta autenticada como <span className="text-gold-glow">{user?.email}</span>
      </div>

      {!initialized ? (
        <>
          <p className="mb-3 text-center text-xs text-pearl/60">
            Falta concluir a configuração inicial da empresa.
          </p>
          {error && (
            <div className="mb-3 rounded-md border border-destructive/60 bg-destructive/15 px-3 py-2 text-xs">
              {error}
            </div>
          )}
          <form onSubmit={handleClaim} className="space-y-3">
            <label className="block text-xs text-pearl/70">
              Seu nome
              <input
                required
                className={inputCls}
                value={name}
                onChange={(event) => setName(event.target.value)}
              />
            </label>
            <label className="block text-xs text-pearl/70">
              Empresa
              <input
                required
                className={inputCls}
                value={company}
                onChange={(event) => setCompany(event.target.value)}
              />
            </label>
            <label className="block text-xs text-pearl/70">
              CNPJ (opcional)
              <input
                className={inputCls}
                value={cnpj}
                onChange={(event) => setCnpj(event.target.value)}
              />
            </label>
            <button
              disabled={busy}
              className={`${btnGold} flex w-full items-center justify-center gap-2`}
            >
              {busy && <Loader2 className="animate-spin" size={16} />} Concluir configuração
            </button>
          </form>
        </>
      ) : (
        <div className="rounded-md border border-gold/30 bg-ink/40 px-3 py-3 text-center text-sm text-pearl/75">
          Sua conta ainda não está vinculada à equipe. Peça ao proprietário para liberar o acesso em
          Configurações → Equipe.
        </div>
      )}

      <button
        onClick={() => void signOut()}
        className={`${btnGhost} mt-4 flex w-full items-center justify-center gap-2`}
      >
        <LogOut size={16} /> Sair
      </button>
    </Shell>
  );
}

function InactiveScreen() {
  const { user, signOut } = useAuth();
  return (
    <Shell>
      <div className="rounded-md border border-destructive/60 bg-destructive/15 px-3 py-3 text-center text-sm">
        O acesso de <b>{user?.email}</b> está desativado. Fale com o proprietário da loja.
      </div>
      <button
        onClick={() => void signOut()}
        className={`${btnGhost} mt-4 flex w-full items-center justify-center gap-2`}
      >
        <LogOut size={16} /> Sair
      </button>
    </Shell>
  );
}

function BrokenScreen({ message }: { message: string }) {
  const { refresh, signOut } = useAuth();
  return (
    <Shell>
      <div className="rounded-md border border-destructive/60 bg-destructive/15 px-3 py-3 text-sm">
        Não foi possível carregar a empresa. Verifique se as migrations foram aplicadas no Supabase.
        {message ? <div className="mt-1 text-xs text-pearl/70">{message}</div> : null}
      </div>
      <div className="mt-4 flex gap-2">
        <button onClick={() => void refresh()} className={`${btnGold} flex-1`}>
          Tentar novamente
        </button>
        <button onClick={() => void signOut()} className={btnGhost}>
          <LogOut size={16} />
        </button>
      </div>
    </Shell>
  );
}
