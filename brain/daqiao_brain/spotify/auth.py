#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import hashlib
import secrets
import urllib.parse
from typing import Dict, Optional, Tuple

SPOTIFY_SCOPES = (
    "streaming "
    "user-read-playback-state "
    "user-modify-playback-state "
    "user-library-read "
    "user-library-modify "
    "user-top-read "
    "user-read-recently-played "
    "playlist-read-private"
)

AUTHORIZE_URL = "https://accounts.spotify.com/authorize"
TOKEN_URL = "https://accounts.spotify.com/api/token"


def generate_pkce_pair() -> Tuple[str, str]:
    verifier = secrets.token_urlsafe(64)
    digest = hashlib.sha256(verifier.encode("utf-8")).digest()
    challenge = base64.urlsafe_b64encode(digest).decode("ascii").rstrip("=")
    return verifier, challenge


def build_authorize_url(
    client_id: str,
    redirect_uri: str,
    challenge: str,
    state: str,
) -> str:
    query = urllib.parse.urlencode(
        {
            "client_id": client_id,
            "response_type": "code",
            "redirect_uri": redirect_uri,
            "scope": SPOTIFY_SCOPES,
            "code_challenge_method": "S256",
            "code_challenge": challenge,
            "state": state,
        }
    )
    return f"{AUTHORIZE_URL}?{query}"


def parse_callback_url(callback_url: str) -> Optional[Dict[str, str]]:
    raw = (callback_url or "").strip()
    if not raw:
        return None

    parsed = urllib.parse.urlparse(raw)
    params = urllib.parse.parse_qs(parsed.query)
    if not params:
        return None

    result: Dict[str, str] = {}
    for key in ("code", "state", "error"):
        values = params.get(key)
        if values:
            result[key] = values[0]
    return result or None
