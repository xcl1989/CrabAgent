import { useEffect, useState } from "react";
import { Loader2, AlertCircle } from "lucide-react";
import { useTranslation } from "react-i18next";
import { api } from "../api/client";
import * as authApi from "../api/auth";
import { Input, PasswordInput, Button } from "../components/ui";
import { cn } from "../lib/cn";
import { SUPPORTED_LANGUAGES } from "../i18n";

interface Props {
  onLogin: () => void;
}

export default function LoginPage({ onLogin }: Props) {
  const { t, i18n } = useTranslation();
  const [mode, setMode] = useState<"login" | "register">("login");
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [invite, setInvite] = useState("");
  const [open, setOpen] = useState(false);
  useEffect(() => {
    let active = true;
    const refresh = async () => {
      const config = await authApi.registrationConfig().catch(() => null);
      if (!active) return;
      setOpen(Boolean(config?.expires_at));
      if (!config?.expires_at) setMode("login");
    };
    void refresh();
    window.addEventListener("focus", refresh);
    return () => {
      active = false;
      window.removeEventListener("focus", refresh);
    };
  }, []);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setLoading(true);
    setError(null);
    try {
      if (mode === "register") {
        await authApi.register(username, password, invite);
        setOpen(false);
        setMode("login");
        setInvite("");
      }
      const res = await authApi.login(username, password);
      api.setToken(res.access_token);
      try {
        await api.patch("/auth/user", { locale: i18n.language });
      } catch {
        api.clearToken();
        throw new Error(t("language.syncFailed"));
      }
      onLogin();
    } catch (e: unknown) {
      const message = e instanceof Error ? e.message : "Failed";
      setError(message === "Invalid or expired invitation" ? t("invite.invalid") : message);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="relative flex items-center justify-center min-h-screen overflow-hidden bg-[var(--bg-primary)]">
      <div className="relative w-full max-w-sm mx-4 animate-slide-up">
        {/* Logo */}
        <div className="flex flex-col items-center mb-6">
          <div className="w-12 h-12 rounded-2xl flex items-center justify-center text-2xl mb-3 bg-[var(--bg-elevated)] border border-[var(--border)] shadow-[var(--shadow-sm)]">
            🦀
          </div>
          <h1 className="text-xl font-semibold tracking-[-0.02em] text-[var(--text-primary)]">
            {t("login.title")}
          </h1>
          <p className="text-xs text-[var(--text-tertiary)] mt-1">
            {t("login.subtitle")}
          </p>
        </div>

        {/* Card */}
        <div
          className="rounded-2xl p-6 border"
          style={{
            background: "var(--surface-composer)",
            borderColor: "var(--border)",
            boxShadow: "var(--shadow-composer)",
          }}
        >
          {open && (
          <div className="flex p-1 mb-5 rounded-xl bg-[var(--bg-secondary)] border border-[var(--border-subtle)]">
            {(["login", "register"] as const).map((m) => (
              <button
                key={m}
                type="button"
                onClick={() => { setMode(m); setError(null); }}
                className={cn(
                  "flex-1 py-1.5 rounded-lg text-xs font-medium transition-all",
                  mode === m
                    ? "bg-[var(--bg-elevated)] text-[var(--text-primary)] shadow-[var(--shadow-sm)]"
                    : "text-[var(--text-secondary)] hover:text-[var(--text-primary)]",
                )}
              >
                {m === "login" ? t("login.signIn") : t("login.signUp")}
              </button>
            ))}
          </div>
          )}

          <form onSubmit={handleSubmit} className="space-y-4">
            <Input
              label={t("login.username")}
              value={username}
              onChange={(e) => setUsername(e.target.value)}
              placeholder={t("login.usernamePlaceholder")}
              required
              minLength={2}
              autoComplete="username"
            />
            <PasswordInput
              label={t("login.password")}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              placeholder={t("login.passwordPlaceholder")}
              required
              minLength={6}
              autoComplete={
                mode === "login" ? "current-password" : "new-password"
              }
            />

            {mode === "register" && (
              <Input label={t("invite.label")} value={invite} required autoComplete="off"
                onChange={(e) => setInvite(e.target.value)} placeholder="XXXX-XXXX-XXXX-XXXX" />
            )}
            {error && (
              <div
                role="alert"
                className="flex items-start gap-2 px-3 py-2 rounded-lg bg-[var(--danger-bg)] border border-[var(--danger-border)] text-xs text-[var(--danger)]"
              >
                <AlertCircle size={14} className="mt-px shrink-0" />
                <span>{error}</span>
              </div>
            )}

            <Button
              type="submit"
              variant="brand"
              size="lg"
              fullWidth
              loading={loading}
            >
              {mode === "login" ? t("login.signIn") : t("login.createAccount")}
            </Button>
          </form>

          <p className="text-[11px] text-[var(--text-tertiary)] text-center mt-4">
            {mode === "login" ? t("login.defaultHint") : ""}
          </p>
        </div>

        <div className="flex items-center justify-between mt-6">
          <p className="text-[11px] text-[var(--text-tertiary)]">
            {t("login.version")}
          </p>
          {/* Language switch on login page */}
          <div className="flex gap-1">
            {SUPPORTED_LANGUAGES.map((lang) => (
              <button
                key={lang.code}
                onClick={() => {
                  i18n.changeLanguage(lang.code);
                  localStorage.setItem("crabagent-language", lang.code);
                }}
                className={cn(
                  "text-[11px] px-2 py-0.5 rounded transition-colors",
                  i18n.language === lang.code
                    ? "text-[var(--brand)] bg-[var(--brand-bg)]"
                    : "text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]",
                )}
              >
                {lang.label}
              </button>
            ))}
          </div>
        </div>
      </div>
    </div>
  );
}
