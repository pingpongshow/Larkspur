#!/usr/bin/env python3
"""Writes Sources/AppKit/Actions.swift: AppKit's own action methods (those that take
one `sender`), registered with the ObjCRuntime so that menus, buttons and the
responder chain can send them by selector, as on a Mac. Run after adding actions."""
import os, re, sys

here = os.path.dirname(os.path.abspath(__file__))
src = os.path.join(here, "..", "Sources", "AppKit")
decl = re.compile(r"^(?:open |public |final |@\w+ )*(?:class|extension) (NS\w+)\b")
action = re.compile(r"^    (?:@discardableResult )?(?:open |public )(?:override )?func (\w+)\(_ \w+: Any\?\)( -> \w+)?\s*\{")
skip = {"Responder.swift"}  # its text commands are registered by hand
found = {}
for name in sorted(os.listdir(src)):
    if not name.endswith(".swift") or name == "Actions.swift" or name in skip:
        continue
    current = None
    for line in open(os.path.join(src, name)):
        m = decl.match(line)
        if m:
            current = m.group(1)
            continue
        if line.startswith("}"):
            current = None
            continue
        a = action.match(line)
        if current and a and a.group(1) not in ("isEqual",) and not current.endswith(("Delegate", "DataSource", "Validation", "Validations")):
            found.setdefault(current, set()).add(a.group(1))

out = ["// Written by Scripts/actions.py. Do not edit.", "", "enum Actions {", "    static func register() {"]
for cls in sorted(found):
    for m in sorted(found[cls]):
        out.append(f'        ObjCRuntime.register("{m}:", {cls}.self) {{ _ = $0.{m}($1.first ?? nil); return nil }}')
out += ["    }", "}", ""]
open(os.path.join(src, "Actions.swift"), "w").write("\n".join(out))
print(sum(len(v) for v in found.values()), "actions in", len(found), "classes")
