from __future__ import annotations

import argparse
import asyncio
import getpass
import json
import logging
import secrets
import shlex
import sys
from datetime import UTC, datetime
from pathlib import Path

from prompt_toolkit import PromptSession
from prompt_toolkit.completion import WordCompleter
from prompt_toolkit.history import InMemoryHistory
from prompt_toolkit.styles import Style

from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.loop import run_agent
from crabagent.core.config import settings
from crabagent.core.event import AgentEvent, EventType

SLASH_COMMANDS = [
    "/exit",
    "/quit",
    "/help",
    "/clear",
    "/history",
    "/model",
    "/models",
    "/provider",
    "/skills",
    "/skill",
    "/sessions",
    "/session",
    "/new",
    "/molt",
    "/todo",
    "/image",
]
PROVIDER_SUB = ["add", "list", "remove", "set-default"]
PROMPT_STYLE = Style.from_dict(
    {
        "status": "#888888",
        "toolbar": "bg:#1a1a2e #888888",
    }
)
CLI_USERNAME = "__cli__"


def main():
    parser = argparse.ArgumentParser(
        prog="crabagent",
        description="CrabAgent - AI Agent Platform",
        epilog="Commands: init, models, skill list, skill show NAME, provider. "
               "Use --query TEXT for queries beginning with a command name.",
    )
    parser.add_argument("query", nargs="*", help="Command or query words; use --query to bypass command dispatch")
    parser.add_argument("--query", dest="explicit_query", help="Send text as a query without command dispatch")
    parser.add_argument("--workspace", "-w", type=Path, help="Workspace directory")
    parser.add_argument("--provider", "-p", help="Provider name to use")
    parser.add_argument("--model", "-m", help="Model to use")
    parser.add_argument("--session", "-s", help="Resume a session by session_id")
    parser.add_argument("--max-iterations", type=int, default=None, help="Max iterations (default: configured value)")
    parser.add_argument("--serve", action="store_true", help="Start in serve mode")
    parser.add_argument("--set-admin-password", action="store_true", help="Change the local admin password interactively")
    parser.add_argument("--link-updates", action="store_true", help="Supervise pip Web updates (use with --serve)")
    parser.add_argument("--host", default=settings.serve_host, help="Serve host")
    parser.add_argument("--port", type=int, default=settings.serve_port, help="Serve port")
    parser.add_argument("--verbose", "-v", action="store_true", help="Show diagnostic logs")
    parser.add_argument("--show-thinking", action="store_true", help="Show streamed model reasoning")
    parser.add_argument("--mcp", action="store_true", help="Enable MCP tools for this one-off request")
    parser.add_argument("--no-persist", action="store_true", help="Disable conversation persistence")
    parser.add_argument("--old", action="store_true", help="Use legacy single-panel TUI")
    parser.add_argument("--build-desktop", action="store_true", help="Build desktop app (.dmg on macOS, .exe on Windows)")

    args = parser.parse_args()
    subcmd_words = {"init", "provider", "skill", "models"}
    if args.max_iterations is not None and args.max_iterations < 1:
        parser.error("--max-iterations must be positive")
    if args.max_iterations is None:
        args.max_iterations = settings.max_iterations
    if args.explicit_query is not None and args.query:
        parser.error("--query cannot be combined with positional words")
    words = args.query
    if args.explicit_query is not None:
        args.query = args.explicit_query
    else:
        if len(words) == 1 and words[0].split() and words[0].split()[0].lower() in subcmd_words:
            try:
                words = shlex.split(words[0])
            except ValueError as exc:
                parser.error(str(exc))
        args.query = " ".join(words)
    args.command_words = words
    if args.explicit_query is not None and not args.query.strip():
        parser.error("--query must not be empty")

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.WARNING,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )
    logging.getLogger("LiteLLM").setLevel(logging.WARNING)
    logging.getLogger("primp").setLevel(logging.WARNING)
    logging.getLogger("ddgs.ddgs").setLevel(logging.WARNING)

    from crabagent.core import configure_litellm

    configure_litellm()

    if args.set_admin_password:
        asyncio.run(_change_admin_password())
        return

    if args.build_desktop:
        _run_build_desktop()
        return

    if args.link_updates:
        if not args.serve:
            parser.error("--link-updates requires --serve")
        from crabagent.cli.link_update import supervise
        supervise(args)
        return

    if args.serve:
        _run_serve(args)
        return

    if args.explicit_query is None and args.query and args.query.split()[0].lower() in subcmd_words:
        _dispatch_subcommand(args)
        return

    if not args.query:
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            print("Interactive mode requires a TTY; use --query for one-off requests.", file=sys.stderr)
            raise SystemExit(2)
        if getattr(args, "old", False):
            from crabagent.cli.tui import run_tui

            asyncio.run(run_tui(args))
        else:
            from crabagent.cli.tui2 import run_dual_tui

            asyncio.run(run_dual_tui(args))
    else:
        asyncio.run(_run_single(args))


def _dispatch_subcommand(args):
    remaining = args.command_words
    subcmd = remaining[0].lower()
    if subcmd == "provider":
        _dispatch_provider(remaining[1:])
    elif subcmd == "skill":
        _dispatch_skill(remaining[1:])
    elif subcmd in {"models", "init"}:
        if len(remaining) != 1:
            print(f"{subcmd} does not accept arguments", file=sys.stderr)
            raise SystemExit(2)
        asyncio.run(_cmd_models() if subcmd == "models" else _cmd_init())


def _dispatch_provider(argv: list[str]):
    print("Provider CLI is unavailable. Configure providers in the TUI or web settings.", file=sys.stderr)
    raise SystemExit(2)


def _dispatch_skill(argv: list[str]):
    parser = argparse.ArgumentParser(prog="crabagent skill")
    sub = parser.add_subparsers(dest="cmd")
    sub.add_parser("list", help="List available skills")
    show_p = sub.add_parser("show", help="Show a skill")
    show_p.add_argument("name")
    args = parser.parse_args(argv)
    asyncio.run(_cmd_skill(args))


async def _cmd_skill(args):
    from crabagent.core.agent.skill.loader import discover_skills

    dirs = settings.skill_discovery_dirs()
    skills = discover_skills(dirs)

    if args.cmd == "list":
        if not skills:
            print("No skills found in:", ", ".join(str(d) for d in dirs if d.exists()))
            return
        for s in sorted(skills.values(), key=lambda x: x.name):
            aux = f" ({len(s.auxiliary_files)} files)" if s.auxiliary_files else ""
            print(f"  {s.name}{aux}")
            print(f"    {s.description}")
            print(f"    location: {s.location}")
    elif args.cmd == "show":
        skill = skills.get(args.name)
        if not skill:
            names = ", ".join(sorted(skills.keys())) if skills else "(none)"
            print(f"Skill '{args.name}' not found. Available: {names}", file=sys.stderr)
            raise SystemExit(1)
        from crabagent.core.agent.skill.loader import format_skill_content

        print(format_skill_content(skill))
    else:
        print("Usage: crabagent skill {list|show}", file=sys.stderr)
        raise SystemExit(2)


async def _cmd_models():
    from crabagent.core.provider_store import get_default_provider

    provider = await get_default_provider()
    if not provider:
        print("No default provider configured.", file=sys.stderr)
        raise SystemExit(1)
    from crabagent.core.provider_store import fetch_models

    try:
        models = await fetch_models(provider.name)
        for m in models:
            print(m)
    except Exception as e:
        print(f"Error fetching models: {e}", file=sys.stderr)
        raise SystemExit(1)


async def _cmd_init():
    from crabagent.core.database import init_db

    await init_db()
    print("CrabAgent initialized.")


async def _ensure_cli_user(username=CLI_USERNAME):
    from sqlalchemy import select

    from crabagent.core.auth_utils import hash_password, verify_password
    from crabagent.core.database import User, async_session_factory

    async with async_session_factory() as db:
        result = await db.execute(select(User).where(User.username == username))
        user = result.scalar_one_or_none()
        if user:
            if user.enabled and verify_password("cli", user.password_hash):
                user.enabled = False
                await db.commit()
                await db.refresh(user)
            return user

        user = User(
            username=username,
            password_hash=hash_password(secrets.token_urlsafe(32)),
            role="admin" if username == "cli_user" else "user",
            enabled=False,
        )
        db.add(user)
        await db.commit()
        return user


