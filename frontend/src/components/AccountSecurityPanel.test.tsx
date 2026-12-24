// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { describe, expect, it, vi } from "vitest";
import AccountSecurityPanel from "./AccountSecurityPanel";

const mocks = vi.hoisted(() => ({
  getCurrentUser: vi.fn(),
  changePassword: vi.fn(),
  setToken: vi.fn(),
  toastSuccess: vi.fn(),
  toastError: vi.fn(),
}));

vi.mock("../api/auth", () => ({
  getCurrentUser: mocks.getCurrentUser,
  registrationConfig: vi.fn().mockResolvedValue({ expires_at: null }),
  changePassword: mocks.changePassword,
}));
vi.mock("../api/client", () => ({
  api: { setToken: mocks.setToken },
}));
vi.mock("./ui/Toast", () => ({
  toast: { success: mocks.toastSuccess, error: mocks.toastError },
}));
vi.mock("react-i18next", () => ({
  useTranslation: () => ({ t: (key: string) => key }),
}));

function setInputValue(input: HTMLInputElement, value: string) {
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
  setter?.call(input, value);
  input.dispatchEvent(new Event("input", { bubbles: true }));
}

describe("AccountSecurityPanel", () => {
  it("loads current user, validates password inputs, and stores rotated token", async () => {
    vi.clearAllMocks();
    mocks.getCurrentUser.mockResolvedValue({ id: 1, username: "admin", role: "admin" });
    mocks.changePassword.mockResolvedValue({ status: "ok", access_token: "fresh-token" });

    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    const container = document.createElement("div");
    document.body.append(container);
    const root = createRoot(container);

    await act(async () => root.render(<AccountSecurityPanel />));
    expect(container.textContent).toContain("admin");

    const inputs = [...container.querySelectorAll("input")] as HTMLInputElement[];
    expect(inputs).toHaveLength(3);

    // Fill mismatched passwords -> submit button remains disabled.
    await act(async () => {
      setInputValue(inputs[0], "old-secret-123");
      setInputValue(inputs[1], "new-secret-456");
      setInputValue(inputs[2], "different-456");
    });
    const submitBtn = container.querySelector('button[type="submit"]') as HTMLButtonElement;
    expect(submitBtn.disabled).toBe(true);

    // Match confirmation -> submits and updates stored JWT.
    await act(async () => {
      setInputValue(inputs[2], "new-secret-456");
    });
    expect(submitBtn.disabled).toBe(false);

    await act(async () => {
      container.querySelector("form")!.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }));
    });

    expect(mocks.changePassword).toHaveBeenCalledWith("old-secret-123", "new-secret-456");
    expect(mocks.setToken).toHaveBeenCalledWith("fresh-token");
    expect(mocks.toastSuccess).toHaveBeenCalledWith("settingsPage.passwordChanged");
    expect(inputs.every((input) => input.value === "")).toBe(true);

    await act(async () => root.unmount());
    container.remove();
  });
});
