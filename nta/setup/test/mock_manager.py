"""A tiny stand-in for the NTA Remote manager, for testing NTA Remote Host Setup on a CI runner.

Serves the endpoints the setup app and the host's `--assign` use, over http on 127.0.0.1:<port>
and, with --cert/--key, over https on 127.0.0.1:443 (the host posts `--assign` to its locked API
server https://remote.ntechassoc.com, which the runner's hosts file points at 127.0.0.1).

What the apps sent is written to --state as JSON. Passwords and tokens are never written: only
whether things matched, lengths and SHA-256 digests. Python standard library only.
"""
import argparse
import hashlib
import json
import secrets
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LOCK = threading.Lock()
STATE = {'requests': [], 'cli': [], 'finish': [], 'logins': 0, 'logouts': 0, 'links': [], 'host_passwords': [], 'names_sent': []}
HOST_PW = {}   # sha256(id) -> sha256(password) reported by the host itself
NAMES = {}     # sha256(id) -> name from the last enrolment
GROUPS = [{'id': 'g-runners', 'path': 'NTA / CI runners'}, {'id': 'g-redrock', 'path': 'Station Casinos / Red Rock'}]
TOKENS = {}    # enrolment token -> {'group': path, 'max': uses or 0, 'uses': n}
SESSIONS = set()
CHALLENGES = {}  # secret -> email
ARGS = None


def digest(s: str) -> str:
    return hashlib.sha256(s.encode()).hexdigest()


def save():
    Path(ARGS.state).write_text(json.dumps(STATE, indent=1))


class Handler(BaseHTTPRequestHandler):
    server_version = 'mock-nta-remote'

    def log_message(self, fmt, *a):  # keep tokens out of the console: log the path only
        print(f'mock: {self.command} {self.path.split("?")[0]} -> {getattr(self, "_status", "?")}', flush=True)

    def bearer(self) -> str:
        h = self.headers.get('Authorization', '')
        return h[7:].strip() if h.lower().startswith('bearer ') else ''

    def body(self) -> dict:
        n = int(self.headers.get('Content-Length') or 0)
        raw = self.rfile.read(n) if n else b''
        try:
            return json.loads(raw) if raw else {}
        except ValueError:
            return {}

    def send(self, status=200, obj=None, text=None, ctype='application/json'):
        self._status = status
        data = b'' if obj is None and text is None else (text.encode() if text is not None else json.dumps(obj).encode())
        self.send_response(status)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def link(self, count_use=False):
        t = TOKENS.get(self.bearer())
        if not t or (t['max'] and t['uses'] >= t['max']):
            return None
        if count_use:
            t['uses'] += 1
        return t

    def do_GET(self):
        with LOCK:
            STATE['requests'].append(f'GET {self.path} {"https" if self.server.server_port == 443 else "http"}')
            self.route_get()
            save()

    def do_POST(self):
        with LOCK:
            STATE['requests'].append(f'POST {self.path} {"https" if self.server.server_port == 443 else "http"}')
            self.route_post(self.body())
            save()

    def route_get(self):
        p = self.path.split('?')[0]
        if p == '/api/nta/setup/groups':
            if self.bearer() not in SESSIONS:
                return self.send(401, {'detail': 'Sign in again.'})
            return self.send(200, {'groups': GROUPS})
        if p == '/enrol/windows.ps1':
            t = self.link()
            if not t:
                return self.send(401, {'detail': 'This enrolment link is not valid. Ask for a new one.'})
            group = t['group'].replace("'", "''")
            script = (f'# NTA Remote: install NTA Remote Host 1.5.5 as an unattended host and enrol it into "{group}".\n'
                      f'# (mock)\n$hash = "x"\nif ($hash -ne \'{ARGS.sha}\') {{ throw "checksum" }}\n')
            return self.send(200, text=script, ctype='text/plain; charset=utf-8')
        if p == '/enrol/host.exe':
            if not self.link():
                return self.send(401, {'detail': 'This enrolment link is not valid. Ask for a new one.'})
            data = Path(ARGS.host_exe).read_bytes()
            self._status = 200
            self.send_response(200)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        return self.send(200, {})

    def route_post(self, b):
        p = self.path.split('?')[0]
        if p == '/api/login':
            kind = b.get('type')
            info = b.get('deviceInfo') or {}
            STATE['login_device_type'] = info.get('type')
            if kind == 'account':
                if b.get('username') != ARGS.user or b.get('password') != ARGS.password:
                    return self.send(401, {'error': 'Wrong email or password.'})
                secret = 'sec_' + secrets.token_hex(8)
                CHALLENGES[secret] = b['username']
                return self.send(200, {'type': 'email_check', 'tfa_type': 'tfa_check', 'secret': secret, 'user': {'name': b['username']}})
            if kind == 'email_code':
                if b.get('secret') not in CHALLENGES or b.get('tfaCode') != ARGS.code:
                    return self.send(401, {'error': 'That code is not right.'})
                del CHALLENGES[b['secret']]
                tok = 'sess_' + secrets.token_hex(16)
                SESSIONS.add(tok)
                STATE['logins'] += 1
                return self.send(200, {'type': 'access_token', 'access_token': tok, 'user': {'name': ARGS.user}})
            return self.send(400, {'error': 'This sign-in method is not available on this server.'})
        if p == '/api/logout':
            if self.bearer() in SESSIONS:
                SESSIONS.discard(self.bearer())
                STATE['logouts'] += 1
            return self.send(200)
        if p == '/api/nta/setup/link':
            if self.bearer() not in SESSIONS:
                return self.send(401, {'detail': 'Sign in again.'})
            g = next((g for g in GROUPS if g['id'] == b.get('group_id')), None)
            if not g:
                return self.send(404, {'detail': 'Group not found.'})
            raw = 'nre_' + secrets.token_urlsafe(18)
            TOKENS[raw] = {'group': g['path'], 'max': 1, 'uses': 0}
            STATE['links'].append({'group': g['path'], 'name': b.get('name')})
            return self.send(200, {'token': raw, 'group': g['path'], 'product': 'NTA Remote Host', 'version': '1.5.5',
                                   'sha256': ARGS.sha, 'host_download': '/enrol/host.exe', 'finish': '/enrol/finish'})
        if p == '/api/devices/cli':
            t = self.link(count_use=True)
            if not t:
                self._status = 401
                return self.send(401, text='This enrolment link is not valid. Ask for a new one.', ctype='text/plain')
            pw = str(b.get('address_book_password') or '')
            STATE['cli'].append({'token': digest(self.bearer()), 'id': digest(str(b.get('id'))), 'id_ok': str(b.get('id', '')).isdigit(),
                                 'uuid_present': bool(b.get('uuid')), 'device_name': b.get('device_name'), 'group': t['group'],
                                 'address_book_name': b.get('address_book_name'), 'password_len': len(pw), 'password': digest(pw)})
            return self.send(200)
        if p == '/enrol/finish':
            tok = digest(self.bearer())
            rid = digest(str(b.get('id')))
            match = next((c for c in reversed(STATE['cli']) if c['token'] == tok and c['id'] == rid), None)
            if not match:
                return self.send(403, {'detail': 'This computer was not just enrolled with this link.'})
            if b.get('name'):
                NAMES[rid] = b.get('name')
            for _ in range(25):  # like the manager: wait for the host to report its password
                if rid in HOST_PW:
                    break
                time.sleep(1)
            STATE['finish'].append({'name': b.get('name'), 'sent_password': bool(b.get('password')), 'group': match['group'],
                                    'password_stored': rid in HOST_PW})
            return self.send(200, {'ok': True, 'password_stored': rid in HOST_PW, 'name': b.get('name') or 'PC'})
        if p == '/api/nta/host-password':
            rid = digest(str(b.get('id')))
            pw = str(b.get('password') or '')
            ok = str(b.get('id', '')).isdigit() and len(pw) >= 12 and len(str(b.get('signature') or '')) == 88 and str(b.get('timestamp', '')).isdigit()
            STATE['host_passwords'].append({'id': rid, 'password_len': len(pw), 'well_formed': ok})
            if ok:
                HOST_PW[rid] = digest(pw)
            return self.send(200, {'accepted': ok})
        if p == '/api/heartbeat':
            rid = digest(str(b.get('id')))
            rsp = {}
            if str(b.get('id', '')).isdigit():
                rsp['nta_name'] = NAMES.get(rid, '')
                if rid not in HOST_PW:
                    rsp['nta_need_password'] = True
                if rsp['nta_name'] and rsp['nta_name'] not in STATE['names_sent']:
                    STATE['names_sent'].append(rsp['nta_name'])
            return self.send(200, rsp)
        return self.send(200, {})  # heartbeat, sysinfo and the like


