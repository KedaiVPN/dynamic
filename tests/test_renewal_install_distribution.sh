#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
python3 - "$ROOT" <<'PY'
from pathlib import Path
import re, subprocess, sys, tempfile, os
root=Path(sys.argv[1])

def function(text, name):
 start=text.index(name+'() {')
 end=text.index('\n}', start)+2
 return text[start:end]

with tempfile.TemporaryDirectory(prefix='expiry-install-') as tmp:
 base=Path(tmp)
 mock='''download_with_retry() {
 local rel="${1#https://raw.githubusercontent.com/KedaiVPN/dynamic/main/}"
 rel="${rel%%\\?*}"
 mkdir -p "$(dirname "$2")"
 cp "$SOURCE/$rel" "$2"
}
'''
 for name in ('setup.sh', 'update.sh'):
  text=(root/name).read_text()
  functions=['download_or_copy'] if name=='setup.sh' else ['update_library_script', 'update_local_script', 'update_api_module']
  script=mock+'\n'.join(function(text,f) for f in functions)+'\n'
  script=script.replace('/root/',str(base/'cache')+'/').replace('/usr/local/bin/api-modules/',str(base/'api-modules')+'/')
  calls=[]
  for line in text.splitlines():
   if not any(line.startswith(f+' "') for f in functions): continue
   # Run maintained account entrypoints, helpers, and API downloads, not system setup.
   if any(x in line for x in ('account-expiry.sh','renew-slowdns.sh','menu-ssh.sh','menu-vmess.sh','menu-vless.sh','menu-trojan.sh','api-ssh-renew.sh','api-slowdns-renew.sh','api-xray-renew.sh','api-ssh-status.sh','api-slowdns-status.sh','api-xray-status.sh','api-ssh-create.sh','api-slowdns-create.sh','api-xray-create.sh')):
    line=re.sub(r'"(/usr/(?:bin|lib)/[^\"]+)"',lambda m:'"'+str(base/name/m[1].lstrip('/'))+'"',line)
    calls.append(line)
  assert len(calls)>=6, (name,calls)
  for match in re.findall(r'"('+re.escape(str(base))+r'/[^\"]+)"','\n'.join(calls)):
   Path(match).parent.mkdir(parents=True,exist_ok=True)
  (base/'api-modules').mkdir(exist_ok=True)
  env=os.environ|{'SOURCE':str(root),'REPO':'https://raw.githubusercontent.com/KedaiVPN/dynamic/main','repo_url':'https://raw.githubusercontent.com/KedaiVPN/dynamic/main','TMPDIR':tmp}
  result=subprocess.run(['bash','-c','set -e\n'+script+'\n'+'\n'.join(calls)],env=env,capture_output=True,text=True)
  assert result.returncode==0,(name,result.stdout,result.stderr)
  for source,dest in re.findall(r'(?:download_or_copy|update_local_script|update_library_script) "([^"]+)" "([^"]+)"','\n'.join(calls)):
   assert Path(dest).read_bytes()==(root/source).read_bytes(), (name,source)
  print(f'PASS: actual {name} download/copy helpers install current account files byte-for-byte')
PY
