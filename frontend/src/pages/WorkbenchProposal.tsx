import { useState } from "react";
import { api } from "../api/client";
import type { Catalog } from "./WorkbenchLive";
export type Proposal = {
  type: "api" | "bash";
  label: string;
  url: string;
  path: string[];
  recipe: "disk" | "load" | null;
};
export type Suggestion = { proposal: Proposal; script?: string };
type Preview = {
  columns: string[];
  sample: Record<string, unknown>[];
  total: number;
};
export default function SourceProposal({
  suggestion,
  done,
  cancel,
}: {
  suggestion: Suggestion;
  done: (id: string, s: Catalog[string]) => void;
  cancel: () => void;
}) {
  const [src, set] = useState(suggestion.proposal),
    [preview, show] = useState<Preview>(),
    [fields, select] = useState<string[]>([]),
    [busy, working] = useState(false),
    [error, fail] = useState("");
  const [path, change] = useState(src.path.join("."));
  const remote = src.type === "api";
  async function run(save: boolean) {
    if (
      !window.confirm(
        save
          ? "再次读取以核对字段并保存为个人连接？保存看板后会按配置自动读取。"
          : "确认仅试读一次？\n" + (remote ? src.url : suggestion.script),
      )
    )
      return;
    working(true);
    fail("");
    try {
      const body = {
        proposal: {
          ...src,
          path: path
            .split(".")
            .map((v) => v.trim())
            .filter(Boolean),
        },
        confirmed: true,
      };
      if (save) {
        const result = await api.post<Catalog[string] & { id: string }>(
          "/workbench/connections/trial",
          { ...body, columns: fields },
        );
        done(result.id, result);
      } else {
        const result = await api.post<Preview>(
          "/workbench/connections/trial",
          body,
        );
        show(result);
        select(result.columns);
      }
    } catch (e) {
      fail(e instanceof Error ? e.message : "试读失败");
    } finally {
      working(false);
    }
  }
  return (
    <fieldset className="wb-suggest" disabled={busy}>
      <h3>补充数据源 · {src.label || "未命名"}</h3>
      <label>
        连接名称
        <input
          value={src.label}
          maxLength={80}
          placeholder="给这个数据连接起个名字"
          onChange={(e) => set({ ...src, label: e.target.value })}
        />
      </label>
      {remote ? (
        <>
          <p>
            使用公开 HTTPS
            GET，不要输入令牌、密钥或个人凭据。返回值应为对象或对象数组。
          </p>
          <label>
            接口地址
            <input
              type="url"
              value={src.url}
              placeholder="https://…"
              onChange={(e) => {
                set({ ...src, url: e.target.value });
                show(undefined);
              }}
            />
          </label>
          <label>
            记录路径
            <input
              value={path}
              placeholder="例如 data.rows，根数组留空"
              onChange={(e) => {
                change(e.target.value);
                show(undefined);
              }}
            />
          </label>
        </>
      ) : (
        <>
          <p>使用服务端 Bash 只读采集器（仅管理员）。将执行以下固定脚本：</p>
          <pre>{suggestion.script}</pre>
        </>
      )}
      {preview && (
        <>
          <p>
            读取 {preview.total} 条，展示前 3
            条。勾选要绑定的字段，样本不会发送给模型。
          </p>
          <div style={{ overflowX: "auto" }}>
            <table>
              <thead>
                <tr>
                  {preview.columns.map((k) => (
                    <th key={k}>
                      <label>
                        <input
                          type="checkbox"
                          checked={fields.includes(k)}
                          onChange={(e) =>
                            select(
                              e.target.checked
                                ? [...fields, k]
                                : fields.filter((v) => v !== k),
                            )
                          }
                        />
                        {k}
                      </label>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {preview.sample.map((r, i) => (
                  <tr key={i}>
                    {preview.columns.map((k) => (
                      <td key={k}>{String(r[k] ?? "—")}</td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      )}
      {error && (
        <p role="alert" className="wb-error">
          {error}
        </p>
      )}
      <div className="wb-tools">
        <button onClick={cancel}>取消</button>
        <button disabled={remote && !src.url.trim()} onClick={() => run(false)}>
          确认试读
        </button>
        {preview && (
          <button
            className="wb-primary"
            disabled={!fields.length}
            onClick={() => run(true)}
          >
            保存连接并生成看板
          </button>
        )}
      </div>
    </fieldset>
  );
}
