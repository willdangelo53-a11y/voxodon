# Voxodon. Copyright (c) 2026 William D'angelo (Furball).
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
#
# Run this, then launch a debug build with: -demoTag sample -demoServer http://127.0.0.1:8098
#!/usr/bin/env python3
"""A stand-in Mastodon server with made-up posts from fictional accounts, for screenshots."""
import json, sys
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NOW = datetime.now(timezone.utc)
def ago(minutes): return (NOW - timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
def acct(i, user, name, host):
    return {"id": i, "username": user, "acct": f"{user}@{host}", "display_name": name, "avatar": "https://example.com/a.png"}

maya = acct("1", "maya", "Maya Chen", "example.social")
theo = acct("2", "theo", "Theo Okafor", "fedi.example")
rosa = acct("3", "rosa", "Rosa Lindqvist", "example.social")

def post(i, who, html, minutes, **extra):
    p = {"id": i, "created_at": ago(minutes), "content": html, "account": who, "media_attachments": [],
         "replies_count": 0, "reblogs_count": 0, "favourites_count": 0, "spoiler_text": "", "sensitive": False,
         "visibility": "public", "url": f"https://example.social/@x/{i}"}
    p.update(extra)
    return p

POSTS = [
    post("106", maya, "<p>Finally finished the garden bench I've been building all spring. Cedar, no screws, and it holds two people and a very opinionated cat.</p>", 75,
         media_attachments=[{"id": "m1", "type": "image", "url": "https://example.com/1.jpg", "preview_url": "https://example.com/1.jpg",
                             "description": "A wooden garden bench in afternoon sun, with a ginger cat curled up on one end"}],
         card={"url": "https://blog.example/bench", "title": "How I built a bench with no screws", "description": "Joinery for beginners.", "type": "link", "provider_name": "Maya's Workshop"},
         replies_count=12, reblogs_count=8, favourites_count=64),
    post("105", theo, "<p>Quick poll for the fediverse: what's your go-to sound while reading?</p>", 140,
         poll={"id": "p1", "expired": False, "multiple": False, "votes_count": 213, "voted": False, "own_votes": [],
               "expires_at": (NOW + timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
               "options": [{"title": "Rain", "votes_count": 98}, {"title": "Coffee shop", "votes_count": 61},
                           {"title": "Silence", "votes_count": 54}]},
         replies_count=27, reblogs_count=15, favourites_count=40),
    post("104", rosa, "<p>Morning walk by the lake. The fog hadn't lifted yet and everything sounded close.</p>", 300,
         media_attachments=[{"id": "m2", "type": "image", "url": "https://example.com/2.jpg", "preview_url": "https://example.com/2.jpg",
                             "description": "A misty lake at dawn with a wooden dock and pine trees fading into fog"}],
         favourites_count=31),
]

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, obj):
        b = json.dumps(obj).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        if "/timelines/" in self.path:
            return self.reply([] if "max_id" in self.path else POSTS)
        if "/notifications" in self.path: return self.reply([])
        if "/instance" in self.path: return self.reply({"configuration": {"statuses": {"max_characters": 500}}})
        self.reply([])

port = int(sys.argv[1]) if len(sys.argv) > 1 else 8098
ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
