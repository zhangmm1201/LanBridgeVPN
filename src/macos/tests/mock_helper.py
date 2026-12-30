#!/usr/bin/python3
import sys,os,json
if sys.argv[1]=='check-update':
 if sys.stdin.readline().strip()!='0.9.9': sys.exit(1)
 print(json.dumps(dict(version='0.9.10',notes='更新弹窗示例',download='https://github.com/zhangmm1201/LanBridgeVPN/releases/tag/v0.9.10',size=4,sha256='a'*64)))
 sys.exit(0)
if sys.argv[1]=='download-update':
 data=json.loads(sys.stdin.readline())
 if data['version']!='0.9.10': sys.exit(1)
 print('53',flush=True)
 open('Update.dmg','wb').write(b'test')
 sys.exit(0)
if sys.argv[1]=='validate':
 os.execv('/usr/bin/arch',['arch','-'+os.environ['LANBRIDGE_TEST_ARCH'],os.path.join(os.path.dirname(__file__),'real-helper'),'validate'])
if sys.argv[1]=='check-cert':
 target=sys.stdin.read().strip()
 if target=='self.example.org:992': print('PIN '+'c'*64)
 elif target=='vpn.example.org:443': print('SYSTEM')
 else: sys.exit(1)
 sys.exit(0)
for line in sys.stdin:
 p=json.loads(line)
 if p['server']=='self.example.org:992' and p['cert_sha256']!='c'*64:
  print('ERROR '+json.dumps(dict(code='certificate_changed',message='服务器身份已变更。')),flush=True)
  sys.exit(1)
 if not p['password'].startswith(('A ','B ')):
  print('ERROR login refused',flush=True)
  sys.exit(1)
 print('STARTING',flush=True)
 print('CONNECTED '+json.dumps(dict(device=p['password'][0],address='',gateway='',dns='')),flush=True)
 if p['user']=='reconnect-sample':
  print('GATEWAY_UNRESPONSIVE',flush=True)
  print('GATEWAY_RESTORED',flush=True)
  print('RECONNECTING',flush=True)
  print('GATEWAY_RESTORED',flush=True)
  print('CONNECTED '+json.dumps(dict(device='new',address='10.24.0.8/24',gateway='',dns='')),flush=True)
 command=sys.stdin.readline()
 while command=='CHECK_NETWORK\n':
  if p['user']=='test': print('GATEWAY_UNRESPONSIVE',flush=True)
  command=sys.stdin.readline()
 if command != 'STOP\n': break
 print('STOPPED',flush=True)
