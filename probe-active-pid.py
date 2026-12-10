#!/usr/bin/env python3
"""Report the active KWin window PID on the session bus.

Owns org.dsh.ForegroundProbe, prints the PID passed by the bundled KWin
script (kwin-report-pid.js), then exits.
"""
import sys

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
loop = GLib.MainLoop()


class Probe(dbus.service.Object):
    def __init__(self):
        name = dbus.service.BusName("org.dsh.ForegroundProbe", bus)
        super().__init__(name, "/org/dsh/ForegroundProbe")

    @dbus.service.method("org.dsh.ForegroundProbe", in_signature="u", out_signature="")
    def Report(self, pid):
        print(int(pid), flush=True)
        loop.quit()


probe = Probe()
GLib.timeout_add_seconds(5, loop.quit)
loop.run()
sys.exit(0)