async def _init_conversation(user_id: int, workspace: str, model: str, title: str = ""):
    from crabagent.core.database import async_session_factory
    from crabagent.serve.services.conversation import create_conversation

    async with async_session_factory() as db:
        return await create_conversation(db, user_id=user_id, workspace=workspace, model=model, title=title)


async def _load_conversation(session_id: str, user_id: int):
    from crabagent.core.database import async_session_factory
    from crabagent.serve.services.conversation import get_conversation
    from crabagent.serve.services.message import get_messages, message_to_dict

    async with async_session_factory() as db:
        conv = await get_conversation(db, session_id)
        if not conv:
            print(f"Session '{session_id}' not found.", file=sys.stderr)
            return None, [], 0
        if conv.user_id != user_id:
            print(f"Session '{session_id}' not found.", file=sys.stderr)
            return None, [], 0
        msgs = await get_messages(db, conv.id)
        max_seq = max((m.sequence for m in msgs), default=0)
        history = [message_to_dict(m) for m in msgs if m.role != "stats"]
        return conv, history, max_seq


def _make_cli_event_handler(console, show_thinking: bool = False):
    thinking_started = [False]
    text_buffer = []
    live = [None]
    tool_live = [None]
    tool_buffer: dict[str, dict] = {}

    def _ensure_live():
        if console and not live[0]:
            from rich.live import Live
            from rich.markdown import Markdown

            live[0] = Live(
                Markdown(""),
                console=console,
                refresh_per_second=20,
                auto_refresh=False,
                vertical_overflow="visible",
                screen=False,
            )
            live[0].start()

    def _update_live(text: str):
        if not live[0]:
            return
        from rich.markdown import Markdown

        live[0].update(Markdown(text), refresh=True)

    def _stop_live():
        if live[0]:
            live[0].stop()
            live[0] = None

    def _ensure_tool_live():
        if console and not tool_live[0]:
            from rich.live import Live
            from rich.text import Text

            tool_live[0] = Live(
                Text(""),
                console=console,
                refresh_per_second=20,
                auto_refresh=False,
                vertical_overflow="visible",
                screen=False,
            )
            tool_live[0].start()

    def _stop_tool_live():
        if tool_live[0]:
            tool_live[0].stop()
            tool_live[0] = None
            tool_buffer.clear()

    def _render_tools():
        if not tool_live[0]:
            return
        from rich.text import Text

        lines = Text()
        for cid, t in tool_buffer.items():
            name = t["display"]
            source = t.get("source", "builtin")
            prefix = "🔌 " if source == "mcp" else ""
            style = "bright_magenta" if source == "mcp" else "cyan"
            lines.append(f"  {prefix}→ {name}\n", style=style)
            if t["status"] == "done":
                result_text = t["result"]
                if len(result_text) > 300:
                    result_text = result_text[:300] + "..."
                lines.append(f"  ← {result_text}\n", style="dim")
            else:
                lines.append("  …\n", style="dim")
            lines.append("\n")
        tool_live[0].update(lines, refresh=True)

    def _format_tool_display(name: str, args: dict) -> str:
        arg_keys = list(args.keys())
        if name == "read" and "file_path" in args:
            return f"read {args['file_path']}"
        if name in ("write", "edit") and "file_path" in args:
            return f"{name} {args['file_path']}"
        if name == "bash" and "command" in args:
            cmd = str(args["command"])[:80]
            return f"bash {cmd}"
        if name in ("web_search", "web_scrape"):
            q = args.get("query") or args.get("url") or ""
            return f"{name} {str(q)[:60]}"
        if arg_keys:
            first = arg_keys[0]
            val = str(args[first])[:60]
            return f"{name} {first}={val}"
        return name

    def on_event(event: AgentEvent):
        if event.type == EventType.THINKING_DELTA:
            if not show_thinking:
                return
            text = event.data.get("text", "")
            if not thinking_started[0]:
                thinking_started[0] = True
                if console:
                    console.print("Thinking: ", end="", style="dim italic", highlight=False)
                else:
                    print("Thinking: ", end="", flush=True)
            if console:
                console.print(text, end="", style="dim", highlight=False)
            else:
                print(text, end="", flush=True)
        elif event.type == EventType.THINKING_DONE:
            if not show_thinking:
                return
            thinking_started[0] = False
            if console:
                console.print()
            else:
                print()
        elif event.type == EventType.TEXT_DELTA:
            if thinking_started[0]:
                thinking_started[0] = False
                if console:
                    console.print()
                else:
                    print()
            _stop_tool_live()
            text_buffer.append(event.data.get("text", ""))
            if console:
                _ensure_live()
                _update_live("".join(text_buffer))
            else:
                print(event.data.get("text", ""), end="", flush=True)
        elif event.type == EventType.TEXT_DONE:
            # Reasoning-only providers may not emit TEXT_DELTA; use the final event text.
            full = "".join(text_buffer) or event.data.get("text", "")
            text_buffer.clear()
            if not full.strip():
                print()
                return
            if not console:
                print()
                return
            if live[0]:
                _update_live(full)
                _stop_live()
            elif not show_thinking:
                from rich.markdown import Markdown

                console.print(Markdown(full))
        elif event.type == EventType.TOOL_CALL:
            name = event.data.get("name", "")
            call_args = event.data.get("arguments", {})
            call_id = event.data.get("id", "")
            source = event.data.get("source", "builtin")
            server = event.data.get("server_name", "")
            display = _format_tool_display(name, call_args)
            tool_buffer[call_id] = {
                "display": display,
                "status": "pending",
                "result": "",
                "source": source,
                "server": server,
            }
            _ensure_tool_live()
            _render_tools()
        elif event.type == EventType.TOOL_RESULT:
            result = event.data.get("result", "")
            call_id = event.data.get("id", "")
            if call_id in tool_buffer:
                first_line = result.split("\n")[0] if result else ""
                tool_buffer[call_id]["status"] = "done"
                tool_buffer[call_id]["result"] = first_line[:300]
                _render_tools()
            if tool_buffer and all(t["status"] == "done" for t in tool_buffer.values()):
                _stop_tool_live()
        elif event.type == EventType.AGENT_ERROR:
            err = event.data.get("error", "Unknown error")
            if console:
                console.print(f"\n[red]Error: {err}[/red]")
            else:
                print(f"\nError: {err}")
        elif event.type == EventType.BUDGET_EXHAUSTED:
            if console:
                console.print("\n[yellow]Budget exhausted, generating summary...[/yellow]")
            else:
                print("\nBudget exhausted, generating summary...")
        elif event.type == EventType.CONTEXT_COMPRESSED:
            orig = event.data.get("original_count", "?")
            comp = event.data.get("compressed_count", "?")
            if console:
                console.print(f"\n  [dim yellow]Context compressed: {orig} \u2192 {comp} messages[/dim yellow]")
            else:
                print(f"\n  Context compressed: {orig} -> {comp} messages")

    return on_event


def _make_cli_confirm_callback(console):
    async def confirm(tool_name: str, args: dict) -> bool:
        args_str = json.dumps(args, ensure_ascii=False)[:120]
        if console:
            console.print(f"\n[bold yellow]\u26a0 Tool requires permission: {tool_name}[/bold yellow]")
            console.print(f"  [dim]{args_str}[/dim]")
        else:
            print(f"\n\u26a0 Tool requires permission: {tool_name}")
            print(f"  {args_str}")
        try:
            from prompt_toolkit import prompt as pt_prompt

            answer = await asyncio.get_event_loop().run_in_executor(
                None, lambda: pt_prompt("  Allow? [y/N]: ").strip().lower()
            )
        except (EOFError, KeyboardInterrupt):
            return False
        return answer in ("y", "yes")

    return confirm


