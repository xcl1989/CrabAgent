import type { AcpModelCatalogue } from "../api/agents";

/** Never send a provider model or an unavailable override to an ACP runtime. */
export function resolveAcpModel(catalogue: AcpModelCatalogue | null, preferred?: string): string {
  if (!catalogue?.available) return "";
  return [preferred, catalogue.default_model]
    .find((id) => id && catalogue.models.some((model) => model.id === id)) ?? "";
}
