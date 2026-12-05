"""Behavioral subprocess tests. Every system path stays in a root-owned sandbox.
Only passwd/usermod, xray validation and systemctl are faked, never helper logic.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "slowdns-account-lock.py"
UUID = "11111111-2222-4333-8444-555555555555"
OTHER = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"

MOCK = r'''#!/usr/bin/env python3
import json, os, pathlib, sys
name = pathlib.Path(sys.argv[0]).name
root = pathlib.Path(os.environ['MOCK_ROOT'])
with (root/'commands').open('a') as f:
    f.write(name+' '+' '.join(sys.argv[1:])+'\n')
def fail(flag):
    p=root/flag
    if p.exists():
        if p.read_text() == 'once': p.unlink()
        return True
    return False
shadow=pathlib.Path(os.environ['SLOWDNS_SHADOW_FILE'])
if name == 'passwd':
    rows=[x.split(':') for x in shadow.read_text().splitlines()]
    row=next((r for r in rows if r[0] == sys.argv[-1]),None)
    if not row: sys.exit(1)
    print(row[0], 'L' if row[1].startswith(('!', '*')) else 'P', '01/01/2026 0 99999 7 -1')
elif name == 'usermod':
    if fail('fail-usermod'): sys.exit(1)
    rows=[x.split(':') for x in shadow.read_text().splitlines()]
    for row in rows:
        if row[0] == sys.argv[-1]:
            if sys.argv[1] == '-L': row[1] = '!' + row[1] if not row[1].startswith('!') else row[1]
            elif sys.argv[1] == '-U': row[1]=row[1][1:] if row[1].startswith('!') else row[1]
    shadow.write_text('\n'.join(':'.join(r) for r in rows)+'\n')
    if fail('change-password-after-usermod'):
        shadow.write_text(shadow.read_text().replace('$test$credential','$test$external'))
        sys.exit(1)
    if fail('fail-usermod-after'): sys.exit(1)
elif name == 'xray':
    if fail('fail-validation'): sys.exit(1)
    assert sys.argv[1:4] == ['run','-test','-config'], sys.argv
    # Fixtures use # comment JSONC; assert the real candidate remains valid JSON.
    if not pathlib.Path(sys.argv[4]).name.endswith('.json'):
        sys.exit(23)
    text=pathlib.Path(sys.argv[4]).read_text()
    text='\n'.join(x for x in text.splitlines() if not x.lstrip().startswith('#'))
    json.loads(text)
elif name == 'systemctl':
    assert sys.argv[1:] == ['restart','xray'], sys.argv
    if fail('fail-restart'): sys.exit(1)
'''


@unittest.skipUnless(os.geteuid() == 0, "root-owned registry contract requires root")
class PackageLockTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="slowdns-lock-test-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.now = int(time.time())
        self.expiry = self.now + 86400
        self.until = self.now + 300
        (self.root/'proc').mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for command in ("passwd", "usermod", "xray", "systemctl"):
            p = self.bin / command
            p.write_text(MOCK)
            p.chmod(0o700)
        self.config = self.root / "config.json"
        self.db = self.root / "expired-users.db"
        self.passwd = self.root / "passwd"
        self.shadow = self.root / "shadow"
        self.limits = self.root / "limit"
        self.limits.mkdir()
        self.accounts = self.root / "accounts"
        self.state = self.root / "locks"
        self.passwd.write_text("alice:x:1200:1200::/home/alice:/bin/false\nordinary:x:1201:1201::/home/ordinary:/bin/false\n")
        self.shadow.write_text("alice:$test$credential:20000:0:99999:7:::" + "\nordinary:$test$other:20000:0:99999:7:::\n")
        self.db.write_text(''.join(f"{u} {p} {self.expiry}\n" for u in ('alice','ordinary') for p in ('ssh','vmess','vless')))
        self.config.write_text(self.fixture_config())
        for proto in ('vmess','vless'):
            (self.limits / proto).write_text(f"alice {UUID} 2099-01-01 10 123\nordinary {OTHER} 2099-01-01 20 456\n")
            for kind in ('lock','iplock','usage','warn'):
                (self.limits / f"{kind}-{proto}").write_text(f"ordinary {OTHER} 2099-01-01 12345\n")
        self.env = dict(os.environ, MOCK_ROOT=str(self.root), SLOWDNS_PROC_ROOT=str(self.root/'proc'),
            SLOWDNS_ACCOUNTS_DIR=str(self.accounts), SLOWDNS_LOCK_STATE_DIR=str(self.state),
            XRAY_CONFIG=str(self.config), XRAY_LIMIT_DIR=str(self.limits), XRAY_EXP_DB=str(self.db),
            XRAY_IPLOCK_RUN_LOCK=str(self.root/'xray-shared.lock'),
            RUN_LOCK_DIR=str(self.root/'ssh-locks'), SLOWDNS_SSH_MANUAL_LOCK_DIR=str(self.root/'manual'),
            SLOWDNS_LOCK_LOG=str(self.root/'audit.log'), SLOWDNS_PASSWD_FILE=str(self.passwd),
            SLOWDNS_SHADOW_FILE=str(self.shadow), SLOWDNS_XRAY_BIN=str(self.bin/'xray'),
            SLOWDNS_PASSWD_BIN=str(self.bin/'passwd'), SLOWDNS_USERMOD_BIN=str(self.bin/'usermod'),
            SLOWDNS_SYSTEMCTL_BIN=str(self.bin/'systemctl'))
        self.original = self.config.read_bytes()
        self.original_limits = {p.name:p.read_bytes() for p in self.limits.iterdir()}

    def fixture_config(self):
        chunks=[]
        for anchor, marker in (('vmess','vms'),('vmessgrpc','vmsg'),('vless','vls'),('vlessgrpc','vlsg')):
            chunks.append('''{"settings":{"clients":[{"id":"base","email":"base"\n#%s\n#%s alice 2099-01-01\n},{"id":"%s","email":"alice","custom":{"retain":true},"level":3\n#%s ordinary 2099-01-01\n},{"id":"%s","email":"ordinary"\n}]}}''' % (anchor, marker, UUID, marker, OTHER))
        return '{"inbounds":[' + ',\n'.join(chunks) + ']}\n'

    def cli(self, *args, ok=True):
        result=subprocess.run([sys.executable,str(HELPER),*map(str,args)],env=self.env,text=True,capture_output=True)
        if ok: self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        else: self.assertNotEqual(result.returncode,0,result.stdout+result.stderr)
        self.assertNotIn('$test$',result.stdout+result.stderr)
        return result

    def register(self):
        return self.cli('register','alice',UUID,self.expiry)

    def commands(self):
        p=self.root/'commands'
        return p.read_text().splitlines() if p.exists() else []

    def assert_limits_untouched(self):
        self.assertEqual({p.name:p.read_bytes() for p in self.limits.iterdir()}, self.original_limits)

    def test_registry_is_explicit_root_attestation_not_name_or_uuid_backfill(self):
        self.cli('is-package','alice',ok=False)
        self.register()
        self.cli('is-package','alice')
        self.cli('is-package','ordinary',ok=False)
        self.cli('lock','ordinary',self.until,'multi_ip',ok=False)
        registry=json.loads((self.accounts/'alice.json').read_text())
        self.assertEqual(registry['uuid'],UUID)
        self.assertEqual(registry['expiry_epoch'],self.expiry)
        self.assertTrue(registry['registration_id'])
        self.assertEqual(self.accounts.stat().st_mode & 0o777,0o700)
        self.assertEqual((self.accounts/'alice.json').stat().st_mode & 0o777,0o600)
        self.assertEqual((self.accounts/'alice.json').stat().st_uid,0)
        self.assertEqual(json.loads(self.cli('list').stdout)['alice']['uuid'],UUID)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assert_limits_untouched()

    def test_lock_roundtrip_preserves_exact_ws_grpc_blocks_and_unrelated_state(self):
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        locked=self.config.read_text()
        self.assertNotIn('"email":"alice"',locked)
        self.assertEqual(locked.count('"email":"ordinary"'),4)
        self.assertTrue(self.shadow.read_text().startswith('alice:!'))
        self.cli('is-package','alice')
        self.cli('is-locked','alice')
        data=json.loads((self.state/'alice.json').read_text())
        self.assertEqual(data['until_epoch'],self.until)
        self.assertEqual(data['owner'],'slowdns-account-lock/v1')
        self.assertEqual(len(data['blocks']),4)
        for proto in ('vmess','vless'):
            rows=(self.limits/f'iplock-{proto}').read_text().splitlines()
            own=[r.split() for r in rows if r.split()[0] == 'alice']
            self.assertEqual(len(own),1)
            self.assertEqual(own[0][1],UUID)
            self.assertEqual(int(own[0][3]),self.until)
        self.cli('unlock-due',self.until-1)
        self.assertEqual(self.config.read_text(),locked)
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertFalse(self.shadow.read_text().startswith('alice:!'))
        self.cli('is-locked','alice',ok=False)
        self.cli('unlock-due',self.until+1)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assert_limits_untouched()
        cmds=self.commands()
        self.assertEqual(cmds.count('usermod -L alice'),1)
        self.assertEqual(cmds.count('usermod -U alice'),1)
        self.assertTrue(any(x.startswith('xray run -test -config ') for x in cmds))
        self.assertEqual(cmds.count('systemctl restart xray'),2)
        self.assertFalse(any('ordinary' in x for x in cmds))

    def test_parallel_lock_calls_are_idempotent(self):
        self.register()
        procs=[subprocess.Popen([sys.executable,str(HELPER),'lock','alice',str(self.until),'multi_ip'],
                               env=self.env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True) for _ in range(4)]
        for proc in procs:
            out,err=proc.communicate(timeout=15)
            self.assertEqual(proc.returncode,0,out+err)
        self.assertEqual(self.commands().count('usermod -L alice'),1)
        self.assertEqual(self.commands().count('systemctl restart xray'),1)
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_bytes(),self.original)

    def test_malformed_registry_and_bad_usernames_fail_closed(self):
        self.register()
        (self.accounts/'alice.json').write_text('{broken')
        self.cli('is-package','alice',ok=False)
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.cli('register','../escape',UUID,self.expiry,ok=False)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertNotIn('usermod -L alice',self.commands())
        self.assert_limits_untouched()

    def test_foreign_iplock_is_not_adopted_or_removed(self):
        self.register()
        p=self.limits/'iplock-vless'
        p.write_text(p.read_text()+f'alice {UUID} 2099-01-01 {self.until}\n')
        before=p.read_bytes()
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(p.read_bytes(),before)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertNotIn('usermod -L alice',self.commands())

    def test_preexisting_password_lock_is_never_unlocked(self):
        self.shadow.write_text(self.shadow.read_text().replace('alice:$test$', 'alice:!$test$'))
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertTrue(self.shadow.read_text().startswith('alice:!'))
        self.assertNotIn('usermod -U alice',self.commands())

    def test_deleted_renewed_replaced_expired_and_manual_locked_stay_denied(self):
        for mutation in ('deleted','renewed','replaced','expired','manual','quota','manual_extra_lock','same_user_aging') :
            with self.subTest(mutation=mutation):
                # Independent fixture so failure in one case cannot hide another.
                case=PackageLockTests()
                case.setUp()
                try:
                    case.register()
                    case.cli('lock','alice',case.until,'multi_ip')
                    denied=case.config.read_bytes()
                    if mutation == 'deleted':
                        case.passwd.write_text('ordinary:x:1201:1201::/home/ordinary:/bin/false\n')
                    elif mutation == 'renewed':
                        case.db.write_text(case.db.read_text().replace(str(case.expiry),str(case.expiry+86400)))
                    elif mutation == 'replaced':
                        case.shadow.write_text(case.shadow.read_text().replace('$test$credential','$test$newcredential'))
                    elif mutation == 'expired':
                        case.until=case.expiry+1
                    elif mutation == 'manual':
                        p=case.root/'manual';p.mkdir();(p/'lock-alice').touch()
                    elif mutation == 'quota':
                        p=case.limits/'lock-vless';p.write_text(p.read_text()+f'alice {UUID} 2099-01-01 1 999\n')
                    elif mutation == 'manual_extra_lock':
                        case.shadow.write_text(case.shadow.read_text().replace('alice:!', 'alice:!!'))
                    else:
                        case.shadow.write_text(case.shadow.read_text().replace('alice:!$test$credential:20000:', 'alice:!$test$credential:20001:'))
                    case.cli('unlock-due',case.until,ok=False)
                    case.cli('is-locked','alice')
                    self.assertEqual(case.config.read_bytes(),denied)
                    self.assertNotIn('usermod -U alice',case.commands())
                finally:
                    case.doCleanups()

    def test_validation_failure_leaves_everything_unchanged(self):
        self.register()
        (self.root/'fail-validation').write_text('always')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertFalse(self.shadow.read_text().startswith('alice:!'))
        self.assertFalse((self.state/'alice.json').exists())
        self.assert_limits_untouched()
        self.assertNotIn('usermod -L alice',self.commands())

    def test_restart_failure_rolls_back_lock_and_unlock(self):
        self.register()
        (self.root/'fail-restart').write_text('once')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertFalse(self.shadow.read_text().startswith('alice:!'))
        self.assertFalse((self.state/'alice.json').exists())
        self.assert_limits_untouched()
        self.cli('lock','alice',self.until,'multi_ip')
        denied=self.config.read_bytes()
        before_rows={p.name:p.read_bytes() for p in self.limits.iterdir()}
        (self.root/'fail-restart').write_text('once')
        self.cli('unlock-due',self.until,ok=False)
        self.assertEqual(self.config.read_bytes(),denied)
        self.assertTrue(self.shadow.read_text().startswith('alice:!'))
        self.assertEqual({p.name:p.read_bytes() for p in self.limits.iterdir()},before_rows)
        self.cli('is-locked','alice')
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_bytes(),self.original)

    def test_registration_identity_survives_shadow_expiry_update(self):
        self.register()
        original=json.loads((self.accounts/'alice.json').read_text())
        renewed=self.expiry+86400
        rows=[line.split(':') for line in self.shadow.read_text().splitlines()]
        rows[0][7]=str(renewed//86400)
        self.shadow.write_text('\n'.join(':'.join(row) for row in rows)+'\n')
        self.db.write_text(''.join(f'alice {proto} {renewed}\n' for proto in ('ssh','vmess','vless'))+
                           ''.join(f'ordinary {proto} {self.expiry}\n' for proto in ('ssh','vmess','vless')))
        self.cli('register','alice',UUID,renewed)
        current=json.loads((self.accounts/'alice.json').read_text())
        self.assertEqual(current['registration_id'],original['registration_id'])
        self.assertEqual(current['identity'],original['identity'])
        self.assertEqual(current['expiry_epoch'],renewed)

    def test_registration_verifies_live_uuid_and_survives_other_account_creation(self):
        self.cli('register','alice',OTHER,self.expiry,ok=False)
        self.register()
        self.passwd.write_text(self.passwd.read_text()+'third:x:1300:1300::/home/third:/bin/false\n')
        self.cli('is-package','alice')
        self.config.write_text(self.config.read_text().replace(UUID,OTHER))
        self.cli('is-package','alice')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertNotIn('usermod -L alice',self.commands())

    def test_forget_requires_proven_deletion_and_never_restores(self):
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        self.cli('forget','alice',ok=False)
        self.passwd.write_text('ordinary:x:1201:1201::/home/ordinary:/bin/false\n')
        self.db.write_text('')
        for proto in ('vmess','vless'):
            p=self.limits/proto
            p.write_text(''.join(l for l in p.read_text().splitlines(keepends=True) if not l.startswith('alice ')))
        denied=self.config.read_bytes()
        self.cli('forget','alice')
        self.assertFalse((self.accounts/'alice.json').exists())
        self.assertFalse((self.state/'alice.json').exists())
        self.assertEqual(self.config.read_bytes(),denied)
        self.assertNotIn('usermod -U alice',self.commands())

    def test_shell_wrapper_contract_and_status(self):
        wrapper=ROOT/'slowdns-account-lock.sh'
        result=subprocess.run(['bash','-c','source "$1"; slowdns_register_package alice "$2" "$3"; slowdns_is_package alice; slowdns_lock_package alice "$4" multi_ip; slowdns_unlock_due "$4"',
                               'test',str(wrapper),UUID,str(self.expiry),str(self.until)],env=self.env,text=True,capture_output=True)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertTrue(json.loads(self.cli('status','alice').stdout)['registered'])

    def test_inherited_xray_lock_lease_and_bounded_contention(self):
        import fcntl
        self.register()
        path=self.root/'xray-shared.lock'
        fd=os.open(path,os.O_RDWR|os.O_CREAT,0o600)
        try:
            fcntl.flock(fd,fcntl.LOCK_EX)
            env=dict(self.env,SLOWDNS_XRAY_LOCK_FD=str(fd))
            result=subprocess.run([sys.executable,str(HELPER),'lock','alice',str(self.until),'multi_ip'],
                                  env=env,pass_fds=(fd,),text=True,capture_output=True,timeout=4)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            # A separate descriptor must still see the parent's live lease.
            probe=os.open(path,os.O_RDWR)
            try:
                with self.assertRaises(BlockingIOError): fcntl.flock(probe,fcntl.LOCK_EX|fcntl.LOCK_NB)
            finally: os.close(probe)
            env=dict(self.env,SLOWDNS_LOCK_TIMEOUT_SEC='0.15')
            start=time.monotonic()
            result=subprocess.run([sys.executable,str(HELPER),'list'],env=env,capture_output=True,text=True,timeout=3)
            self.assertNotEqual(result.returncode,0)
            self.assertLess(time.monotonic()-start,2)
            env=dict(self.env,SLOWDNS_XRAY_LOCK_FD=str(fd),XRAY_IPLOCK_RUN_LOCK=str(self.root/'wrong.lock'))
            (self.root/'wrong.lock').touch()
            result=subprocess.run([sys.executable,str(HELPER),'list'],env=env,pass_fds=(fd,),capture_output=True,text=True,timeout=3)
            self.assertNotEqual(result.returncode,0)
        finally:
            os.close(fd)

    def test_unrelated_config_and_shadow_changes_allow_unlock(self):
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        self.config.write_bytes(self.config.read_bytes()+b'\n# external writer\n')
        self.shadow.write_text(self.shadow.read_text().replace('$test$other', '!$test$newother'))
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_bytes(),self.original+b'\n# external writer\n')
        self.assertIn('ordinary:!$test$newother:',self.shadow.read_text())

    def test_two_packages_lock_and_unlock_independently(self):
        self.passwd.write_text(self.passwd.read_text()+'bob:x:1202:1202::/home/bob:/bin/false\n')
        self.shadow.write_text(self.shadow.read_text()+'bob:$test$bob:20000:0:99999:7:::\n')
        self.db.write_text(self.db.read_text()+''.join(f'bob {p} {self.expiry}\n' for p in ('ssh','vmess','vless')))
        text=self.config.read_text()
        for marker in ('vms','vmsg','vls','vlsg'):
            needle=f'#{marker} ordinary'
            text=text.replace(needle,f'#{marker} bob 2099-01-01\n}},{{"id":"{OTHER}","email":"bob"\n'+needle)
        self.config.write_text(text)
        expected=self.config.read_bytes()
        self.register()
        self.cli('register','bob',OTHER,self.expiry)
        self.cli('lock','alice',self.until,'multi_ip')
        self.cli('lock','bob',self.until+10,'multi_ip')
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_text().count('"email":"alice"'),4)
        self.assertNotIn('"email":"bob"',self.config.read_text())
        self.cli('unlock-due',self.until+10)
        self.assertEqual(self.config.read_bytes(),expected)
        self.assertNotIn('alice:!',self.shadow.read_text())
        self.assertNotIn('bob:!',self.shadow.read_text())

    def test_owned_restore_anchor_or_saved_block_tamper_blocks_unlock(self):
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        state=json.loads((self.state/'alice.json').read_text())
        state['blocks'][0]['text']+='\n# tamper\n'
        (self.state/'alice.json').write_text(json.dumps(state))
        denied=self.config.read_bytes()
        self.cli('unlock-due',self.until,ok=False)
        self.assertEqual(self.config.read_bytes(),denied)
        self.assertNotIn('usermod -U alice',self.commands())

    def test_ssh_command_failure_leaves_no_partial_bundle(self):
        self.register()
        (self.root/'fail-usermod').write_text('once')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertFalse((self.state/'alice.json').exists())
        self.assertFalse(self.shadow.read_text().startswith('alice:!'))
        self.assert_limits_untouched()

    def test_wrong_uuid_in_any_grpc_block_refuses_whole_package(self):
        self.register()
        text=self.config.read_text()
        start=text.index('#vmsg alice')
        self.config.write_text(text[:start]+text[start:].replace(UUID,OTHER,1))
        before=self.config.read_bytes()
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.config.read_bytes(),before)
        self.assertNotIn('usermod -L alice',self.commands())
        self.assert_limits_untouched()

    def test_quota_lock_existing_at_lock_time_is_unchanged(self):
        self.register()
        p=self.limits/'lock-vmess'
        p.write_text(p.read_text()+f'alice {UUID} 2099-01-01 10 123\n')
        before={p.name:p.read_bytes() for p in self.limits.iterdir()}
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertEqual({p.name:p.read_bytes() for p in self.limits.iterdir()},before)
        self.assertFalse(self.shadow.read_text().startswith('alice:!'))

    def test_expiry_must_be_exact_consistent_and_no_backfill_on_list(self):
        self.register()
        self.db.write_text(self.db.read_text().replace(f'alice vless {self.expiry}',f'alice vless {self.expiry+1}'))
        self.cli('is-package','alice')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(json.loads(self.cli('list').stdout),{})
        self.assertFalse((self.accounts/'ordinary.json').exists())

    def test_deleted_or_foreign_owned_display_row_never_unlocks(self):
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        denied=self.config.read_bytes()
        p=self.limits/'iplock-vless'
        p.write_text(p.read_text().replace(str(self.until),str(self.until+99)))
        before=p.read_bytes()
        self.cli('unlock-due',self.until+100,ok=False)
        self.assertEqual(p.read_bytes(),before)
        self.assertEqual(self.config.read_bytes(),denied)
        self.assertNotIn('usermod -U alice',self.commands())

    def test_unsafe_registry_permissions_and_symlink_are_refused(self):
        self.register()
        p=self.accounts/'alice.json'
        p.chmod(0o644)
        self.cli('is-package','alice',ok=False)
        p.chmod(0o600)
        saved=self.accounts/'saved'
        p.rename(saved)
        p.symlink_to(saved)
        self.cli('register','alice',UUID,self.expiry,ok=False)
        self.assertTrue(p.is_symlink())
        self.assertEqual(self.config.read_bytes(),self.original)

    def test_password_disabled_accounts_refuse_before_writes(self):
        self.shadow.write_text(self.shadow.read_text().replace('$test$credential',''))
        self.register()
        before=self.shadow.read_bytes()
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.shadow.read_bytes(),before)
        self.assertEqual(self.config.read_bytes(),self.original)

    def test_star_locked_password_is_preserved(self):
        self.shadow.write_text(self.shadow.read_text().replace('$test$credential','*'))
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        self.cli('unlock-due',self.until)
        self.assertTrue(self.shadow.read_text().startswith('alice:*:'))
        self.assertNotIn('usermod -U alice',self.commands())

    def test_atomic_config_write_preserves_original_group_and_mode(self):
        self.register()
        os.chown(self.config,0,42)
        self.config.chmod(0o640)
        self.cli('lock','alice',self.until,'multi_ip')
        self.assertEqual(self.config.stat().st_gid,42)
        self.assertEqual(self.config.stat().st_mode & 0o777,0o640)
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.stat().st_gid,42)
        self.assertEqual(self.config.stat().st_mode & 0o777,0o640)

    def test_lock_reports_partial_external_password_failure_and_rolls_back(self):
        self.register()
        (self.root/'fail-usermod-after').write_text('once')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertEqual(self.config.read_bytes(),self.original)
        self.assertFalse(self.shadow.read_text().startswith('alice:!'))
        self.assertFalse((self.state/'alice.json').exists())
        self.assert_limits_untouched()

    def test_unlock_partial_external_password_failure_relocks_and_retries(self):
        self.register()
        self.cli('lock','alice',self.until,'multi_ip')
        denied=self.config.read_bytes()
        (self.root/'fail-usermod-after').write_text('once')
        self.cli('unlock-due',self.until,ok=False)
        self.assertTrue(self.shadow.read_text().startswith('alice:!'))
        self.assertEqual(self.config.read_bytes(),denied)
        self.cli('is-locked','alice')
        self.cli('unlock-due',self.until)
        self.assertEqual(self.config.read_bytes(),self.original)

    def test_external_password_change_during_failed_lock_is_never_unlocked(self):
        self.register()
        (self.root/'change-password-after-usermod').write_text('once')
        self.cli('lock','alice',self.until,'multi_ip',ok=False)
        self.assertTrue(self.shadow.read_text().startswith('alice:!'))
        self.assertNotIn('usermod -U alice',self.commands())

    def test_post_commit_termination_uses_pidfd_and_rechecks_identity(self):
        import importlib.util
        from unittest.mock import patch as mockpatch
        spec=importlib.util.spec_from_file_location('package_helper',HELPER)
        assert spec is not None and spec.loader is not None
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        with mockpatch.dict(os.environ,self.env):
            manager=module.Manager()
            self.assertTrue(callable(getattr(manager,'terminate_sessions',None)))
            identity={'pid':1234,'uid':1200,'start':'12345','ppid':120,'exe':[1,2]}
            class Entry:
                name='1234'
            self.register()
            with mockpatch.object(module.os,'scandir') as scan, mockpatch.object(manager,'session_identity',return_value=identity) as check, mockpatch.object(module.os,'pidfd_open',return_value=77) as opened, mockpatch.object(module.os,'close') as closed, mockpatch.object(module.signal,'pidfd_send_signal') as sent:
                scan.return_value.__enter__.return_value=[Entry()]
                self.assertEqual(manager.terminate_sessions('alice'),[1234])
                opened.assert_called_once_with(1234,0)
                sent.assert_called_once_with(77,module.signal.SIGTERM,None,0)
                self.assertGreaterEqual(check.call_count,2)
                closed.assert_called_once_with(77)
            with mockpatch.object(module.os,'scandir') as scan, mockpatch.object(manager,'session_identity',side_effect=[identity,dict(identity,start='999')]), mockpatch.object(module.os,'pidfd_open',return_value=78), mockpatch.object(module.os,'close'), mockpatch.object(module.signal,'pidfd_send_signal') as sent:
                scan.return_value.__enter__.return_value=[Entry()]
                self.assertEqual(manager.terminate_sessions('alice'),[])
                sent.assert_not_called()

    def test_termination_runs_after_commit_including_idempotent_retry(self):
        import importlib.util
        from unittest.mock import patch as mockpatch
        spec=importlib.util.spec_from_file_location('package_helper',HELPER)
        assert spec is not None and spec.loader is not None
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        self.register()
        with mockpatch.dict(os.environ,self.env):
            manager=module.Manager()
            self.assertTrue(callable(getattr(manager,'terminate_sessions',None)))
            def committed(user):
                self.assertEqual(json.loads((self.state/'alice.json').read_text())['phase'],'locked')
                self.assertNotIn('"email":"alice"',self.config.read_text())
                self.assertIn('systemctl restart xray',self.commands())
                return [1234]
            with manager.config_guard(),manager.guard(),mockpatch.object(manager,'terminate_sessions',side_effect=committed) as termination:
                self.assertEqual(manager.lock('alice',self.until,'multi_ip')['terminated_pids'],[1234])
                self.assertEqual(manager.lock('alice',self.until,'multi_ip')['terminated_pids'],[1234])
                self.assertEqual(termination.call_count,2)

    def test_session_identity_accepts_only_authenticated_owned_sshd(self):
        import importlib.util
        from unittest.mock import patch as mockpatch
        spec=importlib.util.spec_from_file_location('package_helper',HELPER)
        assert spec is not None and spec.loader is not None
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        proc=self.root/'proc'/'1234';proc.mkdir()
        exe=self.root/'sshd';exe.write_bytes(b'fixture');exe.chmod(0o755)
        (proc/'exe').symlink_to(exe)
        (proc/'status').write_text('Name:\tsshd\nUid:\t1200\t1200\t1200\t1200\n')
        (proc/'cmdline').write_bytes(b'sshd: alice@notty\x00')
        (proc/'stat').write_text('1234 (sshd) '+' '.join(['S','100']+['0']*17+['555'])+'\n')
        with mockpatch.dict(os.environ,self.env):
            manager=module.Manager()
            self.assertEqual(manager.session_identity(1234,'alice',1200)['start'],'555')
            (proc/'cmdline').write_bytes(b'sshd: alice\x00')
            self.assertIsNotNone(manager.session_identity(1234,'alice',1200))
            for title in (b'sshd: alice [priv]\x00',b'sshd: alice [preauth]\x00',b'sshd: bob@notty\x00',b'bash\x00'):
                (proc/'cmdline').write_bytes(title)
                self.assertIsNone(manager.session_identity(1234,'alice',1200))
            (proc/'cmdline').write_bytes(b'sshd: alice@notty\x00')
            (proc/'status').write_text('Name:\tsshd\nUid:\t0\t0\t0\t0\n')
            self.assertIsNone(manager.session_identity(1234,'alice',1200))

    def test_termination_failure_keeps_committed_lock_and_reports_failure(self):
        import importlib.util
        from unittest.mock import patch as mockpatch
        spec=importlib.util.spec_from_file_location('package_helper',HELPER)
        assert spec is not None and spec.loader is not None
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        self.register()
        with mockpatch.dict(os.environ,self.env):
            manager=module.Manager()
            with manager.config_guard(),manager.guard(),mockpatch.object(manager,'terminate_sessions',side_effect=PermissionError):
                with self.assertRaises(PermissionError): manager.lock('alice',self.until,'multi_ip')
        self.cli('is-locked','alice')
        self.assertNotIn('"email":"alice"',self.config.read_text())
        self.assertTrue(self.shadow.read_text().startswith('alice:!'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
