import { useEffect, useRef, useCallback, useState } from "react";
import { connectSSE, SSEEvent } from "../api/events";
import { createStreamEventBatcher } from "../lib/streamEventBatcher";
import { computerFeedback } from '../lib/computerFeedback';

const HEARTBEAT_TIMEOUT = 40000; // Reconnect if no event in 40s
const RECONNECT_DELAY = 2000;
const ERROR_DISCONNECT_DEBOUNCE = 1500;

export function useSSE(
  sessionId: string | null,
  onEvent: (event: SSEEvent) => void,
  onReconnect?: () => void,
) {
  const esRef = useRef<EventSource | null>(null);
  const [connected, setConnected] = useState(false);
  const onEventRef = useRef(onEvent);
  const onReconnectRef = useRef(onReconnect);
  const activeSessionRef = useRef(sessionId);
  const heartbeatRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const reconnectRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const errorDebounceRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const hadConnectedOnceRef = useRef(false);
  const wasDisconnectedRef = useRef(false);
  onEventRef.current = onEvent;
  onReconnectRef.current = onReconnect;
  activeSessionRef.current = sessionId;

  const batchRef = useRef<ReturnType<typeof createStreamEventBatcher> | null>(null);

  const disconnect = useCallback(() => {
    batchRef.current?.clear();
    batchRef.current = null;
    if (errorDebounceRef.current) {
      clearTimeout(errorDebounceRef.current);
      errorDebounceRef.current = null;
    }
    if (reconnectRef.current) {
      clearTimeout(reconnectRef.current);
      reconnectRef.current = null;
    }
    if (heartbeatRef.current) {
      clearTimeout(heartbeatRef.current);
      heartbeatRef.current = null;
    }
    if (esRef.current) {
      esRef.current.close();
      esRef.current = null;
      setConnected(false);
    }
  }, []);

  const connect = useCallback(() => {
    disconnect();
    if (!sessionId) return;

    const connectedSessionId = sessionId;
    const send = window.electronAPI?.computerFeedback;
    const hud = send && computerFeedback(connectedSessionId, send);
    const batch = createStreamEventBatcher((event) => {
      if (activeSessionRef.current === connectedSessionId && batchRef.current === batch) {
        onEventRef.current(event);
        hud?.push(event);
      }
    });
    const clear = batch.clear;
    batch.clear = () => { clear(); hud?.close(); };
    batchRef.current = batch;
    const es = connectSSE(
      connectedSessionId,
      (event: SSEEvent) => {
        // EventSource can deliver queued events after a session switch. Ignore the
        // stale connection before it mutates the newly selected session UI.
        if (activeSessionRef.current !== connectedSessionId || esRef.current !== es) return;
        if (errorDebounceRef.current) {
          clearTimeout(errorDebounceRef.current);
          errorDebounceRef.current = null;
        }
        // Reset heartbeat on every event (including keepalive)
        if (heartbeatRef.current) clearTimeout(heartbeatRef.current);
        heartbeatRef.current = setTimeout(() => {
          // No event received within timeout → reconnect
          wasDisconnectedRef.current = true;
          disconnect();
          reconnectRef.current = setTimeout(connect, RECONNECT_DELAY);
        }, HEARTBEAT_TIMEOUT);

        if (event.type === "message_created" && event.data?.connected) {
          const needsCatchUp = hadConnectedOnceRef.current && wasDisconnectedRef.current;
          hadConnectedOnceRef.current = true;
          wasDisconnectedRef.current = false;
          setConnected(true);
          if (needsCatchUp) {
            onReconnectRef.current?.();
          }
        } else if (event.type === "keepalive") {
          return; // Don't pass keepalive to handler
        }
        batch.push(event);
      },
      () => {
        if (activeSessionRef.current !== connectedSessionId || esRef.current !== es) return;
        wasDisconnectedRef.current = true;
        if (!errorDebounceRef.current) {
          hud?.close();
          errorDebounceRef.current = setTimeout(() => {
            errorDebounceRef.current = null;
            if (activeSessionRef.current === connectedSessionId && esRef.current === es) {
              setConnected(false);
            }
          }, ERROR_DISCONNECT_DEBOUNCE);
        }
      },
    );

    esRef.current = es;
  }, [sessionId, disconnect]);

  useEffect(() => {
    hadConnectedOnceRef.current = false;
    wasDisconnectedRef.current = false;
    connect();
    return disconnect;
  }, [connect, disconnect]);

  return { connected, disconnect };
}
