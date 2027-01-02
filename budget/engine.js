/* Budget: all the sums, with no page and no network, so test-budget.py can check them.
   doc   what Keith sets: {start, pay, payDay, saving, living, invest, loan:{monthly,left}, saved, fundsBase, plans:[], lastPay}
   plan  {id, name, kind:"dated"|"full"|"goal", amount, due, filled, from, to, done}
         dated = needed by a day; full = filled from what is left, buy when full; goal = long term, counts the locked savings
   tx    {ref, date, dir, amount, party, info, cat, cat_user}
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
    if(tx.dir==="out"&&!NOT_SPEND[tx.cat]&&tx.cat!=="Subscriptions"){
      var trip=doc.plans.find(function(p){return !p.done&&p.from&&p.to&&tx.date>=p.from&&tx.date<=p.to});
      if(trip)return "plan:"+trip.id;
    }
    return tx.cat;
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
    var cash=r2(main+funds),free=r2(cash-doc.saved-planned-loanDue-investDue),n=Math.max(1,days(today,next));
    return {main:main,funds:funds,cash:cash,saved:doc.saved,planned:planned,loanDue:r2(loanDue),investDue:r2(investDue),loanLeft:r2(loanLeft),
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
    var a=allocate(r2(v.cash-v.saved-v.planned),{date:v.cycleFrom,payDay:doc.payDay,dues:v.loanDue+v.investDue,saving:doc.saving*count,living:doc.living,plans:openPlans(v)});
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
    for(var i=0;i<count;i++){
      var end=nextPayday(d,doc.payDay),pay=Math.min(doc.loan.monthly,loan),dues=pay+doc.invest;loan-=pay;
      var a=allocate(r2(doc.pay+carry),{date:d,payDay:doc.payDay,dues:dues,saving:doc.saving,living:doc.living,plans:plans});carry=0;
      plans.forEach(function(p){p.filled=r2(p.filled+(a.adds[p.id]||0));if(!ready[p.id]&&p.filled>=p.amount-.01)ready[p.id]=d});
      var due=plans.filter(function(p){return p.kind==="dated"&&p.due>=d&&p.due<end});
      out.push({date:d,left:a.short?-a.short:a.over,loan:pay,due:due.map(function(p){return {name:p.name,amount:p.amount,due:p.due}})});
      plans=plans.filter(function(p){return due.indexOf(p)<0&&!(p.kind==="dated"&&p.due<d)});
      d=end;
    }
    return {months:out,ready:ready,loanEnds:doc.loan.monthly>0&&v.loanLeft>0?function(){var x=v.nextPay,k=Math.ceil(v.loanLeft/doc.loan.monthly);if(v.loanDue>0&&--k<1)return v.cycleFrom;while(--k>0)x=nextPayday(x,doc.payDay);return x}():null};
  }

  var api={category:category,view:view,allocate:allocate,payday:payday,fillUrgent:fillUrgent,forecast:forecast,nextPayday:nextPayday,fundsMoves:fundsMoves,NOT_SPEND:NOT_SPEND,r2:r2};
  if(typeof module!=="undefined")module.exports=api;else root.Budget=api;
})(this);
