#!/usr/bin/env python3
"""A computer with Wi-Fi, Bluetooth, a battery and energy modes, on a bus of its own.
A test changes it through the method Run of larkspur.Fake, with the names below."""
import os, sys
import dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib
dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
bus = dbus.bus.BusConnection(sys.argv[1]); PROPS = "org.freedesktop.DBus.Properties"; objects = {}; log = []
def O(p): return dbus.ObjectPath(p)
def D(**v): return dbus.Dictionary(v, signature="sv")
class Thing(dbus.service.Object):
    def __init__(self, path, **interfaces):
        super().__init__(bus, path); self.path = path; objects[path] = self
        self.values = {i.replace("_", "."): v for i, v in interfaces.items()}
    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, i, k): return self.values[i][k]
    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, i): return dbus.Dictionary(self.values.get(i, {}), signature="sv")
    @dbus.service.method(PROPS, in_signature="ssv")
    def Set(self, i, k, v): log.append(f"set {k} {v}"); self.change(i, **{k: v}); hooks.get(k, lambda v: None)(v)
    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, i, v, gone): pass
    def change(self, i, **v): self.values[i].update(v); self.PropertiesChanged(i, dbus.Dictionary(v, signature="sv"), dbus.Array([], signature="s"))
    def gone(self): self.remove_from_connection(); objects.pop(self.path, None)

# --- NetworkManager
NM = "org.freedesktop.NetworkManager"; ROOT = "/org/freedesktop/NetworkManager"
class Device(Thing):
    @dbus.service.signal(NM + ".Device", signature="uuu")
    def StateChanged(self, new, old, why): pass
    def go(self, state, why=0): old = self.values[NM + ".Device"]["State"]; self.change(NM + ".Device", State=dbus.UInt32(state)); self.StateChanged(state, old, why)
    @dbus.service.method(NM + ".Device")
    def Disconnect(self): log.append("disconnect"); self.change(RADIO, ActiveAccessPoint=O("/")); self.go(30)
    @dbus.service.method(NM + ".Device.Wireless", in_signature="a{sv}")
    def RequestScan(self, o): log.append("scan")
    @dbus.service.method(NM + ".Device", in_signature="a{sa{sv}}tu")
    def Reapply(self, s, version, flags):
        log.append("reapply " + self.values[NM + ".Device"]["Interface"])
        four = wired_settings.groups.get("ipv4", {})
        if four.get("method") == "manual":
            ip4.change(NM + ".IP4Config", AddressData=dbus.Array([D(address=a["address"], prefix=a["prefix"]) for a in four["address-data"]], signature="a{sv}"), Gateway=four.get("gateway", ""))
        dns = [".".join(str((int(n) >> (8 * i)) & 255) for i in range(4)) for n in four.get("dns", [])]
        if dns: ip4.change(NM + ".IP4Config", NameserverData=dbus.Array([D(address=a) for a in dns], signature="a{sv}"))
RADIO = NM + ".Device.Wireless"
class Saved(Thing):
    def __init__(self, path, name, password=""): super().__init__(path); self.name = name; self.password = password
    @dbus.service.method(NM + ".Settings.Connection", out_signature="a{sa{sv}}")
    def GetSettings(self): return {"connection": D(id=self.name, type="802-11-wireless"), "802-11-wireless": D(ssid=dbus.ByteArray(self.name.encode()))}
    @dbus.service.method(NM + ".Settings.Connection")
    def Delete(self): log.append("delete " + self.name); self.gone(); settings.ConnectionRemoved(O(self.path))
class Wired(Saved):
    """The settings of the cable, which can be changed."""
    def __init__(self, path):
        super().__init__(path, "Wired connection 1")
        self.groups = {"connection": D(id=self.name, type="802-3-ethernet", uuid="5e1f"), "802-3-ethernet": D(), "ipv4": D(method="auto", addresses=dbus.Array([], signature="au")), "ipv6": D(method="auto")}
    @dbus.service.method(NM + ".Settings.Connection", out_signature="a{sa{sv}}")
    def GetSettings(self): return {k: dbus.Dictionary(v, signature="sv") for k, v in self.groups.items()}
    @dbus.service.method(NM + ".Settings.Connection", in_signature="a{sa{sv}}")
    def Update(self, s):
        self.groups = {str(k): dict(v) for k, v in s.items()}; four = self.groups["ipv4"]
        if "addresses" in four: raise dbus.DBusException("addresses and address-data both", name=NM + ".Settings.Connection.InvalidProperty")
        def fmt(v): return "[" + ",".join(str(int(x)) for x in v) + "]" if isinstance(v, list) else str(int(v)) if isinstance(v, (bool, int)) else str(v)
        log.append("update " + " ".join(f"{k}={fmt(four[k])}" for k in sorted(four) if k != "address-data") + "".join(f" {a['address']}/{a['prefix']}" for a in four.get("address-data", [])))
        if self.groups["ipv6"].get("dns"): log.append("dns6 " + " ".join(bytes(b).hex() for b in self.groups["ipv6"]["dns"]))
