#!/usr/bin/env python3
"""Stands in for polkit's helper: it speaks like it, and knows one password."""
import sys, time
cookie = sys.stdin.readline().strip()
print("PAM_PROMPT_ECHO_OFF Password: ", flush=True)
right = sys.stdin.readline().rstrip("\n") == "larkspur in june" and cookie.startswith("cookie")
time.sleep(0.3)
if not right: print("FAILURE", flush=True); sys.exit(1)
print("SUCCESS", flush=True)
