import { useEffect, useRef, useState } from "react";
import {
  authorizeDelivery,
  BackgroundGroup,
  BackgroundTask,
  cancelBackgroundGroup,
  cancelBackgroundTask,
  cancelSemanticSummary,
  deleteSemanticSummary,
  DeliveryCard,
  getBackgroundGroup,
  getBackgroundTask,
  getSemanticSummary,
  getSummaryProvider,
  listBackgroundGroups,
  listBackgroundTasks,
  listDeliveries,
  revokeDelivery,
  SemanticSummary,
  startSemanticSummary,
  SummaryProvider,
} from "../api/backgroundTasks";

export function useBackgroundTasks(sessionId?: string | null, activeBranch?: string) {
  const [deliveries, setDeliveries] = useState<DeliveryCard[]>([]);
  const [tasks, setTasks] = useState<BackgroundTask[]>([]);
  const [groups, setGroups] = useState<BackgroundGroup[]>([]);
  const [groupDetail, setGroupDetail] = useState<BackgroundGroup | null>(null);
  const [detail, setDetail] = useState<BackgroundTask | null>(null);
  const [semantic, setSemantic] = useState<SemanticSummary | null>(null);
  const [provider, setProvider] = useState<SummaryProvider | null>(null);
  const [deleteOpen, setDeleteOpen] = useState(false);
  const [consentOpen, setConsentOpen] = useState(false);
  const [consent, setConsent] = useState(false);
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [deliveryNotice, setDeliveryNotice] = useState("");
  const [busy, setBusy] = useState(false);

  const branch = useRef("");
  const generation = useRef(0);
  const requestSequence = useRef(0);

  useEffect(() => {
    let alive = true;
    generation.current++;
    branch.current = "";
    setDeliveries([]);
    setTasks([]);
    setGroups([]);
    setGroupDetail(null);
    setDetail(null);
    setSemantic(null);
    setDeleteOpen(false);
    setConsentOpen(false);
    setPassword("");
    setConsent(false);
    setError("");
    setDeliveryNotice("");
    setBusy(false);

    if (!sessionId) {
      return () => {
        alive = false;
        generation.current++;
      };
    }

    const refresh = async (fromTimer = false) => {
      if (fromTimer && document.visibilityState === "hidden") return;
      const sequence = ++requestSequence.current;
      try {
        const [data, groupData, inbox] = await Promise.all([
          listBackgroundTasks(sessionId),
          listBackgroundGroups(sessionId),
          listDeliveries(sessionId),
        ]);
        if (!alive || sequence !== requestSequence.current) return;
        if (
          inbox.branch !== data.branch ||
          groupData.branch !== data.branch ||
          (activeBranch && data.branch !== activeBranch)
        ) {
          branch.current = "";
          generation.current++;
          setDeliveries([]);
          setTasks([]);
          setGroups([]);
          setGroupDetail(null);
          setDetail(null);
          setSemantic(null);
          setDeleteOpen(false);
          setConsentOpen(false);
          setPassword("");
          setConsent(false);
          setBusy(false);
          setError("活动分支已变更，正在等待同步。");
          return;
        }
        if (branch.current !== data.branch) {
          branch.current = data.branch;
          generation.current++;
          setDetail(null);
          setGroupDetail(null);
          setSemantic(null);
          setDeleteOpen(false);
          setConsentOpen(false);
          setPassword("");
          setConsent(false);
          setBusy(false);
        }
        setTasks(data.tasks);
        setGroups(groupData.groups);
        setDeliveries(inbox.deliveries);
        setError("");
      } catch {
        if (alive && sequence === requestSequence.current) {
          branch.current = "";
          generation.current++;
          setDeliveries([]);
          setTasks([]);
          setGroups([]);
          setGroupDetail(null);
          setDetail(null);
          setSemantic(null);
          setDeleteOpen(false);
          setConsentOpen(false);
          setPassword("");
          setConsent(false);
          setBusy(false);
          setError("无法获取后台任务，请稍后重试。");
        }
      }
    };

    void refresh(false);
    const timer = window.setInterval(() => void refresh(true), 5000);
    return () => {
      alive = false;
      generation.current++;
      window.clearInterval(timer);
    };
  }, [sessionId, activeBranch]);

  const action = async (id: string, cancel = false) => {
    if (!sessionId) return;
    const current = generation.current;
    setBusy(true);
    setError("");
    try {
      const result = cancel
        ? await cancelBackgroundTask(sessionId, branch.current, id)
        : await getBackgroundTask(sessionId, branch.current, id);
      if (current !== generation.current) return;
      requestSequence.current++;
      setDetail(result);
      setTasks((items) => items.map((item) => (item.id === id ? result : item)));
    } catch {
      if (current === generation.current) {
        setDetail(null);
        setError("操作失败，任务可能已变更或会话分支已切换。");
      }
    } finally {
      if (current === generation.current) setBusy(false);
    }
  };

  const groupAction = async (id: string, cancel = false) => {
    if (!sessionId) return;
    const current = generation.current;
    setBusy(true);
    setError("");
    try {
      const result = cancel
        ? await cancelBackgroundGroup(sessionId, branch.current, id)
        : await getBackgroundGroup(sessionId, branch.current, id);
      if (current !== generation.current) return;
      requestSequence.current++;
      setGroupDetail(result);
      setSemantic(null);
      setDeleteOpen(false);
      setConsentOpen(false);
      setPassword("");
      setConsent(false);
      const summary = await getSemanticSummary(sessionId, branch.current, id);
      if (current !== generation.current) return;
      setSemantic(summary.summary);
      setGroups((items) => items.map((item) => (item.id === id ? result : item)));
    } catch {
      if (current === generation.current) {
        setGroupDetail(null);
        setError("操作失败，任务组可能已变更或会话分支已切换。");
      }
    } finally {
      if (current === generation.current) setBusy(false);
    }
  };

  const summaryAction = async (operation: "refresh" | "start" | "cancel") => {
    if (!sessionId || !groupDetail) return;
    const current = generation.current;
    setBusy(true);
    setError("");
    try {
      const result =
        operation === "start"
          ? await startSemanticSummary(
              sessionId,
              branch.current,
              groupDetail.id,
              password,
              provider?.binding ?? "",
            )
          : operation === "cancel"
            ? await cancelSemanticSummary(sessionId, branch.current, groupDetail.id)
            : await getSemanticSummary(sessionId, branch.current, groupDetail.id);
      if (current !== generation.current) return;
      setSemantic(result.summary);
      setConsentOpen(false);
      setPassword("");
      setConsent(false);
    } catch {
      if (current === generation.current) {
        setPassword("");
        setError("语义汇总操作失败，请检查密码、任务状态或稍后重试。");
      }
    } finally {
      if (current === generation.current) setBusy(false);
    }
  };

  const deleteSummary = async () => {
    if (!sessionId || !groupDetail) return;
    const current = generation.current;
    setBusy(true);
    setError("");
    try {
      await deleteSemanticSummary(sessionId, branch.current, groupDetail.id);
      if (current === generation.current) {
        setSemantic(null);
        setDeleteOpen(false);
      }
    } catch {
      if (current === generation.current) {
        setError("清理失败，摘要可能仍在运行或会话分支已切换。");
      }
    } finally {
      if (current === generation.current) setBusy(false);
    }
  };

  const openConsent = async () => {
    if (!sessionId || !groupDetail) return;
    const current = generation.current;
    setBusy(true);
    setError("");
    setProvider(null);
    setConsent(false);
    setPassword("");
    try {
      const identity = await getSummaryProvider(sessionId, branch.current, groupDetail.id);
      if (current === generation.current) {
        setProvider(identity);
        setConsentOpen(true);
      }
    } catch {
      if (current === generation.current) {
        setError("无法获取当前供应商信息，请稍后重试。");
      }
    } finally {
      if (current === generation.current) setBusy(false);
    }
  };

  const deliveryAction = async (id: string, authorize: boolean) => {
    if (!sessionId) return;
    if (
      authorize &&
      !window.confirm("授权此任务组结束后自动展示独立结果卡？结果未经验证，不会加入模型消息；可随时撤销。")
    ) {
      return;
    }
    const current = generation.current;
    setBusy(true);
    setError("");
    setDeliveryNotice("");
    try {
      if (authorize) await authorizeDelivery(sessionId, branch.current, id);
      else await revokeDelivery(sessionId, branch.current, id);
      if (current !== generation.current) return;
      requestSequence.current++;
      if (!authorize) setDeliveries((items) => items.filter((item) => item.id !== id));
      setDeliveryNotice(authorize ? "已授权此任务组结束后展示结果卡。" : "已撤销展示授权。");
    } catch {
      if (current === generation.current) {
        setError(authorize ? "授权失败，任务可能已结束或已授权。" : "撤销失败，请重试。");
      }
    } finally {
      if (current === generation.current) setBusy(false);
    }
  };

  return {
    deliveries,
    tasks,
    groups,
    groupDetail,
    setGroupDetail,
    detail,
    setDetail,
    semantic,
    provider,
    deleteOpen,
    setDeleteOpen,
    consentOpen,
    setConsentOpen,
    consent,
    setConsent,
    password,
    setPassword,
    error,
    deliveryNotice,
    busy,
    action,
    groupAction,
    summaryAction,
    deleteSummary,
    openConsent,
    deliveryAction,
  };
}

export type BackgroundTasksController = ReturnType<typeof useBackgroundTasks>;
