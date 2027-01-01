"""Build the review-only position graph from the checked-in opening catalogue.
No engine evaluations or accuracy values are inferred from this graph.
"""
import json, re, gzip
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
def idx(s): return ord(s[0])-97 + 8*(int(s[1])-1)
def square(i): return chr(97+i%8)+str(i//8+1)
def initial():
    b = [None]*64
    b[:8] = list("RNBQKBNR"); b[8:16] = list("P"*8)
    b[48:56] = list("p"*8); b[56:] = list("rnbqkbnr")
    return b, True, "KQkq", None
def attacked(b, target, white):
    for i,p in enumerate(b):
        if not p or p.isupper()!=white: continue
        dx=target%8-i%8; dy=target//8-i//8
        if not dx and not dy: continue
        role=p.upper()
        if role=="P" and abs(dx)==1 and dy==(1 if white else -1): return True
        if role=="N" and sorted((abs(dx),abs(dy)))==[1,2]: return True
        if role=="K" and max(abs(dx),abs(dy))==1: return True
        diagonal=abs(dx)==abs(dy); straight=dx==0 or dy==0
        if (role in "BQ" and diagonal) or (role in "RQ" and straight):
            sx=(dx>0)-(dx<0); sy=(dy>0)-(dy<0)
            j=i+sx+8*sy
            while j!=target and b[j] is None: j+=sx+8*sy
            if j==target: return True
    return False
def pseudo(b, white, i, ep):
    p=b[i]; role=p.upper(); x=i%8; y=i//8
    if role=="P":
        dy=1 if white else -1
        if 0<=y+dy<8 and b[i+8*dy] is None:
            yield i+8*dy
            if y==(1 if white else 6) and b[i+16*dy] is None: yield i+16*dy
        for xx in (x-1,x+1):
            if 0<=xx<8 and 0<=y+dy<8:
                j=xx+8*(y+dy)
                if (b[j] and b[j].isupper()!=white and b[j].upper()!="K") or j==ep: yield j
        return
    dirs=([(1,2),(2,1),(-1,2),(-2,1),(1,-2),(2,-1),(-1,-2),(-2,-1)] if role=="N" else
          [(dx,dy) for dx in (-1,0,1) for dy in (-1,0,1) if dx or dy
           if role=="K" or (role in "BQ" and dx and dy) or (role in "RQ" and not(dx and dy))])
    for dx,dy in dirs:
        xx=x+dx; yy=y+dy
        while 0<=xx<8 and 0<=yy<8:
            j=xx+8*yy
            if b[j] is None: yield j
            else:
                if b[j].isupper()!=white and b[j].upper()!="K": yield j
                break
            if role in "NK": break
            xx+=dx; yy+=dy
def apply(state,i,j,promo=None,castle=False):
    b,w,rights,ep=state; a=b.copy(); p=a[i]; capture=a[j]
    a[i]=None
    if p.upper()=="P" and j==ep and capture is None and i%8!=j%8:
        a[j-8 if w else j+8]=None
    a[j]=(promo.upper() if w else promo.lower()) if promo else p
    if castle:
        rook=(i+3 if j>i else i-4); dest=i+1 if j>i else i-1
        a[dest]=a[rook]; a[rook]=None
    if p=="K": rights=rights.replace("K","").replace("Q","")
    if p=="k": rights=rights.replace("k","").replace("q","")
    for sq,r in ((0,"Q"),(7,"K"),(56,"q"),(63,"k")):
        if i==sq or j==sq: rights=rights.replace(r,"")
    newep=(i+j)//2 if p.upper()=="P" and abs(j-i)==16 else None
    return a,not w,rights,newep
def legal(state,i,j,promo=None,castle=False):
    try:
        after=apply(state,i,j,promo,castle); b,w,_,_=after
        king=b.index("k" if w else "K")
        return not attacked(b,king,w)
    except (ValueError,IndexError,TypeError): return False
def play_san(state,san):
    b,w,rights,ep=state; san=re.sub(r"[+#?!]+$","",san).replace("0","O")
    if san in ("O-O","O-O-O"):
        i=4 if w else 60; king_side=san=="O-O"; j=i+(2 if king_side else -2)
        right=("K" if king_side else "Q") if w else ("k" if king_side else "q")
        between=range(i+1,j+1) if king_side else range(j,i)
        if right not in rights or b[i]!=("K" if w else "k") or any(b[k] for k in between):
            raise ValueError(san)
        if attacked(b,i,not w) or attacked(b,i+(1 if king_side else -1),not w) or not legal(state,i,j,castle=True):
            raise ValueError(san)
        return apply(state,i,j,castle=True),square(i)+square(j)
    m=re.fullmatch(r"([KQRBN])?([a-h])?([1-8])?(x)?([a-h][1-8])(?:=([QRBN]))?",san)
    if not m: raise ValueError(san)
    role,file,rank,capture,dest,promo=m.groups(); role=role or "P"; j=idx(dest)
    candidates=[]
    for i,p in enumerate(b):
        if not p or p.upper()!=role or p.isupper()!=w: continue
        if file and i%8!=ord(file)-97 or rank and i//8!=int(rank)-1: continue
        if j not in pseudo(b,w,i,ep): continue
        iscap=b[j] is not None or role=="P" and j==ep and i%8!=j%8
        if bool(capture)!=iscap or not legal(state,i,j,promo): continue
        candidates.append(i)
    if len(candidates)!=1: raise ValueError(san)
    i=candidates[0]
    return apply(state,i,j,promo),square(i)+square(j)+(promo.lower() if promo else "")
def key(state):
    b,w,rights,ep=state
    ranks=[]
    for y in range(7,-1,-1):
        out=""; n=0
        for p in b[y*8:y*8+8]:
            if p is None: n+=1
            else:
                if n: out+=str(n); n=0
                out+=p
        if n:out+=str(n)
        ranks.append(out)
    valid_ep=ep is not None and any(p==("P" if w else "p") and ep in pseudo(b,w,i,ep) and legal(state,i,ep)
        for i,p in enumerate(b) if p and p.upper()=="P")
    return "/".join(ranks)+(" w " if w else " b ")+(rights or "-")+" "+(square(ep) if valid_ep else "-")
def main():
    entries=json.loads((ROOT/"web/public/openings/openingsData.json").read_text())
    graph={}; rejected=[]
    for row in entries:
        state=initial(); trail=[]
        try:
            for san in row["moves"].split():
                before=key(state); state,uci=play_san(state,san); trail.append((before,uci))
        except (ValueError,IndexError,KeyError):
            rejected.append(row.get("name")); continue
        for pos,uci in trail:
            graph.setdefault(pos, [None,None,set()])[2].add(uci)
        node=graph.setdefault(key(state),[None,None,set()])
        if node[0] is None: node[0],node[1]=row["eco"],row["name"]
    output={k:[v[0],v[1],sorted(v[2])] for k,v in graph.items()}
    raw=json.dumps(output,separators=(",",":"),ensure_ascii=False)
    packed=gzip.compress(raw.encode("utf8"),compresslevel=9,mtime=0)
    for p in ("backend/src/modules/reviews/openingGraph.v1.json.gz",
              "app/assets/config/openingGraph.v1.json.gz",
              "web/public/openings/openingGraph.v1.json.gz"):
        (ROOT/p).write_bytes(packed)
    print(f"{len(entries)-len(rejected)} lines, {len(graph)} positions, {len(rejected)} rejected")
if __name__=="__main__": main()
