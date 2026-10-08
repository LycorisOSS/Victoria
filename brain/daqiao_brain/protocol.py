#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
from dataclasses import asdict, dataclass
from typing import Any, Dict, Optional


@dataclass
class IPCMessage:
    msg_type: str
    payload: Dict[str, Any]

    def to_line(self) -> bytes:
        data = {"type": self.msg_type, **self.payload}
        return json.dumps(data, separators=(",", ":")).encode("utf-8") + b"\n"

    @classmethod
    def from_line(cls, line: str | bytes) -> Optional["IPCMessage"]:
        if isinstance(line, bytes):
            line = line.decode("utf-8")
        line = line.strip()
        if not line:
            return None
        raw = json.loads(line)
        msg_type = raw.pop("type", "unknown")
        return cls(msg_type=msg_type, payload=raw)
