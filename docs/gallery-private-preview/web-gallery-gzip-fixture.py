from http.server import BaseHTTPRequestHandler,HTTPServer
import json,gzip,base64
PNG=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF1sAAAAASUVORK5CYII=')
ORIGIN='http://127.0.0.1:8765'
class Handler(BaseHTTPRequestHandler):
 def cors(self):
  self.send_header('Access-Control-Allow-Origin',ORIGIN)
  self.send_header('Access-Control-Expose-Headers','content-encoding, content-length, content-type, cache-control, x-content-type-options')
  self.send_header('Cache-Control','private, no-store')
  self.send_header('X-Content-Type-Options','nosniff')
 def do_OPTIONS(self):
  self.send_response(204);self.cors()
  self.send_header('Access-Control-Allow-Methods','POST, OPTIONS')
  self.send_header('Access-Control-Allow-Headers','authorization, content-type, apikey, cache-control')
  self.end_headers()
 def do_POST(self):
  if self.path!='/fixture' or self.headers.get('Authorization')!='Bearer synthetic-token':self.send_error(403);return
  body=json.loads(self.rfile.read(int(self.headers.get('Content-Length','0'))))
  if body.get('action')=='list':
   plain=json.dumps({'state':'ok','rows':[],'next':None},separators=(',',':')).encode();mime='application/json'
  elif body.get('action')=='read':plain=PNG;mime='image/png'
  else:self.send_error(400);return
  data=gzip.compress(plain)
  self.send_response(200);self.cors();self.send_header('Content-Type',mime);self.send_header('Content-Encoding','gzip');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
HTTPServer(('127.0.0.1',8766),Handler).serve_forever()
