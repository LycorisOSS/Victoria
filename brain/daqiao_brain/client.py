#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import socket
import threading
import time
from typing import Optional

from .engine import AssistantEngine
from .protocol import IPCMessage


class DaemonClient:
    def __init__(
        self,
        engine: AssistantEngine,
        host: str = "127.0.0.1",
        port: int = 48123,
    ):
        self.engine = engine
        self.host = host
        self.port = port
        self._sock: Optional[socket.socket] = None
        self._running = False
        self._thread: Optional[threading.Thread] = None

    def start(self, auto_reconnect: bool = True) -> None:
        self._running = True
        self._thread = threading.Thread(
            target=self._run_loop, args=(auto_reconnect,), daemon=True
        )
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        if self._sock:
            try:
                self._sock.close()
            except OSError:
                pass

    def _run_loop(self, auto_reconnect: bool) -> None:
        while self._running:
            try:
                self._sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                self._sock.connect((self.host, self.port))
                self._send_message(
                    IPCMessage("client_hello", {"client": "daqiao-brain"})
                )
                self._read_stream(self._sock)
            except (ConnectionRefusedError, OSError):
                if not auto_reconnect or not self._running:
                    break
                time.sleep(1.0)
            finally:
                if self._sock:
                    try:
                        self._sock.close()
                    except OSError:
                        pass
                    self._sock = None

    def _send_message(self, msg: IPCMessage) -> None:
        if self._sock:
            self._sock.sendall(msg.to_line())

    def _read_stream(self, sock: socket.socket) -> None:
        f = sock.makefile("r", encoding="utf-8")
        for line in f:
            if not self._running:
                break
            msg = IPCMessage.from_line(line)
            if not msg:
                continue
            self._handle_message(msg)

    def _handle_message(self, msg: IPCMessage) -> None:
        if msg.msg_type == "ping":
            self._send_message(IPCMessage("pong", {}))
        elif msg.msg_type in ("utterance_transcribed", "text_query"):
            query = msg.payload.get("text", "")
            if query:
                result = self.engine.process_query(query)
                self._send_message(
                    IPCMessage(
                        "assistant_response",
                        {
                            "query": result.query,
                            "response": result.response,
                            "source": result.source,
                            "latency_ms": result.latency_ms,
                        },
                    )
                )