def _make_cli_ask_callback(console):
    async def ask(question: str, options: list[str] | None = None, multiple: bool = False) -> str:
        try:
            if options:
                print(f"\n  {question}")
                for i, opt in enumerate(options, 1):
                    print(f"    {i}. {opt}")
                if multiple:
                    print(
                        f"  Choice (1-{len(options)}, comma-separated for multiple, or custom): ",
                        end="", flush=True,
                    )
                    answer = await asyncio.get_event_loop().run_in_executor(
                        None, lambda: input().strip()
                    )
                    parts = [p.strip() for p in answer.split(",") if p.strip()]
                    mapped = []
                    for p in parts:
                        try:
                            idx = int(p) - 1
                            mapped.append(options[idx] if 0 <= idx < len(options) else p)
                        except ValueError:
                            mapped.append(p)
                    return ", ".join(mapped)
                print(f"  Choice (1-{len(options)} or custom): ", end="", flush=True)
                answer = await asyncio.get_event_loop().run_in_executor(None, lambda: input().strip())
                try:
                    idx = int(answer) - 1
                    if 0 <= idx < len(options):
                        return options[idx]
                except ValueError:
                    pass
                return answer
            else:
                from prompt_toolkit import prompt as pt_prompt

                answer = await asyncio.get_event_loop().run_in_executor(
                    None, lambda: pt_prompt(f"  {question}: ").strip()
                )
                return answer
        except (EOFError, KeyboardInterrupt):
            return ""

    return ask


def _replace_persistence_listener(context, conv_id: int, seq: int, args):
    from crabagent.serve.services.persistence import PersistenceListener

    for cb in list(context.event_bus._listeners):
        if hasattr(cb, "__self__") and isinstance(cb.__self__, PersistenceListener):
            context.event_bus.unsubscribe(cb)
            break
    if not getattr(args, "no_persist", False):
        persistence = PersistenceListener(conversation_id=conv_id)
        persistence.sequence = seq
        context.event_bus.subscribe(persistence.on_event)


async def _setup_agent_context(
    args,
    conversation_id: int | None = None,
    history: list[dict] | None = None,
    persistence_start_seq: int = 0,
    session_id_str: str | None = None,
    user_id: int = 0,
):
    import crabagent.core.agent.tools.bash  # noqa: F401
    import crabagent.core.agent.tools.edit  # noqa: F401
    import crabagent.core.agent.tools.glob  # noqa: F401
    import crabagent.core.agent.tools.grep  # noqa: F401
    import crabagent.core.agent.tools.read  # noqa: F401
    import crabagent.core.agent.tools.web  # noqa: F401
    import crabagent.core.agent.tools.write  # noqa: F401
    import crabagent.core.agent.tools.office  # noqa: F401

    try:
        import crabagent.core.agent.tools.browser  # noqa: F401
    except Exception:
        pass
    try:
        import crabagent.core.agent.tools.scheduled_task  # noqa: F401
    except Exception:
        pass
    try:
        import crabagent.core.agent.tools.agent  # noqa: F401
    except Exception:
        pass
    from crabagent.core.agent.tools import registry as _registry

    # Detect OfficeCLI for office document tools
    from crabagent.core.office.manager import get_office_manager

    office_mgr = get_office_manager()
    await office_mgr.detect()

    workspace = args.workspace or settings.workspace
    workspace = workspace.resolve()

    base_prompt = (
        f"You are CrabAgent, an AI assistant. "
        f"Today is {datetime.now(UTC).strftime('%Y-%m-%d %A')}. "
        f"Working directory: {workspace}"
    )
    try:
        from crabagent.core.agent.agents import build_team_prompt

        team_prompt = await build_team_prompt()
        if team_prompt:
            base_prompt += "\n\n" + team_prompt
    except Exception:
        pass

    try:
        from crabagent.core.agent.agents import build_memory_prompt

        mem_prompt = await build_memory_prompt(user_id, workspace_path=str(workspace))
        if mem_prompt:
            base_prompt += "\n\n" + mem_prompt
    except Exception:
        pass

    try:
        from crabagent.core.agent.agents import build_memory_prompt

        mem_prompt = await build_memory_prompt(user_id if "user_id" in dir() else 0)
        if mem_prompt:
            base_prompt += "\n\n" + mem_prompt
    except Exception:
        pass

    context = AgentContext(
        workspace=workspace,
        tool_registry=_registry,
        max_iterations=args.max_iterations,
        model=getattr(args, "model", None),
        provider_name=args.provider,
        system_prompt=base_prompt,
    )

    if history:
        context.messages = list(history)

    if user_id:
        context.metadata["user_id"] = user_id
        from crabagent.core.conversations.history import history_access_enabled

        context.metadata["conversation_history_tool_enabled"] = await history_access_enabled(user_id)
        if not context.metadata["conversation_history_tool_enabled"]:
            context.tool_registry.unregister("conversation_search")
    context.metadata["workspace_path"] = str(workspace)

    if conversation_id and session_id_str:
        context.metadata["session_id"] = session_id_str
        context.metadata["branch_id"] = "main"

    from crabagent.core.agent.skill.loader import discover_skills, register_skill_tool

    skill_dirs = settings.skill_discovery_dirs()
    skills = discover_skills(skill_dirs)
    if skills:
        register_skill_tool(context.tool_registry, skills)
    context.metadata["_skills"] = skills

    from crabagent.core.molt.tools import register_molt_tools

    register_molt_tools(context.tool_registry)

    from crabagent.core.todo.tools import register_todo_tools

    register_todo_tools(context.tool_registry)

    from crabagent.core.task.tools import register_task_tools

    register_task_tools(context.tool_registry)

    from crabagent.core.meeting.tools import register_meeting_tools

    register_meeting_tools(context.tool_registry)

    from crabagent.core.mail.tools import register_mail_tools

    register_mail_tools(context.tool_registry)

    from crabagent.core.calendar.tools import register_calendar_tools

    register_calendar_tools(context.tool_registry)

    from crabagent.core.tool_loader import discover_and_register_tools

    discover_and_register_tools(context.tool_registry, workspace)

    # MCP stdio servers can take several seconds to boot. Keep one-off requests
    # fast by loading them only when the caller explicitly asks for MCP tools.
    if getattr(args, "mcp", False):
        from crabagent.core.mcp.client import MCPClientManager
        from crabagent.core.mcp.tools import register_mcp_tools

        mcp_manager = MCPClientManager(quiet=not getattr(args, "verbose", False))
        await mcp_manager.start_all()
        register_mcp_tools(context.tool_registry, mcp_manager)
        context.metadata["_mcp_manager"] = mcp_manager

    if conversation_id and not getattr(args, "no_persist", False):
        from crabagent.serve.services.persistence import PersistenceListener

        persistence = PersistenceListener(conversation_id=conversation_id)
        if history:
            persistence.sequence = persistence_start_seq if persistence_start_seq > 0 else len(history)
        context.event_bus.subscribe(persistence.on_event)

    try:
        from rich.console import Console

        console = Console()
    except ImportError:
        console = None

    context.event_bus.subscribe(
        _make_cli_event_handler(console, show_thinking=getattr(args, "show_thinking", False))
    )

    if not settings.auto_approve_tools:
        context.confirm_callback = _make_cli_confirm_callback(console)

    context.ask_callback = _make_cli_ask_callback(console)

    @context.tool_registry.register(
        name="ask_question",
        description=(
            "Ask the user a question and get their response. "
            "Use when you need clarification, more information, "
            "or a decision from the user before proceeding. "
            "For multi-question interviews ask ONE question at a time, each with 3-4 options and "
            "`recommended` set to the option you advise; the next question depends on the answer."
        ),
        parameters={
            "type": "object",
            "properties": {
                "question": {
                    "type": "string",
                    "description": "The question to ask the user",
                },
                "options": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Optional list of choices for the user to pick from",
                },
                "multiple": {
                    "type": "boolean",
                    "description": (
                        "Set true to let the user select several options at once. "
                        "The answer is then the selected options joined by ', '."
                    ),
                },
                "recommended": {
                    "type": "string",
                    "description": "The option you recommend. Must be one of `options`.",
                },
                "header": {
                    "type": "string",
                    "description": "Short card title for this question, e.g. 'Rate limit strategy'.",
                },
            },
            "required": ["question"],
        },
    )
    async def ask_question(
        question: str,
        options: list[str] | None = None,
        multiple: bool = False,
        recommended: str | None = None,
        header: str | None = None,
        context=None,
    ) -> str:
        if context is None or context.ask_callback is None:
            return "Error: no ask callback available"
        return await context.ask(question, options, multiple, recommended=recommended, header=header)

    return context


