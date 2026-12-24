import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "./index.css";
import "./pet.css";
import "./i18n";
import App from "./App";
import { ThemeProvider } from "./lib/theme";
import { Toaster } from "./components/ui/Toast";
import { AppErrorBoundary } from "./components/AppErrorBoundary";
import { api } from "./api/client";
import { bootstrapPetAuth } from "./lib/pets/bootstrapPetAuth";

function mountApp() {
  createRoot(document.getElementById("root")!).render(
    <StrictMode>
      <ThemeProvider>
        <AppErrorBoundary>
          <App />
        </AppErrorBoundary>
        <Toaster />
      </ThemeProvider>
    </StrictMode>,
  );
}

const isPetSurface = new URLSearchParams(window.location.search).get("surface") === "pet";
if (isPetSurface) {
  document.documentElement.dataset.surface = "pet";
}

let petBootstrapScheduled = false;

async function initializeApp() {
  petBootstrapScheduled = false;
  if (isPetSurface && window.electronAPI?.getPetAuthToken) {
    try {
      await bootstrapPetAuth(api, window.electronAPI.getPetAuthToken);
    } catch {
      // Wait transparently without mounting API consumers or clearing the main window session.
      if (!petBootstrapScheduled) {
        petBootstrapScheduled = true;
        const retry = () => {
          window.removeEventListener("storage", onStorage);
          window.clearTimeout(timer);
          void initializeApp();
        };
        const onStorage = (event: StorageEvent) => {
          if (event.key === "crab_token" && api.getToken()) retry();
        };
        const timer = window.setTimeout(retry, 1000);
        window.addEventListener("storage", onStorage);
      }
      return;
    }
  }
  mountApp();
}

void initializeApp();
