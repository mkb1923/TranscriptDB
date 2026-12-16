import sys, subprocess, re, hashlib, urllib.request, os
import pypdf, zxingcpp
from PIL import Image
ev, port = sys.argv[1], sys.argv[2]
def text(f): return subprocess.run(['pdftotext','-layout',os.path.join(ev,f),'-'],capture_output=True,text=True,check=True).stdout
def sha(f): return hashlib.sha256(open(os.path.join(ev,f),'rb').read()).hexdigest()
ok=True
def check(cond,msg):
    global ok; print(('PASS ' if cond else 'FAIL ')+'6.4 '+msg); ok&=bool(cond)
for f in ['6.4-official-owner.pdf','6.4-official-registrar.pdf','6.4-official-after-change.pdf']:
    r=pypdf.PdfReader(os.path.join(ev,f)); check(len(r.pages)>=1, f'{f} parses as PDF ({len(r.pages)} page(s), sha256 {sha(f)[:16]}...)')
t1,t2,t3=text('6.4-official-owner.pdf'),text('6.4-official-registrar.pdf'),text('6.4-official-after-change.pdf')
check(t1==t2,'owner and registrar copies have identical content')
check(t1==t3 and '2026-2027 Fall' not in t3,'issued transcript text identical after the later N1105 (2026-2027 Fall) enrollment')
def body(f): return re.sub(rb"/(CreationDate|ModDate) ?\(D:[0-9+']+\)",b'',open(os.path.join(ev,f),'rb').read())
check(body('6.4-official-owner.pdf')==body('6.4-official-after-change.pdf'),'issued transcript bytes identical apart from the PDF creation timestamp')
l1,l2=text('6.4-live-record-before.pdf'),text('6.4-live-record-after.pdf')
check('2026-2027 Fall' not in l1 and '2026-2027 Fall' in l2,'control: the live (informational) record does show the new 2026-2027 Fall N1105 attempt')
check('NV100002' in t1,'official transcript names NV100002')
subprocess.run(['pdftoppm','-r','250','-png',os.path.join(ev,'6.4-official-owner.pdf'),os.path.join(ev,'page')],check=True)
qr=[]
for img in sorted(f for f in os.listdir(ev) if f.startswith('page') and f.endswith('.png')):
    qr+=[c.text for c in zxingcpp.read_barcodes(Image.open(os.path.join(ev,img))) if 'QR' in str(c.format)]
check(len(qr)==1,f'QR code decoded from the rendered PDF: {qr}')
url=qr[0] if qr else ''
m=re.search(r'code=([A-Za-z0-9\-]+)',url)
check(m is not None and m.group(1) in t1.replace(' ',''),'QR verification code matches the code printed on the transcript')
local=re.sub(r'^https?://[^/]+',f'http://127.0.0.1:{port}',url)
html=urllib.request.urlopen(local).read().decode('utf-8')
open(os.path.join(ev,'6.4-verify.html'),'w').write(html)
valid=re.compile('Geçerli resmi transkript|Valid official transcript')
check(valid.search(html) and 'NV100002' not in html,'public Verify page opened from the QR URL (anonymous) confirms a valid official transcript and its issue date, without personal data')
bad=re.sub(r'code=[0-9A-Fa-f]+','code='+('0'*32),local)
html2=urllib.request.urlopen(bad).read().decode('utf-8')
open(os.path.join(ev,'6.4-verify-forged.html'),'w').write(html2)
check(not valid.search(html2),'a forged 32-digit verification code is not confirmed')
sys.exit(0 if ok else 1)
