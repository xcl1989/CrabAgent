import { useEffect, useState, type FormEvent } from "react";
import { useTranslation } from "react-i18next";
import { KeyRound, ShieldCheck, User as UserIcon } from "lucide-react";
import * as authApi from "../api/auth";
import { api } from "../api/client";
import { Button, PasswordInput } from "./ui";
import { toast } from "./ui/Toast";

const MIN_PASSWORD_BYTES = 8;
const MAX_PASSWORD_BYTES = 72;

function utf8ByteLength(value: string): number {
  return new TextEncoder().encode(value).length;
}

export default function AccountSecurityPanel({ memberOnly = false }: { memberOnly?: boolean }) {
  const { t } = useTranslation();
  const [user, setUser] = useState<authApi.UserResponse | null>(null);
  const [currentPassword, setCurrentPassword] = useState("");
  const [newPassword, setNewPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (memberOnly) return;
    let active = true;
    authApi
      .getCurrentUser()
      .then((res) => {
        if (active) setUser(res);
      })
      .catch(() => {
        // Non-blocking: password form still works even if /auth/me fails transiently.
      });
    return () => {
      active = false;
    };
  }, [memberOnly]);

  const newPasswordBytes = utf8ByteLength(newPassword);
  const mismatch = Boolean(confirmPassword) && newPassword !== confirmPassword;
  const lengthInvalid =
    Boolean(newPassword) &&
    (newPasswordBytes < MIN_PASSWORD_BYTES || newPasswordBytes > MAX_PASSWORD_BYTES);
  const sameAsCurrent = Boolean(newPassword && currentPassword && newPassword === currentPassword);

  const canSubmit =
    !submitting &&
    Boolean(currentPassword) &&
    Boolean(newPassword) &&
    Boolean(confirmPassword) &&
    !mismatch &&
    !lengthInvalid &&
    !sameAsCurrent;

  const handleSubmit = async (e: FormEvent) => {
    e.preventDefault();
    setError(null);

    if (newPasswordBytes < MIN_PASSWORD_BYTES || newPasswordBytes > MAX_PASSWORD_BYTES) {
      setError(t("settingsPage.passwordLengthError"));
      return;
    }
    if (newPassword === currentPassword) {
      setError(t("settingsPage.passwordSameError"));
      return;
    }
    if (newPassword !== confirmPassword) {
      setError(t("settingsPage.passwordMismatchError"));
      return;
    }

    setSubmitting(true);
    try {
      const res = await authApi.changePassword(currentPassword, newPassword);
      if (res.access_token) {
        api.setToken(res.access_token);
      }
      setCurrentPassword("");
      setNewPassword("");
      setConfirmPassword("");
      toast.success(t("settingsPage.passwordChanged"));
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : t("settingsPage.passwordChangeFailed");
      setError(message);
      toast.error(message);
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="space-y-4">
      {user && (
        <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-4 sm:p-5 flex items-center justify-between gap-4">
          <div className="flex items-center gap-3 min-w-0">
            <div className="w-9 h-9 rounded-full bg-[var(--bg-tertiary)] border border-[var(--border)] flex items-center justify-center shrink-0 text-[var(--brand)]">
              <UserIcon size={16} />
            </div>
            <div className="min-w-0">
              <p className="text-xs text-[var(--text-tertiary)]">
                {t("settingsPage.currentAccount")}
              </p>
              <p className="text-sm font-semibold text-[var(--text-primary)] truncate">
                {user.username}
              </p>
            </div>
          </div>
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-medium bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-secondary)] shrink-0">
            <ShieldCheck size={12} className="text-[var(--brand)]" />
            {user.role === "admin" ? t("settingsPage.roleAdmin") : t("settingsPage.roleUser")}
          </span>
        </div>
      )}

      {user?.role === "admin" && <InvitePanel />}

      <form
        onSubmit={handleSubmit}
        className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-4 sm:p-5 space-y-4"
      >
        <div className="space-y-1">
          <div className="flex items-center gap-2">
            <KeyRound size={14} className="text-[var(--brand)]" />
            <h3 className="text-sm font-semibold text-[var(--text-primary)]">
              {t("settingsPage.changePasswordTitle")}
            </h3>
          </div>
          <p className="text-xs text-[var(--text-tertiary)]">
            {t("settingsPage.changePasswordDesc")}
          </p>
        </div>

        <div className="space-y-3 max-w-md">
          <PasswordInput
            label={t("settingsPage.currentPassword")}
            value={currentPassword}
            onChange={(e) => {
              setCurrentPassword(e.target.value);
              if (error) setError(null);
            }}
            placeholder={t("settingsPage.currentPasswordPlaceholder")}
            autoComplete="current-password"
            required
          />

          <PasswordInput
            label={t("settingsPage.newPassword")}
            value={newPassword}
            onChange={(e) => {
              setNewPassword(e.target.value);
              if (error) setError(null);
            }}
            placeholder={t("settingsPage.newPasswordPlaceholder")}
            hint={t("settingsPage.newPasswordHint")}
            error={
              lengthInvalid
                ? t("settingsPage.passwordLengthError")
                : sameAsCurrent
                  ? t("settingsPage.passwordSameError")
                  : undefined
            }
            autoComplete="new-password"
            required
          />

          <PasswordInput
            label={t("settingsPage.confirmPassword")}
            value={confirmPassword}
            onChange={(e) => {
              setConfirmPassword(e.target.value);
              if (error) setError(null);
            }}
            placeholder={t("settingsPage.confirmPasswordPlaceholder")}
            error={mismatch ? t("settingsPage.passwordMismatchError") : undefined}
            autoComplete="new-password"
            required
          />
        </div>

        {error && (
          <p
            role="alert"
            className="text-xs text-[var(--danger)] bg-[var(--danger)]/10 border border-[var(--danger)]/20 rounded-lg px-3 py-2 max-w-md"
          >
            {error}
          </p>
        )}

        <div className="pt-1">
          <Button type="submit" variant="brand" size="sm" disabled={!canSubmit}>
            <KeyRound size={14} />
            {submitting ? t("settingsPage.updatingPassword") : t("settingsPage.updatePassword")}
          </Button>
        </div>
      </form>
    </div>
  );
}

