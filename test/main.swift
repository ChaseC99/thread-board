import Foundation
var checks=0
func check(_ ok:Bool,_ name:String){precondition(ok,name);checks+=1}
var a=Entry(id:UUID().uuidString,title:"One",path:"/a/A",updated:1)
let other=Entry(id:UUID().uuidString,title:"Two",path:"/b/B",updated:1,activity:.init(turn:"1",event:"completed",time:10),lastPromptAt:8)
check(a.status(true,10) == .unknown,"empty")
a.accept(.init(turn:"1",event:"UserPromptSubmit",time:2))
check(a.status(true,6) == .running,"running")
check(a.status(false,6) == .unknown,"disconnected")
check(a.status(true,950) == .unknown,"stale")
a.accept(.init(turn:"1",event:"PermissionRequest",time:5))
check(a.status(true,8) == .attention,"approval")
check(a.status(true,360) == .unknown,"expiry")
a.accept(.init(turn:"1",event:"Stop",time:9))
a.accept(.init(turn:"1",event:"inProgress",time:2))
check(a.status(true,10) == .finished,"history race")
check(a.lastPromptAt==2,"approval and completion preserve the submission time")
var db=StateFile()
db.ingest(a);db.done[a.id]="1";db.ingest(a)
check(db.done[a.id] != nil,"same turn")
a.accept(.init(turn:"2",event:"UserPromptSubmit",time:10));db.ingest(a)
check(db.done.isEmpty,"restore")
db.resurface=false;db.done[a.id]="2"
a.accept(.init(turn:"3",event:"Interrupt",time:100));db.ingest(a)
check(db.done[a.id] != nil && a.status(true,110) == .stopped,"interrupt")
db.aliases[a.id]="Test";db.groups=[Folder(name:"Both")];db.ingest(other)
let json=try JSONEncoder().encode(db)
let restored=try JSONDecoder().decode(StateFile.self,from:json)
check(restored == db,"persistence")
check(a.url.absoluteString=="codex://threads/"+a.id,"link")
let d=Desk();d.valid=false;d.data=db;d.online=true;d.now=100
d.move([a.id,other.id],db.groups[0].id)
check(d.blocks(menu:true).first?.group == nil,"single")
d.data.done=[:]
check(d.blocks(menu:true).first?.items.count==2,"group")
d.query="test"
check(d.blocks().first?.items.count==1,"alias search")
d.query="";d.data.hidden=["A"]
check(d.blocks().first?.items.first?.id==other.id,"filter")
d.data.hidden=[]
var earlier=other
for event in ["PreModelRequest","PermissionRequest","Stop","Interrupt"] {
    earlier.accept(Activity(turn:"t",event:event,time:100))
    d.data.ingest(earlier)
    check(d.blocks()[0].items.map(\.id)==[a.id,other.id],"group order through "+event)
}
d.move([other.id],nil)
check(d.blocks().map(\.id)==[db.groups[0].id,other.id],"group placed by latest prompt")
check(d.blocks(menu:true).map(\.id)==[a.id,other.id],"menu order")
earlier.accept(Activity(turn:"t",event:"UserPromptSubmit",time:101))
d.data.ingest(earlier)
check(d.blocks(menu:true).map(\.id)==[other.id,a.id],"follow-up moves thread first")
d.data.ingest(other)
check(d.data.tasks[other.id]?.lastPromptAt==101,"older history cannot undo a send")
var finished=a
finished.activity=Activity(turn:"new",event:"completed",time:125)
finished.accept(Activity(turn:"new",event:"Stop",time:124,promptAt:110))
check(finished.lastPromptAt==110 && finished.activity?.event=="completed","coalesced hooks after completion")
d.data.ingest(finished)
check(d.blocks().first?.group==db.groups[0],"newest group first")
var missing=other
missing.lastPromptAt=nil;missing.updated=200
d.data.ingest(missing)
check(d.blocks(menu:true).map(\.id)==[a.id,other.id],"missing prompt time on refresh")
var tied=other
tied.lastPromptAt=110;d.data.ingest(tied)
check(d.blocks(menu:true).map(\.id)==[a.id,other.id].sorted(),"stable order for tied sends")
var recent=other
check(recent.showCheck(at:11),"read tasks still show")
check(recent.showCheck(at:3609.99),"recent")
check(!recent.showCheck(at:3610),"one hour cutoff")
d.online=true; d.now=11;d.data.done=[:]
check(d.showCheck(recent),"finished")
d.dismiss(recent)
check(!d.showCheck(recent),"dismissed")
recent.activity=Activity(turn:"2",event:"unconfirmed",time:11)
recent.accept(Activity(turn:"2",event:"PreModelRequest",time:12))
check(recent.status(true,13) == .running,"active despite missing end")
recent.accept(Activity(turn:"2",event:"Stop",time:14))
check(recent.showCheck(at:15),"stopped normally")
d.online=false
check(!d.showCheck(recent),"offline")
d.planSync(Date().timeIntervalSince1970-200)
check(d.timer==nil,"no idle polling")
d.planSync(Date().timeIntervalSince1970)
check(d.timer != nil,"resume after hook")
d.timer?.invalidate()
print(checks,"checks passed")
let f=Feed()
let (entries,n)=try f.load(30,true)
print("History",entries.count,"trusted",n)
check(entries.count>0,"history")
check(entries.contains{$0.lastPromptAt != nil},"history includes prompt times")
let (one,_)=try f.load(30,true,ids:[entries[0].id])
check(one.count==1 && one[0].id==entries[0].id,"targeted discovery")
let backfill=f.promptTimes(for:[one[0].id])
check(backfill.count==1 && backfill[one[0].id]==one[0].lastPromptAt,"saved thread timestamp lookup")
print("Targeted discovery passed")
f.close()



d.online=true;d.now=4000
let oldBlock=TaskBlock(group:nil,items:[other])
check(d.older(oldBlock),"old task")
var fresh=other;fresh.activity=Activity(turn:"b",event:"Stop",time:3900)
check(!d.older(TaskBlock(group:nil,items:[fresh])),"recent task")
var run=fresh;run.activity=Activity(turn:"c",event:"UserPromptSubmit",time:3950)
var alert=run;alert.activity=Activity(turn:"d",event:"PermissionRequest",time:3960)
if d.phase(run) == .running {
    check(d.summary(TaskBlock(group:nil,items:[other,run])) == .running,"running first")
    check(d.summary(TaskBlock(group:nil,items:[run,alert,fresh])) == .attention,"approval first")
}
check(UsageWindow.parse(["rateLimits":["primary":["usedPercent":21,"windowDurationMins":10080]]]).first?.remaining==79,"usage")
let epoch=Date(timeIntervalSince1970:0)
let week=UsageWindow(id:"Weekly",remaining:79,reset:epoch.addingTimeInterval(604800),minutes:10080)
check(abs(week.elapsed(epoch.addingTimeInterval(86400))! - 1.0/7.0)<0.00001,"one day tick")
check(week.countdown(epoch.addingTimeInterval(86400))=="79% remaining, resets in 6d 0h","countdown")
d.data=StateFile();d.data.ingest(other);d.selected="done"
check(d.blocks().first?.automatic==true,"auto archive")
d.dismiss(other)
check(d.blocks().count==1 && d.blocks()[0].automatic==false,"no duplicate")
d.restore(other)
check(d.blocks().isEmpty,"restored")
d.selected="all";check(!d.older(d.blocks()[0]),"restored above Older")
let meter=Feed()
let snapshot=try meter.readUsage()
print("Usage",snapshot.0.map{($0.id,$0.remaining)},"Total checks",checks)
meter.close()
