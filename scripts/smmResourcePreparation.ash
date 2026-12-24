import <smmResourcePlanner.ash>

record SmmRPPreparation {
 string description;
 int order;
 boolean known;
 float opportunity;
 int [string] costs;
 int [string] gains;
 int [string] caps;
 int cash;
 int paid_turns;
 string goal;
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
 float objective;
 int collection_spent;
};
record SmmRPPreparedState {
 SmmRPResource [string] resources;
 string [int] preparations;
 int last_order;
 float opportunity;
 int collection_spent;
 boolean [string] goals;
};
// Bounded staged search: each native MP source raises this by its own maximum
// choice count (bat 11, nuns 3, soda, battery, License to Chill, Express Card
// and Gulp Latte 1 each, magical sausage 23, free rests 10, Sip Some Sweat 20).
int kSmmRPPrepChoiceLimit=72;
SmmRPPreparation [string] smmRPPrepChoices;
SmmRPAction [string] smmRPPrepActions;
SmmRPReservation [int] smmRPPrepReservations;
SmmRPContext smmRPPrepContext;
SmmRPPreparedPlan smmRPPrepBest;
int smmRPPrepLimit;

SmmRPPreparedState smmRPPrepCopy(SmmRPPreparedState source) {
 SmmRPPreparedState result; result.last_order=source.last_order; result.opportunity=source.opportunity;
 result.collection_spent=source.collection_spent;
 foreach goal, needed in source.goals result.goals[goal]=needed;
 foreach id, pool in source.resources result.resources[id]=new SmmRPResource(pool.label,pool.remaining,pool.known,pool.reason);
 foreach i, id in source.preparations result.preparations[i]=id;
 return result;
}

