#!/usr/bin/env python3
"""The Dictionary: words, forms, slips, the thesaurus, links, another dictionary, and being asked by other programs. SHELL_BAR=1."""
import json
from app_rig import *
app = App("Dictionary", "Dictionary", "/tmp/dictionary-home"); shutil.rmtree(app.home, ignore_errors=True)
own = app.home + "/.local/share/dictd"; os.makedirs(own)
open(own + "/freedict-deu-eng.dict", "w").write("Haus /haʊs/ <neut, n, sg>\n house <n>\n   Synonym: {Gebäude}\nGebäude <n>\n building <n>\n")
DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
def d64(n): return (d64(n // 64) if n >= 64 else "") + DIGITS[n % 64]
whole = open(own + "/freedict-deu-eng.dict", "rb").read(); cut = whole.index("Gebäude <n>".encode())
open(own + "/freedict-deu-eng.index", "w").write(f"Gebäude\t{d64(cut)}\t{d64(len(whole) - cut)}\nHaus\tA\t{d64(cut)}\n")
FILE = app.home + "/.config/larkspur/dictionary.json"
def recent(): return json.load(open(FILE))["recent"] if os.path.exists(FILE) else []
def says(part): return any(part in t for t in steady(app.said)())
def sees(name, part, time=5): check(name, wait(lambda: says(part), time), [t[:60] for t in steady(app.said)()][:60])
def look(word): key(CMD, e.KEY_F); type_text(word); pump(0.2); key(e.KEY_ENTER); settle(); pump(0.3)

app.launch(); sees("it starts", "Nothing is sent", 12); settle(); shot("1-first")
type_text("laven"); check("words while typing", wait(lambda: app.has("lavender")), app.said()); settle(); shot("2-typing"); key(e.KEY_ENTER); sees("Return takes the first", "any of various Old World aromatic shrubs"); settle(); pump(0.3); shot("3-lavender")
look("geese"); sees("a form of a word", "web-footed long-necked"); look("freind"); sees("a slip", "Did you mean one of these?"); settle(); shot("4-slip"); app.press("friend"); sees("and the word that was meant", "a person you know well and regard with affection and trust")
key(CMD, e.KEY_3); sees("the thesaurus", "Opposite"); settle(); pump(0.3); shot("5-thesaurus"); app.press("foe"); sees("its words lead on", "an armed adversary")
key(CMD, e.KEY_LEFTBRACE); sees("back", "Opposite"); check("the words that were seen", "friend" in recent()[:2] and "foe" in recent()[:2], recent())
key(CMD, e.KEY_2); look("run"); sees("with all meanings", "move fast by using one"); settle(); pump(0.3); shot("6-run"); key(CMD, e.KEY_EQUAL); key(CMD, e.KEY_EQUAL); check("bigger text", wait(lambda: json.load(open(FILE))["size"] == 17), open(FILE).read())
look("qwxz"); sees("a word that is none", "Was Not Found")
key(CMD, e.KEY_4); look("haus"); sees("another dictionary", "house <n>"); settle(); pump(0.3); shot("7-german"); sees("its name", "German – English")
key(CMD, e.KEY_1); sees("All has every source", "house <n>"); check("under its name", app.has("German – English"), app.said()); look("lavender"); sees("the meanings in All", "any of various Old World aromatic shrubs"); check("and the thesaurus beside them", app.has("Thesaurus") and (says("A kind of") or says("The same")), app.said()); settle(); pump(0.3); shot("7b-all")
key(CMD, e.KEY_1); app.launch("dict:ice%20cream"); sees("another program asks", "frozen dessert containing cream"); settle(); pump(0.3); shot("8-asked")
key(CMD, e.KEY_F); type_text("violet"); pump(0.3); x, y, w, h = app.place(app.nodes("Look up a word", TEXT)[0]); move(x + 20, y + h / 2); right_click(); app.pick("Look Up “violet”"); check("from the menu of a text", wait(lambda: app.title() == "Dictionary — violet", 10), app.title())
check("nothing crashed", not app.crashed(), app.crashed()); finish()
