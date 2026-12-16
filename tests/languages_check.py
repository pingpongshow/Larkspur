#!/usr/bin/env python3
"""Checks the translations: text that is shown but not marked, and catalogs that lack something.

    python3 tests/languages_check.py [--verbose]

Fails (exit 1) when
- a string literal in a Swift source looks like text for people, is not marked with tr(),
  and is neither in a place that is never shown (a log, a comparison, a key) nor listed in
  languages/untranslated.txt;
- a marked text is missing from the catalog of its module in a language, or a catalog
  has a key that no source uses any more;
- a translation uses a placeholder that the English has not, or leaves out one that it has
  (plural forms may leave out the number);
- a text with a count lacks the plural forms of a language;
- the typography is not that of the language: quotation marks, the spaces of French;
- one English text is translated differently in two modules, without a context.
See docs/languages.md.
"""
import collections, glob, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import swift_strings as S

LANGS = ["de", "fr", "es"]
CATALOGS = os.path.join(ROOT, "languages")
UNTRANSLATED = os.path.join(CATALOGS, "untranslated.txt")
# Where the Swift sources are whose text people see.
SOURCES = ["kit", "shell", "system", "data", "mailbox", "media", "web", "pages", "apps/*"]
# Demos of the kit for developers and the tests: no launcher shows them, and the tests read what they print in English.
DEMOS = {"apps/Gallery", "apps/Hello"}
# Rust: what is marked with tr("…") in these.
RUST = ["server/src"]

# Calls whose text nobody sees in the interface: logs, checks, names for programs.
SKIP_CALLS = {
    "print", "debugPrint", "fatalError", "precondition", "preconditionFailure", "assert", "assertionFailure",
    "NSLog", "log", "Log", "logger", "debug", "warn", "trace", "say", ".log", ".debug", ".info", ".notice",
    ".warning", ".error", ".fault", ".trace", "URL", "URLComponents", ".call", ".get", ".set", ".property",
    ".hasPrefix", ".hasSuffix", ".contains", ".replacingOccurrences", ".components", ".split", ".range", ".firstRange",
    ".trimmingCharacters", "CharacterSet", ".appendingPathComponent", ".appending", "Selector", "NSPredicate", "Symbol",
    ".environment", "getenv", "setenv", "unsetenv", "Process", "run", "exec", "shell", ".write", "fputs", "write",
    "Notification.Name", "DateFormatter", ".format", "format", "RegionSettings.format", "String(format", "Regex", "NSRegularExpression",
    "Bus", "Variant", ".signal", ".emit", ".method", "Interface", "DBus", "sql", "execute", "prepare", ".query", "query",
    "UTType", "Font", "FontFile", "Color", "Image", "Icon", "AppIcon", "TimeZone", "Locale", "Calendar.Identifier",
    "dateFormat", ".setLocalizedDateFormatFromTemplate", "DateWords.text", "#selector", "Keychain", ".data", "Data",
    ".lowercased", "Character", "UnicodeScalar", "kind", "MIME", "header", ".header", ".isWord", "isWord", "setValue", ".value(forHTTPHeaderField",
}
# Arguments whose text people see.
UI_LABELS = {"title", "message", "placeholder", "note", "detail", "confirm", "list", "subtitle", "help", "label", "prompt",
             "question", "explanation", "hint", "caption", "heading", "info", "description", "action", "button", "cancel",
             "accessibilityLabel", "accessibilityHint", "tooltip", "toolTip", "summary", "empty", "emptyText", "whenEmpty"}
UI_CALLS = {"Label", "Button", "MenuItem", "Alert", "Row", "LinkRow", "Checkbox", "PopUpButton", "Chooser", "TextField",
            "SearchField", "Window", "Note", "report", "Heading", "InfoRow", "Banner", "ChoiceRow", "RadioGroup", ".button",
            "add", "Card", "Section", "Toolbar", "ToolbarItem", "Column", "SegmentedControl", "Segmented", "Tab", "Tabs",
            "failed", "fail", "show", "showError", "tell", "Problem", "Failure", "Notice", "notify", "Item", "item", "Step",
            "Prompt", "Header", "Empty", "Placeholder", "Field", "Switch", "Choice", "Option", "Group", "Pane", "Page", "Tile"}