async def _run_single(args):
    from crabagent.core.database import init_db

    await init_db()

    # Share the TUI's cli_user account so sessions can resume across modes
    # and historical conversations stay attached to one identity.
    user = await _ensure_cli_user("cli_user")

    ok = await _ensure_provider_configured()
    if not ok:
        sys.exit(1)

    conversation_id = None
    session_id_str = None

    if not getattr(args, "no_persist", False):
        if getattr(args, "session", None):
            conv, history, max_seq = await _load_conversation(args.session, user.id)
            if conv is None:
                sys.exit(1)
            conversation_id = conv.id
            session_id_str = conv.session_id
            if conv.workspace and not args.workspace:
                workspace = Path(conv.workspace).resolve()
            else:
                workspace = (args.workspace or settings.workspace).resolve()
            args.workspace = workspace
        else:
            workspace = args.workspace or settings.workspace
            workspace = workspace.resolve()
            conv = await _init_conversation(
                user.id,
                workspace=str(workspace),
                model=args.model or "",
                title=args.query[:50] if len(args.query) > 50 else args.query,
            )
            conversation_id = conv.id
            session_id_str = conv.session_id
            history = None
            max_seq = 0
    else:
        history = None
        max_seq = 0

    context = await _setup_agent_context(
        args,
        conversation_id=conversation_id,
        history=history,
        persistence_start_seq=max_seq,
        session_id_str=session_id_str,
        user_id=user.id,
    )

    errors = []
    def track_error(event):
        if event.type == EventType.AGENT_ERROR:
            errors.append(event)
    context.event_bus.subscribe(track_error)
    try:
        await run_agent(context, args.query)
    except KeyboardInterrupt:
        pass
    finally:
        mcp_mgr = context.metadata.get("_mcp_manager")
        if mcp_mgr:
            try:
                await mcp_mgr.stop_all()
            except Exception:
                pass
        browser_mgr = context.metadata.get("_browser_manager")
        if browser_mgr:
            try:
                await browser_mgr.close()
            except Exception:
                pass

    if errors:
        raise SystemExit(1)

    if session_id_str:
        from crabagent.core.database import async_session_factory
        from crabagent.serve.services.conversation import update_conversation

        async with async_session_factory() as db:
            await update_conversation(db, session_id_str)


def _print_banner(context, provider: str, model: str):
    try:
        from rich.console import Console
        from rich.text import Text

        console = Console()
        from crabagent import __version__
        t = Text(f"CrabAgent v{__version__}", style="bold")
        console.print(t)
    except ImportError:
        from crabagent import __version__
        print(f"CrabAgent v{__version__}")

    print(f"  provider: {provider}  model: {model}")
    print(f"  workspace: {context.workspace}")
    print()


def _make_status_bar(context, provider_display: str, model: str) -> str:
    msg_count = len(context.messages)
    iters = context.iteration
    tokens_display = f"{context.total_tokens:,}" if context.total_tokens else ""
    skills_count = len(context.metadata.get("_skills", {}))
    parts = []
    if msg_count:
        parts.append(f"Messages: {msg_count}")
    if tokens_display:
        parts.append(f"Tokens: {tokens_display}")
    if iters:
        parts.append(f"Iterations: {iters}")
    if skills_count:
        parts.append(f"Skills: {skills_count}")
    info = " | ".join(parts) if parts else ""
    model_suffix = f"/{model}" if model else ""
    return f" [{provider_display}{model_suffix}] {info} "


async def _ensure_provider_configured():
    from crabagent.core.provider_store import (
        PROVIDER_CATALOG,
        create_provider,
        list_providers,
    )

    providers = await list_providers()
    if providers:
        return True
    if not sys.stdin.isatty():
        print("No LLM provider configured; interactive setup requires a TTY.", file=sys.stderr)
        return False

    print("\nNo LLM provider configured. CrabAgent needs at least one provider to function.\n")
    print("Available provider types:")
    for key, info in PROVIDER_CATALOG.items():
        print(f"  {key}: {info['display_name']}")
    print()

    while True:
        try:
            choice = input("Would you like to add a provider now? [Y/n]: ").strip().lower()
        except (EOFError, KeyboardInterrupt):
            print("\nCannot continue without a provider.")
            return False

        if choice in ("n", "no"):
            print("Cannot continue without a provider.")
            return False

        ptype = input("Provider type [deepseek]: ").strip().lower() or "deepseek"
        catalog = PROVIDER_CATALOG.get(ptype)
        if not catalog:
            print(f"Unknown provider type '{ptype}'. Available: {', '.join(PROVIDER_CATALOG.keys())}")
            continue

        name = input(f"Name [{ptype}]: ").strip() or ptype
        api_key = getpass.getpass("API key: ").strip()
        if not api_key:
            print("API key is required. Please try again.")
            continue

        try:
            await create_provider(
                name=name,
                display_name=catalog["display_name"],
                provider_type=ptype,
                api_key=api_key,
                base_url=catalog["base_url"],
                is_default=True,
            )
            print(f"\nProvider '{name}' ({catalog['display_name']}) configured successfully!\n")
            return True
        except Exception as e:
            print(f"Error: {e}. Please try again.\n")


async def _run_interactive(args):
    from crabagent.core.database import init_db

    await init_db()

    user = await _ensure_cli_user("cli_user")

    ok = await _ensure_provider_configured()
    if not ok:
        sys.exit(1)

    workspace = args.workspace or settings.workspace
    workspace = workspace.resolve()

    conversation_id = [None]
    session_id_str = [None]
    history = None
    max_seq = 0

    if not getattr(args, "no_persist", False):
        if getattr(args, "session", None):
            conv, history, max_seq = await _load_conversation(args.session, user.id)
            if conv is None:
                sys.exit(1)
            conversation_id[0] = conv.id
            session_id_str[0] = conv.session_id
            if conv.workspace:
                workspace = Path(conv.workspace).resolve()
            if conv.model:
                args.model = conv.model
            args.workspace = workspace
        else:
            conv = await _init_conversation(user.id, workspace=str(workspace), model=args.model or "")
            conversation_id[0] = conv.id
            session_id_str[0] = conv.session_id

    args.workspace = workspace

    if not getattr(args, "model", None):
        args.model = settings.load_last_model()
    if not args.model:
        first_models = await _fetch_models_from_provider()
        if first_models:
            args.model = first_models[0]
            settings.save_last_model(args.model)

    context = await _setup_agent_context(
        args,
        conversation_id=conversation_id[0],
        history=history,
        persistence_start_seq=max_seq,
        session_id_str=session_id_str[0],
        user_id=user.id,
    )

    provider_display = await _resolve_provider_display(args)
    model_display = args.model or "default"
    _print_banner(context, provider_display, model_display)

    completer = WordCompleter(SLASH_COMMANDS, ignore_case=True, sentence=True)
    session = PromptSession(history=InMemoryHistory(), completer=completer, style=PROMPT_STYLE)

    first_message = [True]

    state = {
        "conversation_id": conversation_id,
        "session_id_str": session_id_str,
        "first_message": first_message,
    }

    while True:
        status = _make_status_bar(context, provider_display, context.model or "")

        def _get_input():
            return session.prompt(
                [("class:toolbar", status), ("", "\n> ")],
                multiline=False,
            )

        try:
            user_input = await asyncio.get_event_loop().run_in_executor(None, _get_input)
        except (EOFError, KeyboardInterrupt):
            mcp_mgr = context.metadata.get("_mcp_manager")
            if mcp_mgr:
                try:
                    await mcp_mgr.stop_all()
                except Exception:
                    pass
            browser_mgr = context.metadata.get("_browser_manager")
            if browser_mgr:
                try:
                    await browser_mgr.close()
                except Exception:
                    pass
            print("\nBye!")
            break

        user_input = user_input.strip()
        if not user_input:
            continue

        if user_input.startswith("/"):
            from rich.console import Console as _cli_console

            cli_console = _cli_console()
            should_exit = await _handle_slash_command(user_input, context, args, user, state, cli_console)
            if should_exit:
                mcp_mgr = context.metadata.get("_mcp_manager")
                if mcp_mgr:
                    try:
                        await mcp_mgr.stop_all()
                    except Exception:
                        pass
                browser_mgr = context.metadata.get("_browser_manager")
                if browser_mgr:
                    try:
                        await browser_mgr.close()
                    except Exception:
                        pass
                break
            continue

        if conversation_id[0] and not getattr(args, "no_persist", False):
            from crabagent.core.database import async_session_factory
            from crabagent.serve.services.message import save_message

            seq = len(context.messages) + 1
            async with async_session_factory() as db:
                await save_message(
                    db,
                    conversation_id=conversation_id[0],
                    sequence=seq,
                    role="user",
                    content=user_input,
                )

            if first_message[0]:
                first_message[0] = False
                from crabagent.serve.services.conversation import update_conversation

                title = user_input[:50] + ("..." if len(user_input) > 50 else "")
                async with async_session_factory() as db:
                    await update_conversation(db, session_id_str[0], title=title)

        try:
            context.iteration = 0
            await run_agent(context, user_input)
        except KeyboardInterrupt:
            print("\n[interrupted]")
            continue
        except Exception as e:
            print(f"\nError: {e}")
            continue

        if conversation_id[0]:
            from crabagent.core.database import async_session_factory
            from crabagent.serve.services.conversation import update_conversation

            async with async_session_factory() as db:
                await update_conversation(db, session_id_str[0], tokens=context.total_tokens)


