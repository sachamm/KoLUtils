import <smmResourcePlanner.ash>

record SmmRPPreparation {
 string description;
 int order;
 boolean known;
 float opportunity;
 int [string] costs;
 int [string] gains;
 int [string] caps;
};
record SmmRPPrepPrice { float opportunity; boolean known; };
record SmmRPPreparedPlan {
 boolean valid;
 boolean optimal;
 string error;
 float economic;
 SmmRPPlan allocation;
 string [int] preparations;
 int nodes;
};
record SmmRPPreparedState {
 SmmRPResource [string] resources;
 string [int] preparations;
 int last_order;
 float opportunity;
};
SmmRPPreparation [string] smmRPPrepChoices;
SmmRPAction [string] smmRPPrepActions;
SmmRPReservation [int] smmRPPrepReservations;
SmmRPContext smmRPPrepContext;
SmmRPPreparedPlan smmRPPrepBest;
int smmRPPrepLimit;

SmmRPPreparedState smmRPPrepCopy(SmmRPPreparedState source) {
 SmmRPPreparedState result; result.last_order=source.last_order; result.opportunity=source.opportunity;
 foreach id, pool in source.resources result.resources[id]=new SmmRPResource(pool.label,pool.remaining,pool.known,pool.reason);
 foreach i, id in source.preparations result.preparations[i]=id;
 return result;
}

void smmRPPrepSearch(SmmRPPreparedState state) {
 if (smmRPPrepBest.nodes>=smmRPPrepLimit) { smmRPPrepBest.optimal=false; return; }
 SmmRPContext context=new SmmRPContext(smmRPPrepContext.owner,smmRPPrepContext.turn_value,false,0,max(1,smmRPPrepLimit-smmRPPrepBest.nodes));
 SmmRPPlan allocation=smmRPSolve(smmRPPrepActions,state.resources,smmRPPrepReservations,context);
 smmRPPrepBest.nodes+=max(1,allocation.nodes);
 if (!allocation.valid) { smmRPPrepBest.valid=false; smmRPPrepBest.error=allocation.error; return; }
 if (!allocation.optimal) smmRPPrepBest.optimal=false;
 float economic=allocation.economic_value-state.opportunity;
 if (economic>smmRPPrepBest.economic || (economic==smmRPPrepBest.economic && count(state.preparations)<count(smmRPPrepBest.preparations))) {
  smmRPPrepBest.economic=economic; smmRPPrepBest.allocation=allocation; smmRPPrepBest.preparations=state.preparations;
 }
 foreach id, preparation in smmRPPrepChoices if (preparation.order>state.last_order) {
  boolean affordable=true;
  foreach pool, units in preparation.costs if (smmRPSpendable(pool,context.owner,state.resources,smmRPPrepReservations)<units) affordable=false;
  if (!affordable) continue;
  SmmRPPreparedState next=smmRPPrepCopy(state);
  foreach pool, units in preparation.costs next.resources[pool].remaining-=units;
  boolean changed;
  foreach pool, units in preparation.gains {
   int before=next.resources[pool].remaining;
   if (preparation.caps[pool]<before) { affordable=false; break; }
   next.resources[pool].remaining=min(preparation.caps[pool].to_float(),before.to_float()+units).to_int();
   if (next.resources[pool].remaining>before) changed=true;
  }
  if (!affordable || !changed) continue;
  next.opportunity+=preparation.opportunity; next.last_order=preparation.order;
  next.preparations[count(next.preparations)]=id;
  smmRPPrepSearch(next);
 }
}

SmmRPPreparedPlan smmRPSolvePrepared(SmmRPAction [string] actions,SmmRPPreparation [string] preparations,
 SmmRPResource [string] resources,SmmRPReservation [int] reservations,SmmRPContext context) {
 SmmRPPreparedPlan invalid;
 if (context.collection || context.collection_budget!=0 || count(preparations)>16 || context.node_limit<1 || !smmRPIdentifier(context.owner)) {
  invalid.error="Free preparation forecasts require an economic block, at most 16 choices and a valid context"; return invalid;
 }
 foreach id, preparation in preparations {
  if (!smmRPIdentifier(id) || !preparation.known || preparation.order<0 || preparation.order>1000 || preparation.opportunity<0
      || preparation.opportunity>1000000000.0 || count(preparation.costs)==0 || count(preparation.gains)==0) {
   invalid.error="Incomplete or invalid preparation forecast"; return invalid;
  }
  foreach pool, units in preparation.costs if (!(resources contains pool) || !resources[pool].known || units<1 || units>1000000
      || pool=="turns.paid" || pool=="route.paid" || pool=="meat.current" || pool=="meat.cash" || pool=="route.meat" || pool=="budget.collection") {
   invalid.error="Unknown, paid or cash preparation inputs require a separate model"; return invalid;
  }
  foreach pool, units in preparation.gains if (!(resources contains pool) || !resources[pool].known || units<1 || units>1000000
      || !(preparation.caps contains pool) || preparation.caps[pool]<1 || preparation.caps[pool]>1000000000) {
   invalid.error="Unknown or uncapped future preparation output"; return invalid;
  }
 }
 smmRPPrepChoices=preparations; smmRPPrepActions=actions; smmRPPrepReservations=reservations; smmRPPrepContext=context;
 smmRPPrepLimit=min(100000,max(1,context.node_limit));
 SmmRPPreparedPlan best; best.valid=true; best.optimal=true; best.economic=-1000000000000.0; smmRPPrepBest=best;
 SmmRPPreparedState state; state.last_order=-1;
 foreach id, pool in resources state.resources[id]=new SmmRPResource(pool.label,pool.remaining,pool.known,pool.reason);
 smmRPPrepSearch(state);
 return smmRPPrepBest;
}
