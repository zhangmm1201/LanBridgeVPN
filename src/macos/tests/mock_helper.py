#!/usr/bin/python3
import sys,os,json
if sys.argv[1]=='validate':
 os.execv('/usr/bin/arch',['arch','-'+os.environ['LANBRIDGE_TEST_ARCH'],os.path.join(os.path.dirname(__file__),'real-helper'),'validate'])
if sys.argv[1]=='check-cert':
 target=sys.stdin.read().strip()
 if target=='self.example.org:992': print('CONFIRM '+'c'*64)
 elif target=='vpn.example.org:443': print('SYSTEM')
 else: sys.exit(1)
 sys.exit(0)
p=json.loads(sys.stdin.readline())
if p['server']=='self.example.org:992' and p['cert_sha256']!='c'*64:
 print('ERROR '+json.dumps(dict(code='certificate_changed',message='服务器证书已更换。')),flush=True)
 sys.exit(1)
if not p['password'].startswith(('A ','B ')):
 print('ERROR login refused',flush=True)
 sys.exit(1)
print('STARTING',flush=True)
print('CONNECTED '+json.dumps(dict(device=p['password'][0],address='',gateway='',dns='')),flush=True)
if p['user']=='reconnect-sample':
 print('RECONNECTING',flush=True)
 print('CONNECTED '+json.dumps(dict(device='new',address='10.24.0.8/24',gateway='',dns='')),flush=True)
sys.stdin.readline()