async def _resolve_provider_display(args):
    try:
        from crabagent.core.provider_store import get_default_provider, get_provider

        if args.provider:
            p = await get_provider(args.provider)
        else:
            p = await get_default_provider()
        if p:
            return p.name
    except Exception:
        pass
    return args.provider or "default"


async def _handle_slash_command(cmd: str, context, args, user, state: dict, console) -> bool:
    parts = cmd.split(maxsplit=1)
    command = parts[0].lower()
    arg = parts[1].strip() if len(parts) > 1 else ""

    conversation_id = state["conversation_id"]
    session_id_str = state["session_id_str"]
    first_message = state["first_message"]

    if command in ("/exit", "/quit"):
        print("Bye!")
        return True

    elif command == "/help":
        print("Commands:")
        print("  /exit, /quit           Exit the session")
        print("  /clear                 Clear conversation context")
        print("  /history               Show message count and token estimate")
        print("  /model [name]         Switch model (no arg = interactive menu)")
        print("  /models               List available models")
        print("  /provider [cmd]        Manage providers (add/remove/list/set-default)")
        print("  /skills                List available skills")
        print("  /skill <name>          Show skill content")
        print("  /sessions              List recent sessions")
        print("  /session [id]          Load a previous session (interactive if no id)")
        print("  /new                   Start a new conversation")
        print("  /molt [cmd]            List, show, or rollback molts (snapshots)")
        print("  /todo [cmd]            Manage todo list")
        print("  /image <path> [msg]    Send an image with an optional message")
        print("  /help                  Show this help")
        print("  Ctrl+C                 Interrupt current agent response")
        print("  Tab                    Autocomplete slash commands")

    elif command == "/clear":
        context.messages.clear()
        context.iteration = 0
        if conversation_id[0]:
            from crabagent.core.database import async_session_factory
            from crabagent.serve.services.message import delete_messages

            async with async_session_factory() as db:
                await delete_messages(db, conversation_id[0])
        print("Context cleared.")

    elif command == "/history":
        user_msgs = sum(1 for m in context.messages if m.get("role") == "user")
        assistant_msgs = sum(1 for m in context.messages if m.get("role") == "assistant")
        tool_msgs = sum(1 for m in context.messages if m.get("role") == "tool")
        total_chars = sum(len(str(m.get("content", ""))) for m in context.messages)
        print(f"Messages: {len(context.messages)} total")
        print(f"  user: {user_msgs}  assistant: {assistant_msgs}  tool: {tool_msgs}")
        print(f"  ~{total_chars} chars (~{total_chars // 4} tokens estimated)")
        print(f"  iteration: {context.iteration}/{context.max_iterations}")

    elif command == "/model":
        if not arg:
            await _handle_model_menu(context)
        else:
            context.model = arg
            settings.save_last_model(arg)
            print(f"Model set to: {arg}")

    elif command == "/models":
        models = await _fetch_models_from_provider(context.provider_name)
        if not models:
            print("No models available.")
        else:
            for i, m in enumerate(models, 1):
                mark = " *" if m == context.model else ""
                print(f"  {i:>2}. {m}{mark}")

    elif command == "/provider":
        await _handle_provider_slash(arg, context)
    elif command == "/skills":
        await _handle_skills_slash()
    elif command == "/skill":
        await _handle_skill_show_slash(arg)

    elif command == "/sessions":
        from crabagent.core.database import async_session_factory
        from crabagent.serve.services.conversation import list_conversations

        async with async_session_factory() as db:
            convs = await list_conversations(db, user.id)
        if not convs:
            print("No sessions found.")
        else:
            for i, c in enumerate(convs[-20:], 1):
                title = c.title or "(untitled)"
                ts = c.updated_at.strftime("%m-%d %H:%M") if c.updated_at else ""
                mark = " *" if c.id == conversation_id[0] else ""
                print(f"  {i:>2}. {c.session_id}  {title}  [{ts}]{mark}")

    elif command == "/session":
        from crabagent.core.database import async_session_factory
        from crabagent.serve.services.conversation import list_conversations

        if arg:
            chosen_sid = arg
        else:
            async with async_session_factory() as db:
                convs = await list_conversations(db, user.id)
            if not convs:
                print("No sessions found.")
                return False
            recent = convs[:20]
            print("Recent sessions:")
            for i, c in enumerate(recent, 1):
                title = c.title or "(untitled)"
                ts = c.updated_at.strftime("%m-%d %H:%M") if c.updated_at else ""
                mark = " *" if c.id == conversation_id[0] else ""
                print(f"  {i:>2}. {title}  [{ts}]{mark}")
            choice = input("Choice (number or session_id, Enter to cancel): ").strip()
            if not choice:
                return False
            try:
                idx = int(choice) - 1
                if 0 <= idx < len(recent):
                    chosen_sid = recent[idx].session_id
                else:
                    print("Invalid choice.")
                    return False
            except ValueError:
                chosen_sid = choice

        conv, history, max_seq = await _load_conversation(chosen_sid, user.id)
        if conv is None:
            return False
        context.messages = history
        context.iteration = 0
        context.total_tokens = conv.tokens or 0
        if conv.model:
            context.model = conv.model
            args.model = conv.model
            settings.save_last_model(conv.model)
        conversation_id[0] = conv.id
        session_id_str[0] = conv.session_id
        first_message[0] = False
        _replace_persistence_listener(context, conversation_id[0], max_seq, args)
        import os as _os

        _os.system("clear" if _os.name == "posix" else "cls")
        from rich.markdown import Markdown

        for msg in history:
            role = msg.get("role", "")
            content = msg.get("content", "")
            if role == "user":
                console.print(f"\n[bold green]> {content}[/bold green]")
            elif role == "assistant":
                if content:
                    console.print(Markdown(content))
                else:
                    tool_calls = msg.get("tool_calls")
                    if tool_calls:
                        names = [tc.get("function", {}).get("name", "?") for tc in tool_calls]
                        console.print(f"  [dim]\u2192 calling: {', '.join(names)}[/dim]")
            elif role == "tool":
                name = msg.get("name", "")
                result = (content or "")[:200]
                hint = "..." if len(content or "") > 200 else ""
                console.print(f"  [dim]\u2192 {name}: {result}{hint}[/dim]")
        console.print(f"\n[dim]Loaded session {conv.session_id} ({len(history)} messages)[/dim]")

    elif command == "/molt":
        from crabagent.core.database import async_session_factory
        from crabagent.core.molt.rollback import rollback
        from crabagent.core.molt.store import list_molt_files, list_molts

        parts = arg.split()
        subcmd = parts[0] if parts else "list"

        if subcmd == "list":
            async with async_session_factory() as db:
                molts = await list_molts(db, session_id_str[0] if session_id_str else "", limit=20)
            if not molts:
                print("No molts for this session.")
            else:
                print(f"  {'#':>3}  {'ID':<14} {'Time':<10} {'Method':<6} {'Files':<5}  Description")
                print("  " + "-" * 70)
                for i, m in enumerate(molts, 1):
                    ts = m["created_at"][:16] if m["created_at"] else ""
                    desc = m["description"]
                    print(f"  {i:>3}  {m['molt_id']:<14} {ts:<10} {m['method']:<6} {m['file_count']:<5}  {desc}")

        elif subcmd == "show":
            molt_id = parts[1] if len(parts) > 1 else ""
            if not molt_id:
                print("Usage: /molt show <molt_id>")
            else:
                files = await list_molt_files(molt_id) if molt_id else []
                if not files:
                    print(f"Molt {molt_id} not found")
                else:
                    print(f"Molt: {molt_id}")
                    diff_files = [f for f in files if f == "diff.txt"]
                    if diff_files:
                        diff_path = context.workspace.resolve() / ".crabagent" / "molts" / molt_id / "diff.txt"
                        if diff_path.exists():
                            console.print(f"\n[diff]{diff_path.read_text()[:2000]}[/diff]")

        elif subcmd == "rollback":
            molt_id = parts[1] if len(parts) > 1 else ""
            if not molt_id:
                print("Usage: /molt rollback <molt_id>")
            else:
                files = await list_molt_files(molt_id) if molt_id else []
                if not files:
                    print(f"Molt {molt_id} not found")
                else:
                    actual = [f for f in files if f != "diff.txt"]
                    print(f"Restoring {len(actual)} files from {molt_id}:")
                    for f in actual:
                        print(f"  - {f}")
                    print("Continue? [y/N] ", end="", flush=True)
                    answer = input().strip().lower()
                    if answer == "y":
                        restored = await rollback(molt_id, context.workspace.resolve())
                        print(f"\u2705 Rolled back to {molt_id} ({len(restored)} files restored)")
                    else:
                        print("Cancelled.")

        elif subcmd == "prune":
            from crabagent.core.molt.store import prune_molts

            n = await prune_molts()
            print(f"Pruned {n} old molts.")

        else:
            print("Usage: /molt {list|show|rollback|prune}")

    elif command == "/todo":
        from crabagent.core.database import async_session_factory
        from crabagent.core.todo.store import add_todo, delete_todo, list_todos, mark_done

        parts = arg.split()
        subcmd = parts[0] if parts else "list"
        sess_id = session_id_str[0] if session_id_str else ""

        if subcmd == "list":
            filter_ = parts[1] if len(parts) > 1 else "all"
            async with async_session_factory() as db:
                items = await list_todos(db, sess_id, filter_)
            if not items:
                print("No tasks.")
            else:
                for t in items:
                    mark = "\u2705" if t["done"] else "\u2b1c"
                    print(f"  {t['id']}. {mark} {t['task']}")

        elif subcmd == "add":
            task = " ".join(parts[1:])
            if not task:
                print("Usage: /todo add <task>")
            else:
                async with async_session_factory() as db:
                    t = await add_todo(db, sess_id, task)
                print(f"\u2705 Added: {t['task']} (id={t['id']})")

        elif subcmd == "done":
            if len(parts) < 2:
                print("Usage: /todo done <id>")
            else:
                async with async_session_factory() as db:
                    ok = await mark_done(db, int(parts[1]), sess_id)
                print(f"\u2705 Task {parts[1]} done." if ok else "Not found.")

        elif subcmd == "delete":
            if len(parts) < 2:
                print("Usage: /todo delete <id>")
            else:
                async with async_session_factory() as db:
                    ok = await delete_todo(db, int(parts[1]), sess_id)
                print(f"\ud83d\uddd1\ufe0f Task {parts[1]} deleted." if ok else "Not found.")

        else:
            print("Usage: /todo {list|add|done|delete}")

    elif command == "/image":
        if not arg:
            print("Usage: /image <file_path> [message]")
            print("Example: /image ~/photo.png describe this image")
            return False

        import base64
        import mimetypes
        import os

        parts = arg.split(maxsplit=1)
        file_path = os.path.expanduser(parts[0])
        message = parts[1] if len(parts) > 1 else "Please describe this image."

        if not os.path.isfile(file_path):
            print(f"File not found: {file_path}")
            return False

        file_size = os.path.getsize(file_path)
        if file_size > 5 * 1024 * 1024:
            print(f"File too large: {file_size / 1024 / 1024:.1f}MB (max 5MB)")
            return False

        mime_type = mimetypes.guess_type(file_path)[0] or "image/png"
        if not mime_type.startswith("image/"):
            print(f"Not an image file: {mime_type}")
            return False

        with open(file_path, "rb") as f:
            b64 = base64.b64encode(f.read()).decode("utf-8")
        data_url = f"data:{mime_type};base64,{b64}"

        content_blocks = [
            {"type": "text", "text": message},
            {
                "type": "image_url",
                "image_url": {"url": data_url},
                "file_path": os.path.abspath(file_path),
                "mime": mime_type,
                "size_kb": file_size // 1024,
            },
        ]

        if conversation_id[0] and not getattr(args, "no_persist", False):
            import json as _json

            from crabagent.core.database import async_session_factory
            from crabagent.serve.services.message import save_message

            seq = len(context.messages) + 1
            async with async_session_factory() as db:
                await save_message(
                    db,
                    conversation_id=conversation_id[0],
                    sequence=seq,
                    role="user",
                    content=_json.dumps(content_blocks),
                    branch_id="main",
                )

            if first_message[0]:
                first_message[0] = False
                from crabagent.serve.services.conversation import update_conversation

                title = message[:50] + ("..." if len(message) > 50 else "")
                async with async_session_factory() as db:
                    await update_conversation(db, session_id_str[0], title=title)

        try:
            context.iteration = 0
            await run_agent(context, content_blocks)
        except KeyboardInterrupt:
            print("\n[interrupted]")
        except Exception as e:
            print(f"\nError: {e}")

        return False

    elif command == "/new":
        conv = await _init_conversation(user.id, workspace=str(context.workspace), model=context.model or "")
        context.messages.clear()
        context.iteration = 0
        context.total_tokens = 0
        conversation_id[0] = conv.id
        session_id_str[0] = conv.session_id
        first_message[0] = True
        _replace_persistence_listener(context, conv.id, 0, args)
        import os as _os

        _os.system("clear" if _os.name == "posix" else "cls")
        console.print(f"[dim]New session: {conv.session_id}[/dim]")

    else:
        print(f"Unknown command: {command}. Type /help for available commands.")

    return False


