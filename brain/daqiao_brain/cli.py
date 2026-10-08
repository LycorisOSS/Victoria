#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import argparse
import time

from .client import DaemonClient
from .config import AppConfig
from .db import AssistantDB
from .engine import AssistantEngine
from .llm import (
    GeminiProvider,
    MockLocalProvider,
    MultiProviderRouter,
    OpenAICompatibleProvider,
)


def build_engine(db_path: str = "daqiao.db") -> AssistantEngine:
    db = AssistantDB(db_path=db_path)
    router = MultiProviderRouter()

    # Register providers based on available environment variables
    import os

    has_cloud = False
    if os.environ.get("GEMINI_API_KEY"):
        router.add_provider(GeminiProvider())
        has_cloud = True
    if os.environ.get("OPENAI_API_KEY"):
        router.add_provider(OpenAICompatibleProvider())
        has_cloud = True
    if os.environ.get("GROQ_API_KEY"):
        router.add_provider(
            OpenAICompatibleProvider(
                name="groq",
                api_key=os.environ["GROQ_API_KEY"],
                base_url="https://api.groq.com/openai/v1",
                model="llama-3.3-70b-versatile",
            )
        )
        has_cloud = True

    if not has_cloud:
        router.add_provider(MockLocalProvider())

    return AssistantEngine(db=db, router=router)


def main() -> None:
    parser = argparse.ArgumentParser(description="Daqiao Brain Assistant Service")
    parser.add_argument("--config", help="Path to daqiao.toml configuration file")
    subparsers = parser.add_subparsers(dest="command")

    # Interactive REPL
    subparsers.add_parser("repl", help="Start interactive CLI conversation")

    # Connect to Rust Daemon
    daemon_parser = subparsers.add_parser(
        "connect", help="Connect to running audio daemon"
    )
    daemon_parser.add_argument("--host", default=None, help="Daemon host address")
    daemon_parser.add_argument("--port", type=int, default=None, help="Daemon port")

    args = parser.parse_args()
    config = AppConfig.find_and_load(args.config)

    engine = build_engine(db_path=config.brain.db_path)

    if args.command == "repl" or args.command is None:
        print("Daqiao Brain Interactive REPL (type 'exit' to quit)")
        session_id = "cli_session"
        while True:
            try:
                query = input("\nUser > ").strip()
                if not query:
                    continue
                if query.lower() in ("exit", "quit"):
                    break
                res = engine.process_query(query, session_id=session_id)
                print(f"Assistant [{res.source}] > {res.response}")
            except (KeyboardInterrupt, EOFError):
                break
    elif args.command == "connect":
        host = args.host or config.daemon.host
        port = args.port or config.daemon.port
        print(f"Connecting to audio daemon at {host}:{port}...")
        client = DaemonClient(engine=engine, host=host, port=port)
        client.start()
        try:
            while True:
                time.sleep(1)
        except KeyboardInterrupt:
            client.stop()


if __name__ == "__main__":
    main()
