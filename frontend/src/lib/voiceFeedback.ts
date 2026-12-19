import type { SSEEvent } from '../api/events';

import type {VoiceQuestion, defaults} from './voiceQuestion';
export type Feedback = { sessionId?: string; routeLabel?: string; question?: VoiceQuestion; prefs?: typeof defaults; id: string; phase: string; text: string; tool: string; done: boolean; paused?: boolean; busy?: boolean };
const str = (x: unknown) => typeof x === 'string' ? x : '';

const TOOL_LABELS: Record<string, string> = {
  macos_windows: '获取窗口列表',
  macos_observe: '读取窗口内容',
  macos_capture: '截取窗口画面',
  macos_act: '操作应用窗口',
  macos_click: '点击窗口',
  macos_double_click: '双击窗口',
  macos_right_click: '右键点击',
  macos_press_element: '点击界面控件',
  macos_type: '输入文本',
  macos_click_and_type: '点击并输入',
  macos_key: '发送快捷键',
  macos_scroll: '滚动页面',
  macos_drag: '拖动窗口元素',
  macos_move: '移动鼠标',
  macos_activate: '切换应用窗口',
  macos_annotate: '添加屏幕标注',
  macos_hold_game_keys: '执行按键控制',
  macos_game_plan: '执行连续按键',
  computer_observe: '读取浏览器页面',
  computer_act: '操作浏览器页面',
};

const ACP_KIND_LABELS: Record<string, string> = {
  read: '读取文件',
  edit: '编辑文件',
  write: '写入文件',
  delete: '删除文件',
  search: '搜索内容',
  execute: '运行命令',
  think: '思考分析',
  other: '调用工具',
};

