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

  const isPet = !isMobileRoute && new URLSearchParams(window.location.search).get("surface") === "pet";
  const Surface = isMobileRoute ? MobileConsole : isPet ? DesktopPet : DesktopApp;
  return (
    <Suspense fallback={isPet ? null : <div role="status" className="grid h-dvh place-items-center animate-pulse">🦀</div>}>
      <Surface />
    </Suspense>
  );
}