class Tunnel(Saved):
    @dbus.service.method(NM + ".Settings.Connection", out_signature="a{sa{sv}}")
    def GetSettings(self): return {"connection": D(id=self.name, type="wireguard")}
class Settings(Thing):
    @dbus.service.method(NM + ".Settings", out_signature="ao")
    def ListConnections(self): return dbus.Array([O(p) for p, o in objects.items() if isinstance(o, Saved)], signature="o")
    @dbus.service.signal(NM + ".Settings", signature="o")
    def NewConnection(self, p): pass
    @dbus.service.signal(NM + ".Settings", signature="o")
    def ConnectionRemoved(self, p): pass
PASSWORDS = {"Garden": "marigold77", "Home": "x", "Office": "tulip-desk-9"}; count = 10
class Manager(Thing):
    def join(self, saved, point):
        name = saved.name; right = not PASSWORDS.get(name) or PASSWORDS[name] == saved.password or name == "Home"
        steps = [(40, 0), (50, 0), (60, 0), (70, 0), (100, 0)] if right else [(40, 0), (50, 0), (60, 0), (120, 7)]
        wlan.change(RADIO, ActiveAccessPoint=O(point))
        def step():
            state, why = steps.pop(0); wlan.go(state, why)
            if state == 120: wlan.change(RADIO, ActiveAccessPoint=O("/")); wlan.go(30)
            return bool(steps)
        GLib.timeout_add(150, step)
    @dbus.service.method(NM, in_signature="ooo", out_signature="o")
    def ActivateConnection(self, c, d, p):
        if isinstance(objects[c], Tunnel):
            log.append("tunnel " + objects[c].name); way = Thing(ROOT + "/ActiveConnection/9", **{NM + ".Connection.Active": dict(Connection=O(c), State=dbus.UInt32(1), Type="wireguard")})
            self.change(NM, ActiveConnections=dbus.Array([O(way.path)], signature="o")); GLib.timeout_add(400, lambda: way.change(NM + ".Connection.Active", State=dbus.UInt32(2))); return O(way.path)
        log.append("activate " + objects[c].name); self.join(objects[c], next(q for q, o in points.items() if bytes(o.values[POINT]["Ssid"]).decode() == objects[c].name)); return O(ROOT + "/ActiveConnection/1")
    @dbus.service.method(NM, in_signature="a{sa{sv}}oo", out_signature="oo")
    def AddAndActivateConnection(self, s, d, p):
        global count; count += 1; safety = s.get("802-11-wireless-security", {}); x = s.get("802-1x", {})
        saved = Saved(f"{ROOT}/Settings/{count}", bytes(s["802-11-wireless"]["ssid"]).decode(), str(safety.get("psk", x.get("password", ""))))
        log.append(f"join {saved.name} {safety.get('key-mgmt', 'open')}")
        if x:
            files = {k: bytes(v).decode().rstrip("\0") for k, v in x.items() if k in ("ca-cert", "client-cert", "private-key")}
            log.append("eap " + " ".join([str(x["eap"][0]), str(x["identity"])] + [f"{k}={x[k]}" for k in ("anonymous-identity", "domain-suffix-match", "phase2-auth", "system-ca-certs") if k in x] + [f"{k}={v}" for k, v in sorted(files.items())]))
        settings.NewConnection(O(saved.path)); self.join(saved, p); return O(saved.path), O(ROOT + "/ActiveConnection/1")
    @dbus.service.method(NM, in_signature="o")
    def DeactivateConnection(self, p): log.append("close"); objects[p].gone(); self.change(NM, ActiveConnections=dbus.Array([], signature="o"))
