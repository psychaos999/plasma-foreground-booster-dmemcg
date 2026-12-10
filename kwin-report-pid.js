// Reports the active window PID to the verifier's session-bus service.
var win = workspace.activeWindow;
var pid = (win && win.pid) ? win.pid : 0;
callDBus("org.dsh.ForegroundProbe", "/org/dsh/ForegroundProbe",
         "org.dsh.ForegroundProbe", "Report", pid);
