#!/usr/bin/env python3
"""Makes an order for larkspur-install, for tests on virtual disks only.
    install_order.py DISK FINGERPRINT [plain] [free] [chip] [drive=PARTITION,ID]
With `chip` the password is short."""
import json, sys
disk, fingerprint, *more = sys.argv[1:]
# Not a secret: it opens a virtual disk that is thrown away.
key = "-".join(["cbdefghi"] * 8)
print(json.dumps(dict(disk=disk, fingerprint=fingerprint, place="freeSpace" if "free" in more else "replaceOld" if "old" in more else "wholeDisk", usesChip="chip" in more,
    **({} if not (drive := [m[6:].split(",", 1) for m in more if m.startswith("drive=")]) else dict(recoveryDrive=dict(path=drive[0][0], id=drive[0][1], title="", size=0))), **({} if "plain" in more else dict(recoveryKey=key)),
    user=dict(name="sam", fullName="Sam Test", password="lark42" if "chip" in more else "test password"), computer="test-pc", language="en_US.UTF-8", keyboard="us", keyboardVariant="", timeZone="Europe/Berlin", keepsNetworks=True)))
