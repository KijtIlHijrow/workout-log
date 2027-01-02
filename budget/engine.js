/* Budget: all the sums, with no page and no network, so test-budget.py can check them.
   doc   what Keith sets: {start, pay, payDay, saving, living, invest, loan:{monthly,left}, saved, fundsBase, plans:[], lastPay}
   plan  {id, name, kind:"dated"|"full"|"goal", amount, due, filled, from, to, done}
         dated = needed by a day; full = filled from what is left, buy when full; goal = long term, counts the locked savings
   bill  {id, key, name, amount, every:"7d"|"14d"|"1m"|"3m"|"6m"|"12m", next, since, then:{from, amount}, off}
         typed or confirmed by Keith; the app finds the others itself (findBills). A bill is paid out of `living`.
   tx    {ref, date, dir, amount, party, info, cat, cat_user}, and after learn(): key (the shop) and learned (category)
   Money is real: what is in the accounts, minus what is locked, is what can be spent. */
(function(root){
  var DAY=864e5;
  var NOT_SPEND={pay:1,loan:1,invest:1,move:1,back:1};
  function ms(iso){return Date.parse(iso+"T00:00:00Z")}
  function iso(t){return new Date(t).toISOString().slice(0,10)}
  function days(a,b){return Math.round((ms(b)-ms(a))/DAY)}
  function r2(n){return Math.round(n*100)/100+0}
  function num(n){return Number(n)||0}

  /* Payday of a month: the set day, moved back to Friday at a weekend. */
  function paydayIn(y,m,day){
    var last=new Date(Date.UTC(y,m+1,0)).getUTCDate(),t=Date.UTC(y,m,Math.min(day,last)),w=new Date(t).getUTCDay();
    return iso(t-(w===6?1:w===0?2:0)*DAY);
  }
  /* The payday after a pay that came on `from`: always in the next month, as pay can come some days early. */
  function nextPayday(from,day){var d=new Date(ms(from));return paydayIn(d.getUTCFullYear(),d.getUTCMonth()+1,day)}

  function category(tx,doc){
    if(tx.cat_user)return tx.cat_user;
    var cat=tx.learned||tx.cat;
    if(tx.dir==="out"&&!NOT_SPEND[cat]&&cat!=="Subscriptions"&&cat!=="Bills"){
      var trip=doc.plans.find(function(p){return !p.done&&p.from&&p.to&&tx.date>=p.from&&tx.date<=p.to});
      if(trip)return "plan:"+trip.id;
    }
    return cat;
  }

  /* ---- learning: everything here is worked out again from the payments, so each new one teaches it ---- */
  /* One name for a shop, whatever order number the bank adds. "Wolt" (the plan) and "Wolt*..." (an order) stay apart. */
  function shopKey(tx){
    var s=String(tx.party||tx.info||"").toLowerCase(),m=/^(?:paypal|sumup|zettle|sq|stripe)[ _]*\*\s*(.*)$/.exec(s),star=false;
    if(m)s=m[1].replace(/\*.*$/,"");else if(s.indexOf("*")>0){star=true;s=s.replace(/\*.*$/,"")}
    s=s.split(/\s+/).map(function(w){return w.replace(/\d{3,}.*$/,"")}).filter(function(w){return w&&!/^\d+$/.test(w)&&!/^(?=.*\d)(?=.*[a-z])[a-z\d]{5,}$/.test(w)}).join(" ").replace(/[\s._,-]+$/,"");
    return s?s+(star?"*":""):"";
  }
  /* A correction counts for the shop's later payments when it covers at least half of them. Pots are never learned: a trip ends. */
  function learn(txs){
    var shops={};
    txs.forEach(function(t){t.key=shopKey(t);if(!t.key)return;var k=t.dir+t.key,s=shops[k]=shops[k]||{n:0,cats:{}};s.n++;if(t.cat_user)s.cats[t.cat_user]=(s.cats[t.cat_user]||0)+1});
    Object.keys(shops).forEach(function(k){var s=shops[k];Object.keys(s.cats).forEach(function(c){if(c.indexOf("plan:")&&s.cats[c]*2>=s.n&&s.cats[c]>=(s.cats[s.best]||0))s.best=c})});
    txs.forEach(function(t){var s=shops[t.dir+t.key];if(s&&s.best)t.learned=s.best;else delete t.learned});
    return txs;
  }
  function step(date,every,k){
    var n=parseInt(every,10)*(k||1);if(/d$/.test(every))return iso(ms(date)+n*DAY);
    var d=new Date(ms(date)),y=d.getUTCFullYear(),m=d.getUTCMonth()+n;
    return iso(Date.UTC(y,m,Math.min(d.getUTCDate(),new Date(Date.UTC(y,m+1,0)).getUTCDate())));
  }
  function every(b){return /d$/.test(b.every)?parseInt(b.every,10)/30.44:parseInt(b.every,10)}   /* in months */
  function near(a,b,part){return Math.abs(a-b)<=Math.max(a,b)*part}
  function median(a){var s=a.slice().sort(function(x,y){return x-y}),h=s.length>>1;return s.length%2?s[h]:(s[h-1]+s[h])/2}
  var PERIODS=[["7d",5,9,7],["14d",12,16,14],["1m",26,35,30.4],["3m",84,98,91.3],["6m",175,190,182.6],["12m",355,376,365.2]];
  function rhythm(rows){
    if(rows.length<2)return null;
    var gaps=rows.slice(1).map(function(t,i){return days(rows[i].date,t.date)}),mid=median(gaps);
    var p=PERIODS.find(function(x){return mid>=x[1]&&mid<=x[2]});if(!p)return null;
    /* A skipped one (two periods) still fits the rhythm. */
    var fit=gaps.filter(function(g){return g>=p[1]&&g<=p[2]||g>=p[1]*2&&g<=p[2]*2}).length/gaps.length;
    return fit>=.75?p:null;
  }
  var HABIT={"Food out":1,Groceries:1,Shopping:1,Travel:1,"Going out":1};   /* often, but never a bill */
  /* Payments that come back at a steady pace for about the same amount. Two are enough for a subscription or a yearly bill, else three. */
  function findBills(txs,doc){
    var shops={},out=[];
    txs.forEach(function(t){var c=category(t,doc);if(t.dir==="out"&&num(t.amount)>0&&t.key&&!NOT_SPEND[c]&&!HABIT[c]&&c.indexOf("plan:"))(shops[t.key]=shops[t.key]||[]).push(t)});
    Object.keys(shops).forEach(function(key){
      var rows=shops[key].sort(function(a,b){return a.date<b.date?-1:a.date>b.date?1:0});
      function tryRows(r,spread){
        var p=rhythm(r),last=r[r.length-1];if(!p)return false;
        var amounts=r.map(function(t){return num(t.amount)}),mid=median(amounts),sub=/^(Subscriptions|Bills)$/.test(category(r[r.length-1],doc));
        if(r.length<(p[3]>300||sub&&p[3]>20?2:p[3]<20||p[3]>60&&category(last,doc)==="People"?4:3)||amounts.some(function(a){return !near(a,mid,spread)}))return false;
        out.push({id:key+(out.some(function(b){return b.key===key})?":"+Math.round(last.amount):""),key:key,name:String(last.party||last.info).replace(/^(paypal|sumup|zettle|sq|stripe)[ _]*\*\s*/i,"").replace(/\*.*$/,"").trim(),amount:num(last.amount),
          before:num(r[r.length-2].amount),every:p[0],last:last.date,next:step(last.date,p[0]),count:r.length,refs:r.map(function(t){return t.ref}),found:true});
        return true;
      }
      if(tryRows(rows,.35))return;
      var groups=[];
      rows.forEach(function(t){var g=groups.find(function(x){return near(num(x[x.length-1].amount),num(t.amount),/^(Subscriptions|Bills)$/.test(category(t,doc))?.05:.005)});if(g)g.push(t);else groups.push([t])});
      /* A plan that was stopped and taken again: its last payments count. */
      groups.forEach(function(g){tryRows(g,.1)||/^(Subscriptions|Bills)$/.test(category(g[g.length-1],doc))&&g.length>3&&tryRows(g.slice(-3),.1)});
    });
    return out;
  }
  function priceAt(b,date){return b.then&&date>=b.then.from?b.then.amount:b.amount}
  /* All bills: Keith's own first, then the found ones he did not switch off. Each says when it is next due and what it must hold now. */
  function bills(doc,txs,today,pays,next){
    var own=(doc.bills||[]),found=findBills(txs,doc),out=[];
    own.forEach(function(o){
      if(o.off)return;
      var f=found.find(function(x){return x.id===o.id});
      if(f&&!o.next){out.push(Object.assign({},f,{name:o.name||f.name,mine:true}));return}
      if(!o.next)return;
      var b=Object.assign({},o,{refs:[],count:0,mine:true,last:null,since:o.since||doc.start});
      txs.filter(function(t){return t.dir==="out"&&t.date>b.since&&num(t.amount)>0}).sort(function(x,y){return x.date<y.date?-1:1}).forEach(function(t){
        var want=priceAt(b,t.date),early=every(b)<2?12:45;
        if(days(t.date,b.next)>early)return;
        if(b.key?t.key!==b.key||!near(num(t.amount),want,.6):!near(num(t.amount),want,.06)||Math.abs(days(t.date,b.next))>21)return;
        b.before=want;b.amount=num(t.amount);if(b.then&&t.date>=b.then.from)delete b.then;b.last=b.since=t.date;b.refs.push(t.ref);b.count++;
        b.next=step(t.date,b.every);
      });
      out.push(b);
    });
    found.forEach(function(f){
      if(own.some(function(o){return o.id===f.id||o.key&&o.key===f.key&&o.next&&!o.off&&near(o.amount,f.amount,.4)}))return;
      out.push(f);
    });
    out.forEach(function(b){
      var len=every(b)*30.44,late=days(b.next,today);
      b.monthly=r2(priceAt(b,b.next)/every(b));b.up=b.before&&b.amount>b.before*1.05?r2(b.amount-b.before):0;
      b.late=late>3?late:0;b.stopped=late>Math.max(10,len*.35);b.long=every(b)>=2;b.hold=0;
      if(b.stopped&&b.long&&!b.found)b.stopped=false;          /* a typed yearly bill stays until he says so */
      if(b.stopped)return;
      if(!b.long){for(var d=b.next;d<next;d=step(d,b.every))b.hold+=priceAt(b,d)}
      else{
        var since=b.last||b.since||today,got=pays.filter(function(p){return p.date>since}).length,left=0;
        for(var q=next;q<=b.next&&left<600;q=nextPayday(q,doc.payDay))left++;
        b.hold=priceAt(b,b.next)*(left?got/(got+left):1);
      }
      b.hold=r2(b.hold);
    });
    /* One that stopped is shown for two months, then it goes. */
    return out.filter(function(b){return !(b.found&&b.stopped&&days(b.last,today)>60)}).sort(function(a,b){return a.next<b.next?-1:a.next>b.next?1:0});
  }
  /* What a month really costs, learned from whole pay months (12 at most), without bills and pots.
     Everyday = the middle month of the small payments. Big = the average of trips and single big buys: they differ each month, but they always come.
     Money friends gave back lowers the kind it belongs to. */
  var BIG=150;
  function usual(doc,txs,list,pays){
    var skip={},small=[],big=0;list.forEach(function(b){b.refs.forEach(function(r){skip[r]=1})});
    var typed=(doc.bills||[]).filter(function(o){return o.next&&!o.off});
    function isBill(t){return skip[t.ref]||t.dir==="out"&&typed.some(function(o){return o.key?t.key===o.key&&near(num(t.amount),o.amount,.6):near(num(t.amount),o.amount,.06)})}
    var last=pays.slice(-13),n=0;
    for(var i=0;i<last.length-1;i++){
      var a=last[i].date,z=last[i+1].date,sum=0;if(days(a,z)<20)continue;
      txs.forEach(function(t){
        if(t.date<a||t.date>=z)return;
        var c=category(t,doc);if(NOT_SPEND[c]&&c!=="back"||c.indexOf("plan:")===0||isBill(t))return;
        if(num(t.amount)>BIG||c==="Travel")big-=signed(t);else sum-=signed(t);
      });
      n+=days(a,z)/30.44;small.push(sum/days(a,z)*30.44);
    }
    if(!small.length)return null;
    return {month:r2(median(small)),big:r2(Math.max(0,big)/n),months:small.length,pay:r2(last.slice(1).reduce(function(s,p){return s+num(p.amount)},0)/(last.length-1))};
  }
  function signed(tx){return tx.dir==="in"?num(tx.amount):-num(tx.amount)}
  function fundsMoves(txs){return txs.reduce(function(s,t){return t.cat==="move"?s-signed(t):s},0)}

  /* Share `avail` out in this order: what must be paid, the saving, dated plans, daily life, then the "when full" plans. */
  function allocate(avail,o){
    var left=avail,out={dues:0,saving:0,living:0,adds:{},short:0};
    function take(want){var got=Math.min(Math.max(left,0),Math.max(want,0));left-=got;out.short+=Math.max(want,0)-got;return r2(got)}
    out.dues=take(o.dues);out.saving=take(o.saving);
    o.plans.filter(function(p){return p.kind==="dated"}).sort(function(a,b){return a.due<b.due?-1:1}).forEach(function(p){
      var n=1,d=nextPayday(o.date,o.payDay);
      while(d<p.due&&n<600){n++;d=nextPayday(d,o.payDay)}
      out.adds[p.id]=take((p.amount-p.filled)/n);
    });
    out.living=take(o.living);out.over=r2(Math.max(left,0));
    o.plans.filter(function(p){return p.kind==="full"}).forEach(function(p){
      var got=Math.min(Math.max(left,0),Math.max(p.amount-p.filled,0));left-=got;out.adds[p.id]=r2(got);
    });
    out.left=r2(Math.max(left,0));out.short=r2(out.short);
    return out;
  }

  function view(doc,feed,txs,today){
    var pays=txs.filter(function(t){return category(t,doc)==="pay"}).sort(function(a,b){return a.date<b.date?-1:1});
    var last=pays[pays.length-1]||null,from=last?last.date:doc.start,next=nextPayday(from,doc.payDay);
    var main=r2(num(feed.base)+txs.reduce(function(s,t){return s+signed(t)},0)),funds=r2(num(doc.fundsBase)+fundsMoves(txs));
    var spentOn={},groups={},loanPaid=0,loanCycle=0,investCycle=0,spent=0;
    txs.forEach(function(t){
      var c=category(t,doc),a=-signed(t),now=t.date>=from;
      if(c.indexOf("plan:")===0){if(t.date>=doc.start)spentOn[c.slice(5)]=(spentOn[c.slice(5)]||0)+a;return}
      if(c==="loan"){if(t.date>doc.start)loanPaid+=a;if(now)loanCycle+=a;return}
      if(c==="invest"){if(now)investCycle+=a;return}
      if(c==="pay"||c==="move")return;
      if(now){groups[c]=(groups[c]||0)+a;spent+=a}
    });
    var loanLeft=Math.max(0,doc.loan.left-loanPaid);
    var loanDue=Math.max(0,Math.min(doc.loan.monthly,loanLeft+loanCycle)-loanCycle),investDue=Math.max(0,doc.invest-investCycle);
    var pots=doc.plans.filter(function(p){return !p.done}).map(function(p){
      var s=r2(spentOn[p.id]||0);
      return Object.assign({},p,{spent:s,pot:r2(p.kind==="goal"?doc.saved:Math.max(0,p.filled-s))});
    });
    var planned=r2(pots.reduce(function(s,p){return p.kind==="goal"?s:s+p.pot},0));
    var list=bills(doc,txs,today,pays,next),held=r2(list.reduce(function(s,b){return s+b.hold},0)),norm=usual(doc,txs,list,pays);
    var cash=r2(main+funds),free=r2(cash-doc.saved-planned-loanDue-investDue-held),n=Math.max(1,days(today,next));
    return {bills:list,billsHeld:held,billsMonth:r2(list.reduce(function(s,b){return b.stopped?s:s+b.monthly},0)),usual:norm,main:main,funds:funds,cash:cash,saved:doc.saved,planned:planned,loanDue:r2(loanDue),loanMonthly:loanLeft>0?doc.loan.monthly:0,investDue:r2(investDue),loanLeft:r2(loanLeft),
      free:free,daily:Math.floor(Math.max(0,free)/n),daysLeft:n,cycleFrom:from,nextPay:next,late:today>next,pots:pots,groups:groups,spent:r2(spent),lastPay:last};
  }

  function addFill(doc,adds){doc.plans.forEach(function(p){if(adds[p.id])p.filled=r2(p.filled+adds[p.id])})}
  function openPlans(v){return v.pots.filter(function(p){return p.kind!=="goal"})}

  /* A new pay arrived: lock the saving and fill the pots, once for each pay. Returns null when there is nothing to do. */
  function payday(doc,feed,txs,today){
    var v=view(doc,feed,txs,today);
    if(!v.lastPay||v.lastPay.date<=doc.start||v.lastPay.ref===doc.lastPay)return null;
    var d=JSON.parse(JSON.stringify(doc)),since=(txs.find(function(t){return t.ref===doc.lastPay})||{date:doc.start}).date;
    var count=txs.filter(function(t){return category(t,doc)==="pay"&&t.date>since}).length||1;
    /* Money put by for long bills in earlier months is not new money. This month's part comes out of daily life. */
    var pays=txs.filter(function(t){return category(t,doc)==="pay"}).sort(function(x,y){return x.date<y.date?-1:1}),early=pays.filter(function(p){return p.date<=since}),first=(pays.find(function(p){return p.date>since})||v.lastPay).date;
    var kept=r2(bills(doc,txs,today,early,first).reduce(function(s,b){return b.long?s+(b.next<first?0:b.hold):s},0));
    var a=allocate(r2(v.cash-v.saved-v.planned-kept),{date:v.cycleFrom,payDay:doc.payDay,dues:v.loanDue+v.investDue,saving:doc.saving*count,living:Math.max(doc.living,r2(v.billsHeld-kept)),plans:openPlans(v)});
    d.saved=r2(d.saved+a.saving);addFill(d,a.adds);d.lastPay=v.lastPay.ref;d.split={date:v.lastPay.date,pay:num(v.lastPay.amount),saving:a.saving,short:a.short,adds:a.adds};
    return d;
  }
  /* Plans needed before the next payday are filled from what is free now: later money comes too late for them. */
  function fillUrgent(doc,feed,txs,today){
    var d=JSON.parse(JSON.stringify(doc)),v=view(d,feed,txs,today),left=v.free,adds={};
    openPlans(v).filter(function(p){return p.kind==="dated"&&p.due<=v.nextPay}).sort(function(a,b){return a.due<b.due?-1:1}).forEach(function(p){
      var got=r2(Math.min(Math.max(left,0),Math.max(0,p.amount-p.filled)));left-=got;adds[p.id]=got;
    });
    addFill(d,adds);return d;
  }

  /* The next paydays, if each month goes as set. Money still free today is taken as spent by payday. */
  function forecast(doc,v,count){
    var plans=openPlans(v).map(function(p){return Object.assign({},p)}),d=v.nextPay,loan=v.loanLeft,carry=Math.min(0,v.free),out=[],ready={};
    plans.forEach(function(p){if(p.filled>=p.amount)ready[p.id]="now"});
    var long=v.bills.filter(function(b){return b.long&&!b.stopped}).map(function(b){return {b:b,next:b.next,left:priceAt(b,b.next)-b.hold}});
    for(var i=0;i<count;i++){
      var end=nextPayday(d,doc.payDay),need=0,pay_=[];
      v.bills.forEach(function(b){if(!b.long&&!b.stopped)for(var x=b.next;x<end;x=step(x,b.every))if(x>=d)need+=priceAt(b,x)});
      long.forEach(function(l){
        while(l.next<d){l.next=step(l.next,l.b.every);l.left=priceAt(l.b,l.next)}
        var n=0;for(var q=d;q<=l.next&&n<600;q=nextPayday(q,doc.payDay))n++;
        var part=l.left/Math.max(1,n);need+=part;l.left-=part;
        if(l.next<end)pay_.push({name:l.b.name,amount:priceAt(l.b,l.next),due:l.next});
      });
      need=r2(need);
      var pay=Math.min(doc.loan.monthly,loan),dues=pay+doc.invest;loan-=pay;
      var a=allocate(r2(doc.pay+carry),{date:d,payDay:doc.payDay,dues:dues,saving:doc.saving,living:Math.max(doc.living,need),plans:plans});carry=0;
      plans.forEach(function(p){p.filled=r2(p.filled+(a.adds[p.id]||0));if(!ready[p.id]&&p.filled>=p.amount-.01)ready[p.id]=d});
      var due=plans.filter(function(p){return p.kind==="dated"&&p.due>=d&&p.due<end});
      out.push({date:d,left:a.short?-a.short:a.over,loan:pay,bills:need,due:due.map(function(p){return {name:p.name,amount:p.amount,due:p.due}}).concat(pay_)});
      plans=plans.filter(function(p){return due.indexOf(p)<0&&!(p.kind==="dated"&&p.due<d)});
      d=end;
    }
    return {months:out,ready:ready,loanEnds:doc.loan.monthly>0&&v.loanLeft>0?function(){var x=v.nextPay,k=Math.ceil(v.loanLeft/doc.loan.monthly);if(v.loanDue>0&&--k<1)return v.cycleFrom;while(--k>0)x=nextPayday(x,doc.payDay);return x}():null};
  }

  var api={learn:learn,shopKey:shopKey,bills:bills,step:step,every:every,category:category,view:view,allocate:allocate,payday:payday,fillUrgent:fillUrgent,forecast:forecast,nextPayday:nextPayday,fundsMoves:fundsMoves,NOT_SPEND:NOT_SPEND,r2:r2};
  if(typeof module!=="undefined")module.exports=api;else root.Budget=api;
})(this);
