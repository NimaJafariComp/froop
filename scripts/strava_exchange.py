"""Private WSGI app. Require owner-only ingress with trusted TLS, rate limits and no request logging."""
import json
import os
import re
import time
from base64 import b64encode
from contextlib import closing
from http import HTTPStatus
from http.client import HTTPException, HTTPSConnection
from urllib.parse import urlencode


def _unique(pairs):
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise ValueError
    return fields


def _json(data):
    fields = json.loads(data.decode("utf-8"), object_pairs_hook=_unique)
    if not isinstance(fields, dict):
        raise ValueError
    return fields


def _token(value):
    return isinstance(value, str) and re.fullmatch(r"[!-~]{1,2048}", value)


def _json_type(value):
    return value.partition(";")[0].strip().lower() == "application/json"


def _exchange(env):
    if env.get("wsgi.url_scheme") != "https":
        return 403, {}
    # The private gateway supplies the authenticated identity, never a client header.
    owner = os.getenv("STRAVA_OWNER", "")
    if not owner or env.get("REMOTE_USER") != owner:
        return 403, {}
    path = env.get("PATH_INFO")
    if path not in ("/strava/token", "/strava/revoke"):
        return 404, {}
    if env.get("REQUEST_METHOD") != "POST":
        return 405, {}
    if not _json_type(env.get("CONTENT_TYPE", "")):
        return 415, {}
    length = env.get("CONTENT_LENGTH", "")
    if env.get("QUERY_STRING") or not re.fullmatch(r"[0-9]{1,4}", length) or not 0 < int(length) <= 8192:
        return 400, {}
    try:
        body = env["wsgi.input"].read(int(length))
        if len(body) != int(length):
            return 400, {}
        fields = _json(body)
    except (OSError, ValueError, RecursionError):
        return 400, {}
    revoke = path == "/strava/revoke"
    if fields.keys() == {"refresh_token"}:
        grant, value = "refresh_token", fields["refresh_token"]
    elif not revoke and fields.keys() == {"code"}:
        grant, value = "authorization_code", fields["code"]
    else:
        return 400, {}
    if not _token(value):
        return 400, {}

    client_id = os.getenv("STRAVA_CLIENT_ID", "")
    secret = os.getenv("STRAVA_CLIENT_SECRET")
    if not re.fullmatch(r"[0-9]{1,20}", client_id) or not _token(secret):
        return 503, {}
    headers = {"Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"}
    if revoke:
        endpoint = "/oauth/revoke"
        headers["Authorization"] = "Basic " + b64encode(f"{client_id}:{secret}".encode()).decode()
        payload = urlencode({"token": value})
    else:
        endpoint = "/oauth/token"
        payload = urlencode(dict(fields, client_id=client_id, client_secret=secret, grant_type=grant))
    try:
        # HTTPSConnection verifies the host and never follows a redirect with the credentials.
        with closing(HTTPSConnection("www.strava.com", timeout=10)) as connection:
            connection.request("POST", endpoint, payload, headers)
            with connection.getresponse() as response:
                if response.status in (400, 401):
                    return 400, {}
                if response.status != 200:
                    return 502, {}
                if revoke:
                    return (502, {}) if response.read(1) else (200, None)
                if not _json_type(response.getheader("Content-Type", "")):
                    return 502, {}
                data = response.read(65537)
                if len(data) > 65536:
                    return 502, {}
                result = _json(data)
    except (HTTPException, OSError, ValueError, RecursionError):
        return 502, {}
    # Never strip a conflicting grant from a token or refresh response.
    if "scope" in result and result["scope"] != "activity:write":
        return 502, {}
    expires = result.get("expires_at")
    if (not _token(result.get("access_token")) or not _token(result.get("refresh_token"))
            or type(expires) is not int or not time.time() < expires < 2**63):
        return 502, {}
    return 200, {key: result[key] for key in ("access_token", "refresh_token", "expires_at")}


def application(environ, start_response):
    status, fields = _exchange(environ)
    body = b"" if fields is None else json.dumps(fields).encode()
    headers = [("Content-Type", "application/json"), ("Content-Length", str(len(body))),
               ("Cache-Control", "no-store")]
    if status == 405:
        headers.append(("Allow", "POST"))
    start_response(f"{status} {HTTPStatus(status).phrase}", headers)
    return [body]
