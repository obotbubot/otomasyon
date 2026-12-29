#!/bin/bash
mkdir -p /root/paper_bot && cd /root/paper_bot || exit 1
cat > brt_paper.py <<'PYEOF'
import json,os,sys,time,random,urllib.request,urllib.error,urllib.parse
BASE="https://fapi.binance.com"
SYMS=["BTCUSDT","ETHUSDT","BNBUSDT","SOLUSDT","XRPUSDT","DOGEUSDT","ADAUSDT","TRXUSDT","AVAXUSDT","LINKUSDT"]
NOT=50.0;FEE=0.0004
DIR=os.environ.get("PAPER_DIR",".");ST=DIR+"/paper_state.json";LG=DIR+"/paper_trades.jsonl"
SYNTH=os.environ.get("PAPER_SYNTH")=="1"
def get(path):
    for k in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(BASE+path,headers={"User-Agent":"p"}),timeout=15) as r: return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code in(418,429): time.sleep(30*(k+1))
            else: time.sleep(3)
        except Exception: time.sleep(3)
    return None
def kl(sym,iv,n=120):
    d=get("/fapi/v1/klines?symbol=%s&interval=%s&limit=%d"%(sym,iv,n))
    if not d: return None
    return [[x[0],float(x[1]),float(x[2]),float(x[3]),float(x[4])] for x in d[:-1]]
def atr(K,n=14):
    a=None
    for i in range(1,len(K)):
        tr=max(K[i][2]-K[i][3],abs(K[i][2]-K[i-1][4]),abs(K[i][3]-K[i-1][4]));a=tr if a is None else a+(tr-a)/n
    return a
def rsi(K,n=14):
    g=l=0.0
    for i in range(1,len(K)):
        c=K[i][4]-K[i-1][4]
        if i<=n: g+=max(c,0)/n;l+=max(-c,0)/n
        else: g=(g*(n-1)+max(c,0))/n;l=(l*(n-1)+max(-c,0))/n
    return 100.0 if l==0 else 100-100/(1+g/l)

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
    return {"open":[],"last":{},"fund_done":0}
def save(S): json.dump(S,open(ST+".tmp","w"));os.replace(ST+".tmp",ST)
def log(rec): open(LG,"a").write(json.dumps(rec)+"\n")
def open_pos(S,strat,sym,side,K_atr,sl_m,tp_m,hold_s,book,now,tag):
    bid,ask=book[sym]
    ep=ask if side>0 else bid
    sl=ep-side*sl_m*K_atr;tp=ep+side*tp_m*K_atr
    if tag=="takip": tgq("🟢 ACILDI %s %s %s @%.6g  SL %.6g TP %.6g"%(strat,sym,"LONG" if side>0 else "SHORT",ep,sl,tp))
    S["open"].append({"id":"%s-%s-%d-%s"%(strat,sym,now,tag),"strat":strat,"sym":sym,"side":side,"tag":tag,"ep":ep,"sl":sl,"tp":tp,"t0":now,"hold":hold_s,"fund":0.0})
def close_pos(S,p,px,now,why):
    gross=NOT*((px/p["ep"]-1)*p["side"]);fee=2*FEE*NOT
    net=gross-fee+p["fund"]
    if p["tag"]=="takip": tgq("%s KAPANDI %s %s %s (%s) net %+.2f USDT"%("✅" if net>0 else "❌",p["strat"],p["sym"],"LONG" if p["side"]>0 else "SHORT",why,net))
    log({"id":p["id"],"strat":p["strat"],"sym":p["sym"],"tag":p["tag"],"side":p["side"],"ep":p["ep"],"xp":px,"t0":p["t0"],"t1":now,"why":why,"gross":gross,"fee":fee,"fund":p["fund"],"net":net})
