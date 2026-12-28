import io
import json
import os
import unittest
from base64 import b64decode
from unittest.mock import patch
from urllib.parse import parse_qs

from scripts import strava_exchange


class StravaExchangeTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.dict(os.environ, STRAVA_CLIENT_ID="123", STRAVA_CLIENT_SECRET="server-only",
                                     STRAVA_OWNER="test-owner"))
        self.https = self.enterContext(patch.object(strava_exchange, "HTTPSConnection"))
        self.connection = self.https.return_value
        self.upstream = self.connection.getresponse.return_value.__enter__.return_value
        self.upstream.status = 200
        self.upstream.getheader.return_value = "application/json; charset=utf-8"
        self.tokens = {"access_token": "access", "refresh_token": "new", "expires_at": 4_000_000_000}
        self.upstream.read.return_value = json.dumps(self.tokens | {"athlete": {"id": 123}}).encode()

    def call(self, body=b'{"code":"one-time"}', **overrides):
        env = {"REQUEST_METHOD": "POST", "PATH_INFO": "/strava/token", "wsgi.url_scheme": "https",
               "REMOTE_USER": "test-owner",
               "CONTENT_TYPE": "application/json", "CONTENT_LENGTH": str(len(body)),
               "wsgi.input": io.BytesIO(body)} | overrides
        response = {}

        def start(status, headers):
            response.update(status=int(status.split()[0]), headers=dict(headers))

        data = b"".join(strava_exchange.application(env, start))
        self.assertEqual(response["headers"]["Cache-Control"], "no-store")
        self.assertFalse(any(k.lower().startswith("access-control-") for k in response["headers"]))
        self.assertEqual(int(response["headers"]["Content-Length"]), len(data))
        return response["status"], json.loads(data) if data else None

    def test_grants_and_rotated_refresh_token(self):
        for key, grant in [("code", "authorization_code"), ("refresh_token", "refresh_token")]:
            body = json.dumps({key: "old+&="}).encode()
            self.assertEqual(self.call(body), (200, self.tokens))
            self.https.assert_called_with("www.strava.com", timeout=10)
            method, path, payload, headers = self.connection.request.call_args.args
            self.assertEqual((method, path), ("POST", "/oauth/token"))
            self.assertEqual(headers["Content-Type"], "application/x-www-form-urlencoded")
            self.assertEqual(parse_qs(payload), {"client_id": ["123"], "client_secret": ["server-only"],
                                                "grant_type": [grant], key: ["old+&="]})
            self.connection.close.assert_called()
            self.upstream.read.assert_called_with(65537)

    def test_revoke_accepts_only_refresh_token_and_returns_empty_success(self):
        path = "/strava/revoke"
        body = b'{"refresh_token":"rotate+&="}'
        self.assertEqual(self.call(PATH_INFO=path), (400, {}))
        self.https.assert_not_called()
        self.upstream.read.return_value = b""
        self.assertEqual(self.call(body, PATH_INFO=path), (200, None))
        self.https.assert_called_once_with("www.strava.com", timeout=10)
        method, endpoint, payload, headers = self.connection.request.call_args.args
        self.assertEqual((method, endpoint), ("POST", "/oauth/revoke"))
        self.assertEqual(parse_qs(payload), {"token": ["rotate+&="]})
        scheme, credentials = headers["Authorization"].split()
        self.assertEqual(scheme, "Basic")
        self.assertEqual(b64decode(credentials), b"123:server-only")
        self.upstream.read.assert_called_once_with(1)
        self.upstream.read.return_value = b"unexpected"
        self.assertEqual(self.call(body, PATH_INFO=path), (502, {}))
        self.upstream.status = 401
        self.assertEqual(self.call(body, PATH_INFO=path), (400, {}))

    def test_conflicting_token_scopes_never_reach_the_phone(self):
        for body in (b'{"code":"grant"}', b'{"refresh_token":"refresh"}'):
            for scope in ("activity:read", "activity:write,activity:read", "read", "", None):
                self.upstream.read.return_value = json.dumps(self.tokens | {"scope": scope}).encode()
                self.assertEqual(self.call(body), (502, {}))
            self.upstream.read.return_value = json.dumps(self.tokens | {"scope": "activity:write"}).encode()
            self.assertEqual(self.call(body), (200, self.tokens))

    def test_reject_invalid_input_before_network(self):
        self.assertEqual(self.call(REMOTE_USER="other", HTTP_REMOTE_USER="test-owner"), (403, {}))
        with patch.dict(os.environ, STRAVA_OWNER=""):
            self.assertEqual(self.call(REMOTE_USER=""), (403, {}))
        for body in (b'{}', b'[]', b'{', b'{"code":null}', b'{"code":42}', b'{"code":"a b"}',
                     b'{"code":"abc","code":"def"}', b'{"code":"x","refresh_token":"y"}',
                     b'{"client_secret":"override"}', b'{"refresh_token":""}', b'\xff'):
            self.assertEqual(self.call(body), (400, {}))
        for fields in ({"wsgi.url_scheme": "http", "HTTP_X_FORWARDED_PROTO": "https"},
                       {"PATH_INFO": "/"}, {"REQUEST_METHOD": "GET"}, {"QUERY_STRING": "code=x"},
                       {"CONTENT_TYPE": "text/plain"}, {"CONTENT_LENGTH": "8193"},
                       {"CONTENT_LENGTH": "512"}, {"CONTENT_LENGTH": "-1"}):
            self.assertGreaterEqual(self.call(**fields)[0], 400)
        del os.environ["STRAVA_CLIENT_SECRET"]
        self.assertEqual(self.call(), (503, {}))
        self.https.assert_not_called()

    def test_malformed_or_expired_response_is_private(self):
        for data in (b"invalid", b"[]", b" " * 65537,
                     json.dumps(self.tokens | {"access_token": ""}).encode(),
                     json.dumps(self.tokens | {"expires_at": True}).encode(),
                     json.dumps(self.tokens | {"expires_at": 1}).encode(),
                     b'{"access_token":"access","expires_at":4000000000}'):
            self.upstream.read.return_value = data
            self.assertEqual(self.call(), (502, {}))
        self.upstream.getheader.return_value = "text/html"
        self.upstream.read.return_value = json.dumps(self.tokens).encode()
        self.assertEqual(self.call(), (502, {}))

    def test_no_redirect_retry_or_error_details(self):
        self.upstream.status = 307
        self.assertEqual(self.call(), (502, {}))
        self.connection.request.assert_called_once()
        self.upstream.read.assert_not_called()
        self.connection.request.side_effect = TimeoutError("server-only")
        self.assertEqual(self.call(), (502, {}))
        self.assertEqual(self.connection.close.call_count, 2)
