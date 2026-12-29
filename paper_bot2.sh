#!/bin/bash
mkdir -p /root/paper_bot2 && cd /root/paper_bot2 || exit 1
cat > brt_paper2.py <<'PYEOF'
import json,os,sys,time,random,math,urllib.request,urllib.error,urllib.parse
BASE="https://fapi.binance.com"
NOT=50.0;FEE=0.0004;MAXSPR=0.0004;MAXOPEN=12
DIR=os.environ.get("PAPER_DIR",".");ST=DIR+"/p2_state.json";LG=DIR+"/p2_trades.jsonl"
def get(path):
    for k in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(BASE+path,headers={"User-Agent":"p"}),timeout=15) as r: return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code in(418,429): time.sleep(30*(k+1))
            else: time.sleep(3)
        except Exception: time.sleep(3)
    return None

TGF="/root/telegram.env";_BUF=[];_tgc=None
def _tgcfg():
    global _tgc
    if _tgc is None:
        _tgc={}
        try:
            for l in open(TGF):
                if "=" in l: k,v=l.strip().split("=",1);_tgc[k]=v
        except Exception: pass
    return _tgc
def tgq(t): _BUF.append(t)
def tgflush():
    c=_tgcfg()
    if not _BUF or "TOKEN" not in c or "CHAT" not in c: _BUF.clear();return
    txt="\n".join(_BUF)[:3800];_BUF.clear()
    try:
        d=urllib.parse.urlencode({"chat_id":c["CHAT"],"text":txt}).encode()
        urllib.request.urlopen("https://api.telegram.org/bot%s/sendMessage"%c["TOKEN"],data=d,timeout=8).read()
    except Exception: pass
