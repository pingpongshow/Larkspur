#!/usr/bin/env python3
"""Answers like the weather services do: fake_weather.py PORT. Writes down what it was asked."""
import http.server, json, sys, time
from urllib.parse import urlparse, parse_qs
PLACES = [("Springfield", "Illinois", "United States", "US", 39.80, -89.64), ("Springfield", "Oregon", "United States", "US", 44.05, -123.02), ("Paris", "Île-de-France", "France", "FR", 48.85, 2.35)]
class Answers(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open("/tmp/shell/weather.log", "a") as log: log.write(self.path + " " + (self.headers["User-Agent"] or "") + "\n")
        where, query = urlparse(self.path), {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}
        if "/v1/search" in where.path:
            name = query["name"].lower()
            out = {"results": [dict(name=n, admin1=r, country=c, country_code=k, latitude=a, longitude=o) for n, r, c, k, a, o in PLACES if n.lower().startswith(name)]}
        elif "/alerts/active" in where.path:
            out = {"features": [{"properties": {"event": "Severe Thunderstorm Watch", "headline": "Until 11 in the evening"}}] if query["point"].startswith("39") else []}
        else:
            start = int(time.time()) // 3600 * 3600; warm = 21.4 if query["latitude"].startswith("39") else 9.0
            codes = [1, 2, 3, 61, 95, 80, 0, 71, 45, 51]
            out = {"timezone": "UTC", "utc_offset_seconds": 0, "current": {"temperature_2m": warm, "weather_code": 2, "is_day": 1},
                   "hourly": {"time": [start + 3600 * i for i in range(48)], "temperature_2m": [warm + i % 5 for i in range(48)], "weather_code": [codes[i % 10] for i in range(48)], "is_day": [int(i % 24 < 12) for i in range(48)], "precipitation_probability": [i * 17 % 100 for i in range(48)]},
                   "daily": {"time": [start + 86400 * i for i in range(7)], "temperature_2m_min": [warm - 8 + i for i in range(7)], "temperature_2m_max": [warm + 4 + i for i in range(7)], "weather_code": codes[:7], "precipitation_probability_max": [10] * 7}}
        data = json.dumps(out).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def log_message(self, *_): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Answers).serve_forever()
