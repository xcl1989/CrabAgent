import { useState, useEffect, useCallback, useRef } from "react";
import { QrCode, RefreshCw, Trash2, Smartphone, Wand2, CheckCircle2, AlertTriangle, FolderOpen, Plus, X, Star } from "lucide-react";
import { Button } from "./ui";
import { toast } from "./ui/Toast";
import DirectoryPicker from "./DirectoryPicker";
import * as pairingApi from "../api/pairing";
import { listWorkspaces, type WorkspaceInfo } from "../api/sessions";
import type { LinkConfig, PairResponse, DeviceInfo, TailnetInfo } from "../api/pairing";

/**
 * 手机联动（roadmap: iOS F1）。
 *
 * 二维码配对 → 默认工作区 → 已配对设备。
 * 二维码里只放一次性配对码和服务器地址，不放任何密钥；配对码 10 分钟过期、只能用一次。
 */
export default function MobileLinkPanel() {
  const [config, setConfig] = useState<LinkConfig>({
    server_url: "",
    extra_urls: [],
    default_workspace: "",
    allowed_workspaces: [],
  });
  const [workspaces, setWorkspaces] = useState<WorkspaceInfo[]>([]);
  const [newWorkspaceInput, setNewWorkspaceInput] = useState("");
  const [pickerMode, setPickerMode] = useState<null | "default" | "allowed">(null);
  const [devices, setDevices] = useState<DeviceInfo[]>([]);
  const [pair, setPair] = useState<PairResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [generating, setGenerating] = useState(false);
  const [secondsLeft, setSecondsLeft] = useState(0);
  const qrRef = useRef<HTMLDivElement>(null);
  const [tailnet, setTailnet] = useState<TailnetInfo | null>(null);
  const [enabling, setEnabling] = useState(false);
  const [consent, setConsent] = useState<{ url: string; output: string } | null>(null);
  const [waiting, setWaiting] = useState(false);
  const [detecting, setDetecting] = useState(false);

  const refreshDevices = useCallback(async () => {
    try {
      setDevices(await pairingApi.listDevices());
    } catch {
      /* ignore */
    }
  }, []);

  const detectTailnet = useCallback(async (applyToField: boolean) => {
    setDetecting(true);
    try {
      const info = await pairingApi.getTailnetStatus();
      setTailnet(info);
      if (!applyToField) return;
      // Primary = Tailscale HTTPS when `tailscale serve` is on; otherwise prefer
      // direct Tailscale HTTP (`http://<dns>:5210` / `http://<ts_ip>:5210`) + LAN,
      // and NEVER advertise an unconfigured `https://<dns>` that times out on :443.
      const directTailscale = [info.http_url, info.tailscale_ip_url].filter((u): u is string => !!u);
      const primary = info.serve_configured && info.server_url
        ? info.server_url
        : (directTailscale[0] || info.lan_url);
      const candidateExtras = info.serve_configured && info.server_url
        ? [info.lan_url, ...directTailscale]
        : [info.lan_url, ...directTailscale];
      if (primary) {
        setConfig((c) => {
          const existingExtras = (c.extra_urls ?? []).filter(
            (u) => info.serve_configured || u !== info.server_url
          );
          const nextPrimary = c.server_url.trim() || primary;
          const extras = [...candidateExtras, ...existingExtras].filter(
            (u, i, a): u is string => !!u && u !== nextPrimary && a.indexOf(u) === i
          );
          return { ...c, server_url: nextPrimary, extra_urls: extras };
        });
      }
    } catch {
      setTailnet(null);
    } finally {
      setDetecting(false);
    }
  }, []);

  useEffect(() => {
    (async () => {
      try {
        const [cfg, ws] = await Promise.all([pairingApi.getLinkConfig(), listWorkspaces()]);
        setConfig({
          ...cfg,
          extra_urls: cfg.extra_urls ?? [],
          allowed_workspaces: cfg.allowed_workspaces ?? [],
        });
        setWorkspaces(ws.filter((w) => !w.hidden));
        // First visit with an empty address: detect it for them.
        if (!cfg.server_url.trim()) await detectTailnet(true);
        else await detectTailnet(false);
      } catch {
        /* ignore */
      } finally {
        setLoading(false);
      }
      refreshDevices();
    })();
  }, [refreshDevices, detectTailnet]);

  const handleEnableServe = async () => {
    setEnabling(true);
    setConsent(null);
    try {
      const r = await pairingApi.enableServe();
      if (r.status === "ok") {
        toast.success("已开启：手机在任何网络都能连到这台 Mac");
        setConfig((c) => ({ ...c, server_url: "" }));
        await detectTailnet(true);
      } else {
        setConsent({ url: r.command, output: r.output });
      }
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "开启失败");
    } finally {
      setEnabling(false);
    }
  };

  /** After the user approved in the browser, re-check without opening anything. */
  const recheckServe = async () => {
    setWaiting(true);
    try {
      const r = await pairingApi.enableServe();
      if (r.status === "ok") {
        toast.success("已开启：手机在任何网络都能连到这台 Mac");
        setConsent(null);
        setConfig((c) => ({ ...c, server_url: "" }));
        await detectTailnet(true);
      } else {
        toast.info("还没检测到授权，点「重新打开授权页」再试一次。");
      }
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "检测失败");
    } finally {
      setWaiting(false);
    }
  };

  // Countdown for the pairing code; clear the QR when it expires.
  useEffect(() => {
    if (!pair) return;
    setSecondsLeft(pair.expires_in);
    const timer = setInterval(() => {
      setSecondsLeft((s) => {
        if (s <= 1) {
          clearInterval(timer);
          setPair(null);
          return 0;
        }
        return s - 1;
      });
    }, 1000);
    return () => clearInterval(timer);
  }, [pair]);

  // Render the server-provided SVG. It is produced by `segno` on the backend
  // from a payload we build ourselves (no user-controlled markup), so inline
  // injection is safe here.
  useEffect(() => {
    if (!qrRef.current || !pair) return;
    qrRef.current.innerHTML = pair.qr_svg;
    // Older backends emit a fixed-pixel <svg> with no viewBox, which crops
    // instead of scaling. Normalise it client-side so any backend works.
    const svg = qrRef.current.querySelector("svg");
    if (svg && !svg.getAttribute("viewBox")) {
      const w = svg.getAttribute("width") || "100";
      const h = svg.getAttribute("height") || "100";
      svg.setAttribute("viewBox", `0 0 ${parseFloat(w)} ${parseFloat(h)}`);
    }
    if (svg) {
      svg.setAttribute("width", "100%");
      svg.setAttribute("height", "100%");
      svg.setAttribute("preserveAspectRatio", "xMidYMid meet");
    }
  }, [pair]);

  const handleSave = async () => {
    setSaving(true);
    try {
      const saved = await pairingApi.updateLinkConfig(config);
      setConfig({
        ...saved,
        extra_urls: saved.extra_urls ?? [],
        allowed_workspaces: saved.allowed_workspaces ?? [],
      });
      toast.success("手机联动设置已保存");
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "保存失败");
    } finally {
      setSaving(false);
    }
  };

  const addAllowedWorkspace = (rawPath: string) => {
    const trimmed = rawPath.trim();
    if (!trimmed) return;
    setConfig((c) => {
      const current = c.allowed_workspaces ?? [];
      if (current.includes(trimmed)) return c;
      return {
        ...c,
        default_workspace: c.default_workspace || trimmed,
        allowed_workspaces: [...current, trimmed],
      };
    });
  };

  const removeAllowedWorkspace = (target: string) => {
    setConfig((c) => ({
      ...c,
      allowed_workspaces: (c.allowed_workspaces ?? []).filter((w) => w !== target),
    }));
  };

  const defaultWorkspaceOptions = Array.from(
    new Set([
      ...(config.default_workspace ? [config.default_workspace] : []),
      ...(config.allowed_workspaces ?? []),
      ...workspaces.map((w) => w.workspace),
    ].filter(Boolean))
  );

  const quickAddCandidates = workspaces
    .map((w) => w.workspace)
    .filter((ws) => !(config.allowed_workspaces ?? []).includes(ws));

  const handleGenerate = async () => {
    setGenerating(true);
    try {
      // The QR carries the *saved* address. If the user (or auto-detect) typed
      // one but did not press Save, persist it first so the code is never
      // generated without a server — which would leave the phone stuck.
      if (config.server_url.trim()) {
        const saved = await pairingApi.updateLinkConfig(config);
        setConfig(saved);
      }
      setPair(await pairingApi.createPairingCode());
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "生成配对码失败");
    } finally {
      setGenerating(false);
    }
  };

  const handleRevoke = async (id: number) => {
    try {
      await pairingApi.revokeDevice(id);
      setDevices((ds) => ds.filter((d) => d.id !== id));
      toast.success("已解除配对");
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "操作失败");
    }
  };

  if (loading) {
    return (
      <div className="flex items-center justify-center py-8">
        <RefreshCw size={16} className="animate-spin text-[var(--text-tertiary)]" />
      </div>
    );
  }

  return (
    <div className="space-y-4">
      {/* 连接信息 */}
      <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-5 space-y-4">
        <div>
          <label className="block text-sm font-medium text-[var(--text-primary)] mb-1">服务器地址</label>
          <div className="flex gap-2">
            <input
              type="text"
              value={config.server_url}
              onChange={(e) => setConfig({ ...config, server_url: e.target.value })}
              placeholder="https://<Mac 名称>.<tailnet>.ts.net"
              className="flex-1 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] px-3 py-2 text-sm text-[var(--text-primary)]"
            />
            <Button variant="secondary" onClick={() => detectTailnet(true)} disabled={detecting} title="从本机 Tailscale 自动识别">
              {detecting ? <RefreshCw size={14} className="animate-spin" /> : <Wand2 size={14} />}
              自动识别
            </Button>
          </div>
          {tailnet && tailnet.installed && !tailnet.logged_in && (
            <p className="text-xs text-[var(--text-tertiary)] mt-1 flex items-center gap-1">
              <AlertTriangle size={12} /> {tailnet.hint || "Tailscale 当前不可用。"}
            </p>
          )}
          {tailnet && tailnet.installed && tailnet.logged_in && !tailnet.serve_configured && (
            <div className="mt-2 space-y-2 text-xs text-[var(--text-secondary)]">
              <div className="flex flex-wrap items-center gap-2">
                <AlertTriangle size={12} className="text-amber-500" />
                <span>{tailnet.hint}</span>
                <Button size="sm" variant="secondary" onClick={handleEnableServe} disabled={enabling}>
                  {enabling ? <RefreshCw size={12} className="animate-spin" /> : null}
                  开启
                </Button>
              </div>
              {consent && (
                <div className="rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] p-3 space-y-2">
                  <div className="text-[var(--text-primary)]">{consent.output}</div>
                  <div className="flex flex-wrap items-center gap-2">
                    <Button size="xs" variant="secondary" onClick={() => window.open(consent.url, "_blank")}>
                      重新打开授权页
                    </Button>
                    <Button size="xs" onClick={recheckServe} disabled={waiting}>
                      {waiting ? <RefreshCw size={12} className="animate-spin" /> : null}
                      我已授权，刷新状态
                    </Button>
                  </div>
                </div>
              )}
            </div>
          )}

          {/* What the phone will store. Tailscale (when its ingress is on)
              works on every network, so it wins; LAN is the no-Tailscale path. */}
          {tailnet?.serve_configured && tailnet.server_url && (
            <p className="text-xs text-[var(--text-tertiary)] mt-1 flex items-center gap-1 text-green-600">
              <CheckCircle2 size={12} /> 手机在任何网络都能连：{tailnet.dns_name}
            </p>
          )}
          {tailnet && !tailnet.installed && tailnet.lan_url && (
            <p className="text-xs text-[var(--text-tertiary)] mt-1 flex items-center gap-1">
              <AlertTriangle size={12} /> 未安装 Tailscale，使用局域网地址：手机和 Mac 需在同一 Wi-Fi（明文 HTTP）。
            </p>
          )}
          <p className="text-xs text-[var(--text-tertiary)] mt-1">
            手机只保存这一个地址。二维码会把它带给手机，扫码后无需手输。
          </p>
        </div>
        <div>
          <label className="block text-sm font-medium text-[var(--text-primary)] mb-1">默认工作区</label>
          <div className="flex gap-2">
            <select
              value={config.default_workspace}
              onChange={(e) => setConfig({ ...config, default_workspace: e.target.value })}
              className="flex-1 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] px-3 py-2 text-sm text-[var(--text-primary)]"
            >
              <option value="">请选择</option>
              {defaultWorkspaceOptions.map((ws) => (
                <option key={ws} value={ws}>
                  {ws}
                </option>
              ))}
            </select>
            <Button variant="secondary" onClick={() => setPickerMode("default")} title="浏览 Mac 目录选择默认工作区">
              <FolderOpen size={14} />
              浏览
            </Button>
          </div>
          <p className="text-xs text-[var(--text-tertiary)] mt-1">
            从手机转交的任务默认在这个工作区执行，附件会放进工作区的「来自手机」目录。
          </p>
        </div>

        {/* 允许的工作区列表 */}
        <div className="space-y-2.5 pt-1 border-t border-[var(--border)]">
          <div className="flex items-center justify-between gap-2">
            <div>
              <label className="block text-sm font-medium text-[var(--text-primary)]">允许手机访问的工作区</label>
              <p className="text-xs text-[var(--text-tertiary)] mt-0.5">
                {(config.allowed_workspaces?.length ?? 0) > 0
                  ? `已开启自定义列表：手机端仅可选择以下 ${config.allowed_workspaces.length} 个工作区（及默认工作区）。`
                  : "留空时自动提供默认工作区及近期桌面会话目录；添加任意目录后将仅允许列表中的工作区。"}
              </p>
            </div>
            {(config.allowed_workspaces?.length ?? 0) > 0 && (
              <Button
                size="xs"
                variant="secondary"
                onClick={() => setConfig((c) => ({ ...c, allowed_workspaces: [] }))}
                title="清空后恢复自动模式"
              >
                恢复自动
              </Button>
            )}
          </div>

          {(config.allowed_workspaces?.length ?? 0) > 0 && (
            <ul className="divide-y divide-[var(--border)] rounded-lg border border-[var(--border)] bg-[var(--bg-primary)]">
              {config.allowed_workspaces.map((ws) => {
                const name = ws.split("/").filter(Boolean).pop() || ws;
                const isDefault = config.default_workspace === ws;
                return (
                  <li key={ws} className="flex items-center justify-between gap-2 px-3 py-2 text-sm">
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center gap-2">
                        <span className="font-medium text-[var(--text-primary)] truncate">{name}</span>
                        {isDefault && (
                          <span className="shrink-0 rounded-full bg-teal-500/15 px-2 py-0.5 text-[11px] font-medium text-teal-600 dark:text-teal-400">
                            默认
                          </span>
                        )}
                      </div>
                      <div className="text-xs text-[var(--text-tertiary)] truncate">{ws}</div>
                    </div>
                    <div className="flex items-center gap-1 shrink-0">
                      {!isDefault && (
                        <button
                          type="button"
                          onClick={() => setConfig((c) => ({ ...c, default_workspace: ws }))}
                          className="rounded-md px-2 py-1 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--text-primary)] flex items-center gap-1"
                          title="设为默认工作区"
                        >
                          <Star size={12} /> 设为默认
                        </button>
                      )}
                      <button
                        type="button"
                        onClick={() => removeAllowedWorkspace(ws)}
                        className="rounded-md p-1 text-[var(--text-tertiary)] hover:bg-[var(--bg-secondary)] hover:text-red-500"
                        title="移除此工作区"
                      >
                        <X size={14} />
                      </button>
                    </div>
                  </li>
                );
              })}
            </ul>
          )}

          <div className="flex gap-2">
            <input
              type="text"
              value={newWorkspaceInput}
              onChange={(e) => setNewWorkspaceInput(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") {
                  e.preventDefault();
                  addAllowedWorkspace(newWorkspaceInput);
                  setNewWorkspaceInput("");
                }
              }}
              placeholder="输入目录路径（支持 ~/...）或点击右侧浏览添加"
              className="flex-1 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] px-3 py-1.5 text-sm text-[var(--text-primary)]"
            />
            <Button
              variant="secondary"
              onClick={() => {
                addAllowedWorkspace(newWorkspaceInput);
                setNewWorkspaceInput("");
              }}
              disabled={!newWorkspaceInput.trim()}
            >
              <Plus size={14} />
              添加
            </Button>
            <Button variant="secondary" onClick={() => setPickerMode("allowed")} title="从 Mac 文件夹选择">
              <FolderOpen size={14} />
              浏览目录
            </Button>
          </div>

          {quickAddCandidates.length > 0 && (
            <div className="space-y-1">
              <div className="text-xs text-[var(--text-tertiary)]">快速添加已有工作区：</div>
              <div className="flex flex-wrap gap-1.5">
                {quickAddCandidates.slice(0, 10).map((ws) => {
                  const name = ws.split("/").filter(Boolean).pop() || ws;
                  return (
                    <button
                      key={ws}
                      type="button"
                      onClick={() => addAllowedWorkspace(ws)}
                      title={ws}
                      className="inline-flex items-center gap-1 rounded-full border border-[var(--border)] bg-[var(--bg-primary)] px-2.5 py-1 text-xs text-[var(--text-secondary)] hover:border-teal-500/50 hover:text-[var(--text-primary)] transition-colors"
                    >
                      <Plus size={11} />
                      <span className="max-w-[180px] truncate">{name}</span>
                    </button>
                  );
                })}
              </div>
            </div>
          )}
        </div>

        <div className="flex justify-end">
          <Button onClick={handleSave} disabled={saving}>
            {saving ? "保存中…" : "保存"}
          </Button>
        </div>
      </div>

      <DirectoryPicker
        open={pickerMode !== null}
        onClose={() => setPickerMode(null)}
        onSelect={(path) => {
          if (pickerMode === "default") {
            setConfig((c) => ({ ...c, default_workspace: path }));
          } else if (pickerMode === "allowed") {
            addAllowedWorkspace(path);
          }
          setPickerMode(null);
        }}
      />

      {/* 配对二维码 */}
      <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-5 space-y-4">
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2 text-sm font-medium text-[var(--text-primary)]">
            <QrCode size={16} /> 配对新设备
          </div>
          <Button variant="secondary" onClick={handleGenerate} disabled={generating}>
            <RefreshCw size={14} className={generating ? "animate-spin" : ""} />
            {pair ? "重新生成" : "生成二维码"}
          </Button>
        </div>
        {pair ? (
          <div className="flex flex-col sm:flex-row items-center gap-5">
            <div
              ref={qrRef}
              className="shrink-0 rounded-lg bg-white p-2 border border-[var(--border)] aspect-square [&>svg]:block [&>svg]:w-full [&>svg]:h-full"
              style={{ width: 220 }}
            />
            <div className="space-y-1 text-sm text-[var(--text-secondary)]">
              <p>在 iPhone 上打开 CrabAgent → 设置 → 「连接桌面」，扫描此二维码。</p>
              <p>
                配对码 <code className="text-[var(--text-primary)]">{pair.code}</code>
              </p>
              <p className="text-xs text-[var(--text-tertiary)]">
                {secondsLeft > 0 ? `${Math.floor(secondsLeft / 60)} 分 ${secondsLeft % 60} 秒后过期，仅可用一次。` : "已过期，请重新生成。"}
              </p>
              {pair.server_url ? (
                <p className="text-xs text-[var(--text-tertiary)]">
                  手机会自动尝试：{pair.server_urls.map((u) => <code key={u} className="mr-1">{u}</code>)}，用能连通的那个。
                </p>
              ) : (
                <p className="text-xs text-amber-600">
                  二维码未包含地址：请先在上方填写并保存服务器地址，再重新生成。
                </p>
              )}
            </div>
          </div>
        ) : (
          <p className="text-sm text-[var(--text-tertiary)]">
            还没有配对码。点击「生成二维码」，然后用手机扫码。
          </p>
        )}
      </div>

      {/* 已配对设备 */}
      <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-5 space-y-3">
        <div className="flex items-center gap-2 text-sm font-medium text-[var(--text-primary)]">
          <Smartphone size={16} /> 已配对设备
        </div>
        {devices.length === 0 ? (
          <p className="text-sm text-[var(--text-tertiary)]">还没有已配对的设备。</p>
        ) : (
          <ul className="divide-y divide-[var(--border)]">
            {devices.map((d) => (
              <li key={d.id} className="flex items-center justify-between py-2 text-sm">
                <div>
                  <div className="text-[var(--text-primary)]">{d.name}</div>
                  <div className="text-xs text-[var(--text-tertiary)]">
                    {d.kind} · 配对于 {new Date(d.created_at).toLocaleString()}
                    {d.last_used_at && ` · 最近使用 ${new Date(d.last_used_at).toLocaleString()}`}
                  </div>
                </div>
                <Button variant="secondary" onClick={() => handleRevoke(d.id)} title="解除配对">
                  <Trash2 size={14} />
                </Button>
              </li>
            ))}
          </ul>
        )}
      </div>

      {/* 深链说明 + 跳转 */}
      <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-5 text-sm text-[var(--text-secondary)] space-y-1">
        <div className="font-medium text-[var(--text-primary)]">通知怎么打开</div>
        <p>
          在「手机推送」里把「点击通知打开」设为「原生 App」，任务完成/待审批通知就会直接打开手机上的 CrabAgent。未配对原生 App 的用户请保持「网页」。
        </p>
      </div>
    </div>
  );
}
