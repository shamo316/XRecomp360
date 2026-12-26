# Unencrypted, uncompressed XEX2 with hand written PowerPC. Layout follows the SDK's own test builder.
# Usage: make_synthetic_xex.py <file> <mode>. Modes: good, bad (a call into empty space),
# moved (the same functions at other addresses, as in another release), dll (a module with one export).
# jump (the console's setjmp and longjmp, with a call of setjmp),
# pointer (a small function behind the end of another one, which only a list in the data leads to. The list also has the jump to a console function),
# An optional third argument such as 2/3 makes it disc 2 of 3.
import hashlib,struct,sys
mode=sys.argv[2]
BASE=0x83000000 if mode in ('dll','dllbad') else 0x82000000; CODE=0x1000; PD=0x2000
def bl(i,t): return 0x48000001|(((t-i)*4)&0x03fffffc)
BLR=0x4E800020; NOP=0x60000000; LI=0x38600000
w=[NOP,NOP,BLR,0] if mode=='moved' else []
start=len(w)
# f0 @0: calls f1, import thunk, returns
w+=[NOP,None,None,BLR,0]           # 0..4
w+=[LI,BLR,0]                      # 5..7  f1
thunk=len(w); w+=[(1<<24)|3,LI,0x7D6903A6,0x4E800420]  # DbgPrint, ordinal 3
w+=[0]
f2=len(w); w+=[LI|7,BLR]          # only reachable by pointer
g=len(w)+1
if mode=='pointer':
    # g: a switch between its own end and the small function behind it, which goes back to g. The table lies behind the jump.
    table=BASE+CODE+4*(g+8)
    w+=[0,0x2B030001,0x41990024,0x3D800000|table>>16,0x398C0000|table&0xffff,0x5460103A,0x7C0C002E,0x7C0903A6,0x4E800420,table+8,table+16,LI|1,BLR,0x4BFFFFD0]
jumps=[]
if mode=='jump':
    def registers(floats,numbers,record): return [floats|(14+i)<<21|record<<16|8*i for i in range(18)]+[numbers|(13+i)<<21|record<<16|(152+8*i) for i in range(19)]
    for code in ([0x3C808000,0x80040000,0x2C000000,0x7C0903A6,0x4C820420,0x7C0802A6,0x7C800026]+registers(0xD8000000,0xF8000000,3)+[LI,BLR],
                 [0x7C0802A6,0x7C671B78]+registers(0xC8000000,0xE8000000,7)+[LI|1,BLR]):
        w+=[0]; jumps.append((len(w),len(code))); w+=code
    w[start]=bl(start,jumps[0][0])
w[start+1]=bl(start+1,start+5); w[start+2]=bl(start+2,thunk)
if mode in ('bad','dllbad'): w[0]=bl(0,0x180)   # call into empty space
img=bytearray(0x10000)
def p32(o,v): struct.pack_into('>I',img,o,v&0xffffffff)
struct.pack_into('<HH',img,0,0x5A4D,0x90); struct.pack_into('<I',img,0x3c,0x80)
struct.pack_into('<IHHIIIHH',img,0x80,0x4550,0x1F2,3 if mode=='pointer' else 2,0x44A50000,0,0,0xE0,0x100)
o=0x98; struct.pack_into('<H',img,o,0x10b); struct.pack_into('<I',img,o+28,BASE); struct.pack_into('<I',img,o+60,CODE); struct.pack_into('<H',img,o+68,14)
struct.pack_into('<II',img,o+96+3*8,PD,24 if mode=='pointer' else 16+8*len(jumps))
s=0x98+0xE0
struct.pack_into('<8sIIIIIIHHI',img,s,b'.text',0x800,CODE,0,0,0,0,0,0,0x20000000)
struct.pack_into('<8sIIIIIIHHI',img,s+40,b'.pdata',0x100,PD,0,0,0,0,0,0,0)
if mode=='pointer':
    struct.pack_into('<8sIIIIIIHHI',img,s+80,b'.data',0x100,0x4000,0,0,0,0,0,0,0x40000000)
    p32(0x4000,table+16); p32(0x4004,BASE+CODE+4*thunk)
for i,x in enumerate(w): p32(CODE+4*i,x)
for k,(i,n) in enumerate([(start,4),(start+5,2)]+([(g,12)] if mode=='pointer' else [])+jumps): p32(PD+8*k,BASE+CODE+4*i); p32(PD+8*k+4,(n<<8)|(1<<30))
name=b'xboxkrnl.exe\0\0\0\0'
imp=bytearray(struct.pack('>III',0,len(name),1)+name); st=len(imp); imp+=bytes(0x28)+struct.pack('>I',BASE+CODE+4*thunk)
struct.pack_into('>I',imp,st,0x2c); struct.pack_into('>HH',imp,st+0x24,0,1); struct.pack_into('>I',imp,0,len(imp))
ex=bytearray(0x18); struct.pack_into('>I',ex,0,0x11223344); struct.pack_into('>I',ex,4,0x00000003); struct.pack_into('>I',ex,0xC,0x4D5307E6)
if len(sys.argv)>3: ex[0x12],ex[0x13]=map(int,sys.argv[3].split('/'))
ents=[(0x3FF,struct.pack('>IHH',8,0,0)),(0x10100,BASE+CODE+4*start),(0x40006,bytes(ex)),(0x103FF,bytes(imp))]
h=bytearray(0x18+8*len(ents)); h[0:4]=b'XEX2'; struct.pack_into('>I',h,4,8 if mode in ('dll','dllbad') else 1); struct.pack_into('>I',h,0x14,len(ents))
for i,(k,v) in enumerate(ents):
    struct.pack_into('>I',h,0x18+8*i,k)
    if isinstance(v,int): struct.pack_into('>I',h,0x1c+8*i,v)
    else: struct.pack_into('>I',h,0x1c+8*i,len(h)); h+=v
so=len(h); struct.pack_into('>I',h,0x10,so); h+=bytes(0x19c)
struct.pack_into('>I',h,so+4,0x10000); struct.pack_into('>I',h,so+0x110,BASE); h[so+0x114:so+0x128]=hashlib.sha1(img).digest()  # stands in for the section digest
if mode in ('dll','dllbad'):
    # An export table with ordinal 1.
    for i,v in enumerate([0x48000000]+[0]*7+[BASE>>16,1,1,CODE+4*5]): p32(0x3000+4*i,v)
    struct.pack_into('>I',h,so+0x160,BASE+0x3000)
struct.pack_into('>I',h,so+0x180,1); struct.pack_into('>I',h,so+0x184,(1<<4)|1)
struct.pack_into('>I',h,8,len(h))
open(sys.argv[1],'wb').write(h+img)
