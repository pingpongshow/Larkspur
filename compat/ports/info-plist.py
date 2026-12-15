#!/usr/bin/env python3
"""Writes the Info.plist of a ported app: the app's own, if it has one, with Xcode's
$(VARIABLES) filled in; otherwise the INFOPLIST_KEY_ settings of its Xcode project.
   info-plist.py OUT NAME IDENTIFIER VERSION [--plist FILE] [--project project.pbxproj]"""
import plistlib, re, sys

args = sys.argv[1:]
def option(name):
    if name in args:
        i = args.index(name); v = args[i + 1]; del args[i:i + 2]; return v
plist_file, project = option("--plist"), option("--project")
out, name, ident, version = args

settings = {}
if project:
    text = open(project, encoding="utf-8", errors="replace").read()
    # The first value of each setting: the project's own, before those of tests.
    for key, value in re.findall(r'^\s*([A-Za-z_][A-Za-z0-9_]*) = ("(?:[^"\\]|\\.)*"|[^;]*);', text, re.M):
        settings.setdefault(key, value.strip('"'))

info = {}
if plist_file:
    with open(plist_file, "rb") as f:
        info = plistlib.load(f)
else:
    for key, value in settings.items():
        if key.startswith("INFOPLIST_KEY_"):
            info[key[len("INFOPLIST_KEY_"):]] = {"YES": True, "NO": False}.get(value, value)

variables = {
    "EXECUTABLE_NAME": name, "PRODUCT_NAME": name, "TARGET_NAME": name, "PRODUCT_MODULE_NAME": name,
    "PRODUCT_BUNDLE_IDENTIFIER": ident, "DEVELOPMENT_LANGUAGE": "en", "MARKETING_VERSION": version,
    "CURRENT_PROJECT_VERSION": settings.get("CURRENT_PROJECT_VERSION", "1"), "MACOSX_DEPLOYMENT_TARGET": "10.15",
    "PRODUCT_BUNDLE_PACKAGE_TYPE": "APPL",
}
def fill(v):
    if isinstance(v, str):
        return re.sub(r"\$[({]([A-Z_]+)(?::[^)}]*)?[)}]", lambda m: variables.get(m.group(1), settings.get(m.group(1), "")), v)
    if isinstance(v, list): return [fill(x) for x in v]
    if isinstance(v, dict): return {k: fill(x) for k, x in v.items()}
    return v
info = fill(info)
info["CFBundleExecutable"] = name
info["CFBundleIdentifier"] = ident
info.setdefault("CFBundleName", name)
info.setdefault("CFBundleShortVersionString", version)
info.setdefault("CFBundlePackageType", "APPL")
with open(out, "wb") as f:
    plistlib.dump(info, f, fmt=plistlib.FMT_XML)
