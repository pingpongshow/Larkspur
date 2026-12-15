"""Finds the string literals in Swift source, with what is interpolated into them.

Used by languages_check.py, which looks for text that is shown but not marked for
translation, and for marked text that a catalog lacks. It knows as much of Swift's
grammar as that needs: comments, plain, multi-line and raw strings, and
interpolations with strings inside them.
"""
import re
from dataclasses import dataclass, field

ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}


@dataclass
class Literal:
    start: int                      # offset of the opening quote (or of the first #)
    end: int                        # offset just after the closing quote (and #s)
    parts: list = field(default_factory=list)   # str for text, ("expr", source) for \( )
    line: int = 0

    @property
    def text(self):
        """The text with {0}, {1}… for what is interpolated, as the translation layer keys it."""
        out, n = [], 0
        for p in self.parts:
            if isinstance(p, str):
                out.append(p.replace("{", "{{").replace("}", "}}"))
            else:
                out.append("{%d}" % n); n += 1
        return "".join(out)

    @property
    def plain(self):
        """The text alone, with what is interpolated left out."""
        return "".join(p for p in self.parts if isinstance(p, str))

    @property
    def expressions(self):
        return [p[1] for p in self.parts if not isinstance(p, str)]


def _skip_comment(s, i):
    """At a comment, the offset after it; otherwise i."""
    if s.startswith("//", i):
        j = s.find("\n", i)
        return len(s) if j < 0 else j
    if s.startswith("/*", i):
        depth, j = 1, i + 2
        while j < len(s) and depth:
            if s.startswith("/*", j): depth += 1; j += 2
            elif s.startswith("*/", j): depth -= 1; j += 2
            else: j += 1
        return j
    return i


def _string(s, i):
    """Reads the literal that starts at i (a quote or #). Returns (Literal, end)."""
    start, hashes = i, 0
    while s[i] == "#": hashes += 1; i += 1
    multi = s.startswith('"""', i)
    i += 3 if multi else 1
    close = ('"""' if multi else '"') + "#" * hashes
    escape = "\\" + "#" * hashes
    parts, buf = [], []
    while i < len(s):
        if s.startswith(close, i):
            i += len(close); break
        if s.startswith(escape, i):
            j = i + len(escape)
            c = s[j] if j < len(s) else ""
            if c == "(":
                depth, k = 1, j + 1
                while k < len(s) and depth:
                    k2 = _skip_comment(s, k)
                    if k2 != k: k = k2; continue
                    ch = s[k]
                    if ch == '"' or (ch == "#" and re.match(r'#+"', s[k:])):
                        _, k = _string(s, k); continue
                    if ch == "(": depth += 1
                    elif ch == ")": depth -= 1
                    k += 1
                if buf: parts.append("".join(buf)); buf = []
                parts.append(("expr", s[j + 1:k - 1].strip()))
                i = k; continue
            if c == "u" and s.startswith("{", j + 1):
                k = s.index("}", j)
                buf.append(chr(int(s[j + 2:k], 16))); i = k + 1; continue
            if multi and c in "\n":            # a line that goes on
                i = j + 1; continue
            if c in ESCAPES:
                buf.append(ESCAPES[c]); i = j + 1; continue
            buf.append(s[i]); i += 1; continue
        if not multi and s[i] == "\n":       # not a string after all
            break
        buf.append(s[i]); i += 1
    if buf: parts.append("".join(buf))
    if multi: parts = _dedent(parts)
    return Literal(start, i, parts), i


def _dedent(parts):
    """A multi-line literal loses its first line break and the indentation of its closing quotes."""
    if not parts: return parts
    if isinstance(parts[0], str) and parts[0].startswith("\n"): parts[0] = parts[0][1:]
    last = parts[-1]
    indent = ""
    if isinstance(last, str):
        m = re.search(r"\n([ \t]*)$", last)
        if m: indent = m.group(1); parts[-1] = last[:m.start()]
        elif re.fullmatch(r"[ \t]*", last): parts[-1] = ""
    if indent:
        parts = [p.replace("\n" + indent, "\n") if isinstance(p, str) else p for p in parts]
        if isinstance(parts[0], str) and parts[0].startswith(indent): parts[0] = parts[0][len(indent):]
    return [p for p in parts if p != ""]


def literals(s, offset=0):
    """Every string literal outside of comments, in order, with the call it is an argument of.

    Literals inside interpolations follow the one they are in, with `inner` set.
    """
    out, i = [], 0
    stack = []          # [name, argument index, offset where the argument starts]
    while i < len(s):
        j = _skip_comment(s, i)
        if j != i: i = j; continue
        c = s[i]
        if c == '"' or (c == "#" and re.match(r'#+"', s[i:i + 8])):
            lit, i = _string(s, i)
            lit.start += offset; lit.end += offset
            lit.call = None
            if stack:
                name, index, arg = stack[-1]
                m = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*$", s[arg:lit.start - offset])
                lit.call = (name, m.group(1) if m else None, index)
            lit.inner = False
            out.append(lit)
            # literals inside what is interpolated
            pos = lit.start - offset
            for p in lit.parts:
                if not isinstance(p, str):
                    k = s.find(p[1], pos)
                    if k >= 0:
                        for inner in literals(p[1], offset + k):
                            inner.inner = True; out.append(inner)
                        pos = k + len(p[1])
            continue
        if c == "(" or c == "[":
            m = re.search(r"(\.?)([A-Za-z_][A-Za-z0-9_]*)\s*$", s[max(0, i - 80):i]) if c == "(" else None
            stack.append([(m.group(1) + m.group(2)) if m else c, 0, i + 1])
        elif c == "{":
            stack.append(["{", 0, i + 1])
        elif c in ")]}":
            if stack: stack.pop()
        elif c == "," and stack:
            stack[-1][1] += 1; stack[-1][2] = i + 1
        i += 1
    starts = [0] + [m.end() for m in re.finditer("\n", s)]
    import bisect
    if offset == 0:
        for lit in out: lit.line = bisect.bisect_right(starts, lit.start)
    return out
