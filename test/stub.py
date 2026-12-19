# Canned answers for the account test. Writes what it received to stdout.
import json, http.server
kicked = False
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self): print('GET', self.path, 'auth' if self.headers.get('Authorization') else '', flush=True); self.out(200, {'ok': True})
    def out(self, st, d, loc=None):
        b = json.dumps(d).encode(); self.send_response(st); self.send_header('Content-Length', str(len(b)))
        if loc: self.send_header('Location', loc)
        self.end_headers(); self.wfile.write(b)
    def do_POST(self):
        global kicked
        b = json.loads(self.rfile.read(int(self.headers['Content-Length']))); p = self.path; auth = self.headers.get('Authorization', '')
        show = dict(b)
        if 'rows' in b: show['rows'] = len(b['rows']); show['boards'] = [(x['k'][:8], x['vid']) for x in b['boards']]
        print(p, 'origin' if self.headers.get('Origin') else '', 'auth' if auth else '', json.dumps(show), flush=True)
        if p == '/login/start': return self.out(200, {'ok': True, 'flow': 'f' * 32})
        if p == '/login/finish': return self.out(200, {'ok': True, 'token': 'mk1_' + 'a' * 43})
        if p == '/redirect': return self.out(307, {}, 'http://127.0.0.1:8123/stolen')
        if p == '/kick': kicked = True; return self.out(200, {'ok': True})
        if kicked: return self.out(401, {'error': 'Signed out.'})
        if p == '/sync':
            if b['seen'] == 'm1': return self.out(200, {'ok': True, 'seen': 'm1'})
            k = b['boards'][0]['k'] if b['boards'] else '0' * 32; far = {'k': 'ab' * 16, 'name': 'Far\tone', 'product': 'X', 'vid': '4B50', 'pid': '1337', 'd': [[20261217, 7, 3], [20210231, 9, 9], 'x']}
            same = [x for x in b['boards'] if x['vid'] == '4D48'][0]
            return self.out(200, {'ok': True, 'seen': 'm1', 'computers': 2, 'others': [dict(same, d=[[20261218, 11, 5]]), far, 5, {'k': 'bad'}]})
        self.out(404, {'error': 'Not found.'})
http.server.ThreadingHTTPServer(('127.0.0.1', 8123), H).serve_forever()
