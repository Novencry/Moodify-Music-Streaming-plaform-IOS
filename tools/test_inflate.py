import zlib, random

class Inflater:
    def __init__(self, b):
        self.bytes = b; self.pos = 0; self.bitbuf = 0; self.bitlen = 0; self.out = bytearray()
    def bits(self, need):
        val = self.bitbuf
        while self.bitlen < need:
            val |= self.bytes[self.pos] << self.bitlen
            self.pos += 1; self.bitlen += 8
        r = val & ((1 << need) - 1)
        self.bitbuf = val >> need; self.bitlen -= need
        return r

class Huffman:
    def __init__(self, lengths):
        self.counts = [0]*16; self.symbols = []
        for l in lengths: self.counts[l] += 1
        self.counts[0] = 0
        offs = [0]*16
        for l in range(1,16): offs[l] = offs[l-1] + self.counts[l-1]
        self.symbols = [0]*max(1,len(lengths))
        for sym,l in enumerate(lengths):
            if l:
                self.symbols[offs[l]] = sym; offs[l] += 1
    def decode(self, inf):
        code=first=index=0
        for ln in range(1,16):
            code |= inf.bits(1)
            cnt = self.counts[ln]
            if code - first < cnt:
                return self.symbols[index + (code-first)]
            index += cnt; first = (first+cnt)<<1; code <<= 1
        raise ValueError('bad code')

def fixed_lit():
    lens=[8]*288
    for i in range(144,256): lens[i]=9
    for i in range(256,280): lens[i]=7
    return Huffman(lens)
def fixed_dist(): return Huffman([5]*30)

LB=[3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
LE=[0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0]
DB=[1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]
DE=[0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13]

def decode_block(inf, lit, dist):
    while True:
        sym = lit.decode(inf)
        if sym < 256: inf.out.append(sym)
        elif sym == 256: break
        else:
            idx = sym-257; length = LB[idx]
            if LE[idx]: length += inf.bits(LE[idx])
            dsym = dist.decode(inf); distv = DB[dsym]
            if DE[dsym]: distv += inf.bits(DE[dsym])
            frm = len(inf.out)-distv
            for _ in range(length):
                inf.out.append(inf.out[frm]); frm += 1

def dynamic(inf):
    hlit = inf.bits(5)+257; hdist = inf.bits(5)+1; hclen = inf.bits(4)+4
    order=[16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15]
    cl=[0]*19
    for i in range(hclen): cl[order[i]] = inf.bits(3)
    ch = Huffman(cl); total = hlit+hdist; lengths=[0]*total; i=0
    while i<total:
        sym = ch.decode(inf)
        if sym<16: lengths[i]=sym; i+=1
        elif sym==16:
            prev=lengths[i-1]; rep=3+inf.bits(2)
            for _ in range(rep): lengths[i]=prev; i+=1
        elif sym==17:
            rep=3+inf.bits(3)
            for _ in range(rep): lengths[i]=0; i+=1
        else:
            rep=11+inf.bits(7)
            for _ in range(rep): lengths[i]=0; i+=1
    return Huffman(lengths[:hlit]), Huffman(lengths[hlit:])

def inflate(b):
    inf = Inflater(b)
    while True:
        final = inf.bits(1); typ = inf.bits(2)
        if typ==0:
            inf.bitbuf=0; inf.bitlen=0
            ln = inf.bytes[inf.pos] | inf.bytes[inf.pos+1]<<8; inf.pos+=4
            inf.out += inf.bytes[inf.pos:inf.pos+ln]; inf.pos+=ln
        elif typ==1: decode_block(inf, fixed_lit(), fixed_dist())
        elif typ==2:
            lit,dist = dynamic(inf); decode_block(inf, lit, dist)
        else: raise ValueError('bad type')
        if final: break
    return bytes(inf.out)

random.seed(7)
tests = [b'', b'a', b'hello world'*100, bytes(range(256))*4,
         bytes(random.getrandbits(8) for _ in range(5000)),
         (b'The quick brown fox jumps over the lazy dog. '*200),
         open(r'D:\MoodifyiOS\MoodifyiOS\Core\Networking\InnerTubeClient.swift','rb').read()]
ok=True
for t in tests:
    co = zlib.compressobj(9, zlib.DEFLATED, -15)
    comp = co.compress(t)+co.flush()
    got = inflate(comp)
    status = 'OK' if got==t else 'FAIL'
    if got!=t: ok=False
    print(status, len(t), len(comp))
print('ALL OK' if ok else 'FAILURES')