UI_PROPS = re.compile(r"\.(text|title|message|placeholder|accessibilityLabel|accessibilityDescription|accessibilityHint|"
                      r"toolTip|tooltip|subtitle|note|detail|heading|caption|emptyText|prompt|name|value|status|label|hint)\s*=\s*$")


def module_of(path):
    """The Swift module of a source file, as #fileID names it."""
    rel = os.path.relpath(path, ROOT)
    if rel.startswith("shell/Sources/Shell/"): return "larkspur_shell"
    m = re.search(r"Sources/([^/]+)/", rel)
    return m.group(1).replace("-", "_") if m else None


def swift_files():
    for pattern in SOURCES:
        for top in sorted(glob.glob(os.path.join(ROOT, pattern))):
            if os.path.relpath(top, ROOT) in DEMOS: continue
            for dp, dn, fn in os.walk(top):
                dn[:] = sorted(d for d in dn if d not in (".build", "Tests"))
                for f in sorted(fn):
                    if f.endswith(".swift") and f != "Package.swift": yield os.path.join(dp, f)


def prose(t):
    """Whether a literal looks like words for people rather than a name for a program."""
    p = re.sub(r"\{\d+\}", " ", t).strip()
    if p == "OK": return True
    if not re.search(r"[A-Za-z]{2}", p): return False
    if re.search(r"://|^[\w.+-]+/[\w.+*-]+$|^[\w-]+(\.[\w-]+)+$|^[\w./~-]*/[\w./~-]*$|%[@dsfl0-9.]|^\$|^--?\w|\\\\|[<>]\w|[{}]|^\w+=|;\s*$", p):
        return False
    if re.search(r"\b(SELECT|INSERT|UPDATE|DELETE FROM|CREATE|WHERE|PRAGMA)\b", p): return False
    if " " not in p and re.search(r"\{\d+\}", t) and re.fullmatch(r"[a-z]{2,}", p): return True
    if " " not in p:
        return bool(re.fullmatch(r"[A-Z][a-z’']+(-[A-Za-z]+)*[.…:?!]?|[A-Z][a-z]+[A-Z]?[a-z]*…", p))
    words = p.split()
    if all(re.fullmatch(r"[a-z0-9_.:/-]+", w) for w in words) and any("_" in w or "." in w or ":" in w for w in words): return False
    return True


def classify(src, lit):
    """marked, skip (never shown), ui (surely shown) or maybe."""
    call = getattr(lit, "call", None)
    name, label = (call[0], call[1]) if call else (None, None)
    if name in ("tr", "Language.translate", ".translate"): return "marked"
    if getattr(lit, "inner", False): return "maybe"
    start = lit.start
    line_start = src.rfind("\n", 0, start) + 1
    before = src[line_start:start]
    after = src[lit.end:src.find("\n", lit.end) if src.find("\n", lit.end) >= 0 else len(src)]
    # A line that says so in its comment, such as one with the names of methods of a service,
    # or one with names that are the same in every language, such as those of makers.
    if re.search(r"//.*\b(never shown|the same in every language)\b", after): return "skip"
    if re.search(r"(==|!=|~=)\s*$", before) or re.match(r"\s*(==|!=)", after): return "skip"
    if re.match(r"^\s*case\b[^:]*$", before) or re.match(r"^\s*(case|,)\b", before) and re.match(r"\s*[:,]", after) and "?" not in before: return "skip"
    if re.match(r"\s*:(?!:)", after) and re.search(r"(^|[\[,(])\s*$", before): return "skip"  # a key of a dictionary
    if re.search(r"(rawValue|hasPrefix|hasSuffix|contains|starts\(with)\W*$", before): return "skip"
    if name == "[" and re.search(r"[\w)\]?!]\[\s*$", before): return "skip"
    if re.search(r"(\blet|\bvar)\s+(identifier|id|key|path|command|program|executable|bus|interface|method|sql|query)\w*\s*(:\s*\w+\s*)?=\s*$", before, re.I): return "skip"
    if name and (name in SKIP_CALLS or name.lstrip(".") in SKIP_CALLS): return "skip"
    if label and label in ("identifier", "id", "key", "path", "bus", "interface", "method", "signature", "format", "kind", "type", "symbol", "icon", "systemName", "named"): return "skip"
    if name and (name in UI_CALLS or name.lstrip(".") in UI_CALLS) and label in (None,) + tuple(UI_LABELS): return "ui"
    if label in UI_LABELS: return "ui"
    if UI_PROPS.search(before): return "ui"
    return "maybe"


