// @vitest-environment jsdom
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import WorkbenchV2, { type V2Doc } from "./WorkbenchV2";

const mocks = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn() }));
vi.mock("../api/client", () => ({ api: { get: mocks.get, post: mocks.post } }));
vi.mock("./WorkbenchLive", () => ({
  V2Live: ({ onSelect }: { onSelect: (value: string) => void }) => (
    <button onClick={() => onSelect("北京")}>选择北京</button>
  ),
}));

const base = "/workbench/v2/apps";
const block = (
  id: string,
  kind: "records" | "filter" | "live",
  ref = "",
  index: number | null = null,
) => ({ id, label: id, kind, ref, index, target: null, text: "" });
const doc: V2Doc = {
  id: "app1",
  revision: 3,
  dataRevision: 7,
  source: { id: "live1", revision: 2 },
  spec: {
    schemaVersion: 2,
    title: "车辆管理",
    tables: [
      {
        id: "cars",
        label: "车辆",
        fields: [{ id: "name", label: "名称", type: "text", required: true }],
      },
    ],
    pages: [
      { id: "overview", label: "总览", blocks: [block("live", "live", "", 0)] },
      {
        id: "records",
        label: "明细",
        blocks: [block("筛选", "filter"), block("records", "records", "cars")],
      },
    ],
  },
  rows: {
    cars: [
      { id: "a", values: { name: "北京车辆" }, archived: false },
      { id: "b", values: { name: "上海车辆" }, archived: false },
    ],
  },
  history: [{ revision: 2, title: "旧版本" }],
};
const preview = {
  spec: doc.spec,
  changes: ["添加记录表"],
  warnings: [],
  token: "preview-token",
};
let container: HTMLDivElement;
let root: Root;
const button = (text: string) => {
  const found = [...container.querySelectorAll("button")].find(
    (x) => x.textContent?.trim() === text,
  );
  if (!found) throw new Error(`Button not found: ${text}`);
  return found;
};
async function click(text: string) {
  await act(async () => {
    button(text).click();
  });
}
async function input(
  element: HTMLInputElement | HTMLTextAreaElement,
  value: string,
) {
  const proto =
    element instanceof HTMLTextAreaElement
      ? HTMLTextAreaElement.prototype
      : HTMLInputElement.prototype;
  await act(async () => {
    Object.getOwnPropertyDescriptor(proto, "value")!.set!.call(element, value);
    element.dispatchEvent(new Event("input", { bubbles: true }));
  });
}
async function openApp() {
  await click("车车辆管理");
}
async function generate() {
  await input(container.querySelector("#wv2-question")!, "创建车辆应用");
  await click("生成预览");
}

