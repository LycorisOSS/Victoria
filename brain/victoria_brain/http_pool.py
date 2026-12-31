#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import io
import threading
import urllib.error
from contextlib import contextmanager
from typing import Dict, Iterator, Optional

import requests
from requests.adapters import HTTPAdapter

_LOCAL = threading.local()


def get_session() -> requests.Session:
    session = getattr(_LOCAL, "session", None)
    if session is None:
        session = requests.Session()
        adapter = HTTPAdapter(pool_connections=8, pool_maxsize=16)
        session.mount("https://", adapter)
        session.mount("http://", adapter)
        _LOCAL.session = session
    return session


class PooledResponse:
    def __init__(self, resp: requests.Response) -> None:
        self._resp = resp

    def read(self) -> bytes:
        return self._resp.content

    def __iter__(self) -> Iterator[bytes]:
        return self._resp.iter_lines(chunk_size=64)

    def close(self) -> None:
        self._resp.close()

    def __enter__(self) -> "PooledResponse":
        return self

    def __exit__(self, *args) -> None:
        self.close()


@contextmanager
def post(
    url: str,
    *,
    data: bytes,
    headers: Optional[Dict[str, str]] = None,
    timeout: float = 10.0,
    stream: bool = False,
) -> Iterator[PooledResponse]:
    resp = get_session().post(
        url,
        data=data,
        headers=headers,
        timeout=timeout,
        stream=stream,
    )
    try:
        if resp.status_code >= 400:
            body = resp.content
            raise urllib.error.HTTPError(
                url,
                resp.status_code,
                resp.reason or "",
                resp.headers,  # type: ignore[arg-type]
                io.BytesIO(body),
            )
        yield PooledResponse(resp)
    finally:
        resp.close()
