"""Seed a pending approval request into a throwaway desktop DB.

Used by ``verify_mobile_link_ios.sh`` so the phone has a request to decide
during the end-to-end run. Only ever pointed at the isolated test DB.

Usage: seed_mobile_link_request.py <path-to-sqlite-file>
"""

import asyncio
import sys
from pathlib import Path

from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core.task import request_service as rs

REQUEST_KEY = "req_ui_seed"


async def main(path: Path) -> int:
    engine = create_async_engine(f"sqlite+aiosqlite:///{path}")
    async with engine.connect() as conn:
        user_id = (await conn.exec_driver_sql("SELECT id FROM users WHERE username='ios'")).scalar()
    if user_id is None:
        print("user 'ios' not found; run the script's register step first", file=sys.stderr)
        return 1
    factory = async_sessionmaker(engine, expire_on_commit=False)
    async with factory() as db:
        await rs.create_request(
            db,
            user_id=user_id,
            request_type="approval",
            title="允许删除临时构建目录",
            request_key=REQUEST_KEY,
            risk_level="low",
            description="rm -rf build/tmp",
        )
    await engine.dispose()
    print(f"seeded {REQUEST_KEY} for user {user_id}")
    return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main(Path(sys.argv[1]))))