def tick(S,book,fund,now):
    keep=[]
    for p in S["open"]:
        bid,ask=book[p["sym"]];done=False
        if p["side"]>0:
            if bid<=p["sl"]: close_pos(S,p,bid,now,"SL");done=True
            elif bid>=p["tp"]: close_pos(S,p,p["tp"],now,"TP");done=True
        else:
            if ask>=p["sl"]: close_pos(S,p,ask,now,"SL");done=True
            elif ask<=p["tp"]: close_pos(S,p,p["tp"],now,"TP");done=True
        if not done and now-p["t0"]>=p["hold"]:
            close_pos(S,p,bid if p["side"]>0 else ask,now,"TIME");done=True
        if not done: keep.append(p)
    S["open"]=keep
    fb=int(now//28800)
    if fb>S["fund_done"]:
        if S["fund_done"]>0:
            for p in S["open"]:
                r=fund.get(p["sym"],0.0);p["fund"]+=-p["side"]*r*NOT
        S["fund_done"]=fb
def has(S,strat,sym): return any(p["strat"]==strat and p["sym"]==sym and p["tag"]=="takip" for p in S["open"])
def cool(S,strat,sym,now,sec): return now-S["last"].get(strat+sym,0)<sec
def sig_open(S,strat,sym,side,A,sl,tp,hold,book,now):
    if has(S,strat,sym) or cool(S,strat,sym,now,4*3600): return
    S["last"][strat+sym]=now
    open_pos(S,strat,sym,side,A,sl,tp,hold,book,now,"takip")
    open_pos(S,strat,sym,-side,A,sl,tp,hold,book,now,"ters")
def hourly(S,book,fund,now,getkl):
    h=int(now//3600)%24
    for sym in SYMS:
        if sym not in book: continue
        K1=getkl(sym,"1h")
        if K1 and len(K1)>40:
            A=atr(K1);r=rsi(K1)
            if A:
                if r<25: sig_open(S,"S2_geri_donus",sym,1,A,1.5,1.5,24*3600,book,now)
                elif r>75: sig_open(S,"S2_geri_donus",sym,-1,A,1.5,1.5,24*3600,book,now)
                f=fund.get(sym,0.0)
                if f>0.0005: sig_open(S,"S3_funding",sym,-1,A,2.0,1.5,24*3600,book,now)
                elif f<-0.0005: sig_open(S,"S3_funding",sym,1,A,2.0,1.5,24*3600,book,now)
        if h%4==0:
            K4=getkl(sym,"4h")
            if K4 and len(K4)>30:
                A=atr(K4);hi=max(k[2] for k in K4[-21:-1]);lo=min(k[3] for k in K4[-21:-1]);c=K4[-1][4]
                if A:
                    if c>hi: sig_open(S,"S1_trend",sym,1,A,2.0,3.0,7*86400,book,now)
                    elif c<lo: sig_open(S,"S1_trend",sym,-1,A,2.0,3.0,7*86400,book,now)
def live_books():
    d=get("/fapi/v1/ticker/bookTicker")
    if not d: return None
    return {x["symbol"]:(float(x["bidPrice"]),float(x["askPrice"])) for x in d if x["symbol"] in SYMS}
def live_fund():
    d=get("/fapi/v1/premiumIndex")
    if not d: return {}
    return {x["symbol"]:float(x["lastFundingRate"]) for x in d if x["symbol"] in SYMS}
def run():
    global _S
    S=load();_S=S;last_h=-1;fund={};lf=0;ls=time.time();tgq("🤖 paper bot 1 basladi (emir gondermez)");tgflush()
    print("paper bot basladi. Emir GONDERMEZ. state:",ST,flush=True)
    while True:
        now=time.time();book=live_books()
        if book:
            if now-lf>300: fund=live_fund() or fund;lf=now
            tick(S,book,fund,now)
            hb=int(now//3600)
            if hb!=last_h and now%3600>=10:
                last_h=hb;hourly(S,book,fund,now,lambda s,iv:kl(s,iv,120 if iv=="1h" else 60));print(time.strftime("%m-%d %H:%M",time.gmtime(now)),"saatlik tarama, acik:",len(S["open"]),flush=True)
            save(S)
            if now-ls>=600: ls=now;tgsummary("PAPER BOT 1")
            tgflush()
        time.sleep(30)
def rapor():
    if not os.path.exists(LG): print("henuz kapanan islem yok");return
    R=[json.loads(x) for x in open(LG)]
    t0=min(r["t0"] for r in R);t1=max(r["t1"] for r in R);gun=max(1,(t1-t0)/86400)
    print("KAPANAN ISLEM:",len(R),"| sure: %.1f gun"%gun)
    for st in sorted(set(r["strat"] for r in R)):
        for tag in("takip","ters"):
            x=[r for r in R if r["strat"]==st and r["tag"]==tag]
            if not x: continue
            net=sum(r["net"] for r in x);w=sum(r["net"]>0 for r in x)
            print("%-14s %-5s n%-4d net %+7.2f ort %+6.3f kazanma %%%2.0f  (komisyon %.2f funding %+.2f) TP%d SL%d ZAMAN%d"%(st,tag,len(x),net,net/len(x),100*w/len(x),sum(r["fee"] for r in x),sum(r["fund"] for r in x),sum(r["why"]=="TP" for r in x),sum(r["why"]=="SL" for r in x),sum(r["why"]=="TIME" for r in x)))
    print("COIN BAZLI (takip):")
    for s in SYMS:
        x=[r for r in R if r["sym"]==s and r["tag"]=="takip"]
        if x: print("  %-9s n%-3d net %+7.2f"%(s,len(x),sum(r["net"] for r in x)))
def synth():
    import math
    rnd=random.Random(3);T0=1.7e9;P={s:100.0 for s in SYMS};H={s:[] for s in SYMS};S={"open":[],"last":{},"fund_done":0}
    for step in range(24*60):
        now=T0+step*3600
        for s in SYMS:
            P[s]*=1+rnd.gauss(0,0.01);H[s].append([int(now*1000),P[s],P[s]*1.004,P[s]*0.996,P[s]*(1+rnd.gauss(0,0.003))])
        for sub in range(2):
            n2=now+sub*1800
            book={s:(P[s]*0.9998,P[s]*1.0002) for s in SYMS};fund={s:rnd.gauss(0,0.0004) for s in SYMS}
            tick(S,book,fund,n2)
        def g(s,iv):
            if iv=="1h": return H[s][-120:]
            return [[0,h[1],h[2],h[3],h[4]] for h in H[s][::4]][-60:]
        hourly(S,book,fund,now+10,g)
    print("sentetik bitti, acik:",len(S["open"]))
if __name__=="__main__":
    a=sys.argv[1] if len(sys.argv)>1 else "run"
    {"run":run,"rapor":rapor,"synth":synth}[a]()
PYEOF
pkill -f "brt_paper.py run" 2>/dev/null; sleep 1; nohup python3 -u brt_paper.py run > log.txt 2>&1 & sleep 2; echo "yeniden basladi (emir GONDERMEZ, durum dosyasi korunur)"
echo "log: tail -3 /root/paper_bot/log.txt"
