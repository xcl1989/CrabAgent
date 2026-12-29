import { lazy, useState, useEffect } from "react";
import { api } from "../api/client";
import type { WorkbenchApp } from "./WorkbenchPage";

const WorkbenchPage = lazy(() => import("./WorkbenchPage"));
const currentId = () =>
  location.hash.split(/[?#]/)[1]?.split("/").slice(2).join("/") ?? "";

export default function WorkbenchHost({
  onAsk,
}: {
  onAsk: (text: string) => void;
}) {
  const [apps, setApps] = useState<WorkbenchApp[] | null>(null);
  const [hasPersonal, setHasPersonal] = useState(false);
  const [home, setHome] = useState("");
  const [id, setId] = useState(currentId);
  const [epoch, refresh] = useState(0);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    const sync = () => setId(currentId());
    window.addEventListener("hashchange", sync);
    return () => window.removeEventListener("hashchange", sync);
  }, []);
  useEffect(() => {
    const request = new AbortController();
    setFailed(false);
    Promise.all([
      api.get<WorkbenchApp[]>("/workbench", undefined, request.signal),
      api.get<{ order: string[]; home: string }>(
        "/workbench/preferences",
        undefined,
        request.signal,
      ),
      api
        .get<{ id: string }[]>("/workbench/v2/apps", undefined, request.signal)
        .catch(() => []),
    ])
      .then(([rows, prefs, personal]) => {
        if (request.signal.aborted) return;
        setHasPersonal(personal.length > 0);
        const ranks = new Map(prefs.order.map((k, i) => [k, i]));
        rows.sort(
          (a, b) =>
            (ranks.get(a.id) ?? Infinity) - (ranks.get(b.id) ?? Infinity),
        );
        setHome(rows.some((a) => a.id === prefs.home) ? prefs.home : "");
        if (!Array.isArray(rows)) throw Error("Invalid response");
        if (!request.signal.aborted) setApps(rows);
      })
      .catch(() => {
        if (!request.signal.aborted) setFailed(true);
      });
    return () => request.abort();
  }, [epoch]);
  const reload = () => refresh((n) => n + 1);
  const resolvedId =
    [id, home, sessionStorage.getItem("wb-last")].find((k) =>
      apps?.some((a) => a.id === k),
    ) ||
    apps?.[0]?.id ||
    "";
  useEffect(() => {
    if (resolvedId) sessionStorage.setItem("wb-last", resolvedId);
  }, [resolvedId]);
  if (failed)
    return (
      <div role="alert" className="p-8">
        工作台暂不可用，请检查后端版本或网络。{" "}
        <button className="underline" onClick={reload}>
          重试
        </button>
      </div>
    );
  if (!apps)
    return (
      <main className="wb-page" aria-busy="true" aria-label="正在载入工作台">
        <div className="wb-shell">
          <div className="wb-loading-banner" role="status">
            <span className="wb-spinner" aria-hidden />
            <span>正在载入智能工作台…</span>
          </div>
          <div className="wb-skel-tabs">
            <span className="wb-skel wb-skel-pill" />
            <span className="wb-skel wb-skel-pill" />
            <span className="wb-skel wb-skel-pill" />
          </div>
          <div className="wb-split">
            <div className="wb-blocks">
              <div className="wb-card wb-skel-card w-third">
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-num" />
              </div>
              <div className="wb-card wb-skel-card w-third">
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-num" />
              </div>
              <div className="wb-card wb-skel-card w-third">
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-num" />
              </div>
              <div className="wb-card wb-skel-card w-full">
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-block" />
              </div>
            </div>
            <div className="wb-card wb-skel-card">
              <div className="wb-skel wb-skel-line short" />
              <div className="wb-skel wb-skel-block" />
            </div>
          </div>
        </div>
      </main>
    );

  return (
    <WorkbenchPage
      personalId={
        /^personal\/[a-f0-9]{32}$/.test(id)
          ? id.slice(9)
          : id === "personal" || (!id && !home && hasPersonal)
            ? ""
            : undefined
      }
      apps={apps}
      home={home}
      activeId={resolvedId}
      onRefresh={reload}
      onSelect={(next) => {
        location.hash = next ? `#/apps/${next}` : "#/apps";
        setId(next);
      }}
      onAsk={onAsk}
    />
  );
}