POINT = NM + ".AccessPoint"; points = {}
def point(name, strength, keys=0x100):
    path = f"{ROOT}/AccessPoint/{len(points) + 1}"
    points[path] = Thing(path, **{POINT: dict(Ssid=dbus.ByteArray(name.encode()), Strength=dbus.Byte(strength), Flags=dbus.UInt32(1 if keys else 0), WpaFlags=dbus.UInt32(0), RsnFlags=dbus.UInt32(keys))}); return path
for a in [("Home", 88), ("Garden", 52), ("Café Gratis", 34, 0), ("Office", 61, 0x200), ("Attic", 15), ("Home", 40)]: point(*a)
U = dbus.UInt32
wired_settings = Wired(ROOT + "/Settings/3")
eth = Device(ROOT + "/Devices/1", **{NM + ".Device": dict(DeviceType=U(1), State=U(20), Interface="eth0", Ip4Config=O(ROOT + "/IP4Config/2"), ActiveConnection=O("/"), AvailableConnections=dbus.Array([O(wired_settings.path)], signature="o"))})
wlan = Device(ROOT + "/Devices/2", **{NM + ".Device": dict(DeviceType=U(2), State=U(100), Interface="wlan0", HwAddress="02:00:5E:10:00:07", Ip4Config=O(ROOT + "/IP4Config/1")), RADIO: dict(AccessPoints=dbus.Array([O(p) for p in points], signature="o"), ActiveAccessPoint=O(f"{ROOT}/AccessPoint/1"))})
ip4 = Thing(ROOT + "/IP4Config/2", **{NM + ".IP4Config": dict(AddressData=dbus.Array([D(address="198.51.100.40", prefix=U(24))], signature="a{sv}"), Gateway="198.51.100.1", NameserverData=dbus.Array([D(address="198.51.100.1")], signature="a{sv}"))})
Thing(ROOT + "/IP4Config/1", **{NM + ".IP4Config": dict(AddressData=dbus.Array([D(address="192.0.2.17", prefix=U(24))], signature="a{sv}"), Gateway="192.0.2.1", NameserverData=dbus.Array([D(address="192.0.2.53")], signature="a{sv}"))})
manager = Manager(ROOT, **{NM: dict(Devices=dbus.Array([O(eth.path), O(wlan.path)], signature="o"), WirelessEnabled=True, WirelessHardwareEnabled=True, Connectivity=U(4), ActiveConnections=dbus.Array([], signature="o"))})
settings = Settings(ROOT + "/Settings"); Saved(ROOT + "/Settings/1", "Home", "x"); Tunnel(ROOT + "/Settings/2", "Work")
def wifi(on):
    if on: wlan.change(RADIO, ActiveAccessPoint=O(f"{ROOT}/AccessPoint/1")); wlan.go(100)
    else: wlan.change(RADIO, ActiveAccessPoint=O("/")); wlan.go(20)
def wired(on):
    eth.change(NM + ".Device", ActiveConnection=O(ROOT + "/ActiveConnection/2" if on else "/")); eth.go(100 if on else 20)
Thing(ROOT + "/ActiveConnection/2", **{NM + ".Connection.Active": dict(Connection=O(wired_settings.path), State=U(2), Type="802-3-ethernet")})

# --- Bluetooth
OM = "org.freedesktop.DBus.ObjectManager"
class Blue(Thing):
    @dbus.service.method("org.bluez.Device1")
    def Connect(self): log.append("connect " + self.values["org.bluez.Device1"]["Name"])
    @dbus.service.method("org.bluez.Device1")
    def Disconnect(self): log.append("leave " + self.values["org.bluez.Device1"]["Name"]); self.change("org.bluez.Device1", Connected=False)
class Headset(Blue):
    @dbus.service.method("org.bluez.Device1", async_callbacks=("ok", "fail"))
    def Connect(self, ok, fail):
        def done(): self.change("org.bluez.Device1", Connected=True); ok()
        GLib.timeout_add(500, done)
class Far(Blue):
    @dbus.service.method("org.bluez.Device1", async_callbacks=("ok", "fail"))
    def Connect(self, ok, fail): GLib.timeout_add(300, lambda: fail(dbus.DBusException("Host is down", name="org.bluez.Error.Failed")))
