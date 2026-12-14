"""A real IMAP server (Dovecot) and a small SMTP server, for this computer only. Needs dovecot-imapd and python3-aiosmtpd."""
import asyncio, imaplib, os, shutil, signal, subprocess, sys, threading, time
from aiosmtpd.controller import Controller
from aiosmtpd.smtp import AuthResult, LoginPassword
HOME, IMAP, SMTP, USER, PASSWORD = "/tmp/larkspur-mail", 10143, 10025, "ada@larch.test", "tree-house"

class Server:
    def __init__(self, home=HOME):
        self.home, self.sent, self.refuses = home, [], False
        shutil.rmtree(home, ignore_errors=True); os.makedirs(home + "/mail"); os.makedirs(home + "/run")
        me = os.environ.get("USER") or subprocess.check_output(["id", "-un"], text=True).strip(); group = subprocess.check_output(["id", "-gn"], text=True).strip()
        open(home + "/dovecot.conf", "w").write(f"""
dovecot_config_version = 2.4.0
dovecot_storage_version = 2.4.0
base_dir = {home}/run
state_dir = {home}/run
protocols = imap
listen = 127.0.0.1
ssl = no
auth_allow_cleartext = yes
auth_mechanisms = plain login
default_internal_user = {me}
default_internal_group = {group}
default_login_user = {me}
mail_uid = {me}
mail_gid = {group}
first_valid_uid = 1
mail_driver = maildir
mail_path = {home}/mail/%{{user}}
log_path = {home}/log
passdb static {{
  password = {PASSWORD}
}}
userdb static {{
  fields {{
    home = {home}/mail
  }}
}}
service imap-login {{
  chroot =
  inet_listener imap {{
    port = {IMAP}
  }}
  inet_listener imaps {{
    port = 0
  }}
}}
service anvil {{
  chroot =
}}
service auth {{
  user = {me}
}}
service stats {{
  chroot =
}}
namespace inbox {{
  inbox = yes
  separator = /
  mailbox Drafts {{
    special_use = \\Drafts
    auto = create
  }}
  mailbox Sent {{
    special_use = \\Sent
    auto = create
  }}
  mailbox Trash {{
    special_use = \\Trash
    auto = create
  }}
  mailbox Junk {{
    special_use = \\Junk
    auto = create
  }}
  mailbox Archive {{
    special_use = \\Archive
    auto = create
  }}
}}
""")
        self.start()
        outer = self
        class Handler:
            async def handle_DATA(self, server, session, envelope):
                if outer.refuses: return "550 5.7.1 We do not like this message"
                outer.sent.append((envelope.mail_from, envelope.rcpt_tos, envelope.content)); return "250 OK"
        def check(server, session, envelope, mechanism, data): return AuthResult(success=isinstance(data, LoginPassword) and data.login.decode() == USER and data.password.decode() == PASSWORD)
        self.smtp = Controller(Handler(), hostname="127.0.0.1", port=SMTP, authenticator=check, auth_required=True, auth_require_tls=False, decode_data=False); self.smtp.start()
    def start(self):
        self.process = subprocess.Popen(["/usr/sbin/dovecot", "-F", "-c", self.home + "/dovecot.conf"], stderr=open(self.home + "/err", "w"))
        for _ in range(100):
            try: self.link = self.connect(); return
            except OSError: time.sleep(0.1)
        raise SystemExit("dovecot does not start: " + open(self.home + "/err").read() + (open(self.home + "/log").read() if os.path.exists(self.home + "/log") else ""))
    def connect(self): i = imaplib.IMAP4("127.0.0.1", IMAP); i.login(USER, PASSWORD); return i
    def stop(self):
        self.process.send_signal(signal.SIGTERM)
        try: self.process.wait(5)
        except subprocess.TimeoutExpired: self.process.kill()
    def close(self): self.smtp.stop(); self.stop()
    # What is in it.
    def add(self, data, box="INBOX", flags="", when=None): r = self.link.append(box, f"({flags})", imaplib.Time2Internaldate(when or time.time()), data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")); assert r[0] == "OK", r
    def count(self, name): n = int(self.link.select(name, readonly=True)[1][0]); self.link.unselect(); return n
    def box(self, name):
        """Subject and flags of everything in a folder."""
        import email, email.header, email.policy
        if not self.count(name): return {}
        self.link.select(name, readonly=True); out = {}
        for d in self.link.fetch("1:*", "(FLAGS BODY.PEEK[HEADER.FIELDS (SUBJECT)])")[1]:
            if isinstance(d, tuple): out[str(email.message_from_bytes(d[1], policy=email.policy.default)["subject"])] = {f.decode() for f in imaplib.ParseFlags(d[0])}
        self.link.unselect(); return out
if __name__ == "__main__":
    s = Server(); print("ready", flush=True)
    try: signal.pause()
    except KeyboardInterrupt: s.close()
