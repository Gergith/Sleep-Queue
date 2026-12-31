"""Serves one audio file in pieces, the way YouTube does. Usage: server.py FILE"""
import http.server,re,sys
D=open(sys.argv[1],'rb').read()
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def do_HEAD(s): s.go(False)
    def do_GET(s): s.go(True)
    def go(s,body):
        m=re.match(r'bytes=(\d+)-(\d*)',s.headers.get('Range') or '')
        a,b=(int(m[1]),min(int(m[2] or len(D)-1),len(D)-1)) if m else (0,len(D)-1)
        s.send_response(206 if m else 200)
        if m: s.send_header('Content-Range',f'bytes {a}-{b}/{len(D)}')
        s.send_header('Accept-Ranges','bytes');s.send_header('Content-Type','audio/mp4');s.send_header('Content-Length',str(b-a+1));s.end_headers()
        if body: s.wfile.write(D[a:b+1])
    def log_message(s,*a): pass
http.server.ThreadingHTTPServer(('127.0.0.1',8765),H).serve_forever()