agent = None
class Ready(Blue):
    """One that wants to see that the same code is shown on both sides."""
    @dbus.service.method("org.bluez.Device1", async_callbacks=("ok", "fail"))
    def Pair(self, ok, fail):
        def yes(*_): log.append("paired"); self.change("org.bluez.Device1", Paired=True); ok()
        def no(x): log.append("refused"); fail(dbus.DBusException("no", name="org.bluez.Error.AuthenticationRejected"))
        bus.call_async(agent[0], agent[1], "org.bluez.Agent1", "RequestConfirmation", "ou", (O(self.path), dbus.UInt32(4711)), yes, no)
class Agents(Thing):
    @dbus.service.method("org.bluez.AgentManager1", in_signature="os", sender_keyword="who")
    def RegisterAgent(self, path, kind, who): global agent; agent = (who, path); log.append("agent")
    @dbus.service.method("org.bluez.AgentManager1", in_signature="o")
    def RequestDefaultAgent(self, path): pass
    @dbus.service.method("org.bluez.AgentManager1", in_signature="o")
    def UnregisterAgent(self, path): global agent; agent = None
class Adapter(Thing):
    @dbus.service.method("org.bluez.Adapter1")
    def StartDiscovery(self): log.append("look")
    @dbus.service.method("org.bluez.Adapter1")
    def StopDiscovery(self): log.append("look no more")
    @dbus.service.method("org.bluez.Adapter1", in_signature="o")
    def RemoveDevice(self, p): log.append("forget " + objects[p].values["org.bluez.Device1"]["Name"]); objects[p].gone(); root.InterfacesRemoved(p, ["org.bluez.Device1"])
class BlueRoot(Thing):
    @dbus.service.signal(OM, signature="oas")
    def InterfacesRemoved(self, p, i): pass
    @dbus.service.method(OM, out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self): return {O(p): {i: dbus.Dictionary(v, signature="sv") for i, v in o.values.items()} for p, o in objects.items() if p.startswith("/org/bluez")}
def device(kind, n, name, icon, paired=True, connected=False, **more):
    return kind(f"/org/bluez/hci0/dev_{n}", **{"org.bluez.Device1": dict(Name=name, Alias=name, Icon=icon, Paired=paired, Connected=connected), **more})
root = BlueRoot("/"); Agents("/org/bluez"); Adapter("/org/bluez/hci0", org_bluez_Adapter1=dict(Powered=True))
device(Headset, 1, "Studio Headphones", "audio-headphones", org_bluez_Battery1=dict(Percentage=dbus.Byte(74))); device(Blue, 2, "Desk Mouse", "input-mouse", connected=True, org_bluez_Battery1=dict(Percentage=dbus.Byte(40)))
device(Far, 3, "Old Keyboard", "input-keyboard"); device(Ready, 4, "Somebody's TV", "video-display", paired=False)

# --- Battery and energy
UP = "org.freedesktop.UPower.Device"; PPD = "net.hadess.PowerProfiles"
cell = Thing("/org/freedesktop/UPower/devices/DisplayDevice", **{UP: dict(IsPresent=True, Type=U(2), State=U(2), Percentage=dbus.Double(64), TimeToEmpty=dbus.Int64(3 * 3600 + 1500), TimeToFull=dbus.Int64(0))})
modes = Thing("/net/hadess/PowerProfiles", **{PPD: dict(ActiveProfile="balanced", Profiles=dbus.Array([D(Profile=p, Driver="fake") for p in ("power-saver", "balanced", "performance")], signature="a{sv}"))})
def battery(percent, state=2, left=0): cell.change(UP, Percentage=dbus.Double(percent), State=U(state), TimeToEmpty=dbus.Int64(left), TimeToFull=dbus.Int64(left))
hooks = {"WirelessEnabled": wifi}

# --- Administrators: what needs one asks the agent of the session first
PK = "org.freedesktop.PolicyKit1"; keeper = None; cookies = 0
class Authority(Thing):
    @dbus.service.method(PK + ".Authority", in_signature="(sa{sv})ss", sender_keyword="who")
    def RegisterAuthenticationAgent(self, subject, locale, path, who): global keeper; keeper = (who, path); log.append(f"keeper of {subject[0]} {subject[1].get('session-id')}")
