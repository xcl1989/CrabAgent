import { useEffect, useState } from "react";
import type { V2Doc } from "./WorkbenchV2";
import { V2Live, type V2LiveGoal } from "./WorkbenchLive";
import { WorkbenchV2Records } from "./WorkbenchV2Records";
import "./v2-runtime.css";
import { ActionHistory } from "./V2Actions";

type Props = {
  doc: V2Doc;
  save: (
    table: string,
    id: string,
    values: Record<string, string>,
    archived: boolean,
  ) => Promise<void>;
  connect: () => void;
};

/** Render an app definition without changing its specification or its source snapshot. */
export function V2Runtime({ doc, save, connect }: Props) {
  const [pageId, setPageId] = useState(() => doc.spec.pages[0]?.id ?? "");
  const [filter, setFilter] = useState("");
  const [notice, setNotice] = useState("");
  useEffect(() => {
    if (!doc.spec.pages.some((page) => page.id === pageId))
      setPageId(doc.spec.pages[0]?.id ?? "");
  }, [doc.spec.pages, pageId]);
  const page =
    doc.spec.pages.find((item) => item.id === pageId) ?? doc.spec.pages[0];
  const liveBlocks =
    page?.blocks.filter(
      (block) => block.kind === "live" && block.index !== null,
    ) ?? [];
  const indices = liveBlocks.flatMap((block) =>
    block.index === null ? [] : [block.index],
  );
  const goals: V2LiveGoal[] = (page?.blocks ?? []).flatMap((block) => {
    if (block.kind !== "goal" || block.target === null) return [];
    const live = liveBlocks.find((item) => item.id === block.ref);
    return live && live.index !== null
      ? [
          {
            id: block.id,
            label: block.label,
            index: live.index,
            target: block.target,
            text: block.text,
          },
        ]
      : [];
  });
  const select = (value: string) => {
    setFilter(value);
    if (!value) {
      setNotice("");
      return;
    }
    const target = page?.blocks.some((block) => block.kind === "records")
      ? page
      : doc.spec.pages.find((item) =>
          item.blocks.some((block) => block.kind === "records"),
        );
    if (target) {
      setPageId(target.id);
      setNotice("");
    } else setNotice("此应用尚未配置记录明细，无法按所选值查看明细。");
  };
  let liveRendered = false;
  return (
    <main className="v2r">
      {doc.spec.pages.length > 0 && (
        <nav className="v2r-nav" aria-label="应用页面">
          {doc.spec.pages.map((item) => (
            <button
              type="button"
              key={item.id}
              className={item.id === page?.id ? "is-active" : ""}
              aria-current={item.id === page?.id ? "page" : undefined}
              onClick={() => {
                setPageId(item.id);
                setNotice("");
              }}
            >
              {item.label}
            </button>
          ))}
        </nav>
      )}
      <ActionHistory key={doc.id} doc={doc} />
      {notice && (
        <p className="v2r-notice" role="status">
          {notice}
        </p>
      )}
      {!page ? (
        <div className="v2r-empty">此应用还没有页面。</div>
      ) : (
        <section className="v2r-page" aria-label={page.label}>
          {page.blocks.length === 0 && (
            <div className="v2r-empty">此页面暂无内容。</div>
          )}
          {page.blocks.map((block) => {
            if (block.kind === "goal") return null;
            if (block.kind === "live") {
              if (liveRendered) return null;
              liveRendered = true;
              return doc.source ? (
                <div className="v2r-live" key={block.id}>
                  <V2Live
                    appId={doc.source.id}
                    revision={doc.source.revision}
                    indices={indices}
                    goals={goals}
                    onSelect={select}
                  />
                </div>
              ) : (
                <div className="v2r-empty" key={block.id}>
                  <p>尚未连接数据源，无法显示实时数据和目标进度。</p>
                  <button
                    type="button"
                    className="v2r-connect"
                    onClick={connect}
                  >
                    连接数据源
                  </button>
                </div>
              );
            }
            if (block.kind === "records") {
              const table = doc.spec.tables.find(
                (item) => item.id === block.ref,
              );
              return table ? (
                <WorkbenchV2Records
                  key={block.id}
                  doc={doc}
                  table={table}
                  rows={doc.rows[table.id] ?? []}
                  filter={filter}
                  onSelect={select}
                  onSave={(id, values, archived) =>
                    save(table.id, id, values, archived)
                  }
                />
              ) : (
                <div className="v2r-empty" key={block.id}>
                  记录表不可用。
                </div>
              );
            }
            if (block.kind === "note")
              return (
                <article className="v2r-note" key={block.id}>
                  <h3>{block.label}</h3>
                  <p>{block.text}</p>
                </article>
              );
            if (block.kind === "filter")
              return (
                <label className="v2r-filter" key={block.id}>
                  <span>{block.label}</span>
                  <input
                    value={filter}
                    onChange={(event) => {
                      setFilter(event.target.value);
                      setNotice("");
                    }}
                    placeholder="输入筛选内容"
                  />
                  {filter && (
                    <button
                      type="button"
                      onClick={() => {
                        setFilter("");
                        setNotice("");
                      }}
                    >
                      清除
                    </button>
                  )}
                </label>
              );
            if (block.kind === "jump") {
              const destination = doc.spec.pages.find(
                (item) => item.id === block.ref,
              );
              return (
                <button
                  className="v2r-jump"
                  key={block.id}
                  type="button"
                  disabled={!destination}
                  onClick={() => {
                    setPageId(block.ref);
                    setNotice("");
                  }}
                >
                  <span>{block.label}</span>
                  <span aria-hidden="true">↗</span>
                </button>
              );
            }
            return null;
          })}
        </section>
      )}
    </main>
  );
}
