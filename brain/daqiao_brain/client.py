#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import socket
import threading
import time
from typing import Optional

from .engine import AssistantEngine
from .protocol import IPCMessage
from .speech import BaseSTTEngine, BaseTTSEngine


class DaemonClient:
    def __init__(
        self,
        engine: AssistantEngine,
        host: str = "127.0.0.1",
        port: int = 48123,
        tts_engine: Optional[BaseTTSEngine] = None,
        stt_engine: Optional[BaseSTTEngine] = None,
    ):
        self.engine = engine
        self.host = host
        self.port = port
        self.tts_engine = tts_engine
        self.stt_engine = stt_engine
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
                self._process_and_reply(query)
        elif msg.msg_type == "utterance_audio":
            b64_data = msg.payload.get("data_base64", "")
            if b64_data and self.stt_engine:
                try:
                    audio_bytes = base64.b64decode(b64_data)
                    transcribed = self.stt_engine.transcribe_bytes(audio_bytes)
                    if transcribed:
                        self._process_and_reply(transcribed)
                except Exception:
                    pass

    def _process_and_reply(self, query: str) -> None:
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
        if hasattr(self.engine, "spotify_client") and self.engine.spotify_client:
            state = self.engine.spotify_client.get_playback_state()
            self._send_message(IPCMessage("media_status", state.to_dict()))
        if self.tts_engine:
            threading.Thread(
                target=self._synthesize_and_play,
                args=(result.response,),
                daemon=True,
            ).start()

    def _synthesize_and_play(self, text: str) -> None:
        if not self.tts_engine:
            return
        # Direct audio output if available
        self.tts_engine.speak(text)
        # Also broadcast audio frame to daemon over IPC
        audio_bytes = self.tts_engine.synthesize_to_bytes(text)
        if audio_bytes and self._sock:
            b64 = base64.b64encode(audio_bytes).decode("ascii")
            self._send_message(
                IPCMessage(
                    "play_audio",
                    {
                        "stream_id": f"tts_{int(time.time())}",
                        "format": "wav",
                        "data_base64": b64,
                    },
                )
            )
