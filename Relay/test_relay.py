#!/usr/bin/env python3
"""Tests the relay end to end on this machine, with no real Apple server or phone involved.

It starts PHP's built-in web server on the relay, plus a stand-in for Apple's push service that
checks every request the way Apple would (a valid ES256 token, the right headers, the right
payload) and can be told to answer with the errors Apple really sends.

usage: test_relay.py            (needs `php` and the `cryptography` package)
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature, encode_dss_signature

HERE = os.path.dirname(os.path.abspath(__file__))
TEAM, KEY_ID, TOPIC = "TESTTEAM12", "TESTKEYID1", "com.example.voxodon"
APNS_PORT, RELAY_PORT = 8791, 8792

signing_key = ec.generate_private_key(ec.SECP256R1())          # the (fake) Apple .p8 key
vapid_key = ec.generate_private_key(ec.SECP256R1())            # the Mastodon server's VAPID key
other_key = ec.generate_private_key(ec.SECP256R1())            # some other server's key
ORIGIN = f"http://127.0.0.1:{8792}"


def public_b64(key):
    raw = key.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def vapid_header(sign_with=None, k=None, aud=None, exp=None, tamper=False):
    """An Authorization header like the one a Mastodon server sends with every push."""
    sign_with = sign_with or vapid_key
    head = base64.urlsafe_b64encode(json.dumps({"typ": "JWT", "alg": "ES256"}).encode()).decode().rstrip("=")
    claims = {"aud": aud or ORIGIN, "exp": exp or int(time.time()) + 43200, "sub": "mailto:admin@example.com"}
    body = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    r, s = decode_dss_signature(sign_with.sign(f"{head}.{body}".encode(), ec.ECDSA(hashes.SHA256())))
    sig = base64.urlsafe_b64encode(r.to_bytes(32, "big") + s.to_bytes(32, "big")).decode().rstrip("=")
    if tamper:   # change the claims after signing
        body = base64.urlsafe_b64encode(json.dumps({**claims, "exp": claims["exp"] + 5}).encode()).decode().rstrip("=")
    return f"vapid t={head}.{body}.{sig},k={k or public_b64(sign_with)}"
WORK = None
apns_seen = []                       # every request the fake Apple received
expired_once = {"left": 1}


def b64url_decode(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


class FakeApple(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        device = self.path.rsplit("/", 1)[-1]
        auth = self.headers.get("authorization", "")
        problem = self.check_token(auth)
        apns_seen.append({
            "device": device, "auth": auth, "problem": problem, "body": body,
            "topic": self.headers.get("apns-topic"), "type": self.headers.get("apns-push-type"),
            "priority": self.headers.get("apns-priority"), "expiration": self.headers.get("apns-expiration"),
        })
        if problem:
            return self.answer(403, {"reason": "InvalidProviderToken"})
        first = device[0]
        if first == "b":
            return self.answer(410, {"reason": "Unregistered"})
        if first == "c":
            return self.answer(400, {"reason": "BadDeviceToken"})
        if first == "d":
            return self.answer(429, {"reason": "TooManyRequests"})
        if first == "e" and expired_once["left"] > 0:
            expired_once["left"] -= 1
            return self.answer(403, {"reason": "ExpiredProviderToken"})
        return self.answer(200, {})

    def check_token(self, auth):
        """Verifies the JWT exactly as Apple would. Returns None if fine, otherwise what's wrong."""
        if not auth.lower().startswith("bearer "):
            return "no bearer token"
        try:
            header_b64, claims_b64, sig_b64 = auth.split(" ", 1)[1].split(".")
            header = json.loads(b64url_decode(header_b64))
            claims = json.loads(b64url_decode(claims_b64))
            raw = b64url_decode(sig_b64)
            if len(raw) != 64:
                return f"signature is {len(raw)} bytes, Apple needs 64"
            der = encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big"))
            signing_key.public_key().verify(der, f"{header_b64}.{claims_b64}".encode(), ec.ECDSA(hashes.SHA256()))
            if header != {"alg": "ES256", "kid": KEY_ID}:
                return f"bad header {header}"
            if claims.get("iss") != TEAM or abs(time.time() - claims.get("iat", 0)) > 60:
                return f"bad claims {claims}"
        except Exception as e:  # noqa: BLE001
            return f"token invalid: {e}"
        return None

    def answer(self, code, payload):
        data = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


