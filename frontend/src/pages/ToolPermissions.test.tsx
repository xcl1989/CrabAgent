// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import ToolPermissions from './ToolPermissions';

vi.mock('react-i18next', () => ({ useTranslation: () => ({ t: (key: string) => key }) }));
const tools = [{ name: 'narration_generate', description: 'Speech', default_permission: 'confirm' as const }];

it('keeps details compact and exposes denied rules even for unavailable tools', () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  act(() => root.render(<ToolPermissions tools={tools} values={{ unknown: 'deny', narration_generate: 'auto' }} />));
  expect(host.querySelector('code')).toBeNull();
  act(() => host.querySelectorAll('button')[3].click());
  expect(host.querySelector('code')?.textContent).toBe('unknown');
  expect(host.textContent).not.toContain('narration_generate');
  act(() => root.unmount());
  vi.unstubAllGlobals();
});

it('finds descriptions, displays inherited mode and changes only the selected tool', () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  const change = vi.fn();
  act(() => root.render(<ToolPermissions tools={tools} values={{}} onChange={change} />));
  const input = host.querySelector('input')!;
  act(() => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, 'SPEECH');
    input.dispatchEvent(new Event('input', { bubbles: true }));
  });
  const group = host.querySelector('[role=group]')!;
  expect(group.querySelector('[aria-pressed=true]')?.textContent).toBe('agents.permissionConfirm');
  act(() => group.querySelectorAll('button')[2].click());
  expect(change).toHaveBeenCalledWith('narration_generate', 'deny');
  act(() => root.unmount());
  vi.unstubAllGlobals();
});