function basenameOf(raw: string): string {
  const cleaned = raw.trim().replace(/^file:\/\//i, '').replace(/^File\s+/i, '').trim();
  const parts = cleaned.split(/[\\/]/).filter(Boolean);
  return parts[parts.length - 1] || cleaned;
}

function isMediaRead(kind: string, title: string, args: Record<string, unknown> | null): boolean {
  if (kind !== 'read') return false;
  const pathArg = str(args?.Path) || str(args?.path) || str(args?.AbsolutePath) || str(args?.file_path);
  const candidate = `${title} ${pathArg}`;
  return /media_\d+\.(?:png|jpe?g|webp|gif)\b/i.test(candidate);
}

/** Normalize builtin and ACP tool call metadata into clean, human-readable HUD text. */
export function formatHudTool(rawName: string, args: Record<string, unknown> | null): { label: string; summary: string } {
  const trimmed = rawName.trim();
  const acpMatch = /^(execute|edit|read|write|search|delete|other|think):(.*)$/.exec(trimmed);
  const kind = acpMatch ? acpMatch[1] : '';
  const rawTitle = acpMatch ? acpMatch[2].trim() : trimmed;

  // Extract underlying tool name when agy wraps MCP tools as `other:Run mcp_<server>_<tool>`
  const mcpMatch = /^(?:Run\s+)?mcp_[a-zA-Z0-9-]+_(.+)$/.exec(rawTitle);
  const baseTool = mcpMatch ? mcpMatch[1].trim() : rawTitle;

  const builtinSummary = str(args?.summary).trim();
  const agySummary = (str(args?.toolSummary) || str(args?.tool_summary)).trim();
  const usableAgySummary = agySummary && !/^(?:Run\s+)?mcp_/i.test(agySummary) ? agySummary : '';

  if (isMediaRead(kind, rawTitle, args)) {
    return { label: '查看截图', summary: '正在查看窗口截图' };
  }

  const friendlyTool = TOOL_LABELS[baseTool];
  if (friendlyTool) {
    return {
      label: friendlyTool,
      summary: (builtinSummary || usableAgySummary || friendlyTool).slice(0, 160),
    };
  }

  if (kind) {
    const label = ACP_KIND_LABELS[kind] || '调用工具';
    if (builtinSummary || usableAgySummary) {
      return { label, summary: (builtinSummary || usableAgySummary).slice(0, 160) };
    }
    if (kind === 'read' || kind === 'edit' || kind === 'write' || kind === 'delete') {
      const pathArg = str(args?.Path) || str(args?.path) || str(args?.TargetFile) || str(args?.AbsolutePath) || rawTitle;
      const base = basenameOf(pathArg);
      return { label, summary: base ? `${label} ${base}`.slice(0, 160) : label };
    }
    if (kind === 'execute') {
      return { label, summary: '正在执行终端命令' };
    }
    const cleanTitle = baseTool.replace(/^Run\s+/i, '').trim();
    return { label, summary: (cleanTitle && !cleanTitle.includes('/') ? cleanTitle : label).slice(0, 160) };
  }

  const label = trimmed.slice(0, 80);
  return { label, summary: (builtinSummary || usableAgySummary || label).slice(0, 160) };
}

// Only forward display text for this accepted voice clip. No tool payloads or reasoning tokens.
export function voiceFeedback(id: string, request: string, send: (f: Feedback) => void) {
  let done = false, reply = '', tool = '', summary = '', streaming = false, afterTool = false;
  let previous = '';
  const publish = (phase: string, text = '', end = false) => {
    if (done) return;
    if (phase === '思考中' && previous === phase) return;
    previous = phase;
    done = end;
    send({ id, phase, text: text.slice(-6000), tool, done });
  };
  publish('正在发送', request);
  return ({ type, data }: Pick<SSEEvent, 'type' | 'data'>) => {
    if (done || data.replay) return;
    switch (type) {
      case 'agent_start': case 'iteration_start': case 'thinking_delta':
        publish('思考中', summary || request); break;
      case 'tool_call': {
        let args = data.arguments;
        if (typeof args === 'string') { try { args = JSON.parse(args); } catch { args = null; } }
        const parsedArgs = args && typeof args === 'object' && !Array.isArray(args) ? (args as Record<string, unknown>) : null;
        const formatted = formatHudTool(str(data.name), parsedArgs);
        tool = formatted.label.slice(0, 80);
        streaming = false;
        afterTool = true;
        summary = formatted.summary || tool;
        publish('调用工具', summary); break;
      }
      case 'tool_result': {
        streaming = false;
        afterTool = true;
        const fallback = formatHudTool(str(data.name), null).summary;
        publish('分析工具结果', summary || fallback); break;
      }
      case 'tool_confirm_request': publish('等待授权', '请在 CrabAgent 中确认本次操作'); break;
      case 'user_input_request': publish('等待回答', str(data.question) || '请在 CrabAgent 中回答'); break;
      case 'llm_retry': publish('正在重试', '等待模型重新连接'); break;
      case 'text_delta': case 'text_done':
        if (type === 'text_delta') {
          const chunk = str(data.text);
          // Only start a fresh reply segment after a tool call; never wipe an already-streamed
          // reply if a trailing delta arrives after text_done.
          reply = (((streaming || !afterTool) ? reply : '') + chunk).slice(-6000);
          afterTool = false;
        } else {
          reply = str(data.text) || reply;
          afterTool = false;
        }
        streaming = type === 'text_delta'; tool = ''; summary = '';
        publish('正在回复', reply); break;
      case 'agent_error': publish('运行出错', '请在 CrabAgent 查看错误详情', true); break;
      case 'agent_end':
        if (data.cancelled) publish('已停止', '本次执行已取消', true);
        else publish('本轮结束', reply || '请在 CrabAgent 查看执行详情', true);
        break;
      case 'send_failed': publish('未发送', str(data.text) || '请返回 CrabAgent 检查会话', true); break;
      case 'lost': publish('连接中断', '请在 CrabAgent 查看最新进展'); break;
    }
  };
}
