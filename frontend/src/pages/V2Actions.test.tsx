// @vitest-environment jsdom
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { beforeEach, afterEach, describe, expect, it, vi } from "vitest";
import { RecordActions, ActionHistory } from "./V2Actions";
import type { V2Doc } from "./WorkbenchV2";
const api = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn() }));
vi.mock("../api/client", () => ({ api }));
const doc: V2Doc = {
  id: "app",
  revision: 2,
  dataRevision: 3,
  source: null,
  history: [],
  rows: {},
  spec: {
    schemaVersion: 2,
    title: "测试",
    tables: [],
    pages: [],
    actions: [
      {
        id: "task",
        label: "跟进",
        kind: "task",
        table: "cars",
        titleField: "name",
        fields: [],
        dateField: "date",
      },
      {
        id: "cal",
        label: "日程",
        kind: "calendar",
        table: "cars",
        titleField: "name",
        fields: [],
        dateField: "date",
      },
      {
        id: "other",
        label: "其他",
        kind: "push",
        table: "other",
        titleField: "name",
        fields: [],
        dateField: "date",
      },
    ],
  },
};
const row = { id: "r1", values: { name: "汽车" }, archived: false };
let container: HTMLDivElement, root: Root;
const click = async (name: string) => {
  const button = Array.from(container.querySelectorAll("button")).find(
    (b) => b.textContent?.trim() === name,
  );
  if (!button) throw Error(name);
  await act(async () => {
    button.click();
  });
};
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  api.get.mockReset();
  api.post.mockReset();
  container = document.createElement("div");
  document.body.appendChild(container);
  root = createRoot(container);
});
afterEach(() => {
  act(() => root.unmount());
  container.remove();
});
describe("个人动作", () => {
  it("按表筛选，预览全部内容并明确拒绝", async () => {
    api.post.mockImplementation(async (url: string) =>
      url.endsWith("preview")
        ? {
            token: "secret-token",
            kind: "task",
            title: "标题",
            body: "正文",
            date: "2025-01-02",
            scope: "范围",
          }
        : { id: "receipt", status: "rejected" },
    );
    await act(async () =>
      root.render(<RecordActions doc={doc} row={row} tableId="cars" />),
    );
    expect(container.textContent).not.toContain("其他");
    await click("跟进");
    await click("预览动作");
    expect(api.post).toHaveBeenCalledWith(
      "/workbench/v2/apps/actions/preview",
      {
        id: "app",
        revision: 2,
        dataRevision: 3,
        actionId: "task",
        rowId: "r1",
      },
    );
    expect(container.textContent).not.toContain("secret-token");
    for (const text of ["跟进任务", "标题", "正文", "2025-01-02", "范围"])
      expect(container.textContent).toContain(text);
    await click("拒绝");
    expect(api.post).toHaveBeenLastCalledWith(
      "/workbench/v2/apps/actions/decide",
      { token: "secret-token", approve: false },
    );
    expect(container.textContent).toContain("已拒绝");
  });
  it("归档不可用，日程缺少日期不可预览", async () => {
    await act(async () =>
      root.render(
        <RecordActions
          doc={doc}
          row={{ ...row, archived: true }}
          tableId="cars"
        />,
      ),
    );
    expect(
      Array.from(container.querySelectorAll("button")).every((b) => b.disabled),
    ).toBe(true);
    await act(async () =>
      root.render(<RecordActions doc={doc} row={row} tableId="cars" />),
    );
    await click("日程");
    await click("预览动作");
    expect(container.textContent).toContain("日程必须有日期");
    expect(api.post).not.toHaveBeenCalled();
  });
  it("动作移除后仍有历史并可获取报告", async () => {
    api.get.mockImplementation(async (url: string) =>
      url.includes("/reports/")
        ? { title: "报告", body: "草稿内容" }
        : [
            {
              id: "a",
              kind: "report",
              status: "done",
              resultId: "report 1",
              at: "now",
              actionId: "removed",
              rowId: "r1",
            },
          ],
    );
    await act(async () =>
      root.render(
        <ActionHistory doc={{ ...doc, spec: { ...doc.spec, actions: [] } }} />,
      ),
    );
    await click("动作历史与管理 +");
    expect(container.textContent).toContain("removed");
    await click("查看报告草稿");
    expect(api.get).toHaveBeenCalledWith(
      "/workbench/v2/apps/app/reports/report%201",
    );
    expect(container.textContent).toContain("草稿内容");
  });
  it("确认失败不重用令牌并提示检查历史", async () => {
    api.post.mockImplementation(async (url: string) => {
      if (url.endsWith("preview"))
        return {
          token: "t",
          kind: "task",
          title: "x",
          body: "b",
          date: "",
          scope: "s",
        };
      throw Error("网络错误");
    });
    await act(async () =>
      root.render(<RecordActions doc={doc} row={row} tableId="cars" />),
    );
    await click("跟进");
    await click("预览动作");
    await click("确认执行");
    expect(container.textContent).toContain("查看动作历史");
    expect(container.textContent).not.toContain("确认执行");
  });
});
