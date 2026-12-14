#!/usr/bin/env python3
"""Answers like the weather services do: fake_weather.py PORT. Writes down what it was asked."""
import http.server, json, sys, time
from urllib.parse import urlparse, parse_qs
PLACES = [("Springfield", "Illinois", "United States", "US", 39.80, -89.64), ("Springfield", "Oregon", "United States", "US", 44.05, -123.02), ("Paris", "Île-de-France", "France", "FR", 48.85, 2.35), ("Oslo", "Oslo", "Norway", "NO", 59.91, 10.75)]
SKY = {"44": 0, "48": 63, "59": 73}
class Answers(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open("/tmp/shell/weather.log", "a") as log: log.write(self.path + " " + (self.headers["User-Agent"] or "") + "\n")
        where, query = urlparse(self.path), {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}
        if "/v1/search" in where.path:
            name = query["name"].lower()
            out = {"results": [dict(name=n, admin1=r, country=c, country_code=k, latitude=a, longitude=o) for n, r, c, k, a, o in PLACES if n.lower().startswith(name)]}
        elif "/alerts/active" in where.path:
            out = {"features": [{"properties": {"event": "Severe Thunderstorm Watch", "headline": "Until 11 in the evening"}}] if query["point"].startswith("39") else []}
        elif "/air-quality" in where.path: out = {"current": {"european_aqi": 34, "us_aqi": 58, "pm2_5": 9.8, "ozone": 35.0}}
        else:
            start = int(time.time()) // 3600 * 3600; warm = 21.4 if query["latitude"].startswith("39") else 9.0
            codes = [1, 2, 3, 61, 95, 80, 0, 71, 45, 51]
            out = {"timezone": "UTC", "utc_offset_seconds": 0, "current": {"temperature_2m": warm, "weather_code": SKY.get(query["latitude"][:2], 2), "is_day": int(not query["latitude"].startswith("44")), "apparent_temperature": warm - 4, "relative_humidity_2m": 64, "dew_point_2m": 9.5, "precipitation": 0.2, "cloud_cover": 40, "pressure_msl": 1015.5, "visibility": 20160, "wind_speed_10m": 18.5, "wind_direction_10m": 225, "wind_gusts_10m": 34.2, "uv_index": 4.4},
                   "hourly": {"pressure_msl": [1010 + i / 2 for i in range(48)], "time": [start + 3600 * i for i in range(48)], "temperature_2m": [warm + i % 5 for i in range(48)], "weather_code": [codes[i % 10] for i in range(48)], "is_day": [int(i % 24 < 12) for i in range(48)], "precipitation_probability": [i * 17 % 100 for i in range(48)]},
                   "daily": {"precipitation_sum": [2.4, 0, 1, 5, 9, 2, 0, 4, 0, 0], "uv_index_max": [5.6] * 10, "sunrise": [start + 86400 * i - 4 * 3600 for i in range(10)], "sunset": [start + 86400 * i + 5 * 3600 for i in range(10)], "time": [start + 86400 * i for i in range(10)], "temperature_2m_min": [warm - 8 + i for i in range(10)], "temperature_2m_max": [warm + 4 + i for i in range(10)], "weather_code": codes, "precipitation_probability_max": [10, 10, 30, 60, 80, 40, 0, 70, 10, 10]}}
        data = json.dumps(out).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def log_message(self, *_): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Answers).serve_forever()