def serve(server):
    server.serve_forever()


def main():
    global ARGS
    ap = argparse.ArgumentParser()
    ap.add_argument('--host-exe', required=True)
    ap.add_argument('--sha', default='')
    ap.add_argument('--port', type=int, default=8765)
    ap.add_argument('--cert')
    ap.add_argument('--key')
    ap.add_argument('--state', default='mock-state.json')
    ap.add_argument('--token', required=True, help='an Add hosts link (unlimited uses) for --silent tests')
    ap.add_argument('--user', default='tech@example.com')
    ap.add_argument('--password', default='')
    ap.add_argument('--code', default='')
    ARGS = ap.parse_args()
    if not ARGS.sha:
        ARGS.sha = hashlib.sha256(Path(ARGS.host_exe).read_bytes()).hexdigest()
    TOKENS[ARGS.token] = {'group': 'NTA / CI runners', 'max': 0, 'uses': 0}
    save()
    servers = [ThreadingHTTPServer(('127.0.0.1', ARGS.port), Handler)]
    if ARGS.cert:
        https = ThreadingHTTPServer(('127.0.0.1', 443), Handler)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(ARGS.cert, ARGS.key)
        # Handshake in the request's own thread, so a client that stalls cannot block accept().
        https.socket = ctx.wrap_socket(https.socket, server_side=True, do_handshake_on_connect=False)
        servers.append(https)
    for s in servers[1:]:
        threading.Thread(target=serve, args=(s,), daemon=True).start()
    print(f'mock: listening on 127.0.0.1:{ARGS.port}' + (' and https 127.0.0.1:443' if ARGS.cert else ''), flush=True)
    serve(servers[0])


if __name__ == '__main__':
    main()
