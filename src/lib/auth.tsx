import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from "react";
import type { Session, User } from "@supabase/supabase-js";
import { supabase, supabaseConfigured } from "@/lib/supabase";
import {
  bootstrapOwner,
  fetchBootstrapStatus,
  fetchOrganization,
  fetchSettings,
  fetchStaff,
} from "./pdv/api";
import { friendlyError } from "./pdv/errors";
import type { Organization, Settings, Staff } from "./pdv/types";

type AuthContextValue = {
  configured: boolean;
  loading: boolean;
  session: Session | null;
  user: User | null;
  staff: Staff | null;
  org: Organization | null;
  settings: Partial<Settings>;
  initialized: boolean;
  error: string;
  recovering: boolean;
  resetSuccess: boolean;
  signIn: (email: string, password: string) => Promise<void>;
  signUp: (email: string, password: string) => Promise<{ needsConfirmation: boolean }>;
  signOut: () => Promise<void>;
  requestPasswordReset: (email: string) => Promise<void>;
  completePasswordReset: (password: string) => Promise<void>;
  claimOwner: (name: string, company: string, cnpj: string) => Promise<void>;
  refresh: () => Promise<void>;
  clearError: () => void;
};

const AuthContext = createContext<AuthContextValue | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [loading, setLoading] = useState(true);
  const [session, setSession] = useState<Session | null>(null);
  const [staff, setStaff] = useState<Staff | null>(null);
  const [org, setOrg] = useState<Organization | null>(null);
  const [settings, setSettings] = useState<Partial<Settings>>({});
  const [initialized, setInitialized] = useState(false);
  const [error, setError] = useState("");
  const [mounted, setMounted] = useState(false);
  const [recovering, setRecovering] = useState(false);
  const [resetSuccess, setResetSuccess] = useState(false);

  const loadProfile = useCallback(async (nextSession: Session | null) => {
    setLoading(true);
    setSession(nextSession);

    if (!nextSession?.user) {
      setStaff(null);
      setOrg(null);
      setSettings({});
      setRecovering(false);
      setLoading(false);
      return;
    }

    try {
      const profile = await fetchStaff(nextSession.user.id);
      setStaff(profile);

      if (profile && profile.active) {
        const [organization, preferences] = await Promise.all([
          fetchOrganization(profile.orgId),
          fetchSettings(profile.orgId),
        ]);
        setOrg(organization);
        setSettings(preferences);
      } else {
        setOrg(null);
        setSettings({});
      }
      setError("");
    } catch (caught) {
      setError(friendlyError(caught));
      setStaff(null);
      setOrg(null);
    } finally {
      setLoading(false);
    }
  }, []);

  const refreshBootstrap = useCallback(async () => {
    if (!supabaseConfigured) return;
    try {
      const status = await fetchBootstrapStatus();
      setInitialized(Boolean(status.initialized));
    } catch (caught) {
      setError(friendlyError(caught));
    }
  }, []);

  const refresh = useCallback(async () => {
    const { data } = await supabase.auth.getSession();
    await loadProfile(data.session);
  }, [loadProfile]);

  useEffect(() => {
    setMounted(true);
    if (!supabaseConfigured) {
      setLoading(false);
      return;
    }

    if (typeof window !== "undefined" && /(?:^|[#&])type=recovery(?:&|$)/.test(window.location.hash)) {
      setRecovering(true);
    }

    let alive = true;

    void supabase.auth.getSession().then(({ data }) => {
      if (!alive) return;
      void loadProfile(data.session);
    });

    const { data: subscription } = supabase.auth.onAuthStateChange((event, nextSession) => {
      if (!alive) return;
      if (event === "PASSWORD_RECOVERY") {
        setRecovering(true);
      }
      // Evita deadlock: o supabase-js recomenda não chamar o client de dentro
      // do callback de auth de forma síncrona.
      setTimeout(() => {
        if (alive) void loadProfile(nextSession);
      }, 0);
    });

    void refreshBootstrap();

    return () => {
      alive = false;
      subscription.subscription.unsubscribe();
    };
  }, [loadProfile, refreshBootstrap]);

  useEffect(() => {
    if (!session?.user) {
      void refreshBootstrap();
    }
  }, [session, refreshBootstrap]);

  const signIn = useCallback(
    async (email: string, password: string) => {
      setError("");
      const { data, error: authError } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password,
      });
      if (authError) {
        const message = friendlyError(authError);
        setError(message);
        throw new Error(message);
      }
      setResetSuccess(false);
      await loadProfile(data.session);
    },
    [loadProfile],
  );

  const signUp = useCallback(
    async (email: string, password: string) => {
      setError("");
      const { data, error: authError } = await supabase.auth.signUp({
        email: email.trim(),
        password,
      });
      if (authError) {
        const message = friendlyError(authError);
        setError(message);
        throw new Error(message);
      }

      const needsConfirmation = !data.session;
      if (data.session) {
        await loadProfile(data.session);
      }
      return { needsConfirmation };
    },
    [loadProfile],
  );

  const signOut = useCallback(async () => {
    await supabase.auth.signOut();
    setSession(null);
    setStaff(null);
    setOrg(null);
    setSettings({});
    setError("");
    setRecovering(false);
    setResetSuccess(false);
  }, []);

  const requestPasswordReset = useCallback(async (email: string) => {
    const redirectTo = typeof window !== "undefined" ? window.location.origin : undefined;
    const { error: resetError } = await supabase.auth.resetPasswordForEmail(email.trim(), {
      ...(redirectTo ? { redirectTo } : {}),
    });
    if (resetError) {
      throw new Error(friendlyError(resetError));
    }
  }, []);

  const completePasswordReset = useCallback(async (newPassword: string) => {
    setError("");
    const { error: updateError } = await supabase.auth.updateUser({ password: newPassword });
    if (updateError) {
      const message = friendlyError(updateError);
      setError(message);
      throw new Error(message);
    }
    setRecovering(false);
    setResetSuccess(true);
    await supabase.auth.signOut();
    setSession(null);
    setStaff(null);
    setOrg(null);
    setSettings({});
    if (typeof window !== "undefined") {
      window.history.replaceState(null, "", window.location.pathname);
    }
  }, []);

  const claimOwner = useCallback(
    async (name: string, company: string, cnpj: string) => {
      setError("");
      try {
        await bootstrapOwner(name, company, cnpj);
        setInitialized(true);
        await refresh();
      } catch (caught) {
        const message = friendlyError(caught);
        setError(message);
        throw new Error(message);
      }
    },
    [refresh],
  );

  const clearError = useCallback(() => setError(""), []);

  const value = useMemo<AuthContextValue>(
    () => ({
      configured: supabaseConfigured,
      loading: mounted ? loading : true,
      session,
      user: session?.user ?? null,
      staff,
      org,
      settings,
      initialized,
      error,
      recovering,
      resetSuccess,
      signIn,
      signUp,
      signOut,
      requestPasswordReset,
      completePasswordReset,
      claimOwner,
      refresh,
      clearError,
    }),
    [
      mounted,
      loading,
      session,
      staff,
      org,
      settings,
      initialized,
      error,
      recovering,
      resetSuccess,
      signIn,
      signUp,
      signOut,
      requestPasswordReset,
      completePasswordReset,
      claimOwner,
      refresh,
      clearError,
    ],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (!context) throw new Error("useAuth precisa estar dentro de AuthProvider");
  return context;
}
