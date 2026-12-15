"""Minimal NTA Remote stand-in for the push-update test: answers the host's heartbeat with an
`nta_update` offer and records the builds the host reports in sysinfo. Paths only are logged."""
import argparse, json, ssl, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATE = {'requests': [], 'builds': [], 'ids': [], 'password_reports': 0, 'offers': 0}


def main():
    ap = argparse.ArgumentParser()
    for a in ('--url', '--sha', '--size', '--build', '--cert', '--key', '--state'):
        ap.add_argument(a, required=True)
    args = ap.parse_args()
    offer = {'url': args.url, 'sha256': args.sha, 'size': int(args.size), 'build': int(args.build)}
    lock = threading.Lock()

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _reply(self, code, body):
            data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
            self.send_response(code)
            self.send_header('Content-Type', 'text/plain' if isinstance(body, str) else 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            self._reply(200, {})

        def do_POST(self):
            n = int(self.headers.get('Content-Length') or 0)
            try:
                b = json.loads(self.rfile.read(n) or b'{}')
            except ValueError:
                b = {}
            p = self.path.split('?')[0]
            with lock:
                STATE['requests'].append(p)
                if p == '/api/sysinfo':
                    STATE['builds'].append(str(b.get('nta_build', '')))
                    if b.get('id'):
                        STATE['ids'].append(str(b['id']))
                    rsp = 'SYSINFO_UPDATED'
                elif p == '/api/heartbeat':
                    rsp = {'nta_name': 'Push Test PC'}
                    if not STATE['builds'] or STATE['builds'][-1] != args.build:
                        rsp['nta_update'] = offer
                        STATE['offers'] += 1
                elif p == '/api/nta/host-password':
                    STATE['password_reports'] += 1
                    rsp = {'accepted': True}
                else:
                    rsp = {}
                with open(args.state, 'w') as f:
                    json.dump(STATE, f)
            self._reply(200, rsp)

    srv = ThreadingHTTPServer(('127.0.0.1', 443), H)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(args.cert, args.key)
    srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
    srv.serve_forever()


if __name__ == '__main__':
    main()
