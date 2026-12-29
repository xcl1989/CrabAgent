"""Shared admission gate for foreground and background agents in one server."""

import asyncio
from contextlib import asynccontextmanager

KEY = "sub_agent_concurrency"
DEFAULT = 4
MAXIMUM = 32


class AgentGate:
    def __init__(self):
        self.limit = DEFAULT
        self.active = 0
        self._changed = asyncio.Event()

    def _notify(self):
        self._changed.set()
        self._changed = asyncio.Event()

    def resize(self, limit: int):
        if not 1 <= limit <= MAXIMUM:
            raise ValueError("Invalid sub-agent concurrency")
        self.limit = limit
        self._notify()

    @asynccontextmanager
    async def slot(self):
        # No await between the capacity check and reservation. Cancellation
        # during the wait consumes no slot, and shrinking never kills a job.
        while self.active >= self.limit:
            await self._changed.wait()
        self.active += 1
        try:
            yield
        finally:
            self.active -= 1
            self._notify()


gate = AgentGate()


def configure(limit: int):
    from crabagent.core.agent import background, background_group

    gate.resize(limit)
    background.MAX_ACTIVE_JOBS = limit
    background_group.MAX_PARALLEL_STEPS = limit


async def restore():
    from sqlalchemy import select

    from crabagent.core.database import AppSetting, async_session_factory

    async with async_session_factory() as db:
        raw = await db.scalar(select(AppSetting.value).where(AppSetting.key == KEY))
    try:
        configure(int(raw) if raw is not None else DEFAULT)
    except ValueError:
        configure(DEFAULT)
