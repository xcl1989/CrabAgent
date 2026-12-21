import { lazy, Suspense, useEffect, useState } from "react";
import { isMobileHash } from "./lib/routes";
export type { PageId } from "./lib/routes";

const DesktopApp = lazy(() => import("./DesktopApp"));
const MobileConsole = lazy(() => import("./pages/mobile/MobileConsole").then(m => ({ default: m.MobileConsole })));
const DesktopPet = lazy(() => import("./components/DesktopPet").then(m => ({ default: m.DesktopPet })));

export default function App() {
  const [isMobileRoute, setIsMobileRoute] = useState(() => isMobileHash(window.location.hash));
  useEffect(() => {
    const onHash = () => setIsMobileRoute(isMobileHash(window.location.hash));
    window.addEventListener("hashchange", onHash);
    return () => window.removeEventListener("hashchange", onHash);
  }, []);

  const Surface = isMobileRoute ? MobileConsole
    : new URLSearchParams(window.location.search).get("surface") === "pet" ? DesktopPet : DesktopApp;
  return (
    <Suspense fallback={<div role="status" className="grid h-dvh place-items-center animate-pulse">🦀</div>}>
      <Surface />
    </Suspense>
  );
}
