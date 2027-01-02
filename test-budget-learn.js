/* Test what Budget learns from payments (budget/engine.js), with made-up shops. Usage: node test-budget-learn.js. Exits 1 if a check fails. */
const B=require("./budget/engine.js");let bad=0,n=0;
function check(name,got,want){const ok=JSON.stringify(got)===JSON.stringify(want);if(!ok)bad++;console.log(ok?"PASS":"FAIL",name,ok?"":`got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`)}
const tx=(date,amount,cat,party,k)=>Object.assign({ref:"r"+n++,date,dir:amount>0?"in":"out",amount:Math.abs(amount),party,info:"",cat,cat_user:null},k);
const DOC={start:"2026-01-01",pay:2000,payDay:24,saving:200,living:900,invest:0,loan:{monthly:0,left:0},saved:0,fundsBase:0,lastPay:null,plans:[]},FEED={base:5000};
const PAYS=()=>["2026-01-23","2026-02-24","2026-03-24"].map(d=>tx(d,2000,"pay","Work"));
const view=(txs,doc,day)=>B.view(Object.assign({},DOC,doc),FEED,B.learn(txs),day||"2026-03-30");
const bill=(v,id)=>v.bills.find(b=>b.id===id);

check("a shop keeps one name whatever the order number",["Bolt.eud2610141553","Paypal *tunes*P4b05d345","Clouds Rr7kcf","Shop*9981*Town","Shop"].map(p=>B.shopKey({party:p})),["bolt.eud","tunes","clouds","shop*","shop"]);

/* ---- finding bills ---- */
let v=view([...PAYS(),tx("2026-01-31",-10,"Subscriptions","Tunes"),tx("2026-02-28",-10,"Subscriptions","Tunes")]);
check("a subscription is found after two payments",[bill(v,"tunes").every,bill(v,"tunes").amount,bill(v,"tunes").next],["1m",10,"2026-03-28"]);
v=view([...PAYS(),tx("2026-02-10",-45,"Other","Club"),tx("2026-03-10",-45,"Other","Club")]);check("another shop needs three",v.bills.length,0);
v=view([...PAYS(),tx("2026-01-10",-45,"Other","Club"),tx("2026-02-10",-45,"Other","Club"),tx("2026-03-10",-45,"Other","Club")]);check("and is then found",bill(v,"club").next,"2026-04-10");
v=view([...PAYS(),..."02 09 16 23 30".split(" ").map(d=>tx("2026-03-"+d,-15,"Food out","Cafe"))]);check("lunch each week is not a bill",v.bills.length,0);
v=view([...PAYS(),..."02-20 02-27 03-06 03-20 03-27".split(" ").map(d=>tx("2026-"+d,-20,"People","Trainer"))]);
check("a weekly bill with one week missed: each week until payday is held",[bill(v,"trainer").every,bill(v,"trainer").hold],["7d",60]);
v=view([...PAYS(),tx("2026-01-05",-10,"Subscriptions","Tunes"),tx("2026-02-05",-10,"Subscriptions","Tunes"),tx("2026-03-05",-12,"Subscriptions","Tunes")]);
check("a price rise is seen, and the new price is used",[bill(v,"tunes").up,bill(v,"tunes").hold],[2,12]);
v=view([...PAYS(),tx("2026-01-05",-10,"Subscriptions","Tunes"),tx("2026-02-05",-10,"Subscriptions","Tunes")]);check("one that did not come for a while holds nothing",[bill(v,"tunes").stopped,v.billsHeld],[true,0]);
v=view([...PAYS(),tx("2026-01-05",-1.99,"Subscriptions","Store"),tx("2026-01-20",-9.99,"Subscriptions","Store"),tx("2026-02-05",-1.99,"Subscriptions","Store"),tx("2026-02-20",-9.99,"Subscriptions","Store"),tx("2026-03-05",-1.99,"Subscriptions","Store"),tx("2026-03-20",-9.99,"Subscriptions","Store")]);
check("two subscriptions at one shop are two bills",v.bills.map(b=>b.amount).sort(),[1.99,9.99]);