def tgsummary(name,start=1000.0):
    R=[json.loads(x) for x in open(LG)] if os.path.exists(LG) else []
    tk=[r for r in R if r["tag"]=="takip"];ts=[r for r in R if r["tag"]=="ters"]
    nt=sum(r["net"] for r in tk);ns=sum(r["net"] for r in ts)
    lines=["📊 %s ozet (sanal kasa %.0f USDT baslangic)"%(name,start),"KASA (takip): %.2f USDT  (net %+.2f)"%(start+nt,nt),"kapanan takip: %d | acik pozisyon: %d"%(len(tk),len(_S["open"])//2 if name.endswith("2") else len([p for p in _S["open"] if p["tag"]=="takip"]))]
    for st in sorted(set(r["strat"] for r in R)):
        a=[r for r in tk if r["strat"]==st];b=[r for r in ts if r["strat"]==st]
        lines.append("%s: takip n%d %+.2f | ters n%d %+.2f"%(st,len(a),sum(r["net"] for r in a),len(b),sum(r["net"] for r in b)))
    tgq("\n".join(lines))
_S=None
def load():
    if os.path.exists(ST): return json.load(open(ST))
    return {"open":[],"cool":{},"btc_last":0}
def save(S): json.dump(S,open(ST+".tmp","w"));os.replace(ST+".tmp",ST)
def log(rec): open(LG,"a").write(json.dumps(rec)+"\n")
def sizes(sigma1m,hold_min,mult,floor,cap):
    return min(cap,max(floor,mult*sigma1m*math.sqrt(hold_min)))
def openp(S,strat,sym,side,book,now,slp,tpp,hold,cl):
    bid,ask=book[sym];ep=ask if side>0 else bid
    tgq("🟢 ACILDI %s %s %s @%.6g  SL %%%.2f TP %%%.2f %ddk"%(strat,sym,"LONG" if side>0 else "SHORT",ep,slp*100,tpp*100,hold))
    for tag,sd in(("takip",side),("ters",-side)):
        e=ask if sd>0 else bid
        S["open"].append({"strat":strat,"sym":sym,"side":sd,"tag":tag,"ep":e,"sl":e*(1-sd*slp),"tp":e*(1+sd*tpp),"t0":now,"hold":hold*60,"cl":cl})
def closep(p,px,now,why):
    gross=NOT*((px/p["ep"]-1)*p["side"]);fee=2*FEE*NOT
    if p["tag"]=="takip": tgq("%s KAPANDI %s %s %s (%s) net %+.2f"%("✅" if gross-fee>0 else "❌",p["strat"],p["sym"],"LONG" if p["side"]>0 else "SHORT",why,gross-fee))
    log({"strat":p["strat"],"sym":p["sym"],"tag":p["tag"],"side":p["side"],"ep":p["ep"],"xp":px,"t0":p["t0"],"t1":now,"why":why,"gross":gross,"fee":fee,"net":gross-fee,"cl":p["cl"]})
def watch(S,book,now):
    keep=[]
    for p in S["open"]:
        if p["sym"] not in book: keep.append(p);continue
        bid,ask=book[p["sym"]];d=False
        if p["side"]>0:
            if bid<=p["sl"]: closep(p,bid,now,"SL");d=True
            elif bid>=p["tp"]: closep(p,p["tp"],now,"TP");d=True
        else:
            if ask>=p["sl"]: closep(p,ask,now,"SL");d=True
            elif ask<=p["tp"]: closep(p,p["tp"],now,"TP");d=True
        if not d and now-p["t0"]>=p["hold"]: closep(p,bid if p["side"]>0 else ask,now,"TIME");d=True
        if not d: keep.append(p)
    S["open"]=keep
def okspr(book,s): b,a=book[s];return (a-b)/((a+b)/2)<=MAXSPR
def free(S,strat,sym,now): return not any(p["strat"]==strat and p["sym"]==sym for p in S["open"]) and now-S["cool"].get(strat+sym,0)>=1800
def ret(H,s,k):
    h=H.get(s)
    if not h or len(h)<=k: return None
    return h[-1]/h[-1-k]-1
def sig1m(h):
    r=[h[i]/h[i-1]-1 for i in range(max(1,len(h)-60),len(h))]
    if len(r)<30: return None
    m=sum(r)/len(r);return math.sqrt(sum((x-m)**2 for x in r)/len(r))
def evaluate(S,H,book,now,uni):
    nopen=len(S["open"])//2;cl=int(now//60)
    b3=ret(H,"BTCUSDT",3)
    if b3 is not None and abs(b3)>=0.0025 and now-S["btc_last"]>=600:
        d=1 if b3>0 else -1;c=[]
        for s in uni:
            if s=="BTCUSDT" or s not in book or not okspr(book,s): continue
            r3=ret(H,s,3);sg=sig1m(H[s]) if s in H else None
            if r3 is None or sg is None: continue
            if r3*d<0.4*abs(b3) and free(S,"A_lider_gec",s,now): c.append((r3*d,s,sg))
        c.sort()
        S["btc_last"]=now
        for _,s,sg in c[:5]:
            if nopen>=MAXOPEN: break
            sz=sizes(sg,10,3,0.004,0.015);openp(S,"A_lider_gec",s,d,book,now,sz,sz,10,"A%d"%cl);S["cool"]["A_lider_gec"+s]=now;nopen+=1
    for s in uni:
        if s not in H or s not in book or nopen>=MAXOPEN: continue
        r5=ret(H,s,5);sg=sig1m(H[s])
        if r5 is None or not sg or abs(r5)<0.006: continue
        if abs(r5)/(sg*math.sqrt(5))>=4 and okspr(book,s) and free(S,"B_asiri_hareket",s,now):
            side=-1 if r5>0 else 1
            tp=min(0.015,max(0.004,0.5*abs(r5)));sl=min(0.02,max(0.005,0.8*abs(r5)))
            openp(S,"B_asiri_hareket",s,side,book,now,sl,tp,15,"B%d_%s"%(cl,s));S["cool"]["B_asiri_hareket"+s]=now;nopen+=1
def books():
    d=get("/fapi/v1/ticker/bookTicker")
    if not d: return None
    return {x["symbol"]:(float(x["bidPrice"]),float(x["askPrice"])) for x in d if float(x["bidPrice"])>0 and float(x["askPrice"])>0}
def universe():
    d=get("/fapi/v1/ticker/24hr")
    if not d: return None
    d=[x for x in d if x["symbol"].endswith("USDT") and x["symbol"].isascii() and "_" not in x["symbol"]]
    d.sort(key=lambda x:-float(x["quoteVolume"]));return [x["symbol"] for x in d[:100]]
def step(S,H,st,book,uni,now):
    watch(S,book,now)
    m=int(now//60)
    if m!=st["m"]:
        st["m"]=m
        for s,(b,a) in book.items():
            h=H.setdefault(s,[]);h.append((a+b)/2)
            if len(h)>90: del h[0]
        if len(H.get("BTCUSDT",[]))>=65: evaluate(S,H,book,now,uni)
def run():
    global _S
    S=load();_S=S;ls=time.time();tgq("🤖 paper bot 2 basladi (emir gondermez)");tgflush();H={};st={"m":-1};uni=universe() or ["BTCUSDT"];ul=time.time()
    print("paper bot 2 basladi. Emir GONDERMEZ. ilk ~65 dk veri toplar.",flush=True);ln=0
    while True:
        now=time.time()
        if now-ul>3600: uni=universe() or uni;ul=now
        b=books()
        if b:
            step(S,H,st,b,uni,now);save(S)
            if now-ls>=600: ls=now;tgsummary("PAPER BOT 2")
            tgflush()
            if now-ln>600: ln=now;print(time.strftime("%m-%d %H:%M",time.gmtime(now)),"acik:",len(S["open"]),"veri dk:",len(H.get("BTCUSDT",[])),flush=True)
        time.sleep(15)
def rapor():
    if not os.path.exists(LG): print("henuz kapanan islem yok");return
    R=[json.loads(x) for x in open(LG)]
    t0=min(r["t0"] for r in R);t1=max(r["t1"] for r in R)
    print("KAPANAN ISLEM:",len(R),"| sure %.1f gun"%max(0.01,(t1-t0)/86400))
    for st in sorted(set(r["strat"] for r in R)):
        for tag in("takip","ters"):
            x=[r for r in R if r["strat"]==st and r["tag"]==tag]
            if not x: continue
            net=sum(r["net"] for r in x);w=sum(r["net"]>0 for r in x)
            cl={}
            for r in x: cl[r["cl"]]=cl.get(r["cl"],0)+r["net"]
            cv=list(cl.values())
            print("%-16s %-5s n%-4d net %+7.2f ort %+6.3f kazanma %%%2.0f komisyon %.2f | KUME(ayni dakika): %d adet, kume basi %+6.2f, pozitif kume %%%2.0f"%(st,tag,len(x),net,net/len(x),100*w/len(x),sum(r["fee"] for r in x),len(cv),net/len(cv),100*sum(v>0 for v in cv)/len(cv)))
    print("NOT: ayni dakikada acilan islemler korele; guvenilir olan KUME satiridir.")
def synth():
    rnd=random.Random(5);syms=["BTCUSDT"]+["C%d"%i for i in range(40)];P={s:100.0 for s in syms};S={"open":[],"cool":{},"btc_last":0};H={};st={"m":-1};T0=1.7e9
    for k in range(4*60*20):
        now=T0+k*15
        if k%20==0:
            j=rnd.gauss(0,0.003) if rnd.random()<0.02 else 0
        else: j=0
        for s in syms:
            P[s]*=1+rnd.gauss(0,0.0004)+(j if s=="BTCUSDT" else 0)
        book={s:(P[s]*0.9999,P[s]*1.0001) for s in syms}
        step(S,H,st,book,syms,now)
    print("sentetik bitti, acik",len(S["open"]))
if __name__=="__main__":
    a=sys.argv[1] if len(sys.argv)>1 else "run";{"run":run,"rapor":rapor,"synth":synth}[a]()
PYEOF
pkill -f "brt_paper2.py run" 2>/dev/null; sleep 1; nohup python3 -u brt_paper2.py run > log.txt 2>&1 & sleep 2; echo "yeniden basladi (emir GONDERMEZ, durum dosyasi korunur)"
echo "log: tail -3 /root/paper_bot2/log.txt"
