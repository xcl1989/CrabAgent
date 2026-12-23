import { useTheme, type Theme } from "./theme";

export interface ThemeColors {
  brand: string;
  brandHover: string;
  brandActive: string;
  accent: string;
  accentHover: string;
  accent2: string;
  accent2Hover: string;
  success: string;
  warning: string;
  danger: string;
  dangerHover: string;
  bgPrimary: string;
  bgSecondary: string;
  bgTertiary: string;
  bgElevated: string;
  border: string;
  borderStrong: string;
  textPrimary: string;
  textSecondary: string;
  textTertiary: string;
  agentResearcher: string;
  agentAnalyst: string;
  agentCoder: string;
  agentWriter: string;
}

const DARK: ThemeColors = {
  brand: "#3aafa3",
  brandHover: "#49c2b5",
  brandActive: "#2d9288",
  accent: "#60a5fa",
  accentHover: "#7cb8fc",
  accent2: "#a78bfa",
  accent2Hover: "#bda6fc",
  success: "#52b788",
  warning: "#e2a94b",
  danger: "#e66a6a",
  dangerHover: "#f08080",
  bgPrimary: "#141413",
  bgSecondary: "#1a1918",
  bgTertiary: "#21201e",
  bgElevated: "#292825",
  border: "#2b2926",
  borderStrong: "#3b3834",
  textPrimary: "#f2f0ec",
  textSecondary: "#9c9890",
  textTertiary: "#a09b92",
  agentResearcher: "#6ba0d8",
  agentAnalyst: "#a78bfa",
  agentCoder: "#52b788",
  agentWriter: "#e5a93c",
};

const LIGHT: ThemeColors = {
  brand: "#2b9489",
  brandHover: "#36ab9f",
  brandActive: "#217a71",
  accent: "#2563eb",
  accentHover: "#3b82f6",
  accent2: "#7c5cbf",
  accent2Hover: "#9172d4",
  success: "#3d8b5f",
  warning: "#c28524",
  danger: "#c94f4d",
  dangerHover: "#d86563",
  bgPrimary: "#faf9f7",
  bgSecondary: "#f3f2ee",
  bgTertiary: "#eae8e2",
  bgElevated: "#ffffff",
  border: "#e5e2da",
  borderStrong: "#d1cdc3",
  textPrimary: "#1c1b19",
  textSecondary: "#68655e",
  textTertiary: "#706c64",
  agentResearcher: "#3b78b5",
  agentAnalyst: "#7c5cbf",
  agentCoder: "#3d8b5f",
  agentWriter: "#c97a16",
};

export function getThemeColors(theme: Theme): ThemeColors {
  return theme === "light" ? LIGHT : DARK;
}

export function useThemeColors(): ThemeColors {
  const { theme, colors } = useTheme();
  const defaults = getThemeColors(theme);
  if (!colors) return defaults;
  const result = { ...defaults };
  for (const key of Object.keys(result) as (keyof ThemeColors)[]) {
    const token = key.replace(/[A-Z]/g, letter => `-${letter.toLowerCase()}`).replace("accent2", "accent-2");
    if (token in colors) result[key] = colors[token as keyof typeof colors];
  }
  return result;
}

export function agentColor(name: string, colors: ThemeColors): string {
  switch (name) {
    case "researcher":
      return colors.agentResearcher;
    case "analyst":
      return colors.agentAnalyst;
    case "coder":
      return colors.agentCoder;
    case "writer":
      return colors.agentWriter;
    default:
      return colors.textTertiary;
  }
}
