#!/usr/bin/env python3
"""The keys of an encrypted disk, on a file. Run as root:
    sudo disk_test.py PATH-OF-larkspur-disk
With a security chip in the computer it tests that too."""
import json, os, subprocess, sys
tool = os.path.realpath(sys.argv[1]); home = "/run/larkspur-disk-test"; disk = home + "/disk"; failed = 0
on = home + "/larkspur-disk-on"; KEY = "-".join(["cbdefghi"] * 8); OTHER = "-".join(["cbdefghj"] * 8)
def run(*words, text=None): return subprocess.run(words, input=text, capture_output=True, text=True)
def check(name, ok, detail=""):
    global failed
    print("PASS" if ok else "FAIL", name, "" if ok else detail, flush=True); failed += not ok
def ask(command, turn_on=False, **more):
    p = subprocess.run([on if turn_on else tool], input=json.dumps(dict(command=command, **more)), capture_output=True, text=True, env={**os.environ, "LARKSPUR_DISK": disk})
    try: return json.loads(p.stdout)
    except ValueError: return dict(trouble=f"no answer: {p.stdout} {p.stderr}")
def opens(secret): return run("cryptsetup", "open", "--test-passphrase", "--key-file=-", disk, text=secret).returncode == 0
def slots(): return len(json.loads(run("cryptsetup", "luksDump", "--dump-json-metadata", disk).stdout)["keyslots"])
def open_key(): return next((t["larkspur-key"] for t in json.loads(run("cryptsetup", "luksDump", "--dump-json-metadata", disk).stdout)["tokens"].values() if t["type"] == "larkspur-open"), None)
run("rm", "-rf", home); os.makedirs(home, 0o700); os.symlink(tool, on)
run("truncate", "-s", "64M", disk)
# As the installer leaves it without encryption.
start = "a key that lies open"; assert run("cryptsetup", "luksFormat", "--type=luks2", "--batch-mode", "--pbkdf=pbkdf2", "--pbkdf-force-iterations=1000", "--key-file=-", disk, text=start).returncode == 0
run("cryptsetup", "token", "import", "--json-file=-", disk, text=json.dumps({"type": "larkspur-open", "keyslots": ["0"], "larkspur-key": start}))

s = ask("state"); check("it is off at first", s.get("canBeEncrypted") and not s["isEncrypted"] and not s.get("trouble"), s); chip = s.get("hasChip"); long = "lark42" if chip else "a longer password"; print("     chip:", chip)
s = ask("turnOn", password=long, recoveryKey=KEY); check("only an administrator turns it on", s.get("trouble") and not s["isEncrypted"], s)
s = ask("turnOn", True, password="abc", recoveryKey=KEY); check("a short password is refused", "short" in s.get("trouble", "") and not s["isEncrypted"] and open_key() == start, s)
s = ask("turnOn", True, password=long, recoveryKey="no"); check("a wrong recovery key too", s.get("trouble") and open_key() == start and slots() == 1, s)
s = ask("turnOn", True, password=long, recoveryKey=KEY); check("it turns on", s.get("isEncrypted") and not s.get("trouble") and s["usesChip"] == bool(chip), s)
check("the open key is gone", open_key() is None and not opens(start)); check("two keys are left", slots() == 2, slots()); check("the recovery key opens it", opens(KEY)); check("the password too", chip or opens(long))
s = ask("turnOn", True, password=long, recoveryKey=KEY); check("not twice", s.get("trouble") and slots() == 2, s)
s = ask("turnOff", key="something else"); check("a wrong password does not turn it off", "not the password" in s.get("trouble", "") and s["isEncrypted"] and slots() == 2, s)
s = ask("turnOff"); check("nor does nobody", s.get("trouble") and slots() == 2, s)
new = "new pass" if chip else "another long password"
s = ask("changePassword", key=long, password=new); check("the password changes", not s.get("trouble") and slots() == 2, s); check("the old one is gone", not opens(long)); check("the new one opens it", chip or opens(new))
s = ask("changePassword", key=long, password="never to be taken"); check("the old one changes nothing", s.get("trouble") and slots() == 2, s)
s = ask("changePassword", key=KEY.replace("-", "").upper(), password=long); check("a forgotten one changes with the recovery key, however it is typed", not s.get("trouble") and slots() == 2, s)
s = ask("newRecoveryKey", key=long, recoveryKey=OTHER); check("a new recovery key", not s.get("trouble") and opens(OTHER) and not opens(KEY) and slots() == 2, s)
s = ask("addDrive", key=long, drive=dict(path="/dev/nothing", id="x", title="", size=1)); check("a drive that is not there", s.get("trouble") and slots() == 2, s)
s = ask("turnOff", key=long); check("it turns off", not s.get("trouble") and not s["isEncrypted"] and slots() == 1, s); check("with a new open key", open_key() and open_key() != start and opens(open_key())); check("and no other", not opens(OTHER) and not opens(long))
check("nothing is left over", not [f for f in os.listdir("/run/larkspur-disk") if f not in ("lock", "drive")], os.listdir("/run/larkspur-disk"))
run("rm", "-rf", home); print("ALL PASSED" if not failed else f"{failed} FAILED"); sys.exit(bool(failed))
