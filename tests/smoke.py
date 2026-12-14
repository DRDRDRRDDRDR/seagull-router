from pathlib import Path
from datetime import datetime
import hashlib, tempfile, subprocess, shutil, traceback

base = Path(__file__).resolve().parent
script = (base.parent/'scripts'/'wlpin.sh').read_bytes()
shell = shutil.which('bash.exe') or shutil.which('bash')
if Path(r'C:\Program Files\Git\bin\bash.exe').is_file():
    shell = r'C:\Program Files\Git\bin\bash.exe'
if not shell or not __debug__:
    raise SystemExit('Run with Bash installed and Python assertions enabled')
fast, slow = '02:00:00:00:00:01', '02:00:00:00:00:02'
mock = r'''
fast=02:00:00:00:00:01
slow=02:00:00:00:00:02
mode=$1; shift
sleep() { if [ "$mode:$1" = transient:15 ]; then touch recovered; fi; return 0; }
flock() { [ "$mode" != busy ]; }
cru() { echo "$*" >> cron; }
nvram() {
  case "$1:$2" in
    get:wan_iface) echo eth2;; get:wan_sta) echo wl1;; get:wl1_mode) echo sta;; get:wl1_ssid) echo Example-Uplink;;
    get:wl1_clap_hwaddr) cat pin;;
    set:wl1_clap_hwaddr=*) echo "${2#*=}" > pin; echo "set ${2#*=}" >> writes;;
    commit:*) echo commit >> writes; [ "$mode" != commitfail ];;
    *) exit 99;;
  esac
}
record() {
  echo "SSID: \"${4:-Example-Uplink}\""
  echo "Mode: Managed RSSI: $2 dBm SNR: 0 dB Channel: $3"
  echo "BSSID: $1 Capability: ESS"
}
wl() {
  case "$3" in
    scan) return 0;;
    scanresults)
      [ "$mode" != empty ] || return 1
      if [ "$mode" = rerank ]; then record "$slow" -50 52/80; else record "$slow" -53 52/80; fi
      record "$fast" -62 149/80
      record 02:00:00:00:00:04 -28 149/80 Other
      record 02:00:00:00:00:06 -30 149/40
      record 00:00:00:00:00:00 -30 149/80;;
    status)
      if [ "$mode" = unknown ]; then echo 'wl: Not Ready'; return 1; fi
      if [ ! -e writes ] && [ ! -e recovered ]; then
        case $mode in lost|transient|portal|cooldown|early|empty) echo 'Not associated. Last associated with SSID:'; record "$slow" -53 52/80; return;; esac
      fi
      if [ "$(cat pin)" = "$slow" ] || [ "$mode" = wrong ]; then record "$slow" -53 52/80
      elif [ "$mode" = drift ]; then record "$fast" -62 52/80
      else record "$fast" -62 149/80; fi;;
    disassoc) echo kick >> writes;;
    *) exit 98;;
  esac
}
ip() {
  case $2 in
    addr) [ "$mode" != linklocal ] && echo ' inet 192.0.2.10/24 brd 192.0.2.255 scope global eth2' || echo ' inet 169.254.1.1/16';;
    route) [ "$mode" != noroute ] && echo 'default via 192.0.2.1 dev eth2';;
  esac
}
curl() {
  echo probe >> attempts
  case $mode in dns) return 6;; portal) echo '302 0.10';; fallback) case "$*" in *baidu*) return 28;; *) echo '200 0.25';; esac;; *) echo '200 0.10';; esac
}
'''
def stamp(): return datetime.now().astimezone().isoformat()
path=base/('smoke-'+datetime.now().strftime('%Y%m%d-%H%M%S-%f')+'.log')
def log(msg):
    print(msg,flush=True)
    with path.open('a',encoding='utf8') as out: print(msg,file=out)

def test(mode, cmd, rc=0, start=fast, expected=None, writes=(), files=None, first=None):
    with tempfile.TemporaryDirectory(dir=base) as tmp:
        root=Path(tmp)
        (root/'pin').write_text(start+'\n',encoding='ascii')
        (root/'state').mkdir()
        for k,v in (files or {}).items(): (root/'state'/k).write_bytes(v.encode())
        code=script.decode().replace('D=/tmp/wlpin2','D=./state').replace('cut -d. -f1 /proc/uptime','echo 600')
        p=subprocess.run([shell,'--noprofile','--norc','-s','--',mode,*cmd.split()],cwd=root,input=(mock+code).encode(),capture_output=True,timeout=40)
        def text(f): return (root/f).read_text().strip() if (root/f).exists() else ''
        out=p.stdout.decode().strip(); err=p.stderr.decode().strip()
        data=(mode,cmd,p.returncode,text('pin'),text('writes'),out,err,text('state/log'))
        assert not err and p.returncode==rc and text('pin')==(expected or start),data
        assert text('writes').splitlines()==list(writes) and not text('state/pending'),data
        if first:
            assert out.startswith(first) and len(out.splitlines())==2,data
            scores={row.split()[0]:int(row.split()[3]) for row in out.splitlines()}
            assert scores=={fast:-50 if mode=='history' else -56, slow:-54 if mode=='rerank' else -57},data
        if 'commit' in writes: assert len(text('attempts').splitlines())>=2,data
        if cmd=='install-cron': assert '35 4 * * *' in text('cron') and '*/10 * * * *' in text('cron'),data
        if mode=='fallback': assert len(text('attempts').splitlines())==2,data
        if cmd=='daily': assert 'keep ' in text('state/log'),data
        log(f'PASS {mode} {cmd} exit={rc} writes={len(writes)} pin={text("pin")} {out[:39]}')

log(f'START {stamp()} file={path.name} bytes={len(script)} sha256={hashlib.sha256(script).hexdigest()}')
try:
    assert b'D=/tmp/wlpin2' in script and b'cut -d. -f1 /proc/uptime' in script
    test('history','scan',first=fast)
    test('highlatency','scan',files={'history':f'570 {fast} 149/80 600\n'*3},first=fast)
    test('rerank','scan',files={'history':f'570 {fast} 149/80 600\n'*3},first=slow)
    test('normal','daily')
    test('stronger','daily',start=slow)
    test('healthy','watch')
    test('fallback','verify')
    test('dns','watch',1)
    test('busy','watch',75)
    test('unknown','watch',1)
    test('cooldown','watch',files={'last':'500\n'})
    test('transient','watch')
    test('empty','watch')
    test('invalid','apply 00:00:00:00:00:00',2)
    test('absent','apply 02:00:00:00:00:08',1)
    change=[f'set {fast}','kick']
    back=[f'set {slow}','kick']
    test('lost','watch',0,slow,fast,change+['commit'])
    test('portal','watch',1,slow,slow,change+back)
    for mode in ['wrong','drift','noroute','linklocal','commitfail']:
        test(mode,'apply '+fast,1,slow,slow,change+(['commit'] if mode=='commitfail' else [])+back)
    test('interrupted','watch',0,fast,slow,back,{'pending':f'{slow} {fast}\n'})
    test('verified','watch',files={'verified':f'{slow} {fast}\n'})
    test('schedule','install-cron')
except Exception:
    log(traceback.format_exc()); log('END FAIL '+stamp()); raise
log('END PASS '+stamp())