def marked_key(src, lit):
    """For the first argument of tr(), its key and whether it has plural forms."""
    if lit.call[1] is not None or lit.call[2] != 0: return None
    # the rest of this call, up to its closing parenthesis
    depth, i = 1, lit.end
    while i < len(src) and depth:
        c = src[i]
        if c == '"':
            _, i = S._string(src, i); continue
        if c == "(": depth += 1
        elif c == ")": depth -= 1
        i += 1
    rest = src[lit.end:i]
    plural = bool(re.match(r"\s*,\s*one\s*:", rest))
    ctx = re.search(r'\bcontext:\s*"([^"]*)"', rest)
    key = lit.text
    if ctx: key = f"[{ctx.group(1)}] " + key
    return key, plural


def context(src, lit, width=110):
    ls = src.rfind("\n", 0, lit.start) + 1
    le = src.find("\n", lit.end); le = len(src) if le < 0 else le
    line = src[ls:le].strip()
    if len(line) <= width: return line
    i = src[ls:le].lstrip().find(src[lit.start:lit.end][:20])
    a = max(0, i - width // 2)
    return ("…" if a else "") + line[a:a + width] + "…"


# ---- catalogs

def catalog_path(lang, module): return os.path.join(CATALOGS, lang, module + ".json")


def load_catalog(lang, module):
    p = catalog_path(lang, module)
    if not os.path.exists(p): return {}
    return json.load(open(p, encoding="utf-8"))


def load_all():
    """Every translation by language and English key, from all catalogs."""
    out = {lang: {} for lang in LANGS}
    for lang in LANGS:
        for p in sorted(glob.glob(os.path.join(CATALOGS, lang, "*.json"))):
            for k, v in json.load(open(p, encoding="utf-8")).items():
                if not k.startswith("@"): out[lang].setdefault(k, v)
    return out


def placeholders(text):
    return set(re.findall(r"(?<!\{)\{(\d+)\}(?!\})", text.replace("{{", "").replace("}}", "")))


def read_untranslated():
    out = set()
    if not os.path.exists(UNTRANSLATED): return out
    module = None
    for line in open(UNTRANSLATED, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line or line.startswith("#"): continue
        if line.startswith("[") and line.endswith("]"): module = line[1:-1]; continue
        out.add((module, json.loads(line)))
    return out


def typography(lang, english, text):
    """Problems with the typography of a translation."""
    problems = []
    if "“" in english or "”" in english:
        if lang == "de" and re.search(r"[“”](?![^„]*„)", text) and "„" not in text: problems.append("German quotes are „…“")
        if lang in ("fr", "es") and re.search(r"[“”„]", text): problems.append("quotes are «…»")
    if '"' in text and '"' not in english: problems.append("straight quotes")
    if lang == "fr":
        if re.search(r"« |«(?! )", text) or re.search(r" »|(?<! )»", text): problems.append("« and » need a no-break space inside")
        if re.search(r" [?!:;](\s|$)|[\w»)’][?!:;](\s|$|»)", text):
            problems.append("a no-break space goes before ? ! : ;")
    if lang == "es":
        if re.search(r"\?", text) and "¿" not in text and "?" in english: problems.append("¿ is missing")
        if re.search(r"!", text) and "¡" not in text and "!" in english: problems.append("¡ is missing")
    if "..." in text: problems.append("three dots instead of …")
    if "'" in text and "'" not in english: problems.append("straight apostrophe instead of ’")
    return problems


# ---- the check

def check(verbose=False):
    problems = []
    used = collections.defaultdict(dict)      # module -> key -> (file, line, plural)
    untranslated = read_untranslated(); exempt_used = set()
    for f in swift_files():
        src = open(f, encoding="utf-8").read(); mod = module_of(f)
        lits = S.literals(src)
        for i, lit in enumerate(lits):
            kind = classify(src, lit)
            rel = os.path.relpath(f, ROOT)
            if kind == "marked":
                found = marked_key(src, lit)
                if found: used[mod][found[0]] = (rel, lit.line, found[1])
                continue
            if kind == "skip": continue
            if not prose(lit.text): continue
            if (mod, lit.text) in untranslated or (None, lit.text) in untranslated:
                exempt_used.add((mod, lit.text)); continue
            problems.append(f"{rel}:{lit.line}: not marked for translation: {json.dumps(lit.text, ensure_ascii=False)}")
    for top in RUST:
        for f in sorted(glob.glob(os.path.join(ROOT, top, "*.rs"))):
            src = open(f, encoding="utf-8").read()
            for m in re.finditer(r'\btr\("((?:[^"\\]|\\.)*)"', src):
                used["server"][m.group(1)] = (os.path.relpath(f, ROOT), src.count("\n", 0, m.start()) + 1, False)
    seen = collections.defaultdict(dict)
    for lang in LANGS:
        files = {os.path.basename(p)[:-5] for p in glob.glob(os.path.join(CATALOGS, lang, "*.json"))}
        for mod in sorted(set(used) | files):
            cat = load_catalog(lang, mod)
            for key, (rel, line, plural) in sorted(used.get(mod, {}).items()):
                if key not in cat and mod != "server" and key in load_catalog(lang, "LarkspurKit"): continue  # the kit's own, found at run time
                if key not in cat:
                    problems.append(f"{rel}:{line}: missing in {lang}/{mod}.json: {json.dumps(key, ensure_ascii=False)}"); continue
                value = cat[key]
                english = re.sub(r"^\[[^\]]*\] ", "", key)
                if plural:
                    if not isinstance(value, dict) or "one" not in value or "other" not in value:
                        problems.append(f"{lang}/{mod}.json: {json.dumps(key, ensure_ascii=False)} needs the forms one and other"); continue
                    if lang in ("fr", "es") and "{0}" in value["other"] and "many" not in value:
                        problems.append(f"{lang}/{mod}.json: {json.dumps(key, ensure_ascii=False)} needs the form many")
                    forms = value.values()
                    if placeholders(value["other"]) != placeholders(english) and not placeholders(value["other"]) <= placeholders(english):
                        problems.append(f"{lang}/{mod}.json: placeholders differ in {json.dumps(key, ensure_ascii=False)}")
                else:
                    if not isinstance(value, str):
                        problems.append(f"{lang}/{mod}.json: {json.dumps(key, ensure_ascii=False)} has forms but no count"); continue
                    forms = [value]
                    if placeholders(value) != placeholders(english):
                        problems.append(f"{lang}/{mod}.json: placeholders differ in {json.dumps(key, ensure_ascii=False)}: {json.dumps(value, ensure_ascii=False)}")
                for form in forms:
                    if not form.strip(): problems.append(f"{lang}/{mod}.json: empty translation of {json.dumps(key, ensure_ascii=False)}")
                    if placeholders(form) - placeholders(english):
                        problems.append(f"{lang}/{mod}.json: unknown placeholder in {json.dumps(key, ensure_ascii=False)}")
                    for p in typography(lang, english, form):
                        problems.append(f"{lang}/{mod}.json: {p}: {json.dumps(form, ensure_ascii=False)}")
                if not key.startswith("["):
                    other = seen[lang].get(key)
                    if other and other[1] != value:
                        problems.append(f"{lang}: {json.dumps(key, ensure_ascii=False)} is {json.dumps(other[1], ensure_ascii=False)} in {other[0]} but {json.dumps(value, ensure_ascii=False)} in {mod}")
                    seen[lang].setdefault(key, (mod, value))
            for key in sorted(set(cat) - set(used.get(mod, {}))):
                # A program may say a text of the kit its own way, as French elides "À propos d’…".
                if mod != "LarkspurKit" and key in load_catalog(lang, "LarkspurKit"): continue
                if not key.startswith("@"):
                    problems.append(f"{lang}/{mod}.json: not used any more: {json.dumps(key, ensure_ascii=False)}")
    stale = {e for e in untranslated if e not in exempt_used and (e[0], e[1]) not in exempt_used}
    if verbose:
        for m, t in sorted(stale, key=str): print(f"untranslated.txt: not found any more: [{m}] {json.dumps(t, ensure_ascii=False)}")
    total = sum(len(v) for v in used.values())
    for p in problems: print(p)
    print(f"{total} marked texts in {len(used)} modules, {len(LANGS)} languages: {len(problems)} problems")
    return not problems


if __name__ == "__main__":
    sys.exit(0 if check("--verbose" in sys.argv) else 1)