def allowed(what, then, fail):
    """Runs `then` if the user knows the password of somebody who may."""
    global cookies; cookies += 1
    def no(x): log.append("not allowed"); fail(dbus.DBusException("Not authorized", name="org.freedesktop.DBus.Error.AccessDenied"))
    if not keeper: return no(None)
    people = dbus.Array([("unix-user", D(uid=U(os.getuid()))), ("unix-user", D(uid=U(0)))], signature="(sa{sv})")
    bus.call_async(keeper[0], keeper[1], PK + ".AuthenticationAgent", "BeginAuthentication", "sssa{ss}sa(sa{sv})",
                   ("org.example.test", f"Authentication is required to {what}.", "", dbus.Dictionary({}, signature="ss"), f"cookie{cookies}", people), lambda *_: (log.append("allowed"), then()), no, timeout=100)
def asks(interface, inside, what):
    """A method that only administrators may use."""
    def make(f):
        def method(self, *a, ok=None, fail=None): allowed(what, lambda: ok(*[r for r in [f(self, *a)] if r is not None]), fail)
        names = f.__code__.co_varnames[1:f.__code__.co_argcount]; space = {"method": method}
        exec(f"def {f.__name__}(self, {', '.join(names)}, ok=None, fail=None): method(self, {', '.join(names)}, ok=ok, fail=fail)", space)
        out = {"CreateUser": "o"}.get(f.__name__, "")
        return dbus.service.method(interface, in_signature=inside, out_signature=out, async_callbacks=("ok", "fail"))(space[f.__name__])
    return make
Authority("/org/freedesktop/PolicyKit1/Authority", **{PK + ".Authority": {}})

FIRE = "org.larkspur.Firewall1"
class Fire(Thing):
    @asks(FIRE, "bbbb", "change the firewall")
    def Set(self, on, block, stealth, ssh):
        log.append(f"firewall {int(on)} {int(block)} {int(stealth)} {int(ssh)}"); self.change(FIRE, On=bool(on), BlockAll=bool(block), Stealth=bool(stealth), RemoteLogin=bool(ssh))
Fire("/org/larkspur/Firewall1", **{FIRE: dict(On=False, BlockAll=False, Stealth=False, RemoteLogin=False)})

TIME = "org.freedesktop.timedate1"; NAME = "org.freedesktop.hostname1"; LOCALE = "org.freedesktop.locale1"; WHO = "org.freedesktop.Accounts"
class Time(Thing):
    @dbus.service.method(TIME, out_signature="as")
    def ListTimezones(self): return ["America/Buenos_Aires", "America/New_York", "Asia/Kolkata", "Europe/Berlin", "Europe/London", "UTC"]
    @asks(TIME, "sb", "set the system timezone")
    def SetTimezone(self, zone, i): log.append("zone " + zone); self.change(TIME, Timezone=zone)
    @asks(TIME, "bb", "control whether network time synchronization shall be enabled")
    def SetNTP(self, on, i): log.append(f"automatic time {bool(on)}"); self.change(TIME, NTP=bool(on))
    @asks(TIME, "xbb", "set the system time")
    def SetTime(self, t, relative, i): log.append(f"time {int(t)}")
Time("/org/freedesktop/timedate1", **{TIME: dict(Timezone="Etc/UTC", NTP=True, CanNTP=True, NTPSynchronized=True)})
class Name(Thing):
    @asks(NAME, "sb", "set the pretty hostname")
    def SetPrettyHostname(self, name, i): log.append("name " + name); self.change(NAME, PrettyHostname=name)
    # The real one keeps the permission for a while.
    @dbus.service.method(NAME, in_signature="sb")
    def SetStaticHostname(self, name, i): log.append("host " + name); self.change(NAME, Hostname=name)
Name("/org/freedesktop/hostname1", **{NAME: dict(PrettyHostname="", Hostname="larkspur-dev")})
class Language(Thing):
    @asks(LOCALE, "asb", "set the system locale")
    def SetLocale(self, all, i): log.append("locale " + all[0]); self.change(LOCALE, Locale=dbus.Array(all, signature="s"))
Language("/org/freedesktop/locale1", **{LOCALE: dict(Locale=dbus.Array(["LANG=C.UTF-8"], signature="s"))})
class User(Thing):
    @dbus.service.signal(WHO + ".User")
    def Changed(self): pass
    def put(self, **v): self.values[WHO + ".User"].update(v); self.Changed()
    @asks(WHO + ".User", "s", "change the user data")
    def SetRealName(self, name): log.append("call " + name); self.put(RealName=name)
    @asks(WHO + ".User", "i", "change the user data")
    def SetAccountType(self, kind): log.append(f"kind {int(kind)}"); self.put(AccountType=kind)
    @dbus.service.method(WHO + ".User", in_signature="ss")
    def SetPassword(self, hash, hint): log.append("hash " + hash[:3]); self.put()