last_headers = {}


def call(method, path, body=None, headers=None, raw=False, port=RELAY_PORT):
    global last_headers
    data = body if raw else (json.dumps(body).encode() if body is not None else None)
    request = urllib.request.Request(f"http://127.0.0.1:{port}{path}", data=data, method=method,
                                     headers=headers or ({} if raw else {"Content-Type": "application/json"}))
    try:
        with urllib.request.urlopen(request) as r:
            text = r.read().decode()
            last_headers = dict(r.headers)
            return r.status, (json.loads(text) if text else {})
    except urllib.error.HTTPError as e:
        text = e.read().decode()
        last_headers = dict(e.headers)
        try:
            return e.code, (json.loads(text) if text else {})
        except ValueError:
            return e.code, {"raw": text}


passed = failed = 0


def check(name, ok, detail=""):
    global passed, failed
    passed += ok
    failed += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {name}{('  ' + str(detail)) if detail and not ok else ''}")


def register(token, env="sandbox", with_vapid=True):
    status, body = call("POST", "/register", {"device_token": token, "environment": env})
    assert status == 201, (status, body)
    if with_vapid:
        status, _ = call("PUT", "/device/" + body["id"], {"vapid_key": public_b64(vapid_key)},
                         {"Content-Type": "application/json", "X-Manage-Token": body["manage_token"]})
        assert status == 200, status
    return body


def push(reg, body=b"\x00encrypted-bytes\xff" * 5, ttl=None, auth="valid"):
    headers = {"Content-Type": "application/octet-stream"}
    if auth == "valid":
        headers["Authorization"] = vapid_header()
    elif auth:
        headers["Authorization"] = auth
    if ttl:
        headers["TTL"] = str(ttl)
    return call("POST", "/" + reg["push_url"].split("/", 3)[3], body, headers, raw=True)


