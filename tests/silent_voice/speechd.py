"""Stands in for the voice of the Orca screen reader in tests: writes each thing
said to the file SPOKEN, one per line. The real one needs a sound device."""
import html, os, re, sys

class SSIPCommunicationError(Exception): pass
class SSIPCommandError(Exception): pass
class PunctuationMode: ALL, MOST, SOME, NONE = "all", "most", "some", "none"
class DataMode: TEXT, SSML = "text", "ssml"
class Priority: IMPORTANT, TEXT, MESSAGE, NOTIFICATION, PROGRESS = "important", "text", "message", "notification", "progress"
class CallbackType: INDEX_MARK, BEGIN, END, CANCEL, PAUSE, RESUME = "index_marks", "begin", "end", "cancel", "pause", "resume"

def say(text):
    with open(os.environ["SPOKEN"], "a", encoding="utf-8") as f: f.write(text.replace("\n", " ").strip() + "\n")

class SSIPClient:
    def __init__(self, *args, **kwargs): self.language = "en"
    def speak(self, text, callback=None, **kwargs):
        say(html.unescape(re.sub(r"<[^>]*>", "", text)))
        if callback: callback(CallbackType.BEGIN); callback(CallbackType.END)
    def char(self, char, **kwargs): say(char)
    def key(self, key, **kwargs): say(key)
    def get_rate(self): return 0
    get_pitch = get_volume = get_rate
    def get_language(self): return self.language
    def set_language(self, language): self.language = language
    def get_output_module(self): return "silent"
    def list_output_modules(self): return ("silent",)
    def list_synthesis_voices(self, *args): return (("silent", "en", "none"),)
    def __getattr__(self, name):
        if name.startswith("set_") or name in ("cancel", "stop", "pause", "resume", "close"): return lambda *a, **k: None
        raise AttributeError(name)

class Client(SSIPClient): pass