describe("Workbench V2 studio and runtime", () => {
  beforeEach(async () => {
    (
      globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }
    ).IS_REACT_ACT_ENVIRONMENT = true;
    const store = new Map<string, string>();
    vi.stubGlobal("localStorage", {
      getItem: (key: string) => store.get(key) ?? null,
      setItem: (key: string, value: string) => store.set(key, value),
    });
    mocks.get.mockReset();
    mocks.post.mockReset();
    mocks.get.mockImplementation(async (url: string) =>
      url === base ? [{ id: doc.id, title: doc.spec.title }] : doc,
    );
    mocks.post.mockImplementation(async (url: string) =>
      url.endsWith("/preview") ? preview : doc,
    );
    container = document.createElement("div");
    document.body.append(container);
    root = createRoot(container);
    await act(async () =>
      root.render(
        <WorkbenchV2 apps={[]} onExit={vi.fn()} onConnect={vi.fn()} />,
      ),
    );
  });
  afterEach(async () => {
    await act(async () => root.unmount());
    container.remove();
  });

  it("opens the first app directly and keeps only one runtime title", async () => {
    expect(mocks.get).toHaveBeenCalledWith(`${base}/app1`);
    expect(container.querySelectorAll("h1")).toHaveLength(1);
    expect(container.querySelector("h1")?.textContent).toBe("车辆管理");
    expect(container.querySelector("#wv2-question")).toBeNull();
    expect(container.querySelector(".v2r-page-title")).toBeNull();
  });

  it("shows creation when there are no apps", async () => {
    mocks.get.mockResolvedValue([]);
    await act(async () =>
      root.render(
        <WorkbenchV2
          apps={[]}
          initialId="missing"
          onExit={vi.fn()}
          onConnect={vi.fn()}
        />,
      ),
    );
    expect(container.querySelector("#wv2-question")).not.toBeNull();
    expect(container.querySelector('[aria-label="应用页面"]')).toBeNull();
  });

  it("remembers the collapsed sidebar across remounts", async () => {
    await act(async () => {
      (
        container.querySelector('[aria-label="收起侧栏"]') as HTMLButtonElement
      ).click();
    });
    expect(container.querySelector("aside")?.hidden).toBe(true);
    await act(async () => root.unmount());
    root = createRoot(container);
    await act(async () =>
      root.render(
        <WorkbenchV2 apps={[]} onExit={vi.fn()} onConnect={vi.fn()} />,
      ),
    );
    expect(container.querySelector("aside")?.hidden).toBe(true);
    await act(async () => {
      (
        container.querySelector('[aria-label="展开侧栏"]') as HTMLButtonElement
      ).click();
    });
    expect(container.querySelector("aside")?.hidden).toBe(false);
  });

  it("prefers initialId over the recent app and remembers selection", async () => {
    localStorage.setItem("workbench-v2-recent", "app1");
    const other = {
      ...doc,
      id: "app2",
      spec: { ...doc.spec, title: "另一应用" },
    };
    mocks.get.mockImplementation(async (url: string) =>
      url === base
        ? [
            { id: "app1", title: "车辆管理" },
            { id: "app2", title: "另一应用" },
          ]
        : url.endsWith("/app2")
          ? other
          : doc,
    );
    await act(async () =>
      root.render(
        <WorkbenchV2
          apps={[]}
          initialId="app2"
          onExit={vi.fn()}
          onConnect={vi.fn()}
        />,
      ),
    );
    expect(container.querySelector("h1")?.textContent).toBe("另一应用");
    await click("车车辆管理");
    expect(container.querySelector("h1")?.textContent).toBe("车辆管理");
    expect(localStorage.getItem("workbench-v2-recent")).toBe("app1");
  });

  it("confirms a preview with its token and enters the saved runtime", async () => {
    await click("创建新应用");
    await generate();
    expect(mocks.post).toHaveBeenCalledWith(`${base}/preview`, {
      id: "",
      revision: 0,
      dataRevision: 0,
      source: null,
      question: "创建车辆应用",
    });
    expect(
      container.querySelector('[aria-label="变更预览"]')?.textContent,
    ).toContain("添加记录表");
    await click("确认保存并运行");
    expect(mocks.post).toHaveBeenCalledWith(`${base}/apply`, {
      token: "preview-token",
    });
    expect(container.querySelector(".wv2-runhead h1")?.textContent).toBe(
      "车辆管理",
    );
    expect(container.querySelector('[aria-label="应用页面"]')).not.toBeNull();
  });

  it("cancels a preview without applying it", async () => {
    await click("创建新应用");
    await generate();
    await click("取消");
    expect(container.querySelector('[aria-label="变更预览"]')).toBeNull();
    expect(mocks.post.mock.calls.some(([url]) => url.endsWith("/apply"))).toBe(
      false,
    );
  });

  it("previews history against current revisions without immediately applying", async () => {
    await openApp();
    await click("编辑应用");
    await click("历史");
    await click("预览恢复");
    expect(mocks.post).toHaveBeenCalledWith(`${base}/preview`, {
      id: "app1",
      revision: 3,
      dataRevision: 7,
      source: doc.source,
      restore: 2,
    });
    expect(container.querySelector('[aria-label="变更预览"]')).not.toBeNull();
    expect(mocks.post.mock.calls.some(([url]) => url.endsWith("/apply"))).toBe(
      false,
    );
  });

  it("keeps a conflicting preview visible and shows the server error", async () => {
    await click("创建新应用");
    await generate();
    mocks.post.mockRejectedValueOnce(new Error("版本冲突，请刷新"));
    await click("确认保存并运行");
    expect(container.querySelector('[role="alert"]')?.textContent).toContain(
      "版本冲突",
    );
    expect(container.querySelector('[aria-label="变更预览"]')).not.toBeNull();
    expect(container.textContent).not.toContain("YOUR WORKSPACE / 运行中");
  });

  it("saves a new record with current revisions and displays the returned row", async () => {
    const updated = {
      ...doc,
      dataRevision: 8,
      rows: {
        cars: [
          ...doc.rows.cars,
          { id: "c", values: { name: "广州车辆" }, archived: false },
        ],
      },
    };
    mocks.post.mockResolvedValueOnce(updated);
    await openApp();
    await click("明细");
    await click("新建记录");
    await input(container.querySelector('[role="dialog"] input')!, "广州车辆");
    await click("保存记录");
    expect(mocks.post).toHaveBeenCalledWith(`${base}/row`, {
      id: "app1",
      revision: 3,
      dataRevision: 7,
      table: "cars",
      rowId: "",
      values: { name: "广州车辆" },
      archived: false,
    });
    expect(container.querySelector('[role="dialog"]')).toBeNull();
    expect(
      container.querySelector('[aria-label="查看 广州车辆"]'),
    ).not.toBeNull();
    expect(container.textContent).not.toContain("数据版本 8");
  });

  it("links a live selection to the records page and clears the filter", async () => {
    await openApp();
    await click("选择北京");
    expect(
      container.querySelector('[aria-label="查看 北京车辆"]'),
    ).not.toBeNull();
    expect(container.querySelector('[aria-label="查看 上海车辆"]')).toBeNull();
    await act(async () => {
      (
        container.querySelector(
          '[aria-label="清除关联筛选"]',
        ) as HTMLButtonElement
      ).click();
    });
    expect(
      container.querySelector('[aria-label="查看 上海车辆"]'),
    ).not.toBeNull();
  });
});
