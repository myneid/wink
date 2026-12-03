#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
mac="$work/Probe.app/Contents/MacOS"
plugins="$work/Probe.app/Contents/Resources/Plugins"
mkdir -p "$mac" "$plugins"
cp -R Resources/Plugins/org.blink.browser "$plugins/"
swiftc -D WINK_TESTING Sources/{PluginPackage,PluginInstaller,Plugins,SpotifyService,DatabaseURL,MySQLClient,DatabaseBridge,DatabaseWorkbench}.swift Tests/BrowserConsoleChecks/main.swift -o "$mac/probe"
python3 - "$work/port" <<'PY' &
from http.server import BaseHTTPRequestHandler,HTTPServer
import sys
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header('Content-Type','text/html'); self.end_headers()
        self.wfile.write(b"""<title>Local browser test</title><script>
        console.log('guest-isolated=' + (!window.blink && !webkit.messageHandlers.blink && !webkit.messageHandlers.browser));
        </script>""")
server=HTTPServer(('127.0.0.1',0),Handler)
with open(sys.argv[1],'w') as f: print(server.server_port,file=f)
server.serve_forever()
PY
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in {1..50}; do [[ -s "$work/port" ]] && break; sleep 0.1; done
"$mac/probe" "http://127.0.0.1:$(cat "$work/port")/"