async def _handle_provider_slash(arg: str, context):
    from crabagent.core.provider_store import (
        PROVIDER_CATALOG,
        create_provider,
        delete_provider,
        get_default_provider,
        list_providers,
        set_default_provider,
    )

    sub_parts = arg.split(maxsplit=1) if arg else []
    subcmd = sub_parts[0].lower() if sub_parts else "list"
    subarg = sub_parts[1].strip() if len(sub_parts) > 1 else ""

    if subcmd == "list":
        providers = await list_providers()
        if not providers:
            print("No providers configured. Use /provider add to add one.")
            return
        default = await get_default_provider()
        default_name = default.name if default else None
        for p in providers:
            mark = " [default]" if p.name == default_name else ""
            key_preview = f"{p.api_key[:8]}..." if len(p.api_key) > 8 else p.api_key
            display = p.display_name or p.name
            print(f"  {p.name} ({display}){mark}")
            print(f"    type: {p.provider_type}  key: {key_preview}")
            if p.base_url:
                print(f"    base_url: {p.base_url}")

    elif subcmd == "add":
        print("Available provider types:")
        for key, cat in PROVIDER_CATALOG.items():
            print(f"  {key} ({cat['display_name']})")
        ptype = input("Provider type: ").strip()
        name = input("Name: ").strip()
        display = input("Display name (optional): ").strip()
        api_key = getpass.getpass("API key: ").strip()
        base_url = input("Base URL (optional): ").strip()
        if not ptype or not name or not api_key:
            print("provider type, name, and API key are required.")
            return
        try:
            existing = await list_providers()
            is_first = len(existing) == 0
            await create_provider(
                name=name,
                display_name=display or name,
                provider_type=ptype,
                api_key=api_key,
                base_url=base_url or "",
                is_default=is_first,
            )
            print(f"Provider '{name}' added.")
        except Exception as e:
            print(f"Error: {e}")

    elif subcmd == "remove":
        if not subarg:
            print("Usage: /provider remove <name>")
            return
        await delete_provider(subarg)
        print(f"Provider '{subarg}' removed.")

    elif subcmd == "set-default":
        if not subarg:
            print("Usage: /provider set-default <name>")
            return
        await set_default_provider(subarg)
        print(f"Default provider set to '{subarg}'.")

    else:
        print("Usage: /provider {list|add|remove|set-default}")