class Accounts(Thing):
    @dbus.service.signal(WHO, signature="o")
    def UserAdded(self, p): pass
    @dbus.service.signal(WHO, signature="o")
    def UserDeleted(self, p): pass
    @dbus.service.method(WHO, out_signature="ao")
    def ListCachedUsers(self): return dbus.Array([O(p) for p, o in objects.items() if isinstance(o, User)], signature="o")
    @asks(WHO, "ssi", "add a user")
    def CreateUser(self, login, name, kind): log.append(f"new {login} {name} {int(kind)}"); u = user(1500, login, name, int(kind)); self.UserAdded(O(u.path)); return O(u.path)
    @asks(WHO, "xb", "delete a user")
    def DeleteUser(self, uid, files): log.append(f"delete {int(uid)} {bool(files)}"); p = f"{accounts.path}/User{int(uid)}"; objects[p].gone(); self.UserDeleted(O(p))
def user(uid, login, name, kind=0): return User(f"/org/freedesktop/Accounts/User{uid}", **{WHO + ".User": dict(Uid=dbus.UInt64(uid), UserName=login, RealName=name, AccountType=dbus.Int32(kind), IconFile="", SystemAccount=False)})
accounts = Accounts("/org/freedesktop/Accounts", **{WHO: {}}); user(os.getuid(), "dev", "Robin Fields", 1); user(1400, "kim", "Kim Meadow")

# --- The login service: one session, and a computer that only pretends to sleep
LOGIN = "org.freedesktop.login1"; held = []
class Login(Thing):
    @dbus.service.method(LOGIN + ".Manager", in_signature="s", out_signature="o")
    def GetSession(self, id): return O(session.path)
    @dbus.service.method(LOGIN + ".Manager", in_signature="u", out_signature="o")
    def GetSessionByPID(self, pid): return O(session.path)
    @dbus.service.method(LOGIN + ".Manager", in_signature="ssss", out_signature="h")
    def Inhibit(self, what, who, why, mode):
        ours, theirs = os.pipe(); held.append(ours); log.append(f"hold {what} {mode}")
        def let(fd, _): os.close(fd); held.remove(fd); log.append("let"); return False
        GLib.io_add_watch(ours, GLib.IO_HUP, let); out = dbus.types.UnixFd(theirs); os.close(theirs); return out
    @dbus.service.method(LOGIN + ".Manager", out_signature="s")
    def CanSuspend(self): return "yes"
    @dbus.service.method(LOGIN + ".Manager", out_signature="s")
    def CanReboot(self): return "yes"
    @dbus.service.method(LOGIN + ".Manager", out_signature="s")
    def CanPowerOff(self): return "yes"
    @dbus.service.method(LOGIN + ".Manager", in_signature="b")
    def Suspend(self, ask): log.append("suspend")
    @dbus.service.method(LOGIN + ".Manager", in_signature="b")
    def Reboot(self, ask): log.append("reboot")
    @dbus.service.method(LOGIN + ".Manager", in_signature="b")
    def PowerOff(self, ask): log.append("power off")
    @dbus.service.signal(LOGIN + ".Manager", signature="b")
    def PrepareForSleep(self, begins): pass
class Session(Thing):
    @dbus.service.method(LOGIN + ".Session", in_signature="b")
    def SetLockedHint(self, on): log.append(f"locked {bool(on)}")
    @dbus.service.signal(LOGIN + ".Session")
    def Lock(self): pass
    @dbus.service.signal(LOGIN + ".Session")
    def Unlock(self): pass
login = Login("/org/freedesktop/login1", **{LOGIN + ".Manager": dict(BlockInhibited="")}); session = Session("/org/freedesktop/login1/session/_37", **{LOGIN + ".Session": {}})

class Control(dbus.service.Object):
    @dbus.service.method("larkspur.Fake", in_signature="s", out_signature="s")
    def Run(self, code): return str(eval(code, globals()))
Control(bus, "/fake")
names = [dbus.service.BusName(n, bus) for n in (NM, "org.bluez", "org.freedesktop.UPower", PPD, PK, TIME, NAME, LOCALE, WHO, LOGIN, FIRE, "larkspur.Fake")]
GLib.MainLoop().run()