/* ---- bills Keith typed ---- */
const GYM={id:"g",key:"gym",name:"Gym",amount:240,every:"3m",next:"2026-06-10",since:"2026-03-01"};
v=view(PAYS(),{bills:[GYM]});check("a big bill is built up pay by pay (1 of 3 pays so far)",[bill(v,"g").hold,bill(v,"g").monthly],[80,80]);
v=view([...PAYS(),tx("2026-06-08",-3,"Other","Gym"),tx("2026-06-12",-250,"Other","Gym")],{bills:[GYM]},"2026-06-13");check("paying it moves it on and learns the price; a drink there does not",[bill(v,"g").next,bill(v,"g").amount,bill(v,"g").count],["2026-09-12",250,1]);
v=view([...PAYS(),tx("2026-06-14",-240,"Other","Pay link")],{bills:[Object.assign({},GYM,{key:undefined,every:"12m"})]},"2026-06-15");check("a bill paid under another name is known by its amount and date",bill(v,"g").next,"2027-06-14");
v=view(PAYS(),{bills:[Object.assign({},GYM,{next:"2026-04-02"})]});check("due before the next pay: all of it is held",bill(v,"g").hold,240);
const PHONE={id:"p",name:"Phone",amount:5,every:"1m",next:"2026-04-05",since:"2026-03-05",then:{from:"2026-05-01",amount:15}};
check("a price that is known to change",[bill(view(PAYS(),{bills:[PHONE]}),"p").hold,B.forecast(Object.assign({},DOC,{bills:[PHONE]}),view(PAYS(),{bills:[PHONE]}),3).months.map(m=>m.bills)],[5,[15,15,15]]);
v=view([...PAYS(),tx("2026-01-31",-10,"Subscriptions","Tunes"),tx("2026-02-28",-10,"Subscriptions","Tunes")],{bills:[{id:"tunes",off:true}]});check("a removed bill does not come back",v.bills.length,0);

/* ---- the money ---- */
const base=view(PAYS()),held=view(PAYS(),{bills:[GYM]});check("held money is not free to spend",Math.round((base.free-held.free)*100)/100,80);
const d1=Object.assign({},DOC,{bills:[GYM],lastPay:null,start:"2026-03-23",plans:[{id:"s",name:"Sofa",kind:"full",amount:99999,filled:0}]}),t1=B.learn(PAYS());
const after=B.payday(d1,FEED,t1,"2026-03-24"),va=B.view(after,FEED,t1,"2026-03-24");check("payday: bills come out of daily life, so 900 minus 80 is free",[va.free,va.billsHeld],[820,80]);
const t2=B.learn([...t1,tx("2026-04-24",2000,"pay","Work")]),b2=B.payday(after,FEED,t2,"2026-04-24"),vb=B.view(b2,FEED,t2,"2026-04-24");
check("next payday: what was put by stays put by, and never fills a pot",[vb.billsHeld,Math.round(vb.free*100)/100,Math.round((vb.cash-vb.saved-vb.planned-vb.billsHeld-vb.free)*100)/100],[160,820,0]);
check("forecast: the bill is listed when it is due",B.forecast(after,va,4).months.flatMap(m=>m.due).map(x=>[x.name,x.due]),[["Gym","2026-06-10"]]);

/* ---- usual spending and categories ---- */
v=view([...PAYS(),tx("2026-02-01",-300,"Shopping","TV"),tx("2026-02-02",-110,"Food out","Cafe"),tx("2026-02-03",50,"back","Friend"),tx("2026-02-04",-40,"Travel","Hotel"),tx("2026-03-01",-56,"Food out","Cafe")]);
check("usual month: everyday without trips and big buys, money back lowers it",[v.usual.month,v.usual.months],[Math.round((60/32+56/28)/2*30.44*100)/100,2]);
check("trips and big buys are an average of their own",[v.usual.big,v.usual.pay],[Math.round(340/(60/30.44)*100)/100,2000]);
v=view([...PAYS(),tx("2026-02-01",-300,"Shopping","TV"),tx("2026-02-02",-1000,"Other","Insurer")],{bills:[{id:"i",name:"Insurance",amount:1010,every:"12m",next:"2027-02-02",since:"2026-03-01"}]});
check("last year's payment of a bill is not counted twice",v.usual.big,Math.round(300/(60/30.44)*100)/100);
v=view([...PAYS(),..."2025-05-10 2025-06-29 2025-07-11 2026-01-20 2026-02-20 2026-03-20".split(" ").map(x=>tx(x,-3,"Subscriptions","Debrid"))]);
check("a plan stopped and taken again is found from its last payments",[bill(v,"debrid").every,bill(v,"debrid").next],["1m","2026-04-20"]);
v=view([...PAYS(),..."2025-09-12 2025-12-15 2026-03-16".split(" ").map(x=>tx(x,-30,"People","Tom"))]);check("three far-apart payments to a person are not a bill",v.bills.length,0);
let t=B.learn([tx("2026-03-01",-5,"Other","Zed",{cat_user:"Car"}),tx("2026-03-02",-5,"Other","Zed")]);check("a correction teaches the shop's next payments",B.category(t[1],DOC),"Car");
t=B.learn([tx("2026-03-01",-5,"Food out","Zed",{cat_user:"Car"}),tx("2026-03-02",-5,"Food out","Zed"),tx("2026-03-03",-5,"Food out","Zed")]);check("one odd payment out of three does not",B.category(t[1],DOC),"Food out");
t=B.learn([tx("2026-03-01",-5,"Food out","Zed",{cat_user:"plan:x"}),tx("2026-03-02",-5,"Food out","Zed")]);check("a pot is never learned",B.category(t[1],DOC),"Food out");
console.log(bad?bad+" failed":"All passed");process.exit(bad?1:0);
