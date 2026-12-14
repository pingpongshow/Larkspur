#!/usr/bin/env python3
"""About This Computer in the system menu, and its way to System Information. SHELL_BAR=1."""
from app_rig import *
app = App("SystemInformation", "System Information", "/tmp/about-home")
def shell(): return [n for a in children(Atspi.get_desktop(0)) if "shell" in (a.get_name() or "").lower() for w in children(a) for n in everything(w)]
def press(name):
    def all(): return [n for n in shell() if n.get_name() == name]
    check(f"there is {name}", wait(all), [n.get_name() for n in shell() if n.get_name()][-40:]); all()[-1].do_action(0); pump(0.5)
click(27, 12); pump(0.4); press("About This Computer"); settle(); pump(0.3); shot("1-about")
press("More Info…"); check("System Information opens", wait(lambda: any(w[5] == "org.larkspur.SystemInformation" or "SystemInformation" in w[5] for w in windows()), 10), windows()); settle(); pump(0.6); shot("2-more"); finish()
