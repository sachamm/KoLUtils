import <smmResourcePlanner.ash>

record SmmBTSource { int duration; int queue; boolean phylum; string permission; boolean known; boolean free; boolean wait_for_expiry; };
record SmmBTReward { float weight; float value; boolean known; };
record SmmBTEntry { string source; monster target; phylum family; int expires; int order; float retained; boolean known; };
record SmmBTEvent { int offset; string source; monster target; float input; boolean valued; int [string] costs; float carrier_value; };
record SmmBTState { SmmBTEntry [int] entries; int [string] spent; boolean [string] chosen; float score; string [int] sequence; };
record SmmBTPlan { boolean valid; boolean optimal; string error; float value; boolean [string] chosen; int nodes; string [int] sequence; string [monster] refused; };

SmmBTSource [string] smmBTSources;
SmmBTReward [monster] smmBTRewards;
SmmBTEvent [string] smmBTEvents;
SmmBTEntry [int] smmBTInitial;
int [string] smmBTCapacity;
int smmBTHorizon;
int smmBTLimit;
int smmBTNextEntry;
SmmBTPlan smmBTBest;

SmmBTState smmBTCopy(SmmBTState source) {
 SmmBTState result; result.score=source.score;
 foreach i, entry in source.entries result.entries[i]=new SmmBTEntry(entry.source,entry.target,entry.family,entry.expires,entry.order,entry.retained,entry.known);
 foreach pool, units in source.spent result.spent[pool]=units;
 foreach id, selected in source.chosen result.chosen[id]=selected;
 foreach i, id in source.sequence result.sequence[i]=id;
 return result;
}

boolean smmBTBlocked(monster foe,int offset,SmmBTEntry [int] entries) {
 if (smmRPBanishImmunity(foe)!="") return false;
 foreach i, entry in entries if (entry.expires>offset && (entry.target==foe || (entry.family!=$phylum[none] && entry.family==foe.phylum))) return true;
 return false;
}

// Normalize surviving encounter weights once. A monster covered by both a
// phylum and a single-target banish disappears once, not twice.
float smmBTIncome(int offset,SmmBTEntry [int] entries) {
 float weight; float income;
 foreach foe, reward in smmBTRewards if (!smmBTBlocked(foe,offset,entries)) { weight+=reward.weight; income+=reward.weight*reward.value; }
 return weight>0 ? income/weight : -1;
}

boolean smmBTApply(string id,int offset,SmmBTState state) {
 SmmBTEvent event=smmBTEvents[id]; SmmBTSource source=smmBTSources[event.source];
 if (event.offset!=offset || smmBTBlocked(event.target,offset,state.entries)) return false;
 int [string] costs;
 foreach pool, units in event.costs costs[pool]=units;
 // Source ownership protects all its FIFO slots once, while native charges,
 // MP, fuel, fury and paid carriers are cumulative per cast.
 costs[source.permission]=state.spent[source.permission]>0 ? 0 : 1;
 // Every branch covers the same paid-world-turn horizon. Its common paid
 // capacity is held once; a paid cast replaces that turn's farming encounter.
 remove costs["turns.paid"];
 foreach pool, units in costs if (units>smmBTCapacity[pool]-state.spent[pool]) return false;
 int active; int oldest=-1; int order=2000000000;
 foreach i, entry in state.entries if (entry.source==event.source && entry.expires>offset) {
  if (source.wait_for_expiry) return false;
  active+=1;
  if (entry.order<order) { order=entry.order; oldest=i; }
 }
 float displaced;
 if (active>=source.queue) {
  if (oldest<0) return false;
  displaced=state.entries[oldest].retained;
  remove state.entries[oldest];
 }
 foreach pool, units in costs state.spent[pool]+=units;
 int expires=source.duration<0 ? smmBTHorizon : offset+(source.free ? 0 : 1)+source.duration;
 int key=smmBTNextEntry;
 foreach i in state.entries key=max(key,i+1);
 state.entries[key]=new SmmBTEntry(event.source,source.phylum ? $monster[none] : event.target,source.phylum ? event.target.phylum : $phylum[none],expires,count(state.sequence),0,true);
 state.chosen[id]=true;
 state.sequence[count(state.sequence)]=id;
 state.score-=event.input+displaced;
 return true;
}

void smmBTSearch(int offset,SmmBTState state) {
 if (smmBTBest.nodes>=smmBTLimit) { smmBTBest.optimal=false; return; }
 smmBTBest.nodes+=1;
 if (offset==smmBTHorizon) {
  if (state.score>smmBTBest.value) { smmBTBest.value=state.score; smmBTBest.chosen=state.chosen; smmBTBest.sequence=state.sequence; }
  return;
 }
 float baseline=smmBTIncome(offset,smmBTInitial);
 SmmBTState skip=smmBTCopy(state);
 float income=smmBTIncome(offset,skip.entries);
 if (income>=0) { skip.score+=income-baseline; smmBTSearch(offset+1,skip); }
 foreach id, event in smmBTEvents if (event.offset==offset && !state.chosen[id]) {
  SmmBTState next=smmBTCopy(state);
  if (!smmBTApply(id,offset,next)) continue;
  if (smmBTSources[event.source].free) {
   next.score+=event.carrier_value;
   smmBTSearch(offset,next);
  } else {
   next.score+=event.carrier_value-baseline;
   smmBTSearch(offset+1,next);
  }
 }
}