function InvitePanel() {
  const { t } = useTranslation();
  const [expires, setExpires] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(true);

  useEffect(() => {
    authApi.registrationConfig().then(({ expires_at }) => {
      setExpires(expires_at);
      setBusy(false);
    }).catch(() => toast.error(t("invite.failed")));
  }, [t]);

  useEffect(() => {
    if (!expires) return;
    const timer = window.setTimeout(() => {
      setExpires(null);
      setCode("");
    }, Math.max(0, Date.parse(expires) - Date.now()));
    return () => window.clearTimeout(timer);
  }, [expires]);

  async function update(revoke: boolean) {
    setBusy(true);
    try {
      if (revoke) {
        await authApi.revokeInvite();
        setCode("");
        setExpires(null);
      } else {
        const result = await authApi.issueInvite();
        setCode(result.code);
        setExpires(result.expires_at);
      }
    } catch {
      toast.error(t("invite.failed"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="space-y-3 rounded-xl bg-[var(--bg-secondary)] border border-[var(--border)] p-4 sm:p-5">
      <h3 className="text-sm font-semibold">{t("invite.title")}</h3>
      <p className="text-xs text-[var(--text-secondary)]">
        {expires ? t("invite.active", { date: new Date(expires).toLocaleString() }) : t("invite.hint")}
      </p>
      {code && <div className="flex flex-wrap items-center gap-3">
        <code className="select-all text-sm tracking-wide font-semibold">{code}</code>
        <button className="text-xs text-[var(--brand)]" onClick={async () => {
          try {
            await navigator.clipboard.writeText(code);
            toast.success(t("invite.copied"));
          } catch { toast.error(t("invite.manual")); }
        }}>{t("invite.copy")}</button>
      </div>}
      <div className="flex gap-3">
        <Button size="sm" variant="brand" disabled={busy} onClick={() => update(false)}>
          {expires ? t("invite.replace") : t("invite.generate")}
        </Button>
        {expires && <button className="text-xs text-[var(--danger)]" disabled={busy} onClick={() => update(true)}>
          {t("invite.revoke")}
        </button>}
      </div>
    </section>
  );
}
