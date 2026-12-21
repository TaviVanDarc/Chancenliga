"""Lokaler Testserver: liefert index.html aus und bildet die Supabase-Aufrufe
gegen die lokale PostgreSQL-Testdatenbank nach (nur zum Testen)."""
import json, os, re, subprocess, sys
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler

DB = sys.argv[1] if len(sys.argv) > 1 else 't3'
WEBROOT = sys.argv[2] if len(sys.argv) > 2 else '.'
SRF = {'chat_list', 'my_club_request', 'admin_club_requests', 'admin_feedback', 'league_table', 'champions', 'eternal_table', 'league_table_at', 'comments_list', 'admin_members', 'my_interviews', 'admin_interviews', 'leagues_overview', 'admin_league_admins', 'my_admin_leagues'}
JSONF = {'polls_feed', 'admin_interview_catalog', 'meistertipp_result', 'push_status', 'admin_push_cc_get', 'push_admin_cc_active', 'cup_overview', 'my_cup', 'league_chat_enabled', 'admin_prepare_period', 'admin_plan_period', 'admin_leagues', 'admin_period_overview', 'supercup_overview', 'my_supercup', 'supercup_reports', 'cl_overview', 'my_cl', 'cl_reports', 'my_cl_choice', 'admin_cl_overview', 'admin_ki_pool', 'supercup_titles', 'club_cups'}
STORE = '/tmp/cl_storage'
NAME = re.compile(r'^[a-z_][a-z0-9_]*$')
COLS = re.compile(r'^[a-z_,]+$')


def lit(v):
    if v is None:
        return 'null'
    if isinstance(v, bool):
        return 'true' if v else 'false'
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, list):
        return "'{" + ','.join('"' + str(x).replace('"', '') + '"' if isinstance(x, str) else str(x) for x in v).replace("'", "''") + "}'"
    return "'" + str(v).replace("'", "''") + "'"


def run(body, uid=None):
    sql = 'begin;\n'
    if uid:
        sql += "set local role authenticated;\nset local \"request.jwt.claim.sub\" = %s;\n" % lit(uid)
    sql += body + ';\ncommit;\n'
    p = subprocess.run(['psql', '-h', os.environ.get('PGHOST', '/tmp/pg'), '-U', os.environ.get('PGUSER', 'postgres'), '-d', DB, '-qtAX', '-v', 'ON_ERROR_STOP=1'],
                       input=sql, capture_output=True, text=True)
    if p.returncode != 0:
        m = re.search(r'ERROR:\s+(.*)', p.stderr)
        raise RuntimeError(m.group(1) if m else p.stderr.strip())
    return p.stdout.strip()


class H(SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=WEBROOT, **k)

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path.startswith('/_storage/logos/'):
            f = os.path.join(STORE, self.path[len('/_storage/logos/'):].split('?')[0])
            if os.path.isfile(f):
                b = open(f, 'rb').read()
                self.send_response(200)
                self.send_header('content-type', 'image/png' if f.endswith('.png') else 'image/jpeg')
                self.send_header('content-length', str(len(b)))
                self.end_headers(); self.wfile.write(b); return
            self.send_response(404); self.end_headers(); return
        return super().do_GET()

    def do_POST(self):
        n = int(self.headers.get('content-length', 0))
        if self.path.startswith('/api/upload'):
            from urllib.parse import urlparse, parse_qs
            q = parse_qs(urlparse(self.path).query)
            path, uid, ctype = q['path'][0], q['uid'][0], self.headers.get('content-type', '')
            body = self.rfile.read(n)
            try:
                if ctype not in ('image/png', 'image/jpeg'):
                    raise RuntimeError('mime type not allowed')
                if len(body) > 1048576:
                    raise RuntimeError('Payload too large')
                folder = path.split('/')[0]
                ok = run("select public.is_admin() or exists (select 1 from public.clubs where id::text = %s and manager_id = auth.uid())" % lit(folder), uid)
                if ok != 't':
                    raise RuntimeError('new row violates row-level security policy')
                f = os.path.join(STORE, path); os.makedirs(os.path.dirname(f), exist_ok=True)
                open(f, 'wb').write(body)
                self.reply(200, {'data': {'path': path}})
            except Exception as e:  # noqa
                self.reply(400, {'error': str(e)})
            return
        req = json.loads(self.rfile.read(n) or b'{}')
        try:
            data = getattr(self, 'api_' + self.path.rsplit('/', 1)[-1])(req)
            self.reply(200, {'data': data})
        except Exception as e:  # noqa
            self.reply(400, {'error': str(e)})

    def reply(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header('content-type', 'application/json')
        self.send_header('content-length', str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def api_login(self, r):
        out = run("select id from auth.users where email = %s" % lit(r['email']))
        if not out:
            raise RuntimeError('Invalid login credentials')
        return {'id': out, 'email': r['email']}

    def api_signup(self, r):
        if run("select id from auth.users where email = %s" % lit(r['email'])):
            raise RuntimeError('User already registered')
        out = run("insert into auth.users (email, raw_user_meta_data) values (%s, jsonb_build_object('display_name', %s)) returning id"
                  % (lit(r['email']), lit(r['name'])))
        return {'id': out.splitlines()[-1], 'email': r['email']}

    def api_password(self, r):
        if len(r.get('password') or '') < 6:
            raise RuntimeError('Password should be at least 6 characters')
        run("update auth.users set encrypted_password = extensions.crypt(%s, extensions.gen_salt('bf')) where id = %s" % (lit(r['password']), lit(r['uid'])))
        return None

    def api_rpc(self, r):
        fn = r['fn']
        assert NAME.match(fn)
        args = ', '.join('%s => %s' % (k, lit(v)) for k, v in r.get('args', {}).items() if NAME.match(k))
        if fn in SRF:
            out = run("select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from public.%s(%s) x" % (fn, args), r.get('uid'))
            return json.loads(out)
        out = run("select public.%s(%s)::text" % (fn, args), r.get('uid'))
        if fn in JSONF:
            return json.loads(out) if out != '' else None
        if out == '':
            return None
        return int(out) if re.fullmatch(r'-?\d+', out) else out

    def api_select(self, r):
        t, cols, opt = r['table'], r['cols'], r.get('opt', {})
        assert NAME.match(t) and COLS.match(cols)
        where = []
        for k, v in (opt.get('eq') or {}).items():
            assert NAME.match(k)
            where.append('"%s" = %s' % (k, lit(v)))
        for k, v in (opt.get('in') or {}).items():
            assert NAME.match(k)
            where.append('"%s" in (%s)' % (k, ', '.join(lit(x) for x in v)) if v else 'false')
        sql = 'select %s from public.%s' % (cols, t)
        if where:
            sql += ' where ' + ' and '.join(where)
        if opt.get('order'):
            sql += ' order by ' + ', '.join('"%s" %s' % (c, 'asc' if a else 'desc') for c, a in opt['order'] if NAME.match(c))
        if opt.get('limit'):
            sql += ' limit %d' % int(opt['limit'])
        out = run("select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (%s) q" % sql, r.get('uid'))
        return json.loads(out)


if __name__ == '__main__':
    ThreadingHTTPServer(('127.0.0.1', 8765), H).serve_forever()
