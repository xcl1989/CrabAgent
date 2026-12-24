import { api } from "./client";

export interface TokenResponse {
  access_token: string;
}

export interface UserResponse {
  id: number;
  username: string;
  role: string;
}

export interface ChangePasswordResponse {
  status: string;
  access_token: string;
  token_type?: string;
}

export async function login(username: string, password: string): Promise<TokenResponse> {
  return api.post<TokenResponse>("/auth/login", { username, password });
}

export async function register(username: string, password: string, invite_code: string): Promise<UserResponse> {
  return api.post<UserResponse>("/auth/register", { username, password, invite_code });
}

export async function getCurrentUser(): Promise<UserResponse> {
  return api.get<UserResponse>("/auth/me");
}

export async function changePassword(
  currentPassword: string,
  newPassword: string,
): Promise<ChangePasswordResponse> {
  return api.post<ChangePasswordResponse>("/auth/change-password", {
    current_password: currentPassword,
    new_password: newPassword,
  });
}

export const registrationConfig = () => api.get<{ expires_at: string | null }>("/auth/config");
export const issueInvite = () => api.post<{ code: string; expires_at: string }>("/auth/invite", {});
export const revokeInvite = () => api.del("/auth/invite");