def start_relay(work, port, extra="", require_https=False, key_dir=None, db=None):
    """Starts the relay on its own port with a config written for this test."""
    key_path = os.path.join(key_dir or work, "AuthKey_TEST.p8")
    if not os.path.exists(key_path):
        with open(key_path, "wb") as f:
            f.write(signing_key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                              serialization.NoEncryption()))
    config_path = os.path.join(work, f"config-{port}.php")
    with open(config_path, "w") as f:
        f.write(f"""<?php return [
  'team_id' => '{TEAM}', 'key_id' => '{KEY_ID}', 'key_file' => '{key_path}', 'bundle_id' => '{TOPIC}',
  'db_path' => '{db or work + f"/relay-{port}.sqlite"}', 'require_https' => {'true' if require_https else 'false'},
  'apns_base' => ['production' => 'http://127.0.0.1:{APNS_PORT}', 'sandbox' => 'http://127.0.0.1:{APNS_PORT}'],
  {extra}
];""")
    public = os.path.join(HERE, "public")
    return subprocess.Popen([shutil.which("php"), "-S", f"127.0.0.1:{port}", "-t", public, os.path.join(public, "index.php")],
                            env={**os.environ, "MONO_RELAY_CONFIG": config_path},
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main():
    if not shutil.which("php"):
        sys.exit("php not found")
    global WORK
    work = WORK = tempfile.mkdtemp(prefix="voxodon-relay-test-")
    apple = ThreadingHTTPServer(("127.0.0.1", APNS_PORT), FakeApple)
    threading.Thread(target=apple.serve_forever, daemon=True).start()

    servers = [start_relay(work, RELAY_PORT)]
    # A relay that insists on HTTPS, one with a database it can't open, and one set up unsafely
    # (secret key inside the public folder).
    servers.append(start_relay(work, 8793, require_https=True))
    servers.append(start_relay(work, 8794, db="/nonexistent-folder/relay.sqlite"))
    unsafe_dir = os.path.join(HERE, "public", "_unsafe_test")
    os.makedirs(unsafe_dir, exist_ok=True)
    servers.append(start_relay(work, 8795, key_dir=unsafe_dir))
    time.sleep(1.5)

    try:
        run_tests()
    finally:
        for server in servers:
            server.terminate()
        apple.shutdown()
        shutil.rmtree(work, ignore_errors=True)
        shutil.rmtree(unsafe_dir, ignore_errors=True)
    print(f"\n{passed} passed, {failed} failed")
    sys.exit(1 if failed else 0)


def run_tests():
    status, body = call("GET", "/health")
    check("health", status == 200 and body.get("ok") is True)
    check("unknown path is 404", call("GET", "/nope")[0] == 404)

    # --- registration
    check("rejects a short device token", call("POST", "/register", {"device_token": "abc", "environment": "sandbox"})[0] == 400)
    check("rejects a non-hex device token", call("POST", "/register", {"device_token": "z" * 64, "environment": "sandbox"})[0] == 400)
    check("rejects a bad environment", call("POST", "/register", {"device_token": "a" * 64, "environment": "staging"})[0] == 400)
    check("rejects a non-JSON body", call("POST", "/register", b"hello", {"Content-Type": "text/plain"}, raw=True)[0] == 400)

    good = register("a" * 64)
    check("register returns id, push url and manage token",
          len(good["id"]) == 32 and good["push_url"].endswith("/push/" + good["id"]) and len(good["manage_token"]) == 32)

    # --- forwarding
    encrypted = bytes(range(256)) * 3
    apns_seen.clear()
    status, _ = push(good, encrypted, ttl=3600)
    check("push is accepted (201)", status == 201, status)
    seen = apns_seen[-1] if apns_seen else {}
    payload = json.loads(seen.get("body", b"{}") or b"{}")
    check("Apple received a valid ES256 token", seen.get("problem") is None, seen.get("problem"))
    check("sent to the right device", seen.get("device") == "a" * 64)
    check("topic, type and priority", (seen.get("topic"), seen.get("type"), seen.get("priority")) == (TOPIC, "alert", "10"))
    check("expiration follows the TTL header", abs(int(seen.get("expiration", 0)) - (time.time() + 3600)) < 30)
    check("encrypted bytes are forwarded untouched", payload.get("p") and b64url_decode(payload["p"]) == encrypted)
    check("mutable-content is on for the extension", payload.get("aps", {}).get("mutable-content") == 1)
    check("fallback alert text is generic", payload["aps"]["alert"] == {"title": "Voxodon", "body": "New notification"})

    # A cached Apple token made with a different key must not be reused after the config changes.
    cache = os.path.join(WORK, f"apns-token.json")
    with open(cache, "w") as f:
        json.dump({"token": "stale.old.token", "iat": int(time.time()), "kid": "OLDKEYID99", "iss": TEAM}, f)
    apns_seen.clear()
    status, _ = push(good)
    check("a token cached for an old key is not reused", status == 201 and apns_seen and apns_seen[-1]["problem"] is None,
          (status, apns_seen[-1]["problem"] if apns_seen else None))
    with open(cache, "w") as f:
        json.dump({"token": "stale.old.token", "iat": int(time.time())}, f)      # a cache from before this fix
    apns_seen.clear()
    status, _ = push(good)
    check("an old-format cache is replaced too", status == 201 and apns_seen and apns_seen[-1]["problem"] is None)
    seen = apns_seen[-1]
    first_token = seen["auth"]
    push(good)
    check("the Apple token is cached and reused", apns_seen[-1]["auth"] == first_token)

    # --- bad pushes
    check("unknown subscription is 404", push({"push_url": f"http://x/push/{'0' * 32}"})[0] == 404)
    check("GET on a push url is 405", call("GET", "/push/" + good["id"])[0] == 405)
    check("empty body is 400", call("POST", "/push/" + good["id"], b"", {"Authorization": vapid_header()}, raw=True)[0] == 400)
    check("oversize body is 413", push(good, b"x" * 20000)[0] == 413)

    apns_seen.clear()
    status, _ = push(good, b"\xaa" * 3500)
    payload = json.loads(apns_seen[-1]["body"]) if apns_seen else {}
    check("too big for Apple: plain alert, still delivered", status == 201 and "p" not in payload
          and payload["aps"]["mutable-content"] == 0, (status, list(payload)))

    # --- what Apple tells us about the phone
    gone = register("b" * 64)
    check("Apple 410 becomes 410 for Mastodon", push(gone)[0] == 410)
    check("and the device is forgotten (404 next)", push(gone)[0] == 404)

    bad = register("c" * 64)
    check("BadDeviceToken becomes 410", push(bad)[0] == 410)

    busy = register("d" * 64)
    status, body = push(busy)
    check("Apple 429 becomes 503 so Mastodon retries", status == 503)
    check("the 503 says what Apple answered", body.get("apns") == "429 TooManyRequests", body)
    status, body = push(busy, auth=None)
    check("...but never to a caller without a valid signature", status == 403 and "apns" not in body, body)
    check("and the device is kept", push(busy)[0] == 503)

    # --- expired provider token: refresh and retry once
    expired = register("e" * 64)
    apns_seen.clear()
    status, _ = push(expired)
    tries = [s for s in apns_seen if s["device"] == "e" * 64]
    check("expired Apple token is refreshed and retried", status == 201 and len(tries) == 2, (status, len(tries)))

    # --- managing a registration
    mine = register("f" * 64)
    headers = {"Content-Type": "application/json"}
    check("update needs the manage token", call("PUT", "/device/" + mine["id"], {"device_token": "1" * 64, "environment": "sandbox"}, headers)[0] == 404)
    check("wrong manage token is rejected", call("PUT", "/device/" + mine["id"], {"device_token": "1" * 64, "environment": "sandbox"},
                                                  {**headers, "X-Manage-Token": "nope"})[0] == 404)
    check("right manage token updates the device",
          call("PUT", "/device/" + mine["id"], {"device_token": "1" * 64, "environment": "sandbox"},
               {**headers, "X-Manage-Token": mine["manage_token"]})[0] == 200)
    apns_seen.clear()
    push(mine)
    check("pushes now go to the new device token", apns_seen and apns_seen[-1]["device"] == "1" * 64)
    check("delete needs the manage token", call("DELETE", "/device/" + mine["id"], None, {})[0] == 404)
    check("delete works with it", call("DELETE", "/device/" + mine["id"], None, {"X-Manage-Token": mine["manage_token"]})[0] == 200)
    check("and then pushes are 404", push(mine)[0] == 404)

    # --- only the real Mastodon server may trigger a push
    padded = register("a" * 64, with_vapid=False)
    status, _ = call("PUT", "/device/" + padded["id"], {"vapid_key": public_b64(vapid_key) + "="},
                     {"Content-Type": "application/json", "X-Manage-Token": padded["manage_token"]})
    check("a key with Mastodon's '=' padding is accepted", status == 200, status)
    check("...and pushes verify against it", push(padded)[0] == 201)
    check("...and also when the header's key carries the padding",
          push(padded, auth=vapid_header(k=public_b64(vapid_key) + "="))[0] == 201)
    victim = register("a" * 64)
    apns_seen.clear()
    wrong = {
        "no Authorization header": None,
        "garbage Authorization header": "Bearer hello",
        "signed by another server (key doesn't match)": vapid_header(sign_with=other_key),
        "right key claimed but signed by another": vapid_header(sign_with=other_key, k=public_b64(vapid_key)),
        "expired token": vapid_header(exp=int(time.time()) - 10),
        "token valid for more than a day": vapid_header(exp=int(time.time()) + 3 * 86400),
        "token meant for a different host": vapid_header(aud="https://evil.example"),
        "claims changed after signing": vapid_header(tamper=True),
    }
    for name, header in wrong.items():
        status, body = push(victim, auth=header)
        check(f"push refused: {name}", status == 403 and body == {"error": "not authorized"}, (status, body))
    check("none of those reached Apple", not apns_seen, len(apns_seen))
    check("a correct push still works", push(victim)[0] == 201)

    unfinished = register("a" * 64, with_vapid=False)
    check("push refused before the Mastodon key is set", push(unfinished)[0] == 403)
    headers = {"Content-Type": "application/json", "X-Manage-Token": unfinished["manage_token"]}
    check("short vapid_key rejected", call("PUT", "/device/" + unfinished["id"], {"vapid_key": "abc"}, headers)[0] == 400)
    off_curve = base64.urlsafe_b64encode(b"\x04" + b"\x01" * 64).decode().rstrip("=")
    check("vapid_key that isn't on the curve rejected", call("PUT", "/device/" + unfinished["id"], {"vapid_key": off_curve}, headers)[0] == 400)
    check("update with nothing to change rejected", call("PUT", "/device/" + unfinished["id"], {}, headers)[0] == 400)

    # --- hostile requests
    check("unknown id is 404 even without auth", push({"push_url": f"http://x/push/{'1' * 32}"}, auth=None)[0] == 404)
    check("path traversal is 404", call("POST", "/push/../../etc/passwd", b"x", {}, raw=True)[0] == 404)
    check("SQL in the id is 404", call("POST", "/push/%27%20OR%20%271%27%3D%271", b"x", {}, raw=True)[0] == 404)
    check("SQL in a device token is 400", call("POST", "/register", {"device_token": "a" * 64 + "'; DROP TABLE devices;--", "environment": "sandbox"})[0] == 400)
    check("device ids can't be updated with a guessed token", call("PUT", "/device/" + victim["id"], {"vapid_key": public_b64(other_key)},
                                                                    {"Content-Type": "application/json", "X-Manage-Token": "0" * 32})[0] == 404)
    check("the victim's key was not replaced", push(victim)[0] == 201)

    call("GET", "/health")
    check("responses are never cached", last_headers.get("Cache-Control") == "no-store")
    check("responses forbid content sniffing", last_headers.get("X-Content-Type-Options") == "nosniff")
    check("health shows no Authorization header by default", call("GET", "/health")[1] == {"ok": True, "authorization_header": False})
    status, body = call("GET", "/health", headers={"Authorization": ""})
    check("an empty Authorization value doesn't count as a header", body.get("authorization_header") is False, body)
    check("the PHP version is never advertised", "X-Powered-By" not in last_headers, last_headers.get("X-Powered-By"))
    status, body = call("GET", "/health", headers={"Authorization": "vapid t=a.b.c,k=x"})
    check("health reports a passed-through Authorization header", body.get("authorization_header") is True)

    # --- safe deployment
    check("a relay requiring HTTPS refuses plain HTTP", call("GET", "/health", port=8793)[0] == 400)
    check("...and accepts it behind HTTPS", call("GET", "/health", headers={"X-Forwarded-Proto": "https"}, port=8793)[0] == 200)
    check("HSTS is sent over HTTPS", "max-age" in last_headers.get("Strict-Transport-Security", ""))

    status, body = call("POST", "/register", {"device_token": "a" * 64, "environment": "sandbox"}, port=8794)
    check("an internal error reveals nothing", status == 500 and body == {"error": "internal error"}, (status, body))

    status, body = call("GET", "/health", port=8795)
    check("a key inside the public folder makes the relay refuse to run", status == 500 and body == {"error": "relay is misconfigured"}, (status, body))

    # --- abuse limit: 30 registrations per hour per address (about 12 used so far)
    statuses = [call("POST", "/register", {"device_token": "9" * 64, "environment": "sandbox"})[0] for _ in range(30)]
    check("registrations are rate limited", 429 in statuses and statuses[0] == 201, statuses[-3:])


if __name__ == "__main__":
    main()
