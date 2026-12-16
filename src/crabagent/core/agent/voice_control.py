"""A per-run dispatch barrier. Never replay a plan made before an amendment."""

import asyncio
import re


class VoiceControl:
    def __init__(self, clip: str):
        self.clip = clip
        self.target_epoch = 0
        self.ready = asyncio.Event()
        self.ready.set()
        self.manual = False
        self.held = False
        self.stale = False

    def apply(self, action: str, metadata: dict, text: str = "") -> str:
        self.target_epoch += 1
        # HUD commands and spoken stop must both preempt hold/manual pause.
        if action == "stop":
            return "stop"
        if action == "speech":
            command = re.sub(r"[\s，。！、,.!?？]", "", text)
            if command in {
                "停",
                "停下",
                "停止",
                "停止操作",
                "取消",
                "取消操作",
                "取消任务",
                "不用了",
                "终止",
                "别做了",
                "停止执行",
            }:
                return "stop"
            if command in {"等一下", "等一等", "等等", "暂停", "先暂停", "暂停一下", "先停一下", "暂停操作"}:
                action = "pause"
            elif command in {"继续", "继续执行", "继续操作", "恢复", "恢复执行"}:
                action = "resume"
            else:
                metadata.setdefault("_pending_user_messages", []).append(text.strip())
                self.stale = True
                self.manual = False
                self.held = False
                action = "amended"
        if action == "hold":
            self.held = True
        elif action == "cancel":
            self.held = False
        elif action in {"pause", "resume"}:
            self.held = False
            self.manual = action == "pause"
        if self.held or self.manual:
            self.ready.clear()
            return "listening" if self.held else "paused"
        self.ready.set()
        return "amended" if action == "amended" else "running"

    async def wait(self):
        while not self.ready.is_set():
            await self.ready.wait()

    async def dispatch(self):
        await self.wait()
        if self.stale:
            raise RuntimeError("用户已插话，旧操作未派发。请依据最新指令重新观察窗口，不要重试旧计划。")