async def _handle_model_menu(context):
    models = await _fetch_models_from_provider(context.provider_name)
    if not models:
        print("No models available.")
        return
    print("Available models:")
    for i, m in enumerate(models, 1):
        mark = " *" if m == context.model else ""
        print(f"  {i:>2}. {m}{mark}")
    try:
        choice = input("Choice (number or model name, Enter to cancel): ").strip()
        if not choice:
            return
        try:
            idx = int(choice) - 1
            if 0 <= idx < len(models):
                chosen = models[idx]
            else:
                print("Invalid choice.")
                return
        except ValueError:
            chosen = choice
            if chosen not in models:
                print(f"Model '{chosen}' not in list, using anyway.")
        context.model = chosen
        settings.save_last_model(chosen)
        print(f"Model set to: {chosen}")
    except (EOFError, KeyboardInterrupt):
        pass


async def _fetch_models_from_provider(provider_name: str | None = None):
    try:
        from crabagent.core.provider_store import fetch_models, get_default_provider, get_provider

        if provider_name:
            p = await get_provider(provider_name)
        else:
            p = await get_default_provider()
        if not p:
            return []
        return await fetch_models(p.name)
    except Exception:
        return []


async def _handle_skills_slash():
    from crabagent.core.agent.skill.loader import discover_skills

    dirs = settings.skill_discovery_dirs()
    skills = discover_skills(dirs)
    if not skills:
        print("No skills found.")
        return
    for s in sorted(skills.values(), key=lambda x: x.name):
        aux = f" ({len(s.auxiliary_files)} files)" if s.auxiliary_files else ""
        print(f"  {s.name}{aux}")
        print(f"    {s.description}")


async def _handle_skill_show_slash(arg: str):
    if not arg:
        print("Usage: /skill <name>")
        return
    from crabagent.core.agent.skill.loader import discover_skills, format_skill_content

    dirs = settings.skill_discovery_dirs()
    skills = discover_skills(dirs)
    skill = skills.get(arg)
    if not skill:
        names = ", ".join(sorted(skills.keys())) if skills else "(none)"
        print(f"Skill '{arg}' not found. Available: {names}")
        return
    print(format_skill_content(skill))