SmmBTPlan smmBTSolve(SmmBTSource [string] sources,SmmBTReward [monster] rewards,SmmBTEntry [int] initial,SmmBTEvent [string] events,
 int horizon,SmmRPResource [string] resources,SmmRPReservation [int] reservations,SmmRPContext context) {
 SmmBTPlan invalid;
 if (horizon<1 || horizon>100 || count(events)>24 || count(rewards)<2 || count(rewards)>100 || context.turn_value<0 || context.node_limit<1) {
  invalid.error="Invalid bounded timeline dimensions or context"; return invalid;
 }
 foreach i, hold in reservations if (!smmRPIdentifier(hold.resource) || !smmRPIdentifier(hold.owner) || hold.units<0 || hold.units>1000000000) {
  invalid.error="Invalid supplied timeline reservation"; return invalid;
 }
 foreach id, pool in resources if (!smmRPIdentifier(id) || (pool.known && (pool.remaining<0 || pool.remaining>1000000000))) {
  invalid.error="Invalid supplied physical timeline capacity"; return invalid;
 }
 boolean [string] permissions;
 foreach id, source in sources {
  if (!smmRPIdentifier(id) || !source.known || source.queue<1 || source.queue>10 || source.duration==0 || source.duration< -1
     || source.duration>10000 || !source.permission.starts_with("banish.slot.") || permissions[source.permission]) { invalid.error="Unknown or aliased source duration, queue or permission"; return invalid; }
  permissions[source.permission]=true;
 }
 foreach foe, reward in rewards if (foe==$monster[none] || !reward.known || reward.weight<=0 || reward.weight>1000000000.0 || reward.value<0 || reward.value>1000000000.0) {
  invalid.error="Incomplete stable encounter reward table"; return invalid;
 }
 int [string] initialCounts; boolean [string] orders;
 foreach i, entry in initial {
  if (!(sources contains entry.source) || !entry.known || entry.retained<0 || entry.expires<1 || entry.order>=0
      || (sources[entry.source].phylum ? entry.family==$phylum[none] || entry.target!=$monster[none] : entry.target==$monster[none] || entry.family!=$phylum[none])) {
   invalid.error="Incomplete initial FIFO record"; return invalid;
  }
  initialCounts[entry.source]+=1;
  string orderKey=entry.source+":"+entry.order;
  if (orders[orderKey]) { invalid.error="Ambiguous initial FIFO order"; return invalid; }
  orders[orderKey]=true;
  if (initialCounts[entry.source]>sources[entry.source].queue) { invalid.error="Initial FIFO exceeds native queue size"; return invalid; }
 }
 foreach id, event in events {
  string why=smmRPBanishImmunity(event.target);
  if (why!="") invalid.refused[event.target]=why;
 }
 if (count(invalid.refused)>0) { invalid.error="Refused banish targets: "+smmRPBanishRefusalText(invalid.refused); return invalid; }
 foreach id, event in events {
  if (!smmRPIdentifier(id) || !(sources contains event.source) || !(rewards contains event.target)
      || !event.valued || event.input<0 || event.input>1000000000.0
      || event.carrier_value<0 || event.carrier_value>1000000000.0 || event.offset<0 || event.offset>=horizon
      || event.costs["turns.paid"]!=(sources[event.source].free ? 0 : 1) || (sources[event.source].phylum && event.target.phylum==$phylum[none])) {
   invalid.error="Invalid, unvalued or untimed cast forecast"; return invalid;
  }
  foreach pool, units in event.costs if (!smmRPIdentifier(pool) || units<1 || units>1000000 || pool.starts_with("banish.slot.")) {
   invalid.error="Invalid per-cast costs; source permission belongs in the source model"; return invalid;
  }
 }
 smmBTSources=sources; smmBTRewards=rewards; smmBTEvents=events; smmBTInitial=initial; clear(smmBTCapacity);
 foreach pool, resource in resources smmBTCapacity[pool]=smmRPSpendable(pool,context.owner,resources,reservations);
 if (smmBTCapacity["turns.paid"]<horizon) { invalid.error="Unreserved paid turns cannot cover the common farming horizon"; return invalid; }
 smmBTHorizon=horizon; smmBTLimit=min(100000,max(1,context.node_limit));
 smmBTNextEntry=0; foreach i in initial smmBTNextEntry=max(smmBTNextEntry,i+1);
 for offset from 0 to horizon-1 if (smmBTIncome(offset,initial)<0) { invalid.error="Initial banishes exhaust the supplied encounter table"; return invalid; }
 SmmBTPlan best; best.valid=true; best.optimal=true; smmBTBest=best;
 SmmBTState state; foreach i, entry in initial state.entries[i]=new SmmBTEntry(entry.source,entry.target,entry.family,entry.expires,entry.order,entry.retained,entry.known);
 state.spent["turns.paid"]=horizon;
 smmBTSearch(0,state);
 return smmBTBest;
}
