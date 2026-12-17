"""What the Dock starts with in tests: the same on every computer."""
import json, os
os.makedirs("/tmp/shell/files/Papers", exist_ok=True)
os.makedirs("/tmp/shell/data/applications", exist_ok=True)
for i, name in enumerate(["Alpha.txt", "Beta.pdf", "Gamma.zip", "Delta.md", "Epsilon.csv"]):
    with open(f"/tmp/shell/files/{name}", "w") as f: f.write(name)
    os.utime(f"/tmp/shell/files/{name}", (1700000000 + i * 1000,) * 2)
home = os.path.expanduser("~/larkspur")
def app(id, name, command, **more):
    with open(f"/tmp/shell/data/applications/{id}.desktop", "w") as f:
        f.write(f"[Desktop Entry]\nType=Application\nName={name}\nExec={command}\n" + "".join(f"{k}={v}\n" for k, v in more.items()))
app("broken-app", "Broken", "/nonexistent/program")
app("slow-app", "Slow", "sleep 30")
# DOC_DOCK=1: our own apps, as on a new computer, for pictures in the documentation.
ours = ["Files", "Browser", "Mail", "Calendar", "Reminders", "Notes", "Photos", "Music", "Player", "Weather", "Software", "Settings", "Terminal"]
apps = ["org.larkspur." + a for a in ours] if os.environ.get("DOC_DOCK") else ["firefox-esr", "org.gnome.TextEditor", "foot", "broken-app", "slow-app"]
with open("/tmp/shell/config/larkspur/dock.json", "w") as f:
    json.dump({"apps": apps, "stacks": [{"path": "/tmp/shell/files", "order": "name"}],
               "size": 50, "magnifiedSize": 84, "magnifies": True}, f)