def _run_build_desktop():
    """Build the desktop app package from pip-installed crabagent.

    Produces a .dmg on macOS or a .exe (NSIS installer) on Windows.
    """
    import platform
    import shutil
    import tempfile
    import subprocess
    import os
    import re

    import crabagent as _ca

    def _fix_spec_paths(spec_path: Path, pkg_dir: Path):
        """Fix PyInstaller spec paths for pip-installed layout (no src/ directory)."""
        content = spec_path.read_text("utf-8")
        content = content.replace(
            'PROJECT_ROOT = Path(os.getcwd())',
            f'PROJECT_ROOT = Path(r"{pkg_dir}")'
        )
        content = content.replace(
            'SRC = PROJECT_ROOT / "src"',
            f'SRC = Path(r"{pkg_dir}")'
        )
        content = content.replace(
            'STATIC = SRC / "crabagent" / "static"',
            'STATIC = SRC / "static"'
        )
        content = content.replace(
            'str(SRC / "crabagent" / "__main__.py")',
            'str(SRC / "__main__.py")'
        )
        content = content.replace(
            'str(SRC / "crabagent" / "runtime_hooks.py")',
            'str(SRC / "runtime_hooks.py")'
        )
        # Fix data-file paths for the flat pip package layout.
        content = content.replace(
            'SRC / "crabagent" / "VERSION"',
            'SRC / "VERSION"'
        )
        # Note: i18n JSON path is handled inside the spec itself (both layouts)
        # Fix pyproject.toml lookup — editable installs have it at pkg_dir/../../pyproject.toml
        content = content.replace(
            '_PYPROJECT = PROJECT_ROOT / "pyproject.toml"',
            f'_PYPROJECT = Path(r"{pkg_dir}") / ".." / ".." / ".." / "pyproject.toml"'
        )
        spec_path.write_text(content, "utf-8")

    is_windows = platform.system() == "Windows"
    pkg_dir = Path(_ca.__file__).parent
    electron_src = pkg_dir / "electron"
    spec_src = pkg_dir / "crabagent.spec"

    if not electron_src.exists() or not spec_src.exists():
        print("Error: Desktop build files not found. Reinstall with: pip install crabagent")
        sys.exit(1)

    work_dir = Path(tempfile.mkdtemp(prefix="crabagent-build-"))
    print(f"Working directory: {work_dir}")
    print(f"Target platform: {platform.system()}")

    try:
        # Copy the electron template WITHOUT node_modules / lock files:
        # npm install below needs a fresh install, and copying the template's
        # node_modules would turn .bin symlinks into real files (copytree
        # follows symlinks by default), breaking electron-builder's shim.
        shutil.copytree(
            electron_src, work_dir / "electron",
            ignore=shutil.ignore_patterns("node_modules", "package-lock.json", "dist-electron"),
        )
        shutil.copy2(spec_src, work_dir / "crabagent.spec")
        # Fix spec paths for pip-installed layout (no src/ directory)
        _fix_spec_paths(work_dir / "crabagent.spec", pkg_dir)

        # Generate .ico from .png for Windows builds
        if is_windows:
            icon_png = pkg_dir / "electron" / "build" / "icon.png"
            icon_ico = work_dir / "electron" / "build" / "icon.ico"
            if icon_png.exists():
                try:
                    from PIL import Image
                    img = Image.open(str(icon_png))
                    img.save(str(icon_ico), format="ICO",
                             sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
                    print("   Generated icon.ico from icon.png")
                except Exception as e:
                    print(f"   Warning: could not generate icon.ico ({e})")

        print("\n[1/4] Installing Electron dependencies...")
        # Ensure npm is reachable even when the default PATH lacks the common
        # install locations (e.g. a ~/.local node without npm shadows them).
        build_env = dict(os.environ)
        if not shutil.which("npm", path=build_env.get("PATH", "")):
            for _cand in ("/usr/local/bin", "/opt/homebrew/bin"):
                if Path(_cand, "npm").exists():
                    build_env["PATH"] = _cand + os.pathsep + build_env.get("PATH", "")
                    break
        npm_cmd = ["npm", "install", "--silent"]
        npm_result = subprocess.run(npm_cmd, cwd=str(work_dir / "electron"),
                                   capture_output=True, encoding='utf-8', errors='replace', timeout=600,
                                   env=build_env, shell=is_windows)
        if npm_result.returncode != 0:
            # Retry once: concurrent bin-linking can rarely leave broken .bin
            # shims; a fresh install pass fixes them.
            print("   npm install failed once, retrying...")
            npm_result = subprocess.run(npm_cmd, cwd=str(work_dir / "electron"),
                                        capture_output=True, encoding='utf-8', errors='replace', timeout=600,
                                        env=build_env, shell=is_windows)
        if npm_result.returncode != 0:
            print("npm install failed:", npm_result.stderr[-300:])
            sys.exit(1)
        print("   Done.")

        print("\n[2/4] Compiling Python backend with PyInstaller...")
        pyi = subprocess.run([sys.executable, "-m", "pip", "install", "pyinstaller", "onnxruntime>=1.20",
                              "onnx>=1.19", "transformers>=5,<6", "torch>=2.8", "-q"],
                             capture_output=True, timeout=600)
        if pyi.returncode:
            print("Desktop build dependencies failed:", pyi.stderr.decode(errors="replace")[-400:])
            sys.exit(1)
        pyi_result = subprocess.run(["pyinstaller", str(work_dir / "crabagent.spec"), "--clean", "--noconfirm"],
                                   capture_output=True, encoding='utf-8', errors='replace', timeout=600,
                                   cwd=str(work_dir), shell=is_windows)
        if pyi_result.returncode != 0:
            print("PyInstaller failed:", pyi_result.stderr[-400:])
            sys.exit(1)
        print("   Done.")

        print("\n[3/4] Assembling app bundle...")
        resources_dir = work_dir / "electron" / "resources"
        resources_dir.mkdir(exist_ok=True)

        if is_windows:
            # PyInstaller onedir: dist/crabagent-backend/ (directory with exe + DLLs)
            backend_dir = work_dir / "dist" / "crabagent-backend"
            if backend_dir.exists():
                dest = resources_dir / "crabagent-backend"
                if dest.exists():
                    shutil.rmtree(dest)
                shutil.copytree(backend_dir, dest)
                print(f"   Copied backend directory ({sum(f.stat().st_size for f in dest.rglob('*') if f.is_file()) // 1024 // 1024} MB)")
            else:
                # Fallback: single exe
                backend_exe = work_dir / "dist" / "crabagent-backend.exe"
                if backend_exe.exists():
                    shutil.copy2(backend_exe, resources_dir / "crabagent-backend.exe")
                else:
                    print(f"Error: Backend binary not found in {work_dir / 'dist'}")
                    sys.exit(1)
        else:
            # macOS: onedir mode — copy entire directory
            backend_dir = work_dir / "dist" / "crabagent-backend"
            if backend_dir.is_dir():
                dest = resources_dir / "crabagent-backend"
                if dest.exists():
                    shutil.rmtree(dest)
                shutil.copytree(backend_dir, dest)
                print(f"   Copied backend directory ({sum(f.stat().st_size for f in dest.rglob('*') if f.is_file()) // 1024 // 1024} MB)")
            else:
                # Fallback: single binary (legacy onefile mode)
                backend_bin = work_dir / "dist" / "crabagent-backend"
                shutil.copy2(backend_bin, resources_dir / "crabagent-backend")
        print("   Done.")

        print("\n[4/4] Building Electron installer...")
        eb_target = "--win" if is_windows else "--mac"
        eb_args = ["npx", "electron-builder", eb_target]
        if is_windows:
            eb_args.append("--config.win.sign=false")
        else:
            # macOS: strip existing signatures from embedded Python.framework and
            # disable code signing entirely to avoid ad-hoc signing failures with
            # the nested Python framework.
            python_bin = resources_dir / "crabagent-backend" / "_internal" / "Python.framework"
            if python_bin.exists():
                try:
                    # Replace root Python binary with symlink to avoid
                    # "bundle format is ambiguous" codesign error
                    root_python = python_bin / "Python"
                    versions_python = python_bin / "Versions" / "Current" / "Python"
                    if root_python.exists() and not root_python.is_symlink():
                        root_python.unlink()
                        root_python.symlink_to("Versions/Current/Python")
                except Exception as e:
                    print(f"   Warning: Could not fix Python.framework structure: {e}")
            eb_args.append("--config.mac.identity=null")
        env = {**build_env, "CSC_IDENTITY_AUTO_DISCOVERY": "false"}
        electron_result = subprocess.run(
            eb_args,
            cwd=str(work_dir / "electron"), capture_output=True, encoding='utf-8', errors='replace', timeout=900,
            env=env, shell=is_windows,
        )
        if is_windows:
            # On Windows, code signing may fail due to permissions but app is still built
            dist_dir = work_dir / "electron" / "dist-electron"
            app_dirs = list(dist_dir.glob("win-unpacked"))
            if not app_dirs:
                print("Electron build failed:", electron_result.stderr[-400:])
                sys.exit(1)
        else:
            if electron_result.returncode != 0:
                print("Electron build failed:", electron_result.stderr[-400:])
                sys.exit(1)
        print("   Done.")

        dist_dir = work_dir / "electron" / "dist-electron"
        if is_windows:
            # Look for installer exe or unpacked app dir
            exe_installers = list(dist_dir.glob("*.exe"))
            if exe_installers:
                for exe in exe_installers:
                    size_mb = exe.stat().st_size // 1024 // 1024
                    print(f"\n  ✅ Build complete: {exe}")
                    print(f"     Size: {size_mb} MB")
                    print(f"     Open with: start {exe}")
            else:
                app_dirs = list(dist_dir.glob("win-unpacked"))
                if app_dirs:
                    exe_files = list(app_dirs[0].glob("*.exe"))
                    for exe in exe_files:
                        size_mb = exe.stat().st_size // 1024 // 1024
                        print(f"\n  ✅ Build complete: {exe}")
                        print(f"     Size: {size_mb} MB")
                        print(f"     Open with: start {exe}")
                else:
                    print(f"\n  ✅ Build complete. Check: {dist_dir}")
        else:
            dmg_files = list(dist_dir.glob("*.dmg"))
            if dmg_files:
                for dmg in dmg_files:
                    size_mb = dmg.stat().st_size // 1024 // 1024
                    print(f"\n✅ Build complete: {dmg}")
                    print(f"   Size: {size_mb} MB")
                    print(f"   Install: open {dmg}")
            else:
                dist_dirs = list(dist_dir.glob("*.app"))
                if dist_dirs:
                    size_result = subprocess.run(
                        ["du", "-sh", str(dist_dirs[0])],
                        capture_output=True, text=True
                    )
                    size = size_result.stdout.strip()
                    print(f"\n✅ Build complete: {dist_dirs[0]}")
                    print(f"   Size: {size}")
                    print(f"   Open with: open {dist_dirs[0]}")
                else:
                    print(f"\n  ✅ Build complete. Check: {dist_dir}")

    except Exception as e:
        print(f"\nBuild failed: {e}")
        sys.exit(1)
    finally:
        print(f"\nBuild directory: {work_dir}")


async def _change_admin_password():
    from crabagent.core.auth_utils import hash_password, verify_password
    from crabagent.core.database import async_session_factory
    from crabagent.serve.services.auth import get_user_by_username

    if not sys.stdin.isatty():
        raise SystemExit("Interactive terminal required")
    async with async_session_factory() as db:
        user = await get_user_by_username(db, "admin")
        if not user or not verify_password(getpass.getpass("Current password: "), user.password_hash):
            raise SystemExit("Invalid credentials")
        new = getpass.getpass("New password: ")
        if not 12 <= len(new.encode()) <= 72 or new != getpass.getpass("Repeat new password: "):
            raise SystemExit("Passwords must match (12–72 UTF-8 bytes)")
        user.password_hash = hash_password(new)
        await db.commit()
        print("Password changed. Rotate CRAB_JWT_SECRET to invalidate existing sessions.")


def _run_serve(args):
    try:
        import uvicorn
    except ImportError:
        print("Error: 'serve' mode dependencies not found.")
        print("Install with: pip install crabagent")
        sys.exit(1)

    from crabagent.serve.app import create_app

    app = create_app()
    import os
    if os.environ.pop("CRAB_LINK_PARENT", None) == str(os.getppid()):
        from crabagent.cli.link_update import SWITCH
        server = uvicorn.Server(uvicorn.Config(app, host=args.host, port=args.port, timeout_graceful_shutdown=8))
        app.state.link_approval_hash = os.environ.pop("CRAB_LINK_APPROVAL_HASH", "")
        app.state.link_server = server
        server.run()
        if getattr(app.state, "link_switch", False):
            raise SystemExit(SWITCH)
        return
    uvicorn.run(app, host=args.host, port=args.port)


if __name__ == "__main__":
    main()
