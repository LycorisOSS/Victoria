#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import logging
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Callable, Dict, Optional

logger = logging.getLogger("victoria.auth")

DEFAULT_GOOGLE_SCOPE = "https://www.googleapis.com/auth/generative-language"


def initiate_google_device_flow(
    client_id: str = "",
    scope: str = DEFAULT_GOOGLE_SCOPE,
) -> Dict[str, Any]:
    cid = client_id or os.environ.get("GOOGLE_CLIENT_ID", "")
    if not cid:
        return {
            "success": False,
            "error": "No Google Client ID configured. Enter Gemini API Key directly.",
        }

    url = "https://oauth2.googleapis.com/device/code"
    data = urllib.parse.urlencode({"client_id": cid, "scope": scope}).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=10.0) as resp:
            if resp.status == 200:
                payload = json.loads(resp.read().decode("utf-8"))
                payload["success"] = True
                return payload
    except Exception as e:
        logger.warning("Failed to initiate Google device code flow: %s", e)
        return {"success": False, "error": str(e)}

    return {"success": False, "error": "Unknown error initiating device flow"}


def poll_google_device_token(
    client_id: str,
    client_secret: str,
    device_code: str,
    interval: int = 5,
    timeout: int = 300,
    on_success: Optional[Callable[[Dict[str, Any]], None]] = None,
    stop_event: Optional[threading.Event] = None,
) -> Optional[Dict[str, Any]]:
    token_url = "https://oauth2.googleapis.com/token"
    start_time = time.time()
    poll_interval = max(3, interval)

    while time.time() - start_time < timeout:
        if stop_event is not None:
            if stop_event.wait(poll_interval):
                return None
        else:
            time.sleep(poll_interval)
        data = urllib.parse.urlencode(
            {
                "client_id": client_id,
                "client_secret": client_secret,
                "device_code": device_code,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            }
        ).encode("utf-8")

        req = urllib.request.Request(
            token_url,
            data=data,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
            method="POST",
        )

        try:
            with urllib.request.urlopen(req, timeout=8.0) as resp:
                if resp.status == 200:
                    payload = json.loads(resp.read().decode("utf-8"))
                    if on_success:
                        on_success(payload)
                    return payload
        except urllib.error.HTTPError as e:
            try:
                err_body = json.loads(e.read().decode("utf-8"))
                err = err_body.get("error", "")
                if err == "authorization_pending":
                    continue
                elif err == "slow_down":
                    poll_interval += 5
                    continue
                else:
                    logger.warning("Google device auth error: %s", err)
                    break
            except Exception:
                break
        except Exception as e:
            logger.warning("Exception during Google token polling: %s", e)
            break

    return None


def refresh_google_access_token(
    client_id: str,
    client_secret: str,
    refresh_token: str,
) -> Optional[str]:
    if not client_id or not refresh_token:
        return None

    data = urllib.parse.urlencode(
        {
            "client_id": client_id,
            "client_secret": client_secret,
            "refresh_token": refresh_token,
            "grant_type": "refresh_token",
        }
    ).encode("utf-8")
    req = urllib.request.Request(
        "https://oauth2.googleapis.com/token",
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=8.0) as resp:
            if resp.status == 200:
                payload = json.loads(resp.read().decode("utf-8"))
                return payload.get("access_token")
    except Exception as exc:
        logger.warning("Failed to refresh Google access token: %s", exc)
    return None


def build_spotify_auth_url(
    client_id: str, redirect_uri: str, state: Optional[str] = None
) -> str:
    params = {
        "client_id": client_id,
        "response_type": "code",
        "redirect_uri": redirect_uri,
        "scope": (
            "user-read-playback-state user-modify-playback-state "
            "user-read-currently-playing playlist-read-private "
            "playlist-read-collaborative user-read-recently-played "
            "user-library-read"
        ),
    }
    if state:
        params["state"] = state
    return f"https://accounts.spotify.com/authorize?{urllib.parse.urlencode(params)}"


def exchange_spotify_code(
    client_id: str, client_secret: str, code: str, redirect_uri: str
) -> Optional[Dict[str, Any]]:
    """Exchange a Spotify OAuth authorization code for tokens."""
    fields = {
        "grant_type": "authorization_code",
        "code": code,
        "redirect_uri": redirect_uri,
    }
    headers = {"Content-Type": "application/x-www-form-urlencoded"}
    if client_secret:
        import base64

        b64 = base64.b64encode(f"{client_id}:{client_secret}".encode("utf-8")).decode(
            "utf-8"
        )
        headers["Authorization"] = f"Basic {b64}"
    else:
        fields["client_id"] = client_id
    req = urllib.request.Request(
        "https://accounts.spotify.com/api/token",
        data=urllib.parse.urlencode(fields).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            if resp.status == 200:
                return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        logger.warning("Failed to exchange Spotify auth code: %s", exc)
    return None