void smmRPPrepSearch(SmmRPPreparedState state) {
 if (smmRPPrepBest.nodes>=smmRPPrepLimit) { smmRPPrepBest.optimal=false; return; }
 SmmRPContext context=new SmmRPContext(smmRPPrepContext.owner,smmRPPrepContext.turn_value,smmRPPrepContext.collection,
     smmRPPrepContext.collection_budget-state.collection_spent,max(1,smmRPPrepLimit-smmRPPrepBest.nodes));
 SmmRPPlan allocation=smmRPSolveRequiringGoals(smmRPPrepActions,state.resources,smmRPPrepReservations,context,state.goals);
 smmRPPrepBest.nodes+=max(1,allocation.nodes);
 if (!allocation.valid) { smmRPPrepBest.valid=false; smmRPPrepBest.error=allocation.error; return; }
 if (!allocation.optimal) smmRPPrepBest.optimal=false;
 float economic=allocation.economic_value-state.opportunity;
 float objective=allocation.objective_value-state.opportunity;
 if (allocation.feasible && (objective>smmRPPrepBest.objective || (objective==smmRPPrepBest.objective && count(state.preparations)<count(smmRPPrepBest.preparations)))) {
  smmRPPrepBest.economic=economic; smmRPPrepBest.allocation=allocation; smmRPPrepBest.preparations=state.preparations;
  smmRPPrepBest.objective=objective; smmRPPrepBest.collection_spent=state.collection_spent;
  foreach actionID, quantity in allocation.quantity {
   SmmRPAction action=smmRPPrepActions[actionID];
   if (context.collection && action.goal!="" && smmRPEconomicValue(action,context)<0)
    smmRPPrepBest.collection_spent+=quantity*ceil(-smmRPEconomicValue(action,context));
  }
 }
 foreach id, preparation in smmRPPrepChoices if (preparation.order>state.last_order) {
  boolean affordable=true;
  foreach pool, units in preparation.costs if (smmRPSpendable(pool,context.owner,state.resources,smmRPPrepReservations)<units) affordable=false;
  if (preparation.cash>0 && (smmRPSpendable("meat.current",context.owner,state.resources,smmRPPrepReservations)<preparation.cash
      || smmRPSpendable("budget.setup",context.owner,state.resources,smmRPPrepReservations)<preparation.cash)) affordable=false;
  if (preparation.paid_turns>0 && (smmRPSpendable("turns.paid",context.owner,state.resources,smmRPPrepReservations)<preparation.paid_turns
      || ((state.resources contains "route.paid") && smmRPSpendable("route.paid",context.owner,state.resources,smmRPPrepReservations)<preparation.paid_turns))) affordable=false;
  int collectionCost=context.collection ? ceil(preparation.opportunity) : 0;
  if (collectionCost>context.collection_budget) affordable=false;
  if (!affordable) continue;
  SmmRPPreparedState next=smmRPPrepCopy(state);
  foreach pool, units in preparation.costs next.resources[pool].remaining-=units;
  if (preparation.cash>0) { next.resources["meat.current"].remaining-=preparation.cash; next.resources["budget.setup"].remaining-=preparation.cash; }
  if (preparation.paid_turns>0) {
   next.resources["turns.paid"].remaining-=preparation.paid_turns;
   if (next.resources contains "route.paid") next.resources["route.paid"].remaining-=preparation.paid_turns;
  }
  next.collection_spent+=collectionCost;
  if (preparation.goal!="") next.goals[preparation.goal]=true;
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

SmmRPPreparedPlan smmRPSolvePreparedModel(SmmRPAction [string] actions,SmmRPPreparation [string] preparations,
 SmmRPResource [string] resources,SmmRPReservation [int] reservations,SmmRPContext context,boolean funded) {
 SmmRPPreparedPlan invalid;
 if ((!funded && (context.collection || context.collection_budget!=0)) || count(preparations)>kSmmRPPrepChoiceLimit || context.node_limit<1
     || context.collection_budget<0 || !smmRPIdentifier(context.owner) || !(context.turn_value>=0 && context.turn_value<=1000000000.0)) {
  invalid.error="Preparation forecast requires at most "+kSmmRPPrepChoiceLimit+" choices and a valid funded/economic context"; return invalid;
 }
 foreach i, hold in reservations if (!smmRPIdentifier(hold.resource) || !smmRPIdentifier(hold.owner) || hold.units<0 || hold.units>1000000000) {
  invalid.error="Invalid supplied preparation reservation"; return invalid;
 }
 foreach id, pool in resources if (!smmRPIdentifier(id) || (pool.known && (pool.remaining<0 || pool.remaining>1000000000))) {
  invalid.error="Invalid supplied physical preparation capacity"; return invalid;
 }
 foreach id, preparation in preparations {
  if (!smmRPIdentifier(id) || !preparation.known || preparation.order<0 || preparation.order>1000 || preparation.opportunity<0
      || !(preparation.opportunity>=0 && preparation.opportunity<=1000000000.0) || count(preparation.gains)==0
      || (count(preparation.costs)==0 && preparation.cash==0 && preparation.paid_turns==0)
      || preparation.cash<0 || preparation.cash>1000000000 || preparation.paid_turns<0 || preparation.paid_turns>1000
      || (!funded && (preparation.cash!=0 || preparation.paid_turns!=0 || preparation.goal!=""))
      || preparation.opportunity<preparation.cash+preparation.paid_turns*context.turn_value
      || (context.collection && preparation.opportunity>0 && preparation.goal=="")
      || (preparation.goal!="" && (!context.collection || !smmRPIdentifier(preparation.goal)))) {
   invalid.error="Incomplete or invalid preparation forecast"; return invalid;
  }
  if (preparation.cash>0) foreach pool in $strings[meat.current,budget.setup]
   if (!(resources contains pool) || !resources[pool].known || resources[pool].remaining<0) {
    invalid.error="Paid preparation requires known existing cash and setup allowance"; return invalid;
   }
  if (preparation.paid_turns>0 && (!(resources contains "turns.paid") || !resources["turns.paid"].known
      || ((resources contains "route.paid") && !resources["route.paid"].known))) {
   invalid.error="Paid preparation requires known remaining paid-turn capacity"; return invalid;
  }
  if (preparation.goal!="") {
   boolean modeled;
   foreach actionID, action in actions if (action.goal==preparation.goal) modeled=true;
   if (!modeled) { invalid.error="Preparation collection goal has no modeled beneficiary"; return invalid; }
  }
  foreach pool, units in preparation.costs if (!(resources contains pool) || !resources[pool].known || units<1 || units>1000000
      || pool=="turns.paid" || pool=="route.paid" || pool=="meat.current" || pool=="meat.cash" || pool=="route.meat" || pool=="budget.collection" || pool=="budget.setup") {
   invalid.error="Use explicit cash/paid-turn fields for funded preparation inputs"; return invalid;
  }
  foreach pool, units in preparation.gains if (!(resources contains pool) || !resources[pool].known || units<1 || units>1000000
      || !(preparation.caps contains pool) || preparation.caps[pool]<1 || preparation.caps[pool]>1000000000
      || pool=="turns.paid" || pool=="route.paid" || pool=="meat.current" || pool=="meat.cash" || pool=="route.meat" || pool=="budget.setup" || pool=="budget.collection") {
   invalid.error="Unknown or uncapped future preparation output"; return invalid;
  }
 }
 smmRPPrepChoices=preparations; smmRPPrepActions=actions; smmRPPrepReservations=reservations; smmRPPrepContext=context;
 smmRPPrepLimit=min(100000,max(1,context.node_limit));
 SmmRPPreparedPlan best; best.valid=true; best.optimal=true; best.economic=-1000000000000.0; best.objective=-1000000000000.0; smmRPPrepBest=best;
 SmmRPPreparedState state; state.last_order=-1;
 foreach id, pool in resources state.resources[id]=new SmmRPResource(pool.label,pool.remaining,pool.known,pool.reason);
 smmRPPrepSearch(state);
 return smmRPPrepBest;
}

SmmRPPreparedPlan smmRPSolvePrepared(SmmRPAction [string] actions,SmmRPPreparation [string] preparations,
 SmmRPResource [string] resources,SmmRPReservation [int] reservations,SmmRPContext context) {
 return smmRPSolvePreparedModel(actions,preparations,resources,reservations,context,false);
}

SmmRPPreparedPlan smmRPSolveFundedPrepared(SmmRPAction [string] actions,SmmRPPreparation [string] preparations,
 SmmRPResource [string] resources,SmmRPReservation [int] reservations,SmmRPContext context) {
 return smmRPSolvePreparedModel(actions,preparations,resources,reservations,context,true);
}
